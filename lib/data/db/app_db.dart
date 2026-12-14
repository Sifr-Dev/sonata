import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_db.g.dart';

/// Lowercases, trims and collapses internal whitespace to single spaces.
///
/// Punctuation is preserved: this is a search/sort normalisation, not a
/// tokenisation (FTS5 tokenisation handles punctuation separately).
String normalizeTitle(String input) =>
    input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// [normalizeTitle] with a leading English article (`the`, `a`, `an`)
/// stripped, for title ordering: "The Wall" sorts under `w`, while
/// [titleNorm] still retains the full title for matching.
String sortTitleFor(String input) {
  final normalized = normalizeTitle(input);
  for (final article in const ['the ', 'an ', 'a ']) {
    if (normalized.startsWith(article)) {
      return normalized.substring(article.length);
    }
  }
  return normalized;
}

@DataClassName('TrackRow')
@TableIndex(name: 'tracks_available_ordinal', columns: {#available, #ordinal})
@TableIndex(name: 'tracks_sort_title', columns: {#sortTitle})
@TableIndex(name: 'tracks_title_norm', columns: {#titleNorm})
class Tracks extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get artistText => text().withDefault(const Constant(''))();
  TextColumn get albumText => text().withDefault(const Constant(''))();

  /// Legacy `Track` has no distinct album-artist field; the importer
  /// stores `''` here until a richer metadata source populates it.
  TextColumn get albumArtist => text().withDefault(const Constant(''))();
  TextColumn get composer => text().withDefault(const Constant(''))();
  TextColumn get genre => text().withDefault(const Constant(''))();
  IntColumn get year => integer().withDefault(const Constant(0))();
  IntColumn get trackNo => integer().withDefault(const Constant(0))();
  IntColumn get discNo => integer().withDefault(const Constant(0))();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();

  /// Display/stream URI as derived by `Track.uri` at import time
  /// (device tracks: the `content://` id; stream tracks: the URL).
  TextColumn get uri => text().withDefault(const Constant(''))();
  TextColumn get path => text().withDefault(const Constant(''))();
  IntColumn get modifiedMs => integer().withDefault(const Constant(0))();
  TextColumn get format => text().withDefault(const Constant(''))();
  IntColumn get bpm => integer().withDefault(const Constant(0))();

  /// `Source.name` from `lib/domain/track.dart` (`device`, `audius`, ...).
  /// Stored as text rather than the enum index so reordering the enum in
  /// the domain model can never silently rewrite stored rows.
  TextColumn get source => text()();
  BoolColumn get available => boolean().withDefault(const Constant(false))();
  IntColumn get ordinal => integer().withDefault(const Constant(0))();
  TextColumn get titleNorm => text()();
  TextColumn get sortTitle => text()();

  /// Lossless transition column: the exact legacy `songs.json` payload.
  /// Fields of `Track` not promoted to normalised columns above (`art`,
  /// `folder`, `size`, `url`, `file`, `bitrate`, `sampleRate`,
  /// `replayGainDb`) survive only here until the cutover promotes them,
  /// so a track rebuilt from `rawJson` compares equal to the original.
  TextColumn get rawJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PlaylistRow')
class Lists extends Table {
  /// `COLLATE NOCASE` matches the legacy schema, where playlist names
  /// are unique case-insensitively.
  TextColumn get name => text().collate(Collate.noCase)();

  @override
  Set<Column> get primaryKey => {name};
}

@DataClassName('ListEntryRow')
@TableIndex(name: 'list_entries_list_position', columns: {#listName, #position})
class ListEntries extends Table {
  TextColumn get listName => text()
      .collate(Collate.noCase)
      .references(Lists, #name, onDelete: KeyAction.cascade)();
  TextColumn get trackId =>
      text().references(Tracks, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {listName, trackId};
}

@DataClassName('ListenRow')
@TableIndex(
  name: 'listens_track_stamp',
  columns: {
    #trackId,
    IndexedColumn(#stamp, orderBy: OrderingMode.desc),
  },
)
class Listens extends Table {
  /// Surrogate key preserving the legacy row's rowid on import, which is
  /// what makes re-running the importer idempotent for this table (the
  /// legacy `listens` table has no primary key of its own).
  IntColumn get id => integer().autoIncrement()();
  TextColumn get trackId => text()();
  IntColumn get stamp => integer()();
  IntColumn get seconds => integer()();
}

@DataClassName('LyricRow')
class Lyrics extends Table {
  TextColumn get trackId => text()();

  /// Legacy `lyric.body`; `source`/`fetchedAt` are null for rows that
  /// originated in the sqflite schema (they had no such columns).
  TextColumn get body => text()();
  TextColumn get source => text().nullable()();
  IntColumn get fetchedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {trackId};
}

@DataClassName('BookmarkRow')
@TableIndex(name: 'bookmarks_track_ms', columns: {#trackId, #ms})
class Bookmarks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get trackId => text()();
  IntColumn get ms => integer()();
}

/// FTS5 setup SQL.
///
/// Choice: a *standalone* FTS5 table maintained by triggers, not an
/// external-content table over `tracks`.
///
/// `tracks` has a TEXT primary key, so its rowid is implicit and usable
/// as `content_rowid`, but the SQLite external-content recipe needs
/// special `'delete'`-command trigger bodies and interacts awkwardly
/// with `INSERT OR REPLACE` (which the importer uses for idempotence):
/// a REPLACE conflict deletes and re-inserts the row, and whether the
/// FTS shadow entries stay consistent depends on trigger firing rules
/// for REPLACE. A standalone table keyed by `tracks.rowid` via plain
/// AFTER INSERT/UPDATE/DELETE triggers behaves predictably for every
/// write path, its column names are decoupled from the normalised
/// `tracks` columns (`artist` in FTS vs `artist_text` in `tracks`), and
/// [AppDatabase.rebuildFts] can rebuild it wholesale after a bulk
/// import regardless of how the rows arrived. The cost is storing the
/// title/artist text twice, which is small for a music library index.
const _ftsCreateTable =
    "CREATE VIRTUAL TABLE IF NOT EXISTS tracks_fts USING fts5("
    "title, artist, tokenize='unicode61 remove_diacritics 2')";

const _ftsCreateTriggers = [
  'CREATE TRIGGER IF NOT EXISTS tracks_fts_ai AFTER INSERT ON tracks BEGIN '
      'INSERT INTO tracks_fts(rowid, title, artist) '
      'VALUES (new.rowid, new.title, new.artist_text); END',
  'CREATE TRIGGER IF NOT EXISTS tracks_fts_ad AFTER DELETE ON tracks BEGIN '
      'DELETE FROM tracks_fts WHERE rowid = old.rowid; END',
  'CREATE TRIGGER IF NOT EXISTS tracks_fts_au AFTER UPDATE ON tracks BEGIN '
      'DELETE FROM tracks_fts WHERE rowid = old.rowid; '
      'INSERT INTO tracks_fts(rowid, title, artist) '
      'VALUES (new.rowid, new.title, new.artist_text); END',
];

@DriftDatabase(tables: [Tracks, Lists, ListEntries, Listens, Lyrics, Bookmarks])
class AppDatabase extends _$AppDatabase {
  /// Opens the on-device database (`sonata.sqlite` in the application
  /// documents directory) in a background isolate via `drift_flutter`.
  ///
  /// Tests pass an explicit executor instead, e.g.
  /// `AppDatabase(NativeDatabase.memory())`, so this default is never
  /// evaluated there.
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'sonata'));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createFts();
    },
    // Schema v1 is the first Drift schema; there is nothing to upgrade
    // from yet. Future versions must add explicit steps here.
    onUpgrade: (m, from, to) async {},
    beforeOpen: (details) async {
      // Foreign keys (list_entries -> lists/tracks) are opt-in per
      // connection in SQLite.
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> _createFts() async {
    await customStatement(_ftsCreateTable);
    for (final trigger in _ftsCreateTriggers) {
      await customStatement(trigger);
    }
  }

  /// Rebuilds the standalone FTS index from `tracks`.
  ///
  /// Creating the table/triggers is idempotent, so this also repairs a
  /// database whose index was dropped or never populated. The importer
  /// calls this after a bulk load; direct writers are covered by the
  /// triggers installed in [migration].
  Future<void> rebuildFts() async {
    await _createFts();
    await customStatement('DELETE FROM tracks_fts');
    await customStatement(
      'INSERT INTO tracks_fts(rowid, title, artist) '
      'SELECT rowid, title, artist_text FROM tracks',
    );
  }

  /// Tracks matching an FTS5 `MATCH` query (e.g. a prefix query such as
  /// `moon*`), ordered by FTS relevance. The query is bound as a
  /// parameter; callers must not interpolate untrusted text into it
  /// beyond normal FTS5 syntax (tokenise/suffix `*` as needed).
  Future<List<TrackRow>> searchFts(String matchQuery) {
    return customSelect(
      'SELECT t.* FROM tracks_fts f JOIN tracks t ON t.rowid = f.rowid '
      'WHERE f.tracks_fts MATCH ? ORDER BY rank',
      variables: [Variable.withString(matchQuery)],
      readsFrom: {tracks},
    ).map((row) => tracks.map(row.data)).get();
  }
}
