import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/catalog.dart';
import 'package:sonata/data/jellyfin.dart';
import 'package:sonata/domain/track.dart';

/// Records the last request and serves one canned payload/status.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.payload, {this.statusCode = 200});
  final Object payload;
  final int statusCode;
  Uri? lastUri;
  String? lastMethod;
  Object? lastData;
  Map<String, dynamic>? lastHeaders;

  String? get sentAuthHeader =>
      lastHeaders?['X-Emby-Authorization']?.toString();

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastUri = options.uri;
    lastMethod = options.method;
    lastData = options.data;
    lastHeaders = options.headers;
    return ResponseBody.fromString(
      jsonEncode(payload),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

JellyfinConfig testConfig() => JellyfinConfig(
  serverUrl: 'http://jelly.local:8096/',
  userId: 'user42',
  accessToken: 'tok123',
  userName: 'Me',
);

Dio dioWith(FakeAdapter adapter) => Dio()..httpClientAdapter = adapter;

/// One fixture item: album-tagged art, two artists, 200 s runtime
/// (2,000,000,000 ticks @ 100 ns).
Map<String, dynamic> itemRow(
  String id, {
  String? albumId,
  String? albumTag,
  String? ownTag,
}) => <String, dynamic>{
  'Id': id,
  'Name': 'Song $id',
  'Artists': <dynamic>['Artist A', 'Artist B'],
  'Album': 'Album $id',
  'AlbumId': ?albumId,
  'AlbumPrimaryImageTag': ?albumTag,
  if (ownTag != null) 'ImageTags': <String, dynamic>{'Primary': ownTag},
  'RunTimeTicks': 2000000000,
  'IndexNumber': 3,
  'ParentIndexNumber': 1,
  'ProductionYear': 1999,
  'Genres': <dynamic>['Rock', 'Live'],
};

Map<String, dynamic> itemsBody(List<Map<String, dynamic>> items) =>
    <String, dynamic>{
      'Items': items,
      'TotalRecordCount': items.length,
      'StartIndex': 0,
    };

void main() {
  group('Jellyfin parsing', () {
    test('items map to server:jellyfin tracks with baked-in URLs', () {
      final tracks = parseJellyfinItems(
        itemsBody([
          itemRow('item1', albumId: 'alb1', albumTag: 'albt'), // 200s
        ]),
        testConfig(),
      );
      final track = tracks.single;
      // The `server:` prefix is load-bearing: it is what makes
      // Track.source == server and Track.uri parse Track.url instead
      // of falling back to the Audius URL builder.
      expect(track.id, 'server:jellyfin:item1');
      expect(jellyfinItemIdOf(track.id), 'item1');
      expect(isJellyfinTrack(track.id), isTrue);
      expect(isJellyfinTrack('server:s1'), isFalse);
      expect(track.source, Source.server);
      expect(track.isFullLength, isTrue);
      expect(track.title, 'Song item1');
      expect(track.artist, 'Artist A, Artist B');
      expect(track.album, 'Album item1');
      expect(track.ms, 200000);
      expect(track.year, 1999);
      expect(track.number, 3);
      expect(track.disc, 1);
      expect(track.genre, 'Rock, Live');
      expect(
        track.art,
        'http://jelly.local:8096/Items/alb1/Images/Primary'
        '?tag=albt&maxWidth=512&api_key=tok123',
      );
      expect(
        track.url,
        'http://jelly.local:8096/Audio/item1/stream'
        '?api_key=tok123&container=mp3',
      );
      expect(track.uri, Uri.parse(track.url));
      expect(track.uri.path, '/Audio/item1/stream');
      expect(track.uri.queryParameters['api_key'], 'tok123');
    });

    test('own Primary image wins over the album image', () {
      final tracks = parseJellyfinItems(
        itemsBody([
          itemRow('item9', albumId: 'alb9', albumTag: 'albt', ownTag: 'ownt'),
        ]),
        testConfig(),
      );
      expect(
        tracks.single.art,
        contains('/Items/item9/Images/Primary?tag=ownt'),
      );
    });

    test('no image tags means no art; missing Id rows are skipped', () {
      final tracks = parseJellyfinItems(
        itemsBody([
          itemRow('item2'),
          <String, dynamic>{'Name': 'No id row'},
        ]),
        testConfig(),
      );
      expect(tracks, hasLength(1));
      expect(tracks.single.art, '');
      expect(tracks.single.id, 'server:jellyfin:item2');
    });

    test('empty Items parses to an empty list', () {
      expect(parseJellyfinItems(itemsBody([]), testConfig()), isEmpty);
    });

    test('malformed bodies throw Failure.format', () {
      expect(
        () => parseJellyfinItems(<String, dynamic>{}, testConfig()),
        throwsA(Failure.format),
      );
      expect(
        () => parseJellyfinItems('nope', testConfig()),
        throwsA(Failure.format),
      );
    });
  });

  group('Jellyfin auth', () {
    test('header carries client/device/version/token', () {
      final header = jellyfinAuthHeader('tok123');
      expect(header, contains('MediaBrowser Client="Sonata"'));
      expect(header, contains('Device="Sonata"'));
      expect(header, contains('DeviceId="sonata-android"'));
      expect(header, contains('Version="0.9.3"'));
      expect(header, contains('Token="tok123"'));
      // Pre-auth (empty token) omits the Token segment.
      expect(jellyfinAuthHeader(''), isNot(contains('Token=')));
    });

    test('authenticate posts credentials and parses token/user', () async {
      final adapter = FakeAdapter({
        'AccessToken': 'fresh-token',
        'User': {'Id': 'user42', 'Name': 'Me'},
      });
      final client = JellyfinClient(
        dioWith(adapter),
        JellyfinConfig(serverUrl: 'http://jelly.local:8096'),
      );
      final config = await client.authenticate('me', 'pw');
      expect(config.accessToken, 'fresh-token');
      expect(config.userId, 'user42');
      expect(config.userName, 'Me');
      expect(config.serverUrl, 'http://jelly.local:8096');
      expect(config.isConfigured, isTrue);

      expect(adapter.lastMethod, 'POST');
      expect(adapter.lastUri!.path, '/Users/AuthenticateByName');
      expect(adapter.lastData, {'Username': 'me', 'Pw': 'pw'});
      final sent = adapter.sentAuthHeader;
      expect(sent, contains('Client="Sonata"'));
      expect(sent, isNot(contains('Token=')));
    });

    test('parseJellyfinAuth rejects tokenless bodies', () {
      expect(
        () => parseJellyfinAuth({
          'User': {'Id': 'u'},
        }, 'http://x'),
        throwsA(Failure.format),
      );
    });
  });

  group('Jellyfin catalog feed', () {
    test('browse searches audio items with auth + paging params', () async {
      final adapter = FakeAdapter(
        itemsBody([itemRow('a1', albumId: 'alb1', albumTag: 't')]),
      );
      final catalog = Catalog(
        dioWith(adapter),
        loadJellyfin: () async => testConfig(),
      );
      final page = await catalog.browse((
        query: 'chopin',
        provider: 'jellyfin',
      ), 40);
      expect(page.tracks.single.source, Source.server);
      expect(page.tracks.single.id, 'server:jellyfin:a1');
      expect(page.more, isFalse);
      expect(page.next, 41);

      expect(adapter.lastUri!.path, '/Items');
      final q = adapter.lastUri!.queryParameters;
      expect(q['SearchTerm'], 'chopin');
      expect(q['IncludeItemTypes'], 'Audio');
      expect(q['Recursive'], 'true');
      expect(q['StartIndex'], '40');
      expect(q['Limit'], '${Catalog.size}');
      expect(q['UserId'], 'user42');
      final sent = adapter.sentAuthHeader;
      expect(sent, contains('Token="tok123"'));
      expect(sent, contains('Client="Sonata"'));
    });

    test('full page reports more and advances by page size', () async {
      final adapter = FakeAdapter(
        itemsBody([for (var i = 0; i < Catalog.size; i++) itemRow('id$i')]),
      );
      final catalog = Catalog(
        dioWith(adapter),
        loadJellyfin: () async => testConfig(),
      );
      final page = await catalog.browse((query: '', provider: 'jellyfin'), 0);
      expect(page.tracks, hasLength(Catalog.size));
      expect(page.more, isTrue);
      expect(page.next, Catalog.size);
      // Blank query omits SearchTerm (whole-library listing).
      expect(
        adapter.lastUri!.queryParameters.containsKey('SearchTerm'),
        isFalse,
      );
    });

    test('empty result is an empty, final page', () async {
      final catalog = Catalog(
        dioWith(FakeAdapter(itemsBody([]))),
        loadJellyfin: () async => testConfig(),
      );
      final page = await catalog.browse((
        query: 'nothing matches',
        provider: 'jellyfin',
      ), 0);
      expect(page.tracks, isEmpty);
      expect(page.more, isFalse);
      expect(page.next, 0);
    });

    test('401 maps to Failure.access through the catalog', () async {
      final catalog = Catalog(
        dioWith(FakeAdapter({'error': 'unauthorized'}, statusCode: 401)),
        loadJellyfin: () async => testConfig(),
      );
      await expectLater(
        catalog.browse((query: 'x', provider: 'jellyfin'), 0),
        throwsA(Failure.access),
      );
    });

    test('null or tokenless config fails access without a request', () async {
      final adapter = FakeAdapter(itemsBody([]));
      final noLoader = Catalog(dioWith(adapter));
      await expectLater(
        noLoader.browse((query: 'x', provider: 'jellyfin'), 0),
        throwsA(Failure.access),
      );
      final tokenless = Catalog(
        dioWith(adapter),
        loadJellyfin: () async => JellyfinConfig(serverUrl: 'http://x'),
      );
      await expectLater(
        tokenless.browse((query: 'x', provider: 'jellyfin'), 0),
        throwsA(Failure.access),
      );
      expect(adapter.lastUri, isNull);
    });
  });

  group('Jellyfin play-state report', () {
    test('played posts to PlayedItems with the raw item id', () async {
      final adapter = FakeAdapter({}, statusCode: 204);
      final client = JellyfinClient(dioWith(adapter), testConfig());
      expect(
        await client.playStateReport('server:jellyfin:item1', true),
        isTrue,
      );
      expect(adapter.lastMethod, 'POST');
      expect(adapter.lastUri!.path, '/Users/user42/PlayedItems/item1');
    });

    test('unplayed deletes; failures are best-effort false', () async {
      final adapter = FakeAdapter({}, statusCode: 204);
      final client = JellyfinClient(dioWith(adapter), testConfig());
      expect(
        await client.playStateReport('server:jellyfin:item1', false),
        isTrue,
      );
      expect(adapter.lastMethod, 'DELETE');

      final failing = JellyfinClient(
        dioWith(FakeAdapter({}, statusCode: 500)),
        testConfig(),
      );
      expect(
        await failing.playStateReport('server:jellyfin:item1', true),
        isFalse,
      );
      // Non-Jellyfin ids never reach the wire.
      expect(await client.playStateReport('server:s1', true), isFalse);
      expect(await client.playStateReport('audio:abc', true), isFalse);
    });
  });

  group('Jellyfin config storage', () {
    test('round-trips through injected secure storage', () async {
      final backing = <String, String>{};
      final store = JellyfinStore(
        read: (k) async => backing[k],
        write: (k, v) async => backing[k] = v,
        delete: (k) async => backing.remove(k),
      );
      await store.put(testConfig());
      expect(await store.read(), testConfig());
      expect(backing['jellyfin_token'], 'tok123');

      // Putting an unconfigured config deletes the keys, like
      // ServerStore.put does for empty fields.
      await store.put(JellyfinConfig(serverUrl: ''));
      expect(backing, isEmpty);
      expect((await store.read()).isConfigured, isFalse);
    });

    test('serverUrl trailing slashes are trimmed at construction', () {
      expect(
        JellyfinConfig(serverUrl: 'http://x:8096///').serverUrl,
        'http://x:8096',
      );
      expect(JellyfinConfig(serverUrl: '  http://x/ ').serverUrl, 'http://x');
    });
  });
}
