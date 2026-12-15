/// Sonata application shell: adaptive navigation, placeholder routes,
/// onboarding guard, and the [SonataApp] root widget.
///
/// Destinations: Home `/`, Library `/library`, Discover `/discover`,
/// Studio `/studio`, Settings `/settings` (a [StatefulShellRoute], so
/// each branch keeps its own navigator/scroll state). Full-screen
/// routes outside the shell: `/welcome` (onboarding guard target),
/// `/player`, `/queue`, `/lyrics`, `/shelf/:name`; their bodies are
/// minimal placeholders in this file — the owning UI agents replace
/// the imports next wave (see the TODO markers on each placeholder).
///
/// TV (`/tv` dispatch, `lib/tv_main.dart`) is out of scope this wave:
/// no tv entrypoint exists in the new tree, so there is deliberately
/// no TV route dispatch here.
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../domain/track.dart';
import '../discover/discover_screen.dart';
import '../home/home_screen.dart';
import '../library/library_screen.dart';
import '../player/lyrics_view.dart';
import '../player/player_screen.dart';
import '../player/queue_view.dart';
import '../settings/settings_screen.dart';
import '../studio/studio_screen.dart';
import '../widgets/track_tile.dart';

/// Builder for the mini-player slot rendered above the bottom
/// navigation (phone) / below the content (rail layouts).
///
/// TODO(player agent, next wave): replace the placeholder used by
/// [AppShell] with the real `MiniPlayer` widget import and adapt this
/// typedef if the player needs richer input.
typedef MiniPlayerSlotBuilder = Widget Function(BuildContext context);

/// Placeholder mini-player slot: renders nothing until the player
/// agent lands the real mini player above the navigation bar.
class MiniPlayerPlaceholder extends StatelessWidget {
  const MiniPlayerPlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// The mini-player slot currently shown by [AppShell].
const MiniPlayerSlotBuilder miniPlayerSlot = _defaultMiniPlayerSlot;

Widget _defaultMiniPlayerSlot(BuildContext context) => const MiniPlayer();

const List<({IconData icon, IconData selectedIcon, String label})>
_kDestinations = [
  (icon: Icons.home_outlined, selectedIcon: Icons.home, label: 'Home'),
  (
    icon: Icons.library_music_outlined,
    selectedIcon: Icons.library_music,
    label: 'Library',
  ),
  (
    icon: Icons.explore_outlined,
    selectedIcon: Icons.explore,
    label: 'Discover',
  ),
  (
    icon: Icons.auto_awesome_outlined,
    selectedIcon: Icons.auto_awesome,
    label: 'Studio',
  ),
  (
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    label: 'Settings',
  ),
];

/// One-handed thumb navigation deck: a row of large labeled
/// destinations (68dp + safe area) with an M3-style active pill.
/// Replaces the stock [NavigationBar] on phones so the
/// miniplayer + destinations form one continuous bottom control
/// surface inside the thumb arc.
class ThumbNavBar extends StatelessWidget {
  const ThumbNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<({IconData icon, IconData selectedIcon, String label})>
  destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 68,
          child: Row(
            children: [
              for (var i = 0; i < destinations.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == selectedIndex,
                    label: destinations[i].label,
                    child: InkWell(
                      onTap: () => onDestinationSelected(i),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: i == selectedIndex
                                  ? scheme.secondaryContainer
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Icon(
                              i == selectedIndex
                                  ? destinations[i].selectedIcon
                                  : destinations[i].icon,
                              size: 24,
                              color: i == selectedIndex
                                  ? scheme.onSecondaryContainer
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            destinations[i].label,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: i == selectedIndex
                                      ? scheme.onSurface
                                      : scheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Adaptive shell: [NavigationRail] at ≥840dp width, [ThumbNavBar]
/// below that, with the mini-player slot above the bar on phones.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell, this.slot});

  final StatefulNavigationShell navigationShell;

  /// Mini-player slot builder; defaults to [miniPlayerSlot].
  final MiniPlayerSlotBuilder? slot;

  void _goBranch(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final useRail = width >= 840;
    final slotBuilder = slot ?? miniPlayerSlot;
    final currentIndex = navigationShell.currentIndex;

    if (useRail) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              // Extended (labelled) rail on very wide windows.
              extended: width >= 1200,
              labelType: width >= 1200
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              selectedIndex: currentIndex,
              onDestinationSelected: _goBranch,
              destinations: [
                for (final d in _kDestinations)
                  NavigationRailDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: Text(d.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  Expanded(child: navigationShell),
                  slotBuilder(context),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: Column(
        children: [
          Expanded(child: navigationShell),
          slotBuilder(context),
        ],
      ),
      // Super-Namida one-handed deck: 68dp thumb targets with M3
      // pill indicators, directly under the miniplayer so the
      // whole control surface lives in the bottom thumb arc.
      bottomNavigationBar: ThumbNavBar(
        destinations: _kDestinations,
        selectedIndex: currentIndex,
        onDestinationSelected: _goBranch,
      ),
    );
  }
}

/// Minimal placeholder body for not-yet-landed screens.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({super.key, required this.title, this.message});

  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            message ?? '$title — coming soon.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      ),
    );
  }
}

// Placeholder screens. Each body is replaced by its owning agent next
// wave; keep the route paths stable (see file header).

// TODO(home agent): replace with the real Home screen import.
class HomePlaceholder extends StatelessWidget {
  const HomePlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(title: 'Home');
}

// TODO(library agent): replace with the real Library screen import.
class LibraryPlaceholder extends StatelessWidget {
  const LibraryPlaceholder({super.key});

  @override
  Widget build(BuildContext context) =>
      const PlaceholderScreen(title: 'Library');
}

// TODO(discover agent): replace with the real Discover screen import.
class DiscoverPlaceholder extends StatelessWidget {
  const DiscoverPlaceholder({super.key});

  @override
  Widget build(BuildContext context) =>
      const PlaceholderScreen(title: 'Discover');
}

// TODO(studio/agent agent): replace with the real Studio screen import.
class StudioPlaceholder extends StatelessWidget {
  const StudioPlaceholder({super.key});

  @override
  Widget build(BuildContext context) =>
      const PlaceholderScreen(title: 'Studio');
}

// The real Settings screen (lib/ui/settings/settings_screen.dart)
// replaced this placeholder; the class is kept unused for any
// external references.
class SettingsPlaceholder extends StatelessWidget {
  const SettingsPlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const SettingsScreen();
}

// TODO(player agent): replace with the real Player screen import.
class PlayerPlaceholder extends StatelessWidget {
  const PlayerPlaceholder({super.key});

  @override
  Widget build(BuildContext context) =>
      const PlaceholderScreen(title: 'Player');
}

// TODO(queue agent): replace with the real Queue screen import.
class QueuePlaceholder extends StatelessWidget {
  const QueuePlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(title: 'Queue');
}

// TODO(lyrics agent): replace with the real Lyrics screen import.
class LyricsPlaceholder extends StatelessWidget {
  const LyricsPlaceholder({super.key});

  @override
  Widget build(BuildContext context) =>
      const PlaceholderScreen(title: 'Lyrics');
}

/// Minimal shelf detail: watching [shelvesProvider] by name with
/// tap-to-play rows and a Play-all button. Full shelf editing lives in
/// the Library screen.
class ShelfScreen extends ConsumerWidget {
  const ShelfScreen({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shelves =
        ref.watch(shelvesProvider).value ?? const <String, List<Track>>{};
    final tracks = shelves[name] ?? const <Track>[];
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: tracks.isEmpty
          ? const Center(child: Text('No tracks in this shelf yet.'))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: () => ref
                          .read(conductorProvider)
                          .start(tracks, 0, origin: name),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Play all'),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: tracks.length,
                    itemBuilder: (_, i) => SongTile(
                      track: tracks[i],
                      tracks: tracks,
                      index: i,
                      origin: name,
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Shelf detail placeholder for `/shelf/:name`.
/// TODO(shelf/library agent): replace with the real shelf screen.
class ShelfPlaceholder extends StatelessWidget {
  const ShelfPlaceholder({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) =>
      PlaceholderScreen(title: name, message: 'Shelf “$name” — coming soon.');
}

/// Onboarding welcome placeholder: name field + Start, which records
/// the name and marks onboarding done (guard then redirects to `/`).
/// TODO(welcome agent, next wave): replace with the full welcome
/// design (profile/language picks, permissions priming).
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  final TextEditingController _nameController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  bool _starting = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_starting) return;
    setState(() => _starting = true);
    final notifier = ref.read(settingsProvider.notifier);
    await notifier.completeOnboarding(name: _nameController.text);
    if (!mounted) return;
    setState(() => _starting = false);
    context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final arabic =
        ref.watch(settingsProvider).value?.locale.languageCode == 'ar';
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Image.asset(
                  'assets/images/lyre.png',
                  height: 96,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
                const SizedBox(height: 16),
                Text(
                  arabic ? 'مرحباً بك في Sonata' : 'Welcome to Sonata',
                  style: theme.textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  arabic
                      ? 'سنطلب إذن الوصول إلى ملفات الموسيقى على جهازك لبناء مكتبتك.'
                      : 'Sonata will ask for access to your music files to build your library.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Form(
                  key: _formKey,
                  child: TextFormField(
                    controller: _nameController,
                    decoration: InputDecoration(
                      labelText: arabic ? 'اسمك' : 'Your name',
                      hintText: arabic
                          ? 'ما الاسم الذي نناديك به؟'
                          : 'What should we call you?',
                    ),
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                        ? (arabic
                              ? 'يرجى إدخال الاسم'
                              : 'Please enter your name')
                        : null,
                    textInputAction: TextInputAction.done,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _starting ? null : _start,
                  child: _starting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Start'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Builds the app router. [onboardingDone] is the guard listenable:
/// while false every location redirects to `/welcome`; once true,
/// `/welcome` redirects back to `/`.
GoRouter buildSonataRouter({required ValueNotifier<bool> onboardingDone}) {
  StatefulShellBranch branch(String path, WidgetBuilder builder) {
    return StatefulShellBranch(
      routes: [
        GoRoute(
          path: path,
          pageBuilder: (context, state) =>
              MaterialPage<void>(child: builder(context)),
        ),
      ],
    );
  }

  return GoRouter(
    refreshListenable: onboardingDone,
    initialLocation: '/',
    redirect: (context, state) {
      final done = onboardingDone.value;
      final location = state.matchedLocation;
      if (!done && location != '/welcome') return '/welcome';
      if (done && location == '/welcome') return '/';
      return null;
    },
    routes: [
      GoRoute(
        path: '/welcome',
        pageBuilder: (context, state) =>
            const MaterialPage<void>(child: WelcomeScreen()),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          branch('/', (_) => const HomeScreen()),
          branch('/library', (_) => const LibraryScreen()),
          branch('/discover', (_) => const DiscoverScreen()),
          branch('/studio', (_) => const StudioScreen()),
          branch('/settings', (_) => const SettingsScreen()),
        ],
      ),
      // Full-screen routes outside the shell (no navigation bar/rail).
      // TODO(player agent): replace PlayerPlaceholder with the real
      // player screen import next wave.
      GoRoute(
        path: '/player',
        pageBuilder: (context, state) =>
            const MaterialPage<void>(child: PlayerScreen()),
      ),
      // TODO(queue agent): replace QueuePlaceholder next wave.
      GoRoute(
        path: '/queue',
        pageBuilder: (context, state) =>
            const MaterialPage<void>(child: QueueView()),
      ),
      // TODO(lyrics agent): replace LyricsPlaceholder next wave.
      GoRoute(
        path: '/lyrics',
        pageBuilder: (context, state) =>
            MaterialPage<void>(child: LyricsView(track: state.extra as Track?)),
      ),
      // TODO(shelf agent): replace ShelfPlaceholder next wave.
      GoRoute(
        path: '/shelf/:name',
        pageBuilder: (context, state) => MaterialPage<void>(
          child: ShelfScreen(name: state.pathParameters['name'] ?? ''),
        ),
      ),
    ],
  );
}

/// Root widget: themes/locale from the provider graph, router with
/// the onboarding guard driven by [settingsProvider].
class SonataApp extends ConsumerStatefulWidget {
  const SonataApp({super.key});

  @override
  ConsumerState<SonataApp> createState() => _SonataAppState();
}

class _SonataAppState extends ConsumerState<SonataApp> {
  final ValueNotifier<bool> _onboardingDone = ValueNotifier<bool>(false);
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _router = buildSonataRouter(onboardingDone: _onboardingDone);
  }

  @override
  void dispose() {
    _router.dispose();
    _onboardingDone.dispose();
    super.dispose();
  }

  void _syncOnboarding(bool? done) {
    final value = done ?? false;
    if (_onboardingDone.value != value) _onboardingDone.value = value;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider, (_, next) {
      _syncOnboarding(next.value?.onboardingDone);
    });
    // Capture the value synchronously as well (first frame / listen
    // edges): the notifier keeps previous data through loading states,
    // and `.value` is null only before the first load completes.
    _syncOnboarding(ref.watch(settingsProvider).value?.onboardingDone);

    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;

    return MaterialApp.router(
      title: 'Sonata',
      theme: ref.watch(lightThemeProvider),
      darkTheme: ref.watch(darkThemeProvider),
      themeMode: ref.watch(themeModeProvider),
      locale: settings.locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: _router,
    );
  }
}
