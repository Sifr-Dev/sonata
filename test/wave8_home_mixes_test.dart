import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/home_mixes.dart';
import 'package:sonata/domain/smart_playlists.dart';
import 'package:sonata/domain/track.dart';

/// Fixed evaluation clock: 2026-06-15T12:30Z (UTC hour 12).
final int now = DateTime.utc(2026, 6, 15, 12, 30).millisecondsSinceEpoch;

int at(int month, int day, int hour, [int minute = 0]) =>
    DateTime.utc(2026, month, day, hour, minute).millisecondsSinceEpoch;

int daysAgo(int n) => now - n * msPerDay;

Track track(String id) => Track(id, 'Title $id', 'Artist $id');

ListenAgg agg(int count, int seconds, int lastMs) =>
    ListenAgg(count: count, seconds: seconds, lastMs: lastMs);

HomeMixInput make({
  List<Track>? tracks,
  Map<String, ListenAgg>? listens,
  Set<String> favs = const {},
  int? nowMs,
}) => HomeMixInput(
  tracks: tracks ?? const [],
  listens: listens ?? const {},
  favouriteIds: favs,
  nowMs: nowMs ?? now,
);

List<String> ids(List<Track> tracks) => [for (final t in tracks) t.id];

void main() {
  group('nowAgoMix', () {
    test('window wraps midnight (±1h circular)', () {
      final midnight = at(6, 15, 0, 15);
      final input = make(
        nowMs: midnight,
        tracks: [track('a'), track('b'), track('c'), track('d'), track('e')],
        listens: {
          'a': agg(1, 100, at(6, 14, 23, 45)), // 23:xx, distance 1 ✓
          'b': agg(2, 100, at(6, 10, 0, 5)), // 00:xx, distance 0 ✓
          'c': agg(1, 100, at(6, 14, 1, 5)), // 01:xx, distance 1 ✓
          'd': agg(1, 100, at(6, 14, 2, 5)), // 02:xx, distance 2 ✗
          'e': agg(1, 100, at(6, 14, 22, 5)), // 22:xx, distance 2 ✗
        },
      );
      // Sorted lastMs desc.
      expect(ids(nowAgoMix(input)), ['a', 'c', 'b']);
    });

    test('midday window edges and the played-at-least-once rule', () {
      final input = make(
        tracks: [
          track('h11'),
          track('h12'),
          track('h13'),
          track('h10'),
          track('h14'),
          track('zero'),
          track('never'),
        ],
        listens: {
          'h11': agg(1, 10, at(6, 14, 11, 59)),
          'h12': agg(1, 10, at(6, 14, 12, 0)),
          'h13': agg(1, 10, at(6, 14, 13, 59)),
          'h10': agg(1, 10, at(6, 14, 10, 59)),
          'h14': agg(1, 10, at(6, 14, 14, 0)),
          'zero': agg(0, 0, at(6, 14, 12, 30)),
        },
      );
      expect(ids(nowAgoMix(input)), ['h13', 'h12', 'h11']);
    });

    test('capped at 30, most recent first', () {
      final tracks = [for (var i = 0; i < 35; i++) track('t$i')];
      final listens = {
        for (var i = 0; i < 35; i++) 't$i': agg(1, 10, daysAgo(i + 1)),
      };
      final mix = nowAgoMix(make(tracks: tracks, listens: listens));
      expect(mix, hasLength(30));
      expect(ids(mix).first, 't0');
      expect(ids(mix).last, 't29');
    });
  });

  group('lostMemories', () {
    test('favourite or 3+ plays, silent strictly over 180d, oldest first', () {
      final input = make(
        tracks: [
          track('favOld'),
          track('favOlder'),
          track('tripleOld'),
          track('triple180'),
          track('favRecent'),
          track('doubleOld'),
          track('favNever'),
        ],
        favs: {'favOld', 'favOlder', 'favRecent', 'favNever'},
        listens: {
          'favOld': agg(1, 10, daysAgo(200)),
          'favOlder': agg(2, 10, daysAgo(300)),
          'tripleOld': agg(3, 10, daysAgo(181)),
          'triple180': agg(3, 10, daysAgo(180)), // boundary: not >180d
          'favRecent': agg(5, 10, daysAgo(10)),
          'doubleOld': agg(2, 10, daysAgo(200)), // not fav, <3 plays
          // favNever has no aggregate: never played, excluded.
        },
      );
      expect(ids(lostMemories(input)), ['favOlder', 'favOld', 'tripleOld']);
    });
  });

  group('underrated', () {
    test('2..5 plays and (favourite or >=120s/play), seconds desc', () {
      final input = make(
        tracks: [
          track('deep240'),
          track('favShallow'),
          track('deep480'),
          track('almost'),
          track('tooMany'),
          track('tooFew'),
        ],
        favs: {'favShallow', 'tooMany', 'tooFew'},
        listens: {
          'deep240': agg(2, 240, daysAgo(1)), // avg exactly 120s ✓
          'favShallow': agg(5, 100, daysAgo(1)), // favourite, avg 20s ✓
          'deep480': agg(4, 480, daysAgo(1)), // avg 120s ✓
          'almost': agg(3, 359, daysAgo(1)), // avg <120s, not fav ✗
          'tooMany': agg(6, 7200, daysAgo(1)), // >5 plays ✗
          'tooFew': agg(1, 300, daysAgo(1)), // <2 plays ✗
        },
      );
      expect(ids(underrated(input)), ['deep480', 'deep240', 'favShallow']);
    });
  });

  group('hourCompanions', () {
    test('peak hour is count-weighted; exact peak hour only', () {
      final input = make(
        tracks: [
          track('p1'),
          track('p2'),
          track('p3'),
          track('q1'),
          track('q2'),
        ],
        listens: {
          'p1': agg(5, 10, at(6, 14, 9, 10)),
          'p2': agg(3, 10, at(6, 13, 9, 50)),
          'p3': agg(1, 10, at(6, 14, 9, 0)),
          'q1': agg(4, 10, at(6, 14, 18, 0)),
          'q2': agg(4, 10, at(6, 12, 18, 30)),
        },
      );
      // Hour 9 weighs 5+3+1=9, hour 18 weighs 4+4=8.
      expect(peakListenHour(input), 9);
      // Count desc.
      expect(ids(hourCompanions(input)), ['p1', 'p2', 'p3']);
    });

    test('peak ties resolve to the smallest hour', () {
      final input = make(
        tracks: [track('early'), track('late')],
        listens: {
          'early': agg(2, 10, at(6, 14, 8, 0)),
          'late': agg(2, 10, at(6, 14, 20, 0)),
        },
      );
      expect(peakListenHour(input), 8);
      expect(ids(hourCompanions(input)), ['early']);
    });

    test('no listens means no peak and no companions', () {
      final input = make(tracks: [track('a')]);
      expect(peakListenHour(input), isNull);
      expect(hourCompanions(input), isEmpty);
    });
  });

  group('rediscover', () {
    test('silent strictly over 90d with 2+ plays, count desc', () {
      final input = make(
        tracks: [
          track('r1'),
          track('r2'),
          track('r3'),
          track('r90'),
          track('rOnce'),
          track('rRecent'),
        ],
        listens: {
          'r1': agg(10, 1000, daysAgo(91)),
          'r2': agg(10, 2000, daysAgo(200)), // count tie: seconds first
          'r3': agg(2, 10, daysAgo(91)),
          'r90': agg(2, 10, daysAgo(90)), // boundary: not >90d
          'rOnce': agg(1, 10, daysAgo(200)), // <2 plays
          'rRecent': agg(7, 10, daysAgo(10)),
        },
      );
      expect(ids(rediscover(input)), ['r2', 'r1', 'r3']);
    });
  });

  group('buildHomeMixes', () {
    HomeMixInput combined() => make(
      tracks: [
        track('n1'),
        track('n2'),
        track('n3'),
        track('l1'),
        track('l2'),
        track('u1'),
      ],
      favs: {'l1', 'l2', 'u1'},
      listens: {
        // Three recent tracks at the current hour (12): nowAgo and the
        // peak-hour companions (peak weight 3 at hour 12).
        'n1': agg(1, 10, at(6, 14, 12, 10)),
        'n2': agg(1, 10, at(6, 13, 12, 20)),
        'n3': agg(1, 10, at(6, 12, 12, 30)),
        // Only two lost memories: below the 3-track floor, omitted.
        // (+7h/+9h moves their hour-of-day off the 12:00 peak/now window:
        // exact-day subtraction would otherwise preserve 12:30.)
        'l1': agg(1, 10, daysAgo(200) + 7 * 3600000),
        'l2': agg(1, 10, daysAgo(210) + 9 * 3600000),
        // Only one underrated candidate (favourite, 2 plays): omitted.
        'u1': agg(2, 10, at(6, 14, 15, 0)),
      },
    );

    test('stable ids/kinds in order, mixes under 3 tracks omitted', () {
      final mixes = buildHomeMixes(combined());
      expect(
        [for (final m in mixes) m.id],
        [homeMixNowAgoId, homeMixHourCompanionsId],
      );
      expect([for (final m in mixes) m.kind], ['nowAgo', 'hourCompanions']);
      expect(mixes.every((m) => m.tracks.length >= homeMixMinTracks), isTrue);
      expect(ids(mixes.first.tracks), ['n1', 'n2', 'n3']);
    });

    test('empty input yields no mixes and empty generators', () {
      final input = make();
      expect(buildHomeMixes(input), isEmpty);
      expect(nowAgoMix(input), isEmpty);
      expect(lostMemories(input), isEmpty);
      expect(underrated(input), isEmpty);
      expect(hourCompanions(input), isEmpty);
      expect(rediscover(input), isEmpty);
    });

    test('deterministic: same input twice gives equal mixes', () {
      final input = combined();
      String shape(List<HomeMix> mixes) => [
        for (final m in mixes) '${m.id}/${m.kind}:${ids(m.tracks).join(',')}',
      ].join(';');
      expect(shape(buildHomeMixes(input)), shape(buildHomeMixes(input)));
      expect(ids(hourCompanions(input)), ids(hourCompanions(input)));
    });

    test('no duplicate ids within a mix even with duplicate input tracks', () {
      final a = track('a');
      final b = track('b');
      final input = make(
        tracks: [a, a, b, b, a],
        listens: {
          'a': agg(1, 10, at(6, 14, 12, 10)),
          'b': agg(1, 10, at(6, 14, 12, 20)),
        },
      );
      final mix = nowAgoMix(input);
      expect(ids(mix), ['b', 'a']);
      expect(ids(mix).toSet(), hasLength(ids(mix).length));
    });
  });
}
