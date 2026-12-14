import 'package:sqflite/sqflite.dart' as sqflite;

import 'app_db.dart';
import 'importer.dart';

/// Outcome of [ensureImported].
///
/// [tracks]..[bookmarks] are always the row counts found in the Drift
/// database after the call (read back from `AppDatabase`, not copied
/// from the importer's own tally), so a skipped run reports the same
/// shape as a freshly imported one. [legacyTracks] is the `songs` row
/// count read from the legacy database and is null when the import was
/// skipped (the legacy database is not even opened in that case);
/// [importReport] is the importer's per-table tally, likewise null
/// when skipped.
class MigrationReport {
  const MigrationReport({
    required this.alreadyImported,
    required this.tracks,
    required this.lists,
    required this.listEntries,
    required this.listens,
    required this.lyrics,
    required this.bookmarks,
    this.legacyTracks,
    this.importReport,
  });

  /// True when [ensureImported] found the migration already done and
  /// skipped the import entirely.
  final bool alreadyImported;

  /// Row counts in the Drift database after the call.
  final int tracks;
  final int lists;
  final int listEntries;
  final int listens;
  final int lyrics;
  final int bookmarks;

  /// Legacy `songs` row count, when an import ran; null when skipped.
  final int? legacyTracks;

  /// Per-table import tally (written/skipped), null when skipped.
  final ImportReport? importReport;

  Map<String, Object?> toJson() => {
    'alreadyImported': alreadyImported,
    'tracks': tracks,
    'lists': lists,
    'listEntries': listEntries,
    'listens': listens,
    'lyrics': lyrics,
    'bookmarks': bookmarks,
    'legacyTracks': legacyTracks,
    'import': importReport?.toJson(),
  };

  @override
  String toString() => 'MigrationReport(${toJson()})';
}

Future<int> _driftCount(AppDatabase db, String table) async {
  // `table` is always one of the fixed literals below, never user input.
  final rows = await db.customSelect('SELECT COUNT(*) AS c FROM $table').get();
  return rows.first.read<int>('c');
}

Future<int> _legacyCount(sqflite.Database db, String table) async {
  final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM $table');
  final value = rows.first['c'];
  return value is int ? value : (value as num?)?.toInt() ?? 0;
}

/// Runs the one-time sqflite -> Drift import, unless it already ran.
///
/// Contract:
///
/// * When [isDone] returns true the import is skipped without opening
///   the legacy database at all, and the returned [MigrationReport]
///   carries `alreadyImported: true` with counts read from [db].
/// * Otherwise the legacy database is obtained from [openLegacy], its
///   per-table row counts are read, the whole legacy database is
///   imported via [importFromSqflite] (forwarding [onProgress], which
///   reports songs examined vs total), and the Drift counts are then
///   verified table by table: for each table the expected Drift count
///   is `legacyRows - importerSkippedRows` (bad legacy rows the importer
///   deliberately skipped cannot appear in Drift). The legacy
///   `bookmarks` table may legitimately not exist (only created on the
///   v1->v2 upgrade path) and counts as zero rows on both sides.
/// * [markDone] is called **only after verification passes**. On any
///   mismatch a [StateError] describing every mismatching table is
///   thrown and [markDone] is *not* called, so the next launch retries
///   the (idempotent) import instead of trusting a bad shadow copy.
///   If [markDone] itself throws, that error propagates and the next
///   launch simply re-runs the idempotent import.
///
/// Preconditions and ownership:
///
/// * [db] is expected to be fresh, or the product of a previous
///   partial/complete import of the *same* legacy database (both are
///   fine because the importer is idempotent). Pre-existing Drift rows
///   that did not come from this legacy source make the verification
///   counts mismatch and fail the gate loudly rather than silently
///   merging two libraries — so run this before any repository writes
///   at cutover.
/// * [openLegacy] must return a freshly opened database owned by this
///   call: the gate closes it (best-effort) when finished, success or
///   failure. It is only called when the import is actually needed.
Future<MigrationReport> ensureImported({
  required Future<sqflite.Database> Function() openLegacy,
  required AppDatabase db,
  required Future<bool> Function() isDone,
  required Future<void> Function() markDone,
  void Function(int, int)? onProgress,
}) async {
  MigrationReport report({
    bool alreadyImported = false,
    ImportReport? import,
    int? legacyTracks,
    required Map<String, int> counts,
  }) => MigrationReport(
    alreadyImported: alreadyImported,
    tracks: counts['tracks']!,
    lists: counts['lists']!,
    listEntries: counts['listEntries']!,
    listens: counts['listens']!,
    lyrics: counts['lyrics']!,
    bookmarks: counts['bookmarks']!,
    legacyTracks: legacyTracks,
    importReport: import,
  );

  Future<Map<String, int>> driftCounts() async => {
    'tracks': await _driftCount(db, 'tracks'),
    'lists': await _driftCount(db, 'lists'),
    'listEntries': await _driftCount(db, 'list_entries'),
    'listens': await _driftCount(db, 'listens'),
    'lyrics': await _driftCount(db, 'lyrics'),
    'bookmarks': await _driftCount(db, 'bookmarks'),
  };

  if (await isDone()) {
    return report(alreadyImported: true, counts: await driftCounts());
  }

  final legacy = await openLegacy();
  try {
    final legacyCounts = <String, int>{
      'tracks': await _legacyCount(legacy, 'songs'),
      'lists': await _legacyCount(legacy, 'lists'),
      'listEntries': await _legacyCount(legacy, 'entries'),
      'listens': await _legacyCount(legacy, 'listens'),
      'lyrics': await _legacyCount(legacy, 'lyric'),
      // Only exists on the v1->v2 upgrade path; absent means zero rows,
      // mirroring the importer's treatment.
      'bookmarks': await _legacyCountOrZero(legacy, 'bookmarks'),
    };

    final import = await importFromSqflite(
      oldDb: legacy,
      db: db,
      onProgress: onProgress,
    );

    final counts = await driftCounts();
    final skipped = <String, int>{
      'tracks': import.skippedTracks,
      'lists': import.skippedLists,
      'listEntries': import.skippedListEntries,
      'listens': import.skippedListens,
      'lyrics': import.skippedLyrics,
      'bookmarks': import.skippedBookmarks,
    };
    final mismatches = <String>[
      for (final table in counts.keys)
        if (counts[table] != legacyCounts[table]! - skipped[table]!)
          '$table: expected ${legacyCounts[table]! - skipped[table]!} '
              '(legacy ${legacyCounts[table]}, skipped ${skipped[table]}), '
              'found ${counts[table]}',
    ];
    if (mismatches.isNotEmpty) {
      throw StateError(
        'Migration verification failed (${mismatches.join('; ')}); '
        'not marking imported',
      );
    }

    await markDone();
    return report(
      counts: counts,
      import: import,
      legacyTracks: legacyCounts['tracks'],
    );
  } finally {
    try {
      await legacy.close();
    } catch (_) {
      // Best-effort: a close failure must not mask the import result.
    }
  }
}

Future<int> _legacyCountOrZero(sqflite.Database db, String table) async {
  try {
    return await _legacyCount(db, table);
  } catch (_) {
    return 0;
  }
}
