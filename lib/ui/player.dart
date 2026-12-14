import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import 'dart:async';
import 'dart:ui' as ui;

import 'package:just_audio/just_audio.dart';

import '../audio/conductor.dart';
import '../audio/eq_presets.dart';
import '../data/catalog.dart' show Failure;
import '../data/library.dart' show Library;
import '../domain/chapters.dart';
import '../domain/lyrics.dart';
import '../domain/track.dart';
import '../domain/verse.dart';
import '../state.dart';
import 'music.dart';
import 'sonata_profile.dart';
import 'style.dart';

/// Effective action for [key] under [profile] (defaults filled by the
/// profile model, so this is normally just the map lookup).
String? _gestureAction(SonataProfile profile, String key) =>
    profile.gestures[key] ?? sonataDefaultGestures[key];

/// Dispatches a Wave-3 gesture action id onto the conductor / navigator.
/// Defaults reproduce the pre-profile behaviour: next/previous use the
/// artwork-swipe calls (`skipToNext`/`skipToPrevious`, not the fade
/// buttons), `pop` closes the player and `open` pushes it from Mini.
void _dispatchGestureAction(
  BuildContext c,
  WidgetRef ref,
  Conductor p,
  Track t,
  String? action,
) {
  switch (action) {
    case 'next':
      p.skipToNext();
    case 'previous':
      p.skipToPrevious();
    case 'playPause':
      if (p.engine.playing) {
        p.pause();
      } else {
        p.play();
      }
    case 'toggleLyrics':
      if (!t.live) c.push('/lyrics', extra: t);
    case 'like':
      ref.read(shelves.notifier).toggle(Library.likes, t);
    case 'bookmark':
      unawaited(() async {
        await p.bookmark();
        if (c.mounted) {
          c.notice(
            '${c.tr('Bookmark', 'إشارة مرجعية')} · ${clock(p.engine.position)}',
          );
        }
      }());
    case 'openQueue':
      c.push('/queue');
    case 'seekForward10':
      p.seek(p.engine.position + const Duration(seconds: 10));
    case 'seekBack10':
      final back = p.engine.position - const Duration(seconds: 10);
      p.seek(back.isNegative ? Duration.zero : back);
    case 'pop':
      c.pop();
    case 'open':
      c.push('/player');
    case 'stopAfterTrack':
      // No conductor API for stop-after-track exists (the sleep timer
      // pauses after a duration, not at track end), so this maps to
      // `none` until Conductor gains one. The id stays valid in profiles.
      break;
    default: // 'none' and anything unknown: no-op.
      break;
  }
}

/// Whether [t] can be shown as video: YouTube tracks (Watch resolves a
/// video stream for them) and device tracks from the video scan, whose
/// format is a `video/...` MIME type (or a `/video/` media URI).
bool _trackHasVideo(Track t) =>
    t.source == Source.youtube ||
    (t.source == Source.device &&
        (t.format.toLowerCase().startsWith('video/') ||
            t.id.contains('/video/')));

class Transport extends StatelessWidget {
  const Transport(this.p, {super.key, this.compact = false});
  final Conductor p;
  final bool compact;
  @override
  Widget build(BuildContext c) {
    final active =
        p.engine.playing &&
        p.engine.processingState != ProcessingState.completed;
    final busy =
        p.resolving ||
        [
          ProcessingState.loading,
          ProcessingState.buffering,
        ].contains(p.engine.processingState);
    return IconButton.filled(
      tooltip: p.failed
          ? c.retry
          : active
          ? c.tr('Pause', 'إيقاف مؤقت')
          : c.tr('Play', 'تشغيل'),
      iconSize: compact ? 23 : 42,
      onPressed: p.failed || !active ? p.play : p.pause,
      icon: p.failed
          ? const Icon(Icons.refresh)
          : busy
          ? SizedBox.square(
              dimension: compact ? 22 : 38,
              child: CircularProgressIndicator(
                color: c.colors.onPrimary,
                strokeWidth: 2,
              ),
            )
          : Icon(active ? Icons.pause_rounded : Icons.play_arrow_rounded),
    );
  }
}

class Mini extends ConsumerWidget {
  const Mini({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    ref.watch(playback);
    final p = ref.watch(conductor);
    final profile = ref.watch(settings).profile;
    final t = p.current;
    if (t == null) return const SizedBox.shrink();
    return Material(
      color: c.colors.surfaceContainer,
      child: GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -100) {
            _dispatchGestureAction(
              c,
              ref,
              p,
              t,
              _gestureAction(profile, 'miniplayer.swipeUp'),
            );
          }
        },
        child: ListTile(
          contentPadding: const EdgeInsetsDirectional.only(start: 14, end: 4),
          onTap: () => c.push('/player'),
          leading: Hero(tag: 'cover', child: Cover(t, size: 46)),
          title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            p.failed ? c.retry : t.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transport(p, compact: true),
              IconButton(
                icon: const Icon(Icons.skip_next),
                onPressed: p.skipToNext,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Artwork with the profile gesture dispatch attached. Thresholds are the
/// pre-profile ones exactly: horizontal velocity beyond ±120 reaches the
/// swipeEnd/swipeStart actions, vertical velocity past 160 the swipeDown
/// action, and double-tap (new in Wave 3, default `none`) the doubleTap
/// action. Set [doubleTap] false for surfaces that allow swipes only.
Widget _artworkCover(
  BuildContext c,
  WidgetRef ref,
  Conductor p,
  Track t,
  SonataProfile profile,
  double size, {
  bool doubleTap = true,
  double radius = 12,
}) => GestureDetector(
  onHorizontalDragEnd: (d) {
    final speed = d.primaryVelocity ?? 0;
    if (speed < -120) {
      _dispatchGestureAction(
        c,
        ref,
        p,
        t,
        _gestureAction(profile, 'playerArtwork.swipeEnd'),
      );
    }
    if (speed > 120) {
      _dispatchGestureAction(
        c,
        ref,
        p,
        t,
        _gestureAction(profile, 'playerArtwork.swipeStart'),
      );
    }
  },
  onVerticalDragEnd: (d) {
    if ((d.primaryVelocity ?? 0) > 160) {
      _dispatchGestureAction(
        c,
        ref,
        p,
        t,
        _gestureAction(profile, 'playerArtwork.swipeDown'),
      );
    }
  },
  onDoubleTap: doubleTap
      ? () => _dispatchGestureAction(
          c,
          ref,
          p,
          t,
          _gestureAction(profile, 'playerArtwork.doubleTap'),
        )
      : null,
  child: Hero(
    tag: 'cover',
    child: Cover(t, size: size, radius: radius),
  ),
);

/// Full-bleed player background for the immersive layout and the
/// artworkBlur/gradient background settings; null means no background.
/// The immersive layout always blurs; other layouts follow
/// [SonataProfile.playerBackground]. With animations disabled the blur is
/// skipped (static dim artwork only), and the 0.45 overlay follows the
/// theme brightness (black in dark mode, surface in light mode).
Widget? _playerBackground(
  BuildContext c,
  Track t,
  SonataProfile profile,
  SonataNowPlayingLayout layout,
) {
  final kind = layout == SonataNowPlayingLayout.immersive
      ? SonataPlayerBackground.artworkBlur
      : profile.layout.playerBackground;
  switch (kind) {
    case SonataPlayerBackground.none:
      return null;
    case SonataPlayerBackground.gradient:
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              c.colors.primaryContainer.withValues(alpha: 0.55),
              c.colors.surface,
            ],
          ),
        ),
      );
    case SonataPlayerBackground.artworkBlur:
      final blur = !MediaQuery.of(c).disableAnimations;
      final overlay =
          (Theme.of(c).brightness == Brightness.dark
                  ? Colors.black
                  : c.colors.surface)
              .withValues(alpha: 0.45);
      return LayoutBuilder(
        builder: (c, b) {
          final side = b.maxWidth > b.maxHeight ? b.maxWidth : b.maxHeight;
          Widget art = Cover(t, size: side, radius: 0);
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

/// Embedded video surface for the videoFirst layout, following the Watch
/// route's pattern (resolve a video stream, `engine.setVideo`, render the
/// `videoInfoStream` texture) but without Watch's `start([track])` +
/// pause-on-dispose: the Player is already playing this track in its
/// queue, so attaching the video must not restart it, and clearing the
/// video on unmount must not pause the audio.
class _EmbeddedVideo extends ConsumerStatefulWidget {
  const _EmbeddedVideo(this.p, this.t, {super.key});
  final Conductor p;
  final Track t;
  @override
  ConsumerState<_EmbeddedVideo> createState() => _EmbeddedVideoState();
}

class _EmbeddedVideoState extends ConsumerState<_EmbeddedVideo> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final track = widget.t;
    final player = widget.p;
    try {
      final Uri videoUri;
      if (track.source == Source.youtube) {
        final resolved = await player.streams.resolveVideo(
          track.id.substring('youtube:'.length),
        );
        if (!mounted) return;
        if (resolved == null) {
          setState(() {
            _error = Failure.playback;
          });
          return;
        }
        videoUri = Uri.parse(resolved);
      } else {
        videoUri = track.uri;
      }
      await player.engine.setVideo(
        VideoSourceOptions(
          source: AudioVideoSource.uri(
            videoUri,
            headers: track.source == Source.youtube
                ? const {'Range': 'bytes=0-'}
                : null,
          ),
          videoOnly: track.source == Source.youtube,
          loop: false,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
        });
      }
    }
  }

  @override
  void dispose() {
    unawaited(widget.p.engine.setVideo(null));
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    if (_error != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Cover(widget.t, size: 200, radius: 12),
          Message(
            c.error(_error!),
            retry: () => setState(() {
              _error = null;
              _start();
            }),
          ),
        ],
      );
    }
    return StreamBuilder<VideoInfoData>(
      stream: widget.p.engine.videoInfoStream,
      builder: (c, snap) {
        final info = snap.data;
        final id = info?.textureId;
        if (info == null || id == null || !info.isInitialized) {
          return AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: c.colors.surfaceContainer,
              child: const Center(child: CircularProgressIndicator()),
            ),
          );
        }
        final ratio = info.height > 0 ? info.width / info.height : 16 / 9;
        return AspectRatio(
          aspectRatio: ratio,
          child: Texture(textureId: id),
        );
      },
    );
  }
}

class Player extends ConsumerWidget {
  const Player({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    ref.watch(playback);
    final p = ref.watch(conductor);
    final t = p.current;
    final profile = ref.watch(settings).profile;
    return Scaffold(
      appBar: AppBar(
        title: Text(c.tr('Now playing', 'قيد التشغيل')),
        actions: [
          IconButton(
            tooltip: c.tr('Sound', 'الصوت'),
            onPressed: () => c.push('/sound'),
            icon: const Icon(Icons.equalizer),
          ),
          IconButton(
            tooltip: c.tr('Queue', 'الطابور'),
            onPressed: () => c.push('/queue'),
            icon: const Icon(Icons.queue_music),
          ),
        ],
      ),
      body: t == null
          ? Message(c.tr('Your queue is empty', 'الطابور فارغ'))
          : SafeArea(
              child: LayoutBuilder(
                builder: (c, b) {
                  final wide = b.maxWidth > 640 && b.maxWidth > b.maxHeight;
                  final layout = profile.layout.nowPlaying;
                  final controls = _Controls(p, t);
                  Widget cover(
                    double size, {
                    bool doubleTap = true,
                    double radius = 12,
                  }) => _artworkCover(
                    c,
                    ref,
                    p,
                    t,
                    profile,
                    size,
                    doubleTap: doubleTap,
                    radius: radius,
                  );
                  Widget withBackground(Widget child) {
                    final background = _playerBackground(c, t, profile, layout);
                    if (background == null) return child;
                    return Stack(
                      children: [
                        Positioned.fill(child: background),
                        child,
                      ],
                    );
                  }

                  if (layout == SonataNowPlayingLayout.minimal) {
                    return withBackground(
                      ListView(
                        padding: const EdgeInsets.all(22),
                        children: [
                          Row(
                            children: [
                              cover(56, doubleTap: false, radius: 8),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      t.title,
                                      style: c.type.titleLarge,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      t.artist,
                                      style: c.type.bodyLarge,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          if (p.failed)
                            Message(c.error(Failure.playback), retry: p.play),
                          if (!t.live) _Seek(p, key: ValueKey(t.id)),
                          const SizedBox(height: 14),
                          _TransportRow(p),
                        ],
                      ),
                    );
                  }
                  if (layout == SonataNowPlayingLayout.lyricsFirst &&
                      !wide &&
                      !t.live) {
                    return withBackground(
                      Column(
                        children: [
                          Expanded(flex: 55, child: _LyricsBody(t)),
                          Expanded(
                            flex: 45,
                            child: ListView(
                              padding: const EdgeInsets.fromLTRB(
                                22,
                                12,
                                22,
                                22,
                              ),
                              children: [
                                Row(
                                  children: [
                                    cover(56, radius: 8),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            t.title,
                                            style: c.type.titleMedium,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          Text(
                                            t.artist,
                                            style: c.type.bodyMedium,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Like(t),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                if (p.failed)
                                  Message(
                                    c.error(Failure.playback),
                                    retry: p.play,
                                  ),
                                if (!t.live) _Seek(p, key: ValueKey(t.id)),
                                const SizedBox(height: 8),
                                _TransportRow(p),
                                const SizedBox(height: 14),
                                _ActionRow(p, t),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  if (layout == SonataNowPlayingLayout.videoFirst &&
                      _trackHasVideo(t)) {
                    return withBackground(
                      ListView(
                        padding: const EdgeInsets.all(22),
                        children: [
                          _EmbeddedVideo(p, t, key: ValueKey('video-${t.id}')),
                          const SizedBox(height: 16),
                          controls,
                        ],
                      ),
                    );
                  }
                  if (layout == SonataNowPlayingLayout.immersive) {
                    final size = (wide ? b.maxWidth * .32 : b.maxWidth - 56)
                        .clamp(120.0, 280.0)
                        .toDouble();
                    return withBackground(
                      ListView(
                        padding: const EdgeInsets.all(22),
                        children: [
                          Center(child: cover(size)),
                          const SizedBox(height: 24),
                          controls,
                        ],
                      ),
                    );
                  }
                  // Classic (and the lyricsFirst wide/live and videoFirst
                  // no-video fallbacks): the pre-Wave-3 layout unchanged.
                  final size = (wide ? b.maxWidth * .39 : b.maxWidth - 56)
                      .clamp(100.0, 430.0)
                      .toDouble();
                  return withBackground(
                    ListView(
                      padding: const EdgeInsets.all(22),
                      children: [
                        if (wide)
                          Row(
                            children: [
                              cover(size),
                              const SizedBox(width: 26),
                              Expanded(child: controls),
                            ],
                          )
                        else ...[
                          Center(child: cover(size)),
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

class _Controls extends StatelessWidget {
  const _Controls(this.p, this.t);
  final Conductor p;
  final Track t;
  @override
  Widget build(BuildContext c) {
    final source = switch (t.source) {
      Source.device => t.format.toUpperCase().replaceFirst('AUDIO/', ''),
      Source.radio => c.tr('LIVE RADIO', 'راديو مباشر'),
      Source.deezer => c.tr('DEEZER PREVIEW', 'معاينة ديزر'),
      Source.itunes => c.tr('ITUNES PREVIEW', 'معاينة آيتيونز'),
      Source.archive => c.tr('INTERNET ARCHIVE', 'الأرشيف الإنترنت'),
      Source.youtube => 'YOUTUBE MUSIC',
      Source.server => c.tr('YOUR SERVER', 'خادمك'),
      Source.audius => 'AUDIUS',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '$source     •     ${p.index + 1} / ${p.tracks.length}',
          style: c.type.labelSmall,
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                t.title,
                style: c.type.headlineMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Like(t),
          ],
        ),
        Text(t.artist, style: c.type.bodyLarge),
        const SizedBox(height: 10),
        if (p.failed) Message(c.error(Failure.playback), retry: p.play),
        if (!t.live) _Seek(p, key: ValueKey(t.id)),
        const SizedBox(height: 14),
        _TransportRow(p),
        const SizedBox(height: 14),
        _ActionRow(p, t),
      ],
    );
  }
}

/// Shuffle/previous/transport/next/repeat row, shared by the classic
/// controls and the minimal/lyricsFirst layouts.
class _TransportRow extends StatelessWidget {
  const _TransportRow(this.p);
  final Conductor p;
  @override
  Widget build(BuildContext c) {
    final loop = p.engine.loopMode;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: c.tr('Shuffle', 'خلط'),
              onPressed: p.shuffle,
              icon: Icon(
                Icons.shuffle,
                color: p.shuffleOn
                    ? c.colors.primary
                    : c.colors.outline,
              ),
            ),
            IconButton(
              onPressed: p.fadePrevious,
              icon: const Icon(Icons.skip_previous_rounded, size: 36),
            ),
            Transport(p),
            IconButton(
              onPressed: p.fadeNext,
              icon: const Icon(Icons.skip_next_rounded, size: 36),
            ),
            IconButton(
              tooltip: c.tr('Repeat', 'تكرار'),
              onPressed: p.repeat,
              icon: Icon(
                loop == LoopMode.one ? Icons.repeat_one : Icons.repeat,
                color: loop == LoopMode.off
                    ? c.colors.outline
                    : c.colors.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Track in the conductor queue with [trackId], or null when it is no
/// longer queued (the id-keyed chapters provider below then has no
/// source/duration to work with and falls back to persisted chapters).
Track? _trackById(Conductor p, String trackId) {
  for (final track in p.tracks) {
    if (track.id == trackId) return track;
  }
  return p.current?.id == trackId ? p.current : null;
}

/// Chapters for a track id, fetched lazily by the player layer (defined
/// here, not in `state.dart`, so the conductor stays untouched):
///
///  * manual chapters persisted by a future editing UI as JSON under the
///    preferences key `chapters.<trackId>` win when present and valid
///    (sorted by start, ends filled from the track duration when known);
///  * otherwise YouTube tracks fetch description chapters via
///    `YoutubeStreams.fetchChapters`;
///  * anything else (or every fetch failing) yields `[]`, which hides the
///    Chapters button and draws no seekbar ticks.
final _trackChapters = FutureProvider.autoDispose.family<List<Chapter>, String>(
  (ref, trackId) async {
    final p = ref.watch(conductor);
    final track = _trackById(p, trackId);
    final durationMs = track != null && track.ms > 0 ? track.ms : null;
    final manual = chaptersFromJson(p.prefs.getString('chapters.$trackId'));
    if (manual.isNotEmpty) {
      final sorted = [...manual]
        ..sort((a, b) => a.startMs.compareTo(b.startMs));
      return withEnds(sorted, durationMs);
    }
    if (track == null || track.source != Source.youtube) return const [];
    final fetched = await p.streams.fetchChapters(
      track.id.substring('youtube:'.length),
    );
    if (fetched.isEmpty) return const [];
    return withEnds(fetched, durationMs);
  },
);

/// Divider plus bookmark/lyrics/loop/sleep actions, shared by the classic
/// controls and the lyricsFirst layout. The Chapters button appears only
/// when [_trackChapters] has chapters for the current track.
class _ActionRow extends ConsumerWidget {
  const _ActionRow(this.p, this.t);
  final Conductor p;
  final Track t;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final chapters = t.live
        ? const <Chapter>[]
        : ref.watch(_trackChapters(t.id)).value ?? const <Chapter>[];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(),
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          children: [
            IconButton(
              tooltip: c.tr('Bookmark', 'إشارة مرجعية'),
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: () async {
                await p.bookmark();
                if (c.mounted) {
                  c.notice(
                    '${c.tr('Bookmark', 'إشارة مرجعية')} · ${clock(p.engine.position)}',
                  );
                }
              },
            ),
            if (!t.live)
              TextButton.icon(
                onPressed: () => c.push('/lyrics', extra: t),
                icon: const Icon(Icons.lyrics_outlined),
                label: Text(c.tr('Lyrics', 'الكلمات')),
              ),
            if (!t.live && chapters.isNotEmpty)
              TextButton.icon(
                onPressed: () => showModalBottomSheet(
                  context: c,
                  builder: (s) => _ChaptersSheet(p, chapters),
                ),
                icon: const Icon(Icons.list),
                label: Text(c.tr('Chapters', 'الفصول')),
              ),
            if (!t.live)
              TextButton(
                onPressed: p.loopPoints,
                child: Text(
                  p.pointA == null
                      ? 'A – B'
                      : p.pointB == null
                      ? '${clock(p.pointA!)} – B'
                      : '${clock(p.pointA!)} – ${clock(p.pointB!)} ×',
                ),
              ),
            TextButton.icon(
              icon: const Icon(Icons.bedtime_outlined),
              label: Text(
                p.sleepAt == null
                    ? c.tr('Sleep', 'النوم')
                    : TimeOfDay.fromDateTime(p.sleepAt!).format(c),
              ),
              onPressed: () => showModalBottomSheet(
                context: c,
                builder: (s) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final m in [15, 30, 45, 60, 90, 0])
                        ListTile(
                          title: Text(
                            m == 0
                                ? c.tr('Cancel timer', 'إلغاء المؤقت')
                                : c.tr('$m minutes', '$m دقيقة'),
                          ),
                          onTap: () {
                            p.sleep(m);
                            Navigator.pop(s);
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Chapters bottom sheet: every chapter with tap-to-seek, the playing
/// chapter highlighted (following the position stream, like the lyrics
/// view), auto-scroll to it, and previous/next-chapter buttons in the
/// header (the [prevChapter] 3-second restart rule applies). Row taps
/// seek via `Conductor.seek` and close the sheet; header prev/next stay.
///
/// V1 scope: sheet-only navigation prev/next. Long-pressing the seekbar
/// to jump chapters and manual-chapter editing are future waves.
class _ChaptersSheet extends StatefulWidget {
  const _ChaptersSheet(this.p, this.chapters);

  final Conductor p;
  final List<Chapter> chapters;

  @override
  State<_ChaptersSheet> createState() => _ChaptersSheetState();
}

class _ChaptersSheetState extends State<_ChaptersSheet> {
  final _controller = ScrollController();
  StreamSubscription<Duration>? _posSub;
  int _lastActive = -1;
  DateTime _pauseFollowUntil = DateTime(2000);

  @override
  void initState() {
    super.initState();
    _posSub = widget.p.engine.positionStream.listen((pos) {
      final active = chapterAt(widget.chapters, pos.inMilliseconds);
      if (active == _lastActive || active < 0) return;
      _lastActive = active;
      if (DateTime.now().isBefore(_pauseFollowUntil)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients) return;
        final target =
            (active * 72 - _controller.position.viewportDimension * 0.4)
                .clamp(0.0, _controller.position.maxScrollExtent)
                .toDouble();
        _controller.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: sifrEaseOut,
        );
      });
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final p = widget.p;
    final chapters = widget.chapters;
    void seekTo(int index) {
      if (index < 0 || index >= chapters.length) return;
      p.seek(Duration(milliseconds: chapters[index].startMs));
    }

    return StreamBuilder<Duration>(
      stream: p.engine.positionStream,
      initialData: p.engine.position,
      builder: (c, snap) {
        final posMs = snap.data?.inMilliseconds ?? 0;
        final active = chapterAt(chapters, posMs);
        final prev = prevChapter(chapters, posMs);
        final next = nextChapter(chapters, posMs);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SizedBox(width: 20),
                  Expanded(
                    child: Text(
                      c.tr('Chapters', 'الفصول'),
                      style: c.type.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: c.tr('Previous chapter', 'الفصل السابق'),
                    onPressed: prev < 0 ? null : () => seekTo(prev),
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                  IconButton(
                    tooltip: c.tr('Next chapter', 'الفصل التالي'),
                    onPressed: next < 0 ? null : () => seekTo(next),
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
              Flexible(
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is UserScrollNotification) {
                      _pauseFollowUntil = DateTime.now().add(
                        const Duration(seconds: 3),
                      );
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: _controller,
                    shrinkWrap: true,
                    itemCount: chapters.length,
                    itemBuilder: (c, i) {
                      final chapter = chapters[i];
                      final isActive = i == active;
                      return ListTile(
                        selected: isActive,
                        selectedTileColor: c.colors.primary.withValues(
                          alpha: 0.12,
                        ),
                        leading: Icon(
                          isActive
                              ? Icons.play_circle_filled
                              : Icons.circle_outlined,
                          color: isActive ? c.colors.primary : c.colors.outline,
                        ),
                        title: Text(
                          chapter.title,
                          style: c.type.titleSmall?.copyWith(
                            color: isActive ? c.colors.primary : null,
                            fontWeight: isActive ? FontWeight.bold : null,
                          ),
                        ),
                        subtitle: Text(
                          clock(Duration(milliseconds: chapter.startMs)),
                        ),
                        onTap: () {
                          seekTo(i);
                          Navigator.pop(c);
                        },
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Seek extends ConsumerStatefulWidget {
  const _Seek(this.p, {super.key});
  final Conductor p;
  @override
  ConsumerState<_Seek> createState() => _SeekState();
}

class _SeekState extends ConsumerState<_Seek> {
  double? _dragFrac;
  late final List<double> _seeded = _seedBars(widget.p.current?.id ?? 'x');

  static List<double> _seedBars(String seed) {
    var state = seed.hashCode & 0x7fffffff;
    int next() {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      return state;
    }

    return List<double>.generate(
      56,
      (_) => 0.25 + (next() % 1000) / 1000 * 0.75,
    );
  }

  @override
  Widget build(BuildContext c) {
    final engine = widget.p.engine;
    final track = widget.p.current;
    final real = track != null && track.source == Source.device
        ? ref.watch(waveform(track.id)).value
        : null;
    final bars = (real != null && real.length >= 8) ? real : _seeded;
    final marks = track != null
        ? (ref.watch(bookmarks(track.id)).value ?? const <int>[])
        : const <int>[];
    final chapters = track != null
        ? ref.watch(_trackChapters(track.id)).value ?? const <Chapter>[]
        : const <Chapter>[];
    return StreamBuilder(
      stream: engine.positionStream,
      initialData: engine.position,
      builder: (c, s) {
        final ms = engine.duration?.inMilliseconds ?? track?.ms ?? 0;
        final posMs = s.data?.inMilliseconds ?? 0;
        final frac = (_dragFrac ?? (ms > 0 ? posMs / ms : 0.0))
            .clamp(0.0, 1.0)
            .toDouble();
        final pos = Duration(milliseconds: (frac * ms).round());
        return Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              LayoutBuilder(
                builder: (c, box) {
                  final width = box.maxWidth;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: ms == 0
                        ? null
                        : (d) => setState(
                            () => _dragFrac = (d.localPosition.dx / width)
                                .clamp(0.0, 1.0),
                          ),
                    onHorizontalDragUpdate: ms == 0
                        ? null
                        : (d) => setState(
                            () => _dragFrac = (d.localPosition.dx / width)
                                .clamp(0.0, 1.0),
                          ),
                    onHorizontalDragEnd: ms == 0
                        ? null
                        : (_) {
                            if (_dragFrac != null) {
                              widget.p.seek(
                                Duration(
                                  milliseconds: (_dragFrac! * ms).round(),
                                ),
                              );
                            }
                            setState(() => _dragFrac = null);
                          },
                    child: SizedBox(
                      height: 40,
                      width: width,
                      child: CustomPaint(
                        painter: _BarsPainter(
                          bars,
                          frac,
                          c.colors.primary,
                          c.colors.onSurfaceVariant.withValues(alpha: 0.35),
                          marks: [for (final m in marks) ms > 0 ? m / ms : 0.0],
                          chapterFractions: [
                            for (final chapter in chapters)
                              if (ms > 0 &&
                                  chapter.startMs > 0 &&
                                  chapter.startMs < ms)
                                chapter.startMs / ms,
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(clock(pos)),
                  Text(clock(Duration(milliseconds: ms))),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(
    this.bars,
    this.progress,
    this.played,
    this.rest, {
    this.marks = const [],
    this.chapterFractions = const [],
  });
  final List<double> bars;
  final double progress;
  final Color played, rest;
  final List<double> marks;

  /// Chapter boundary fractions of the total width (0..1). Empty (the
  /// default) keeps the pre-chapters rendering exactly.
  final List<double> chapterFractions;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final slot = size.width / bars.length;
    final playedX = size.width * progress;
    final paint = Paint();
    for (var i = 0; i < bars.length; i++) {
      final h = 4 + bars[i].clamp(0.0, 1.0) * (size.height - 8);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          i * slot + 1,
          (size.height - h) / 2,
          (slot - 2).clamp(1.0, slot),
          h,
        ),
        const Radius.circular(2),
      );
      paint.color = (i + 1) * slot <= playedX ? played : rest;
      canvas.drawRRect(rect, paint);
    }
    paint.color = played;
    paint.strokeWidth = 2;
    for (final f in marks) {
      final x = f.clamp(0.0, 1.0) * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    // Chapter boundaries: short filled ticks hanging from the top edge,
    // distinct from the full-height bookmark lines above. Fractions at
    // the very start/end are skipped (nothing to delimit there).
    paint.color = played;
    paint.style = PaintingStyle.fill;
    for (final f in chapterFractions) {
      if (f <= 0 || f >= 1) continue;
      final x = f * size.width;
      final tick = Path()
        ..moveTo(x - 3, 0)
        ..lineTo(x + 3, 0)
        ..lineTo(x, 6)
        ..close();
      canvas.drawPath(tick, paint);
    }
  }

  static bool _sameFractions(List<double> a, List<double> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.progress != progress ||
      !identical(old.bars, bars) ||
      !_sameFractions(old.marks, marks) ||
      !_sameFractions(old.chapterFractions, chapterFractions);
}

class QueueView extends ConsumerWidget {
  const QueueView({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    ref.watch(playback);
    final p = ref.watch(conductor);
    final remaining = p.tracks
        .skip(p.index + 1)
        .fold<int>(0, (sum, t) => sum + t.ms);
    return Scaffold(
      appBar: AppBar(
        title: Text(c.tr('Play queue', 'طابور التشغيل')),
        actions: [
          IconButton(
            tooltip: c.tr('Save queue', 'حفظ الطابور'),
            onPressed: () => pickPlaylist(c, ref, p.tracks),
            icon: const Icon(Icons.playlist_add),
          ),
        ],
      ),
      body: p.tracks.isEmpty
          ? Message(c.tr('Your queue is empty', 'الطابور فارغ'))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${p.index + 1} / ${p.tracks.length}  ·  ${clock(Duration(milliseconds: remaining))}',
                          style: c.type.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: c.tr('Remove played', 'إزالة ما سُمع'),
                        onPressed: p.index > 0 ? p.removePlayed : null,
                        icon: const Icon(Icons.done_all),
                      ),
                      IconButton(
                        tooltip: c.tr('Remove upcoming', 'إزالة القادم'),
                        onPressed: p.index < p.tracks.length - 1
                            ? p.removeUpcoming
                            : null,
                        icon: const Icon(Icons.playlist_remove),
                      ),
                      IconButton(
                        tooltip: c.tr('Shuffle queue', 'خلط الطابور'),
                        onPressed: p.tracks.length > 2 ? p.shuffleQueue : null,
                        icon: const Icon(Icons.shuffle),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: p.tracks.length,
                    onReorderItem: (from, to) =>
                        p.move(from, to > from ? to + 1 : to),
                    // Key must be on the TOP-LEVEL returned widget or
                    // ReorderableListView throws (blank page in release).
                    // Occurrence suffix keeps duplicate tracks unique.
                    itemBuilder: (c, i) {
                      var occ = 0;
                      for (var j = 0; j < i; j++) {
                        if (p.tracks[j].id == p.tracks[i].id) occ++;
                      }
                      return Opacity(
                        key: ValueKey('${p.tracks[i].id}#$occ'),
                        opacity: i < p.index ? 0.35 : 1,
                        child: Song(
                          p.tracks,
                          i,
                        onTap: () => p.skipToQueueItem(i),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              onPressed: () => p.remove(i),
                              icon: const Icon(Icons.close),
                            ),
                            ReorderableDragStartListener(
                              index: i,
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.drag_handle),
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

class Sound extends ConsumerStatefulWidget {
  const Sound({super.key});
  @override
  ConsumerState<Sound> createState() => _SoundState();
}

class _SoundState extends ConsumerState<Sound> {
  late final bands = ref
      .read(conductor)
      .equalizer
      .parameters
      .timeout(const Duration(seconds: 3));
  @override
  Widget build(BuildContext c) {
    final p = ref.watch(conductor);
    final e = p.engine;
    Widget slider(
      String title,
      double value,
      ValueChanged<double> change, {
      double min = .5,
      double max = 2,
    }) => Column(
      children: [
        Text('$title   ${value.toStringAsFixed(2)}'),
        Slider(
          min: min,
          max: max,
          divisions: 30,
          value: value.clamp(min, max),
          onChanged: (v) {
            change(v);
            setState(() {});
          },
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(title: Text(c.tr('Sound', 'الصوت'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          slider(c.tr('Speed', 'السرعة'), e.speed, e.setSpeed),
          slider(c.tr('Pitch', 'الطبقة'), e.pitch, e.setPitch),
          SwitchListTile(
            title: Text(c.tr('Skip silence', 'تخطّ الصمت')),
            value: e.skipSilenceEnabled,
            onChanged: (v) {
              e.setSkipSilenceEnabled(v);
              setState(() {});
            },
          ),
          Text(
            c.tr('Crossfade on skip', 'تلاشي عند التخطي'),
            style: c.type.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final s in [0, 3, 6, 12])
                ChoiceChip(
                  label: Text(s == 0 ? c.tr('Off', 'إيقاف') : '${s}s'),
                  selected: p.crossfadeSeconds == s,
                  onSelected: (_) => p.setCrossfadeSeconds(s),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            title: Text(c.tr('Loudness enhancer', 'معزز الجهارة')),
            value: p.loudness.enabled,
            onChanged: (v) {
              p.loudness.setEnabled(v);
              setState(() {});
            },
          ),
          if (p.loudness.enabled)
            slider(
              '${c.tr('Gain', 'الكسب')} ${p.loudness.targetGain.toStringAsFixed(1)} dB',
              p.loudness.targetGain,
              p.loudness.setTargetGain,
              min: -6,
              max: 12,
            ),
          SwitchListTile(
            title: Text(c.tr('ReplayGain', 'موازنة الصوت')),
            subtitle: Text(
              c.tr(
                'Match loudness between tracks',
                'مطابقة مستوى الصوت بين المقاطع',
              ),
            ),
            value: p.prefs.getBool('replaygain') ?? true,
            onChanged: (v) async {
              await p.prefs.setBool('replaygain', v);
              await p.engine.setVolume(p.gainFor(p.current));
              setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(
              c.tr('Skip sponsor segments', 'تخطي المقاطع الترويجية'),
            ),
            subtitle: Text(
              c.tr(
                'YouTube only, via SponsorBlock',
                'يوتيوب فقط، عبر SponsorBlock',
              ),
            ),
            value: p.prefs.getBool('sponsorblock') ?? true,
            onChanged: (v) {
              p.prefs.setBool('sponsorblock', v);
              setState(() {});
            },
          ),
          FutureBuilder(
            future: bands,
            builder: (c, s) {
              if (s.hasError) {
                return Message(
                  c.tr(
                    'Equalizer unavailable. Start a track and reopen Sound.',
                    'المعادل غير متاح. شغّل مقطعاً وأعد فتح الصوت.',
                  ),
                );
              }
              if (!s.hasData) return const LinearProgressIndicator();
              final eq = s.data!;
              return Column(
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final preset in eqPresets)
                        ActionChip(
                          label: Text(preset.name),
                          onPressed: () {
                            final gains = gainsForPreset(
                              preset,
                              eq.bands.map((b) => b.centerFrequency).toList(),
                              minDb: eq.minDecibels,
                              maxDb: eq.maxDecibels,
                            );
                            for (var i = 0; i < eq.bands.length; i++) {
                              unawaited(eq.bands[i].setGain(gains[i]));
                            }
                            if (!p.equalizer.enabled) {
                              unawaited(p.equalizer.setEnabled(true));
                            }
                            setState(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: Text(c.tr('Equalizer', 'المعادل')),
                    value: p.equalizer.enabled,
                    onChanged: (v) {
                      p.equalizer.setEnabled(v);
                      setState(() {});
                    },
                  ),
                  if (p.equalizer.enabled)
                    for (final b in eq.bands)
                      slider(
                        '${b.centerFrequency.round()} Hz',
                        b.gain,
                        b.setGain,
                        min: eq.minDecibels,
                        max: eq.maxDecibels,
                      ),
                ],
              );
            },
          ),
          TextButton(
            onPressed: () {
              e.setPitch(1);
              e.setSpeed(1);
              e.setSkipSilenceEnabled(false);
              p.equalizer.setEnabled(false);
              p.loudness.setEnabled(false);
              p.loudness.setTargetGain(0);
              p.setCrossfadeSeconds(0);
              setState(() {});
            },
            child: Text(c.tr('Reset sound', 'إعادة ضبط الصوت')),
          ),
        ],
      ),
    );
  }
}

class Lyrics extends StatelessWidget {
  const Lyrics(this.t, {super.key});
  final Track t;
  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: Text(t.title)),
    body: _LyricsBody(t),
  );
}

/// Lyrics body shared by the lyrics route (above) and the lyricsFirst
/// player layout, which embeds it without the Scaffold/AppBar.
class _LyricsBody extends ConsumerStatefulWidget {
  const _LyricsBody(this.t);
  final Track t;
  @override
  ConsumerState<_LyricsBody> createState() => _LyricsBodyState();
}

class _LyricsBodyState extends ConsumerState<_LyricsBody> {
  final _controller = ScrollController();
  StreamSubscription<Duration>? _posSub;
  List<Verse> _lines = const [];
  int _lastActive = -1;
  DateTime _pauseFollowUntil = DateTime(2000);

  @override
  void initState() {
    super.initState();
    _posSub = ref.read(conductor).engine.positionStream.listen((pos) {
      if (_lines.isEmpty) return;
      final active = _lines.lastIndexWhere((l) => l.ms <= pos.inMilliseconds);
      if (active == _lastActive || active < 0) return;
      _lastActive = active;
      if (DateTime.now().isBefore(_pauseFollowUntil)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients) return;
        final target =
            (active * 58 - _controller.position.viewportDimension * 0.4)
                .clamp(0.0, _controller.position.maxScrollExtent)
                .toDouble();
        _controller.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: sifrEaseOut,
        );
      });
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final p = ref.watch(conductor);
    final t = widget.t;
    return ref
        .watch(lyrics(t))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: [
              Message(c.error(e), retry: () => ref.invalidate(lyrics(t))),
            ],
          ),
          data: (text) {
            if (text == null || text.trim().isEmpty) {
              return Message(
                c.tr(
                  'No lyrics on LRCLIB for this recording.',
                  'لا توجد كلمات لهذا التسجيل على LRCLIB.',
                ),
              );
            }
            // Timed bodies render from the enhanced parse (word timings
            // preserved); untimed bodies keep the legacy single-block
            // rendering exactly. Untimed header rows in a timed body are
            // dropped, as parseLyrics dropped them.
            final synced = [
              for (final line in parseEnhancedLrc(text))
                if (!line.untimed) line,
            ];
            final rows = <({int ms, String text, SyncedLine? line})>[];
            if (synced.isNotEmpty) {
              rows.addAll([
                for (final line in synced)
                  (ms: line.startMs, text: line.text, line: line),
              ]);
              _lines = [for (final row in rows) (ms: row.ms, text: row.text)];
            } else {
              final verses = parseLyrics(text);
              rows.addAll([
                for (final verse in verses)
                  (ms: verse.ms, text: verse.text, line: null),
              ]);
              _lines = verses;
            }
            return StreamBuilder(
              stream: p.engine.positionStream,
              builder: (c, s) {
                final pos = s.data ?? Duration.zero;
                final active = rows.lastIndexWhere(
                  (row) => row.ms <= pos.inMilliseconds,
                );
                return NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is UserScrollNotification) {
                      _pauseFollowUntil = DateTime.now().add(
                        const Duration(seconds: 3),
                      );
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: _controller,
                    padding: const EdgeInsets.all(20),
                    itemCount: rows.length,
                    itemBuilder: (c, i) {
                      final dist = (i - active).abs();
                      final Color color = i == active
                          ? c.colors.primary
                          : c.colors.onSurfaceVariant.withValues(
                              alpha: dist <= 1
                                  ? 0.75
                                  : dist == 2
                                  ? 0.55
                                  : 0.38,
                            );
                      return InkWell(
                        onTap: rows[i].ms < 0
                            ? null
                            : () {
                                if (t.id == p.current?.id) {
                                  p.seek(Duration(milliseconds: rows[i].ms));
                                }
                              },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: i == active
                              ? _wordText(
                                  c,
                                  rows[i].line,
                                  pos,
                                  rows[i].text,
                                  color,
                                )
                              : Text(
                                  rows[i].text,
                                  style: c.type.titleLarge?.copyWith(
                                    color: color,
                                  ),
                                ),
                        ),
                      );
                    },
                  ),
                );
              },
            );
          },
        );
  }

  /// Active-line text with the currently sung word bolded in the primary
  /// color. Falls back to plain text when the line has no word timings,
  /// no word covers [pos] yet, or the words do not reconstruct the line.
  Widget _wordText(
    BuildContext c,
    SyncedLine? line,
    Duration pos,
    String fallback,
    Color color,
  ) {
    final base = c.type.titleLarge?.copyWith(color: color);
    if (line == null || !line.hasWords) return Text(fallback, style: base);
    final hit = line.wordAt(pos);
    if (hit == null) return Text(fallback, style: base);
    if (line.words.map((word) => word.text).join().trim() != line.text.trim()) {
      return Text(fallback, style: base);
    }
    final hot = base?.copyWith(
      color: c.colors.primary,
      fontWeight: FontWeight.bold,
    );
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          for (final word in line.words)
            TextSpan(text: word.text, style: identical(word, hit) ? hot : null),
        ],
      ),
      style: base,
    );
  }
}

/// In-app video playback on the shared engine (Namida-style):
/// the conductor plays audio while the fork's video source renders
/// into a Texture; YouTube pairs a video-only stream with its audio.
class Watch extends ConsumerStatefulWidget {
  const Watch(this.track, {super.key});
  final Track track;
  @override
  ConsumerState<Watch> createState() => _WatchState();
}

class _WatchState extends ConsumerState<Watch> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final track = widget.track;
    final player = ref.read(conductor);
    try {
      Uri? videoUri;
      if (track.source == Source.youtube) {
        final resolved = await player.streams.resolveVideo(
          track.id.substring('youtube:'.length),
        );
        if (!mounted) return;
        if (resolved == null) {
          setState(() {
            _error = Failure.playback;
          });
          return;
        }
        videoUri = Uri.parse(resolved);
      } else {
        videoUri = track.uri;
      }
      await player.start([track], 0);
      if (!mounted) return;
      await player.engine.setVideo(
        VideoSourceOptions(
          source: AudioVideoSource.uri(
            videoUri,
            headers: track.source == Source.youtube
                ? const {'Range': 'bytes=0-'}
                : null,
          ),
          videoOnly: track.source == Source.youtube,
          loop: false,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
        });
      }
    }
  }

  @override
  void dispose() {
    final player = ref.read(conductor);
    unawaited(player.engine.setVideo(null));
    unawaited(player.pause());
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final player = ref.watch(conductor);
    return Scaffold(
      appBar: AppBar(title: Text(widget.track.title)),
      body: _error != null
          ? Message(
              c.error(_error!),
              retry: () => setState(() {
                _error = null;
                _start();
              }),
            )
          : StreamBuilder<VideoInfoData>(
              stream: player.engine.videoInfoStream,
              builder: (c, snap) {
                final info = snap.data;
                final id = info?.textureId;
                if (info == null || id == null || !info.isInitialized) {
                  return const Center(child: CircularProgressIndicator());
                }
                final ratio = info.height > 0
                    ? info.width / info.height
                    : 16 / 9;
                return Center(
                  child: AspectRatio(
                    aspectRatio: ratio,
                    child: Texture(textureId: id),
                  ),
                );
              },
            ),
    );
  }
}
