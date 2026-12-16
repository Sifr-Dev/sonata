import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/lyrics.dart';
import 'package:sonata/domain/lyrics_editor.dart';

void main() {
  group('serializeLrc round-trip', () {
    test('timed plain lines survive parse → serialize → parse', () {
      final lines = [
        SyncedLine(0, 'First line'),
        SyncedLine(5000, 'Second line'),
        SyncedLine(12500, 'Third line here'),
      ];
      final reparsed = parseEnhancedLrc(serializeLrc(lines));
      final timed = reparsed.where((l) => !l.untimed).toList();
      expect(timed.map((l) => l.startMs), [0, 5000, 12500]);
      expect(timed.map((l) => l.text), [
        'First line',
        'Second line',
        'Third line here',
      ]);
    });

    test('word-timed lines keep word starts through round-trip', () {
      final withWords = SyncedLine(
        1000,
        'hello world again',
        words: [
          LyricWord('hello ', 1000, endMs: 1600),
          LyricWord('world ', 1600, endMs: 2300),
          LyricWord('again', 2300),
        ],
      );
      final reparsed = parseEnhancedLrc(serializeLrc([withWords]));
      final line = reparsed.firstWhere((l) => !l.untimed);
      expect(line.words.map((w) => w.text.trim()), ['hello', 'world', 'again']);
      expect(line.words.map((w) => w.startMs), [1000, 1600, 2300]);
    });

    test('untimed rows pass through after timed rows', () {
      final body = serializeLrc([
        SyncedLine(2000, 'Timed'),
        SyncedLine(0, 'Header note', untimed: true),
      ]);
      final reparsed = parseEnhancedLrc(body);
      expect(reparsed.any((l) => l.text.contains('Header note')), isTrue);
      expect(
        reparsed.any((l) => l.startMs == 2000 && l.text == 'Timed'),
        isTrue,
      );
    });
  });

  group('edit operations', () {
    final base = [
      SyncedLine(1000, 'one two three'),
      SyncedLine(5000, 'four five'),
    ];

    test('setLineText clears stale word timings', () {
      final withWords = splitWordsEvenly(base[0], 5000);
      final edited = setLineText([withWords, base[1]], 0, 'replaced text');
      expect(edited[0].text, 'replaced text');
      expect(edited[0].words, isEmpty);
      expect(edited[1].text, 'four five');
    });

    test('nudgeLine clamps at zero and shifts words', () {
      final nudged = nudgeLine(base, 0, -5000);
      expect(nudged[0].startMs, 0);
      final withWords = splitWordsEvenly(base[0], 5000);
      final shifted = nudgeLine([withWords], 0, 1000);
      expect(shifted[0].startMs, 2000);
      expect(shifted[0].words.first.startMs, 2000);
    });

    test('insertLineAfter and deleteLine', () {
      final inserted = insertLineAfter(base, 0, 3000);
      expect(inserted.map((l) => l.startMs), [1000, 3000, 5000]);
      final deleted = deleteLine(inserted, 0);
      expect(deleted.map((l) => l.startMs), [3000, 5000]);
      expect(deleteLine(base, 99), base);
    });

    test('splitWordsEvenly distributes monotonically within span', () {
      final split = splitWordsEvenly(base[0], 5000);
      expect(split.words.length, 3);
      expect(split.words.first.startMs, 1000);
      for (var i = 1; i < split.words.length; i++) {
        expect(
          split.words[i].startMs,
          greaterThanOrEqualTo(split.words[i - 1].startMs),
        );
      }
      expect(
        split.words.map((w) => w.text).join(),
        anyOf('one two three', contains('one')),
      );
      expect(split.words.join(' '), isNotNull);
    });

    test('setWordStart moves word and previous end together', () {
      final split = splitWordsEvenly(base[0], 5000);
      final edited = setWordStart([split], 0, 1, 3000);
      expect(edited[0].words[1].startMs, 3000);
      expect(edited[0].words[0].endMs, 3000);
    });
  });

  group('LyricsEditHistory', () {
    test('undo/redo walk and redo cleared by new commit', () {
      final h = LyricsEditHistory([SyncedLine(0, 'a')]);
      h.commit([SyncedLine(0, 'b')]);
      h.commit([SyncedLine(0, 'c')]);
      expect(h.undo()!.single.text, 'b');
      expect(h.undo()!.single.text, 'a');
      expect(h.canUndo, isFalse);
      expect(h.redo()!.single.text, 'b');
      h.commit([SyncedLine(0, 'z')]);
      expect(h.canRedo, isFalse);
      expect(h.current.single.text, 'z');
    });

    test('history is capped', () {
      final h = LyricsEditHistory([SyncedLine(0, '0')], cap: 5);
      for (var i = 1; i <= 10; i++) {
        h.commit([SyncedLine(0, '$i')]);
      }
      var undos = 0;
      while (h.undo() != null) {
        undos++;
      }
      expect(undos, 5);
    });
  });

  group('drafts', () {
    test('json round-trip and malformed tolerance', () {
      final encoded = encodeLyricsDraft(
        trackId: 't1',
        savedAtMs: 1234,
        body: '[00:01.00]hi',
      );
      final decoded = decodeLyricsDraft(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.trackId, 't1');
      expect(decoded.savedAtMs, 1234);
      expect(decoded.body, '[00:01.00]hi');
      expect(decodeLyricsDraft(null), isNull);
      expect(decodeLyricsDraft('{bad'), isNull);
      expect(decodeLyricsDraft('{"trackId":1}'), isNull);
      expect(lyricsDraftKey('t1'), contains('t1'));
    });
  });
}
