import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show Color, ImageProvider, Locale, MemoryImage, NetworkImage, ThemeMode;
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/conductor.dart';
import 'data/catalog.dart';

import 'package:flutter_taglib/flutter_taglib.dart';

import 'data/library.dart';
import 'data/color_util.dart';
import 'data/db/repositories.dart';
import 'ui/sonata_profile.dart';
import 'data/jellyfin.dart';
import 'data/server.dart';
import 'domain/track.dart';
import 'domain/smart_playlists.dart';

final preferences = Provider<SharedPreferences>(
  (_) => throw StateError('Preferences not loaded'),
);
final library = Provider<Library>((_) => throw StateError('Database not open'));
final conductor = Provider<Conductor>(
  (_) => throw StateError('Audio session not started'),
);
final playback = StreamProvider((ref) => ref.watch(conductor).updates.stream);
final http = Provider((ref) {
  final client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 25),
      headers: {'User-Agent': 'Sonata/0.1 (Android)'},
    ),
  );
  ref.onDispose(() => client.close(force: true));
  return client;
});
final catalog = Provider(
  (ref) => Catalog(
    ref.watch(http),
    loadServer: () => ref.read(serverStore).read(),
    loadJellyfin: () async => JellyfinStore().read(),
  ),
);
final device = Provider((_) => DeviceMusic());
final serverStore = Provider((_) => ServerStore());
final videos = FutureProvider.autoDispose<List<Track>>(
  (ref) => ref.watch(device).scanVideos(),
);

/// Dominant artwork color of the current track (delightened for theming).
final artworkAccent = FutureProvider.autoDispose<Color?>((ref) async {
  ref.watch(playback);
  // Profile scope gate (app seed only): artwork may seed the whole app only
  // when artworkScope is appWide. off/playerOnly return null (brand seed).
  // miniOnly is a P1 stub: treated like playerOnly at app level until the
  // mini-player consumes its own accent.
  if (ref.watch(settings).profile.artworkScope != SonataArtworkScope.appWide) {
    return null;
  }
  final track = ref.watch(conductor).current;
  if (track == null) return null;
  ImageProvider? provider;
  if (track.source == Source.device) {
    // Accent extraction downscales to 1x1 (see dominantColorOf), so a
    // 160px bucket is plenty and far cheaper than the 720 default.
    final bytes = await ref.watch(artwork((track.id, 160)).future);
    if (bytes == null) return null;
    provider = MemoryImage(bytes);
  } else if (track.art.startsWith('https://')) {
    provider = NetworkImage(track.art);
  }
  if (provider == null) return null;
  final color = await dominantColorOf(provider);
  return color == null ? null : delighten(color);
});

/// Real RMS waveform peaks for device tracks (empty = use fallback bars).
final waveform = FutureProvider.autoDispose.family<List<double>, String>(
  (ref, id) => ref.watch(device).waveform(id),
);

final bookmarks = FutureProvider.autoDispose.family<List<int>, String>((
  ref,
  id,
) async {
  final repo = ref.watch(bookmarkRepository);
  if (repo != null) return repo.forTrack(id);
  return ref.watch(library).bookmarks(id);
});
final hourly = FutureProvider.autoDispose((ref) async {
  final repo = ref.watch(listenRepository);
  if (repo != null) return repo.hourlyCounts();
  return ref.watch(library).hourlyCounts();
});

/// Bounded LRU for device artwork bytes, keyed by caller-chosen strings
/// (the [artwork] provider uses `'$id@$bucketPx'`). [get] and [put]
/// refresh a key's recency; insertion beyond [capacityBytes] evicts the
/// oldest (least-recently-used) entries first. Entries larger than the
/// whole capacity are never stored (the provider still returns them).
class ArtworkLruCache {
  ArtworkLruCache({this.capacityBytes = 40 * 1024 * 1024});

  final int capacityBytes;
  final LinkedHashMap<String, Uint8List> _entries =
      LinkedHashMap<String, Uint8List>();
  int _bytes = 0;

  /// Total bytes currently held.
  int get bytes => _bytes;

  /// Number of entries currently held.
  int get length => _entries.length;

  Uint8List? get(String key) {
    final value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value; // Promote to most-recently-used.
    return value;
  }

  void put(String key, Uint8List value) {
    final replaced = _entries.remove(key);
    if (replaced != null) _bytes -= replaced.length;
    if (value.length > capacityBytes) return;
    _entries[key] = value;
    _bytes += value.length;
    while (_bytes > capacityBytes && _entries.isNotEmpty) {
      final oldest = _entries.keys.first;
      _bytes -= _entries.remove(oldest)!.length;
    }
  }

  void clear() {
    _entries.clear();
    _bytes = 0;
  }
}

/// Process-wide artwork cache backing [artwork]; survives the provider's
/// autoDispose so scrolling back to a cover never refetches it.
final artworkCache = ArtworkLruCache();

final artwork = FutureProvider.autoDispose.family<Uint8List?, (String, int)>((
  ref,
  key,
) async {
  final cacheKey = '${key.$1}@${key.$2}';
  final cached = artworkCache.get(cacheKey);
  if (cached != null) return cached;
  final bytes = await ref.watch(device).artwork(key.$1, size: key.$2);
  if (bytes != null) artworkCache.put(cacheKey, bytes);
  return bytes;
});
final history = FutureProvider.autoDispose.family<List<Listen>, int>(
  (ref, days) => _readHistory(
    listens: ref.watch(listenRepository),
    tracks: ref.watch(trackRepository),
    db: ref.watch(library),
    days: days,
  ),
);
final lyrics = FutureProvider.autoDispose.family<String?, Track>((
  ref,
  t,
) async {
  final db = ref.watch(library);
  final api = ref.watch(catalog);
  // Wave 6: Drift cache first, then the sqflite cache (covers a Drift
  // cache miss from dual-write lag), then the existing api.lyrics flow.
  final repo = ref.watch(lyricsRepository);
  final local = await repo?.cached(t.id) ?? await db.lyrics(t.id);
  if (local != null) return local;
  final result = await api.lyrics(t);
  if (result != null) await db.cacheLyrics(t.id, result);
  return result;
});

typedef Preferences = ({
  String name,
  Locale? locale,
  ThemeMode theme,
  bool black,
  String excluded,
  int minMs,
  int minKb,
  bool dynamicColor,
  SonataProfile profile,
});

ThemeMode _themeModeFor(SonataColorMode mode) => switch (mode) {
  SonataColorMode.system => ThemeMode.system,
  SonataColorMode.light => ThemeMode.light,
  SonataColorMode.dark => ThemeMode.dark,
};

SonataColorMode _colorModeFor(ThemeMode theme) => switch (theme) {
  ThemeMode.system => SonataColorMode.system,
  ThemeMode.light => SonataColorMode.light,
  ThemeMode.dark => SonataColorMode.dark,
};

SonataProfile _legacyProfile(SharedPreferences p) => profileFromLegacy({
  'theme': p.getInt('theme'),
  'black': p.getBool('black'),
  'dynamicColor': p.getBool('dynamicColor'),
});

/// Loads the v1 profile; on first read (or corrupt JSON) migrates the legacy
/// keys and persists v1. Legacy keys are left in place, harmlessly.
SonataProfile _loadProfile(SharedPreferences p) {
  final raw = p.getString(sonataProfilePrefsKey);
  if (raw != null) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return SonataProfile.fromJson(decoded.map((k, v) => MapEntry('$k', v)));
      }
    } catch (_) {
      // Fall through to legacy migration; the v1 key is rewritten below.
    }
  }
  final profile = _legacyProfile(p);
  unawaited(p.setString(sonataProfilePrefsKey, jsonEncode(profile.toJson())));
  return profile;
}

class Settings extends Notifier<Preferences> {
  @override
  Preferences build() {
    final p = ref.watch(preferences);
    final profile = _loadProfile(p);
    return (
      name: p.getString('name') ?? '',
      locale: p.containsKey('language')
          ? Locale(p.getString('language')!)
          : null,
      // theme/black/dynamicColor are derived from the profile (single
      // source of truth) so existing readers keep working unchanged.
      theme: _themeModeFor(profile.mode),
      black: profile.amoled,
      excluded: p.getString('excludeFolders') ?? '',
      minMs: p.getInt('minMs') ?? 0,
      minKb: p.getInt('minKb') ?? 0,
      dynamicColor: profile.artworkScope == SonataArtworkScope.appWide,
      profile: profile,
    );
  }

  Future<void> update({
    String? name,
    String? language,
    ThemeMode? theme,
    bool? black,
    String? excluded,
    int? minMs,
    int? minKb,
    bool? dynamicColor,
    SonataProfile? profile,
  }) async {
    final p = ref.read(preferences);
    if (name != null) await p.setString('name', name.trim());
    if (language != null) await p.setString('language', language);
    // Profile is the single source of truth; theme/black/dynamicColor are
    // legacy-shaped views onto it and win over [profile] when both given.
    SonataProfile? next;
    if (profile != null ||
        theme != null ||
        black != null ||
        dynamicColor != null) {
      SonataProfile base;
      try {
        base = state.profile;
      } catch (_) {
        base = _loadProfile(p);
      }
      next = profile ?? base;
      if (theme != null) {
        next = next.copyWith(mode: _colorModeFor(theme));
      }
      if (black != null) next = next.copyWith(amoled: black);
      if (dynamicColor != null) {
        next = next.copyWith(
          artworkScope: dynamicColor
              ? SonataArtworkScope.appWide
              : SonataArtworkScope.off,
          seedSource: dynamicColor
              ? SonataSeedSource.artwork
              : SonataSeedSource.brand,
        );
      }
    }
    if (next != null) {
      await p.setString(sonataProfilePrefsKey, jsonEncode(next.toJson()));
      // Mirror the legacy keys so any external/older reader stays in sync.
      await p.setInt('theme', _themeModeFor(next.mode).index);
      await p.setBool('black', next.amoled);
      await p.setBool(
        'dynamicColor',
        next.artworkScope == SonataArtworkScope.appWide,
      );
    }
    if (excluded != null) await p.setString('excludeFolders', excluded);
    if (minMs != null) await p.setInt('minMs', minMs);
    if (minKb != null) await p.setInt('minKb', minKb);
    ref.invalidateSelf();
  }
}

final settings = NotifierProvider<Settings, Preferences>(Settings.new);

class Collection extends AsyncNotifier<List<Track>> {
  @override
  Future<List<Track>> build() =>
      _readAvailableTracks(ref.watch(trackRepository), ref.watch(library));
  Future<void> scan({bool prompt = true}) async {
    if (state.isLoading) return;
    final db = ref.read(library);
    final tracksRepo = ref.read(trackRepository);
    final platform = ref.read(device);
    final prefs = ref.read(preferences);
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      // Stored tracks before any MediaStore scan: drives both the
      // generation-skip decision and the diff-before-TagLib below.
      final existing = await _readAvailableTracks(tracksRepo, db);
      final f = ref.read(settings);
      // The media generation cannot see filter changes (the settings
      // screen rescans after "Apply filters"), so the skip also requires
      // the filters to match the last successful scan.
      final filterKey = '${f.excluded}|${f.minMs}|${f.minKb}';
      final generation = await platform.generation();
      if (shouldSkipScan(
            generation,
            prefs.getInt('scanGeneration'),
            existing.isNotEmpty,
          ) &&
          prefs.getString('scanFilterKey') == filterKey) {
        if (!kReleaseMode) {
          debugPrint(
            'Collection.scan skipped: generation=$generation '
            'last=${prefs.getInt('scanGeneration')} '
            'tracks=${existing.length}',
          );
        }
        ref.invalidate(shelves);
        return existing;
      }
      final rows = await platform.scan(prompt: prompt);
      if (rows == null) {
        if (prompt) throw Failure.access;
        return await _readAvailableTracks(tracksRepo, db);
      }
      final excluded = f.excluded
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .map(
            (e) => e.startsWith('/storage/emulated/0/')
                ? e.substring('/storage/emulated/0/'.length)
                : e,
          )
          .toList();
      final filtered = rows.where((t) {
        if (t.ms > 0 && t.ms < f.minMs) return false;
        if (t.size > 0 && t.size < f.minKb * 1024) return false;
        return !excluded.any((e) => t.folder.startsWith(e));
      }).toList();
      var enriched = filtered;
      try {
        if (TagLibFile.isSupported) {
          // Diff before TagLib: only new/changed files are read from
          // disk; unchanged tracks keep their stored enrichment via
          // Library.index's modified pre-check.
          final needing = pathsNeedingEnrichment(filtered, existing);
          final byPath = <String, Track>{
            for (final t in needing)
              if (t.path.isNotEmpty) t.path: t,
          };
          if (byPath.isNotEmpty) {
            final merged = <String, Track>{};
            await for (final r in TagLibFile.readBatchNative(
              byPath.keys.toList(),
              threads: 4,
            )) {
              final t = byPath[r.path];
              if (t == null) continue;
              merged[t.id] = t.withTagProperties(
                r.properties,
                bitrate: r.audioInfo?.bitrate,
                sampleRate: r.audioInfo?.sampleRate,
              );
            }
            if (merged.isNotEmpty) {
              enriched = filtered
                  .map((t) => merged[t.id] ?? t)
                  .toList(growable: false);
            }
          }
        }
      } catch (_) {
        // TagLib enrichment is best-effort; MediaStore data stands alone.
      }
      await db.index(enriched);
      // Persist the generation read at scan start (not a fresh one): a
      // media change mid-scan then mismatches on the next scan and
      // forces a rescan instead of being silently absorbed. Best-effort:
      // a failed write only costs a rescan next time. Generation 0
      // (unknown) is never stored — it must not become a skip key.
      if (generation != 0) {
        try {
          await prefs.setString('scanFilterKey', filterKey);
          await prefs.setInt('scanGeneration', generation);
        } catch (_) {}
      }
      final current = await db.device();
      final repo = tracksRepo;
      if (repo == null) return current;
      try {
        // Library.index's Drift mirror is unawaited; await the same
        // upsert/diff here so the Drift read below cannot return the
        // pre-scan catalogue for a just-scanned library. The mirror
        // later repeats both writes idempotently.
        await repo.upsertAll(current);
        final currentIds = {for (final t in current) t.id};
        for (final t in existing) {
          if (!currentIds.contains(t.id)) {
            await repo.setAvailable(t.id, false);
          }
        }
        return await repo.available();
      } catch (_) {
        return current;
      }
    });
  }
}

final collection = AsyncNotifierProvider<Collection, List<Track>>(
  Collection.new,
);

class Shelves extends AsyncNotifier<Playlists> {
  @override
  Future<Playlists> build() =>
      _readLists(ref.watch(playlistRepository), ref.watch(library));
  Future<void> save(String name, List<Track> tracks) async {
    final db = ref.read(library);
    final repo = ref.read(playlistRepository);
    final trimmed = name.trim();
    await db.save(trimmed, tracks);
    // Await the Drift replace (Library's mirror repeats it idempotently,
    // unawaited) so the flipped read below cannot be stale for the list
    // just saved; on any Drift failure fall back to the sqflite read.
    Playlists refreshed;
    if (repo != null) {
      try {
        await repo.replaceEntries(trimmed, tracks);
        refreshed = await _readLists(repo, db);
      } catch (_) {
        refreshed = await db.lists();
      }
    } else {
      refreshed = await db.lists();
    }
    state = AsyncData(refreshed);
    // Favourites may have changed (toggle), which smart rules can read.
    if (ref.mounted) ref.invalidate(smartShelves);
  }

  Future<void> toggle(String name, Track t) async {
    final items = [...?state.value?[name]];
    if (items.any((e) => e.id == t.id)) {
      items.removeWhere((e) => e.id == t.id);
    } else {
      items.add(t);
    }
    await save(name, items);
  }

  Future<void> delete(String name) async {
    await ref.read(library).delete(name);
    final repo = ref.read(playlistRepository);
    if (repo != null) {
      // Awaited for the same read-after-write reason as save(); the
      // unawaited Library mirror repeats it idempotently. Best-effort:
      // a Drift failure leaves the sqflite delete authoritative.
      try {
        await repo.deleteList(name);
      } catch (_) {}
    }
    ref.invalidateSelf();
  }

  // --- User smart playlists (SharedPreferences, see SmartPlaylistDef) ---

  List<SmartPlaylistDef> _loadSmartDefs() =>
      loadSmartPlaylistDefs(ref.read(preferences));

  Future<void> _saveSmartDefs(List<SmartPlaylistDef> defs) async {
    await ref
        .read(preferences)
        .setString(smartPlaylistsPrefsKey, encodeSmartPlaylistDefs(defs));
    if (ref.mounted) ref.invalidate(smartShelves);
  }

  /// Adds [def], replacing a same-named (case-insensitive) rule if present.
  Future<void> addSmartPlaylist(SmartPlaylistDef def) async {
    if (def.name.trim().isEmpty) return;
    await _saveSmartDefs(upsertSmartPlaylistDefs(_loadSmartDefs(), def));
  }

  /// Replaces the rule named [oldName] with [def] (renaming allowed).
  Future<void> updateSmartPlaylist(String oldName, SmartPlaylistDef def) async {
    if (def.name.trim().isEmpty) return;
    await _saveSmartDefs(
      upsertSmartPlaylistDefs(_loadSmartDefs(), def, replaceName: oldName),
    );
  }

  Future<void> deleteSmartPlaylist(String name) async {
    await _saveSmartDefs(removeSmartPlaylistDef(_loadSmartDefs(), name));
  }
}

final shelves = AsyncNotifierProvider<Shelves, Playlists>(Shelves.new);

// --- Smart shelves -----------------------------------------------------------
//
// Pure evaluation helpers plus the [smartShelves] provider. Builtins are
// always present; user rules persist in SharedPreferences under
// [smartPlaylistsPrefsKey] as a JSON list of [SmartPlaylistDef] objects and
// are CRUD-ed through [Shelves]. Evaluation is a pure function of the
// collection tracks, lifetime listen aggregates and the favourites list, so
// no playback/Conductor dependency lives here — the UI starts playback.

/// SharedPreferences key for user smart-playlist definitions.
const smartPlaylistsPrefsKey = 'smart.playlists.v1';

const smartBuiltinForgottenId = 'builtin:forgotten-favorites';
const smartBuiltinNewGemsId = 'builtin:new-gems';
const smartBuiltinTopPlayedId = 'builtin:top-played';
const smartBuiltinRecentlyPlayedId = 'builtin:recently-played';
const smartBuiltinNeverPlayedId = 'builtin:never-played';

/// One persisted user smart playlist:
/// `{name, rules: SmartRules.toJson(), sort, maxTracks?, maxMs?}`.
class SmartPlaylistDef {
  const SmartPlaylistDef({
    required this.name,
    required this.rules,
    this.sort = SmartSort.titleAsc,
    this.maxTracks,
    this.maxMs,
  });

  final String name;
  final SmartRules rules;
  final SmartSort sort;
  final int? maxTracks;
  final int? maxMs;

  Map<String, dynamic> toJson() => {
    'name': name,
    'rules': rules.toJson(),
    'sort': sort.name,
    if (maxTracks != null) 'maxTracks': maxTracks,
    if (maxMs != null) 'maxMs': maxMs,
  };

  /// Throws [FormatException] on a missing name or rules payload (or an
  /// invalid rule inside it) so callers can skip corrupt entries.
  factory SmartPlaylistDef.fromJson(Map<String, dynamic> json) {
    final rawName = json['name'];
    if (rawName is! String || rawName.trim().isEmpty) {
      throw FormatException('Smart playlist without a name', json);
    }
    final rawRules = json['rules'];
    if (rawRules is! Map) {
      throw FormatException('Smart playlist without rules', json);
    }
    final maxTracks = json['maxTracks'];
    final maxMs = json['maxMs'];
    return SmartPlaylistDef(
      name: rawName.trim(),
      rules: SmartRules.fromJson(rawRules.map((k, v) => MapEntry('$k', v))),
      sort: SmartSort.values.asNameMap()[json['sort']] ?? SmartSort.titleAsc,
      maxTracks: maxTracks is num && maxTracks >= 0 ? maxTracks.toInt() : null,
      maxMs: maxMs is num && maxMs >= 0 ? maxMs.toInt() : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SmartPlaylistDef &&
      other.name == name &&
      other.rules == rules &&
      other.sort == sort &&
      other.maxTracks == maxTracks &&
      other.maxMs == maxMs;

  @override
  int get hashCode => Object.hash(name, rules, sort, maxTracks, maxMs);
}

/// An evaluated smart shelf, as exposed by [smartShelves].
typedef SmartShelf = ({
  String id,
  String name,
  List<Track> tracks,
  bool builtin,
});

/// Definition of one builtin shelf before evaluation.
typedef SmartBuiltinDef = ({
  String id,
  String name,
  SmartRules rules,
  SmartSort sort,
});

/// The always-available builtin shelves, using the Wave-1 builtin
/// constructors as-is and the sorts their docs suggest:
/// forgotten → randomDaily (30d, min 1 play; *not* favourite-only),
/// new gems → lastPlayedDesc (max 2 plays), top played → playsDesc
/// (30d, min 3 plays), recently played → lastPlayedDesc (7d),
/// never played → titleAsc.
List<SmartBuiltinDef> builtinSmartDefinitions() => [
  (
    id: smartBuiltinForgottenId,
    name: 'Forgotten Favorites',
    rules: SmartRules.forgottenFavorites(days: 30),
    sort: SmartSort.randomDaily,
  ),
  (
    id: smartBuiltinNewGemsId,
    name: 'New Gems',
    rules: SmartRules.newGems(),
    sort: SmartSort.lastPlayedDesc,
  ),
  (
    id: smartBuiltinTopPlayedId,
    name: 'Top Played',
    rules: SmartRules.topPlayed(),
    sort: SmartSort.playsDesc,
  ),
  (
    id: smartBuiltinRecentlyPlayedId,
    name: 'Recently Played',
    rules: SmartRules.recentlyPlayed(),
    sort: SmartSort.lastPlayedDesc,
  ),
  (
    id: smartBuiltinNeverPlayedId,
    name: 'Never Played',
    rules: SmartRules.neverPlayed(),
    sort: SmartSort.titleAsc,
  ),
];

/// Lifetime aggregates keyed by track id from `Library.history(0)` rows.
/// `firstMs` is 0: the history query exposes no first-listen stamp.
Map<String, ListenAgg> listenAggsFromHistory(List<Listen> rows) => {
  for (final r in rows)
    r.track.id: ListenAgg(
      count: r.count,
      seconds: r.seconds,
      lastMs: r.last,
      firstMs: 0,
    ),
};

/// Lifetime aggregates keyed by track id from Drift aggregates
/// (`ListenRepository.aggregates()`), for the Wave 6 [smartShelves]
/// input. Unlike [listenAggsFromHistory], `firstMs` is preserved from
/// the repository aggregate instead of defaulting to 0.
Map<String, ListenAgg> listenAggsFromAggregates(List<ListenAggLike> rows) => {
  for (final r in rows) r.trackId: r.toAgg(),
};

/// Favourite track ids from a playlists map (`Library.likes` shelf).
Set<String> favouriteIdsOf(Playlists lists) => {
  for (final t in lists[Library.likes] ?? const <Track>[]) t.id,
};

/// Builds the engine input from collection tracks + history rows.
SmartInput smartInputFor({
  required List<Track> tracks,
  required List<Listen> historyRows,
  required Set<String> favouriteIds,
  required int nowMs,
}) => SmartInput(
  tracks: tracks,
  listens: listenAggsFromHistory(historyRows),
  favouriteIds: favouriteIds,
  nowMs: nowMs,
);

/// Evaluates [rules] over [input], then sorts and caps. An empty library
/// short-circuits to an empty shelf (cheap guard).
List<Track> evaluateSmartRules(
  SmartRules rules,
  SmartInput input, {
  SmartSort sort = SmartSort.titleAsc,
  int? maxTracks,
  int? maxMs,
}) {
  if (input.tracks.isEmpty) return const <Track>[];
  final matched = evaluate(rules, input);
  final sorted = sortSmart(
    matched,
    sort,
    listens: input.listens,
    nowMs: input.nowMs,
  );
  return applyLimit(sorted, maxTracks: maxTracks, maxMs: maxMs);
}

/// Evaluates every builtin plus [userDefs] over one [SmartInput]-equivalent
/// snapshot. Pure and clock-injected ([nowMs]) for reproducible tests.
List<SmartShelf> buildSmartShelves({
  required List<Track> tracks,
  required Map<String, ListenAgg> listens,
  required Set<String> favouriteIds,
  required List<SmartPlaylistDef> userDefs,
  required int nowMs,
}) {
  final input = SmartInput(
    tracks: tracks,
    listens: listens,
    favouriteIds: favouriteIds,
    nowMs: nowMs,
  );
  return [
    for (final b in builtinSmartDefinitions())
      (
        id: b.id,
        name: b.name,
        tracks: evaluateSmartRules(b.rules, input, sort: b.sort),
        builtin: true,
      ),
    for (final def in userDefs)
      (
        id: 'user:${def.name}',
        name: def.name,
        tracks: evaluateSmartRules(
          def.rules,
          input,
          sort: def.sort,
          maxTracks: def.maxTracks,
          maxMs: def.maxMs,
        ),
        builtin: false,
      ),
  ];
}

/// Decodes the persisted user-rule list. Corrupt JSON or entries (bad rule,
/// missing name/rules) yield an empty/partial list instead of throwing, so
/// one damaged rule never breaks the Playlists tab.
List<SmartPlaylistDef> decodeSmartPlaylistDefs(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const <SmartPlaylistDef>[];
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const <SmartPlaylistDef>[];
  }
  if (decoded is! List) return const <SmartPlaylistDef>[];
  final out = <SmartPlaylistDef>[];
  for (final entry in decoded) {
    if (entry is! Map) continue;
    try {
      out.add(
        SmartPlaylistDef.fromJson(entry.map((k, v) => MapEntry('$k', v))),
      );
    } on FormatException {
      continue;
    }
  }
  return out;
}

/// Encodes user rules for [smartPlaylistsPrefsKey].
String encodeSmartPlaylistDefs(List<SmartPlaylistDef> defs) =>
    jsonEncode([for (final d in defs) d.toJson()]);

/// Loads persisted user rules from [prefs] (empty when none/corrupt).
List<SmartPlaylistDef> loadSmartPlaylistDefs(SharedPreferences prefs) =>
    decodeSmartPlaylistDefs(prefs.getString(smartPlaylistsPrefsKey));

/// Returns a copy of [defs] with [def] inserted, replacing the entry named
/// [replaceName] (default: [def]'s own name), matched case-insensitively.
List<SmartPlaylistDef> upsertSmartPlaylistDefs(
  List<SmartPlaylistDef> defs,
  SmartPlaylistDef def, {
  String? replaceName,
}) {
  final clean = SmartPlaylistDef(
    name: def.name.trim(),
    rules: def.rules,
    sort: def.sort,
    maxTracks: def.maxTracks,
    maxMs: def.maxMs,
  );
  if (clean.name.isEmpty) return [...defs];
  final target = (replaceName ?? clean.name).trim().toLowerCase();
  final out = [...defs];
  final index = out.indexWhere((d) => d.name.toLowerCase() == target);
  if (index >= 0) {
    out[index] = clean;
    // A rename must not leave a second rule carrying the new name.
    out.removeWhere(
      (d) =>
          !identical(d, clean) &&
          d.name.toLowerCase() == clean.name.toLowerCase(),
    );
  } else {
    out.removeWhere((d) => d.name.toLowerCase() == clean.name.toLowerCase());
    out.add(clean);
  }
  return out;
}

/// Returns a copy of [defs] without the rule named [name] (case-insensitive).
List<SmartPlaylistDef> removeSmartPlaylistDef(
  List<SmartPlaylistDef> defs,
  String name,
) {
  final target = name.trim().toLowerCase();
  return [
    for (final d in defs)
      if (d.name.toLowerCase() != target) d,
  ];
}

/// Template ids offered by the v1 rule builder (see [smartRulesForTemplate]).
const smartTemplateIds = [
  'forgotten',
  'newGems',
  'topPlayed',
  'recentlyPlayed',
  'neverPlayed',
  'custom',
];

/// Rules for a v1 builder template. Only the parameters a template uses are
/// honoured: forgotten/top/custom use [days] + [minPlays], new gems uses
/// [maxPlays], recently played uses [days], never played uses neither.
/// Custom is `minPlays` + `playedWithinDays`. Throws [ArgumentError] on an
/// unknown template.
SmartRules smartRulesForTemplate(
  String template, {
  int days = 30,
  int minPlays = 1,
  int maxPlays = 2,
}) => switch (template) {
  'forgotten' => SmartRules.forgottenFavorites(
    days: days.clamp(1, 3650),
    minPlays: minPlays.clamp(1, 100000),
  ),
  'newGems' => SmartRules.newGems(maxPlays: maxPlays.clamp(0, 100000)),
  'topPlayed' => SmartRules.topPlayed(
    days: days.clamp(1, 3650),
    minPlays: minPlays.clamp(1, 100000),
  ),
  'recentlyPlayed' => SmartRules.recentlyPlayed(days: days.clamp(0, 3650)),
  'neverPlayed' => SmartRules.neverPlayed(),
  'custom' => SmartRules.simple([
    SmartRule.minPlays(minPlays.clamp(0, 100000)),
    SmartRule.playedWithinDays(days.clamp(0, 3650)),
  ]),
  _ => throw ArgumentError.value(
    template,
    'template',
    'Unknown smart template',
  ),
};

/// Sort paired with each [smartRulesForTemplate] template.
SmartSort smartSortForTemplate(String template) => switch (template) {
  'forgotten' => SmartSort.randomDaily,
  'newGems' => SmartSort.lastPlayedDesc,
  'topPlayed' => SmartSort.playsDesc,
  'recentlyPlayed' => SmartSort.lastPlayedDesc,
  'neverPlayed' => SmartSort.titleAsc,
  'custom' => SmartSort.lastPlayedDesc,
  _ => throw ArgumentError.value(
    template,
    'template',
    'Unknown smart template',
  ),
};

class SmartShelves extends AsyncNotifier<List<SmartShelf>> {
  @override
  Future<List<SmartShelf>> build() async {
    // Watch synchronously first so rebuilds follow collection and history;
    // awaits only read the already-subscribed futures. This deliberately
    // does NOT watch [shelves]: Shelves invalidates this provider after
    // saves / smart-rule CRUD, and watching it would be a circular
    // dependency. Favourites are read straight from the playlist
    // repository (or the library when no Drift repo is attached) instead.
    // The [history] watch stays so invalidating history still rebuilds
    // this provider even when the aggregates below bypass its rows.
    final db = ref.watch(library);
    final listenRepo = ref.watch(listenRepository);
    final playlistRepo = ref.watch(playlistRepository);
    final tracksFuture = ref.watch(collection.future);
    final rowsFuture = ref.watch(history(0).future);
    final tracks = await tracksFuture;
    final userDefs = loadSmartPlaylistDefs(ref.read(preferences));
    if (tracks.isEmpty) {
      // Cheap guard: still surface every shelf (with no tracks) so the
      // Playlists tab can render the section before the first scan.
      return buildSmartShelves(
        tracks: tracks,
        listens: const {},
        favouriteIds: const {},
        userDefs: userDefs,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    final Map<String, ListenAgg> listens;
    if (listenRepo != null) {
      listens = listenAggsFromAggregates(await listenRepo.aggregates());
    } else {
      listens = listenAggsFromHistory(await rowsFuture);
    }
    final Set<String> favouriteIds;
    if (playlistRepo != null) {
      favouriteIds = {
        for (final t in await playlistRepo.entries(Library.likes)) t.id,
      };
    } else {
      favouriteIds = favouriteIdsOf(await db.lists());
    }
    return buildSmartShelves(
      tracks: tracks,
      listens: listens,
      favouriteIds: favouriteIds,
      userDefs: userDefs,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

final smartShelves = AsyncNotifierProvider<SmartShelves, List<SmartShelf>>(
  SmartShelves.new,
);

class Results {
  const Results(this.page, {this.loading = false, this.error});
  final Page page;
  final bool loading;
  final Failure? error;
}

class Discovery extends AsyncNotifier<Results> {
  Discovery(this.feed);
  final Feed feed;
  @override
  Future<Results> build() async =>
      Results(await ref.watch(catalog).browse(feed, 0));
  Future<void> more() async {
    final current = state.value;
    if (current == null ||
        current.loading ||
        !current.page.more ||
        state.isLoading) {
      return;
    }
    final old = current.page;
    state = AsyncData(Results(old, loading: true));
    try {
      final next = await ref.read(catalog).browse(feed, old.next);
      if (!ref.mounted) return;
      final items = unique([...old.tracks, ...next.tracks]);
      state = AsyncData(
        Results((
          tracks: items,
          next: next.next,
          more:
              next.more &&
              (items.length > old.tracks.length || next.tracks.isEmpty),
        )),
      );
    } catch (e) {
      if (ref.mounted) state = AsyncData(Results(old, error: problem(e)));
    }
  }
}

final discovery = AsyncNotifierProvider.autoDispose
    .family<Discovery, Results, Feed>(Discovery.new);

// --- Drift repositories (Wave 5 dual-write, Wave 6 read cutover) ----------
//
// These providers expose the Drift repositories over `AppDatabase`.
// They default to null (unlike [library]/[preferences]/[conductor],
// they never throw when unset): null means Drift is unavailable this
// launch — either the one-time sqflite -> Drift import in main() has
// not run/succeeded, or it failed and startup fell back to sqflite-
// only. main() overrides each provider with the real repository only
// after `ensureImported` (and startup reconciliation) succeeds and the
// same instance is attached to `Library` via `attachDrift` for
// dual-writes.
//
// Wave 6 flipped reads to these repositories: every read above sources
// Drift when its repository provider is non-null and falls back to the
// byte-identical sqflite [library] path when it is null. Consumers must
// always null-check via the helpers below / inline repo checks.

/// Drift track catalogue, or null when Drift is not attached.
final trackRepository = Provider<TrackRepository?>((_) => null);

/// Drift playlists, or null when Drift is not attached.
final playlistRepository = Provider<PlaylistRepository?>((_) => null);

/// Drift listen history, or null when Drift is not attached.
final listenRepository = Provider<ListenRepository?>((_) => null);

/// Drift cached lyrics, or null when Drift is not attached.
final lyricsRepository = Provider<LyricsRepository?>((_) => null);

/// Drift bookmarks, or null when Drift is not attached.
final bookmarkRepository = Provider<BookmarkRepository?>((_) => null);

/// Available tracks from Drift ([TrackRepository.available], the
/// `Library.device()` equivalent) when attached, else the sqflite
/// device list. Future-based by design (see [Collection.build]); the
/// [TrackRepository.watchAvailable] stream is not subscribed here so
/// scan/invalidation control flow stays exactly as it was.
Future<List<Track>> _readAvailableTracks(TrackRepository? repo, Library db) =>
    repo?.available() ?? db.device();

/// All playlists (excluding the `@queue` session list, like
/// `Library.lists()`) from Drift when attached — one
/// [PlaylistRepository.entries] call per [PlaylistRepository.watchListNames]
/// name, in name order — else the sqflite lists map.
Future<Playlists> _readLists(PlaylistRepository? repo, Library db) async {
  if (repo == null) return db.lists();
  final names = await repo.watchListNames().first;
  final out = <String, List<Track>>{};
  for (final name in names) {
    out[name] = await repo.entries(name);
  }
  return out;
}

/// History rows for [days] in the exact [Listen] record shape existing
/// consumers use (see `Library.history`).
///
/// Without a Drift listen repository this is the sqflite query,
/// unchanged. With one, lifetime [ListenRepository.aggregates] are
/// mapped onto [Listen] records, resolving each aggregate's track via
/// [TrackRepository.byId] (the `Library.song()` equivalent; there are
/// no `song()` callers in this file) with a sqflite `song()` fallback,
/// and skipping aggregates whose track resolves nowhere — mirroring
/// the JOIN in `Library.history`. Aggregate order (most recent first)
/// is preserved.
///
/// Approximation for `days > 0`: aggregates are lifetime totals and the
/// repository exposes no per-listen rows, so rows are filtered by
/// `lastMs >= cutoff` (the same cutoff `Library.history` uses) while
/// `count`/`seconds` stay lifetime values for tracks still inside the
/// window. `days == 0` (the common path) is exact.
Future<List<Listen>> _readHistory({
  required ListenRepository? listens,
  required TrackRepository? tracks,
  required Library db,
  required int days,
}) async {
  if (listens == null) return db.history(days);
  final aggs = await listens.aggregates();
  final cutoff = days == 0
      ? 0
      : DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch;
  final out = <Listen>[];
  for (final agg in aggs) {
    if (agg.lastMs < cutoff) continue;
    Track? track;
    if (tracks != null) track = await tracks.byId(agg.trackId);
    track ??= await db.song(agg.trackId);
    if (track == null) continue;
    out.add((
      track: track,
      count: agg.count,
      seconds: agg.seconds,
      last: agg.lastMs,
    ));
  }
  return out;
}
