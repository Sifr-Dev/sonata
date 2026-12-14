// Wave 8 (Home + Library): pure helpers only — bucketing, greetings,
// recents ordering, sorting, grouping, filtering, subtitle/favourite
// logic. No widget pumping and no provider graph, so this file stays
// fast and hermetic.
//
// Stock material import pinned by docs/DESIGN.md; see sonata_theme.dart.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/providers.dart' show ListenRecord;
import 'package:sonata/core/theme/sonata_tokens.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/home/home_screen.dart';
import 'package:sonata/ui/library/library_screen.dart';
import 'package:sonata/ui/widgets/cover.dart';
import 'package:sonata/ui/widgets/track_tile.dart';

Track _t(
  String id, {
  String title = '',
  String artist = '',
  String album = '',
  String albumArtist = '',
  int ms = 0,
  int year = 0,
  int number = 0,
  int disc = 0,
  String folder = '',
  int modifiedMs = 0,
}) => Track(
  id: id,
  title: title,
  artist: artist,
  album: album,
  albumArtist: albumArtist,
  ms: ms,
  year: year,
  number: number,
  disc: disc,
  folder: folder,
  modifiedMs: modifiedMs,
);

void main() {
  group('bucketForWidth', () {
    test('clamps to the 160 floor', () {
      expect(bucketForWidth(48, 1), 160);
      expect(bucketForWidth(10, 3), 160);
      expect(bucketForWidth(48, 0), 160);
    });

    test('scales by devicePixelRatio inside the range', () {
      expect(bucketForWidth(100, 2), 200);
      expect(bucketForWidth(132, 2.625), 347);
      expect(bucketForWidth(200, 1.5), 300);
    });

    test('clamps to the 720 ceiling', () {
      expect(bucketForWidth(720, 2), 720);
      expect(bucketForWidth(1000, 3), 720);
    });

    test('degenerate sizes fall back to 160', () {
      expect(bucketForWidth(0, 2), 160);
      expect(bucketForWidth(-5, 2), 160);
      expect(bucketForWidth(double.nan, 2), 160);
      expect(bucketForWidth(48, double.nan), 160);
      expect(bucketForWidth(48, double.infinity), 160);
    });
  });

  group('greetingForHour', () {
    test('english dayparts', () {
      expect(greetingForHour(7, arabic: false), 'Good morning');
      expect(greetingForHour(11, arabic: false), 'Good morning');
      expect(greetingForHour(12, arabic: false), 'Good afternoon');
      expect(greetingForHour(16, arabic: false), 'Good afternoon');
      expect(greetingForHour(17, arabic: false), 'Good evening');
      expect(greetingForHour(23, arabic: false), 'Good evening');
      expect(greetingForHour(0, arabic: false), 'Good evening');
      expect(greetingForHour(4, arabic: false), 'Good evening');
    });

    test('arabic dayparts', () {
      expect(greetingForHour(7, arabic: true), 'صباح الخير');
      expect(greetingForHour(13, arabic: true), 'نهارك سعيد');
      expect(greetingForHour(20, arabic: true), 'مساء الخير');
    });

    test('out-of-range hours clamp', () {
      expect(greetingForHour(-3, arabic: false), 'Good evening');
      expect(greetingForHour(99, arabic: false), 'Good evening');
    });
  });

  group('homeStaggerDuration', () {
    test('scales with motion and index', () {
      expect(
        homeStaggerDuration(0, SonataMotion.full),
        const Duration(milliseconds: 220),
      );
      expect(
        homeStaggerDuration(2, SonataMotion.full),
        const Duration(milliseconds: 360),
      );
      expect(homeStaggerDuration(2, SonataMotion.instant), Duration.zero);
      expect(
        homeStaggerDuration(1, SonataMotion(scale: 0.5)),
        const Duration(milliseconds: 145),
      );
    });
  });

  group('recentTracksFromRecords', () {
    ListenRecord rec(Track track, int lastMs, {int count = 1}) =>
        (track: track, count: count, seconds: 0, lastMs: lastMs);

    test('orders by lastMs desc, dedupes, caps at limit', () {
      final a = _t('a');
      final b = _t('b');
      final c = _t('c');
      final out = recentTracksFromRecords([
        rec(a, 100),
        rec(b, 300),
        rec(a, 200), // duplicate id, later than b's first? no: 200 < 300
        rec(c, 50),
      ], limit: 20);
      expect(out.map((t) => t.id), ['b', 'a', 'c']);
    });

    test('play count breaks lastMs ties', () {
      final a = _t('a');
      final b = _t('b');
      final out = recentTracksFromRecords([
        rec(a, 100, count: 1),
        rec(b, 100, count: 9),
      ]);
      expect(out.map((t) => t.id), ['b', 'a']);
    });

    test('limit and empty input', () {
      final records = [for (var i = 0; i < 25; i++) rec(_t('t$i'), i)];
      expect(recentTracksFromRecords(records, limit: 20).length, 20);
      expect(recentTracksFromRecords(const []), isEmpty);
      expect(recentTracksFromRecords(records, limit: 0), isEmpty);
    });
  });

  group('recentByModified', () {
    test('newest first with title tie-break', () {
      final tracks = [
        _t('1', title: 'Beta', modifiedMs: 10),
        _t('2', title: 'Alpha', modifiedMs: 10),
        _t('3', title: 'Gamma', modifiedMs: 99),
      ];
      expect(recentByModified(tracks).map((t) => t.id), ['3', '2', '1']);
      expect(recentByModified(tracks, limit: 2).length, 2);
      expect(recentByModified(const []), isEmpty);
    });
  });

  group('compareTracks / sortTracks', () {
    final tracks = [
      _t('1', title: 'banana', artist: 'Zed', album: 'B', year: 2001, ms: 3000),
      _t('2', title: 'Apple', artist: 'amy', album: 'A', year: 1999, ms: 1000),
      _t('3', title: 'cherry', artist: 'Amy', album: 'C', year: 2010, ms: 2000),
    ];

    test('title asc/desc is case-insensitive', () {
      expect(sortTracks(tracks, TrackSortField.title).map((t) => t.id), [
        '2',
        '1',
        '3',
      ]);
      expect(
        sortTracks(
          tracks,
          TrackSortField.title,
          ascending: false,
        ).map((t) => t.id),
        ['3', '1', '2'],
      );
    });

    test('artist ties fall back to title', () {
      // amy/Amy tie on artist (case-insensitive) → title decides.
      expect(sortTracks(tracks, TrackSortField.artist).map((t) => t.id), [
        '2',
        '3',
        '1',
      ]);
    });

    test('album, year, duration orderings', () {
      expect(sortTracks(tracks, TrackSortField.album).map((t) => t.id), [
        '2',
        '1',
        '3',
      ]);
      expect(sortTracks(tracks, TrackSortField.year).map((t) => t.id), [
        '2',
        '1',
        '3',
      ]);
      expect(
        sortTracks(
          tracks,
          TrackSortField.year,
          ascending: false,
        ).map((t) => t.id),
        ['3', '1', '2'],
      );
      expect(sortTracks(tracks, TrackSortField.duration).map((t) => t.id), [
        '2',
        '3',
        '1',
      ]);
    });

    test('does not mutate the input list', () {
      final input = [...tracks];
      sortTracks(input, TrackSortField.year, ascending: false);
      expect(input.map((t) => t.id), ['1', '2', '3']);
    });

    test('sortFieldLabel covers every field in both languages', () {
      for (final field in TrackSortField.values) {
        expect(sortFieldLabel(field, arabic: false), isNotEmpty);
        expect(sortFieldLabel(field, arabic: true), isNotEmpty);
        expect(
          sortFieldLabel(field, arabic: false),
          isNot(sortFieldLabel(field, arabic: true)),
        );
      }
    });
  });

  group('groupAlbums', () {
    test('groups by album + albumArtist and orders tracks by disc/number', () {
      final tracks = [
        _t('1', title: 'Two', album: 'Alb', albumArtist: 'Art', number: 2),
        _t('2', title: 'One', album: 'Alb', albumArtist: 'Art', number: 1),
        _t('3', title: 'Other', album: 'Alb', albumArtist: 'Someone Else'),
        _t('4', title: 'Loose', album: '', artist: 'Art', year: 1998),
        _t('5', title: 'Newer', album: '', artist: 'Art', year: 2005),
      ];
      final groups = groupAlbums(tracks);
      // 'Alb' (Art), 'Alb' (Someone Else), '' (unknown, last).
      expect(groups.length, 3);
      expect(groups[0].tracks.map((t) => t.id), ['2', '1']);
      expect(groups[0].artist, 'Art');
      expect(groups[1].artist, 'Someone Else');
      expect(groups[2].title, '');
      expect(groups[2].year, 2005);
      // Same albumArtist+album key is shared with albumTracksOf.
      expect(tracksForAlbumKey(tracks, groups[0].key).map((t) => t.id), [
        '2',
        '1',
      ]);
      expect(albumTracksOf(tracks, tracks[0]).map((t) => t.id), ['2', '1']);
    });
  });

  group('groupArtists', () {
    test('merges case variants, sorts names, unknown last', () {
      final tracks = [
        _t('1', title: 'B song', artist: 'amy'),
        _t('2', title: 'A song', artist: 'Amy'),
        _t('3', title: 'Z', artist: 'Zed'),
        _t('4', title: 'No one', artist: ''),
      ];
      final groups = groupArtists(tracks);
      expect(groups.length, 3);
      expect(groups.first.name.toLowerCase(), 'amy');
      expect(groups.first.tracks.map((t) => t.id), ['2', '1']);
      expect(groups.last.name, '');
      expect(filterByArtist(tracks, 'AMY').length, 2);
      expect(filterByArtist(tracks, '').single.id, '4');
    });
  });

  group('groupFolders + folderBasename', () {
    test('groups by path, unknown last, basename extraction', () {
      final tracks = [
        _t('1', folder: '/music/rock'),
        _t('2', folder: '/music/rock'),
        _t('3', folder: '/music/jazz'),
        _t('4', folder: ''),
      ];
      final groups = groupFolders(tracks);
      expect(groups.map((g) => g.path), ['/music/jazz', '/music/rock', '']);
      expect(groups[1].tracks.length, 2);
      expect(filterByFolder(tracks, '/music/rock').length, 2);
      expect(folderBasename('/music/rock'), 'rock');
      expect(folderBasename('/music/rock/'), 'rock');
      expect(folderBasename(''), '');
      expect(folderBasename('plain'), 'plain');
    });
  });

  group('totalDuration', () {
    test('sums positive durations only', () {
      expect(
        totalDuration([_t('1', ms: 1000), _t('2', ms: 0), _t('3', ms: 2500)]),
        const Duration(milliseconds: 3500),
      );
      expect(totalDuration(const []), Duration.zero);
    });
  });

  group('trackSubtitle', () {
    test('artist + duration, live streams, fallbacks', () {
      expect(
        trackSubtitle(_t('1', artist: 'Radiohead', ms: 257000)),
        'Radiohead · 04:17',
      );
      expect(trackSubtitle(_t('2', artist: 'X', ms: 0)), 'X');
      expect(
        trackSubtitle(_t('3', artist: '', ms: 61000)),
        'Unknown artist · 01:01',
      );
      expect(
        trackSubtitle(_t('radio:1', artist: 'Live FM'), arabic: true),
        'Live FM · مباشر',
      );
      expect(
        trackSubtitle(_t('radio:2', artist: '', ms: 0), arabic: true),
        'فنان غير معروف · مباشر',
      );
    });
  });

  group('favourites helpers', () {
    final likes = _t('like');
    final other = _t('other');

    test('isFavouriteTrack reads the hearts list case-insensitively', () {
      final shelves = {
        kLikesList: [likes],
        'Mix': [other],
      };
      expect(isFavouriteTrack(shelves, 'like'), isTrue);
      expect(isFavouriteTrack(shelves, 'other'), isFalse);
      expect(isFavouriteTrack(const {}, 'like'), isFalse);
    });

    test('toggledFavourites adds, removes, and dedupes', () {
      expect(toggledFavourites(const [], likes), [likes]);
      expect(toggledFavourites([likes, other], likes), [other]);
      expect(toggledFavourites([likes, likes, other], other), [likes]);
      // Input is not mutated.
      final input = [likes];
      toggledFavourites(input, other);
      expect(input, [likes]);
    });

    test('shelfDisplayName only renames the hearts list', () {
      expect(shelfDisplayName(kLikesList), 'Favourites');
      expect(shelfDisplayName(kLikesList, arabic: true), 'المفضلة');
      expect(shelfDisplayName('Road trip'), 'Road trip');
    });
  });

  group('isArabicLocaleValue', () {
    test('accepts Locale and string shapes', () {
      expect(isArabicLocaleValue(const Locale('ar')), isTrue);
      expect(isArabicLocaleValue(const Locale('ar', 'EG')), isTrue);
      expect(isArabicLocaleValue(const Locale('en')), isFalse);
      expect(isArabicLocaleValue('ar'), isTrue);
      expect(isArabicLocaleValue('ar-EG'), isTrue);
      expect(isArabicLocaleValue('en'), isFalse);
      expect(isArabicLocaleValue(null), isFalse);
      expect(isArabicLocaleValue(42), isFalse);
    });
  });

  group('trackArtIsNetwork', () {
    test('http(s) art only', () {
      expect(trackArtIsNetwork(_t('1')), isFalse);
      expect(
        trackArtIsNetwork(
          Track(id: 'youtube:x', art: 'https://i.ytimg.com/vi/x/hq.jpg'),
        ),
        isTrue,
      );
      expect(
        trackArtIsNetwork(
          const Track(id: 'content://media/1', art: 'content://media/art/1'),
        ),
        isFalse,
      );
    });
  });
}
