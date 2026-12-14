/// Sonata design tokens: corner radii, spacing, tile metrics, and motion.
///
/// Splitting tokens from the theme factory keeps a single source of truth
/// for the numbers: [buildSonataTheme] in `sonata_theme.dart` reads
/// [SonataTokens] instead of hard-coding radii in every component theme,
/// and widgets can read the same values via
/// `Theme.of(context).extension<SonataTokens>()`.
///
/// The shape/density enums live in the pure-Dart profile
/// (`lib/ui/profile/sonata_profile.dart`) because they are persisted
/// settings vocabulary; this file only maps them to pixel values.
///
/// ## Radius table (base values, before `radiusMultiplier`)
///
/// | preset   | xs | sm | md | lg | xl | card | button | chip | input | artwork | dialog | sheet | snack | fab |
/// |----------|----|----|----|----|----|------|--------|------|-------|---------|--------|-------|-------|-----|
/// | sharp    | 0  | 0  | 0  | 0  | 0  | 0    | 0      | 0    | 0     | 0       | 0      | 0     | 0     | 0   |
/// | standard | 4  | 8  | 12 | 16 | 28 | 12   | 999    | 8    | 4     | 16      | 28     | 28    | 4     | 16  |
/// | rounded  | 8  | 12 | 16 | 20 | 32 | 16   | 20     | 12   | 12    | 24      | 32     | 32    | 12    | 20  |
/// | pill     | 16 | 20 | 28 | 28 | 36 | 28   | 999    | 999  | 999   | 32      | 36     | 36    | 999   | 28  |
///
/// `standard` is the stock Material 3 shape scale (extra-small 4, small 8,
/// medium 12, large 16, extra-large 28; buttons fully rounded). `999` is a
/// "pill" sentinel: a `BorderRadius.circular(999)` clamps to a stadium on
/// any real component, and unlike a finite radius it is *not* scaled by
/// the radius multiplier.
///
/// ## Density tile heights (logical px)
///
/// | density     | listTile | tileSm | tileMd | tileLg | miniPlayer | navBar |
/// |-------------|----------|--------|--------|--------|------------|--------|
/// | comfortable | 64       | 48     | 56     | 72     | 64         | 80     |
/// | compact     | 56       | 40     | 48     | 64     | 56         | 72     |
/// | spacious    | 72       | 56     | 64     | 80     | 72         | 88     |
///
/// Spacing (`4 / 8 / 16 / 24 / 32`) is density-independent by design;
/// density reacts through tile heights and `VisualDensity` only.
library;

import 'dart:ui' show lerpDouble;

// See sonata_theme.dart: stock import pinned by docs/DESIGN.md on a fork
// that deprecates it in favour of material_ui.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../ui/profile/sonata_profile.dart'
    show SonataDensity, SonataShapePreset;

/// Sentinel radius meaning "fully pill/stadium". Not multiplier-scaled.
const double kSonataPillRadius = 999;

/// Immutable token set exposed as a [ThemeExtension].
@immutable
class SonataTokens extends ThemeExtension<SonataTokens> {
  const SonataTokens({
    required this.radiusXs,
    required this.radiusSm,
    required this.radiusMd,
    required this.radiusLg,
    required this.radiusXl,
    required this.cardRadius,
    required this.buttonRadius,
    required this.chipRadius,
    required this.inputRadius,
    required this.artworkRadius,
    required this.dialogRadius,
    required this.bottomSheetRadius,
    required this.snackBarRadius,
    required this.fabRadius,
    required this.spacingXs,
    required this.spacingSm,
    required this.spacingMd,
    required this.spacingLg,
    required this.spacingXl,
    required this.listTileHeight,
    required this.tileHeightSm,
    required this.tileHeightMd,
    required this.tileHeightLg,
    required this.miniPlayerHeight,
    required this.navBarHeight,
  });

  /// The `standard` preset at multiplier 1.0, comfortable density.
  /// Equal to `SonataTokens.forShape(SonataShapePreset.standard)`.
  static const SonataTokens standard = SonataTokens(
    radiusXs: 4,
    radiusSm: 8,
    radiusMd: 12,
    radiusLg: 16,
    radiusXl: 28,
    cardRadius: 12,
    buttonRadius: kSonataPillRadius,
    chipRadius: 8,
    inputRadius: 4,
    artworkRadius: 16,
    dialogRadius: 28,
    bottomSheetRadius: 28,
    snackBarRadius: 4,
    fabRadius: 16,
    spacingXs: 4,
    spacingSm: 8,
    spacingMd: 16,
    spacingLg: 24,
    spacingXl: 32,
    listTileHeight: 64,
    tileHeightSm: 48,
    tileHeightMd: 56,
    tileHeightLg: 72,
    miniPlayerHeight: 64,
    navBarHeight: 80,
  );

  /// Tokens for a shape preset. [radiusMultiplier] is clamped to 0.5..2
  /// (`NaN` → 1) and applied to every finite radius.
  factory SonataTokens.forShape(
    SonataShapePreset preset, {
    double radiusMultiplier = 1,
    SonataDensity density = SonataDensity.comfortable,
  }) {
    final multiplier = radiusMultiplier.isNaN
        ? 1.0
        : radiusMultiplier.clamp(0.5, 2.0).toDouble();
    double r(double base) =>
        base >= kSonataPillRadius ? base : base * multiplier;

    // (xs, sm, md, lg, xl, card, button, chip, input, artwork, dialog, sheet, snack, fab)
    final radii = switch (preset) {
      SonataShapePreset.sharp => (
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
      ),
      SonataShapePreset.standard => (
        4.0,
        8.0,
        12.0,
        16.0,
        28.0,
        12.0,
        kSonataPillRadius,
        8.0,
        4.0,
        16.0,
        28.0,
        28.0,
        4.0,
        16.0,
      ),
      SonataShapePreset.rounded => (
        8.0,
        12.0,
        16.0,
        20.0,
        32.0,
        16.0,
        20.0,
        12.0,
        12.0,
        24.0,
        32.0,
        32.0,
        12.0,
        20.0,
      ),
      SonataShapePreset.pill => (
        16.0,
        20.0,
        28.0,
        28.0,
        36.0,
        28.0,
        kSonataPillRadius,
        kSonataPillRadius,
        kSonataPillRadius,
        32.0,
        36.0,
        36.0,
        kSonataPillRadius,
        28.0,
      ),
    };

    // (listTile, tileSm, tileMd, tileLg, miniPlayer, navBar)
    final tiles = switch (density) {
      SonataDensity.comfortable => (64.0, 48.0, 56.0, 72.0, 64.0, 80.0),
      SonataDensity.compact => (56.0, 40.0, 48.0, 64.0, 56.0, 72.0),
      SonataDensity.spacious => (72.0, 56.0, 64.0, 80.0, 72.0, 88.0),
    };

    return SonataTokens(
      radiusXs: r(radii.$1),
      radiusSm: r(radii.$2),
      radiusMd: r(radii.$3),
      radiusLg: r(radii.$4),
      radiusXl: r(radii.$5),
      cardRadius: r(radii.$6),
      buttonRadius: r(radii.$7),
      chipRadius: r(radii.$8),
      inputRadius: r(radii.$9),
      artworkRadius: r(radii.$10),
      dialogRadius: r(radii.$11),
      bottomSheetRadius: r(radii.$12),
      snackBarRadius: r(radii.$13),
      fabRadius: r(radii.$14),
      spacingXs: 4,
      spacingSm: 8,
      spacingMd: 16,
      spacingLg: 24,
      spacingXl: 32,
      listTileHeight: tiles.$1,
      tileHeightSm: tiles.$2,
      tileHeightMd: tiles.$3,
      tileHeightLg: tiles.$4,
      miniPlayerHeight: tiles.$5,
      navBarHeight: tiles.$6,
    );
  }

  /// Generic M3 corner scale: extra-small .. extra-large.
  final double radiusXs;
  final double radiusSm;
  final double radiusMd;
  final double radiusLg;
  final double radiusXl;

  /// Per-component corner radii used by the theme factory.
  final double cardRadius;
  final double buttonRadius;
  final double chipRadius;
  final double inputRadius;

  /// Corner radius for album/track artwork thumbnails and covers.
  final double artworkRadius;
  final double dialogRadius;
  final double bottomSheetRadius;
  final double snackBarRadius;
  final double fabRadius;

  /// Spacing scale (logical px): 4 / 8 / 16 / 24 / 32.
  final double spacingXs;
  final double spacingSm;
  final double spacingMd;
  final double spacingLg;
  final double spacingXl;

  /// Minimum heights (logical px) for list rows and player chrome.
  final double listTileHeight;
  final double tileHeightSm;
  final double tileHeightMd;
  final double tileHeightLg;
  final double miniPlayerHeight;
  final double navBarHeight;

  @override
  SonataTokens copyWith({
    double? radiusXs,
    double? radiusSm,
    double? radiusMd,
    double? radiusLg,
    double? radiusXl,
    double? cardRadius,
    double? buttonRadius,
    double? chipRadius,
    double? inputRadius,
    double? artworkRadius,
    double? dialogRadius,
    double? bottomSheetRadius,
    double? snackBarRadius,
    double? fabRadius,
    double? spacingXs,
    double? spacingSm,
    double? spacingMd,
    double? spacingLg,
    double? spacingXl,
    double? listTileHeight,
    double? tileHeightSm,
    double? tileHeightMd,
    double? tileHeightLg,
    double? miniPlayerHeight,
    double? navBarHeight,
  }) {
    return SonataTokens(
      radiusXs: radiusXs ?? this.radiusXs,
      radiusSm: radiusSm ?? this.radiusSm,
      radiusMd: radiusMd ?? this.radiusMd,
      radiusLg: radiusLg ?? this.radiusLg,
      radiusXl: radiusXl ?? this.radiusXl,
      cardRadius: cardRadius ?? this.cardRadius,
      buttonRadius: buttonRadius ?? this.buttonRadius,
      chipRadius: chipRadius ?? this.chipRadius,
      inputRadius: inputRadius ?? this.inputRadius,
      artworkRadius: artworkRadius ?? this.artworkRadius,
      dialogRadius: dialogRadius ?? this.dialogRadius,
      bottomSheetRadius: bottomSheetRadius ?? this.bottomSheetRadius,
      snackBarRadius: snackBarRadius ?? this.snackBarRadius,
      fabRadius: fabRadius ?? this.fabRadius,
      spacingXs: spacingXs ?? this.spacingXs,
      spacingSm: spacingSm ?? this.spacingSm,
      spacingMd: spacingMd ?? this.spacingMd,
      spacingLg: spacingLg ?? this.spacingLg,
      spacingXl: spacingXl ?? this.spacingXl,
      listTileHeight: listTileHeight ?? this.listTileHeight,
      tileHeightSm: tileHeightSm ?? this.tileHeightSm,
      tileHeightMd: tileHeightMd ?? this.tileHeightMd,
      tileHeightLg: tileHeightLg ?? this.tileHeightLg,
      miniPlayerHeight: miniPlayerHeight ?? this.miniPlayerHeight,
      navBarHeight: navBarHeight ?? this.navBarHeight,
    );
  }

  static double _lerpValue(double a, double b, double t) =>
      lerpDouble(a, b, t) ?? a;

  @override
  SonataTokens lerp(covariant ThemeExtension<SonataTokens>? other, double t) {
    if (other is! SonataTokens) return this;
    return SonataTokens(
      radiusXs: _lerpValue(radiusXs, other.radiusXs, t),
      radiusSm: _lerpValue(radiusSm, other.radiusSm, t),
      radiusMd: _lerpValue(radiusMd, other.radiusMd, t),
      radiusLg: _lerpValue(radiusLg, other.radiusLg, t),
      radiusXl: _lerpValue(radiusXl, other.radiusXl, t),
      cardRadius: _lerpValue(cardRadius, other.cardRadius, t),
      buttonRadius: _lerpValue(buttonRadius, other.buttonRadius, t),
      chipRadius: _lerpValue(chipRadius, other.chipRadius, t),
      inputRadius: _lerpValue(inputRadius, other.inputRadius, t),
      artworkRadius: _lerpValue(artworkRadius, other.artworkRadius, t),
      dialogRadius: _lerpValue(dialogRadius, other.dialogRadius, t),
      bottomSheetRadius: _lerpValue(
        bottomSheetRadius,
        other.bottomSheetRadius,
        t,
      ),
      snackBarRadius: _lerpValue(snackBarRadius, other.snackBarRadius, t),
      fabRadius: _lerpValue(fabRadius, other.fabRadius, t),
      spacingXs: _lerpValue(spacingXs, other.spacingXs, t),
      spacingSm: _lerpValue(spacingSm, other.spacingSm, t),
      spacingMd: _lerpValue(spacingMd, other.spacingMd, t),
      spacingLg: _lerpValue(spacingLg, other.spacingLg, t),
      spacingXl: _lerpValue(spacingXl, other.spacingXl, t),
      listTileHeight: _lerpValue(listTileHeight, other.listTileHeight, t),
      tileHeightSm: _lerpValue(tileHeightSm, other.tileHeightSm, t),
      tileHeightMd: _lerpValue(tileHeightMd, other.tileHeightMd, t),
      tileHeightLg: _lerpValue(tileHeightLg, other.tileHeightLg, t),
      miniPlayerHeight: _lerpValue(miniPlayerHeight, other.miniPlayerHeight, t),
      navBarHeight: _lerpValue(navBarHeight, other.navBarHeight, t),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SonataTokens &&
          radiusXs == other.radiusXs &&
          radiusSm == other.radiusSm &&
          radiusMd == other.radiusMd &&
          radiusLg == other.radiusLg &&
          radiusXl == other.radiusXl &&
          cardRadius == other.cardRadius &&
          buttonRadius == other.buttonRadius &&
          chipRadius == other.chipRadius &&
          inputRadius == other.inputRadius &&
          artworkRadius == other.artworkRadius &&
          dialogRadius == other.dialogRadius &&
          bottomSheetRadius == other.bottomSheetRadius &&
          snackBarRadius == other.snackBarRadius &&
          fabRadius == other.fabRadius &&
          spacingXs == other.spacingXs &&
          spacingSm == other.spacingSm &&
          spacingMd == other.spacingMd &&
          spacingLg == other.spacingLg &&
          spacingXl == other.spacingXl &&
          listTileHeight == other.listTileHeight &&
          tileHeightSm == other.tileHeightSm &&
          tileHeightMd == other.tileHeightMd &&
          tileHeightLg == other.tileHeightLg &&
          miniPlayerHeight == other.miniPlayerHeight &&
          navBarHeight == other.navBarHeight;

  @override
  int get hashCode => Object.hashAll(<double>[
    radiusXs,
    radiusSm,
    radiusMd,
    radiusLg,
    radiusXl,
    cardRadius,
    buttonRadius,
    chipRadius,
    inputRadius,
    artworkRadius,
    dialogRadius,
    bottomSheetRadius,
    snackBarRadius,
    fabRadius,
    spacingXs,
    spacingSm,
    spacingMd,
    spacingLg,
    spacingXl,
    listTileHeight,
    tileHeightSm,
    tileHeightMd,
    tileHeightLg,
    miniPlayerHeight,
    navBarHeight,
  ]);

  @override
  String toString() =>
      'SonataTokens(radiusMd: $radiusMd, cardRadius: $cardRadius, '
      'artworkRadius: $artworkRadius, listTileHeight: $listTileHeight)';
}

/// Material 3 emphasized easing: `(0.05, 0.7, 0.1, 1.0)` — elements
/// entering the screen decelerate hard from the emphasized path.
const Cubic kSonataCurveEmphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);

/// Material 3 emphasized acceleration: `(0.3, 0.0, 0.8, 0.15)` — elements
/// leaving the screen accelerate along the emphasized path.
const Cubic kSonataCurveEmphasizedAccelerate = Cubic(0.3, 0.0, 0.8, 0.15);

/// Material 3 emphasized (the standard emphasized path): `(0.2, 0, 0, 1)`.
const Cubic kSonataCurveEmphasized = Cubic(0.2, 0.0, 0.0, 1.0);

/// Material 3 standard easing: `(0.4, 0, 0.2, 1)` (≈ `fastOutSlowIn`).
const Cubic kSonataCurveStandard = Cubic(0.4, 0.0, 0.2, 1.0);

/// Material 3 standard decelerate: `(0, 0, 0, 1)` — entering elements.
const Cubic kSonataCurveStandardDecelerate = Cubic(0.0, 0.0, 0.0, 1.0);

/// Material 3 standard accelerate: `(0.3, 0, 1, 1)` — leaving elements.
const Cubic kSonataCurveStandardAccelerate = Cubic(0.3, 0.0, 1.0, 1.0);

/// M3 duration tokens used by Sonata's UI.
const Duration kSonataDurationMicro = Duration(milliseconds: 50);
const Duration kSonataDurationShort = Duration(milliseconds: 100);
const Duration kSonataDurationMedium = Duration(milliseconds: 250);
const Duration kSonataDurationLong = Duration(milliseconds: 400);
const Duration kSonataDurationXLong = Duration(milliseconds: 600);

/// Scales M3 durations by the profile's `animation.motionScale`.
///
/// Build one from the profile once (e.g. in a provider) and pass it to
/// widgets that need motion-aware durations:
///
/// ```dart
/// final motion = SonataMotion(scale: profile.animation.motionScale);
/// AnimatedContainer(duration: motion.duration(kSonataDurationMedium), ...)
/// ```
@immutable
class SonataMotion {
  factory SonataMotion({double scale = 1}) {
    return SonataMotion._(scale.isNaN ? 1.0 : scale.clamp(0.0, 1.0).toDouble());
  }

  const SonataMotion._(this.scale);

  /// Full Material 3 motion.
  static const SonataMotion full = SonataMotion._(1);

  /// No motion: every duration collapses to [Duration.zero].
  static const SonataMotion instant = SonataMotion._(0);

  /// 0 = instant, 1 = full M3 motion. Sanitised by the factory.
  final double scale;

  bool get isInstant => scale == 0;

  /// [base] scaled by [scale]; a scale of 0 yields [Duration.zero].
  Duration duration(Duration base) {
    if (scale == 0) return Duration.zero;
    if (scale == 1) return base;
    return base * scale;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is SonataMotion && scale == other.scale;

  @override
  int get hashCode => scale.hashCode;

  @override
  String toString() => 'SonataMotion(scale: $scale)';
}
