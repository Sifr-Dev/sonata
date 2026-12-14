/// Startup reconciliation between the legacy sqflite store and Drift
/// (Wave 6 read cutover).
///
/// Dual-writes are unawaited and best-effort (see `Library.attachDrift`):
/// if the process dies mid-mirror, Drift can be left behind sqflite for
/// the writes that never landed. Before Drift reads are trusted,
/// `main()` compares counts on both sides; when Drift is behind it
/// re-runs the idempotent sqflite -> Drift importer once and verifies
/// again. This file holds the pure count comparison plus the
/// callback-driven orchestration so both are unit-testable without
/// either database.
library;

/// Whether Drift ([driftCount]) is behind sqflite ([sqCount]) for one
/// dimension. Strictly behind only: Drift being *ahead* does not trigger
/// a re-import, because the importer only inserts/replaces rows — it
/// cannot remove extra Drift rows, so re-importing could not fix an
/// ahead Drift anyway.
bool needsReconcile(int sqCount, int driftCount) => driftCount < sqCount;

/// Sqflite-vs-Drift counts for the two reconciled dimensions.
///
/// The track counts are *available* tracks (`Library.device().length`
/// vs `TrackRepository.available().length`). The listen counts are
/// distinct-track aggregate counts (`Library.history(0).length` vs
/// `ListenRepository.aggregates().length`), not total listen rows.
class ReconcileCounts {
  const ReconcileCounts({
    required this.sqTracks,
    required this.driftTracks,
    required this.sqListens,
    required this.driftListens,
  });

  final int sqTracks;
  final int driftTracks;
  final int sqListens;
  final int driftListens;

  bool get tracksBehind => needsReconcile(sqTracks, driftTracks);
  bool get listensBehind => needsReconcile(sqListens, driftListens);

  /// True when either dimension is behind and a re-import is needed.
  bool get isBehind => tracksBehind || listensBehind;

  Map<String, Object?> toJson() => {
    'sqTracks': sqTracks,
    'driftTracks': driftTracks,
    'sqListens': sqListens,
    'driftListens': driftListens,
  };

  @override
  String toString() => 'ReconcileCounts(${toJson()})';
}

/// Builds a [ReconcileCounts] from the four raw counts (see the class
/// docs for what each count measures). Pure: no I/O, no clocks.
ReconcileCounts reconcileCounts({
  required int sqTracks,
  required int driftTracks,
  required int sqListens,
  required int driftListens,
}) => ReconcileCounts(
  sqTracks: sqTracks,
  driftTracks: driftTracks,
  sqListens: sqListens,
  driftListens: driftListens,
);

/// Re-imports into Drift once if it is behind sqflite, then re-verifies.
///
/// [readCounts] supplies fresh counts (called once before and, only when
/// behind, once more after [reimport]); [reimport] is the idempotent
/// sqflite -> Drift importer run. Returns the verified counts. Throws
/// [StateError] when Drift is *still* behind after the single re-import
/// — callers (startup) treat that like any other Drift failure and fall
/// back to sqflite-only rather than trusting a lagging shadow copy.
Future<ReconcileCounts> reconcileDrift({
  required Future<ReconcileCounts> Function() readCounts,
  required Future<void> Function() reimport,
}) async {
  var counts = await readCounts();
  if (!counts.isBehind) return counts;
  await reimport();
  counts = await readCounts();
  if (counts.isBehind) {
    throw StateError(
      'Drift still behind sqflite after re-import: ${counts.toJson()}',
    );
  }
  return counts;
}
