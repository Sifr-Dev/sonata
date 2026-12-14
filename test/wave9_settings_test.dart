// Pure-helper tests for the Settings screen (wave 9): section search
// filtering, scan-filter prefs keys/parsing, and preset mapping.
// Widget rendering is covered by analyze; the screen needs platform
// providers (prefs/conductor/database) like the rest of the shell.

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/profile/sonata_profile.dart';
import 'package:sonata/ui/settings/settings_screen.dart';

void main() {
  group('section search filter', () {
    test('empty/whitespace query matches all sections in order', () {
      expect(
        filterSettingsSectionMetas(kSettingsSections, ''),
        kSettingsSections,
      );
      expect(
        filterSettingsSectionMetas(kSettingsSections, '  '),
        kSettingsSections,
      );
    });

    test('matches English and Arabic titles, case-insensitively', () {
      List<String> ids(String q) => [
        for (final s in filterSettingsSectionMetas(kSettingsSections, q)) s.id,
      ];
      expect(ids('appear'), ['appearance']);
      expect(ids('APPEARANCE'), ['appearance']);
      expect(ids('المظهر'), ['appearance']);
      expect(ids('التشغيل'), ['playback']);
      expect(ids('library'), ['library']);
      expect(ids('المكتبة'), ['library']);
      expect(ids('حول'), ['about']);
      expect(ids('zzz-no-match'), isEmpty);
    });

    test('meta query matching trims and checks both titles', () {
      const meta = SettingsSectionMeta(
        id: 'x',
        titleEn: 'Playback',
        titleAr: 'التشغيل',
      );
      expect(meta.matchesQuery(''), isTrue);
      expect(meta.matchesQuery(' play '), isTrue);
      expect(meta.matchesQuery('التشغيل'), isTrue);
      expect(meta.matchesQuery('المظهر'), isFalse);
    });
  });

  group('scan filter prefs keys + parsing', () {
    test('keys mirror the documented scan filter names', () {
      expect(kSettingsExcludedFoldersKey, 'excluded');
      expect(kSettingsMinDurationMsKey, 'minMs');
      expect(kSettingsMinSizeKbKey, 'minKb');
    });

    test('parseExcludedFolders splits, trims, drops empties/dupes', () {
      expect(parseExcludedFolders(''), isEmpty);
      expect(parseExcludedFolders('  , ,'), isEmpty);
      expect(parseExcludedFolders('Podcasts, Audiobooks ,Podcasts,  Music '), [
        'Podcasts',
        'Audiobooks',
        'Music',
      ]);
      expect(parseExcludedFolders('/a/b,/a/b'), ['/a/b']);
    });

    test('formatExcludedFolders round-trips through parse', () {
      const stored = 'Podcasts, Audiobooks';
      expect(formatExcludedFolders(parseExcludedFolders(stored)), stored);
      expect(formatExcludedFolders(const <String>[]), '');
      expect(formatExcludedFolders(const [' A ', '', 'B']), 'A, B');
    });

    test('filter option ladders', () {
      expect(kSettingsMinDurationOptionsMs, [0, 30000, 60000]);
      expect(kSettingsMinSizeOptionsKb, [0, 100, 1024]);
      expect(kSettingsCrossfadeOptions, [0, 3, 6, 12]);
    });
  });

  group('appearance presets + variants', () {
    test('preset names map to the profile presets', () {
      expect(kSettingsPresetNames, [
        'brandPaper',
        'brandMidnight',
        'artworkExpressive',
        'monochrome',
        'fruitSalad',
      ]);
      for (final name in kSettingsPresetNames) {
        expect(settingsPresetProfile(name), SonataProfile.preset(name));
      }
      // Unknown names fall back to brandPaper (preset() contract).
      expect(settingsPresetProfile('nope'), SonataProfile.brandPaper);
      // Presets are normalized profiles ready to persist.
      for (final name in kSettingsPresetNames) {
        expect(
          settingsPresetProfile(name).normalized(),
          settingsPresetProfile(name),
        );
      }
    });

    test('variant picker covers exactly the 9 scheme variants', () {
      expect(kSettingsVariantNames.length, 9);
      expect(kSettingsVariantNames.toSet(), kSonataVariantNames);
      expect(kSettingsVariantNames.first, 'tonalSpot');
      expect(kSettingsVariantNames.last, 'fruitSalad');
    });

    test('app version constant matches pubspec major.minor.patch', () {
      expect(kSettingsAppVersion, '1.0.0');
    });
  });
}
