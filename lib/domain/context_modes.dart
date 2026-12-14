/// Context Modes v1 vocabulary (pure Dart, no Flutter / plugin imports).
///
/// Modes: `none` (ordinary playback), `sleep` (timed wind-down before a
/// sleep deadline), `workout` (cadence-matched playback) and `driving`
/// (UI-only oversized-target layout; see `SonataProfile.driving`).
///
/// The persisted selection lives under [kContextModePrefsKey] in whatever
/// scalar key-value store the caller owns (SharedPreferences in the
/// conductor). This file only owns the *encoding* and the pure curves /
/// planners, so it can be unit-tested without a widget binding or an
/// engine. The conductor (`lib/audio/conductor.dart`) is responsible for
/// applying the sleep wind-down to the live engine.
library;

import '../audio/transitions.dart' hide bpmCompatible;
import 'track.dart';

/// SharedPreferences / scalar-store key for the selected context mode.
const String kContextModePrefsKey = 'context.mode';

/// The user-selected context mode. Persisted by [ContextMode.name]
/// (e.g. `'sleep'`); unknown stored values decode to [ContextMode.none].
enum ContextMode { none, sleep, workout, driving }

/// Tolerant decode of a stored mode name: trims, lower-cases, and falls
/// back to [ContextMode.none] for null/empty/unknown values, so a stale
/// or hand-written pref can never crash mode resolution.
ContextMode parseContextMode(Object? raw) {
  if (raw is! String) return ContextMode.none;
  final name = raw.trim().toLowerCase();
  for (final mode in ContextMode.values) {
    if (mode.name == name) return mode;
  }
  return ContextMode.none;
}

/// Encodes [mode] for storage under [kContextModePrefsKey].
String encodeContextMode(ContextMode mode) => mode.name;

/// Reads the persisted mode via a scalar-store [read] callback
/// (`prefs.getString` in the conductor, a map lookup in tests).
ContextMode readContextModePref(String? Function(String key) read) =>
    parseContextMode(read(kContextModePrefsKey));

/// Persists [mode] via a scalar-store [write] callback
/// (`prefs.setString` in the conductor).
Future<void> writeContextModePref(
  ContextMode mode,
  Future<void> Function(String key, String value) write,
) => write(kContextModePrefsKey, encodeContextMode(mode));

// ---------------------------------------------------------------------------
// Sleep wind-down curve
// ---------------------------------------------------------------------------

/// Default length of the sleep wind-down window: 5 minutes.
const int kDefaultWindDownWindowMs = 5 * 60 * 1000;

/// Gain multiplier at the sleep deadline (quiet, but not silent).
const double kSleepWindDownGainFloor = 0.25;

/// Tempo multiplier at the sleep deadline (10% slower).
const double kSleepWindDownTempoFloor = 0.9;

/// Smoothstep easing `3t² − 2t³` over `t ∈ [0, 1]` (clamped outside),
/// with zero slope at both ends so the fade starts/ends gently.
double smoothstep01(double t) {
  if (t <= 0) return 0;
  if (t >= 1) return 1;
  return t * t * (3 - 2 * t);
}

double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Wind-down factors for a sleep deadline [remainingMs] away.
///
/// Outside (or at the start of) the [windowMs] window both factors are
/// exactly `1.0`; at the deadline the gain reaches
/// [kSleepWindDownGainFloor] and the tempo [kSleepWindDownTempoFloor].
/// Progress through the window is eased with [smoothstep01] and both
/// factors are monotonically non-increasing as the deadline approaches.
/// A non-positive window degenerates to: full factors while any time
/// remains, floor factors once the deadline is reached/passed.
({double gain, double tempo}) windDownFactors({
  required int remainingMs,
  int windowMs = kDefaultWindDownWindowMs,
}) {
  if (windowMs <= 0) {
    return remainingMs <= 0
        ? (gain: kSleepWindDownGainFloor, tempo: kSleepWindDownTempoFloor)
        : (gain: 1.0, tempo: 1.0);
  }
  final progress = (1 - remainingMs / windowMs).clamp(0.0, 1.0).toDouble();
  final eased = smoothstep01(progress);
  return (
    gain: _lerp(1.0, kSleepWindDownGainFloor, eased),
    tempo: _lerp(1.0, kSleepWindDownTempoFloor, eased),
  );
}

// ---------------------------------------------------------------------------
// Workout cadence matching
// ---------------------------------------------------------------------------

/// Built-in cadence presets: steps-per-minute targets treated as BPM
/// targets for track matching (walk/jog/run/sprint).
const Map<String, int> kCadenceBpmPresets = <String, int>{
  'walk': 100,
  'jog': 140,
  'run': 160,
  'sprint': 180,
};

/// Cadence label assumed by v1 until a cadence picker / sensor exists.
const String kDefaultWorkoutCadenceLabel = 'jog';

/// Aliases accepted by [bpmForCadence] on top of [kCadenceBpmPresets].
const Map<String, String> _cadenceAliases = <String, String>{
  'walking': 'walk',
  'jogging': 'jog',
  'running': 'run',
  'sprinting': 'sprint',
  'powerwalk': 'walk',
};

/// Resolves a cadence [cadenceLabel] to a target BPM, or null when the
/// label is unknown. Matching is case/whitespace tolerant and accepts
/// the aliases in [_cadenceAliases] plus a bare numeric label such as
/// `'160'`, `'160spm'` or `'160 bpm'`.
int? bpmForCadence(String cadenceLabel) {
  final label = cadenceLabel.trim().toLowerCase();
  if (label.isEmpty) return null;
  final canonical = _cadenceAliases[label] ?? label;
  final preset = kCadenceBpmPresets[canonical];
  if (preset != null) return preset;
  final numeric = RegExp(r'^(\d{1,3})\s*(spm|bpm|steps?)?$').firstMatch(label);
  if (numeric != null) {
    final value = int.tryParse(numeric.group(1)!);
    if (value != null && value > 0) return value;
  }
  return null;
}

/// Octave-folded tempo ratio `bpmB/bpmA` folded into
/// `[1/sqrt(2), sqrt(2)]`, so half/double-time tempos read as matched.
///
/// Delegates to the canonical `foldedTempoRatio` in
/// `lib/audio/transitions.dart` (pure `dart:math` only). The
/// `bpmCompatible` name from that module is hidden on import: this
/// file's [bpmCompatible] has a different contract (configurable
/// tolerance, unknown tempos never compatible). Unknown tempos
/// (either `<= 0`) read as matched (1.0) in the fold itself — callers
/// that must *verify* a tempo reject unknown tempos themselves.
double octaveFoldedTempoRatio(int bpmA, int bpmB) =>
    foldedTempoRatio(bpmA, bpmB);

/// Whether [trackBpm] matches a workout [targetBpm] within
/// [tolerance] (default ±8%) after octave folding: a 80 BPM track
/// matches a 160 target, a 240 track matches 120, and so on.
/// Unknown tempos (either `<= 0`) are never compatible — cadence
/// matching must not claim a track it cannot measure. A negative
/// [tolerance] is treated as 0.
bool bpmCompatible(int trackBpm, int targetBpm, {double tolerance = 0.08}) {
  if (trackBpm <= 0 || targetBpm <= 0) return false;
  final tol = tolerance < 0 ? 0.0 : tolerance;
  final ratio = octaveFoldedTempoRatio(targetBpm, trackBpm);
  return (ratio - 1).abs() <= tol;
}

/// The v1 workout target BPM for [mode]: the
/// [kDefaultWorkoutCadenceLabel] preset when [mode] is
/// [ContextMode.workout], otherwise null. A future cadence picker /
/// Health Connect sensor will feed [cadenceLabel] here instead.
int? workoutTargetBpmFor(
  ContextMode mode, {
  String cadenceLabel = kDefaultWorkoutCadenceLabel,
}) {
  if (mode != ContextMode.workout) return null;
  return bpmForCadence(cadenceLabel);
}

// ---------------------------------------------------------------------------
// Departure pack planner (pure; downloads land in a later wave)
// ---------------------------------------------------------------------------

/// Greedily plans an offline "departure pack": [candidates] are taken
/// in priority order — most recent plays first — and added while the
/// cumulative [sizeOf] bytes stay within [budgetBytes], up to
/// [maxTracks] tracks.
///
/// Priority comes from [recentPlays] (track id → recent play count,
/// descending; ties keep the input order). When [recentPlays] is empty
/// (or has no entry for a track) the input order itself is the
/// priority — callers that pre-sort by recency can rely on that.
/// A single track larger than the remaining budget is skipped (not
/// fatal), so a smaller later track can still fill the pack. Negative
/// sizes are clamped to 0. A non-positive budget or [maxTracks]
/// yields an empty pack. The result is in priority (selection) order.
List<Track> departurePack({
  required List<Track> candidates,
  required int budgetBytes,
  required int Function(Track) sizeOf,
  Map<String, int> recentPlays = const <String, int>{},
  int maxTracks = 100,
}) {
  if (budgetBytes <= 0 || maxTracks <= 0 || candidates.isEmpty) {
    return const <Track>[];
  }
  // Stable priority sort: decorate with the input index so ties in
  // recent-play count keep the caller's original ordering.
  final decorated = <({int order, Track track})>[
    for (var i = 0; i < candidates.length; i++)
      (order: i, track: candidates[i]),
  ];
  decorated.sort((a, b) {
    final byPlays = (recentPlays[b.track.id] ?? 0).compareTo(
      recentPlays[a.track.id] ?? 0,
    );
    return byPlays != 0 ? byPlays : a.order.compareTo(b.order);
  });

  final pack = <Track>[];
  var usedBytes = 0;
  for (final entry in decorated) {
    if (pack.length >= maxTracks) break;
    final size = sizeOf(entry.track);
    final clampedSize = size < 0 ? 0 : size;
    if (clampedSize > budgetBytes - usedBytes) continue; // oversize: skip
    pack.add(entry.track);
    usedBytes += clampedSize;
  }
  return pack;
}
