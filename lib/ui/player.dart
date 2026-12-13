import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';

import '../audio/conductor.dart';
import '../data/catalog.dart' show Failure;
import '../domain/track.dart';
import '../domain/verse.dart';
import '../state.dart';
import 'music.dart';
import 'style.dart';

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
    final t = p.current;
    if (t == null) return const SizedBox.shrink();
    return Material(
      color: c.colors.surfaceContainer,
      child: GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -100) c.push('/player');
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

class Player extends ConsumerWidget {
  const Player({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    ref.watch(playback);
    final p = ref.watch(conductor);
    final t = p.current;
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
                  final size = (wide ? b.maxWidth * .39 : b.maxWidth - 56)
                      .clamp(100.0, 430.0);
                  final cover = GestureDetector(
                    onHorizontalDragEnd: (d) {
                      final speed = d.primaryVelocity ?? 0;
                      if (speed < -120) p.skipToNext();
                      if (speed > 120) p.skipToPrevious();
                    },
                    onVerticalDragEnd: (d) {
                      if ((d.primaryVelocity ?? 0) > 160) c.pop();
                    },
                    child: Hero(
                      tag: 'cover',
                      child: Cover(t, size: size, radius: 12),
                    ),
                  );
                  final controls = _Controls(p, t);
                  return ListView(
                    padding: const EdgeInsets.all(22),
                    children: [
                      if (wide)
                        Row(
                          children: [
                            cover,
                            const SizedBox(width: 26),
                            Expanded(child: controls),
                          ],
                        )
                      else ...[
                        Center(child: cover),
                        const SizedBox(height: 24),
                        controls,
                      ],
                    ],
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
    final loop = p.engine.loopMode;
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
        Directionality(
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
                    color: p.engine.shuffleModeEnabled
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
        ),
        const SizedBox(height: 14),
        const Divider(),
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          children: [
            if (!t.live)
              TextButton.icon(
                onPressed: () => c.push('/lyrics', extra: t),
                icon: const Icon(Icons.lyrics_outlined),
                label: Text(c.tr('Lyrics', 'الكلمات')),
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

class _Seek extends StatefulWidget {
  const _Seek(this.p, {super.key});
  final Conductor p;
  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? drag;
  @override
  Widget build(BuildContext c) {
    final engine = widget.p.engine;
    return StreamBuilder(
      stream: engine.positionStream,
      initialData: engine.position,
      builder: (c, s) {
        final ms = engine.duration?.inMilliseconds ?? widget.p.current?.ms ?? 0;
        final v = (drag ?? s.data!.inMilliseconds.toDouble()).clamp(
          0.0,
          ms.toDouble(),
        );
        return Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              Slider(
                value: v,
                max: ms > 0 ? ms.toDouble() : 1,
                secondaryTrackValue: engine.bufferedPosition.inMilliseconds
                    .clamp(0, ms)
                    .toDouble(),
                onChanged: ms == 0 ? null : (d) => setState(() => drag = d),
                onChangeEnd: (d) {
                  widget.p.seek(Duration(milliseconds: d.round()));
                  setState(() => drag = null);
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(clock(Duration(milliseconds: v.round()))),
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

class QueueView extends ConsumerWidget {
  const QueueView({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    ref.watch(playback);
    final p = ref.watch(conductor);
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
          : ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: p.tracks.length,
              onReorderItem: (from, to) =>
                  p.move(from, to > from ? to + 1 : to),
              itemBuilder: (c, i) => Song(
                p.tracks,
                i,
                key: ValueKey(p.tracks[i].id),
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

class Lyrics extends ConsumerWidget {
  const Lyrics(this.t, {super.key});
  final Track t;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = ref.watch(conductor);
    return Scaffold(
      appBar: AppBar(title: Text(t.title)),
      body: ref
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
              final lines = parseLyrics(text);
              return StreamBuilder(
                stream: p.engine.positionStream,
                builder: (c, s) {
                  final active = lines.lastIndexWhere(
                    (l) => l.ms <= (s.data?.inMilliseconds ?? 0),
                  );
                  return ListView.builder(
                    padding: const EdgeInsets.all(20),
                    itemCount: lines.length,
                    itemBuilder: (c, i) => InkWell(
                      onTap: lines[i].ms < 0
                          ? null
                          : () {
                              if (t.id == p.current?.id) {
                                p.seek(Duration(milliseconds: lines[i].ms));
                              }
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          lines[i].text,
                          style: c.type.titleLarge?.copyWith(
                            color: i == active
                                ? c.colors.primary
                                : c.colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
    );
  }
}

/// In-app video playback (device videos and direct media URLs).
class Watch extends ConsumerStatefulWidget {
  const Watch(this.track, {super.key});
  final Track track;
  @override
  ConsumerState<Watch> createState() => _WatchState();
}

class _WatchState extends ConsumerState<Watch> {
  VideoPlayerController? _video;
  ChewieController? _chewie;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    var uri = widget.track.uri;
    if (widget.track.source == Source.youtube) {
      final resolved = await ref
          .read(conductor)
          .streams
          .resolveVideo(widget.track.id.substring('youtube:'.length));
      if (!mounted) return;
      if (resolved == null) {
        setState(() => _error = Failure.playback);
        return;
      }
      uri = Uri.parse(resolved);
    }
    final controller = VideoPlayerController.networkUrl(uri);
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      if (widget.track.source == Source.youtube) {
        // VR streams are video-only: play the resolved audio through
        // the main conductor and keep it in sync with the picture.
        final player = ref.read(conductor);
        unawaited(player.start([widget.track], 0));
        controller.addListener(_syncAudio);
      }
      setState(() {
        _video = controller;
        _chewie = ChewieController(
          videoPlayerController: controller,
          autoPlay: true,
          allowFullScreen: true,
          materialProgressColors: ChewieProgressColors(
            playedColor: Theme.of(context).colorScheme.primary,
            handleColor: Theme.of(context).colorScheme.primary,
            backgroundColor: Theme.of(context)
                .colorScheme
                .surfaceContainerHighest,
            bufferedColor: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        );
      });
    } catch (e) {
      await controller.dispose();
      if (mounted) setState(() => _error = e);
    }
  }

  void _syncAudio() {
    final video = _video;
    if (video == null || !video.value.isInitialized || !video.value.isPlaying) {
      return;
    }
    final player = ref.read(conductor);
    final drift = video.value.position - player.engine.position;
    if (drift.abs() > const Duration(milliseconds: 1500)) {
      unawaited(player.seek(video.value.position));
    }
  }

  @override
  void dispose() {
    _video?.removeListener(_syncAudio);
    if (widget.track.source == Source.youtube) {
      unawaited(ref.read(conductor).pause());
    }
    _chewie?.dispose();
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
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
          : _chewie == null
          ? const Center(child: CircularProgressIndicator())
          : Center(child: Chewie(controller: _chewie!)),
    );
  }
}
