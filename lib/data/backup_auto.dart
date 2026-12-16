/// SNBK auto-backup scheduling + runner (Wave-6 exceed).
///
/// Pure due-logic plus a runner with injected collaborators
/// (section collector, byte writer, secure password store), so
/// the whole flow is unit-testable without Flutter or a device.
/// Production wiring lives in `core/providers.dart`
/// ([backupAutoRunnerProvider]) and fires once at app start.
library;

import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import 'backup.dart';

/// Prefs keys.
const String kBackupAutoEnabledKey = 'backup.auto.enabled.v1';
const String kBackupAutoIntervalDaysKey = 'backup.auto.intervalDays.v1';
const String kBackupAutoLastMsKey = 'backup.auto.lastMs.v1';
const String kBackupAutoLastSizeKey = 'backup.auto.lastSize.v1';

/// Secure-storage key for the auto-backup password (blank/absent =
/// plain backup written to app-private storage).
const String kBackupAutoPasswordKey = 'backup.auto.password';

/// Auto-backup file name inside the app documents directory.
const String kBackupAutoFileName = 'sonata-auto-backup.snbk';

/// Allowed intervals in days.
const List<int> kBackupAutoIntervalOptions = [7, 30];

/// Profile prefs keys collected into the settings section.
/// Mirrors `kBackupProfileKeys` in the settings UI (a test pins
/// the two lists equal so they cannot drift).
const List<String> kBackupAutoProfileKeys = <String>[
  'sonata.profile.v1',
  'name',
  'language',
  'theme',
  'black',
  'dynamicColor',
];

/// Clamps an interval to a supported option (default 30).
int clampBackupAutoIntervalDays(int days) =>
    kBackupAutoIntervalOptions.contains(days) ? days : 30;

/// Whether an auto-backup is due at [nowMs].
bool backupAutoDue({
  required bool enabled,
  required int intervalDays,
  required int? lastMs,
  required int nowMs,
}) {
  if (!enabled) return false;
  if (lastMs == null) return true;
  final intervalMs =
      clampBackupAutoIntervalDays(intervalDays) * Duration.millisecondsPerDay;
  return nowMs - lastMs >= intervalMs;
}

/// Outcome of a runner attempt.
enum BackupAutoResult { written, skippedDisabled, skippedNotDue, failed }

/// Collects backup sections (production: shelves + prefs + listens).
typedef BackupSectionCollector = Future<Map<String, Object?>> Function();

/// Writes backup bytes to the auto-backup file location.
typedef BackupByteWriter = Future<void> Function(Uint8List bytes);

/// Reads/writes the secure password slot (null = plain).
typedef BackupPasswordStore = Future<void> Function(String? password);

typedef BackupPasswordReader = Future<String?> Function();

/// Runs due/forced auto-backups.
class BackupAutoRunner {
  BackupAutoRunner({
    required this.prefs,
    required this.collectSections,
    required this.writeBytes,
    required this.readPassword,
    this.clockMs,
  });

  final SharedPreferences prefs;
  final BackupSectionCollector collectSections;
  final BackupByteWriter writeBytes;
  final BackupPasswordReader readPassword;
  final int Function()? clockMs;

  int _now() => clockMs?.call() ?? DateTime.now().millisecondsSinceEpoch;

  bool get enabled => prefs.getBool(kBackupAutoEnabledKey) ?? false;

  int get intervalDays => clampBackupAutoIntervalDays(
    prefs.getInt(kBackupAutoIntervalDaysKey) ?? 30,
  );

  int? get lastMs => prefs.getInt(kBackupAutoLastMsKey);

  int? get lastSize => prefs.getInt(kBackupAutoLastSizeKey);

  /// Runs only when enabled and due.
  Future<BackupAutoResult> runIfDue() async {
    if (!enabled) return BackupAutoResult.skippedDisabled;
    if (!backupAutoDue(
      enabled: true,
      intervalDays: intervalDays,
      lastMs: lastMs,
      nowMs: _now(),
    )) {
      return BackupAutoResult.skippedNotDue;
    }
    return runNow();
  }

  /// Always collects and writes a backup, updating last-run prefs.
  /// Failures are caught and reported as [BackupAutoResult.failed]
  /// (auto-backup must never crash app startup).
  Future<BackupAutoResult> runNow() async {
    try {
      final sections = await collectSections();
      final password = await readPassword();
      final bytes = await createBackup(
        sectionsData: sections,
        password: (password == null || password.isEmpty) ? null : password,
      );
      await writeBytes(bytes);
      await prefs.setInt(kBackupAutoLastMsKey, _now());
      await prefs.setInt(kBackupAutoLastSizeKey, bytes.length);
      return BackupAutoResult.written;
    } catch (_) {
      return BackupAutoResult.failed;
    }
  }
}

/// Settings-section payload from [prefs] restricted to
/// [kBackupAutoProfileKeys] (JSON-encodable scalars only).
Map<String, Object?> backupAutoSettingsSection(SharedPreferences prefs) {
  final out = <String, Object?>{};
  for (final key in kBackupAutoProfileKeys) {
    final value = prefs.get(key);
    if (value is String || value is bool || value is num) {
      out[key] = value;
    }
  }
  return out;
}
