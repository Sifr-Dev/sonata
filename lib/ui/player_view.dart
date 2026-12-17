/// Rebuilt Player: artwork fitted above a bottom-anchored thumb
/// cluster — title, seek slider, the circular control wheel, and
/// a compact bookmark/sleep/cast row. This is the default (and
/// only) player layout in the rebuilt front-end; legacy multi-
/// layout variants were scrapped with the old UI.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io' show File;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../audio/conductor.dart';
import '../audio/engine.dart' show VideoInfo;
import '../data/youtube/youtube_client.dart' show Chapter, chapterIndexAt;
import '../core/profile/sonata_profile.dart';
import '../core/providers.dart';
import '../data/cast/cast_session.dart';
import '../data/cast/chromecast_client.dart';
import '../data/cast/dlna_client.dart';
import '../domain/track.dart';
import '../domain/wallpaper_prefs.dart';
import 'app.dart' show isArabicLocale;
import 'control_wheel.dart';
import 'cover.dart';
import 'effect_background.dart';
import 'track_tile.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Whether [track] has a playable video source.
bool trackHasVideo(Track track) =>
    track.source == TrackSource.youtube ||
    (track.source == TrackSource.device &&
        (track.format.toLowerCase().startsWith('video/') ||
            track.id.contains('/video/')));

/// YouTube video id for [track] (from `youtube:<id>` track ids or
/// the watch URL); empty for non-YouTube tracks.
String trackVideoId(Track track) {
  if (track.source != TrackSource.youtube) return '';
  const prefix = 'youtube:';
  if (track.id.startsWith(prefix)) return track.id.substring(prefix.length);
  final uri = Uri.tryParse(track.url);
  return uri?.queryParameters['v'] ?? '';
}

/// Compact count formatting for metadata rows (1234 → 1.2K).
String formatCompactCount(int value) {
  final v = value < 0 ? 0 : value;
  if (v < 1000) return '$v';
  if (v < 1000000) return '${(v / 1000).toStringAsFixed(1)}K';
  return '${(v / 1000000).toStringAsFixed(1)}M';
}

void _notice(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

class PlayerView extends ConsumerWidget {
  const PlayerView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playbackProvider);
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final conductor = ref.watch(conductorProvider);
    final profile = currentProfile(ref);
    final track = conductor.current;

    if (track == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(_tr(arabic, 'Now playing', 'يتم التشغيل الآن')),
        ),
        body: Center(
          child: Text(
            _tr(arabic, 'Nothing is playing', 'لا شيء يعمل الآن'),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      );
    }

    return Scaffold(
      // No top actions: Sound/Queue live on the wheel segments in
      // the thumb arc (one-handed law: the top is passive display).
      appBar: AppBar(
        title: Text(_tr(arabic, 'Now playing', 'يتم التشغيل الآن')),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: _PlayerBackground(
              track: track,
              profile: profile,
              conductor: conductor,
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: LayoutBuilder(
                      builder: (context, bc) {
                        final side = (bc.maxWidth - 56)
                            .clamp(96.0, 420.0)
                            .clamp(96.0, (bc.maxHeight - 16).clamp(96.0, 420.0))
                            .toDouble();
                        return _ArtworkGestures(
                          profile: profile,
                          conductor: conductor,
                          track: track,
                          child: _ArtworkOrVideo(
                            conductor: conductor,
                            track: track,
                            size: side,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
                  child: _Controls(conductor: conductor, track: track),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Artwork slot: the video [Texture] when video is enabled and
/// initialized for the current track, else the cover.
class _ArtworkOrVideo extends ConsumerWidget {
  const _ArtworkOrVideo({
    required this.conductor,
    required this.track,
    required this.size,
  });

  final Conductor conductor;
  final Track track;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = Cover(track: track, size: size, radius: 24);
    if (!conductor.videoEnabled) return cover;
    return StreamBuilder<VideoInfo?>(
      stream: conductor.engine.videoInfoStream,
      builder: (context, snapshot) {
        final info = snapshot.data;
        if (info == null || !info.initialized) return cover;
        return ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: size,
            height: size,
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: info.width.toDouble(),
                height: info.height.toDouble(),
                child: Texture(textureId: info.textureId),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Artwork gesture surface wired to the profile gesture map
/// (Settings → Playback → Artwork gestures).
class _ArtworkGestures extends ConsumerWidget {
  const _ArtworkGestures({
    required this.profile,
    required this.conductor,
    required this.track,
    required this.child,
  });

  final SonataProfile profile;
  final Conductor conductor;
  final Track track;
  final Widget child;

  void _dispatch(BuildContext context, WidgetRef ref, String gestureKey) {
    final action =
        profile.gestures[gestureKey] ??
        SonataProfile.defaultGestures[gestureKey];
    _runArtworkAction(context, ref, conductor, track, action);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -160) {
          _dispatch(context, ref, 'swipeLeft');
        } else if (v > 160) {
          _dispatch(context, ref, 'swipeRight');
        }
      },
      onVerticalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -160) {
          _dispatch(context, ref, 'swipeUp');
        } else if (v > 160) {
          _dispatch(context, ref, 'swipeDown');
        }
      },
      onDoubleTap: () => _dispatch(context, ref, 'doubleTap'),
      onLongPress: () => _dispatch(context, ref, 'longPress'),
      child: child,
    );
  }
}

/// Runs one artwork-gesture action id (unknown/`none` = no-op).
void _runArtworkAction(
  BuildContext context,
  WidgetRef ref,
  Conductor conductor,
  Track track,
  String? action,
) {
  final arabic = isArabicLocale(ref.read(settingsProvider).value?.locale);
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
      if (!track.isLive) context.push('/lyrics', extra: track);
    case 'like':
    case 'toggleFavorite':
      toggleFavourite(ref, track);
    case 'bookmark':
      () async {
        await conductor.bookmark();
        if (context.mounted) {
          _notice(
            context,
            '${_tr(arabic, 'Bookmark', 'إشارة مرجعية')} · ${clock(conductor.engine.position)}',
          );
        }
      }();
    case 'openQueue':
      context.push('/queue');
    case 'seekForward10':
      conductor.seek(conductor.engine.position + const Duration(seconds: 10));
    case 'seekBack10':
      final back = conductor.engine.position - const Duration(seconds: 10);
      conductor.seek(back.isNegative ? Duration.zero : back);
    case 'pop':
    case 'minimizePlayer':
      if (context.canPop()) context.pop();
    case 'open':
      context.push('/player');
    case 'showTrackMenu':
      showTrackMenu(context, ref, track);
    case 'expandArtwork':
      showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          child: Cover(track: track, size: 340, radius: 20),
        ),
      );
    default:
      break;
  }
}

/// Background stack: user wallpaper (replaces backdrop when set),
/// else the profile background (artwork blur / gradient / aurora /
/// snow / none).
class _PlayerBackground extends ConsumerWidget {
  const _PlayerBackground({
    required this.track,
    required this.profile,
    required this.conductor,
  });

  final Track track;
  final SonataProfile profile;
  final Conductor conductor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Wallpaper layer (wins over profile background when set).
    String? path;
    double blur = 0.5;
    double dim = 0.45;
    try {
      final prefs = ref.read(prefsProvider);
      path = prefs.getString(WallpaperKeys.path);
      blur = clampWallpaperBlur(prefs.getDouble(WallpaperKeys.blur) ?? 0.5);
      dim = clampWallpaperDim(prefs.getDouble(WallpaperKeys.dim) ?? 0.45);
    } catch (_) {
      path = null;
    }
    if (path != null && path.isNotEmpty) {
      final sigma = wallpaperBlurSigma(blur);
      return Stack(
        children: [
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: Image.file(
                File(path),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
          Positioned.fill(
            child: Container(color: Colors.black.withValues(alpha: dim)),
          ),
        ],
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return switch (profile.layout.playerBackground) {
      SonataPlayerBackground.none => const SizedBox.shrink(),
      SonataPlayerBackground.gradient => Container(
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
      ),
      SonataPlayerBackground.aurora => const AnimatedEffectBackground(
        kind: 'aurora',
      ),
      SonataPlayerBackground.snow => const AnimatedEffectBackground(
        kind: 'snow',
      ),
      SonataPlayerBackground.artworkBlur => _blurredArtwork(context, scheme),
    };
  }

  Widget _blurredArtwork(BuildContext context, ColorScheme scheme) {
    final blur = !MediaQuery.of(context).disableAnimations;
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

class _Controls extends ConsumerWidget {
  const _Controls({required this.conductor, required this.track});

  final Conductor conductor;
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final theme = Theme.of(context);
    final shelves = ref.watch(shelvesProvider).value ?? const {};
    final liked = isFavouriteTrack(shelves, track.id);
    final thumbRight = ref.watch(thumbSideProvider) == ThumbSide.right;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    // Physical thumb side independent of locale direction.
    final minimizeAtStart = thumbRight == isRtl;
    final minimizeButton = IconButton(
      tooltip: _tr(arabic, 'Minimize player', 'تصغير المشغّل'),
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: () => Navigator.of(context).maybePop(),
      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${track.format.toUpperCase()}     •     '
          '${conductor.index + 1} / ${conductor.tracks.length}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            if (minimizeAtStart) minimizeButton,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    style: theme.textTheme.headlineMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    track.artist.isNotEmpty
                        ? track.artist
                        : (arabic ? 'فنان غير معروف' : 'Unknown artist'),
                    style: theme.textTheme.bodyLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: _tr(arabic, 'Favourite', 'مفضلة'),
              onPressed: () => toggleFavourite(ref, track),
              icon: Icon(
                liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: liked ? theme.colorScheme.primary : null,
              ),
            ),
            if (!minimizeAtStart) minimizeButton,
          ],
        ),
        const SizedBox(height: 10),
        if (conductor.failed)
          Container(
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
                  onPressed: conductor.play,
                  child: Text(_tr(arabic, 'Retry', 'إعادة المحاولة')),
                ),
              ],
            ),
          ),
        if (!track.isLive) _SeekBar(conductor: conductor, track: track),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton(
              tooltip: _tr(arabic, 'Back 10s', 'إرجاع 10 ثواني'),
              style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
              onPressed: () {
                final back =
                    conductor.engine.position - const Duration(seconds: 10);
                conductor.seek(back.isNegative ? Duration.zero : back);
              },
              icon: const Icon(Icons.replay_10_rounded, size: 30),
            ),
            Expanded(
              child: Align(
                alignment: Alignment(
                  ref.watch(thumbSideProvider).alignmentX,
                  0,
                ),
                child: ControlWheel(
                  conductor: conductor,
                  arabic: arabic,
                  onLyrics: () => context.push('/lyrics', extra: track),
                  onQueue: () => context.push('/queue'),
                  onSound: () => context.push('/sound'),
                  onFavourite: () => toggleFavourite(ref, track),
                ),
              ),
            ),
            IconButton(
              tooltip: _tr(arabic, 'Forward 10s', 'تقديم 10 ثواني'),
              style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
              onPressed: () => conductor.seek(
                conductor.engine.position + const Duration(seconds: 10),
              ),
              icon: const Icon(Icons.forward_10_rounded, size: 30),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () async {
                await conductor.bookmark();
                if (context.mounted) {
                  _notice(
                    context,
                    '${_tr(arabic, 'Bookmark', 'إشارة مرجعية')} · ${clock(conductor.engine.position)}',
                  );
                }
              },
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text(_tr(arabic, 'Bookmark', 'إشارة مرجعية')),
            ),
            _CastButton(conductor: conductor, track: track, arabic: arabic),
            if (trackVideoId(track).isNotEmpty)
              IconButton(
                tooltip: _tr(arabic, 'Chapters', 'الفصول'),
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () =>
                    _showChaptersSheet(context, conductor, track, arabic),
                icon: const Icon(Icons.list_rounded),
              ),
            if (trackHasVideo(track))
              IconButton(
                tooltip: _tr(arabic, 'Video', 'فيديو'),
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () =>
                    conductor.setVideoEnabled(!conductor.videoEnabled),
                icon: Icon(
                  conductor.videoEnabled
                      ? Icons.videocam_off_rounded
                      : Icons.videocam_rounded,
                ),
              ),
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => _showSleepSheet(context, conductor, arabic),
              icon: const Icon(Icons.bedtime_outlined),
              label: Text(_tr(arabic, 'Sleep', 'مؤقت النوم')),
            ),
            IconButton(
              tooltip: _tr(arabic, 'Party', 'الحفلة'),
              style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => context.push('/party'),
              icon: const Icon(Icons.groups_rounded),
            ),
          ],
        ),
      ],
    );
  }
}

class _SeekBar extends StatelessWidget {
  const _SeekBar({required this.conductor, required this.track});

  final Conductor conductor;
  final Track track;

  @override
  Widget build(BuildContext context) {
    final totalMs = conductor.engine.duration?.inMilliseconds ?? track.ms;
    return StreamBuilder<Duration>(
      stream: conductor.positionStream,
      initialData: conductor.engine.position,
      builder: (context, snapshot) {
        final pos = snapshot.data ?? Duration.zero;
        final value = totalMs > 0
            ? (pos.inMilliseconds / totalMs).clamp(0.0, 1.0)
            : 0.0;
        return Column(
          children: [
            Slider(
              value: value,
              onChanged: totalMs > 0
                  ? (v) => conductor.seek(
                      Duration(milliseconds: (v * totalMs).round()),
                    )
                  : null,
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(clock(pos), style: Theme.of(context).textTheme.bodySmall),
                Text(
                  clock(Duration(milliseconds: totalMs)),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Chapters sheet (Wave 4): description chapters for the current
/// YouTube track, tap to seek; dislike count footer when available.
void _showChaptersSheet(
  BuildContext context,
  Conductor conductor,
  Track track,
  bool arabic,
) {
  final videoId = trackVideoId(track);
  if (videoId.isEmpty) return;
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: FutureBuilder<(List<Chapter>, int?)>(
        future: () async {
          final chapters = await conductor.youtube.fetchChapters(videoId);
          final dislikes = await conductor.youtube.fetchDislikes(videoId);
          return (chapters, dislikes);
        }(),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final (chapters, dislikes) =
              snapshot.data ?? (const <Chapter>[], null);
          final active = chapterIndexAt(
            chapters,
            conductor.engine.position.inMilliseconds,
          );
          return ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                leading: const Icon(Icons.list_rounded),
                title: Text(_tr(arabic, 'Chapters', 'الفصول')),
                subtitle: Text(
                  dislikes == null
                      ? track.title
                      : '${_tr(arabic, 'Dislikes', 'غير معجب')} '
                            '${formatCompactCount(dislikes)} · ${track.title}',
                ),
              ),
              if (chapters.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _tr(
                      arabic,
                      'No chapters for this video',
                      'لا فصول لهذا الفيديو',
                    ),
                    textAlign: TextAlign.center,
                  ),
                )
              else
                for (var i = 0; i < chapters.length; i++)
                  ListTile(
                    selected: i == active,
                    leading: Icon(
                      i == active
                          ? Icons.play_circle_filled_rounded
                          : Icons.music_note_rounded,
                    ),
                    title: Text(chapters[i].title),
                    trailing: Text(clockMs(chapters[i].startMs)),
                    onTap: () {
                      conductor.seek(
                        Duration(milliseconds: chapters[i].startMs),
                      );
                      Navigator.pop(sheetContext);
                    },
                  ),
            ],
          );
        },
      ),
    ),
  );
}

void _showSleepSheet(BuildContext context, Conductor conductor, bool arabic) {
  showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final minutes in const [5, 10, 15, 30, 45, 60])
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
              conductor.sleep(null);
              Navigator.pop(sheetContext);
            },
          ),
        ],
      ),
    ),
  );
}

/// Cast toggle (DLNA + Chromecast): tap opens the picker, tap
/// again stops with position handoff back to local playback.
class _CastButton extends StatefulWidget {
  const _CastButton({
    required this.conductor,
    required this.track,
    required this.arabic,
  });

  final Conductor conductor;
  final Track track;
  final bool arabic;

  @override
  State<_CastButton> createState() => _CastButtonState();
}

class _CastButtonState extends State<_CastButton> {
  CastSession? _session;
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
      } catch (_) {}
      try {
        await session.stop();
        await session.close();
      } catch (_) {}
      if (mounted) {
        setState(() => _session = null);
        _notice(
          context,
          _tr(widget.arabic, 'Stopped casting to $name', 'توقف البث إلى $name'),
        );
      }
      widget.conductor.detachCastSession();
      if (resumeAt != null) {
        try {
          await widget.conductor.seek(resumeAt);
          if (_wasPlayingBeforeCast) await widget.conductor.play();
        } catch (_) {}
      }
      _wasPlayingBeforeCast = false;
      return;
    }
    _wasPlayingBeforeCast = widget.conductor.playing;
    final started = await showModalBottomSheet<CastSession>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CastPickerSheet(
        conductor: widget.conductor,
        track: widget.track,
        arabic: widget.arabic,
      ),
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
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: _onPressed,
      icon: Icon(Icons.cast, color: active ? primary : null),
      label: Text(_tr(widget.arabic, 'Cast', 'بث')),
    );
  }
}

/// Compact cast picker: DLNA + Chromecast discovery, manual entry
/// (DLNA description URL or bare Chromecast host[:port]).
class _CastPickerSheet extends StatefulWidget {
  const _CastPickerSheet({
    required this.conductor,
    required this.track,
    required this.arabic,
  });

  final Conductor conductor;
  final Track track;
  final bool arabic;

  @override
  State<_CastPickerSheet> createState() => _CastPickerSheetState();
}

class _CastPickerSheetState extends State<_CastPickerSheet> {
  final DlnaClient _client = DlnaClient();
  late final Future<List<DlnaDevice>> _dlnaDevices = _client.discover();
  late final Future<List<ChromecastDevice>> _ccDevices =
      discoverChromecastDevices();
  final List<DlnaDevice> _manualDlna = [];
  final List<ChromecastDevice> _manualCc = [];
  final TextEditingController _manualController = TextEditingController();
  DlnaDevice? _busyDlna;
  ChromecastDevice? _busyCc;
  String? _error;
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
        _manualCc.add(ChromecastDevice(name: host, host: host, port: port));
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
          _manualDlna.add(device);
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _manualBusy = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _startLocalPaused() async {
    if (widget.conductor.playing) {
      try {
        await widget.conductor.pause();
      } catch (_) {}
    }
  }

  Future<void> _castDlna(DlnaDevice device) async {
    if (_busyDlna != null || _busyCc != null) return;
    setState(() {
      _busyDlna = device;
      _error = null;
    });
    DlnaCastSession? session;
    try {
      session = DlnaCastSession(device, client: _client);
      final startAt = widget.conductor.engine.position;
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
            _busyDlna = null;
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
      await _startLocalPaused();
      widget.conductor.attachCastSession(
        session,
        streamResolver: (track) => resolveCastUrl(
          track,
          youtubeResolver: widget.conductor.youtube.resolveAudio,
        ),
      );
      if (!mounted) return;
      Navigator.pop(context, session);
    } catch (e) {
      unawaited(session?.close());
      if (mounted) {
        setState(() {
          _busyDlna = null;
          _error = e is DlnaException ? e.message : '$e';
        });
      }
    }
  }

  Future<void> _castChromecast(ChromecastDevice device) async {
    if (_busyDlna != null || _busyCc != null) return;
    setState(() {
      _busyCc = device;
      _error = null;
    });
    ChromecastCastSession? session;
    try {
      session = ChromecastCastSession(device);
      final startAt = widget.conductor.engine.position;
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
      await _startLocalPaused();
      widget.conductor.attachCastSession(
        session,
        streamResolver: (track) => resolveCastUrl(
          track,
          youtubeResolver: widget.conductor.youtube.resolveAudio,
        ),
      );
      if (!mounted) return;
      Navigator.pop(context, session);
    } catch (e) {
      unawaited(session?.close());
      if (mounted) {
        setState(() {
          _busyCc = null;
          _error = e is CastException ? e.message : '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _busyDlna != null || _busyCc != null;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                _tr(widget.arabic, 'Cast to', 'البث إلى'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          Flexible(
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
                    future: _dlnaDevices,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done &&
                          _manualDlna.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final devices = [
                        ...(snapshot.data ?? const <DlnaDevice>[]),
                        ..._manualDlna,
                      ];
                      if (devices.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                          child: Text(
                            _tr(
                              widget.arabic,
                              'No DLNA devices found on this network.',
                              'لم يتم العثور على أجهزة DLNA على هذه الشبكة.',
                            ),
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final d in devices)
                            ListTile(
                              leading: _busyDlna == d
                                  ? const SizedBox.square(
                                      dimension: 24,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.cast),
                              title: Text(d.name),
                              subtitle: Text(d.deviceType),
                              onTap: busy ? null : () => _castDlna(d),
                            ),
                        ],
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
                          _manualCc.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final devices = [
                        ...(snapshot.data ?? const <ChromecastDevice>[]),
                        ..._manualCc,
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
                      return Column(
                        children: [
                          for (final d in devices)
                            ListTile(
                              leading: _busyCc == d
                                  ? const SizedBox.square(
                                      dimension: 24,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.cast_connected),
                              title: Text(d.name),
                              subtitle: Text('Chromecast'),
                              onTap: busy ? null : () => _castChromecast(d),
                            ),
                        ],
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
