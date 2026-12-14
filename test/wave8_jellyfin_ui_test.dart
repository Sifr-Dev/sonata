import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/jellyfin_settings.dart';
import 'package:sonata/ui/settings_search.dart';

void main() {
  group('normalizeJellyfinUrl', () {
    test('empty and whitespace stay empty', () {
      expect(normalizeJellyfinUrl(''), '');
      expect(normalizeJellyfinUrl('   '), '');
    });

    test('adds https:// when the scheme is missing', () {
      expect(normalizeJellyfinUrl('nas.local:8096'), 'https://nas.local:8096');
      expect(
        normalizeJellyfinUrl('192.168.1.10:8096'),
        'https://192.168.1.10:8096',
      );
      expect(
        normalizeJellyfinUrl('//nas.local:8096'),
        'https://nas.local:8096',
      );
    });

    test('keeps an explicit scheme and trims whitespace/slashes', () {
      expect(normalizeJellyfinUrl('http://nas:8096'), 'http://nas:8096');
      expect(
        normalizeJellyfinUrl('  https://nas:8096///  '),
        'https://nas:8096',
      );
      expect(normalizeJellyfinUrl('HTTPS://nas:8096/'), 'HTTPS://nas:8096');
    });
  });

  group('maskJellyfinToken', () {
    test('empty token masks to empty', () {
      expect(maskJellyfinToken(''), '');
    });

    test('non-empty token never leaks value or length', () {
      final masked = maskJellyfinToken('tok123');
      expect(masked, '••••••••');
      expect(masked, isNot(contains('tok123')));
      expect(maskJellyfinToken('a-very-long-token'), '••••••••');
    });
  });

  group('jellyfin settings registry', () {
    test('jellyfin section is registered with EN/AR titles', () {
      final section = settingsSection(SettingsSections.idJellyfin);
      expect(section.id, 'jellyfin');
      expect(section.titleEn, 'Jellyfin server');
      expect(section.titleAr, isNotEmpty);
      expect(
        SettingsSections.all.any((s) => s.id == SettingsSections.idJellyfin),
        isTrue,
      );
    });

    test('all jellyfin rows point at the jellyfin section', () {
      final ids = [
        for (final e in settingsEntries)
          if (e.section == SettingsSections.idJellyfin) e.id,
      ];
      expect(
        ids,
        containsAll([
          'jellyfin.server',
          'jellyfin.address',
          'jellyfin.username',
          'jellyfin.password',
          'jellyfin.connect',
          'jellyfin.disconnect',
        ]),
      );
      for (final entry in settingsEntries) {
        if (entry.id.startsWith('jellyfin.')) {
          expect(entry.section, SettingsSections.idJellyfin, reason: entry.id);
        }
      }
    });

    test('jellyfin rows are findable by direct search', () {
      final connect = searchSettings(settingsEntries, 'connect to jellyfin');
      expect(connect.first.entry.id, 'jellyfin.connect');
      expect(connect.first.related, isFalse);

      final disconnect = searchSettings(
        settingsEntries,
        'disconnect from jellyfin',
      );
      expect(disconnect.first.entry.id, 'jellyfin.disconnect');

      final generic = searchSettings(settingsEntries, 'jellyfin');
      final hitIds = generic.map((h) => h.entry.id).toList();
      expect(hitIds, contains('jellyfin.server'));
      expect(hitIds, contains('jellyfin.connect'));
      expect(hitIds, contains('jellyfin.disconnect'));
    });
  });
}
