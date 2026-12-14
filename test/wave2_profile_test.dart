import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/sonata_profile.dart';

void main() {
  const presets = <SonataProfile>[
    SonataProfile.brandPaper(),
    SonataProfile.brandMidnight(),
    SonataProfile.artworkExpressive(),
    SonataProfile.monochrome(),
    SonataProfile.fruitSalad(),
  ];

  group('presets', () {
    test('brandPaper reproduces the pre-profile defaults', () {
      const p = SonataProfile.brandPaper();
      expect(p.schemaVersion, 1);
      expect(p.mode, SonataColorMode.system);
      expect(p.seedSource, SonataSeedSource.artwork);
      expect(p.manualSeedArgb, isNull);
      expect(p.variant, 'tonalSpot');
      expect(p.contrastLevel, 0);
      expect(p.artworkScope, SonataArtworkScope.appWide);
      expect(p.amoled, isFalse);
      expect(p.shapePreset, SonataShapePreset.standard);
      expect(p.radiusMultiplier, 1);
      expect(p.typeScale, SonataTypeScale.standard);
      expect(p.font, SonataFont.system);
      expect(p.interfaceScale, 1);
      expect(p.density, SonataDensity.comfortable);
      expect(p, const SonataProfile());
    });

    test('brandMidnight is dark + AMOLED', () {
      const p = SonataProfile.brandMidnight();
      expect(p.mode, SonataColorMode.dark);
      expect(p.amoled, isTrue);
    });

    test('artworkExpressive is expressive + playerOnly', () {
      const p = SonataProfile.artworkExpressive();
      expect(p.variant, 'expressive');
      expect(p.artworkScope, SonataArtworkScope.playerOnly);
      expect(p.seedSource, SonataSeedSource.artwork);
    });

    test('variant presets carry their variant names', () {
      expect(const SonataProfile.monochrome().variant, 'monochrome');
      expect(const SonataProfile.fruitSalad().variant, 'fruitSalad');
    });

    test('every preset round-trips through JSON', () {
      for (final preset in presets) {
        expect(SonataProfile.fromJson(preset.toJson()), preset);
      }
    });

    test('toJson only holds enum names, numbers, bools and nulls', () {
      final withSeed = const SonataProfile(manualSeedArgb: 0xff336699).toJson();
      for (final json in [...presets.map((p) => p.toJson()), withSeed]) {
        for (final value in json.values) {
          expect(
            value == null || value is bool || value is num || value is String,
            isTrue,
            reason: 'unexpected JSON value: $value',
          );
        }
      }
      expect(withSeed['manualSeedArgb'], 0xff336699);
    });
  });

  group('fromJson tolerance', () {
    test('empty map yields the defaults', () {
      expect(SonataProfile.fromJson({}), const SonataProfile.brandPaper());
    });

    test('unknown enum strings fall back to defaults', () {
      final p = SonataProfile.fromJson({
        'mode': 'sepia',
        'seedSource': 'oracle',
        'variant': 'sparkle',
        'artworkScope': 'everywhere',
        'shapePreset': 'blobby',
        'typeScale': 'huge',
        'font': 'comic-sans',
        'density': 'airy',
      });
      expect(p, const SonataProfile.brandPaper());
    });

    test('wrong-typed values fall back to defaults', () {
      final p = SonataProfile.fromJson({
        'mode': 2,
        'amoled': 'yes',
        'contrastLevel': 'high',
        'manualSeedArgb': 'blue',
        'schemaVersion': 'one',
      });
      expect(p.mode, SonataColorMode.system);
      expect(p.amoled, isFalse);
      expect(p.contrastLevel, 0);
      expect(p.manualSeedArgb, isNull);
      expect(p.schemaVersion, 1);
    });

    test('numbers are clamped', () {
      final p = SonataProfile.fromJson({
        'contrastLevel': 9,
        'radiusMultiplier': 99,
        'interfaceScale': 42,
      });
      expect(p.contrastLevel, 1);
      expect(p.radiusMultiplier, 2);
      expect(p.interfaceScale, 1.2);

      final low = SonataProfile.fromJson({
        'contrastLevel': -9,
        'radiusMultiplier': 0,
        'interfaceScale': 0,
      });
      expect(low.contrastLevel, -1);
      expect(low.radiusMultiplier, 0.5);
      expect(low.interfaceScale, 0.9);
    });

    test('int JSON numbers are accepted for double fields', () {
      final p = SonataProfile.fromJson({
        'contrastLevel': 1,
        'radiusMultiplier': 2,
      });
      expect(p.contrastLevel, 1.0);
      expect(p.radiusMultiplier, 2.0);
    });

    test('manualSeedArgb is masked to 32 bits', () {
      final p = SonataProfile.fromJson({'manualSeedArgb': 0x1ff336699});
      expect(p.manualSeedArgb, 0xff336699);
    });
  });

  group('constructor clamping', () {
    test('out-of-range numbers clamp, unknown variant falls back', () {
      const p = SonataProfile(
        contrastLevel: -5,
        radiusMultiplier: 7,
        interfaceScale: 0.1,
        variant: 'nope',
      );
      expect(p.contrastLevel, -1);
      expect(p.radiusMultiplier, 2);
      expect(p.interfaceScale, 0.9);
      expect(p.variant, 'tonalSpot');
    });
  });

  group('copyWith and equality', () {
    test('copyWith() is equal and hashes equal', () {
      const p = SonataProfile.brandPaper();
      expect(p.copyWith(), p);
      expect(p.copyWith().hashCode, p.hashCode);
    });

    test('copyWith changes one field at a time', () {
      const p = SonataProfile.brandPaper();
      final changed = p.copyWith(amoled: true, contrastLevel: 0.5);
      expect(changed.amoled, isTrue);
      expect(changed.contrastLevel, 0.5);
      expect(changed.variant, p.variant);
      expect(changed, isNot(p));
    });

    test('manualSeedArgb can be set and cleared', () {
      const p = SonataProfile.brandPaper();
      final seeded = p.copyWith(manualSeedArgb: 0xff000000);
      expect(seeded.manualSeedArgb, 0xff000000);
      expect(seeded.copyWith().manualSeedArgb, 0xff000000);
      expect(seeded.copyWith(manualSeedArgb: null).manualSeedArgb, isNull);
    });

    test('distinct presets are not equal', () {
      for (var i = 0; i < presets.length; i++) {
        for (var j = i + 1; j < presets.length; j++) {
          expect(presets[i], isNot(presets[j]));
        }
      }
    });
  });

  group('legacy migration', () {
    test('empty map yields brandPaper defaults', () {
      expect(profileFromLegacy({}), const SonataProfile.brandPaper());
    });

    test('every theme int maps to its mode', () {
      expect(profileFromLegacy({'theme': 0}).mode, SonataColorMode.system);
      expect(profileFromLegacy({'theme': 1}).mode, SonataColorMode.light);
      expect(profileFromLegacy({'theme': 2}).mode, SonataColorMode.dark);
      // Out of range / mistyped fall back to the old default (system).
      expect(profileFromLegacy({'theme': 3}).mode, SonataColorMode.system);
      expect(profileFromLegacy({'theme': -1}).mode, SonataColorMode.system);
      expect(profileFromLegacy({'theme': 'dark'}).mode, SonataColorMode.system);
    });

    test('black maps to amoled', () {
      expect(profileFromLegacy({'black': true}).amoled, isTrue);
      expect(profileFromLegacy({'black': false}).amoled, isFalse);
      expect(profileFromLegacy({'black': 'yes'}).amoled, isFalse);
    });

    test('dynamicColor maps to artwork scope and seed source', () {
      final on = profileFromLegacy({'dynamicColor': true});
      expect(on.artworkScope, SonataArtworkScope.appWide);
      expect(on.seedSource, SonataSeedSource.artwork);

      final off = profileFromLegacy({'dynamicColor': false});
      expect(off.artworkScope, SonataArtworkScope.off);
      expect(off.seedSource, SonataSeedSource.brand);
    });

    test('all theme x black x dynamicColor combinations', () {
      const modes = [
        SonataColorMode.system,
        SonataColorMode.light,
        SonataColorMode.dark,
      ];
      for (var theme = 0; theme < 3; theme++) {
        for (final black in [true, false]) {
          for (final dynamicColor in [true, false]) {
            final p = profileFromLegacy({
              'theme': theme,
              'black': black,
              'dynamicColor': dynamicColor,
            });
            expect(p.mode, modes[theme], reason: 'theme=$theme');
            expect(p.amoled, black);
            expect(
              p.artworkScope,
              dynamicColor
                  ? SonataArtworkScope.appWide
                  : SonataArtworkScope.off,
            );
            expect(
              p.seedSource,
              dynamicColor ? SonataSeedSource.artwork : SonataSeedSource.brand,
            );
            // Untouched fields keep the brandPaper defaults.
            expect(p.variant, 'tonalSpot');
            expect(p.contrastLevel, 0);
            expect(p.shapePreset, SonataShapePreset.standard);
          }
        }
      }
    });
  });
}
