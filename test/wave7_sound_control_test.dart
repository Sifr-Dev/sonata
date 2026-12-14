// Wave 7 Sound Control: pure model (merge resolution, JSON round-trips,
// clamping), preset CRUD helpers, band mapping, and SoundStore
// persistence over mock prefs. Conductor's engine apply cannot be
// instantiated here (its constructor builds a live AudioPlayer), so the
// conductor wiring is covered by static analysis.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/audio/sound_control.dart';

SoundSettings _global() => SoundSettings(
  eqEnabled: true,
  bandGainsDb: const [1, 2, 3],
  loudnessMb: 250,
  speed: 1.25,
  pitch: 0.9,
  volume: 0.8,
  skipSilence: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('defaults mirror current global engine behavior', () {
    test('neutral profile', () {
      final s = SoundSettings.defaults();
      expect(s.eqEnabled, isFalse);
      expect(s.bandGainsDb, isNull);
      expect(s.loudnessMb, 0);
      expect(s.speed, 1);
      expect(s.pitch, 1);
      expect(s.volume, 1);
      expect(s.skipSilence, isFalse);
    });
  });

  group('resolveSound merge table', () {
    test('global only (no per-item) returns the global profile', () {
      final g = _global();
      expect(resolveSound(global: g), g);
      expect(g.resolveWith(null), g);
    });

    test('empty override equals global on every field', () {
      final g = _global();
      expect(resolveSound(global: g, perItem: SoundOverrides()), g);
      expect(SoundOverrides.empty().isEmpty, isTrue);
    });

    test('each set override field wins, unset fields fall through', () {
      final g = _global();
      final cases = <(SoundOverrides, SoundSettings Function(SoundSettings))>[
        (SoundOverrides(eqEnabled: false), (s) => s.copyWith(eqEnabled: false)),
        (
          SoundOverrides(bandGainsDb: const [9, 9]),
          (s) => s.copyWith(bandGainsDb: const [9, 9]),
        ),
        (SoundOverrides(loudnessMb: 500), (s) => s.copyWith(loudnessMb: 500)),
        (SoundOverrides(speed: 2), (s) => s.copyWith(speed: 2)),
        (SoundOverrides(pitch: 1.5), (s) => s.copyWith(pitch: 1.5)),
        (SoundOverrides(volume: 0.3), (s) => s.copyWith(volume: 0.3)),
        (
          SoundOverrides(skipSilence: false),
          (s) => s.copyWith(skipSilence: false),
        ),
      ];
      for (final (override, mutate) in cases) {
        expect(resolveSound(global: g, perItem: override), mutate(g));
        expect(override.effective(g), mutate(g));
        expect(g.resolveWith(override), mutate(g));
      }
    });

    test('all-fields override replaces the global profile', () {
      final g = _global();
      final item = SoundOverrides(
        eqEnabled: false,
        bandGainsDb: const [0, 0],
        loudnessMb: 0,
        speed: 0.5,
        pitch: 2,
        volume: 0.1,
        skipSilence: false,
      );
      expect(
        resolveSound(global: g, perItem: item),
        SoundSettings(
          eqEnabled: false,
          bandGainsDb: const [0, 0],
          loudnessMb: 0,
          speed: 0.5,
          pitch: 2,
          volume: 0.1,
        ),
      );
    });

    test('null band gains on the global side stay null unless overridden', () {
      final g = SoundSettings(speed: 1.5);
      expect(resolveSound(global: g).bandGainsDb, isNull);
      expect(
        resolveSound(global: g, perItem: SoundOverrides(speed: 2)).bandGainsDb,
        isNull,
      );
      expect(
        resolveSound(
          global: g,
          perItem: SoundOverrides(bandGainsDb: const [4]),
        ).bandGainsDb,
        [4.0],
      );
    });

    test('merge patches only the other override\'s set fields', () {
      final base = SoundOverrides(speed: 1.5, volume: 0.5);
      final patched = base.merge(SoundOverrides(volume: 0.9, pitch: 1.2));
      expect(patched, SoundOverrides(speed: 1.5, volume: 0.9, pitch: 1.2));
      expect(patched.isEmpty, isFalse);
    });
  });

  group('clamping', () {
    test('constructor bounds every numeric field', () {
      final low = SoundSettings(
        loudnessMb: -5,
        speed: 0.1,
        pitch: 0.1,
        volume: -1,
      );
      expect(low.loudnessMb, 0);
      expect(low.speed, 0.25);
      expect(low.pitch, 0.5);
      expect(low.volume, 0);

      final high = SoundSettings(
        loudnessMb: 5000,
        speed: 99,
        pitch: 99,
        volume: 2,
      );
      expect(high.loudnessMb, 1000);
      expect(high.speed, 3);
      expect(high.pitch, 2);
      expect(high.volume, 1);
    });

    test('NaN falls back per-field and infinities clamp to bounds', () {
      final nan = SoundSettings(
        loudnessMb: double.nan,
        speed: double.nan,
        pitch: double.nan,
        volume: double.nan,
      );
      expect(nan.loudnessMb, 0);
      expect(nan.speed, 1);
      expect(nan.pitch, 1);
      expect(nan.volume, 1);

      final inf = SoundSettings(
        loudnessMb: double.infinity,
        speed: double.infinity,
        pitch: double.negativeInfinity,
        volume: double.infinity,
      );
      expect(inf.loudnessMb, 1000);
      expect(inf.speed, 3);
      expect(inf.pitch, 0.5);
      expect(inf.volume, 1);
    });

    test('band gains sanitize NaN/infinity and clamp; empty means unset', () {
      final s = SoundSettings(
        bandGainsDb: [double.nan, 100, double.negativeInfinity, 3],
      );
      expect(s.bandGainsDb, [0.0, 24.0, -24.0, 3.0]);
      expect(SoundSettings(bandGainsDb: const []).bandGainsDb, isNull);
      expect(SoundOverrides(bandGainsDb: const []).bandGainsDb, isNull);
      expect(SoundOverrides(bandGainsDb: const []).isEmpty, isTrue);
    });

    test('overrides clamp at construction and on JSON parse', () {
      final o = SoundOverrides(speed: 99, pitch: -3, volume: 7, loudnessMb: -1);
      expect(o.speed, 3);
      expect(o.pitch, 0.5);
      expect(o.volume, 1);
      expect(o.loudnessMb, 0);

      final fromJson = SoundOverrides.fromJson({
        'speed': 99,
        'pitch': 'high',
        'vol': 0.4,
      });
      expect(fromJson.speed, 3);
      expect(fromJson.pitch, isNull);
      expect(fromJson.volume, 0.4);
    });
  });

  group('JSON round-trips', () {
    test('settings with and without bands', () {
      final withBands = _global();
      expect(
        SoundSettings.fromJson(
          jsonDecode(jsonEncode(withBands.toJson())) as Map<String, dynamic>,
        ),
        withBands,
      );
      final noBands = SoundSettings(speed: 1.5, skipSilence: true);
      final decoded = SoundSettings.fromJson(
        jsonDecode(jsonEncode(noBands.toJson())) as Map<String, dynamic>,
      );
      expect(decoded, noBands);
      expect(decoded.bandGainsDb, isNull);
    });

    test('sparse overrides omit unset fields and round-trip', () {
      final o = SoundOverrides(speed: 1.75, skipSilence: true);
      final json = o.toJson();
      expect(json.keys, containsAll(['speed', 'skip']));
      expect(json.containsKey('pitch'), isFalse);
      expect(json.containsKey('bands'), isFalse);
      expect(json.containsKey('eq'), isFalse);
      expect(
        SoundOverrides.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
        ),
        o,
      );
    });

    test('settings JSON is tolerant of missing and wrong-typed fields', () {
      final s = SoundSettings.fromJson({
        'speed': 'fast',
        'pitch': 1.4,
        'bands': 'nope',
        'eq': 1,
        'vol': 2,
      });
      expect(s.speed, 1);
      expect(s.pitch, 1.4);
      expect(s.bandGainsDb, isNull);
      expect(s.eqEnabled, isFalse);
      expect(s.volume, 1);
    });

    test('preset round-trips', () {
      final preset = SoundPreset(
        'Driving',
        SoundSettings(speed: 1.1, volume: 0.9, loudnessMb: 100),
      );
      final decoded = SoundPreset.fromJson(
        jsonDecode(jsonEncode(preset.toJson())) as Map<String, dynamic>,
      );
      expect(decoded, preset);
    });

    test('items map round-trips; empty overrides are dropped', () {
      final items = {
        'content://a': SoundOverrides(speed: 2),
        'youtube:x': SoundOverrides(bandGainsDb: const [5, -5], pitch: 0.8),
        'content://empty': SoundOverrides(),
      };
      final decoded = decodeSoundItems(encodeSoundItems(items));
      expect(decoded.length, 2);
      expect(decoded['content://a'], SoundOverrides(speed: 2));
      expect(
        decoded['youtube:x'],
        SoundOverrides(bandGainsDb: const [5, -5], pitch: 0.8),
      );
      expect(decoded.containsKey('content://empty'), isFalse);
    });

    test('corrupt encodings decode to defaults/empty', () {
      expect(decodeSoundSettings(null), SoundSettings.defaults());
      expect(decodeSoundSettings(''), SoundSettings.defaults());
      expect(decodeSoundSettings('{nope'), SoundSettings.defaults());
      expect(decodeSoundSettings('[1,2]'), SoundSettings.defaults());
      expect(decodeSoundItems(null), isEmpty);
      expect(decodeSoundItems('{nope'), isEmpty);
      expect(decodeSoundItems('[1]'), isEmpty);
      expect(decodeSoundPresets(null), isEmpty);
      expect(decodeSoundPresets('{"a":1}'), isEmpty);
    });

    test('preset list decode skips malformed entries and empty names', () {
      final raw = jsonEncode([
        {
          'name': 'Ok',
          'settings': {'speed': 1.5},
        },
        {'name': '  ', 'settings': {}},
        42,
        {'settings': {}},
        {
          'name': 'Bands',
          'settings': {
            'bands': [1, 'x', 3],
          },
        },
      ]);
      final presets = decodeSoundPresets(raw);
      expect(presets.map((p) => p.name), ['Ok', 'Bands']);
      expect(presets.first.settings.speed, 1.5);
      expect(presets.last.settings.bandGainsDb, [1.0, 0.0, 3.0]);
    });
  });

  group('preset CRUD helpers', () {
    final a = SoundPreset('Rock', SoundSettings(speed: 1.2));
    final b = SoundPreset('Calm', SoundSettings(volume: 0.5));

    test('upsert inserts and replaces case-insensitively', () {
      var presets = upsertSoundPreset(const [], a);
      presets = upsertSoundPreset(presets, b);
      expect(presets, [a, b]);
      final replacement = SoundPreset('rock', SoundSettings(speed: 2));
      presets = upsertSoundPreset(presets, replacement);
      expect(presets.length, 2);
      expect(findSoundPreset(presets, 'ROCK'), replacement);
      expect(findSoundPreset(presets, 'missing'), isNull);
    });

    test('remove is case-insensitive and keeps the rest', () {
      expect(removeSoundPreset([a, b], 'CALM'), [a]);
      expect(removeSoundPreset([a, b], 'missing'), [a, b]);
    });

    test('validateSoundPresetName cleans and rejects bad names', () {
      expect(validateSoundPresetName('  My Preset  '), 'My Preset');
      expect(validateSoundPresetName('a\tb'), 'ab');
      expect(() => validateSoundPresetName('   '), throwsArgumentError);
      expect(
        () => validateSoundPresetName('x' * (maxSoundPresetNameLength + 1)),
        throwsArgumentError,
      );
    });
  });

  group('mapBandGainsDb', () {
    test('same-length gains apply 1:1 clamped to the device range', () {
      expect(
        mapBandGainsDb([20, -20, 3], [100, 1000, 8000], minDb: -12, maxDb: 12),
        [12.0, -12.0, 3.0],
      );
    });

    test('10 canonical gains map by nearest log band', () {
      // 62 Hz device band -> canonical 62 Hz (index 1, gain 4);
      // 8000 Hz device band -> canonical 8000 Hz (index 8, gain 7).
      final gains = <double>[9, 4, 0, 0, 0, 0, 0, 0, 7, 0];
      expect(mapBandGainsDb(gains, [62, 8000], minDb: -15, maxDb: 15), [
        4.0,
        7.0,
      ]);
    });

    test('other lengths map proportionally; empty inputs stay empty', () {
      expect(
        mapBandGainsDb([1.0, 2], [100, 200, 400, 800], minDb: -15, maxDb: 15),
        [1.0, 2.0, 2.0, 2.0],
      );
      expect(mapBandGainsDb(const [], [100], minDb: -1, maxDb: 1), isEmpty);
      expect(mapBandGainsDb([1], const [], minDb: -1, maxDb: 1), isEmpty);
    });
  });

  group('effectiveGainFor', () {
    test('ReplayGain × volume clamped to 0..1', () {
      final s = SoundSettings(volume: 0.5);
      expect(effectiveGainFor(1.5, s), 0.75);
      expect(effectiveGainFor(2, SoundSettings()), 1);
      expect(effectiveGainFor(0.5, SoundSettings(volume: 0)), 0);
      expect(effectiveGainFor(double.nan, s), 0.5);
    });
  });

  group('SoundStore over an in-memory prefs map', () {
    late Map<String, String> backing;
    late SoundStore store;

    setUp(() {
      backing = {};
      store = SoundStore(
        read: (key) => backing[key],
        write: (key, value) async {
          backing[key] = value;
        },
        remove: (key) async {
          backing.remove(key);
        },
      );
    });

    test(
      'global absent -> defaults and hasGlobal false; save flips both',
      () async {
        expect(store.hasGlobal, isFalse);
        expect(store.loadGlobal(), SoundSettings.defaults());
        final g = _global();
        await store.saveGlobal(g);
        expect(backing.keys, contains(SoundStore.globalKey));
        expect(store.hasGlobal, isTrue);
        expect(store.loadGlobal(), g);
      },
    );

    test('items and presets round-trip through the store', () async {
      await store.saveItems({'t1': SoundOverrides(pitch: 1.3)});
      expect(store.loadItems(), {'t1': SoundOverrides(pitch: 1.3)});

      final p1 = SoundPreset('One', SoundSettings(speed: 1.1));
      final p2 = SoundPreset('Two', SoundSettings(volume: 0.2));
      expect(await store.savePreset(p1), [p1]);
      expect(await store.savePreset(p2), [p1, p2]);
      expect(store.loadPresets(), [p1, p2]);
      expect(await store.deletePreset('one'), [p2]);
      expect(
        backing.keys,
        containsAll([SoundStore.itemsKey, SoundStore.presetsKey]),
      );
    });
  });

  group('SoundStore over mock SharedPreferences', () {
    test('persists under the versioned keys', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final store = SoundStore(
        read: (key) => prefs.getString(key),
        write: (key, value) async {
          await prefs.setString(key, value);
        },
        remove: (key) async {
          await prefs.remove(key);
        },
      );

      expect(store.hasGlobal, isFalse);
      await store.saveGlobal(SoundSettings(speed: 1.4));
      await store.saveItems({'track-1': SoundOverrides(volume: 0.6)});
      await store.savePresets([
        SoundPreset('Night', SoundSettings(skipSilence: true)),
      ]);

      expect(prefs.getString('sound.global.v1'), isNotNull);
      expect(prefs.getString('sound.items.v1'), isNotNull);
      expect(prefs.getString('sound.presets.v1'), isNotNull);
      expect(store.loadGlobal().speed, 1.4);
      expect(store.loadItems()['track-1']?.volume, 0.6);
      expect(store.loadPresets().single.name, 'Night');
      expect(store.loadPresets().single.settings.skipSilence, isTrue);
    });
  });
}
