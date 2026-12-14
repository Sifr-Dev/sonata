import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/youtube.dart';

// Hand-built fixtures mirroring the probed WEB_REMIX search shapes
// (2026-12-14, hl=en):
//
// - Songs scope: flexColumns[1] = artist(s) ` • ` album(MPRE…) ` • `
//   duration, flexColumns[2] = plays, musicVideoType ATV, no type run.
// - Unfiltered: flexColumns[1] starts with a plain type run
//   (Song/Video/Episode/…); Song = `Song • artist` + plays.
// - Videos scope / top result: artist ` • ` views ` • ` duration,
//   no type run, no album run, musicVideoType UGC/OMV.

Map<String, dynamic> _run(String text) => {'text': text};

Map<String, dynamic> _browseRun(String text, String browseId) => {
  'text': text,
  'navigationEndpoint': {
    'browseEndpoint': {'browseId': browseId},
  },
};

Map<String, dynamic> _watchMap(String videoId, String? videoType) => {
  'videoId': videoId,
  if (videoType != null)
    'watchEndpointMusicSupportedConfigs': {
      'watchEndpointMusicConfig': {'musicVideoType': videoType},
    },
};

Map<String, dynamic> _flex(List<Map<String, dynamic>> runs) => {
  'musicResponsiveListItemFlexColumnRenderer': {
    'text': {'runs': runs},
  },
};

Map<String, dynamic> _fixed(List<Map<String, dynamic>> runs) => {
  'musicResponsiveListItemFixedColumnRenderer': {
    'text': {'runs': runs},
  },
};

const _sep = {'text': ' • '};

/// One `musicResponsiveListItemRenderer` item. [flex1] is the full
/// flexColumns[1] run list, [flex2] the optional plays/views column,
/// [thumbs] the (url, width) thumbnails in order.
Map<String, dynamic> _item({
  required String title,
  required List<Map<String, dynamic>> flex1,
  List<Map<String, dynamic>>? flex2,
  List<Map<String, dynamic>>? fixed0,
  String? videoId,
  String? videoType,
  List<(String, int)> thumbs = const [],
}) {
  final titleRun = <String, dynamic>{'text': title};
  if (videoId != null) {
    titleRun['navigationEndpoint'] = {
      'watchEndpoint': _watchMap(videoId, videoType),
    };
  }
  return {
    if (videoId != null)
      'overlay': {
        'musicItemThumbnailOverlayRenderer': {
          'content': {
            'musicPlayButtonRenderer': {
              'playNavigationEndpoint': {
                'watchEndpoint': _watchMap(videoId, videoType),
              },
            },
          },
        },
      },
    'thumbnail': {
      'musicThumbnailRenderer': {
        'thumbnail': {
          'thumbnails': [
            for (final (url, width) in thumbs)
              {'url': url, 'width': width, 'height': width},
          ],
        },
      },
    },
    'flexColumns': [
      _flex([titleRun]),
      _flex(flex1),
      if (flex2 != null) _flex(flex2),
    ],
    if (fixed0 != null) 'fixedColumns': [_fixed(fixed0)],
  };
}

/// Songs-scope shelf of [parseMusicSearch] items inside the probed
/// tabbedSearchResultsRenderer envelope.
Map<String, dynamic> _wrap(List<Map<String, dynamic>> items) => {
  'contents': {
    'tabbedSearchResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'title': 'YT Music',
            'content': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'musicShelfRenderer': {
                      'title': {
                        'runs': [_run('Songs')],
                      },
                      'contents': [
                        for (final item in items)
                          {'musicResponsiveListItemRenderer': item},
                      ],
                    },
                  },
                ],
              },
            },
          },
        },
      ],
    },
  },
};

/// A probed songs-scope row: Oasis – Wonderwall (ATV, MPRE album).
Map<String, dynamic> _oasisSong() => _item(
  title: 'Wonderwall',
  videoId: 'hpSrLjc5SMs',
  videoType: 'MUSIC_VIDEO_TYPE_ATV',
  flex1: [
    _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
    _sep,
    _browseRun("(What's The Story) Morning Glory?", 'MPREb_PITqkpE6ExP'),
    _sep,
    _run('4:19'),
  ],
  flex2: [_run('1.8B plays')],
  thumbs: const [
    ('https://yt3.example.com/wonderwall=w60-h60', 60),
    ('https://yt3.example.com/wonderwall=w120-h120', 120),
  ],
);

void main() {
  group('parseMusicSearch strict songs parsing', () {
    test('parses a songs-scope item (artist/album/duration/art)', () {
      final rows = parseMusicSearch(_wrap([_oasisSong()]));
      expect(rows, hasLength(1));
      final row = rows.single;
      expect(row['videoId'], 'hpSrLjc5SMs');
      expect(row['title'], 'Wonderwall');
      expect(row['artist'], 'Oasis');
      expect(row['album'], "(What's The Story) Morning Glory?");
      expect(row['lengthSeconds'], 259);
      expect(row['artUrl'], 'https://yt3.example.com/wonderwall=w120-h120');
      // Songs-scope rows carry no type run; acceptance is via album.
      expect(row['typeLabel'], '');
    });

    test('joins multiple artists in the artist segment', () {
      final rows = parseMusicSearch(
        _wrap([
          _item(
            title: 'Winter Wind',
            videoId: 'eSFBU9kn1ds',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            flex1: [
              _browseRun('Maurizio Pollini', 'UCDU1kkuZqoSHYp3Lv5qx77Q'),
              _run(' & '),
              _browseRun('Frédéric Chopin', 'UCyTnUReB5s38R-ZKlb2wyVg'),
              _sep,
              _browseRun('Chopin: Etudes Opp.10 & 25', 'MPREb_MsAE5UKidlH'),
              _sep,
              _run('3:34'),
            ],
            flex2: [_run('2.8M plays')],
          ),
        ]),
      );
      expect(rows.single['artist'], 'Maurizio Pollini & Frédéric Chopin');
      expect(rows.single['album'], 'Chopin: Etudes Opp.10 & 25');
      expect(rows.single['lengthSeconds'], 214);
    });

    test('accepts an unfiltered Song-typed item without an album run', () {
      final rows = parseMusicSearch(
        _wrap([
          _item(
            title: 'Wonderwall',
            videoId: 'hpSrLjc5SMs',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            flex1: [
              _run('Song'),
              _sep,
              _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
            ],
            flex2: [_run('1.8B plays')],
          ),
        ]),
      );
      expect(rows, hasLength(1));
      expect(rows.single['typeLabel'], 'Song');
      expect(rows.single['artist'], 'Oasis');
      expect(rows.single['album'], '');
      expect(rows.single['lengthSeconds'], 0);
    });

    test('takes duration from fixedColumns when flexColumns has none', () {
      final rows = parseMusicSearch(
        _wrap([
          _item(
            title: 'Wonderwall',
            videoId: 'hpSrLjc5SMs',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            flex1: [
              _run('Song'),
              _sep,
              _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
            ],
            flex2: [_run('1.8B plays')],
            fixed0: [_run('4:19')],
          ),
        ]),
      );
      expect(rows.single['lengthSeconds'], 259);
    });

    test('drops Video/Podcast/Episode-typed items', () {
      final rows = parseMusicSearch(
        _wrap([
          _item(
            title: 'Wonderwall (Official HD Remastered Video)',
            videoId: 'vU05Eksc_iM',
            videoType: 'MUSIC_VIDEO_TYPE_OMV',
            flex1: [
              _run('Video'),
              _sep,
              _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
              _sep,
              _run('14M views'),
            ],
          ),
          _item(
            title: 'Joe Rogan Experience #2478 - Theo Von',
            videoId: 'wRJ2N8qBPs0',
            videoType: 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
            flex1: [
              _run('Episode'),
              _sep,
              _run('Apr 2'),
              _sep,
              _browseRun(
                'The Joe Rogan Experience',
                'MPSPPLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T',
              ),
            ],
          ),
          _oasisSong(),
        ]),
      );
      expect(rows.map((r) => r['videoId']), ['hpSrLjc5SMs']);
    });

    test('drops a Song-label mismatch even with an album segment', () {
      // Podcast-typed item (no watch endpoint at all in the probe).
      final rows = parseMusicSearch(
        _wrap([
          _item(
            title: 'The Joe Rogan Experience',
            flex1: [
              _run('Podcast'),
              _sep,
              _browseRun('PowerfulJRE', 'UCzQUP1qoWDoEbmsQxvdjxgQ'),
            ],
          ),
        ]),
      );
      expect(rows, isEmpty);
    });

    test('drops no-type items without an album segment', () {
      // Videos-scope / top-result shape: artist • views • duration.
      // The ATV-less variant proves the album rule alone drops it;
      // the UGC variant is also dropped by the videoType guard.
      List<Map<String, dynamic>> shape(String? vtype) => [
        _item(
          title: 'Wonderwall',
          videoId: 'Ve1EbKsNCdw',
          videoType: vtype,
          flex1: [
            _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
            _sep,
            _run('10M views'),
            _sep,
            _run('4:07'),
          ],
        ),
      ];
      expect(parseMusicSearch(_wrap(shape(null))), isEmpty);
      expect(parseMusicSearch(_wrap(shape('MUSIC_VIDEO_TYPE_UGC'))), isEmpty);
      expect(parseMusicSearch(_wrap(shape('MUSIC_VIDEO_TYPE_ATV'))), isEmpty);
    });

    test('accepts a no-type item with a plain-text album segment', () {
      final rows = parseMusicSearch(
        _wrap([
          _item(
            title: 'Wonderwall',
            videoId: 'hpSrLjc5SMs',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            flex1: [
              _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
              _sep,
              _run("(What's The Story) Morning Glory?"),
              _sep,
              _run('4:19'),
            ],
          ),
        ]),
      );
      expect(rows, hasLength(1));
      expect(rows.single['album'], "(What's The Story) Morning Glory?");
    });

    test('dedupes by videoId preserving order', () {
      final other = _item(
        title: 'Stand By Me (Acoustic)',
        videoId: 'DVZSJgtH60Y',
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
        flex1: [
          _browseRun('Liam Gallagher', 'UCwK2Grm574W1u-sBzLikldQ'),
          _sep,
          _browseRun('Acoustic Sessions', 'MPREb_EWf4lSCxSY5'),
          _sep,
          _run('4:35'),
        ],
        flex2: [_run('11M plays')],
      );
      final duplicate = _item(
        title: 'Wonderwall (duplicate must be dropped)',
        videoId: 'hpSrLjc5SMs',
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
        flex1: [
          _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
          _sep,
          _browseRun("(What's The Story) Morning Glory?", 'MPREb_X'),
          _sep,
          _run('4:19'),
        ],
      );
      final rows = parseMusicSearch(_wrap([_oasisSong(), other, duplicate]));
      expect(rows.map((r) => r['videoId']), ['hpSrLjc5SMs', 'DVZSJgtH60Y']);
      expect(rows.first['title'], 'Wonderwall');
    });

    test('skips malformed rows (missing/bad videoId, empty title)', () {
      final noVideoId = _item(
        title: 'Wonderwall',
        flex1: [
          _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
          _sep,
          _browseRun("(What's The Story) Morning Glory?", 'MPREb_PITqkpE6ExP'),
          _sep,
          _run('4:19'),
        ],
      );
      final badVideoId = _item(
        title: 'Wonderwall',
        videoId: 'bad id!',
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
        flex1: [
          _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
          _sep,
          _browseRun("(What's The Story) Morning Glory?", 'MPREb_PITqkpE6ExP'),
          _sep,
          _run('4:19'),
        ],
      );
      final emptyTitle = _item(
        title: '  ',
        videoId: 'hpSrLjc5SMs',
        videoType: 'MUSIC_VIDEO_TYPE_ATV',
        flex1: [
          _browseRun('Oasis', 'UCmMUZbaYdNH0bEd1PAlAqsA'),
          _sep,
          _browseRun("(What's The Story) Morning Glory?", 'MPREb_PITqkpE6ExP'),
          _sep,
          _run('4:19'),
        ],
      );
      final rows = parseMusicSearch(
        _wrap([noVideoId, badVideoId, emptyTitle, _oasisSong()]),
      );
      expect(rows.map((r) => r['videoId']), ['hpSrLjc5SMs']);
    });

    test('empty and non-music responses parse to []', () {
      expect(parseMusicSearch({}), isEmpty);
      expect(
        parseMusicSearch({
          'contents': {
            'tabbedSearchResultsRenderer': {'tabs': []},
          },
        }),
        isEmpty,
      );
      // ANDROID_VR shape: compactVideoRenderer only, no MRLIR rows.
      expect(
        parseMusicSearch({
          'contents': {
            'sectionListRenderer': {
              'contents': [
                {
                  'compactVideoRenderer': {'videoId': 'hpSrLjc5SMs'},
                },
              ],
            },
          },
        }),
        isEmpty,
      );
    });
  });

  group('YoutubeStreams.searchVideos songs scope + fallback', () {
    test('songs scope builds Tracks with album and largest art', () async {
      final adapter = _QueuedAdapter([
        _wrap([_oasisSong()]),
      ]);
      final dio = Dio()..httpClientAdapter = adapter;
      final tracks = await YoutubeStreams(dio).searchVideos('Oasis Wonderwall');

      expect(adapter.calls, hasLength(1));
      final data = adapter.datas.single as Map;
      final client = (data['context'] as Map)['client'] as Map;
      expect(client['clientName'], 'WEB_REMIX');
      expect(data['params'], 'EgWKAQIIAWoMEA4QChADEAQQCRAF');
      expect(data['query'], 'Oasis Wonderwall');

      expect(tracks, hasLength(1));
      final track = tracks.single;
      expect(track.id, 'youtube:hpSrLjc5SMs');
      expect(track.title, 'Wonderwall');
      expect(track.artist, 'Oasis');
      expect(track.album, "(What's The Story) Morning Glory?");
      expect(track.ms, 259000);
      expect(track.art, 'https://yt3.example.com/wonderwall=w120-h120');
      expect(track.url, 'https://music.youtube.com/watch?v=hpSrLjc5SMs');
      expect(track.format, 'YouTube Music');
    });

    test('empty songs parse falls back to the videos-filter path', () async {
      final compactFixture = {
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'itemSectionRenderer': {
                  'contents': [
                    {
                      'compactVideoRenderer': {
                        'videoId': 'ZKFwQFBwQFU',
                        'title': {
                          'runs': [_run('50 Most Famous Classical Pieces')],
                        },
                        'shortBylineText': {
                          'runs': [_run('HALIDONMUSIC')],
                        },
                        'lengthText': {
                          'runs': [_run('4:11:04')],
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
      final adapter = _QueuedAdapter([<String, dynamic>{}, compactFixture]);
      final dio = Dio()..httpClientAdapter = adapter;
      final tracks = await YoutubeStreams(dio).searchVideos('classical');

      expect(adapter.calls, hasLength(2));
      final second = adapter.datas[1] as Map;
      final client = (second['context'] as Map)['client'] as Map;
      expect(client['clientName'], 'ANDROID_VR');
      expect(second['params'], 'EgWKAQIIAw%3D%3D');

      expect(tracks, hasLength(1));
      final track = tracks.single;
      expect(track.id, 'youtube:ZKFwQFBwQFU');
      expect(track.artist, 'HALIDONMUSIC');
      expect(track.album, '');
      expect(track.ms, 15064000);
      expect(track.art, 'https://i.ytimg.com/vi/ZKFwQFBwQFU/hqdefault.jpg');
    });
  });
}

/// Serves queued JSON payloads in order and records request bodies.
class _QueuedAdapter implements HttpClientAdapter {
  _QueuedAdapter(this.payloads);

  final List<Object> payloads;
  final List<RequestOptions> calls = [];
  final List<Object?> datas = [];
  var _next = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    datas.add(options.data);
    final payload = payloads[_next++];
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}
