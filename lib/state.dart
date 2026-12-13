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
});

class Settings extends Notifier<Preferences> {
  @override
  Preferences build() {
    final p = ref.watch(preferences);
    return (
      name: p.getString('name') ?? '',
      locale: p.containsKey('language')
          ? Locale(p.getString('language')!)
          : null,
      theme: ThemeMode.values[p.getInt('theme') ?? 0],
      black: p.getBool('black') ?? false,
      excluded: p.getString('excludeFolders') ?? '',
      minMs: p.getInt('minMs') ?? 0,
      minKb: p.getInt('minKb') ?? 0,
      dynamicColor: p.getBool('dynamicColor') ?? true,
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
  }) async {
    final p = ref.read(preferences);
    if (name != null) await p.setString('name', name.trim());
    if (language != null) await p.setString('language', language);
    if (theme != null) await p.setInt('theme', theme.index);
    if (black != null) await p.setBool('black', black);
    if (excluded != null) await p.setString('excludeFolders', excluded);
    if (minMs != null) await p.setInt('minMs', minMs);
    if (minKb != null) await p.setInt('minKb', minKb);
    if (dynamicColor != null) await p.setBool('dynamicColor', dynamicColor);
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
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final rows = await platform.scan(prompt: prompt);
      if (rows == null) {
        if (prompt) throw Failure.access;
        return db.device();
      }
      final f = ref.read(settings);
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
          final byPath = <String, Track>{
            for (final t in filtered)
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
