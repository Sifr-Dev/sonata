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

    test('audius: gated, deleted, conditional and unstreamable are dropped', () {
      expect(Track.audius(audiusRow('x1', extra: {'is_stream_gated': true})), isNull);
      expect(Track.audius(audiusRow('x2', extra: {'is_delete': true})), isNull);
      expect(
        Track.audius(audiusRow('x3', extra: {'stream_conditions': {'tip': 1}})),
        isNull,
      );
      expect(
        Track.audius(audiusRow('x4', extra: {'is_streamable': false})),
        isNull,
      );
      expect(Track.audius(audiusRow('not an id!')), isNull);
    });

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

    test('clock formats mm:ss and h:mm:ss', () {
      expect(clock(Duration.zero), '00:00');
      expect(clock(const Duration(seconds: 65)), '01:05');
      expect(clock(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    });
  });

  group('Catalog pagination', () {
    test('trending: full page advances offset and reports more', () async {
      final adapter = FakeAdapter({
        'data': [for (var i = 0; i < 20; i++) audiusRow('id$i')],
      });
      final catalog = Catalog(Dio()..httpClientAdapter = adapter);

      final page = await catalog.browse((query: '', radio: false), 0);

      expect(page.tracks, hasLength(20));
      expect(page.next, 20);
      expect(page.more, isTrue);
      expect(adapter.lastUri!.path, contains('/trending'));
    });

    test('search: query is forwarded and short page ends pagination', () async {
      final adapter = FakeAdapter({
        'data': [audiusRow('only')],
      });
      final catalog = Catalog(Dio()..httpClientAdapter = adapter);

      final page = await catalog.browse((query: 'chopin', radio: false), 40);

      expect(page.tracks.single.title, 'Track only');
      expect(page.more, isFalse);
      expect(page.next, 41);
      expect(adapter.lastUri!.queryParameters['query'], 'chopin');
      expect(adapter.lastUri!.queryParameters['offset'], '40');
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
      expect(songs.map((t) => t.id), [
        contains('3'),
        contains('2'),
      ]);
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

    test('arrange respects duration budget and alternates artists', () {
      Track t(String id, String artist, int ms, {int year = 2020}) => Track(
        id,
        id,
        artist,
        ms: ms,
        year: year,
        format: 'audio/mpeg',
      );
      final pool = [
        t('a1', 'A', 600000),
        t('a2', 'A', 60000),
        t('b1', 'B', 120000),
        t('old', 'C', 60000, year: 1800),
      ];
      final result = Arranger.arrange(
        (terms: const [], minutes: 4, before: 0),
        pool,
      );
      // 10-minute A track exceeds the 4-minute budget; remaining
      // A/B tracks alternate artists and fit inside 4 minutes.
      expect(result.map((e) => e.id), ['a2', 'b1', 'old']);
      // A year cutoff keeps only recordings from before that year.
      final historic = Arranger.arrange(
        (terms: const [], minutes: 0, before: 1950),
        pool,
      );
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
