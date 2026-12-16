import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/core/providers.dart';
import 'package:sonata/ui/control_wheel.dart';
import 'package:sonata/ui/settings_view.dart' show thumbSideLabel;

void main() {
  group('wheel angle math', () {
    const center = Offset(100, 100);

    test('cardinal directions: 0=up, clockwise positive', () {
      expect(wheelAngleOf(const Offset(100, 20), center), closeTo(0, 0.001));
      expect(wheelAngleOf(const Offset(180, 100), center), closeTo(90, 0.001));
      expect(wheelAngleOf(const Offset(100, 180), center), closeTo(180, 0.001));
      expect(wheelAngleOf(const Offset(20, 100), center), closeTo(270, 0.001));
    });

    test('deltas wrap the short way across 360/0', () {
      expect(wheelAngleDelta(350, 10), closeTo(20, 0.001));
      expect(wheelAngleDelta(10, 350), closeTo(-20, 0.001));
      expect(wheelAngleDelta(90, 90), 0);
      expect(wheelAngleDelta(0, 180), closeTo(180, 0.001));
    });

    test('segment lookup: 6 segments clockwise from top', () {
      expect(wheelSegmentAt(0), 0); // top boundary → lyrics segment
      expect(wheelSegmentAt(30), 0); // lyrics center
      expect(wheelSegmentAt(90), 1); // next center
      expect(wheelSegmentAt(150), 2); // queue center
      expect(wheelSegmentAt(210), 3); // sound center
      expect(wheelSegmentAt(270), 4); // favourite center
      expect(wheelSegmentAt(330), 5); // previous center
      expect(wheelSegmentAt(359), 5);
      expect(wheelSegmentAt(-30), 5); // normalized
      expect(
        WheelSegmentAction.order[wheelSegmentAt(90)],
        WheelSegmentAction.next,
      );
      expect(
        WheelSegmentAction.order[wheelSegmentAt(270)],
        WheelSegmentAction.favourite,
      );
    });
  });

  group('WheelSeekAccumulator', () {
    test('steps every 30 degrees, remainder carries', () {
      final acc = WheelSeekAccumulator();
      expect(acc.add(20), 0);
      expect(acc.add(20), 1); // 40 → 1 step, carry 10
      expect(acc.add(20), 1); // 30 → 1 step, carry 0
      expect(acc.add(-45), -1); // carry -15
      expect(acc.add(-45), -2); // -60 → -2 steps (truncate), carry 0
    });

    test('reset clears carry', () {
      final acc = WheelSeekAccumulator();
      acc.add(25);
      acc.reset();
      expect(acc.add(10), 0);
    });

    test('custom step size', () {
      final acc = WheelSeekAccumulator(stepDegrees: 10);
      expect(acc.add(35), 3);
    });
  });

  group('ThumbSide', () {
    test('parse + defaults + alignment', () {
      expect(ThumbSide.fromStored('left'), ThumbSide.left);
      expect(ThumbSide.fromStored('right'), ThumbSide.right);
      expect(ThumbSide.fromStored(null), ThumbSide.right);
      expect(ThumbSide.fromStored('bogus'), ThumbSide.right);
      expect(ThumbSide.right.alignmentX, greaterThan(0));
      expect(ThumbSide.left.alignmentX, lessThan(0));
    });

    test('thumbSideProvider reads prefs and reacts to invalidate', () async {
      SharedPreferences.setMockInitialValues({
        kThumbSideKey: 'left',
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      expect(container.read(thumbSideProvider), ThumbSide.left);
      await prefs.setString(kThumbSideKey, 'right');
      container.invalidate(thumbSideProvider);
      expect(container.read(thumbSideProvider), ThumbSide.right);
    });

    test('labels localized', () {
      for (final s in ThumbSide.values) {
        expect(thumbSideLabel(s, arabic: false), isNotEmpty);
        expect(thumbSideLabel(s, arabic: true), isNotEmpty);
        expect(
          thumbSideLabel(s, arabic: false),
          isNot(thumbSideLabel(s, arabic: true)),
        );
      }
    });
  });
}
