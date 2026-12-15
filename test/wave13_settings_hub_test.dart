// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/player/player_screen.dart'
    show MiniPlayerSwipe, miniPlayerSwipeSkip;
import 'package:sonata/ui/settings/settings_screen.dart';

void main() {
  group('settings hub metas', () {
    test('every section has EN/AR title + summary and a hub icon', () {
      expect(kSettingsSections, isNotEmpty);
      final ids = <String>{};
      for (final s in kSettingsSections) {
        expect(s.titleEn, isNotEmpty, reason: s.id);
        expect(s.titleAr, isNotEmpty, reason: s.id);
        expect(s.summaryEn, isNotEmpty, reason: s.id);
        expect(s.summaryAr, isNotEmpty, reason: s.id);
        expect(
          settingsSectionIcon(s.id),
          isNot(Icons.settings_outlined),
          reason: 'no dedicated icon for ${s.id}',
        );
        expect(ids.add(s.id), isTrue, reason: 'duplicate id ${s.id}');
      }
    });

    test('unknown section id falls back to the generic icon', () {
      expect(settingsSectionIcon('nope'), Icons.settings_outlined);
    });

    test('miniplayer swipe decision: fling-left next, right prev', () {
      expect(miniPlayerSwipeSkip(-251), MiniPlayerSwipe.next);
      expect(miniPlayerSwipeSkip(-1200), MiniPlayerSwipe.next);
      expect(miniPlayerSwipeSkip(251), MiniPlayerSwipe.previous);
      expect(miniPlayerSwipeSkip(1200), MiniPlayerSwipe.previous);
      expect(miniPlayerSwipeSkip(250), MiniPlayerSwipe.none);
      expect(miniPlayerSwipeSkip(-250), MiniPlayerSwipe.none);
      expect(miniPlayerSwipeSkip(0), MiniPlayerSwipe.none);
      expect(miniPlayerSwipeSkip(null), MiniPlayerSwipe.none);
    });

    test('hub covers the super-namida feature areas', () {
      final ids = [for (final s in kSettingsSections) s.id];
      expect(
        ids,
        containsAll(<String>[
          'appearance',
          'playback',
          'library',
          'streaming',
          'backup',
          'integrations',
        ]),
      );
    });
  });
}
