// Wave 8 Sound screen wiring: pure slider<->model mapping helpers used
// by lib/ui/player.dart's Sound screen (loudness mB<->dB display, band
// gains display mapping onto device bands, band edit, and the sparse
// per-track override patches). Widget wiring (conductor calls, preset
// dialogs, long-press delete) is covered by `flutter analyze` plus
// manual smoke — Conductor needs a live engine, so no widget tests here.

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/audio/eq_presets.dart';
import 'package:sonata/audio/sound_control.dart';
import 'package:sonata/ui/player.dart';

void main() {
  group('loudness mB <-> dB display mapping', () {
    test('millibels display as dB (100 mb = 1 dB), clamped 0..10', () {
      expect(soundLoudnessDb(0), 0);
      expect(soundLoudnessDb(250), 2.5);
      expect(soundLoudnessDb(1000), 10);
      expect(soundLoudnessDb(-500), 0);
      expect(soundLoudnessDb(5000), 10);
      expect(soundLoudnessDb(double.nan), 0);
      expect(soundLoudnessDb(double.infinity), 10);
    });

    test('dB display stores as millibels; negative (legacy) clamps to 0', () {
      expect(soundLoudnessMb(0), 0);
      expect(soundLoudnessMb(2.5), 250);
      expect(soundLoudnessMb(10), 1000);
      // The legacy Sound screen allowed -6..12 dB; SoundSettings cannot
      // represent negative loudness, so it clamps to 0 (enhancer off).
      expect(soundLoudnessMb(-6), 0);
      expect(soundLoudnessMb(12), 1000);
      expect(soundLoudnessMb(double.nan), 0);
      expect(soundLoudnessMb(double.infinity), 1000);
    });

    test('round-trip mB -> dB -> mB is stable across the range', () {
      for (final mb in <double>[0, 100, 375, 999, 1000]) {
        expect(soundLoudnessMb(soundLoudnessDb(mb)), mb);
      }
    });
  });

  group('band gains display mapping', () {
    const freqs = <double>[31, 100, 1000, 16000];

    test('10-band Rock preset maps onto 4 device bands (gainsForPreset)', () {
      final rock = eqPresets.firstWhere((p) => p.name == 'Rock');
      final display = soundBandGainsForDisplay(
        storedGainsDb: rock.gains,
        liveGainsDb: const [9, 9, 9, 9],
        bandFrequenciesHz: freqs,
        minDb: -15,
        maxDb: 15,
      );
      expect(display, hasLength(4));
      expect(display.first, 5); // 31 Hz -> first canonical band
      expect(display.last, 5); // 16 kHz -> last canonical band
      expect(display, [5.0, 3.0, -1.0, 5.0]);
    });

    test('device-length stored gains apply 1:1, clamped to device range', () {
      expect(
        soundBandGainsForDisplay(
          storedGainsDb: const [20, -20, 3],
          liveGainsDb: const [1, 1, 1],
          bandFrequenciesHz: const [100, 1000, 8000],
          minDb: -12,
          maxDb: 12,
        ),
        [12.0, -12.0, 3.0],
      );
    });

    test('null stored gains fall back to live device gains', () {
      expect(
        soundBandGainsForDisplay(
          storedGainsDb: null,
          liveGainsDb: const [1, 2],
          bandFrequenciesHz: const [100, 1000],
          minDb: -15,
          maxDb: 15,
        ),
        [1.0, 2.0],
      );
      // A live list of a different length maps proportionally.
      expect(
        soundBandGainsForDisplay(
          storedGainsDb: null,
          liveGainsDb: const [1, 2, 3, 4],
          bandFrequenciesHz: const [100, 1000],
          minDb: -15,
          maxDb: 15,
        ),
        [1.0, 3.0],
      );
    });

    test('nothing stored and nothing live displays zeros', () {
      expect(
        soundBandGainsForDisplay(
          storedGainsDb: null,
          liveGainsDb: null,
          bandFrequenciesHz: freqs,
          minDb: -15,
          maxDb: 15,
        ),
        [0.0, 0.0, 0.0, 0.0],
      );
      expect(
        soundBandGainsForDisplay(
          storedGainsDb: const [],
          liveGainsDb: const [],
          bandFrequenciesHz: const [],
          minDb: -15,
          maxDb: 15,
        ),
        isEmpty,
      );
    });
  });

  group('band gains edit', () {
    test('replaces one band, clamped; other bands keep device length', () {
      expect(
        soundBandGainsWithBand(const [0, 0, 0], 1, 99, minDb: -15, maxDb: 15),
        [0.0, 15.0, 0.0],
      );
      expect(
        soundBandGainsWithBand(
          const [1, 2],
          0,
          double.nan,
          minDb: -15,
          maxDb: 15,
        ),
        [0.0, 2.0],
      );
    });

    test('out-of-range index and empty display return a copy unchanged', () {
      final source = [7.0, -7.0];
      final edited = soundBandGainsWithBand(
        source,
        5,
        3,
        minDb: -15,
        maxDb: 15,
      );
      expect(edited, [7.0, -7]);
      expect(identical(edited, source), isFalse);
      expect(
        soundBandGainsWithBand(const [], 0, 3, minDb: -15, maxDb: 15),
        isEmpty,
      );
    });
  });

  group('sparse per-track override patches', () {
    test('patching from no override sets only that field', () {
      final o = soundOverrideWithSpeed(null, 1.5);
      expect(o.speed, 1.5);
      expect(o.pitch, isNull);
      expect(o.eqEnabled, isNull);
      expect(o.bandGainsDb, isNull);
      expect(o.loudnessMb, isNull);
      expect(o.skipSilence, isNull);
      expect(o.isEmpty, isFalse);
      // Unset fields fall through to the global profile.
      final eff = o.effective(SoundSettings(pitch: 0.9, speed: 1));
      expect(eff.speed, 1.5);
      expect(eff.pitch, 0.9);
    });

    test('patching preserves previously set fields, others stay unset', () {
      final base = SoundOverrides(speed: 1.5, skipSilence: true);
      final patched = soundOverrideWithPitch(base, 0.8);
      expect(
        patched,
        SoundOverrides(speed: 1.5, skipSilence: true, pitch: 0.8),
      );
      expect(patched.loudnessMb, isNull);
      expect(patched.eqEnabled, isNull);
      expect(patched.bandGainsDb, isNull);
    });

    test('eq, loudness, skip and band patches are equally sparse', () {
      final withEq = soundOverrideWithEqEnabled(null, true);
      expect(withEq.eqEnabled, isTrue);
      expect(withEq.isEmpty, isFalse);

      final withLoud = soundOverrideWithLoudnessMb(withEq, 250);
      expect(withLoud.loudnessMb, 250);
      expect(withLoud.eqEnabled, isTrue);

      final withSkip = soundOverrideWithSkipSilence(withLoud, false);
      expect(withSkip.skipSilence, isFalse);
      expect(withSkip.loudnessMb, 250);

      final withBands = soundOverrideWithBandGains(withSkip, const [1, 2]);
      expect(withBands.bandGainsDb, [1.0, 2.0]);
      expect(withBands.eqEnabled, isTrue);
      expect(withBands.speed, isNull);
    });

    test('an empty band patch is a no-op (stored bands preserved)', () {
      final base = SoundOverrides(bandGainsDb: const [3]);
      expect(soundOverrideWithBandGains(base, const []), base);
    });
  });
}
