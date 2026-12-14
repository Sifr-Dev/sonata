import 'smart_playlists.dart';
import 'track.dart';

/// Deterministic Home mixes (Namida "Smort"-style, clean-room).
///
/// Pure Dart: no Flutter imports, no I/O, and the clock is injected
/// ([HomeMixInput.nowMs]) so every mix is reproducible from the same
/// input. Generators return an empty list when there is insufficient
/// data; Home hides empty mixes (and [buildHomeMixes] omits mixes with
/// fewer than [homeMixMinTracks] tracks entirely).
///
/// ## Approximations (v1)
///
/// * **Totals only.** [ListenAgg] carries lifetime aggregates, not
///   per-listen rows, so "played at hour H" can only be read from a
///   track's *most recent* play. [hourCompanions] therefore finds the
///   peak hour by weighting each track's `lastMs` hour-of-day by its
///   lifetime play count, then keeps tracks whose `lastMs` falls in
///   that exact hour. Tracks heard at the peak hour on earlier days
///   but last played elsewhere are missed — an accepted v1 limit of
///   the aggregate model.
/// * **UTC hour-of-day.** Hours are read in UTC
///   (`DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).hour`), the
///   same convention [SmartSort.randomDaily] uses for its day number,
///   so results do not depend on the device timezone or DST. The
///   ±1h window in [nowAgoMix] is circular: 23:00 matches a 00:xx now.
/// * **Smart rules are not reused for filtering.** Hour-of-day windows
///   are not expressible in [SmartField], so these generators filter
///   directly. [ListenAgg] and [applyLimit] are reused from
///   `smart_playlists.dart`; [evaluate]/[sortSmart] are not used
///   because the orderings needed here (oldest-first, seconds,
///   seconds-per-play) are not among [SmartSort]'s orders.
/// * **Overlap allowed.** A track may appear in several mixes; only
///   duplicate ids *within* one mix are removed (first occurrence in
///   the input wins).
/// * **Local midnight is ignored.** Day cutoffs are exact millisecond
///   spans (`nowMs - lastMs > N * msPerDay`), not calendar days.

/// Minimum tracks for a mix to surface on Home.
const int homeMixMinTracks = 3;

/// Maximum tracks kept per mix.
const int homeMixMaxTracks = 30;

/// Stable mix ids (persisted/route-friendly slugs) and generator kinds.
const String homeMixNowAgoId = 'now-ago';
const String homeMixLostMemoriesId = 'lost-memories';
const String homeMixUnderratedId = 'underrated';
const String homeMixHourCompanionsId = 'hour-companions';
const String homeMixRediscoverId = 'rediscover';

/// One Home mix: stable [id], generator [kind] (`nowAgo`,
/// `lostMemories`, `underrated`, `hourCompanions`, `rediscover`) and
/// its ordered tracks.
typedef HomeMix = ({String id, String kind, List<Track> tracks});

/// Everything the mix generators consult, plus the injected clock.
class HomeMixInput {
  const HomeMixInput({
    required this.tracks,
    this.listens = const {},
    this.favouriteIds = const {},
    required this.nowMs,
  });

  /// Candidate library, in input order (duplicates by id are dropped
  /// by the generators, first occurrence wins).
  final List<Track> tracks;

  /// Lifetime aggregates keyed by [Track.id].
  final Map<String, ListenAgg> listens;

  /// Ids in the favourites shelf (`Library.likes`).
  final Set<String> favouriteIds;

  /// Evaluation clock; injected so results are reproducible.
  final int nowMs;

  ListenAgg? aggFor(String trackId) => listens[trackId];
}

// --- Internals --------------------------------------------------------------

/// Input tracks with duplicate ids removed (first occurrence wins).
List<Track> _candidates(HomeMixInput input) {
  final seen = <String>{};
  return [
    for (final t in input.tracks)
      if (seen.add(t.id)) t,
  ];
}

/// UTC hour-of-day (0..23) of an epoch-ms stamp.
int _hourUtc(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).hour;

/// Circular distance between two hours-of-day (0..12); 23→0 is 1.
int _hourDistance(int a, int b) {
  final d = (a - b).abs();
  return d > 12 ? 24 - d : d;
}

/// Deterministic text tie-break: title (case-insensitive), then id.
int _byTitle(Track a, Track b) {
  final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
  return c != 0 ? c : a.id.compareTo(b.id);
}

bool _played(ListenAgg? agg) => agg != null && agg.count >= 1 && agg.lastMs > 0;

int _last(HomeMixInput input, Track t) => input.listens[t.id]?.lastMs ?? 0;
int _count(HomeMixInput input, Track t) => input.listens[t.id]?.count ?? 0;
int _seconds(HomeMixInput input, Track t) => input.listens[t.id]?.seconds ?? 0;

/// Filters [tracks] to those with a usable play aggregate, returning
/// them paired with their agg. Duplicate ids are already gone (see
/// [_candidates]).
List<(Track, ListenAgg)> _playedTracks(HomeMixInput input) => [
  for (final t in _candidates(input))
    if (_played(input.listens[t.id])) (t, input.listens[t.id]!),
];

List<Track> _cap(List<Track> tracks) =>
    applyLimit(tracks, maxTracks: homeMixMaxTracks);

// --- Generators -------------------------------------------------------------

/// Tracks last played in the same hour-of-day window as now (±1h,
/// wrapping midnight), played at least once, most recent first.
List<Track> nowAgoMix(HomeMixInput input) {
  final nowHour = _hourUtc(input.nowMs);
  final matched = [
    for (final (t, agg) in _playedTracks(input))
      if (_hourDistance(_hourUtc(agg.lastMs), nowHour) <= 1) t,
  ];
  matched.sort((a, b) {
    final c = _last(input, b).compareTo(_last(input, a));
    return c != 0 ? c : _byTitle(a, b);
  });
  return _cap(matched);
}

/// Favourites (or tracks played at least 3 times) not played in more
/// than 180 days but played before, oldest last-play first. A track
/// last played exactly 180 days ago has *not* been silent long enough.
List<Track> lostMemories(HomeMixInput input) {
  final cutoff = 180 * msPerDay;
  final matched = [
    for (final (t, agg) in _playedTracks(input))
      if ((input.favouriteIds.contains(t.id) || agg.count >= 3) &&
          input.nowMs - agg.lastMs > cutoff)
        t,
  ];
  matched.sort((a, b) {
    final c = _last(input, a).compareTo(_last(input, b));
    return c != 0 ? c : _byTitle(a, b);
  });
  return _cap(matched);
}

/// Underrated tracks: 2..5 lifetime plays **and** (favourite **or**
/// deep listening of at least 120 seconds per play on average),
/// most total seconds listened first.
List<Track> underrated(HomeMixInput input) {
  final matched = [
    for (final (t, agg) in _playedTracks(input))
      if (agg.count >= 2 &&
          agg.count <= 5 &&
          (input.favouriteIds.contains(t.id) || agg.seconds >= 120 * agg.count))
        t,
  ];
  matched.sort((a, b) {
    final c = _seconds(input, b).compareTo(_seconds(input, a));
    return c != 0 ? c : _byTitle(a, b);
  });
  return _cap(matched);
}

/// The user's peak listening hour-of-day (UTC), or null when nothing
/// has been played. Each candidate track contributes its lifetime
/// play count to the hour of its most recent play (see the file-level
/// approximation note); ties resolve to the smallest hour so the
/// result is independent of input order.
int? peakListenHour(HomeMixInput input) {
  final weights = List<int>.filled(24, 0);
  var any = false;
  for (final (_, agg) in _playedTracks(input)) {
    weights[_hourUtc(agg.lastMs)] += agg.count;
    any = true;
  }
  if (!any) return null;
  var peak = 0;
  for (var h = 1; h < 24; h++) {
    if (weights[h] > weights[peak]) peak = h;
  }
  return peak;
}

/// Tracks last played in the user's peak listening hour (see
/// [peakListenHour]), most played first.
List<Track> hourCompanions(HomeMixInput input) {
  final peak = peakListenHour(input);
  if (peak == null) return const <Track>[];
  final matched = [
    for (final (t, agg) in _playedTracks(input))
      if (_hourUtc(agg.lastMs) == peak) t,
  ];
  matched.sort((a, b) {
    final c = _count(input, b).compareTo(_count(input, a));
    if (c != 0) return c;
    final byLast = _last(input, b).compareTo(_last(input, a));
    return byLast != 0 ? byLast : _byTitle(a, b);
  });
  return _cap(matched);
}

/// Tracks played before but not in the last 90 days, at least twice,
/// most played first. Exactly 90 days of silence is not enough.
List<Track> rediscover(HomeMixInput input) {
  final cutoff = 90 * msPerDay;
  final matched = [
    for (final (t, agg) in _playedTracks(input))
      if (agg.count >= 2 && input.nowMs - agg.lastMs > cutoff) t,
  ];
  matched.sort((a, b) {
    final c = _count(input, b).compareTo(_count(input, a));
    if (c != 0) return c;
    final bySeconds = _seconds(input, b).compareTo(_seconds(input, a));
    return bySeconds != 0 ? bySeconds : _byTitle(a, b);
  });
  return _cap(matched);
}

/// All Home mixes with at least [homeMixMinTracks] tracks, in stable
/// order: now-ago, lost-memories, underrated, hour-companions,
/// rediscover. Overlap between mixes is allowed.
List<HomeMix> buildHomeMixes(HomeMixInput input) {
  final generators = <(String, String, List<Track>)>[
    (homeMixNowAgoId, 'nowAgo', nowAgoMix(input)),
    (homeMixLostMemoriesId, 'lostMemories', lostMemories(input)),
    (homeMixUnderratedId, 'underrated', underrated(input)),
    (homeMixHourCompanionsId, 'hourCompanions', hourCompanions(input)),
    (homeMixRediscoverId, 'rediscover', rediscover(input)),
  ];
  return [
    for (final (id, kind, tracks) in generators)
      if (tracks.length >= homeMixMinTracks)
        (id: id, kind: kind, tracks: tracks),
  ];
}
