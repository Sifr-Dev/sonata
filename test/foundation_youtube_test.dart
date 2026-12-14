import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/youtube/parsers.dart';
import 'package:sonata/data/youtube/youtube_client.dart';

void main() {
  group('pickAudioUrl', () {
    Map<String, dynamic> fmt(
      int itag,
      String url, {
      String mime = 'audio/webm',
      int bitrate = 0,
    }) => {'itag': itag, 'mimeType': mime, 'url': url, 'bitrate': bitrate};

    test('251 beats 140 even at lower bitrate', () {
      expect(
        pickAudioUrl({
          'streamingData': {
            'adaptiveFormats': [
              fmt(140, 'aac140', bitrate: 999),
              fmt(251, 'opus251', bitrate: 1),
            ],
          },
        }),
        'opus251',
      );
    });

    test('140 beats a higher-bitrate non-preferred format', () {
      expect(
        pickAudioUrl({
          'adaptiveFormats': [
            fmt(249, 'webm249', bitrate: 999),
            fmt(140, 'aac140', mime: 'audio/mp4', bitrate: 1),
          ],
        }),
        'aac140',
      );
    });

    test('falls back to highest audio bitrate', () {
      expect(
        pickAudioUrl({
          'streamingData': {
            'adaptiveFormats': [
              fmt(249, 'low', bitrate: 50),
              fmt(250, 'high', bitrate: 200),
              fmt(18, 'muxed', mime: 'video/mp4', bitrate: 9999),
            ],
          },
        }),
        'high',
      );
    });

    test('ciphered formats (no plain url) are never picked', () {
      expect(
        pickAudioUrl({
          'streamingData': {
            'adaptiveFormats': [
              {
                'itag': 251,
                'mimeType': 'audio/webm',
                'signatureCipher': 's=abc&sp=sig&url=https://x',
                'bitrate': 999,
              },
              fmt(140, 'plain140'),
            ],
          },
        }),
        'plain140',
      );
      expect(
        pickAudioUrl({
          'streamingData': {
            'adaptiveFormats': [
              {'itag': 251, 'mimeType': 'audio/webm', 'cipher': 'x'},
            ],
          },
        }),
        isNull,
      );
    });

    test('null when there is no audio at all', () {
      expect(pickAudioUrl({'streamingData': {}}), isNull);
      expect(pickAudioUrl({}), isNull);
    });
  });

  group('pickVideoUrl / piped pickers', () {
    Map<String, dynamic> fmt(
      int itag,
      String url, {
      String mime = 'video/mp4',
    }) => {'itag': itag, 'mimeType': mime, 'url': url};

    test('18 > 22 > 136 > 135, muxed formats list included', () {
      final json = {
        'streamingData': {
          'adaptiveFormats': [fmt(136, 'v136'), fmt(22, 'v22')],
          'formats': [fmt(18, 'v18')],
        },
      };
      expect(pickVideoUrl(json), 'v18');
      expect(
        pickVideoUrl({
          'streamingData': {
            'adaptiveFormats': [fmt(136, 'v136'), fmt(135, 'v135')],
          },
        }),
        'v136',
      );
      expect(
        pickVideoUrl({
          'streamingData': {
            'adaptiveFormats': [fmt(135, 'v135')],
          },
        }),
        'v135',
      );
      expect(
        pickVideoUrl({
          'streamingData': {'adaptiveFormats': []},
        }),
        isNull,
      );
    });

    test('piped pickers', () {
      expect(
        pickPipedVideo({
          'videoStreams': [fmt(22, 'p22'), fmt(18, 'p18')],
        }),
        'p18',
      );
      expect(
        pickPipedAudio({
          'audioStreams': [
            {'url': 'low', 'bitrate': 50, 'mimeType': 'audio/webm'},
            {'url': 'high', 'bitrate': 128, 'mimeType': 'audio/webm'},
            {'url': 'vid', 'bitrate': 999, 'mimeType': 'video/mp4'},
          ],
        }),
        'high',
      );
    });
  });

  group('parseMusicSearch strictness', () {
    test('keeps songs-scope + Song-labelled rows, drops the rest', () {
      final rows = parseMusicSearch(_musicSearchJson());
      expect(rows.map((r) => r['videoId']), [
        'dQw4w9WgXcQ',
        'songlabel12',
        'remixsong12',
      ]);
      final song = rows.first;
      expect(song['title'], 'Never Gonna Give You Up');
      expect(song['artist'], 'Rick Astley');
      expect(song['album'], 'Whenever You Need Somebody');
      expect(song['lengthSeconds'], 213);
      expect(song['artUrl'], 'https://img.example/l.jpg');
      expect(rows[1]['artist'], 'Rick Astley');
      expect(rows[1]['album'], '');
    });
  });

  group('parseInnerTubeSearch compat', () {
    test('compact/video renderer rows keep the legacy shape', () {
      final rows = parseInnerTubeSearch(_compactSearchJson());
      expect(rows, [
        {
          'videoId': 'dQw4w9WgXcQ',
          'title': 'Never Gonna Give You Up',
          'author': 'Rick Astley',
          'lengthSeconds': 213,
        },
        {
          'videoId': 'videoscope1',
          'title': 'Some Video',
          'author': 'Some Channel',
          'lengthSeconds': 225,
        },
      ]);
    });
  });

  group('parseSegments', () {
    test('seconds become sorted milliseconds; bad rows skipped', () {
      final segments = parseSegments([
        {
          'segment': [10.5, 20.25],
          'UUID': 'b-uuid',
        },
        {
          'segment': [1, 2],
          'UUID': 'a-uuid',
        },
        {
          'segment': [3, 4],
        }, // no UUID
        {
          'segment': [5],
          'UUID': 'short',
        },
        {
          'segment': ['x', 'y'],
          'UUID': 'non-numeric',
        },
        {
          'segment': [7, 7],
          'UUID': 'empty-range',
        },
        'not-a-map',
      ]);
      expect(segments, [
        (start: 1000, end: 2000, uuid: 'a-uuid'),
        (start: 10500, end: 20250, uuid: 'b-uuid'),
      ]);
    });

    test('non-list payloads yield nothing', () {
      expect(parseSegments({'error': 'x'}), isEmpty);
      expect(parseSegments(null), isEmpty);
    });
  });

  group('session extraction', () {
    test('extractVisitorData finds the token, tolerates spaces', () {
      expect(extractVisitorData('<html>{"visitorData":"Cgt123"}'), 'Cgt123');
      expect(extractVisitorData('"visitorData" : "spaced"'), 'spaced');
      expect(extractVisitorData('<html>nothing</html>'), isNull);
    });

    test('sessionCookieHeader keeps name=value pairs only', () {
      expect(
        sessionCookieHeader([
          'VISITOR=abc; Path=/; HttpOnly',
          'HSID=xy; Secure',
          'no-equals-here',
          'PREF=tz=0; Path=/',
        ]),
        'VISITOR=abc; HSID=xy; PREF=tz=0',
      );
      expect(sessionCookieHeader(const []), isNull);
      expect(sessionCookieHeader(['garbage']), isNull);
    });
  });

  group('chapters (local parser, merge point in parsers.dart)', () {
    test('description extraction + chapter parsing with ends', () {
      const desc = 'Live album.\n00:00 Intro\n03:45 Song\n12:00 Finale\nEnd.';
      final html = jsonEncode({'shortDescription': desc});
      expect(extractVideoDescription(html), desc);
      final chapters = parseChaptersFromDescription(desc);
      expect(chapters.map((c) => c.title), ['Intro', 'Song', 'Finale']);
      expect(chapters.map((c) => c.startMs), [0, 225000, 720000]);
      expect(chapters.map((c) => c.endMs), [225000, 720000, null]);
    });

    test('rejects first chapter after 10s and unparseable text', () {
      expect(parseChaptersFromDescription('00:30 Late\n05:00 Next'), isEmpty);
      expect(parseChaptersFromDescription('no chapters here'), isEmpty);
    });
  });

  group('YoutubeClient.resolveAudio', () {
    test('LOGIN_REQUIRED resets, rewarms once, then succeeds', () async {
      var watchCalls = 0;
      final playerClients = <String>[];
      final visitors = <Object?>[];
      final cookies = <Object?>[];
      final adapter = _FakeAdapter((options) async {
        final uri = options.uri.toString();
        if (uri.contains('/watch')) {
          watchCalls++;
          return _htmlBody(
            '{"visitorData":"VIS$watchCalls"}',
            cookies: ['VISITORCOOKIE=v$watchCalls; Path=/; HttpOnly'],
          );
        }
        if (uri.contains('/youtubei/v1/player')) {
          final client = _clientOf(options);
          playerClients.add(client);
          visitors.add(_visitorOf(options));
          cookies.add(options.headers['Cookie'] ?? options.headers['cookie']);
          if (playerClients.length <= 2) {
            return _jsonBody(_playerJson(const [], status: 'LOGIN_REQUIRED'));
          }
          return _jsonBody(
            _playerJson([
              _format(140, 'audio/mp4', 'https://audio140'),
              _format(251, 'audio/webm', 'https://audio251'),
            ]),
          );
        }
        throw StateError('unexpected $uri');
      });
      final client = YoutubeClient(_dioWith(adapter));

      final url = await client.resolveAudio('dQw4w9WgXcQ');

      expect(url, 'https://audio251');
      expect(watchCalls, 2, reason: 'initial warm + one rewarm');
      expect(playerClients, ['VISIONOS', 'ANDROID_VR', 'VISIONOS']);
      expect(visitors, ['VIS1', 'VIS1', 'VIS2']);
      expect(cookies[0], contains('VISITORCOOKIE=v1'));
      expect(cookies[2], contains('VISITORCOOKIE=v2'));
    });

    test('innertube down falls back to first Invidious instance', () async {
      final adapter = _FakeAdapter((options) async {
        final uri = options.uri.toString();
        if (uri.contains('/watch')) throw Exception('watch down');
        if (uri.contains('/youtubei/v1/player')) {
          throw Exception('player down');
        }
        if (uri.contains('yt.chocolatemoo53.com')) {
          return _jsonBody({
            'adaptiveFormats': [
              _format(251, 'audio/webm', 'https://invidious251'),
            ],
          });
        }
        throw StateError('should not reach $uri');
      });
      final client = YoutubeClient(_dioWith(adapter));

      expect(await client.resolveAudio('dQw4w9WgXcQ'), 'https://invidious251');
      final uris = adapter.requests.map((o) => o.uri.toString()).toList();
      expect(
        uris.where((u) => u.contains('/youtubei/v1/player')),
        hasLength(2),
      );
      expect(uris.where((u) => u.contains('inv.nadeko')), isEmpty);
      expect(uris.where((u) => u.contains('pipedapi')), isEmpty);
    });

    test('falls through Invidious to Piped audio', () async {
      final adapter = _FakeAdapter((options) async {
        final uri = options.uri.toString();
        if (uri.contains('/watch')) {
          return _htmlBody('{"visitorData":"VIS"}');
        }
        if (uri.contains('/youtubei/v1/player')) {
          return _jsonBody(_playerJson(const []));
        }
        if (uri.contains('/api/v1/videos/')) throw Exception('inv down');
        if (uri.contains('pipedapi.kavin.rocks')) {
          throw Exception('piped1 down');
        }
        if (uri.contains('pipedapi.adminforge.de')) {
          return _jsonBody({
            'audioStreams': [
              {'url': 'https://piped-low', 'bitrate': 50},
              {'url': 'https://piped-high', 'bitrate': 128},
            ],
          });
        }
        throw StateError('unexpected $uri');
      });
      final client = YoutubeClient(_dioWith(adapter));

      expect(await client.resolveAudio('dQw4w9WgXcQ'), 'https://piped-high');
    });

    test(
      'concurrent calls dedup to one request; TTL cache serves later',
      () async {
        var now = DateTime(2026, 1, 1, 12);
        var watchCalls = 0;
        var playerCalls = 0;
        final adapter = _FakeAdapter((options) async {
          final uri = options.uri.toString();
          if (uri.contains('/watch')) {
            watchCalls++;
            return _htmlBody('{"visitorData":"VIS"}');
          }
          if (uri.contains('/youtubei/v1/player')) {
            playerCalls++;
            await Future<void>.delayed(const Duration(milliseconds: 30));
            return _jsonBody(
              _playerJson([_format(251, 'audio/webm', 'https://audio251')]),
            );
          }
          throw StateError('unexpected $uri');
        });
        final client = YoutubeClient(_dioWith(adapter), clock: () => now);

        final first = client.resolveAudio('dQw4w9WgXcQ');
        final second = client.resolveAudio('dQw4w9WgXcQ');
        expect(identical(first, second), isTrue);
        expect(await Future.wait([first, second]), [
          'https://audio251',
          'https://audio251',
        ]);
        expect(watchCalls, 1);
        expect(playerCalls, 1);

        // Within TTL: no new requests.
        expect(await client.resolveAudio('dQw4w9WgXcQ'), 'https://audio251');
        expect(playerCalls, 1);

        // Past the 2 h TTL: resolves again.
        now = now.add(const Duration(hours: 2, minutes: 1));
        expect(await client.resolveAudio('dQw4w9WgXcQ'), 'https://audio251');
        expect(playerCalls, 2);
      },
    );
  });

  group('YoutubeClient.resolveVideo', () {
    test('innertube without video falls back to Piped 18/22', () async {
      final adapter = _FakeAdapter((options) async {
        final uri = options.uri.toString();
        if (uri.contains('/watch')) {
          return _htmlBody('{"visitorData":"VIS"}');
        }
        if (uri.contains('/youtubei/v1/player')) {
          return _jsonBody(
            _playerJson([_format(251, 'audio/webm', 'https://audio251')]),
          );
        }
        if (uri.contains('/streams/')) {
          return _jsonBody({
            'videoStreams': [
              _format(22, 'video/mp4', 'https://piped-v22'),
              _format(248, 'video/webm', 'https://piped-v248'),
            ],
          });
        }
        throw StateError('unexpected $uri');
      });
      final client = YoutubeClient(_dioWith(adapter));

      expect(await client.resolveVideo('dQw4w9WgXcQ'), 'https://piped-v22');
    });
  });

  group('YoutubeClient search', () {
    test(
      'searchSongs uses WEB_REMIX songs scope and carries album/art',
      () async {
        Map<String, dynamic>? sentBody;
        final adapter = _FakeAdapter((options) async {
          sentBody = _bodyOf(options);
          return _jsonBody(_musicSearchJson(single: true));
        });
        final client = YoutubeClient(_dioWith(adapter));

        final tracks = await client.searchSongs('never gonna');

        expect(sentBody?['params'], 'EgWKAQIIAWoMEA4QChADEAQQCRAF');
        expect(_clientNameOf(sentBody), 'WEB_REMIX');
        expect(tracks, hasLength(1));
        final track = tracks.single;
        expect(track.id, 'youtube:dQw4w9WgXcQ');
        expect(track.title, 'Never Gonna Give You Up');
        expect(track.artist, 'Rick Astley');
        expect(track.album, 'Whenever You Need Somebody');
        expect(track.ms, 213000);
        expect(track.art, 'https://img.example/l.jpg');
        expect(track.url, 'https://music.youtube.com/watch?v=dQw4w9WgXcQ');
        expect(track.format, 'YouTube');
      },
    );

    test('searchVideos uses ANDROID_VR compact rows', () async {
      Map<String, dynamic>? sentBody;
      final adapter = _FakeAdapter((options) async {
        sentBody = _bodyOf(options);
        return _jsonBody(_compactSearchJson());
      });
      final client = YoutubeClient(_dioWith(adapter));

      final tracks = await client.searchVideos('never gonna');

      expect(sentBody?['params'], 'EgWKAQIIAw%3D%3D');
      expect(_clientNameOf(sentBody), 'ANDROID_VR');
      expect(tracks.map((t) => t.id), [
        'youtube:dQw4w9WgXcQ',
        'youtube:videoscope1',
      ]);
      expect(tracks.first.artist, 'Rick Astley');
      expect(tracks.first.ms, 213000);
      expect(
        tracks.first.art,
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
      );
    });
  });

  group('YoutubeClient metadata', () {
    test('fetchSegments and fetchDislikes parse fake responses', () async {
      final adapter = _FakeAdapter((options) async {
        final uri = options.uri.toString();
        if (uri.contains('sponsor.ajay.app')) {
          return _jsonBody([
            {
              'segment': [2, 5],
              'UUID': 'seg-1',
            },
          ]);
        }
        if (uri.contains('returnyoutubedislikeapi.com')) {
          return _jsonBody({'dislikes': 1234, 'likes': 999});
        }
        throw StateError('unexpected $uri');
      });
      final client = YoutubeClient(_dioWith(adapter));

      expect(await client.fetchSegments('dQw4w9WgXcQ'), [
        (start: 2000, end: 5000, uuid: 'seg-1'),
      ]);
      expect(await client.fetchDislikes('dQw4w9WgXcQ'), 1234);
    });

    test('fetchChapters reads the watch-page description', () async {
      final html = jsonEncode({
        'shortDescription': '00:00 Intro\n03:45 Song\n12:00 Finale',
      });
      final adapter = _FakeAdapter((options) async => _htmlBody(html));
      final client = YoutubeClient(_dioWith(adapter));

      final chapters = await client.fetchChapters('dQw4w9WgXcQ');
      expect(chapters.map((c) => c.title), ['Intro', 'Song', 'Finale']);
    });
  });
}

// ---------------------------------------------------------------------------
// Fake Dio plumbing.
// ---------------------------------------------------------------------------

typedef _Handler = Future<ResponseBody> Function(RequestOptions options);

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);

  final _Handler _handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(_FakeAdapter adapter) =>
    Dio(BaseOptions())..httpClientAdapter = adapter;

ResponseBody _jsonBody(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: const {
    Headers.contentTypeHeader: ['application/json'],
  },
);

ResponseBody _htmlBody(String html, {List<String> cookies = const []}) {
  final headers = <String, List<String>>{
    Headers.contentTypeHeader: ['text/html; charset=utf-8'],
  };
  if (cookies.isNotEmpty) headers['set-cookie'] = cookies;
  return ResponseBody.fromString(html, 200, headers: headers);
}

Map<String, dynamic> _bodyOf(RequestOptions options) {
  final data = options.data;
  if (data is Map) return data.map((k, v) => MapEntry('$k', v));
  if (data is String && data.isNotEmpty) {
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map) return decoded.map((k, v) => MapEntry('$k', v));
    } catch (_) {
      // Not JSON.
    }
  }
  return const {};
}

String _clientOf(RequestOptions options) => _clientNameOf(_bodyOf(options));

String _clientNameOf(Map<String, dynamic>? body) {
  final context = body?['context'];
  if (context is Map) {
    final client = context['client'];
    if (client is Map) return client['clientName'] as String? ?? '';
  }
  return '';
}

Object? _visitorOf(RequestOptions options) {
  final context = _bodyOf(options)['context'];
  if (context is Map) {
    final client = context['client'];
    if (client is Map) return client['visitorData'];
  }
  return null;
}

Map<String, dynamic> _format(int itag, String mime, String url) => {
  'itag': itag,
  'mimeType': mime,
  'url': url,
  'bitrate': 128,
};

Map<String, dynamic> _playerJson(
  List<Map<String, dynamic>> formats, {
  String status = 'OK',
}) => {
  'playabilityStatus': {'status': status},
  'streamingData': {'adaptiveFormats': formats},
};

// ---------------------------------------------------------------------------
// Search fixtures.
// ---------------------------------------------------------------------------

Map<String, dynamic> _run(String text, {String? browseId}) {
  final run = <String, dynamic>{'text': text};
  if (browseId != null) {
    run['navigationEndpoint'] = {
      'browseEndpoint': {'browseId': browseId},
    };
  }
  return run;
}

Map<String, dynamic> _sep() => _run(' • ');

Map<String, dynamic> _musicItem({
  required String videoId,
  required String title,
  required List<Map<String, dynamic>> byline,
  String? videoType,
}) {
  final watch = <String, dynamic>{'videoId': videoId};
  if (videoType != null) {
    watch['watchEndpointMusicSupportedConfigs'] = {
      'watchEndpointMusicConfig': {'musicVideoType': videoType},
    };
  }
  Map<String, dynamic> column(List<Map<String, dynamic>> runs) => {
    'musicResponsiveListItemFlexColumnRenderer': {
      'text': {'runs': runs},
    },
  };
  return {
    'musicResponsiveListItemRenderer': {
      'flexColumns': [
        column([_run(title)]),
        column(byline),
        column([_run('1.8B plays')]),
      ],
      'navigationEndpoint': {'watchEndpoint': watch},
      'thumbnail': {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {'url': 'https://img.example/s.jpg', 'width': 60, 'height': 60},
              {'url': 'https://img.example/l.jpg', 'width': 544, 'height': 544},
            ],
          },
        },
      },
    },
  };
}

List<Map<String, dynamic>> _songByline() => [
  _run('Rick Astley', browseId: 'UCxxxxxxxx'),
  _sep(),
  _run('Whenever You Need Somebody', browseId: 'MPREb1234567890'),
  _sep(),
  _run('3:33'),
];

Map<String, dynamic> _musicSearchJson({bool single = false}) {
  final items = <dynamic>[
    // Kept: songs scope, ATV, MPRE album segment.
    _musicItem(
      videoId: 'dQw4w9WgXcQ',
      title: 'Never Gonna Give You Up',
      byline: _songByline(),
      videoType: 'MUSIC_VIDEO_TYPE_ATV',
    ),
  ];
  if (!single) {
    items.addAll([
      // Dropped: non-ATV musicVideoType.
      _musicItem(
        videoId: 'ugcvideo123',
        title: 'Fan Upload',
        byline: _songByline(),
        videoType: 'MUSIC_VIDEO_TYPE_UGC',
      ),
      // Dropped: Podcast type label.
      _musicItem(
        videoId: 'podcast1234',
        title: 'Podcast Episode',
        byline: [
          _run('Podcast'),
          _sep(),
          _run('Some Podcast', browseId: 'UCyyyyyyyy'),
          _sep(),
          _run('59:10'),
        ],
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
      ),
      // Dropped: Video type label even though ATV.
      _musicItem(
        videoId: 'videotype12',
        title: 'Music Video',
        byline: [
          _run('Video'),
          _sep(),
          _run('Rick Astley', browseId: 'UCxxxxxxxx'),
          _sep(),
          _run('1.2M views'),
        ],
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
      ),
      // Kept: Song type label, no album segment required.
      _musicItem(
        videoId: 'songlabel12',
        title: 'Typed Song',
        byline: [
          _run('Song'),
          _sep(),
          _run('Rick Astley', browseId: 'UCxxxxxxxx'),
        ],
      ),
      // Dropped: no type label and no album segment (videos scope).
      _musicItem(
        videoId: 'videoscope1',
        title: 'Scope Video',
        byline: [
          _run('Rick Astley', browseId: 'UCxxxxxxxx'),
          _sep(),
          _run('1.2M views'),
          _sep(),
          _run('3:33'),
        ],
        videoType: 'MUSIC_VIDEO_TYPE_OMV',
      ),
      // Dropped: Song-labelled compilation over the 15-minute cap.
      _musicItem(
        videoId: 'compilation',
        title: 'Top 100 Songs 2026',
        byline: [
          _run('Song'),
          _sep(),
          _run('Various Artists', browseId: 'UCzzzzzzzz'),
          _sep(),
          _run('1:02:21'),
        ],
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
      ),
      // Dropped: parenthetical "(Club Mix)" DJ-mix title.
      _musicItem(
        videoId: 'clubmix1234',
        title: 'Popular Music (Club Mix)',
        byline: [
          _run('Song'),
          _sep(),
          _run('Harem', browseId: 'UCyyyyyyyy'),
          _sep(),
          _run('Popular Music', browseId: 'MPREc1234567890'),
          _sep(),
          _run('5:43'),
        ],
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
      ),
      // Kept: "(Remix)" is a legitimate song credit, not a DJ mix.
      _musicItem(
        videoId: 'remixsong12',
        title: 'Great Song (Remix)',
        byline: [
          _run('Song'),
          _sep(),
          _run('Rick Astley', browseId: 'UCxxxxxxxx'),
          _sep(),
          _run('3:45'),
        ],
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
      ),
      // Dropped: malformed videoId.
      _musicItem(videoId: 'short', title: 'Bad Id', byline: _songByline()),
      // Dropped: duplicate of the first kept item.
      _musicItem(
        videoId: 'dQw4w9WgXcQ',
        title: 'Duplicate Entry',
        byline: _songByline(),
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
      ),
    ]);
  }
  return {
    'contents': {
      'tabbedSearchResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'musicShelfRenderer': {
                  'title': {'simpleText': 'Songs'},
                  'contents': items,
                },
              },
            },
          },
        ],
      },
    },
  };
}

Map<String, dynamic> _compactSearchJson() => {
  'contents': {
    'sectionListRenderer': {
      'contents': [
        {
          'itemSectionRenderer': {
            'contents': [
              {
                'compactVideoRenderer': {
                  'videoId': 'dQw4w9WgXcQ',
                  'title': {
                    'runs': [_run('Never Gonna Give You Up')],
                  },
                  'shortBylineText': {
                    'runs': [_run('Rick Astley')],
                  },
                  'lengthText': {'simpleText': '3:33'},
                },
              },
              {
                'compactVideoRenderer': {
                  'videoId': 'dQw4w9WgXcQ',
                  'title': {
                    'runs': [_run('Duplicate')],
                  },
                  'shortBylineText': {
                    'runs': [_run('Rick Astley')],
                  },
                  'lengthText': {'simpleText': '3:33'},
                },
              },
              {
                'videoRenderer': {
                  'videoId': 'videoscope1',
                  'title': {
                    'runs': [_run('Some Video')],
                  },
                  'longBylineText': {
                    'runs': [_run('Some Channel')],
                  },
                  'lengthText': {
                    'runs': [_run('3:45')],
                  },
                },
              },
            ],
          },
        },
      ],
    },
  },
};
