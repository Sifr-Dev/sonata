import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:flutter/foundation.dart' show kReleaseMode, debugPrint;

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

  /// Video search through the InnerTube player API itself — no reliance
  /// on third-party Invidious/Piped instances, which frequently die.
  /// Falls back to instance search in the catalog if this fails.
  Future<List<Track>> searchVideos(String query) async {
    final response = await http.post(
      'https://music.youtube.com/youtubei/v1/search?key=$_apiKey',
      options: Options(headers: _vrHeaders),
      data: {
        'context': {'client': _vrClient},
        'query': query.trim().isEmpty ? 'classical music' : query,
        // Videos-only filter group.
        'params': 'EgWKAQIIAw%3D%3D',
      },
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) return const [];
    return parseInnerTubeSearch(data)
        .map(Track.youtube)
        .whereType<Track>()
        .toList();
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
