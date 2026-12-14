import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/audiobook.dart';
import 'package:sonata/domain/track.dart';

Track t(
  String id, {
  String title = 'Title',
  String artist = 'Artist',
  String album = '',
  int ms = 0,
  String genre = '',
  int number = 0,
}) => Track(
  id,
  title,
  artist,
  album: album,
  ms: ms,
  genre: genre,
  number: number,
);

const minute = 60 * 1000;

void main() {
  group('isLikelyAudiobook heuristic table', () {
    test('a single long music track is not an audiobook', () {
      final epic = t(
        'device:epic',
        title: 'The Great Pretender (Live)',
        album: 'Stadium Rock',
        ms: 60 * minute,
        genre: 'Rock',
      );
      // Duration alone: +2, below the threshold of 3.
      expect(audiobookScore(epic), 2);
      expect(isLikelyAudiobook(epic), isFalse);
    });

    test('a multi-part long album is an audiobook', () {
      final parts = [
        for (var i = 1; i <= 3; i++)
          t(
            'device:novel-$i',
            title: 'Part $i',
            album: 'The Novel',
            ms: 25 * minute,
            number: i,
          ),
      ];
      // Duration +2, multi-part album +2.
      expect(audiobookScore(parts[1], albumSiblings: parts), 4);
      expect(isLikelyAudiobook(parts[1], albumSiblings: parts), isTrue);
      // Siblings list may exclude the track itself; it is unioned in.
      final withoutSelf = parts.where((p) => p.id != parts[1].id).toList();
      expect(isLikelyAudiobook(parts[1], albumSiblings: withoutSelf), isTrue);
    });

    test('podcast genre makes even a medium episode audiobook-like', () {
      final episode = t(
        'device:ep-1',
        title: 'Episode 1',
        album: 'Some Show',
        ms: 12 * minute,
        genre: 'Podcast',
      );
      // >= 10 min (+1) + keyword (+2) hits the threshold exactly.
      expect(audiobookScore(episode), 3);
      expect(isLikelyAudiobook(episode), isTrue);

      final longShow = t(
        'device:ep-2',
        title: 'Episode 2',
        album: 'Some Show',
        ms: 45 * minute,
        genre: 'Podcast',
      );
      expect(isLikelyAudiobook(longShow), isTrue);
    });

    test('a short EP is not an audiobook', () {
      final ep = [
        for (var i = 1; i <= 3; i++)
          t(
            'device:ep-song-$i',
            title: 'Song $i',
            album: 'Little EP',
            ms: 3 * minute,
            genre: 'Pop',
            number: i,
          ),
      ];
      // Sequential numbers alone (+2) stay below threshold; no duration
      // points and (only 3 tracks) no music-album penalty either.
      expect(audiobookScore(ep[0], albumSiblings: ep), 2);
      expect(isLikelyAudiobook(ep[0], albumSiblings: ep), isFalse);
    });

    test('a long spoken-word archive track is an audiobook', () {
      final spoken = t(
        'archive:spoken-word-classics/01.mp3',
        title: 'Old Time Radio Hour',
        album: 'Spoken Word Classics',
        ms: 90 * minute,
      );
      expect(spoken.source, Source.archive);
      // Duration +2, keyword in album +2, archive source +1.
      expect(audiobookScore(spoken), 5);
      expect(isLikelyAudiobook(spoken), isTrue);

      // Archive source alone (no keyword metadata) still tips a long
      // track over the threshold: +2 duration, +1 archive.
      final archiveLong = t(
        'archive:field-recordings/tape.mp3',
        title: 'Field Recording',
        album: 'Library Tapes',
        ms: 90 * minute,
      );
      expect(audiobookScore(archiveLong), 3);
      expect(isLikelyAudiobook(archiveLong), isTrue);
    });

    test('an ordinary music album is the negative case (penalty)', () {
      final albumTracks = [
        for (var i = 1; i <= 10; i++)
          t(
            'device:hit-$i',
            title: 'Hit $i',
            album: 'Greatest Hits',
            ms: 3 * minute,
            genre: 'Pop',
            number: i,
          ),
      ];
      // Sequential numbers (+2) cancelled by the music-album penalty (-2).
      expect(audiobookScore(albumTracks[0], albumSiblings: albumTracks), 0);
      expect(
        isLikelyAudiobook(albumTracks[0], albumSiblings: albumTracks),
        isFalse,
      );
    });

    test('one long track on a short-track album stays music', () {
      final albumTracks = [
        t(
          'device:epic-cut',
          title: 'Epic Cut',
          album: 'Mixed Bag',
          ms: 30 * minute,
          genre: 'Rock',
          number: 1,
        ),
        for (var i = 2; i <= 10; i++)
          t(
            'device:filler-$i',
            title: 'Filler $i',
            album: 'Mixed Bag',
            ms: 3 * minute,
            genre: 'Rock',
            number: i,
          ),
      ];
      // Duration +2, numbered album +2, music-album penalty -2.
      expect(audiobookScore(albumTracks[0], albumSiblings: albumTracks), 2);
      expect(
        isLikelyAudiobook(albumTracks[0], albumSiblings: albumTracks),
        isFalse,
      );
    });

    test('keyword alone on a short track is not enough', () {
      final trailer = t(
        'device:trailer',
        title: 'Trailer',
        album: 'Coming Soon',
        ms: 4 * minute,
        genre: 'Audiobook',
      );
      expect(audiobookScore(trailer), 2);
      expect(isLikelyAudiobook(trailer), isFalse);
    });

    test('live radio is never audiobook-like', () {
      final radio = t(
        'radio:station-1',
        title: 'Talk Show',
        album: 'Podcast Radio',
        ms: 60 * minute,
        genre: 'Podcast',
      );
      expect(radio.live, isTrue);
      expect(isLikelyAudiobook(radio), isFalse);
    });

    test('empty album gives no multi-part credit', () {
      final parts = [
        for (var i = 1; i <= 3; i++)
          t('device:loose-$i', title: 'Part $i', ms: 25 * minute, number: i),
      ];
      // No album to group by: duration points only.
      expect(audiobookScore(parts[0], albumSiblings: parts), 2);
      expect(isLikelyAudiobook(parts[0], albumSiblings: parts), isFalse);
    });

    test('word-numbered parts count as sequential', () {
      final parts = [
        t('device:w-1', title: 'Chapter One', album: 'Memoir', ms: 8 * minute),
        t('device:w-2', title: 'Chapter Two', album: 'Memoir', ms: 8 * minute),
        t(
          'device:w-3',
          title: 'Chapter Three',
          album: 'Memoir',
          ms: 8 * minute,
        ),
      ];
      // Chapters are short of the 10 min floor: keyword (+2, "chapter")
      // + multi-part (+2, word numbers) = 4.
      expect(audiobookScore(parts[0], albumSiblings: parts), 4);
      expect(isLikelyAudiobook(parts[0], albumSiblings: parts), isTrue);
    });
  });

  group('resumePositionMs', () {
    const hour = 60 * minute;

    test('characterization: pre-Wave-8 restore gate away from the end', () {
      // The old Conductor.restore expression (conductor.dart pre-Wave-8):
      //   i >= 0 && !live && ms < duration ? ms : 0
      // (live/no-cursor are caller gates; the pure gate is saved<duration).
      // Away from the new near-end resets, the new music branch must
      // reproduce it exactly.
      int oldGate(int saved, int duration) =>
          saved > 0 && saved < duration ? saved : 0;
      final duration = 10 * minute;
      for (final saved in [0, 1, duration ~/ 2, duration - 1 - 31000]) {
        expect(
          resumePositionMs(
            savedMs: saved,
            durationMs: duration,
            audiobookLike: false,
          ),
          oldGate(saved, duration),
          reason: 'saved=$saved',
        );
        expect(
          resumePositionMs(
            savedMs: saved,
            durationMs: duration,
            audiobookLike: true,
          ),
          oldGate(saved, duration),
          reason: 'audiobook saved=$saved',
        );
      }
      // At/past the end and unknown duration: 0 in both old and new.
      for (final saved in [duration, duration + 1, duration * 2]) {
        expect(
          resumePositionMs(
            savedMs: saved,
            durationMs: duration,
            audiobookLike: false,
          ),
          0,
        );
      }
    });

    test('zero, negative, and unknown-duration positions never resume', () {
      for (final like in [false, true]) {
        expect(
          resumePositionMs(savedMs: 0, durationMs: hour, audiobookLike: like),
          0,
        );
        expect(
          resumePositionMs(
            savedMs: -5000,
            durationMs: hour,
            audiobookLike: like,
          ),
          0,
        );
        expect(
          resumePositionMs(savedMs: 5000, durationMs: 0, audiobookLike: like),
          0,
        );
        expect(
          resumePositionMs(savedMs: 5000, durationMs: -1, audiobookLike: like),
          0,
        );
      }
    });

    test('mid-track resumes for music and audiobook alike', () {
      expect(
        resumePositionMs(
          savedMs: hour ~/ 2,
          durationMs: hour,
          audiobookLike: false,
        ),
        hour ~/ 2,
      );
      expect(
        resumePositionMs(
          savedMs: hour ~/ 2,
          durationMs: hour,
          audiobookLike: true,
        ),
        hour ~/ 2,
      );
    });

    test('97% resumes both; 98% boundary is strict for music', () {
      final at97 = hour * 97 ~/ 100;
      expect(
        resumePositionMs(savedMs: at97, durationMs: hour, audiobookLike: false),
        at97,
      );
      expect(
        resumePositionMs(savedMs: at97, durationMs: hour, audiobookLike: true),
        at97,
      );
      // Exactly 98% is not "past 98%": still resumes (and > 30 s remains).
      final at98 = hour * 98 ~/ 100;
      expect(
        resumePositionMs(savedMs: at98, durationMs: hour, audiobookLike: false),
        at98,
      );
      // Past 98%: music resets, audiobook resumes deeper.
      final past98 = at98 + 1000;
      expect(
        resumePositionMs(
          savedMs: past98,
          durationMs: hour,
          audiobookLike: false,
        ),
        0,
      );
      expect(
        resumePositionMs(
          savedMs: past98,
          durationMs: hour,
          audiobookLike: true,
        ),
        past98,
      );
    });

    test('99% boundary is strict for audiobooks; past it both reset', () {
      final at99 = hour * 99 ~/ 100;
      expect(
        resumePositionMs(savedMs: at99, durationMs: hour, audiobookLike: true),
        at99,
      );
      final past99 = at99 + 1000;
      expect(
        resumePositionMs(
          savedMs: past99,
          durationMs: hour,
          audiobookLike: true,
        ),
        0,
      );
      expect(
        resumePositionMs(
          savedMs: past99,
          durationMs: hour,
          audiobookLike: false,
        ),
        0,
      );
    });

    test('within the last 2 minutes an audiobook still resumes', () {
      // 59:00 into a 60:00 book: music resets (>98%); audiobook resumes.
      final saved = 59 * minute;
      expect(
        resumePositionMs(savedMs: saved, durationMs: hour, audiobookLike: true),
        saved,
      );
      expect(
        resumePositionMs(
          savedMs: saved,
          durationMs: hour,
          audiobookLike: false,
        ),
        0,
      );
    });

    test('music resets within the last 30 seconds even below 98%', () {
      // 3 min song at 2:45 (91.7%, 15 s remaining).
      const song = 3 * minute;
      final saved = song - 15000;
      expect(
        resumePositionMs(
          savedMs: saved,
          durationMs: song,
          audiobookLike: false,
        ),
        0,
      );
      // Exactly 30 s remaining counts as within the window.
      expect(
        resumePositionMs(
          savedMs: song - 30000,
          durationMs: song,
          audiobookLike: false,
        ),
        0,
      );
      // 31 s remaining (and < 98%) still resumes.
      expect(
        resumePositionMs(
          savedMs: song - 31000,
          durationMs: song,
          audiobookLike: false,
        ),
        song - 31000,
      );
      // The same position in a short audiobook-like track resumes deep.
      expect(
        resumePositionMs(savedMs: saved, durationMs: song, audiobookLike: true),
        saved,
      );
    });

    test('divergence from the old gate is only the near-end reset', () {
      // Old behavior at 59:00/60:00 for music: saved < duration -> resume.
      // New behavior: intentionally reset. Documented in audiobook.dart.
      expect(
        resumePositionMs(
          savedMs: 59 * minute,
          durationMs: hour,
          audiobookLike: false,
        ),
        0,
      );
    });
  });

  group('per-album speed memory', () {
    test('clamping to 0.5..3 with non-finite fallback to 1', () {
      expect(clampAudiobookSpeed(0.1), 0.5);
      expect(clampAudiobookSpeed(4), 3.0);
      expect(clampAudiobookSpeed(1.5), 1.5);
      expect(clampAudiobookSpeed(double.nan), 1.0);
      expect(clampAudiobookSpeed(double.infinity), 1.0);
      expect(clampAudiobookSpeed(double.negativeInfinity), 1.0);
    });

    test('defaults: 1.25x audiobook-like, 1x music', () {
      expect(defaultAudiobookSpeed(audiobookLike: true), 1.25);
      expect(defaultAudiobookSpeed(audiobookLike: false), 1.0);
      final podcast = t(
        'device:show-1',
        title: 'Ep 1',
        album: 'Show',
        ms: 45 * minute,
        genre: 'Podcast',
      );
      expect(audiobookSpeedFor(podcast), 1.25);
      final song = t(
        'device:song-1',
        title: 'Song',
        album: 'Album',
        ms: 3 * minute,
        genre: 'Pop',
      );
      expect(audiobookSpeedFor(song), 1.0);
    });

    test('a stored per-album speed wins and is clamped', () {
      final book = t(
        'device:book-1',
        title: 'Chapter 1',
        album: 'The Novel',
        ms: 30 * minute,
      );
      expect(audiobookSpeedFor(book, albumSpeeds: {'The Novel': 1.75}), 1.75);
      expect(audiobookSpeedFor(book, albumSpeeds: {'The Novel': 9}), 3.0);
      // Case-insensitive album key match.
      expect(audiobookSpeedFor(book, albumSpeeds: {'the novel': 0.75}), 0.75);
      // Other albums do not leak, and an empty album never matches ''.
      expect(audiobookSpeedFor(book, albumSpeeds: {'Other': 2.0}), 1.25);
      final untitled = t('device:x', ms: 30 * minute);
      expect(audiobookSpeedFor(untitled, albumSpeeds: {'': 2.0}), 1.0);
    });

    test('JSON round-trip with sorted keys and clamping', () {
      final speeds = {'B Show': 2.0, 'A Book': 0.5};
      final encoded = encodeAudiobookSpeeds(speeds);
      expect(encoded, '{"A Book":0.5,"B Show":2.0}');
      expect(decodeAudiobookSpeeds(encoded), speeds);

      final clamped = encodeAudiobookSpeeds({
        'Loud': 99,
        'Quiet': 0,
        'Broken': double.nan,
      });
      expect(decodeAudiobookSpeeds(clamped), {'Loud': 3.0, 'Quiet': 0.5});
    });

    test('decode is tolerant of junk', () {
      expect(decodeAudiobookSpeeds(null), isEmpty);
      expect(decodeAudiobookSpeeds(''), isEmpty);
      expect(decodeAudiobookSpeeds('not json'), isEmpty);
      expect(decodeAudiobookSpeeds('[1,2]'), isEmpty);
      expect(decodeAudiobookSpeeds(42), isEmpty);
      expect(
        decodeAudiobookSpeeds({
          'Good': 1.5,
          'Int': 2,
          'Text': 'fast',
          '': 1.25,
          'Huge': 12,
        }),
        {'Good': 1.5, 'Int': 2.0, 'Huge': 3.0},
      );
      expect(decodeAudiobookSpeeds('{"A":1.5}'), {'A': 1.5});
    });

    test('withAudiobookSpeed sets, replaces case-variants, skips blank', () {
      final base = {'the novel': 1.0, 'Other': 1.5};
      expect(withAudiobookSpeed(base, 'The Novel', 9), {
        'Other': 1.5,
        'The Novel': 3.0,
      });
      expect(withAudiobookSpeed(base, '  ', 2.0), base);
      expect(base, {'the novel': 1.0, 'Other': 1.5}); // input untouched
    });
  });

  group('chapter helpers reuse chapters.dart', () {
    final chapters = withEnds(const [
      Chapter('Intro', 5000),
      Chapter('Middle', 60000),
      Chapter('End', 120000),
    ], 180000);

    test('re-exported chapterAt behaves as in chapters.dart', () {
      expect(chapterAt(chapters, 4999), -1);
      expect(chapterAt(chapters, 5000), 0);
      expect(chapterAt(chapters, 65000), 1);
      expect(chapterAt(chapters, 999999), 2);
    });

    test('current chapter and offset', () {
      expect(currentAudiobookChapter(chapters, 4999), isNull);
      expect(currentAudiobookChapter(chapters, 65000)?.title, 'Middle');
      expect(audiobookChapterOffsetMs(chapters, 65000), 5000);
      expect(audiobookChapterOffsetMs(chapters, 1000), 0);
      expect(audiobookChapterOffsetMs(const [], 1000), 0);
    });

    test('next/prev chapter starts follow chapters.dart semantics', () {
      expect(nextAudiobookChapterStartMs(chapters, 65000), 120000);
      expect(nextAudiobookChapterStartMs(chapters, 125000), isNull);
      // > 3 s into Middle: previous restarts Middle.
      expect(prevAudiobookChapterStartMs(chapters, 65000), 60000);
      // 1 s into Middle: previous goes back to Intro.
      expect(prevAudiobookChapterStartMs(chapters, 61000), 5000);
      // Before the first chapter: nothing to seek to.
      expect(prevAudiobookChapterStartMs(chapters, 1000), isNull);
    });
  });
}
