import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/tv_main.dart';

void main() {
  group('tvGridColumns', () {
    test('breakpoints widen the grid with surface width', () {
      expect(tvGridColumns(0), 2);
      expect(tvGridColumns(320), 2);
      expect(tvGridColumns(519), 2);
      expect(tvGridColumns(520), 3);
      expect(tvGridColumns(799), 3);
      expect(tvGridColumns(800), 4);
      expect(tvGridColumns(1199), 4);
      expect(tvGridColumns(1200), 5);
      expect(tvGridColumns(1599), 5);
      expect(tvGridColumns(1600), 6);
      expect(tvGridColumns(2560), 6);
    });
  });

  group('tvGridDelegate', () {
    test('carries the column count and TV spacing/aspect', () {
      final at1080p = tvGridDelegate(1824);
      expect(at1080p.crossAxisCount, 6);
      expect(at1080p.mainAxisSpacing, 20);
      expect(at1080p.crossAxisSpacing, 20);
      expect(at1080p.childAspectRatio, 0.75);

      final narrow = tvGridDelegate(400);
      expect(narrow.crossAxisCount, 2);
    });
  });

  group('tvProgressLabel', () {
    test('renders position over duration as mm:ss', () {
      expect(
        tvProgressLabel(
          const Duration(minutes: 1, seconds: 5),
          const Duration(minutes: 3, seconds: 7),
        ),
        '01:05 / 03:07',
      );
      expect(
        tvProgressLabel(Duration.zero, const Duration(seconds: 42)),
        '00:00 / 00:42',
      );
    });

    test('unknown duration renders as 00:00', () {
      expect(
        tvProgressLabel(const Duration(seconds: 65), null),
        '01:05 / 00:00',
      );
    });

    test('hour-long positions use h:mm:ss like track.clock', () {
      expect(
        tvProgressLabel(
          const Duration(hours: 1, minutes: 2, seconds: 3),
          const Duration(hours: 2),
        ),
        '1:02:03 / 2:00:00',
      );
    });
  });
}
