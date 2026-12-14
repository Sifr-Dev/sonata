/// Home mixes: pure-Dart generators for the Home "mixes" rail.
///
/// [buildHomeMixes] joins the available collection ([HomeMixInput.tracks])
/// with per-track listen aggregates ([HomeMixInput.listens], keyed by
/// track id; values are the `ListenAgg` type from
/// `lib/data/db/repositories.dart`, carrying `trackId`, `count`,
/// `seconds`, `lastMs` and `firstMs` — the map key/`Track.id` is the join
/// key and `firstMs` is not used by any generator) and the favourites set
/// ([HomeMixInput.favouriteIds]).
///
/// Rules (all "silent for Nd" comparisons are strict `>`: a track silent
/// for exactly Nd is excluded; all hours are UTC hours of day):
///
/// * `now-ago` — played at least once (`count >= 1`) and the UTC hour of
///   `lastMs` is within a circular ±1h of the UTC hour of `nowMs`
///   (e.g. at 00:xx, hours 23, 0 and 1 qualify). Order: `lastMs` desc.
/// * `lost-memories` — played before (`count >= 1`), favourite or
///   `count >= 3`, and silent for > 180 days. Order: `lastMs` asc.
/// * `underrated` — `2 <= count <= 5` and (favourite or average play time
///   at least 120s, compared in integers as `seconds >= 120 * count`).
///   Order: `seconds` desc.
/// * `hour-companions` — candidate tracks (in the collection with an
///   aggregate) vote with their play `count` for the UTC hour of their
///   `lastMs`; the peak hour (ties go to the smallest hour) wins and only
///   candidates whose `lastMs` falls in that exact hour are kept.
///   Order: `count` desc, then `lastMs` desc.
/// * `rediscover` — `count >= 2` and silent for > 90 days.
///   Order: `count` desc, then `seconds` desc.
///
/// Every ordering ends with a deterministic title (case-insensitive) then
/// id tie-break. Mixes are emitted in the stable order
/// [kHomeMixKindOrder], track ids are de-duplicated within a mix, each
/// mix is capped at [kHomeMixMaxTracks] tracks, and mixes with fewer
/// than 3 tracks are omitted.
///
/// Note on the cap: `lib/domain/smart_playlists.dart` does not exist in
/// this tree (only `track.dart`/`lyrics.dart` live in `lib/domain/`), so
/// the `applyLimit`-style de-dupe + cap logic is reimplemented locally as
/// [_applyLimit] instead of being imported.
library;

import '../data/db/repositories.dart' show ListenAgg;
import 'track.dart';

/// One built home mix. [id] and [kind] carry the same stable slug (see
/// [kHomeMixKindOrder]); [tracks] is the ordered, de-duplicated,
/// capped track list.
typedef HomeMix = ({String id, String kind, List<Track> tracks});

/// Mix kind slugs, in the stable emission order of [buildHomeMixes].
const String kHomeMixNowAgo = 'now-ago';
const String kHomeMixLostMemories = 'lost-memories';
const String kHomeMixUnderrated = 'underrated';
const String kHomeMixHourCompanions = 'hour-companions';
const String kHomeMixRediscover = 'rediscover';

/// All mix kinds in stable emission order.
const List<String> kHomeMixKindOrder = [
  kHomeMixNowAgo,
  kHomeMixLostMemories,
  kHomeMixUnderrated,
  kHomeMixHourCompanions,
  kHomeMixRediscover,
];

/// Minimum tracks for a mix to be emitted.
const int kHomeMixMinTracks = 3;

/// Maximum tracks per mix (the local `applyLimit`-style cap).
const int kHomeMixMaxTracks = 30;

const int _dayMs = Duration.millisecondsPerDay;
const int _lostMemoriesSilentMs = 180 * _dayMs;
const int _rediscoverSilentMs = 90 * _dayMs;

/// Inputs for [buildHomeMixes]. All collections default to empty; only
/// [nowMs] is required so tests/callers can pin "now" explicitly.
class HomeMixInput {
  const HomeMixInput({
    this.tracks = const [],
    this.listens = const {},
    this.favouriteIds = const {},
    required this.nowMs,
  });

  /// The available collection; candidates are these tracks joined with
  /// [listens] by track id.
  final List<Track> tracks;

  /// Per-track listen aggregates keyed by track id.
  final Map<String, ListenAgg> listens;

  /// Track ids in the favourites (likes) list.
  final Set<String> favouriteIds;

  /// Reference instant in epoch milliseconds (UTC hours are derived).
  final int nowMs;
}

/// A collection track joined with its listen aggregate.
typedef _Entry = ({Track track, ListenAgg agg});

/// Builds the home mixes for [input] in [kHomeMixKindOrder], omitting
/// mixes with fewer than [kHomeMixMinTracks] tracks. Pure: the same
/// input always yields the same output, regardless of input ordering.
List<HomeMix> buildHomeMixes(HomeMixInput input) {
  final nowMs = input.nowMs;
  final favouriteIds = input.favouriteIds;

  // Join: collection tracks that have an aggregate. Listen rows whose
  // track is not in the collection never become candidates (this is
  // also what "candidate tracks only" means for hour-companions).
  final candidates = <_Entry>[];
  for (final track in input.tracks) {
    final agg = input.listens[track.id];
    if (agg != null) candidates.add((track: track, agg: agg));
  }

  bool isFavourite(_Entry e) => favouriteIds.contains(e.track.id);
  int byTitleThenId(_Entry a, _Entry b) {
    final byTitle = a.track.title.toLowerCase().compareTo(
      b.track.title.toLowerCase(),
    );
    if (byTitle != 0) return byTitle;
    return a.track.id.compareTo(b.track.id);
  }

  final mixes = <HomeMix>[];
  void addMix(String kind, List<_Entry> sorted) {
    final tracks = _applyLimit(sorted);
    if (tracks.length < kHomeMixMinTracks) return;
    mixes.add((id: kind, kind: kind, tracks: tracks));
  }

  // -- now-ago -------------------------------------------------------------
  final nowHour = _utcHour(nowMs);
  final nowAgo =
      [
        for (final e in candidates)
          if (e.agg.count >= 1 &&
              _circularHourDistance(_utcHour(e.agg.lastMs), nowHour) <= 1)
            e,
      ]..sort((a, b) {
        final byLast = b.agg.lastMs.compareTo(a.agg.lastMs);
        if (byLast != 0) return byLast;
        return byTitleThenId(a, b);
      });
  addMix(kHomeMixNowAgo, nowAgo);

  // -- lost-memories ---------------------------------------------------------
  final lostMemories =
      [
        for (final e in candidates)
          if (e.agg.count >= 1 &&
              (isFavourite(e) || e.agg.count >= 3) &&
              nowMs - e.agg.lastMs > _lostMemoriesSilentMs)
            e,
      ]..sort((a, b) {
        final byLast = a.agg.lastMs.compareTo(b.agg.lastMs);
        if (byLast != 0) return byLast;
        return byTitleThenId(a, b);
      });
  addMix(kHomeMixLostMemories, lostMemories);

  // -- underrated ------------------------------------------------------------
  final underrated =
      [
        for (final e in candidates)
          if (e.agg.count >= 2 &&
              e.agg.count <= 5 &&
              (isFavourite(e) || e.agg.seconds >= 120 * e.agg.count))
            e,
      ]..sort((a, b) {
        final bySeconds = b.agg.seconds.compareTo(a.agg.seconds);
        if (bySeconds != 0) return bySeconds;
        return byTitleThenId(a, b);
      });
  addMix(kHomeMixUnderrated, underrated);

  // -- hour-companions -------------------------------------------------------
  final played = [
    for (final e in candidates)
      if (e.agg.count >= 1) e,
  ];
  if (played.isNotEmpty) {
    // Count-weighted votes per UTC hour of lastMs. Each candidate track
    // votes once (a duplicated id in the input does not double-vote).
    final buckets = List<int>.filled(24, 0);
    final counted = <String>{};
    for (final e in played) {
      if (!counted.add(e.track.id)) continue;
      buckets[_utcHour(e.agg.lastMs)] += e.agg.count;
    }
    // Strict `>` while scanning ascending picks the smallest peak hour.
    var peakHour = 0;
    for (var h = 1; h < 24; h++) {
      if (buckets[h] > buckets[peakHour]) peakHour = h;
    }
    final companions =
        [
          for (final e in played)
            if (_utcHour(e.agg.lastMs) == peakHour) e,
        ]..sort((a, b) {
          final byCount = b.agg.count.compareTo(a.agg.count);
          if (byCount != 0) return byCount;
          final byLast = b.agg.lastMs.compareTo(a.agg.lastMs);
          if (byLast != 0) return byLast;
          return byTitleThenId(a, b);
        });
    addMix(kHomeMixHourCompanions, companions);
  }

  // -- rediscover ------------------------------------------------------------
  final rediscover =
      [
        for (final e in candidates)
          if (e.agg.count >= 2 && nowMs - e.agg.lastMs > _rediscoverSilentMs) e,
      ]..sort((a, b) {
        final byCount = b.agg.count.compareTo(a.agg.count);
        if (byCount != 0) return byCount;
        final bySeconds = b.agg.seconds.compareTo(a.agg.seconds);
        if (bySeconds != 0) return bySeconds;
        return byTitleThenId(a, b);
      });
  addMix(kHomeMixRediscover, rediscover);

  return mixes;
}

/// UTC hour of day (0..23) for an epoch-ms instant.
int _utcHour(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).hour;

/// Circular distance between two hours of day on a 24h clock
/// (23 vs 0 → 1, 22 vs 0 → 2).
int _circularHourDistance(int a, int b) {
  final d = (a - b).abs();
  return d > 12 ? 24 - d : d;
}

/// `applyLimit`-style cap, reimplemented locally (see the file header):
/// de-duplicates track ids (first occurrence in the already-sorted
/// [sorted] wins) and caps the result at [kHomeMixMaxTracks].
List<Track> _applyLimit(List<_Entry> sorted) {
  final seen = <String>{};
  final out = <Track>[];
  for (final e in sorted) {
    if (!seen.add(e.track.id)) continue;
    out.add(e.track);
    if (out.length >= kHomeMixMaxTracks) break;
  }
  return out;
}
