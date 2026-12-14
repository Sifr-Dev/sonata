/// Per-pair transition rules: pure model, resolution and curve math.
///
/// Clean-room implementation of the PixelPlayer-style per-pair
/// transition pattern on Sonata's single-engine crossfade (see
/// `conductor.dart`):
///
/// * [TransitionMode.none] — hard cut, no ramp.
/// * [TransitionMode.fadeInOut] — fade the outgoing track out, skip,
///   fade the incoming track in (the v1 single-engine behavior).
/// * [TransitionMode.overlap] — *requested* dual-engine overlap.
///   Sonata has no second engine today, so the conductor maps this
///   behaviorally to [TransitionMode.fadeInOut] (see
///   [TransitionSpec.effectiveMode]); the requested mode is preserved
///   on the spec so a future dual-engine wave can honor it.
/// * [TransitionMode.smooth] — equal-power-ish smooth fade: in this
///   sequential single-engine engine it defaults both ramps to the
///   [TransitionCurve.sCurve] easing unless a rule picks curves.
///
/// Resolution chain (most specific first, per field):
/// pair rule → playlist rule → global rule → defaults. A rule's
/// `durationMs == 0` means "inherit" (next level, finally the
/// conductor's smart/base fade). The Drift repository
/// (`TransitionRepository.resolve`) already applies the same
/// specificity order across its rows and returns a single most-
/// specific row; the conductor converts that row with
/// [TransitionRule.fromStored] and passes it as the pair rule.
///
/// The canonical tempo math lives here ([foldedTempoRatio],
/// [smartFadeMs]) so `conductor.dart` can import it without a cycle;
/// the conductor re-exports the two functions for existing callers.
library;

import 'dart:math' as math;

/// How one track hands over to the next.
enum TransitionMode { none, fadeInOut, overlap, smooth }

/// Easing applied to a volume ramp (input `t` in `0..1`).
enum TransitionCurve { linear, exp, log, sCurve }

/// Eased progress for [curve] at raw progress [t].
///
/// [t] is clamped to `0..1` (NaN reads as 0, +∞ as 1). Every curve
/// maps `0 → 0` and `1 → 1` monotonically:
///
/// * linear: `t`
/// * exp: `t²` (via [math.pow]) — slow start, fast finish
/// * log: `sqrt(t)` (via [math.pow]) — fast start, slow finish
/// * sCurve: smoothstep `3t² − 2t³` (midpoint exactly 0.5)
double curveValue(TransitionCurve curve, double t) {
  if (t.isNaN) return 0;
  final x = t.clamp(0.0, 1.0).toDouble();
  return switch (curve) {
    TransitionCurve.linear => x,
    TransitionCurve.exp => math.pow(x, 2.0).toDouble(),
    TransitionCurve.log => math.pow(x, 0.5).toDouble(),
    TransitionCurve.sCurve => x * x * (3 - 2 * x),
  };
}

/// Parses a stored mode string tolerantly (`'crossfade'`, `'fade'`,
/// `'fade-in-out'`, `'none'`, `'overlap'`, `'smooth'`, …).
/// Null/empty/unknown values fall back (default
/// [TransitionMode.fadeInOut], matching the legacy
/// `smartFadeMs` behavior and the Drift column default
/// `'crossfade'`).
TransitionMode transitionModeFromString(
  String? value, {
  TransitionMode fallback = TransitionMode.fadeInOut,
}) {
  if (value == null) return fallback;
  final key = _normalizeKey(value);
  return switch (key) {
    'none' ||
    'cut' ||
    'hard' ||
    'hardcut' ||
    'gapless' ||
    'direct' => TransitionMode.none,
    'overlap' || 'overlapmix' || 'mix' => TransitionMode.overlap,
    'smooth' || 'equalpower' || 'equalpowermix' => TransitionMode.smooth,
    'fadeinout' ||
    'fade' ||
    'crossfade' ||
    'fadein' ||
    'fadeout' ||
    'fadeinoutmix' => TransitionMode.fadeInOut,
    _ => fallback,
  };
}

/// Parses a stored curve string tolerantly. Null/empty/unknown
/// returns null ("inherit" in the resolution chain).
TransitionCurve? transitionCurveFromString(String? value) {
  if (value == null) return null;
  final key = _normalizeKey(value);
  return switch (key) {
    'linear' || 'straight' => TransitionCurve.linear,
    'exp' || 'exponential' || 'quadratic' => TransitionCurve.exp,
    'log' || 'logarithmic' || 'sqrt' || 'squareroot' => TransitionCurve.log,
    'scurve' || 'smoothstep' || 'smooth' => TransitionCurve.sCurve,
    _ => null,
  };
}

String _normalizeKey(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'[-_\s]+'), '');

/// One stored transition rule. Null [playlist]/[fromId]/[toId] are
/// wildcards (Drift columns of the same names). [durationMs] `<= 0`
/// means "inherit"; null [curveIn]/[curveOut] mean "inherit".
///
/// This typed model is distinct from the Drift row model
/// `TransitionRule` in `lib/data/db/repositories.dart` (stringly
/// typed, carries the row id): convert with [fromStored].
class TransitionRule {
  const TransitionRule({
    this.playlist,
    this.fromId,
    this.toId,
    required this.mode,
    this.durationMs = 0,
    this.curveIn,
    this.curveOut,
  });

  final String? playlist;
  final String? fromId;
  final String? toId;
  final TransitionMode mode;

  /// Requested fade length in milliseconds; `<= 0` inherits the
  /// next resolution level (ultimately the conductor's base fade).
  final int durationMs;
  final TransitionCurve? curveIn;
  final TransitionCurve? curveOut;

  /// Builds a rule from stored (DB) strings, tolerantly.
  factory TransitionRule.fromStored({
    String? playlist,
    String? fromId,
    String? toId,
    String? mode,
    int durationMs = 0,
    String? curveIn,
    String? curveOut,
  }) => TransitionRule(
    playlist: playlist,
    fromId: fromId,
    toId: toId,
    mode: transitionModeFromString(mode),
    durationMs: durationMs < 0 ? 0 : durationMs,
    curveIn: transitionCurveFromString(curveIn),
    curveOut: transitionCurveFromString(curveOut),
  );

  /// Tolerant JSON decode: `from_id`/`from`, `to_id`/`to`,
  /// `curve_in`/`curve_out`, `duration` aliases, numeric strings,
  /// and unknown enum strings all degrade to defaults.
  factory TransitionRule.fromJson(Map<String, Object?> j) => TransitionRule(
    playlist: _nullableString(j['playlist']),
    fromId: _nullableString(j['fromId'] ?? j['from_id'] ?? j['from']),
    toId: _nullableString(j['toId'] ?? j['to_id'] ?? j['to']),
    mode: transitionModeFromString(j['mode']?.toString()),
    durationMs: _asNonNegativeInt(
      j['durationMs'] ?? j['duration_ms'] ?? j['duration'],
    ),
    curveIn: transitionCurveFromString(
      (j['curveIn'] ?? j['curve_in'])?.toString(),
    ),
    curveOut: transitionCurveFromString(
      (j['curveOut'] ?? j['curve_out'])?.toString(),
    ),
  );

  Map<String, Object?> toJson() => {
    'playlist': playlist,
    'fromId': fromId,
    'toId': toId,
    'mode': mode.name,
    'durationMs': durationMs,
    'curveIn': curveIn?.name,
    'curveOut': curveOut?.name,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TransitionRule &&
          other.playlist == playlist &&
          other.fromId == fromId &&
          other.toId == toId &&
          other.mode == mode &&
          other.durationMs == durationMs &&
          other.curveIn == curveIn &&
          other.curveOut == curveOut;

  @override
  int get hashCode => Object.hashAll([
    playlist,
    fromId,
    toId,
    mode,
    durationMs,
    curveIn,
    curveOut,
  ]);

  @override
  String toString() =>
      'TransitionRule(playlist: $playlist, $fromId → $toId, '
      '${mode.name} ${durationMs}ms, in: ${curveIn?.name}, '
      'out: ${curveOut?.name})';
}

/// The effective, fully-resolved transition for one pair.
class TransitionSpec {
  const TransitionSpec({
    required this.mode,
    required this.durationMs,
    required this.curveIn,
    required this.curveOut,
  });

  /// The requested mode (may be [TransitionMode.overlap]).
  final TransitionMode mode;
  final int durationMs;
  final TransitionCurve curveIn;
  final TransitionCurve curveOut;

  /// The mode the single-engine conductor actually performs:
  /// overlap has no second engine yet, so it degrades to fadeInOut.
  TransitionMode get effectiveMode =>
      mode == TransitionMode.overlap ? TransitionMode.fadeInOut : mode;

  /// True when playback should hard-cut: mode none, or no fade
  /// length to ramp over.
  bool get isHardCut => effectiveMode == TransitionMode.none || durationMs <= 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TransitionSpec &&
          other.mode == mode &&
          other.durationMs == durationMs &&
          other.curveIn == curveIn &&
          other.curveOut == curveOut;

  @override
  int get hashCode => Object.hashAll([mode, durationMs, curveIn, curveOut]);

  @override
  String toString() =>
      'TransitionSpec(${mode.name} ${durationMs}ms, '
      'in: ${curveIn.name}, out: ${curveOut.name})';
}

/// Resolves the effective spec from up to three rule levels plus
/// the conductor's [baseDurationMs] (the smart/base fade in ms,
/// typically from [smartFadeMs]).
///
/// Per field, the most specific level wins:
/// * mode: first non-null rule's mode. With no rules at all,
///   fadeInOut when [baseDurationMs] > 0 (legacy crossfade),
///   otherwise none.
/// * durationMs: first rule with `> 0`, else [baseDurationMs]
///   clamped at 0. A rule therefore overrides the base fade only
///   when it names a positive length.
/// * curves: first non-null per side; default linear, except
///   [TransitionMode.smooth] which defaults to
///   [TransitionCurve.sCurve] (equal-power-ish).
TransitionSpec resolveTransition({
  TransitionRule? pairRule,
  TransitionRule? playlistRule,
  TransitionRule? globalRule,
  required int baseDurationMs,
}) {
  final chain = <TransitionRule>[?pairRule, ?playlistRule, ?globalRule];
  final mode = chain.isEmpty
      ? (baseDurationMs > 0 ? TransitionMode.fadeInOut : TransitionMode.none)
      : chain.first.mode;

  var durationMs = baseDurationMs < 0 ? 0 : baseDurationMs;
  for (final rule in chain) {
    if (rule.durationMs > 0) {
      durationMs = rule.durationMs;
      break;
    }
  }

  TransitionCurve pickCurve(TransitionCurve? Function(TransitionRule) pick) {
    for (final rule in chain) {
      final curve = pick(rule);
      if (curve != null) return curve;
    }
    return mode == TransitionMode.smooth
        ? TransitionCurve.sCurve
        : TransitionCurve.linear;
  }

  return TransitionSpec(
    mode: mode,
    durationMs: durationMs,
    curveIn: pickCurve((r) => r.curveIn),
    curveOut: pickCurve((r) => r.curveOut),
  );
}

// ---------------------------------------------------------------------------
// Tempo math (canonical home; conductor.dart re-exports these).
// ---------------------------------------------------------------------------

/// Octave-folded tempo ratio `bpmB/bpmA`, folded into
/// `[1/sqrt(2), sqrt(2)]` so half/double-time tempos read as matched.
/// Unknown tempos (either `<= 0`) read as matched (1.0).
double foldedTempoRatio(int bpmA, int bpmB) {
  if (bpmA <= 0 || bpmB <= 0) return 1.0;
  var ratio = bpmB / bpmA;
  const lo = 0.7071067811865476; // 1/sqrt(2)
  const hi = 1.4142135623730951; // sqrt(2)
  while (ratio < lo) {
    ratio *= 2;
  }
  while (ratio > hi) {
    ratio /= 2;
  }
  return ratio;
}

/// Effective crossfade length in milliseconds for a nominal
/// [fadeSeconds] fade between tempos [bpmA] -> [bpmB].
///
/// Beat-matched (after octave folding) tempos keep the full fade;
/// maximally distant folded tempos halve it (long overlaps clash at
/// unrelated tempos). Unknown BPM keeps the full fade.
int smartFadeMs({required int fadeSeconds, int bpmA = 0, int bpmB = 0}) {
  if (fadeSeconds <= 0) return 0;
  final baseMs = fadeSeconds * 1000;
  if (bpmA <= 0 || bpmB <= 0) return baseMs;
  final ratio = foldedTempoRatio(bpmA, bpmB);
  final foldedOctaves = (math.log(ratio) / math.log(2)).abs(); // 0..0.5
  final closeness = (1.0 - foldedOctaves / 0.5).clamp(0.0, 1.0).toDouble();
  final factor = 0.5 + 0.5 * closeness; // matched 1.0 … distant 0.5
  return (baseMs * factor).round();
}

/// Relative tempo distance after octave folding: `|foldedRatio − 1|`
/// in `0..~0.414`. Unknown tempos read as 0 (matched), consistent
/// with [foldedTempoRatio]/[smartFadeMs].
double bpmDeviation(int bpmA, int bpmB) =>
    (foldedTempoRatio(bpmA, bpmB) - 1).abs();

/// Beat-aligned tempos: folded deviation within 4%.
bool bpmAligned(int bpmA, int bpmB) => bpmDeviation(bpmA, bpmB) <= 0.04;

/// Compatible tempos: folded deviation within 10% (aligned or not).
bool bpmCompatible(int bpmA, int bpmB) => bpmDeviation(bpmA, bpmB) <= 0.10;

// ---------------------------------------------------------------------------
// Tolerant JSON helpers
// ---------------------------------------------------------------------------

String? _nullableString(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int _asNonNegativeInt(Object? v) {
  final int parsed;
  if (v is int) {
    parsed = v;
  } else if (v is num) {
    parsed = v.round();
  } else if (v is String) {
    parsed = int.tryParse(v.trim()) ?? double.tryParse(v.trim())?.round() ?? 0;
  } else {
    parsed = 0;
  }
  return parsed < 0 ? 0 : parsed;
}
