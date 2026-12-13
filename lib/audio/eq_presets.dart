/// Ten-band EQ presets (gains in dB at canonical 31 Hz–16 kHz bands),
/// mapped onto whatever bands the device equalizer actually exposes.
typedef EqPreset = ({String name, List<double> gains});

const eqPresets = <EqPreset>[
  (name: 'Flat', gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  (name: 'Rock', gains: [5, 4, 3, 1, -1, -1, 1, 3, 4, 5]),
  (name: 'Pop', gains: [-1, 2, 4, 5, 5, 4, 2, 1, 2, 2]),
  (name: 'Hip-Hop', gains: [6, 8, 4, 1, -1, -1, 1, 1, 3, 4]),
  (name: 'Jazz', gains: [3, 2, 1, 2, -1, -1, 0, 2, 3, 4]),
  (name: 'Classical', gains: [4, 3, 2, 1, -1, -1, 0, 2, 4, 4]),
  (name: 'Electronic', gains: [5, 6, 2, 0, -1, 1, 0, 2, 6, 7]),
  (name: 'Bass boost', gains: [7, 9, 6, 3, 0, 0, 0, 0, 0, 0]),
  (name: 'Treble boost', gains: [0, 0, 0, 0, 0, 1, 3, 6, 8, 9]),
  (name: 'Vocal', gains: [-3, -2, -1, 2, 5, 6, 5, 3, 1, 0]),
];

const _canonical = <double>[
  31,
  62,
  125,
  250,
  500,
  1000,
  2000,
  4000,
  8000,
  16000,
];

/// Maps a preset onto device band center frequencies (nearest log band),
/// clamped to the equalizer's own gain range.
List<double> gainsForPreset(
  EqPreset preset,
  List<double> bandFrequencies, {
  required double minDb,
  required double maxDb,
}) {
  return [
    for (final freq in bandFrequencies)
      () {
        var best = 0;
        var bestDist = double.infinity;
        for (var i = 0; i < _canonical.length; i++) {
          final dist = (freq / _canonical[i]).abs();
          final logDist = dist >= 1 ? dist : 1 / dist;
          if (logDist < bestDist) {
            bestDist = logDist;
            best = i;
          }
        }
        return preset.gains[best].clamp(minDb, maxDb).toDouble();
      }(),
  ];
}
