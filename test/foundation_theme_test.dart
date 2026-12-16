// Stock import pinned by docs/DESIGN.md; see sonata_theme.dart header note.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/theme/sonata_theme.dart';
import 'package:sonata/core/profile/sonata_profile.dart';

void main() {
  const seed = Color(0xFF673AB7);

  group('SonataProfile presets', () {
    test('every preset round-trips through flat dotted JSON', () {
      for (final preset in SonataProfile.presets) {
        final restored = SonataProfile.fromJson(preset.toJson());
        expect(restored, preset, reason: preset.toString());
        expect(restored.hashCode, preset.hashCode);
      }
    });

    test('brandPaper is today\'s stock template look', () {
      final p = SonataProfile.brandPaper;
      expect(p.color.mode, SonataColorMode.system);
      expect(p.color.seedSource, SonataSeedSource.brand);
      expect(p.color.manualSeedArgb, 0xFF673AB7);
      expect(p.color.variant, 'tonalSpot');
      expect(p.color.contrastLevel, 0);
      expect(p.color.amoled, isFalse);
      expect(p.shape.preset, SonataShapePreset.standard);
      expect(p.type.scale, SonataTypeScale.standard);
      expect(p.density, SonataDensity.comfortable);
      expect(p.layout.nowPlaying, SonataNowPlayingLayout.oneHanded);
    });

    test('preset() lookup returns each named preset, unknown → brandPaper', () {
      expect(
        SonataProfile.preset('brandMidnight'),
        SonataProfile.brandMidnight,
      );
      expect(
        SonataProfile.preset('artworkExpressive'),
        SonataProfile.artworkExpressive,
      );
      expect(SonataProfile.preset('monochrome'), SonataProfile.monochrome);
      expect(SonataProfile.preset('fruitSalad'), SonataProfile.fruitSalad);
      expect(SonataProfile.preset('nope'), SonataProfile.brandPaper);
      expect(
        SonataProfile.presets
            .singleWhere((p) => p == SonataProfile.brandMidnight)
            .color
            .amoled,
        isTrue,
      );
    });

    test('toJson is flat dotted scalar-only (gestures.* included)', () {
      final json = SonataProfile.brandMidnight.toJson();
      expect(json['color.mode'], 'dark');
      expect(json['color.amoled'], isTrue);
      expect(json['layout.nowPlaying'], 'immersive');
      expect(json['gestures.swipeLeft'], 'nextTrack');
      for (final entry in json.entries) {
        expect(
          entry.value == null ||
              entry.value is String ||
              entry.value is num ||
              entry.value is bool,
          isTrue,
          reason: '${entry.key} must be a JSON scalar, got ${entry.value}',
        );
      }
    });
  });

  group('SonataProfile tolerant parsing', () {
    test('unknown variant → tonalSpot; all 9 valid names survive', () {
      expect(
        SonataProfile.fromJson(<String, dynamic>{'color.variant': 'bogus'})
            .color
            .variant,
        'tonalSpot',
      );
      expect(normalizeSonataVariant(null), 'tonalSpot');
      expect(normalizeSonataVariant(''), 'tonalSpot');
      expect(normalizeSonataVariant(42), 'tonalSpot');
      for (final name in DynamicSchemeVariant.values.map((v) => v.name)) {
        expect(
          SonataProfile.fromJson(<String, dynamic>{'color.variant': name})
              .color
              .variant,
          name,
        );
      }
      // The pure-Dart name set must stay in sync with the real enum.
      expect(
        kSonataVariantNames,
        DynamicSchemeVariant.values.map((v) => v.name).toSet(),
      );
    });

    test('numbers clamp to documented ranges', () {
      final high = SonataProfile.fromJson(<String, dynamic>{
        'color.contrastLevel': 5,
        'shape.radiusMultiplier': 10,
        'type.interfaceScale': 2,
        'animation.motionScale': 2,
        'layout.gridExtent': 1000,
      });
      expect(high.color.contrastLevel, 1);
      expect(high.shape.radiusMultiplier, 2);
      expect(high.type.interfaceScale, 1.2);
      expect(high.animation.motionScale, 1);
      expect(high.layout.gridExtent, 220);

      final low = SonataProfile.fromJson(<String, dynamic>{
        'color.contrastLevel': -5,
        'shape.radiusMultiplier': 0,
        'type.interfaceScale': 0.5,
        'animation.motionScale': -1,
        'layout.gridExtent': 10,
      });
      expect(low.color.contrastLevel, -1);
      expect(low.shape.radiusMultiplier, 0.5);
      expect(low.type.interfaceScale, 0.9);
      expect(low.animation.motionScale, 0);
      expect(low.layout.gridExtent, 120);
    });

    test('NaN numbers fall back to field defaults', () {
      final p = SonataProfile.fromJson(<String, dynamic>{
        'color.contrastLevel': double.nan,
        'shape.radiusMultiplier': double.nan,
        'type.interfaceScale': double.nan,
        'animation.motionScale': double.nan,
        'layout.gridExtent': double.nan,
      });
      expect(p.color.contrastLevel, 0);
      expect(p.shape.radiusMultiplier, 1);
      expect(p.type.interfaceScale, 1);
      expect(p.animation.motionScale, 1);
      expect(p.layout.gridExtent, 160);
      expect(p.normalized(), p);
    });

    test('flat dotted, nested, mixed and bare-leaf inputs agree', () {
      const flat = <String, dynamic>{
        'color.mode': 'dark',
        'color.variant': 'vibrant',
        'color.contrastLevel': 0.5,
        'color.amoled': true,
        'layout.nowPlaying': 'minimal',
        'layout.gridExtent': 144,
        'density': 'compact',
      };
      const nested = <String, dynamic>{
        'color': <String, dynamic>{
          'mode': 'dark',
          'variant': 'vibrant',
          'contrastLevel': 0.5,
          'amoled': true,
        },
        'layout': <String, dynamic>{'nowPlaying': 'minimal', 'gridExtent': 144},
        'density': 'compact',
      };
      const bare = <String, dynamic>{
        'mode': 'dark',
        'variant': 'vibrant',
        'contrastLevel': 0.5,
        'nowPlaying': 'minimal',
        'gridExtent': 144,
        'density': 'compact',
      };
      final fromFlat = SonataProfile.fromJson(flat);
      expect(fromFlat.color.mode, SonataColorMode.dark);
      expect(fromFlat.color.variant, 'vibrant');
      expect(fromFlat.layout.nowPlaying, SonataNowPlayingLayout.minimal);
      expect(SonataProfile.fromJson(nested), fromFlat);
      // Bare-leaf form: identical except amoled which bare form omits.
      expect(
        SonataProfile.fromJson(bare).copyWith(color: fromFlat.color),
        fromFlat,
      );

      // Flat dotted keys win over nested when both are present.
      final mixed = SonataProfile.fromJson(<String, dynamic>{
        'color': <String, dynamic>{'mode': 'light'},
        'color.mode': 'dark',
      });
      expect(mixed.color.mode, SonataColorMode.dark);

      // Legacy animation alias section.
      final legacy = SonataProfile.fromJson(<String, dynamic>{
        'motion': <String, dynamic>{'motionScale': 0.25},
      });
      expect(legacy.animation.motionScale, 0.25);
    });

    test('unknown enum strings and wrong types fall back to defaults', () {
      final p = SonataProfile.fromJson(<String, dynamic>{
        'color.mode': 'sepia',
        'shape.preset': 7,
        'type.scale': null,
        'layout.nowPlaying': 'sideways',
        'density': 'roomy',
        'color.amoled': 'yes-please',
      });
      expect(p.color.mode, SonataColorMode.system);
      expect(p.shape.preset, SonataShapePreset.standard);
      expect(p.type.scale, SonataTypeScale.standard);
      expect(p.layout.nowPlaying, SonataNowPlayingLayout.oneHanded);
      expect(p.density, SonataDensity.comfortable);
      expect(p.color.amoled, isFalse);
    });

    test(
      'gestures: defaults present, overrides merge, round-trip keeps them',
      () {
        final defaults = SonataProfile.fromJson(<String, dynamic>{});
        expect(defaults.gestures, SonataProfile.defaultGestures);
        expect(defaults.gestures['swipeLeft'], 'nextTrack');

        final custom = SonataProfile.fromJson(<String, dynamic>{
          'gestures.swipeLeft': 'previousTrack',
          'gestures': <String, dynamic>{'doubleTap': 'seekForward10'},
        });
        expect(custom.gestures['swipeLeft'], 'previousTrack');
        expect(custom.gestures['doubleTap'], 'seekForward10');
        expect(custom.gestures['swipeRight'], 'previousTrack');
        expect(SonataProfile.fromJson(custom.toJson()), custom);
      },
    );

    test('copyWith, manualSeedArgb clearing, and normalized()', () {
      final base = SonataProfile.brandPaper;
      final dark = base.copyWith(
        color: base.color.copyWith(mode: SonataColorMode.dark),
      );
      expect(dark.color.mode, SonataColorMode.dark);
      expect(base.color.mode, SonataColorMode.system);
      expect(dark, isNot(base));

      // Sentinel copyWith can explicitly clear the nullable seed.
      expect(base.color.copyWith(manualSeedArgb: null).manualSeedArgb, isNull);
      expect(base.color.copyWith().manualSeedArgb, 0xFF673AB7);

      final wild = SonataProfile(
        color: const SonataColorSettings(variant: 'nope', contrastLevel: 9),
        shape: const SonataShapeSettings(radiusMultiplier: double.nan),
        type: const SonataTypeSettings(interfaceScale: 5),
        layout: const SonataLayoutSettings(gridExtent: 1),
        animation: const SonataAnimationSettings(motionScale: -3),
      );
      final fixed = wild.normalized();
      expect(fixed.color.variant, 'tonalSpot');
      expect(fixed.color.contrastLevel, 1);
      expect(fixed.shape.radiusMultiplier, 1);
      expect(fixed.type.interfaceScale, 1.2);
      expect(fixed.layout.gridExtent, 120);
      expect(fixed.animation.motionScale, 0);
    });
  });

  group('buildSonataTheme', () {
    test('light/dark smoke: always Material 3, brightness honoured', () {
      for (final brightness in Brightness.values) {
        final theme = buildSonataTheme(brightness: brightness, seed: seed);
        expect(theme.useMaterial3, isTrue);
        expect(theme.brightness, brightness);
        expect(theme.colorScheme.brightness, brightness);
        expect(theme.textTheme.bodyMedium, isNotNull);
        expect(theme.extension<SonataTokens>(), isNotNull);
      }
    });

    test('each variant name builds; unknown → tonalSpot scheme', () {
      final tonal = buildSonataTheme(
        brightness: Brightness.light,
        seed: seed,
        variantName: 'tonalSpot',
      );
      final bogus = buildSonataTheme(
        brightness: Brightness.light,
        seed: seed,
        variantName: 'bogus-variant',
      );
      expect(bogus.colorScheme.primary, tonal.colorScheme.primary);
      expect(bogus.colorScheme.surface, tonal.colorScheme.surface);

      for (final variant in DynamicSchemeVariant.values) {
        final theme = buildSonataTheme(
          brightness: Brightness.dark,
          seed: seed,
          variant: variant,
        );
        expect(theme.useMaterial3, isTrue);
        expect(theme.brightness, Brightness.dark);
      }
    });

    test('AMOLED: dark surfaces go true black; light ignores amoled', () {
      final amoled = buildSonataTheme(
        brightness: Brightness.dark,
        seed: seed,
        amoled: true,
      );
      expect(amoled.colorScheme.surface, const Color(0xFF000000));
      expect(amoled.scaffoldBackgroundColor, const Color(0xFF000000));
      expect(
        amoled.colorScheme.surfaceContainerLowest,
        const Color(0xFF000000),
      );
      expect(amoled.colorScheme.surfaceContainerLow, const Color(0xFF0A0A0A));
      expect(amoled.colorScheme.surfaceContainer, const Color(0xFF141414));
      expect(amoled.colorScheme.surfaceContainerHigh, const Color(0xFF1E1E1E));
      expect(
        amoled.colorScheme.surfaceContainerHighest,
        const Color(0xFF2A2A2A),
      );

      final plainDark = buildSonataTheme(
        brightness: Brightness.dark,
        seed: seed,
      );
      expect(plainDark.colorScheme.surface, isNot(const Color(0xFF000000)));

      final light = buildSonataTheme(
        brightness: Brightness.light,
        seed: seed,
        amoled: true,
      );
      expect(light.colorScheme.surface, isNot(const Color(0xFF000000)));
    });

    test('shape presets change card radius; multiplier scales and clamps', () {
      double cardRadius(SonataShapePreset preset, [double multiplier = 1]) {
        final theme = buildSonataTheme(
          brightness: Brightness.light,
          seed: seed,
          shape: preset,
          radiusMultiplier: multiplier,
        );
        final shape = theme.cardTheme.shape! as RoundedRectangleBorder;
        return shape.borderRadius.resolve(TextDirection.ltr).topLeft.x;
      }

      expect(cardRadius(SonataShapePreset.sharp), 0);
      expect(cardRadius(SonataShapePreset.standard), 12);
      expect(cardRadius(SonataShapePreset.rounded), 16);
      expect(cardRadius(SonataShapePreset.pill), 28);
      expect(cardRadius(SonataShapePreset.standard, 2), 24);
      expect(cardRadius(SonataShapePreset.standard, 100), 24);
      expect(cardRadius(SonataShapePreset.standard, double.nan), 12);
    });

    test(
      'type scales: emphasized +1 weight, compact −1.5 body, large ×1.15',
      () {
        final standard = buildSonataTheme(
          brightness: Brightness.light,
          seed: seed,
        );
        expect(standard.textTheme.bodyLarge!.fontSize, 16);

        final emphasized = buildSonataTheme(
          brightness: Brightness.light,
          seed: seed,
          typeScale: SonataTypeScale.emphasized,
        );
        expect(
          emphasized.textTheme.titleLarge!.fontWeight!.value -
              standard.textTheme.titleLarge!.fontWeight!.value,
          100,
        );
        expect(emphasized.textTheme.bodyLarge!.fontSize, 16);

        final compact = buildSonataTheme(
          brightness: Brightness.light,
          seed: seed,
          typeScale: SonataTypeScale.compact,
        );
        expect(compact.textTheme.bodyLarge!.fontSize, 14.5);
        expect(compact.textTheme.bodyMedium!.fontSize, 12.5);
        expect(
          compact.textTheme.titleLarge!.fontSize,
          standard.textTheme.titleLarge!.fontSize,
        );

        final large = buildSonataTheme(
          brightness: Brightness.light,
          seed: seed,
          typeScale: SonataTypeScale.large,
        );
        expect(large.textTheme.bodyLarge!.fontSize, closeTo(16 * 1.15, 0.001));
      },
    );

    test('interfaceScale / fontFamily are applied to the text theme', () {
      final scaled = buildSonataTheme(
        brightness: Brightness.light,
        seed: seed,
        fontFamily: 'Noto Sans',
        interfaceScale: 1.2,
      );
      expect(scaled.textTheme.bodyLarge!.fontFamily, 'Noto Sans');
      expect(scaled.textTheme.bodyLarge!.fontSize, closeTo(16 * 1.2, 0.001));
    });

    test('Arabic fixes zero letter-spacing and add 0.15 line height', () {
      final theme = buildSonataTheme(brightness: Brightness.light, seed: seed);
      final before = theme.textTheme.bodyLarge!;
      final fixed = applyArabicTextFixes(theme.textTheme);
      expect(fixed.bodyLarge!.letterSpacing, 0);
      expect(fixed.bodyLarge!.height, (before.height ?? 1.0) + 0.15);
      expect(fixed.titleLarge!.letterSpacing, 0);
      // Non-Arabic path untouched:
      expect(theme.textTheme.bodyLarge!.letterSpacing, before.letterSpacing);
    });

    test('buildSonataThemeFromProfile consumes a persisted profile', () {
      final theme = buildSonataThemeFromProfile(
        SonataProfile.brandMidnight,
        brightness: Brightness.dark,
        seed: const Color(0xFF3949AB),
      );
      expect(theme.useMaterial3, isTrue);
      expect(theme.colorScheme.surface, const Color(0xFF000000)); // amoled
      final shape = theme.cardTheme.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius.resolve(TextDirection.ltr).topLeft.x, 12);
    });
  });

  group('SonataTokens', () {
    test('standard const equals forShape(standard), defaults sane', () {
      expect(
        SonataTokens.standard,
        SonataTokens.forShape(SonataShapePreset.standard),
      );
      expect(SonataTokens.standard.spacingMd, 16);
      expect(SonataTokens.standard.artworkRadius, 16);
      expect(SonataTokens.standard.buttonRadius, kSonataPillRadius);
    });

    test('lerp hits both endpoints and the midpoint', () {
      final a = SonataTokens.forShape(SonataShapePreset.standard);
      final b = SonataTokens.forShape(SonataShapePreset.rounded);
      expect(a.lerp(b, 0), a);
      expect(a.lerp(b, 1), b);
      expect(a.lerp(b, 0.5).radiusMd, 14); // (12 + 16) / 2
      expect(a.lerp(b, 0.5).cardRadius, 14);
      final same = a.lerp(null, 0.5);
      expect(same, a);
    });

    test('forShape clamps multiplier and maps density tile heights', () {
      expect(
        SonataTokens.forShape(
          SonataShapePreset.standard,
          radiusMultiplier: 100,
        ).cardRadius,
        24,
      );
      expect(
        SonataTokens.forShape(
          SonataShapePreset.standard,
          radiusMultiplier: double.nan,
        ).cardRadius,
        12,
      );
      expect(
        SonataTokens.forShape(
          SonataShapePreset.sharp,
          radiusMultiplier: 2,
        ).cardRadius,
        0,
      );
      expect(
        SonataTokens.forShape(SonataShapePreset.pill).buttonRadius,
        kSonataPillRadius,
      );
      expect(
        SonataTokens.forShape(
          SonataShapePreset.standard,
          density: SonataDensity.compact,
        ).listTileHeight,
        56,
      );
      expect(
        SonataTokens.forShape(
          SonataShapePreset.standard,
          density: SonataDensity.spacious,
        ).navBarHeight,
        88,
      );
    });
  });

  group('SonataMotion', () {
    test('scales durations; zero is instant; NaN and overflow sanitised', () {
      const base = Duration(milliseconds: 300);
      expect(SonataMotion.instant.duration(base), Duration.zero);
      expect(SonataMotion.full.duration(base), base);
      expect(
        SonataMotion(scale: 0.5).duration(base),
        const Duration(milliseconds: 150),
      );
      expect(SonataMotion(scale: double.nan), SonataMotion.full);
      expect(SonataMotion(scale: 2), SonataMotion.full);
      expect(SonataMotion(scale: -1), SonataMotion.instant);
      expect(
        kSonataCurveEmphasizedDecelerate,
        const Cubic(0.05, 0.7, 0.1, 1.0),
      );
    });
  });
}
