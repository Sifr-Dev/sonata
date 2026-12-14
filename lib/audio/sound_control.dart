import 'dart:convert';
import 'dart:math' as math;

import 'eq_presets.dart';

/// Per-item Sound Control model (Wave 7, Namida "Sound Control" pattern,
/// clean-room): a fully-specified [SoundSettings] profile plus sparse
/// per-track [SoundOverrides] that win field-by-field over the global
/// profile. Pure Dart (no Flutter) so the merge/JSON/clamping rules are
/// unit-testable without a platform engine; `Conductor` owns applying the
/// resolved settings to the just_audio engine.
///
/// Defaults mirror the engine seeds / current global behavior before this
/// feature existed (verified in `just_audio` and the Sound screen):
/// speed 1, pitch 1, volume 1, loudness 0, EQ off, skip-silence off.
class SoundSettings {
  SoundSettings({
    this.eqEnabled = false,
    List<double>? bandGainsDb,
    double loudnessMb = 0,
    double speed = 1,
    double pitch = 1,
    double volume = 1,
    this.skipSilence = false,
  }) : bandGainsDb = _sanitizeBands(bandGainsDb),
       loudnessMb = clampSoundValue(loudnessMb, 0, 0, 1000),
       speed = clampSoundValue(speed, 1, 0.25, 3),
       pitch = clampSoundValue(pitch, 1, 0.5, 2),
       volume = clampSoundValue(volume, 1, 0, 1);

  /// The pre-feature global behavior: everything neutral/off.
  factory SoundSettings.defaults() => SoundSettings();

  /// Whether the device equalizer effect is enabled.
  final bool eqEnabled;

  /// Per-band gains in dB, or null to leave the device bands as they are.
  /// When non-null the list is either device-band gains (applied 1:1,
  /// clamped to the device range at apply time) or the 10 canonical
  /// `eq_presets` gains (mapped by nearest log band at apply time); see
  /// [mapBandGainsDb]. Stored as an unmodifiable copy.
  final List<double>? bandGainsDb;

  /// Loudness-enhancer target gain in millibels (100 mb = 1 dB), 0..1000.
  /// 0 means the enhancer is off. Only non-negative gains are
  /// representable; the legacy Sound screen slider (-6..12 dB) is wired
  /// through [Conductor.setGlobalSound] in a later wave.
  final double loudnessMb;

  /// Playback speed, 0.25..3 (1 = normal).
  final double speed;

  /// Pitch shift factor, 0.5..2 (1 = off).
  final double pitch;

  /// User volume multiplier, 0..1.
  final double volume;

  /// Whether silence is skipped during playback.
  final bool skipSilence;

  SoundSettings copyWith({
    bool? eqEnabled,
    List<double>? bandGainsDb,
    bool clearBandGains = false,
    double? loudnessMb,
    double? speed,
    double? pitch,
    double? volume,
    bool? skipSilence,
  }) => SoundSettings(
    eqEnabled: eqEnabled ?? this.eqEnabled,
    bandGainsDb: clearBandGains ? null : (bandGainsDb ?? this.bandGainsDb),
    loudnessMb: loudnessMb ?? this.loudnessMb,
    speed: speed ?? this.speed,
    pitch: pitch ?? this.pitch,
    volume: volume ?? this.volume,
    skipSilence: skipSilence ?? this.skipSilence,
  );

  /// This fully-specified profile as sparse overrides (every field set,
  /// except [bandGainsDb] when null), e.g. to store it per-track.
  SoundOverrides toOverrides() => SoundOverrides(
    eqEnabled: eqEnabled,
    bandGainsDb: bandGainsDb,
    loudnessMb: loudnessMb,
    speed: speed,
    pitch: pitch,
    volume: volume,
    skipSilence: skipSilence,
  );

  /// Merges [perItem] over this profile; see [resolveSound].
  SoundSettings resolveWith(SoundOverrides? perItem) =>
      resolveSound(global: this, perItem: perItem);

  Map<String, dynamic> toJson() => {
    'eq': eqEnabled,
    if (bandGainsDb != null) 'bands': bandGainsDb,
    'loudMb': loudnessMb,
    'speed': speed,
    'pitch': pitch,
    'vol': volume,
    'skip': skipSilence,
  };

  /// Tolerant parse: missing/invalid fields fall back to the defaults,
  /// numeric fields are clamped (NaN/infinity never survive).
  factory SoundSettings.fromJson(Map<String, dynamic> json) => SoundSettings(
    eqEnabled: _asBool(json['eq']) ?? false,
    bandGainsDb: _asBands(json['bands']),
    loudnessMb: _asDouble(json['loudMb']) ?? 0,
    speed: _asDouble(json['speed']) ?? 1,
    pitch: _asDouble(json['pitch']) ?? 1,
    volume: _asDouble(json['vol']) ?? 1,
    skipSilence: _asBool(json['skip']) ?? false,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SoundSettings &&
          other.eqEnabled == eqEnabled &&
          _listEquals(other.bandGainsDb, bandGainsDb) &&
          other.loudnessMb == loudnessMb &&
          other.speed == speed &&
          other.pitch == pitch &&
          other.volume == volume &&
          other.skipSilence == skipSilence;

  @override
  int get hashCode => Object.hash(
    eqEnabled,
    bandGainsDb == null ? null : Object.hashAll(bandGainsDb!),
    loudnessMb,
    speed,
    pitch,
    volume,
    skipSilence,
  );

  @override
  String toString() =>
      'SoundSettings(eq: $eqEnabled, bands: $bandGainsDb, '
      'loudMb: $loudnessMb, speed: $speed, pitch: $pitch, '
      'vol: $volume, skip: $skipSilence)';
}

/// Sparse per-track overrides over the global [SoundSettings]: a null
/// field means "not set for this track" and falls through to the global
/// value in [resolveSound]. Non-null fields are clamped exactly like
/// [SoundSettings]. An empty band list is normalized to null (unset).
class SoundOverrides {
  SoundOverrides({
    this.eqEnabled,
    List<double>? bandGainsDb,
    double? loudnessMb,
    double? speed,
    double? pitch,
    double? volume,
    this.skipSilence,
  }) : bandGainsDb = _sanitizeBands(bandGainsDb),
       loudnessMb = loudnessMb == null
           ? null
           : clampSoundValue(loudnessMb, 0, 0, 1000),
       speed = speed == null ? null : clampSoundValue(speed, 1, 0.25, 3),
       pitch = pitch == null ? null : clampSoundValue(pitch, 1, 0.5, 2),
       volume = volume == null ? null : clampSoundValue(volume, 1, 0, 1);

  factory SoundOverrides.empty() => SoundOverrides();

  final bool? eqEnabled;
  final List<double>? bandGainsDb;
  final double? loudnessMb;
  final double? speed;
  final double? pitch;
  final double? volume;
  final bool? skipSilence;

  /// Whether no field is set (equivalent to having no override at all).
  bool get isEmpty =>
      eqEnabled == null &&
      bandGainsDb == null &&
      loudnessMb == null &&
      speed == null &&
      pitch == null &&
      volume == null &&
      skipSilence == null;

  /// The effective settings with [global] filling every unset field.
  SoundSettings effective(SoundSettings global) =>
      resolveSound(global: global, perItem: this);

  /// Field-by-field merge: non-null fields of [other] win. Used to patch
  /// a stored override from a future editor UI without a full rewrite.
  SoundOverrides merge(SoundOverrides other) => SoundOverrides(
    eqEnabled: other.eqEnabled ?? eqEnabled,
    bandGainsDb: other.bandGainsDb ?? bandGainsDb,
    loudnessMb: other.loudnessMb ?? loudnessMb,
    speed: other.speed ?? speed,
    pitch: other.pitch ?? pitch,
    volume: other.volume ?? volume,
    skipSilence: other.skipSilence ?? skipSilence,
  );

  /// Only the set fields are written; unset fields are omitted so the
  /// JSON sparse form round-trips back to "unset".
  Map<String, dynamic> toJson() => {
    if (eqEnabled != null) 'eq': eqEnabled,
    if (bandGainsDb != null) 'bands': bandGainsDb,
    if (loudnessMb != null) 'loudMb': loudnessMb,
    if (speed != null) 'speed': speed,
    if (pitch != null) 'pitch': pitch,
    if (volume != null) 'vol': volume,
    if (skipSilence != null) 'skip': skipSilence,
  };

  /// Tolerant parse: missing/invalid fields stay null (unset), numeric
  /// fields are clamped.
  factory SoundOverrides.fromJson(Map<String, dynamic> json) => SoundOverrides(
    eqEnabled: _asBool(json['eq']),
    bandGainsDb: _asBands(json['bands']),
    loudnessMb: _jsonDoubleOrNull(json['loudMb'], 0, 0, 1000),
    speed: _jsonDoubleOrNull(json['speed'], 1, 0.25, 3),
    pitch: _jsonDoubleOrNull(json['pitch'], 1, 0.5, 2),
    volume: _jsonDoubleOrNull(json['vol'], 1, 0, 1),
    skipSilence: _asBool(json['skip']),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SoundOverrides &&
          other.eqEnabled == eqEnabled &&
          _listEquals(other.bandGainsDb, bandGainsDb) &&
          other.loudnessMb == loudnessMb &&
          other.speed == speed &&
          other.pitch == pitch &&
          other.volume == volume &&
          other.skipSilence == skipSilence;

  @override
  int get hashCode => Object.hash(
    eqEnabled,
    bandGainsDb == null ? null : Object.hashAll(bandGainsDb!),
    loudnessMb,
    speed,
    pitch,
    volume,
    skipSilence,
  );

  @override
  String toString() =>
      'SoundOverrides(eq: $eqEnabled, bands: $bandGainsDb, '
      'loudMb: $loudnessMb, speed: $speed, pitch: $pitch, '
      'vol: $volume, skip: $skipSilence)';
}

/// A named, fully-specified [SoundSettings] profile the user can apply
/// globally or to the current track. Names are trimmed by the store /
/// CRUD helpers (see [validateSoundPresetName]).
class SoundPreset {
  const SoundPreset(this.name, this.settings);

  final String name;
  final SoundSettings settings;

  Map<String, dynamic> toJson() => {
    'name': name,
    'settings': settings.toJson(),
  };

  /// Tolerant parse; callers filter out empty names. Missing/invalid
  /// `settings` yield the defaults profile.
  factory SoundPreset.fromJson(Map<String, dynamic> json) => SoundPreset(
    (json['name'] is String ? json['name'] as String : '').trim(),
    json['settings'] is Map<String, dynamic>
        ? SoundSettings.fromJson(json['settings'] as Map<String, dynamic>)
        : SoundSettings.defaults(),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SoundPreset && other.name == name && other.settings == settings;

  @override
  int get hashCode => Object.hash(name, settings);
}

/// Resolves the effective settings for a track: every field set on
/// [perItem] wins, every unset field falls through to [global]. A null
/// [perItem] returns [global] unchanged.
SoundSettings resolveSound({
  required SoundSettings global,
  SoundOverrides? perItem,
}) {
  if (perItem == null) return global;
  return SoundSettings(
    eqEnabled: perItem.eqEnabled ?? global.eqEnabled,
    bandGainsDb: perItem.bandGainsDb ?? global.bandGainsDb,
    loudnessMb: perItem.loudnessMb ?? global.loudnessMb,
    speed: perItem.speed ?? global.speed,
    pitch: perItem.pitch ?? global.pitch,
    volume: perItem.volume ?? global.volume,
    skipSilence: perItem.skipSilence ?? global.skipSilence,
  );
}

/// Engine volume for a track: the ReplayGain linear factor multiplied by
/// the user's sound volume, clamped to 0..1. (Callers that have no Sound
/// Control configured keep the raw ReplayGain factor, which may exceed 1;
/// see `Conductor`.) A NaN ReplayGain factor degrades to the sound volume.
double effectiveGainFor(double replayGainFactor, SoundSettings settings) {
  if (replayGainFactor.isNaN) return settings.volume;
  final gain = replayGainFactor * settings.volume;
  if (gain.isNaN) return settings.volume;
  if (gain == double.infinity) return 1;
  if (gain == double.negativeInfinity) return 0;
  return gain.clamp(0.0, 1.0).toDouble();
}

/// Maps stored band gains onto device band center frequencies, clamped
/// to the device range:
/// - same length as the device bands: applied 1:1;
/// - 10 gains: treated as the canonical `eq_presets` bands and mapped by
///   nearest log band (same rule as `gainsForPreset`);
/// - any other length: nearest-index proportional mapping (best effort).
List<double> mapBandGainsDb(
  List<double> gainsDb,
  List<double> bandFrequenciesHz, {
  required double minDb,
  required double maxDb,
}) {
  if (gainsDb.isEmpty || bandFrequenciesHz.isEmpty) return const [];
  final lo = math.min(minDb, maxDb);
  final hi = math.max(minDb, maxDb);
  double band(int i) => clampSoundValue(gainsDb[i], 0, lo, hi);
  if (gainsDb.length == bandFrequenciesHz.length) {
    return [for (var i = 0; i < gainsDb.length; i++) band(i)];
  }
  if (gainsDb.length == 10) {
    return gainsForPreset(
      (name: '', gains: gainsDb),
      bandFrequenciesHz,
      minDb: lo,
      maxDb: hi,
    );
  }
  return [
    for (var i = 0; i < bandFrequenciesHz.length; i++)
      band(
        (i * gainsDb.length / bandFrequenciesHz.length).round().clamp(
          0,
          gainsDb.length - 1,
        ),
      ),
  ];
}

/// Maximum length of a [SoundPreset] name.
const maxSoundPresetNameLength = 40;

final _presetControlChars = RegExp(r'[\x00-\x1F\x7F-\x9F]');

/// Cleans [name] (control characters stripped, trimmed) and returns it.
/// Throws [ArgumentError] when the cleaned name is empty or too long.
String validateSoundPresetName(String name) {
  final clean = name.replaceAll(_presetControlChars, '').trim();
  if (clean.isEmpty) {
    throw ArgumentError.value(
      name,
      'name',
      'Sound preset name must not be empty',
    );
  }
  if (clean.length > maxSoundPresetNameLength) {
    throw ArgumentError.value(
      name,
      'name',
      'Sound preset name must be at most $maxSoundPresetNameLength characters',
    );
  }
  return clean;
}

/// Finds a preset by name (case-insensitive), or null.
SoundPreset? findSoundPreset(List<SoundPreset> presets, String name) {
  final wanted = name.trim().toLowerCase();
  for (final preset in presets) {
    if (preset.name.toLowerCase() == wanted) return preset;
  }
  return null;
}

/// Returns [presets] with [preset] inserted, replacing any preset of the
/// same name (case-insensitive; the new casing wins). Order-stable.
List<SoundPreset> upsertSoundPreset(
  List<SoundPreset> presets,
  SoundPreset preset,
) {
  final wanted = preset.name.trim().toLowerCase();
  final next = [
    for (final p in presets)
      if (p.name.toLowerCase() != wanted) p,
    preset,
  ];
  return next;
}

/// Returns [presets] without the named preset (case-insensitive).
List<SoundPreset> removeSoundPreset(List<SoundPreset> presets, String name) {
  final wanted = name.trim().toLowerCase();
  return [
    for (final p in presets)
      if (p.name.toLowerCase() != wanted) p,
  ];
}

/// Clamps [value] to [min]..[max]; NaN yields [fallback], infinities
/// clamp to the nearest bound. Also guards a swapped range defensively.
double clampSoundValue(double value, double fallback, double min, double max) {
  final lo = math.min(min, max);
  final hi = math.max(min, max);
  if (value.isNaN) return fallback.clamp(lo, hi).toDouble();
  if (value == double.infinity) return hi;
  if (value == double.negativeInfinity) return lo;
  return value.clamp(lo, hi).toDouble();
}

List<double>? _sanitizeBands(List<double>? bands) {
  if (bands == null || bands.isEmpty) return null;
  return List<double>.unmodifiable([
    for (final gain in bands) clampSoundValue(gain, 0, -24, 24),
  ]);
}

double? _asDouble(Object? value) => value is num ? value.toDouble() : null;

bool? _asBool(Object? value) => value is bool ? value : null;

double? _jsonDoubleOrNull(
  Object? value,
  double fallback,
  double min,
  double max,
) {
  final parsed = _asDouble(value);
  return parsed == null ? null : clampSoundValue(parsed, fallback, min, max);
}

/// Band list parse: non-numeric entries become 0 dB (band positions are
/// preserved); a missing/non-list/empty value is null.
List<double>? _asBands(Object? value) {
  if (value is! List || value.isEmpty) return null;
  return [for (final entry in value) entry is num ? entry.toDouble() : 0.0];
}

bool _listEquals(List<double>? a, List<double>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Encodes the global profile for the `sound.global.v1` prefs key.
String encodeSoundSettings(SoundSettings settings) =>
    jsonEncode(settings.toJson());

/// Decodes the global profile; null/corrupt input yields the defaults.
SoundSettings decodeSoundSettings(String? raw) {
  if (raw == null || raw.isEmpty) return SoundSettings.defaults();
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic>
        ? SoundSettings.fromJson(decoded)
        : SoundSettings.defaults();
  } catch (_) {
    return SoundSettings.defaults();
  }
}

/// Encodes per-track overrides for the `sound.items.v1` prefs key
/// (track id -> overrides). Empty overrides are dropped.
String encodeSoundItems(Map<String, SoundOverrides> items) => jsonEncode({
  for (final entry in items.entries)
    if (!entry.value.isEmpty) entry.key: entry.value.toJson(),
});

/// Decodes per-track overrides; null/corrupt input yields an empty map,
/// malformed entries and empty overrides are skipped.
Map<String, SoundOverrides> decodeSoundItems(String? raw) {
  if (raw == null || raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return {};
    final items = <String, SoundOverrides>{};
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value is! Map<String, dynamic>) continue;
      final overrides = SoundOverrides.fromJson(value);
      if (!overrides.isEmpty) items[entry.key] = overrides;
    }
    return items;
  } catch (_) {
    return {};
  }
}

/// Encodes the preset list for the `sound.presets.v1` prefs key.
String encodeSoundPresets(List<SoundPreset> presets) =>
    jsonEncode([for (final preset in presets) preset.toJson()]);

/// Decodes the preset list; null/corrupt input yields an empty list,
/// malformed entries and empty names are skipped.
List<SoundPreset> decodeSoundPresets(String? raw) {
  if (raw == null || raw.isEmpty) return [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    final presets = <SoundPreset>[];
    for (final entry in decoded) {
      if (entry is! Map<String, dynamic>) continue;
      final preset = SoundPreset.fromJson(entry);
      if (preset.name.isNotEmpty) presets.add(preset);
    }
    return presets;
  } catch (_) {
    return [];
  }
}

/// String-valued prefs persistence for Sound Control state, over plain
/// getter/setter functions so tests can use an in-memory map (or mock
/// `SharedPreferences`) without a platform engine. JSON formats live in
/// the `encode*`/`decode*` helpers above.
///
/// Keys (all versioned):
/// - `sound.global.v1`: the global [SoundSettings] object;
/// - `sound.items.v1`: track id -> [SoundOverrides] object;
/// - `sound.presets.v1`: list of [SoundPreset] objects.
class SoundStore {
  SoundStore({required this.read, required this.write, required this.remove});

  /// Reads a prefs string value, or null when absent.
  final String? Function(String key) read;

  /// Writes a prefs string value.
  final Future<void> Function(String key, String value) write;

  /// Removes a prefs key.
  final Future<void> Function(String key) remove;

  static const globalKey = 'sound.global.v1';
  static const itemsKey = 'sound.items.v1';
  static const presetsKey = 'sound.presets.v1';

  /// Whether a parseable global profile is persisted. Distinguishes
  /// "user configured Sound Control" from "never touched" (defaults),
  /// which the conductor needs to avoid stomping legacy engine state.
  bool get hasGlobal {
    final raw = read(globalKey);
    if (raw == null || raw.isEmpty) return false;
    try {
      return jsonDecode(raw) is Map<String, dynamic>;
    } catch (_) {
      return false;
    }
  }

  SoundSettings loadGlobal() => decodeSoundSettings(read(globalKey));

  Future<void> saveGlobal(SoundSettings settings) =>
      write(globalKey, encodeSoundSettings(settings));

  Map<String, SoundOverrides> loadItems() => decodeSoundItems(read(itemsKey));

  Future<void> saveItems(Map<String, SoundOverrides> items) =>
      write(itemsKey, encodeSoundItems(items));

  List<SoundPreset> loadPresets() => decodeSoundPresets(read(presetsKey));

  Future<void> savePresets(List<SoundPreset> presets) =>
      write(presetsKey, encodeSoundPresets(presets));

  /// Upserts [preset] (name already validated by the caller) and persists.
  /// Returns the new preset list.
  Future<List<SoundPreset>> savePreset(SoundPreset preset) async {
    final next = upsertSoundPreset(loadPresets(), preset);
    await savePresets(next);
    return next;
  }

  /// Removes the named preset (case-insensitive) and persists.
  /// Returns the new preset list.
  Future<List<SoundPreset>> deletePreset(String name) async {
    final next = removeSoundPreset(loadPresets(), name);
    await savePresets(next);
    return next;
  }
}
