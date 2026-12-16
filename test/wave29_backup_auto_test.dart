import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/data/backup.dart';
import 'package:sonata/data/backup_auto.dart';
import 'package:sonata/ui/settings_view.dart' show kBackupProfileKeys;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('backupAutoDue', () {
    const day = Duration.millisecondsPerDay;

    test('disabled never due; never-run due; interval respected', () {
      expect(
        backupAutoDue(
          enabled: false,
          intervalDays: 7,
          lastMs: null,
          nowMs: 0,
        ),
        isFalse,
      );
      expect(
        backupAutoDue(enabled: true, intervalDays: 7, lastMs: null, nowMs: 0),
        isTrue,
      );
      expect(
        backupAutoDue(
          enabled: true,
          intervalDays: 7,
          lastMs: 0,
          nowMs: 6 * day,
        ),
        isFalse,
      );
      expect(
        backupAutoDue(
          enabled: true,
          intervalDays: 7,
          lastMs: 0,
          nowMs: 7 * day,
        ),
        isTrue,
      );
    });

    test('clampBackupAutoIntervalDays', () {
      expect(clampBackupAutoIntervalDays(7), 7);
      expect(clampBackupAutoIntervalDays(30), 30);
      expect(clampBackupAutoIntervalDays(1), 30);
      expect(clampBackupAutoIntervalDays(-3), 30);
    });
  });

  group('profile keys drift guard', () {
    test('data-layer keys match settings UI keys', () {
      expect(kBackupAutoProfileKeys, kBackupProfileKeys);
    });
  });

  group('BackupAutoRunner', () {
    Future<SharedPreferences> prefsWith(Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
      return SharedPreferences.getInstance();
    }

    test('runIfDue writes, stamps prefs, and bytes restore', () async {
      final prefs = await prefsWith({
        kBackupAutoEnabledKey: true,
        kBackupAutoIntervalDaysKey: 7,
      });
      Uint8List? written;
      final runner = BackupAutoRunner(
        prefs: prefs,
        collectSections: () async => {
          'settings': {'name': 'Test'},
          'playlists': {
            'Mix': {
              'trackIds': ['t1'],
            },
          },
        },
        writeBytes: (bytes) async => written = bytes,
        readPassword: () async => null,
        clockMs: () => 1700000000000,
      );
      expect(await runner.runIfDue(), BackupAutoResult.written);
      expect(written, isNotNull);
      expect(prefs.getInt(kBackupAutoLastMsKey), 1700000000000);
      expect(prefs.getInt(kBackupAutoLastSizeKey), written!.length);
      // Not due again immediately.
      expect(await runner.runIfDue(), BackupAutoResult.skippedNotDue);
      // Bytes are a valid plain SNBK backup.
      final plan = await planRestore(written!);
      expect(plan.availableSections, containsAll(['settings', 'playlists']));
      expect(plan.encrypted, isFalse);
    });

    test('disabled runner skips without collecting', () async {
      final prefs = await prefsWith({});
      var collected = false;
      final runner = BackupAutoRunner(
        prefs: prefs,
        collectSections: () async {
          collected = true;
          return {};
        },
        writeBytes: (_) async {},
        readPassword: () async => null,
      );
      expect(await runner.runIfDue(), BackupAutoResult.skippedDisabled);
      expect(collected, isFalse);
    });

    test('stored password encrypts the written backup', () async {
      final prefs = await prefsWith({kBackupAutoEnabledKey: true});
      Uint8List? written;
      final runner = BackupAutoRunner(
        prefs: prefs,
        collectSections: () async => {
          'settings': {'name': 'Secret'},
        },
        writeBytes: (bytes) async => written = bytes,
        readPassword: () async => 'hunter2',
        clockMs: () => 1700000000000,
      );
      expect(await runner.runNow(), BackupAutoResult.written);
      final plan = await planRestore(written!, password: 'hunter2');
      expect(plan.encrypted, isTrue);
      expect(
        (plan.sections['settings'] as Map)['name'],
        'Secret',
      );
    });

    test('collector failure reports failed, never throws', () async {
      final prefs = await prefsWith({kBackupAutoEnabledKey: true});
      final runner = BackupAutoRunner(
        prefs: prefs,
        collectSections: () async => throw StateError('db gone'),
        writeBytes: (_) async {},
        readPassword: () async => null,
      );
      expect(await runner.runNow(), BackupAutoResult.failed);
      expect(prefs.getInt(kBackupAutoLastMsKey), isNull);
    });

    test('settings section filters to profile keys + scalars', () async {
      final prefs = await prefsWith({
        'name': 'N',
        'theme': 'dark',
        'unrelated.key': 'should-not-appear',
        'black': true,
      });
      final section = backupAutoSettingsSection(prefs);
      expect(section, {'name': 'N', 'theme': 'dark', 'black': true});
    });
  });
}
