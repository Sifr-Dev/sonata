/// Sonata persisted appearance/language/settings profile (pure Dart).
///
/// This file is the settings *vocabulary* for Sonata: it owns the enums and
/// the JSON model, and deliberately has no Flutter imports so it can be used
/// from isolates, tests, and storage code without a widget binding. The
/// theme layer (`lib/core/theme/`) maps these values onto Flutter types.
///
/// ## Serialisation decision: flat dotted keys
///
/// [SonataProfile.toJson] emits a *flat* map with dotted keys
/// (`layout.nowPlaying`, `color.contrastLevel`, `gestures.swipeLeft`, ...).
/// Every value is a JSON scalar (string / number / bool / null), so the whole
/// profile fits the scalar-only key-value storage Sonata uses for settings
/// (no nested maps beyond the flat `gestures.*` entries, which are already
/// flat). Gesture *actions* are therefore stored as sibling keys rather than
/// a nested object.
///
/// [SonataProfile.fromJson] is deliberately tolerant and accepts three
/// shapes, in descending precedence:
/// 1. flat dotted keys (`'layout.nowPlaying': 'minimal'`) — the format
///    [toJson] writes;
/// 2. nested maps (`{'layout': {'nowPlaying': 'minimal'}}`) — legacy/hand
///    written settings from before the flat convention;
/// 3. bare leaf keys (`{'nowPlaying': 'minimal'}`) — last-resort legacy.
///
/// Numbers are clamped to their documented ranges, `NaN` falls back to the
/// field default, unknown enum/variant strings fall back to the field
/// default (variant → `tonalSpot`), and numeric strings (`'0.5'`) are
/// parsed. Constructors themselves do not clamp (they must stay `const`
/// for the presets); call [SonataProfile.normalized] or use [fromJson]
/// for untrusted values.
library;

/// The 9 Material 3 dynamic colour scheme variant names, exactly as named
/// by `DynamicSchemeVariant` in `package:flutter/material.dart`
/// (`tonalSpot`, `fidelity`, `monochrome`, `neutral`, `vibrant`,
/// `expressive`, `content`, `rainbow`, `fruitSalad`). Duplicated as strings
/// here because this file is pure Dart; `foundation_theme_test.dart`
/// cross-checks the set against the real enum.
const Set<String> kSonataVariantNames = <String>{
  'tonalSpot',
  'fidelity',
  'monochrome',
  'neutral',
  'vibrant',
  'expressive',
  'content',
  'rainbow',
  'fruitSalad',
};

/// Default variant when a stored/unknown variant name is not one of
/// [kSonataVariantNames].
const String kSonataDefaultVariant = 'tonalSpot';

/// Returns [raw] if it is a valid variant name, otherwise `tonalSpot`.
String normalizeSonataVariant(Object? raw) {
  if (raw is String) {
    final value = raw.trim();
    if (kSonataVariantNames.contains(value)) return value;
  }
  return kSonataDefaultVariant;
}

/// How the app decides light vs dark.
enum SonataColorMode { system, light, dark }

/// Where the seed colour comes from. Resolving it (brand constant, user
/// pick, artwork average, wallpaper/platform colour) is the caller's job;
/// the theme factory only receives the resolved [Color].
enum SonataSeedSource { brand, manual, artwork, wallpaper }

/// How far artwork-derived colouring spreads.
enum SonataArtworkScope { off, miniOnly, playerOnly, appWide }

/// Corner-shape preset. See `SonataTokens.forShape` for the radius table.
enum SonataShapePreset { sharp, standard, rounded, pill }

/// Text style scale preset. See `buildSonataTheme` for the exact deltas.
enum SonataTypeScale { standard, emphasized, compact, large }

/// UI font preference. `noto` means the app should register/use a Noto
/// family (`Noto Sans`, with an Arabic-capable fallback for Arabic text);
/// `system` means the platform default.
enum SonataFontFamilyPref { system, noto }

/// UI density preset.
enum SonataDensity { comfortable, compact, spacious }

/// Now-playing screen layout.
enum SonataNowPlayingLayout {
  classic,
  immersive,
  lyricsFirst,
  videoFirst,
  minimal,
  driving,

  /// Super-Namida one-handed layout: artwork fitted to the space
  /// above a bottom-anchored thumb cluster (title, seek, transport,
  /// actions) — never scrolls, everything within reach. Default
  /// for new installs.
  oneHanded,
}

/// Player background treatment behind the now-playing content.
enum SonataPlayerBackground { none, artworkBlur, gradient, aurora, snow }

const Object _unset = Object();

double _parseClamped(
  Object? raw, {
  required double fallback,
  required double min,
  required double max,
}) {
  double? value;
  if (raw is num) {
    value = raw.toDouble();
  } else if (raw is String) {
    value = double.tryParse(raw.trim());
  }
  if (value == null || value.isNaN) return fallback;
  return value.clamp(min, max).toDouble();
}

double _sanitizeValue(double value, double fallback, double min, double max) {
  if (value.isNaN) return fallback;
  return value.clamp(min, max).toDouble();
}

bool _parseBool(Object? raw, bool fallback) {
  if (raw is bool) return raw;
  if (raw is String) {
    final value = raw.trim().toLowerCase();
    if (value == 'true') return true;
    if (value == 'false') return false;
  }
  return fallback;
}

T _parseEnum<T extends Enum>(List<T> values, Object? raw, T fallback) {
  if (raw is String) {
    final name = raw.trim();
    for (final value in values) {
      if (value.name == name) return value;
    }
  }
  return fallback;
}

int? _parseArgb(Object? raw) {
  int? value;
  if (raw is num) {
    value = raw.toInt();
  } else if (raw is String) {
    final text = raw.trim();
    value =
        int.tryParse(text) ??
        int.tryParse(
          text.replaceFirst('0x', '').replaceFirst('#', ''),
          radix: 16,
        );
  }
  if (value == null) return null;
  return value & 0xFFFFFFFF;
}

/// Extracts one section's bare-key map from a root settings map, honouring
/// flat dotted keys first, then a nested section map, then an aliased
/// section (e.g. legacy `motion` for `animation`), then bare leaf keys.
Map<String, dynamic> _sectionOf(
  Map<String, dynamic> root,
  String section,
  List<String> fields, {
  String? alias,
}) {
  Map<String, dynamic> asMap(Object? value) => value is Map
      ? value.map((key, val) => MapEntry(key.toString(), val))
      : const <String, dynamic>{};

  final nested = asMap(root[section]);
  final aliased = alias == null
      ? const <String, dynamic>{}
      : asMap(root[alias]);
  final out = <String, dynamic>{};
  for (final field in fields) {
    final flatKey = '$section.$field';
    if (root.containsKey(flatKey)) {
      out[field] = root[flatKey];
    } else if (nested.containsKey(field)) {
      out[field] = nested[field];
    } else if (alias != null && root.containsKey('$alias.$field')) {
      out[field] = root['$alias.$field'];
    } else if (aliased.containsKey(field)) {
      out[field] = aliased[field];
    } else if (root.containsKey(field)) {
      out[field] = root[field];
    }
  }
  return out;
}

/// Colour section of [SonataProfile].
class SonataColorSettings {
  const SonataColorSettings({
    this.mode = SonataColorMode.system,
    this.seedSource = SonataSeedSource.brand,
    this.manualSeedArgb,
    this.variant = kSonataDefaultVariant,
    this.contrastLevel = 0,
    this.artworkScope = SonataArtworkScope.off,
    this.amoled = false,
  });

  /// Tolerant parse from a *bare-key* section map (see `fromJson` on
  /// [SonataProfile] for root-map handling).
  factory SonataColorSettings.fromJson(Map<String, dynamic> json) {
    return SonataColorSettings(
      mode: _parseEnum(
        SonataColorMode.values,
        json['mode'],
        SonataColorMode.system,
      ),
      seedSource: _parseEnum(
        SonataSeedSource.values,
        json['seedSource'],
        SonataSeedSource.brand,
      ),
      manualSeedArgb: _parseArgb(json['manualSeedArgb'] ?? json['seedArgb']),
      variant: normalizeSonataVariant(json['variant']),
      contrastLevel: _parseClamped(
        json['contrastLevel'],
        fallback: 0,
        min: -1,
        max: 1,
      ),
      artworkScope: _parseEnum(
        SonataArtworkScope.values,
        json['artworkScope'],
        SonataArtworkScope.off,
      ),
      amoled: _parseBool(json['amoled'], false),
    );
  }

  static const List<String> jsonFields = <String>[
    'mode',
    'seedSource',
    'manualSeedArgb',
    'variant',
    'contrastLevel',
    'artworkScope',
    'amoled',
  ];

  final SonataColorMode mode;
  final SonataSeedSource seedSource;

  /// User-picked seed as 32-bit ARGB (`0xAARRGGBB`), null when unused.
  final int? manualSeedArgb;

  /// One of [kSonataVariantNames]; validated by `fromJson`/`normalized`.
  final String variant;

  /// -1 (lowest) .. 1 (highest); 0 = default contrast.
  final double contrastLevel;
  final SonataArtworkScope artworkScope;

  /// True black surfaces on dark AMOLED screens.
  final bool amoled;

  SonataColorSettings copyWith({
    SonataColorMode? mode,
    SonataSeedSource? seedSource,
    Object? manualSeedArgb = _unset,
    String? variant,
    double? contrastLevel,
    SonataArtworkScope? artworkScope,
    bool? amoled,
  }) {
    return SonataColorSettings(
      mode: mode ?? this.mode,
      seedSource: seedSource ?? this.seedSource,
      manualSeedArgb: identical(manualSeedArgb, _unset)
          ? this.manualSeedArgb
          : manualSeedArgb as int?,
      variant: variant ?? this.variant,
      contrastLevel: contrastLevel ?? this.contrastLevel,
      artworkScope: artworkScope ?? this.artworkScope,
      amoled: amoled ?? this.amoled,
    );
  }

  /// A copy with variant validated and numbers clamped/NaN-cleaned.
  SonataColorSettings normalized() {
    return copyWith(
      manualSeedArgb: manualSeedArgb == null
          ? null
          : manualSeedArgb! & 0xFFFFFFFF,
      variant: normalizeSonataVariant(variant),
      contrastLevel: _sanitizeValue(contrastLevel, 0, -1, 1),
    );
  }

  /// Bare-key map (embed under a `color` key or prefix with `color.`).
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.name,
    'seedSource': seedSource.name,
    if (manualSeedArgb != null) 'manualSeedArgb': manualSeedArgb,
    'variant': normalizeSonataVariant(variant),
    'contrastLevel': contrastLevel,
    'artworkScope': artworkScope.name,
    'amoled': amoled,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SonataColorSettings &&
          mode == other.mode &&
          seedSource == other.seedSource &&
          manualSeedArgb == other.manualSeedArgb &&
          variant == other.variant &&
          contrastLevel == other.contrastLevel &&
          artworkScope == other.artworkScope &&
          amoled == other.amoled;

  @override
  int get hashCode => Object.hash(
    mode,
    seedSource,
    manualSeedArgb,
    variant,
    contrastLevel,
    artworkScope,
    amoled,
  );

  @override
  String toString() =>
      'SonataColorSettings(mode: ${mode.name}, seedSource: ${seedSource.name}, '
      'manualSeedArgb: $manualSeedArgb, variant: $variant, '
      'contrastLevel: $contrastLevel, artworkScope: ${artworkScope.name}, '
      'amoled: $amoled)';
}

/// Shape section of [SonataProfile].
class SonataShapeSettings {
  const SonataShapeSettings({
    this.preset = SonataShapePreset.standard,
    this.radiusMultiplier = 1,
  });

  factory SonataShapeSettings.fromJson(Map<String, dynamic> json) {
    return SonataShapeSettings(
      preset: _parseEnum(
        SonataShapePreset.values,
        json['preset'],
        SonataShapePreset.standard,
      ),
      radiusMultiplier: _parseClamped(
        json['radiusMultiplier'],
        fallback: 1,
        min: 0.5,
        max: 2,
      ),
    );
  }

  static const List<String> jsonFields = <String>['preset', 'radiusMultiplier'];

  final SonataShapePreset preset;

  /// Scales every finite corner radius; 0.5..2.
  final double radiusMultiplier;

  SonataShapeSettings copyWith({
    SonataShapePreset? preset,
    double? radiusMultiplier,
  }) {
    return SonataShapeSettings(
      preset: preset ?? this.preset,
      radiusMultiplier: radiusMultiplier ?? this.radiusMultiplier,
    );
  }

  SonataShapeSettings normalized() =>
      copyWith(radiusMultiplier: _sanitizeValue(radiusMultiplier, 1, 0.5, 2));

  Map<String, Object?> toJson() => <String, Object?>{
    'preset': preset.name,
    'radiusMultiplier': radiusMultiplier,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SonataShapeSettings &&
          preset == other.preset &&
          radiusMultiplier == other.radiusMultiplier;

  @override
  int get hashCode => Object.hash(preset, radiusMultiplier);

  @override
  String toString() =>
      'SonataShapeSettings(preset: ${preset.name}, '
      'radiusMultiplier: $radiusMultiplier)';
}

/// Type section of [SonataProfile].
class SonataTypeSettings {
  const SonataTypeSettings({
    this.scale = SonataTypeScale.standard,
    this.font = SonataFontFamilyPref.system,
    this.interfaceScale = 1,
  });

  factory SonataTypeSettings.fromJson(Map<String, dynamic> json) {
    return SonataTypeSettings(
      scale: _parseEnum(
        SonataTypeScale.values,
        json['scale'],
        SonataTypeScale.standard,
      ),
      font: _parseEnum(
        SonataFontFamilyPref.values,
        json['font'],
        SonataFontFamilyPref.system,
      ),
      interfaceScale: _parseClamped(
        json['interfaceScale'],
        fallback: 1,
        min: 0.9,
        max: 1.2,
      ),
    );
  }

  static const List<String> jsonFields = <String>[
    'scale',
    'font',
    'interfaceScale',
  ];

  final SonataTypeScale scale;
  final SonataFontFamilyPref font;

  /// UI-wide text magnification multiplier; 0.9..1.2.
  final double interfaceScale;

  SonataTypeSettings copyWith({
    SonataTypeScale? scale,
    SonataFontFamilyPref? font,
    double? interfaceScale,
  }) {
    return SonataTypeSettings(
      scale: scale ?? this.scale,
      font: font ?? this.font,
      interfaceScale: interfaceScale ?? this.interfaceScale,
    );
  }

  SonataTypeSettings normalized() =>
      copyWith(interfaceScale: _sanitizeValue(interfaceScale, 1, 0.9, 1.2));

  Map<String, Object?> toJson() => <String, Object?>{
    'scale': scale.name,
    'font': font.name,
    'interfaceScale': interfaceScale,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SonataTypeSettings &&
          scale == other.scale &&
          font == other.font &&
          interfaceScale == other.interfaceScale;

  @override
  int get hashCode => Object.hash(scale, font, interfaceScale);

  @override
  String toString() =>
      'SonataTypeSettings(scale: ${scale.name}, font: ${font.name}, '
      'interfaceScale: $interfaceScale)';
}

/// Layout section of [SonataProfile].
class SonataLayoutSettings {
  const SonataLayoutSettings({
    this.nowPlaying = SonataNowPlayingLayout.oneHanded,
    this.playerBackground = SonataPlayerBackground.none,
    this.gridExtent = 160,
  });

  factory SonataLayoutSettings.fromJson(Map<String, dynamic> json) {
    return SonataLayoutSettings(
      nowPlaying: _parseEnum(
        SonataNowPlayingLayout.values,
        json['nowPlaying'],
        SonataNowPlayingLayout.oneHanded,
      ),
      playerBackground: _parseEnum(
        SonataPlayerBackground.values,
        json['playerBackground'],
        SonataPlayerBackground.none,
      ),
      gridExtent: _parseClamped(
        json['gridExtent'],
        fallback: 160,
        min: 120,
        max: 220,
      ),
    );
  }

  static const List<String> jsonFields = <String>[
    'nowPlaying',
    'playerBackground',
    'gridExtent',
  ];

  final SonataNowPlayingLayout nowPlaying;
  final SonataPlayerBackground playerBackground;

  /// Target tile width (logical px) for artwork grids; 120..220.
  final double gridExtent;

  SonataLayoutSettings copyWith({
    SonataNowPlayingLayout? nowPlaying,
    SonataPlayerBackground? playerBackground,
    double? gridExtent,
  }) {
    return SonataLayoutSettings(
      nowPlaying: nowPlaying ?? this.nowPlaying,
      playerBackground: playerBackground ?? this.playerBackground,
      gridExtent: gridExtent ?? this.gridExtent,
    );
  }

  SonataLayoutSettings normalized() =>
      copyWith(gridExtent: _sanitizeValue(gridExtent, 160, 120, 220));

  Map<String, Object?> toJson() => <String, Object?>{
    'nowPlaying': nowPlaying.name,
    'playerBackground': playerBackground.name,
    'gridExtent': gridExtent,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SonataLayoutSettings &&
          nowPlaying == other.nowPlaying &&
          playerBackground == other.playerBackground &&
          gridExtent == other.gridExtent;

  @override
  int get hashCode => Object.hash(nowPlaying, playerBackground, gridExtent);

  @override
  String toString() =>
      'SonataLayoutSettings(nowPlaying: ${nowPlaying.name}, '
      'playerBackground: ${playerBackground.name}, gridExtent: $gridExtent)';
}

/// Animation section of [SonataProfile].
class SonataAnimationSettings {
  const SonataAnimationSettings({
    this.motionScale = 1,
    this.reduceTransparency = false,
  });

  factory SonataAnimationSettings.fromJson(Map<String, dynamic> json) {
    return SonataAnimationSettings(
      motionScale: _parseClamped(
        json['motionScale'],
        fallback: 1,
        min: 0,
        max: 1,
      ),
      reduceTransparency: _parseBool(json['reduceTransparency'], false),
    );
  }

  static const List<String> jsonFields = <String>[
    'motionScale',
    'reduceTransparency',
  ];

  /// 1 = full Material 3 motion; 0 = instant (no animation).
  final double motionScale;
  final bool reduceTransparency;

  SonataAnimationSettings copyWith({
    double? motionScale,
    bool? reduceTransparency,
  }) {
    return SonataAnimationSettings(
      motionScale: motionScale ?? this.motionScale,
      reduceTransparency: reduceTransparency ?? this.reduceTransparency,
    );
  }

  SonataAnimationSettings normalized() =>
      copyWith(motionScale: _sanitizeValue(motionScale, 1, 0, 1));

  Map<String, Object?> toJson() => <String, Object?>{
    'motionScale': motionScale,
    'reduceTransparency': reduceTransparency,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SonataAnimationSettings &&
          motionScale == other.motionScale &&
          reduceTransparency == other.reduceTransparency;

  @override
  int get hashCode => Object.hash(motionScale, reduceTransparency);

  @override
  String toString() =>
      'SonataAnimationSettings(motionScale: $motionScale, '
      'reduceTransparency: $reduceTransparency)';
}

bool _gesturesEqual(Map<String, String> a, Map<String, String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) return false;
  }
  return true;
}

/// The whole Sonata appearance profile. See file header for the
/// serialisation format.
class SonataProfile {
  const SonataProfile({
    this.color = const SonataColorSettings(),
    this.shape = const SonataShapeSettings(),
    this.type = const SonataTypeSettings(),
    this.density = SonataDensity.comfortable,
    this.layout = const SonataLayoutSettings(),
    this.animation = const SonataAnimationSettings(),
    this.gestures = SonataProfile.defaultGestures,
  });

  /// Tolerant parse. Accepts flat dotted keys (written by [toJson]),
  /// nested section maps, and bare leaf keys; flat dotted keys win.
  /// Unknown values fall back to defaults and numbers are clamped.
  factory SonataProfile.fromJson(Map<String, dynamic> json) {
    final root = json.map((key, value) => MapEntry(key.toString(), value));

    final gestures = <String, String>{...defaultGestures};
    void absorbGestures(Map<dynamic, dynamic> source) {
      source.forEach((key, value) {
        if (value != null) gestures[key.toString()] = value.toString();
      });
    }

    final nestedGestures = root['gestures'];
    if (nestedGestures is Map) absorbGestures(nestedGestures);
    root.forEach((key, value) {
      if (key.startsWith('gestures.') && value != null) {
        gestures[key.substring('gestures.'.length)] = value.toString();
      }
    });

    final densityRaw = root['density'];
    final SonataDensity density;
    if (densityRaw is Map) {
      density = _parseEnum(
        SonataDensity.values,
        densityRaw['name'] ?? densityRaw['mode'] ?? densityRaw['density'],
        SonataDensity.comfortable,
      );
    } else {
      density = _parseEnum(
        SonataDensity.values,
        densityRaw,
        SonataDensity.comfortable,
      );
    }

    return SonataProfile(
      color: SonataColorSettings.fromJson(
        _sectionOf(root, 'color', SonataColorSettings.jsonFields),
      ),
      shape: SonataShapeSettings.fromJson(
        _sectionOf(root, 'shape', SonataShapeSettings.jsonFields),
      ),
      type: SonataTypeSettings.fromJson(
        _sectionOf(root, 'type', SonataTypeSettings.jsonFields),
      ),
      density: density,
      layout: SonataLayoutSettings.fromJson(
        _sectionOf(root, 'layout', SonataLayoutSettings.jsonFields),
      ),
      animation: SonataAnimationSettings.fromJson(
        _sectionOf(
          root,
          'animation',
          SonataAnimationSettings.jsonFields,
          alias: 'motion',
        ),
      ),
      gestures: Map<String, String>.unmodifiable(gestures),
    );
  }

  /// Named presets. See each constant for its exact definition.
  factory SonataProfile.preset(String name) {
    switch (name.trim()) {
      case 'brandMidnight':
        return brandMidnight;
      case 'artworkExpressive':
        return artworkExpressive;
      case 'monochrome':
        return monochrome;
      case 'fruitSalad':
        return fruitSalad;
      case 'driving':
        return driving;
      case 'brandPaper':
      default:
        return brandPaper;
    }
  }

  /// Default gesture bindings: physical gesture name → player command.
  static const Map<String, String> defaultGestures = <String, String>{
    'swipeLeft': 'nextTrack',
    'swipeRight': 'previousTrack',
    'swipeUp': 'openQueue',
    'swipeDown': 'minimizePlayer',
    'doubleTap': 'toggleFavorite',
    'longPress': 'showTrackMenu',
    'pinchOut': 'expandArtwork',
  };

  final SonataColorSettings color;
  final SonataShapeSettings shape;
  final SonataTypeSettings type;
  final SonataDensity density;
  final SonataLayoutSettings layout;
  final SonataAnimationSettings animation;

  /// Gesture name → command name. Treated as immutable; `fromJson` and
  /// [copyWith] copy it into an unmodifiable map.
  final Map<String, String> gestures;

  /// Today's stock template look: system light/dark, deep-purple brand
  /// seed (`0xFF673AB7`, the template's `Colors.deepPurple`), `tonalSpot`,
  /// flat Material 3 defaults everywhere else.
  static const SonataProfile brandPaper = SonataProfile(
    color: SonataColorSettings(
      mode: SonataColorMode.system,
      seedSource: SonataSeedSource.brand,
      manualSeedArgb: 0xFF673AB7,
      variant: 'tonalSpot',
      contrastLevel: 0,
      artworkScope: SonataArtworkScope.off,
      amoled: false,
    ),
  );

  /// Forced dark, true-black AMOLED surfaces, deep indigo brand seed,
  /// immersive player over a gradient, slightly raised contrast.
  static const SonataProfile brandMidnight = SonataProfile(
    color: SonataColorSettings(
      mode: SonataColorMode.dark,
      seedSource: SonataSeedSource.brand,
      manualSeedArgb: 0xFF3949AB,
      variant: 'tonalSpot',
      contrastLevel: 0.3,
      artworkScope: SonataArtworkScope.playerOnly,
      amoled: true,
    ),
    layout: SonataLayoutSettings(
      nowPlaying: SonataNowPlayingLayout.immersive,
      playerBackground: SonataPlayerBackground.gradient,
    ),
  );

  /// Colour derived from artwork everywhere, expressive scheme variant,
  /// rounded shapes, emphasized type, blurred artwork player backdrop.
  static const SonataProfile artworkExpressive = SonataProfile(
    color: SonataColorSettings(
      mode: SonataColorMode.system,
      seedSource: SonataSeedSource.artwork,
      variant: 'expressive',
      artworkScope: SonataArtworkScope.appWide,
    ),
    shape: SonataShapeSettings(
      preset: SonataShapePreset.rounded,
      radiusMultiplier: 1.15,
    ),
    type: SonataTypeSettings(scale: SonataTypeScale.emphasized),
    layout: SonataLayoutSettings(
      nowPlaying: SonataNowPlayingLayout.immersive,
      playerBackground: SonataPlayerBackground.artworkBlur,
      gridExtent: 180,
    ),
  );

  /// Austere grayscale: monochrome variant from a grey seed, sharp
  /// corners, compact type/density, minimal player, no artwork colour.
  static const SonataProfile monochrome = SonataProfile(
    color: SonataColorSettings(
      mode: SonataColorMode.system,
      seedSource: SonataSeedSource.manual,
      manualSeedArgb: 0xFF757575,
      variant: 'monochrome',
      contrastLevel: 0.1,
      artworkScope: SonataArtworkScope.off,
    ),
    shape: SonataShapeSettings(preset: SonataShapePreset.sharp),
    type: SonataTypeSettings(scale: SonataTypeScale.compact),
    density: SonataDensity.compact,
    layout: SonataLayoutSettings(
      nowPlaying: SonataNowPlayingLayout.minimal,
      gridExtent: 144,
    ),
  );

  /// Playful: fruit-salad variant from a coral seed, pill shapes, large
  /// type and spacious density, gradient player, big grid tiles.
  static const SonataProfile fruitSalad = SonataProfile(
    color: SonataColorSettings(
      mode: SonataColorMode.system,
      seedSource: SonataSeedSource.manual,
      manualSeedArgb: 0xFFFF6B6B,
      variant: 'fruitSalad',
      artworkScope: SonataArtworkScope.appWide,
    ),
    shape: SonataShapeSettings(preset: SonataShapePreset.pill),
    type: SonataTypeSettings(scale: SonataTypeScale.large, interfaceScale: 1.1),
    density: SonataDensity.spacious,
    layout: SonataLayoutSettings(
      playerBackground: SonataPlayerBackground.gradient,
      gridExtent: 200,
    ),
  );

  /// Driving: forced dark (AMOLED) with the oversized-target driving
  /// now-playing layout. Gesture bindings stay at [defaultGestures];
  /// selecting it is the UI side of `ContextMode.driving`.
  static const SonataProfile driving = SonataProfile(
    color: SonataColorSettings(
      mode: SonataColorMode.dark,
      seedSource: SonataSeedSource.brand,
      manualSeedArgb: 0xFF673AB7,
      variant: 'tonalSpot',
      artworkScope: SonataArtworkScope.off,
      amoled: true,
    ),
    layout: SonataLayoutSettings(
      nowPlaying: SonataNowPlayingLayout.driving,
      playerBackground: SonataPlayerBackground.gradient,
    ),
  );

  /// All named presets, in picker order.
  static const List<SonataProfile> presets = <SonataProfile>[
    brandPaper,
    brandMidnight,
    artworkExpressive,
    monochrome,
    fruitSalad,
    driving,
  ];

  SonataProfile copyWith({
    SonataColorSettings? color,
    SonataShapeSettings? shape,
    SonataTypeSettings? type,
    SonataDensity? density,
    SonataLayoutSettings? layout,
    SonataAnimationSettings? animation,
    Map<String, String>? gestures,
  }) {
    return SonataProfile(
      color: color ?? this.color,
      shape: shape ?? this.shape,
      type: type ?? this.type,
      density: density ?? this.density,
      layout: layout ?? this.layout,
      animation: animation ?? this.animation,
      gestures: gestures == null
          ? this.gestures
          : Map<String, String>.unmodifiable(gestures),
    );
  }

  /// A copy with every numeric field clamped (NaN → its default) and the
  /// variant name validated.
  SonataProfile normalized() {
    return SonataProfile(
      color: color.normalized(),
      shape: shape.normalized(),
      type: type.normalized(),
      density: density,
      layout: layout.normalized(),
      animation: animation.normalized(),
      gestures: gestures,
    );
  }

  /// Flat dotted-key map; every value is a JSON scalar.
  Map<String, Object?> toJson() {
    final out = <String, Object?>{};
    void putSection(String name, Map<String, Object?> bare) {
      bare.forEach((key, value) => out['$name.$key'] = value);
    }

    putSection('color', color.toJson());
    putSection('shape', shape.toJson());
    putSection('type', type.toJson());
    out['density'] = density.name;
    putSection('layout', layout.toJson());
    putSection('animation', animation.toJson());
    gestures.forEach((key, value) => out['gestures.$key'] = value);
    return out;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SonataProfile &&
          color == other.color &&
          shape == other.shape &&
          type == other.type &&
          density == other.density &&
          layout == other.layout &&
          animation == other.animation &&
          _gesturesEqual(gestures, other.gestures);

  @override
  int get hashCode => Object.hash(
    color,
    shape,
    type,
    density,
    layout,
    animation,
    Object.hashAllUnordered(
      gestures.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );

  @override
  String toString() =>
      'SonataProfile(color: $color, shape: $shape, type: $type, '
      'density: ${density.name}, layout: $layout, animation: $animation, '
      'gestures: $gestures)';
}
