import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:flutter/foundation.dart' show kReleaseMode, debugPrint;

import '../domain/chapters.dart';
import '../domain/track.dart';

typedef Segment = ({int start, int end, String uuid});

/// Parses a SponsorBlock skipSegments response.
List<Segment> parseSegments(dynamic json) {
  if (json is! List) return const [];
  final out = <Segment>[];
  for (final row in json.whereType<Map<String, dynamic>>()) {
    final seg = row['segment'];
    final uuid = row['UUID']?.toString() ?? '';
    if (seg is List && seg.length == 2 && uuid.isNotEmpty) {
      out.add((
        start: (((seg[0] as num?)?.toDouble() ?? 0) * 1000).round(),
        end: (((seg[1] as num?)?.toDouble() ?? 0) * 1000).round(),
        uuid: uuid,
      ));
    }
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

/// Resolves a YouTube videoId to a direct audio stream URL.
///
/// Primary path is the InnerTube player endpoint with the ANDROID_VR
/// client, which returns plain (non-ciphered) adaptive-format URLs —
/// the same approach open-source players take (Namida uses the
/// `youtipie` InnerTube client with its forked just_audio). Piped and
/// Invidious instances act as fallbacks. Resolution is cached per
/// video (stream URLs expire after a few hours).
class YoutubeStreams {
  YoutubeStreams(this.http);
  final Dio http;

  final Map<String, String> _cache = {};

  // Warm YouTube session (visitorData + cookies from a watch-page fetch).
  // Stateless player requests are bot-walled for many videos; a warmed
  // session is not. Reset and re-warm when the wall reappears.
  String? _visitorData;
  String? _sessionCookies;

  static const _apiKey = 'AIzaSyC9XL3jjL6WR8ghlx0YqKQVvGJUXhKgB4';
  static const _pipedBases = [
    'https://pipedapi.kavin.rocks',
    'https://pipedapi.adminforge.de',
    'https://pipedapi.leptons.xyz',
  ];
  static const _invidiousBases = [
    'https://yt.chocolatemoo53.com',
    'https://inv.nadeko.net',
    'https://yewtu.be',
  ];

  /// Picks the best audio format URL from an InnerTube player response:
  /// itag 251 (Opus) or 140 (AAC) preferred, then highest bitrate.
  static String? pickAudioUrl(Map<String, dynamic> playerJson) {
    // InnerTube nests formats under streamingData; Invidious puts them
    // at the top level. Accept both shapes.
    final formats =
        (playerJson['adaptiveFormats'] as List?) ??
        (playerJson['streamingData'] as Map?)?['adaptiveFormats'] as List?;
    if (formats == null) return null;
    final audios = formats
        .whereType<Map<String, dynamic>>()
        .where(
          (f) =>
              (f['mimeType'] as String? ?? '').startsWith('audio/') &&
              f['url'] is String,
        )
        .toList();
    if (audios.isEmpty) return null;
    for (final itag in [251, 140]) {
      for (final f in audios) {
        if (f['itag'] == itag) return f['url'] as String;
      }
    }
    audios.sort(
      (a, b) =>
          ((b['bitrate'] as num?) ?? 0).compareTo((a['bitrate'] as num?) ?? 0),
    );
    return audios.first['url'] as String;
  }

  static String? pickPipedAudio(Map<String, dynamic> streamsJson) {
    final audios =
        (streamsJson['audioStreams'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .where((f) => f['url'] is String)
            .toList() ??
        const [];
    if (audios.isEmpty) return null;
    audios.sort(
      (a, b) =>
          ((b['bitrate'] as num?) ?? 0).compareTo((a['bitrate'] as num?) ?? 0),
    );
    return audios.first['url'] as String;
  }

  Future<String?> resolve(String videoId) async {
    final cached = _cache[videoId];
    if (cached != null) return cached;
    final attempts = <(String, Future<String?> Function(String))>[
      ('innerTube', _innerTube),
      ('invidious', _invidious),
      ('piped', _piped),
    ];
    for (final (label, attempt) in attempts) {
      try {
        final url = await attempt(videoId);
        if (!kReleaseMode) debugPrint('YT resolve $label: $url');
        if (url != null && url.isNotEmpty) {
          _cache[videoId] = url;
          return url;
        }
      } catch (e) {
        if (!kReleaseMode) debugPrint('YT resolve $label failed: $e');
        continue;
      }
    }
    return null;
  }

  /// Picks a muxed (audio+video) MP4 format: itag 18, then 22.
  static String? pickVideoUrl(Map<String, dynamic> playerJson) {
    final formats =
        (playerJson['adaptiveFormats'] as List?) ??
        (playerJson['streamingData'] as Map?)?['adaptiveFormats'] as List?;
    if (formats == null) return null;
    final videos = formats
        .whereType<Map<String, dynamic>>()
        .where(
          (f) =>
              (f['mimeType'] as String? ?? '').startsWith('video/') &&
              f['url'] is String,
        )
        .toList();
    for (final itag in [18, 22]) {
      for (final f in videos) {
        if (f['itag'] == itag) return f['url'] as String;
      }
    }
    // No muxed format (ANDROID_VR is DASH-only): fall back to a 720p
    // MP4 video track; Watch pairs it with the resolved audio track.
    for (final itag in [136, 135]) {
      for (final f in videos) {
        if (f['itag'] == itag) return f['url'] as String;
      }
    }
    return null;
  }

  static String? pickPipedVideo(Map<String, dynamic> streamsJson) {
    final videos =
        (streamsJson['videoStreams'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .where((f) => f['url'] is String)
            .toList() ??
        const [];
    for (final itag in [18, 22]) {
      for (final f in videos) {
        if (f['itag'] == itag) return f['url'] as String;
      }
    }
    return null;
  }

  final Map<String, String> _videoCache = {};

  /// Resolves a muxed video URL for in-app Watch playback.
  Future<String?> resolveVideo(String videoId) async {
    final cached = _videoCache[videoId];
    if (cached != null) return cached;
    final data = await _player(videoId);
    final direct = data == null ? null : pickVideoUrl(data);
    if (direct != null) {
      _videoCache[videoId] = direct;
      return direct;
    }
    for (final base in _pipedBases) {
      try {
        final response = await http.get(
          '$base/streams/$videoId',
          options: Options(receiveTimeout: const Duration(seconds: 8)),
        );
        final body = response.data;
        if (body is Map<String, dynamic>) {
          final url = pickPipedVideo(body);
          if (url != null) {
            _videoCache[videoId] = url;
            return url;
          }
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  static const _vrClient = {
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

  static const _vrHeaders = {
    'User-Agent': 'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; en_US) gzip',
    'X-YouTube-Client-Name': '67',
    'X-YouTube-Client-Version': '1.65.10',
    'Origin': 'https://music.youtube.com',
    'Referer': 'https://music.youtube.com/',
  };

  static const _visionosClient = {
    'clientName': 'VISIONOS',
    'clientVersion': '1.02',
    'deviceMake': 'Apple',
    'deviceModel': 'RealityDevice17,1',
    'userAgent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    'osName': 'visionOS',
    'osVersion': '26.5.23O471',
    'hl': 'en',
    'gl': 'US',
  };

  static const _visionosHeaders = {
    'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    'X-YouTube-Client-Name': '101',
    'X-YouTube-Client-Version': '1.02',
  };

  static const _browserUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)';

  /// Songs-only filter params from ytmusicapi `get_search_params`
  /// (`EgWKAQ` + `II` for songs + `AWoMEA4QChADEAQQCRAF` for the default
  /// spelling behaviour). Verified live against music.youtube.com: with
  /// WEB_REMIX this scope returns a "Songs" shelf of
  /// `musicResponsiveListItemRenderer` rows; ANDROID_VR ignores the
  /// filter params and returns `compactVideoRenderer` videos instead,
  /// so the songs scope must go through WEB_REMIX. The WEB_REMIX probe
  /// needed no warmed session (no visitorData/cookies), so search stays
  /// unwarm like the previous implementation.
  static const _musicSongsParams = 'EgWKAQIIAWoMEA4QChADEAQQCRAF';

  /// Previous videos-filter params, kept for the fallback path below
  /// (short form; on ANDROID_VR it yields compactVideoRenderer rows).
  static const _musicVideosParams = 'EgWKAQIIAw%3D%3D';

  /// WEB_REMIX client, mirroring ytmusicapi's context: the version is
  /// `1.<yyyymmdd>.01.00` for the current UTC date.
  static Map<String, Object?> get _webRemixClient {
    final now = DateTime.now().toUtc();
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

  static const _webRemixHeaders = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:88.0) Gecko/20100101 Firefox/88.0',
    'Origin': 'https://music.youtube.com',
    'Referer': 'https://music.youtube.com/',
  };

  /// Video search through the InnerTube player API itself — no reliance
  /// on third-party Invidious/Piped instances, which frequently die.
  /// Falls back to instance search in the catalog if this fails.
  ///
  /// Primary path is the strict YouTube Music *Songs* scope (WEB_REMIX
  /// client + songs params, parsed by [parseMusicSearch]) so results
  /// are official music tracks rather than arbitrary videos (lyric
  /// videos, live rips, podcasts, compilations with spoken content).
  /// If the songs scope is unavailable or yields nothing (e.g. params
  /// rot), the previous ANDROID_VR videos-filter request runs as a
  /// fallback so search never regresses to empty when it used to work.
  /// Falls back to instance search in the catalog if this fails.
  Future<List<Track>> searchVideos(String query) async {
    final q = query.trim().isEmpty ? 'classical music' : query;
    try {
      final response = await http.post(
        'https://music.youtube.com/youtubei/v1/search?key=$_apiKey',
        options: Options(headers: _webRemixHeaders),
        data: {
          'context': {'client': _webRemixClient},
          'query': q,
          'params': _musicSongsParams,
        },
      );
      final data = response.data;
      if (data is Map<String, dynamic>) {
        final tracks = parseMusicSearch(data)
            .map(_trackFromMusicRow)
            .whereType<Track>()
            .toList();
        if (tracks.isNotEmpty) return tracks;
        if (!kReleaseMode) {
          debugPrint('YT music songs search empty; videos fallback');
        }
      }
    } catch (e) {
      if (!kReleaseMode) {
        debugPrint('YT music songs search failed; videos fallback: $e');
      }
    }
    final response = await http.post(
      'https://music.youtube.com/youtubei/v1/search?key=$_apiKey',
      options: Options(headers: _vrHeaders),
      data: {
        'context': {'client': _vrClient},
        'query': q,
        // Videos-only filter group (previous behaviour).
        'params': _musicVideosParams,
      },
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) return const [];
    return parseInnerTubeSearch(data)
        .map(Track.youtube)
        .whereType<Track>()
        .toList();
  }

  /// Builds a [Track] directly from a [parseMusicSearch] row, carrying
  /// the album and the songs-scope artwork when available. Rows with
  /// an invalid videoId are dropped (the parser already enforces this;
  /// the check is kept so Track construction stays safe on its own).
  static Track? _trackFromMusicRow(Map<String, dynamic> row) {
    final videoId = row['videoId'] as String? ?? '';
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId)) return null;
    final title = row['title'] as String? ?? '';
    final artist = row['artist'] as String? ?? '';
    final artUrl = row['artUrl'] as String? ?? '';
    return Track(
      'youtube:$videoId',
      title.isNotEmpty ? title : 'Unknown title',
      artist.isNotEmpty ? artist : 'Unknown artist',
      album: row['album'] as String? ?? '',
      ms: ((row['lengthSeconds'] as num?)?.toInt() ?? 0) * 1000,
      art: artUrl.isNotEmpty
          ? artUrl
          : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
      url: 'https://music.youtube.com/watch?v=$videoId',
      format: 'YouTube Music',
    );
  }

  /// Fetches a watch page once to establish a warmed session:
  /// visitorData (echoed in player contexts) plus response cookies.
  Future<void> _ensureSession(String videoId) async {
    if (_visitorData != null) return;
    try {
      final response = await http.get(
        'https://www.youtube.com/watch?v=$videoId',
        options: Options(
          headers: {'User-Agent': _browserUa},
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
      final html = response.data as String? ?? '';
      _visitorData = extractVisitorData(html);
      _sessionCookies = sessionCookieHeader(
        response.headers['set-cookie'] ?? const [],
      );
      if (!kReleaseMode) {
        debugPrint(
          'YT session warm visitor=${_visitorData != null} '
          'cookies=${_sessionCookies?.split(';').length ?? 0}',
        );
      }
    } catch (_) {
      // Unwarmed requests still go out (previous behaviour).
    }
  }

  void _resetSession() {
    _visitorData = null;
    _sessionCookies = null;
  }

  Future<Map<String, dynamic>?> _playerOnce(
    String videoId,
    Map<String, Object?> client,
    Map<String, String> headers,
    String host,
  ) async {
    final contextClient = <String, Object?>{...client};
    if (_visitorData != null) contextClient['visitorData'] = _visitorData;
    final requestHeaders = <String, String>{...headers};
    if (_sessionCookies != null) requestHeaders['Cookie'] = _sessionCookies!;
    try {
      final response = await http.post(
        'https://$host/youtubei/v1/player?key=$_apiKey',
        options: Options(headers: requestHeaders),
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
      final data = response.data;
      if (data is! Map<String, dynamic>) return null;
      if (!kReleaseMode) {
        debugPrint(
          'YT innerTube id=$videoId client=${client['clientName']} '
          'status=${(data['playabilityStatus'] as Map?)?['status']} '
          'reason=${(data['playabilityStatus'] as Map?)?['reason']} '
          'formats=${((data['streamingData'] as Map?)?['adaptiveFormats'] as List?)?.length}',
        );
      }
      return data;
    } catch (e) {
      if (!kReleaseMode) {
        debugPrint('YT player ${client['clientName']} failed: $e');
      }
      return null;
    }
  }

  /// Player request with client rotation and session reset:
  /// VisionOS → VR on a warmed session; if every client is bot-walled,
  /// reset the session, re-warm, and run the rotation once more.
  /// VisionOS leads because its stream URLs accept range-less GETs
  /// (ExoPlayer's first request); VR URLs require a Range header,
  /// which YouTube sources carry via the header proxy (see Conductor).
  Future<Map<String, dynamic>?> _player(String videoId) async {
    Map<String, dynamic>? last;
    for (var generation = 0; generation < 2; generation++) {
      await _ensureSession(videoId);
      for (final (client, headers, host) in [
        (_visionosClient, _visionosHeaders, 'www.youtube.com'),
        (_vrClient, _vrHeaders, 'music.youtube.com'),
      ]) {
        final data = await _playerOnce(videoId, client, headers, host);
        if (data == null) continue;
        last = data;
        final status = (data['playabilityStatus'] as Map?)?['status'];
        if (status != 'LOGIN_REQUIRED') return data;
      }
      _resetSession();
    }
    return last;
  }

  Future<String?> _innerTube(String videoId) async {
    final data = await _player(videoId);
    return data == null ? null : pickAudioUrl(data);
  }

  Future<String?> _piped(String videoId) async {
    for (final base in _pipedBases) {
      try {
        final response = await http.get(
          '$base/streams/$videoId',
          options: Options(receiveTimeout: const Duration(seconds: 8)),
        );
        final data = response.data;
        if (!kReleaseMode) {
          debugPrint(
            'YT piped $base status=${response.statusCode} '
            'audio=${(data is Map<String, dynamic> ? (data['audioStreams'] as List?)?.length : null)}',
          );
        }
        if (data is Map<String, dynamic>) {
          final url = pickPipedAudio(data);
          if (url != null) return url;
        }
      } catch (e) {
        if (!kReleaseMode) debugPrint('YT piped $base failed: $e');
        continue;
      }
    }
    return null;
  }

  Future<List<Segment>> fetchSegments(String videoId) async {
    final response = await http.get(
      'https://sponsor.ajay.app/api/skipSegments',
      queryParameters: {
        'videoId': videoId,
        'categories': jsonEncode([
          'sponsor',
          'selfpromo',
          'interaction',
          'intro',
          'outro',
          'preview',
          'hook',
          'filler',
          'music_offtopic',
        ]),
      },
      options: Options(receiveTimeout: const Duration(seconds: 8)),
    );
    return parseSegments(response.data);
  }

  Future<int?> fetchDislikes(String videoId) async {
    try {
      final response = await http.get(
        'https://returnyoutubedislikeapi.com/votes',
        queryParameters: {'videoId': videoId},
        options: Options(receiveTimeout: const Duration(seconds: 8)),
      );
      final data = response.data;
      if (data is Map<String, dynamic>) {
        return (data['dislikes'] as num?)?.toInt();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Fetches chapters written in the video description, if any.
  ///
  /// Chapters are description text, not player-response data, so this
  /// deliberately does not go through the warmed-session `_player` path:
  /// it GETs the watch page with the browser UA used by [_ensureSession]
  /// (plain response, 10 s timeout), extracts the description JSON string
  /// (see [extractVideoDescription]), and parses it with
  /// [parseChaptersFromDescription]. Best-effort: any failure (network,
  /// bot wall, no description, no chapter lines) returns `[]`.
  Future<List<Chapter>> fetchChapters(String videoId) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId)) return const [];
    try {
      final response = await http.get(
        'https://www.youtube.com/watch?v=$videoId',
        options: Options(
          headers: {'User-Agent': _browserUa},
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
      final html = response.data as String? ?? '';
      if (html.isEmpty) return const [];
      final description = extractVideoDescription(html);
      if (description == null || description.isEmpty) return const [];
      return parseChaptersFromDescription(description);
    } catch (_) {
      return const [];
    }
  }

  Future<String?> _invidious(String videoId) async {
    for (final base in _invidiousBases) {
      try {
        final response = await http.get(
          '$base/api/v1/videos/$videoId',
          queryParameters: {'fields': 'adaptiveFormats'},
          options: Options(receiveTimeout: const Duration(seconds: 8)),
        );
        final data = response.data;
        if (!kReleaseMode) {
          debugPrint(
            'YT invidious $base status=${response.statusCode} '
            'keys=${data is Map<String, dynamic> ? data.keys.take(12).join(',') : data} '
            'error=${data is Map<String, dynamic> ? data['error'] : null}',
          );
        }
        if (data is Map<String, dynamic>) {
          final url = pickAudioUrl(data);
          if (url != null) return url;
        }
      } catch (e) {
        if (!kReleaseMode) debugPrint('YT invidious $base failed: $e');
        continue;
      }
    }
    return null;
  }
}

/// Parses an InnerTube search response into Invidious-shaped rows
/// (`videoId/title/author/lengthSeconds`) that [Track.youtube] accepts.
/// Walks the renderer tree for compact/video renderer nodes.
List<Map<String, dynamic>> parseInnerTubeSearch(Map<String, dynamic> json) {
  final out = <Map<String, dynamic>>[];
  final seen = <String>{};

  void visit(dynamic node) {
    if (node is Map) {
      for (final key in const ['compactVideoRenderer', 'videoRenderer']) {
        final renderer = node[key];
        if (renderer is Map) {
          final videoId = renderer['videoId'] as String? ?? '';
          if (videoId.isNotEmpty && seen.add(videoId)) {
            out.add({
              'videoId': videoId,
              'title': _runsText(renderer['title']),
              'author': _runsText(
                renderer['shortBylineText'] ?? renderer['longBylineText'],
              ),
              'lengthSeconds': ytLengthSeconds(
                _runsText(renderer['lengthText']),
              ),
            });
          }
        }
      }
      for (final value in node.values) {
        visit(value);
      }
    } else if (node is List) {
      for (final value in node) {
        visit(value);
      }
    }
  }

  visit(json);
  return out;
}

/// Parses a YouTube Music *Songs*-scope search response (WEB_REMIX
/// client + songs filter params, see [YoutubeStreams.searchVideos])
/// into rows for direct [Track] construction:
///
/// ```json
/// {videoId, title, artist, album, lengthSeconds, artUrl, typeLabel}
/// ```
///
/// Probe evidence (live, `hl=en`, 2026-12-14):
///
/// - Songs scope: one `musicShelfRenderer` titled "Songs" whose items
///   are `musicResponsiveListItemRenderer` with `flexColumns[0]` =
///   title, `flexColumns[1]` = artist(s) ` • ` album ` • ` duration
///   (the album run links to an `MPRE…` browseId; the duration is the
///   plain final run, e.g. `4:19`), and `flexColumns[2]` = plays
///   (`1.8B plays`). `fixedColumns` is absent. The watch endpoint's
///   `musicVideoType` was `MUSIC_VIDEO_TYPE_ATV` on 20/20 items and
///   every item carried an `MPRE…` album run. No session warming was
///   needed for this request.
/// - Unfiltered search: `flexColumns[1]` starts with a plain type run
///   (`Song` / `Video` / `Podcast` / `Episode` / `Album` / `Single` /
///   `Artist` / `Playlist` / `Profile`, no navigationEndpoint,
///   followed by ` • `). `Song` items are `Song • artist` with plays
///   in `flexColumns[2]` and no album/duration run; `Video` items are
///   `Video • artist • views`; episodes are
///   `Episode • date • podcast-name`.
/// - Videos scope (WEB_REMIX): no type run, no album run:
///   `artist • views • duration`, `musicVideoType` UGC/OMV on 20/20.
///
/// Strict acceptance rule (official tracks only):
///
/// - `musicVideoType` present and != `MUSIC_VIDEO_TYPE_ATV` → drop
///   (UGC/OMV videos, podcast episodes).
/// - Type label present and != `Song` → drop (Video/Podcast/Episode/
///   Album/Single/EP/Artist/Playlist/Profile/Station).
/// - No type label → accept only with an album segment: a run whose
///   browseId starts with `MPRE` (or contains `release_detail`), or a
///   plain segment after the artist segment that is not a
///   views/year/duration segment. This keeps songs-scope rows (which
///   have no type label but always have an album) and drops
///   videos-scope / top-result rows (`artist • views • duration`).
/// - Type label `Song` → album not required (unfiltered song shape).
///
/// Duration comes from the duration run in `flexColumns[1]`; failing
/// that, a duration-shaped run in `fixedColumns` or `flexColumns[2]`
/// is used (probed search rows carry neither, so this is only a
/// robustness fallback for other shelf shapes). Items with a missing
/// or malformed videoId (not 11 chars) or an empty title are skipped.
/// Accepted rows are deduped by videoId, preserving order.
List<Map<String, dynamic>> parseMusicSearch(Map<String, dynamic> json) {
  final out = <Map<String, dynamic>>[];
  final seen = <String>{};

  void visit(dynamic node) {
    if (node is Map) {
      final renderer = node['musicResponsiveListItemRenderer'];
      if (renderer is Map) {
        final row = _musicSearchRow(renderer);
        if (row != null && seen.add(row['videoId'] as String)) {
          out.add(row);
        }
      }
      for (final value in node.values) {
        visit(value);
      }
    } else if (node is List) {
      for (final value in node) {
        visit(value);
      }
    }
  }

  visit(json);
  return out;
}

/// Type labels seen as the first plain run of `flexColumns[1]` in
/// unfiltered WEB_REMIX search results (see [parseMusicSearch]).
const _musicTypeLabels = {
  'Song',
  'Video',
  'Podcast',
  'Episode',
  'Album',
  'Single',
  'EP',
  'Artist',
  'Playlist',
  'Profile',
  'Station',
};

final _musicDurationRe = RegExp(r'^(\d+:)*\d+:\d+$');
final _musicViewsRe = RegExp(
  r'^[\d.,]+[KMB]?\s+(views|plays)$',
  caseSensitive: false,
);
final _musicYearRe = RegExp(r'^\d{4}$');
final _musicVideoIdRe = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// Walks nested maps/lists along [path]; null when any step is absent.
dynamic _dynamicAt(dynamic node, List<Object> path) {
  var current = node;
  for (final key in path) {
    if (current is Map) {
      current = current[key];
    } else if (current is List &&
        key is int &&
        key >= 0 &&
        key < current.length) {
      current = current[key];
    } else {
      return null;
    }
    if (current == null) return null;
  }
  return current;
}

/// Runs of `flexColumns[index]` / `fixedColumns[index]` of a
/// `musicResponsiveListItemRenderer`, or empty when absent.
List<dynamic> _musicColumnRuns(dynamic renderer, String kind, int index) {
  if (renderer is! Map) return const [];
  final columns = renderer[kind];
  if (columns is! List || index < 0 || index >= columns.length) {
    return const [];
  }
  final innerKey = kind == 'flexColumns'
      ? 'musicResponsiveListItemFlexColumnRenderer'
      : 'musicResponsiveListItemFixedColumnRenderer';
  final runs = _dynamicAt(columns[index], [innerKey, 'text', 'runs']);
  return runs is List ? runs : const [];
}

String _musicRunText(dynamic run) =>
    run is Map ? (run['text'] as String? ?? '') : '';

String? _musicRunBrowseId(dynamic run) {
  final browseId = _dynamicAt(run, [
    'navigationEndpoint',
    'browseEndpoint',
    'browseId',
  ]);
  return browseId is String ? browseId : null;
}

bool _musicRunHasNavigation(dynamic run) =>
    run is Map && run['navigationEndpoint'] is Map;

/// The `watchEndpoint` map of a list item: the thumbnail overlay play
/// button, then the item navigation endpoint, then the title run.
Map? _musicWatchEndpoint(dynamic renderer) {
  final paths = <List<Object>>[
    [
      'overlay',
      'musicItemThumbnailOverlayRenderer',
      'content',
      'musicPlayButtonRenderer',
      'playNavigationEndpoint',
      'watchEndpoint',
    ],
    ['navigationEndpoint', 'watchEndpoint'],
  ];
  for (final path in paths) {
    final watch = _dynamicAt(renderer, path);
    if (watch is Map) return watch;
  }
  for (final run in _musicColumnRuns(renderer, 'flexColumns', 0)) {
    final watch = _dynamicAt(run, ['navigationEndpoint', 'watchEndpoint']);
    if (watch is Map) return watch;
  }
  return null;
}

/// Splits runs into segments on ` • ` separator runs; empty segments
/// are dropped. Joiners inside a segment (` & `, `, `) stay as text.
List<List<dynamic>> _musicSegments(List<dynamic> runs) {
  final segments = <List<dynamic>>[];
  var current = <dynamic>[];
  for (final run in runs) {
    if (_musicRunText(run).trim() == '•') {
      if (current.isNotEmpty) segments.add(current);
      current = <dynamic>[];
    } else {
      current.add(run);
    }
  }
  if (current.isNotEmpty) segments.add(current);
  return segments
      .where((s) => s.map(_musicRunText).join().trim().isNotEmpty)
      .toList();
}

String _musicSegmentText(List<dynamic> segment) =>
    segment.map(_musicRunText).join().trim();

/// An album segment links to an album/release browseId (ytmusicapi
/// classifies album runs the same way in `parse_song_run`).
bool _musicSegmentIsAlbum(List<dynamic> segment) => segment.any((run) {
  final browseId = _musicRunBrowseId(run);
  return browseId != null &&
      (browseId.startsWith('MPRE') || browseId.contains('release_detail'));
});

bool _musicIsDurationText(String text) =>
    _musicDurationRe.hasMatch(text.trim());

bool _musicIsViewsOrYearText(String text) {
  final trimmed = text.trim();
  return _musicYearRe.hasMatch(trimmed) || _musicViewsRe.hasMatch(trimmed);
}

/// Largest thumbnail URL of `thumbnail.musicThumbnailRenderer...`, or
/// empty when the item carries no thumbnails.
String _musicArtUrl(dynamic renderer) {
  final thumbnails = _dynamicAt(renderer, [
    'thumbnail',
    'musicThumbnailRenderer',
    'thumbnail',
    'thumbnails',
  ]);
  if (thumbnails is! List) return '';
  var best = '';
  var bestWidth = -1;
  for (final thumb in thumbnails) {
    if (thumb is! Map || thumb['url'] is! String) continue;
    final width = (thumb['width'] as num?)?.toInt() ?? 0;
    if (best.isEmpty || width >= bestWidth) {
      best = thumb['url'] as String;
      bestWidth = width;
    }
  }
  return best;
}

/// One strict song row from a `musicResponsiveListItemRenderer`, or
/// null when the item is not an acceptable official song (see the
/// acceptance rule on [parseMusicSearch]).
Map<String, dynamic>? _musicSearchRow(dynamic renderer) {
  if (renderer is! Map) return null;
  final title = _musicColumnRuns(
    renderer,
    'flexColumns',
    0,
  ).map(_musicRunText).join().trim();
  if (title.isEmpty) return null;

  final watch = _musicWatchEndpoint(renderer);
  final videoId = (watch?['videoId'] as String?) ?? '';
  if (!_musicVideoIdRe.hasMatch(videoId)) return null;

  final videoType = _dynamicAt(watch, [
    'watchEndpointMusicSupportedConfigs',
    'watchEndpointMusicConfig',
    'musicVideoType',
  ]);
  if (videoType is String &&
      videoType.isNotEmpty &&
      videoType != 'MUSIC_VIDEO_TYPE_ATV') {
    return null;
  }

  var segments = _musicSegments(_musicColumnRuns(renderer, 'flexColumns', 1));
  var typeLabel = '';
  if (segments.length > 1) {
    final first = segments.first;
    final firstText = _musicSegmentText(first);
    if (first.length == 1 &&
        !_musicRunHasNavigation(first.first) &&
        _musicTypeLabels.contains(firstText)) {
      typeLabel = firstText;
      segments = segments.sublist(1);
    }
  }
  if (typeLabel.isNotEmpty && typeLabel != 'Song') return null;

  var artist = '';
  var album = '';
  var albumSegment = false;
  var lengthSeconds = 0;
  for (final segment in segments) {
    final text = _musicSegmentText(segment);
    if (text.isEmpty) continue;
    if (_musicSegmentIsAlbum(segment)) {
      albumSegment = true;
      if (album.isEmpty) album = text;
    } else if (_musicIsDurationText(text)) {
      if (lengthSeconds == 0) lengthSeconds = ytLengthSeconds(text);
    } else if (_musicIsViewsOrYearText(text)) {
      continue;
    } else if (artist.isNotEmpty && album.isEmpty) {
      // Plain-text album segment after the artist segment (songs-scope
      // album runs without an MPRE browse link).
      album = text;
      albumSegment = true;
    } else if (artist.isEmpty) {
      artist = text;
    }
  }
  if (typeLabel.isEmpty && !albumSegment) return null;

  if (lengthSeconds == 0) {
    // Fallback duration sources for shelf shapes outside the probed
    // search response (plays runs in flexColumns[2] never match).
    final fallbackRuns = <List<dynamic>>[
      _musicColumnRuns(renderer, 'fixedColumns', 0),
      _musicColumnRuns(renderer, 'fixedColumns', 1),
      _musicColumnRuns(renderer, 'flexColumns', 2),
    ];
    for (final runs in fallbackRuns) {
      for (final run in runs) {
        final text = _musicRunText(run).trim();
        if (_musicIsDurationText(text)) {
          lengthSeconds = ytLengthSeconds(text);
          break;
        }
      }
      if (lengthSeconds > 0) break;
    }
  }

  return {
    'videoId': videoId,
    'title': title,
    'artist': artist,
    'album': album,
    'lengthSeconds': lengthSeconds,
    'artUrl': _musicArtUrl(renderer),
    'typeLabel': typeLabel,
  };
}

String _runsText(dynamic node) {
  if (node is String) return node;
  if (node is Map) {
    final simple = node['simpleText'];
    if (simple is String) return simple;
    final runs = node['runs'];
    if (runs is List) {
      return runs
          .whereType<Map>()
          .map((r) => r['text'] as String? ?? '')
          .join();
    }
  }
  return '';
}

/// Parses a YouTube length label (`4:11:04`, `12:34`) to seconds.
int ytLengthSeconds(String label) {
  var total = 0;
  for (final part in label.trim().split(':')) {
    final value = int.tryParse(part.trim());
    if (value == null) return 0;
    total = total * 60 + value;
  }
  return total;
}

/// Extracts the visitorData token from a watch/embed page HTML.
String? extractVisitorData(String html) =>
    RegExp(r'"visitorData":"([^"]+)"').firstMatch(html)?.group(1);

/// Extracts the full video description text from watch-page HTML.
///
/// Two JSON-embedded shapes are probed, in order:
///
///  * `"shortDescription":"..."` (the `videoDetails` field, the complete
///    authored description), and
///  * `"description":{"simpleText":"..."}` (the description renderer's
///    plain-text form).
///
/// Values are JSON string content (escape sequences still encoded); the
/// capture pattern honours `\"`/`\\` pairs so escaped quotes do not end the
/// match early, and the result is unescaped via [jsonDecode] with a manual
/// single-pass fallback. The first non-empty match wins; pages carrying
/// only the runs-form description (`"description":{"runs":[...]}`) or no
/// description at all yield null. Shape variance is the known risk here:
/// the watch page ships several description copies and a future layout can
/// drop or truncate either field, in which case callers get no chapters
/// (best-effort by design).
String? extractVideoDescription(String html) {
  final patterns = [
    RegExp(r'"shortDescription"\s*:\s*"((?:\\.|[^"\\])*)"'),
    RegExp(r'"description"\s*:\s*\{\s*"simpleText"\s*:\s*"((?:\\.|[^"\\])*)"'),
  ];
  for (final pattern in patterns) {
    for (final match in pattern.allMatches(html)) {
      final decoded = _decodeJsonStringContent(match.group(1)!);
      if (decoded != null && decoded.trim().isNotEmpty) return decoded;
    }
  }
  return null;
}

/// Decodes JSON string content (the inside of a `"..."` literal) back to
/// the authored text. Falls back to a single-pass escape expansion when
/// [jsonDecode] rejects the content (e.g. a truncated capture).
String? _decodeJsonStringContent(String content) {
  try {
    final decoded = jsonDecode('"$content"');
    return decoded is String ? decoded : null;
  } catch (_) {
    try {
      return content.replaceAllMapped(
        RegExp(r'\\(u[0-9a-fA-F]{4}|.)', dotAll: true),
        (match) {
          final escape = match.group(1)!;
          if (escape.startsWith('u')) {
            return String.fromCharCode(
              int.parse(escape.substring(1), radix: 16),
            );
          }
          return switch (escape) {
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            'b' => '\b',
            'f' => '\f',
            _ => escape,
          };
        },
      );
    } catch (_) {
      return null;
    }
  }
}

/// Builds a Cookie header value from raw Set-Cookie header strings
/// (name=value pairs only, attributes dropped).
String? sessionCookieHeader(List<String> setCookies) {
  final pairs = <String>[];
  for (final raw in setCookies) {
    final pair = raw.split(';').first.trim();
    if (pair.contains('=')) pairs.add(pair);
  }
  return pairs.isEmpty ? null : pairs.join('; ');
}
