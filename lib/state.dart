import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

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
import 'ui/sonata_profile.dart';
import 'data/server.dart';
import 'domain/track.dart';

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
  (ref) =>
      Catalog(ref.watch(http), loadServer: () => ref.read(serverStore).read()),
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
    final bytes = await ref.watch(artwork(track.id).future);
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

final bookmarks = FutureProvider.autoDispose.family<List<int>, String>(
  (ref, id) => ref.watch(library).bookmarks(id),
);
final hourly = FutureProvider.autoDispose(
  (ref) => ref.watch(library).hourlyCounts(),
);

final artwork = FutureProvider.autoDispose.family<Uint8List?, String>(
  (ref, id) => ref.watch(device).artwork(id),
);
final history = FutureProvider.autoDispose.family<List<Listen>, int>(
  (ref, days) => ref.watch(library).history(days),
);
final lyrics = FutureProvider.autoDispose.family<String?, Track>((
  ref,
  t,
) async {
  final db = ref.watch(library);
  final api = ref.watch(catalog);
  final local = await db.lyrics(t.id);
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
  Future<List<Track>> build() => ref.watch(library).device();
  Future<void> scan({bool prompt = true}) async {
    if (state.isLoading) return;
    final db = ref.read(library);
    final platform = ref.read(device);
    final prefs = ref.read(preferences);
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      // Stored tracks before any MediaStore scan: drives both the
      // generation-skip decision and the diff-before-TagLib below.
      final existing = await db.device();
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
        ref.invalidate(shelves);
        return existing;
      }
      final rows = await platform.scan(prompt: prompt);
      if (rows == null) {
        if (prompt) throw Failure.access;
        return db.device();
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
      return db.device();
    });
  }
}

final collection = AsyncNotifierProvider<Collection, List<Track>>(
  Collection.new,
);

class Shelves extends AsyncNotifier<Playlists> {
  @override
  Future<Playlists> build() => ref.watch(library).lists();
  Future<void> save(String name, List<Track> tracks) async {
    final db = ref.read(library);
    await db.save(name.trim(), tracks);
    state = AsyncData(await db.lists());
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
    ref.invalidateSelf();
  }
}

final shelves = AsyncNotifierProvider<Shelves, Playlists>(Shelves.new);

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
