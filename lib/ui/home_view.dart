/// Rebuilt Home: greeting, featured album, recent/mixes/taste/
/// on-device shelves, and a bottom quick-action deck in the
/// thumb arc (Search / Shuffle all / Queue).
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:math' show Random;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../core/theme/sonata_tokens.dart';
import '../data/db/repositories.dart' show ListenAgg;
import '../domain/home_mixes.dart';
import '../domain/taste.dart';
import '../domain/track.dart';
import 'app.dart' show isArabicLocale;
import 'cover.dart';
import 'track_tile.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Stagger duration for the [index]-th Home section entrance.
Duration homeStaggerDuration(int index, SonataMotion motion) =>
    motion.duration(Duration(milliseconds: 220 + index.clamp(0, 12) * 70));

/// Time-of-day greeting (EN/AR); out-of-range hours clamp.
String greetingForHour(int hour, {required bool arabic}) {
  final h = hour.clamp(0, 23).toInt();
  if (h >= 5 && h < 12) {
    return arabic ? 'صباح الخير' : 'Good morning';
  }
  if (h >= 12 && h < 17) {
    return arabic ? 'نهارك سعيد' : 'Good afternoon';
  }
  return arabic ? 'مساء الخير' : 'Good evening';
}

/// Recently played tracks: lastMs desc, play count breaking
/// ties, deduped by track id, capped at [limit].
List<Track> recentTracksFromRecords(
  List<ListenRecord> records, {
  int limit = 20,
}) {
  if (limit <= 0 || records.isEmpty) return const [];
  final sorted = [...records]
    ..sort((a, b) {
      final byLast = b.lastMs.compareTo(a.lastMs);
      if (byLast != 0) return byLast;
      final byCount = b.count.compareTo(a.count);
      if (byCount != 0) return byCount;
      return a.track.id.compareTo(b.track.id);
    });
  final seen = <String>{};
  final out = <Track>[];
  for (final record in sorted) {
    if (!seen.add(record.track.id)) continue;
    out.add(record.track);
    if (out.length >= limit) break;
  }
  return out;
}

/// Freshest device tracks by modification time, title tie-break.
List<Track> recentByModified(List<Track> tracks, {int limit = 12}) {
  if (limit <= 0 || tracks.isEmpty) return const [];
  final sorted = [...tracks]
    ..sort((a, b) {
      final byModified = b.modifiedMs.compareTo(a.modifiedMs);
      if (byModified != 0) return byModified;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
  return sorted.take(limit).toList();
}

/// Memoized Home sections (recomputed only when inputs change).
class HomeSections {
  const HomeSections({
    required this.recent,
    required this.onDevice,
    required this.mixes,
    required this.tasteTracks,
    required this.tasteReasons,
  });

  final List<Track> recent;
  final List<Track> onDevice;
  final List<HomeMix> mixes;
  final List<Track> tasteTracks;
  final Map<String, String> tasteReasons;
}

final homeSectionsProvider = Provider<HomeSections>((ref) {
  final tracks = ref.watch(collectionProvider).value ?? const <Track>[];
  final records = ref.watch(historyProvider(0)).value ?? const [];
  final shelves = ref.watch(shelvesProvider).value ?? const {};
  final favouriteIds = <String>{
    for (final entry in shelves.entries)
      if (entry.key.toLowerCase() == kLikesList.toLowerCase())
        for (final f in entry.value) f.id,
  };
  final listensById = <String, ListenAgg>{
    for (final r in records)
      r.track.id: ListenAgg(
        trackId: r.track.id,
        count: r.count,
        seconds: r.seconds,
        lastMs: r.lastMs,
        firstMs: r.lastMs,
      ),
  };
  final now = DateTime.now().millisecondsSinceEpoch;
  final mixes = buildHomeMixes(
    HomeMixInput(
      tracks: tracks,
      listens: listensById,
      favouriteIds: favouriteIds,
      nowMs: now,
    ),
  );
  final tasteInput = TasteInput(
    tracks: tracks,
    listens: listensById,
    favouriteIds: favouriteIds,
    skips: ref.read(conductorProvider).tasteSkips(),
    nowMs: now,
  );
  final tasteProfile = buildTasteProfile(tasteInput);
  final tasteTracks = tasteShelf(tasteInput);
  final tasteReasons = <String, String>{
    for (final t in tasteTracks)
      if (scoreTrackForTaste(t, tasteProfile, listensById).reasons case [
        final top,
        ...,
      ])
        t.id: top,
  };
  return HomeSections(
    recent: recentTracksFromRecords(records, limit: 20),
    onDevice: recentByModified(tracks, limit: 12),
    mixes: mixes,
    tasteTracks: tasteTracks,
    tasteReasons: tasteReasons,
  );
});

class HomeView extends ConsumerWidget {
  const HomeView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    final arabic = isArabicLocale(settings.locale);
    final collection = ref.watch(collectionProvider);
    final tracks = collection.value ?? const <Track>[];

    Future<void> rescan() => ref.read(collectionProvider.notifier).scan();

    if (collection.isLoading && tracks.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (tracks.isEmpty) {
      return RefreshIndicator(
        onRefresh: rescan,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: tokens.spacingXl * 2),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: tokens.spacingLg),
              child: Column(
                children: [
                  Icon(
                    Icons.library_music_rounded,
                    size: 64,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  SizedBox(height: tokens.spacingMd),
                  Text(
                    collection.hasError
                        ? _tr(
                            arabic,
                            'Could not load your library',
                            'تعذّر تحميل مكتبتك',
                          )
                        : _tr(arabic, 'No music yet', 'لا موسيقى بعد'),
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: tokens.spacingSm),
                  Text(
                    _tr(
                      arabic,
                      'Pull to rescan your device library.',
                      'اسحب لإعادة مسح مكتبة جهازك.',
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final sections = ref.watch(homeSectionsProvider);
    final featured = tracks.firstWhere(
      (t) => t.art.isNotEmpty,
      orElse: () => tracks.first,
    );
    final featuredAlbum = albumTracksOf(tracks, featured);
    final albumCount = {for (final t in tracks) albumKeyOf(t)}.length;

    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: rescan,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(bottom: tokens.spacingXl),
              children: [
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    tokens.spacingMd,
                    tokens.spacingMd,
                    tokens.spacingMd,
                    tokens.spacingXs,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        greetingForHour(DateTime.now().hour, arabic: arabic),
                        style: theme.textTheme.headlineMedium,
                      ),
                      SizedBox(height: tokens.spacingXs),
                      Text(
                        arabic
                            ? '${tracks.length} مقطع · $albumCount ألبوم'
                            : '${tracks.length} tracks · $albumCount albums',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    tokens.spacingMd,
                    tokens.spacingSm,
                    tokens.spacingMd,
                    0,
                  ),
                  child: RepaintBoundary(
                    child: _FeaturedCard(
                      track: featured,
                      albumTracks: featuredAlbum,
                      arabic: arabic,
                      onPlay: () => playTrackAt(ref, featuredAlbum, 0),
                    ),
                  ),
                ),
                if (sections.recent.isNotEmpty)
                  _TrackRail(
                    title: _tr(arabic, 'Made for you', 'صُنع لك'),
                    tracks: sections.recent,
                    onPlay: (i) => playTrackAt(ref, sections.recent, i),
                  ),
                if (sections.mixes.isNotEmpty)
                  _MixesShelf(
                    mixes: sections.mixes,
                    arabic: arabic,
                    onPlay: (tracksInMix) => playTrackAt(ref, tracksInMix, 0),
                  ),
                if (sections.tasteTracks.isNotEmpty)
                  _TrackRail(
                    title: _tr(arabic, 'Your taste', 'ذوقك'),
                    tracks: sections.tasteTracks,
                    reasons: sections.tasteReasons,
                    onPlay: (i) => playTrackAt(ref, sections.tasteTracks, i),
                  ),
                _TrackRail(
                  title: _tr(arabic, 'On this device', 'على هذا الجهاز'),
                  tracks: sections.onDevice,
                  onPlay: (i) => playTrackAt(ref, sections.onDevice, i),
                ),
              ],
            ),
          ),
        ),
        _HomeQuickDeck(
          arabic: arabic,
          onSearch: () => context.go('/library'),
          onShuffle: tracks.isEmpty
              ? null
              : () async {
                  final i = Random().nextInt(tracks.length);
                  await ref.read(conductorProvider).start(tracks, i);
                  await ref.read(conductorProvider).shuffleQueue();
                },
          onQueue: () => context.push('/queue'),
        ),
      ],
    );
  }
}

/// Bottom quick-action deck (thumb arc): Search / Shuffle / Queue.
class _HomeQuickDeck extends StatelessWidget {
  const _HomeQuickDeck({
    required this.arabic,
    required this.onSearch,
    required this.onShuffle,
    required this.onQueue,
  });

  final bool arabic;
  final VoidCallback onSearch;
  final VoidCallback? onShuffle;
  final VoidCallback onQueue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget button(IconData icon, String label, VoidCallback? onTap) {
      return Expanded(
        child: TextButton.icon(
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 56),
            foregroundColor: scheme.onSurface,
          ),
          onPressed: onTap,
          icon: Icon(icon),
          label: Text(label),
        ),
      );
    }

    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              button(Icons.search_rounded, arabic ? 'بحث' : 'Search', onSearch),
              button(
                Icons.shuffle_rounded,
                arabic ? 'خلط الكل' : 'Shuffle all',
                onShuffle == null
                    ? null
                    : () => unawaited(Future<void>.sync(onShuffle!)),
              ),
              button(
                Icons.queue_music_rounded,
                arabic ? 'القائمة' : 'Queue',
                onQueue,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeaturedCard extends StatelessWidget {
  const _FeaturedCard({
    required this.track,
    required this.albumTracks,
    required this.arabic,
    required this.onPlay,
  });

  final Track track;
  final List<Track> albumTracks;
  final bool arabic;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Stack(
        children: [
          SizedBox(
            height: 170,
            width: double.infinity,
            child: Cover(track: track, size: 400, radius: 0),
          ),
          Container(
            height: 170,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  theme.colorScheme.surface.withValues(alpha: 0.85),
                ],
              ),
            ),
          ),
          PositionedDirectional(
            start: 20,
            end: 20,
            bottom: 16,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        arabic ? 'ألبوم مميز' : 'Featured album',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        track.album.isNotEmpty ? track.album : track.title,
                        style: theme.textTheme.headlineSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${track.artist} · ${albumTracks.length} ${_tr(arabic, 'tracks', 'مقطع')}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: onPlay,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(_tr(arabic, 'Play', 'تشغيل')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TrackRail extends StatelessWidget {
  const _TrackRail({
    required this.title,
    required this.tracks,
    required this.onPlay,
    this.reasons,
  });

  final String title;
  final List<Track> tracks;
  final void Function(int index) onPlay;
  final Map<String, String>? reasons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;
    return Padding(
      padding: EdgeInsets.only(top: tokens.spacingLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.spacingMd,
              bottom: tokens.spacingSm,
            ),
            child: Text(title, style: theme.textTheme.titleLarge),
          ),
          SizedBox(
            height: 184,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsetsDirectional.only(start: tokens.spacingMd),
              itemCount: tracks.length,
              separatorBuilder: (_, _) => SizedBox(width: tokens.spacingSm),
              itemBuilder: (context, i) {
                final t = tracks[i];
                final reason = reasons?[t.id];
                return InkWell(
                  onTap: () => onPlay(i),
                  borderRadius: BorderRadius.circular(16),
                  child: SizedBox(
                    width: 128,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Cover(track: t, size: 128),
                        SizedBox(height: tokens.spacingXs),
                        Text(
                          t.title,
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          reason ?? t.artist,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MixesShelf extends StatelessWidget {
  const _MixesShelf({
    required this.mixes,
    required this.arabic,
    required this.onPlay,
  });

  final List<HomeMix> mixes;
  final bool arabic;
  final void Function(List<Track> tracks) onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;
    final labels = {
      'daily': _tr(arabic, 'Daily mix', 'خلطة يومية'),
      'focus': _tr(arabic, 'Focus', 'تركيز'),
      'evening': _tr(arabic, 'Evening', 'مساء'),
      'discover': _tr(arabic, 'Discover weekly', 'اكتشف أسبوعياً'),
      'throwback': _tr(arabic, 'Throwback', 'ذكريات'),
      'new': _tr(arabic, 'New in library', 'جديد في المكتبة'),
    };
    return Padding(
      padding: EdgeInsets.only(top: tokens.spacingLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.spacingMd,
              bottom: tokens.spacingSm,
            ),
            child: Text(
              _tr(arabic, 'Mixes for you', 'خلطات لك'),
              style: theme.textTheme.titleLarge,
            ),
          ),
          SizedBox(
            height: 150,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsetsDirectional.only(start: tokens.spacingMd),
              itemCount: mixes.length,
              separatorBuilder: (_, _) => SizedBox(width: tokens.spacingSm),
              itemBuilder: (context, i) {
                final mix = mixes[i];
                final first = mix.tracks.first;
                return InkWell(
                  onTap: () => onPlay(mix.tracks),
                  borderRadius: BorderRadius.circular(16),
                  child: SizedBox(
                    width: 150,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Cover(track: first, size: 150),
                        Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.65),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        PositionedDirectional(
                          start: 12,
                          end: 12,
                          bottom: 10,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                labels[mix.kind] ?? mix.kind,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: Colors.white,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '${mix.tracks.length} ${_tr(arabic, 'tracks', 'مقطع')}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
