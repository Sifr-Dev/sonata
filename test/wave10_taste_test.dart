// Wave 10 (on-device taste learner v1): pure-Dart tests for
// lib/domain/taste.dart. Fixed `nowMs` fixtures only, mirroring
// test/wave9_home_mixes_test.dart. The documented v1 rules under test:
// log1p(count) * recencyDecay(half-life 90d) * favouriteBoost(1.5) /
// skipDamp, normalised to a per-map maximum of 1.0; shelf requires
// score >= 0.05 plus taste evidence (genre/artist affinity or played
// before); unplayed share capped at 40% of the actual shelf when
// noveltyAppetite < 0.5.

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/db/repositories.dart' show ListenAgg;
import 'package:sonata/domain/taste.dart';
import 'package:sonata/domain/track.dart';

const int _dayMs = 86400000;

/// 2026-06-15 12:00 UTC — the fixed "now" for every fixture.
final int _now = DateTime.utc(2026, 6, 15, 12).millisecondsSinceEpoch;

Track _t(
  String id, {
  String? title,
  String artist = 'Artist',
  String genre = '',
  int bpm = 0,
}) => Track(
  id: id,
  title: title ?? id.toUpperCase(),
  artist: artist,
  genre: genre,
  bpm: bpm,
);

ListenAgg _agg(String id, {required int count, int? lastMs}) => ListenAgg(
  trackId: id,
  count: count,
  seconds: 0,
  lastMs: lastMs ?? _now,
  firstMs: lastMs ?? _now,
);

TasteInput _input({
  required List<Track> tracks,
  required Map<String, ListenAgg> listens,
  Set<String> favouriteIds = const {},
  Map<String, int> skips = const {},
}) => TasteInput(
  tracks: tracks,
  listens: listens,
  favouriteIds: favouriteIds,
  nowMs: _now,
  skips: skips,
);

List<String> _ids(List<Track> tracks) => [for (final t in tracks) t.id];

void main() {
  group('buildTasteProfile', () {
    test('favourite boost x1.5, normalised to a maximum of 1.0', () {
      final profile = buildTasteProfile(
        _input(
          tracks: [
            _t('fav', artist: 'FavArtist', genre: 'favgenre', bpm: 100),
            _t('plain', artist: 'PlainArtist', genre: 'plain', bpm: 200),
          ],
          listens: {
            'fav': _agg('fav', count: 4),
            'plain': _agg('plain', count: 4),
          },
          favouriteIds: {'fav'},
        ),
      );

      // Same plays/recency: favourite raw is 1.5x, so plain = 1/1.5.
      expect(profile.genreWeights['favgenre'], closeTo(1.0, 1e-9));
      expect(profile.genreWeights['plain'], closeTo(2 / 3, 1e-9));
      expect(profile.artistWeights['FavArtist'], closeTo(1.0, 1e-9));
      expect(profile.artistWeights['PlainArtist'], closeTo(2 / 3, 1e-9));
      expect(profile.genreWeights.values.every((w) => w <= 1.0), isTrue);
      expect(profile.playsTotal, 8);
      expect(profile.favourites, 1);
      // Play-weighted mean over bpm>0 tracks: (100*4 + 200*4) / 8.
      expect(profile.avgBpm, closeTo(150, 1e-9));
      // No singleton plays.
      expect(profile.noveltyAppetite, 0);
    });

    test('recency decay halves every 90 days', () {
      final profile = buildTasteProfile(
        _input(
          tracks: [
            _t('recent', artist: 'RecentArtist', genre: 'recent'),
            _t('half', artist: 'HalfArtist', genre: 'half'),
            _t('quarter', artist: 'QuarterArtist', genre: 'quarter'),
          ],
          listens: {
            'recent': _agg('recent', count: 2),
            'half': _agg('half', count: 2, lastMs: _now - 90 * _dayMs),
            'quarter': _agg('quarter', count: 2, lastMs: _now - 180 * _dayMs),
          },
        ),
      );

      expect(profile.genreWeights['recent'], closeTo(1.0, 1e-9));
      expect(profile.genreWeights['half'], closeTo(0.5, 1e-9));
      expect(profile.genreWeights['quarter'], closeTo(0.25, 1e-9));
      // Ordering is strictly recent > 90d > 180d at equal counts.
      expect(
        profile.genreWeights['recent']!,
        greaterThan(profile.genreWeights['half']!),
      );
      expect(
        profile.genreWeights['half']!,
        greaterThan(profile.genreWeights['quarter']!),
      );
    });

    test('avgBpm, noveltyAppetite, playsTotal and favourites counting', () {
      final profile = buildTasteProfile(
        _input(
          tracks: [
            _t('a', artist: 'AA', genre: 'ga', bpm: 100),
            _t('b', artist: 'AB', genre: 'gb', bpm: 200),
            _t('c', artist: 'AC', genre: 'gc'), // bpm unknown
            _t('d', artist: 'AD', genre: 'gd', bpm: 120), // never played
          ],
          listens: {
            'a': _agg('a', count: 1),
            'b': _agg('b', count: 1),
            'c': _agg('c', count: 3),
            // Phantom: not in the collection, must be ignored.
            'phantom': _agg('phantom', count: 100),
          },
          // 'd' is favourited but unplayed: not counted as a played
          // favourite and contributes no affinity.
          favouriteIds: {'a', 'd'},
        ),
      );

      expect(profile.playsTotal, 5);
      expect(profile.favourites, 1);
      // Only a (100 x1) and b (200 x1) have bpm.
      expect(profile.avgBpm, closeTo(150, 1e-9));
      // Singleton plays: a + b = 2 of 5 plays.
      expect(profile.noveltyAppetite, closeTo(0.4, 1e-9));
      expect(profile.genreWeights.containsKey('gd'), isFalse);
    });

    test('empty input yields an empty profile', () {
      final profile = buildTasteProfile(
        _input(
          tracks: [_t('a', genre: 'rock')],
          listens: const {},
        ),
      );
      expect(profile.isEmpty, isTrue);
      expect(profile.playsTotal, 0);
      expect(profile.favourites, 0);
      expect(profile.avgBpm, 0);
      expect(profile.noveltyAppetite, 0);
      expect(profile.genreWeights, isEmpty);
      expect(profile.artistWeights, isEmpty);
    });

    test('unknown genre/artist are skipped, never bucketed under ""', () {
      final profile = buildTasteProfile(
        _input(
          tracks: [_t('a')], // genre '' and artist '' below
          listens: {'a': _agg('a', count: 3)},
        ),
      );
      // _t defaults artist to 'Artist'; rebuild with an empty artist.
      final bare = buildTasteProfile(
        _input(
          tracks: [Track(id: 'a', title: 'A')],
          listens: {'a': _agg('a', count: 3)},
        ),
      );
      expect(profile.playsTotal, 3);
      expect(bare.playsTotal, 3);
      expect(bare.genreWeights, isEmpty);
      expect(bare.artistWeights, isEmpty);
      expect(bare.genreWeights.containsKey(''), isFalse);
    });

    test('duplicate ids count once; genre casing merges', () {
      final duo = _t('g1', artist: 'Same', genre: 'Rock');
      final profile = buildTasteProfile(
        _input(
          tracks: [
            duo,
            duo,
            _t('g2', artist: 'Same', genre: 'rock'),
          ],
          listens: {'g1': _agg('g1', count: 2), 'g2': _agg('g2', count: 2)},
        ),
      );
      // The duplicated g1 row must not double-count its plays.
      expect(profile.playsTotal, 4);
      // 'Rock'/'rock' merge into one (first-seen casing) entry.
      expect(profile.genreWeights.length, 1);
      expect(profile.genreWeights['Rock'], closeTo(1.0, 1e-9));
    });

    test('recorded skips damp affinity (future conductor signal)', () {
      final profile = buildTasteProfile(
        _input(
          tracks: [
            _t('clean', artist: 'CleanArtist', genre: 'clean'),
            _t('skippy', artist: 'SkipArtist', genre: 'skippy'),
          ],
          listens: {
            'clean': _agg('clean', count: 5),
            'skippy': _agg('skippy', count: 5),
          },
          skips: {'skippy': 3},
        ),
      );
      expect(profile.genreWeights['clean'], closeTo(1.0, 1e-9));
      // Damped by 1 + log1p(3) ≈ 2.386.
      expect(profile.genreWeights['skippy'], lessThan(0.5));
      expect(profile.genreWeights['skippy'], greaterThan(0.3));
    });
  });

  group('scoreTrackForTaste', () {
    TasteProfile profile({
      Map<String, double> genres = const {},
      Map<String, double> artists = const {},
      double avgBpm = 0,
      double novelty = 0,
    }) => TasteProfile(
      genreWeights: genres,
      artistWeights: artists,
      avgBpm: avgBpm,
      playsTotal: 100,
      noveltyAppetite: novelty,
    );

    test('components combine with weights; top-2 reasons by contribution', () {
      final p = profile(
        genres: {'rock': 1.0},
        artists: {'a': 0.8},
        avgBpm: 120,
        novelty: 0.6,
      );
      final track = _t('t', artist: 'A', genre: 'rock', bpm: 120);
      final listens = {'t': _agg('t', count: 9)};
      final detailed = scoreTrackForTasteDetailed(track, p, listens);

      expect(detailed.components[TasteReason.genreAffinity], 1.0);
      // Artist lookup is case-insensitive ('A' vs key 'a').
      expect(detailed.components[TasteReason.artistAffinity], 0.8);
      expect(detailed.components[TasteReason.tempoMatch], 1.0);
      // log1p(9) / (1 + log1p(9)) ≈ 0.697.
      expect(detailed.components[TasteReason.familiar], closeTo(0.697, 0.01));
      // Played 9 times: no novelty bonus.
      expect(detailed.components[TasteReason.novel], 0);
      expect(
        detailed.contributions[TasteReason.artistAffinity],
        closeTo(0.2, 1e-9),
      );
      // 0.30 + 0.20 + 0.15 + 0.20*0.697 ≈ 0.789.
      expect(detailed.score, closeTo(0.789, 0.01));
      expect(detailed.score, inInclusiveRange(0.0, 1.0));

      final result = scoreTrackForTaste(track, p, listens);
      expect(result.score, detailed.score);
      expect(result.reasons, ['genreAffinity', 'artistAffinity']);
      expect(detailed.reasons, [
        TasteReason.genreAffinity,
        TasteReason.artistAffinity,
      ]);
    });

    test('tempo match folds double time (240bpm ≈ 120bpm average)', () {
      final p = profile(avgBpm: 120);
      final exact = scoreTrackForTaste(_t('e', bpm: 120), p, const {});
      final doubled = scoreTrackForTaste(_t('d', bpm: 240), p, const {});
      final off = scoreTrackForTaste(_t('o', bpm: 180), p, const {});
      final unknown = scoreTrackForTaste(_t('u'), p, const {});

      expect(exact.score, closeTo(0.15, 1e-9));
      expect(doubled.score, closeTo(exact.score, 1e-9));
      expect(exact.reasons, ['tempoMatch']);
      expect(doubled.reasons, ['tempoMatch']);
      // 180 vs 120 folds to 0.75: positive but well below a match.
      expect(off.score, greaterThan(0));
      expect(off.score, lessThan(doubled.score));
      expect(unknown.score, 0);
      expect(unknown.reasons, isEmpty);
    });

    test('novelty and familiarity reasons follow play count', () {
      final p = profile(novelty: 0.9);
      final unplayed = scoreTrackForTaste(_t('u'), p, const {});
      final once = scoreTrackForTaste(_t('o'), p, {'o': _agg('o', count: 1)});
      final often = scoreTrackForTaste(_t('f'), p, {'f': _agg('f', count: 5)});

      // Unplayed: novelty 0.9 * 1.0 * weight 0.10.
      expect(unplayed.score, closeTo(0.09, 1e-9));
      expect(unplayed.reasons, ['novel']);
      // Once: familiar (0.20*0.409) beats novel (0.10*0.45).
      expect(once.reasons, ['familiar', 'novel']);
      // Often: novel bonus is gone, only familiarity remains.
      expect(often.reasons, ['familiar']);
      expect(
        scoreTrackForTasteDetailed(_t('f'), p, {
          'f': _agg('f', count: 5),
        }).components[TasteReason.novel],
        0,
      );
    });

    test('empty profile scores zero with no reasons', () {
      final result = scoreTrackForTaste(
        _t('t', artist: 'A', genre: 'rock', bpm: 120),
        const TasteProfile(),
        const {},
      );
      expect(result.score, 0);
      expect(result.reasons, isEmpty);
    });

    test('reason keys are stable and weights sum to 1.0', () {
      expect(TasteReason.values.map((r) => r.name), [
        'genreAffinity',
        'artistAffinity',
        'tempoMatch',
        'familiar',
        'novel',
      ]);
      expect(
        TasteReason.values.fold<double>(0, (sum, r) => sum + r.weight),
        closeTo(1.0, 1e-9),
      );
      expect(tasteReasonFromKey('novel'), TasteReason.novel);
      expect(tasteReasonFromKey('nope'), isNull);
    });
  });

  group('tasteShelf', () {
    test('empty profile (no listens / phantom only) yields []', () {
      expect(
        tasteShelf(
          _input(
            tracks: [_t('a', genre: 'rock')],
            listens: const {},
          ),
        ),
        isEmpty,
      );
      expect(
        tasteShelf(
          _input(
            tracks: [_t('a', genre: 'rock')],
            listens: {'phantom': _agg('phantom', count: 10)},
          ),
        ),
        isEmpty,
      );
    });

    test(
      'excludes low-score and evidence-free tracks; discovery via genre',
      () {
        final input = _input(
          tracks: [
            _t('p1', title: 'P1', artist: 'PA', genre: 'rock', bpm: 120),
            _t('p2', title: 'P2', artist: 'PB', genre: 'rock', bpm: 120),
            _t('rockU', title: 'RockU', artist: 'New', genre: 'rock', bpm: 120),
            _t('jazzU', title: 'JazzU', artist: 'New2', genre: 'jazz'),
            _t(
              'tempoU',
              title: 'TempoU',
              artist: 'New3',
              genre: 'jazz2',
              bpm: 120,
            ),
          ],
          listens: {'p1': _agg('p1', count: 5), 'p2': _agg('p2', count: 5)},
        );
        final shelf = tasteShelf(input);
        final ids = _ids(shelf);

        // Played tracks rank first; the unplayed same-genre track is
        // discovery and qualifies through genre affinity.
        expect(ids, ['p1', 'p2', 'rockU']);
        // No affinity and never played: zero score.
        expect(ids, isNot(contains('jazzU')));
        // Perfect tempo alone is not taste evidence: excluded despite
        // a 0.15 tempo-only score.
        expect(ids, isNot(contains('tempoU')));
      },
    );

    test('excludes a genre-evidence track scoring below the minimum', () {
      final input = _input(
        tracks: [
          _t('rock1', artist: 'RA', genre: 'rock', bpm: 120),
          _t('rock2', artist: 'RB', genre: 'rock', bpm: 120),
          _t('jazzOld', artist: 'JA', genre: 'jazz'),
          _t('jazzU', artist: 'New', genre: 'jazz'),
        ],
        listens: {
          'rock1': _agg('rock1', count: 100),
          'rock2': _agg('rock2', count: 100),
          'jazzOld': _agg('jazzOld', count: 1, lastMs: _now - 900 * _dayMs),
        },
      );
      final ids = _ids(tasteShelf(input));
      // jazzU has genre evidence, but the jazz weight decayed to
      // ~0.00007, so its score is far below kTasteShelfMinScore.
      expect(ids, isNot(contains('jazzU')));
      expect(ids, containsAll(<String>['rock1', 'rock2']));
    });

    test('caps unplayed share at 40% when noveltyAppetite < 0.5', () {
      final tracks = <Track>[];
      final listens = <String, ListenAgg>{};
      for (var i = 1; i <= 6; i++) {
        tracks.add(
          _t('p$i', title: 'P$i', artist: 'PArtist$i', genre: 'rock', bpm: 120),
        );
        listens['p$i'] = _agg('p$i', count: 5);
      }
      for (var i = 1; i <= 6; i++) {
        tracks.add(
          _t('u$i', title: 'U$i', artist: 'UArtist$i', genre: 'rock', bpm: 120),
        );
      }
      final input = _input(tracks: tracks, listens: listens);
      // All plays are from 5x tracks: noveltyAppetite == 0.
      expect(buildTasteProfile(input).noveltyAppetite, 0);

      final shelf = tasteShelf(input);
      final ids = _ids(shelf);
      final unplayed = ids.where((id) => !listens.containsKey(id)).toList();

      // 6 played (top scores) + first 4 unplayed by title = 10 tracks,
      // exactly 40% unplayed.
      expect(ids.length, 10);
      expect(unplayed, ['u1', 'u2', 'u3', 'u4']);
      expect(unplayed.length / ids.length, lessThanOrEqualTo(0.4));
      expect(ids.sublist(0, 6), ['p1', 'p2', 'p3', 'p4', 'p5', 'p6']);
    });

    test('cap trims to 40% of the actual shelf when played tracks are few', () {
      final input = _input(
        tracks: [
          _t('p1', title: 'P1', artist: 'PA', genre: 'rock', bpm: 120),
          _t('p2', title: 'P2', artist: 'PB', genre: 'rock', bpm: 120),
          _t('u1', title: 'U1', artist: 'UA', genre: 'rock', bpm: 120),
          _t('u2', title: 'U2', artist: 'UB', genre: 'rock', bpm: 120),
          _t('u3', title: 'U3', artist: 'UC', genre: 'rock', bpm: 120),
          _t('u4', title: 'U4', artist: 'UD', genre: 'rock', bpm: 120),
        ],
        listens: {'p1': _agg('p1', count: 5), 'p2': _agg('p2', count: 5)},
      );
      // 2 played + 2 unplayed would be 50% unplayed; the lowest-ranked
      // unplayed track is dropped until the share holds at <= 40%.
      expect(_ids(tasteShelf(input)), ['p1', 'p2', 'u1']);
    });

    test('no unplayed cap when noveltyAppetite >= 0.5', () {
      final tracks = <Track>[
        _t('p1', title: 'P1', artist: 'PA', genre: 'rock', bpm: 120),
        _t('p2', title: 'P2', artist: 'PB', genre: 'rock', bpm: 120),
      ];
      final listens = <String, ListenAgg>{
        // Both played exactly once: noveltyAppetite == 1.0.
        'p1': _agg('p1', count: 1),
        'p2': _agg('p2', count: 1),
      };
      for (var i = 1; i <= 6; i++) {
        tracks.add(
          _t('u$i', title: 'U$i', artist: 'UArtist$i', genre: 'rock', bpm: 120),
        );
      }
      final input = _input(tracks: tracks, listens: listens);
      expect(buildTasteProfile(input).noveltyAppetite, 1.0);

      final ids = _ids(tasteShelf(input));
      // Every qualifying track is kept: 75% unplayed is allowed here.
      expect(ids.length, 8);
      expect(ids, containsAll(<String>['u1', 'u2', 'u3', 'u4', 'u5', 'u6']));
    });

    test('maxTracks caps the shelf', () {
      final tracks = <Track>[
        _t('p1', title: 'P1', artist: 'PA', genre: 'rock', bpm: 120),
        _t('p2', title: 'P2', artist: 'PB', genre: 'rock', bpm: 120),
      ];
      final listens = <String, ListenAgg>{
        'p1': _agg('p1', count: 1),
        'p2': _agg('p2', count: 1),
      };
      for (var i = 1; i <= 6; i++) {
        tracks.add(
          _t('u$i', title: 'U$i', artist: 'UArtist$i', genre: 'rock', bpm: 120),
        );
      }
      final shelf = tasteShelf(
        _input(tracks: tracks, listens: listens),
        maxTracks: 4,
      );
      expect(_ids(shelf), ['p1', 'p2', 'u1', 'u2']);
    });

    test('deterministic: score, then title, then id; input order-free', () {
      final tracks = <Track>[];
      final listens = <String, ListenAgg>{};
      for (var i = 1; i <= 6; i++) {
        tracks.add(
          _t('p$i', title: 'P$i', artist: 'PArtist$i', genre: 'rock', bpm: 120),
        );
        listens['p$i'] = _agg('p$i', count: 5);
      }
      // Identical unplayed scores: title asc decides before id, so
      // Alpha/z precedes Beta/x precedes Beta/y.
      tracks.addAll([
        _t('z', title: 'Alpha', artist: 'NewArtist', genre: 'rock'),
        _t('y', title: 'Beta', artist: 'NewArtist', genre: 'rock'),
        _t('x', title: 'Beta', artist: 'NewArtist', genre: 'rock'),
      ]);

      final forward = tasteShelf(_input(tracks: tracks, listens: listens));
      final reversedTracks = tracks.reversed.toList();
      final reversedListens = <String, ListenAgg>{
        for (final e in listens.entries.toList().reversed) e.key: e.value,
      };
      final reversed = tasteShelf(
        _input(tracks: reversedTracks, listens: reversedListens),
      );

      expect(_ids(reversed), _ids(forward));
      expect(_ids(forward).sublist(6), ['z', 'x', 'y']);
      // Profile equality is also input-order independent.
      expect(
        buildTasteProfile(_input(tracks: reversedTracks, listens: listens)),
        buildTasteProfile(_input(tracks: tracks, listens: listens)),
      );
    });
  });
}
