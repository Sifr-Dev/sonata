/// On-device taste learner (v1): pure-Dart, explainable heuristics.
///
/// [buildTasteProfile] joins the collection ([TasteInput.tracks]) with
/// per-track listen aggregates ([TasteInput.listens], keyed by track id;
/// values are the `ListenAgg` type from
/// `lib/data/db/repositories.dart`) and the favourites set
/// ([TasteInput.favouriteIds]). Listen rows whose track is not in the
/// collection are ignored (the same candidate join as
/// `lib/domain/home_mixes.dart`), and duplicate track ids in the
/// collection count once (first row after sorting by id/title, so the
/// result does not depend on input order).
///
/// Profile affinity, per listened track (`count > 0`):
/// `log1p(count) * recencyDecay * favouriteBoost / skipDamp`, where
/// `recencyDecay` halves every [kTasteHalfLifeDays] days of
/// `nowMs - lastMs` age (a non-positive `lastMs`/`nowMs`, or a future
/// `lastMs`, is neutral = 1.0), `favouriteBoost` is
/// [kTasteFavouriteBoost] for favourites else 1.0, and `skipDamp` is
/// `1 + log1p(skips)` (1.0 when there are no recorded skips).
/// Contributions are summed per genre and per artist (artist falls back
/// to albumArtist when empty; empty genre/artist are skipped, never
/// bucketed under `''`) and each map is normalised so its maximum is
/// exactly 1.0. Keys keep the first-seen trimmed casing (tracks are
/// processed in id order, merging case-insensitively); lookups in
/// [scoreTrackForTaste] are case-insensitive too.
///
/// `avgBpm` is the play-weighted mean over listened tracks with
/// `bpm > 0` (0 when none). `noveltyAppetite` is the share of all plays
/// coming from tracks played exactly once (`count == 1`), in 0..1.
/// `playsTotal` sums counts of collection tracks only; `favourites`
/// counts collection tracks that were both played (`count > 0`) and
/// favourited.
///
/// Skips: there is no skip data source yet (conductor skip tracking is
/// future work), so [TasteInput.skips] defaults to empty and home
/// wiring passes none. The optional map is already honoured above as a
/// mild damp so a future conductor-fed signal needs no API change.
///
/// v2 candidates (not in v1): embedding/neighbour affinity in place of
/// (or alongside) genre/artist buckets, completion ratio from
/// `ListenAgg.seconds` vs track length, hourly/contextual taste, and a
/// real per-skip-event signal from the conductor.
library;

import 'dart:math';

import '../data/db/repositories.dart' show ListenAgg;
import 'track.dart';

/// Score components / explanation keys for [scoreTrackForTaste].
///
/// Each reason carries its [weight] in the weighted score; the weights
/// sum to 1.0. UI localises by [name] (see `tasteReasonLabel` in
/// `lib/ui/home/home_screen.dart`).
enum TasteReason {
  /// Track genre matches a genre the user replays.
  genreAffinity(0.30),

  /// Track artist matches an artist the user replays.
  artistAffinity(0.25),

  /// Track tempo is close to the user's average tempo (folded ratio).
  tempoMatch(0.15),

  /// Track is already familiar (played before).
  familiar(0.20),

  /// Track is new/rarely played and the user seeks novelty.
  novel(0.10);

  const TasteReason(this.weight);

  /// Weight of this component in the 0..1 taste score.
  final double weight;

  /// Stable string key (`genreAffinity`, …) returned by
  /// [scoreTrackForTaste] and mapped to localised copy by the UI.
  String get key => name;
}

/// [TasteReason] for a stable string [key], or null when unknown.
TasteReason? tasteReasonFromKey(String key) {
  for (final reason in TasteReason.values) {
    if (reason.name == key) return reason;
  }
  return null;
}

/// Half-life, in days, of the recency decay on `lastMs`.
const int kTasteHalfLifeDays = 90;

/// Multiplier applied to a listened favourite track's contribution.
const double kTasteFavouriteBoost = 1.5;

/// Minimum score for a track to enter [tasteShelf].
const double kTasteShelfMinScore = 0.05;

/// Maximum share of unplayed tracks in a taste shelf when the user's
/// [TasteProfile.noveltyAppetite] is below [kTasteNoveltyShelfThreshold].
const double kTasteUnplayedShareCap = 0.4;

/// Novelty appetite at/above which the unplayed-share cap is lifted.
const double kTasteNoveltyShelfThreshold = 0.5;

/// Default (and maximum) size of [tasteShelf].
const int kTasteShelfMaxTracks = 30;

const int _dayMs = Duration.millisecondsPerDay;
const double _sqrt2 = 1.4142135623730951;

/// `log1p` (not in `dart:math`): `log(1 + x)`; counts are small, so the
/// naive form loses no meaningful precision here.
double _log1p(num x) => log(1 + x);

/// A built taste profile. Build with [buildTasteProfile]; the
/// constructor also accepts hand-made profiles (e.g. in tests/tools).
class TasteProfile {
  const TasteProfile({
    this.genreWeights = const {},
    this.artistWeights = const {},
    this.avgBpm = 0,
    this.playsTotal = 0,
    this.favourites = 0,
    this.noveltyAppetite = 0,
  });

  /// Normalised genre → affinity in 0..1 (maximum entry is 1.0).
  final Map<String, double> genreWeights;

  /// Normalised artist → affinity in 0..1 (maximum entry is 1.0).
  final Map<String, double> artistWeights;

  /// Play-weighted mean BPM of listened tracks with `bpm > 0`; 0 when
  /// no such track was played.
  final double avgBpm;

  /// Total plays over collection tracks.
  final int playsTotal;

  /// Collection tracks both played (`count > 0`) and favourited.
  final int favourites;

  /// Share of plays from tracks played exactly once, in 0..1.
  final double noveltyAppetite;

  /// True when no plays back this profile ([tasteShelf] is then empty).
  bool get isEmpty => playsTotal <= 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TasteProfile &&
          _mapEquals(other.genreWeights, genreWeights) &&
          _mapEquals(other.artistWeights, artistWeights) &&
          other.avgBpm == avgBpm &&
          other.playsTotal == playsTotal &&
          other.favourites == favourites &&
          other.noveltyAppetite == noveltyAppetite;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(
      genreWeights.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      artistWeights.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    avgBpm,
    playsTotal,
    favourites,
    noveltyAppetite,
  );

  @override
  String toString() =>
      'TasteProfile(playsTotal: $playsTotal, favourites: $favourites, '
      'avgBpm: $avgBpm, noveltyAppetite: $noveltyAppetite, '
      'genres: $genreWeights, artists: $artistWeights)';
}

/// Inputs for [buildTasteProfile]/[tasteShelf]. Collections default to
/// empty; [nowMs] is injected so "now" is deterministic in tests.
class TasteInput {
  const TasteInput({
    this.tracks = const [],
    this.listens = const {},
    this.favouriteIds = const {},
    required this.nowMs,
    this.skips = const {},
  });

  /// The available collection; candidates are these tracks.
  final List<Track> tracks;

  /// Per-track listen aggregates keyed by track id.
  final Map<String, ListenAgg> listens;

  /// Track ids in the favourites (likes) list.
  final Set<String> favouriteIds;

  /// Reference instant in epoch milliseconds (recency decay anchor).
  final int nowMs;

  /// Per-track skip counts. No data source exists yet (future signal
  /// from conductor skip tracking); defaults to empty (= no effect).
  /// When present in v1, a track's affinity contribution is damped by
  /// `1 + log1p(skips)`.
  final Map<String, int> skips;
}

bool _mapEquals(Map<String, double> a, Map<String, double> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) return false;
  }
  return true;
}

/// Collection tracks de-duplicated by id. Sorting by id, then
/// title/artist/genre (case-insensitive) makes the surviving row (and
/// the first-seen key casing) independent of input order.
List<Track> _dedupedTracks(List<Track> tracks) {
  final sorted = [...tracks]
    ..sort((a, b) {
      final byId = a.id.compareTo(b.id);
      if (byId != 0) return byId;
      final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      if (byTitle != 0) return byTitle;
      final byArtist = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
      if (byArtist != 0) return byArtist;
      return a.genre.toLowerCase().compareTo(b.genre.toLowerCase());
    });
  final seen = <String>{};
  return [
    for (final t in sorted)
      if (seen.add(t.id)) t,
  ];
}

double _recencyDecay(int lastMs, int nowMs) {
  if (lastMs <= 0 || nowMs <= 0) return 1.0;
  final ageMs = nowMs - lastMs;
  if (ageMs <= 0) return 1.0;
  final ageDays = ageMs / _dayMs;
  return pow(0.5, ageDays / kTasteHalfLifeDays).toDouble();
}

String _artistOf(Track track) {
  final artist = track.artist.trim();
  return artist.isNotEmpty ? artist : track.albumArtist.trim();
}

/// Normalises [raw] (keyed by lower-cased name, values tracked in
/// [display]) so the maximum becomes 1.0; empty/zero maps stay empty.
/// Keys are emitted in sorted order for a deterministic map.
Map<String, double> _normalised(
  Map<String, double> raw,
  Map<String, String> display,
) {
  var max = 0.0;
  for (final value in raw.values) {
    if (value > max) max = value;
  }
  if (max <= 0) return const {};
  final keys = raw.keys.toList()..sort();
  return Map.unmodifiable({
    for (final key in keys) display[key] ?? key: raw[key]! / max,
  });
}

/// Builds the [TasteProfile] for [input]. Pure: the same input always
/// yields the same profile, regardless of input track ordering.
TasteProfile buildTasteProfile(TasteInput input) {
  final tracks = _dedupedTracks(input.tracks);
  final nowMs = input.nowMs;

  final genreRaw = <String, double>{};
  final genreDisplay = <String, String>{};
  final artistRaw = <String, double>{};
  final artistDisplay = <String, String>{};

  var playsTotal = 0;
  var singletonPlays = 0;
  var favourites = 0;
  var bpmWeightedSum = 0.0;
  var bpmWeight = 0;

  void add(
    String rawName,
    double contribution,
    Map<String, double> rawMap,
    Map<String, String> display,
  ) {
    if (rawName.isEmpty || contribution <= 0) return;
    final key = rawName.toLowerCase();
    display.putIfAbsent(key, () => rawName);
    rawMap[key] = (rawMap[key] ?? 0) + contribution;
  }

  for (final track in tracks) {
    final agg = input.listens[track.id];
    if (agg == null || agg.count <= 0) continue;
    final count = agg.count;
    playsTotal += count;
    if (count == 1) singletonPlays += count;
    if (track.bpm > 0) {
      bpmWeightedSum += track.bpm * count;
      bpmWeight += count;
    }
    final isFavourite = input.favouriteIds.contains(track.id);
    if (isFavourite) favourites++;
    final skipCount = input.skips[track.id] ?? 0;
    final skipDamp = skipCount > 0 ? 1 + _log1p(skipCount) : 1.0;
    final contribution =
        _log1p(count) *
        _recencyDecay(agg.lastMs, nowMs) *
        (isFavourite ? kTasteFavouriteBoost : 1.0) /
        skipDamp;
    add(track.genre.trim(), contribution, genreRaw, genreDisplay);
    add(_artistOf(track), contribution, artistRaw, artistDisplay);
  }

  return TasteProfile(
    genreWeights: _normalised(genreRaw, genreDisplay),
    artistWeights: _normalised(artistRaw, artistDisplay),
    avgBpm: bpmWeight > 0 ? bpmWeightedSum / bpmWeight : 0,
    playsTotal: playsTotal,
    favourites: favourites,
    noveltyAppetite: playsTotal > 0
        ? (singletonPlays / playsTotal).clamp(0.0, 1.0)
        : 0,
  );
}

/// Case-insensitive weight lookup; 0 when [rawName] is empty/unknown.
double _weightFor(Map<String, double> weights, String rawName) {
  final name = rawName.trim();
  if (name.isEmpty) return 0;
  final direct = weights[name];
  if (direct != null) return direct.clamp(0.0, 1.0);
  final lower = name.toLowerCase();
  for (final entry in weights.entries) {
    if (entry.key.trim().toLowerCase() == lower) {
      return entry.value.clamp(0.0, 1.0);
    }
  }
  return 0;
}

/// Folded-ratio tempo closeness in 0..1: the bpm/avg ratio is folded
/// by powers of two into [1/√2, √2] (so double/half time match), then
/// mapped linearly from `log(ratio)` — 1.0 at equality, 0 at the fold
/// boundary. Unknown bpm/avg gives 0.
double _tempoMatch(int bpm, double avgBpm) {
  if (bpm <= 0 || avgBpm <= 0) return 0;
  var ratio = bpm / avgBpm;
  while (ratio > _sqrt2) {
    ratio /= 2;
  }
  while (ratio < 1 / _sqrt2) {
    ratio *= 2;
  }
  final closeness = 1 - (log(ratio).abs() / log(_sqrt2));
  return closeness.clamp(0.0, 1.0);
}

/// Full taste score for [track] against [profile], with every
/// component (0..1) and its weighted contribution. [listens] supplies
/// the track's own play count for familiarity/novelty.
({
  double score,
  List<TasteReason> reasons,
  Map<TasteReason, double> components,
  Map<TasteReason, double> contributions,
})
scoreTrackForTasteDetailed(
  Track track,
  TasteProfile profile,
  Map<String, ListenAgg> listens,
) {
  final count = listens[track.id]?.count ?? 0;
  final safeCount = count < 0 ? 0 : count;
  final logPlays = _log1p(safeCount);
  final noveltyFactor = safeCount == 0
      ? 1.0
      : safeCount == 1
      ? 0.5
      : 0.0;

  final components = <TasteReason, double>{
    TasteReason.genreAffinity: _weightFor(profile.genreWeights, track.genre),
    TasteReason.artistAffinity: _weightFor(
      profile.artistWeights,
      _artistOf(track),
    ),
    TasteReason.tempoMatch: _tempoMatch(track.bpm, profile.avgBpm),
    TasteReason.familiar: safeCount > 0 ? logPlays / (1 + logPlays) : 0,
    TasteReason.novel: profile.noveltyAppetite.clamp(0.0, 1.0) * noveltyFactor,
  };
  final contributions = <TasteReason, double>{
    for (final entry in components.entries)
      entry.key: entry.key.weight * entry.value,
  };

  final ranked = contributions.entries.toList()
    ..sort((a, b) {
      final byContribution = b.value.compareTo(a.value);
      if (byContribution != 0) return byContribution;
      return a.key.index.compareTo(b.key.index);
    });
  final reasons = [
    for (final entry in ranked)
      if (entry.value > 0) entry.key,
  ].take(2).toList();

  final score = contributions.values.fold<double>(0, (sum, v) => sum + v);

  return (
    score: score.clamp(0.0, 1.0),
    reasons: List.unmodifiable(reasons),
    components: Map.unmodifiable(components),
    contributions: Map.unmodifiable(contributions),
  );
}

/// Taste score for [track]: a weighted sum (0..1) of genre affinity,
/// artist affinity, folded-tempo match, familiarity and a novelty
/// bonus (novelty appetite × rarity: unplayed 1.0, played-once 0.5,
/// else 0). [reasons] holds the top-2 contributing reason keys
/// ([TasteReason] names, e.g. `genreAffinity`) by contribution
/// (ties: enum declaration order), omitting zero contributions; the
/// UI maps those keys to localised strings.
({double score, List<String> reasons}) scoreTrackForTaste(
  Track track,
  TasteProfile profile,
  Map<String, ListenAgg> listens,
) {
  final detailed = scoreTrackForTasteDetailed(track, profile, listens);
  return (
    score: detailed.score,
    reasons: [for (final reason in detailed.reasons) reason.key],
  );
}

/// Ranked "For you" shelf for [input] (at most [maxTracks] tracks).
///
/// Every deduped collection track is scored with
/// [scoreTrackForTaste]; empty profiles (`playsTotal == 0`, e.g. no
/// listens) yield `[]`. A track qualifies when its score is at least
/// [kTasteShelfMinScore] **and** there is taste evidence for it: a
/// genre/artist affinity above 0, or it was played before — unplayed
/// tracks therefore enter only through genre/artist discovery, never
/// on tempo/novelty alone. Unplayed tracks are included (discovery)
/// subject to the share cap below.
///
/// Ordering is score descending, then title (case-insensitive), then
/// id — a total order, so output is deterministic in any input order.
///
/// Unplayed-share cap: when `noveltyAppetite` is below
/// [kTasteNoveltyShelfThreshold], unplayed tracks are capped at
/// [kTasteUnplayedShareCap] (40%) of the shelf. Selection fills the
/// target size `min(maxTracks, qualifying)` in ranked order, skipping
/// unplayed tracks beyond `floor(0.4 * target)`; if too few played
/// tracks qualify to fill the target, the lowest-ranked unplayed
/// tracks are then dropped until unplayed are at most 40% of the
/// actual shelf (so a shelf with no qualifying played track is empty
/// under a low novelty appetite). At/above the threshold there is no
/// cap.
List<Track> tasteShelf(
  TasteInput input, {
  int maxTracks = kTasteShelfMaxTracks,
}) {
  if (maxTracks <= 0) return const [];
  final profile = buildTasteProfile(input);
  if (profile.isEmpty) return const [];

  final scored =
      <({Track track, double score, double genre, double artist, int plays})>[];
  for (final track in _dedupedTracks(input.tracks)) {
    final detailed = scoreTrackForTasteDetailed(track, profile, input.listens);
    final playsRaw = input.listens[track.id]?.count ?? 0;
    final plays = playsRaw < 0 ? 0 : playsRaw;
    final genre = detailed.components[TasteReason.genreAffinity] ?? 0;
    final artist = detailed.components[TasteReason.artistAffinity] ?? 0;
    final hasEvidence = genre > 0 || artist > 0 || plays > 0;
    if (!hasEvidence || detailed.score < kTasteShelfMinScore) continue;
    scored.add((
      track: track,
      score: detailed.score,
      genre: genre,
      artist: artist,
      plays: plays,
    ));
  }
  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    final byTitle = a.track.title.toLowerCase().compareTo(
      b.track.title.toLowerCase(),
    );
    if (byTitle != 0) return byTitle;
    return a.track.id.compareTo(b.track.id);
  });

  if (profile.noveltyAppetite >= kTasteNoveltyShelfThreshold) {
    return [for (final e in scored.take(maxTracks)) e.track];
  }

  final target = min(maxTracks, scored.length);
  final unplayedCap = (kTasteUnplayedShareCap * target).floor();
  final selected = <({Track track, int plays})>[];
  var unplayed = 0;
  for (final entry in scored) {
    if (selected.length >= target) break;
    final isUnplayed = entry.plays <= 0;
    if (isUnplayed && unplayed >= unplayedCap) continue;
    selected.add((track: entry.track, plays: entry.plays));
    if (isUnplayed) unplayed++;
  }
  // Too few played tracks to fill `target`: trim lowest-ranked
  // unplayed tracks until they are at most 40% of the actual shelf.
  while (selected.isNotEmpty) {
    final unplayedCount = selected.where((e) => e.plays <= 0).length;
    if (unplayedCount <= kTasteUnplayedShareCap * selected.length + 1e-9) {
      break;
    }
    for (var i = selected.length - 1; i >= 0; i--) {
      if (selected[i].plays <= 0) {
        selected.removeAt(i);
        break;
      }
    }
  }
  return [for (final e in selected) e.track];
}
