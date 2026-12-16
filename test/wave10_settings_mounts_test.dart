// Pure-helper tests for the wave 10 Settings mounts (Integrations +
// Backup sections in settings_screen.dart): section metas/search,
// pending-count formatting, backup collection shaping (profile
// allowlist, smart value, listen/bookmark section payloads), export
// filename, encrypted-flag peek, error/restore-result text.
// backup.dart builders themselves are covered by wave 9 tests.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/data/backup.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/ui/settings_view.dart';

void main() {
  group('wave 10 section metas + search', () {
    test('kSettingsSections contains integrations and backup', () {
      final ids = [for (final s in kSettingsSections) s.id];
      expect(ids, contains('integrations'));
      expect(ids, contains('backup'));
      // Rebuilt hub order (super-namida scrap): server connect lives
      // inside Integrations; Streaming & quality sits before About.
      expect(ids.indexOf('appearance'), ids.indexOf('profile') + 1);
      expect(ids.indexOf('playback'), ids.indexOf('appearance') + 1);
      expect(ids.indexOf('library'), ids.indexOf('playback') + 1);
      expect(ids.indexOf('integrations'), ids.indexOf('library') + 1);
      expect(ids.indexOf('backup'), ids.indexOf('integrations') + 1);
      expect(ids.indexOf('streaming'), ids.indexOf('backup') + 1);
      expect(ids.indexOf('about'), ids.indexOf('streaming') + 1);
    });

    test('filterSettingsSectionMetas finds them by EN/AR titles', () {
      List<String> ids(String q) => [
        for (final s in filterSettingsSectionMetas(kSettingsSections, q)) s.id,
      ];
      expect(ids('integrations'), ['integrations']);
      expect(ids('INTEGRA'), ['integrations']);
      expect(ids('التكاملات'), ['integrations']);
      expect(ids('backup'), ['backup']);
      expect(ids('النسخ الاحتياطي'), ['backup']);
      expect(ids('نسخ'), ['backup']);
      expect(ids('streaming'), ['streaming']);
      expect(ids('الجودة'), ['streaming']);
    });
  });

  group('pending scrobble text', () {
    test('English singular/plural', () {
      expect(
        formatPendingScrobbles(0, arabic: false),
        '0 listens waiting to send to ListenBrainz',
      );
      expect(
        formatPendingScrobbles(1, arabic: false),
        '1 listen waiting to send to ListenBrainz',
      );
      expect(
        formatPendingScrobbles(7, arabic: false),
        '7 listens waiting to send to ListenBrainz',
      );
    });

    test('Arabic carries the count', () {
      expect(
        formatPendingScrobbles(3, arabic: true),
        '3 من الاستماعات بانتظار الإرسال إلى ListenBrainz',
      );
      expect(formatPendingScrobbles(0, arabic: true), contains('0'));
    });
  });

  group('backup profile collection/restore shaping', () {
    test('collectBackupProfile keeps only present allowlisted keys', () async {
      SharedPreferences.setMockInitialValues(const <String, Object>{
        'sonata.profile.v1': '{"variant":"vibrant"}',
        'name': 'Sana',
        'language': 'ar',
        'theme': 'dark',
        'black': true,
        'dynamicColor': false,
        'unrelated': 'secret',
        'scrobble.queue.v1': '[]',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(collectBackupProfile(prefs), <String, Object?>{
        'sonata.profile.v1': '{"variant":"vibrant"}',
        'name': 'Sana',
        'language': 'ar',
        'theme': 'dark',
        'black': true,
        'dynamicColor': false,
      });
    });

    test('collectBackupProfile skips absent keys', () async {
      SharedPreferences.setMockInitialValues(const <String, Object>{
        'name': 'Only Name',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(collectBackupProfile(prefs), <String, Object?>{
        'name': 'Only Name',
      });
    });

    test('backupProfileToRestore filters to the allowlist', () {
      expect(
        backupProfileToRestore(<String, Object?>{
          'name': 'Sana',
          'language': 'en',
          'evil-key': 'drop me',
          'scrobble.lb.enabled': true,
          'theme': 42,
        }),
        <String, Object?>{'name': 'Sana', 'language': 'en', 'theme': 42},
      );
      expect(backupProfileToRestore(null), isEmpty);
      expect(backupProfileToRestore('not a map'), isEmpty);
      expect(backupProfileToRestore(const <int>[]), isEmpty);
    });

    test('backupProfileToRestore drops non-scalar values', () {
      expect(
        backupProfileToRestore(<String, Object?>{
          'name': <String, Object?>{'nested': true},
        }),
        isEmpty,
      );
      expect(
        backupProfileToRestore(<String, Object?>{
          'name': <String>['a', 'b'],
          'theme': <int>[1, 2],
        }),
        <String, Object?>{
          'name': <String>['a', 'b'],
        },
      );
    });

    test('allowlist keys are the documented six', () {
      expect(kBackupProfileKeys, <String>[
        'sonata.profile.v1',
        'name',
        'language',
        'theme',
        'black',
        'dynamicColor',
      ]);
      expect(kSmartPlaylistsPrefsKey, 'smart.playlists.v1');
    });
  });

  group('backup smart value', () {
    test('raw string payload round-trips, empty drops', () {
      expect(backupSmartValue('{"rules":[]}'), '{"rules":[]}');
      expect(backupSmartValue(''), isNull);
    });

    test('map payload reads the prefs key', () {
      expect(
        backupSmartValue(<String, Object?>{kSmartPlaylistsPrefsKey: 'raw'}),
        'raw',
      );
      expect(
        backupSmartValue(<String, Object?>{kSmartPlaylistsPrefsKey: ''}),
        isNull,
      );
      expect(backupSmartValue(<String, Object?>{'other': 'x'}), isNull);
    });

    test('non-string payloads drop', () {
      expect(backupSmartValue(null), isNull);
      expect(backupSmartValue(42), isNull);
    });
  });

  group('backup section payload shaping', () {
    test('listenShapeFromAggregates feeds listensSection', () {
      final shaped = listenShapeFromAggregates(const <ListenAgg>[
        ListenAgg(
          trackId: 't1',
          count: 3,
          seconds: 540,
          lastMs: 1000,
          firstMs: 100,
        ),
        ListenAgg(
          trackId: 't2',
          count: 1,
          seconds: 200,
          lastMs: 2000,
          firstMs: 2000,
        ),
        ListenAgg(trackId: '', count: 9, seconds: 9, lastMs: 9, firstMs: 9),
      ]);
      expect(shaped.keys, <String>['t1', 't2']);
      expect(shaped['t1'], (count: 3, seconds: 540, lastMs: 1000));
      final section = listensSection(shaped);
      expect(section, <String, Object?>{
        't1': <String, Object?>{'count': 3, 'seconds': 540, 'lastMs': 1000},
        't2': <String, Object?>{'count': 1, 'seconds': 200, 'lastMs': 2000},
      });
    });

    test('bookmarksSectionPayload drops empties and copies', () {
      final source = <String, List<int>>{
        't1': <int>[1000, 2000],
        't2': <int>[],
      };
      final payload = bookmarksSectionPayload(source);
      expect(payload, <String, Object?>{
        't1': <int>[1000, 2000],
      });
      (payload['t1'] as List<int>).add(3000);
      expect(source['t1'], <int>[1000, 2000]);
    });
  });

  group('backup file helpers', () {
    test('export filename is sonata-backup-<date>.sonatabak', () {
      expect(
        backupExportFilename(DateTime(2026, 3, 5)),
        'sonata-backup-2026-03-05.sonatabak',
      );
      expect(
        backupExportFilename(DateTime(2026, 12, 25)),
        'sonata-backup-2026-12-25.sonatabak',
      );
    });

    test('date-time formatting zero-pads', () {
      expect(
        formatBackupDateTime(DateTime(2026, 1, 2, 3, 4)),
        '2026-01-02 03:04',
      );
    });

    test('encrypted flag peek reads header byte 5 bit 0', () {
      expect(
        backupBytesEncrypted(<int>[0x53, 0x4E, 0x42, 0x4B, 1, 0]),
        isFalse,
      );
      expect(backupBytesEncrypted(<int>[0x53, 0x4E, 0x42, 0x4B, 1, 1]), isTrue);
      expect(backupBytesEncrypted(<int>[0x53, 0x4E]), isFalse);
      expect(backupBytesEncrypted(const <int>[]), isFalse);
      // The peeked constant matches the backup format definition.
      expect(kBackupFlagEncrypted, 0x01);
    });
  });

  group('backup error + restore result text', () {
    test('wrong-password failures map to the password message', () {
      final error = FormatException(
        'Backup decryption failed: wrong password or corrupted data.',
      );
      expect(
        backupErrorText(error, arabic: false),
        'Wrong password or corrupted backup',
      );
      expect(backupErrorText(error, arabic: true), contains('كلمة المرور'));
    });

    test('other failures map to the generic message', () {
      expect(
        backupErrorText(Exception('disk full'), arabic: false),
        'Something went wrong. Please try again.',
      );
      expect(
        backupErrorText(Exception('disk full'), arabic: true),
        contains('تعذّر'),
      );
    });

    test('restoreResultText carries every count (EN)', () {
      final text = restoreResultText(
        playlists: 3,
        skippedTracks: 2,
        lyrics: 12,
        bookmarks: 4,
        listens: 20,
        profileKeys: 5,
        smart: true,
        arabic: false,
      );
      expect(text, contains('3 playlists'));
      expect(text, contains('2 tracks skipped'));
      expect(text, contains('12 lyrics'));
      expect(text, contains('4 bookmarks'));
      expect(text, contains('20 listen records'));
      expect(text, contains('profile (5 keys)'));
      expect(text, contains('smart playlists'));
    });

    test('restoreResultText omits smart when absent, AR variant', () {
      final en = restoreResultText(
        playlists: 0,
        skippedTracks: 0,
        lyrics: 0,
        bookmarks: 0,
        listens: 0,
        profileKeys: 0,
        smart: false,
        arabic: false,
      );
      expect(en, isNot(contains('smart')));
      final ar = restoreResultText(
        playlists: 1,
        skippedTracks: 0,
        lyrics: 2,
        bookmarks: 0,
        listens: 3,
        profileKeys: 1,
        smart: true,
        arabic: true,
      );
      expect(ar, contains('تمت الاستعادة'));
      expect(ar, contains('القوائم الذكية'));
    });
  });
}
