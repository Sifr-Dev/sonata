import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sonata/data/catalog.dart';
import 'package:sonata/data/library.dart';
import 'package:sonata/data/studio.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/domain/verse.dart';
import 'package:audio_service/audio_service.dart';
import 'package:sonata/audio/conductor.dart';
import 'package:sonata/data/server.dart';
import 'package:sonata/audio/eq_presets.dart';
import 'package:sonata/data/youtube.dart';
import 'package:sonata/domain/m3u.dart';
import 'package:sonata/main.dart' show guard;

Map<String, dynamic> audiusRow(String id, {Object? extra}) => <String, dynamic>{
  'id': id,
  'title': 'Track $id',
  'user': <String, dynamic>{'name': 'Artist $id'},
  'genre': 'Electronic',
  'duration': 200,
  'is_streamable': true,
  'artwork': <String, dynamic>{'480x480': 'https://example.com/$id.jpg'},
  if (extra is Map<String, dynamic>) ...extra,
};

Map<String, dynamic> deezerRow(int id) => <String, dynamic>{
  'id': id,
  'title_short': 'Track $id',
  'duration': 180,
  'preview': 'https://example.com/preview.mp3',
  'artist': <String, dynamic>{'id': 1, 'name': 'Artist'},
  'album': <String, dynamic>{
    'id': 2,
    'title': 'Album',
    'cover_medium': 'https://example.com/cover.jpg',
  },
};

class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.payload);
  final Object payload;
  Uri? lastUri;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastUri = options.uri;
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

/// Serves the two Internet Archive endpoints from canned payloads.
class _ArchiveAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final Object payload = options.path.contains('/metadata/')
        ? <String, dynamic>{
            'server': 'ia800.example.com',
            'dir': '/items/item1',
            'metadata': <String, dynamic>{
              'creator': 'Beethoven',
              'title': 'Symphony',
            },
            'files': <dynamic>[
              <String, dynamic>{'name': '01_Movement.mp3'},
              <String, dynamic>{'name': '01_Movement.L.mp3'},
              <String, dynamic>{'name': '02_Movement.flac'},
              <String, dynamic>{'name': 'notes.txt'},
            ],
          }
        : <String, dynamic>{
            'response': <String, dynamic>{
              'numFound': 1,
              'docs': <dynamic>[
                <String, dynamic>{
                  'identifier': 'item1',
                  'title': 'Beethoven Symphony',
                  'date': '2006-01-01',
                },
              ],
            },
          };
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

Track device(String id, int modified, {int year = 2020, int ms = 60000}) =>
    Track(
      'content://media/external/audio/media/$id',
      'Song $id',
      'Performer',
      album: 'Album',
      ms: ms,
      modified: modified,
      year: year,
      format: 'audio/mpeg',
    );

void main() {
  group('Track source mapping', () {
    test('audius: streamable public tracks map to a stream URI', () {
      final track = Track.audius(audiusRow('abc123'));
      expect(track, isNotNull);
      expect(track!.source, Source.audius);
      expect(track.uri.host, 'api.audius.co');
      expect(track.uri.path, contains('abc123/stream'));
      expect(track.ms, 200000);
    });

    test(
      'audius: gated, deleted, conditional and unstreamable are dropped',
      () {
        expect(
          Track.audius(audiusRow('x1', extra: {'is_stream_gated': true})),
          isNull,
        );
        expect(
          Track.audius(audiusRow('x2', extra: {'is_delete': true})),
          isNull,
        );
        expect(
          Track.audius(
            audiusRow(
              'x3',
              extra: {
                'stream_conditions': {'tip': 1},
              },
            ),
          ),
          isNull,
        );
        expect(
          Track.audius(audiusRow('x4', extra: {'is_streamable': false})),
          isNull,
        );
        expect(Track.audius(audiusRow('not an id!')), isNull);
      },
    );

    test('radio: http and dead stations are dropped', () {
      final row = <String, dynamic>{
        'stationuuid': 'u1',
        'name': '  Night FM ',
        'url_resolved': 'https://stream.example.com/live',
        'lastcheckok': 1,
        'country': 'Egypt',
        'codec': 'MP3',
      };
      final station = Track.station(row);
      expect(station!.title, 'Night FM');
      expect(station.live, isTrue);
      expect(station.ms, 0);
      expect(
        Track.station({...row, 'url_resolved': 'http://insecure.example.com'}),
        isNull,
      );
      expect(Track.station({...row, 'lastcheckok': 0}), isNull);
    });

    test('youtube results carry a resolvable video id', () {
      final track = Track.youtube({
        'videoId': 'dQw4w9WgXcQ',
        'title': 'Some Song',
        'author': 'Some Artist',
        'lengthSeconds': 200,
        'videoThumbnails': [
          {'url': '//i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'},
        ],
      });
      expect(track!.source, Source.youtube);
      expect(track.isFullLength, isTrue);
      expect(track.art, startsWith('https://'));
      expect(track.uri.host, 'music.youtube.com');
      expect(Track.youtube({'videoId': 'bad id!'}), isNull);
    });

    test('clock formats mm:ss and h:mm:ss', () {
      expect(clock(Duration.zero), '00:00');
      expect(clock(const Duration(seconds: 65)), '01:05');
      expect(
        clock(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
    });
  });

  group('YouTube session warming', () {
    test('visitorData is extracted from watch page HTML', () {
      expect(
        extractVisitorData('{"visitorData":"Cgtabc123XYZ"}'),
        'Cgtabc123XYZ',
      );
      expect(extractVisitorData('no token here'), isNull);
    });

    test('set-cookie headers collapse to a Cookie header value', () {
      expect(
        sessionCookieHeader([
          'VISITOR_INFO1_LIVE=abc; expires=Thu, 01 Jan 2026; path=/; domain=.youtube.com',
          'YSC=xyz; path=/',
          'no-equals-here',
        ]),
        'VISITOR_INFO1_LIVE=abc; YSC=xyz',
      );
      expect(sessionCookieHeader(const []), isNull);
    });
  });

  group('InnerTube search parsing', () {
    test('parses compactVideoRenderer rows into Track.youtube shape', () {
      final rows = parseInnerTubeSearch({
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
                          'runs': [
                            {
                              'text':
                                  '50 Most Famous Pieces of Classical Music',
                            },
                          ],
                        },
                        'shortBylineText': {
                          'runs': [
                            {'text': 'HALIDONMUSIC'},
                          ],
                        },
                        'lengthText': {
                          'runs': [
                            {'text': '4:11:04'},
                          ],
                        },
                      },
                    },
                    {
                      'compactVideoRenderer': {
                        'videoId': 'ZKFwQFBwQFU',
                        'title': {
                          'runs': [
                            {'text': 'duplicate must be dropped'},
                          ],
                        },
                      },
                    },
                  ],
                },
              },
            ],
          },
        },
      });
      expect(rows, hasLength(1));
      expect(rows.single['videoId'], 'ZKFwQFBwQFU');
      expect(rows.single['author'], 'HALIDONMUSIC');
      expect(rows.single['lengthSeconds'], 15064);
      final track = Track.youtube(rows.single);
      expect(track?.id, 'youtube:ZKFwQFBwQFU');
      expect(track?.ms, 15064000);
    });

    test('length labels parse to seconds', () {
      expect(ytLengthSeconds('4:11:04'), 15064);
      expect(ytLengthSeconds('12:34'), 754);
      expect(ytLengthSeconds('45'), 45);
      expect(ytLengthSeconds(''), 0);
      expect(ytLengthSeconds('LIVE'), 0);
    });
  });

  group('Smart crossfade + EQ presets + scoring', () {
    test('smart fade quantizes to whole bars when tempos align', () {
      // 120 BPM: bar = 2s. Base 3s -> ceil to 2 bars = 4s.
      expect(
        smartFadeMs(baseMs: 3000, trackMs: 200000, fromBpm: 120, toBpm: 120),
        4000,
      );
      // Half-time fold: 60 vs 120 aligns too (one 4s bar at 60 BPM).
      expect(
        smartFadeMs(baseMs: 3000, trackMs: 200000, fromBpm: 60, toBpm: 120),
        4000,
      );
    });

    test('smart fade refuses clashing or unknown tempos', () {
      expect(
        smartFadeMs(baseMs: 3000, trackMs: 200000, fromBpm: 120, toBpm: 90),
        isNull,
      );
      expect(
        smartFadeMs(baseMs: 3000, trackMs: 200000, fromBpm: 0, toBpm: 120),
        isNull,
      );
    });

    test('smart fade clamps to 2x base and 12s', () {
      final fade = smartFadeMs(
        baseMs: 11000,
        trackMs: 300000,
        fromBpm: 60,
        toBpm: 60,
      );
      expect(fade, lessThanOrEqualTo(12000));
      expect(fade, greaterThan(0));
    });

    test('preset gains map to nearest bands and clamp', () {
      final rock = eqPresets.firstWhere((p) => p.name == 'Rock');
      final gains = gainsForPreset(
        rock,
        const [31, 100, 1000, 16000],
        minDb: -15,
        maxDb: 15,
      );
      expect(gains, hasLength(4));
      expect(gains.first, 5); // 31 Hz -> first canonical band
      expect(gains.last, 5); // 16 kHz -> last canonical band
      expect(gains[2], inInclusiveRange(-15, 15));
    });

    test('offline scoring favors title/artist hits', () {
      final hit = Track('h', 'Piano Moon', 'Chopin', genre: 'Classical');
      final miss = Track('m', 'Drums', 'Someone', genre: 'Rock');
      expect(
        scoreTrack(hit, ['piano']),
        greaterThan(scoreTrack(miss, ['piano'])),
      );
    });
  });

  group('Library tools (duplicates, sort, M3U, SponsorBlock)', () {
    Track t(
      String id,
      String title,
      String artist, {
      int ms = 60000,
      int year = 2020,
      int size = 1000,
      String file = '',
    }) => Track(
      id,
      title,
      artist,
      ms: ms,
      year: year,
      size: size,
      file: file,
      folder: 'Music/',
    );

    test('duplicates group by normalized title+artist within 2s', () {
      final groups = duplicateGroups([
        t('a', 'Song (Live)', 'The Band', ms: 200000),
        t('b', 'song live', 'the band!', ms: 201500),
        t('c', 'Song (Live)', 'The Band', ms: 300000),
        t('d', 'Other', 'Someone'),
      ]);
      expect(groups, hasLength(1));
      expect(groups.single.map((e) => e.id), ['a', 'b']);
    });

    test('sortTracks orders by key', () {
      final tracks = [
        t('1', 'Beta', 'X', year: 2001),
        t('2', 'alpha', 'Y', year: 1999),
      ];
      expect(sortTracks(tracks, 'title').first.id, '2');
      expect(sortTracks(tracks, 'year').first.id, '2');
      expect(tracks.first.id, '1'); // input not mutated
    });

    test('m3u round-trips through parse with suffix matching', () {
      final library = [
        t('a', 'Alpha', 'One', file: 'alpha.mp3'),
        t('b', 'Beta', 'Two', file: 'beta.flac'),
      ];
      final text = exportM3u('Mix', library);
      expect(text, contains('#PLAYLIST:Mix'));
      final doc = parseM3u(text, library);
      expect(doc.name, 'Mix');
      expect(doc.tracks.map((e) => e.id), ['a', 'b']);
      expect(doc.unresolved, 0);
      final missing = parseM3u('#EXTM3U\nMusic/not-there.mp3\n', library);
      expect(missing.unresolved, 1);
    });

    test('sponsorblock segments parse and sort', () {
      final segs = parseSegments(<dynamic>[
        <String, dynamic>{
          'segment': <dynamic>[30.5, 45.0],
          'UUID': 'u2',
        },
        <String, dynamic>{
          'segment': <dynamic>[5, 9],
          'UUID': 'u1',
        },
        <String, dynamic>{'segment': 'bad'},
      ]);
      expect(segs.map((s) => s.uuid), ['u1', 'u2']);
      expect(segs.first.start, 5000);
      expect(segs.first.end, 9000);
    });
  });

  group('YouTube stream resolution', () {
    test('pickAudioUrl prefers itag 251 then 140, ignores ciphered', () {
      final json = <String, dynamic>{
        'streamingData': <String, dynamic>{
          'adaptiveFormats': <dynamic>[
            <String, dynamic>{
              'itag': 18,
              'mimeType': 'video/mp4',
              'url': 'https://v.example/v.mp4',
            },
            <String, dynamic>{
              'itag': 140,
              'mimeType': 'audio/mp4',
              'url': 'https://v.example/a.m4a',
            },
            <String, dynamic>{
              'itag': 251,
              'mimeType': 'audio/webm',
              'url': 'https://v.example/a.webm',
            },
          ],
        },
      };
      expect(YoutubeStreams.pickAudioUrl(json), contains('a.webm'));
      final without251 = <String, dynamic>{
        'streamingData': <String, dynamic>{
          'adaptiveFormats': <dynamic>[
            <String, dynamic>{
              'itag': 140,
              'mimeType': 'audio/mp4',
              'url': 'https://v.example/a.m4a',
            },
          ],
        },
      };
      expect(YoutubeStreams.pickAudioUrl(without251), contains('a.m4a'));
      expect(YoutubeStreams.pickAudioUrl(<String, dynamic>{}), isNull);
    });

    test('pickVideoUrl prefers muxed, falls back to 720p video-only', () {
      Map<String, dynamic> fmt(int itag, String mime, String url) =>
          <String, dynamic>{'itag': itag, 'mimeType': mime, 'url': url};
      final both = <String, dynamic>{
        'streamingData': <String, dynamic>{
          'adaptiveFormats': <dynamic>[
            fmt(136, 'video/mp4', 'https://v.example/136'),
            fmt(18, 'video/mp4', 'https://v.example/18'),
          ],
        },
      };
      expect(YoutubeStreams.pickVideoUrl(both), endsWith('/18'));
      final dashOnly = <String, dynamic>{
        'streamingData': <String, dynamic>{
          'adaptiveFormats': <dynamic>[
            fmt(137, 'video/mp4', 'https://v.example/137'),
            fmt(136, 'video/mp4', 'https://v.example/136'),
          ],
        },
      };
      expect(YoutubeStreams.pickVideoUrl(dashOnly), endsWith('/136'));
    });

    test('pickPipedAudio takes highest bitrate audio', () {
      final url = YoutubeStreams.pickPipedAudio(<String, dynamic>{
        'audioStreams': <dynamic>[
          <String, dynamic>{'bitrate': 64, 'url': 'https://p.example/low'},
          <String, dynamic>{'bitrate': 160, 'url': 'https://p.example/high'},
        ],
      });
      expect(url, endsWith('high'));
    });
  });

  group('Subsonic personal server', () {
    test('auth token is md5(password+salt)', () {
      final params = serverAuth((url: 'http://x', user: 'u', pass: 'secret'));
      expect(params['t'], '6eddbc027e8487761eb95903344b732f');
      expect(params['s'], 'sonata2026');
      expect(params['c'], 'Sonata');
    });

    test('browse parses search3 songs into stream tracks', () async {
      final dio = Dio();
      dio.httpClientAdapter = FakeAdapter({
        'subsonic-response': <String, dynamic>{
          'status': 'ok',
          'searchResult3': <String, dynamic>{
            'song': <dynamic>[
              <String, dynamic>{
                'id': 's1',
                'title': 'Home Song',
                'artist': 'Me',
                'album': 'Mine',
                'duration': 200,
                'suffix': 'flac',
                'coverArt': 'cov1',
                'year': 2024,
              },
            ],
          },
        },
      });
      final catalog = Catalog(
        dio,
        loadServer: () async =>
            (url: 'http://server.local:4533', user: 'u', pass: 'secret'),
      );
      final page = await catalog.browse((query: 'home', provider: 'server'), 0);
      final track = page.tracks.single;
      expect(track.source, Source.server);
      expect(track.isFullLength, isTrue);
      expect(track.uri.toString(), contains('/rest/stream.view'));
      expect(track.uri.queryParameters['id'], 's1');
      expect(track.art, contains('getCoverArt.view'));
    });
  });

  group('Android Auto browse + crossfade trigger', () {
    test('browse tree: folders at root, playable tracks below', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final db = await openDatabase(
        inMemoryDatabasePath,
        version: 1,
        onCreate: Library.initialize,
      );
      final lib = Library(db);
      await lib.index([device('b1', 200), device('b2', 100)]);
      await lib.save('Trip', [device('b2', 100)]);

      final root = await browseChildren(lib, AudioService.browsableRootId);
      expect(
        root.map((i) => i.id),
        containsAll(<String>['recent', 'fav', 'device', 'shelf:Trip']),
      );
      expect(root.first.playable, isFalse);

      final deviceItems = await browseChildren(lib, 'device');
      expect(deviceItems, hasLength(2));
      expect(deviceItems.every((i) => i.playable == true), isTrue);

      final shelf = await browseChildren(lib, 'shelf:Trip');
      expect(shelf.single.title, 'Song b2');

      final fav = await browseChildren(lib, 'fav');
      expect(fav, isEmpty);
    });

    test('crossfade triggers only in the final window', () {
      const dur = Duration(seconds: 60);
      expect(
        shouldCrossfade(
          position: const Duration(seconds: 55),
          duration: dur,
          seconds: 6,
          running: false,
          playing: true,
          hasNext: true,
        ),
        isTrue,
      );
      expect(
        shouldCrossfade(
          position: const Duration(seconds: 50),
          duration: dur,
          seconds: 6,
          running: false,
          playing: true,
          hasNext: true,
        ),
        isFalse,
      );
      expect(
        shouldCrossfade(
          position: const Duration(seconds: 55),
          duration: dur,
          seconds: 0,
          running: false,
          playing: true,
          hasNext: true,
        ),
        isFalse,
      );
      expect(
        shouldCrossfade(
          position: const Duration(seconds: 55),
          duration: dur,
          seconds: 6,
          running: true,
          playing: true,
          hasNext: true,
        ),
        isFalse,
      );
      expect(
        shouldCrossfade(
          position: const Duration(seconds: 55),
          duration: null,
          seconds: 6,
          running: false,
          playing: true,
          hasNext: true,
        ),
        isFalse,
      );
    });
  });

  group('Catalog pagination', () {
    test(
      'youtube search: full page advances offset and reports more',
      () async {
        final adapter = FakeAdapter([
          for (var i = 1; i <= 20; i++)
            <String, dynamic>{
              'videoId': 'videoId${i.toString().padLeft(4, '0')}',
              'title': 'Video $i',
              'author': 'Channel',
              'lengthSeconds': 200,
              'videoThumbnails': <dynamic>[
                <String, dynamic>{'url': 'https://i.ytimg.com/vi/x.jpg'},
              ],
            },
        ]);
        final catalog = Catalog(Dio()..httpClientAdapter = adapter);

        final page = await catalog.browse((query: '', provider: 'youtube'), 0);

        expect(page.tracks, hasLength(20));
        expect(page.next, 20);
        expect(page.more, isTrue);
        expect(page.tracks.first.source, Source.youtube);
        expect(adapter.lastUri!.path, contains('/api/v1/search'));
      },
    );

    test(
      'youtube search: query forwarded, short page ends pagination',
      () async {
        final adapter = FakeAdapter([
          <String, dynamic>{
            'videoId': 'dQw4w9WgXcQ',
            'title': 'Only Song',
            'author': 'Someone',
            'lengthSeconds': 200,
            'videoThumbnails': <dynamic>[],
          },
        ]);
        final catalog = Catalog(Dio()..httpClientAdapter = adapter);

        final page = await catalog.browse((
          query: 'chopin',
          provider: 'youtube',
        ), 40);

        expect(page.tracks.single.title, 'Only Song');
        expect(page.more, isFalse);
        expect(page.next, 41);
        expect(adapter.lastUri!.queryParameters['q'], 'chopin');
        expect(adapter.lastUri!.queryParameters['page'], '3');
      },
    );

    test('itunes parser upgrades artwork and marks previews', () {
      final track = Track.itunes({
        'trackId': 9,
        'trackName': 'Nocturne',
        'artistName': 'Chopin',
        'collectionName': 'Preludes',
        'previewUrl': 'https://example.com/p.m4a',
        'artworkUrl100': 'https://example.com/100x100bb.jpg',
        'trackTimeMillis': 240000,
        'primaryGenreName': 'Classical',
        'releaseDate': '2010-01-01T00:00:00Z',
      });
      expect(track!.source, Source.itunes);
      expect(track.isPreview, isTrue);
      expect(track.art, contains('600x600bb.jpg'));
      expect(track.year, 2010);
      expect(Track.itunes({'trackId': 9, 'previewUrl': 'http://x'}), isNull);
    });

    test('deezer parser drops rows without a preview', () {
      expect(Track.deezer({'id': 3, 'preview': ''}), isNull);
      final track = Track.deezer(deezerRow(3));
      expect(track!.source, Source.deezer);
      expect(track.uri.toString(), contains('preview.mp3'));
    });

    test('archive browse expands item files into full-length tracks', () async {
      final dio = Dio();
      dio.httpClientAdapter = _ArchiveAdapter();
      final catalog = Catalog(dio);

      final page = await catalog.browse((query: '', provider: 'archive'), 0);

      expect(page.tracks, hasLength(2));
      expect(page.tracks.any((t) => t.title.contains('Movement L')), isFalse);
      final track = page.tracks.first;
      expect(track.source, Source.archive);
      expect(track.isFullLength, isTrue);
      expect(track.title, '01 Movement');
      expect(track.artist, 'Beethoven');
      expect(track.uri.toString(), contains('01_Movement.mp3'));
      expect(page.more, isFalse);
    });

    test('dio failures map to typed problems', () {
      expect(
        problem(
          DioException(
            requestOptions: RequestOptions(path: '/x'),
            type: DioExceptionType.connectionError,
          ),
        ),
        Failure.offline,
      );
      expect(
        problem(
          DioException(
            requestOptions: RequestOptions(path: '/x'),
            type: DioExceptionType.badResponse,
            response: Response<dynamic>(
              requestOptions: RequestOptions(path: '/x'),
              statusCode: 429,
            ),
          ),
        ),
        Failure.limit,
      );
    });
  });

  group('Library (SQLite)', () {
    late Library library;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final db = await openDatabase(
        inMemoryDatabasePath,
        version: 1,
        onCreate: Library.initialize,
      );
      library = Library(db);
    });

    test('indexing keeps changed tracks and drops missing ones', () async {
      await library.index([device('1', 100), device('2', 200)]);
      expect((await library.device()).map((t) => t.id), hasLength(2));

      await library.index([device('2', 200), device('3', 300, year: 1998)]);
      final songs = await library.device();
      expect(songs.map((t) => t.id), [contains('3'), contains('2')]);
      expect(songs.any((t) => t.id.endsWith('/1')), isFalse);
    });

    test('playlists preserve order, de-duplicate and delete', () async {
      final a = device('a', 1);
      final b = device('b', 2);
      await library.save('Morning', [b, a, b]);
      final lists = await library.lists();
      expect(lists['Morning']!.map((t) => t.id), [b.id, a.id]);
      expect(lists.containsKey(Library.likes), isTrue);

      await library.delete('Morning');
      expect((await library.lists()).containsKey('Morning'), isFalse);
    });

    test('metadata edits persist in the index', () async {
      final original = device('m1', 10);
      await library.index([original]);
      await library.updateMetadata(
        Track(
          original.id,
          'Renamed',
          'New Artist',
          album: 'New Album',
          ms: original.ms,
          modified: original.modified,
        ),
      );
      final songs = await library.device();
      final renamed = songs.singleWhere((t) => t.id == original.id);
      expect(renamed.title, 'Renamed');
      expect(renamed.artist, 'New Artist');
      expect(renamed.album, 'New Album');
    });

    test('stream tracks are found by id for Android Auto playback', () async {
      final yt = Track.youtube({
        'videoId': 'dQw4w9WgXcQ',
        'title': 'Never Gonna Give You Up',
        'author': 'Rick Astley',
        'lengthSeconds': 213,
      })!;
      await library.save('AutoLookup', [yt]);
      await library.delete('AutoLookup');
      // Cached stream tracks are not device-indexed...
      expect((await library.device()).map((t) => t.id), isNot(contains(yt.id)));
      // ...but are resolvable by id (Auto Recently-played → play).
      expect((await library.song(yt.id))?.title, 'Never Gonna Give You Up');
      expect((await findTrack(library, yt.id))?.artist, 'Rick Astley');
      expect(await findTrack(library, 'youtube:missing00'), isNull);
    });

    test('listening history aggregates sessions', () async {
      final track = device('h1', 1);
      await library.record(track, 42);
      await library.record(track, 8);
      final history = await library.history(7);
      expect(history.single.track.id, track.id);
      expect(history.single.count, 2);
      expect(history.single.seconds, 50);
    });
  });

  group('Lyrics parsing', () {
    test('timed lyrics are parsed and sorted by timestamp', () {
      final verses = parseLyrics('[00:20.00]Second\n[00:05.50]First');
      expect(verses.map((v) => v.ms), [5500, 20000]);
      expect(verses.first.text, 'First');
    });

    test('untimed text stays one plain verse', () {
      final verses = parseLyrics('line one\nline two');
      expect(verses.single.ms, -1);
      expect(verses.single.text, contains('line one'));
    });
  });

  group('AI arrangement', () {
    test('parsePlan reads terms, minutes and year cutoff', () {
      final plan = Arranger.parse(
        'Here you go {"terms":["chopin","piano"],"minutes":45,"before":1950}',
      );
      expect(plan.terms, ['chopin', 'piano']);
      expect(plan.minutes, 45);
      expect(plan.before, 1950);
    });

    test('parsePlan rejects non-JSON', () {
      expect(() => Arranger.parse('no json here'), throwsA(Failure.format));
    });

    test('local planner extracts terms, minutes and year cutoff', () {
      final arranger = Arranger(Dio());
      final plan = arranger.localPlan(
        'quiet piano music before 1950 for 45 minutes',
      );
      expect(plan.ai, isFalse);
      expect(plan.terms, containsAll(<String>['quiet', 'piano']));
      expect(plan.minutes, 45);
      expect(plan.before, 1950);
    });

    test('arrange respects duration budget and alternates artists', () {
      Track t(String id, String artist, int ms, {int year = 2020}) =>
          Track(id, id, artist, ms: ms, year: year, format: 'audio/mpeg');
      final pool = [
        t('a1', 'A', 600000),
        t('a2', 'A', 60000),
        t('b1', 'B', 120000),
        t('old', 'C', 60000, year: 1800),
      ];
      final result = Arranger.arrange((
        terms: const [],
        minutes: 4,
        before: 0,
        ai: false,
      ), pool);
      // 10-minute A track exceeds the 4-minute budget; remaining
      // A/B tracks alternate artists and fit inside 4 minutes.
      expect(result.map((e) => e.id), ['a2', 'b1', 'old']);
      // A year cutoff keeps only recordings from before that year.
      final historic = Arranger.arrange((
        terms: const [],
        minutes: 0,
        before: 1950,
        ai: false,
      ), pool);
      expect(historic.map((e) => e.id), ['old']);
    });
  });

  group('Onboarding guard', () {
    test('signed-out users are sent to welcome, named users to home', () {
      expect(guard(false, '/'), '/welcome');
      expect(guard(false, '/welcome'), isNull);
      expect(guard(true, '/welcome'), '/');
      expect(guard(true, '/library'), isNull);
    });
  });
}
