/// Pure sound-settings model, merge rules and persistence.
///
/// This file has no Flutter/engine imports so every rule here is unit
/// testable with hand-built fixtures. Persistence goes through injected
/// read/write/remove functions ([SoundStore]) keyed by the `v1` prefs
/// keys below; the [Conductor] wires them to `SharedPreferences`.
///
/// Ownership matters to the Conductor: a track's sound is "owned" when a
/// global setting has been persisted ([SoundStore.hasGlobal]) or a
/// per-item override exists. Unowned tracks keep the legacy behaviour
/// (ReplayGain volume only); owned tracks get the full apply pipeline.
library;

import 'dart:convert';
import 'dart:math' show exp;

// -- prefs keys ---------------------------------------------------------------

const String kSoundGlobalKey = 'sound.global.v1';
const String kSoundItemsKey = 'sound.items.v1';
const String kSoundPresetsKey = 'sound.presets.v1';

// -- clamps -------------------------------------------------------------------

double _clamp(double v, double fallback, double lo, double hi) =>
    v.isFinite ? v.clamp(lo, hi).toDouble() : fallback;

/// User volume slider range: `0.0..1.0`.
double clampSoundVolume(double v) => _clamp(v, 1.0, 0.0, 1.0);

/// Playback speed range accepted by the engine: `0.5..2.0`.
double clampSoundSpeed(double v) => _clamp(v, 1.0, 0.5, 2.0);

/// Pitch ratio range: `0.5..2.0`.
double clampSoundPitch(double v) => _clamp(v, 1.0, 0.5, 2.0);

/// Per-band EQ gain range in decibels: `-15..15`.
double clampEqGainDb(double v) => _clamp(v, 0.0, -15.0, 15.0);

/// Loudness-enhancer target gain range in decibels: `-20..20`.
double clampLoudnessGainDb(double v) => _clamp(v, 0.0, -20.0, 20.0);

/// Parametric/AutoEQ preamp headroom range in decibels: `-12..12`
/// (typically negative: prevents EQ-boost clipping).
double clampPreampDb(double v) => _clamp(v, 0.0, -12.0, 12.0);

/// Linear amplitude factor for a preamp gain in decibels: 10^(dB/20).
double preampGainFactor(double db) =>
    exp(clampPreampDb(db) / 20 * 2.302585092994046);

List<double> clampEqGains(Iterable<double> gains) => [
  for (final g in gains) clampEqGainDb(g),
];

// -- tolerant JSON accessors --------------------------------------------------

double _asDouble(Object? v, double fallback) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim()) ?? fallback;
  return fallback;
}

bool _asBool(Object? v, bool fallback) => v is bool ? v : fallback;

List<double> _asDoubleList(Object? v) {
  if (v is List) {
    return [
      for (final e in v)
        if (e is num)
          e.toDouble()
        else if (e is String && double.tryParse(e) != null)
          double.parse(e),
    ];
  }
  return const [];
}

bool _doubleListsEqual(List<double> a, List<double> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// -- SoundSettings --------------------------------------------------------------

/// A complete, always-resolved sound configuration.
///
/// The const constructor trusts the caller; [clamped] and [fromJson]
/// normalize ranges. [resolveSound] always returns a clamped result.
/// [eqGains] are per-band decibel gains; empty means "band layout
/// unknown yet" (the Conductor pairs them with whatever bands the
/// platform reports).
class SoundSettings {
  const SoundSettings({
    this.volume = 1.0,
    this.speed = 1.0,
    this.pitch = 1.0,
    this.skipSilence = false,
    this.eqEnabled = false,
    this.eqGains = const [],
    this.loudnessEnabled = false,
    this.loudnessGainDb = 0.0,
    this.preampDb = 0.0,
  });

  /// User volume, `0.0..1.0` after clamping.
  final double volume;
  final double speed;
  final double pitch;
  final bool skipSilence;
  final bool eqEnabled;
  final List<double> eqGains;
  final bool loudnessEnabled;
  final double loudnessGainDb;

  /// Parametric preamp (applied as volume factor 10^(dB/20)).
  final double preampDb;

  /// A copy with every numeric field inside its documented range.
  SoundSettings clamped() => SoundSettings(
    volume: clampSoundVolume(volume),
    speed: clampSoundSpeed(speed),
    pitch: clampSoundPitch(pitch),
    skipSilence: skipSilence,
    eqEnabled: eqEnabled,
    eqGains: clampEqGains(eqGains),
    loudnessEnabled: loudnessEnabled,
    loudnessGainDb: clampLoudnessGainDb(loudnessGainDb),
    preampDb: clampPreampDb(preampDb),
  );

  /// [resolveSound] with this as the base.
  SoundSettings applyOverrides(SoundOverrides? overrides) =>
      resolveSound(this, overrides);

  SoundSettings copyWith({
    double? volume,
    double? speed,
    double? pitch,
    bool? skipSilence,
    bool? eqEnabled,
    List<double>? eqGains,
    bool? loudnessEnabled,
    double? loudnessGainDb,
    double? preampDb,
  }) => SoundSettings(
    volume: volume ?? this.volume,
    speed: speed ?? this.speed,
    pitch: pitch ?? this.pitch,
    skipSilence: skipSilence ?? this.skipSilence,
    eqEnabled: eqEnabled ?? this.eqEnabled,
    eqGains: eqGains ?? this.eqGains,
    loudnessEnabled: loudnessEnabled ?? this.loudnessEnabled,
    loudnessGainDb: loudnessGainDb ?? this.loudnessGainDb,
    preampDb: preampDb ?? this.preampDb,
  );

  /// True when every field equals the defaults (EQ gains empty or all 0).
  bool get isDefault =>
      volume == 1.0 &&
      speed == 1.0 &&
      pitch == 1.0 &&
      !skipSilence &&
      !eqEnabled &&
      eqGains.every((g) => g == 0) &&
      !loudnessEnabled &&
      loudnessGainDb == 0 &&
      preampDb == 0;

  Map<String, Object?> toJson() => {
    'volume': volume,
    'speed': speed,
    'pitch': pitch,
    'skipSilence': skipSilence,
    'eqEnabled': eqEnabled,
    'eqGains': eqGains,
    'loudnessEnabled': loudnessEnabled,
    'loudnessGainDb': loudnessGainDb,
    'preampDb': preampDb,
  };

  /// Tolerant decode: missing keys default, numbers may be strings,
  /// everything is clamped.
  factory SoundSettings.fromJson(Map<String, Object?> json) => SoundSettings(
    volume: _asDouble(json['volume'], 1.0),
    speed: _asDouble(json['speed'], 1.0),
    pitch: _asDouble(json['pitch'], 1.0),
    skipSilence: _asBool(json['skipSilence'], false),
    eqEnabled: _asBool(json['eqEnabled'], false),
    eqGains: _asDoubleList(json['eqGains']),
    loudnessEnabled: _asBool(json['loudnessEnabled'], false),
    loudnessGainDb: _asDouble(json['loudnessGainDb'], 0.0),
    preampDb: _asDouble(json['preampDb'], 0.0),
  ).clamped();

  @override
  bool operator ==(Object other) =>
      other is SoundSettings &&
      other.volume == volume &&
      other.speed == speed &&
      other.pitch == pitch &&
      other.skipSilence == skipSilence &&
      other.eqEnabled == eqEnabled &&
      _doubleListsEqual(other.eqGains, eqGains) &&
      other.loudnessEnabled == loudnessEnabled &&
      other.loudnessGainDb == loudnessGainDb &&
      other.preampDb == preampDb;

  @override
  int get hashCode => Object.hash(
    volume,
    speed,
    pitch,
    skipSilence,
    eqEnabled,
    Object.hashAll(eqGains),
    loudnessEnabled,
    loudnessGainDb,
    preampDb,
  );

  @override
  String toString() =>
      'SoundSettings(volume: $volume, speed: $speed, pitch: $pitch, '
      'skipSilence: $skipSilence, eqEnabled: $eqEnabled, eqGains: $eqGains, '
      'loudnessEnabled: $loudnessEnabled, loudnessGainDb: $loudnessGainDb, '
      'preampDb: $preampDb)';
}

// -- SoundOverrides -------------------------------------------------------------

/// Nullable per-field overrides. A null field means "inherit" — this is
/// what makes per-item sound a delta over the global instead of a copy.
class SoundOverrides {
  const SoundOverrides({
    this.volume,
    this.speed,
    this.pitch,
    this.skipSilence,
    this.eqEnabled,
    this.eqGains,
    this.loudnessEnabled,
    this.loudnessGainDb,
    this.preampDb,
  });

  final double? volume;
  final double? speed;
  final double? pitch;
  final bool? skipSilence;
  final bool? eqEnabled;
  final List<double>? eqGains;
  final bool? loudnessEnabled;
  final double? loudnessGainDb;
  final double? preampDb;

  /// Captures every field of [s] (used when applying a preset per-item).
  factory SoundOverrides.fromSettings(SoundSettings s) => SoundOverrides(
    volume: s.volume,
    speed: s.speed,
    pitch: s.pitch,
    skipSilence: s.skipSilence,
    eqEnabled: s.eqEnabled,
    eqGains: List<double>.of(s.eqGains),
    loudnessEnabled: s.loudnessEnabled,
    loudnessGainDb: s.loudnessGainDb,
    preampDb: s.preampDb,
  );

  bool get isEmpty =>
      volume == null &&
      speed == null &&
      pitch == null &&
      skipSilence == null &&
      eqEnabled == null &&
      eqGains == null &&
      loudnessEnabled == null &&
      loudnessGainDb == null &&
      preampDb == null;

  /// A copy with present numeric fields clamped.
  SoundOverrides clamped() => SoundOverrides(
    volume: volume == null ? null : clampSoundVolume(volume!),
    speed: speed == null ? null : clampSoundSpeed(speed!),
    pitch: pitch == null ? null : clampSoundPitch(pitch!),
    skipSilence: skipSilence,
    eqEnabled: eqEnabled,
    eqGains: eqGains == null ? null : clampEqGains(eqGains!),
    loudnessEnabled: loudnessEnabled,
    loudnessGainDb: loudnessGainDb == null
        ? null
        : clampLoudnessGainDb(loudnessGainDb!),
    preampDb: preampDb == null ? null : clampPreampDb(preampDb!),
  );

  /// [other] wins per non-null field.
  SoundOverrides merge(SoundOverrides other) => SoundOverrides(
    volume: other.volume ?? volume,
    speed: other.speed ?? speed,
    pitch: other.pitch ?? pitch,
    skipSilence: other.skipSilence ?? skipSilence,
    eqEnabled: other.eqEnabled ?? eqEnabled,
    eqGains: other.eqGains ?? eqGains,
    loudnessEnabled: other.loudnessEnabled ?? loudnessEnabled,
    loudnessGainDb: other.loudnessGainDb ?? loudnessGainDb,
    preampDb: other.preampDb ?? preampDb,
  );

  Map<String, Object?> toJson() {
    final json = <String, Object?>{};
    if (volume != null) json['volume'] = volume;
    if (speed != null) json['speed'] = speed;
    if (pitch != null) json['pitch'] = pitch;
    if (skipSilence != null) json['skipSilence'] = skipSilence;
    if (eqEnabled != null) json['eqEnabled'] = eqEnabled;
    if (eqGains != null) json['eqGains'] = eqGains;
    if (loudnessEnabled != null) json['loudnessEnabled'] = loudnessEnabled;
    if (loudnessGainDb != null) json['loudnessGainDb'] = loudnessGainDb;
    if (preampDb != null) json['preampDb'] = preampDb;
    return json;
  }

  /// Tolerant decode: only present keys become fields; present numeric
  /// values are clamped.
  factory SoundOverrides.fromJson(Map<String, Object?> json) {
    double? numField(String key) =>
        json.containsKey(key) ? _asDouble(json[key], 0) : null;
    bool? boolField(String key) =>
        json.containsKey(key) ? _asBool(json[key], false) : null;
    return SoundOverrides(
      volume: numField('volume'),
      speed: numField('speed'),
      pitch: numField('pitch'),
      skipSilence: boolField('skipSilence'),
      eqEnabled: boolField('eqEnabled'),
      eqGains: json.containsKey('eqGains')
          ? _asDoubleList(json['eqGains'])
          : null,
      loudnessEnabled: boolField('loudnessEnabled'),
      loudnessGainDb: numField('loudnessGainDb'),
      preampDb: numField('preampDb'),
    ).clamped();
  }

  @override
  bool operator ==(Object other) =>
      other is SoundOverrides &&
      other.volume == volume &&
      other.speed == speed &&
      other.pitch == pitch &&
      other.skipSilence == skipSilence &&
      other.eqEnabled == eqEnabled &&
      _nullableDoubleListsEqual(other.eqGains, eqGains) &&
      other.loudnessEnabled == loudnessEnabled &&
      other.loudnessGainDb == loudnessGainDb &&
      other.preampDb == preampDb;

  @override
  int get hashCode => Object.hash(
    volume,
    speed,
    pitch,
    skipSilence,
    eqEnabled,
    eqGains == null ? null : Object.hashAll(eqGains!),
    loudnessEnabled,
    loudnessGainDb,
    preampDb,
  );
}

bool _nullableDoubleListsEqual(List<double>? a, List<double>? b) {
  if (a == null || b == null) return a == null && b == null;
  return _doubleListsEqual(a, b);
}

// -- Merge ----------------------------------------------------------------------

/// [overrides] win per non-null field over [base]; the result is clamped.
/// A null/empty override yields clamped [base].
SoundSettings resolveSound(SoundSettings base, [SoundOverrides? overrides]) {
  if (overrides == null || overrides.isEmpty) return base.clamped();
  return SoundSettings(
    volume: overrides.volume ?? base.volume,
    speed: overrides.speed ?? base.speed,
    pitch: overrides.pitch ?? base.pitch,
    skipSilence: overrides.skipSilence ?? base.skipSilence,
    eqEnabled: overrides.eqEnabled ?? base.eqEnabled,
    eqGains: overrides.eqGains ?? base.eqGains,
    loudnessEnabled: overrides.loudnessEnabled ?? base.loudnessEnabled,
    loudnessGainDb: overrides.loudnessGainDb ?? base.loudnessGainDb,
    preampDb: overrides.preampDb ?? base.preampDb,
  ).clamped();
}

/// Alias for [resolveSound] (the Player/Sound-screen naming).
SoundSettings applyMerge(SoundSettings base, SoundOverrides? overrides) =>
    resolveSound(base, overrides);

/// [later] wins per non-null field over [earlier].
SoundOverrides mergeOverrides(SoundOverrides earlier, SoundOverrides later) =>
    earlier.merge(later);

// -- SoundPreset ------------------------------------------------------------------

/// A named [SoundSettings] bundle. Names match exactly (after trimming)
/// for save/replace/delete.
class SoundPreset {
  const SoundPreset({required this.name, required this.settings});

  final String name;
  final SoundSettings settings;

  Map<String, Object?> toJson() => {
    'name': name,
    'settings': settings.toJson(),
  };

  factory SoundPreset.fromJson(Map<String, Object?> json) {
    final rawSettings = json['settings'];
    return SoundPreset(
      name: json['name'] is String ? (json['name'] as String).trim() : '',
      settings: rawSettings is Map
          ? SoundSettings.fromJson(rawSettings.map((k, v) => MapEntry('$k', v)))
          : const SoundSettings(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SoundPreset && other.name == name && other.settings == settings;

  @override
  int get hashCode => Object.hash(name, settings);

  @override
  String toString() => 'SoundPreset($name, $settings)';
}

/// Built-in presets shipped with the app (5-band Android EQ layout:
/// ~60 Hz / 230 Hz / 910 Hz / 3.6 kHz / 14 kHz). User presets with the
/// same name shadow these in `Conductor.presets`; deleting a user preset
/// named e.g. `Rock` makes the built-in visible again.
const List<SoundPreset> kBuiltinSoundPresets = [
  SoundPreset(name: 'Flat', settings: SoundSettings()),
  SoundPreset(
    name: 'Rock',
    settings: SoundSettings(eqEnabled: true, eqGains: [5, 3, -1, 3, 6]),
  ),
  SoundPreset(
    name: 'Pop',
    settings: SoundSettings(eqEnabled: true, eqGains: [-2, 2, 4, 2, -1]),
  ),
  SoundPreset(
    name: 'Jazz',
    settings: SoundSettings(eqEnabled: true, eqGains: [3, 2, 1, 2, 3]),
  ),
  SoundPreset(
    name: 'Classical',
    settings: SoundSettings(eqEnabled: true, eqGains: [4, 3, 0, 2, 5]),
  ),
  SoundPreset(
    name: 'Bass boost',
    settings: SoundSettings(
      eqEnabled: true,
      eqGains: [8, 6, 2, 0, 0],
      loudnessEnabled: true,
      loudnessGainDb: 4,
    ),
  ),
];

/// Built-in preset with exactly [name] (trimmed), or null.
SoundPreset? builtinSoundPreset(String name) {
  final key = name.trim();
  for (final preset in kBuiltinSoundPresets) {
    if (preset.name == key) return preset;
  }
  return null;
}

// -- SoundStore -------------------------------------------------------------------

typedef SoundPrefsRead = String? Function(String key);
typedef SoundPrefsWrite = Future<void> Function(String key, String value);
typedef SoundPrefsRemove = Future<void> Function(String key);

/// In-memory cache over the three `sound.*.v1` prefs keys.
///
/// Call [load] once after construction (the Conductor does). Corrupt
/// JSON degrades to "nothing persisted" instead of throwing. The
/// nullable [global] is load-bearing: null means *unowned* (never
/// persisted), which differs from a persisted [SoundSettings.isDefault].
class SoundStore {
  SoundStore({
    required this._read,
    required this._write,
    required this._remove,
  });

  final SoundPrefsRead _read;
  final SoundPrefsWrite _write;
  final SoundPrefsRemove _remove;

  SoundSettings? _global;
  Map<String, SoundOverrides> _items = {};
  List<SoundPreset> _presets = [];

  bool loaded = false;

  void load() {
    _global = _readMap(kSoundGlobalKey) == null
        ? null
        : SoundSettings.fromJson(_readMap(kSoundGlobalKey)!);
    _items = {};
    final rawItems = _readMap(kSoundItemsKey);
    if (rawItems != null) {
      rawItems.forEach((id, value) {
        if (value is Map && id.isNotEmpty) {
          final overrides = SoundOverrides.fromJson(
            value.map((k, v) => MapEntry('$k', v)),
          );
          if (!overrides.isEmpty) _items[id] = overrides;
        }
      });
    }
    _presets = [];
    final raw = _read(kSoundPresetsKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is Map) {
              final preset = SoundPreset.fromJson(
                entry.map((k, v) => MapEntry('$k', v)),
              );
              if (preset.name.isNotEmpty) _presets.add(preset);
            }
          }
        } else if (decoded is Map) {
          // Tolerate a {name: settings} map shape from older writers.
          decoded.forEach((key, value) {
            if (value is Map && '$key'.isNotEmpty) {
              _presets.add(
                SoundPreset(
                  name: '$key',
                  settings: SoundSettings.fromJson(
                    value.map((k, v) => MapEntry('$k', v)),
                  ),
                ),
              );
            }
          });
        }
      } catch (_) {
        _presets = [];
      }
    }
    loaded = true;
  }

  Map<String, Object?>? _readMap(String key) {
    final raw = _read(key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry('$k', v));
      }
    } catch (_) {
      // Corrupt payload == nothing persisted.
    }
    return null;
  }

  /// Persisted global settings, or null when never persisted (unowned).
  SoundSettings? get global => _global;

  /// [global] or the defaults when nothing was persisted.
  SoundSettings get globalOrDefault => _global ?? const SoundSettings();

  bool get hasGlobal => _global != null;

  Map<String, SoundOverrides> get items => Map.unmodifiable(_items);

  List<SoundPreset> get presets => List.unmodifiable(_presets);

  SoundOverrides? itemFor(String trackId) => _items[trackId];

  SoundPreset? presetFor(String name) {
    final key = name.trim();
    for (final preset in _presets) {
      if (preset.name == key) return preset;
    }
    return null;
  }

  Future<void> saveGlobal(SoundSettings settings) async {
    _global = settings.clamped();
    await _write(kSoundGlobalKey, jsonEncode(_global!.toJson()));
  }

  Future<void> clearGlobal() async {
    _global = null;
    await _remove(kSoundGlobalKey);
  }

  /// Stores [overrides] for [trackId]; an empty override clears the item.
  Future<void> saveItem(String trackId, SoundOverrides overrides) async {
    if (trackId.isEmpty) return;
    final clamped = overrides.clamped();
    if (clamped.isEmpty) {
      await clearItem(trackId);
      return;
    }
    _items[trackId] = clamped;
    await _persistItems();
  }

  Future<void> clearItem(String trackId) async {
    if (_items.remove(trackId) == null) return;
    await _persistItems();
  }

  Future<void> _persistItems() => _write(
    kSoundItemsKey,
    jsonEncode({
      for (final entry in _items.entries) entry.key: entry.value.toJson(),
    }),
  );

  /// Inserts or replaces (by trimmed exact name) a user preset.
  Future<void> savePreset(SoundPreset preset) async {
    final name = preset.name.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(
        preset.name,
        'preset.name',
        'must not be empty',
      );
    }
    final stored = SoundPreset(name: name, settings: preset.settings.clamped());
    final i = _presets.indexWhere((p) => p.name == name);
    if (i >= 0) {
      _presets[i] = stored;
    } else {
      _presets.add(stored);
    }
    await _persistPresets();
  }

  Future<void> deletePreset(String name) async {
    final key = name.trim();
    final before = _presets.length;
    _presets = [
      for (final p in _presets)
        if (p.name != key) p,
    ];
    if (_presets.length != before) await _persistPresets();
  }

  Future<void> _persistPresets() => _write(
    kSoundPresetsKey,
    jsonEncode([for (final p in _presets) p.toJson()]),
  );
}
