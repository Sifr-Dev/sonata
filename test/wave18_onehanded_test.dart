// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/profile/sonata_profile.dart';
import 'package:sonata/ui/shell/app_shell.dart';
import 'package:sonata/ui/settings/settings_screen.dart'
    show nowPlayingLayoutLabel;

void main() {
  group('one-handed layout default', () {
    test('new profiles default to oneHanded', () {
      expect(
        const SonataProfile().layout.nowPlaying,
        SonataNowPlayingLayout.oneHanded,
      );
      expect(
        SonataLayoutSettings().nowPlaying,
        SonataNowPlayingLayout.oneHanded,
      );
    });

    test('missing/invalid stored layout falls back to oneHanded', () {
      expect(
        SonataLayoutSettings.fromJson({}).nowPlaying,
        SonataNowPlayingLayout.oneHanded,
      );
      expect(
        SonataLayoutSettings.fromJson({'nowPlaying': 'sideways'}).nowPlaying,
        SonataNowPlayingLayout.oneHanded,
      );
    });

    test('explicit stored layouts are preserved', () {
      for (final v in SonataNowPlayingLayout.values) {
        expect(
          SonataLayoutSettings.fromJson({'nowPlaying': v.name}).nowPlaying,
          v,
        );
      }
    });
  });

  group('ThumbNavBar', () {
    testWidgets('renders all destinations and reports taps', (tester) async {
      final taps = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ThumbNavBar(
              destinations: const [
                (
                  icon: Icons.home_outlined,
                  selectedIcon: Icons.home,
                  label: 'Home',
                ),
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
              ],
              selectedIndex: 0,
              onDestinationSelected: taps.add,
            ),
          ),
        ),
      );
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Discover'), findsOneWidget);
      await tester.tap(find.text('Discover'));
      await tester.pump();
      expect(taps, [2]);
    });
  });

  group('layout labels', () {
    test('every layout labelled EN/AR', () {
      for (final v in SonataNowPlayingLayout.values) {
        final en = nowPlayingLayoutLabel(v, arabic: false);
        final ar = nowPlayingLayoutLabel(v, arabic: true);
        expect(en, isNotEmpty, reason: v.name);
        expect(ar, isNotEmpty, reason: v.name);
        expect(en, isNot(ar), reason: v.name);
      }
      expect(
        nowPlayingLayoutLabel(SonataNowPlayingLayout.oneHanded, arabic: false),
        'One-handed',
      );
    });
  });
}
