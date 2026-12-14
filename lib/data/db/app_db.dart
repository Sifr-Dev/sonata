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

  /// Legacy `Track` has no distinct album-artist field. Schema v2 gives
  /// it a real mapping: the importer stores the legacy `rawJson`
  /// `albumArtist` value when present (non-empty), otherwise falls back
  /// to [artistText]; writers going through a bare `Track` likewise fall
  /// back to `Track.artist`. Read paths ignore it (there is no `Track`
  /// field to populate) until the domain model grows one.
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

  // --- Schema v2 promoted fields -------------------------------------
  // Every remaining `Track` field is now a column (see the field-by-field
  // inventory in `repositories.dart`). Column names follow the existing
  // convention (`durationMs`, `trackNo`, ...); the Drift getter names
  // below are the API, the snake_case SQL names are in
  // [trackV2AddColumns].

  /// `Track.art` (artwork path/URL).
  TextColumn get artPath => text().withDefault(const Constant(''))();

  /// `Track.folder`.
  TextColumn get folder => text().withDefault(const Constant(''))();

  /// `Track.size` (bytes).
  IntColumn get sizeBytes => integer().withDefault(const Constant(0))();

  /// `Track.url` (stream URL for non-device tracks).
  TextColumn get url => text().withDefault(const Constant(''))();

  /// `Track.file` (file name).
  TextColumn get fileName => text().withDefault(const Constant(''))();

  /// `Track.bitrate` (kbps).
  IntColumn get bitrate => integer().withDefault(const Constant(0))();

  /// `Track.sampleRate` (Hz).
  IntColumn get sampleRate => integer().withDefault(const Constant(0))();

  /// `Track.replayGainDb`.
  RealColumn get replayGainDb => real().withDefault(const Constant(0.0))();

  /// MusicBrainz identifiers as a JSON object string
  /// (`{"recording": "...", "album": "...", "artists": ["..."]}`).
  ///
  /// Schema room in this wave: `Track` has no MBID field and no
  /// Track-driven writer derives a value (the importer lifts a legacy
  /// rawJson `mbids` value when present). A future repair bot will
  /// write it directly (partial column update); read paths ignore it.
  TextColumn get mbids => text().nullable()();

  /// Lossless transition column: the exact legacy `songs.json` payload.
  ///
  /// Schema v1 kept it because `art`, `folder`, `size`, `url`, `file`,
  /// `bitrate`, `sampleRate` and `replayGainDb` lived only here. Schema
  /// v2 promotes all of them (above), so every `Track` field now has a
  /// column and no field is rawJson-only. The column is still written
  /// this wave (repository writes encode `Track.toJson()`; the importer
  /// preserves the exact legacy string) as round-trip safety while the
  /// read cutover settles. It may be dropped in a later schema once
  /// columns alone are proven authoritative (see `repositories.dart`).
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

/// Schema v1 -> v2 `ADD COLUMN` statements for `tracks`, in the order
/// they must run. Kept as an exposed const (not hidden inside the
/// migration) so tests can apply the exact migration SQL to a
/// hand-built v1 table without schema snapshots.
///
/// Defaults here must match the column defaults in [Tracks]: text
/// columns `''`, int/real columns `0`, [Tracks.mbids] nullable with no
/// default. Fresh installs never run these (v2 `CREATE TABLE` includes
/// the columns directly).
const trackV2AddColumns = <String>[
  "ALTER TABLE tracks ADD COLUMN art_path TEXT NOT NULL DEFAULT ''",
  "ALTER TABLE tracks ADD COLUMN folder TEXT NOT NULL DEFAULT ''",
  'ALTER TABLE tracks ADD COLUMN size_bytes INTEGER NOT NULL DEFAULT 0',
  "ALTER TABLE tracks ADD COLUMN url TEXT NOT NULL DEFAULT ''",
  "ALTER TABLE tracks ADD COLUMN file_name TEXT NOT NULL DEFAULT ''",
  'ALTER TABLE tracks ADD COLUMN bitrate INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE tracks ADD COLUMN sample_rate INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE tracks ADD COLUMN replay_gain_db REAL NOT NULL DEFAULT 0.0',
  'ALTER TABLE tracks ADD COLUMN mbids TEXT',
];

/// Schema v1 -> v2 backfill: copies the newly promoted fields out of
/// the lossless `rawJson` payload into the columns just added, so a
/// migrated row reads identically before and after the upgrade.
///
/// A bare `ADD COLUMN` would leave `''`/`0` defaults behind, and since
/// read mapping overlays columns on top of `rawJson` (columns win),
/// those defaults would silently erase `art`/`folder`/`size`/`url`/
/// `file`/`bitrate`/`sampleRate`/`replayGainDb` for every migrated
/// track. `json_valid` guards corrupt payloads (left at defaults);
/// `album_artist` follows the v2 rule (rawJson `albumArtist` when
/// present and non-empty, else the existing `artist_text`); `mbids` is
/// copied only when the legacy payload carries it as text/object/array
/// JSON, else left null.
// Raw strings: the JSON paths contain `$`, which would otherwise
// start Dart string interpolation.
const trackV2BackfillFromRawJson = <String>[
  'UPDATE tracks SET '
      r"art_path = COALESCE(json_extract(raw_json, '$.art'), ''), "
      r"folder = COALESCE(json_extract(raw_json, '$.folder'), ''), "
      r"size_bytes = COALESCE(CAST(json_extract(raw_json, '$.size') AS INTEGER), 0), "
      r"url = COALESCE(json_extract(raw_json, '$.url'), ''), "
      r"file_name = COALESCE(json_extract(raw_json, '$.file'), ''), "
      r"bitrate = COALESCE(CAST(json_extract(raw_json, '$.bitrate') AS INTEGER), 0), "
      r"sample_rate = COALESCE(CAST(json_extract(raw_json, '$.sampleRate') AS INTEGER), 0), "
      r"replay_gain_db = COALESCE(CAST(json_extract(raw_json, '$.replayGainDb') AS REAL), 0), "
      r'album_artist = CASE '
      r"WHEN json_extract(raw_json, '$.albumArtist') IS NOT NULL "
      r"AND json_extract(raw_json, '$.albumArtist') != '' "
      r"THEN json_extract(raw_json, '$.albumArtist') "
      'ELSE artist_text END, '
      r'mbids = CASE '
      r"WHEN json_type(raw_json, '$.mbids') IN ('text', 'object', 'array') "
      r"THEN CAST(json_extract(raw_json, '$.mbids') AS TEXT) "
      'ELSE NULL END '
      'WHERE raw_json IS NOT NULL AND json_valid(raw_json)',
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
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createFts();
    },
    // v1 -> v2: add the promoted `tracks` columns, then backfill them
    // from `rawJson` (see [trackV2AddColumns] /
    // [trackV2BackfillFromRawJson]). Only version 1 exists to upgrade
    // from; the `from < 2` guard keeps this correct if a v3 is added
    // later with its own step below it.
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        for (final statement in trackV2AddColumns) {
          await customStatement(statement);
        }
        for (final statement in trackV2BackfillFromRawJson) {
          await customStatement(statement);
        }
      }
    },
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
