// TvActivity boots tvMain (defined below in this root library, so the
// entrypoint resolves in both debug kernel and release AOT snapshots).

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show
        LicenseRegistry,
        LicenseEntryWithLineBreaks,
        debugPrint,
        defaultTargetPlatform,
        TargetPlatform,
        kReleaseMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'audio/conductor.dart';
import 'data/db/app_db.dart' hide Lyrics;
import 'data/db/importer.dart';
import 'data/db/migration_gate.dart';
import 'data/db/reconcile.dart';
import 'data/db/repositories.dart';
import 'data/library.dart';
import 'domain/track.dart';
import 'state.dart';
import 'ui/browse.dart';
import 'ui/library.dart';
import 'ui/music.dart';
import 'ui/player.dart';
import 'ui/style.dart';
import 'ui/welcome.dart';
import 'ui/studio.dart';
import 'ui/settings.dart';
import 'tv_main.dart' show runTvApp;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Cold launch via TvActivity (shared audio_service engine, initial
  // route "/tv"): run the TV shell instead of the phone shell.
  if (WidgetsBinding.instance.platformDispatcher.defaultRouteName == '/tv') {
    await runTvApp();
    return;
  }
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Noto',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  final db = await Library.open();
  final prefs = await SharedPreferences.getInstance();
  // Wave 5 dual-write prep: open Drift, run the one-time sqflite ->
  // Drift import gate (before any repository writes, per its
  // contract), then attach the repositories to Library so every
  // sqflite write mirrors to Drift from now on. Wave 6 flips reads to
  // Drift (in state.dart), guarded by the reconciliation pass below.
  // Any Drift failure falls back to sqflite-only: startup must never
  // fail on Drift.
  TrackRepository? driftTracks;
  PlaylistRepository? driftPlaylists;
  ListenRepository? driftListens;
  LyricsRepository? driftLyrics;
  BookmarkRepository? driftBookmarks;
  AppDatabase? driftDb;
  try {
    final database = AppDatabase();
    driftDb = database;
    final tracksRepo = DriftTrackRepository(database);
    final playlistsRepo = DriftPlaylistRepository(database);
    final listensRepo = DriftListenRepository(database);
    final lyricsRepo = DriftLyricsRepository(database);
    final bookmarksRepo = DriftBookmarkRepository(database);
    // Same file Library.open() uses (see Library.open path). A second,
    // non-singleInstance connection: each consumer closes the legacy
    // handle it opens, and that must not close Library's.
    Future<Database> openLegacy() async => openDatabase(
      p.join(await getDatabasesPath(), 'sonata.db'),
      version: 2,
      singleInstance: false,
    );
    await ensureImported(
      openLegacy: openLegacy,
      db: database,
      isDone: () async => prefs.getBool('drift.imported.v1') ?? false,
      markDone: () async {
        await prefs.setBool('drift.imported.v1', true);
      },
    );
    // Wave 6 reconciliation: dual-writes are unawaited, so a process
    // that died mid-mirror can leave Drift behind sqflite. Compare
    // available-track and distinct-listens counts; if Drift is behind,
    // re-run the idempotent importer once and re-verify (a still-behind
    // result throws into the catch below: sqflite-only mode, repo
    // providers stay null, startup continues). Runs before attachDrift
    // so no mirror can race the re-import.
    await reconcileDrift(
      readCounts: () async => reconcileCounts(
        sqTracks: (await db.device()).length,
        driftTracks: (await tracksRepo.available()).length,
        sqListens: (await db.history(0)).length,
        driftListens: (await listensRepo.aggregates()).length,
      ),
      reimport: () async {
        final legacy = await openLegacy();
        try {
          await importFromSqflite(oldDb: legacy, db: database);
        } finally {
          try {
            await legacy.close();
          } catch (_) {
            // Best-effort: a close failure must not mask the re-import.
          }
        }
      },
    );
    db.attachDrift(
      tracks: tracksRepo,
      playlists: playlistsRepo,
      listens: listensRepo,
      lyrics: lyricsRepo,
      bookmarks: bookmarksRepo,
    );
    driftTracks = tracksRepo;
    driftPlaylists = playlistsRepo;
    driftListens = listensRepo;
    driftLyrics = lyricsRepo;
    driftBookmarks = bookmarksRepo;
  } catch (e) {
    if (!kReleaseMode) {
      debugPrint('Drift migration/attach failed, sqflite-only: $e');
    }
    driftTracks = null;
    driftPlaylists = null;
    driftListens = null;
    driftLyrics = null;
    driftBookmarks = null;
    final failedDb = driftDb;
    driftDb = null;
    if (failedDb != null) {
      try {
        await failedDb.close();
      } catch (_) {
        // Best-effort cleanup; startup continues sqflite-only either way.
      }
    }
  }
  final target = defaultTargetPlatform;
  final useMediaSession =
      target == TargetPlatform.android || target == TargetPlatform.iOS;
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
        // Null (Drift unavailable) keeps the providers' null defaults.
        if (driftTracks != null) trackRepository.overrideWithValue(driftTracks),
        if (driftPlaylists != null)
          playlistRepository.overrideWithValue(driftPlaylists),
        if (driftListens != null)
          listenRepository.overrideWithValue(driftListens),
        if (driftLyrics != null)
          lyricsRepository.overrideWithValue(driftLyrics),
        if (driftBookmarks != null)
          bookmarkRepository.overrideWithValue(driftBookmarks),
      ],
      child: const Sonata(),
    ),
  );
}

String? guard(bool ready, String path) => !ready && path != '/welcome'
    ? '/welcome'
    : ready && path == '/welcome'
    ? '/'
    : null;

/// Brand motion (sifr tokens): fade with a short rise for pushed screens.
CustomTransitionPage<void> _fade(GoRouterState s, Widget child) =>
    CustomTransitionPage<void>(
      key: s.pageKey,
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      child: child,
      transitionsBuilder: (c, anim, _, ch) {
        final curved = CurvedAnimation(parent: anim, curve: sifrEaseOut);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.035),
              end: Offset.zero,
            ).animate(curved),
            child: ch,
          ),
        );
      },
    );

/// The player rises from the mini-player like a lifted curtain.
CustomTransitionPage<void> _rise(GoRouterState s, Widget child) =>
    CustomTransitionPage<void>(
      key: s.pageKey,
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      child: child,
      transitionsBuilder: (c, anim, _, ch) {
        final curved = CurvedAnimation(parent: anim, curve: sifrEaseOut);
        return FadeTransition(
          opacity: Tween<double>(begin: 0.4, end: 1).animate(curved),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(curved),
            child: ch,
          ),
        );
      },
    );
final routerProvider = Provider((ref) {
  final ready = ValueNotifier(ref.read(settings).name.isNotEmpty);
  ref.listen(settings, (_, v) => ready.value = v.name.isNotEmpty);
  final router = GoRouter(
    refreshListenable: ready,
    redirect: (_, s) => guard(ready.value, s.matchedLocation),
    routes: [
      GoRoute(path: '/welcome', builder: (_, _) => const Welcome()),
      StatefulShellRoute.indexedStack(
        builder: (_, _, nav) => _Shell(nav),
        branches: [
          for (final (path, screen) in <(String, Widget)>[
            ('/', const Home()),
            ('/library', const MyMusic()),
            ('/discover', const Discover()),
            ('/studio', const Studio()),
          ])
            StatefulShellBranch(
              routes: [GoRoute(path: path, builder: (_, _) => screen)],
            ),
        ],
      ),
      GoRoute(
        path: '/edition',
        pageBuilder: (_, s) => _fade(s, Discover(initial: s.extra as String?)),
      ),
      GoRoute(
        path: '/recording',
        pageBuilder: (_, s) => _fade(
          s,
          s.extra is Track ? Recording(s.extra as Track) : const Discover(),
        ),
      ),
      GoRoute(
        path: '/shelf',
        pageBuilder: (_, s) => _fade(
          s,
          s.extra is Shelf ? ShelfView(s.extra as Shelf) : const MyMusic(),
        ),
      ),
      GoRoute(path: '/player', pageBuilder: (_, s) => _rise(s, const Player())),
      GoRoute(path: '/sound', pageBuilder: (_, s) => _fade(s, const Sound())),
      GoRoute(
        path: '/lyrics',
        pageBuilder: (_, s) => _fade(
          s,
          s.extra is Track ? Lyrics(s.extra as Track) : const Player(),
        ),
      ),
      GoRoute(
        path: '/queue',
        pageBuilder: (_, s) => _fade(s, const QueueView()),
      ),
      GoRoute(
        path: '/watch',
        pageBuilder: (_, s) => _fade(
          s,
          s.extra is Track ? Watch(s.extra as Track) : const Player(),
        ),
      ),
      GoRoute(
        path: '/stats',
        pageBuilder: (_, s) => _fade(s, const Statistics()),
      ),
      GoRoute(
        path: '/settings',
        pageBuilder: (_, s) => _fade(s, const PreferencesView()),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  ref.onDispose(ready.dispose);
  return router;
});

class Sonata extends ConsumerWidget {
  const Sonata({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = ref.watch(settings);
    final seed = p.dynamicColor ? ref.watch(artworkAccent).value : null;
    return MaterialApp.router(
      title: 'Sonata',
      debugShowCheckedModeBanner: false,
      theme: theme(
        false,
        seed: seed,
        variant: dynamicVariantForName(p.profile.variant),
        contrastLevel: p.profile.contrastLevel,
      ),
      darkTheme: theme(
        true,
        black: p.black,
        seed: seed,
        variant: dynamicVariantForName(p.profile.variant),
        contrastLevel: p.profile.contrastLevel,
      ),
      themeMode: p.theme,
      locale: p.locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
    );
  }
}

class _Shell extends ConsumerStatefulWidget {
  const _Shell(this.nav);
  final StatefulNavigationShell nav;
  @override
  ConsumerState<_Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<_Shell> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await ref.read(collection.future);
      } catch (_) {
        return;
      }
      if (mounted) ref.read(collection.notifier).scan(prompt: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final nav = widget.nav;
    return Scaffold(
      body: nav,
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Mini(),
          NavigationBar(
            selectedIndex: nav.currentIndex,
            onDestinationSelected: (i) {
              if (i == 0) ref.invalidate(history(0));
              nav.goBranch(i);
            },
            destinations: [
              for (final (icon, label) in [
                (Icons.home_outlined, context.tr('Home', 'الرئيسية')),
                (
                  Icons.library_music_outlined,
                  context.tr('Library', 'المكتبة'),
                ),
                (Icons.explore_outlined, context.tr('Discover', 'اكتشف')),
                (Icons.piano_outlined, context.tr('Studio', 'الاستوديو')),
              ])
                NavigationDestination(icon: Icon(icon), label: label),
            ],
          ),
        ],
      ),
    );
  }
}
