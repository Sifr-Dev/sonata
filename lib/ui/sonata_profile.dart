/// Immutable Sonata customization profile (schema v1).
///
/// Pure Dart (no Flutter imports) so the model, its JSON form and the legacy
/// migration can be unit-tested without a widget harness. The persisted JSON
/// contains only enum names (strings), ints, doubles, bools and nulls — no
/// free-text strings — see [SonataProfile.toJson].
library;

/// SharedPreferences key holding the profile as a JSON string.
const sonataProfilePrefsKey = 'sonata.profile.v1';

/// Allowed [SonataProfile.variant] names (mirrors Flutter's
/// `DynamicSchemeVariant` names; converted in `style.dart`).
const sonataVariantNames = <String>[
  'tonalSpot',
  'fidelity',
  'monochrome',
  'neutral',
  'vibrant',
  'expressive',
  'content',
  'rainbow',
  'fruitSalad',
];

enum SonataColorMode { system, light, dark }

/// Where the app seed comes from. `wallpaper` is an enum stub this wave
/// (needs the `dynamic_color` package); nothing consumes it yet.
enum SonataSeedSource { brand, manual, artwork, wallpaper }

enum SonataArtworkScope { off, miniOnly, playerOnly, appWide }

enum SonataShapePreset { sharp, standard, rounded, pill }

enum SonataTypeScale { standard, emphasized, compact, large }

enum SonataFont { system, noto }

enum SonataDensity { comfortable, compact, spacious }

T _enumOr<T extends Enum>(List<T> values, Object? raw, T fallback) {
  if (raw is String) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
  }
  return fallback;
}

double _doubleOr(Object? raw, double fallback, double lo, double hi) {
  if (raw is num) {
    final value = raw.toDouble();
    if (value.isNaN || value.isInfinite) return fallback;
    return value < lo ? lo : (value > hi ? hi : value);
  }
  return fallback;
}

class SonataProfile {
  const SonataProfile({
    int schemaVersion = 1,
    this.mode = SonataColorMode.system,
    this.seedSource = SonataSeedSource.artwork,
    int? manualSeedArgb,
    String variant = 'tonalSpot',
    double contrastLevel = 0,
    this.artworkScope = SonataArtworkScope.appWide,
    this.amoled = false,
    this.shapePreset = SonataShapePreset.standard,
    double radiusMultiplier = 1,
    this.typeScale = SonataTypeScale.standard,
    this.font = SonataFont.system,
    double interfaceScale = 1,
    this.density = SonataDensity.comfortable,
  }) : schemaVersion = schemaVersion < 1 ? 1 : schemaVersion,
       manualSeedArgb = manualSeedArgb == null
           ? null
           : manualSeedArgb & 0xffffffff,
       variant =
           variant == 'fidelity' ||
               variant == 'monochrome' ||
               variant == 'neutral' ||
               variant == 'vibrant' ||
               variant == 'expressive' ||
               variant == 'content' ||
               variant == 'rainbow' ||
               variant == 'fruitSalad' ||
               variant == 'tonalSpot'
           ? variant
           : 'tonalSpot',
       contrastLevel = contrastLevel < -1
           ? -1.0
           : (contrastLevel > 1 ? 1.0 : contrastLevel),
       radiusMultiplier = radiusMultiplier < 0.5
           ? 0.5
           : (radiusMultiplier > 2 ? 2.0 : radiusMultiplier),
       interfaceScale = interfaceScale < 0.9
           ? 0.9
           : (interfaceScale > 1.2 ? 1.2 : interfaceScale);

  /// Today's default look: system mode, tonalSpot, app-wide artwork color,
  /// standard shapes/type, no AMOLED.
  const SonataProfile.brandPaper() : this();

  /// Midnight: dark mode with the AMOLED black ramp.
  const SonataProfile.brandMidnight()
    : this(mode: SonataColorMode.dark, amoled: true);

  /// Expressive variant; artwork colors the player only (see scope stub in
  /// `state.dart` — the app seed stays brand).
  const SonataProfile.artworkExpressive()
    : this(
        seedSource: SonataSeedSource.artwork,
        variant: 'expressive',
        artworkScope: SonataArtworkScope.playerOnly,
      );

  const SonataProfile.monochrome() : this(variant: 'monochrome');

  const SonataProfile.fruitSalad() : this(variant: 'fruitSalad');

  final int schemaVersion;
  final SonataColorMode mode;
  final SonataSeedSource seedSource;

  /// ARGB seed for [SonataSeedSource.manual]; masked to 32 bits.
  final int? manualSeedArgb;

  /// One of [sonataVariantNames]; unknown names fall back to `tonalSpot`.
  final String variant;
  final double contrastLevel;
  final SonataArtworkScope artworkScope;
  final bool amoled;
  final SonataShapePreset shapePreset;
  final double radiusMultiplier;
  final SonataTypeScale typeScale;
  final SonataFont font;
  final double interfaceScale;
  final SonataDensity density;

  static const _unset = Object();

  SonataProfile copyWith({
    int? schemaVersion,
    SonataColorMode? mode,
    SonataSeedSource? seedSource,
    Object? manualSeedArgb = _unset,
    String? variant,
    double? contrastLevel,
    SonataArtworkScope? artworkScope,
    bool? amoled,
    SonataShapePreset? shapePreset,
    double? radiusMultiplier,
    SonataTypeScale? typeScale,
    SonataFont? font,
    double? interfaceScale,
    SonataDensity? density,
  }) => SonataProfile(
    schemaVersion: schemaVersion ?? this.schemaVersion,
    mode: mode ?? this.mode,
    seedSource: seedSource ?? this.seedSource,
    manualSeedArgb: identical(manualSeedArgb, _unset)
        ? this.manualSeedArgb
        : manualSeedArgb as int?,
    variant: variant ?? this.variant,
    contrastLevel: contrastLevel ?? this.contrastLevel,
    artworkScope: artworkScope ?? this.artworkScope,
    amoled: amoled ?? this.amoled,
    shapePreset: shapePreset ?? this.shapePreset,
    radiusMultiplier: radiusMultiplier ?? this.radiusMultiplier,
    typeScale: typeScale ?? this.typeScale,
    font: font ?? this.font,
    interfaceScale: interfaceScale ?? this.interfaceScale,
    density: density ?? this.density,
  );

  /// JSON-safe form: enum names, ints, doubles and bools only.
  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'mode': mode.name,
    'seedSource': seedSource.name,
    if (manualSeedArgb != null) 'manualSeedArgb': manualSeedArgb,
    'variant': variant,
    'contrastLevel': contrastLevel,
    'artworkScope': artworkScope.name,
    'amoled': amoled,
    'shapePreset': shapePreset.name,
    'radiusMultiplier': radiusMultiplier,
    'typeScale': typeScale.name,
    'font': font.name,
    'interfaceScale': interfaceScale,
    'density': density.name,
  };

  /// Tolerant parse: unknown enums and wrong-typed values fall back to the
  /// defaults, numbers are clamped, missing keys take defaults.
  factory SonataProfile.fromJson(Map<String, Object?> json) {
    final rawSeed = json['manualSeedArgb'];
    final rawVersion = json['schemaVersion'];
    return SonataProfile(
      schemaVersion: rawVersion is num ? rawVersion.toInt() : 1,
      mode: _enumOr(
        SonataColorMode.values,
        json['mode'],
        SonataColorMode.system,
      ),
      seedSource: _enumOr(
        SonataSeedSource.values,
        json['seedSource'],
        SonataSeedSource.artwork,
      ),
      manualSeedArgb: rawSeed is num ? rawSeed.toInt() : null,
      variant: json['variant'] is String
          ? json['variant'] as String
          : 'tonalSpot',
      contrastLevel: _doubleOr(json['contrastLevel'], 0, -1, 1),
      artworkScope: _enumOr(
        SonataArtworkScope.values,
        json['artworkScope'],
        SonataArtworkScope.appWide,
      ),
      amoled: json['amoled'] == true,
      shapePreset: _enumOr(
        SonataShapePreset.values,
        json['shapePreset'],
        SonataShapePreset.standard,
      ),
      radiusMultiplier: _doubleOr(json['radiusMultiplier'], 1, 0.5, 2),
      typeScale: _enumOr(
        SonataTypeScale.values,
        json['typeScale'],
        SonataTypeScale.standard,
      ),
      font: _enumOr(SonataFont.values, json['font'], SonataFont.system),
      interfaceScale: _doubleOr(json['interfaceScale'], 1, 0.9, 1.2),
      density: _enumOr(
        SonataDensity.values,
        json['density'],
        SonataDensity.comfortable,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SonataProfile &&
      other.schemaVersion == schemaVersion &&
      other.mode == mode &&
      other.seedSource == seedSource &&
      other.manualSeedArgb == manualSeedArgb &&
      other.variant == variant &&
      other.contrastLevel == contrastLevel &&
      other.artworkScope == artworkScope &&
      other.amoled == amoled &&
      other.shapePreset == shapePreset &&
      other.radiusMultiplier == radiusMultiplier &&
      other.typeScale == typeScale &&
      other.font == font &&
      other.interfaceScale == interfaceScale &&
      other.density == density;

  @override
  int get hashCode => Object.hash(
    schemaVersion,
    mode,
    seedSource,
    manualSeedArgb,
    variant,
    contrastLevel,
    artworkScope,
    amoled,
    shapePreset,
    radiusMultiplier,
    typeScale,
    font,
    interfaceScale,
    density,
  );

  @override
  String toString() => 'SonataProfile(${toJson()})';
}

/// Migrates the pre-profile SharedPreferences values into a profile.
///
/// [legacy] carries the old keys: `theme` (int: 0 system, 1 light, 2 dark —
/// the `ThemeMode` index order used by the old `Settings` notifier),
/// `black` (bool) and `dynamicColor` (bool, default true). Anything missing,
/// mistyped or out of range falls back to the old defaults, so an empty map
/// yields [SonataProfile.brandPaper].
SonataProfile profileFromLegacy(Map<String, Object?> legacy) {
  final theme = legacy['theme'];
  final mode = switch (theme) {
    1 => SonataColorMode.light,
    2 => SonataColorMode.dark,
    _ => SonataColorMode.system,
  };
  final dynamicColor = legacy['dynamicColor'] != false;
  return SonataProfile(
    mode: mode,
    seedSource: dynamicColor
        ? SonataSeedSource.artwork
        : SonataSeedSource.brand,
    artworkScope: dynamicColor
        ? SonataArtworkScope.appWide
        : SonataArtworkScope.off,
    amoled: legacy['black'] == true,
  );
}
