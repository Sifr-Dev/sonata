/// AutoEQ (EqualizerAPO / Peace) profile parsing and fitting onto a
/// fixed-band device EQ.
///
/// Android's `Equalizer` effect exposes fixed band center frequencies
/// — true parametric filters cannot run on it. What players do with
/// an AutoEQ profile on such hardware is approximate its frequency
/// response by sampling the profile's summed biquad magnitude at
/// each device band center and using those gains. This file parses
/// the APO text format and performs that fit, purely, so it is
/// unit-testable without a device.
///
/// Magnitude uses the RBJ audio-EQ-cookbook biquad coefficients at a
/// 48 kHz sample rate (AutoEQ profiles are authored/resampled
/// independently of playback rate; the magnitude curve in Hz is what
/// matters, and 48 kHz is the canonical evaluation rate).
library;

import 'dart:math';

/// One biquad filter from an AutoEQ profile.
class AutoEqFilter {
  const AutoEqFilter({
    required this.type,
    required this.freqHz,
    required this.q,
    required this.gainDb,
  });

  /// RBJ type token: `PK`, `HP`, `LP`, `LS`, `HS`.
  final String type;
  final double freqHz;
  final double q;
  final double gainDb;
}

/// A parsed AutoEQ profile: preamp (usually negative headroom) plus
/// the enabled filters.
class AutoEqProfile {
  const AutoEqProfile({required this.preampDb, required this.filters});

  final double preampDb;
  final List<AutoEqFilter> filters;
}

const Set<String> _filterTypes = {'PK', 'HP', 'LP', 'LS', 'HS'};

double? _numberAfter(List<String> tokens, String key) {
  final i = tokens.indexOf(key);
  if (i < 0 || i + 1 >= tokens.length) return null;
  return double.tryParse(tokens[i + 1]);
}

/// Parses EqualizerAPO text:
///
/// ```
/// Preamp: -6.5 dB
/// Filter 1: ON PK Fc 105 Hz Gain 4.5 dB Q 1.41
/// Filter 2: OFF PK Fc 3000 Hz Gain -2 dB Q 0.8
/// Filter 3: ON HP Fc 40 Hz Q 0.71
/// ```
///
/// `OFF` filters are skipped; lines without a recognized filter type
/// or frequency are skipped rather than failing the whole import.
/// Missing preamp defaults to 0.
AutoEqProfile parseAutoEq(String text) {
  var preampDb = 0.0;
  final filters = <AutoEqFilter>[];

  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;

    if (line.toLowerCase().startsWith('preamp:')) {
      final value = double.tryParse(
        line.substring('preamp:'.length).trim().split(' ').first,
      );
      if (value != null) preampDb = value;
      continue;
    }
    if (!line.toLowerCase().startsWith('filter')) continue;

    final tokens = line
        .replaceAll(':', ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.length < 3) continue;
    // tokens: [Filter, N, ON|OFF, TYPE, ...]
    if (tokens[2].toUpperCase() == 'OFF') continue;
    final type = tokens[3].toUpperCase();
    if (!_filterTypes.contains(type) || type.length < 2) {
      // Some exports put the type right after "Filter N:" without ON.
      if (!_filterTypes.contains(tokens[2].toUpperCase())) continue;
      // fallthrough handled below via index search
    }
    final typeIndex = tokens.indexWhere(
      (t) => _filterTypes.contains(t.toUpperCase()),
    );
    if (typeIndex < 0) continue;
    final freq = _numberAfter(tokens, 'Fc');
    if (freq == null || freq <= 0) continue;
    filters.add(
      AutoEqFilter(
        type: tokens[typeIndex].toUpperCase(),
        freqHz: freq,
        q: _numberAfter(tokens, 'Q') ?? 1.0,
        gainDb: _numberAfter(tokens, 'Gain') ?? 0.0,
      ),
    );
  }
  return AutoEqProfile(preampDb: preampDb, filters: filters);
}

/// RBJ biquad coefficients `(b0, b1, b2, a0, a1, a2)` for [filter]
/// at [sampleRate].
({double b0, double b1, double b2, double a0, double a1, double a2})
_biquadCoeffs(AutoEqFilter filter, double sampleRate) {
  final w0 = 2 * pi * filter.freqHz / sampleRate;
  final cosW = cos(w0);
  final sinW = sin(w0);
  final q = filter.q <= 0 ? 1.0 : filter.q;
  final alpha = sinW / (2 * q);
  final a = pow(10, filter.gainDb / 40).toDouble();

  return switch (filter.type) {
    'PK' => (
      b0: 1 + alpha * a,
      b1: -2 * cosW,
      b2: 1 - alpha * a,
      a0: 1 + alpha / a,
      a1: -2 * cosW,
      a2: 1 - alpha / a,
    ),
    'HP' => (
      b0: (1 + cosW) / 2,
      b1: -(1 + cosW),
      b2: (1 + cosW) / 2,
      a0: 1 + alpha,
      a1: -2 * cosW,
      a2: 1 - alpha,
    ),
    'LP' => (
      b0: (1 - cosW) / 2,
      b1: 1 - cosW,
      b2: (1 - cosW) / 2,
      a0: 1 + alpha,
      a1: -2 * cosW,
      a2: 1 - alpha,
    ),
    'LS' => (
      b0: a * ((a + 1) - (a - 1) * cosW + 2 * sqrt(a) * alpha),
      b1: 2 * a * ((a - 1) - (a + 1) * cosW),
      b2: a * ((a + 1) - (a - 1) * cosW - 2 * sqrt(a) * alpha),
      a0: (a + 1) + (a - 1) * cosW + 2 * sqrt(a) * alpha,
      a1: -2 * ((a - 1) + (a + 1) * cosW),
      a2: (a + 1) + (a - 1) * cosW - 2 * sqrt(a) * alpha,
    ),
    _ => (
      // HS (and anything unknown): high shelf.
      b0: a * ((a + 1) + (a - 1) * cosW + 2 * sqrt(a) * alpha),
      b1: -2 * a * ((a - 1) + (a + 1) * cosW),
      b2: a * ((a + 1) + (a - 1) * cosW - 2 * sqrt(a) * alpha),
      a0: (a + 1) - (a - 1) * cosW + 2 * sqrt(a) * alpha,
      a1: 2 * ((a - 1) - (a + 1) * cosW),
      a2: (a + 1) - (a - 1) * cosW - 2 * sqrt(a) * alpha,
    ),
  };
}

/// Summed magnitude response of [profile] at [freqHz], in decibels
/// (preamp excluded — it is headroom, not response).
double autoEqGainAt(AutoEqProfile profile, double freqHz) {
  if (freqHz <= 0) return 0;
  const sampleRate = 48000.0;
  final w = 2 * pi * freqHz / sampleRate;
  final cosW = cos(w);
  final sinW = sin(w);
  var totalDb = 0.0;
  for (final filter in profile.filters) {
    final c = _biquadCoeffs(filter, sampleRate);
    // |H(e^jw)|^2 via the standard DTFT magnitude quotient.
    final numRe = c.b0 + c.b1 * cosW + c.b2 * cos(2 * w);
    final numIm = -(c.b1 * sinW + c.b2 * sin(2 * w));
    final denRe = c.a0 + c.a1 * cosW + c.a2 * cos(2 * w);
    final denIm = -(c.a1 * sinW + c.a2 * sin(2 * w));
    final numMagSq = numRe * numRe + numIm * numIm;
    final denMagSq = denRe * denRe + denIm * denIm;
    if (denMagSq <= 0 || numMagSq <= 0) continue;
    totalDb += 10 * log(numMagSq / denMagSq) / ln10;
  }
  return totalDb;
}

/// Samples [profile]'s response at each of [bandFreqs] and clamps
/// every gain into `[minDb, maxDb]` (the device EQ's reported
/// range) — the approximation a fixed-band EQ can actually play.
List<double> fitAutoEqToBands(
  AutoEqProfile profile,
  List<double> bandFreqs, {
  double minDb = -15,
  double maxDb = 15,
}) {
  return [
    for (final freq in bandFreqs)
      autoEqGainAt(profile, freq).clamp(minDb, maxDb).toDouble(),
  ];
}
