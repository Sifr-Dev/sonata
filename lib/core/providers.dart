/// Sonata application provider graph (Riverpod).
///
/// Roots ([appDatabaseProvider], [prefsProvider], [conductorProvider]) use
/// the throw-if-unset pattern: `main()` overrides them before `runApp`, and
/// reading one without an override fails loudly instead of silently
/// constructing a second database / conductor.
///
/// Persistence keys (SharedPreferences):
/// * profile: [kSonataProfilePrefsKey] — JSON string of the flat dotted
///   map from `SonataProfile.toJson()` (legacy tolerant via
///   `SonataProfile.fromJson`).
/// * name: [kSonataNamePrefsKey] (`'name'`)
/// * locale: [kSonataLanguagePrefsKey] (`'language'`, `'en'`/`'ar'`)
/// * onboarding: [kSonataOnboardingPrefsKey] (`'onboardingDone'`, bool)
/// * scan generation: [kSonataScanGenerationPrefsKey] (`'scanGeneration'`)
///
/// Native `sonata/library` MethodChannel contracts (implemented by the
/// Kotlin agent to match this file):
/// * `artwork` — args `{'id': String, 'size': int}` → `Uint8List?`
///   (raw bytes); null when the track has no artwork.
/// * `waveform` — args `{'id': String}` → `List<double>`/`List<num>` of
///   peak amplitudes; null/empty when unavailable.
/// * `scan` — no args → `List<Map>` of MediaStore rows, each converted
///   with `Track.deviceRow` (see `lib/domain/track.dart` for the keys).
/// * `mediaGeneration` — no args → int/String generation token that
///   changes whenever the MediaStore library changes.
///
/// The `Conductor` type comes from `lib/audio/conductor.dart` (parallel
/// agent, same wave). As landed it exposes `Stream<int> get updates`
/// (broadcast revision counter, plus a sync `revision` getter) and a
/// named-parameter constructor whose track-repository parameter is
/// `tracksRepo` and which takes no `TransitionRepository` (see main).
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/conductor.dart';
import '../data/backup.dart'
    show listensSection, playlistsSection, settingsSection;
import '../data/backup_auto.dart';
import '../data/db/app_db.dart';
import '../data/db/repositories.dart';
import '../data/party/party_controller.dart';
import '../domain/track.dart';
import 'profile/sonata_profile.dart';
import 'theme/sonata_theme.dart';

// ---------------------------------------------------------------------------
// Persistence keys
// ---------------------------------------------------------------------------

const String kSonataProfilePrefsKey = 'sonata.profile.v1';
const String kSonataNamePrefsKey = 'name';
const String kSonataLanguagePrefsKey = 'language';
const String kSonataOnboardingPrefsKey = 'onboardingDone';
const String kSonataScanGenerationPrefsKey = 'scanGeneration';

/// MethodChannel name shared with the Kotlin `MainActivity` side.
const String kSonataLibraryChannel = 'sonata/library';

// ---------------------------------------------------------------------------
// Roots (throw-if-unset; overridden by main())
// ---------------------------------------------------------------------------

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw StateError(
    'appDatabaseProvider was not overridden; main() must provide AppDatabase',
  );
});

final prefsProvider = Provider<SharedPreferences>((ref) {
  throw StateError(
    'prefsProvider was not overridden; main() must provide SharedPreferences',
  );
});

final conductorProvider = Provider<Conductor>((ref) {
  throw StateError(
    'conductorProvider was not overridden; main() must provide Conductor',
  );
});

/// LAN party controller (Wave 5): host/guest transport bound to the
/// conductor through the party playback gate. Disposed with its scope.
final partyControllerProvider = Provider<PartyController>((ref) {
  var defaultName = 'Sonata';
  try {
    // Prefs may be absent in unit tests; fall back silently.
    // ignore: invalid_use_of_protected_member
    final prefs = ref.read(prefsProvider);
    defaultName = prefs.getString(kSonataNamePrefsKey) ?? 'Sonata';
  } catch (_) {}
  final controller = PartyController(
    conductor: ref.watch(conductorProvider),
    trackById: (id) => ref.read(trackRepositoryProvider).byId(id),
    loadTracks: () => ref.read(trackRepositoryProvider).available(),
    deviceName: defaultName,
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// The native library channel, overridable in tests.
final libraryChannelProvider = Provider<MethodChannel>(
  (ref) => const MethodChannel(kSonataLibraryChannel),
);

// ---------------------------------------------------------------------------
// Repository providers (Drift impls derived from appDatabaseProvider)
// ---------------------------------------------------------------------------

final trackRepositoryProvider = Provider<TrackRepository>(
  (ref) => DriftTrackRepository(ref.watch(appDatabaseProvider)),
);

final playlistRepositoryProvider = Provider<PlaylistRepository>(
  (ref) => DriftPlaylistRepository(ref.watch(appDatabaseProvider)),
);

final listenRepositoryProvider = Provider<ListenRepository>(
  (ref) => DriftListenRepository(ref.watch(appDatabaseProvider)),
);

final lyricsRepositoryProvider = Provider<LyricsRepository>(
  (ref) => DriftLyricsRepository(ref.watch(appDatabaseProvider)),
);

final bookmarkRepositoryProvider = Provider<BookmarkRepository>(
  (ref) => DriftBookmarkRepository(ref.watch(appDatabaseProvider)),
);

final transitionRepositoryProvider = Provider<TransitionRepository>(
  (ref) => DriftTransitionRepository(ref.watch(appDatabaseProvider)),
);

// ---------------------------------------------------------------------------
// Settings (profile + name + locale + onboarding)
// ---------------------------------------------------------------------------

/// Immutable settings state persisted in SharedPreferences.
class SettingsState {
  const SettingsState({
    required this.profile,
    this.name = '',
    this.locale = const Locale('en'),
    this.onboardingDone = false,
  });

  /// Fallback used while the persisted settings are still loading (or when
  /// reading synchronously before the notifier completes).
  static const SettingsState fallback = SettingsState(profile: SonataProfile());

  final SonataProfile profile;
  final String name;
  final Locale locale;
  final bool onboardingDone;

  SettingsState copyWith({
    SonataProfile? profile,
    String? name,
    Locale? locale,
    bool? onboardingDone,
  }) {
    return SettingsState(
      profile: profile ?? this.profile,
      name: name ?? this.name,
      locale: locale ?? this.locale,
      onboardingDone: onboardingDone ?? this.onboardingDone,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SettingsState &&
          other.profile == profile &&
          other.name == name &&
          other.locale == locale &&
          other.onboardingDone == onboardingDone;

  @override
  int get hashCode => Object.hash(profile, name, locale, onboardingDone);

  @override
  String toString() =>
      'SettingsState(name: $name, locale: $locale, '
      'onboardingDone: $onboardingDone, profile: $profile)';
}

/// Encodes [profile] (normalized) as the JSON string stored under
/// [kSonataProfilePrefsKey].
String encodeSonataProfile(SonataProfile profile) =>
    jsonEncode(profile.normalized().toJson());

/// Tolerant decode of the persisted profile JSON. Null/empty/corrupt
/// values fall back to `SonataProfile.fromJson` defaults.
SonataProfile decodeSonataProfile(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return SonataProfile.fromJson(const <String, dynamic>{});
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return SonataProfile.fromJson(
        decoded.map((key, value) => MapEntry(key.toString(), value)),
      );
    }
  } catch (_) {
    // Corrupt persisted JSON falls through to defaults below.
  }
  return SonataProfile.fromJson(const <String, dynamic>{});
}

/// `'ar'` → Arabic locale; everything else → English (app default).
Locale localeFromLanguageCode(String? code) =>
    Locale(code?.trim().toLowerCase() == 'ar' ? 'ar' : 'en');

/// Persists only `'ar'`/`'en'`: unsupported locales map to English.
String languageCodeForLocale(Locale locale) =>
    locale.languageCode.toLowerCase() == 'ar' ? 'ar' : 'en';

String? _readLanguageCode(SharedPreferences prefs) {
  try {
    return prefs.getString(kSonataLanguagePrefsKey);
  } catch (_) {
    return null;
  }
}

/// Reads the whole [SettingsState] from [prefs] (pure w.r.t. the store).
SettingsState loadSettingsState(SharedPreferences prefs) {
  return SettingsState(
    profile: decodeSonataProfile(prefs.getString(kSonataProfilePrefsKey)),
    name: prefs.getString(kSonataNamePrefsKey) ?? '',
    locale: localeFromLanguageCode(_readLanguageCode(prefs)),
    onboardingDone: prefs.getBool(kSonataOnboardingPrefsKey) ?? false,
  );
}

class SettingsNotifier extends AsyncNotifier<SettingsState> {
  SharedPreferences get _prefs => ref.read(prefsProvider);

  SettingsState get _current => state.value ?? loadSettingsState(_prefs);

  @override
  Future<SettingsState> build() async => loadSettingsState(_prefs);

  /// Persists [profile] (normalized) and updates state.
  Future<void> saveProfile(SonataProfile profile) async {
    final normalized = profile.normalized();
    await _prefs.setString(
      kSonataProfilePrefsKey,
      encodeSonataProfile(normalized),
    );
    state = AsyncData(_current.copyWith(profile: normalized));
  }

  Future<void> setName(String name) async {
    final trimmed = name.trim();
    await _prefs.setString(kSonataNamePrefsKey, trimmed);
    state = AsyncData(_current.copyWith(name: trimmed));
  }

  /// Persists [locale] as `'ar'`/`'en'` under the `language` key.
  Future<void> setLocale(Locale locale) async {
    final resolved = Locale(languageCodeForLocale(locale));
    await _prefs.setString(kSonataLanguagePrefsKey, resolved.languageCode);
    state = AsyncData(_current.copyWith(locale: resolved));
  }

  Future<void> setOnboardingDone(bool done) async {
    await _prefs.setBool(kSonataOnboardingPrefsKey, done);
    state = AsyncData(_current.copyWith(onboardingDone: done));
  }

  /// Welcome-screen completion: optionally records [name], then marks
  /// onboarding done (the router guard then redirects off `/welcome`).
  Future<void> completeOnboarding({String? name}) async {
    if (name != null) await setName(name);
    await setOnboardingDone(true);
  }
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, SettingsState>(
  SettingsNotifier.new,
);

// ---------------------------------------------------------------------------
// Theme resolution (light/dark/active from the persisted profile)
// ---------------------------------------------------------------------------

/// Brand seed for light mode (`SonataProfile.brandPaper`, deep purple).
const int kSonataBrandLightSeedArgb = 0xFF673AB7;

/// Brand seed for dark mode (`SonataProfile.brandMidnight`, deep indigo).
const int kSonataBrandDarkSeedArgb = 0xFF3949AB;

int _brandSeedArgbFor(Brightness brightness) => brightness == Brightness.dark
    ? kSonataBrandDarkSeedArgb
    : kSonataBrandLightSeedArgb;

/// Resolves the profile colour mode against the platform brightness.
Brightness resolveSonataBrightness(
  SonataColorMode mode,
  Brightness platformBrightness,
) {
  return switch (mode) {
    SonataColorMode.system => platformBrightness,
    SonataColorMode.light => Brightness.light,
    SonataColorMode.dark => Brightness.dark,
  };
}

/// Resolves the seed ARGB for [profile] at [brightness] (pure).
///
/// * manual → `manualSeedArgb` (brand constant for [brightness] if unset)
/// * brand → the preset seed carried in `manualSeedArgb` (`brandPaper`
///   0xFF673AB7 / `brandMidnight` 0xFF3949AB), else the per-brightness
///   brand constant
/// * artwork → brand constant here; app-level artwork seed wiring
///   (including `artworkScope == appWide`) is a later wave
/// * wallpaper → brand constant stub (platform wallpaper seed wiring is
///   a later wave)
int resolveSonataSeedArgb(SonataProfile profile, Brightness brightness) {
  final manual = profile.color.manualSeedArgb;
  return switch (profile.color.seedSource) {
    SonataSeedSource.manual => manual ?? _brandSeedArgbFor(brightness),
    SonataSeedSource.brand => manual ?? _brandSeedArgbFor(brightness),
    SonataSeedSource.artwork => _brandSeedArgbFor(brightness),
    SonataSeedSource.wallpaper => _brandSeedArgbFor(brightness),
  };
}

/// [resolveSonataSeedArgb] as a [Color].
Color resolveSonataSeed(SonataProfile profile, Brightness brightness) =>
    Color(resolveSonataSeedArgb(profile, brightness));

/// Platform brightness, overridable in tests (widgets/tests without a
/// binding fall back to light).
final platformBrightnessProvider = Provider<Brightness>((ref) {
  try {
    return WidgetsBinding.instance.platformDispatcher.platformBrightness;
  } catch (_) {
    return Brightness.light;
  }
});

SettingsState _settingsOf(Ref ref) =>
    ref.watch(settingsProvider).value ?? SettingsState.fallback;

ThemeData _themeForBrightness(Ref ref, Brightness brightness) {
  final settings = _settingsOf(ref);
  final profile = settings.profile.normalized();
  var theme = buildSonataThemeFromProfile(
    profile,
    brightness: brightness,
    seed: resolveSonataSeed(profile, brightness),
  );
  if (settings.locale.languageCode == 'ar') {
    final fixed = applyArabicTextFixes(theme.textTheme);
    theme = theme.copyWith(textTheme: fixed, primaryTextTheme: fixed);
  }
  return theme;
}

/// Light theme derived from the persisted profile (AMOLED ignored in
/// light mode by the theme factory).
final lightThemeProvider = Provider<ThemeData>(
  (ref) => _themeForBrightness(ref, Brightness.light),
);

/// Dark theme derived from the persisted profile (AMOLED ramp applied
/// by the theme factory when `profile.color.amoled` is set).
final darkThemeProvider = Provider<ThemeData>(
  (ref) => _themeForBrightness(ref, Brightness.dark),
);

/// The active theme: profile mode resolved against the platform
/// brightness ([platformBrightnessProvider]).
final themeProvider = Provider<ThemeData>((ref) {
  final settings = _settingsOf(ref);
  final brightness = resolveSonataBrightness(
    settings.profile.color.mode,
    ref.watch(platformBrightnessProvider),
  );
  return _themeForBrightness(ref, brightness);
});

/// MaterialApp `themeMode` derived from the profile colour mode.
final themeModeProvider = Provider<ThemeMode>((ref) {
  final mode = _settingsOf(ref).profile.color.mode;
  return switch (mode) {
    SonataColorMode.system => ThemeMode.system,
    SonataColorMode.light => ThemeMode.light,
    SonataColorMode.dark => ThemeMode.dark,
  };
});

// ---------------------------------------------------------------------------
// Artwork (in-memory LRU) + waveform
// ---------------------------------------------------------------------------

/// Source of embedded/device artwork bytes.
///
/// Native contract: channel `sonata/library`, method `artwork`, args
/// `{'id': id, 'size': size}` → raw bytes (`Uint8List?`); null when the
/// track has no artwork. The Kotlin agent implements to this contract.
abstract class ArtworkSource {
  Future<Uint8List?> artwork(String id, {int size = 512});
}

/// [ArtworkSource] backed by the `sonata/library` MethodChannel.
class MethodChannelArtworkSource implements ArtworkSource {
  const MethodChannelArtworkSource([
    this._channel = const MethodChannel(kSonataLibraryChannel),
  ]);

  final MethodChannel _channel;

  @override
  Future<Uint8List?> artwork(String id, {int size = 512}) {
    return _channel.invokeMethod<Uint8List>('artwork', <String, Object?>{
      'id': id,
      'size': size,
    });
  }
}

final artworkSourceProvider = Provider<ArtworkSource>(
  (ref) => const MethodChannelArtworkSource(),
);

/// Buckets a requested artwork pixel [size] onto the cache/fetch ladder
/// (capped at 2048) so nearby sizes share one bitmap. Pure.
int artworkBucketForSize(int size) {
  if (size <= 128) return 128;
  if (size <= 256) return 256;
  if (size <= 512) return 512;
  if (size <= 1024) return 1024;
  return 2048;
}

/// In-memory LRU cache for artwork bytes (least-recently-used eviction,
/// byte-capped). Pure Dart; keys are `({id, bucket})` records.
class ArtworkLruCache {
  ArtworkLruCache([int maxBytes = defaultMaxBytes])
    : maxBytes = maxBytes < 0 ? 0 : maxBytes;

  static const int defaultMaxBytes = 40 * 1024 * 1024;

  final int maxBytes;
  final LinkedHashMap<({String id, int bucket}), Uint8List> _entries =
      LinkedHashMap<({String id, int bucket}), Uint8List>();
  int _bytes = 0;

  int get byteSize => _bytes;
  int get length => _entries.length;

  /// Returns cached bytes for [key], marking it most-recently-used.
  Uint8List? get(({String id, int bucket}) key) {
    final value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value;
    return value;
  }

  /// Stores [bytes] under [key], evicting LRU entries until it fits.
  /// Oversized entries (larger than the whole cache) are not stored.
  void put(({String id, int bucket}) key, Uint8List bytes) {
    final existing = _entries.remove(key);
    if (existing != null) _bytes -= existing.length;
    if (bytes.length > maxBytes) return;
    while (_bytes + bytes.length > maxBytes && _entries.isNotEmpty) {
      final lru = _entries.entries.first;
      _entries.remove(lru.key);
      _bytes -= lru.value.length;
    }
    _entries[key] = bytes;
    _bytes += bytes.length;
  }

  void clear() {
    _entries.clear();
    _bytes = 0;
  }
}

final artworkCacheProvider = Provider<ArtworkLruCache>(
  (ref) => ArtworkLruCache(),
);

/// Artwork bytes for `({id, bucket})`, served through the LRU cache.
/// The bucket is a pixel size (see [artworkBucketForSize]); it is sent
/// to the native side as `size`.
final artworkProvider =
    FutureProvider.family<Uint8List?, ({String id, int bucket})>((
      ref,
      arg,
    ) async {
      final cache = ref.read(artworkCacheProvider);
      final hit = cache.get(arg);
      if (hit != null) return hit;
      final bytes = await ref
          .read(artworkSourceProvider)
          .artwork(arg.id, size: arg.bucket);
      if (bytes != null) cache.put(arg, bytes);
      return bytes;
    });

/// Waveform peaks for a track id via the `sonata/library` channel
/// (`waveform`, args `{'id': id}` → list of numbers). Null when the
/// native side has no waveform (or the channel is unavailable).
final waveformProvider = FutureProvider.family<List<double>?, String>((
  ref,
  id,
) async {
  final channel = ref.read(libraryChannelProvider);
  final Object? raw;
  try {
    raw = await channel.invokeMethod<Object?>('waveform', <String, Object?>{
      'id': id,
    });
  } on MissingPluginException {
    return null;
  }
  if (raw is List) {
    return [
      for (final entry in raw)
        entry is num ? entry.toDouble() : double.tryParse('$entry') ?? 0,
    ];
  }
  return null;
});

// ---------------------------------------------------------------------------
// Device collection (MediaStore scan sync)
// ---------------------------------------------------------------------------

/// Whether the device scan can be skipped: a known [generation] equal
/// to the [lastGeneration] persisted at the last successful scan, and
/// the repository already holds tracks. Pure.
bool shouldSkipScan(
  Object? generation,
  Object? lastGeneration,
  bool hasTracks,
) {
  if (!hasTracks) return false;
  if (generation == null || lastGeneration == null) return false;
  return generation.toString() == lastGeneration.toString();
}

String? _readScanGeneration(SharedPreferences prefs) {
  try {
    final asInt = prefs.getInt(kSonataScanGenerationPrefsKey);
    if (asInt != null) return asInt.toString();
  } catch (_) {
    // Stored as a string below; fall through.
  }
  try {
    return prefs.getString(kSonataScanGenerationPrefsKey);
  } catch (_) {
    return null;
  }
}

Future<void> _writeScanGeneration(
  SharedPreferences prefs,
  String generation,
) async {
  final asInt = int.tryParse(generation);
  if (asInt != null) {
    await prefs.setInt(kSonataScanGenerationPrefsKey, asInt);
  } else {
    await prefs.setString(kSonataScanGenerationPrefsKey, generation);
  }
}

List<Track> _tracksFromScanPayload(Object? raw) {
  if (raw is! List) return const [];
  final tracks = <Track>[];
  for (final entry in raw) {
    if (entry is Map) {
      tracks.add(
        Track.deviceRow(
          entry.map((key, value) => MapEntry(key.toString(), value)),
        ),
      );
    }
  }
  return tracks;
}

/// Whether the native media permission is currently granted. Updated by
/// the collection scan flow; empty states use it to show an Allow button.
class MediaPermissionNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final mediaPermissionProvider = NotifierProvider<MediaPermissionNotifier, bool>(
  MediaPermissionNotifier.new,
);

class CollectionNotifier extends AsyncNotifier<List<Track>> {
  TrackRepository get _tracks => ref.read(trackRepositoryProvider);
  SharedPreferences get _prefs => ref.read(prefsProvider);
  MethodChannel get _channel => ref.read(libraryChannelProvider);

  @override
  Future<List<Track>> build() async {
    try {
      return await _syncFromDevice(force: false);
    } catch (_) {
      // Startup must not brick on a scan failure (e.g. no native side);
      // serve whatever the repository already holds.
      return _tracks.available();
    }
  }

  /// Forces a device rescan and reloads state. Channel/scan errors are
  /// surfaced as [AsyncError] state (previous value is retained by
  /// Riverpod for display continuity where available).
  Future<void> scan() async {
    try {
      final fresh = await _syncFromDevice(force: true);
      state = AsyncData(fresh);
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
    }
  }

  /// Asks the native side for media access (prompts on Android when
  /// [request] is true). Desktop/tests without the channel are treated
  /// as granted. Updates [mediaPermissionProvider] for empty states.
  Future<bool> _ensureMediaAccess({required bool request}) async {
    try {
      final granted =
          await _channel.invokeMethod<bool>('access', request) ?? !request;
      ref.read(mediaPermissionProvider.notifier).set(granted);
      return granted;
    } on MissingPluginException {
      ref.read(mediaPermissionProvider.notifier).set(true);
      return true;
    } catch (_) {
      ref.read(mediaPermissionProvider.notifier).set(false);
      return false;
    }
  }

  Future<List<Track>> _syncFromDevice({required bool force}) async {
    final current = await _tracks.available();

    // Permission first: without it the MediaStore scan returns nothing
    // and the library looks permanently empty. Prompting here makes the
    // system dialog appear on first scan (post-onboarding) and whenever
    // the user taps Scan from an empty state.
    if (!await _ensureMediaAccess(request: true)) {
      return current;
    }

    String? generation;
    try {
      generation = (await _channel.invokeMethod<Object?>('mediaGeneration'))
          ?.toString();
    } catch (_) {
      generation = null;
    }

    if (!force &&
        shouldSkipScan(
          generation,
          _readScanGeneration(_prefs),
          current.isNotEmpty,
        )) {
      return current;
    }

    final Object? raw;
    try {
      raw = await _channel.invokeMethod<Object?>('scan');
    } on MissingPluginException {
      // No native library side (desktop/tests): keep the DB as-is.
      return current;
    }
    if (raw == null) return current;

    // Scan filters from Settings → Library (consumed here so filtered
    // tracks never enter the DB; vanishing ids fall out via the diff
    // below and become unavailable).
    final excludedFolders = (_prefs.getString('excluded') ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    final minMs = _prefs.getInt('minMs') ?? 0;
    final minBytes = (_prefs.getInt('minKb') ?? 0) * 1024;
    final includedFolders = (_prefs.getString('included') ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    final respectNoMedia = _prefs.getBool('library.respectNoMedia.v1') ?? true;
    final noMediaFolders = <String>{};
    bool folderBlocked(String folder) {
      if (folder.isEmpty || !respectNoMedia) return false;
      if (noMediaFolders.contains(folder)) return true;
      try {
        if (File('$folder/.nomedia').existsSync()) {
          noMediaFolders.add(folder);
          return true;
        }
      } catch (_) {
        // Unreadable folder: treat as not blocked.
      }
      return false;
    }

    final scanned = _tracksFromScanPayload(raw).where((t) {
      if (includedFolders.isNotEmpty &&
          !includedFolders.any(
            (f) =>
                t.folder == f ||
                t.folder.startsWith('$f/') ||
                t.path.startsWith('$f/'),
          )) {
        return false;
      }
      if (excludedFolders.any(
        (f) => t.folder == f || t.folder.startsWith('$f/'),
      )) {
        return false;
      }
      if (folderBlocked(t.folder)) return false;
      if (minMs > 0 && t.ms < minMs) return false;
      if (minBytes > 0 && t.sizeBytes < minBytes) return false;
      return true;
    }).toList();
    final scannedIds = <String>{for (final track in scanned) track.id};

    await _tracks.upsertAll(scanned);
    // upsertAll preserves the stored `available` flag for existing rows,
    // so explicitly restore tracks that reappear in this scan.
    if (scannedIds.isNotEmpty) {
      await _tracks.setAvailable(scannedIds.toList(), true);
    }
    // Mirror semantics: ids that vanished from MediaStore become
    // unavailable (rows are retained for playlists/stats).
    final gone = [
      for (final track in current)
        if (!scannedIds.contains(track.id)) track.id,
    ];
    if (gone.isNotEmpty) await _tracks.setAvailable(gone, false);

    if (generation != null) {
      await _writeScanGeneration(_prefs, generation);
    }
    return _tracks.available();
  }
}

final collectionProvider =
    AsyncNotifierProvider<CollectionNotifier, List<Track>>(
      CollectionNotifier.new,
    );

// ---------------------------------------------------------------------------
// Shelves (named playlists)
// ---------------------------------------------------------------------------

class ShelvesNotifier extends AsyncNotifier<Map<String, List<Track>>> {
  PlaylistRepository get _playlists => ref.read(playlistRepositoryProvider);

  @override
  Future<Map<String, List<Track>>> build() => _load();

  Future<Map<String, List<Track>>> _load() async {
    List<String> names;
    try {
      names = await _playlists.watchListNames().first;
    } catch (_) {
      names = await _playlists.listNames();
    }
    final shelves = <String, List<Track>>{};
    for (final name in names) {
      shelves[name] = await _playlists.entries(name);
    }
    return shelves;
  }

  /// Replaces shelf [name] with [tracks] and refreshes state.
  Future<void> save(String name, List<Track> tracks) async {
    await _playlists.replaceEntries(name, tracks);
    try {
      state = AsyncData(await _load());
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
    }
  }
}

/// SNBK auto-backup runner (production wiring): collects settings +
/// playlists + smart rules + listen aggregates, encrypts when a
/// password is stored in secure storage, writes app-private file.
final backupAutoRunnerProvider = Provider<BackupAutoRunner>((ref) {
  const secure = FlutterSecureStorage();
  return BackupAutoRunner(
    prefs: ref.read(prefsProvider),
    collectSections: () async {
      final prefs = ref.read(prefsProvider);
      final shelves = await ref.read(shelvesProvider.future);
      final aggregates = await ref
          .read(listenRepositoryProvider)
          .aggregates(limit: 10000);
      final sections = <String, Object?>{
        'settings': settingsSection(backupAutoSettingsSection(prefs)),
        'playlists': playlistsSection([
          for (final e in shelves.entries)
            (name: e.key, trackIds: [for (final t in e.value) t.id]),
        ]),
        'listens': listensSection({
          for (final a in aggregates)
            a.trackId: (count: a.count, seconds: a.seconds, lastMs: a.lastMs),
        }),
      };
      final smart = prefs.getString('smart.playlists.v1');
      if (smart != null) sections['smart'] = smart;
      return sections;
    },
    writeBytes: (bytes) async {
      final dir = await getApplicationDocumentsDirectory();
      await File('${dir.path}/$kBackupAutoFileName')
          .writeAsBytes(bytes, flush: true);
    },
    readPassword: () => secure.read(key: kBackupAutoPasswordKey),
  );
});

/// Secure-storage handle for the auto-backup password field.
const FlutterSecureStorage backupAutoSecureStorage = FlutterSecureStorage();

final shelvesProvider =
    AsyncNotifierProvider<ShelvesNotifier, Map<String, List<Track>>>(
      ShelvesNotifier.new,
    );

// ---------------------------------------------------------------------------
// Listening history
// ---------------------------------------------------------------------------

/// One aggregated history row resolved to a [Track].
typedef ListenRecord = ({Track track, int count, int seconds, int lastMs});

/// Per-track listen aggregates for the last [days] days (0 = all time),
/// most-played first; aggregates whose track no longer resolves are
/// skipped.
final historyProvider = FutureProvider.family<List<ListenRecord>, int>((
  ref,
  days,
) async {
  final listens = ref.read(listenRepositoryProvider);
  final tracks = ref.read(trackRepositoryProvider);
  final sinceMs = days > 0
      ? DateTime.now().millisecondsSinceEpoch -
            days * Duration.millisecondsPerDay
      : 0;
  final aggregates = await listens.aggregates(sinceMs: sinceMs);
  final records = <ListenRecord>[];
  for (final aggregate in aggregates) {
    final track = await tracks.byId(aggregate.trackId);
    if (track == null) continue;
    records.add((
      track: track,
      count: aggregate.count,
      seconds: aggregate.seconds,
      lastMs: aggregate.lastMs,
    ));
  }
  return records;
});

/// Listen counts per hour of day (24 buckets, index = hour).
final hourlyProvider = FutureProvider<List<int>>(
  (ref) => ref.read(listenRepositoryProvider).hourlyCounts(),
);

// ---------------------------------------------------------------------------
// Playback revision stream
// ---------------------------------------------------------------------------

/// Conductor revision counter: bumped (and emitted on
/// `Conductor.updates`) whenever playback-visible state changes, so the
/// UI can rebuild player/queue surfaces off a single int.
final playbackProvider = StreamProvider<int>(
  (ref) => ref.read(conductorProvider).updates,
);
