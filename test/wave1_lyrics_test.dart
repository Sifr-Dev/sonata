import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/lyrics.dart';
import 'package:sonata/domain/verse.dart' show parseLyrics;

const enhancedBody = '''
[ti:Sonata]
[ar:Tester]
[offset:0]
[00:05.50]<00:05.50>Hello <00:05.90>world
[00:07.00][bg:]Ooh
[00:08.00]v1:Lead line
[00:09.00]v2:Answer line
[00:10.00]Original
[00:10.00]Translated
''';

void main() {
  group('Enhanced LRC', () {
    test('word tags carry text and start/end times', () {
      final lines = parseEnhancedLrc(enhancedBody);
      final line = lines.firstWhere((l) => l.startMs == 5500);

      expect(line.text, 'Hello world');
      expect(line.untimed, isFalse);
      expect(line.words, hasLength(2));
      expect(line.words[0].text, 'Hello ');
      expect(line.words[0].startMs, 5500);
      expect(line.words[0].endMs, 5900);
      expect(line.words[1].text, 'world');
      expect(line.words[1].startMs, 5900);
      expect(line.words[1].endMs, isNull);
      // Word texts are authored verbatim, so they rebuild the line.
      expect(line.words.map((w) => w.text).join(), 'Hello world');
      expect(line.endMs, isNull);
    });

    test('wordAt follows word boundaries and tolerates open ends', () {
      final line = parseEnhancedLrc(enhancedBody)
          .firstWhere((l) => l.startMs == 5500);

      expect(line.wordAt(const Duration(milliseconds: 5000)), isNull);
      expect(line.wordAt(const Duration(milliseconds: 5500))?.text, 'Hello ');
      expect(line.wordAt(const Duration(milliseconds: 5899))?.text, 'Hello ');
      expect(line.wordAt(const Duration(milliseconds: 5900))?.text, 'world');
      // The last word has no end, so it stays active to the line's end.
      expect(line.wordAt(const Duration(seconds: 9))?.text, 'world');
    });

    test('bg lines, duet voices and duplicate-timestamp translations', () {
      final lines = parseEnhancedLrc(enhancedBody);
      final timed = lines.where((l) => !l.untimed).toList();

      expect(timed.map((l) => l.startMs), [5500, 7000, 8000, 9000, 10000]);
      expect(timed[1].text, 'Ooh');
      expect(timed[1].background, isTrue);
      expect(timed[2].text, 'Lead line');
      expect(timed[2].voice, 1);
      expect(timed[3].text, 'Answer line');
      expect(timed[3].voice, 2);
      // The repeated stamp is folded into the original as its translation.
      expect(timed.last.text, 'Original');
      expect(timed.last.translation, 'Translated');
      expect(lines, hasLength(8));
    });

    test('untimed headers keep their slots while timed rows sort', () {
      // Untimed rows hold their source slot; timed rows fill the remaining
      // slots in chronological order.
      final interleaved = parseEnhancedLrc('''
[00:20.00]Second
[ti:Title]
[00:05.00]First
''');
      expect(interleaved.map((l) => l.text), ['First', '[ti:Title]', 'Second']);
      expect(interleaved[1].untimed, isTrue);
      expect(interleaved[1].startMs, untimedMs);
      expect(interleaved[0].startMs, 5000);
      expect(interleaved[2].startMs, 20000);

      // The usual file shape keeps headers on top.
      final headed = parseEnhancedLrc('[ti:Title]\n[00:20.00]B\n[00:10.00]A');
      expect(headed.map((l) => l.text), ['[ti:Title]', 'A', 'B']);
      expect(headed.first.untimed, isTrue);
    });

    test('a line with two stamps yields both timings', () {
      final lines = parseEnhancedLrc('[00:20.00][00:30.00]Chorus');
      expect(lines.map((l) => l.startMs), [20000, 30000]);
      expect(lines.every((l) => l.text == 'Chorus'), isTrue);
    });

    test('word-timed duplicates are not mistaken for translations', () {
      final lines = parseEnhancedLrc('''
[00:10.00]<00:10.00>One <00:10.50>two
[00:10.00]<00:10.00>Uno <00:10.50>dos
''');
      expect(lines, hasLength(2));
      expect(lines[0].words, hasLength(2));
      expect(lines[1].words, hasLength(2));
      expect(lines[0].translation, isNull);
    });

    test('[tr:] and [ro:] attach to the previous timed line', () {
      final lines = parseEnhancedLrc('''
[00:10.00]Hola
[00:12.00][tr:]Hello
[00:13.00][ro:]Ola
''');
      expect(lines, hasLength(1));
      expect(lines.single.text, 'Hola');
      expect(lines.single.translation, 'Hello');
      expect(lines.single.romanization, 'Ola');
    });

    test('bare voice prefixes before the timestamp are honoured', () {
      final lines = parseEnhancedLrc('v2:[00:01.00]Hey');
      expect(lines.single.startMs, 1000);
      expect(lines.single.text, 'Hey');
      expect(lines.single.voice, 2);
    });

    test('hundredths parsing matches verse.dart', () {
      final lines = parseEnhancedLrc('[00:05.5]Half\n[01:02:12]Tenths');
      expect(lines.map((l) => l.startMs), [5500, 62120]);
    });
  });

  group('Kugou .krc', () {
    // Constructed from the published krc grammar: [start,duration] then
    // repeated <offset,duration,0>text, offsets relative to the line start.
    const krcBody = '''
[ti:Test Song]
[ar:Singer]
[offset:0]
[1000,2000]<0,400,0>Kugou <400,600,0>word<1000,1000,0>timing
[5000,1500]<0,750,0>Second <750,750,0>line
''';

    test('line and word timings come from the header and segments', () {
      final lines = parseKugou(krcBody);
      final timed = lines.where((l) => !l.untimed).toList();

      expect(timed, hasLength(2));
      expect(timed[0].startMs, 1000);
      expect(timed[0].text, 'Kugou wordtiming');
      expect(timed[0].words.map((w) => w.text), ['Kugou ', 'word', 'timing']);
      expect(timed[0].words.map((w) => w.startMs), [1000, 1400, 2000]);
      expect(timed[0].words.map((w) => w.endMs), [1400, 2000, 3000]);
      expect(timed[0].endMs, 3000);

      expect(timed[1].startMs, 5000);
      expect(timed[1].text, 'Second line');
      expect(timed[1].words[1].startMs, 5750);
      expect(timed[1].words[1].endMs, 6500);
    });

    test('metadata rows are preserved as untimed lines', () {
      final lines = parseKugou(krcBody);
      expect(lines.take(3).map((l) => l.text), [
        '[ti:Test Song]',
        '[ar:Singer]',
        '[offset:0]',
      ]);
      expect(lines.take(3).every((l) => l.untimed), isTrue);
    });

    test('lines without segments stay line-timed', () {
      final lines = parseKugou('[2000,1000]Plain line');
      expect(lines.single.text, 'Plain line');
      expect(lines.single.words, isEmpty);
      expect(lines.single.startMs, 2000);
    });
  });

  group('Legacy interop', () {
    test('stripWordTags removes timestamp tags only', () {
      expect(stripWordTags('<00:01.00>Hello <00:01.50>world'), 'Hello world');
      expect(stripWordTags('no tags here'), 'no tags here');
      expect(stripWordTags('<b>keep</b>'), '<b>keep</b>');
      expect(stripWordTags('[00:01.00]<00:01.00>Hi'), '[00:01.00]Hi');
    });

    test('plainTextOf keeps stamps, drops word tags and prefixes', () {
      final plain = plainTextOf('''
[ti:Title]
[00:10.00]<00:10.00>Hello <00:10.50>world
[00:12.00][bg:]Ooh
''');
      expect(plain, '[ti:Title]\n[00:10.00]Hello world\n[00:12.00]Ooh');
      final verses = parseLyrics(plain);
      expect(verses.map((v) => v.ms), [10000, 12000]);
      expect(verses.first.text, 'Hello world');
    });

    test('lineAt finds the active line', () {
      final lines = parseEnhancedLrc(enhancedBody);
      expect(lineAt(lines, Duration.zero), isNull);
      expect(lineAt(lines, const Duration(milliseconds: 6000))?.startMs, 5500);
      expect(lineAt(lines, const Duration(milliseconds: 9500))?.startMs, 9000);
      expect(lineAt(lines, const Duration(seconds: 60))?.startMs, 10000);
    });
  });

  group('Model', () {
    test('LyricWord equality covers text, start and end', () {
      const a = LyricWord('hi', 10, endMs: 20);
      const b = LyricWord('hi', 10, endMs: 20);
      const c = LyricWord('hi', 10);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(c));
      expect(a.durationMs, 10);
      expect(c.durationMs, 0);
    });

    test('SyncedLine exposes an immutable word list', () {
      final line = SyncedLine(0, 'a b', words: const [LyricWord('a ', 0)]);
      expect(line.hasWords, isTrue);
      expect(line.start, Duration.zero);
      expect(
        () => line.words.add(const LyricWord('b', 100)),
        throwsA(anything),
      );
      expect(line.copyWith(translation: 'x').translation, 'x');
      expect(line.copyWith(translation: 'x').words, hasLength(1));
      expect(line == line.copyWith(), isTrue);
    });
  });

  group('Robustness', () {
    test('empty and whitespace bodies produce no lines', () {
      for (final body in ['', '\n', '   \n\t\n']) {
        expect(parseEnhancedLrc(body), isEmpty);
        expect(parseKugou(body), isEmpty);
        expect(plainTextOf(body), '');
      }
    });

    test('garbage never throws', () {
      const junk = '''
garbage
<not a stamp>
[00:xx]broken
[9999999999999999999999999999:00.00]huge
[1,2]
<1,2,0>orphan
[00:01.00]
''';
      expect(() => parseEnhancedLrc(junk), returnsNormally);
      expect(() => parseKugou(junk), returnsNormally);
      expect(() => plainTextOf(junk), returnsNormally);
      expect(() => stripWordTags(junk), returnsNormally);
      expect(parseEnhancedLrc(''), isEmpty);
      expect(parseEnhancedLrc('only plain text').single.untimed, isTrue);
    });
  });
}
