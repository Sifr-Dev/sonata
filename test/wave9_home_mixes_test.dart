// Wave 9 (Home mixes): pure-Dart generator tests for
// lib/domain/home_mixes.dart. Fixed `nowMs` fixtures only — all instants
// are built with DateTime.utc so the UTC-hour rules are deterministic in
// any host timezone. Strict-boundary cases sit exactly on the threshold
// (silent exactly 180d/90d, average exactly 120s/play, hour distance
// exactly 2) and must be excluded/included per the documented rules.

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/db/repositories.dart' show ListenAgg;
import 'package:sonata/domain/home_mixes.dart';
import 'package:sonata/domain/track.dart';

const int _dayMs = 86400000;

/// 2026-06-15 12:30 UTC (hour 12) — the default "now" for most fixtures.
final int _now = DateTime.utc(2026, 6, 15, 12, 30).millisecondsSinceEpoch;

/// Epoch ms for [hour]:15 UTC, [days] before 2026-06-15.
int _daysAgoAtHour(int days, int hour) => DateTime.utc(
  2026,
  6,
  15,
  hour,
  15,
).subtract(Duration(days: days)).millisecondsSinceEpoch;

Track _t(String id, {String? title}) =>
    Track(id: id, title: title ?? id.toUpperCase(), artist: 'Artist');

ListenAgg _agg(
  String id, {
  required int count,
  int seconds = 0,
  required int lastMs,
}) => ListenAgg(
  trackId: id,
  count: count,
  seconds: seconds,
  lastMs: lastMs,
  firstMs: lastMs,
);

HomeMixInput _input({
  required List<Track> tracks,
  required Map<String, ListenAgg> listens,
  Set<String> favouriteIds = const {},
  int? nowMs,
}) => HomeMixInput(
  tracks: tracks,
  listens: listens,
  favouriteIds: favouriteIds,
  nowMs: nowMs ?? _now,
);

HomeMix? _mixOf(List<HomeMix> mixes, String kind) {
  for (final mix in mixes) {
    if (mix.kind == kind) return mix;
  }
  return null;
}

List<String> _ids(HomeMix? mix) =>
    mix == null ? const [] : [for (final t in mix.tracks) t.id];

void main() {
  group('stable order and combined dataset', () {
    test('all five kinds, in order, with per-mix ordering', () {
      // now-ago group (count 1, hours 11/12/13 one day ago).
      final n1 = _t('n1');
      final n2 = _t('n2');
      final n3 = _t('n3');
      // lost-memories group (count 3, silent >180d, hour 3).
      final l190 = _t('l190');
      final l210 = _t('l210');
      final l230 = _t('l230');
      // underrated group (hour 18, yesterday).
      final uHigh = _t('uHigh');
      final uMid = _t('uMid');
      final uFav = _t('uFav');
      // rediscover-only group (silent 100d, hour 21).
      final rLowSec = _t('rLowSec');
      final rHighCount = _t('rHighCount');
      final rMidSec = _t('rMidSec');
      // hour-companions group (count 10 each, hour 8 — bucket 30 wins).
      final h1 = _t('h1');
      final h2 = _t('h2');
      final h3 = _t('h3');

      final tracks = [
        h1, l210, uMid, n2, rMidSec, //
        n1, h3, l190, uFav, rLowSec, //
        uHigh, l230, n3, h2, rHighCount,
      ];
      final listens = <String, ListenAgg>{
        n1.id: _agg('n1', count: 1, lastMs: _daysAgoAtHour(1, 11)),
        n2.id: _agg('n2', count: 1, lastMs: _daysAgoAtHour(1, 12)),
        n3.id: _agg('n3', count: 1, lastMs: _daysAgoAtHour(1, 13)),
        l190.id: _agg('l190', count: 3, lastMs: _daysAgoAtHour(190, 3)),
        l210.id: _agg('l210', count: 3, lastMs: _daysAgoAtHour(210, 3)),
        l230.id: _agg('l230', count: 3, lastMs: _daysAgoAtHour(230, 3)),
        uHigh.id: _agg(
          'uHigh',
          count: 3,
          seconds: 360,
          lastMs: _daysAgoAtHour(1, 18),
        ),
        uMid.id: _agg(
          'uMid',
          count: 2,
          seconds: 240,
          lastMs: _daysAgoAtHour(1, 18),
        ),
        uFav.id: _agg(
          'uFav',
          count: 5,
          seconds: 100,
          lastMs: _daysAgoAtHour(1, 18),
        ),
        rLowSec.id: _agg(
          'rLowSec',
          count: 2,
          seconds: 200,
          lastMs: _daysAgoAtHour(100, 21),
        ),
        rHighCount.id: _agg(
          'rHighCount',
          count: 4,
          seconds: 10,
          lastMs: _daysAgoAtHour(100, 21),
        ),
        rMidSec.id: _agg(
          'rMidSec',
          count: 2,
          seconds: 100,
          lastMs: _daysAgoAtHour(100, 21),
        ),
        h1.id: _agg('h1', count: 10, lastMs: _daysAgoAtHour(3, 8)),
        h2.id: _agg('h2', count: 10, lastMs: _daysAgoAtHour(2, 8)),
        h3.id: _agg('h3', count: 10, lastMs: _daysAgoAtHour(1, 8)),
      };

      final mixes = buildHomeMixes(
        _input(tracks: tracks, listens: listens, favouriteIds: {'uFav'}),
      );

      expect(mixes.map((m) => m.kind), kHomeMixKindOrder);
      expect(mixes.map((m) => m.id), kHomeMixKindOrder);
      // lastMs desc.
      expect(_ids(_mixOf(mixes, kHomeMixNowAgo)), ['n3', 'n2', 'n1']);
      // lastMs asc (oldest first).
      expect(_ids(_mixOf(mixes, kHomeMixLostMemories)), [
        'l230',
        'l210',
        'l190',
      ]);
      // seconds desc.
      expect(_ids(_mixOf(mixes, kHomeMixUnderrated)), [
        'uHigh',
        'uMid',
        'uFav',
      ]);
      // count tie (10) → lastMs desc.
      expect(_ids(_mixOf(mixes, kHomeMixHourCompanions)), ['h3', 'h2', 'h1']);
      // count desc, then seconds desc, then title: the lost-memories
      // tracks (count 3, silent >90d, seconds 0) also rediscover.
      expect(_ids(_mixOf(mixes, kHomeMixRediscover)), [
        'rHighCount',
        'l190',
        'l210',
        'l230',
        'rLowSec',
        'rMidSec',
      ]);
    });
  });

  group('now-ago', () {
    test('midnight wrap: hours 23/0/1 qualify at 00:xx, 22/2 do not', () {
      final midnight = DateTime.utc(2026, 6, 15, 0, 30).millisecondsSinceEpoch;
      final b = _t('b'); // hour 0, newest
      final a = _t('a'); // hour 23, previous day
      final c = _t('c'); // hour 1, previous day
      final d22 = _t('d22'); // hour 22 — circular distance 2
      final e2 = _t('e2'); // hour 2 — circular distance 2
      final zero = _t('zero'); // hour 0 but count 0

      final mixes = buildHomeMixes(
        _input(
          tracks: [e2, c, zero, a, d22, b],
          listens: {
            'b': _agg('b', count: 1, lastMs: _at(2026, 6, 15, 0, 15)),
            'a': _agg('a', count: 1, lastMs: _at(2026, 6, 14, 23, 15)),
            'c': _agg('c', count: 1, lastMs: _at(2026, 6, 14, 1, 15)),
            'd22': _agg('d22', count: 1, lastMs: _at(2026, 6, 14, 22, 15)),
            'e2': _agg('e2', count: 1, lastMs: _at(2026, 6, 14, 2, 15)),
            'zero': _agg('zero', count: 0, lastMs: _at(2026, 6, 15, 0, 15)),
          },
          nowMs: midnight,
        ),
      );

      expect(_ids(_mixOf(mixes, kHomeMixNowAgo)), ['b', 'a', 'c']);
    });
  });

  group('lost-memories', () {
    test('strict >180d; favourite or count>=3; lastMs asc', () {
      final exactly180 = _now - 180 * _dayMs;
      final tracks = [
        _t('exact'),
        _t('plus'),
        _t('d181'),
        _t('d365'),
        _t('quiet1'),
        _t('quiet2'),
        _t('recentFav'),
      ];
      final listens = <String, ListenAgg>{
        // Exactly 180d silent: excluded despite favourite + count 5.
        'exact': _agg('exact', count: 5, lastMs: exactly180),
        // 180d + 1ms silent, count 3: included.
        'plus': _agg('plus', count: 3, lastMs: exactly180 - 1),
        // 181d, count 1 but favourite: included.
        'd181': _agg('d181', count: 1, lastMs: _now - 181 * _dayMs),
        // 365d, count 3: included.
        'd365': _agg('d365', count: 3, lastMs: _now - 365 * _dayMs),
        // >180d but count 1 and not favourite: excluded.
        'quiet1': _agg('quiet1', count: 1, lastMs: _now - 200 * _dayMs),
        // >180d but count 2 and not favourite: excluded.
        'quiet2': _agg('quiet2', count: 2, lastMs: _now - 200 * _dayMs),
        // Favourite with count 10 but only 1d silent: excluded.
        'recentFav': _agg('recentFav', count: 10, lastMs: _now - 1 * _dayMs),
      };

      final mixes = buildHomeMixes(
        _input(
          tracks: tracks,
          listens: listens,
          favouriteIds: {'exact', 'd181', 'recentFav'},
        ),
      );

      // Oldest first.
      expect(_ids(_mixOf(mixes, kHomeMixLostMemories)), [
        'd365',
        'd181',
        'plus',
      ]);
    });
  });

  group('underrated', () {
    test('plays 2..5 and (favourite or avg>=120s int compare)', () {
      final last = _daysAgoAtHour(1, 10);
      final tracks = [
        _t('a2exact'),
        _t('b5fav'),
        _t('c3exact'),
        _t('d1fav'),
        _t('e6fav'),
        _t('f239'),
        _t('g479'),
      ];
      final listens = <String, ListenAgg>{
        // count 2, 240s = exactly 120/play: included.
        'a2exact': _agg('a2exact', count: 2, seconds: 240, lastMs: last),
        // count 5, low average but favourite: included.
        'b5fav': _agg('b5fav', count: 5, seconds: 100, lastMs: last),
        // count 3, 360s = exactly 120/play: included.
        'c3exact': _agg('c3exact', count: 3, seconds: 360, lastMs: last),
        // count 1: below range even as favourite with huge seconds.
        'd1fav': _agg('d1fav', count: 1, seconds: 1000, lastMs: last),
        // count 6: above range even as favourite.
        'e6fav': _agg('e6fav', count: 6, seconds: 10000, lastMs: last),
        // 239 < 120*2: excluded.
        'f239': _agg('f239', count: 2, seconds: 239, lastMs: last),
        // 479 < 120*4: excluded.
        'g479': _agg('g479', count: 4, seconds: 479, lastMs: last),
      };

      final mixes = buildHomeMixes(
        _input(
          tracks: tracks,
          listens: listens,
          favouriteIds: {'b5fav', 'd1fav', 'e6fav'},
        ),
      );

      // seconds desc: 360, 240, 100.
      expect(_ids(_mixOf(mixes, kHomeMixUnderrated)), [
        'c3exact',
        'a2exact',
        'b5fav',
      ]);
    });
  });

  group('hour-companions', () {
    test('peak hour is count-weighted, members sorted count/lastMs desc', () {
      final ha = _t('ha');
      final hb = _t('hb');
      final hc = _t('hc');
      final x1 = _t('x1');
      final x2 = _t('x2');
      final x3 = _t('x3');

      final mixes = buildHomeMixes(
        _input(
          tracks: [x1, hc, x2, ha, x3, hb],
          listens: {
            // Hour 8 bucket: 10 + 5 + 5 = 20 (peak).
            'ha': _agg('ha', count: 10, lastMs: _daysAgoAtHour(3, 8)),
            'hb': _agg('hb', count: 5, lastMs: _daysAgoAtHour(1, 8)),
            'hc': _agg('hc', count: 5, lastMs: _daysAgoAtHour(2, 8)),
            // Hour 9 bucket: 4 + 4 + 4 = 12 (more tracks, loses weighted).
            'x1': _agg('x1', count: 4, lastMs: _daysAgoAtHour(1, 9)),
            'x2': _agg('x2', count: 4, lastMs: _daysAgoAtHour(1, 9)),
            'x3': _agg('x3', count: 4, lastMs: _daysAgoAtHour(1, 9)),
          },
        ),
      );

      expect(_ids(_mixOf(mixes, kHomeMixHourCompanions)), ['ha', 'hb', 'hc']);
    });

    test('peak-hour tie goes to the smallest hour', () {
      final s1 = _t('s1');
      final s2 = _t('s2');
      final s3 = _t('s3');
      final t1 = _t('t1');
      final t2 = _t('t2');

      final mixes = buildHomeMixes(
        _input(
          tracks: [t1, s2, t2, s1, s3],
          listens: {
            // Hour 5 bucket: 2 + 2 + 2 = 6.
            's1': _agg('s1', count: 2, lastMs: _daysAgoAtHour(3, 5)),
            's2': _agg('s2', count: 2, lastMs: _daysAgoAtHour(2, 5)),
            's3': _agg('s3', count: 2, lastMs: _daysAgoAtHour(1, 5)),
            // Hour 14 bucket: 3 + 3 = 6 — tied, loses to smaller hour 5.
            't1': _agg('t1', count: 3, lastMs: _daysAgoAtHour(1, 14)),
            't2': _agg('t2', count: 3, lastMs: _daysAgoAtHour(2, 14)),
          },
        ),
      );

      // Only exact peak-hour (5) tracks; count tie → lastMs desc.
      expect(_ids(_mixOf(mixes, kHomeMixHourCompanions)), ['s3', 's2', 's1']);
    });

    test('only candidate (collection) tracks vote for the peak hour', () {
      final p1 = _t('p1');
      final p2 = _t('p2');
      final p3 = _t('p3');

      final mixes = buildHomeMixes(
        _input(
          tracks: [p1, p2, p3],
          listens: {
            'p1': _agg('p1', count: 2, lastMs: _daysAgoAtHour(3, 8)),
            'p2': _agg('p2', count: 2, lastMs: _daysAgoAtHour(2, 8)),
            'p3': _agg('p3', count: 2, lastMs: _daysAgoAtHour(1, 8)),
            // No Track rows for these: they must not sway the peak to
            // hour 9 (bucket would be 200 if they voted).
            'phantom1': _agg(
              'phantom1',
              count: 100,
              lastMs: _daysAgoAtHour(1, 9),
            ),
            'phantom2': _agg(
              'phantom2',
              count: 100,
              lastMs: _daysAgoAtHour(1, 9),
            ),
          },
        ),
      );

      expect(_ids(_mixOf(mixes, kHomeMixHourCompanions)), ['p3', 'p2', 'p1']);
    });
  });

  group('rediscover', () {
    test('strict >90d and count>=2; count desc then seconds desc', () {
      final tracks = [
        _t('a'),
        _t('b'),
        _t('c'),
        _t('g'),
        _t('exact90'),
        _t('one'),
        _t('recent'),
      ];
      final listens = <String, ListenAgg>{
        'a': _agg('a', count: 6, seconds: 500, lastMs: _now - 91 * _dayMs),
        'b': _agg('b', count: 6, seconds: 900, lastMs: _now - 100 * _dayMs),
        'c': _agg('c', count: 2, seconds: 10000, lastMs: _now - 91 * _dayMs),
        // 90d + 1ms silent, count 2: included, after c on seconds.
        'g': _agg('g', count: 2, seconds: 0, lastMs: _now - 90 * _dayMs - 1),
        // Exactly 90d silent: excluded despite count 10.
        'exact90': _agg(
          'exact90',
          count: 10,
          seconds: 9999,
          lastMs: _now - 90 * _dayMs,
        ),
        // Silent 200d but count 1: excluded.
        'one': _agg(
          'one',
          count: 1,
          seconds: 9999,
          lastMs: _now - 200 * _dayMs,
        ),
        // Count 3 but only 89d silent: excluded.
        'recent': _agg(
          'recent',
          count: 3,
          seconds: 9999,
          lastMs: _now - 89 * _dayMs,
        ),
      };

      final mixes = buildHomeMixes(_input(tracks: tracks, listens: listens));

      expect(_ids(_mixOf(mixes, kHomeMixRediscover)), ['b', 'a', 'c', 'g']);
    });
  });

  group('shared rules', () {
    test('mixes with fewer than 3 tracks are omitted', () {
      final tracks = [_t('only1'), _t('only2')];
      final mixes = buildHomeMixes(
        _input(
          tracks: tracks,
          listens: {
            'only1': _agg('only1', count: 1, lastMs: _daysAgoAtHour(1, 12)),
            'only2': _agg('only2', count: 1, lastMs: _daysAgoAtHour(1, 12)),
          },
        ),
      );
      // now-ago would hold 2 (and hour-companions 2): both omitted.
      expect(mixes, isEmpty);
      expect(
        buildHomeMixes(_input(tracks: const [], listens: const {})),
        isEmpty,
      );
    });

    test('duplicate track ids are de-duplicated within a mix', () {
      final x = _t('x');
      final y = _t('y');
      final z = _t('z');
      final mixes = buildHomeMixes(
        _input(
          tracks: [x, x, y, z],
          listens: {
            'x': _agg('x', count: 1, lastMs: _daysAgoAtHour(1, 12)),
            'y': _agg('y', count: 1, lastMs: _daysAgoAtHour(2, 12)),
            'z': _agg('z', count: 1, lastMs: _daysAgoAtHour(3, 12)),
          },
        ),
      );

      final nowAgo = _mixOf(mixes, kHomeMixNowAgo);
      expect(_ids(nowAgo), ['x', 'y', 'z']);
      expect(nowAgo!.tracks.length, 3);
    });

    test('mixes are capped at 30 tracks', () {
      final tracks = <Track>[];
      final listens = <String, ListenAgg>{};
      for (var i = 0; i < 35; i++) {
        final id = 't${i.toString().padLeft(2, '0')}';
        tracks.add(_t(id));
        // All within hour 12 at _now (12:30 minus i minutes); lastMs
        // desc therefore runs t00 (newest) .. t34 (oldest).
        listens[id] = _agg(id, count: 1, lastMs: _now - i * 60000);
      }

      final mixes = buildHomeMixes(_input(tracks: tracks, listens: listens));
      final nowAgo = _mixOf(mixes, kHomeMixNowAgo);

      expect(nowAgo, isNotNull);
      expect(nowAgo!.tracks.length, 30);
      expect(nowAgo.tracks.first.id, 't00');
      expect(nowAgo.tracks.last.id, 't29');
    });

    test('deterministic: title then id tie-breaks, input order-free', () {
      final last = _daysAgoAtHour(1, 10);
      final z = _t('z', title: 'Alpha');
      final y = _t('y', title: 'Beta');
      final x = _t('x', title: 'Beta');
      final listens = <String, ListenAgg>{
        'z': _agg('z', count: 3, seconds: 360, lastMs: last),
        'y': _agg('y', count: 3, seconds: 360, lastMs: last),
        'x': _agg('x', count: 3, seconds: 360, lastMs: last),
      };

      final forward = buildHomeMixes(
        _input(tracks: [z, y, x], listens: listens),
      );
      final reversed = buildHomeMixes(
        _input(
          tracks: [x, y, z],
          listens: {'x': listens['x']!, 'y': listens['y']!, 'z': listens['z']!},
        ),
      );

      // Seconds tie → title asc (Alpha first) → id asc (x before y).
      expect(_ids(_mixOf(forward, kHomeMixUnderrated)), ['z', 'x', 'y']);
      // Whole-output equality across input orderings (flattened to
      // strings: record equality would compare the id lists by identity).
      List<String> flatten(List<HomeMix> mixes) => [
        for (final m in mixes) '${m.kind}:${_ids(m).join(',')}',
      ];
      expect(flatten(reversed), flatten(forward));
    });
  });
}

/// Epoch ms for a UTC date/time (test-local shorthand).
int _at(int year, int month, int day, int hour, int minute) =>
    DateTime.utc(year, month, day, hour, minute).millisecondsSinceEpoch;
