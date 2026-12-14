import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/track.dart';
import 'catalog.dart';

/// Jellyfin browse/play support (v1: browse + play only; library sync
/// into the local DB is a later wave).
///
/// ## ID / source mapping — read before changing
///
/// `Track.source` derives purely from the id prefix (`lib/domain/track.dart`)
/// and `Track.uri` for `Source.audius` *ignores* `Track.url`, building an
/// `api.audius.co` URL from `id.substring(6)`. A bare `jellyfin:<itemId>`
/// id would therefore misreport as Audius and play a garbage Audius URL —
/// setting [Track.url] to the Jellyfin stream URL would not save it.
///
/// So Jellyfin tracks use id `server:jellyfin:<itemId>`:
/// - `source == Source.server`, `uri == Uri.parse(url)`;
/// - [Track.url] carries the full Jellyfin stream URL (with `api_key`)
///   baked in at browse time, so playback is a direct URI exactly like
///   Subsonic `server:` tracks and radio tracks — the conductor's
///   `_source` uses `t.uri` and `_resolveTrack` only special-cases
///   YouTube, so no resolution step is needed;
/// - no code rebuilds a Subsonic stream URL from the id (verified:
///   only `Catalog._server` builds one, at browse time), so the
///   `jellyfin:` segment never reaches a Subsonic endpoint as a stream id.
///
/// Known v1 wart: `lib/data/scrobble.dart` treats *every*
/// `Source.server` track as Subsonic and would send `jellyfin:<id>` to
/// the Subsonic `scrobble.view` endpoint. That call is best-effort
/// (try/catch, fails soft, no crash), but it is wrong; the proper fix
/// is a dedicated `Source.jellyfin` in `track.dart` (out of scope here),
/// after which this prefix can become plain `jellyfin:<itemId>`.

/// App version reported to Jellyfin in the auth header. Mirrors
/// `pubspec.yaml` (v0.9.3); there is no package-info dependency to read
/// it from at runtime.
const jellyfinClientVersion = '0.9.3';

/// Stable device id reported to Jellyfin. A fixed id keeps the device
/// list tidy on the server; a per-install prefs UUID can replace it
/// when the settings UI lands.
const jellyfinDeviceId = 'sonata-android';

/// Track-id prefix for Jellyfin items. The leading `server:` is
/// load-bearing — see the file-level mapping note above.
const jellyfinTrackPrefix = 'server:jellyfin:';

String _trimTrailingSlash(String value) =>
    value.trim().replaceFirst(RegExp(r'/+$'), '');

/// Connection details for a Jellyfin server, stored in secure storage.
class JellyfinConfig {
  JellyfinConfig({
    required String serverUrl,
    this.userId = '',
    this.accessToken = '',
    this.userName,
  }) : serverUrl = _trimTrailingSlash(serverUrl);

  /// Base URL with any trailing `/` removed, e.g. `http://nas:8096`.
  final String serverUrl;
  final String userId;
  final String accessToken;
  final String? userName;

  /// True when browse requests have somewhere to go and a token to use.
  bool get isConfigured => serverUrl.isNotEmpty && accessToken.isNotEmpty;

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

/// Secure-storage persistence for [JellyfinConfig], mirroring
/// `ServerStore` (`lib/data/server.dart`) but with injectable
/// read/write/delete callbacks — `ServerStore` has no seam, so its
/// storage cannot be exercised in tests without a platform channel.
/// The defaults delegate to [FlutterSecureStorage] exactly like
/// `ServerStore` does.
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

  static const _urlKey = 'jellyfin_url';
  static const _userIdKey = 'jellyfin_user_id';
  static const _tokenKey = 'jellyfin_token';
  static const _userNameKey = 'jellyfin_user_name';

  static const _secure = FlutterSecureStorage();

  static Future<String?> _defaultRead(String key) => _secure.read(key: key);

  static Future<void> _defaultWrite(String key, String value) =>
      _secure.write(key: key, value: value);

  static Future<void> _defaultDelete(String key) => _secure.delete(key: key);

  Future<JellyfinConfig> read() async => JellyfinConfig(
    serverUrl: await _read(_urlKey) ?? '',
    userId: await _read(_userIdKey) ?? '',
    accessToken: await _read(_tokenKey) ?? '',
    userName: await _read(_userNameKey),
  );

  /// Persists [config]; empty fields delete their key (same
  /// put-or-delete convention as `ServerStore.put`).
  Future<void> put(JellyfinConfig config) async {
    Future<void> putOrDelete(String k, String v) =>
        v.isEmpty ? _delete(k) : _write(k, v);
    await putOrDelete(_urlKey, config.serverUrl);
    await putOrDelete(_userIdKey, config.userId.trim());
    await putOrDelete(_tokenKey, config.accessToken);
    await putOrDelete(_userNameKey, (config.userName ?? '').trim());
  }

  Future<void> clear() async {
    await _delete(_urlKey);
    await _delete(_userIdKey);
    await _delete(_tokenKey);
    await _delete(_userNameKey);
  }
}

/// Jellyfin `X-Emby-Authorization` header value. The `Token` segment is
/// omitted while [accessToken] is empty (the pre-auth state).
String jellyfinAuthHeader(
  String accessToken, {
  String deviceId = jellyfinDeviceId,
}) {
  final token = accessToken.isEmpty ? '' : ', Token="$accessToken"';
  return 'MediaBrowser Client="Sonata", Device="Sonata", '
      'DeviceId="$deviceId", Version="$jellyfinClientVersion"$token';
}

Map<String, String> jellyfinAuthHeaders(String accessToken) => {
  'X-Emby-Authorization': jellyfinAuthHeader(accessToken),
};

/// Full in-app track id for a Jellyfin [itemId], e.g.
/// `server:jellyfin:abc123`. See the mapping note at the top.
String jellyfinTrackId(String itemId) => '$jellyfinTrackPrefix$itemId';

/// The raw Jellyfin item id carried by a track id minted by
/// [jellyfinTrackId], or null for any other track.
String? jellyfinItemIdOf(String trackId) =>
    trackId.startsWith(jellyfinTrackPrefix)
    ? trackId.substring(jellyfinTrackPrefix.length)
    : null;

/// Whether [trackId] denotes a Jellyfin item.
bool isJellyfinTrack(String trackId) => jellyfinItemIdOf(trackId) != null;

/// Stream URL for [itemId]: the direct-play endpoint with the access
/// token as `api_key` (players/engine cannot send the auth header, and
/// `container=mp3` requests an mp3 rendition from the server).
String jellyfinStreamUrl(JellyfinConfig config, String itemId) =>
    '${config.serverUrl}/Audio/${Uri.encodeComponent(itemId)}/stream'
    '?api_key=${Uri.encodeQueryComponent(config.accessToken)}&container=mp3';

/// Cover-art URL for the item/album [artId] carrying image [tag].
/// `api_key` rides along because image widgets cannot send the
/// `X-Emby-Authorization` header either.
String jellyfinArtUrl(JellyfinConfig config, String artId, String tag) =>
    '${config.serverUrl}/Items/${Uri.encodeComponent(artId)}'
    '/Images/Primary?tag=${Uri.encodeQueryComponent(tag)}'
    '&maxWidth=512&api_key=${Uri.encodeQueryComponent(config.accessToken)}';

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
  final token = body?['AccessToken']?.toString() ?? '';
  final user = _asMap(body?['User']);
  final userId = user?['Id']?.toString() ?? '';
  if (body == null || token.isEmpty || userId.isEmpty) {
    throw Failure.format;
  }
  return JellyfinConfig(
    serverUrl: serverUrl,
    userId: userId,
    accessToken: token,
    userName: user?['Name']?.toString(),
  );
}

/// Parses a `/Items` response (`{Items: [...]}`) into tracks. URLs
/// (stream + art) are baked in from [config] at parse time — see the
/// mapping note at the top. Throws [Failure.format] on a malformed
/// body; items without an `Id` are skipped.
List<Track> parseJellyfinItems(Object? json, JellyfinConfig config) {
  final body = _asMap(json);
  final items = body?['Items'];
  if (body == null || items is! List) throw Failure.format;

  final tracks = <Track>[];
  for (final row in items.whereType<Map>()) {
    final item = row.cast<String, dynamic>();
    final itemId = item['Id']?.toString() ?? '';
    if (itemId.isEmpty) continue;

    var artist = '';
    final artists = item['Artists'];
    if (artists is List) {
      artist = artists
          .map((a) => a.toString().trim())
          .where((a) => a.isNotEmpty)
          .join(', ');
    }
    if (artist.isEmpty) {
      final artistItems = item['ArtistItems'];
      if (artistItems is List) {
        artist = artistItems
            .whereType<Map>()
            .map((a) => a['Name']?.toString().trim() ?? '')
            .where((a) => a.isNotEmpty)
            .join(', ');
      }
    }
    if (artist.isEmpty) artist = item['AlbumArtist']?.toString() ?? '';
    if (artist.isEmpty) artist = 'Unknown artist';

    // Prefer the item's own Primary image; fall back to the album's
    // (AlbumPrimaryImageTag + AlbumId), which is what audio items
    // normally carry. Mixing one item's id with the other's tag would
    // 404, so id and tag always come from the same source.
    final ownTag = _asMap(item['ImageTags'])?['Primary']?.toString() ?? '';
    final albumTag = item['AlbumPrimaryImageTag']?.toString() ?? '';
    final albumId = item['AlbumId']?.toString() ?? '';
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

    final genres = item['Genres'];
    final genre = genres is List
        ? genres
              .map((g) => g.toString().trim())
              .where((g) => g.isNotEmpty)
              .join(', ')
        : '';

    tracks.add(
      Track(
        jellyfinTrackId(itemId),
        item['Name']?.toString() ?? 'Unknown title',
        artist,
        album: item['Album']?.toString() ?? '',
        // RunTimeTicks are 100 ns units: ms = ticks / 10000.
        ms: ((item['RunTimeTicks'] as num?)?.toInt() ?? 0) ~/ 10000,
        art: art,
        url: jellyfinStreamUrl(config, itemId),
        year: (item['ProductionYear'] as num?)?.toInt() ?? 0,
        number: (item['IndexNumber'] as num?)?.toInt() ?? 0,
        disc: (item['ParentIndexNumber'] as num?)?.toInt() ?? 0,
        genre: genre,
        format: 'Jellyfin',
      ),
    );
  }
  return tracks;
}

/// Minimal Jellyfin HTTP client over a caller-supplied [Dio] (the same
/// instance the catalog uses, so tests can fake the transport).
class JellyfinClient {
  JellyfinClient(this.http, this.config);

  final Dio http;
  final JellyfinConfig config;

  /// `POST /Users/AuthenticateByName` → a configured [JellyfinConfig]
  /// carrying the new access token. For the settings UI (next wave);
  /// throws a typed [Failure] via the caller's `problem()` mapping on
  /// HTTP errors, [Failure.format] on a malformed success body.
  Future<JellyfinConfig> authenticate(String username, String password) async {
    final response = await http.post(
      '${config.serverUrl}/Users/AuthenticateByName',
      data: {'Username': username, 'Pw': password},
      options: Options(headers: jellyfinAuthHeaders('')),
    );
    return parseJellyfinAuth(response.data, config.serverUrl);
  }

  /// `GET /Items` audio search: [query] as `SearchTerm` (omitted when
  /// blank, which lists the whole audio library), paged by
  /// [startIndex]/[limit].
  Future<List<Track>> searchItems(
    String query, {
    int startIndex = 0,
    int limit = 20,
  }) async {
    final response = await http.get(
      '${config.serverUrl}/Items',
      queryParameters: {
        'IncludeItemTypes': 'Audio',
        'Recursive': 'true',
        'EnableImages': 'true',
        'Fields': 'Genres,MediaSources,Path',
        'StartIndex': startIndex,
        'Limit': limit,
        if (config.userId.isNotEmpty) 'UserId': config.userId,
        if (query.trim().isNotEmpty) 'SearchTerm': query.trim(),
      },
      options: Options(headers: jellyfinAuthHeaders(config.accessToken)),
    );
    return parseJellyfinItems(response.data, config);
  }

  /// Reports [trackId] (a `server:jellyfin:<itemId>` id, see
  /// [jellyfinItemIdOf]) as played (`POST`) or unplayed (`DELETE`) on
  /// `/Users/<userId>/PlayedItems/<itemId>` — scrobbling parity with
  /// the Subsonic path. Best-effort: returns false instead of throwing
  /// on any failure, including non-Jellyfin track ids.
  Future<bool> playStateReport(String trackId, bool played) async {
    final itemId = jellyfinItemIdOf(trackId);
    if (itemId == null ||
        itemId.isEmpty ||
        config.userId.isEmpty ||
        !config.isConfigured) {
      return false;
    }
    try {
      final url =
          '${config.serverUrl}/Users/${Uri.encodeComponent(config.userId)}'
          '/PlayedItems/${Uri.encodeComponent(itemId)}';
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
