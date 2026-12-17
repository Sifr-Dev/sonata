/// Rebuilt front-end root (Super-Namida scrap, wave 1): router,
/// one-handed shell (miniplayer + thumb deck), welcome gate.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../domain/miniplayer_style.dart';
import '../domain/track.dart';
import 'control_wheel.dart';
import 'cover.dart';
import 'discover_view.dart';
import 'home_view.dart';
import 'library_view.dart';
import 'lyrics_editor_view.dart';
import 'lyrics_view.dart';
import 'party_view.dart';
import 'player_view.dart';
import 'queue_view.dart';
import 'settings_view.dart';
import 'sound_view.dart';
import 'stats_view.dart';
import 'studio_view.dart';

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

/// One-handed thumb navigation deck: large labeled destinations
/// (68dp + safe area) with an M3 active pill, directly under the
/// miniplayer so the control surface lives in the thumb arc.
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

/// Mini player: cover/title/play/next/queue in the thumb arc,
/// fling up to expand, horizontal flings skip tracks. Variant
/// (minimal/standard/full) from Settings → Appearance.
class MiniPlayerView extends ConsumerWidget {
  const MiniPlayerView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playbackProvider);
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final conductor = ref.watch(conductorProvider);
    final track = conductor.current;
    if (track == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final style = () {
      try {
        return MiniplayerStyle.fromStored(
          ref.read(prefsProvider).getString(MiniplayerKeys.style),
        );
      } catch (_) {
        return MiniplayerStyle.full;
      }
    }();
    return Material(
      color: scheme.surfaceContainer,
      child: GestureDetector(
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -100) {
            context.push('/player');
          }
        },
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
              onTap: () => context.push('/player'),
              child: SizedBox(
                height: 72,
                child: Builder(
                  builder: (context) {
                    final thumbLeft =
                        ref.watch(thumbSideProvider) == ThumbSide.left;
                    // Physical layout is independent of locale direction:
                    // Arabic RTL must not flip the controls away from the
                    // hand that holds the phone. Text keeps its own bidi
                    // direction.
                    final contentDirection = Directionality.of(context);
                    final titleBlock = Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: thumbLeft
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            textDirection: contentDirection,
                            textAlign: thumbLeft
                                ? TextAlign.right
                                : TextAlign.left,
                            style: Theme.of(context).textTheme.titleSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            conductor.failed
                                ? (arabic
                                      ? 'فشل التشغيل — اضغط التشغيل للمحاولة مرة أخرى'
                                      : 'Playback failed — tap play to retry')
                                : track.artist,
                            textDirection: contentDirection,
                            textAlign: thumbLeft
                                ? TextAlign.right
                                : TextAlign.left,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    );
                    final queueButton = IconButton(
                      tooltip: arabic ? 'قائمة الانتظار' : 'Queue',
                      onPressed: () => context.push('/queue'),
                      icon: const Icon(Icons.queue_music_rounded),
                    );
                    final nextButton = IconButton(
                      tooltip: arabic ? 'التالي' : 'Next',
                      onPressed: conductor.skipToNext,
                      icon: const Icon(Icons.skip_next_rounded, size: 28),
                    );
                    final playButton = IconButton.filled(
                      tooltip: conductor.playing
                          ? (arabic ? 'إيقاف مؤقت' : 'Pause')
                          : (arabic ? 'تشغيل' : 'Play'),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(56, 56),
                      ),
                      onPressed: conductor.failed || !conductor.playing
                          ? conductor.play
                          : conductor.pause,
                      icon: Icon(
                        conductor.failed
                            ? Icons.refresh_rounded
                            : conductor.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 28,
                      ),
                    );
                    final cover = Cover(track: track, size: 52);
                    return Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(
                        children: thumbLeft
                            ? [
                                const SizedBox(width: 4),
                                if (style.showNext) nextButton,
                                playButton,
                                if (style.showQueue) queueButton,
                                titleBlock,
                                const SizedBox(width: 12),
                                cover,
                                const SizedBox(width: 12),
                              ]
                            : [
                                const SizedBox(width: 12),
                                cover,
                                const SizedBox(width: 12),
                                titleBlock,
                                if (style.showQueue) queueButton,
                                playButton,
                                if (style.showNext) nextButton,
                                const SizedBox(width: 4),
                              ],
                      ),
                    );
                  },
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
                      ? (positionMs / totalMs).clamp(0.0, 1.0)
                      : null,
                  minHeight: 3,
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

/// Backwards-compatible name for the welcome gate widget.
typedef WelcomeScreen = WelcomeView;

/// Arabic-locale check for a settings locale (accepts Locale/str).
bool isArabicLocale(Object? locale) => switch (locale) {
  Locale l => l.languageCode == 'ar',
  String s => s == 'ar' || s.startsWith('ar-') || s.startsWith('ar_'),
  _ => false,
};

/// Thumb-rail action catalog (ids in canonical order).
const List<String> kThumbRailCatalog = [
  'search',
  'queue',
  'shuffle',
  'player',
  'settings',
  'home',
  'discover',
  'studio',
  'sound',
];

/// Visible by default (legacy rail).
const List<String> kThumbRailDefaultVisible = [
  'search',
  'queue',
  'shuffle',
  'player',
  'settings',
];

/// Prefs keys for rail order/hidden sets (CSV of action ids).
const String kThumbRailOrderKey = 'ui.thumbRail.order.v1';
const String kThumbRailHiddenKey = 'ui.thumbRail.hidden.v1';

/// Full rail order: stored valid ids first (deduped), then any
/// catalog ids not yet ordered appended in catalog order.
List<String> thumbRailFullOrder(String? raw) {
  final out = <String>[];
  final seen = <String>{};
  if (raw != null) {
    for (final part in raw.split(',')) {
      final id = part.trim().toLowerCase();
      if (kThumbRailCatalog.contains(id) && seen.add(id)) out.add(id);
    }
  }
  for (final id in kThumbRailCatalog) {
    if (seen.add(id)) out.add(id);
  }
  return out;
}

/// Stored hidden set (valid ids only) or null when never stored.
Set<String>? thumbRailStoredHidden(String? raw) {
  if (raw == null) return null;
  return {
    for (final part in raw.split(','))
      if (kThumbRailCatalog.contains(part.trim().toLowerCase()))
        part.trim().toLowerCase(),
  };
}

/// Visible rail actions in display order. Legacy (nothing stored)
/// shows [kThumbRailDefaultVisible]; a stored order is the
/// inclusion list (the settings editor always writes the full
/// catalog order there, with hidden ids subtracted); with no
/// stored order, defaults minus any stored hidden ids apply.
List<String> resolveThumbRailVisible(String? orderRaw, String? hiddenRaw) {
  final hidden = thumbRailStoredHidden(hiddenRaw) ?? <String>{};
  if (orderRaw == null) {
    return [
      for (final id in kThumbRailDefaultVisible)
        if (!hidden.contains(id)) id,
    ];
  }
  final stored = <String>{};
  final out = <String>[];
  for (final part in orderRaw.split(',')) {
    final id = part.trim().toLowerCase();
    if (kThumbRailCatalog.contains(id) &&
        stored.add(id) &&
        !hidden.contains(id)) {
      out.add(id);
    }
  }
  return out;
}

/// Display label for a rail action id.
String thumbRailActionLabel(String id, {required bool arabic}) {
  return switch (id) {
    'search' => arabic ? 'بحث' : 'Search',
    'queue' => arabic ? 'قائمة الانتظار' : 'Queue',
    'shuffle' => arabic ? 'خلط' : 'Shuffle',
    'player' => arabic ? 'المشغّل' : 'Player',
    'settings' => arabic ? 'الإعدادات' : 'Settings',
    'home' => arabic ? 'الرئيسية' : 'Home',
    'discover' => arabic ? 'اكتشف' : 'Discover',
    'studio' => arabic ? 'الاستوديو' : 'Studio',
    'sound' => arabic ? 'الصوت' : 'Sound',
    _ => id,
  };
}

/// Solipsism-style thumb rail: a movable side rail of the most
/// used actions parked at the thumb edge (mirrored by the
/// thumb-side preference), for screens inside the shell. Player
/// and pushed routes have their own wheel/back controls.
class ThumbRail extends ConsumerWidget {
  const ThumbRail({super.key});

  /// Prefs key for rail visibility (default on).
  static const String enabledKey = 'ui.thumbRail.enabled.v1';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(settingsProvider); // rebuild on settings changes
    final side = ref.watch(thumbSideProvider);
    bool enabled = true;
    var visible = kThumbRailDefaultVisible;
    try {
      final prefs = ref.read(prefsProvider);
      enabled = prefs.getBool(enabledKey) ?? true;
      visible = resolveThumbRailVisible(
        prefs.getString(kThumbRailOrderKey),
        prefs.getString(kThumbRailHiddenKey),
      );
    } catch (_) {}
    if (!enabled || visible.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final conductor = ref.read(conductorProvider);
    Widget railButton(IconData icon, String tooltip, VoidCallback onTap) {
      return IconButton(
        tooltip: tooltip,
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: onTap,
        icon: Icon(icon),
      );
    }

    Widget actionButton(String id) {
      return switch (id) {
        'search' => railButton(Icons.search_rounded, 'Search', () {
          context.go('/library');
        }),
        'queue' => railButton(Icons.queue_music_rounded, 'Queue', () {
          context.push('/queue');
        }),
        'shuffle' => railButton(Icons.shuffle_rounded, 'Shuffle', () {
          unawaited(conductor.shuffle());
        }),
        'player' => railButton(Icons.play_circle_outline, 'Player', () {
          if (conductor.current != null) context.push('/player');
        }),
        'settings' => railButton(Icons.settings_outlined, 'Settings', () {
          context.go('/settings');
        }),
        'home' => railButton(Icons.home_rounded, 'Home', () {
          context.go('/');
        }),
        'discover' => railButton(Icons.explore_rounded, 'Discover', () {
          context.go('/discover');
        }),
        'studio' => railButton(Icons.auto_awesome_rounded, 'Studio', () {
          context.go('/studio');
        }),
        'sound' => railButton(Icons.graphic_eq_rounded, 'Sound', () {
          context.push('/sound');
        }),
        _ => const SizedBox.shrink(),
      };
    }

    return Positioned(
      left: side == ThumbSide.left ? 8 : null,
      right: side == ThumbSide.right ? 8 : null,
      // Above miniplayer + thumb nav + tab strip (~188dp of shell
      // chrome) so the rail never covers the bottom tab strip.
      bottom: 216,
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(28),
        elevation: 3,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final id in visible)
                if (kThumbRailCatalog.contains(id)) actionButton(id),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppShell extends ConsumerWidget {
  const _AppShell({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  void _goBranch(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 840) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              extended: width >= 1200,
              labelType: width >= 1200
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              selectedIndex: navigationShell.currentIndex,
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
                  const MiniPlayerView(),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      body: Stack(
        children: [
          Column(
            children: [
              Expanded(child: navigationShell),
              const MiniPlayerView(),
            ],
          ),
          const ThumbRail(),
        ],
      ),
      bottomNavigationBar: ThumbNavBar(
        destinations: _kDestinations,
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: _goBranch,
      ),
    );
  }
}

/// Welcome/onboarding gate: name form + start.
class WelcomeView extends ConsumerStatefulWidget {
  const WelcomeView({super.key});

  @override
  ConsumerState<WelcomeView> createState() => _WelcomeViewState();
}

class _WelcomeViewState extends ConsumerState<WelcomeView> {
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
    await ref
        .read(settingsProvider.notifier)
        .completeOnboarding(name: _nameController.text);
    if (!mounted) return;
    context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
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
                  style: Theme.of(context).textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  arabic
                      ? 'سنطلب إذن الوصول إلى ملفات الموسيقى على جهازك لبناء مكتبتك.'
                      : 'Sonata will ask for access to your music files to build your library.',
                  style: Theme.of(context).textTheme.bodySmall,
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

/// App router: shell branches + full-screen player/queue/lyrics/sound.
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
            const MaterialPage<void>(child: WelcomeView()),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            _AppShell(navigationShell: navigationShell),
        branches: [
          branch('/', (_) => const HomeView()),
          branch('/library', (_) => const LibraryView()),
          branch('/discover', (_) => const DiscoverView()),
          branch('/studio', (_) => const StudioView()),
          branch('/settings', (_) => const SettingsView()),
        ],
      ),
      GoRoute(
        path: '/player',
        pageBuilder: (context, state) =>
            const MaterialPage<void>(child: PlayerView()),
      ),
      GoRoute(
        path: '/queue',
        pageBuilder: (context, state) =>
            const MaterialPage<void>(child: QueueView()),
      ),
      GoRoute(
        path: '/lyrics',
        pageBuilder: (context, state) =>
            MaterialPage<void>(child: LyricsView(track: state.extra as Track?)),
      ),
      GoRoute(
        path: '/lyrics/edit',
        pageBuilder: (context, state) => MaterialPage<void>(
          child: LyricsEditorView(track: state.extra as Track),
        ),
      ),
      GoRoute(
        path: '/stats',
        pageBuilder: (context, state) =>
            const MaterialPage<void>(child: StatsView()),
      ),
      GoRoute(
        path: '/sound',
        pageBuilder: (context, state) =>
            const MaterialPage<void>(child: SoundView()),
      ),
      GoRoute(
        path: '/party',
        pageBuilder: (context, state) =>
            const MaterialPage<void>(child: PartyView()),
      ),
    ],
  );
}

/// Root widget: themes/locale from providers, onboarding guard.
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
    // SNBK auto-backup: fire the due-check once after first frame;
    // failures are swallowed by the runner (never crash startup).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(backupAutoRunnerProvider).runIfDue());
    });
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
