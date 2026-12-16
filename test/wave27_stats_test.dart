import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/providers.dart' show ListenRecord;
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/stats_view.dart';

Track _t(String id, String artist, String genre) =>
    Track(id: id, title: 'T$id', artist: artist, album: 'A', genre: genre);

ListenRecord _r(Track t, int count, int seconds, int lastMs) =>
    (track: t, count: count, seconds: seconds, lastMs: lastMs);

void main() {
  final records = [
    _r(_t('1', 'Miles', 'Jazz'), 10, 3600, 3000),
    _r(_t('2', 'Miles', 'Jazz'), 5, 600, 5000),
    _r(_t('3', 'Bjork', 'Electronic'), 7, 1200, 1000),
    _r(_t('4', '', ''), 1, 60, 2000),
  ];

  group('statsTotals', () {
    test('sums plays/seconds/unique', () {
      final totals = statsTotals(records);
      expect(totals.plays, 23);
      expect(totals.seconds, 5460);
      expect(totals.unique, 4);
      expect(statsTotals(const []).plays, 0);
    });
  });

  group('top artists/genres by plays', () {
    test('play-weighted, blanks skipped, ties by name', () {
      final artists = topStatsArtists(records, 5);
      expect(artists.first.name, 'Miles');
      expect(artists.first.plays, 15);
      expect(artists.map((a) => a.name), isNot(contains('')));
      final genres = topStatsGenres(records, 1);
      expect(genres.single.name, 'Jazz');
      expect(genres.single.plays, 15);
    });
  });

  group('recentStatsRecords', () {
    test('newest first, capped', () {
      final recent = recentStatsRecords(records, 2);
      expect(recent.map((r) => r.track.id), ['2', '1']);
    });
  });

  group('statsListeningLabel', () {
    test('hours and minutes localized', () {
      expect(statsListeningLabel(5400, arabic: false), '1.5 hours');
      expect(statsListeningLabel(5400, arabic: true), '1.5 ساعة');
      expect(statsListeningLabel(300, arabic: false), '5 minutes');
      expect(statsListeningLabel(300, arabic: true), '5 دقيقة');
    });
  });
}
