import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/catalog/catalog.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => _handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Object? payload) => ResponseBody.fromString(
  jsonEncode(payload),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

void main() {
  group('SubsonicStore', () {
    test('round-trips put/read and clears', () async {
      final backing = <String, String>{};
      final store = SubsonicStore(
        read: (key) async => backing[key],
        write: (key, value) async => backing[key] = value,
        delete: (key) async => backing.remove(key),
      );

      expect(await store.read(), isNull);

      await store.put((
        serverUrl: 'https://music.example.com',
        user: 'sifr',
        password: 'secret',
      ));
      final config = await store.read();
      expect(config, isNotNull);
      expect(config!.serverUrl, 'https://music.example.com');
      expect(config.user, 'sifr');
      expect(config.password, 'secret');

      await store.clear();
      expect(await store.read(), isNull);
      expect(backing, isEmpty);
    });

    test('empty user deletes the key and reads back null', () async {
      final backing = <String, String>{};
      final store = SubsonicStore(
        read: (key) async => backing[key],
        write: (key, value) async => backing[key] = value,
        delete: (key) async => backing.remove(key),
      );
      await store.put((
        serverUrl: 'https://music.example.com',
        user: 'sifr',
        password: 'secret',
      ));
      await store.put((
        serverUrl: 'https://music.example.com',
        user: '',
        password: '',
      ));
      expect(await store.read(), isNull);
    });
  });

  group('Catalog server feed via loadServer', () {
    test('serves search3 results when the store has a config', () async {
      final backing = <String, String>{};
      final store = SubsonicStore(
        read: (key) async => backing[key],
        write: (key, value) async => backing[key] = value,
        delete: (key) async => backing.remove(key),
      );
      await store.put((
        serverUrl: 'https://music.example.com',
        user: 'sifr',
        password: 'secret',
      ));

      final adapter = _FakeAdapter((options) async {
        expect(options.uri.path, contains('/rest/search3.view'));
        expect(options.uri.queryParameters['u'], 'sifr');
        return _jsonBody({
          'subsonic-response': {
            'status': 'ok',
            'searchResult3': {
              'song': [
                {
                  'id': 'srv1',
                  'title': 'Server Song',
                  'artist': 'Server Artist',
                  'album': 'Server Album',
                  'duration': 200,
                },
              ],
            },
          },
        });
      });
      final http = Dio()..httpClientAdapter = adapter;
      final catalog = Catalog(
        http: http,
        archive: ArchiveClient(http),
        loadServer: () => store.read(),
      );

      final page = await catalog.browse((
        query: 'server',
        provider: 'server',
      ), 0);
      expect(page.tracks, hasLength(1));
      expect(page.tracks.single.title, 'Server Song');
      expect(page.tracks.single.id, startsWith('server:'));
      expect(page.more, isFalse);
    });

    test(
      'unconfigured store throws Failure.access with zero traffic',
      () async {
        var calls = 0;
        final adapter = _FakeAdapter((options) async {
          calls++;
          return _jsonBody({});
        });
        final http = Dio()..httpClientAdapter = adapter;
        final catalog = Catalog(
          http: http,
          archive: ArchiveClient(http),
          loadServer: () async => null,
        );

        await expectLater(
          catalog.browse((query: 'x', provider: 'server'), 0),
          throwsA(predicate((e) => e.toString().contains('access'))),
        );
        expect(calls, 0);
      },
    );
  });
}
