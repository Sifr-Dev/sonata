import 'dart:math' show pow;

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/audio/conductor.dart'
    show clampPlayPauseFadeMs, kPlayPauseFadeOptionsMs;
import 'package:sonata/audio/sound_control.dart';
import 'package:sonata/ui/signal_path_sheet.dart';
import 'package:sonata/ui/sound_view.dart' show soundOverrideWithPreampDb;

void main() {
  group('preamp model', () {
    test('clampPreampDb bounds and NaN', () {
      expect(clampPreampDb(-20), -12);
      expect(clampPreampDb(20), 12);
      expect(clampPreampDb(0), 0);
      expect(clampPreampDb(double.nan), 0);
      // Non-finite input falls back to 0 (shared _clamp semantics).
      expect(clampPreampDb(double.infinity), 0);
    });

    test('preampGainFactor is 10^(dB/20)', () {
      expect(preampGainFactor(0), 1.0);
      expect(preampGainFactor(-6), closeTo(pow(10, -6 / 20), 1e-9));
      expect(preampGainFactor(6), closeTo(pow(10, 6 / 20), 1e-9));
      // Clamped input: +99 dB behaves as +12 dB.
      expect(preampGainFactor(99), closeTo(pow(10, 12 / 20), 1e-9));
    });

    test('SoundSettings JSON round-trips preamp (legacy ignores missing)', () {
      const s = SoundSettings(preampDb: -4.5, eqEnabled: true);
      final back = SoundSettings.fromJson(s.toJson());
      expect(back.preampDb, -4.5);
      expect(back, s.clamped());
      // Legacy payload without the key defaults to 0.
      expect(SoundSettings.fromJson(const {'volume': 0.5}).preampDb, 0);
      expect(const SoundSettings().isDefault, isTrue);
      expect(const SoundSettings(preampDb: -1).isDefault, isFalse);
    });

    test('overrides carry preamp and resolve over base', () {
      const base = SoundSettings(preampDb: -3, volume: 0.8);
      final resolved = resolveSound(base, const SoundOverrides(preampDb: 2));
      expect(resolved.preampDb, 2);
      expect(resolved.volume, 0.8);
      final merged = soundOverrideWithPreampDb(null, -5);
      expect(merged.preampDb, -5);
      expect(SoundOverrides.fromJson(merged.toJson()).preampDb, -5);
      expect(const SoundOverrides(preampDb: 99).clamped().preampDb, 12);
    });
  });

  group('play/pause fade prefs', () {
    test('options and clamp', () {
      expect(kPlayPauseFadeOptionsMs, containsAll([0, 150, 300, 600]));
      expect(clampPlayPauseFadeMs(-50), 0);
      expect(clampPlayPauseFadeMs(150), 150);
      expect(clampPlayPauseFadeMs(5000), 1000);
    });
  });

  group('signalPathRows wave-3 rows', () {
    test('preamp + fade rows appear with formatted values', () {
      final rows = signalPathRows(
        track: null,
        output: null,
        eqEnabled: false,
        loudnessEnabled: false,
        loudnessGainDb: 0,
        replayGainEnabled: true,
        crossfadeLabel: 'off',
        arabic: false,
        preampDb: -4.5,
        playPauseFadeMs: 300,
      );
      final byLabel = {for (final r in rows) r.label: r.value};
      expect(byLabel['Preamp'], '-4.5 dB');
      expect(byLabel['Play/pause fade'], '300 ms');
      // Defaults when the new params are omitted (old callers).
      final legacy = signalPathRows(
        track: null,
        output: null,
        eqEnabled: false,
        loudnessEnabled: false,
        loudnessGainDb: 0,
        replayGainEnabled: true,
        crossfadeLabel: 'off',
        arabic: false,
      );
      final legacyByLabel = {for (final r in legacy) r.label: r.value};
      expect(legacyByLabel['Preamp'], '+0.0 dB');
      expect(legacyByLabel['Play/pause fade'], 'Off');
    });
  });
}
