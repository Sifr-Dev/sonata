import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/smart_playlists.dart';
import 'package:sonata/domain/track.dart';

const int day = msPerDay;

/// Fixed evaluation clock: 2026-06-15T12:00Z.
final int now = DateTime.utc(2026, 6, 15, 12).millisecondsSinceEpoch;

int daysAgo(int n) => now - n * day;

Track track(
  String id, {
  String title = 'Title',
  String artist = 'Artist',
  String album = 'Album',
  String genre = 'Rock',
  int ms = 180000,
  int year = 2000,
  int bpm = 120,
  int modified = 0,
}) => Track(
  id,
  title,
  artist,
  album: album,
  genre: genre,
  ms: ms,
  year: year,
  bpm: bpm,
  modified: modified,
);

/// a: 5 plays / 5 days ago, 1990 rock, 3:00, 90 bpm, added 200 days ago.
/// b: 12 plays / 2 days ago, 2010 jazz, 4:00, 128 bpm, added 10 days ago.
/// c: never played, 2020 rock, 3:20, 140 bpm, added 2 days ago.
/// d: 1 play / 60 days ago, favourite, 1975 pop, 5:00, 100 bpm, no stamp.
/// e: never played, 2005 ambient, unknown duration/bpm, no stamp.
final List<Track> library = [
  track(
    'a',
    title: 'Alpha',
    artist: 'Aria',
    album: 'Aalbum',
    genre: 'Rock',
    year: 1990,
    bpm: 90,
    modified: daysAgo(200),
  ),
  track(
    'b',
    title: 'Beta',
    artist: 'Brio',
    album: 'Balbum',
    genre: 'Jazz',
    ms: 240000,
    year: 2010,
    bpm: 128,
    modified: daysAgo(10),
  ),
  track(
    'c',
    title: 'Gamma',
    artist: 'Cello',
    album: 'Calbum',
    genre: 'Rock',
    ms: 200000,
    year: 2020,
    bpm: 140,
    modified: daysAgo(2),
  ),
  track(
    'd',
    title: 'Delta',
    artist: 'Dune',
    album: 'Dalbum',
    genre: 'Pop',
    ms: 300000,
    year: 1975,
    bpm: 100,
  ),
  track(
    'e',
    title: 'Epsilon',
    artist: 'Echo',
    album: 'Ealbum',
    genre: 'Ambient',
    ms: 0,
    year: 2005,
    bpm: 0,
  ),
];

final Map<String, ListenAgg> listens = {
  'a': ListenAgg(count: 5, seconds: 900, lastMs: daysAgo(5)),
  'b': ListenAgg(count: 12, seconds: 3000, lastMs: daysAgo(2)),
  'd': ListenAgg(count: 1, seconds: 300, lastMs: daysAgo(60)),
};

SmartInput input({
  List<Track>? tracks,
  Map<String, ListenAgg>? history,
  Set<String> favourites = const {'d'},
}) => SmartInput(
  tracks: tracks ?? library,
  listens: history ?? listens,
  favouriteIds: favourites,
  nowMs: now,
);

List<String> ids(List<Track> tracks) => [for (final t in tracks) t.id];

SmartRules rules(List<SmartRule> list) => SmartRules.simple(list);

void main() {
  group('group logic', () {
    test('all within a group', () {
      final r = rules([
        const SmartRule.minPlays(5),
        const SmartRule.yearMin(2000),
      ]);
      // 'a' has the plays but not the year; 'b' has both.
      expect(ids(evaluate(r, input())), ['b']);
    });

    test('any within a group', () {
      final r = SmartRules([
        const SmartGroup([
          SmartRule.minPlays(10),
          SmartRule.yearMax(1980),
        ], logic: Logic.any),
      ]);
      expect(ids(evaluate(r, input())), ['b', 'd']);
    });

    test('across: any combines groups', () {
      final r = SmartRules([
        const SmartGroup([SmartRule.yearMax(1980)]),
        const SmartGroup([SmartRule.minPlays(10)]),
      ], across: Logic.any);
      expect(ids(evaluate(r, input())), ['b', 'd']);
    });

    test('across: all combines groups', () {
      final r = SmartRules([
        const SmartGroup([SmartRule.minPlays(1)]),
        const SmartGroup([SmartRule.yearMin(2000)]),
      ]);
      expect(ids(evaluate(r, input())), ['b']);
    });

    test('empty groups are ignored, no usable group matches nothing', () {
      final ignored = SmartRules([
        const SmartGroup([]),
        const SmartGroup([SmartRule.yearMin(2000)]),
      ]);
      expect(ids(evaluate(ignored, input())), ['b', 'c', 'e']);
      expect(evaluate(const SmartRules([]), input()), isEmpty);
      expect(evaluate(const SmartRules([SmartGroup([])]), input()), isEmpty);
    });

    test('preserves input order', () {
      final r = rules([
        const SmartRule(SmartField.plays, SmartOp.gte, value: 0),
      ]);
      expect(ids(evaluate(r, input())), ['a', 'b', 'c', 'd', 'e']);
    });
  });

  group('builtins', () {
    test('forgottenFavorites: played before the window', () {
      // 'a' is 5 days old, so only a 4-day window forgets it.
      expect(ids(evaluate(SmartRules.forgottenFavorites(days: 4), input())), [
        'a',
        'd',
      ]);
      // Default 30 days leaves the 60-day-old track only.
      expect(ids(evaluate(SmartRules.forgottenFavorites(), input())), ['d']);
    });

    test('forgottenFavorites: minPlays and favouriteOnly', () {
      expect(
        ids(
          evaluate(
            SmartRules.forgottenFavorites(days: 30, minPlays: 2),
            input(),
          ),
        ),
        isEmpty,
      );
      expect(
        ids(
          evaluate(
            SmartRules.forgottenFavorites(days: 30, favouriteOnly: true),
            input(),
          ),
        ),
        ['d'],
      );
      expect(
        ids(
          evaluate(
            SmartRules.forgottenFavorites(days: 30, favouriteOnly: true),
            input(favourites: const <String>{}),
          ),
        ),
        isEmpty,
      );
    });

    test('newGems: played, but barely', () {
      expect(ids(evaluate(SmartRules.newGems(), input())), ['d']);
      expect(ids(evaluate(SmartRules.newGems(maxPlays: 0), input())), isEmpty);
    });

    test('topPlayed: recent and often', () {
      expect(
        ids(evaluate(SmartRules.topPlayed(days: 30, minPlays: 3), input())),
        ['a', 'b'],
      );
      expect(
        ids(evaluate(SmartRules.topPlayed(days: 30, minPlays: 10), input())),
        ['b'],
      );
    });

    test('recentlyPlayed: last week', () {
      expect(ids(evaluate(SmartRules.recentlyPlayed(), input())), ['a', 'b']);
      expect(
        ids(evaluate(SmartRules.recentlyPlayed(days: 1), input())),
        isEmpty,
      );
    });

    test('neverPlayed', () {
      expect(ids(evaluate(SmartRules.neverPlayed(), input())), ['c', 'e']);
    });
  });

  group('fields', () {
    test('neverPlayed isFalse and a zero-count aggregate', () {
      final played = rules([
        const SmartRule(SmartField.neverPlayed, SmartOp.isFalse),
      ]);
      expect(ids(evaluate(played, input())), ['a', 'b', 'd']);

      // A row with count 0 is still "never played".
      final zero = input(
        history: {'a': const ListenAgg(count: 0, seconds: 0, lastMs: 0)},
      );
      expect(ids(evaluate(SmartRules.neverPlayed(), zero)), ids(library));
    });

    test('favourite flag', () {
      expect(ids(evaluate(rules([const SmartRule.favourite()]), input())), [
        'd',
      ]);
      expect(
        ids(
          evaluate(
            rules([const SmartRule(SmartField.favourite, SmartOp.isFalse)]),
            input(),
          ),
        ),
        ['a', 'b', 'c', 'e'],
      );
    });

    test('year bounds', () {
      expect(ids(evaluate(rules([const SmartRule.yearMin(2000)]), input())), [
        'b',
        'c',
        'e',
      ]);
      expect(ids(evaluate(rules([const SmartRule.yearMax(1990)]), input())), [
        'a',
        'd',
      ]);
    });

    test('duration bounds', () {
      expect(
        ids(evaluate(rules([const SmartRule.durationMinMs(200000)]), input())),
        ['b', 'c', 'd'],
      );
      // 'e' has an unknown (0 ms) duration and is compared as 0.
      expect(
        ids(evaluate(rules([const SmartRule.durationMaxMs(200000)]), input())),
        ['a', 'c', 'e'],
      );
    });

    test('bpm bounds', () {
      expect(ids(evaluate(rules([const SmartRule.bpmMin(120)]), input())), [
        'b',
        'c',
      ]);
      expect(ids(evaluate(rules([const SmartRule.bpmMax(100)]), input())), [
        'a',
        'd',
        'e',
      ]);
    });

    test('text contains / notContains are case-insensitive', () {
      expect(
        ids(evaluate(rules([const SmartRule.titleContains('ET')]), input())),
        ['b'],
      );
      expect(
        ids(evaluate(rules([const SmartRule.genreContains('roc')]), input())),
        ['a', 'c'],
      );
      expect(
        ids(
          evaluate(
            rules([
              const SmartRule(
                SmartField.artist,
                SmartOp.notContains,
                text: 'a',
              ),
            ]),
            input(),
          ),
        ),
        ['b', 'c', 'd', 'e'],
      );
      expect(
        ids(
          evaluate(rules([const SmartRule.albumContains('calbum')]), input()),
        ),
        ['c'],
      );
    });

    test('secondsListened', () {
      final r = rules([
        const SmartRule(SmartField.secondsListened, SmartOp.gte, value: 1000),
      ]);
      expect(ids(evaluate(r, input())), ['b']);
    });

    test('addedDaysAgo uses modified as added-date proxy', () {
      final recent = rules([
        const SmartRule(SmartField.addedDaysAgo, SmartOp.withinDays, value: 30),
      ]);
      expect(ids(evaluate(recent, input())), ['b', 'c']);

      // Unknown stamps count as infinitely long ago.
      final old = rules([
        const SmartRule(SmartField.addedDaysAgo, SmartOp.gt, value: 150),
      ]);
      expect(ids(evaluate(old, input())), ['a', 'd', 'e']);
    });

    test('lastPlayedDaysAgo: never played counts as infinitely old', () {
      final old = rules([
        const SmartRule(SmartField.lastPlayedDaysAgo, SmartOp.gt, value: 30),
      ]);
      expect(ids(evaluate(old, input())), ['c', 'd', 'e']);
      final recent = rules([const SmartRule.playedWithinDays(30)]);
      expect(ids(evaluate(recent, input())), ['a', 'b']);
    });
  });

  group('sortSmart', () {
    final pool = [for (final t in library) t];

    test('playsDesc with title tiebreak', () {
      expect(ids(sortSmart(pool, SmartSort.playsDesc, listens: listens)), [
        'b',
        'a',
        'd',
        'e',
        'c',
      ]);
    });

    test('lastPlayedDesc', () {
      expect(ids(sortSmart(pool, SmartSort.lastPlayedDesc, listens: listens)), [
        'b',
        'a',
        'd',
        'e',
        'c',
      ]);
    });

    test('titleAsc', () {
      expect(ids(sortSmart(pool, SmartSort.titleAsc)), [
        'a',
        'b',
        'd',
        'e',
        'c',
      ]);
    });

    test('randomDaily is stable within a day and a permutation', () {
      final first = ids(sortSmart(pool, SmartSort.randomDaily, nowMs: now));
      final second = ids(
        sortSmart(
          [...pool.reversed],
          SmartSort.randomDaily,
          nowMs: now + 3600000,
        ),
      );
      expect(second, first);
      expect(first.toSet(), ids(library).toSet());
      expect(first.length, library.length);
    });
  });

  group('applyLimit', () {
    final pool = [for (final t in library) t];

    test('caps by track count', () {
      expect(ids(applyLimit(pool, maxTracks: 2)), ['a', 'b']);
      expect(applyLimit(pool, maxTracks: 0), isEmpty);
    });

    test('caps by cumulative duration', () {
      // a + b = 420000; adding c (200000) would cross 500000.
      expect(ids(applyLimit(pool, maxMs: 500000)), ['a', 'b']);
      // Exact fits are allowed; one millisecond less cuts the third track.
      expect(ids(applyLimit(pool, maxMs: 620000)), ['a', 'b', 'c']);
      expect(ids(applyLimit(pool, maxMs: 619999)), ['a', 'b']);
    });

    test('always keeps the first track and honours both caps', () {
      expect(ids(applyLimit(pool, maxMs: 1000)), ['a']);
      expect(ids(applyLimit(pool, maxTracks: 3, maxMs: 450000)), ['a', 'b']);
    });

    test('no caps returns a copy', () {
      final limited = applyLimit(pool);
      expect(ids(limited), ids(pool));
      expect(identical(limited, pool), isFalse);
    });
  });

  group('json', () {
    final compound = SmartRules([
      const SmartGroup([
        SmartRule.minPlays(2),
        SmartRule.genreContains('rock'),
      ]),
      const SmartGroup([
        SmartRule(SmartField.year, SmartOp.gte, value: 2020),
        SmartRule(SmartField.durationMs, SmartOp.lt, value: 210000),
      ], logic: Logic.any),
    ], across: Logic.any);

    test('round-trips a compound rule', () {
      final encoded = jsonEncode(compound.toJson());
      final decoded = SmartRules.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );
      expect(decoded, compound);
      expect(jsonEncode(decoded.toJson()), encoded);
      expect(ids(evaluate(decoded, input())), ids(evaluate(compound, input())));
      // 'a' plays rock and is short; 'c' is a 2020 rock track; 'e' has an
      // unknown (0 ms) duration, which satisfies the second group's `lt`.
      expect(ids(evaluate(compound, input())), ['a', 'c', 'e']);
    });

    test('round-trips flags and text exactly', () {
      final r = SmartRules([
        const SmartGroup([
          SmartRule.neverPlayed(),
          SmartRule.textual(SmartField.album, SmartOp.contains, 'Calbum'),
        ], logic: Logic.any),
      ], across: Logic.any);
      final back = SmartRules.fromJson(
        jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>,
      );
      expect(back, r);
      expect(ids(evaluate(back, input())), ['c', 'e']);
    });

    test('rejects unknown field or op', () {
      expect(
        () => SmartRule.fromJson({'field': 'mood', 'op': 'eq', 'value': 1}),
        throwsFormatException,
      );
      expect(
        () =>
            SmartRule.fromJson({'field': 'plays', 'op': 'smells', 'value': 1}),
        throwsFormatException,
      );
    });
  });
}
