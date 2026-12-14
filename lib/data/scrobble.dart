/// Scrobbling: ListenBrainz (queued, offline-tolerant) and Subsonic
/// (`scrobble.view`, best-effort) submission.
///
/// Design points:
/// * Nothing is ever sent unless the user enabled it — both destination
///   flags live in SharedPreferences and default to off.
/// * ListenBrainz listens are queued durably (JSON list in prefs) and
///   flushed in a single batch POST; a failed flush keeps the queue
///   intact for the next attempt.
/// * The ListenBrainz token lives in secure storage, never in prefs.
/// * Subsonic scrobbling is deliberately guarded: only `server:` tracks
///   that are NOT `server:jellyfin:` tracks are eligible (Jellyfin
///   tracks must never be reported to a Subsonic server).
/// * Every network/store failure is swallowed to `false`/no-op by the
///   submission paths — scrobbling must never break playback.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/track.dart';
import 'catalog/subsonic_client.dart';

/// Prefs key for the ListenBrainz-enabled flag (default off).
const String kScrobbleLbEnabledKey = 'scrobble.lb.enabled';

/// Prefs key for the Subsonic-enabled flag (default off).
const String kScrobbleSubsonicEnabledKey = 'scrobble.subsonic.enabled';

/// Prefs key for the durable ListenBrainz queue (JSON list).
const String kScrobbleQueueKey = 'scrobble.queue.v1';

/// Secure-storage key for the ListenBrainz user token.
const String kListenBrainzTokenKey = 'listenbrainz_token';

/// Default ListenBrainz API base.
const String kListenBrainzEndpoint = 'https://api.listenbrainz.org';

/// Default durable queue capacity (oldest entries dropped beyond it).
const int kScrobbleQueueCap = 3000;

/// Listened-seconds cap in the scrobble threshold: a track counts once
/// listened for at least `min(kScrobbleMaxListenSeconds, duration/2)`.
const int kScrobbleMaxListenSeconds = 240;

/// Reads a secure-storage value by [key].
typedef ScrobbleTokenReader = Future<String?> Function(String key);

/// Writes a secure-storage [value] under [key].
typedef ScrobbleTokenWriter = Future<void> Function(String key, String value);

/// Direct Subsonic scrobble hook used by [Scrobbler] when wired with an
/// explicit callback (tests / future server-config plumbing). Receives
/// the already-guard-checked track and the listen time in ms.
typedef SubsonicScrobbleFn = Future<bool> Function(
  Track track,
  int listenedAtMs,
);

/// Whether a listen of [listenedSeconds] on a track of [durationMs]
/// counts as a scrobble: `listened >= min(240, durationSec / 2)`.
/// Unknown/zero-duration tracks (live radio, unresolved streams)
/// never scrobble.
bool shouldScrobble({required int listenedSeconds, required int durationMs}) {
  if (durationMs <= 0) return false;
  final threshold = min(
    kScrobbleMaxListenSeconds.toDouble(),
    durationMs / 2000.0,
  );
  return listenedSeconds >= threshold;
}

String _entryString(Object? v) => v?.toString() ?? '';

int _entryInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v.trim()) ?? 0;
  return 0;
}

/// One queued listen: the metadata ListenBrainz needs plus the track id
/// and source for Subsonic routing / debugging.
class ScrobbleEntry {
  const ScrobbleEntry({
    required this.trackId,
    this.artist = '',
    this.title = '',
    this.album = '',
    this.listenedAtMs = 0,
    this.source = TrackSource.device,
  });

  /// Builds an entry from a [Track]. [Track.album] is kept only when
  /// non-empty (blank albums stay blank, so no `release_name` is sent).
  factory ScrobbleEntry.fromTrack(Track track, {required int listenedAtMs}) {
    return ScrobbleEntry(
      trackId: track.id,
      artist: track.artist,
      title: track.title,
      album: track.album.trim().isEmpty ? '' : track.album,
      listenedAtMs: listenedAtMs,
      source: track.source,
    );
  }

  /// Tolerant decode matching [toJson]: missing keys default, numbers
  /// may arrive as strings, `source` may be an enum name or a
  /// `TrackSource.<name>` string.
  factory ScrobbleEntry.fromJson(Map<String, Object?> j) {
    final rawSource = _entryString(j['source']).trim();
    final short = rawSource.startsWith('TrackSource.')
        ? rawSource.substring('TrackSource.'.length)
        : rawSource;
    var source = TrackSource.device;
    for (final value in TrackSource.values) {
      if (value.name == short) source = value;
    }
    return ScrobbleEntry(
      trackId: _entryString(j['trackId']),
      artist: _entryString(j['artist']),
      title: _entryString(j['title']),
      album: _entryString(j['album']),
      listenedAtMs: _entryInt(j['listenedAtMs']),
      source: source,
    );
  }

  final String trackId;
  final String artist;
  final String title;

  /// Album name, or '' when the track had none.
  final String album;
  final int listenedAtMs;
  final TrackSource source;

  Map<String, Object?> toJson() => {
    'trackId': trackId,
    'artist': artist,
    'title': title,
    'album': album,
    'listenedAtMs': listenedAtMs,
    'source': source.name,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScrobbleEntry &&
          other.trackId == trackId &&
          other.artist == artist &&
          other.title == title &&
          other.album == album &&
          other.listenedAtMs == listenedAtMs &&
          other.source == source;

  @override
  int get hashCode =>
      Object.hash(trackId, artist, title, album, listenedAtMs, source);

  @override
  String toString() =>
      'ScrobbleEntry($trackId, "$title" — $artist, @$listenedAtMs)';
}

/// Durable FIFO of pending ListenBrainz listens, persisted as a JSON
/// list under [kScrobbleQueueKey]. Loaded eagerly (SharedPreferences
/// getters are synchronous once the instance exists); every mutation
/// persists. Beyond [cap] the oldest entries are dropped.
class ScrobbleQueue {
  ScrobbleQueue(this.prefs, {int cap = kScrobbleQueueCap})
    : cap = cap < 0 ? 0 : cap {
    _entries = _load();
  }

  final SharedPreferences prefs;

  /// Maximum retained entries; oldest are dropped beyond it.
  final int cap;

  List<ScrobbleEntry> _entries = [];

  int get length => _entries.length;

  /// Snapshot accessor (unmodifiable copy, oldest first).
  List<ScrobbleEntry> get entries => List.unmodifiable(_entries);

  List<ScrobbleEntry> _load() {
    try {
      final raw = prefs.getString(kScrobbleQueueKey);
      if (raw == null || raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final loaded = <ScrobbleEntry>[
        for (final item in decoded.whereType<Map>())
          ScrobbleEntry.fromJson(item.map((k, v) => MapEntry('$k', v))),
      ];
      if (cap == 0) return [];
      if (loaded.length > cap) return loaded.sublist(loaded.length - cap);
      return loaded;
    } catch (_) {
      return [];
    }
  }

  Future<void> _persist() async {
    try {
      await prefs.setString(
        kScrobbleQueueKey,
        jsonEncode([for (final e in _entries) e.toJson()]),
      );
    } catch (_) {
      // Persistence is best-effort; in-memory state stays authoritative
      // for this session.
    }
  }

  /// Appends [entry], dropping the oldest entries beyond [cap].
  Future<void> enqueue(ScrobbleEntry entry) async {
    if (cap <= 0) return;
    _entries.add(entry);
    while (_entries.length > cap) {
      _entries.removeAt(0);
    }
    await _persist();
  }

  /// Oldest-first snapshot, optionally capped at [limit] entries.
  List<ScrobbleEntry> peek([int? limit]) {
    if (limit == null || limit < 0 || limit >= _entries.length) {
      return List.unmodifiable(_entries);
    }
    return List.unmodifiable(_entries.take(limit));
  }

  /// Removes the first matching occurrence of each entry in
  /// [submitted] (multiset semantics, so duplicate listens each
  /// consume one queued copy).
  Future<void> removeSubmitted(List<ScrobbleEntry> submitted) async {
    if (submitted.isEmpty || _entries.isEmpty) return;
    var changed = false;
    for (final entry in submitted) {
      final at = _entries.indexOf(entry);
      if (at >= 0) {
        _entries.removeAt(at);
        changed = true;
      }
    }
    if (changed) await _persist();
  }

  /// Drops the oldest [n] entries.
  Future<void> removeFront(int n) async {
    if (n <= 0 || _entries.isEmpty) return;
    final count = min(n, _entries.length);
    _entries.removeRange(0, count);
    await _persist();
  }

  /// Empties the queue.
  Future<void> clear() async {
    if (_entries.isEmpty) return;
    _entries.clear();
    await _persist();
  }
}

/// ListenBrainz submission client (`POST /1/submit-listens`).
class ListenBrainzScrobbler {
  ListenBrainzScrobbler({
    required this.http,
    required this.token,
    this.endpoint = kListenBrainzEndpoint,
  });

  final Dio http;

  /// Supplies the user token; null/blank means "not configured" and
  /// submission short-circuits without any request.
  final Future<String?> Function() token;

  /// API base (trailing slashes trimmed before appending the path).
  final String endpoint;

  String get _submitUrl {
    final base = endpoint.trim().replaceFirst(RegExp(r'/+$'), '');
    final root = base.isEmpty ? kListenBrainzEndpoint : base;
    return '$root/1/submit-listens';
  }

  /// Shared ListenBrainz listen-object builder. [includeListenedAt]
  /// is false for `playing_now` listens (which carry no timestamp).
  Map<String, Object?> _listenPayload(
    ScrobbleEntry entry, {
    required bool includeListenedAt,
  }) {
    final metadata = <String, Object?>{
      'track_name': entry.title,
      'artist_name': entry.artist,
      if (entry.album.trim().isNotEmpty) 'release_name': entry.album,
    };
    return {
      if (includeListenedAt) 'listened_at': entry.listenedAtMs ~/ 1000,
      'track_metadata': metadata,
    };
  }

  Future<String?> _tokenOrNull() async {
    try {
      final value = (await token())?.trim();
      return (value == null || value.isEmpty) ? null : value;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _post(
    String listenType,
    List<ScrobbleEntry> entries,
    String authToken, {
    required bool includeListenedAt,
  }) async {
    try {
      final response = await http.post(
        _submitUrl,
        data: {
          'listen_type': listenType,
          'payload': [
            for (final e in entries)
              _listenPayload(e, includeListenedAt: includeListenedAt),
          ],
        },
        options: Options(
          headers: {
            'Authorization': 'Token $authToken',
            'Content-Type': 'application/json',
          },
        ),
      );
      final status = response.statusCode ?? 0;
      return status >= 200 && status < 300;
    } catch (_) {
      return false;
    }
  }

  /// Submits queued listens as one `listens` batch. Empty input or a
  /// missing token returns false without any request; true iff the
  /// server answered 2xx. Never throws.
  Future<bool> submit(List<ScrobbleEntry> entries) async {
    if (entries.isEmpty) return false;
    final authToken = await _tokenOrNull();
    if (authToken == null) return false;
    return _post('listens', entries, authToken, includeListenedAt: true);
  }

  /// Reports [track] as currently playing (`playing_now`, no
  /// `listened_at`). Same no-token / 2xx rules as [submit].
  Future<bool> submitNowPlaying(Track track) async {
    final authToken = await _tokenOrNull();
    if (authToken == null) return false;
    final entry = ScrobbleEntry.fromTrack(track, listenedAtMs: 0);
    return _post('playing_now', [entry], authToken, includeListenedAt: false);
  }
}

/// Facade used by the playback layer: owns the enable flags, the
/// secure-storage token, the durable queue and both submission paths.
///
/// [maybeEnqueue] is the hot path (called on every listen flush): it
/// applies [shouldScrobble], queues for ListenBrainz when enabled,
/// and fires the Subsonic call best-effort when enabled and eligible.
/// [flush] drains the ListenBrainz queue in one batch.
class Scrobbler {
  Scrobbler({
    required this.prefs,
    Dio? http,
    ListenBrainzScrobbler? listenBrainz,
    ScrobbleQueue? queue,
    ScrobbleTokenReader? tokenReader,
    ScrobbleTokenWriter? tokenWriter,
    this.loadServer,
    this.subsonicScrobbler,
    int queueCap = kScrobbleQueueCap,
    String listenBrainzEndpoint = kListenBrainzEndpoint,
  }) : http = http ?? Dio() {
    _tokenReader = tokenReader ?? _defaultTokenReader;
    _tokenWriter = tokenWriter ?? _defaultTokenWriter;
    this.queue = queue ?? ScrobbleQueue(prefs, cap: queueCap);
    this.listenBrainz =
        listenBrainz ??
        ListenBrainzScrobbler(
          http: this.http,
          token: readToken,
          endpoint: listenBrainzEndpoint,
        );
  }

  static Future<String?> _defaultTokenReader(String key) =>
      const FlutterSecureStorage().read(key: key);

  static Future<void> _defaultTokenWriter(String key, String value) =>
      const FlutterSecureStorage().write(key: key, value: value);

  final SharedPreferences prefs;
  final Dio http;
  final Future<ServerConfig?> Function()? loadServer;
  final SubsonicScrobbleFn? subsonicScrobbler;

  late final ScrobbleQueue queue;
  late final ListenBrainzScrobbler listenBrainz;

  late final ScrobbleTokenReader _tokenReader;
  late final ScrobbleTokenWriter _tokenWriter;

  /// ListenBrainz destination enabled? (prefs, default off).
  bool get lbEnabled => prefs.getBool(kScrobbleLbEnabledKey) ?? false;

  set lbEnabled(bool value) {
    unawaited(prefs.setBool(kScrobbleLbEnabledKey, value));
  }

  /// Subsonic destination enabled? (prefs, default off).
  bool get subsonicEnabled =>
      prefs.getBool(kScrobbleSubsonicEnabledKey) ?? false;

  set subsonicEnabled(bool value) {
    unawaited(prefs.setBool(kScrobbleSubsonicEnabledKey, value));
  }

  /// Reads the ListenBrainz token from secure storage; null when
  /// unset/blank or when secure storage is unavailable.
  Future<String?> readToken() async {
    try {
      final value = (await _tokenReader(kListenBrainzTokenKey))?.trim();
      return (value == null || value.isEmpty) ? null : value;
    } catch (_) {
      return null;
    }
  }

  /// Stores [token] (trimmed) in secure storage. An empty value
  /// effectively clears the token ([readToken] then returns null).
  Future<void> writeToken(String token) =>
      _tokenWriter(kListenBrainzTokenKey, token.trim());

  /// Records a finished listen segment of [listenedSeconds] for
  /// [track] at [nowMs] (epoch ms), subject to [shouldScrobble] and
  /// the enable flags. ListenBrainz listens are queued for [flush];
  /// the Subsonic call fires immediately, best-effort, only for
  /// `TrackSource.server` tracks whose id is NOT `server:jellyfin:`.
  /// Never throws.
  Future<void> maybeEnqueue(Track track, int listenedSeconds, int nowMs) async {
    if (!shouldScrobble(
      listenedSeconds: listenedSeconds,
      durationMs: track.ms,
    )) {
      return;
    }
    final entry = ScrobbleEntry.fromTrack(track, listenedAtMs: nowMs);
    if (lbEnabled) {
      try {
        await queue.enqueue(entry);
      } catch (_) {
        // Best-effort: a queue failure must not break playback.
      }
    }
    final isServerTrack =
        track.source == TrackSource.server &&
        !track.id.startsWith('server:jellyfin:');
    if (subsonicEnabled && isServerTrack) {
      try {
        if (subsonicScrobbler != null) {
          await subsonicScrobbler!(track, nowMs);
        } else if (loadServer != null) {
          final config = await loadServer!();
          if (config != null) {
            await scrobbleSubsonic(http, config, track.id, nowMs);
          }
        }
      } catch (_) {
        // Best-effort: Subsonic failures are swallowed.
      }
    }
  }

  /// Drains the ListenBrainz queue in a single batch POST. Returns
  /// the number submitted; 0 (queue kept, no request) when disabled,
  /// unconfigured (no token), empty, or on any submission failure.
  /// On success the submitted entries are removed from the queue.
  /// Never throws.
  Future<int> flush() async {
    try {
      if (!lbEnabled) return 0;
      final batch = queue.peek();
      if (batch.isEmpty) return 0;
      final ok = await listenBrainz.submit(batch);
      if (!ok) return 0;
      await queue.removeSubmitted(batch);
      return batch.length;
    } catch (_) {
      return 0;
    }
  }
}
