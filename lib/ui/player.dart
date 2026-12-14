import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import 'dart:async';
import 'dart:ui' as ui;

import 'package:just_audio/just_audio.dart';

import '../audio/conductor.dart';
import '../audio/eq_presets.dart';
import '../audio/sound_control.dart';
import '../data/catalog.dart' show Failure;
import '../data/library.dart' show Library;
import '../domain/chapters.dart';
import '../domain/lyrics.dart';
import '../domain/track.dart';
import '../domain/verse.dart';
import '../state.dart';
import 'music.dart';
import 'queue_helpers.dart';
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
                color: p.shuffleOn ? c.colors.primary : c.colors.outline,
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

class QueueView extends ConsumerStatefulWidget {
  const QueueView({super.key});
  @override
  ConsumerState<QueueView> createState() => _QueueViewState();
}

class _QueueViewState extends ConsumerState<QueueView> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _rowKeys = <int, GlobalKey>{};
  String _query = '';
  List<String>? _namedQueues;
  bool _namedLoading = true;
  bool _namedFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadNamedQueues());
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  GlobalKey _keyFor(int originalIndex) =>
      _rowKeys.putIfAbsent(originalIndex, GlobalKey.new);

  void _clearSearch() {
    _search.clear();
    if (mounted) setState(() => _query = '');
  }

  /// Scrolls the current track into the middle of the queue list.
  ///
  /// Rows carry a per-original-index [GlobalKey] (nested inside the
  /// top-level [ValueKey] the reorderable list requires), so a built
  /// row can be targeted exactly with [Scrollable.ensureVisible]. A
  /// far-off current row is not built by the lazy list and has no
  /// context yet: fall back to animating by the estimated row height
  /// ([kQueueRowHeightEstimate] × visible position), then refine with
  /// ensureVisible once the row exists. While a search filter hides
  /// the current track, jumping clears the filter first and retries
  /// on the rebuilt full list.
  void _scrollToCurrent() {
    if (!mounted) return;
    final p = ref.read(conductor);
    if (p.tracks.isEmpty) return;
    final visible = queueFilterIndices(p.tracks, _query);
    final pos = queueVisibleIndexOf(visible, p.index);
    if (pos < 0) {
      if (isQueueFiltering(_query)) {
        _clearSearch();
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
      }
      return;
    }
    final currentIndex = p.index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _rowKeys[currentIndex]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.5,
          duration: const Duration(milliseconds: 300),
          curve: sifrEaseOut,
        );
        return;
      }
      if (!_scroll.hasClients) return;
      final target = (pos * kQueueRowHeightEstimate)
          .clamp(0.0, _scroll.position.maxScrollExtent)
          .toDouble();
      unawaited(
        _scroll
            .animateTo(
              target,
              duration: const Duration(milliseconds: 300),
              curve: sifrEaseOut,
            )
            .whenComplete(() {
              if (!mounted) return;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                final ctx2 =
                    _rowKeys[ref.read(conductor).index]?.currentContext;
                if (ctx2 != null) {
                  Scrollable.ensureVisible(
                    ctx2,
                    alignment: 0.5,
                    duration: const Duration(milliseconds: 300),
                    curve: sifrEaseOut,
                  );
                }
              });
            }),
      );
    });
  }

  Future<void> _loadNamedQueues() async {
    final p = ref.read(conductor);
    try {
      final names = await p.namedQueues();
      if (!mounted) return;
      setState(() {
        _namedQueues = names;
        _namedLoading = false;
        _namedFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _namedLoading = false;
        _namedFailed = true;
        _namedQueues ??= const [];
      });
    }
  }

  Future<bool> _confirm({
    required String titleEn,
    required String titleAr,
    required String contentEn,
    required String contentAr,
    required String confirmEn,
    required String confirmAr,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(d.tr(titleEn, titleAr)),
        content: Text(d.tr(contentEn, contentAr)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(d.tr('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(d.tr(confirmEn, confirmAr)),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _loadQueue(String name) async {
    final replace = await _confirm(
      titleEn: 'Replace current queue?',
      titleAr: 'استبدال الطابور الحالي؟',
      contentEn: 'Load "$name"? Your current queue will be replaced.',
      contentAr: 'تحميل "$name"؟ سيُستبدل طابورك الحالي.',
      confirmEn: 'Load',
      confirmAr: 'تحميل',
    );
    if (!replace || !mounted) return;
    final p = ref.read(conductor);
    final ok = await p.loadQueue(name);
    if (!mounted) return;
    if (ok) {
      // Stay on this screen with the loaded queue; drop any search
      // that referred to the replaced queue, then follow its cursor.
      _clearSearch();
      unawaited(_loadNamedQueues());
      context.notice(
        '${context.tr('Queue loaded', 'تم تحميل القائمة')} · $name',
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
    } else {
      context.notice(
        context.tr(
          'That queue is empty or no longer available',
          'تلك القائمة فارغة أو غير متاحة بعد',
        ),
      );
    }
  }

  Future<void> _deleteQueue(String name) async {
    final confirm = await _confirm(
      titleEn: 'Delete queue?',
      titleAr: 'حذف القائمة؟',
      contentEn: 'Delete "$name"? This cannot be undone.',
      contentAr: 'حذف "$name"؟ لا يمكن التراجع عن هذا.',
      confirmEn: 'Delete',
      confirmAr: 'حذف',
    );
    if (!confirm || !mounted) return;
    try {
      await ref.read(conductor).deleteQueue(name);
    } on ArgumentError {
      if (mounted) {
        context.notice(
          context.tr(
            'Enter a queue name up to 40 characters',
            'أدخل اسم قائمة حتى ٤٠ حرفاً',
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    unawaited(_loadNamedQueues());
    context.notice('${context.tr('Queue deleted', 'تم حذف القائمة')} · $name');
  }

  /// Long-press menu for a named-queue chip: load (with the replace
  /// confirmation) or delete (with its own confirmation).
  Future<void> _showQueueMenu(String name) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (s) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.play_arrow),
              title: Text(s.tr('Load', 'تحميل')),
              onTap: () => Navigator.pop(s, 'load'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(s.tr('Delete', 'حذف')),
              onTap: () => Navigator.pop(s, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'load') {
      unawaited(_loadQueue(name));
    } else if (choice == 'delete') {
      unawaited(_deleteQueue(name));
    }
  }

  Future<void> _saveQueueAs() async {
    final p = ref.read(conductor);
    final controller = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(d.tr('Save queue as', 'حفظ الطابور باسم')),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: d.tr('Queue name', 'اسم القائمة'),
            hintText: d.tr('Queue name', 'اسم القائمة'),
          ),
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(d.tr('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, controller.text),
            child: Text(d.tr('Save', 'حفظ')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || raw == null) return;
    // Same validation the backend applies (QueueStore.validateName via
    // saveQueueAs): reject here, and again on ArgumentError below.
    final clean = tryCleanQueueName(raw);
    if (clean == null) {
      context.notice(
        context.tr(
          'Enter a queue name up to 40 characters',
          'أدخل اسم قائمة حتى ٤٠ حرفاً',
        ),
      );
      return;
    }
    try {
      await p.saveQueueAs(clean);
    } on ArgumentError {
      if (mounted) {
        context.notice(
          context.tr(
            'Enter a queue name up to 40 characters',
            'أدخل اسم قائمة حتى ٤٠ حرفاً',
          ),
        );
      }
      return;
    } catch (_) {
      if (mounted) {
        context.notice(context.tr('Could not save queue', 'تعذر حفظ القائمة'));
      }
      return;
    }
    if (!mounted) return;
    unawaited(_loadNamedQueues());
    context.notice('${context.tr('Queue saved', 'تم حفظ القائمة')} · $clean');
  }

  Widget _queuesBar(BuildContext c) {
    final names = _namedQueues ?? const <String>[];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(c.tr('Queues', 'قوائم الانتظار'), style: c.type.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              // The active session queue is not a named queue; shown
              // as a passive indicator only.
              Chip(
                avatar: const Icon(Icons.play_circle_outline, size: 18),
                label: Text(
                  c.tr('Current session', 'الجلسة الحالية'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              for (final name in names)
                GestureDetector(
                  onTap: () => unawaited(_loadQueue(name)),
                  onLongPress: () => unawaited(_showQueueMenu(name)),
                  child: Tooltip(
                    message: c.tr(
                      'Tap to load, long-press for more',
                      'اضغط للتحميل، واضغط مطولاً للمزيد',
                    ),
                    child: Chip(
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: Text(c.tr('Save', 'حفظ')),
                onPressed: () => unawaited(_saveQueueAs()),
              ),
              if (_namedLoading)
                const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            ],
          ),
          if (!_namedLoading && _namedFailed)
            Row(
              children: [
                Expanded(
                  child: Text(
                    c.tr(
                      'Could not load saved queues',
                      'تعذر تحميل القوائم المحفوظة',
                    ),
                    style: c.type.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(_loadNamedQueues()),
                  child: Text(c.retry),
                ),
              ],
            )
          else if (!_namedLoading && names.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                c.tr('No saved queues yet', 'لا توجد قوائم محفوظة بعد'),
                style: c.type.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  Widget _searchField(BuildContext c) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
    child: TextField(
      controller: _search,
      onChanged: (v) => setState(() => _query = v),
      textInputAction: TextInputAction.search,
      autocorrect: false,
      decoration: InputDecoration(
        hintText: c.tr('Search queue', 'بحث في الطابور'),
        prefixIcon: const Icon(Icons.search),
        suffixIcon: isQueueFiltering(_query)
            ? IconButton(
                tooltip: c.tr('Clear', 'مسح'),
                icon: const Icon(Icons.close),
                onPressed: _clearSearch,
              )
            : null,
      ),
    ),
  );

  @override
  Widget build(BuildContext c) {
    ref.watch(playback);
    final p = ref.watch(conductor);
    // Drop row keys for tracks that no longer exist after shrinks.
    _rowKeys.removeWhere((index, _) => index >= p.tracks.length);
    final remaining = p.tracks
        .skip(p.index + 1)
        .fold<int>(0, (sum, t) => sum + t.ms);
    final filtering = isQueueFiltering(_query);
    final visible = queueFilterIndices(p.tracks, _query);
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
                        tooltip: c.tr('Jump to current', 'الانتقال إلى الحالي'),
                        onPressed: p.tracks.isEmpty ? null : _scrollToCurrent,
                        icon: const Icon(Icons.my_location),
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
                _queuesBar(c),
                _searchField(c),
                Expanded(
                  child: visible.isEmpty
                      ? Message(
                          c.tr(
                            'No tracks match your search',
                            'لا توجد مقاطع مطابقة لبحثك',
                          ),
                        )
                      : ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          scrollController: _scroll,
                          itemCount: visible.length,
                          // Reorder is disabled while filtering: the
                          // visible subset would make from/to lie
                          // about original positions (drag handles
                          // are hidden too), corrupting the queue.
                          // Unfiltered, visible positions are the
                          // original indices, so the mapping holds.
                          onReorderItem: (from, to) {
                            if (filtering) return;
                            p.move(from, to > from ? to + 1 : to);
                          },
                          // Key must be on the TOP-LEVEL returned widget or
                          // ReorderableListView throws (blank page in release).
                          // Occurrence suffix keeps duplicate tracks unique.
                          // The per-row GlobalKey (for follow-current
                          // scrolling) nests inside KeyedSubtree so it
                          // never replaces that required top-level key.
                          itemBuilder: (c, visibleIndex) {
                            final i = visible[visibleIndex];
                            return Opacity(
                              key: ValueKey(queueRowKey(p.tracks, i)),
                              opacity: i < p.index ? 0.35 : 1,
                              child: KeyedSubtree(
                                key: _keyFor(i),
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
                                      if (!filtering)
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

// --- Sound Control UI helpers (Wave 8) ---
//
// Pure display<->model mapping for the Sound screen below, extracted so
// the rules are unit-testable without a widget tree or a live engine
// (test/wave8_sound_ui_test.dart). Loudness: [SoundSettings.loudnessMb]
// is 0..1000 non-negative millibels (100 mb = 1 dB, 0 = enhancer off);
// the legacy screen allowed -6..12 dB, so the negative part has no
// representation and is clamped to 0 (the UI slider is 0..10 dB).

/// Loudness display value in dB for [loudnessMb] (0..10), clamped.
double soundLoudnessDb(double loudnessMb) =>
    clampSoundValue(loudnessMb, 0, 0, 1000) / 100;

/// Stored loudness in millibels for a display value in dB (0..1000);
/// negative dB clamps to 0 (off), NaN degrades to 0 (off).
double soundLoudnessMb(double db) => clampSoundValue(db * 100, 0, 0, 1000);

/// Device-length band gains to display: [storedGainsDb] mapped onto the
/// device bands via [mapBandGainsDb] (device-length 1:1, 10 canonical
/// `eq_presets` gains by nearest log band — the same rule as
/// `gainsForPreset` — other lengths proportionally), falling back to the
/// live device gains when nothing is stored (the pre-feature display,
/// when the screen drove the bands directly), else zeros. An empty
/// device band list yields an empty display list.
List<double> soundBandGainsForDisplay({
  required List<double>? storedGainsDb,
  required List<double>? liveGainsDb,
  required List<double> bandFrequenciesHz,
  required double minDb,
  required double maxDb,
}) {
  if (bandFrequenciesHz.isEmpty) return const [];
  if (storedGainsDb != null && storedGainsDb.isNotEmpty) {
    return mapBandGainsDb(
      storedGainsDb,
      bandFrequenciesHz,
      minDb: minDb,
      maxDb: maxDb,
    );
  }
  if (liveGainsDb != null && liveGainsDb.isNotEmpty) {
    return mapBandGainsDb(
      liveGainsDb,
      bandFrequenciesHz,
      minDb: minDb,
      maxDb: maxDb,
    );
  }
  return [for (var i = 0; i < bandFrequenciesHz.length; i++) 0.0];
}

/// [displayGainsDb] with band [index] replaced by [gainDb] clamped to the
/// device range; an out-of-range index (or empty display) returns a copy
/// unchanged. The result keeps the display (device) length, which is what
/// gets stored as `bandGainsDb` on commit.
List<double> soundBandGainsWithBand(
  List<double> displayGainsDb,
  int index,
  double gainDb, {
  required double minDb,
  required double maxDb,
}) {
  if (displayGainsDb.isEmpty) return const [];
  final next = [...displayGainsDb];
  if (index < 0 || index >= next.length) return next;
  next[index] = clampSoundValue(gainDb, 0, minDb, maxDb);
  return next;
}

/// Sparse per-track patch helpers: merge a single-field patch over the
/// stored override (null = none yet) so untouched fields stay unset and
/// fall through to the global profile in `resolveSound`.
SoundOverrides soundOverrideWithEqEnabled(
  SoundOverrides? current,
  bool eqEnabled,
) => (current ?? SoundOverrides.empty()).merge(
  SoundOverrides(eqEnabled: eqEnabled),
);

SoundOverrides soundOverrideWithSpeed(SoundOverrides? current, double speed) =>
    (current ?? SoundOverrides.empty()).merge(SoundOverrides(speed: speed));

SoundOverrides soundOverrideWithPitch(SoundOverrides? current, double pitch) =>
    (current ?? SoundOverrides.empty()).merge(SoundOverrides(pitch: pitch));

SoundOverrides soundOverrideWithLoudnessMb(
  SoundOverrides? current,
  double loudnessMb,
) => (current ?? SoundOverrides.empty()).merge(
  SoundOverrides(loudnessMb: loudnessMb),
);

SoundOverrides soundOverrideWithSkipSilence(
  SoundOverrides? current,
  bool skipSilence,
) => (current ?? SoundOverrides.empty()).merge(
  SoundOverrides(skipSilence: skipSilence),
);

SoundOverrides soundOverrideWithBandGains(
  SoundOverrides? current,
  List<double> bandGainsDb,
) => (current ?? SoundOverrides.empty()).merge(
  SoundOverrides(bandGainsDb: bandGainsDb),
);

class Sound extends ConsumerStatefulWidget {
  const Sound({super.key});
  @override
  ConsumerState<Sound> createState() => _SoundState();
}

class _SoundState extends ConsumerState<Sound> {
  late final _bandsFuture = ref
      .read(conductor)
      .equalizer
      .parameters
      .timeout(const Duration(seconds: 3));
  AndroidEqualizerParameters? _eq;
  bool _eqFailed = false;

  /// In-progress slider drags, by control key (`g.speed`, `t.bands`, ...).
  /// Sliders are controlled widgets: without these the thumb would snap
  /// back during a drag because commits only happen onChangeEnd.
  final _dragValues = <String, double>{};
  final _dragBands = <String, List<double>>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadEq());
  }

  Future<void> _loadEq() async {
    try {
      final eq = await _bandsFuture;
      if (!mounted) return;
      setState(() {
        _eq = eq;
        _eqFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _eqFailed = true);
    }
  }

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) => Column(
    children: [
      Text(label),
      Slider(
        min: min,
        max: max,
        divisions: divisions,
        value: value.clamp(min, max).toDouble(),
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    ],
  );

  /// Scalar slider bound to a drag key; [commit] runs onChangeEnd only
  /// (debounced save). The conductor updates its in-memory settings
  /// synchronously when called, so clearing the drag right after invoking
  /// [commit] shows the committed value without waiting on persistence.
  Widget _boundSlider(
    String dragKey,
    String Function(double shown) label,
    double value, {
    required double min,
    required double max,
    required int divisions,
    required Future<void> Function(double) commit,
  }) {
    final shown = (_dragValues[dragKey] ?? value).clamp(min, max).toDouble();
    return _slider(
      label: label(shown),
      value: shown,
      min: min,
      max: max,
      divisions: divisions,
      onChanged: (v) => setState(() => _dragValues[dragKey] = v),
      onChangeEnd: (v) {
        final pending = commit(v);
        setState(() => _dragValues.remove(dragKey));
        unawaited(pending);
      },
    );
  }

  Widget _boundBandSlider(
    String dragKey,
    int index,
    List<double> displayGainsDb, {
    required String title,
    required double min,
    required double max,
    required Future<void> Function(List<double>) commit,
  }) {
    final gains = _dragBands[dragKey] ?? displayGainsDb;
    if (index >= gains.length) return const SizedBox.shrink();
    final shown = gains[index].clamp(min, max).toDouble();
    return _slider(
      label: '$title   ${shown.toStringAsFixed(2)}',
      value: shown,
      min: min,
      max: max,
      divisions: 30,
      onChanged: (v) => setState(() {
        final next = [...(_dragBands[dragKey] ?? displayGainsDb)];
        if (index < next.length) next[index] = v;
        _dragBands[dragKey] = next;
      }),
      onChangeEnd: (v) {
        final edited = soundBandGainsWithBand(
          _dragBands[dragKey] ?? displayGainsDb,
          index,
          v,
          minDb: min,
          maxDb: max,
        );
        final pending = commit(edited);
        setState(() => _dragBands.remove(dragKey));
        unawaited(pending);
      },
    );
  }

  /// EQ switch + band sliders for one section, bound to [enabled] /
  /// [displayGainsDb] for display and [onEqChanged] / [onBandsCommit] for
  /// commits. Device band metadata comes from the one equalizer
  /// parameters snapshot; while it loads (or if it fails) only the global
  /// block ([showStatus]) shows the status, the track block stays hidden.
  Widget _eqControls(
    BuildContext c, {
    required bool showStatus,
    required String bandDragKey,
    required bool enabled,
    required List<double> displayGainsDb,
    required ValueChanged<bool> onEqChanged,
    required Future<void> Function(List<double>) onBandsCommit,
  }) {
    if (_eqFailed) {
      return showStatus
          ? Message(
              c.tr(
                'Equalizer unavailable. Start a track and reopen Sound.',
                'المعادل غير متاح. شغّل مقطعاً وأعد فتح الصوت.',
              ),
            )
          : const SizedBox.shrink();
    }
    final eq = _eq;
    if (eq == null) {
      return showStatus
          ? const LinearProgressIndicator()
          : const SizedBox.shrink();
    }
    return Column(
      children: [
        SwitchListTile(
          title: Text(c.tr('Equalizer', 'المعادل')),
          value: enabled,
          onChanged: onEqChanged,
        ),
        if (enabled)
          for (var i = 0; i < eq.bands.length; i++)
            _boundBandSlider(
              bandDragKey,
              i,
              displayGainsDb,
              title: '${eq.bands[i].centerFrequency.round()} Hz',
              min: eq.minDecibels,
              max: eq.maxDecibels,
              commit: onBandsCommit,
            ),
      ],
    );
  }

  Widget _sectionHeader(BuildContext c, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
    child: Text(title, style: c.type.titleMedium),
  );

  Future<void> _savePresetDialog(BuildContext c, Conductor p) async {
    final formKey = GlobalKey<FormState>();
    var name = '';
    final picked = await showDialog<String>(
      context: c,
      builder: (d) => AlertDialog(
        title: Text(d.tr('Save current as preset', 'حفظ الحالي كإعداد مسبق')),
        content: Form(
          key: formKey,
          child: TextFormField(
            autofocus: true,
            maxLength: maxSoundPresetNameLength,
            decoration: InputDecoration(
              labelText: d.tr('Preset name', 'اسم الإعداد المسبق'),
            ),
            onSaved: (s) => name = s?.trim() ?? '',
            validator: (s) {
              try {
                validateSoundPresetName(s ?? '');
                return null;
              } on ArgumentError {
                return d.tr(
                  'Enter a name up to $maxSoundPresetNameLength characters',
                  'أدخل اسماً حتى $maxSoundPresetNameLength حرفاً',
                );
              }
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(d.tr('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                formKey.currentState!.save();
                Navigator.pop(d, name);
              }
            },
            child: Text(d.tr('Save', 'حفظ')),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    try {
      await p.savePreset(picked, p.globalSound);
    } on ArgumentError {
      if (c.mounted) {
        c.notice(c.tr('Invalid preset name', 'اسم غير صالح'));
      }
      return;
    }
    if (mounted) setState(() {});
  }

  Future<void> _confirmDeletePreset(
    BuildContext c,
    Conductor p,
    String name,
  ) async {
    final ok = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: Text(d.tr('Delete preset?', 'حذف الإعداد المسبق؟')),
        content: Text(name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(d.tr('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(d.tr('Delete', 'حذف')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await p.deletePreset(name);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext c) {
    final p = ref.watch(conductor);
    // Rebuild on conductor notifications (track/sound changes) so the
    // bound values below track external applies, not just local drags.
    ref.watch(playback);
    final global = p.globalSound;
    final track = p.current;
    final trackId = track?.id ?? '';
    final effective = p.effectiveSoundFor(track);
    final trackOverride = trackId.isEmpty ? null : p.itemSoundFor(trackId);
    final eq = _eq;
    final eqMinDb = eq?.minDecibels ?? 0;
    final eqMaxDb = eq?.maxDecibels ?? 0;
    final bandFrequencies = eq == null
        ? const <double>[]
        : [for (final b in eq.bands) b.centerFrequency];
    final liveGains = eq == null
        ? const <double>[]
        : [for (final b in eq.bands) b.gain];
    // Global bands display the stored global gains, falling back to the
    // live device gains while none are stored (the pre-feature display,
    // when the screen drove the bands directly). effectiveSoundFor is
    // deliberately not used here so a per-track band override cannot
    // leak into the global display or its commits.
    final globalBandDisplay = eq == null
        ? const <double>[]
        : soundBandGainsForDisplay(
            storedGainsDb: global.bandGainsDb,
            liveGainsDb: liveGains,
            bandFrequenciesHz: bandFrequencies,
            minDb: eq.minDecibels,
            maxDb: eq.maxDecibels,
          );
    final trackBandDisplay = eq == null
        ? const <double>[]
        : soundBandGainsForDisplay(
            storedGainsDb: effective.bandGainsDb,
            liveGainsDb: liveGains,
            bandFrequenciesHz: bandFrequencies,
            minDb: eq.minDecibels,
            maxDb: eq.maxDecibels,
          );
    return Scaffold(
      appBar: AppBar(title: Text(c.tr('Sound', 'الصوت'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // --- All tracks (global profile) ---
          _sectionHeader(c, c.tr('All tracks', 'جميع المقاطع')),
          _boundSlider(
            'g.speed',
            (v) => '${c.tr('Speed', 'السرعة')}   ${v.toStringAsFixed(2)}',
            global.speed,
            min: .5,
            max: 2,
            divisions: 30,
            commit: (v) => p.setGlobalSound(p.globalSound.copyWith(speed: v)),
          ),
          _boundSlider(
            'g.pitch',
            (v) => '${c.tr('Pitch', 'الطبقة')}   ${v.toStringAsFixed(2)}',
            global.pitch,
            min: .5,
            max: 2,
            divisions: 30,
            commit: (v) => p.setGlobalSound(p.globalSound.copyWith(pitch: v)),
          ),
          SwitchListTile(
            title: Text(c.tr('Skip silence', 'تخطّ الصمت')),
            value: global.skipSilence,
            onChanged: (v) {
              unawaited(
                p.setGlobalSound(p.globalSound.copyWith(skipSilence: v)),
              );
              setState(() {});
            },
          ),
          _boundSlider(
            'g.loudness',
            (v) =>
                '${c.tr('Loudness enhancer', 'معزز الجهارة')}   ${v.toStringAsFixed(1)} dB',
            soundLoudnessDb(global.loudnessMb),
            min: 0,
            max: 10,
            divisions: 20,
            commit: (v) => p.setGlobalSound(
              p.globalSound.copyWith(loudnessMb: soundLoudnessMb(v)),
            ),
          ),
          _eqControls(
            c,
            showStatus: true,
            bandDragKey: 'g.bands',
            enabled: global.eqEnabled,
            displayGainsDb: globalBandDisplay,
            onEqChanged: (v) {
              unawaited(p.setGlobalSound(p.globalSound.copyWith(eqEnabled: v)));
              setState(() {});
            },
            onBandsCommit: (gains) =>
                p.setGlobalSound(p.globalSound.copyWith(bandGainsDb: gains)),
          ),
          // --- This track (sparse override over the global profile) ---
          if (track != null) ...[
            _sectionHeader(c, c.tr('This track', 'هذا المقطع')),
            Text(track.title, style: c.type.bodyMedium),
            if (trackOverride != null && !trackOverride.isEmpty)
              Text(
                c.tr(
                  'Has custom settings for this track',
                  'لديه إعدادات مخصصة لهذا المقطع',
                ),
                style: c.type.bodySmall,
              ),
            _boundSlider(
              't.speed',
              (v) => '${c.tr('Speed', 'السرعة')}   ${v.toStringAsFixed(2)}',
              effective.speed,
              min: .5,
              max: 2,
              divisions: 30,
              commit: (v) => p.setItemSound(
                trackId,
                soundOverrideWithSpeed(p.itemSoundFor(trackId), v),
              ),
            ),
            _boundSlider(
              't.pitch',
              (v) => '${c.tr('Pitch', 'الطبقة')}   ${v.toStringAsFixed(2)}',
              effective.pitch,
              min: .5,
              max: 2,
              divisions: 30,
              commit: (v) => p.setItemSound(
                trackId,
                soundOverrideWithPitch(p.itemSoundFor(trackId), v),
              ),
            ),
            SwitchListTile(
              title: Text(c.tr('Skip silence', 'تخطّ الصمت')),
              value: effective.skipSilence,
              onChanged: (v) {
                unawaited(
                  p.setItemSound(
                    trackId,
                    soundOverrideWithSkipSilence(p.itemSoundFor(trackId), v),
                  ),
                );
                setState(() {});
              },
            ),
            _boundSlider(
              't.loudness',
              (v) =>
                  '${c.tr('Loudness enhancer', 'معزز الجهارة')}   ${v.toStringAsFixed(1)} dB',
              soundLoudnessDb(effective.loudnessMb),
              min: 0,
              max: 10,
              divisions: 20,
              commit: (v) => p.setItemSound(
                trackId,
                soundOverrideWithLoudnessMb(
                  p.itemSoundFor(trackId),
                  soundLoudnessMb(v),
                ),
              ),
            ),
            _eqControls(
              c,
              showStatus: false,
              bandDragKey: 't.bands',
              enabled: effective.eqEnabled,
              displayGainsDb: trackBandDisplay,
              onEqChanged: (v) {
                unawaited(
                  p.setItemSound(
                    trackId,
                    soundOverrideWithEqEnabled(p.itemSoundFor(trackId), v),
                  ),
                );
                setState(() {});
              },
              onBandsCommit: (gains) => p.setItemSound(
                trackId,
                soundOverrideWithBandGains(p.itemSoundFor(trackId), gains),
              ),
            ),
            // Shown whenever a current track exists (this whole section
            // is gated on that); clearing with no override set is a
            // conductor no-op.
            TextButton(
              onPressed: () {
                unawaited(p.clearItemSound(trackId));
                setState(() {
                  _dragValues.removeWhere((k, _) => k.startsWith('t.'));
                  _dragBands.remove('t.bands');
                });
              },
              child: Text(
                c.tr('Clear this track settings', 'مسح إعدادات هذا المقطع'),
              ),
            ),
          ],
          // --- Presets (device EQ presets + saved user presets) ---
          _sectionHeader(c, c.tr('Presets', 'الإعدادات المسبقة')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (eq != null)
                for (final preset in eqPresets)
                  ActionChip(
                    label: Text(preset.name),
                    onPressed: () {
                      final gains = gainsForPreset(
                        preset,
                        bandFrequencies,
                        minDb: eqMinDb,
                        maxDb: eqMaxDb,
                      );
                      unawaited(
                        p.setGlobalSound(
                          p.globalSound.copyWith(
                            eqEnabled: true,
                            bandGainsDb: gains,
                          ),
                        ),
                      );
                      setState(() {});
                    },
                  ),
              for (final preset in p.presets)
                GestureDetector(
                  onLongPress: () =>
                      unawaited(_confirmDeletePreset(c, p, preset.name)),
                  child: ActionChip(
                    label: Text(preset.name),
                    onPressed: () {
                      unawaited(p.applySoundPreset(preset.name));
                      setState(() {});
                    },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => unawaited(_savePresetDialog(c, p)),
            child: Text(
              c.tr('Save current as preset', 'حفظ الحالي كإعداد مسبق'),
            ),
          ),
          // --- Non-sound controls (unchanged behavior) ---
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
          TextButton(
            onPressed: () {
              // Global defaults via Sound Control (was: direct engine
              // calls); the crossfade reset keeps its previous behavior
              // and the ReplayGain/SponsorBlock prefs stay untouched. A
              // per-track override, if any, is left alone — the This
              // track section has its own clear button.
              unawaited(p.setGlobalSound(SoundSettings.defaults()));
              p.setCrossfadeSeconds(0);
              setState(() {
                _dragValues.clear();
                _dragBands.clear();
              });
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
