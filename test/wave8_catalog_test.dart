import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/errors.dart';
import 'package:sonata/data/catalog/catalog.dart';
import 'package:sonata/domain/track.dart';

void main() {
  group('problem() mapping', () {
    DioException dioErr(DioExceptionType type, {int? status}) {
      final options = RequestOptions(path: '/x');
      return DioException(
        requestOptions: options,
        type: type,
        response: status == null
            ? null
            : Response<dynamic>(requestOptions: options, statusCode: status),
      );
    }

    test('a Failure passes through unchanged', () {
      expect(problem(Failure.timeout), Failure.timeout);
      expect(problem(Failure.storage), Failure.storage);
    });

    test('connection error → offline, all timeout kinds → timeout', () {
      expect(
        problem(dioErr(DioExceptionType.connectionError)),
        Failure.offline,
      );
      for (final type in [
        DioExceptionType.connectionTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.transformTimeout,
      ]) {
        expect(problem(dioErr(type)), Failure.timeout, reason: '$type');
      }
    });

    test(
      'status codes: 401/403 access, 404 missing, 429 limit, else server',
      () {
        expect(
          problem(dioErr(DioExceptionType.badResponse, status: 401)),
          Failure.access,
        );
        expect(
          problem(dioErr(DioExceptionType.badResponse, status: 403)),
          Failure.access,
        );
        expect(
          problem(dioErr(DioExceptionType.badResponse, status: 404)),
          Failure.missing,
        );
        expect(
          problem(dioErr(DioExceptionType.badResponse, status: 429)),
          Failure.limit,
        );
        expect(
          problem(dioErr(DioExceptionType.badResponse, status: 500)),
          Failure.server,
        );
        expect(problem(dioErr(DioExceptionType.unknown)), Failure.server);
      },
    );

    test('non-Dio errors → format', () {
      expect(problem(const FormatException('x')), Failure.format);
      expect(problem(StateError('x')), Failure.format);
      expect(problem('boom'), Failure.format);
    });
  });

  group('archiveDurationMs', () {
    test('table of archive duration forms', () {
      expect(archiveDurationMs('3:45'), 225000);
      expect(archiveDurationMs('1:02:03'), 3723000);
      expect(archiveDurationMs('2:00'), 120000);
      expect(archiveDurationMs('12:34.5'), 754500);
      expect(archiveDurationMs(' 04:05 '), 245000);
      expect(archiveDurationMs('45'), 45000);
      expect(archiveDurationMs(45), 45000);
      expect(archiveDurationMs(45.5), 45500);
    });

    test('garbage and negatives are unknown (0)', () {
      expect(archiveDurationMs(null), 0);
      expect(archiveDurationMs(''), 0);
      expect(archiveDurationMs('abc'), 0);
      expect(archiveDurationMs('-5'), 0);
      expect(archiveDurationMs('-3:00'), 0);
      expect(archiveDurationMs(true), 0);
      expect(archiveDurationMs('0:00'), 0);
    });
  });

  group('pickArchiveAudioFile', () {
    Map<String, dynamic> file(String name, [String format = '']) => {
      'name': name,
      'format': format,
    };

    test('VBR MP3 beats FLAC/MP3/OGG regardless of order', () {
      final picked = pickArchiveAudioFile([
        file('a.flac', 'FLAC'),
        file('a.ogg', 'Ogg Vorbis'),
        file('a.mp3', 'MP3'),
        file('cover.jpg', 'Image'),
        file('a-vbr.mp3', 'VBR MP3'),
      ]);
      expect(picked?['name'], 'a-vbr.mp3');
    });

    test('without VBR: MP3 > OGG > FLAC', () {
      expect(
        pickArchiveAudioFile([
          file('a.ogg', 'Ogg Vorbis'),
          file('a.flac', 'FLAC'),
          file('a.mp3', 'MP3'),
        ])?['name'],
        'a.mp3',
      );
      expect(
        pickArchiveAudioFile([
          file('a.flac', 'FLAC'),
          file('a.ogg', 'Ogg Vorbis'),
        ])?['name'],
        'a.ogg',
      );
      // Extension fallback when format is absent/unknown.
      expect(
        pickArchiveAudioFile([file('x.flac'), file('x.ogg')])?['name'],
        'x.ogg',
      );
    });

    test('combined file beats per-channel L/R split in the same tier', () {
      final picked = pickArchiveAudioFile([
        file('song_L.mp3', 'MP3'),
        file('song.mp3', 'MP3'),
        file('song_R.mp3', 'MP3'),
      ]);
      expect(picked?['name'], 'song.mp3');
    });

    test('non-audio and nameless files are skipped', () {
      expect(
        pickArchiveAudioFile([file('a.wav', 'WAVE'), file('b.jpg')]),
        isNull,
      );
      expect(pickArchiveAudioFile([file('', 'MP3')]), isNull);
      expect(pickArchiveAudioFile(const []), isNull);
    });
  });

  group('trackFromArchiveMetadata', () {
    test('builds the archive track from doc + metadata', () {
      final track = trackFromArchiveMetadata(
        doc: {
          'identifier': 'id1',
          'title': '',
          'creator': ['Alice', 'Bob'],
          'year': '1999',
        },
        metadataBody: {
          'files': [
            {
              'name': 'my_song.flac',
              'format': 'FLAC',
              'duration': '2:30',
              'size': '999',
            },
          ],
          'metadata': {
            'title': 'Meta Title',
            'genre': ['Classical', 'Piano'],
            'album': 'The Album',
          },
        },
      );
      expect(track, isNotNull);
      expect(track!.id, 'archive:id1');
      expect(track.source, TrackSource.archive);
      expect(track.title, 'Meta Title');
      expect(track.artist, 'Alice, Bob');
      expect(track.album, 'The Album');
      expect(track.genre, 'Classical, Piano');
      expect(track.ms, 150000);
      expect(track.year, 1999);
      expect(track.format, 'FLAC');
      expect(track.sizeBytes, 999);
      expect(track.art, 'https://archive.org/services/img/id1');
      expect(track.url, 'https://archive.org/download/id1/my_song.flac');
    });

    test('falls back to cleaned file name; null without audio', () {
      final track = trackFromArchiveMetadata(
        doc: {'identifier': 'id2'},
        metadataBody: {
          'files': [
            {'name': '01_-_first_track.mp3', 'format': 'VBR MP3'},
          ],
          'metadata': <String, dynamic>{},
        },
      );
      expect(track!.title, '01 first track');
      expect(track.artist, 'Unknown artist');
      expect(
        trackFromArchiveMetadata(
          doc: {'identifier': 'id3'},
          metadataBody: {
            'files': [
              {'name': 'notes.txt'},
            ],
          },
        ),
        isNull,
      );
      expect(
        trackFromArchiveMetadata(doc: {'identifier': 'id4'}, metadataBody: 'x'),
        isNull,
      );
    });
  });

  group('parseRadioStations', () {
    Map<String, dynamic> station({
      String uuid = 'uuid-1',
      String url = 'https://stream.example/1',
      Object? lastcheckok = 1,
      String favicon = 'https://img.example/f.png',
    }) => {
      'stationuuid': uuid,
      'name': '  Jazz FM ',
      'country': 'France',
      'url_resolved': url,
      'lastcheckok': lastcheckok,
      'favicon': favicon,
      'tags': 'jazz,smooth',
      'codec': 'MP3',
    };

    test('maps a valid station onto a radio track', () {
      final tracks = parseRadioStations([station()]);
      expect(tracks, hasLength(1));
      final t = tracks.single;
      expect(t.id, 'radio:uuid-1');
      expect(t.source, TrackSource.radio);
      expect(t.title, 'Jazz FM');
      expect(t.artist, 'France');
      expect(t.genre, 'jazz,smooth');
      expect(t.format, 'MP3');
      expect(t.art, 'https://img.example/f.png');
      expect(t.url, 'https://stream.example/1');
      expect(t.ms, 0);
      expect(t.isLive, isTrue);
    });

    test('skips broken, non-https, url-less and uuid-less rows', () {
      final tracks = parseRadioStations([
        station(uuid: 'ok'),
        station(uuid: 'broken', lastcheckok: 0),
        station(uuid: 'cleartext', url: 'http://stream.example/2'),
        station(uuid: '', url: 'https://stream.example/3'),
        {'stationuuid': 'no-url', 'name': 'No URL'},
      ]);
      expect(tracks.map((t) => t.id), ['radio:ok']);
    });

    test('non-https favicon is dropped, https kept', () {
      expect(
        parseRadioStations([station(favicon: 'http://img.example/f.png')])
            .single
            .art,
        '',
      );
      expect(parseRadioStations([station(favicon: '')]).single.art, '');
    });

    test('non-list payloads yield nothing', () {
      expect(parseRadioStations({'error': 'x'}), isEmpty);
      expect(parseRadioStations(null), isEmpty);
    });
  });

  group('parseSubsonicSearch3', () {
    const cfg = (
      serverUrl: 'https://music.example/',
      user: 'bob',
      password: 'pw',
    );
    final token = md5.convert(utf8.encode('pwsonata2026')).toString();

    Map<String, dynamic> bodyWithSongs(List<Object?> songs) => {
      'subsonic-response': {
        'status': 'ok',
        'searchResult3': {'song': songs},
      },
    };

    test('maps songs with authed stream/cover-art URLs', () {
      final tracks = parseSubsonicSearch3(
        bodyWithSongs([
          {
            'id': 's1',
            'title': 'Song One',
            'artist': 'The Artist',
            'album': 'The Album',
            'genre': 'Rock',
            'duration': 187,
            'suffix': 'flac',
            'year': 2011,
            'coverArt': 'cov1',
          },
          {'id': 's2'},
          {'title': 'no id row'},
        ]),
        cfg,
      );
      expect(tracks, hasLength(2));
      final t = tracks.first;
      expect(t.id, 'server:s1');
      expect(t.source, TrackSource.server);
      expect(t.title, 'Song One');
      expect(t.artist, 'The Artist');
      expect(t.album, 'The Album');
      expect(t.genre, 'Rock');
      expect(t.ms, 187000);
      expect(t.format, 'FLAC');
      expect(t.year, 2011);
      expect(
        t.url,
        'https://music.example/rest/stream.view?u=bob&t=$token'
        '&s=sonata2026&v=1.16.1&c=Sonata&f=json&id=s1',
      );
      expect(
        t.art,
        'https://music.example/rest/getCoverArt.view?u=bob&t=$token'
        '&s=sonata2026&v=1.16.1&c=Sonata&f=json&id=cov1',
      );
      // Minimal row: fallbacks, no art.
      expect(tracks[1].title, 'Unknown title');
      expect(tracks[1].art, '');
      expect(tracks[1].url, contains('stream.view'));
      expect(tracks[1].url, contains('id=s2'));
    });

    test('missing song list is an empty result, not an error', () {
      expect(
        parseSubsonicSearch3({
          'subsonic-response': {
            'status': 'ok',
            'searchResult3': <String, dynamic>{},
          },
        }, cfg),
        isEmpty,
      );
      expect(
        parseSubsonicSearch3({
          'subsonic-response': {'status': 'ok'},
        }, cfg),
        isEmpty,
      );
    });

    test(
      'malformed envelope → Failure.format; credential failure → access',
      () {
        expect(
          () => parseSubsonicSearch3('nope', cfg),
          throwsA(Failure.format),
        );
        expect(
          () => parseSubsonicSearch3({
            'subsonic-response': {
              'status': 'failed',
              'error': {'code': 40, 'message': 'Wrong username or password.'},
            },
          }, cfg),
          throwsA(Failure.access),
        );
      },
    );

    test('serverAuth carries the md5 token triple', () {
      expect(serverAuth(cfg), {
        'u': 'bob',
        't': token,
        's': 'sonata2026',
        'v': '1.16.1',
        'c': 'Sonata',
        'f': 'json',
      });
      expect(
        serverEndpoint(
          'https://music.example///',
          'ping.view',
          serverAuth(cfg),
        ),
        startsWith('https://music.example/rest/ping.view?u=bob&t=$token'),
      );
    });
  });

  group('ArchiveClient via fake Dio', () {
    test(
      'search fans out to metadata, skips bad items, pages by numFound',
      () async {
        final adapter = _FakeAdapter((options) async {
          final uri = options.uri;
          final path = uri.path;
          if (path.contains('advancedsearch.php')) {
            expect(uri.queryParameters['q'], 'beethoven AND mediatype:audio');
            expect(uri.queryParameters['output'], 'json');
            if (uri.queryParameters['page'] == '2') {
              return _jsonBody({
                'response': {
                  'numFound': 21,
                  'docs': [
                    {
                      'identifier': 'id-c',
                      'title': 'Gamma',
                      'creator': 'Carol',
                      'year': 2003,
                    },
                  ],
                },
              });
            }
            return _jsonBody({
              'response': {
                'numFound': 25,
                'docs': [
                  {
                    'identifier': 'id-a',
                    'title': 'Alpha Title',
                    'creator': 'Alice',
                    'year': 1998,
                  },
                  {
                    'identifier': 'id-b',
                    'title': 'Bravo',
                    'creator': 'Bob',
                    'year': '2001',
                  },
                  {
                    'identifier': 'id-noaudio',
                    'title': 'Silent',
                    'creator': 'Dan',
                  },
                  {
                    'identifier': 'id-badmeta',
                    'title': 'Broken',
                    'creator': 'Eve',
                  },
                ],
              },
            });
          }
          if (path.endsWith('/metadata/id-a')) {
            return _jsonBody({
              'files': [
                {'name': 'song a.jpg', 'format': 'Image'},
                {'name': 'song a.flac', 'format': 'FLAC', 'duration': '9:99'},
                {
                  'name': 'song a.mp3',
                  'format': 'VBR MP3',
                  'duration': '4:05',
                  'size': '12345',
                },
              ],
              'metadata': <String, dynamic>{},
            });
          }
          if (path.endsWith('/metadata/id-b')) {
            return _jsonBody({
              'files': [
                {
                  'name': 'bravo.ogg',
                  'format': 'Ogg Vorbis',
                  'duration': '1:02:03',
                },
                {'name': 'bravo.mp3', 'format': 'MP3', 'duration': '3:07'},
              ],
              'metadata': <String, dynamic>{},
            });
          }
          if (path.endsWith('/metadata/id-c')) {
            return _jsonBody({
              'files': [
                {'name': 'charlie.mp3', 'format': 'MP3', 'duration': '2:00'},
              ],
              'metadata': <String, dynamic>{},
            });
          }
          if (path.endsWith('/metadata/id-noaudio')) {
            return _jsonBody({
              'files': [
                {'name': 'cover.jpg', 'format': 'Image'},
              ],
              'metadata': <String, dynamic>{},
            });
          }
          if (path.endsWith('/metadata/id-badmeta')) {
            throw Exception('metadata boom');
          }
          throw StateError('unexpected $uri');
        });
        final client = ArchiveClient(_dioWith(adapter));

        final page1 = await client.search('beethoven', 0);
        expect(page1.tracks.map((t) => t.id), ['archive:id-a', 'archive:id-b']);
        final a = page1.tracks[0];
        expect(a.title, 'Alpha Title');
        expect(a.artist, 'Alice');
        expect(a.year, 1998);
        expect(a.ms, 245000, reason: 'VBR MP3 duration');
        expect(a.format, 'MP3');
        expect(a.sizeBytes, 12345);
        expect(a.url, 'https://archive.org/download/id-a/song%20a.mp3');
        expect(a.art, 'https://archive.org/services/img/id-a');
        final b = page1.tracks[1];
        expect(b.url, endsWith('/bravo.mp3'), reason: 'MP3 beats OGG');
        expect(b.ms, 187000);
        // next advances by raw doc count (4 kept-in-page incl. skipped),
        // more compares against numFound (25).
        expect(page1.next, 4);
        expect(page1.more, isTrue);
        final metadatas = adapter.requests
            .where((o) => o.uri.path.contains('/metadata/'))
            .map((o) => o.uri.path)
            .toList();
        expect(metadatas, hasLength(4), reason: 'fan-out hits every doc once');

        final page2 = await client.search('beethoven', 20);
        expect(page2.tracks.map((t) => t.id), ['archive:id-c']);
        expect(page2.next, 21);
        expect(page2.more, isFalse);
      },
    );

    test('search transport failure throws a mapped Failure', () async {
      final adapter = _FakeAdapter(
        (options) async => _statusBody(503, {'error': 'down'}),
      );
      final client = ArchiveClient(_dioWith(adapter));
      await expectLater(client.search('x', 0), throwsA(Failure.server));
    });
  });

  group('RadioClient via fake Dio', () {
    Map<String, dynamic> row(String uuid) => {
      'stationuuid': uuid,
      'name': 'Station $uuid',
      'country': 'Nowhere',
      'url_resolved': 'https://stream.example/$uuid',
      'lastcheckok': 1,
      'favicon': 'https://img.example/$uuid.png',
      'tags': '',
      'codec': 'AAC',
    };

    test(
      'de1 success: params, skip-filtered tracks, raw-count paging',
      () async {
        final adapter = _FakeAdapter((options) async {
          expect(
            options.uri.toString(),
            contains('de1.api.radio-browser.info'),
          );
          expect(options.uri.queryParameters['order'], 'clickcount');
          expect(options.uri.queryParameters['hidebroken'], 'true');
          expect(options.uri.queryParameters['name'], 'jazz');
          return _jsonBody([
            row('uuid-1'),
            {...row('uuid-2'), 'lastcheckok': 0},
          ]);
        });
        final client = RadioClient(_dioWith(adapter));
        final page = await client.browse('jazz', 40);
        expect(page.tracks.map((t) => t.id), ['radio:uuid-1']);
        expect(page.next, 42, reason: 'raw rows incl. skipped');
        expect(page.more, isFalse);
        expect(adapter.requests.single.uri.queryParameters['offset'], '40');
        expect(adapter.requests.single.uri.queryParameters['limit'], '20');
      },
    );

    test('de1 connection failure falls back to de2', () async {
      final adapter = _FakeAdapter((options) async {
        final uri = options.uri.toString();
        if (uri.contains('de1.api.radio-browser.info')) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        if (uri.contains('de2.api.radio-browser.info')) {
          return _jsonBody([row('uuid-9')]);
        }
        throw StateError('unexpected $uri');
      });
      final client = RadioClient(_dioWith(adapter));
      final page = await client.browse('rock', 0);
      expect(page.tracks.map((t) => t.id), ['radio:uuid-9']);
      final hosts = adapter.requests.map((o) => o.uri.host).toList();
      expect(hosts, [
        'de1.api.radio-browser.info',
        'de2.api.radio-browser.info',
      ]);
    });

    test('both hosts down throws a Failure', () async {
      final adapter = _FakeAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });
      final client = RadioClient(_dioWith(adapter));
      await expectLater(client.browse('rock', 0), throwsA(isA<Failure>()));
      expect(adapter.requests, hasLength(2));
    });
  });

  group('SubsonicClient via fake Dio', () {
    const cfg = (
      serverUrl: 'https://music.example',
      user: 'bob',
      password: 'pw',
    );
    final token = md5.convert(utf8.encode('pwsonata2026')).toString();

    test('testConnection true on ping ok, false on failed status', () async {
      var ok = true;
      final adapter = _FakeAdapter((options) async {
        expect(options.uri.path, contains('/rest/ping.view'));
        expect(options.uri.queryParameters['t'], token);
        return _jsonBody({
          'subsonic-response': {'status': ok ? 'ok' : 'failed'},
        });
      });
      final client = SubsonicClient(_dioWith(adapter));
      expect(await client.testConnection(cfg), isTrue);
      ok = false;
      expect(await client.testConnection(cfg), isFalse);
    });

    test('testConnection with empty config is false without traffic', () async {
      final adapter = _FakeAdapter(
        (options) async => throw StateError('no requests expected'),
      );
      final client = SubsonicClient(_dioWith(adapter));
      expect(
        await client.testConnection((serverUrl: '', user: '', password: '')),
        isFalse,
      );
      expect(adapter.requests, isEmpty);
    });

    test('search sends search3 params and parses paging', () async {
      final adapter = _FakeAdapter((options) async {
        final q = options.uri.queryParameters;
        expect(q['query'], 'song');
        expect(q['songCount'], '20');
        expect(q['songOffset'], '20');
        expect(q['albumCount'], '0');
        expect(q['artistCount'], '0');
        expect(q['t'], token);
        return _jsonBody({
          'subsonic-response': {
            'status': 'ok',
            'searchResult3': {
              'song': [
                {'id': 'x1', 'title': 'X', 'duration': 10, 'suffix': 'mp3'},
              ],
            },
          },
        });
      });
      final client = SubsonicClient(_dioWith(adapter));
      final page = await client.search(cfg, 'song', 20);
      expect(page.tracks.single.id, 'server:x1');
      expect(page.tracks.single.url, contains('/rest/stream.view?'));
      expect(page.tracks.single.url, contains('t=$token'));
      expect(page.next, 21);
      expect(page.more, isFalse);
    });
  });

  group('Catalog facade', () {
    Catalog catalogWith(
      _FakeAdapter adapter, {
      Future<ServerConfig?> Function()? loadServer,
    }) {
      final dio = _dioWith(adapter);
      return Catalog(
        http: dio,
        archive: ArchiveClient(dio),
        radio: RadioClient(dio),
        subsonic: SubsonicClient(dio),
        loadServer: loadServer,
      );
    }

    const cfg = (
      serverUrl: 'https://music.example',
      user: 'bob',
      password: 'pw',
    );

    test('server without loader/config → Failure.access, no traffic', () async {
      final adapter = _FakeAdapter(
        (options) async => throw StateError('no requests expected'),
      );
      final noLoader = catalogWith(adapter);
      await expectLater(
        noLoader.browse((query: 'x', provider: 'server'), 0),
        throwsA(Failure.access),
      );
      final nullConfig = catalogWith(adapter, loadServer: () async => null);
      await expectLater(
        nullConfig.browse((query: 'x', provider: 'server'), 0),
        throwsA(Failure.access),
      );
      final emptyConfig = catalogWith(
        adapter,
        loadServer: () async => (serverUrl: ' ', user: '', password: ''),
      );
      await expectLater(
        emptyConfig.browse((query: 'x', provider: 'server'), 0),
        throwsA(Failure.access),
      );
      expect(adapter.requests, isEmpty);
    });

    test('server browse goes through the loader config', () async {
      final token = md5.convert(utf8.encode('pwsonata2026')).toString();
      final adapter = _FakeAdapter((options) async {
        expect(options.uri.path, contains('/rest/search3.view'));
        return _jsonBody({
          'subsonic-response': {
            'status': 'ok',
            'searchResult3': {
              'song': [
                {
                  'id': 's1',
                  'title': 'Server Song',
                  'artist': 'Server Artist',
                  'duration': 200,
                  'suffix': 'mp3',
                  'coverArt': 'cov9',
                },
              ],
            },
          },
        });
      });
      final catalog = catalogWith(adapter, loadServer: () async => cfg);
      final page = await catalog.browse((query: 'song', provider: 'server'), 0);
      expect(page.tracks.single.id, 'server:s1');
      expect(page.tracks.single.url, contains('t=$token'));
      expect(page.tracks.single.art, contains('getCoverArt.view'));
      expect(page.tracks.single.art, contains('id=cov9'));
      expect(page.next, 1);
      expect(page.more, isFalse);
    });

    test('archive and radio providers route to their clients', () async {
      final adapter = _FakeAdapter((options) async {
        final uri = options.uri;
        if (uri.path.contains('advancedsearch.php')) {
          return _jsonBody({
            'response': {'numFound': 0, 'docs': <dynamic>[]},
          });
        }
        if (uri.host.contains('radio-browser')) {
          return _jsonBody([
            {
              'stationuuid': 'r1',
              'name': 'Radio One',
              'country': 'Spain',
              'url_resolved': 'https://stream.example/r1',
              'lastcheckok': 1,
            },
          ]);
        }
        throw StateError('unexpected $uri');
      });
      final catalog = catalogWith(adapter);
      final archivePage = await catalog.browse((
        query: 'x',
        provider: 'archive',
      ), 0);
      expect(archivePage.tracks, isEmpty);
      expect(archivePage.more, isFalse);
      final radioPage = await catalog.browse((
        query: 'x',
        provider: 'radio',
      ), 0);
      expect(radioPage.tracks.map((t) => t.id), ['radio:r1']);
    });

    test('youtube/jellyfin/unknown providers are not served here', () async {
      final adapter = _FakeAdapter(
        (options) async => throw StateError('no requests expected'),
      );
      final catalog = catalogWith(adapter);
      for (final provider in ['youtube', 'deezer']) {
        await expectLater(
          catalog.browse((query: 'x', provider: provider), 0),
          throwsA(Failure.format),
          reason: provider,
        );
      }
      // Jellyfin without a configured loader is an access failure
      // (mirrors the server case), also with zero traffic.
      await expectLater(
        catalog.browse((query: 'x', provider: 'jellyfin'), 0),
        throwsA(Failure.access),
        reason: 'jellyfin',
      );
      expect(adapter.requests, isEmpty);
    });
  });

  group('unique()', () {
    test('drops later duplicates by id, first wins', () {
      const a = Track(id: 'x', title: 'First');
      const dup = Track(id: 'x', title: 'Duplicate');
      const b = Track(id: 'y', title: 'Other');
      final result = unique([a, dup, b, a]);
      expect(result.map((t) => t.title), ['First', 'Other']);
      expect(unique(const <Track>[]), isEmpty);
    });
  });
}

// ---------------------------------------------------------------------------
// Fake Dio plumbing (pattern copied from foundation_youtube_test.dart).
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

ResponseBody _statusBody(int status, Object body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: const {
    Headers.contentTypeHeader: ['application/json'],
  },
);
