import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/conductor.dart';
import 'data/library.dart';
import 'domain/track.dart';
import 'state.dart';
import 'ui/style.dart';

/// Number of TV grid columns for a layout [width] in logical pixels:
/// 2 on narrow screens up to 6 on a 1080p+ TV surface. Pure so the
/// breakpoints are unit-testable without a widget harness.
int tvGridColumns(double width) {
  if (width >= 1600) return 6;
  if (width >= 1200) return 5;
  if (width >= 800) return 4;
  if (width >= 520) return 3;
  return 2;
}

/// Grid delegate for the TV home grid at layout [width] (see
/// [tvGridColumns]). Tall tiles (0.75 aspect) fit square art plus two
/// large text lines at TV viewing distance.
SliverGridDelegateWithFixedCrossAxisCount tvGridDelegate(double width) =>
    SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: tvGridColumns(width),
      mainAxisSpacing: 20,
      crossAxisSpacing: 20,
      childAspectRatio: 0.75,
    );

/// `mm:ss / mm:ss` progress text for the TV now-playing screen. A null
/// [duration] (not yet known) renders as `00:00`.
String tvProgressLabel(Duration position, Duration? duration) =>
    '${clock(position)} / ${clock(duration ?? Duration.zero)}';

/// Android TV entrypoint, booted by TvActivity's
/// `getDartEntrypointFunctionName()` override. The pragma keeps this
/// function (and its reachable graph) in release AOT snapshots even
/// though it is not `main`.
///
/// Bootstrap is a minimal subset of main.dart's `main()`, copied in the
/// same order: Library.open, SharedPreferences, AudioService.init with
/// the identical builder/config, AudioSession music configuration, and
/// conductor restore, then the same three ProviderScope overrides
/// (library, preferences, conductor). `device` is not overridden —
/// main.dart does not override it either (state.dart defaults it to a
/// plain DeviceMusic).
///
/// Deliberately skipped for this v1 skeleton:
/// - Drift open + sqflite import gate + reconciliation + attachDrift
///   (main.dart's large try block). The Drift repository providers keep
///   their null defaults, so every TV read takes the sqflite [library]
///   path in state.dart; the next phone launch reconciles any lag.
/// - LicenseRegistry Noto license registration.
/// - sqflite FFI init (desktop only in main.dart; tvMain only ever runs
///   on Android TV).
/// - The post-frame MediaStore scan the phone shell performs: TvActivity
///   does not register MainActivity's sonata/library MethodChannel in v1,
///   so the grid shows the stored catalogue only. Opening Sonata on a
///   phone (which scans) populates the same database.
/// - Artwork-seeded dynamic color (theme uses the brand seed).
/// - go_router shell, welcome guard and all phone screens; navigation
///   here is a plain Navigator (grid -> now playing, Back pops).
///
/// Integration note: `tvMain` must be reachable from the app's root
/// library or release AOT will not contain it. Add
/// `export 'tv_main.dart';` to lib/main.dart (one line, out of this
/// wave's scope) — the pragma then retains the entrypoint.
@pragma('vm:entry-point')
Future<void> tvMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await Library.open();
  final prefs = await SharedPreferences.getInstance();
  final target = defaultTargetPlatform;
  final useMediaSession =
      target == TargetPlatform.android || target == TargetPlatform.iOS;
  // Identical to main.dart: on Android TV the media session (and its
  // notification channel, harmless without a notification shade) is
  // what makes remote/Bluetooth media keys control playback.
  final player = useMediaSession
      ? await AudioService.init(
          builder: () => Conductor(db, prefs),
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'app.sifrmusic.sonata.playback',
            androidNotificationChannelName: 'Sonata',
            androidNotificationOngoing: true,
          ),
        )
      : Conductor(db, prefs);
  await (await AudioSession.instance).configure(
    const AudioSessionConfiguration.music(),
  );
  await player.restore();
  runApp(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        library.overrideWithValue(db),
        preferences.overrideWithValue(prefs),
        conductor.overrideWithValue(player),
      ],
      child: const TvApp(),
    ),
  );
}

/// Root TV app: the phone theme factory driven by the same saved
/// profile settings, minus the artwork seed (see [tvMain]).
class TvApp extends ConsumerWidget {
  const TvApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(settings);
    return MaterialApp(
      title: 'Sonata',
      debugShowCheckedModeBanner: false,
      theme: theme(
        false,
        variant: dynamicVariantForName(p.profile.variant),
        contrastLevel: p.profile.contrastLevel,
      ),
      darkTheme: theme(
        true,
        black: p.black,
        variant: dynamicVariantForName(p.profile.variant),
        contrastLevel: p.profile.contrastLevel,
      ),
      themeMode: p.theme,
      locale: p.locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const TvHome(),
    );
  }
}

/// D-pad-navigable grid of the stored library. The first tile takes
/// initial focus; arrow keys move between tiles (Flutter directional
/// focus traversal) and Select/Enter activates the focused tile.
class TvHome extends ConsumerWidget {
  const TvHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(collection);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sonata', style: TextStyle(fontSize: 32)),
      ),
      body: tracks.when(
        loading: () => const _TvMessage('Loading your music…'),
        error: (e, _) => _TvMessage(
          'Could not load your library.',
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(collection),
        ),
        data: (items) {
          if (items.isEmpty) {
            return const _TvMessage(
              'No music found yet.\n'
              'Open Sonata on your phone to scan your library, '
              'then come back here.',
            );
          }
          return LayoutBuilder(
            builder: (context, box) {
              // 48px TV-safe padding on every side (overscan).
              final width = box.maxWidth - 96;
              return GridView.builder(
                padding: const EdgeInsets.all(48),
                gridDelegate: tvGridDelegate(width),
                itemCount: items.length,
                itemBuilder: (context, i) => _TvTile(
                  items[i],
                  autofocus: i == 0,
                  onTap: () {
                    unawaited(ref.read(conductor).start(items, i));
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const NowPlayingTv(),
                      ),
                    );
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Big centered message used for the loading / error / empty states.
class _TvMessage extends StatelessWidget {
  const _TvMessage(this.text, {this.actionLabel, this.onAction});

  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 28),
            ),
            if (onAction != null) ...[
              const SizedBox(height: 24),
              FilledButton(
                autofocus: true,
                onPressed: onAction,
                child: Text(
                  actionLabel ?? 'OK',
                  style: const TextStyle(fontSize: 24),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One focusable grid tile: artwork, title and artist at TV sizes.
/// Focus is shown with a primary border plus a slight scale-up; Select
/// (InkWell activation via D-pad Enter / remote OK) fires [onTap].
class _TvTile extends StatefulWidget {
  const _TvTile(this.track, {required this.onTap, this.autofocus = false});

  final Track track;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  State<_TvTile> createState() => _TvTileState();
}

class _TvTileState extends State<_TvTile> {
  final _node = FocusNode();
  bool _focused = false;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final track = widget.track;
    return InkWell(
      focusNode: _node,
      autofocus: widget.autofocus,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(16),
      child: AnimatedScale(
        scale: _focused ? 1.05 : 1,
        duration: const Duration(milliseconds: 140),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _focused ? scheme.primary : Colors.transparent,
              width: 3,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Column(
              children: [
                Expanded(child: _TvArt(track)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        track.album.isNotEmpty
                            ? '${track.artist} · ${track.album}'
                            : track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Track artwork for device files (via the [artwork] provider; on TV
/// the sonata/library channel is unregistered in v1, so this resolves
/// to the placeholder) and https art for streams, else a placeholder.
class _TvArt extends ConsumerWidget {
  const _TvArt(this.track);

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final fallback = Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.music_note, size: 72, color: scheme.onSurfaceVariant),
    );
    Widget image = fallback;
    if (track.source == Source.device) {
      // TV art is large on screen; the provider LRU buckets by size.
      final bytes = ref.watch(artwork((track.id, 480))).value;
      if (bytes != null) {
        image = Image.memory(
          bytes,
          fit: BoxFit.cover,
          cacheWidth: 480,
          errorBuilder: (_, _, _) => fallback,
        );
      }
    } else if (track.art.startsWith('https://')) {
      image = Image.network(
        track.art,
        fit: BoxFit.cover,
        cacheWidth: 480,
        errorBuilder: (_, _, _) => fallback,
        frameBuilder: (_, child, frame, _) => frame == null ? fallback : child,
      );
    }
    return SizedBox.expand(child: image);
  }
}

/// Minimal now-playing screen: big art, title/artist/album, progress
/// line and prev / play-pause / next controls. Play-pause takes initial
/// focus; Back (remote) returns to the grid with tile focus restored.
class NowPlayingTv extends ConsumerWidget {
  const NowPlayingTv({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playback);
    final player = ref.watch(conductor);
    final track = player.current;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: const Text('Now playing', style: TextStyle(fontSize: 28)),
      ),
      body: track == null
          ? const _TvMessage('Nothing is playing.')
          : Padding(
              padding: const EdgeInsets.all(48),
              child: Column(
                children: [
                  SizedBox.square(
                    dimension: 360,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: _TvArt(track),
                    ),
                  ),
                  const SizedBox(height: 32),
                  Text(
                    track.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 44,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    track.artist,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 30, color: scheme.onSurface),
                  ),
                  if (track.album.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      track.album,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 24,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (player.failed) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Unable to play this track.',
                      style: TextStyle(fontSize: 24, color: scheme.error),
                    ),
                  ],
                  const Spacer(),
                  StreamBuilder<Duration>(
                    stream: player.engine.positionStream,
                    initialData: player.engine.position,
                    builder: (context, snapshot) {
                      final position = snapshot.data ?? Duration.zero;
                      final duration =
                          player.engine.duration ??
                          (track.ms > 0
                              ? Duration(milliseconds: track.ms)
                              : null);
                      final ms = duration?.inMilliseconds ?? 0;
                      return Column(
                        children: [
                          LinearProgressIndicator(
                            value: ms > 0
                                ? (position.inMilliseconds / ms).clamp(0.0, 1.0)
                                : null,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            tvProgressLabel(position, duration),
                            style: const TextStyle(fontSize: 22),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        iconSize: 56,
                        padding: const EdgeInsets.all(20),
                        tooltip: 'Previous',
                        onPressed: () => unawaited(player.fadePrevious()),
                        icon: const Icon(Icons.skip_previous),
                      ),
                      const SizedBox(width: 24),
                      IconButton(
                        autofocus: true,
                        iconSize: 72,
                        padding: const EdgeInsets.all(24),
                        tooltip: player.engine.playing ? 'Pause' : 'Play',
                        onPressed: () {
                          if (player.engine.playing) {
                            unawaited(player.pause());
                          } else {
                            unawaited(player.play());
                          }
                        },
                        icon: Icon(
                          player.engine.playing
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_filled,
                        ),
                      ),
                      const SizedBox(width: 24),
                      IconButton(
                        iconSize: 56,
                        padding: const EdgeInsets.all(20),
                        tooltip: 'Next',
                        onPressed: () => unawaited(player.fadeNext()),
                        icon: const Icon(Icons.skip_next),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
