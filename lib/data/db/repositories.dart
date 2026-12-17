import 'package:drift/drift.dart';

import '../../domain/track.dart';
import 'app_db.dart';

/// Library tracks. The `available` flag/ordinal columns live only in the
/// DB; available tracks are ordered by ordinal (scan order), then
/// artist/title sort keys.
abstract class TrackRepository {
  Stream<List<Track>> watchAvailable();
  Future<List<Track>> available();

  /// Tracks marked unavailable (files vanished from MediaStore).
  Future<List<Track>> unavailable();
  Future<Track?> byId(String id);

  /// FTS prefix search with LIKE fallback — see [AppDatabase.searchFts].
  Future<List<Track>> searchFts(String query, {int limit = 50});

  /// Inserts or updates [tracks] (de-duplicated by id, last wins).
  ///
  /// With [preserveEnrichment] (default), enrichment fields that the
  /// incoming row leaves unknown (rating/mbids null, bpm/bitrate/
  /// sampleRate/replayGainDb 0, file/path/art empty) keep the stored
  /// values, so a MediaStore rescan cannot erase user ratings or TagLib
  /// enrichment. Pass `preserveEnrichment: false` for a deliberate full
  /// overwrite (e.g. clearing a rating). Existing rows keep their
  /// `available` flag and ordinal; new rows start available with the
  /// next ordinal after the current maximum.
  Future<void> upsertAll(List<Track> tracks, {bool preserveEnrichment = true});

  /// Marks rows available/unavailable without deleting them (playlists
  /// and stats may still reference unavailable rows).
  Future<void> setAvailable(List<String> ids, bool available);
}

abstract class PlaylistRepository {
  Stream<List<String>> watchListNames();
  Future<List<String>> listNames();

  /// Tracks of [name] in position order. List names match
  /// case-insensitively. Missing lists yield an empty list.
  Future<List<Track>> entries(String name);
  Stream<List<Track>> watchEntries(String name);

  /// Replaces the whole contents of [name] in order. Duplicate track
  /// ids keep their first occurrence. The list is created when missing
  /// (first-inserted casing wins under COLLATE NOCASE). Referenced
  /// tracks are upserted first so the FKs hold.
  Future<void> replaceEntries(String name, List<Track> tracks);

  /// Deletes the list and (via FK cascade) its entries; tracks are kept.
  /// No-op for the reserved [kLikesList] / [kSessionList] names.
  Future<void> deleteList(String name);
}

/// One aggregated row of listen history (see [ListenRepository.aggregates]).
class ListenAgg {
  const ListenAgg({
    required this.trackId,
    required this.count,
    required this.seconds,
    required this.lastMs,
    required this.firstMs,
  });

  final String trackId;
  final int count;
  final int seconds;
  final int lastMs;
  final int firstMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ListenAgg &&
          other.trackId == trackId &&
          other.count == count &&
          other.seconds == seconds &&
          other.lastMs == lastMs &&
          other.firstMs == firstMs;

  @override
  int get hashCode =>
      Object.hashAll([trackId, count, seconds, lastMs, firstMs]);

  @override
  String toString() =>
      'ListenAgg($trackId, count: $count, seconds: $seconds, '
      'lastMs: $lastMs, firstMs: $firstMs)';
}

abstract class ListenRepository {
  /// Records one listen. [stampMs] defaults to now; [seconds] is how
  /// long the track actually played. Empty track ids are ignored.
  Future<void> record(String trackId, {int? stampMs, int seconds = 0});

  /// Per-track aggregates, most-played first (ties: most recent first),
  /// optionally restricted to stamps >= [sinceMs].
  Future<List<ListenAgg>> aggregates({int limit = 100, int sinceMs = 0});

  /// Listen counts per hour of day in local time: always 24 buckets,
  /// index = hour (0..23). Optionally restricted to stamps >= [sinceMs].
  Future<List<int>> hourlyCounts({int sinceMs = 0});

  /// Restores a backup aggregate for [trackId] (used by SNBK import):
  /// recreates [count] listen rows totaling [seconds] with the most
  /// recent stamp at [lastMs]. Count is clamped to 1..10000.
  Future<void> restoreAggregate(
    String trackId, {
    required int count,
    required int seconds,
    required int lastMs,
  });
}

class LyricsData {
  const LyricsData({
    required this.trackId,
    this.body = '',
    this.source = '',
    this.fetchedAtMs = 0,
  });

  final String trackId;
  final String body;
  final String source;
  final int fetchedAtMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsData &&
          other.trackId == trackId &&
          other.body == body &&
          other.source == source &&
          other.fetchedAtMs == fetchedAtMs;

  @override
  int get hashCode => Object.hashAll([trackId, body, source, fetchedAtMs]);

  @override
  String toString() =>
      'LyricsData($trackId, source: $source, ${body.length} chars)';
}

abstract class LyricsRepository {
  Future<LyricsData?> get(String trackId);
  Future<void> put(LyricsData lyrics);
  Future<void> remove(String trackId);

  /// All cached lyric bodies keyed by track id (empty bodies omitted);
  /// used by SNBK export.
  Future<Map<String, String>> allBodies();
}

class BookmarkData {
  const BookmarkData({
    required this.id,
    required this.trackId,
    required this.ms,
  });

  final int id;
  final String trackId;

  /// Position inside the track, in milliseconds.
  final int ms;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BookmarkData &&
          other.id == id &&
          other.trackId == trackId &&
          other.ms == ms;

  @override
  int get hashCode => Object.hashAll([id, trackId, ms]);

  @override
  String toString() => 'BookmarkData($id, $trackId @ $ms)';
}

abstract class BookmarkRepository {
  /// Adds a bookmark and returns its row id.
  Future<int> add(String trackId, int ms);
  Future<List<BookmarkData>> forTrack(String trackId);
  Future<void> remove(int id);
}

/// A transition rule. Null [playlist]/[fromId]/[toId] are wildcards.
class TransitionRule {
  const TransitionRule({
    required this.id,
    this.playlist,
    this.fromId,
    this.toId,
    required this.mode,
    this.durationMs = 0,
    this.curveIn,
    this.curveOut,
  });

  final int id;
  final String? playlist;
  final String? fromId;
  final String? toId;
  final String mode;
  final int durationMs;
  final String? curveIn;
  final String? curveOut;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TransitionRule &&
          other.id == id &&
          other.playlist == playlist &&
          other.fromId == fromId &&
          other.toId == toId &&
          other.mode == mode &&
          other.durationMs == durationMs &&
          other.curveIn == curveIn &&
          other.curveOut == curveOut;

  @override
  int get hashCode => Object.hashAll([
    id,
    playlist,
    fromId,
    toId,
    mode,
    durationMs,
    curveIn,
    curveOut,
  ]);

  @override
  String toString() =>
      'TransitionRule($id, playlist: $playlist, $fromId → $toId, '
      '$mode ${durationMs}ms)';
}

abstract class TransitionRepository {
  /// Inserts or updates the rule for the exact (playlist, fromId, toId)
  /// key triple (nulls are wildcards) and returns its row id.
  Future<int> upsertRule({
    String? playlist,
    String? fromId,
    String? toId,
    required String mode,
    int durationMs = 0,
    String? curveIn,
    String? curveOut,
  });

  Future<void> deleteRule(int id);

  /// Resolution chain, most specific first:
  /// 1. (playlist, fromId, toId) exact pair in this playlist
  /// 2. (playlist, null, null) playlist-generic
  /// 3. (null, fromId, toId) global pair
  /// 4. (null, null, null) global default
  /// Returns null when no level matches.
  Future<TransitionRule?> resolve({
    String? playlist,
    required String fromId,
    required String toId,
  });

  Future<List<TransitionRule>> listRules();
}

abstract class ColorMemoryRepository {
  Future<int?> seedFor(String albumKey);
  Future<void> put(String albumKey, int seedArgb, {int? updatedAtMs});
}

// ---------------------------------------------------------------------------
// Row <-> Track mapping (columns win — the DB row is the source of truth).
// ---------------------------------------------------------------------------

Track _trackFromRow(TrackRow r) => Track(
  id: r.id,
  title: r.title,
  artist: r.artist,
  album: r.album,
  albumArtist: r.albumArtist,
  composer: r.composer,
  genre: r.genre,
  ms: r.ms,
  art: r.art,
  folder: r.folder,
  format: r.format,
  year: r.year,
  number: r.number,
  disc: r.disc,
  modifiedMs: r.modifiedMs,
  sizeBytes: r.sizeBytes,
  url: r.url,
  file: r.file,
  path: r.path,
  bpm: r.bpm,
  bitrate: r.bitrate,
  sampleRate: r.sampleRate,
  replayGainDb: r.replayGainDb,
  rating: r.rating,
  mbids: r.mbids,
);

TracksCompanion _companionFor(
  Track t, {
  required bool available,
  required int ordinal,
}) => TracksCompanion.insert(
  id: t.id,
  title: Value(t.title),
  artist: Value(t.artist),
  album: Value(t.album),
  albumArtist: Value(t.albumArtist),
  composer: Value(t.composer),
  genre: Value(t.genre),
  ms: Value(t.ms),
  art: Value(t.art),
  folder: Value(t.folder),
  format: Value(t.format),
  year: Value(t.year),
  number: Value(t.number),
  disc: Value(t.disc),
  modifiedMs: Value(t.modifiedMs),
  sizeBytes: Value(t.sizeBytes),
  url: Value(t.url),
  file: Value(t.file),
  path: Value(t.path),
  bpm: Value(t.bpm),
  bitrate: Value(t.bitrate),
  sampleRate: Value(t.sampleRate),
  replayGainDb: Value(t.replayGainDb),
  rating: Value(t.rating),
  mbids: Value(t.mbids),
  available: Value(available),
  ordinal: Value(ordinal),
  artistNorm: Value(sortTitleFor(t.artist)),
  titleNorm: Value(sortTitleFor(t.title)),
  albumNorm: Value(sortTitleFor(t.album)),
);

Track _mergeEnrichment(Track existing, Track incoming) => Track(
  id: incoming.id,
  title: incoming.title,
  artist: incoming.artist,
  album: incoming.album,
  albumArtist: incoming.albumArtist,
  composer: incoming.composer,
  genre: incoming.genre,
  ms: incoming.ms,
  // Non-empty wins for artwork/file-system fields a scan may omit.
  art: incoming.art.isNotEmpty ? incoming.art : existing.art,
  folder: incoming.folder,
  format: incoming.format,
  year: incoming.year,
  number: incoming.number,
  disc: incoming.disc,
  modifiedMs: incoming.modifiedMs,
  sizeBytes: incoming.sizeBytes,
  url: incoming.url,
  file: incoming.file.isNotEmpty ? incoming.file : existing.file,
  path: incoming.path.isNotEmpty ? incoming.path : existing.path,
  bpm: incoming.bpm != 0 ? incoming.bpm : existing.bpm,
  bitrate: incoming.bitrate != 0 ? incoming.bitrate : existing.bitrate,
  sampleRate: incoming.sampleRate != 0
      ? incoming.sampleRate
      : existing.sampleRate,
  replayGainDb: incoming.replayGainDb != 0
      ? incoming.replayGainDb
      : existing.replayGainDb,
  rating: incoming.rating ?? existing.rating,
  mbids: (incoming.mbids != null && incoming.mbids!.isNotEmpty)
      ? incoming.mbids
      : existing.mbids,
);

/// Shared upsert core. Callers must run this inside a transaction.
Future<void> _upsertAllImpl(
  AppDatabase db,
  List<Track> tracks, {
  required bool preserveEnrichment,
}) async {
  if (tracks.isEmpty) return;
  // De-duplicate by id (last wins, first-seen order retained).
  final byIdInput = <String, Track>{for (final t in tracks) t.id: t};
  final incoming = byIdInput.values.toList();

  final existingRows = await (db.select(
    db.tracks,
  )..where((t) => t.id.isIn(byIdInput.keys.toList()))).get();
  final existingById = {for (final r in existingRows) r.id: r};

  final top =
      await (db.select(db.tracks)
            ..orderBy([(t) => OrderingTerm.desc(t.ordinal)])
            ..limit(1))
          .getSingleOrNull();
  var nextOrdinal = (top?.ordinal ?? -1) + 1;

  final companions = <TracksCompanion>[];
  for (final t in incoming) {
    final existing = existingById[t.id];
    final effective = (preserveEnrichment && existing != null)
        ? _mergeEnrichment(_trackFromRow(existing), t)
        : t;
    companions.add(
      _companionFor(
        effective,
        available: existing?.available ?? true,
        ordinal: existing?.ordinal ?? nextOrdinal++,
      ),
    );
  }
  await db.batch((b) {
    b.insertAllOnConflictUpdate(db.tracks, companions);
  });
}

// ---------------------------------------------------------------------------
// Drift implementations
// ---------------------------------------------------------------------------

class DriftTrackRepository implements TrackRepository {
  DriftTrackRepository(this._db);

  final AppDatabase _db;

  SimpleSelectStatement<$TracksTable, TrackRow> _availableQuery() =>
      _db.select(_db.tracks)
        ..where((t) => t.available.equals(true))
        ..orderBy([
          (t) => OrderingTerm.asc(t.ordinal),
          (t) => OrderingTerm.asc(t.artistNorm),
          (t) => OrderingTerm.asc(t.titleNorm),
          (t) => OrderingTerm.asc(t.id),
        ]);

  @override
  Stream<List<Track>> watchAvailable() =>
      _availableQuery().watch().map((rows) => rows.map(_trackFromRow).toList());

  @override
  Future<List<Track>> available() async =>
      (await _availableQuery().get()).map(_trackFromRow).toList();

  @override
  Future<List<Track>> unavailable() async {
    final rows =
        await (_db.select(_db.tracks)
              ..where((t) => t.available.equals(false))
              ..orderBy([
                (t) => OrderingTerm.asc(t.artistNorm),
                (t) => OrderingTerm.asc(t.titleNorm),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
    return rows.map(_trackFromRow).toList();
  }

  @override
  Future<Track?> byId(String id) async {
    final row = await (_db.select(
      _db.tracks,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : _trackFromRow(row);
  }

  @override
  Future<List<Track>> searchFts(String query, {int limit = 50}) async {
    final rows = await _db.searchFts(query, limit: limit);
    return rows.map(_trackFromRow).toList();
  }

  @override
  Future<void> upsertAll(
    List<Track> tracks, {
    bool preserveEnrichment = true,
  }) => _db.transaction(
    () => _upsertAllImpl(_db, tracks, preserveEnrichment: preserveEnrichment),
  );

  @override
  Future<void> setAvailable(List<String> ids, bool available) async {
    if (ids.isEmpty) return;
    await (_db.update(_db.tracks)..where((t) => t.id.isIn(ids))).write(
      TracksCompanion(available: Value(available)),
    );
  }
}

class DriftPlaylistRepository implements PlaylistRepository {
  DriftPlaylistRepository(this._db);

  final AppDatabase _db;

  @override
  Stream<List<String>> watchListNames() =>
      (_db.select(_db.lists)..orderBy([(t) => OrderingTerm.asc(t.name)]))
          .watch()
          .map((rows) => rows.map((r) => r.name).toList());

  @override
  Future<List<String>> listNames() async =>
      (await (_db.select(
            _db.lists,
          )..orderBy([(t) => OrderingTerm.asc(t.name)])).get())
          .map((r) => r.name)
          .toList();

  /// Resolves [name] to the stored list-name casing (lists.name is
  /// COLLATE NOCASE, but list_entries.list_name is not, so entry
  /// lookups must use the canonical casing to match case-insensitively).
  Future<String> _canonicalName(String name) async {
    final row = await (_db.select(
      _db.lists,
    )..where((l) => l.name.equals(name))).getSingleOrNull();
    return row?.name ?? name;
  }

  BaseSelectStatement<TypedResult> _entriesQuery(String name) =>
      _db.select(_db.listEntries).join([
          innerJoin(
            _db.tracks,
            _db.tracks.id.equalsExp(_db.listEntries.trackId),
          ),
        ])
        ..where(_db.listEntries.listName.equals(name))
        ..orderBy([OrderingTerm.asc(_db.listEntries.position)]);

  @override
  Future<List<Track>> entries(String name) async {
    final rows = await _entriesQuery(await _canonicalName(name)).get();
    return rows.map((r) => _trackFromRow(r.readTable(_db.tracks))).toList();
  }

  @override
  Stream<List<Track>> watchEntries(String name) async* {
    final canonical = await _canonicalName(name);
    yield* _entriesQuery(canonical).watch().map(
      (rows) =>
          rows.map((r) => _trackFromRow(r.readTable(_db.tracks))).toList(),
    );
  }

  @override
  Future<void> replaceEntries(String name, List<Track> tracks) async {
    final seen = <String>{};
    final unique = <Track>[];
    for (final t in tracks) {
      if (seen.add(t.id)) unique.add(t);
    }
    await _db.transaction(() async {
      await _upsertAllImpl(_db, unique, preserveEnrichment: true);
      // Canonicalize casing: lists.name is COLLATE NOCASE, so an existing
      // 'Favs' row matches 'favs'; entries store the existing casing so
      // the FK to lists(name) compares byte-for-byte.
      final existingList = await (_db.select(
        _db.lists,
      )..where((l) => l.name.equals(name))).getSingleOrNull();
      final canonical = existingList?.name ?? name;
      await _db
          .into(_db.lists)
          .insert(
            ListsCompanion.insert(name: canonical),
            mode: InsertMode.insertOrIgnore,
          );
      await (_db.delete(
        _db.listEntries,
      )..where((e) => e.listName.equals(canonical))).go();
      if (unique.isNotEmpty) {
        await _db.batch((b) {
          b.insertAll(_db.listEntries, [
            for (var i = 0; i < unique.length; i++)
              ListEntriesCompanion.insert(
                listName: canonical,
                trackId: unique[i].id,
                position: Value(i),
              ),
          ]);
        });
      }
    });
  }

  @override
  Future<void> deleteList(String name) async {
    if (name == kLikesList || name.toLowerCase() == kSessionList) return;
    // Entries disappear via ON DELETE CASCADE (foreign_keys = ON).
    await (_db.delete(_db.lists)..where((l) => l.name.equals(name))).go();
  }
}

int _rowInt(QueryRow row, String key) {
  final v = row.data[key];
  return v is num ? v.toInt() : int.parse('$v');
}

String _rowString(QueryRow row, String key) => '${row.data[key]}';

class DriftListenRepository implements ListenRepository {
  DriftListenRepository(this._db);

  final AppDatabase _db;

  @override
  Future<void> record(String trackId, {int? stampMs, int seconds = 0}) async {
    if (trackId.isEmpty) return;
    await _db
        .into(_db.listens)
        .insert(
          ListensCompanion.insert(
            trackId: Value(trackId),
            stamp: Value(stampMs ?? DateTime.now().millisecondsSinceEpoch),
            seconds: Value(seconds < 0 ? 0 : seconds),
          ),
        );
  }

  @override
  Future<List<ListenAgg>> aggregates({int limit = 100, int sinceMs = 0}) async {
    if (limit <= 0) return const [];
    final rows = await _db
        .customSelect(
          'SELECT track_id AS tid, COUNT(*) AS cnt, '
          'COALESCE(SUM(seconds), 0) AS secs, MAX(stamp) AS last_ms, '
          'MIN(stamp) AS first_ms FROM listens WHERE stamp >= ? '
          'GROUP BY track_id ORDER BY cnt DESC, last_ms DESC LIMIT ?',
          variables: [Variable.withInt(sinceMs), Variable.withInt(limit)],
          readsFrom: {_db.listens},
        )
        .get();
    return [
      for (final r in rows)
        ListenAgg(
          trackId: _rowString(r, 'tid'),
          count: _rowInt(r, 'cnt'),
          seconds: _rowInt(r, 'secs'),
          lastMs: _rowInt(r, 'last_ms'),
          firstMs: _rowInt(r, 'first_ms'),
        ),
    ];
  }

  @override
  Future<List<int>> hourlyCounts({int sinceMs = 0}) async {
    final rows = await _db
        .customSelect(
          "SELECT CAST(strftime('%H', stamp / 1000.0, 'unixepoch', 'localtime') "
          'AS INTEGER) AS h, COUNT(*) AS cnt FROM listens '
          'WHERE stamp >= ? GROUP BY h',
          variables: [Variable.withInt(sinceMs)],
          readsFrom: {_db.listens},
        )
        .get();
    final buckets = List<int>.filled(24, 0);
    for (final r in rows) {
      final h = _rowInt(r, 'h');
      if (h >= 0 && h < 24) buckets[h] = _rowInt(r, 'cnt');
    }
    return buckets;
  }

  @override
  Future<void> restoreAggregate(
    String trackId, {
    required int count,
    required int seconds,
    required int lastMs,
  }) async {
    if (trackId.isEmpty || count <= 0) return;
    final n = count.clamp(1, 10000);
    final totalSeconds = seconds < 0 ? 0 : seconds;
    final base = lastMs > 0 ? lastMs : DateTime.now().millisecondsSinceEpoch;
    final rows = <ListensCompanion>[
      for (var i = 0; i < n; i++)
        ListensCompanion.insert(
          trackId: Value(trackId),
          // Ascending stamps ending at [lastMs] so MAX(stamp) and
          // MIN(stamp) stay close to the original aggregate.
          stamp: Value(base - (n - 1 - i)),
          seconds: Value(totalSeconds ~/ n + (i < totalSeconds % n ? 1 : 0)),
        ),
    ];
    await _db.batch((batch) {
      batch.insertAll(_db.listens, rows);
    });
  }
}

class DriftLyricsRepository implements LyricsRepository {
  DriftLyricsRepository(this._db);

  final AppDatabase _db;

  @override
  Future<LyricsData?> get(String trackId) async {
    final row = await (_db.select(
      _db.lyrics,
    )..where((t) => t.trackId.equals(trackId))).getSingleOrNull();
    if (row == null) return null;
    return LyricsData(
      trackId: row.trackId,
      body: row.body,
      source: row.source,
      fetchedAtMs: row.fetchedAt,
    );
  }

  @override
  Future<void> put(LyricsData lyrics) => _db
      .into(_db.lyrics)
      .insertOnConflictUpdate(
        LyricsCompanion.insert(
          trackId: lyrics.trackId,
          body: Value(lyrics.body),
          source: Value(lyrics.source),
          fetchedAt: Value(lyrics.fetchedAtMs),
        ),
      );

  @override
  Future<void> remove(String trackId) =>
      (_db.delete(_db.lyrics)..where((t) => t.trackId.equals(trackId))).go();

  @override
  Future<Map<String, String>> allBodies() async {
    final rows = await _db.select(_db.lyrics).get();
    return {
      for (final r in rows)
        if (r.body.trim().isNotEmpty) r.trackId: r.body,
    };
  }
}

class DriftBookmarkRepository implements BookmarkRepository {
  DriftBookmarkRepository(this._db);

  final AppDatabase _db;

  @override
  Future<int> add(String trackId, int ms) => _db
      .into(_db.bookmarks)
      .insert(
        BookmarksCompanion.insert(
          trackId: Value(trackId),
          ms: Value(ms < 0 ? 0 : ms),
        ),
      );

  @override
  Future<List<BookmarkData>> forTrack(String trackId) async {
    final rows =
        await (_db.select(_db.bookmarks)
              ..where((t) => t.trackId.equals(trackId))
              ..orderBy([
                (t) => OrderingTerm.asc(t.ms),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
    return [
      for (final r in rows)
        BookmarkData(id: r.id, trackId: r.trackId, ms: r.ms),
    ];
  }

  @override
  Future<void> remove(int id) =>
      (_db.delete(_db.bookmarks)..where((t) => t.id.equals(id))).go();
}

TransitionRule _ruleFromRow(TransitionRow r) => TransitionRule(
  id: r.id,
  playlist: r.playlist,
  fromId: r.fromId,
  toId: r.toId,
  mode: r.mode,
  durationMs: r.durationMs,
  curveIn: r.curveIn,
  curveOut: r.curveOut,
);

Expression<bool> _eqOrNull(TextColumn column, String? value) =>
    value == null ? column.isNull() : column.equals(value);

class DriftTransitionRepository implements TransitionRepository {
  DriftTransitionRepository(this._db);

  final AppDatabase _db;

  Future<TransitionRow?> _find(
    String? playlist,
    String? fromId,
    String? toId,
  ) =>
      (_db.select(_db.transitions)..where(
            (t) =>
                _eqOrNull(t.playlist, playlist) &
                _eqOrNull(t.fromId, fromId) &
                _eqOrNull(t.toId, toId),
          ))
          .getSingleOrNull();

  @override
  Future<int> upsertRule({
    String? playlist,
    String? fromId,
    String? toId,
    required String mode,
    int durationMs = 0,
    String? curveIn,
    String? curveOut,
  }) => _db.transaction(() async {
    // Null-keyed rules cannot rely on the UNIQUE constraint (SQLite
    // treats NULLs as distinct), so look up manually first.
    final existing = await _find(playlist, fromId, toId);
    if (existing != null) {
      await (_db.update(
        _db.transitions,
      )..where((t) => t.id.equals(existing.id))).write(
        TransitionsCompanion(
          mode: Value(mode),
          durationMs: Value(durationMs),
          curveIn: Value(curveIn),
          curveOut: Value(curveOut),
        ),
      );
      return existing.id;
    }
    return _db
        .into(_db.transitions)
        .insert(
          TransitionsCompanion.insert(
            playlist: Value(playlist),
            fromId: Value(fromId),
            toId: Value(toId),
            mode: Value(mode),
            durationMs: Value(durationMs),
            curveIn: Value(curveIn),
            curveOut: Value(curveOut),
          ),
        );
  });

  @override
  Future<void> deleteRule(int id) =>
      (_db.delete(_db.transitions)..where((t) => t.id.equals(id))).go();

  @override
  Future<TransitionRule?> resolve({
    String? playlist,
    required String fromId,
    required String toId,
  }) async {
    final patterns = <({String? playlist, String? from, String? to})>[];
    void add(String? p, String? f, String? t) {
      final pattern = (playlist: p, from: f, to: t);
      if (!patterns.contains(pattern)) patterns.add(pattern);
    }

    add(playlist, fromId, toId); // exact pair in playlist
    add(playlist, null, null); // playlist-generic
    add(null, fromId, toId); // global pair
    add(null, null, null); // global default
    for (final p in patterns) {
      final row = await _find(p.playlist, p.from, p.to);
      if (row != null) return _ruleFromRow(row);
    }
    return null;
  }

  @override
  Future<List<TransitionRule>> listRules() async {
    final rows =
        await (_db.select(_db.transitions)..orderBy([
              (t) => OrderingTerm.asc(t.playlist),
              (t) => OrderingTerm.asc(t.fromId),
              (t) => OrderingTerm.asc(t.toId),
            ]))
            .get();
    return rows.map(_ruleFromRow).toList();
  }
}

class DriftColorMemoryRepository implements ColorMemoryRepository {
  DriftColorMemoryRepository(this._db);

  final AppDatabase _db;

  @override
  Future<int?> seedFor(String albumKey) async {
    final row = await (_db.select(
      _db.colorMemory,
    )..where((t) => t.albumKey.equals(albumKey))).getSingleOrNull();
    return row?.seedArgb;
  }

  @override
  Future<void> put(String albumKey, int seedArgb, {int? updatedAtMs}) => _db
      .into(_db.colorMemory)
      .insertOnConflictUpdate(
        ColorMemoryCompanion.insert(
          albumKey: albumKey,
          seedArgb: Value(seedArgb),
          updatedAt: Value(
            updatedAtMs ?? DateTime.now().millisecondsSinceEpoch,
          ),
        ),
      );
}
