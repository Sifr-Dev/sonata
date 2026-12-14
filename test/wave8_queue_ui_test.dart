// Wave 8 QueueView polish: tests the pure helpers behind the named-
// queues bar, search-to-jump and follow-current scrolling only
// (lib/ui/queue_helpers.dart). No widget tests: QueueView needs a
// live Conductor/AudioPlayer, so the filter / index-mapping /
// name-validation logic it drives is extracted and verified here.

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/audio/queue_store.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/queue_helpers.dart';

Track t(String id, String title, String artist) =>
    Track('content://media/external/audio/media/$id', title, artist);

List<Track> sample() => [
  t('a', 'Blue Moon', 'Cat Power'),
  t('b', 'Red Sun', 'Moon Band'),
  t('c', 'Blue Sky', 'Other Singer'),
  t('a', 'Blue Moon (again)', 'Cat Power'),
];

void main() {
  group('queueFilterIndices', () {
    test('empty and whitespace queries return every index in order', () {
      expect(queueFilterIndices(sample(), ''), [0, 1, 2, 3]);
      expect(queueFilterIndices(sample(), '   '), [0, 1, 2, 3]);
      expect(queueFilterIndices(const [], 'x'), isEmpty);
      expect(queueFilterIndices(const [], ''), isEmpty);
    });

    test('matches title case-insensitively', () {
      expect(queueFilterIndices(sample(), 'blue'), [0, 2, 3]);
      expect(queueFilterIndices(sample(), 'BLUE'), [0, 2, 3]);
      expect(queueFilterIndices(sample(), '  Blue  '), [0, 2, 3]);
    });

    test('matches artist case-insensitively', () {
      expect(queueFilterIndices(sample(), 'moon band'), [1]);
      expect(queueFilterIndices(sample(), 'CAT'), [0, 3]);
    });

    test('a query matches by OR across title and artist', () {
      // 'moon' hits track 0 and 3 by title, track 1 by artist.
      expect(queueFilterIndices(sample(), 'moon'), [0, 1, 3]);
    });

    test('no match returns an empty list', () {
      expect(queueFilterIndices(sample(), 'zzz'), isEmpty);
    });

    test('duplicate tracks keep distinct original indices', () {
      final tracks = sample();
      final visible = queueFilterIndices(tracks, 'cat power');
      expect(visible, [0, 3]);
      // Visible position maps back to the original queue index, so a
      // tap on the second filtered row jumps to original index 3.
      expect(tracks[visible[1]].id, tracks[3].id);
      expect(visible[1], 3);
    });

    test('album and id are not searched', () {
      final tracks = [
        Track('content://x/1', 'Plain', 'Singer', album: 'Needle Album'),
      ];
      expect(queueFilterIndices(tracks, 'needle'), isEmpty);
      expect(queueFilterIndices(tracks, 'content'), isEmpty);
    });
  });

  group('isQueueFiltering', () {
    test('blank is not filtering, any text is', () {
      expect(isQueueFiltering(''), isFalse);
      expect(isQueueFiltering('   '), isFalse);
      expect(isQueueFiltering('x'), isTrue);
      expect(isQueueFiltering(' x '), isTrue);
    });
  });

  group('queueVisibleIndexOf', () {
    test('finds the visible position of an original index', () {
      const visible = [2, 5, 9];
      expect(queueVisibleIndexOf(visible, 2), 0);
      expect(queueVisibleIndexOf(visible, 5), 1);
      expect(queueVisibleIndexOf(visible, 9), 2);
    });

    test('filtered-out and out-of-range indices give -1', () {
      const visible = [2, 5, 9];
      expect(queueVisibleIndexOf(visible, 3), -1);
      expect(queueVisibleIndexOf(visible, -1), -1);
      expect(queueVisibleIndexOf(const [], 0), -1);
    });
  });

  group('queueRowKey', () {
    test('occurrence suffix keeps duplicate tracks unique', () {
      final tracks = sample();
      expect(queueRowKey(tracks, 0), '${tracks[0].id}#0');
      expect(queueRowKey(tracks, 1), '${tracks[1].id}#0');
      // The duplicate of track 0 at index 3 gets the next suffix.
      expect(queueRowKey(tracks, 3), '${tracks[0].id}#1');
      final keys = [
        for (var i = 0; i < tracks.length; i++) queueRowKey(tracks, i),
      ];
      expect(keys.toSet(), hasLength(tracks.length));
    });

    test('out-of-range index gives the empty key', () {
      expect(queueRowKey(sample(), -1), '');
      expect(queueRowKey(sample(), 4), '');
      expect(queueRowKey(const [], 0), '');
    });
  });

  group('tryCleanQueueName (QueueStore.validateName passthrough)', () {
    test('valid names are trimmed and control-stripped', () {
      expect(tryCleanQueueName('  Road Trip  '), 'Road Trip');
      expect(tryCleanQueueName('A\nB'), 'AB');
      expect(tryCleanQueueName('Plain'), 'Plain');
    });

    test('invalid names return null, matching validateName throwing', () {
      for (final bad in ['', '   ', '\n\t\x00', 'x' * 41]) {
        expect(tryCleanQueueName(bad), isNull, reason: bad);
        expect(
          () => QueueStore.validateName(bad),
          throwsArgumentError,
          reason: bad,
        );
      }
    });

    test('the 40-character cap is inclusive', () {
      final forty = 'x' * QueueStore.maxNameLength;
      expect(forty.length, 40);
      expect(tryCleanQueueName(forty), forty);
      expect(tryCleanQueueName(' $forty '), forty);
      expect(tryCleanQueueName('${forty}x'), isNull);
    });
  });
}
