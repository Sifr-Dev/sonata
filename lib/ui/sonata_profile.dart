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

enum SonataNowPlayingLayout {
  classic,
  immersive,
  lyricsFirst,
  videoFirst,
  minimal,
}

enum SonataPlayerBackground { none, artworkBlur, gradient }

/// Gesture action ids a surface gesture may dispatch to. `pop` (close the
/// player) and `open` (open the player from the mini-player) extend the
/// Wave-3 list so the defaults below can reproduce the pre-profile
/// behaviour exactly; unknown ids are filtered out on parse.
const sonataGestureActions = <String>[
  'none',
  'playPause',
  'next',
  'previous',
  'toggleLyrics',
  'like',
  'bookmark',
  'openQueue',
  'seekForward10',
  'seekBack10',
  'stopAfterTrack',
  'pop',
  'open',
];

/// The `surface.gesture` keys understood by the player/mini-player.
const sonataGestureKeys = <String>{
  'playerArtwork.swipeStart',
  'playerArtwork.swipeEnd',
  'playerArtwork.swipeDown',
  'playerArtwork.doubleTap',
  'miniplayer.swipeUp',
};

/// Defaults reproducing the pre-profile behaviour exactly (verified against
/// the old `player.dart` artwork detector):
/// horizontal velocity < -120 → next (`swipeEnd`, leftward toward the end),
/// > 120 → previous (`swipeStart`, rightward toward the start),
/// vertical velocity > 160 → pop (`swipeDown`); the mini-player's upward
/// drag (velocity < -100) opens the player. Double-tap did nothing (`none`).
const sonataDefaultGestures = <String, String>{
  'playerArtwork.swipeStart': 'previous',
  'playerArtwork.swipeEnd': 'next',
  'playerArtwork.swipeDown': 'pop',
  'playerArtwork.doubleTap': 'none',
  'miniplayer.swipeUp': 'open',
};

/// Effective gestures for [raw]: the defaults underneath, overridden only by
/// entries whose key is a known surface/gesture and whose action is known.
Map<String, String> _effectiveGestures(Map<String, String> raw) {
  final result = Map<String, String>.from(sonataDefaultGestures);
  for (final entry in raw.entries) {
    if (sonataGestureKeys.contains(entry.key) &&
        sonataGestureActions.contains(entry.value)) {
      result[entry.key] = entry.value;
    }
  }
  return Map.unmodifiable(result);
}

bool _gesturesEqual(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) return false;
  }
  return true;
}

/// Now-playing / player layout section of the profile (Wave 3).
///
/// [gridExtent] is stored only this wave (consumed by a later grid wave);
/// it is clamped to 120..220 here and on parse.
class SonataLayout {
  const SonataLayout({
    this.nowPlaying = SonataNowPlayingLayout.classic,
    this.playerBackground = SonataPlayerBackground.none,
    double gridExtent = 160,
  }) : gridExtent = gridExtent < 120
           ? 120.0
           : (gridExtent > 220 ? 220.0 : gridExtent);

  final SonataNowPlayingLayout nowPlaying;
  final SonataPlayerBackground playerBackground;
  final double gridExtent;

  SonataLayout copyWith({
    SonataNowPlayingLayout? nowPlaying,
    SonataPlayerBackground? playerBackground,
    double? gridExtent,
  }) => SonataLayout(
    nowPlaying: nowPlaying ?? this.nowPlaying,
    playerBackground: playerBackground ?? this.playerBackground,
    gridExtent: gridExtent ?? this.gridExtent,
  );

  Map<String, Object?> toJson() => {
    'nowPlaying': nowPlaying.name,
    'playerBackground': playerBackground.name,
    'gridExtent': gridExtent,
  };

  /// Tolerant parse: unknown layout/background names fall back to
  /// classic/none and [gridExtent] clamps to 120..220 (default 160).
  factory SonataLayout.fromJson(Map<String, Object?> json) => SonataLayout(
    nowPlaying: _enumOr(
      SonataNowPlayingLayout.values,
      json['nowPlaying'] ?? json['nowPlayingLayout'],
      SonataNowPlayingLayout.classic,
    ),
    playerBackground: _enumOr(
      SonataPlayerBackground.values,
      json['playerBackground'],
      SonataPlayerBackground.none,
    ),
    gridExtent: _doubleOr(json['gridExtent'], 160, 120, 220),
  );

  @override
  bool operator ==(Object other) =>
      other is SonataLayout &&
      other.nowPlaying == nowPlaying &&
      other.playerBackground == playerBackground &&
      other.gridExtent == gridExtent;

  @override
  int get hashCode => Object.hash(nowPlaying, playerBackground, gridExtent);

  @override
  String toString() => 'SonataLayout(${toJson()})';
}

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
    this.layout = const SonataLayout(),
    Map<String, String> gestures = sonataDefaultGestures,
  }) : schemaVersion = schemaVersion < 1 ? 1 : schemaVersion,
       // ignore: prefer_initializing_formals
       _gestures = gestures,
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
  /// `state.dart` — the app seed stays brand). Wave 3: immersive layout over
  /// a blurred artwork background (all other presets stay classic/none).
  const SonataProfile.artworkExpressive()
    : this(
        seedSource: SonataSeedSource.artwork,
        variant: 'expressive',
        artworkScope: SonataArtworkScope.playerOnly,
        layout: const SonataLayout(
          nowPlaying: SonataNowPlayingLayout.immersive,
          playerBackground: SonataPlayerBackground.artworkBlur,
        ),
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

  /// Wave-3 layout section (now-playing variant, player background, grid).
  final SonataLayout layout;

  /// Raw gesture map as passed in; see [gestures] for the effective map.
  final Map<String, String> _gestures;

  /// Effective `surface.gesture → actionId` map: [sonataDefaultGestures]
  /// underneath, overridden only by known keys with known actions (unknown
  /// actions/keys are filtered out). Computed through a getter so the
  /// constructor stays `const` (Wave-2 tests rely on that).
  Map<String, String> get gestures => _effectiveGestures(_gestures);

  /// Convenience aliases onto [layout].
  SonataNowPlayingLayout get nowPlayingLayout => layout.nowPlaying;
  SonataPlayerBackground get playerBackground => layout.playerBackground;
  double get gridExtent => layout.gridExtent;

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
    SonataLayout? layout,
    Map<String, String>? gestures,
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
    layout: layout ?? this.layout,
    gestures: gestures ?? _gestures,
  );

  /// JSON-safe form: enum names, ints, doubles and bools only.
  ///
  /// The Wave-3 `layout`/`gestures` sections serialize as flat dotted keys
  /// (`layout.nowPlaying`, `gestures.playerArtwork.swipeEnd`, …) rather than
  /// nested maps, preserving the scalar-only invariant the Wave-2 profile
  /// tests enforce. [fromJson] additionally accepts the nested-map form.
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
    'layout.nowPlaying': layout.nowPlaying.name,
    'layout.playerBackground': layout.playerBackground.name,
    'layout.gridExtent': layout.gridExtent,
    for (final entry in gestures.entries) 'gestures.${entry.key}': entry.value,
  };

  /// Layout section: accepts the nested `layout` map, the flat dotted keys
  /// written by [toJson], and bare top-level aliases (`nowPlayingLayout`,
  /// `playerBackground`, `gridExtent`). Unknown names → classic/none.
  static SonataLayout _layoutFromJson(Map<String, Object?> json) {
    final nested = json['layout'];
    final map = nested is Map
        ? nested.map((k, v) => MapEntry('$k', v))
        : const <String, Object?>{};
    Object? pick(String key, [String? alias]) =>
        map[key] ??
        json['layout.$key'] ??
        (alias == null ? null : json[alias]) ??
        json[key];
    return SonataLayout(
      nowPlaying: _enumOr(
        SonataNowPlayingLayout.values,
        pick('nowPlaying', 'nowPlayingLayout'),
        SonataNowPlayingLayout.classic,
      ),
      playerBackground: _enumOr(
        SonataPlayerBackground.values,
        pick('playerBackground'),
        SonataPlayerBackground.none,
      ),
      gridExtent: _doubleOr(pick('gridExtent'), 160, 120, 220),
    );
  }

  /// Gestures section: accepts the nested `gestures` map (flat dotted keys
  /// or surface → gesture nesting) and flat `gestures.…` top-level keys.
  /// Filtering to known keys/actions and default-filling happen in the
  /// [gestures] getter.
  static Map<String, String> _gesturesFromJson(Map<String, Object?> json) {
    final result = <String, String>{};
    final raw = json['gestures'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final key = '${entry.key}';
        final value = entry.value;
        if (value is String) {
          result[key] = value;
        } else if (value is Map) {
          for (final inner in value.entries) {
            if (inner.value is String) {
              result['$key.${inner.key}'] = inner.value as String;
            }
          }
        }
      }
    }
    for (final entry in json.entries) {
      if (entry.key.startsWith('gestures.') && entry.value is String) {
        result[entry.key.substring('gestures.'.length)] = entry.value as String;
      }
    }
    return result;
  }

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
      layout: _layoutFromJson(json),
      gestures: _gesturesFromJson(json),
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
      other.density == density &&
      other.layout == layout &&
      _gesturesEqual(other.gestures, gestures);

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
    layout,
    Object.hashAll(gestures.entries.map((e) => Object.hash(e.key, e.value))),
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
