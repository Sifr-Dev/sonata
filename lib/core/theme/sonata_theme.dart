/// Sonata Material 3 theme factory.
///
/// Stock `package:flutter/material.dart` only: [ColorScheme.fromSeed] with
/// any of the 9 `DynamicSchemeVariant`s plus `contrastLevel`, shaped by
/// [SonataTokens]. No third-party design-system fork.
///
/// ## AMOLED ramp (dark + `amoled: true` only)
///
/// `surface`/`surfaceDim`/`surfaceContainerLowest`, `#000000`;
/// `surfaceContainerLow`, `#0A0A0A`; `surfaceContainer`, `#141414`;
/// `surfaceContainerHigh` and `surfaceBright`, `#1E1E1E`/`#111111`;
/// `surfaceContainerHighest`, `#2A2A2A`. Scaffold/canvas follow `surface`.
/// In light mode `amoled` is ignored (true black would be wrong there).
///
/// ## Type scales
///
/// | scale      | transformation (on the stock M3 2021 text theme)          |
/// |------------|-------------------------------------------------------------|
/// | standard   | none                                                        |
/// | emphasized | every style +1 font-weight step (w100…w900, clamped)        |
/// | compact    | bodyLarge/Medium/Small −1.5pt font size                     |
/// | large      | every style ×1.15 font size                                 |
///
/// Note: Flutter 3.50's `TextTheme.apply` no longer accepts a
/// `fontWeightDelta`, so *emphasized* is applied per-style through
/// `TextStyle.apply(fontWeightDelta: 1)` — the same +100 weight step the
/// removed parameter performed. [interfaceScale] (profile
/// `type.interfaceScale`, 0.9..1.2) is applied on top as a font-size
/// factor; apps may alternatively drive it with `MediaQuery`'s
/// `textScaler` and leave the factory default of 1.0 — pick one, not both.
///
/// ## Arabic
///
/// Callers rendering Arabic should wrap the resulting text theme with
/// [applyArabicTextFixes] (letter-spacing zeroed — Arabic script must not
/// be letter-spaced — and line height +0.15). A `letterSpacingDelta` cannot
/// *zero* unknown per-style values, hence the explicit per-style mapping.
/// Pair it with a font family that covers Arabic (e.g. the `noto`
/// preference mapped to `Noto Sans` + fallback by the caller).
library;

// This Flutter fork deprecates package:flutter/material.dart in favour of
// package:material_ui; docs/DESIGN.md pins the stock import, so only that
// info-level deprecation is suppressed here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../profile/sonata_profile.dart';
import 'sonata_tokens.dart';

export 'sonata_tokens.dart';

/// Font family name used for the profile's `noto` preference. The app must
/// bundle/register a font under this name (plus Arabic fallbacks); the
/// factory itself only forwards the name into the text theme.
const String kSonataNotoFontFamily = 'Noto Sans';

/// Maps a profile density to Flutter's [VisualDensity].
///
/// Flutter ships `standard` (0,0), `comfortable` (-1,-1) and `compact`
/// (-2,-2) but no spacious preset, so Sonata's mapping is:
/// comfortable → [VisualDensity.standard] (the M3 default),
/// compact → [VisualDensity.compact], spacious → (+1,+1).
VisualDensity sonataVisualDensityFor(SonataDensity density) {
  return switch (density) {
    SonataDensity.comfortable => VisualDensity.standard,
    SonataDensity.compact => VisualDensity.compact,
    SonataDensity.spacious => const VisualDensity(horizontal: 1, vertical: 1),
  };
}

/// Applies a font-weight delta to every style of [theme].
///
/// Used for the *emphasized* type scale; see the file header for why this
/// is per-style instead of `TextTheme.apply(fontWeightDelta:)` (removed
/// from the Flutter 3.50 API).
TextTheme applySonataFontWeightDelta(TextTheme theme, int delta) {
  TextStyle? shifted(TextStyle? style) => style?.apply(fontWeightDelta: delta);
  return theme.copyWith(
    displayLarge: shifted(theme.displayLarge),
    displayMedium: shifted(theme.displayMedium),
    displaySmall: shifted(theme.displaySmall),
    headlineLarge: shifted(theme.headlineLarge),
    headlineMedium: shifted(theme.headlineMedium),
    headlineSmall: shifted(theme.headlineSmall),
    titleLarge: shifted(theme.titleLarge),
    titleMedium: shifted(theme.titleMedium),
    titleSmall: shifted(theme.titleSmall),
    bodyLarge: shifted(theme.bodyLarge),
    bodyMedium: shifted(theme.bodyMedium),
    bodySmall: shifted(theme.bodySmall),
    labelLarge: shifted(theme.labelLarge),
    labelMedium: shifted(theme.labelMedium),
    labelSmall: shifted(theme.labelSmall),
  );
}

/// Applies [scale] to a stock M3 [base] text theme; see the type-scale
/// table in the file header. Sizes are never re-specified per style, so
/// M3 metrics stay the single source of truth.
TextTheme applySonataTypeScale(TextTheme base, SonataTypeScale scale) {
  return switch (scale) {
    SonataTypeScale.standard => base,
    SonataTypeScale.emphasized => applySonataFontWeightDelta(base, 1),
    SonataTypeScale.compact => base.copyWith(
      bodyLarge: base.bodyLarge?.apply(fontSizeDelta: -1.5),
      bodyMedium: base.bodyMedium?.apply(fontSizeDelta: -1.5),
      bodySmall: base.bodySmall?.apply(fontSizeDelta: -1.5),
    ),
    SonataTypeScale.large => base.apply(fontSizeFactor: 1.15),
  };
}

/// Arabic-script fixes: zero letter-spacing on every style and add 0.15
/// to every line height (`(height ?? 1.0) + 0.15`). Apply to the theme's
/// text theme when the UI language/script is Arabic; see file header.
TextTheme applyArabicTextFixes(TextTheme theme) {
  TextStyle? fixed(TextStyle? style) =>
      style?.copyWith(letterSpacing: 0, height: (style.height ?? 1.0) + 0.15);
  return theme.copyWith(
    displayLarge: fixed(theme.displayLarge),
    displayMedium: fixed(theme.displayMedium),
    displaySmall: fixed(theme.displaySmall),
    headlineLarge: fixed(theme.headlineLarge),
    headlineMedium: fixed(theme.headlineMedium),
    headlineSmall: fixed(theme.headlineSmall),
    titleLarge: fixed(theme.titleLarge),
    titleMedium: fixed(theme.titleMedium),
    titleSmall: fixed(theme.titleSmall),
    bodyLarge: fixed(theme.bodyLarge),
    bodyMedium: fixed(theme.bodyMedium),
    bodySmall: fixed(theme.bodySmall),
    labelLarge: fixed(theme.labelLarge),
    labelMedium: fixed(theme.labelMedium),
    labelSmall: fixed(theme.labelSmall),
  );
}

RoundedRectangleBorder _rounded(double radius) =>
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));

double _sanitize(double value, double fallback, double min, double max) {
  if (value.isNaN) return fallback;
  return value.clamp(min, max).toDouble();
}

/// Builds a stock Material 3 [ThemeData] for Sonata.
///
/// [variantName] is validated against the 9 `DynamicSchemeVariant` names;
/// unknown/empty names fall back to `tonalSpot`. Passing [variant]
/// explicitly (the `DESIGN.md` contract spelling) overrides [variantName].
/// [contrastLevel] is clamped to -1..1 (`NaN` → 0), [radiusMultiplier] to
/// 0.5..2 (`NaN` → 1), and [interfaceScale] to 0.9..1.2 (`NaN` → 1).
///
/// The caller resolves [seed] (brand/manual/artwork/wallpaper per
/// `profile.color.seedSource`); this factory never inspects artwork.
ThemeData buildSonataTheme({
  required Brightness brightness,
  required Color seed,
  String variantName = kSonataDefaultVariant,
  DynamicSchemeVariant? variant,
  double contrastLevel = 0,
  bool amoled = false,
  SonataShapePreset shape = SonataShapePreset.standard,
  double radiusMultiplier = 1,
  SonataTypeScale typeScale = SonataTypeScale.standard,
  SonataDensity density = SonataDensity.comfortable,
  String? fontFamily,
  double interfaceScale = 1,
}) {
  final sanitizedContrast = _sanitize(contrastLevel, 0, -1, 1);
  final sanitizedRadiusMultiplier = _sanitize(radiusMultiplier, 1, 0.5, 2);
  final sanitizedInterfaceScale = _sanitize(interfaceScale, 1, 0.9, 1.2);

  final resolvedVariant =
      variant ??
      DynamicSchemeVariant.values.byName(normalizeSonataVariant(variantName));

  var scheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: brightness,
    dynamicSchemeVariant: resolvedVariant,
    contrastLevel: sanitizedContrast,
  );

  final amoledDark = amoled && brightness == Brightness.dark;
  if (amoledDark) {
    scheme = scheme.copyWith(
      surface: const Color(0xFF000000),
      surfaceDim: const Color(0xFF000000),
      surfaceBright: const Color(0xFF111111),
      surfaceContainerLowest: const Color(0xFF000000),
      surfaceContainerLow: const Color(0xFF0A0A0A),
      surfaceContainer: const Color(0xFF141414),
      surfaceContainerHigh: const Color(0xFF1E1E1E),
      surfaceContainerHighest: const Color(0xFF2A2A2A),
    );
  }

  final tokens = SonataTokens.forShape(
    shape,
    radiusMultiplier: sanitizedRadiusMultiplier,
    density: density,
  );

  // Typography.black/white carry colour only (null font sizes by design;
  // MaterialApp merges script geometry at localisation time), so merge the
  // englishLike2021 geometry in here — otherwise fontSizeFactor/Delta
  // application below has no sizes to scale. Scheme-tied colours from
  // material2021(colorScheme:) keep on-surface tints.
  final typography = Typography.material2021(colorScheme: scheme);
  final colorTheme = brightness == Brightness.dark
      ? typography.white
      : typography.black;
  var textTheme = typography.englishLike.merge(colorTheme);
  textTheme = applySonataTypeScale(textTheme, typeScale);
  if (fontFamily != null) {
    textTheme = textTheme.apply(fontFamily: fontFamily);
    if (fontFamily == kSonataNotoFontFamily) {
      // Arabic glyphs come from the bundled Naskh face.
      textTheme = textTheme.apply(
        fontFamilyFallback: const ['Noto Naskh Arabic'],
      );
    }
  }
  if (sanitizedInterfaceScale != 1) {
    textTheme = textTheme.apply(fontSizeFactor: sanitizedInterfaceScale);
  }

  final buttonShape = _rounded(tokens.buttonRadius);
  final buttonPadding = EdgeInsets.symmetric(
    horizontal: tokens.spacingLg,
    vertical: tokens.spacingSm,
  );
  const buttonMinimumSize = Size(64, 48);
  final outlinedInput = OutlineInputBorder(
    borderRadius: BorderRadius.circular(tokens.inputRadius),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    dividerColor: scheme.outlineVariant,
    visualDensity: sonataVisualDensityFor(density),
    textTheme: textTheme,
    primaryTextTheme: textTheme,
    extensions: <ThemeExtension<dynamic>>[tokens],
    appBarTheme: AppBarThemeData(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 3,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: _rounded(tokens.cardRadius),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: buttonMinimumSize,
        textStyle: textTheme.labelLarge,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: buttonMinimumSize,
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: buttonMinimumSize,
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: buttonMinimumSize,
        textStyle: textTheme.labelLarge,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        shape: const CircleBorder(),
        minimumSize: const Size(48, 48),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: _rounded(tokens.chipRadius),
      side: BorderSide(color: scheme.outlineVariant),
      padding: EdgeInsets.symmetric(
        horizontal: tokens.spacingSm,
        vertical: tokens.spacingXs,
      ),
      labelStyle: textTheme.labelLarge,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      contentPadding: EdgeInsets.symmetric(
        horizontal: tokens.spacingMd,
        vertical: tokens.spacingSm,
      ),
      border: outlinedInput.copyWith(
        borderSide: BorderSide(color: scheme.outline),
      ),
      enabledBorder: outlinedInput.copyWith(
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: outlinedInput.copyWith(
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      errorBorder: outlinedInput.copyWith(
        borderSide: BorderSide(color: scheme.error),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: tokens.navBarHeight,
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.secondaryContainer,
      indicatorShape: _rounded(tokens.chipRadius),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    navigationRailTheme: NavigationRailThemeData(
      indicatorColor: scheme.secondaryContainer,
      indicatorShape: _rounded(tokens.chipRadius),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      modalBackgroundColor: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(tokens.bottomSheetRadius),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: _rounded(tokens.dialogRadius),
    ),
    snackBarTheme: SnackBarThemeData(
      shape: _rounded(tokens.snackBarRadius),
      behavior: SnackBarBehavior.floating,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      shape: _rounded(tokens.fabRadius),
      backgroundColor: scheme.primaryContainer,
      foregroundColor: scheme.onPrimaryContainer,
    ),
    listTileTheme: ListTileThemeData(
      minTileHeight: tokens.listTileHeight,
      textColor: scheme.onSurface,
      iconColor: scheme.onSurfaceVariant,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
  );
}

/// Builds a theme from a persisted [SonataProfile.normalized] profile.
/// [seed] is the already-resolved seed colour (see [buildSonataTheme]);
/// brightness similarly comes from the caller (profile `color.mode`
/// resolved against the platform).
ThemeData buildSonataThemeFromProfile(
  SonataProfile profile, {
  required Brightness brightness,
  required Color seed,
}) {
  final p = profile.normalized();
  return buildSonataTheme(
    brightness: brightness,
    seed: seed,
    variantName: p.color.variant,
    contrastLevel: p.color.contrastLevel,
    amoled: p.color.amoled,
    shape: p.shape.preset,
    radiusMultiplier: p.shape.radiusMultiplier,
    typeScale: p.type.scale,
    density: p.density,
    fontFamily: p.type.font == SonataFontFamilyPref.noto
        ? kSonataNotoFontFamily
        : null,
    interfaceScale: p.type.interfaceScale,
  );
}
