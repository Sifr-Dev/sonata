/// Home: greeting header, a blurred-artwork featured-album card, and
/// horizontal shelves ("Made for you" from listen history, then recent
/// device tracks). Pull-to-refresh rescans the collection.
///
/// Data comes from providers only: `collectionProvider` (tracks +
/// `scan()`), `historyProvider(0)` (listen records already resolved to
/// tracks, re-ordered by [recentTracksFromRecords]) and
/// `settingsProvider` (profile motion scale + locale).
/// Smart shelves are intentionally absent: the v1 contract exposes
/// playlists only, and a placeholder section would be dishonest — see
/// the note in [HomeScreen.build].
library;

import 'dart:ui' show ImageFilter;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/sonata_tokens.dart';
import '../../domain/track.dart';
import '../widgets/cover.dart';
import '../widgets/section_header.dart';
import '../widgets/track_tile.dart';

// ---------------------------------------------------------------------------
// Pure helpers (unit-tested in test/wave8_home_library_test.dart).
// ---------------------------------------------------------------------------

/// Time-of-day greeting for [hour] (0..23, clamped). English and Arabic.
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

/// Extracts tracks from history records: most recently played first
/// ([ListenRecord.lastMs] desc, play count breaking ties),
/// de-duplicated by track id, capped at [limit]. Records arrive
/// already resolved to tracks by `historyProvider`.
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

/// The [limit] most recently modified tracks (scan freshness), newest
/// first, title breaking ties.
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

/// Staggered entrance duration for section [index]: a 220ms base plus
/// 70ms per step, scaled by [motion] (0 → instant).
Duration homeStaggerDuration(int index, SonataMotion motion) =>
    motion.duration(Duration(milliseconds: 220 + index.clamp(0, 12) * 70));

// ---------------------------------------------------------------------------
// HomeScreen
// ---------------------------------------------------------------------------

/// The Home tab. See the file header for the sections it renders.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    final arabic = isArabicLocaleValue(settings.locale);
    final motion = SonataMotion(scale: settings.profile.animation.motionScale);

    final collection = ref.watch(collectionProvider);
    final tracks = collection.value ?? const <Track>[];
    final records =
        ref.watch(historyProvider(0)).value ?? const <ListenRecord>[];
    final recent = recentTracksFromRecords(records, limit: 20);
    final onDevice = recentByModified(tracks, limit: 12);

    Future<void> rescan() => ref.read(collectionProvider.notifier).scan();

    if (collection.isLoading && tracks.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (tracks.isEmpty) {
      // Empty or failed first load: same honest call to action either way.
      final failed = collection.hasError;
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
                    failed
                        ? (arabic
                              ? 'تعذّر تحميل المكتبة'
                              : 'Couldn’t load your library')
                        : (arabic ? 'لا موسيقى بعد' : 'No music yet'),
                    style: theme.textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: tokens.spacingSm),
                  Text(
                    failed
                        ? (arabic
                              ? 'اسحب للتحديث أو جرّب المسح من جديد'
                              : 'Pull to refresh, or scan again below')
                        : (arabic
                              ? 'امسح جهازك لملء مكتبتك بالمقاطع الموجودة عليه'
                              : 'Scan your device to fill your library '
                                    'with the music already on it'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: tokens.spacingLg),
                  FilledButton.icon(
                    onPressed: rescan,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(arabic ? 'مسح المكتبة' : 'Scan library'),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final featured = tracks.firstWhere(
      (t) => t.art.isNotEmpty,
      orElse: () => tracks.first,
    );
    final featuredAlbum = albumTracksOf(tracks, featured);
    final albumCount = {for (final t in tracks) albumKeyOf(t)}.length;

    return RefreshIndicator(
      onRefresh: rescan,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: tokens.spacingXl),
        children: [
          // Greeting header.
          _Stagger(
            index: 0,
            motion: motion,
            child: Padding(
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
          ),
          // Featured album (first artwork-bearing track's album).
          _Stagger(
            index: 1,
            motion: motion,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                tokens.spacingMd,
                tokens.spacingSm,
                tokens.spacingMd,
                0,
              ),
              child: _FeaturedCard(
                track: featured,
                albumTracks: featuredAlbum,
                arabic: arabic,
                onPlay: () => playTrackAt(ref, featuredAlbum, 0),
              ),
            ),
          ),
          // Made for you — recently played shelf (history, top 20).
          if (recent.isNotEmpty)
            _Stagger(
              index: 2,
              motion: motion,
              child: _TrackRail(
                title: arabic ? 'صُنع لك' : 'Made for you',
                tracks: recent,
                onPlay: (i) => playTrackAt(ref, recent, i),
              ),
            ),
          // NOTE (smart shelves): the v1 provider contract exposes
          // playlists (`shelvesProvider`) but no smart-shelf source, so
          // there is deliberately no smart section here yet. When a
          // `smartShelvesProvider` lands, render its shelves below
          // "Made for you" using the same `_TrackRail`.
          // On this device — freshest collection tracks.
          _Stagger(
            index: 3,
            motion: motion,
            child: _TrackRail(
              title: arabic ? 'على هذا الجهاز' : 'On this device',
              tracks: onDevice,
              onPlay: (i) => playTrackAt(ref, onDevice, i),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fade + slight rise entrance for one Home section, staggered by
/// [index] and scaled by [motion] (instant at scale 0).
class _Stagger extends StatelessWidget {
  const _Stagger({
    required this.index,
    required this.motion,
    required this.child,
  });

  final int index;
  final SonataMotion motion;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: homeStaggerDuration(index, motion),
      curve: kSonataCurveEmphasizedDecelerate,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0, 1).toDouble(),
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 10),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// Blurred-artwork hero card for the featured album: artwork blurred
/// behind a bottom scrim, album title/artist and a play button.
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
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final albumTitle = track.album.trim().isNotEmpty
        ? track.album
        : track.title;
    final artist = track.albumArtist.trim().isNotEmpty
        ? track.albumArtist
        : track.artist;
    final meta = [
      if (artist.trim().isNotEmpty) artist,
      if (track.year > 0) '${track.year}',
      '${albumTracks.length} ${arabic ? 'مقطع' : 'tracks'}',
    ].join(' · ');

    return ClipRRect(
      borderRadius: BorderRadius.circular(tokens.cardRadius),
      child: SizedBox(
        height: 190,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Blurred artwork backdrop (oversized cover, clipped).
            ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: Align(
                  alignment: Alignment.center,
                  child: Cover(track: track, size: 560, radius: 0),
                ),
              ),
            ),
            // Bottom scrim for legibility.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.05),
                    Colors.black.withValues(alpha: 0.62),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(tokens.spacingMd),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    arabic ? 'ألبوم مميز' : 'FEATURED ALBUM',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white70,
                      letterSpacing: arabic ? 0 : 1.2,
                    ),
                  ),
                  SizedBox(height: tokens.spacingXs),
                  Text(
                    albumTitle,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    meta,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: Colors.white70,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  SizedBox(height: tokens.spacingSm),
                  FilledButton.icon(
                    onPressed: onPlay,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(arabic ? 'تشغيل' : 'Play'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Horizontal shelf: [SectionHeader] over a rail of square-cover cards.
class _TrackRail extends StatelessWidget {
  const _TrackRail({
    required this.title,
    required this.tracks,
    required this.onPlay,
  });

  final String title;
  final List<Track> tracks;

  /// Receives the tapped card index; the host owns the play context.
  final void Function(int index) onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: title),
        SizedBox(
          height: 182,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsetsDirectional.only(start: tokens.spacingMd),
            itemCount: tracks.length,
            separatorBuilder: (_, _) => SizedBox(width: tokens.spacingSm),
            itemBuilder: (context, i) {
              final track = tracks[i];
              return InkWell(
                onTap: () => onPlay(i),
                borderRadius: BorderRadius.circular(tokens.artworkRadius),
                child: SizedBox(
                  width: 132,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Cover(track: track, size: 132),
                      SizedBox(height: tokens.spacingXs),
                      Text(
                        track.title.trim().isNotEmpty
                            ? track.title
                            : track.artist,
                        style: theme.textTheme.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        track.artist,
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
    );
  }
}
