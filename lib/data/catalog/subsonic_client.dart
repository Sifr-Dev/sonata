/// OpenSubsonic client (Navidrome, Gonic, Airsonic-Advanced, …):
/// `search3` song search and `ping` connection tests against the
/// user's own server.
///
/// Auth is the stateless OpenSubsonic token scheme —
/// `t = md5(password + salt)` with the fixed salt `sonata2026`, the
/// same salt the pre-rebuild app used (the scheme is stateless, so
/// any salt works; keeping it preserves continuity). Because auth
/// rides in the query string, track URLs are fully baked at parse
/// time: `Track.url` is an authed `stream.view` URL and `Track.art`
/// an authed `getCoverArt.view` URL, exactly like the previous app —
/// playback needs no resolver round-trip for server tracks.
///
/// `getPlaylists`/`getPlaylist` are deliberately not wired yet
/// (v1 is search-only; playlist browsing is the follow-up).
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/errors.dart';
import '../../domain/track.dart';

/// Connection details for a personal OpenSubsonic server, supplied
/// on demand by the facade's `loadServer` loader (secure storage).
/// Construct with a record literal:
/// `(serverUrl: 'https://music.example', user: 'u', password: 'p')`.
typedef ServerConfig = ({String serverUrl, String user, String password});

/// Secure-storage persistence for [ServerConfig], mirroring
/// `JellyfinStore` (empty fields delete their key). The password is
/// stored because the token scheme re-derives `md5(password + salt)`
/// on every request. Read/write/delete are injectable for tests.
class SubsonicStore {
  SubsonicStore({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
    Future<void> Function(String key)? delete,
  }) : _read = read ?? _defaultRead,
       _write = write ?? _defaultWrite,
       _delete = delete ?? _defaultDelete;

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String value) _write;
  final Future<void> Function(String key) _delete;

  static const String _urlKey = 'subsonic_url';
  static const String _userKey = 'subsonic_user';
  static const String _passwordKey = 'subsonic_password';

  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  static Future<String?> _defaultRead(String key) => _secure.read(key: key);

  static Future<void> _defaultWrite(String key, String value) =>
      _secure.write(key: key, value: value);

  static Future<void> _defaultDelete(String key) => _secure.delete(key: key);

  /// The stored config, or null when nothing usable is stored (empty
  /// URL or user) — the shape the catalog/scrobble `loadServer`
  /// loaders expect.
  Future<ServerConfig?> read() async {
    final serverUrl = await _read(_urlKey) ?? '';
    final user = await _read(_userKey) ?? '';
    final password = await _read(_passwordKey) ?? '';
    if (serverUrl.trim().isEmpty || user.trim().isEmpty) return null;
    return (serverUrl: serverUrl, user: user, password: password);
  }

  /// Persists [config]; empty fields delete their key.
  Future<void> put(ServerConfig config) async {
    Future<void> putOrDelete(String key, String value) =>
        value.isEmpty ? _delete(key) : _write(key, value);
    await putOrDelete(_urlKey, config.serverUrl);
    await putOrDelete(_userKey, config.user.trim());
    await putOrDelete(_passwordKey, config.password);
  }

  /// Removes every Subsonic key (disconnect).
  Future<void> clear() async {
    await _delete(_urlKey);
    await _delete(_userKey);
    await _delete(_passwordKey);
  }
}

/// One page of server songs (structurally the facade's `Page`).
typedef SubsonicPage = ({List<Track> tracks, int next, bool more});

/// Fixed auth salt (see library doc).
const String subsonicSalt = 'sonata2026';

const _pageSize = 20;

/// OpenSubsonic token-auth parameters for [config]:
/// `u` user, `t = md5(password + salt)`, `s` salt, plus the API
/// version/client/format triple every endpoint carries.
Map<String, String> serverAuth(
  ServerConfig config, {
  String salt = subsonicSalt,
}) {
  final token = md5.convert(utf8.encode('${config.password}$salt')).toString();
  return {
    'u': config.user,
    't': token,
    's': salt,
    'v': '1.16.1',
    'c': 'Sonata',
    'f': 'json',
  };
}

/// Builds `<base>/rest/<endpoint>?<params>` with a trimmed base and
/// query-encoded parameters. [endpoint] includes the `.view` suffix
/// (e.g. `search3.view`).
String serverEndpoint(
  String base,
  String endpoint,
  Map<String, String> params,
) {
  final root = base.trim().replaceFirst(RegExp(r'/+$'), '');
  final query = params.entries
      .map(
        (e) =>
            '${Uri.encodeQueryComponent(e.key)}='
            '${Uri.encodeQueryComponent(e.value)}',
      )
      .join('&');
  return '$root/rest/$endpoint?$query';
}

String _text(Object? value) => value is String ? value.trim() : '';

int _intOf(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    return parsed?.round() ?? 0;
  }
  return 0;
}

/// The `subsonic-response` envelope, or [Failure.format] when the
/// body is not the documented shape. A `failed` status is mapped by
/// Subsonic error code (40/50 = credential problems → access).
Map<String, dynamic> _envelope(Object? body) {
  if (body is! Map) throw Failure.format;
  final result = body['subsonic-response'];
  if (result is! Map) throw Failure.format;
  final map = result.map((k, v) => MapEntry('$k', v));
  if (map['status'] == 'failed') {
    final error = map['error'];
    final code = error is Map ? _intOf(error['code']) : 0;
    throw (code == 40 || code == 50) ? Failure.access : Failure.server;
  }
  return map;
}

/// Parses a `search3.view` response body into tracks.
///
/// Pure (aside from the [Failure.format] throw on a malformed
/// envelope): rows without an `id` are skipped, durations arrive as
/// whole seconds, and both stream + cover-art URLs are baked with
/// the server's auth parameters from [config].
List<Track> parseSubsonicSearch3(Object? body, ServerConfig config) {
  final result = _envelope(body);
  final search = result['searchResult3'];
  if (search == null) return const [];
  if (search is! Map) throw Failure.format;
  final songs = search['song'];
  if (songs == null) return const [];
  if (songs is! List) throw Failure.format;
  final auth = serverAuth(config);
  final tracks = <Track>[];
  for (final row in songs.whereType<Map>()) {
    final id = row['id']?.toString().trim() ?? '';
    if (id.isEmpty) continue;
    final coverArt = row['coverArt']?.toString().trim() ?? '';
    final title = _text(row['title']);
    final artist = _text(row['artist']);
    tracks.add(
      Track(
        id: 'server:$id',
        title: title.isNotEmpty ? title : 'Unknown title',
        artist: artist.isNotEmpty ? artist : 'Unknown artist',
        album: _text(row['album']),
        genre: _text(row['genre']),
        ms: _intOf(row['duration']) * 1000,
        art: coverArt.isEmpty
            ? ''
            : serverEndpoint(config.serverUrl, 'getCoverArt.view', {
                ...auth,
                'id': coverArt,
              }),
        format: (row['suffix']?.toString().trim() ?? '').toUpperCase(),
        year: _intOf(row['year']),
        url: serverEndpoint(config.serverUrl, 'stream.view', {
          ...auth,
          'id': id,
        }),
      ),
    );
  }
  return tracks;
}

/// Raw song-row count in a `search3` body (before id filtering), for
/// page advancement. Returns 0 on any shape surprise — the parser
/// has already validated the envelope before this is consulted.
int _rawSongCount(Object? body) {
  if (body is! Map) return 0;
  final result = body['subsonic-response'];
  if (result is! Map) return 0;
  final search = result['searchResult3'];
  if (search is! Map) return 0;
  final songs = search['song'];
  return songs is List ? songs.length : 0;
}

class SubsonicClient {
  SubsonicClient(this.http);

  final Dio http;

  /// Songs matching [query] (empty query searches `*`) at [offset].
  ///
  /// `next` advances by the raw row count and `more` is
  /// `rows == 20`, the `search3` paging convention. Transport
  /// failures throw via [problem]; a `failed` Subsonic status throws
  /// [Failure.access] for credential codes, [Failure.server]
  /// otherwise.
  Future<SubsonicPage> search(
    ServerConfig config,
    String query,
    int offset,
  ) async {
    final trimmed = query.trim();
    final auth = serverAuth(config);
    Object? body;
    try {
      final response = await http.get(
        serverEndpoint(config.serverUrl, 'search3.view', {
          ...auth,
          'query': trimmed.isEmpty ? '*' : trimmed,
          'songCount': '$_pageSize',
          'songOffset': '$offset',
          'albumCount': '0',
          'artistCount': '0',
        }),
      );
      body = response.data;
    } on DioException catch (e) {
      throw problem(e);
    }
    final tracks = parseSubsonicSearch3(body, config);
    final raw = _rawSongCount(body);
    return (tracks: tracks, next: offset + raw, more: raw == _pageSize);
  }

  /// Verifies URL + credentials with `ping.view`.
  ///
  /// Returns false for an unconfigured server (empty URL/user),
  /// a malformed body, or a non-`ok` status; transport failures
  /// throw a [Failure] via [problem] so Settings can say *why*
  /// (offline vs access vs server).
  Future<bool> testConnection(ServerConfig config) async {
    if (config.serverUrl.trim().isEmpty || config.user.isEmpty) {
      return false;
    }
    final Object? body;
    try {
      final response = await http.get(
        serverEndpoint(config.serverUrl, 'ping.view', serverAuth(config)),
      );
      body = response.data;
    } on DioException catch (e) {
      throw problem(e);
    }
    if (body is! Map) return false;
    final result = body['subsonic-response'];
    return result is Map && result['status'] == 'ok';
  }
}

/// Reports a finished listen to the server via `scrobble.view`
/// (`submission=true`, `time` = epoch ms of the listen).
///
/// [serverTrackId] may carry the Sonata `server:` id prefix; it is
/// stripped defensively. True iff the envelope status is `ok`; false
/// on any failure — this never throws (best-effort by design).
Future<bool> scrobbleSubsonic(
  Dio http,
  ServerConfig cfg,
  String serverTrackId,
  int listenedAtMs,
) async {
  try {
    var id = serverTrackId.trim();
    if (id.startsWith('server:')) id = id.substring('server:'.length);
    if (id.isEmpty || cfg.serverUrl.trim().isEmpty || cfg.user.isEmpty) {
      return false;
    }
    final response = await http.get(
      serverEndpoint(cfg.serverUrl, 'scrobble.view', {
        ...serverAuth(cfg),
        'id': id,
        'time': '$listenedAtMs',
        'submission': 'true',
      }),
    );
    final body = response.data;
    if (body is! Map) return false;
    final result = body['subsonic-response'];
    return result is Map && result['status'] == 'ok';
  } catch (_) {
    return false;
  }
}
