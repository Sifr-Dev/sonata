/// Now-playing screen in every profile layout, plus the mini player.
///
/// Layouts follow `profile.layout.nowPlaying` (classic / immersive /
/// lyricsFirst / videoFirst / minimal / driving); the immersive
/// layout and the profile's player-background setting share the
/// blurred-artwork backdrop (skipped when animations are disabled).
/// A local animated cover (see `domain/animated_art.dart`) may take
/// over the immersive backdrop — or fill the videoFirst pane when the
/// track has no real video — but only when motion is enabled; real
/// video always keeps videoFirst priority.
/// Transport and the action row (bookmark, lyrics, queue, sound,
/// sleep, A–B loop) are shared across layouts; driving mode keeps
/// only prev/play/next/like at ≥72dp targets.
///
/// Navigation targets the go_router locations `/player`, `/queue`
/// and `/lyrics` when a router is present, falling back to imperative
/// pushes (the `/sound` route does not exist in the shell router yet,
/// so Sound always pushes imperatively — see [_openRoute]).
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io' show File;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/conductor.dart';
import '../../audio/engine.dart';
import '../../core/providers.dart';
import '../../core/theme/sonata_tokens.dart';
import '../../data/cast/cast_session.dart';
import '../../data/cast/chromecast_client.dart';
import '../../data/cast/dlna_client.dart';
import '../../data/youtube/youtube_client.dart' show Chapter;
import '../../domain/animated_art.dart';
import '../../domain/miniplayer_style.dart';
import '../../domain/track.dart';
import '../../domain/wallpaper_prefs.dart';
import '../profile/sonata_profile.dart';
import '../widgets/cover.dart';
import '../widgets/track_tile.dart' show currentIsArabic, isArabicLocaleValue;
import 'effect_background.dart';
import 'lyrics_view.dart';
import 'queue_view.dart';
import 'seekbar.dart';
import 'sound_screen.dart';

// ---------------------------------------------------------------------------
// Providers + pure helpers
// ---------------------------------------------------------------------------

/// Whether [track] is currently in the likes list. Errors degrade to
/// false (the heart simply renders unfilled).
final trackLikedProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  trackId,
) async {
  try {
    final entries = await ref
        .watch(playlistRepositoryProvider)
        .entries(kLikesList);
    return entries.any((t) => t.id == trackId);
  } catch (_) {
    return false;
  }
});

/// Chapters for a track id: YouTube tracks fetch description chapters
/// through the conductor's client; anything else yields an empty list
/// (no seekbar ticks, no chapters button).
final trackChaptersProvider = FutureProvider.autoDispose
    .family<List<Chapter>, String>((ref, trackId) async {
      final conductor = ref.watch(conductorProvider);
      Track? track;
      for (final candidate in conductor.tracks) {
        if (candidate.id == trackId) {
          track = candidate;
          break;
        }
      }
      if (track == null || track.source != TrackSource.youtube) {
        return const [];
      }
      final videoId = youtubeVideoIdFor(track);
      if (videoId.isEmpty) return const [];
      try {
        final chapters = await conductor.youtube.fetchChapters(videoId);
        return [...chapters]..sort((a, b) => a.startMs.compareTo(b.startMs));
      } catch (_) {
        return const [];
      }
    });

/// Whether [track] can render as video in the video-first layout:
/// YouTube tracks (video-only stream paired with the playing audio)
/// and device video files (video MIME format or a `/video/` media
/// URI).
bool trackHasVideo(Track track) =>
    track.source == TrackSource.youtube ||
    (track.source == TrackSource.device &&
        (track.format.toLowerCase().startsWith('video/') ||
            track.id.contains('/video/')));

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

SonataProfile _profileOf(WidgetRef ref) =>
    ref.watch(settingsProvider).value?.profile ?? const SonataProfile();

String? _gestureAction(SonataProfile profile, String key) =>
    profile.gestures[key];

/// Pushes [path] through go_router when one is present (and
/// [useRouter] is set), otherwise pushes [fallback] imperatively so
/// the surfaces also work under a plain [MaterialApp] in tests.
void _openRoute(
  BuildContext context,
  String path,
  WidgetBuilder fallback, {
  Object? extra,
  bool useRouter = true,
}) {
  if (useRouter && GoRouter.maybeOf(context) != null) {
    context.push(path, extra: extra);
    return;
  }
  Navigator.of(context).push(MaterialPageRoute<void>(builder: fallback));
}

void _notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// Toggles [track] in the likes list through the playlist repository,
/// then refreshes [trackLikedProvider].
Future<void> _toggleLike(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  final repository = ref.read(playlistRepositoryProvider);
  try {
    final entries = await repository.entries(kLikesList);
    final updated = entries.any((t) => t.id == track.id)
        ? [
            for (final t in entries)
              if (t.id != track.id) t,
          ]
        : [...entries, track];
    await repository.replaceEntries(kLikesList, updated);
  } catch (_) {
    if (context.mounted) {
      _notice(
        context,
        _tr(
          currentIsArabic(ref),
          'Could not update favourites',
          'تعذر تحديث المفضلة',
        ),
      );
    }
    return;
  }
  ref.invalidate(trackLikedProvider(track.id));
}

String _sourceLabel(Track track, {bool arabic = false}) {
  return switch (track.source) {
    TrackSource.device => track.format.toUpperCase().replaceFirst('AUDIO/', ''),
    TrackSource.radio => arabic ? 'راديو مباشر' : 'LIVE RADIO',
    // Brand/proper names stay in Latin script in both locales.
    TrackSource.youtube => 'YOUTUBE MUSIC',
    TrackSource.server => arabic ? 'خادمك' : 'YOUR SERVER',
    TrackSource.archive => 'INTERNET ARCHIVE',
  };
}

/// Honest audio facts for the controls info line (DESIGN: bit-rate /
/// sample-rate / format always visible): format, bitrate, sample
/// rate and ReplayGain when known.
String _trackInfoLine(Track track) {
  final parts = <String>[];
  if (track.format.isNotEmpty) parts.add(track.format.toUpperCase());
  if (track.bitrate > 0) parts.add('${track.bitrate} kbps');
  if (track.sampleRate > 0) parts.add('${track.sampleRate} Hz');
  if (track.replayGainDb != 0) {
    final sign = track.replayGainDb > 0 ? '+' : '';
    parts.add('RG $sign${track.replayGainDb.toStringAsFixed(1)} dB');
  }
  return parts.join(' · ');
}

// ---------------------------------------------------------------------------
// Player screen
// ---------------------------------------------------------------------------

class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playbackProvider);
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final conductor = ref.watch(conductorProvider);
    final profile = _profileOf(ref);
    final track = conductor.current;
    final layout = profile.layout.nowPlaying;

    Widget withBackground(Widget child) {
      final background = _playerBackground(context, track, profile, layout);
      // Phase 4 wallpaper layer: user-picked image (blur+dim)
      // sits under the artwork/gradient backdrop.
      Widget? wallpaper;
      try {
        final prefs = ref.read(prefsProvider);
        final path = prefs.getString(WallpaperKeys.path);
        if (path != null && path.isNotEmpty) {
          final sigma = wallpaperBlurSigma(
            clampWallpaperBlur(prefs.getDouble(WallpaperKeys.blur) ?? 0.5),
          );
          final dimAlpha = clampWallpaperDim(
            prefs.getDouble(WallpaperKeys.dim) ?? 0.45,
          );
          wallpaper = Stack(
            children: [
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: sigma,
                    sigmaY: sigma,
                  ),
                  child: Image.file(
                    File(path),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
              Positioned.fill(
                child: Container(
                  color: Colors.black.withValues(alpha: dimAlpha),
                ),
              ),
            ],
          );
        }
      } catch (_) {
        wallpaper = null;
      }
      if (background == null && wallpaper == null) return child;
      // An explicit wallpaper replaces the artwork/gradient
      // backdrop (otherwise it would be hidden beneath it).
      if (wallpaper != null) {
        return Stack(
          children: [
            Positioned.fill(child: wallpaper),
            child,
          ],
        );
      }
      return Stack(
        children: [
          Positioned.fill(child: background!),
          child,
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_tr(arabic, 'Now playing', 'يتم التشغيل الآن')),
        actions: [
          IconButton(
            tooltip: _tr(arabic, 'Sound', 'الصوت'),
            onPressed: () => _openRoute(
              context,
              '/sound',
              (_) => const SoundScreen(),
              // No /sound GoRoute exists in the shell router yet;
              // push imperatively until integration adds one.
              useRouter: false,
            ),
            icon: const Icon(Icons.equalizer),
          ),
          IconButton(
            tooltip: _tr(arabic, 'Queue', 'قائمة الانتظار'),
            onPressed: () =>
                _openRoute(context, '/queue', (_) => const QueueView()),
            icon: const Icon(Icons.queue_music),
          ),
        ],
      ),
      body: track == null
          ? const _EmptyQueue()
          : SafeArea(
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide =
                      box.maxWidth > 640 && box.maxWidth > box.maxHeight;
                  final controls = _Controls(conductor, track);

                  Widget artwork(
                    double size, {
                    bool gestures = true,
                    double? radius,
                  }) => _Artwork(
                    conductor: conductor,
                    track: track,
                    profile: profile,
                    size: size,
                    gestures: gestures,
                    radius: radius,
                  );

                  if (layout == SonataNowPlayingLayout.driving) {
                    return withBackground(
                      _DrivingLayout(conductor: conductor, track: track),
                    );
                  }

                  if (layout == SonataNowPlayingLayout.minimal) {
                    return withBackground(
                      ListView(
                        padding: const EdgeInsets.all(22),
                        children: [
                          Row(
                            children: [
                              artwork(56, gestures: false, radius: 8),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      track.title,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      track.artist,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyLarge,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (conductor.failed) ...[
                            const SizedBox(height: 16),
                            _FailedBanner(onRetry: conductor.play),
                          ],
                          if (!track.isLive) ...[
                            const SizedBox(height: 16),
                            _Seek(conductor, track),
                          ],
                          const SizedBox(height: 14),
                          _TransportRow(conductor),
                        ],
                      ),
                    );
                  }

                  if (layout == SonataNowPlayingLayout.lyricsFirst &&
                      !track.isLive) {
                    final lower = ListView(
                      padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
                      children: [
                        Row(
                          children: [
                            artwork(56, radius: 8),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    track.title,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    track.artist,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            _LikeButton(track),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (conductor.failed)
                          _FailedBanner(onRetry: conductor.play),
                        _Seek(conductor, track),
                        const SizedBox(height: 8),
                        _TransportRow(conductor),
                        const SizedBox(height: 14),
                        _ActionRow(conductor, track),
                      ],
                    );
                    return withBackground(
                      wide
                          ? Row(
                              children: [
                                Expanded(child: LyricsBody(track)),
                                Expanded(child: lower),
                              ],
                            )
                          : Column(
                              children: [
                                Expanded(flex: 55, child: LyricsBody(track)),
                                Expanded(flex: 45, child: lower),
                              ],
                            ),
                    );
                  }

                  if (layout == SonataNowPlayingLayout.videoFirst &&
                      trackHasVideo(track)) {
                    // Real video always wins in videoFirst: even when an
                    // animated cover exists for this track, the track's
                    // own video stream is what this layout is for. (The
                    // animated cover only takes precedence as the
                    // immersive background — see below.)
                    return withBackground(
                      ListView(
                        padding: const EdgeInsets.all(22),
                        children: [
                          _EmbeddedVideo(
                            conductor,
                            track,
                            key: ValueKey('video-${track.id}'),
                          ),
                          const SizedBox(height: 16),
                          controls,
                        ],
                      ),
                    );
                  }

                  if (layout == SonataNowPlayingLayout.videoFirst) {
                    // No real video (the branch above returned): an
                    // animated cover fills the video pane instead of
                    // falling through to the classic layout. Skipped
                    // entirely when the profile disables motion.
                    final animatedPath = profile.animation.motionScale == 0
                        ? null
                        : animatedCoverPathFor(
                            track,
                            portrait: box.maxHeight >= box.maxWidth,
                          );
                    if (animatedPath != null) {
                      return withBackground(
                        ListView(
                          padding: const EdgeInsets.all(22),
                          children: [
                            _EmbeddedVideo(
                              conductor,
                              track,
                              key: ValueKey(
                                'animated-cover-${track.id}-$animatedPath',
                              ),
                              sourceUriOverride: Uri.file(animatedPath),
                            ),
                            const SizedBox(height: 16),
                            controls,
                          ],
                        ),
                      );
                    }
                    // No real video and no animated cover: the classic
                    // fallback below applies.
                  }

                  if (layout == SonataNowPlayingLayout.oneHanded) {
                    // Super-Namida one-handed layout: artwork fitted
                    // into the space above a bottom-anchored thumb
                    // cluster (title/seek/transport/actions). Never
                    // scrolls — every control stays in reach.
                    return withBackground(
                      Column(
                        children: [
                          Expanded(
                            child: Center(
                              child: LayoutBuilder(
                                builder: (context, bc) {
                                  final side = (bc.maxWidth - 56)
                                      .clamp(96.0, 420.0)
                                      .clamp(
                                        96.0,
                                        (bc.maxHeight - 16).clamp(96.0, 420.0),
                                      )
                                      .toDouble();
                                  return artwork(side);
                                },
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
                            child: _Controls(
                              conductor,
                              track,
                              bigTransport: true,
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  if (layout == SonataNowPlayingLayout.immersive) {
                    final size =
                        (wide ? box.maxWidth * 0.32 : box.maxWidth - 56)
                            .clamp(120.0, 280.0)
                            .toDouble();
                    final content = ListView(
                      padding: const EdgeInsets.all(22),
                      children: [
                        Center(child: artwork(size)),
                        const SizedBox(height: 24),
                        _GlassControls(child: controls),
                      ],
                    );
                    // Animated-cover precedence (immersive only): when
                    // motion is enabled and a local anim/<album>.mp4
                    // exists, the muted clip replaces the static
                    // blurred-artwork backdrop as a full-bleed
                    // background; the foreground artwork above is
                    // unchanged. motionScale == 0 keeps the static art.
                    final animatedPath = profile.animation.motionScale == 0
                        ? null
                        : animatedCoverPathFor(
                            track,
                            portrait: box.maxHeight >= box.maxWidth,
                          );
                    if (animatedPath == null) return withBackground(content);
                    return Stack(
                      children: [
                        Positioned.fill(
                          child: _AnimatedCoverBackground(
                            conductor: conductor,
                            track: track,
                            sourcePath: animatedPath,
                          ),
                        ),
                        content,
                      ],
                    );
                  }

                  // Classic, plus the lyricsFirst (live) and
                  // videoFirst (no video) fallbacks.
                  final size = (wide ? box.maxWidth * 0.39 : box.maxWidth - 56)
                      .clamp(100.0, 430.0)
                      .toDouble();
                  return withBackground(
                    ListView(
                      padding: const EdgeInsets.all(22),
                      children: [
                        if (wide)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              artwork(size),
                              const SizedBox(width: 26),
                              Expanded(child: controls),
                            ],
                          )
                        else ...[
                          Center(child: artwork(size)),
                          const SizedBox(height: 24),
                          controls,
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
    );
  }
}

class _EmptyQueue extends ConsumerWidget {
  const _EmptyQueue();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.queue_music_outlined,
              size: 56,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              _tr(arabic, 'Your queue is empty', 'قائمة الانتظار فارغة'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              _tr(
                arabic,
                'Play something and it will show up here.',
                'شغّل شيئاً وسيظهر هنا.',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-bleed backdrop for the immersive layout (always blurred art)
/// and for the classic-family layouts when the profile asks for
/// artworkBlur/gradient. Null means no backdrop. With animations
/// disabled the blur is skipped (static dim artwork only).
Widget? _playerBackground(
  BuildContext context,
  Track? track,
  SonataProfile profile,
  SonataNowPlayingLayout layout,
) {
  if (track == null) return null;
  final kind = layout == SonataNowPlayingLayout.immersive
      ? SonataPlayerBackground.artworkBlur
      : profile.layout.playerBackground;
  switch (kind) {
    case SonataPlayerBackground.none:
      return null;
    case SonataPlayerBackground.aurora:
      return const AnimatedEffectBackground(kind: 'aurora');
    case SonataPlayerBackground.snow:
      return const AnimatedEffectBackground(kind: 'snow');
    case SonataPlayerBackground.gradient:
      final scheme = Theme.of(context).colorScheme;
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primaryContainer.withValues(alpha: 0.55),
              scheme.surface,
            ],
          ),
        ),
      );
    case SonataPlayerBackground.artworkBlur:
      final blur = !MediaQuery.of(context).disableAnimations;
      final scheme = Theme.of(context).colorScheme;
      final overlay =
          (Theme.of(context).brightness == Brightness.dark
                  ? Colors.black
                  : scheme.surface)
              .withValues(alpha: 0.45);
      return LayoutBuilder(
        builder: (context, box) {
          final side = box.maxWidth > box.maxHeight
              ? box.maxWidth
              : box.maxHeight;
          Widget art = Cover(track: track, size: side, radius: 0);
          if (blur) {
            art = ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: art,
            );
          }
          return Stack(
            children: [
              Positioned.fill(
                child: ClipRect(
                  child: Align(
                    alignment: Alignment.center,
                    child: OverflowBox(
                      minWidth: side,
                      maxWidth: side,
                      minHeight: side,
                      maxHeight: side,
                      child: art,
                    ),
                  ),
                ),
              ),
              Positioned.fill(child: Container(color: overlay)),
            ],
          );
        },
      );
  }
}

/// Frosted-glass wrapper for the immersive controls (plain translucent
/// surface when animations/transparency reduction are on).
class _GlassControls extends StatelessWidget {
  const _GlassControls({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;
    final glassy =
        !MediaQuery.of(context).disableAnimations &&
        !MediaQuery.of(context).accessibleNavigation;
    final surface = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer.withValues(alpha: glassy ? 0.55 : 0.85),
        borderRadius: BorderRadius.circular(tokens.radiusXl),
      ),
      child: child,
    );
    if (!glassy) return surface;
    return ClipRRect(
      borderRadius: BorderRadius.circular(tokens.radiusXl),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: surface,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Artwork + profile gesture dispatch
// ---------------------------------------------------------------------------

/// Hero artwork with the profile gesture table attached. Thresholds:
/// horizontal velocity beyond ±120 for swipeLeft/swipeRight, vertical
/// beyond 160 (down) for swipeDown. The seekbar owns its own
/// horizontal drags; artwork drags only fire on release velocity, so
/// the two never fight over the same gesture.
class _Artwork extends ConsumerWidget {
  const _Artwork({
    required this.conductor,
    required this.track,
    required this.profile,
    required this.size,
    this.gestures = true,
    this.radius,
  });

  final Conductor conductor;
  final Track track;
  final SonataProfile profile;
  final double size;
  final bool gestures;
  final double? radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = Hero(
      tag: 'cover',
      child: Cover(track: track, size: size, radius: radius),
    );
    if (!gestures) return cover;
    return GestureDetector(
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -120) {
          _dispatch(context, ref, 'swipeLeft');
        } else if (velocity > 120) {
          _dispatch(context, ref, 'swipeRight');
        }
      },
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) > 160) {
          _dispatch(context, ref, 'swipeDown');
        }
      },
      onDoubleTap: () => _dispatch(context, ref, 'doubleTap'),
      onLongPress: () => _dispatch(context, ref, 'longPress'),
      child: cover,
    );
  }

  void _dispatch(BuildContext context, WidgetRef ref, String gestureKey) {
    final action = _gestureAction(profile, gestureKey);
    _runGestureAction(context, ref, conductor, track, action);
  }
}

/// Runs one profile gesture action id. Unknown/`none` actions are
/// no-ops; legacy aliases from the pre-rebuild profile vocabulary are
/// accepted alongside the current ids.
void _runGestureAction(
  BuildContext context,
  WidgetRef ref,
  Conductor conductor,
  Track track,
  String? action,
) {
  switch (action) {
    case 'nextTrack':
    case 'next':
      conductor.skipToNext();
    case 'previousTrack':
    case 'previous':
      conductor.skipToPrevious();
    case 'playPause':
      if (conductor.playing) {
        conductor.pause();
      } else {
        conductor.play();
      }
    case 'toggleLyrics':
      if (!track.isLive) {
        _openRoute(
          context,
          '/lyrics',
          (_) => LyricsView(track: track),
          extra: track,
        );
      }
    case 'like':
    case 'toggleFavorite':
      _toggleLike(context, ref, track);
    case 'bookmark':
      () async {
        await conductor.bookmark();
        if (context.mounted) {
          _notice(
            context,
            '${_tr(currentIsArabic(ref), 'Bookmark', 'إشارة مرجعية')} · '
            '${clock(conductor.engine.position)}',
          );
        }
      }();
    case 'openQueue':
      _openRoute(context, '/queue', (_) => const QueueView());
    case 'seekForward10':
      conductor.seek(conductor.engine.position + const Duration(seconds: 10));
    case 'seekBack10':
      final back = conductor.engine.position - const Duration(seconds: 10);
      conductor.seek(back.isNegative ? Duration.zero : back);
    case 'pop':
    case 'minimizePlayer':
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    case 'open':
      _openRoute(context, '/player', (_) => const PlayerScreen());
    case 'showTrackMenu':
      _showTrackMenu(context, conductor, track, currentIsArabic(ref));
    case 'expandArtwork':
      _showExpandedArtwork(context, track);
    default:
      break;
  }
}

void _showTrackMenu(
  BuildContext context,
  Conductor conductor,
  Track track,
  bool arabic,
) {
  showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(title: Text(track.title), subtitle: Text(track.artist)),
          if (!track.isLive)
            ListTile(
              leading: const Icon(Icons.lyrics_outlined),
              title: Text(_tr(arabic, 'Lyrics', 'الكلمات')),
              onTap: () {
                Navigator.pop(sheetContext);
                _openRoute(
                  context,
                  '/lyrics',
                  (_) => LyricsView(track: track),
                  extra: track,
                );
              },
            ),
          ListTile(
            leading: const Icon(Icons.queue_music),
            title: Text(_tr(arabic, 'Queue', 'قائمة الانتظار')),
            onTap: () {
              Navigator.pop(sheetContext);
              _openRoute(context, '/queue', (_) => const QueueView());
            },
          ),
          ListTile(
            leading: const Icon(Icons.equalizer),
            title: Text(_tr(arabic, 'Sound', 'الصوت')),
            onTap: () {
              Navigator.pop(sheetContext);
              _openRoute(
                context,
                '/sound',
                (_) => const SoundScreen(),
                useRouter: false,
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.bookmark_add_outlined),
            title: Text(_tr(arabic, 'Bookmark here', 'ضع إشارة مرجعية هنا')),
            onTap: () async {
              Navigator.pop(sheetContext);
              await conductor.bookmark();
              if (context.mounted) {
                _notice(
                  context,
                  '${_tr(arabic, 'Bookmark', 'إشارة مرجعية')} · '
                  '${clock(conductor.engine.position)}',
                );
              }
            },
          ),
        ],
      ),
    ),
  );
}

void _showExpandedArtwork(BuildContext context, Track track) {
  showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: GestureDetector(
        onTap: () => Navigator.pop(dialogContext),
        child: InteractiveViewer(child: Cover(track: track, size: 320)),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Controls, transport, action row
// ---------------------------------------------------------------------------

/// Title/artist/info + seek + transport + action row shared by the
/// classic, immersive and video layouts.
class _Controls extends ConsumerWidget {
  const _Controls(this.conductor, this.track, {this.bigTransport = false});

  final Conductor conductor;
  final Track track;

  /// Extra-large transport (one-handed layout).
  final bool bigTransport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final theme = Theme.of(context);
    final info = _trackInfoLine(track);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${_sourceLabel(track, arabic: arabic)}     •     '
          '${conductor.index + 1} / ${conductor.tracks.length}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                track.title,
                style: theme.textTheme.headlineMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            _LikeButton(track),
          ],
        ),
        Text(
          track.artist.isNotEmpty
              ? track.artist
              : _tr(arabic, 'Unknown artist', 'فنان غير معروف'),
          style: theme.textTheme.bodyLarge,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (info.isNotEmpty)
          Text(
            info,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        const SizedBox(height: 10),
        if (conductor.failed) _FailedBanner(onRetry: conductor.play),
        if (!track.isLive) _Seek(conductor, track),
        const SizedBox(height: 14),
        _TransportRow(conductor, big: bigTransport),
        const SizedBox(height: 14),
        _ActionRow(conductor, track),
      ],
    );
  }
}

/// Waveform seekbar wired to the conductor, with chapter ticks from
/// [trackChaptersProvider].
class _Seek extends ConsumerWidget {
  const _Seek(this.conductor, this.track);

  final Conductor conductor;
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totalMs = conductor.engine.duration?.inMilliseconds ?? track.ms;
    final chapters = track.isLive
        ? const <Chapter>[]
        : ref.watch(trackChaptersProvider(track.id)).value ?? const <Chapter>[];
    return WaveformSeekbar(
      key: ValueKey(track.id),
      trackId: track.id,
      positionStream: conductor.positionStream,
      initialPosition: conductor.engine.position,
      totalMs: totalMs,
      onSeek: conductor.seek,
      chapterFractions: chapterTickFractions([
        for (final chapter in chapters) chapter.startMs,
      ], totalMs),
    );
  }
}

class _FailedBanner extends ConsumerWidget {
  const _FailedBanner({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline,
            color: theme.colorScheme.onErrorContainer,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _tr(arabic, 'Playback failed', 'فشل التشغيل'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(_tr(arabic, 'Retry', 'إعادة المحاولة')),
          ),
        ],
      ),
    );
  }
}

class _LikeButton extends ConsumerWidget {
  const _LikeButton(this.track);

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = ref.watch(trackLikedProvider(track.id)).value ?? false;
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final primary = Theme.of(context).colorScheme.primary;
    return IconButton(
      tooltip: liked
          ? _tr(arabic, 'Remove from favourites', 'إزالة من المفضلة')
          : _tr(arabic, 'Add to favourites', 'إضافة إلى المفضلة'),
      onPressed: () => _toggleLike(context, ref, track),
      icon: Icon(
        liked ? Icons.favorite : Icons.favorite_border,
        color: liked ? primary : null,
      ),
    );
  }
}

/// Circular play/pause transport button; shows a spinner while the
/// conductor resolves a stream and a retry affordance after failure.
class _PlayPauseButton extends ConsumerWidget {
  const _PlayPauseButton(
    this.conductor, {
    this.compact = false,
    this.big = false,
  });

  final Conductor conductor;
  final bool compact;

  /// Extra-large thumb target (one-handed layout transport).
  final bool big;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final scheme = Theme.of(context).colorScheme;
    final failed = conductor.failed;
    final active = conductor.playing;
    final busy = conductor.resolving && !failed;
    final Widget icon;
    if (failed) {
      icon = Icon(
        Icons.refresh,
        size: big
            ? 40
            : compact
            ? 22
            : 34,
      );
    } else if (busy) {
      icon = SizedBox.square(
        dimension: big
            ? 44
            : compact
            ? 20
            : 36,
        child: CircularProgressIndicator(
          color: scheme.onPrimary,
          strokeWidth: 2,
        ),
      );
    } else {
      icon = Icon(
        active ? Icons.pause_rounded : Icons.play_arrow_rounded,
        size: big
            ? 48
            : compact
            ? 23
            : 42,
      );
    }
    return IconButton.filled(
      tooltip: failed
          ? _tr(arabic, 'Retry', 'إعادة المحاولة')
          : active
          ? _tr(arabic, 'Pause', 'إيقاف مؤقت')
          : _tr(arabic, 'Play', 'تشغيل'),
      // One-handed floors: compact (miniplayer) 56dp, big
      // (one-handed layout transport) 68dp thumb targets.
      style: big
          ? IconButton.styleFrom(minimumSize: const Size(68, 68))
          : compact
          ? IconButton.styleFrom(minimumSize: const Size(56, 56))
          : null,
      onPressed: failed || !active ? conductor.play : conductor.pause,
      icon: icon,
    );
  }
}

/// Shuffle / previous / play-pause / next / repeat row.
class _TransportRow extends ConsumerWidget {
  const _TransportRow(this.conductor, {this.big = false});

  final Conductor conductor;

  /// Extra-large thumb targets (one-handed layout).
  final bool big;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final scheme = Theme.of(context).colorScheme;
    final loop = conductor.loopModeIndex;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: _tr(arabic, 'Shuffle', 'خلط'),
              onPressed: conductor.shuffle,
              icon: Icon(
                Icons.shuffle,
                color: conductor.shuffleOn ? scheme.primary : scheme.outline,
              ),
            ),
            IconButton(
              tooltip: _tr(arabic, 'Previous', 'السابق'),
              onPressed: conductor.skipToPrevious,
              icon: Icon(Icons.skip_previous_rounded, size: big ? 42 : 36),
            ),
            _PlayPauseButton(conductor, big: big),
            IconButton(
              tooltip: _tr(arabic, 'Next', 'التالي'),
              onPressed: conductor.skipToNext,
              icon: Icon(Icons.skip_next_rounded, size: big ? 42 : 36),
            ),
            IconButton(
              tooltip: loop == 2
                  ? _tr(arabic, 'Repeat one', 'تكرار واحد')
                  : loop == 1
                  ? _tr(arabic, 'Repeat all', 'تكرار الكل')
                  : _tr(arabic, 'Repeat off', 'إيقاف التكرار'),
              onPressed: conductor.cycleRepeat,
              icon: Icon(
                loop == 2 ? Icons.repeat_one : Icons.repeat,
                color: loop == 0 ? scheme.outline : scheme.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bookmark / lyrics / chapters / A–B loop / queue / sound / sleep.
class _ActionRow extends ConsumerWidget {
  const _ActionRow(this.conductor, this.track);

  final Conductor conductor;
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final chapters = track.isLive
        ? const <Chapter>[]
        : ref.watch(trackChaptersProvider(track.id)).value ?? const <Chapter>[];
    final sleepLabel = conductor.sleepActive
        ? conductor.sleepDuration != null
              ? clock(conductor.sleepDuration!)
              : arabic
              ? '${conductor.sleepTracksRemaining ?? 0} مقطوعة'
              : '${conductor.sleepTracksRemaining ?? 0} trk'
        : _tr(arabic, 'Sleep', 'مؤقت النوم');
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(),
        // One-handed: single horizontally scrollable row of ≥48dp
        // targets — never wraps Cast/Sleep below the fold.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: _tr(arabic, 'Bookmark', 'إشارة مرجعية'),
                icon: const Icon(Icons.bookmark_add_outlined),
                onPressed: () async {
                  await conductor.bookmark();
                  if (context.mounted) {
                    _notice(
                      context,
                      '${_tr(arabic, 'Bookmark', 'إشارة مرجعية')} · '
                      '${clock(conductor.engine.position)}',
                    );
                  }
                },
              ),
              if (!track.isLive)
                TextButton.icon(
                  // One-handed floor: action-row buttons ≥48dp tall.
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => _openRoute(
                    context,
                    '/lyrics',
                    (_) => LyricsView(track: track),
                    extra: track,
                  ),
                  icon: const Icon(Icons.lyrics_outlined),
                  label: Text(_tr(arabic, 'Lyrics', 'الكلمات')),
                ),
              if (!track.isLive && chapters.isNotEmpty)
                TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (_) => _ChaptersSheet(conductor, chapters),
                  ),
                  icon: const Icon(Icons.list),
                  label: Text(_tr(arabic, 'Chapters', 'الفصول')),
                ),
              if (!track.isLive)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: conductor.loopPoints,
                  child: Text(
                    conductor.pointA == null
                        ? 'A – B'
                        : conductor.pointB == null
                        ? '${clock(conductor.pointA!)} – B'
                        : '${clock(conductor.pointA!)} – '
                              '${clock(conductor.pointB!)} ×',
                  ),
                ),
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () =>
                    _openRoute(context, '/queue', (_) => const QueueView()),
                icon: const Icon(Icons.queue_music),
                label: Text(_tr(arabic, 'Queue', 'قائمة الانتظار')),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => _openRoute(
                  context,
                  '/sound',
                  (_) => const SoundScreen(),
                  useRouter: false,
                ),
                icon: const Icon(Icons.equalizer),
                label: Text(_tr(arabic, 'Sound', 'الصوت')),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => _showSleepSheet(context, conductor, arabic),
                icon: const Icon(Icons.bedtime_outlined),
                label: Text(sleepLabel),
              ),
              _CastButton(conductor, track, arabic),
            ],
          ),
        ),
      ],
    );
  }
}

/// DLNA cast toggle in the action row (always visible). First tap
/// opens the device picker; while a session is active the button is
/// tinted and a second tap stops the renderer. Streamed tracks cast
/// via their http(s) URL (`resolveCastUrl`); local device files are
/// served from this device over LAN HTTP (`CastFileServer`).
/// Local playback is not paused when casting starts (position-sync
/// handoff is a follow-up).
class _CastButton extends StatefulWidget {
  const _CastButton(this.conductor, this.track, this.arabic);

  final Conductor conductor;
  final Track track;

  /// Locale flag supplied by [_ActionRow] (its Consumer parent), so
  /// this stateful widget stays a plain [StatefulWidget].
  final bool arabic;

  @override
  State<_CastButton> createState() => _CastButtonState();
}

class _CastButtonState extends State<_CastButton> {
  CastSession? _session;

  /// Whether local playback was running when casting started —
  /// stop-cast resumes locally at the renderer position only then.
  bool _wasPlayingBeforeCast = false;

  @override
  void dispose() {
    unawaited(_session?.close());
    super.dispose();
  }

  Future<void> _onPressed() async {
    final session = _session;
    if (session != null) {
      final name = session.deviceName;
      Duration? resumeAt;
      try {
        final pos = await session.getPosition();
        if (pos.duration > Duration.zero) resumeAt = pos.position;
      } catch (_) {
        // Renderer gone: stop-cast just clears state below.
      }
      try {
        await session.stop();
        await session.close();
      } catch (_) {
        // Renderer may already be gone; clearing local state anyway.
      }
      if (mounted) {
        setState(() => _session = null);
        _notice(
          context,
          _tr(widget.arabic, 'Stopped casting to $name', 'توقف البث إلى $name'),
        );
      }
      // Detach first: seek/play below must drive the local engine,
      // not the (now stopped) renderer.
      widget.conductor.detachCastSession();
      // Hand back: seek local engine to where the renderer got to,
      // and resume if casting interrupted playback.
      if (resumeAt != null) {
        try {
          await widget.conductor.seek(resumeAt);
          if (_wasPlayingBeforeCast) await widget.conductor.play();
        } catch (_) {
          // Local engine may have been restarted meanwhile.
        }
      }
      _wasPlayingBeforeCast = false;
      return;
    }
    _wasPlayingBeforeCast = widget.conductor.playing;
    final started = await showModalBottomSheet<CastSession>(
      context: context,
      builder: (_) =>
          _CastPickerSheet(widget.conductor, widget.track, widget.arabic),
    );
    if (!mounted || started == null) return;
    setState(() => _session = started);
    _notice(
      context,
      _tr(
        widget.arabic,
        'Casting to ${started.deviceName}',
        'جارٍ البث إلى ${started.deviceName}',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = _session != null;
    final primary = Theme.of(context).colorScheme.primary;
    return TextButton.icon(
      onPressed: _onPressed,
      icon: Icon(Icons.cast, color: active ? primary : null),
      label: Text(_tr(widget.arabic, 'Cast', 'بث')),
    );
  }
}

/// Discovery sheet (DLNA SSDP + Chromecast mDNS): spinner while
/// searching, then the device lists. Tapping a device resolves a
/// castable URL and starts the cast, popping the live
/// [CastSession] on success; failures stay in the sheet as an
/// error line. Manual entry accepts either a DLNA description URL
/// (`http://host:port/desc.xml`) or a bare Chromecast address
/// (`host` / `host:port`, default CASTV2 port 8009).
class _CastPickerSheet extends StatefulWidget {
  const _CastPickerSheet(this.conductor, this.track, this.arabic);

  final Conductor conductor;
  final Track track;

  /// Locale flag forwarded from [_CastButton] / [_ActionRow].
  final bool arabic;

  @override
  State<_CastPickerSheet> createState() => _CastPickerSheetState();
}

class _CastPickerSheetState extends State<_CastPickerSheet> {
  final DlnaClient _client = DlnaClient();
  late final Future<List<DlnaDevice>> _devices = _client.discover();
  late final Future<List<ChromecastDevice>> _ccDevices =
      discoverChromecastDevices();
  DlnaDevice? _busy;
  ChromecastDevice? _busyCc;
  String? _error;

  // Manual renderer address (SSDP/mDNS miss devices on some
  // networks and in emulators; direct entry always works).
  final TextEditingController _manualController = TextEditingController();
  final List<DlnaDevice> _manualDevices = [];
  final List<ChromecastDevice> _manualCcDevices = [];
  bool _manualBusy = false;

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  Future<void> _connectManual() async {
    if (_manualBusy) return;
    var text = _manualController.text.trim();
    if (text.isEmpty) return;
    // Bare `host` / `host:port` (no scheme, no path) is a Chromecast
    // address; anything URL-shaped is treated as a DLNA description.
    if (!text.contains('://') && !text.contains('/')) {
      final parts = text.split(':');
      final host = parts.first.trim();
      final port = parts.length > 1
          ? int.tryParse(parts[1].trim())
          : kChromecastPort;
      if (host.isEmpty || port == null || port < 1 || port > 65535) {
        setState(
          () => _error = _tr(
            widget.arabic,
            'That does not look like a Chromecast address',
            'لا يبدو هذا عنوان Chromecast صالحاً',
          ),
        );
        return;
      }
      setState(() {
        _error = null;
        _manualCcDevices.add(
          ChromecastDevice(name: host, host: host, port: port),
        );
      });
      return;
    }
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) {
      setState(
        () => _error = _tr(
          widget.arabic,
          'That does not look like a renderer address',
          'لا يبدو هذا عنوان جهاز تشغيل صالحاً',
        ),
      );
      return;
    }
    setState(() {
      _manualBusy = true;
      _error = null;
    });
    try {
      final device = await deviceFromDescriptionUrl(_client.get, uri);
      if (!mounted) return;
      setState(() {
        _manualBusy = false;
        if (device == null) {
          _error = _tr(
            widget.arabic,
            'No AVTransport service at that address',
            'لا توجد خدمة بث على هذا العنوان',
          );
        } else {
          _manualDevices.add(device);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _manualBusy = false;
        _error = '$e';
      });
    }
  }

  Future<void> _castTo(DlnaDevice device) async {
    if (_busy != null) return;
    setState(() {
      _busy = device;
      _error = null;
    });
    DlnaCastSession? session;
    try {
      session = DlnaCastSession(device, client: _client);
      // Cast-start handoff: renderer seeks to the local position
      // before playing; local playback pauses once it succeeds.
      final startAt = widget.conductor.engine.position;
      final wasPlaying = widget.conductor.playing;
      if (CastFileServer.localFileFor(widget.track) != null) {
        // Local device file: serve it from this device over LAN HTTP.
        await session.playLocalTrack(widget.track, startAt: startAt);
      } else {
        final url = await resolveCastUrl(
          widget.track,
          youtubeResolver: widget.conductor.youtube.resolveAudio,
        );
        if (!mounted) return;
        if (url == null) {
          setState(() {
            _busy = null;
            _error = _tr(
              widget.arabic,
              'Could not resolve a stream URL for this track',
              'تعذر الحصول على رابط بث لهذا المقطع',
            );
          });
          return;
        }
        await session.playTrack(url, widget.track, startAt: startAt);
      }
      // Pause local BEFORE attaching (attach reroutes transport to
      // the renderer; pausing after would pause the cast itself).
      if (wasPlaying) {
        try {
          await widget.conductor.pause();
        } catch (_) {
          // Renderer is already playing; local pause is best-effort.
        }
      }
      widget.conductor.attachCastSession(
        session,
        streamResolver: (track) => resolveCastUrl(
          track,
          youtubeResolver: widget.conductor.youtube.resolveAudio,
        ),
      );
      if (!mounted) return;
      Navigator.pop(context, session);
    } on DlnaException catch (e) {
      unawaited(session?.close());
      if (!mounted) return;
      setState(() {
        _busy = null;
        _error = e.message;
      });
    } catch (e) {
      unawaited(session?.close());
      if (!mounted) return;
      setState(() {
        _busy = null;
        _error = '$e';
      });
    }
  }

  /// Chromecast counterpart of [_castTo]: same handoff semantics
  /// (renderer starts at the local position; local pauses only
  /// after the LOAD lands), against a [ChromecastCastSession].
  Future<void> _castToChromecast(ChromecastDevice device) async {
    if (_busy != null || _busyCc != null) return;
    setState(() {
      _busyCc = device;
      _error = null;
    });
    ChromecastCastSession? session;
    try {
      session = ChromecastCastSession(device);
      final startAt = widget.conductor.engine.position;
      final wasPlaying = widget.conductor.playing;
      if (CastFileServer.localFileFor(widget.track) != null) {
        await session.playLocalTrack(widget.track, startAt: startAt);
      } else {
        final url = await resolveCastUrl(
          widget.track,
          youtubeResolver: widget.conductor.youtube.resolveAudio,
        );
        if (!mounted) return;
        if (url == null) {
          setState(() {
            _busyCc = null;
            _error = _tr(
              widget.arabic,
              'Could not resolve a stream URL for this track',
              'تعذر الحصول على رابط بث لهذا المقطع',
            );
          });
          return;
        }
        await session.playTrack(url, widget.track, startAt: startAt);
      }
      if (wasPlaying) {
        try {
          await widget.conductor.pause();
        } catch (_) {
          // Renderer is already playing; local pause is best-effort.
        }
      }
      widget.conductor.attachCastSession(
        session,
        streamResolver: (track) => resolveCastUrl(
          track,
          youtubeResolver: widget.conductor.youtube.resolveAudio,
        ),
      );
      if (!mounted) return;
      Navigator.pop(context, session);
    } on CastException catch (e) {
      unawaited(session?.close());
      if (!mounted) return;
      setState(() {
        _busyCc = null;
        _error = e.message;
      });
    } catch (e) {
      unawaited(session?.close());
      if (!mounted) return;
      setState(() {
        _busyCc = null;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              _tr(widget.arabic, 'Cast to', 'البث إلى'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                    child: Text(
                      'DLNA',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  FutureBuilder<List<DlnaDevice>>(
                    future: _devices,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final devices = [
                        ...(snapshot.data ?? const <DlnaDevice>[]),
                        ..._manualDevices,
                      ];
                      if (devices.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                          child: Text(
                            _tr(
                              widget.arabic,
                              'No DLNA devices found on this network.\n'
                                  'Make sure the renderer is on the same Wi-Fi.',
                              'لم يتم العثور على أجهزة DLNA على هذه الشبكة.\n'
                                  'تأكد من أن جهاز التشغيل على نفس شبكة Wi-Fi.',
                            ),
                          ),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: devices.length,
                        itemBuilder: (context, index) {
                          final device = devices[index];
                          final busy = _busy == device;
                          return ListTile(
                            leading: busy
                                ? const SizedBox.square(
                                    dimension: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.cast),
                            title: Text(device.name),
                            subtitle: Text(device.deviceType),
                            onTap: _busy == null && _busyCc == null
                                ? () => _castTo(device)
                                : null,
                          );
                        },
                      );
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Text(
                      'Chromecast',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  FutureBuilder<List<ChromecastDevice>>(
                    future: _ccDevices,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done &&
                          _manualCcDevices.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final devices = [
                        ...(snapshot.data ?? const <ChromecastDevice>[]),
                        ..._manualCcDevices,
                      ];
                      if (devices.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                          child: Text(
                            _tr(
                              widget.arabic,
                              'No Chromecast devices found on this network.',
                              'لم يتم العثور على أجهزة Chromecast على هذه الشبكة.',
                            ),
                          ),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: devices.length,
                        itemBuilder: (context, index) {
                          final device = devices[index];
                          final busy = _busyCc == device;
                          return ListTile(
                            leading: busy
                                ? const SizedBox.square(
                                    dimension: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.cast_connected),
                            title: Text(device.name),
                            subtitle: Text(
                              device.model == null
                                  ? 'Chromecast'
                                  : 'Chromecast · ${device.model}',
                            ),
                            onTap: _busy == null && _busyCc == null
                                ? () => _castToChromecast(device)
                                : null,
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _manualController,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => _connectManual(),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: _tr(
                        widget.arabic,
                        'Renderer address',
                        'عنوان جهاز التشغيل',
                      ),
                      hintText:
                          '192.168.1.50:8009 · http://192.168.1.50/desc.xml',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _manualBusy ? null : _connectManual,
                  child: _manualBusy
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(_tr(widget.arabic, 'Connect', 'اتصال')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

void _showSleepSheet(BuildContext context, Conductor conductor, bool arabic) {
  showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final minutes in const [15, 30, 45, 60, 90])
            ListTile(
              title: Text(arabic ? '$minutes دقيقة' : '$minutes minutes'),
              onTap: () {
                conductor.sleep(Duration(minutes: minutes));
                Navigator.pop(sheetContext);
              },
            ),
          ListTile(
            title: Text(_tr(arabic, 'After this track', 'بعد هذا المقطع')),
            onTap: () {
              conductor.sleepAfterTracks(1);
              Navigator.pop(sheetContext);
            },
          ),
          ListTile(
            leading: const Icon(Icons.timer_off_outlined),
            title: Text(_tr(arabic, 'Cancel timer', 'إلغاء المؤقت')),
            onTap: () {
              // Cancels the timed sleep; the conductor has no API to
              // clear a track-count sleep (see integration notes).
              conductor.sleep(null);
              Navigator.pop(sheetContext);
            },
          ),
        ],
      ),
    ),
  );
}

/// Chapters list: tap seeks and closes.
class _ChaptersSheet extends ConsumerWidget {
  const _ChaptersSheet(this.conductor, this.chapters);

  final Conductor conductor;
  final List<Chapter> chapters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                _tr(arabic, 'Chapters', 'الفصول'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: chapters.length,
              itemBuilder: (context, index) {
                final chapter = chapters[index];
                return ListTile(
                  leading: const Icon(Icons.list),
                  title: Text(chapter.title),
                  subtitle: Text(
                    clock(Duration(milliseconds: chapter.startMs)),
                  ),
                  onTap: () {
                    conductor.seek(Duration(milliseconds: chapter.startMs));
                    Navigator.pop(context);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Driving layout
// ---------------------------------------------------------------------------

/// Driving mode: oversized targets only — title/artist at 28sp+,
/// seekbar, and prev/play/next/like at ≥72dp.
class _DrivingLayout extends ConsumerWidget {
  const _DrivingLayout({required this.conductor, required this.track});

  final Conductor conductor;
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final theme = Theme.of(context);
    Widget bigButton({
      required IconData icon,
      required VoidCallback? onPressed,
      required String tooltip,
      double dimension = 72,
      bool filled = false,
    }) {
      final iconWidget = Icon(icon, size: dimension * 0.55);
      final button = filled
          ? IconButton.filled(
              tooltip: tooltip,
              onPressed: onPressed,
              style: IconButton.styleFrom(minimumSize: Size.square(dimension)),
              icon: iconWidget,
            )
          : IconButton(
              tooltip: tooltip,
              onPressed: onPressed,
              iconSize: dimension * 0.55,
              style: IconButton.styleFrom(minimumSize: Size.square(dimension)),
              icon: iconWidget,
            );
      return button;
    }

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 24),
        Text(
          track.title,
          style: theme.textTheme.headlineLarge?.copyWith(
            fontSize: 32,
            fontWeight: FontWeight.w800,
          ),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 8),
        Text(
          track.artist,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontSize: 24,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 32),
        if (conductor.failed) _FailedBanner(onRetry: conductor.play),
        if (!track.isLive)
          WaveformSeekbar(
            trackId: track.id,
            positionStream: conductor.positionStream,
            initialPosition: conductor.engine.position,
            totalMs: conductor.engine.duration?.inMilliseconds ?? track.ms,
            onSeek: conductor.seek,
            height: 64,
          ),
        const SizedBox(height: 32),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            bigButton(
              icon: Icons.skip_previous_rounded,
              onPressed: conductor.skipToPrevious,
              tooltip: _tr(arabic, 'Previous', 'السابق'),
            ),
            bigButton(
              icon: conductor.playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              onPressed: conductor.playing ? conductor.pause : conductor.play,
              tooltip: conductor.playing
                  ? _tr(arabic, 'Pause', 'إيقاف مؤقت')
                  : _tr(arabic, 'Play', 'تشغيل'),
              dimension: 88,
              filled: true,
            ),
            bigButton(
              icon: Icons.skip_next_rounded,
              onPressed: conductor.skipToNext,
              tooltip: _tr(arabic, 'Next', 'التالي'),
            ),
            _DrivingLikeButton(track, dimension: 72),
          ],
        ),
      ],
    );
  }
}

class _DrivingLikeButton extends ConsumerWidget {
  const _DrivingLikeButton(this.track, {required this.dimension});

  final Track track;
  final double dimension;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = ref.watch(trackLikedProvider(track.id)).value ?? false;
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    return IconButton(
      tooltip: liked
          ? _tr(arabic, 'Remove from favourites', 'إزالة من المفضلة')
          : _tr(arabic, 'Add to favourites', 'إضافة إلى المفضلة'),
      onPressed: () => _toggleLike(context, ref, track),
      style: IconButton.styleFrom(minimumSize: Size.square(dimension)),
      icon: Icon(
        liked ? Icons.favorite : Icons.favorite_border,
        size: dimension * 0.55,
        color: liked ? Theme.of(context).colorScheme.primary : null,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Embedded video (video-first layout + animated covers)
// ---------------------------------------------------------------------------

/// Full-bleed animated-cover backdrop for the immersive layout: the
/// local `anim/<album>.mp4` clip fills the screen behind a blur/dim
/// scrim, with the still (blurred) artwork shown while the clip loads
/// or if it fails — the same backdrop [_playerBackground] draws for
/// the static case, minus its own overlay (this widget adds one).
///
/// Lifecycle/contention note: the engine owns ONE global video
/// texture. This widget mounts [_EmbeddedVideo] with a source
/// override; that widget clears the engine source on dispose, exactly
/// like the video-first pane, so leaving immersive (or changing
/// track, via the per-track key) never leaks a stray video surface
/// into the classic layout. Only one layout branch mounts a video
/// widget at a time, so the immersive background and the video-first
/// pane can never fight over the texture within this screen.
class _AnimatedCoverBackground extends StatelessWidget {
  const _AnimatedCoverBackground({
    required this.conductor,
    required this.track,
    required this.sourcePath,
  });

  final Conductor conductor;
  final Track track;

  /// Local animated-cover file found by [animatedCoverPathFor].
  final String sourcePath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final blur = !MediaQuery.of(context).disableAnimations;
    final overlay =
        (theme.brightness == Brightness.dark ? Colors.black : scheme.surface)
            .withValues(alpha: 0.45);

    // Still-artwork poster: mirrors the artworkBlur backdrop geometry
    // in [_playerBackground] (cover-sized, centered, optionally
    // blurred), without its overlay — the scrim below covers both the
    // poster and the live clip uniformly.
    final poster = LayoutBuilder(
      builder: (context, box) {
        final side = box.maxWidth > box.maxHeight
            ? box.maxWidth
            : box.maxHeight;
        Widget art = Cover(track: track, size: side, radius: 0);
        if (blur) {
          art = ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: art,
          );
        }
        return ClipRect(
          child: Align(
            alignment: Alignment.center,
            child: OverflowBox(
              minWidth: side,
              maxWidth: side,
              minHeight: side,
              maxHeight: side,
              child: art,
            ),
          ),
        );
      },
    );

    Widget scrim = Container(color: overlay);
    if (blur) {
      // Sigma 12 (not 18): this backdrop filter sits over a LIVE video
      // texture, so it re-blurs the full-screen backdrop on every
      // presented frame — the single most expensive layer in the
      // immersive layout on weak GPUs. 12 keeps the frosted look at
      // roughly half the blur cost with the tint overlay above it.
      scrim = BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: scrim,
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: _EmbeddedVideo(
            conductor,
            track,
            key: ValueKey('animated-cover-bg-${track.id}-$sourcePath'),
            sourceUriOverride: Uri.file(sourcePath),
            fillBackground: true,
            poster: poster,
          ),
        ),
        Positioned.fill(child: scrim),
      ],
    );
  }
}

/// Embedded video surface for the video-first layout, also reused for
/// animated covers via [sourceUriOverride]. Attaching the video
/// source must never restart or pause the playing audio, and
/// clearing it on unmount must leave audio running — only the fork's
/// video surface is touched ([PlaybackEngine.setVideoSource]), and
/// dispose always clears it (the engine texture is global).
class _EmbeddedVideo extends ConsumerStatefulWidget {
  const _EmbeddedVideo(
    this.conductor,
    this.track, {
    super.key,
    this.sourceUriOverride,
    this.fillBackground = false,
    this.poster,
  });

  final Conductor conductor;
  final Track track;

  /// When set, play this URI (videoOnly, i.e. muted — the cover clip's
  /// own audio, if any, is ignored and the playing track is
  /// untouched) instead of deriving a source from [track]. Used for
  /// local animated-cover files.
  final Uri? sourceUriOverride;

  /// True → cover-crop the texture to fill the available space (the
  /// immersive animated background); false → the pane behaviour
  /// (aspect-ratio box, spinner while loading, retry on error).
  final bool fillBackground;

  /// Still artwork shown in [fillBackground] mode while the source
  /// loads or fails; ignored in pane mode.
  final Widget? poster;

  @override
  ConsumerState<_EmbeddedVideo> createState() => _EmbeddedVideoState();
}

class _EmbeddedVideoState extends ConsumerState<_EmbeddedVideo> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void didUpdateWidget(_EmbeddedVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.id != widget.track.id ||
        oldWidget.sourceUriOverride != widget.sourceUriOverride) {
      unawaited(_restart());
    }
  }

  Future<void> _restart() async {
    if (mounted) setState(() => _error = null);
    await widget.conductor.engine.setVideoSource(null);
    await _start();
  }

  Future<void> _start() async {
    final track = widget.track;
    final conductor = widget.conductor;
    try {
      final ({Uri uri, bool videoOnly, Map<String, String>? headers}) source;
      if (widget.sourceUriOverride != null) {
        // Animated cover: a local file played videoOnly (muted) and
        // looping indefinitely (see the `loop:` argument below, which
        // the engine forwards into the fork's VideoSourceOptions).
        source = (
          uri: widget.sourceUriOverride!,
          videoOnly: true,
          headers: null,
        );
      } else if (track.source == TrackSource.youtube) {
        final videoId = youtubeVideoIdFor(track);
        final resolved = videoId.isEmpty
            ? null
            : await conductor.youtube.resolveVideo(videoId);
        if (!mounted) return;
        if (resolved == null) {
          setState(() => _error = StateError('No video stream'));
          return;
        }
        source = (
          uri: Uri.parse(resolved),
          videoOnly: true,
          headers: const {'Range': 'bytes=0-'},
        );
      } else {
        source = (uri: track.uri, videoOnly: false, headers: null);
      }
      await conductor.engine.setVideoSource(
        EngineSource(uri: source.uri, headers: source.headers),
        videoOnly: source.videoOnly,
        // Animated covers (file override) loop indefinitely.
        loop: widget.sourceUriOverride != null,
      );
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    unawaited(widget.conductor.engine.setVideoSource(null));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final theme = Theme.of(context);
    if (_error != null) {
      // Background mode degrades silently to the still artwork: an
      // immersive backdrop must never show a retry affordance.
      if (widget.fillBackground) {
        return widget.poster ?? Cover(track: widget.track, size: 200);
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Cover(track: widget.track, size: 200),
          const SizedBox(height: 16),
          Text(
            _tr(
              arabic,
              'Video unavailable for this track.',
              'الفيديو غير متوفر لهذا المقطع.',
            ),
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              setState(() => _error = null);
              unawaited(_start());
            },
            child: Text(_tr(arabic, 'Retry', 'إعادة المحاولة')),
          ),
        ],
      );
    }
    return StreamBuilder<VideoInfo?>(
      stream: widget.conductor.engine.videoInfoStream,
      builder: (context, snapshot) {
        final info = snapshot.data;
        if (info == null || !info.initialized) {
          // Background mode: keep the still artwork up until the
          // first frame is ready instead of flashing a spinner box.
          if (widget.fillBackground) {
            return widget.poster ?? Cover(track: widget.track, size: 200);
          }
          return AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: theme.colorScheme.surfaceContainer,
              child: const Center(child: CircularProgressIndicator()),
            ),
          );
        }
        final texture = Texture(textureId: info.textureId);
        if (!widget.fillBackground) {
          return AspectRatio(aspectRatio: info.aspectRatio, child: texture);
        }
        // Cover-crop to the (tight, full-screen) constraints: size the
        // texture at its intrinsic dimensions and let FittedBox scale
        // it to cover. Degenerate fork dimensions fall back to a
        // 16:9-ish box at the fork's own fallback aspect.
        final intrinsicW = info.width > 0
            ? info.width.toDouble()
            : 160 * info.aspectRatio;
        final double intrinsicH = info.height > 0
            ? info.height.toDouble()
            : 160;
        return FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: intrinsicW,
            height: intrinsicH,
            child: texture,
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Mini player
// ---------------------------------------------------------------------------

/// Compact now-playing bar for the shell: artwork thumb, title/artist,
/// play/pause, next and a thin progress line. Tap opens the full
/// player (`/player` via go_router when present, an imperative push
/// otherwise); swipe-up runs the profile's swipeUp gesture (open
/// queue by default).
/// What a horizontal miniplayer fling should do.
enum MiniPlayerSwipe { next, previous, none }

/// One-handed miniplayer swipe decision: a leftward fling
/// (negative velocity, content follows the thumb) skips next, a
/// rightward fling goes to previous. Sub-threshold drags and
/// unknown velocities do nothing.
MiniPlayerSwipe miniPlayerSwipeSkip(double? primaryVelocity) {
  if (primaryVelocity == null || primaryVelocity.abs() <= 250) {
    return MiniPlayerSwipe.none;
  }
  return primaryVelocity < 0 ? MiniPlayerSwipe.next : MiniPlayerSwipe.previous;
}

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playbackProvider);
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final conductor = ref.watch(conductorProvider);
    final profile = _profileOf(ref);
    final track = conductor.current;
    if (track == null) return const SizedBox.shrink();
    // Miniplayer variant (Settings → Appearance): minimal hides
    // queue+next, standard hides queue, full shows everything.
    final miniStyle = () {
      try {
        return MiniplayerStyle.fromStored(
          ref.read(prefsProvider).getString(MiniplayerKeys.style),
        );
      } catch (_) {
        return MiniplayerStyle.full;
      }
    }();

    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final scheme = theme.colorScheme;

    return Material(
      color: scheme.surfaceContainer,
      child: GestureDetector(
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -100) {
            _runGestureAction(
              context,
              ref,
              conductor,
              track,
              _gestureAction(profile, 'swipeUp'),
            );
          }
        },
        // One-handed thumb swipes: left = next, right = previous
        // (conductor's previous handles the >3s restart rule).
        onHorizontalDragEnd: (details) {
          switch (miniPlayerSwipeSkip(details.primaryVelocity)) {
            case MiniPlayerSwipe.next:
              unawaited(conductor.skipToNext());
            case MiniPlayerSwipe.previous:
              unawaited(conductor.skipToPrevious());
            case MiniPlayerSwipe.none:
              break;
          }
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () =>
                  _openRoute(context, '/player', (_) => const PlayerScreen()),
              child: SizedBox(
                // One-handed floor: never shorter than 72dp even if
                // a compact tablet profile asks for less.
                height: tokens.miniPlayerHeight < 72
                    ? 72
                    : tokens.miniPlayerHeight,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Hero(
                      tag: 'cover',
                      child: Cover(track: track, size: 52),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            style: theme.textTheme.titleSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            conductor.failed
                                ? _tr(
                                    arabic,
                                    'Playback failed — tap play to retry',
                                    'فشل التشغيل — اضغط التشغيل للمحاولة مرة أخرى',
                                  )
                                : track.artist,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (miniStyle.showQueue)
                      IconButton(
                        tooltip: _tr(arabic, 'Queue', 'قائمة الانتظار'),
                        onPressed: () => _openRoute(
                          context,
                          '/queue',
                          (_) => const QueueView(),
                        ),
                        icon: const Icon(Icons.queue_music_rounded),
                      ),
                    _PlayPauseButton(conductor, compact: true),
                    if (miniStyle.showNext)
                      IconButton(
                        tooltip: _tr(arabic, 'Next', 'التالي'),
                        onPressed: conductor.skipToNext,
                        icon: const Icon(Icons.skip_next),
                        iconSize: 28,
                      ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
            StreamBuilder<Duration>(
              stream: conductor.positionStream,
              initialData: conductor.engine.position,
              builder: (context, snapshot) {
                final totalMs =
                    conductor.engine.duration?.inMilliseconds ?? track.ms;
                final positionMs = snapshot.data?.inMilliseconds ?? 0;
                return LinearProgressIndicator(
                  value: totalMs > 0
                      ? playbackFraction(positionMs, totalMs)
                      : null,
                  minHeight: 2,
                  backgroundColor: scheme.surfaceContainerHighest,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
