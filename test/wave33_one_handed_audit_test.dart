// ignore_for_file: deprecated_member_use
// Wave 33 (one-handed bare-necessities audit): enforce >=48dp touch
// targets in the theme and mirrored thumb-corner action placement.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/profile/sonata_profile.dart';
import 'package:sonata/core/theme/sonata_theme.dart';
import 'package:sonata/ui/control_wheel.dart';

void main() {
  group('theme touch targets', () {
    final theme = buildSonataTheme(
      brightness: Brightness.dark,
      seed: const Color(0xFF7C4DFF),
      shape: SonataShapePreset.standard,
    );

    Size? resolvedMin(ButtonStyle? style) {
      if (style == null) return null;
      final prop = style.minimumSize;
      if (prop == null) return null;
      return prop.resolve(<WidgetState>{});
    }

    test('all button families are at least 48dp tall and 48dp wide', () {
      final sizes = <String, Size?>{
        'filled': resolvedMin(theme.filledButtonTheme.style),
        'elevated': resolvedMin(theme.elevatedButtonTheme.style),
        'outlined': resolvedMin(theme.outlinedButtonTheme.style),
        'text': resolvedMin(theme.textButtonTheme.style),
        'icon': resolvedMin(theme.iconButtonTheme.style),
        'segmented': resolvedMin(theme.segmentedButtonTheme.style),
      };
      sizes.forEach((name, size) {
        expect(size, isNotNull, reason: '$name button has no minimumSize');
        expect(
          size!.height,
          greaterThanOrEqualTo(48),
          reason: '$name button height below 48dp',
        );
        expect(
          size.width,
          greaterThanOrEqualTo(48),
          reason: '$name button width below 48dp',
        );
      });
    });
  });

  group('thumb-corner handedness', () {
    Widget harness(
      ThumbSide side, {
      double bottom = 16,
      double safeBottom = 0,
    }) {
      return ProviderScope(
        overrides: [thumbSideProvider.overrideWithValue(side)],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(padding: EdgeInsets.only(bottom: safeBottom)),
            child: child!,
          ),
          home: Scaffold(
            body: Stack(
              children: [
                ThumbCornerButton(
                  icon: Icons.edit_rounded,
                  tooltip: 'Audit action',
                  bottom: bottom,
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('right-handed placement parks the action on the right', (
      tester,
    ) async {
      await tester.pumpWidget(harness(ThumbSide.right, bottom: 84));
      final positioned = tester.widget<Positioned>(
        find.byWidgetPredicate((w) => w is Positioned && w.bottom == 84),
      );
      expect(positioned.right, 16);
      expect(positioned.left, isNull);
      final size = tester.getSize(find.byTooltip('Audit action'));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });

    testWidgets('left-handed placement mirrors the action to the left', (
      tester,
    ) async {
      await tester.pumpWidget(harness(ThumbSide.left, bottom: 84));
      final positioned = tester.widget<Positioned>(
        find.byWidgetPredicate((w) => w is Positioned && w.bottom == 84),
      );
      expect(positioned.left, 16);
      expect(positioned.right, isNull);
    });

    testWidgets('thumb actions lift above the system navigation inset', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(ThumbSide.left, bottom: 84, safeBottom: 34),
      );
      final positioned = tester.widget<Positioned>(
        find.byWidgetPredicate((w) => w is Positioned && w.bottom == 84 + 34),
      );
      expect(positioned.left, 16);
      expect(positioned.bottom, 118);
    });

    testWidgets('ThumbBackButton mirrors and pops', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [thumbSideProvider.overrideWithValue(ThumbSide.left)],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          body: Stack(children: const [ThumbBackButton()]),
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(ThumbBackButton), findsOneWidget);
      final positioned = tester.widget<Positioned>(
        find.byWidgetPredicate(
          (w) => w is Positioned && w.bottom == 16 && w.left == 16,
        ),
      );
      expect(positioned.right, isNull);
      await tester.tap(find.byType(ThumbBackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ThumbBackButton), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });
  });
}
