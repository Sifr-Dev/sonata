import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/conductor.dart';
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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Noto',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  final db = await Library.open();
  final prefs = await SharedPreferences.getInstance();
  final player = await AudioService.init(
    builder: () => Conductor(db, prefs),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'app.sifrmusic.sonata.playback',
      androidNotificationChannelName: 'Sonata',
      androidNotificationOngoing: true,
    ),
  );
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
      child: const Sonata(),
    ),
  );
}

String? guard(bool ready, String path) => !ready && path != '/welcome'
    ? '/welcome'
    : ready && path == '/welcome'
    ? '/'
    : null;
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
        builder: (_, s) => Discover(initial: s.extra as String?),
      ),
      GoRoute(
        path: '/recording',
        builder: (_, s) =>
            s.extra is Track ? Recording(s.extra as Track) : const Discover(),
      ),
      GoRoute(
        path: '/shelf',
        builder: (_, s) =>
            s.extra is Shelf ? ShelfView(s.extra as Shelf) : const MyMusic(),
      ),
      GoRoute(path: '/player', builder: (_, _) => const Player()),
      GoRoute(path: '/sound', builder: (_, _) => const Sound()),
      GoRoute(
        path: '/lyrics',
        builder: (_, s) =>
            s.extra is Track ? Lyrics(s.extra as Track) : const Player(),
      ),
      GoRoute(path: '/queue', builder: (_, _) => const QueueView()),
      GoRoute(path: '/stats', builder: (_, _) => const Statistics()),
      GoRoute(path: '/settings', builder: (_, _) => const PreferencesView()),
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
    return MaterialApp.router(
      title: 'Sonata',
      debugShowCheckedModeBanner: false,
      theme: theme(false),
      darkTheme: theme(true, black: p.black),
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
