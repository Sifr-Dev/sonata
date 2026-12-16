/// Innertube YouTube client: warmed session, player-client rotation,
/// strict Songs search, and stream-URL resolution with instance
/// fallbacks.
///
/// Session warming: stateless player requests are bot-walled, so the
/// client first fetches a watch page once (browser UA) and replays the
/// embedded `visitorData` plus the response cookies on player calls.
/// A `LOGIN_REQUIRED` playability status resets the session and the
/// rotation re-runs after exactly one rewarm per resolve call; a
/// failed warm fetch simply proceeds unwarm.
///
/// Player rotation: VISIONOS (101) on www.youtube.com first — its
/// URLs accept range-less GETs — then ANDROID_VR (67) on
/// music.youtube.com. Audio resolution chains Innertube → Invidious →
/// Piped with a 2 h TTL cache and per-video in-flight dedup; every
/// attempt is logged (debug builds only).
///
/// `Track` construction goes through `Track.youtubeRow(...)` from
/// `lib/domain/track.dart` (named params `videoId`, `title`, `artist`,
/// `album`, `lengthSeconds`, `artUrl`). Parser rows are mapped onto
/// those params by `_trackFromRow`, which also validates the videoId
/// (the factory itself accepts any string) and applies the legacy
/// `Unknown title`/`Unknown artist` fallbacks.
///
/// MERGE POINT (chapters): `Chapter` /
/// `parseChaptersFromDescription` currently come from `parsers.dart`
/// because `lib/domain/chapters.dart` (another wave) did not exist
/// when this was written; swap that import (and the `Chapter` export
/// below) when the domain file lands.
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/track.dart';
import '../../domain/youtube_quality.dart';
import 'parsers.dart';

/// Return types of [YoutubeClient.fetchSegments] /
/// [YoutubeClient.fetchChapters], re-exported so callers importing
/// only this file can name them.
export 'parsers.dart'
    show
        Chapter,
        Segment,
        chapterIndexAt,
        kSponsorBlockCategoriesPrefsKey,
        kSponsorBlockCategoryIds,
        resolveSponsorBlockCategories;

typedef _TimedUrl = ({String url, DateTime expiresAt});

Map<String, dynamic>? _jsonMap(dynamic value) =>
    value is Map ? value.map((k, v) => MapEntry('$k', v)) : null;

class YoutubeClient {
  YoutubeClient(
    this.http, {
    DateTime Function()? clock,
    // Public param name differs from the private field by design.
    // ignore: prefer_initializing_formals
    SharedPreferences? prefs,
  }) : _now = clock ?? DateTime.now,
       // ignore: prefer_initializing_formals
       _prefs = prefs;

  final Dio http;
  final DateTime Function() _now;
  final SharedPreferences? _prefs;

  /// User streaming preferences (see `domain/youtube_quality.dart`);
  /// defaults apply when no prefs were injected (tests/desktop).
  YtAudioQuality get audioQuality =>
      YtAudioQuality.fromStored(_prefs?.getString(YtQualityKeys.audioQuality));

  YtAudioCodec get audioCodec =>
      YtAudioCodec.fromStored(_prefs?.getString(YtQualityKeys.audioCodec));

  YtArtworkQuality get artworkQuality => YtArtworkQuality.fromStored(
    _prefs?.getString(YtQualityKeys.artworkQuality),
  );

  static const _apiKey = 'AIzaSyC9XL3jjL6WR8ghlx0YqKQVvGJUXhKgB4';
  static const _attemptTimeout = Duration(seconds: 8);
  static const _urlTtl = Duration(hours: 2);

  static const _invidiousBases = [
    'https://yt.chocolatemoo53.com',
    'https://inv.nadeko.net',
    'https://yewtu.be',
  ];
  static const _pipedBases = [
    'https://pipedapi.kavin.rocks',
    'https://pipedapi.adminforge.de',
    'https://pipedapi.leptons.xyz',
  ];

  static const _browserUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)';

  /// Songs-scope filter params for WEB_REMIX (ytmusicapi shape).
  static const _songsParams = 'EgWKAQIIAWoMEA4QChADEAQQCRAF';

  /// Videos-scope filter params for ANDROID_VR (compact rows).
  static const _videosParams = 'EgWKAQIIAw%3D%3D';

  static const _visionOsContext = <String, Object?>{
    'clientName': 'VISIONOS',
    'clientVersion': '1.02',
    'deviceMake': 'Apple',
    'deviceModel': 'RealityDevice17,1',
    'userAgent':
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
        '(KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    'osName': 'visionOS',
    'osVersion': '26.5.23O471',
    'hl': 'en',
    'gl': 'US',
  };

  static const _visionOsHeaders = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
        '(KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    'X-YouTube-Client-Name': '101',
    'X-YouTube-Client-Version': '1.02',
  };

  static const _androidVrContext = <String, Object?>{
    'clientName': 'ANDROID_VR',
    'clientVersion': '1.65.10',
    'deviceMake': 'Oculus',
    'deviceModel': 'Quest 3',
    'osName': 'Android',
    'osVersion': '12L',
    'androidSdkVersion': 32,
    'hl': 'en',
    'gl': 'US',
  };

  static const _androidVrHeaders = <String, String>{
    'User-Agent':
        'com.google.android.apps.youtube.vr.oculus/1.65.10 '
        '(Linux; U; Android 12L; en_US) gzip',
    'X-YouTube-Client-Name': '67',
    'X-YouTube-Client-Version': '1.65.10',
    'Origin': 'https://music.youtube.com',
    'Referer': 'https://music.youtube.com/',
  };

  static const _webRemixHeaders = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:88.0) '
        'Gecko/20100101 Firefox/88.0',
    'Origin': 'https://music.youtube.com',
    'Referer': 'https://music.youtube.com/',
  };

  /// WEB_REMIX context; clientVersion is `1.<yyyymmdd>.01.00` (UTC day).
  Map<String, Object?> get _webRemixContext {
    final now = _now().toUtc();
    final day =
        '${now.year}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}';
    return {
      'clientName': 'WEB_REMIX',
      'clientVersion': '1.$day.01.00',
      'hl': 'en',
      'gl': 'US',
    };
  }

  // -- session warming -------------------------------------------------------

  String? _visitorData;
  String? _cookieHeader;
  Future<void>? _warming;

  void _log(String message) {
    if (!kReleaseMode) debugPrint('YT $message');
  }

  Options _options({Map<String, String>? headers}) => Options(
    headers: headers,
    sendTimeout: _attemptTimeout,
    receiveTimeout: _attemptTimeout,
  );

  Future<void> _warmSession(String videoId) async {
    if (_visitorData != null) return;
    final running = _warming;
    if (running != null) {
      await running;
      return;
    }
    final warming = _warmOnce(videoId);
    _warming = warming;
    try {
      await warming;
    } finally {
      if (identical(_warming, warming)) _warming = null;
    }
  }

  Future<void> _warmOnce(String videoId) async {
    try {
      final response = await http.get(
        'https://www.youtube.com/watch?v=$videoId',
        options: _options(headers: {'User-Agent': _browserUa})
          ..responseType = ResponseType.plain,
      );
      final html = response.data is String ? response.data as String : '';
      _visitorData = extractVisitorData(html);
      _cookieHeader = sessionCookieHeader(
        response.headers['set-cookie'] ?? const [],
      );
      _log(
        'session warm visitor=${_visitorData != null} '
        'cookies=${_cookieHeader != null}',
      );
    } catch (e) {
      _log('session warm failed, proceeding unwarm: $e');
    }
  }

  void _resetSession() {
    _visitorData = null;
    _cookieHeader = null;
  }

  // -- player with rotation + one rewarm --------------------------------------

  Future<Map<String, dynamic>?> _playerOnce(
    String videoId,
    ({Map<String, Object?> context, Map<String, String> headers, String host})
    client,
  ) async {
    final contextClient = <String, Object?>{...client.context};
    if (_visitorData != null) contextClient['visitorData'] = _visitorData;
    final headers = <String, String>{...client.headers};
    if (_cookieHeader != null) headers['Cookie'] = _cookieHeader!;
    _log(
      'player attempt client=${client.context['clientName']} '
      'host=${client.host} id=$videoId warm=${_visitorData != null}',
    );
    try {
      final response = await http.post(
        'https://${client.host}/youtubei/v1/player?key=$_apiKey',
        options: _options(headers: headers),
        data: {
          'context': {'client': contextClient},
          'videoId': videoId,
          'playbackContext': {
            'contentPlaybackContext': {'vis': 0, 'splay': false},
          },
          'racyCheckOk': true,
          'contentCheckOk': true,
        },
      );
      final data = _jsonMap(response.data);
      final status = _jsonMap(data?['playabilityStatus'])?['status'];
      _log(
        'player client=${client.context['clientName']} status=$status '
        'formats=${(_jsonMap(data?['streamingData'])?['adaptiveFormats'] as List?)?.length}',
      );
      return data;
    } catch (e) {
      _log('player client=${client.context['clientName']} failed: $e');
      return null;
    }
  }

  /// VisionOS → Android VR on the warmed session. When every client
  /// answers `LOGIN_REQUIRED`, the session is reset, re-warmed, and
  /// the rotation runs once more (one rewarm per resolve call).
  /// Transport failures alone do not trigger a rewarm.
  Future<Map<String, dynamic>?> _player(String videoId) async {
    const rotation = [
      (
        context: _visionOsContext,
        headers: _visionOsHeaders,
        host: 'www.youtube.com',
      ),
      (
        context: _androidVrContext,
        headers: _androidVrHeaders,
        host: 'music.youtube.com',
      ),
    ];
    Map<String, dynamic>? last;
    var sawLoginRequired = false;
    for (var pass = 0; pass < 2; pass++) {
      await _warmSession(videoId);
      for (final client in rotation) {
        final data = await _playerOnce(videoId, client);
        if (data == null) continue;
        last = data;
        final status = _jsonMap(data['playabilityStatus'])?['status'];
        if (status != 'LOGIN_REQUIRED') return data;
        sawLoginRequired = true;
        _log('player client=${client.context['clientName']} LOGIN_REQUIRED');
      }
      if (!sawLoginRequired || pass == 1) break;
      sawLoginRequired = false;
      _resetSession();
      _log('session reset; rewarming once');
    }
    return last;
  }

  // -- TTL cache + in-flight dedup ---------------------------------------------

  final Map<String, _TimedUrl> _audioCache = {};
  final Map<String, _TimedUrl> _videoCache = {};
  final Map<String, Future<String?>> _audioInFlight = {};
  final Map<String, Future<String?>> _videoInFlight = {};

  Future<String?> _cachedResolve(
    String videoId,
    Map<String, _TimedUrl> cache,
    Map<String, Future<String?>> inFlight,
    Future<String?> Function() chain,
  ) {
    final hit = cache[videoId];
    if (hit != null) {
      if (_now().isBefore(hit.expiresAt)) return Future.value(hit.url);
      cache.remove(videoId);
    }
    final running = inFlight[videoId];
    if (running != null) return running;
    late final Future<String?> future;
    future = chain()
        .then((url) {
          if (url != null && url.isNotEmpty) {
            cache[videoId] = (url: url, expiresAt: _now().add(_urlTtl));
          }
          return url;
        })
        .whenComplete(() {
          if (identical(inFlight[videoId], future)) inFlight.remove(videoId);
        });
    inFlight[videoId] = future;
    return future;
  }

  // -- resolution chains ---------------------------------------------------------

  /// Direct plain audio stream URL honoring the user's quality +
  /// codec preferences (itag 251/140 preferred at `best`), cached
  /// for 2 h with concurrent calls deduped per videoId+quality —
  /// the cache key includes the preferences so changing quality
  /// never serves a stale downgraded URL.
  Future<String?> resolveAudio(String videoId) {
    final quality = audioQuality;
    final codec = audioCodec;
    return _cachedResolve(
      '$videoId|${quality.name}|${codec.name}',
      _audioCache,
      _audioInFlight,
      () => _resolveAudioChain(videoId, quality: quality, codec: codec),
    );
  }

  Future<String?> _resolveAudioChain(
    String videoId, {
    required YtAudioQuality quality,
    required YtAudioCodec codec,
  }) async {
    final player = await _player(videoId);
    final innerTubeUrl = player == null
        ? null
        : pickAudioUrl(player, quality: quality, codec: codec);
    _log('resolveAudio innertube -> $innerTubeUrl');
    if (innerTubeUrl != null) return innerTubeUrl;

    for (final base in _invidiousBases) {
      try {
        final response = await http.get(
          '$base/api/v1/videos/$videoId',
          queryParameters: const {'fields': 'adaptiveFormats'},
          options: _options(),
        );
        final data = _jsonMap(response.data);
        final url = data == null
            ? null
            : pickAudioUrl(data, quality: quality, codec: codec);
        _log('resolveAudio invidious $base -> $url');
        if (url != null) return url;
      } catch (e) {
        _log('resolveAudio invidious $base failed: $e');
      }
    }

    for (final base in _pipedBases) {
      try {
        final response = await http.get(
          '$base/streams/$videoId',
          options: _options(),
        );
        final data = _jsonMap(response.data);
        final url = data == null
            ? null
            : pickPipedAudio(data, quality: quality, codec: codec);
        _log('resolveAudio piped $base -> $url');
        if (url != null) return url;
      } catch (e) {
        _log('resolveAudio piped $base failed: $e');
      }
    }
    return null;
  }

  /// Muxed (or video-only) stream URL for Watch playback: Innertube
  /// first, then Piped `videoStreams` (itag 18/22).
  Future<String?> resolveVideo(String videoId) => _cachedResolve(
    videoId,
    _videoCache,
    _videoInFlight,
    () => _resolveVideoChain(videoId),
  );

  Future<String?> _resolveVideoChain(String videoId) async {
    final player = await _player(videoId);
    final innerTubeUrl = player == null ? null : pickVideoUrl(player);
    _log('resolveVideo innertube -> $innerTubeUrl');
    if (innerTubeUrl != null) return innerTubeUrl;

    for (final base in _pipedBases) {
      try {
        final response = await http.get(
          '$base/streams/$videoId',
          options: _options(),
        );
        final data = _jsonMap(response.data);
        final url = data == null ? null : pickPipedVideo(data);
        _log('resolveVideo piped $base -> $url');
        if (url != null) return url;
      } catch (e) {
        _log('resolveVideo piped $base failed: $e');
      }
    }
    return null;
  }

  // -- search ---------------------------------------------------------------------

  /// Maps a parser row onto `Track.youtubeRow`. Songs rows carry
  /// `artist`/`album`/`artUrl`; compact-video rows carry `author`
  /// instead of `artist` and no art (the factory synthesizes the
  /// hqdefault thumbnail). Artwork is rewritten to the user's
  /// quality preference (and the synthesized fallback honors it
  /// instead of always using `hqdefault`). Invalid videoIds are
  /// dropped here because `Track.youtubeRow` itself accepts any
  /// string.
  Track? _trackFromRow(Map<String, dynamic> row) {
    final videoId = row['videoId'] is String ? row['videoId'] as String : '';
    if (!isValidVideoId(videoId)) return null;
    String text(Object? value) => value is String ? value.trim() : '';
    final title = text(row['title']);
    var artist = text(row['artist']);
    if (artist.isEmpty) artist = text(row['author']);
    final length = (row['lengthSeconds'] as num?)?.toInt() ?? 0;
    final quality = artworkQuality;
    var artUrl = rewriteYtArtworkQuality(
      text(row['artUrl'] ?? row['art']),
      quality,
    );
    if (artUrl.isEmpty) {
      artUrl = rewriteYtArtworkQuality(
        'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
        quality,
      );
    }
    return Track.youtubeRow(
      videoId: videoId,
      title: title.isNotEmpty ? title : 'Unknown title',
      artist: artist.isNotEmpty ? artist : 'Unknown artist',
      album: text(row['album']),
      lengthSeconds: length > 0 ? length : 0,
      artUrl: artUrl,
    );
  }

  /// Strict official Songs search (WEB_REMIX + songs-scope params).
  /// Rows carry album/artwork into `Track.youtubeRow`.
  Future<List<Track>> searchSongs(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    try {
      final response = await http.post(
        'https://music.youtube.com/youtubei/v1/search?key=$_apiKey',
        options: _options(headers: _webRemixHeaders),
        data: {
          'context': {'client': _webRemixContext},
          'query': q,
          'params': _songsParams,
        },
      );
      final data = _jsonMap(response.data);
      if (data == null) return const [];
      return parseMusicSearch(data)
          .map(_trackFromRow)
          .whereType<Track>()
          .toList();
    } catch (e) {
      _log('searchSongs failed: $e');
      return const [];
    }
  }

  /// General videos search (ANDROID_VR + videos params, compact
  /// renderer rows) — the fallback path when the strict Songs scope
  /// yields nothing.
  Future<List<Track>> searchVideos(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    try {
      final response = await http.post(
        'https://music.youtube.com/youtubei/v1/search?key=$_apiKey',
        options: _options(headers: _androidVrHeaders),
        data: {
          'context': {'client': _androidVrContext},
          'query': q,
          'params': _videosParams,
        },
      );
      final data = _jsonMap(response.data);
      if (data == null) return const [];
      return parseInnerTubeSearch(data)
          .map(_trackFromRow)
          .whereType<Track>()
          .toList();
    } catch (e) {
      _log('searchVideos failed: $e');
      return const [];
    }
  }

  // -- metadata ---------------------------------------------------------------------

  /// SponsorBlock skip segments (best-effort: `[]` on any failure).
  Future<List<Segment>> fetchSegments(String videoId) async {
    try {
      final response = await http.get(
        'https://sponsor.ajay.app/api/skipSegments',
        queryParameters: {
          'videoId': videoId,
          // User subset from Settings → Sound (legacy: all categories).
          'categories': jsonEncode(
            resolveSponsorBlockCategories(
              _prefs?.getString(kSponsorBlockCategoriesPrefsKey),
            ),
          ),
        },
        options: _options(),
      );
      return parseSegments(response.data);
    } catch (e) {
      _log('fetchSegments failed: $e');
      return const [];
    }
  }

  /// Absolute dislike count from ReturnYouTubeDislike (null on failure).
  Future<int?> fetchDislikes(String videoId) async {
    try {
      final response = await http.get(
        'https://returnyoutubedislikeapi.com/votes',
        queryParameters: {'videoId': videoId},
        options: _options(),
      );
      final dislikes = (_jsonMap(response.data)?['dislikes'] as num?)?.toInt();
      return dislikes?.abs();
    } catch (e) {
      _log('fetchDislikes failed: $e');
      return null;
    }
  }

  /// Chapters parsed from the watch-page description (best-effort:
  /// `[]` on any failure). Uses the local parser in `parsers.dart`
  /// until the domain chapters file lands (merge point above).
  Future<List<Chapter>> fetchChapters(String videoId) async {
    if (!isValidVideoId(videoId)) return const [];
    try {
      final response = await http.get(
        'https://www.youtube.com/watch?v=$videoId',
        options: _options(headers: {'User-Agent': _browserUa})
          ..responseType = ResponseType.plain,
      );
      final html = response.data is String ? response.data as String : '';
      final description = extractVideoDescription(html);
      if (description == null || description.isEmpty) return const [];
      return parseChaptersFromDescription(description);
    } catch (e) {
      _log('fetchChapters failed: $e');
      return const [];
    }
  }
}
