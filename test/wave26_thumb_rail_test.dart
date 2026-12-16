import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/app.dart';

void main() {
  group('thumb rail prefs', () {
    test('legacy (nothing stored) shows the default five', () {
      expect(
        resolveThumbRailVisible(null, null),
        kThumbRailDefaultVisible,
      );
    });

    test('explicit order is the inclusion list in stored order', () {
      final visible = resolveThumbRailVisible('sound,home,search', null);
      expect(visible, ['sound', 'home', 'search']);
    });

    test('hidden subtracts from order', () {
      final visible = resolveThumbRailVisible(
        'search,queue,shuffle,player,settings',
        'queue,shuffle',
      );
      expect(visible, ['search', 'player', 'settings']);
    });

    test('hidden-only (legacy order absent) keeps defaults minus hidden', () {
      final visible = resolveThumbRailVisible(null, 'queue');
      expect(visible, ['search', 'shuffle', 'player', 'settings']);
    });

    test('unknown ids dropped everywhere', () {
      final visible = resolveThumbRailVisible('search,bogus', 'bogus,queue');
      expect(visible, isNot(contains('bogus')));
      expect(visible, isNot(contains('queue')));
      expect(visible.first, 'search');
    });

    test('full order appends missing catalog ids', () {
      final order = thumbRailFullOrder('studio,home');
      expect(order.take(2), ['studio', 'home']);
      expect(order.toSet(), kThumbRailCatalog.toSet());
    });

    test('labels localized with id fallback', () {
      expect(thumbRailActionLabel('queue', arabic: false), 'Queue');
      expect(thumbRailActionLabel('queue', arabic: true), 'قائمة الانتظار');
      expect(thumbRailActionLabel('weird', arabic: true), 'weird');
    });
  });
}
