import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/settings_search.dart';

SettingsEntry entry(String id) => settingsEntries.firstWhere((e) => e.id == id);

void main() {
  group('registry', () {
    test('entry ids are unique', () {
      final ids = settingsEntries.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('every entry points at a real, populated section', () {
      for (final item in settingsEntries) {
        expect(
          SettingsSections.all.any((s) => s.id == item.section),
          isTrue,
          reason: '${item.id} uses unknown section "${item.section}"',
        );
        expect(item.titleEn.trim(), isNotEmpty, reason: item.id);
        expect(item.titleAr.trim(), isNotEmpty, reason: item.id);
      }
      for (final section in SettingsSections.all) {
        expect(
          settingsEntries.any((e) => e.section == section.id),
          isTrue,
          reason: 'section "${section.id}" has no searchable row',
        );
      }
    });

    test('section lookup falls back for stale ids', () {
      expect(settingsSection('server').id, 'server');
      expect(settingsSection('nope').title(false), 'Settings');
      expect(settingsSectionTitle('appearance', true), 'المظهر');
    });
  });

  group('normalization', () {
    test('lowercases and flattens punctuation', () {
      expect(normalizeSettingsText('All-files access'), 'all files access');
      expect(
        normalizeSettingsText('  API key (optional) '),
        'api key optional',
      );
    });

    test('strips Arabic harakat and tatweel', () {
      expect(
        normalizeSettingsText('خَلْفِيَّة'),
        normalizeSettingsText('خلفية'),
      );
      expect(normalizeSettingsText('الإعـــدادات'), 'الاعدادات');
    });

    test('folds teh marbuta, alef forms and alef maqsura', () {
      expect(normalizeSettingsText('خلفية'), 'خلفيه');
      expect(normalizeSettingsText('أدنى'), normalizeSettingsText('ادنى'));
      expect(
        normalizeSettingsText('إعدادات'),
        normalizeSettingsText('اعدادات'),
      );
    });
  });

  group('levenshtein', () {
    test('basic distances', () {
      expect(levenshtein('', ''), 0);
      expect(levenshtein('abc', 'abc'), 0);
      expect(levenshtein('', 'abc'), 3);
      expect(levenshtein('abc', ''), 3);
      expect(levenshtein('kitten', 'sitting'), 3);
      expect(levenshtein('duration', 'duraton'), 1);
    });

    test('limit caps the returned distance', () {
      expect(levenshtein('kitten', 'sitting', limit: 2), 3);
      expect(levenshtein('kitten', 'sitting', limit: 3), 3);
      expect(levenshtein('abc', 'abd', limit: 0), 1);
      expect(levenshtein('abc', 'xbc', limit: 2), 1);
    });
  });

  group('scoreSettingsEntry', () {
    test('empty and whitespace queries score nothing', () {
      expect(scoreSettingsEntry(entry('appearance.theme'), ''), 0);
      expect(scoreSettingsEntry(entry('appearance.theme'), '   '), 0);
    });

    test('scores descend through the match tiers', () {
      final themed = entry('appearance.black');
      expect(scoreSettingsEntry(themed, 'pure black in dark mode'), 100);
      expect(scoreSettingsEntry(themed, 'pure'), 80);
      // Substring inside a word, not a prefix of one.
      expect(scoreSettingsEntry(entry('appearance.dynamic-color'), 'work'), 60);
      expect(scoreSettingsEntry(themed, 'dark pure'), 40);
      expect(scoreSettingsEntry(themed, 'darkk'), settingsScoreFuzzy - 1);
    });

    test('exact > prefix > substring > token subset > fuzzy > related', () {
      expect(settingsScoreExact, greaterThan(settingsScorePrefix));
      expect(settingsScorePrefix, greaterThan(settingsScoreSubstring));
      expect(settingsScoreSubstring, greaterThan(settingsScoreTokens));
      expect(settingsScoreTokens, greaterThan(settingsScoreFuzzy));
      expect(settingsScoreFuzzy - 2, greaterThan(settingsScoreRelated));
    });

    test('typos tolerate at most two edits', () {
      expect(scoreSettingsEntry(entry('filters.min-duration'), 'duraton'), 19);
      expect(scoreSettingsEntry(entry('filters.min-duration'), 'durxyz'), 0);
      // Two-letter query words are never fuzzy-matched.
      expect(scoreSettingsEntry(entry('filters.min-duration'), 'mn'), 0);
    });
  });

  group('searchSettings', () {
    test('empty query returns no hits', () {
      expect(searchSettings(settingsEntries, ''), isEmpty);
      expect(searchSettings(settingsEntries, '   '), isEmpty);
    });

    test('exact title match ranks first', () {
      final hits = searchSettings(settingsEntries, 'server address');
      expect(hits.first.entry.id, 'server.address');
      expect(hits.first.score, settingsScoreExact);
      expect(hits.first.related, isFalse);
    });

    test('keeps registry order on equal scores', () {
      final ids = searchSettings(
        settingsEntries,
        'minimum',
      ).map((h) => h.entry.id).toList();
      expect(ids, ['filters.min-duration', 'filters.min-size']);
    });

    test('Arabic query matches diacritic-insensitive titles', () {
      final hits = searchSettings(settingsEntries, 'خَلْفِيَّة سوداء');
      expect(hits.first.entry.id, 'appearance.black');
      expect(hits.first.related, isFalse);
    });

    test('Arabic alef variants match', () {
      final hits = searchSettings(settingsEntries, 'ادنى حجم');
      expect(hits.first.entry.id, 'filters.min-size');
    });

    test('keyword matches rank as direct hits', () {
      expect(
        searchSettings(settingsEntries, 'oled').first.entry.id,
        'appearance.black',
      );
      expect(
        searchSettings(settingsEntries, 'navidrome').first.entry.id,
        'server.personal',
      );
      expect(
        searchSettings(settingsEntries, 'ورقي').first.entry.id,
        'appearance.theme',
      );
    });

    test('section-only matches are flagged related and sort last', () {
      final related = searchSettings(settingsEntries, 'appearance');
      expect(related.first.entry.id, 'appearance.theme');
      expect(related.first.related, isTrue);
      expect(related.first.score, settingsScoreRelated);

      final mixed = searchSettings(settingsEntries, 'filter');
      expect(mixed.first.related, isFalse);
      expect(mixed.last.related, isTrue);
      final firstRelated = mixed.indexWhere((h) => h.related);
      expect(
        mixed.skip(firstRelated).every((h) => h.related),
        isTrue,
        reason: 'related hits must form a trailing block',
      );
    });

    test('no match returns nothing', () {
      expect(searchSettings(settingsEntries, 'zzzzqqq'), isEmpty);
    });

    test('limit caps and zero limit returns empty', () {
      expect(searchSettings(settingsEntries, 'server', limit: 2).length, 2);
      expect(searchSettings(settingsEntries, 'server', limit: 0), isEmpty);
      expect(searchSettings(settingsEntries, 'server').length, greaterThan(2));
    });
  });
}
