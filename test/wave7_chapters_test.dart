import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/youtube.dart';
import 'package:sonata/domain/chapters.dart';

void main() {
  group('parseChaptersFromDescription', () {
    test('MM:SS lines in a prose description become chapters with ends', () {
      final chapters = parseChaptersFromDescription('''
My favourite live album, recorded in one take.
Listen carefully — the timestamps below are the chapters.

00:00 Intro
03:45 First Song
07:12 Second Song (Live)
Opening track at 09:00 in the text above is prose, not a chapter.
12:00 Finale
Thanks for listening!
''');
      expect(chapters.map((c) => c.title), [
        'Intro',
        'First Song',
        'Second Song (Live)',
        'Finale',
      ]);
      expect(chapters.map((c) => c.startMs), [0, 225000, 432000, 720000]);
      // Ends: next start; the last chapter stays open without a duration.
      expect(chapters.map((c) => c.endMs), [225000, 432000, 720000, null]);
    });

    test('H:MM:SS lines and mixed forms parse, single-digit minutes too', () {
      final chapters = parseChaptersFromDescription('''
0:00 Opening
1:02:03 Middle Hour
2:00:00 Two Hours In
''');
      expect(chapters.map((c) => c.startMs), [0, 3723000, 7200000]);
      expect(chapters[1].title, 'Middle Hour');
    });

    test('bullets and leading spaces before timestamps are allowed', () {
      final chapters = parseChaptersFromDescription('''
- 00:00 Intro
  • 04:30 Bulkhead
* 08:00 Main
''');
      expect(chapters.map((c) => c.title), ['Intro', 'Bulkhead', 'Main']);
      expect(chapters.map((c) => c.startMs), [0, 270000, 480000]);
    });

    test('first chapter after 10s rejects the whole list', () {
      expect(
        parseChaptersFromDescription('''
00:30 Late Start
05:00 Next
'''),
        isEmpty,
      );
      expect(
        parseChaptersFromDescription('''
00:11 Just Past
05:00 Next
'''),
        isEmpty,
      );
      // Exactly 10s is the boundary and still accepted.
      expect(
        parseChaptersFromDescription('''
00:10 Ten Seconds In
05:00 Next
'''),
        hasLength(2),
      );
    });

    test('a single timestamp (or none) rejects', () {
      expect(parseChaptersFromDescription('00:00 Only One'), isEmpty);
      expect(parseChaptersFromDescription('No timestamps here.'), isEmpty);
      expect(parseChaptersFromDescription(''), isEmpty);
      // One valid chapter plus an untitled row is still only one chapter.
      expect(
        parseChaptersFromDescription('''
00:00 Intro
03:00
'''),
        isEmpty,
      );
    });

    test('non-increasing starts reject the whole list', () {
      expect(
        parseChaptersFromDescription('''
00:00 Intro
03:00 Same Minute
03:00 Duplicate
08:00 Finale
'''),
        isEmpty,
      );
      expect(
        parseChaptersFromDescription('''
00:00 Intro
08:00 Finale First
03:00 Out Of Order
'''),
        isEmpty,
      );
    });

    test('titles keep inner dashes and colons; one leading separator goes', () {
      final chapters = parseChaptersFromDescription('''
00:00 Intro: The Beginning - Part One
01:30 - Second: Wind, Take 2
02:45 Third – Movement (Fast)
04:00 Finale: Reprise - Coda
''');
      expect(chapters.map((c) => c.title), [
        'Intro: The Beginning - Part One',
        'Second: Wind, Take 2',
        'Third – Movement (Fast)',
        'Finale: Reprise - Coda',
      ]);
    });

    test('trailing timestamp-only rows are stripped', () {
      final chapters = parseChaptersFromDescription('''
00:00 Intro
02:00 Song
03:30
05:00 06:00
''');
      expect(chapters.map((c) => c.title), ['Intro', 'Song']);
      expect(chapters.map((c) => c.startMs), [0, 120000]);
    });

    test('invalid clock values are not chapter lines', () {
      final chapters = parseChaptersFromDescription('''
00:00 Intro
00:60 Not A Real Time
02:00 Song
1:99:00 Also Not Real
04:00 Finale
''');
      expect(chapters.map((c) => c.title), ['Intro', 'Song', 'Finale']);
    });

    test('durationMs closes the last chapter and drops starts beyond it', () {
      final chapters = parseChaptersFromDescription('''
00:00 Intro
02:00 Song
09:00 Past The End
''', durationMs: 300000);
      expect(chapters.map((c) => c.title), ['Intro', 'Song']);
      expect(chapters.map((c) => c.endMs), [120000, 300000]);
    });

    test('CRLF descriptions parse', () {
      final chapters = parseChaptersFromDescription(
        '00:00 Intro\r\n02:00 Song\r\n',
      );
      expect(chapters.map((c) => c.startMs), [0, 120000]);
    });
  });

  group('withEnds', () {
    test('fills next-start ends and the duration end', () {
      final chapters = withEnds([
        Chapter('A', 0),
        Chapter('B', 60000, endMs: 12345),
        Chapter('C', 180000),
      ], 240000);
      expect(chapters.map((c) => c.endMs), [60000, 180000, 240000]);
      expect(chapters.map((c) => c.title), ['A', 'B', 'C']);
    });

    test('last end stays null without a usable duration', () {
      final chapters = [Chapter('A', 0), Chapter('B', 60000)];
      expect(withEnds(chapters, null).last.endMs, isNull);
      expect(withEnds(chapters, 0).last.endMs, isNull);
      expect(withEnds(chapters, 60000).last.endMs, isNull);
      expect(withEnds(chapters, 30000).last.endMs, isNull);
    });

    test('empty and single-chapter lists', () {
      expect(withEnds([], 1000), isEmpty);
      expect(withEnds([Chapter('A', 5000)], 9000).single.endMs, 9000);
    });
  });

  group('chapterAt / nextChapter / prevChapter', () {
    final chapters = [
      Chapter('Intro', 5000),
      Chapter('Song', 65000),
      Chapter('Finale', 125000),
    ];

    test('chapterAt finds the playing chapter', () {
      expect(chapterAt(chapters, 0), -1);
      expect(chapterAt(chapters, 4999), -1);
      expect(chapterAt(chapters, 5000), 0);
      expect(chapterAt(chapters, 64999), 0);
      expect(chapterAt(chapters, 65000), 1);
      expect(chapterAt(chapters, 999999), 2);
      expect(chapterAt(const [], 0), -1);
    });

    test('nextChapter steps forward and stops at the last chapter', () {
      expect(nextChapter(chapters, 0), 0);
      expect(nextChapter(chapters, 5000), 1);
      expect(nextChapter(chapters, 124999), 2);
      expect(nextChapter(chapters, 125000), -1);
      expect(nextChapter(const [], 0), -1);
    });

    test('prevChapter restarts the chapter only past the 3s threshold', () {
      // Before the first chapter: nothing.
      expect(prevChapter(chapters, 2000), -1);
      // Exactly 3s into the first chapter: previous is -1.
      expect(prevChapter(chapters, 8000), -1);
      // Past 3s into the first chapter: restart it.
      expect(prevChapter(chapters, 8001), 0);
      // Exactly 3s into Song: go back to Intro.
      expect(prevChapter(chapters, 68000), 0);
      // Past 3s into Song: restart Song.
      expect(prevChapter(chapters, 68001), 1);
      // Deep in the last chapter: restart it.
      expect(prevChapter(chapters, 200000), 2);
      expect(prevChapter(const [], 0), -1);
    });
  });

  group('JSON round-trip', () {
    test('Chapter equality, hashCode and toJson/fromJson', () {
      const chapter = Chapter('Intro', 0, endMs: 60000);
      expect(chapter, Chapter('Intro', 0, endMs: 60000));
      expect(chapter.hashCode, Chapter('Intro', 0, endMs: 60000).hashCode);
      expect(chapter.toJson(), {
        'title': 'Intro',
        'startMs': 0,
        'endMs': 60000,
      });
      expect(Chapter.fromJson(chapter.toJson()), chapter);
      const open = Chapter('Open', 1000);
      expect(open.toJson(), {'title': 'Open', 'startMs': 1000});
      expect(Chapter.fromJson(open.toJson()), open);
      expect(chapter.copyWith(title: 'Renamed').title, 'Renamed');
    });

    test('encodeChapters + chaptersFromJson round-trips a list', () {
      final chapters = [
        Chapter('Intro', 0, endMs: 60000),
        Chapter('Song', 60000),
      ];
      expect(chaptersFromJson(encodeChapters(chapters)), chapters);
      expect(chaptersToJson(chapters), [
        {'title': 'Intro', 'startMs': 0, 'endMs': 60000},
        {'title': 'Song', 'startMs': 60000},
      ]);
    });

    test('chaptersFromJson accepts list and wrapped shapes, skips junk', () {
      expect(
        chaptersFromJson([
          {'title': 'A', 'startMs': 0},
          {'title': '', 'startMs': 1000},
          {'title': 'Negative', 'startMs': -5},
          {'startMs': 2000},
          'not a map',
          {'title': 'B', 'start_ms': 3000, 'endMs': 4000},
        ]).map((c) => c.title),
        ['A', 'B'],
      );
      expect(
        chaptersFromJson({
          'chapters': [
            {'title': 'A', 'startMs': 0},
          ],
        }),
        [Chapter('A', 0)],
      );
      expect(chaptersFromJson(null), isEmpty);
      expect(chaptersFromJson(''), isEmpty);
      expect(chaptersFromJson('not json'), isEmpty);
      expect(chaptersFromJson(42), isEmpty);
    });
  });

  group('extractVideoDescription', () {
    test('shortDescription is unescaped (newlines, quotes, unicode)', () {
      const html =
          '{"videoDetails":{"shortDescription":"00:00 Caf\\u00e9 \\"Live\\"'
          '\\n01:30 Next\\tTabbed\\n03:00 End"}}';
      expect(
        extractVideoDescription(html),
        '00:00 Café "Live"\n01:30 Next\tTabbed\n03:00 End',
      );
    });

    test('simpleText description is the fallback', () {
      const html =
          '<x>{"description":{"simpleText":"00:00 Intro\\n02:00 Song"}}'
          '</x>';
      expect(extractVideoDescription(html), '00:00 Intro\n02:00 Song');
    });

    test('empty shortDescription falls through to simpleText', () {
      const html =
          '{"shortDescription":"","description":{"simpleText":"fallback"}}';
      expect(extractVideoDescription(html), 'fallback');
    });

    test('no description shapes yields null', () {
      expect(extractVideoDescription('<html>nothing</html>'), isNull);
      expect(
        extractVideoDescription(
          '{"description":{"runs":[{"text":"00:00 Intro"}]}}',
        ),
        isNull,
      );
    });
  });

  group('YoutubeStreams.fetchChapters', () {
    test('parses chapters out of a watch page', () async {
      const description = '00:00 Intro\n02:30 Song\n05:00 Finale';
      final html =
          '<script>{"videoDetails":{"shortDescription":'
          '${jsonEncode(description)}}}</script>';
      final adapter = _HtmlAdapter(html);
      final dio = Dio()..httpClientAdapter = adapter;
      final chapters = await YoutubeStreams(dio).fetchChapters('dQw4w9WgXcQ');

      expect(adapter.lastUri.path, '/watch');
      expect(adapter.lastUri.queryParameters['v'], 'dQw4w9WgXcQ');
      expect(chapters.map((c) => c.title), ['Intro', 'Song', 'Finale']);
      expect(chapters.map((c) => c.startMs), [0, 150000, 300000]);
    });

    test('pages without chapters yield []', () async {
      final dio = Dio()
        ..httpClientAdapter = _HtmlAdapter(
          '<html>{"shortDescription":"no chapters here"}</html>',
        );
      expect(await YoutubeStreams(dio).fetchChapters('dQw4w9WgXcQ'), isEmpty);
      final empty = Dio()..httpClientAdapter = _HtmlAdapter('');
      expect(await YoutubeStreams(empty).fetchChapters('dQw4w9WgXcQ'), isEmpty);
    });

    test('network failure and invalid ids yield [] (best-effort)', () async {
      final failing = Dio()..httpClientAdapter = _ThrowingAdapter();
      expect(
        await YoutubeStreams(failing).fetchChapters('dQw4w9WgXcQ'),
        isEmpty,
      );
      final adapter = _HtmlAdapter('unused');
      final dio = Dio()..httpClientAdapter = adapter;
      expect(await YoutubeStreams(dio).fetchChapters('not-an-id'), isEmpty);
      expect(adapter.calls, 0);
    });
  });
}

/// Serves one canned HTML body and records the request URI.
class _HtmlAdapter implements HttpClientAdapter {
  _HtmlAdapter(this.html);

  final String html;
  late Uri lastUri;
  var calls = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    lastUri = options.uri;
    return ResponseBody.fromString(
      html,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }
}

class _ThrowingAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw StateError('network down');
  }
}
