// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/swipe_actions.dart';
import 'package:sonata/ui/widgets/track_tile.dart';

void main() {
  group('TileSwipeAction prefs model', () {
    test('defaults preserve historical end-swipe = play next', () {
      expect(TileSwipeDefaults.swipeStart, TileSwipeAction.favourite);
      expect(TileSwipeDefaults.swipeEnd, TileSwipeAction.playNext);
    });

    test('fromStored parses names and falls back tolerantly', () {
      for (final a in TileSwipeAction.values) {
        expect(TileSwipeAction.fromStored(a.name, TileSwipeAction.none), a);
      }
      expect(
        TileSwipeAction.fromStored(null, TileSwipeAction.favourite),
        TileSwipeAction.favourite,
      );
      expect(
        TileSwipeAction.fromStored('bogus', TileSwipeAction.playNext),
        TileSwipeAction.playNext,
      );
      expect(
        TileSwipeAction.fromStored('', TileSwipeAction.addToQueue),
        TileSwipeAction.addToQueue,
      );
    });

    test('prefs keys are distinct', () {
      final keys = {
        TileCustomizationKeys.swipeStart,
        TileCustomizationKeys.swipeEnd,
        TileCustomizationKeys.showFavouriteButton,
      };
      expect(keys, hasLength(3));
    });
  });

  group('swipe action presentation', () {
    test('labels exist in EN and AR and differ', () {
      for (final a in TileSwipeAction.values) {
        final en = swipeActionLabel(a, arabic: false);
        final ar = swipeActionLabel(a, arabic: true);
        expect(en, isNotEmpty, reason: '$a EN');
        expect(ar, isNotEmpty, reason: '$a AR');
        expect(en, isNot(ar), reason: '$a localization');
      }
    });

    test('icons are distinct per action', () {
      final icons = {
        for (final a in TileSwipeAction.values) swipeActionIcon(a),
      };
      expect(icons, hasLength(TileSwipeAction.values.length));
      expect(
        swipeActionIcon(TileSwipeAction.playNext),
        Icons.queue_play_next_rounded,
      );
      expect(
        swipeActionIcon(TileSwipeAction.favourite),
        Icons.favorite_rounded,
      );
    });
  });
}
