/// Jellyfin client: username/password authentication, audio-item
/// browsing, and play-state reporting against the user's own server.
///
/// Track-id mapping (see `lib/domain/track.dart`): Jellyfin tracks use
/// id `server:jellyfin:<itemId>` so `Track.source == server` (a bare
/// `jellyfin:` prefix is deliberately NOT used). The stream URL —
/// including `api_key=<token>` — is baked into [Track.url] at parse
/// time, because the audio engine cannot send the
/// `X-Emby-Authorization` header; artwork URLs carry `api_key` for
/// the same reason. Playback therefore needs no resolver round-trip.
library;

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/errors.dart';
import '../domain/track.dart';

/// App version reported to Jellyfin in the auth header (pubspec 1.0.0).
const String jellyfinClientVersion = '1.0.0';

/// Stable device id reported to the Jellyfin server.
const String jellyfinDeviceId = 'sonata-android';

/// Track-id prefix for Jellyfin items (`server:jellyfin:<itemId>`).
const String jellyfinTrackPrefix = 'server:jellyfin:';

String _trimTrailingSlashes(String value) =>
    value.trim().replaceFirst(RegExp(r'/+$'), '');

/// Connection details for a Jellyfin server, persisted in secure
/// storage by [JellyfinStore] and supplied to the catalog facade via
/// its `loadJellyfin` loader.
class JellyfinConfig {
  JellyfinConfig({
    required String serverUrl,
    this.userId = '',
    this.accessToken = '',
    this.userName = '',
  }) : serverUrl = _trimTrailingSlashes(serverUrl);

  /// Base URL with whitespace trimmed and trailing `/` removed,
  /// e.g. `http://nas:8096`.
  final String serverUrl;

  /// Authenticated user id (`User.Id`); empty before sign-in.
  final String userId;

  /// Access token returned by `AuthenticateByName`; empty pre-auth.
  final String accessToken;

  /// Display name returned by the server (`User.Name`); '' if unknown.
  final String userName;

  /// True when browse requests have somewhere to go and a token.
  bool get isConfigured =>
      serverUrl.trim().isNotEmpty && accessToken.trim().isNotEmpty;

  JellyfinConfig copyWith({
    String? serverUrl,
    String? userId,
    String? accessToken,
    String? userName,
  }) => JellyfinConfig(
    serverUrl: serverUrl ?? this.serverUrl,
    userId: userId ?? this.userId,
    accessToken: accessToken ?? this.accessToken,
    userName: userName ?? this.userName,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is JellyfinConfig &&
          other.serverUrl == serverUrl &&
          other.userId == userId &&
          other.accessToken == accessToken &&
          other.userName == userName;

  @override
  int get hashCode => Object.hash(serverUrl, userId, accessToken, userName);

  @override
  String toString() =>
      'JellyfinConfig(serverUrl: $serverUrl, userId: $userId, '
      'userName: $userName, accessToken: [redacted])';
}

/// Secure-storage persistence for [JellyfinConfig], mirroring the
/// Subsonic `ServerStore` put-or-delete convention (empty fields
/// delete their key). Read/write/delete are injectable for tests;
/// the defaults delegate to [FlutterSecureStorage].
class JellyfinStore {
  JellyfinStore({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
    Future<void> Function(String key)? delete,
  }) : _read = read ?? _defaultRead,
       _write = write ?? _defaultWrite,
       _delete = delete ?? _defaultDelete;

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String value) _write;
  final Future<void> Function(String key) _delete;

  static const String _urlKey = 'jellyfin_url';
  static const String _userIdKey = 'jellyfin_user_id';
  static const String _tokenKey = 'jellyfin_token';
  static const String _userNameKey = 'jellyfin_user_name';

  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  static Future<String?> _defaultRead(String key) => _secure.read(key: key);

  static Future<void> _defaultWrite(String key, String value) =>
      _secure.write(key: key, value: value);

  static Future<void> _defaultDelete(String key) => _secure.delete(key: key);

  /// The stored config, or null when nothing is stored (all four
  /// keys empty/absent) — the shape the catalog's `loadJellyfin`
  /// loader expects.
  Future<JellyfinConfig?> read() async {
    final serverUrl = await _read(_urlKey) ?? '';
    final userId = await _read(_userIdKey) ?? '';
    final accessToken = await _read(_tokenKey) ?? '';
    final userName = await _read(_userNameKey) ?? '';
    if (serverUrl.trim().isEmpty &&
        userId.trim().isEmpty &&
        accessToken.trim().isEmpty &&
        userName.trim().isEmpty) {
      return null;
    }
    return JellyfinConfig(
      serverUrl: serverUrl,
      userId: userId,
      accessToken: accessToken,
      userName: userName,
    );
  }

  /// Persists [config]; empty fields delete their key.
  Future<void> put(JellyfinConfig config) async {
    Future<void> putOrDelete(String key, String value) =>
        value.isEmpty ? _delete(key) : _write(key, value);
    await putOrDelete(_urlKey, config.serverUrl);
    await putOrDelete(_userIdKey, config.userId.trim());
    await putOrDelete(_tokenKey, config.accessToken);
    await putOrDelete(_userNameKey, config.userName.trim());
  }

  /// Removes every Jellyfin key (disconnect).
  Future<void> clear() async {
    await _delete(_urlKey);
    await _delete(_userIdKey);
    await _delete(_tokenKey);
    await _delete(_userNameKey);
  }
}

/// `X-Emby-Authorization` header value. The `Token` segment is
/// omitted while [accessToken] is empty (the pre-auth state).
String jellyfinAuthHeader(String accessToken) {
  final token = accessToken.trim().isEmpty
      ? ''
      : ', Token="${accessToken.trim()}"';
  return 'MediaBrowser Client="Sonata", Device="Sonata", '
      'DeviceId="$jellyfinDeviceId", Version="$jellyfinClientVersion"$token';
}

/// Headers for an authenticated (or pre-auth, when [accessToken]
/// is empty) Jellyfin request.
Map<String, String> jellyfinAuthHeaders(String accessToken) => {
  'X-Emby-Authorization': jellyfinAuthHeader(accessToken),
};

/// Full in-app track id for a Jellyfin [itemId],
/// e.g. `server:jellyfin:abc123`.
String jellyfinTrackId(String itemId) => '$jellyfinTrackPrefix$itemId';

/// The raw Jellyfin item id carried by [trackOrId] — a [Track] or a
/// bare track-id string — or null for any non-Jellyfin track.
String? jellyfinItemIdOf(Object? trackOrId) {
  final id = switch (trackOrId) {
    Track t => t.id,
    String s => s,
    _ => '',
  };
  if (!id.startsWith(jellyfinTrackPrefix)) return null;
  final itemId = id.substring(jellyfinTrackPrefix.length);
  return itemId.isEmpty ? null : itemId;
}

/// Whether [trackOrId] (a [Track] or track-id string) denotes a
/// Jellyfin item (`server:jellyfin:<itemId>`).
bool isJellyfinTrack(Object? trackOrId) => jellyfinItemIdOf(trackOrId) != null;

/// Direct-play stream URL for [itemId] with the token as `api_key`
/// (the engine cannot send the auth header).
String jellyfinStreamUrl(JellyfinConfig config, String itemId) =>
    '${config.serverUrl}/Audio/${Uri.encodeComponent(itemId)}/stream'
    '?api_key=${Uri.encodeQueryComponent(config.accessToken)}&container=mp3';

/// Cover-art URL for item/album [artId] carrying image [tag]
/// (`api_key` included — image widgets cannot send the auth header).
String jellyfinArtUrl(JellyfinConfig config, String artId, String tag) =>
    '${config.serverUrl}/Items/${Uri.encodeComponent(artId)}'
    '/Images/Primary?tag=${Uri.encodeQueryComponent(tag)}'
    '&maxWidth=512&api_key=${Uri.encodeQueryComponent(config.accessToken)}';

String _text(Object? value) => value?.toString().trim() ?? '';

int _intOf(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    return parsed?.round() ?? 0;
  }
  return 0;
}

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return value
      .map((e) => _text(e))
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return value.cast<String, dynamic>();
  return null;
}

/// Parses an `AuthenticateByName` response
/// (`{AccessToken, User: {Id, Name}}`) into a ready-to-store config
/// for [serverUrl]. Throws [Failure.format] on a malformed body.
JellyfinConfig parseJellyfinAuth(Object? json, String serverUrl) {
  final body = _asMap(json);
  final token = _text(body?['AccessToken']);
  final user = _asMap(body?['User']);
  final userId = _text(user?['Id']);
  if (body == null || token.isEmpty || userId.isEmpty) {
    throw Failure.format;
  }
  return JellyfinConfig(
    serverUrl: serverUrl,
    userId: userId,
    accessToken: token,
    userName: _text(user?['Name']),
  );
}

/// Parses a `/Items` response (`{Items: [...]}`) into tracks. Stream
/// and artwork URLs are baked in from [config] at parse time (see
/// the library doc). Throws [Failure.format] on a malformed body;
/// items without an `Id` are skipped.
///
/// Artist resolution: `Artists` (string list) → `ArtistItems[].Name`
/// → `AlbumArtist` → `'Unknown artist'`. Artwork: the item's own
/// `ImageTags.Primary` (art id = item id) wins, else
/// `AlbumPrimaryImageTag` (art id = `AlbumId`); tag and id always
/// come from the same source so the image request cannot 404 on a
/// mismatched pair.
List<Track> parseJellyfinItems(Object? json, JellyfinConfig config) {
  final body = _asMap(json);
  final items = body?['Items'];
  if (body == null || items is! List) throw Failure.format;

  final tracks = <Track>[];
  for (final row in items.whereType<Map>()) {
    final item = row.cast<String, dynamic>();
    final itemId = _text(item['Id']);
    if (itemId.isEmpty) continue;

    var artist = _stringList(item['Artists']).join(', ');
    if (artist.isEmpty) {
      final artistItems = item['ArtistItems'];
      if (artistItems is List) {
        artist = artistItems
            .whereType<Map>()
            .map((a) => _text(a['Name']))
            .where((s) => s.isNotEmpty)
            .join(', ');
      }
    }
    final albumArtist = _text(item['AlbumArtist']);
    if (artist.isEmpty) artist = albumArtist;
    if (artist.isEmpty) artist = 'Unknown artist';
    final title = _text(item['Name']);

    final ownTag = _text(_asMap(item['ImageTags'])?['Primary']);
    final albumTag = _text(item['AlbumPrimaryImageTag']);
    final albumId = _text(item['AlbumId']);
    final String art;
    if (ownTag.isNotEmpty) {
      art = jellyfinArtUrl(config, itemId, ownTag);
    } else if (albumTag.isNotEmpty) {
      art = jellyfinArtUrl(
        config,
        albumId.isNotEmpty ? albumId : itemId,
        albumTag,
      );
    } else {
      art = '';
    }

    var format = '';
    final mediaSources = item['MediaSources'];
    if (mediaSources is List && mediaSources.isNotEmpty) {
      format = _text(_asMap(mediaSources.first)?['Container']).toUpperCase();
    }

    tracks.add(
      Track(
        id: jellyfinTrackId(itemId),
        title: title.isNotEmpty ? title : 'Unknown title',
        artist: artist,
        album: _text(item['Album']),
        albumArtist: albumArtist,
        // RunTimeTicks are 100 ns units: ms = ticks / 10000.
        ms: _intOf(item['RunTimeTicks']) ~/ 10000,
        art: art,
        format: format,
        year: _intOf(item['ProductionYear']),
        number: _intOf(item['IndexNumber']),
        disc: _intOf(item['ParentIndexNumber']),
        genre: _stringList(item['Genres']).join(', '),
        url: jellyfinStreamUrl(config, itemId),
      ),
    );
  }
  return tracks;
}

/// Minimal Jellyfin HTTP client over a caller-supplied [Dio] (the
/// same transport the catalog uses, so tests can fake it).
/// Transport failures throw a [Failure] via [problem]; malformed
/// success bodies throw [Failure.format].
class JellyfinClient {
  JellyfinClient(this.http, this.config);

  final Dio http;
  final JellyfinConfig config;

  /// `POST /Users/AuthenticateByName` → a configured
  /// [JellyfinConfig] carrying the new access token (sent pre-auth:
  /// no `Token` segment in the header).
  Future<JellyfinConfig> authenticate(String username, String password) async {
    final Object? body;
    try {
      final response = await http.post(
        '${config.serverUrl}/Users/AuthenticateByName',
        data: {'Username': username, 'Pw': password},
        options: Options(headers: jellyfinAuthHeaders('')),
      );
      body = response.data;
    } on DioException catch (e) {
      throw problem(e);
    }
    return parseJellyfinAuth(body, config.serverUrl);
  }

  /// `GET /Items` audio browse: [query] as `SearchTerm` (omitted
  /// when blank, which lists the whole audio library), paged by
  /// [startIndex]/[limit].
  Future<List<Track>> searchItems(
    String query, {
    int startIndex = 0,
    int limit = 20,
  }) async {
    final Object? body;
    try {
      final response = await http.get(
        '${config.serverUrl}/Items',
        queryParameters: {
          'Recursive': 'true',
          'IncludeItemTypes': 'Audio',
          'EnableImages': 'true',
          'Fields': 'Genres,MediaSources',
          'StartIndex': startIndex,
          'Limit': limit,
          if (config.userId.isNotEmpty) 'UserId': config.userId,
          if (query.trim().isNotEmpty) 'SearchTerm': query.trim(),
        },
        options: Options(headers: jellyfinAuthHeaders(config.accessToken)),
      );
      body = response.data;
    } on DioException catch (e) {
      throw problem(e);
    }
    return parseJellyfinItems(body, config);
  }

  /// Reports [itemId] (a raw Jellyfin item id, or a full
  /// `server:jellyfin:<itemId>` track id) as played (`POST`) or
  /// unplayed (`DELETE`) on
  /// `/Users/<userId>/PlayedItems/<itemId>`. Best-effort: returns
  /// false instead of throwing on any failure, including an
  /// unconfigured client.
  Future<bool> playStateReport(String itemId, bool played) async {
    final rawId = jellyfinItemIdOf(itemId) ?? itemId.trim();
    if (rawId.isEmpty || config.userId.isEmpty || !config.isConfigured) {
      return false;
    }
    try {
      final url =
          '${config.serverUrl}/Users/${Uri.encodeComponent(config.userId)}'
          '/PlayedItems/${Uri.encodeComponent(rawId)}';
      final options = Options(headers: jellyfinAuthHeaders(config.accessToken));
      if (played) {
        await http.post(url, options: options);
      } else {
        await http.delete(url, options: options);
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
