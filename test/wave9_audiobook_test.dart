import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/audiobook.dart';
import 'package:sonata/domain/track.dart';

int _min(int m) => m * 60 * 1000;

Track _t(
  String id, {
  String title = '',
  String artist = '',
  String album = '',
  String genre = '',
  int ms = 0,
  int number = 0,
}) => Track(
  id: id,
  title: title,
  artist: artist,
  album: album,
  genre: genre,
  ms: ms,
  number: number,
);

/// The pre-existing conductor gate, for characterization away from the
/// end: resume iff 0 < saved < duration.
int _oldGate(int savedMs, int durationMs) =>
    (savedMs > 0 && savedMs < durationMs) ? savedMs : 0;

void main() {
  group('audiobookScore / isLikelyAudiobook heuristic table', () {
    test('single 60m prog track is not an audiobook (duration only)', () {
      final t = _t(
        'content://media/1',
        title: 'Epic Progressive Suite',
        artist: 'Prog Band',
        album: 'Seeds',
        genre: 'Progressive Rock',
        ms: _min(60),
      );
      expect(audiobookScore(t), 2);
      expect(isLikelyAudiobook(t), isFalse);
      // Passing itself as the sibling context changes nothing.
      expect(isLikelyAudiobook(t, albumSiblings: [t]), isFalse);
    });

    test('keyword 4m trailer is not an audiobook (keyword only)', () {
      final t = _t(
        'content://media/2',
        title: 'Audiobook Trailer: Dune',
        genre: 'Spoken Word',
        ms: _min(4),
      );
      expect(audiobookScore(t), 2);
      expect(isLikelyAudiobook(t), isFalse);
    });

    test('10x3min pop album is not an audiobook (penalty cancels)', () {
      final album = [
        for (var i = 1; i <= 10; i++)
          _t(
            'content://media/pop$i',
            title: 'Song $i',
            artist: 'Pop Star',
            album: 'Pop Hits',
            genre: 'Pop',
            ms: _min(3),
            number: i,
          ),
      ];
      // Multi-part +2 (distinct numbers) minus music-album penalty -2.
      expect(audiobookScore(album.first, albumSiblings: album), 0);
      for (final t in album) {
        expect(isLikelyAudiobook(t, albumSiblings: album), isFalse);
      }
    });

    test('multi-part long album is an audiobook', () {
      final album = [
        for (var i = 1; i <= 5; i++)
          _t(
            'content://media/book$i',
            title: 'Part $i',
            album: 'The Long Book',
            genre: 'Fiction',
            ms: _min(25),
            number: i,
          ),
      ];
      // Duration +2, multi-part +2 (distinct numbers / part titles).
      expect(audiobookScore(album.first, albumSiblings: album), 4);
      expect(isLikelyAudiobook(album.first, albumSiblings: album), isTrue);
    });

    test('multi-part via >=3 long tracks, no numbers or keywords', () {
      final album = [
        for (var i = 0; i < 3; i++)
          _t(
            'content://media/long$i',
            title: 'Movement ${'ABC'[i]}',
            album: 'Longform',
            genre: 'Classical',
            ms: _min(12),
          ),
      ];
      // Duration +1 (>=10m), multi-part +2 (>=3 tracks >=10min) = 3.
      expect(audiobookScore(album.first, albumSiblings: album), 3);
      expect(isLikelyAudiobook(album.first, albumSiblings: album), isTrue);
    });

    test('part-numbered titles count toward multi-part', () {
      final album = [
        for (var i = 0; i < 3; i++)
          _t(
            'content://media/pt$i',
            title: ['Part One', 'Part Two', 'Part Three'][i],
            album: 'Triptych',
            ms: _min(3),
          ),
      ];
      // Multi-part +2 alone cannot cross the threshold.
      expect(audiobookScore(album.first, albumSiblings: album), 2);
      expect(isLikelyAudiobook(album.first, albumSiblings: album), isFalse);

      final longAlbum = [for (final t in album) t.copyWith(ms: _min(12))];
      expect(audiobookScore(longAlbum.first, albumSiblings: longAlbum), 3);
      expect(
        isLikelyAudiobook(longAlbum.first, albumSiblings: longAlbum),
        isTrue,
      );
    });

    test('short numbered album: multi-part alone is not enough', () {
      final album = [
        for (var i = 1; i <= 3; i++)
          _t(
            'content://media/short$i',
            title: 'Tune $i',
            album: 'EP',
            genre: 'Rock',
            ms: _min(3),
            number: i,
          ),
      ];
      // +2 multi-part, but group of 3 escapes the >=4 penalty.
      expect(audiobookScore(album.first, albumSiblings: album), 2);
      expect(isLikelyAudiobook(album.first, albumSiblings: album), isFalse);
    });

    test('spoken archive is an audiobook', () {
      final t = _t(
        'archive:dune-12m',
        title: 'Dune, Part 1',
        album: 'Dune',
        genre: 'Spoken Word',
        ms: _min(12),
      );
      // Duration +1 (>=10m), keyword +2 (spoken), archive +1 = 4.
      expect(audiobookScore(t), 4);
      expect(isLikelyAudiobook(t), isTrue);
    });

    test('archive bonus needs >=10min and other signal to matter', () {
      final short = _t(
        'archive:clip',
        title: 'Field Clip',
        genre: 'Field Recording',
        ms: _min(4),
      );
      expect(audiobookScore(short), 0);

      final longNonSpoken = _t(
        'archive:field-12m',
        title: 'Field Recording',
        genre: 'Ambient',
        ms: _min(12),
      );
      // Duration +1 and archive +1 = 2: still not likely.
      expect(audiobookScore(longNonSpoken), 2);
      expect(isLikelyAudiobook(longNonSpoken), isFalse);
    });

    test('threshold boundary: 15m interview scores exactly 3', () {
      final t = _t(
        'content://media/iv',
        title: 'An Interview',
        genre: 'Talk',
        ms: _min(15),
      );
      expect(audiobookScore(t), 3);
      expect(isLikelyAudiobook(t), isTrue);
    });

    test('ordinary short music scores 0', () {
      final t = _t(
        'content://media/pop',
        title: 'Catchy Tune',
        artist: 'Pop Star',
        album: 'Hits',
        genre: 'Pop',
        ms: _min(3),
        number: 1,
      );
      expect(audiobookScore(t), 0);
      expect(isLikelyAudiobook(t), isFalse);
    });

    test('long track inside a short pop album is penalized back', () {
      final album = [
        _t(
          'content://media/mix0',
          title: 'Long Pop',
          album: 'Mixed',
          genre: 'Pop',
          ms: _min(30),
          number: 1,
        ),
        for (var i = 2; i <= 4; i++)
          _t(
            'content://media/mix$i',
            title: 'Short $i',
            album: 'Mixed',
            genre: 'Pop',
            ms: _min(3),
            number: i,
          ),
      ];
      // Duration +2, multi-part +2, penalty -2 (3 of 4 known are <5m).
      expect(audiobookScore(album.first, albumSiblings: album), 2);
      expect(isLikelyAudiobook(album.first, albumSiblings: album), isFalse);
    });

    test('live radio is excluded regardless of keywords', () {
      final t = _t(
        'radio:station-1',
        title: 'Audiobook Radio Podcast',
        genre: 'Podcast',
        ms: 0,
      );
      expect(t.isLive, isTrue);
      expect(audiobookScore(t), 0);
      expect(isLikelyAudiobook(t), isFalse);
    });

    test('album match is trimmed and case-insensitive', () {
      final album = [
        for (var i = 1; i <= 3; i++)
          _t(
            'content://media/case$i',
            title: 'Chapter $i',
            album: i.isEven ? '  dune ' : 'DUNE',
            ms: _min(25),
            number: i,
          ),
      ];
      // Duration +2, multi-part +2, keyword +2 (chapter) = 6.
      expect(audiobookScore(album.first, albumSiblings: album), 6);
      expect(isLikelyAudiobook(album.first, albumSiblings: album), isTrue);
    });
  });

  group('resumePositionMs boundaries', () {
    const hour = 3600000;

    test('zero / negative / unknown never resume', () {
      expect(resumePositionMs(savedMs: 0, durationMs: 180000), 0);
      expect(resumePositionMs(savedMs: -5000, durationMs: 180000), 0);
      expect(
        resumePositionMs(savedMs: 5000, durationMs: 0, audiobookLike: true),
        0,
        reason: 'live/unknown duration (caller owns the !isLive gate)',
      );
      expect(resumePositionMs(savedMs: 5000, durationMs: -1), 0);
      expect(resumePositionMs(), 0);
    });

    test('saved at/past duration never resumes', () {
      expect(resumePositionMs(savedMs: 180000, durationMs: 180000), 0);
      expect(resumePositionMs(savedMs: 180001, durationMs: 180000), 0);
      expect(
        resumePositionMs(
          savedMs: 180000,
          durationMs: 180000,
          audiobookLike: true,
        ),
        0,
      );
    });

    test('mid-track resumes for music and audiobook alike', () {
      expect(resumePositionMs(savedMs: 60000, durationMs: 180000), 60000);
      expect(
        resumePositionMs(
          savedMs: 60000,
          durationMs: 180000,
          audiobookLike: true,
        ),
        60000,
      );
    });

    test('music: 97% and exactly 98% resume, >98% resets', () {
      // 97% of 1h; remaining 108s > 30s, so only the percent rule applies.
      expect(
        resumePositionMs(savedMs: (hour * 97) ~/ 100, durationMs: hour),
        (hour * 97) ~/ 100,
      );
      // Exactly 98%: strict >, so still resumes.
      expect(
        resumePositionMs(savedMs: (hour * 98) ~/ 100, durationMs: hour),
        (hour * 98) ~/ 100,
      );
      expect(
        resumePositionMs(savedMs: (hour * 98) ~/ 100 + 1, durationMs: hour),
        0,
      );
      expect(
        resumePositionMs(savedMs: (hour * 99) ~/ 100, durationMs: hour),
        0,
      );
    });

    test('music: last-30s rule independent of percent', () {
      // 150000 of 180000: remaining exactly 30s resumes (strict <30s).
      expect(resumePositionMs(savedMs: 150000, durationMs: 180000), 150000);
      expect(resumePositionMs(savedMs: 150001, durationMs: 180000), 0);
      // 79% of 2min but only 25s remaining: resets for music only.
      expect(resumePositionMs(savedMs: 95000, durationMs: 120000), 0);
      expect(
        resumePositionMs(
          savedMs: 95000,
          durationMs: 120000,
          audiobookLike: true,
        ),
        95000,
      );
    });

    test('audiobook: >98% resumes, exactly 99% resumes, >99% resets', () {
      expect(
        resumePositionMs(
          savedMs: (hour * 98) ~/ 100 + 1,
          durationMs: hour,
          audiobookLike: true,
        ),
        (hour * 98) ~/ 100 + 1,
      );
      expect(
        resumePositionMs(
          savedMs: (hour * 99) ~/ 100,
          durationMs: hour,
          audiobookLike: true,
        ),
        (hour * 99) ~/ 100,
      );
      expect(
        resumePositionMs(
          savedMs: (hour * 99) ~/ 100 + 1,
          durationMs: hour,
          audiobookLike: true,
        ),
        0,
      );
    });

    test('characterization: matches old gate away from the end', () {
      // (durationMs, savedMs) pairs at/below the reset boundaries with
      // >= 30s remaining for music (or <=99% for audiobook).
      const pairs = <(int, int)>[
        (180000, 0),
        (180000, 1),
        (180000, 90000),
        (3600000, 3492000), // 97% music / audiobook
        (3600000, 3528000), // exactly 98%
      ];
      for (final (durationMs, savedMs) in pairs) {
        final old = _oldGate(savedMs, durationMs);
        expect(
          resumePositionMs(savedMs: savedMs, durationMs: durationMs),
          old,
          reason: 'music dur=$durationMs saved=$savedMs',
        );
        expect(
          resumePositionMs(
            savedMs: savedMs,
            durationMs: durationMs,
            audiobookLike: true,
          ),
          old,
          reason: 'audiobook dur=$durationMs saved=$savedMs',
        );
      }
      // Audiobook-only equal case: exactly 99% of an hour.
      expect(
        resumePositionMs(
          savedMs: 3564000,
          durationMs: hour,
          audiobookLike: true,
        ),
        _oldGate(3564000, hour),
      );
      // Old-gate edges (0 / past-end) hold in both modes.
      for (final savedMs in const [0, 180000, 180001]) {
        expect(
          resumePositionMs(savedMs: savedMs, durationMs: 180000),
          _oldGate(savedMs, 180000),
        );
        expect(
          resumePositionMs(
            savedMs: savedMs,
            durationMs: 180000,
            audiobookLike: true,
          ),
          _oldGate(savedMs, 180000),
        );
      }
    });
  });

  group('speed memory', () {
    test('clampAudiobookSpeed bounds 0.5..3, NaN -> 1', () {
      expect(clampAudiobookSpeed(0.1), 0.5);
      expect(clampAudiobookSpeed(0.5), 0.5);
      expect(clampAudiobookSpeed(1.25), 1.25);
      expect(clampAudiobookSpeed(3.0), 3.0);
      expect(clampAudiobookSpeed(99), 3.0);
      expect(clampAudiobookSpeed(double.nan), 1.0);
      expect(clampAudiobookSpeed(double.infinity), 3.0);
      expect(clampAudiobookSpeed(double.negativeInfinity), 0.5);
    });

    test('defaultAudiobookSpeed is 1.25 audiobook-like else 1.0', () {
      expect(defaultAudiobookSpeed(audiobookLike: true), 1.25);
      expect(defaultAudiobookSpeed(audiobookLike: false), 1.0);
      expect(defaultAudiobookSpeed(), 1.0);
    });

    test('audiobookSpeedFor prefers remembered album speed (case-folded)', () {
      final t = _t('content://media/dune1', title: 'Intro', album: 'DUNE');
      expect(audiobookSpeedFor(t, albumSpeeds: {'dune': 1.7}), 1.7);
      expect(audiobookSpeedFor(t, albumSpeeds: {' Dune ': 0.25}), 0.5);
      // Remembered speed wins even over an explicit audiobookLike flag.
      expect(
        audiobookSpeedFor(t, albumSpeeds: {'DUNE': 2.0}, audiobookLike: false),
        2.0,
      );
    });

    test('audiobookSpeedFor falls back to detected/explicit default', () {
      final book = _t(
        'archive:book1',
        title: 'Chapter 1',
        album: 'Some Book',
        genre: 'Spoken Word',
        ms: _min(30),
      );
      expect(audiobookSpeedFor(book, albumSpeeds: {'other': 2.0}), 1.25);
      expect(audiobookSpeedFor(book, audiobookLike: false), 1.0);

      final song = _t(
        'content://media/song1',
        title: 'Catchy Tune',
        album: 'Hits',
        genre: 'Pop',
        ms: _min(3),
      );
      expect(audiobookSpeedFor(song), 1.0);
      expect(audiobookSpeedFor(song, audiobookLike: true), 1.25);
    });

    test('speeds JSON round-trips with clamping and sorted keys', () {
      final encoded = encodeAudiobookSpeeds({'Other': 0.4, 'Dune': 1.7});
      expect(encoded, '{"Dune":1.7,"Other":0.5}');
      expect(decodeAudiobookSpeeds(encoded), {'Dune': 1.7, 'Other': 0.5});
      expect(encodeAudiobookSpeeds({}), '{}');
      expect(decodeAudiobookSpeeds('{}'), isEmpty);
    });

    test('decodeAudiobookSpeeds is tolerant', () {
      expect(decodeAudiobookSpeeds(null), isEmpty);
      expect(decodeAudiobookSpeeds(''), isEmpty);
      expect(decodeAudiobookSpeeds('  '), isEmpty);
      expect(decodeAudiobookSpeeds('not json'), isEmpty);
      expect(decodeAudiobookSpeeds('[1,2]'), isEmpty);
      expect(decodeAudiobookSpeeds('"str"'), isEmpty);
      expect(
        decodeAudiobookSpeeds(
          '{"a":"1.5","b":2,"c":"x","d":true,"e":null,"":1.9,"f":99}',
        ),
        {'a': 1.5, 'b': 2.0, 'f': 3.0},
      );
      expect(decodeAudiobookSpeeds('{"x":"NaN"}'), {'x': 1.0});
      expect(decodeAudiobookSpeeds('{"x":"Infinity"}'), {'x': 3.0});
    });
  });

  group('chapter helpers (local minimal, merge point noted)', () {
    const a = AudiobookChapter('A', 0);
    const b = AudiobookChapter('B', 100000);
    const c = AudiobookChapter('C', 300000);
    // Deliberately unsorted input.
    const chapters = [b, a, c];

    test('current is last chapter started at/before position', () {
      expect(currentAudiobookChapter(chapters, 0), a);
      expect(currentAudiobookChapter(chapters, 99999), a);
      expect(currentAudiobookChapter(chapters, 100000), b);
      expect(currentAudiobookChapter(chapters, 250000), b);
      expect(currentAudiobookChapter(chapters, 999999), c);
      expect(currentAudiobookChapter(const [], 100), isNull);
    });

    test('current before first chapter start is the first chapter', () {
      const late = [AudiobookChapter('X', 10000), AudiobookChapter('Y', 20000)];
      expect(currentAudiobookChapter(late, 0), late.first);
      expect(audiobookChapterIndexFor(late, 0), 0);
    });

    test('next is first chapter starting strictly after position', () {
      expect(nextAudiobookChapter(chapters, 0), b);
      expect(nextAudiobookChapter(chapters, 100000), c);
      expect(nextAudiobookChapter(chapters, 99999), b);
      expect(nextAudiobookChapter(chapters, 300000), isNull);
      expect(nextAudiobookChapter(const [], 0), isNull);
    });

    test('prev is the chapter before the current one', () {
      expect(prevAudiobookChapter(chapters, 250000), a);
      expect(prevAudiobookChapter(chapters, 100000), a);
      expect(prevAudiobookChapter(chapters, 0), isNull);
      expect(prevAudiobookChapter(chapters, 999999), b);
      expect(prevAudiobookChapter(const [], 0), isNull);
    });

    test('index helper agrees and is -1 when empty', () {
      expect(audiobookChapterIndexFor(chapters, 250000), 1);
      expect(audiobookChapterIndexFor(const [], 0), -1);
    });
  });
}
