/// Sonata TV bootstrap and UI (Android TV / Leanback).
///
/// Entrypoint mechanism (proven on-device in the prior app):
/// `TvActivity` extends `AudioServiceActivity` and overrides ONLY
/// `getInitialRoute()` → `"/tv"`. audio_service rejects any engine
/// other than the shared cached engine, so the TV activity must NOT
/// supply its own engine (`provideFlutterEngine`) — instead the shared
/// engine boots `main()`, whose first check after binding init is
/// `defaultRouteName == '/tv'` → [runTvApp]. Cold launch from the TV
/// launcher therefore lands here; if the process is already alive,
/// switching activities attaches the existing engine (documented
/// audio_service v1 limitation: the new activity shows whatever route
/// the running engine is already on).
///
/// Bootstrap parity with `lib/main.dart`: same order (binding →
/// database → prefs → Dio/YouTube/engine → Drift repositories →
/// [Conductor] via `AudioService.init` on Android with the same
/// notification channel config → [Conductor.restore] → `ProviderScope`
/// overrides). One deliberate difference: `main()` currently does not
/// call `conductor.restore()`; TV does (paused session restore), per
/// the wave-9 spec.
///
/// Dispatch placement matters: `main()` checks the route BEFORE opening
/// the database/prefs, so on the TV path this file is the sole opener
/// (opening the same Drift/SQLite files twice in one process can
/// conflict).
///
/// Navigation model (v1): a D-pad-first album grid ([TvHome]); Select /
/// Enter on a tile starts the album via `Conductor.start(album, 0)` and
/// pushes [NowPlayingTv]; Back pops. English/Arabic: the settings
/// locale is honored for the few chrome strings (heading, empty state,
/// now-playing title); track metadata is shown as stored.
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/conductor.dart';
import 'audio/just_audio_engine.dart';
import 'core/providers.dart';
import 'data/db/app_db.dart';
import 'data/db/repositories.dart';
import 'data/youtube/youtube_client.dart';
import 'domain/track.dart';
import 'ui/widgets/cover.dart';

/// The initial route `TvActivity` hands to the shared engine.
const String kTvInitialRoute = '/tv';

// ---------------------------------------------------------------------------
// Pure helpers (unit-tested in test/wave9_tv_test.dart)
// ---------------------------------------------------------------------------

/// TV album group: display [name]/[artist] plus tracks in playback
/// order. [coverTrack] is the first track (its artwork tiles the card).
class TvAlbum {
  const TvAlbum({
    required this.name,
    required this.artist,
    required this.tracks,
  });

  final String name;
  final String artist;
  final List<Track> tracks;

  Track get coverTrack => tracks.first;

  @override
  String toString() => 'TvAlbum("$name" — $artist, ${tracks.length} tracks)';
}

/// Grid column count for a TV surface [width] logical px (pure):
/// <720 → 2, <1100 → 3, <1600 → 4, otherwise 5. Non-finite/non-positive
/// widths fall back to 3.
int tvGridColumnsForWidth(double width) {
  if (!width.isFinite || width <= 0) return 3;
  if (width < 720) return 2;
  if (width < 1100) return 3;
  if (width < 1600) return 4;
  return 5;
}

String _tvGroupKey(Track track) {
  final album = track.album.trim().toLowerCase();
  if (album.isNotEmpty) return 'album:$album';
  final artist = track.artist.trim().toLowerCase();
  if (artist.isNotEmpty) return 'artist:$artist';
  return 'unknown';
}

int _tvDiscOf(Track track) => track.disc <= 0 ? 1 : track.disc;
int _tvNumberOf(Track track) => track.number <= 0 ? 1 << 30 : track.number;

/// Groups [tracks] by album for the TV grid (pure).
///
/// Key: lower-cased trimmed album; tracks without an album group by
/// artist, then into one "unknown" bucket. Group order is first
/// appearance in [tracks]. Within a group, tracks sort by disc
/// (unknown disc = 1), then track number (unknown sorts last), then
/// title. The cover track is the first track after sorting.
List<TvAlbum> groupTracksByAlbumForTv(List<Track> tracks) {
  final order = <String>[];
  final byKey = <String, List<Track>>{};
  for (final track in tracks) {
    final key = _tvGroupKey(track);
    final group = byKey.putIfAbsent(key, () {
      order.add(key);
      return <Track>[];
    });
    group.add(track);
  }
  return [for (final key in order) _tvAlbumFrom(key, byKey[key]!)];
}

TvAlbum _tvAlbumFrom(String key, List<Track> group) {
  final sorted = [...group]
    ..sort((a, b) {
      var result = _tvDiscOf(a).compareTo(_tvDiscOf(b));
      if (result != 0) return result;
      result = _tvNumberOf(a).compareTo(_tvNumberOf(b));
      if (result != 0) return result;
      return a.title.trim().toLowerCase().compareTo(
        b.title.trim().toLowerCase(),
      );
    });
  final albumName = sorted.first.album.trim();
  final name = albumName.isNotEmpty ? albumName : 'Unknown album';
  var artist = '';
  for (final track in sorted) {
    if (track.albumArtist.trim().isNotEmpty) {
      artist = track.albumArtist.trim();
      break;
    }
    if (artist.isEmpty && track.artist.trim().isNotEmpty) {
      artist = track.artist.trim();
    }
  }
  if (artist.isEmpty && key.startsWith('artist:')) {
    artist = sorted.first.artist.trim();
  }
  if (artist.isEmpty) artist = 'Unknown artist';
  return TvAlbum(name: name, artist: artist, tracks: sorted);
}

/// Progress fraction 0..1 for ([position], [total]) (pure): 0 when the
/// total is unknown/zero; negative positions clamp to 0 and positions
/// past the end clamp to 1.
double tvProgressFraction(Duration position, Duration? total) {
  if (total == null || total <= Duration.zero) return 0;
  final fraction = position.inMilliseconds / total.inMilliseconds;
  if (!fraction.isFinite) return 0;
  return fraction.clamp(0.0, 1.0).toDouble();
}

/// `"1:23 / 3:45"` label for ([position], [total]) (pure): unknown/zero
/// totals render as `--:--`; negative positions clamp to zero.
String tvProgressLabel(Duration position, Duration? total) {
  final clamped = position < Duration.zero ? Duration.zero : position;
  final totalLabel = (total == null || total <= Duration.zero)
      ? '--:--'
      : clock(total);
  return '${clock(clamped)} / $totalLabel';
}

// ---------------------------------------------------------------------------
// Bootstrap (mirrors lib/main.dart)
// ---------------------------------------------------------------------------

/// Album groups for the TV home grid, from the track repository.
final tvAlbumsProvider = FutureProvider<List<TvAlbum>>((ref) async {
  final tracks = await ref.read(trackRepositoryProvider).available();
  return groupTracksByAlbumForTv(tracks);
});

void _ensureTvBinding() {
  // main() calls ensureInitialized() before the /tv dispatch, so the
  // binding normally exists already; only initialize when missing
  // (runTvApp may also be the very first entry in tests/tooling).
  try {
    WidgetsBinding.instance;
  } catch (_) {
    WidgetsFlutterBinding.ensureInitialized();
  }
}

/// TV entrypoint: full bootstrap (sole DB/prefs opener on the TV path),
/// then [TvApp]. See the file header for the shared-engine mechanism.
Future<void> runTvApp() async {
  _ensureTvBinding();

  final database = AppDatabase();
  final prefs = await SharedPreferences.getInstance();

  final http = Dio();
  final youtube = YoutubeClient(http);
  final engine = JustAudioEngine();

  final tracks = DriftTrackRepository(database);
  final playlists = DriftPlaylistRepository(database);
  final listens = DriftListenRepository(database);
  final lyrics = DriftLyricsRepository(database);
  final bookmarks = DriftBookmarkRepository(database);
  final transitions = DriftTransitionRepository(database);

  Conductor makeConductor() => Conductor(
    tracksRepo: tracks,
    playlists: playlists,
    listens: listens,
    lyrics: lyrics,
    bookmarks: bookmarks,
    transitions: transitions,
    prefs: prefs,
    engine: engine,
    youtube: youtube,
    http: http,
    artworkBytes: const MethodChannelArtworkSource().artwork,
  );

  final Conductor conductor;
  if (defaultTargetPlatform == TargetPlatform.android) {
    conductor = await AudioService.init<Conductor>(
      builder: makeConductor,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'app.sifrmusic.sonata.playback',
        androidNotificationChannelName: 'Sonata',
        androidNotificationOngoing: true,
      ),
    );
  } else {
    conductor = makeConductor();
  }

  // Restore the persisted session queue paused (main() does not do
  // this today — see the file header).
  await conductor.restore();

  final overrides = [
    appDatabaseProvider.overrideWithValue(database),
    prefsProvider.overrideWithValue(prefs),
    conductorProvider.overrideWithValue(conductor),
  ];

  // Warm the library: the collection build performs the MediaStore
  // scan (with the media-permission prompt). The TV home grid reads
  // the track repository directly and has no other scan trigger, so
  // a TV-only install would otherwise stay empty forever.
  final warm = ProviderContainer(overrides: overrides);
  try {
    await warm.read(collectionProvider.future);
  } catch (_) {
    // Empty/error states on the home grid explain from here.
  }
  warm.dispose();

  runApp(ProviderScope(overrides: overrides, child: const TvApp()));
}

// ---------------------------------------------------------------------------
// App root + screens
// ---------------------------------------------------------------------------

/// TV root: same theme/locale wiring as `SonataApp`, home is [TvHome].
class TvApp extends ConsumerWidget {
  const TvApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    return MaterialApp(
      title: 'Sonata TV',
      debugShowCheckedModeBanner: false,
      theme: ref.watch(lightThemeProvider),
      darkTheme: ref.watch(darkThemeProvider),
      themeMode: ref.watch(themeModeProvider),
      locale: settings.locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const TvHome(),
    );
  }
}

bool _isArabic(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'ar';

/// TV home: D-pad album grid. The first tile autofocuses on load;
/// Select/Enter starts the album and pushes [NowPlayingTv].
class TvHome extends ConsumerWidget {
  const TvHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final ar = _isArabic(context);
    final albums = ref.watch(tvAlbumsProvider);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(48, 32, 48, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Sonata',
                style: theme.textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                ar ? 'الألبومات' : 'Albums',
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              Expanded(
                child: albums.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (_, _) => Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          ar
                              ? 'تعذّر تحميل مكتبتك.'
                              : 'Could not load your library.',
                          style: theme.textTheme.titleLarge,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          autofocus: true,
                          onPressed: () => ref.invalidate(tvAlbumsProvider),
                          child: Text(ar ? 'إعادة المحاولة' : 'Retry'),
                        ),
                      ],
                    ),
                  ),
                  data: (items) => items.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.music_note_rounded,
                                size: 96,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                ar
                                    ? 'لا توجد موسيقى بعد. شغّل Sonata على هاتفك لمسح مكتبتك.'
                                    : 'No music yet. Open Sonata on your phone to scan your library.',
                                style: theme.textTheme.titleLarge,
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        )
                      : _TvAlbumGrid(albums: items),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvAlbumGrid extends ConsumerWidget {
  const _TvAlbumGrid({required this.albums});

  final List<TvAlbum> albums;

  Future<void> _playAlbum(
    BuildContext context,
    WidgetRef ref,
    TvAlbum album,
  ) async {
    await ref.read(conductorProvider).start(album.tracks, 0);
    if (!context.mounted) return;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const NowPlayingTv()));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    return FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(),
      child: GridView.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: tvGridColumnsForWidth(width),
          crossAxisSpacing: 24,
          mainAxisSpacing: 24,
          childAspectRatio: 1.05,
        ),
        itemCount: albums.length,
        itemBuilder: (context, index) {
          final album = albums[index];
          return _TvAlbumTile(
            album: album,
            autofocus: index == 0,
            onSelect: () => unawaited(_playAlbum(context, ref, album)),
          );
        },
      ),
    );
  }
}

class _TvAlbumTile extends StatefulWidget {
  const _TvAlbumTile({
    required this.album,
    required this.autofocus,
    required this.onSelect,
  });

  final TvAlbum album;
  final bool autofocus;
  final VoidCallback onSelect;

  @override
  State<_TvAlbumTile> createState() => _TvAlbumTileState();
}

class _TvAlbumTileState extends State<_TvAlbumTile> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus != _focused && mounted) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      widget.onSelect();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final album = widget.album;
    return Focus(
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      onKeyEvent: _onKeyEvent,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onSelect,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _focused ? theme.colorScheme.primary : Colors.transparent,
              width: 3,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: _TvArtwork(track: album.coverTrack),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                album.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                album.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                '${album.tracks.length}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Filling artwork for [track] (network URL or device bytes via
/// `artworkProvider`); a placeheld note tile when unavailable. Mirrors
/// `Cover` in ui/widgets/cover.dart but fills its box (16:9 cards,
/// large now-playing art) instead of forcing a square.
class _TvArtwork extends ConsumerWidget {
  const _TvArtwork({required this.track});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    Widget placeholder() => Container(
      color: theme.colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        color: theme.colorScheme.onSurfaceVariant,
        size: 64,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 320.0;
        final bucket = bucketForWidth(
          width,
          MediaQuery.devicePixelRatioOf(context),
        );
        final Widget image;
        if (trackArtIsNetwork(track)) {
          image = Image.network(
            track.art,
            fit: BoxFit.cover,
            cacheWidth: bucket,
            errorBuilder: (_, _, _) => placeholder(),
            frameBuilder: (_, child, frame, _) =>
                frame == null ? placeholder() : child,
          );
        } else {
          final bytes = ref
              .watch(artworkProvider((id: track.id, bucket: bucket)))
              .value;
          image = bytes == null
              ? placeholder()
              : Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  cacheWidth: bucket,
                  errorBuilder: (_, _, _) => placeholder(),
                );
        }
        return SizedBox.expand(child: image);
      },
    );
  }
}

/// TV now-playing: large art, 28sp+ title/artist, position progress,
/// prev/play-pause/next focusable transport. Back pops (Android back
/// and the leading button both pop the route).
class NowPlayingTv extends ConsumerWidget {
  const NowPlayingTv({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final ar = _isArabic(context);
    // Rebuild on conductor revisions (track changes, play/pause …).
    ref.watch(playbackProvider);
    final conductor = ref.read(conductorProvider);
    final current = conductor.current;

    if (current == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(ar ? 'يُشغّل الآن' : 'Now playing'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        body: Center(
          child: Text(
            ar ? 'لا شيء يُشغّل الآن.' : 'Nothing playing.',
            style: theme.textTheme.titleLarge,
          ),
        ),
      );
    }

    final total =
        conductor.engine.duration ??
        (current.ms > 0 ? Duration(milliseconds: current.ms) : null);
    final isPlaying = conductor.playing;

    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'يُشغّل الآن' : 'Now playing'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(48, 16, 48, 32),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 5,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: _TvArtwork(track: current),
                ),
              ),
              const SizedBox(width: 48),
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      current.title.isNotEmpty ? current.title : current.id,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineLarge?.copyWith(
                        fontSize: 40,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      current.artist.isNotEmpty
                          ? current.artist
                          : (ar ? 'فنان غير معروف' : 'Unknown artist'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontSize: 28,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 32),
                    StreamBuilder<Duration>(
                      stream: conductor.positionStream,
                      initialData: conductor.engine.position,
                      builder: (context, snapshot) {
                        final position = snapshot.data ?? Duration.zero;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            LinearProgressIndicator(
                              value: tvProgressFraction(position, total),
                              minHeight: 8,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              tvProgressLabel(position, total),
                              style: theme.textTheme.titleMedium,
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 32),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          iconSize: 56,
                          tooltip: ar ? 'السابق' : 'Previous',
                          icon: const Icon(Icons.skip_previous_rounded),
                          onPressed: () =>
                              unawaited(conductor.skipToPrevious()),
                        ),
                        const SizedBox(width: 24),
                        IconButton(
                          iconSize: 72,
                          autofocus: true,
                          tooltip: isPlaying
                              ? (ar ? 'إيقاف مؤقت' : 'Pause')
                              : (ar ? 'تشغيل' : 'Play'),
                          icon: Icon(
                            isPlaying
                                ? Icons.pause_circle_filled_rounded
                                : Icons.play_circle_filled_rounded,
                          ),
                          onPressed: () => unawaited(
                            isPlaying ? conductor.pause() : conductor.play(),
                          ),
                        ),
                        const SizedBox(width: 24),
                        IconButton(
                          iconSize: 56,
                          tooltip: ar ? 'التالي' : 'Next',
                          icon: const Icon(Icons.skip_next_rounded),
                          onPressed: () => unawaited(conductor.skipToNext()),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
