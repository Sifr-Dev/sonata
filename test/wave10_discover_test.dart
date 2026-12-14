// Wave 10 (Discover): pure helpers only — pagination offsets, page
// merging/dedupe, per-source defaults/effective queries, source
// filtering, scroll-end detection, and failure messages. No widget
// pumping and no provider graph, so this file stays fast and hermetic.
//
// Stock material import pinned by docs/DESIGN.md; see sonata_theme.dart.
// ignore: deprecated_member_use
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/errors.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/discover/discover_screen.dart';

Track _t(String id, [String title = '']) =>
    Track(id: id, title: title.isEmpty ? id : title);

void main() {
  group('DiscoverSource', () {
    test('chips in display order, YouTube Music first (the default)', () {
      expect(DiscoverSource.values, [
        DiscoverSource.youtube,
        DiscoverSource.archive,
        DiscoverSource.radio,
        DiscoverSource.server,
      ]);
      expect(DiscoverSource.values.first, DiscoverSource.youtube);
    });

    test('provider strings match the catalog Feed.provider values', () {
      expect(DiscoverSource.youtube.provider, 'youtube');
      expect(DiscoverSource.archive.provider, 'archive');
      expect(DiscoverSource.radio.provider, 'radio');
      expect(DiscoverSource.server.provider, 'server');
    });
  });

  group('discoverDefaultsFor', () {
    test('documented defaults per provider', () {
      // YouTube has no empty-query browse: a charts-ish default query.
      expect(discoverDefaultsFor('youtube'), 'popular music');
      // Archive '' -> mediatype:audio (latest); radio '' -> top
      // stations; server '' -> '*' substituted by the client.
      expect(discoverDefaultsFor('archive'), '');
      expect(discoverDefaultsFor('radio'), '');
      expect(discoverDefaultsFor('server'), '');
      expect(discoverDefaultsFor('jellyfin'), '');
    });

    test('provider matching is trimmed and case-insensitive', () {
      expect(discoverDefaultsFor(' YouTube '), 'popular music');
      expect(discoverDefaultsFor('ARCHIVE'), '');
    });

    test('unknown providers browse unfiltered (empty default)', () {
      expect(discoverDefaultsFor('deezer'), '');
      expect(discoverDefaultsFor(''), '');
    });
  });

  group('effectiveDiscoverQuery', () {
    test('blank/null submitted queries fall back to the default', () {
      expect(effectiveDiscoverQuery('youtube', null), 'popular music');
      expect(effectiveDiscoverQuery('youtube', ''), 'popular music');
      expect(effectiveDiscoverQuery('youtube', '  '), 'popular music');
      expect(effectiveDiscoverQuery('archive', ''), '');
      expect(effectiveDiscoverQuery('radio', null), '');
      expect(effectiveDiscoverQuery('server', ' '), '');
    });

    test('a submitted query wins, trimmed', () {
      expect(effectiveDiscoverQuery('youtube', '  jazz  '), 'jazz');
      expect(effectiveDiscoverQuery('archive', 'beethoven'), 'beethoven');
      expect(effectiveDiscoverQuery('server', 'miles'), 'miles');
    });
  });

  group('nextDiscoverOffset', () {
    test('more pages advance by the raw fetched count', () {
      expect(
        nextDiscoverOffset(currentOffset: 0, fetchedCount: 20, more: true),
        20,
      );
      expect(
        nextDiscoverOffset(currentOffset: 20, fetchedCount: 20, more: true),
        40,
      );
      // Raw delta (incl. skipped rows) is what catalog pages report:
      // next-offset may exceed the kept-track count.
      expect(
        nextDiscoverOffset(currentOffset: 40, fetchedCount: 4, more: true),
        44,
      );
    });

    test('no more pages keeps the current offset', () {
      expect(
        nextDiscoverOffset(currentOffset: 20, fetchedCount: 20, more: false),
        20,
      );
      expect(
        nextDiscoverOffset(currentOffset: 0, fetchedCount: 20, more: false),
        0,
      );
    });

    test('nothing fetched never advances (no stuck-offset loop)', () {
      expect(
        nextDiscoverOffset(currentOffset: 20, fetchedCount: 0, more: true),
        20,
      );
      expect(
        nextDiscoverOffset(currentOffset: 20, fetchedCount: -3, more: true),
        20,
      );
    });

    test('negative current offset is clamped to 0', () {
      expect(
        nextDiscoverOffset(currentOffset: -10, fetchedCount: 20, more: true),
        20,
      );
      expect(
        nextDiscoverOffset(currentOffset: -10, fetchedCount: 20, more: false),
        0,
      );
    });
  });

  group('mergeDiscoverPages', () {
    test('appends incoming pages preserving order', () {
      final merged = mergeDiscoverPages([_t('a'), _t('b')], [_t('c')]);
      expect(merged.map((t) => t.id), ['a', 'b', 'c']);
    });

    test('cross-page duplicates drop, first occurrence wins', () {
      final merged = mergeDiscoverPages(
        [_t('a', 'First A'), _t('b')],
        [_t('a', 'Later A'), _t('c'), _t('b', 'Later B')],
      );
      expect(merged.map((t) => t.id), ['a', 'b', 'c']);
      expect(merged.map((t) => t.title), ['First A', 'b', 'c']);
    });

    test('duplicates within a single page collapse too', () {
      final merged = mergeDiscoverPages(const [], [
        _t('x'),
        _t('x', 'dup'),
        _t('y'),
        _t('y'),
      ]);
      expect(merged.map((t) => t.id), ['x', 'y']);
    });

    test('empty inputs stay empty; inputs are not mutated', () {
      expect(mergeDiscoverPages(const [], const []), isEmpty);
      final existing = [_t('a')];
      final incoming = [_t('b')];
      expect(mergeDiscoverPages(existing, incoming), hasLength(2));
      expect(existing, hasLength(1));
      expect(incoming, hasLength(1));
    });
  });

  group('filterDiscoverTracks (filter by source)', () {
    final mixed = [
      _t('youtube:v1'),
      _t('archive:a1'),
      _t('radio:r1'),
      _t('server:s1'),
      _t('server:jellyfin:j1'),
      _t('content://media/external/audio/media/9'),
      _t('youtube:v2'),
    ];

    test('keeps only tracks of the chosen source, in order', () {
      expect(
        filterDiscoverTracks(mixed, DiscoverSource.youtube).map((t) => t.id),
        ['youtube:v1', 'youtube:v2'],
      );
      expect(
        filterDiscoverTracks(mixed, DiscoverSource.archive).map((t) => t.id),
        ['archive:a1'],
      );
      expect(
        filterDiscoverTracks(mixed, DiscoverSource.radio).map((t) => t.id),
        ['radio:r1'],
      );
      // Jellyfin rows carry server: ids, so they belong to My server.
      expect(
        filterDiscoverTracks(mixed, DiscoverSource.server).map((t) => t.id),
        ['server:s1', 'server:jellyfin:j1'],
      );
    });

    test('device tracks match no discover source', () {
      final deviceTrack = mixed.firstWhere(
        (t) => t.id.startsWith('content://'),
      );
      for (final source in DiscoverSource.values) {
        expect(
          filterDiscoverTracks([deviceTrack], source),
          isEmpty,
          reason: '$source',
        );
      }
      expect(filterDiscoverTracks(const [], DiscoverSource.youtube), isEmpty);
    });

    test('merged pages filtered by source match a single-source page', () {
      // End-to-end of the two helpers the screen composes per load.
      final merged = mergeDiscoverPages(
        [_t('radio:r1', 'One')],
        [_t('radio:r1', 'dup'), _t('radio:r2', 'Two'), _t('youtube:v9')],
      );
      expect(
        filterDiscoverTracks(merged, DiscoverSource.radio).map((t) => t.id),
        ['radio:r1', 'radio:r2'],
      );
    });
  });

  group('shouldLoadMoreDiscover', () {
    test('at the end (within threshold) loads more', () {
      expect(
        shouldLoadMoreDiscover(
          isLoading: false,
          more: true,
          pixels: 1000,
          maxScrollExtent: 1000,
        ),
        isTrue,
      );
      expect(
        shouldLoadMoreDiscover(
          isLoading: false,
          more: true,
          pixels: 800,
          maxScrollExtent: 1000,
        ),
        isTrue,
        reason: 'within the 240px threshold (1000-240=760 <= 800)',
      );
      expect(
        shouldLoadMoreDiscover(
          isLoading: false,
          more: true,
          pixels: 759,
          maxScrollExtent: 1000,
        ),
        isFalse,
      );
    });

    test('custom threshold widens/narrows the trigger zone', () {
      expect(
        shouldLoadMoreDiscover(
          isLoading: false,
          more: true,
          pixels: 500,
          maxScrollExtent: 1000,
          threshold: 600,
        ),
        isTrue,
      );
      expect(
        shouldLoadMoreDiscover(
          isLoading: false,
          more: true,
          pixels: 500,
          maxScrollExtent: 1000,
          threshold: 100,
        ),
        isFalse,
      );
    });

    test('never while loading or at the last page', () {
      expect(
        shouldLoadMoreDiscover(
          isLoading: true,
          more: true,
          pixels: 1000,
          maxScrollExtent: 1000,
        ),
        isFalse,
      );
      expect(
        shouldLoadMoreDiscover(
          isLoading: false,
          more: false,
          pixels: 1000,
          maxScrollExtent: 1000,
        ),
        isFalse,
      );
    });

    test('a non-scrollable list counts as at-end', () {
      expect(
        shouldLoadMoreDiscover(
          isLoading: false,
          more: true,
          pixels: 0,
          maxScrollExtent: 0,
        ),
        isTrue,
      );
    });
  });

  group('discoverFailureMessage', () {
    test('localised per failure in English and Arabic', () {
      expect(
        discoverFailureMessage(Failure.offline, arabic: false),
        contains('No connection'),
      );
      expect(
        discoverFailureMessage(Failure.offline, arabic: true),
        contains('لا يوجد اتصال'),
      );
      expect(
        discoverFailureMessage(Failure.access, arabic: false),
        contains('not configured'),
      );
      expect(
        discoverFailureMessage(Failure.access, arabic: true),
        contains('غير مهيأ'),
      );
      expect(
        discoverFailureMessage(Failure.timeout, arabic: false),
        contains('timed out'),
      );
      expect(
        discoverFailureMessage(Failure.limit, arabic: true),
        contains('حد الطلبات'),
      );
    });

    test('unlisted failures fall back to the generic message', () {
      for (final failure in [
        Failure.format,
        Failure.missing,
        Failure.playback,
        Failure.storage,
        Failure.server,
      ]) {
        final en = discoverFailureMessage(failure, arabic: false);
        final ar = discoverFailureMessage(failure, arabic: true);
        expect(en, isNotEmpty, reason: '$failure en');
        expect(ar, isNotEmpty, reason: '$failure ar');
        expect(en, isNot(ar));
      }
      expect(
        discoverFailureMessage(Failure.format, arabic: false),
        contains('Something went wrong'),
      );
    });
  });
}
