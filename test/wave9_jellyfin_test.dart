import 'dart:convert';

import 'package:dio/dio.dart';

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/errors.dart';
import 'package:sonata/data/catalog/catalog.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/jellyfin_settings.dart';

void main() {
  group('JellyfinConfig', () {
    test('trims whitespace and trailing slashes', () {
      final config = JellyfinConfig(
        serverUrl: '  https://jf.example:8096///  ',
        userId: 'u1',
        accessToken: 'tok',
        userName: 'Bob',
      );
      expect(config.serverUrl, 'https://jf.example:8096');
      expect(config.isConfigured, isTrue);
    });

    test('isConfigured needs URL and token', () {
      expect(JellyfinConfig(serverUrl: '').isConfigured, isFalse);
      expect(JellyfinConfig(serverUrl: 'https://x').isConfigured, isFalse);
      expect(
        JellyfinConfig(serverUrl: 'https://x', accessToken: 't').isConfigured,
        isTrue,
      );
    });

    test('equality, hashCode, copyWith', () {
      final a = JellyfinConfig(
        serverUrl: 'https://x/',
        userId: 'u',
        accessToken: 't',
        userName: 'Bob',
      );
      final b = JellyfinConfig(
        serverUrl: 'https://x',
        userId: 'u',
        accessToken: 't',
        userName: 'Bob',
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      final copy = a.copyWith(accessToken: 't2', userName: 'Rob');
      expect(copy.serverUrl, 'https://x');
      expect(copy.userId, 'u');
      expect(copy.accessToken, 't2');
      expect(copy.userName, 'Rob');
      expect(a.accessToken, 't');
    });
  });

  group('JellyfinStore (fake storage)', () {
    JellyfinStore storeWith(Map<String, String> backing) => JellyfinStore(
      read: (key) async => backing[key],
      write: (key, value) async => backing[key] = value,
      delete: (key) async => backing.remove(key),
    );

    test('round-trip put/read under jellyfin_* keys', () async {
      final backing = <String, String>{};
      final store = storeWith(backing);
      final config = JellyfinConfig(
        serverUrl: 'https://jf.example:8096/',
        userId: 'u1',
        accessToken: 'tok123',
        userName: 'Bob',
      );
      await store.put(config);
      expect(backing, {
        'jellyfin_url': 'https://jf.example:8096',
        'jellyfin_user_id': 'u1',
        'jellyfin_token': 'tok123',
        'jellyfin_user_name': 'Bob',
      });
      expect(await store.read(), config);
    });

    test('read returns null when nothing is stored', () async {
      final store = storeWith(<String, String>{});
      expect(await store.read(), isNull);
    });

    test('put deletes keys for empty fields; clear removes all', () async {
      final backing = <String, String>{
        'jellyfin_url': 'https://x',
        'jellyfin_user_id': 'u',
        'jellyfin_token': 't',
        'jellyfin_user_name': 'Bob',
      };
      final store = storeWith(backing);
      await store.put(JellyfinConfig(serverUrl: 'https://x', userName: 'Bob'));
      expect(backing.containsKey('jellyfin_user_id'), isFalse);
      expect(backing.containsKey('jellyfin_token'), isFalse);
      expect(backing['jellyfin_url'], 'https://x');
      expect(backing['jellyfin_user_name'], 'Bob');
      await store.clear();
      expect(backing, isEmpty);
      expect(await store.read(), isNull);
    });
  });

  group('parseJellyfinItems', () {
    final config = JellyfinConfig(
      serverUrl: 'https://jf.example:8096/',
      userId: 'u1',
      accessToken: 'tok123',
    );

    test('maps fixture: artists join, ticks→ms, art, stream, format', () {
      final tracks = parseJellyfinItems({
        'Items': [
          {
            'Id': 'item1',
            'Name': 'Song One',
            'Artists': ['A', 'B'],
            'AlbumArtist': 'AA',
            'Album': 'Alb',
            'RunTimeTicks': 123456789,
            'ProductionYear': 2020,
            'IndexNumber': 3,
            'ParentIndexNumber': 1,
            'Genres': ['Rock', 'Pop'],
            'ImageTags': {'Primary': 'owntag'},
            'AlbumId': 'alb1',
            'AlbumPrimaryImageTag': 'albumtag',
            'MediaSources': [
              {'Container': 'flac'},
            ],
          },
          {
            'Id': 'item2',
            'Name': 'Song Two',
            'ArtistItems': [
              {'Name': 'C'},
              {'Name': 'D'},
            ],
            'Album': 'Alb2',
            'RunTimeTicks': 20000000,
            'AlbumId': 'alb9',
            'AlbumPrimaryImageTag': 'atag',
            'MediaSources': <dynamic>[],
          },
          {
            'Id': 'item3',
            'Name': 'Song Three',
            'AlbumArtist': 'Solo',
            'RunTimeTicks': '30000000',
          },
          {'Name': 'No id — skipped'},
        ],
      }, config);

      expect(tracks.map((t) => t.id), [
        'server:jellyfin:item1',
        'server:jellyfin:item2',
        'server:jellyfin:item3',
      ]);

      final one = tracks[0];
      expect(one.source, TrackSource.server);
      expect(one.title, 'Song One');
      expect(one.artist, 'A, B');
      expect(one.albumArtist, 'AA');
      expect(one.album, 'Alb');
      expect(one.ms, 12345);
      expect(one.year, 2020);
      expect(one.number, 3);
      expect(one.disc, 1);
      expect(one.genre, 'Rock, Pop');
      expect(one.format, 'FLAC');
      // Own Primary image wins: art id is the item id, tag is its own.
      expect(
        one.art,
        'https://jf.example:8096/Items/item1/Images/Primary'
        '?tag=owntag&maxWidth=512&api_key=tok123',
      );
      expect(
        one.url,
        'https://jf.example:8096/Audio/item1/stream'
        '?api_key=tok123&container=mp3',
      );

      final two = tracks[1];
      expect(two.artist, 'C, D');
      expect(two.ms, 2000);
      expect(two.format, '');
      // No own image: album tag with the album id.
      expect(
        two.art,
        'https://jf.example:8096/Items/alb9/Images/Primary'
        '?tag=atag&maxWidth=512&api_key=tok123',
      );

      final three = tracks[2];
      expect(three.artist, 'Solo');
      expect(three.ms, 3000);
      expect(three.art, '');
    });

    test('malformed body throws Failure.format', () {
      expect(
        () => parseJellyfinItems({'nope': []}, config),
        throwsA(Failure.format),
      );
      expect(() => parseJellyfinItems(null, config), throwsA(Failure.format));
      expect(
        () => parseJellyfinItems({'Items': 'x'}, config),
        throwsA(Failure.format),
      );
    });
  });

  group('track-id helpers', () {
    test('isJellyfinTrack / jellyfinItemIdOf accept Track and String', () {
      const track = Track(id: 'server:jellyfin:abc', title: 'T');
      expect(isJellyfinTrack(track), isTrue);
      expect(isJellyfinTrack('server:jellyfin:abc'), isTrue);
      expect(isJellyfinTrack(const Track(id: 'server:xyz')), isFalse);
      expect(isJellyfinTrack('youtube:v1'), isFalse);
      expect(jellyfinItemIdOf(track), 'abc');
      expect(jellyfinItemIdOf('server:jellyfin:abc'), 'abc');
      expect(jellyfinItemIdOf(const Track(id: 'radio:r1')), isNull);
      expect(jellyfinTrackId('abc'), 'server:jellyfin:abc');
    });
  });

  group('JellyfinClient.authenticate', () {
    test(
      'posts credentials without a Token header and parses config',
      () async {
        final adapter = _FakeAdapter((options) async {
          expect(options.method, 'POST');
          expect(options.uri.path, '/Users/AuthenticateByName');
          expect(options.data, {'Username': 'bob', 'Pw': 'secret'});
          expect(
            options.headers['X-Emby-Authorization'],
            'MediaBrowser Client="Sonata", Device="Sonata", '
            'DeviceId="sonata-android", Version="1.0.0"',
          );
          return _jsonBody({
            'AccessToken': 'tok999',
            'User': {'Id': 'user42', 'Name': 'Bob'},
          });
        });
        final client = JellyfinClient(
          _dioWith(adapter),
          JellyfinConfig(serverUrl: 'https://jf.example:8096/'),
        );
        final config = await client.authenticate('bob', 'secret');
        expect(config.serverUrl, 'https://jf.example:8096');
        expect(config.userId, 'user42');
        expect(config.accessToken, 'tok999');
        expect(config.userName, 'Bob');
        expect(config.isConfigured, isTrue);
      },
    );

    test('malformed auth body throws Failure.format', () async {
      final adapter = _FakeAdapter(
        (_) async => _jsonBody({
          'User': {'Id': 'u'},
        }),
      );
      final client = JellyfinClient(
        _dioWith(adapter),
        JellyfinConfig(serverUrl: 'https://jf.example'),
      );
      await expectLater(
        client.authenticate('bob', 'pw'),
        throwsA(Failure.format),
      );
    });
  });

  group('JellyfinClient.searchItems', () {
    final config = JellyfinConfig(
      serverUrl: 'https://jf.example:8096',
      userId: 'u1',
      accessToken: 'tok123',
    );

    test('sends token header and paging/search params', () async {
      late RequestOptions seen;
      final adapter = _FakeAdapter((options) async {
        seen = options;
        return _jsonBody({'Items': <dynamic>[]});
      });
      final client = JellyfinClient(_dioWith(adapter), config);
      final tracks = await client.searchItems(
        '  hello  ',
        startIndex: 40,
        limit: 20,
      );
      expect(tracks, isEmpty);
      expect(seen.uri.path, '/Items');
      expect(seen.headers['X-Emby-Authorization'], contains('Token="tok123"'));
      final q = seen.uri.queryParameters;
      expect(q['Recursive'], 'true');
      expect(q['IncludeItemTypes'], 'Audio');
      expect(q['EnableImages'], 'true');
      expect(q['Fields'], 'Genres,MediaSources');
      expect(q['SearchTerm'], 'hello');
      expect(q['StartIndex'], '40');
      expect(q['Limit'], '20');
      expect(q['UserId'], 'u1');
    });

    test('blank query omits SearchTerm', () async {
      late RequestOptions seen;
      final adapter = _FakeAdapter((options) async {
        seen = options;
        return _jsonBody({'Items': <dynamic>[]});
      });
      final client = JellyfinClient(_dioWith(adapter), config);
      await client.searchItems('   ');
      expect(seen.uri.queryParameters.containsKey('SearchTerm'), isFalse);
    });
  });

  group('JellyfinClient.playStateReport', () {
    test('POSTs played and DELETEs unplayed, best-effort', () async {
      final methods = <String>[];
      final adapter = _FakeAdapter((options) async {
        methods.add(options.method);
        expect(options.uri.path, '/Users/u1/PlayedItems/item1');
        return _jsonBody({'Ok': true});
      });
      final client = JellyfinClient(
        _dioWith(adapter),
        JellyfinConfig(
          serverUrl: 'https://jf.example',
          userId: 'u1',
          accessToken: 'tok123',
        ),
      );
      expect(await client.playStateReport('item1', true), isTrue);
      expect(
        await client.playStateReport('server:jellyfin:item1', false),
        isTrue,
      );
      expect(methods, ['POST', 'DELETE']);
    });

    test('unconfigured client reports false without traffic', () async {
      final adapter = _FakeAdapter(
        (_) async => throw StateError('no requests expected'),
      );
      final client = JellyfinClient(
        _dioWith(adapter),
        JellyfinConfig(serverUrl: 'https://jf.example'),
      );
      expect(await client.playStateReport('item1', true), isFalse);
      expect(adapter.requests, isEmpty);
    });
  });

  group('Catalog jellyfin feed', () {
    final jfConfig = JellyfinConfig(
      serverUrl: 'https://jf.example:8096',
      userId: 'u1',
      accessToken: 'tok123',
    );

    Catalog catalogWith(
      _FakeAdapter adapter, {
      Future<JellyfinConfig?> Function()? loadJellyfin,
    }) {
      final dio = _dioWith(adapter);
      return Catalog(
        http: dio,
        archive: ArchiveClient(dio),
        loadJellyfin: loadJellyfin,
      );
    }

    test(
      'null loader/config and unconfigured → Failure.access, no traffic',
      () async {
        final adapter = _FakeAdapter(
          (options) async => throw StateError('no requests expected'),
        );
        final noLoader = catalogWith(adapter);
        await expectLater(
          noLoader.browse((query: 'x', provider: 'jellyfin'), 0),
          throwsA(Failure.access),
        );
        final nullConfig = catalogWith(adapter, loadJellyfin: () async => null);
        await expectLater(
          nullConfig.browse((query: 'x', provider: 'jellyfin'), 0),
          throwsA(Failure.access),
        );
        final unconfigured = catalogWith(
          adapter,
          loadJellyfin: () async => JellyfinConfig(serverUrl: 'https://x'),
        );
        await expectLater(
          unconfigured.browse((query: 'x', provider: 'jellyfin'), 0),
          throwsA(Failure.access),
        );
        expect(adapter.requests, isEmpty);
      },
    );

    test('pages: full page → more + next offset+len; partial → done', () async {
      final adapter = _FakeAdapter((options) async {
        final q = options.uri.queryParameters;
        expect(options.uri.path, '/Items');
        expect(q['StartIndex'], '40');
        expect(q['Limit'], '20');
        expect(q['SearchTerm'], 'song');
        return _jsonBody({
          'Items': [
            for (var i = 0; i < 20; i++)
              {
                'Id': 'jf$i',
                'Name': 'Track $i',
                'Artists': ['A'],
              },
          ],
        });
      });
      final catalog = catalogWith(adapter, loadJellyfin: () async => jfConfig);
      final page = await catalog.browse((
        query: 'song',
        provider: 'jellyfin',
      ), 40);
      expect(page.tracks.length, 20);
      expect(page.tracks.first.id, 'server:jellyfin:jf0');
      expect(page.next, 60);
      expect(page.more, isTrue);
    });
  });

  group('settings helpers', () {
    test('normalizeJellyfinUrl adds https and trims slashes', () {
      expect(normalizeJellyfinUrl(''), '');
      expect(normalizeJellyfinUrl('   '), '');
      expect(normalizeJellyfinUrl('nas.local:8096/'), 'https://nas.local:8096');
      expect(normalizeJellyfinUrl('//nas.local'), 'https://nas.local');
      expect(
        normalizeJellyfinUrl('http://nas.local:8096/'),
        'http://nas.local:8096',
      );
      expect(
        normalizeJellyfinUrl(' https://nas.local:8096/// '),
        'https://nas.local:8096',
      );
    });

    test('maskJellyfinToken never leaks the token', () {
      expect(maskJellyfinToken(''), '');
      expect(maskJellyfinToken('tok123'), '••••••••');
    });

    test('tr2 picks by locale', () {
      expect(tr2(const Locale('en'), 'Connect', 'اتصال'), 'Connect');
      expect(tr2(const Locale('ar'), 'Connect', 'اتصال'), 'اتصال');
      expect(tr2(null, 'Connect', 'اتصال'), 'Connect');
    });
  });
}

/// Fake Dio plumbing (pattern copied from wave8_catalog_test.dart).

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
