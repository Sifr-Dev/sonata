import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/catalog.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/domain/verse.dart';

/// Serves canned LRCLIB `/api/get` and `/api/search` responses and records
/// every request (path + time) so scoring, short-circuiting, coalescing
/// and rate-limit behavior can be asserted.
class LrclibAdapter implements HttpClientAdapter {
  LrclibAdapter({
    this.getPayload,
    this.getStatus = 200,
    this.searchPayload = const [],
    this.searchStatus = 200,
  });

  Object? getPayload;
  int getStatus;
  Object? searchPayload;
  int searchStatus;

  final List<({String path, DateTime at})> calls = [];

  int callsTo(String path) => calls.where((c) => c.path == path).length;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final isGet = options.path.contains('/api/get');
    calls.add((path: isGet ? '/api/get' : '/api/search', at: DateTime.now()));
    final payload = isGet ? getPayload : searchPayload;
    final status = isGet ? getStatus : searchStatus;
    return ResponseBody.fromString(
      jsonEncode(payload ?? const {}),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

Map<String, dynamic> lrclibRow({
  String trackName = 'Blue Sky',
  String artistName = 'Ada',
  String albumName = 'Album',
  int duration = 200,
  String? syncedLyrics,
  String? plainLyrics,
  bool? instrumental,
}) => <String, dynamic>{
  'trackName': trackName,
  'artistName': artistName,
  'albumName': albumName,
  'duration': duration,
  'syncedLyrics': ?syncedLyrics,
  'plainLyrics': ?plainLyrics,
  'instrumental': ?instrumental,
};

Track song({
  String id = 'content://media/external/audio/media/1',
  String title = 'Blue Sky',
  String artist = 'Ada',
  int ms = 200000,
}) => Track(id, title, artist, album: 'Album', ms: ms);

({Catalog catalog, LrclibAdapter adapter}) wired(LrclibAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return (catalog: Catalog(dio), adapter: adapter);
}

void main() {
  group('LRCLIB candidate scoring', () {
    test('search hit with closer duration beats get hit', () async {
      final w = wired(
        LrclibAdapter(
          getPayload: lrclibRow(
            duration: 245,
            syncedLyrics: '[00:01.00]far version',
          ),
          searchPayload: [
            lrclibRow(duration: 245, syncedLyrics: '[00:01.00]far version'),
            lrclibRow(duration: 200, syncedLyrics: '[00:01.00]exact version'),
          ],
        ),
      );
      final lines = await w.catalog.fetchSyncedLines(song());
      expect(lines.map((l) => l.text), ['exact version']);
      expect(w.adapter.callsTo('/api/search'), 1);
    });

    test('search hit with exact title beats karaoke get hit', () async {
      final w = wired(
        LrclibAdapter(
          getPayload: lrclibRow(
            trackName: 'Blue Sky Karaoke Version',
            syncedLyrics: '[00:01.00]karaoke',
          ),
          searchPayload: [
            lrclibRow(
              trackName: 'Blue Sky Karaoke',
              syncedLyrics: '[00:01.00]karaoke',
            ),
            lrclibRow(syncedLyrics: '[00:01.00]real lyrics'),
          ],
        ),
      );
      final lines = await w.catalog.fetchSyncedLines(song());
      expect(lines.map((l) => l.text), ['real lyrics']);
    });

    test('exact get hit short-circuits search', () async {
      final w = wired(
        LrclibAdapter(
          getPayload: lrclibRow(syncedLyrics: '[00:01.00]direct hit'),
          searchPayload: [
            lrclibRow(syncedLyrics: '[00:01.00]must not be fetched'),
          ],
        ),
      );
      final body = await w.catalog.lyrics(song());
      expect(body, contains('direct hit'));
      expect(w.adapter.callsTo('/api/get'), 1);
      expect(w.adapter.callsTo('/api/search'), 0);
    });

    test('get 404 falls back to search; no hits anywhere gives null', () async {
      final miss = wired(LrclibAdapter(getPayload: const {}, getStatus: 404));
      expect(await miss.catalog.lyrics(song()), isNull);
      expect(await miss.catalog.fetchSyncedLines(song()), isEmpty);
      expect(miss.adapter.callsTo('/api/search'), 2);

      final hit = wired(
        LrclibAdapter(
          getPayload: const {},
          getStatus: 404,
          searchPayload: [lrclibRow(syncedLyrics: '[00:03.00]from search')],
        ),
      );
      final lines = await hit.catalog.fetchSyncedLines(song());
      expect(lines.map((l) => l.text), ['from search']);
    });

    test('plainLyrics candidate is used when syncedLyrics is absent', () async {
      final w = wired(
        LrclibAdapter(
          getPayload: lrclibRow(plainLyrics: 'just some plain words'),
        ),
      );
      final lines = await w.catalog.fetchSyncedLines(song());
      expect(lines, hasLength(1));
      expect(lines.single.untimed, isTrue);
      expect(lines.single.text, 'just some plain words');
    });
  });

  group('fetchSyncedLines parsing', () {
    test('enhanced word tags are preserved end to end', () async {
      const enhanced = '[00:01.00]<00:01.00>Hel<00:01.50>lo <00:02.00>world';
      final w = wired(
        LrclibAdapter(getPayload: lrclibRow(syncedLyrics: enhanced)),
      );
      final track = song();

      final lines = await w.catalog.fetchSyncedLines(track);
      expect(lines, hasLength(1));
      expect(lines.single.text, 'Hello world');
      expect(lines.single.words.map((word) => word.startMs), [
        1000,
        1500,
        2000,
      ]);
      expect(
        lines.single.wordAt(const Duration(milliseconds: 1600))?.text,
        'lo ',
      );

      // The legacy String API keeps the raw body (word tags included) so
      // the DB lyric cache and the Lyrics screen retain word timings.
      final body = await w.catalog.lyrics(track);
      expect(body, enhanced);
    });

    test('plain synced lyrics still parse', () async {
      final w = wired(
        LrclibAdapter(
          getPayload: lrclibRow(
            syncedLyrics: '[00:20.00]Second\n[00:05.50]First',
          ),
        ),
      );
      final lines = await w.catalog.fetchSyncedLines(song());
      expect(lines.map((l) => l.startMs), [5500, 20000]);
      expect(lines.map((l) => l.text), ['First', 'Second']);
      expect(lines.every((l) => l.words.isEmpty), isTrue);
    });
  });

  group('rate limiting + in-flight coalescing', () {
    test('first call is not delayed; the next request waits out the '
        'minimum interval', () async {
      final w = wired(
        LrclibAdapter(getPayload: lrclibRow(syncedLyrics: '[00:01.00]one')),
      );
      final stopwatch = Stopwatch()..start();
      await w.catalog.fetchSyncedLines(song());
      final firstElapsed = stopwatch.elapsed;
      // The first request must not sleep out the 300 ms interval.
      expect(firstElapsed, lessThan(const Duration(milliseconds: 250)));

      await w.catalog.fetchSyncedLines(
        song(id: 'content://media/external/audio/media/2', title: 'Other'),
      );
      final gap = w.adapter.calls[1].at.difference(w.adapter.calls[0].at);
      expect(gap, greaterThanOrEqualTo(const Duration(milliseconds: 250)));
    });

    test('concurrent lookups for one track share a single request', () async {
      final w = wired(
        LrclibAdapter(getPayload: lrclibRow(syncedLyrics: '[00:01.00]shared')),
      );
      final track = song();
      final first = w.catalog.fetchSyncedLines(track);
      final second = w.catalog.fetchSyncedLines(track);
      final results = await Future.wait([first, second]);
      expect(results.first.map((l) => l.text), ['shared']);
      expect(results.last.map((l) => l.text), ['shared']);
      expect(w.adapter.calls, hasLength(1));
    });
  });

  group('parseLyrics over the enhanced parser', () {
    test('timed lyrics are parsed and sorted by timestamp', () {
      final verses = parseLyrics('[00:20.00]Second\n[00:05.50]First');
      expect(verses.map((v) => v.ms), [5500, 20000]);
      expect(verses.first.text, 'First');
    });

    test('untimed text stays one plain verse, verbatim', () {
      const body = 'line one\n\nline two';
      final verses = parseLyrics(body);
      expect(verses.single.ms, -1);
      expect(verses.single.text, body);
    });

    test('word tags are stripped from verse text', () {
      final verses = parseLyrics(
        '[00:01.00]<00:01.00>Hel<00:01.50>lo <00:02.00>world',
      );
      expect(verses.single.ms, 1000);
      expect(verses.single.text, 'Hello world');
    });
  });
}
