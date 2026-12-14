import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/track.dart';
import 'server.dart';

/// One queued listen, persisted as JSON in [ScrobbleQueue]. [source] is
/// `Track.source.name` (e.g. `server`, `youtube`, `device`).
class ScrobbleEntry {
  const ScrobbleEntry({
    required this.trackId,
    required this.artist,
    required this.title,
    this.album = '',
    required this.listenedAtMs,
    required this.source,
  });

  final String trackId;
  final String artist;
  final String title;
  final String album;
  final int listenedAtMs;
  final String source;

  factory ScrobbleEntry.fromTrack(Track t, int listenedAtMs) => ScrobbleEntry(
    trackId: t.id,
    artist: t.artist,
    title: t.title,
    album: t.album,
    listenedAtMs: listenedAtMs,
    source: t.source.name,
  );

  factory ScrobbleEntry.fromJson(Map<String, dynamic> j) => ScrobbleEntry(
    trackId: j['trackId']?.toString() ?? '',
    artist: j['artist']?.toString() ?? '',
    title: j['title']?.toString() ?? '',
    album: j['album']?.toString() ?? '',
    listenedAtMs: (j['listenedAtMs'] as num?)?.toInt() ?? 0,
    source: j['source']?.toString() ?? '',
  );

  Map<String, dynamic> toJson() => {
    'trackId': trackId,
    'artist': artist,
    'title': title,
    if (album.isNotEmpty) 'album': album,
    'listenedAtMs': listenedAtMs,
    'source': source,
  };

  @override
  bool operator ==(Object other) =>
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
}

/// Persistent FIFO of pending listens (SharedPreferences JSON under
/// [key]), capped at [cap] entries with the oldest dropped first.
class ScrobbleQueue {
  ScrobbleQueue(this.prefs, {this.cap = defaultCap}) : assert(cap > 0);

  static const key = 'scrobble.queue.v1';
  static const defaultCap = 3000;

  final SharedPreferences prefs;
  final int cap;

  int get length => _load().length;
  bool get isEmpty => _load().isEmpty;

  /// All queued entries in order, or only the first [limit] when given.
  List<ScrobbleEntry> peek([int? limit]) {
    final entries = _load();
    if (limit == null || limit < 0 || limit >= entries.length) {
      return List.unmodifiable(entries);
    }
    return List.unmodifiable(entries.take(limit));
  }

  Future<void> enqueue(ScrobbleEntry entry) async {
    final entries = _load()..add(entry);
    while (entries.length > cap) {
      entries.removeAt(0);
    }
    await _store(entries);
  }

  /// Removes the first occurrence of each submitted entry.
  Future<void> removeSubmitted(Iterable<ScrobbleEntry> submitted) async {
    final entries = _load();
    for (final entry in submitted) {
      final i = entries.indexOf(entry);
      if (i >= 0) entries.removeAt(i);
    }
    await _store(entries);
  }

  /// Drops [count] entries from the front of the queue.
  Future<void> removeFront(int count) async {
    final entries = _load();
    if (count > 0) {
      entries.removeRange(0, count.clamp(0, entries.length));
    }
    await _store(entries);
  }

  Future<void> clear() async {
    await prefs.remove(key);
  }

  List<ScrobbleEntry> _load() {
    try {
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return [
        for (final e in decoded)
          if (e is Map) ScrobbleEntry.fromJson(Map<String, dynamic>.from(e)),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _store(List<ScrobbleEntry> entries) =>
      prefs.setString(key, jsonEncode([for (final e in entries) e.toJson()]));
}

/// Whether [listenedSeconds] of a [durationMs] track counts as a scrobble:
/// at least half the track, capped at 240s. Unknown/live durations (0)
/// never scrobble.
bool shouldScrobble({required int listenedSeconds, required int durationMs}) {
  if (durationMs <= 0 || listenedSeconds <= 0) return false;
  final halfSeconds = durationMs / 2000;
  final threshold = halfSeconds < 240 ? halfSeconds : 240.0;
  return listenedSeconds >= threshold;
}

/// ListenBrainz client: `POST /1/submit-listens` with token auth.
class ListenBrainzScrobbler {
  ListenBrainzScrobbler({
    required this.http,
    required this.token,
    this.endpoint = 'https://api.listenbrainz.org',
  });

  final Dio http;
  final Future<String?> Function() token;
  final String endpoint;

  Future<bool> submit(List<ScrobbleEntry> entries) =>
      _submit('listens', entries, includeListenedAt: true);

  Future<bool> submitNowPlaying(ScrobbleEntry entry) =>
      _submit('playing_now', [entry], includeListenedAt: false);

  Future<bool> _submit(
    String listenType,
    List<ScrobbleEntry> entries, {
    required bool includeListenedAt,
  }) async {
    if (entries.isEmpty) return false;
    try {
      final tok = await token();
      if (tok == null || tok.isEmpty) return false;
      final root = endpoint.trim().replaceFirst(RegExp(r'/+$'), '');
      final response = await http.post(
        '$root/1/submit-listens',
        data: {
          'listen_type': listenType,
          'payload': [
            for (final e in entries)
              _payload(e, includeListenedAt: includeListenedAt),
          ],
        },
        options: Options(headers: {'Authorization': 'Token $tok'}),
      );
      final code = response.statusCode;
      return code != null && code >= 200 && code < 300;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _payload(
    ScrobbleEntry e, {
    required bool includeListenedAt,
  }) => {
    if (includeListenedAt) 'listened_at': e.listenedAtMs ~/ 1000,
    'track_metadata': {
      'track_name': e.title,
      'artist_name': e.artist,
      if (e.album.isNotEmpty) 'release_name': e.album,
    },
  };
}

/// Facade tying the persistent queue, the opt-in preference flags, and
/// the ListenBrainz / Subsonic submission paths together. Both flags
/// default to false; settings UI (next wave) reads these keys and uses
/// [setLbEnabled]/[setSubsonicEnabled]/[writeToken] to change them.
class Scrobbler {
  Scrobbler({
    required this.prefs,
    required this.http,
    ScrobbleQueue? queue,
    this.listenBrainz,
    Future<String?> Function()? tokenReader,
    Future<void> Function(String token)? tokenWriter,
    Future<ServerConfig?> Function()? loadServer,
  }) : queue = queue ?? ScrobbleQueue(prefs),
       _tokenReader = tokenReader ?? _readToken,
       _tokenWriter = tokenWriter ?? _writeToken,
       _loadServer = loadServer ?? _readServer;

  static const lbEnabledKey = 'scrobble.lb.enabled';
  static const subsonicEnabledKey = 'scrobble.subsonic.enabled';
  static const listenBrainzTokenKey = 'listenbrainz_token';

  static const _secure = FlutterSecureStorage();

  static Future<String?> _readToken() =>
      _secure.read(key: listenBrainzTokenKey);

  static Future<void> _writeToken(String token) async {
    if (token.isEmpty) {
      await _secure.delete(key: listenBrainzTokenKey);
    } else {
      await _secure.write(key: listenBrainzTokenKey, value: token);
    }
  }

  static Future<ServerConfig?> _readServer() => ServerStore().read();

  final SharedPreferences prefs;
  final Dio http;
  final ScrobbleQueue queue;
  final ListenBrainzScrobbler? listenBrainz;
  final Future<String?> Function() _tokenReader;
  final Future<void> Function(String token) _tokenWriter;
  final Future<ServerConfig?> Function() _loadServer;

  bool get lbEnabled => prefs.getBool(lbEnabledKey) ?? false;
  bool get subsonicEnabled => prefs.getBool(subsonicEnabledKey) ?? false;

  Future<void> setLbEnabled(bool enabled) =>
      prefs.setBool(lbEnabledKey, enabled);

  Future<void> setSubsonicEnabled(bool enabled) =>
      prefs.setBool(subsonicEnabledKey, enabled);

  Future<String?> readToken() => _tokenReader();

  Future<void> writeToken(String token) => _tokenWriter(token);

  ListenBrainzScrobbler get _lb =>
      listenBrainz ?? ListenBrainzScrobbler(http: http, token: _tokenReader);

  /// Enqueues [t] for ListenBrainz when enabled and the listen passes
  /// [shouldScrobble]; when Subsonic scrobbling is enabled and [t] is a
  /// server track, also reports it to the server directly (best-effort).
  Future<void> maybeEnqueue(Track t, int listenedSeconds, int nowMs) async {
    if (!shouldScrobble(listenedSeconds: listenedSeconds, durationMs: t.ms)) {
      return;
    }
    if (lbEnabled) {
      await queue.enqueue(ScrobbleEntry.fromTrack(t, nowMs));
    }
    // Jellyfin tracks share the server: id namespace (server:jellyfin:<id>);
    // they must not go to the Subsonic scrobble endpoint (Jellyfin has its
    // own played-items reporting in jellyfin.dart).
    if (subsonicEnabled &&
        t.source == Source.server &&
        !t.id.startsWith('server:jellyfin:')) {
      try {
        final cfg = await _loadServer();
        if (cfg == null || cfg.url.trim().isEmpty || cfg.user.isEmpty) {
          return;
        }
        final id = t.id.startsWith('server:') ? t.id.substring(7) : t.id;
        await scrobbleSubsonic(http, cfg, id, nowMs);
      } catch (_) {
        // Best-effort: a failed server scrobble never breaks playback.
      }
    }
  }

  /// Submits the queued batch to ListenBrainz in a single POST. Returns
  /// the number submitted (queue entries removed) on success; 0 when
  /// disabled, empty, or on any failure (queue kept for a later retry).
  Future<int> flush() async {
    if (!lbEnabled) return 0;
    final entries = queue.peek();
    if (entries.isEmpty) return 0;
    final bool ok;
    try {
      ok = await _lb.submit(entries);
    } catch (_) {
      return 0;
    }
    if (!ok) return 0;
    await queue.removeSubmitted(entries);
    return entries.length;
  }

  /// Reports [t] as currently playing (`playing_now`, no timestamp).
  Future<bool> submitNowPlaying(Track t) async {
    if (!lbEnabled) return false;
    try {
      return await _lb.submitNowPlaying(ScrobbleEntry.fromTrack(t, 0));
    } catch (_) {
      return false;
    }
  }
}
