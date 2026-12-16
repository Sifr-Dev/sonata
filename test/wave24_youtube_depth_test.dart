import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/youtube/parsers.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/player_view.dart'
    show formatCompactCount, trackHasVideo, trackVideoId;
import 'package:sonata/ui/sound_view.dart' show sbCategoryLabel;

void main() {
  group('chapterIndexAt', () {
    final chapters = [
      Chapter('Intro', 0),
      Chapter('Verse', 30000),
      Chapter('Chorus', 90000),
    ];

    test('before first / inside / after last', () {
      expect(chapterIndexAt(chapters, -1), -1);
      expect(chapterIndexAt(chapters, 0), 0);
      expect(chapterIndexAt(chapters, 29999), 0);
      expect(chapterIndexAt(chapters, 30000), 1);
      expect(chapterIndexAt(chapters, 999999), 2);
      expect(chapterIndexAt(const [], 100), -1);
      final late = [Chapter('Late', 60000)];
      expect(chapterIndexAt(late, 1000), -1);
    });
  });

  group('resolveSponsorBlockCategories', () {
    test('null/empty/unknown fall back to all', () {
      expect(resolveSponsorBlockCategories(null), kSponsorBlockCategoryIds);
      expect(resolveSponsorBlockCategories(''), kSponsorBlockCategoryIds);
      expect(
        resolveSponsorBlockCategories('nope, also_nope'),
        kSponsorBlockCategoryIds,
      );
    });

    test('subset preserved, deduped, case-insensitive', () {
      expect(resolveSponsorBlockCategories(' Sponsor ,INTRO,sponsor'), [
        'sponsor',
        'intro',
      ]);
      expect(resolveSponsorBlockCategories('outro'), ['outro']);
    });

    test('known ids are unique and complete', () {
      expect(kSponsorBlockCategoryIds.toSet(), hasLength(9));
      expect(kSponsorBlockCategoryIds, contains('sponsor'));
      expect(kSponsorBlockCategoryIds, contains('music_offtopic'));
    });
  });

  group('player youtube helpers', () {
    test('trackVideoId from id and url', () {
      final byId = Track.youtubeRow(
        videoId: 'abc123XYZ09',
        title: 'Song',
        artist: 'Artist',
      );
      expect(trackVideoId(byId), 'abc123XYZ09');
      final device = Track(
        id: 'content://media/external/audio/media/1',
        title: 'Local',
        artist: 'A',
        album: 'B',
        url: 'https://music.youtube.com/watch?v=xyz789&list=1',
      );
      expect(trackVideoId(device), '');
      expect(trackHasVideo(byId), isTrue);
      expect(trackHasVideo(device), isFalse);
    });

    test('formatCompactCount', () {
      expect(formatCompactCount(0), '0');
      expect(formatCompactCount(999), '999');
      expect(formatCompactCount(1234), '1.2K');
      expect(formatCompactCount(1500000), '1.5M');
      expect(formatCompactCount(-5), '0');
    });

    test('sbCategoryLabel localized', () {
      expect(sbCategoryLabel('sponsor', false), 'sponsor');
      expect(sbCategoryLabel('sponsor', true), 'رعاية');
      expect(sbCategoryLabel('unknown_id', true), 'unknown_id');
    });
  });
}
