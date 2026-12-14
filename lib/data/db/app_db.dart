import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_db.g.dart';

/// Diacritic folding for normalized (sort/search) keys: common Latin
/// accented letters fold to their ASCII base (æ→ae, ß→ss, …).
final Map<String, String> _foldMap = () {
  const groups = <String, String>{
    'a': 'àáâãäåāăąǎȁȃạảấầẩẫậắằẳẵặ',
    'e': 'èéêëēĕėęěȅȇẹẻẽếềểễệ',
    'i': 'ìíîïĩīĭįıǐȉȋịỉ',
    'o': 'òóôõöøōŏőơǒǿȍȏọỏốồổỗộớờởỡợ',
    'u': 'ùúûüũūŭůűųǔȕȗụủứừửữự',
    'y': 'ýÿŷỳỵỷỹ',
    'n': 'ñńņňŋ',
    'c': 'çćĉċč',
    's': 'śŝşšș',
    'z': 'źżž',
    'l': 'ĺļľŀł',
    'r': 'ŕŗřȑȓṛ',
    't': 'ṭťŧț',
    'd': 'đďɗ',
    'g': 'ĝğġģǧ',
    'h': 'ħḥ',
    'j': 'ĵ',
    'k': 'ķ',
    'm': 'ṃ',
    'b': 'ḅ',
    'p': 'ṗ',
    'ae': 'æ',
    'oe': 'œ',
    'ss': 'ß',
    'th': 'þ',
  };
  final map = <String, String>{};
  groups.forEach((replacement, chars) {
    for (final rune in chars.runes) {
      map[String.fromCharCode(rune)] = replacement;
    }
  });
  return map;
}();

/// Normalizes a title/artist/album for sort keys and substring search:
/// diacritics folded to ASCII, lower-cased, trimmed, and internal
/// whitespace collapsed to single spaces.
String normalizeTitle(String s) {
  final buf = StringBuffer();
  for (final rune in s.runes) {
    final ch = String.fromCharCode(rune);
    buf.write(_foldMap[ch] ?? _foldMap[ch.toLowerCase()] ?? ch);
  }
  return buf.toString().toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// [normalizeTitle] plus stripping one leading article (`the`, `a`, `an`
/// followed by a space), so "The Beatles" sorts under "beatles". A lone
/// article ("The") is kept as-is.
String sortTitleFor(String s) {
  var n = normalizeTitle(s);
  for (final article in const ['the ', 'a ', 'an ']) {
    if (n.startsWith(article) && n.length > article.length) {
      n = n.substring(article.length);
      break;
    }
  }
  return n;
}

List<String> _ftsTokens(String query) => query
    .trim()
    .split(RegExp(r'\s+'))
    .map((t) => t.replaceAll(RegExp(r'["*^()]'), '').trim())
    .where((t) => t.isNotEmpty)
    .toList();

String _escapeLike(String token) =>
    token.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');

@DataClassName('TrackRow')
@TableIndex(
  name: 'idx_tracks_available_ordinal',
  columns: {#available, #ordinal},
)
@TableIndex(name: 'idx_tracks_artist_title', columns: {#artistNorm, #titleNorm})
@TableIndex(
  name: 'idx_tracks_album_disc_number',
  columns: {#albumNorm, #disc, #number},
)
class Tracks extends Table {
  @override
  String get tableName => 'tracks';

  TextColumn get id => text()();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get artist => text().withDefault(const Constant(''))();
  TextColumn get album => text().withDefault(const Constant(''))();
  TextColumn get albumArtist => text().withDefault(const Constant(''))();
  TextColumn get composer => text().withDefault(const Constant(''))();
  TextColumn get genre => text().withDefault(const Constant(''))();
  IntColumn get ms => integer().withDefault(const Constant(0))();
  TextColumn get art => text().withDefault(const Constant(''))();
  TextColumn get folder => text().withDefault(const Constant(''))();
  TextColumn get format => text().withDefault(const Constant(''))();
  IntColumn get year => integer().withDefault(const Constant(0))();
  IntColumn get number => integer().withDefault(const Constant(0))();
  IntColumn get disc => integer().withDefault(const Constant(0))();
  IntColumn get modifiedMs => integer().withDefault(const Constant(0))();
  IntColumn get sizeBytes => integer().withDefault(const Constant(0))();
  TextColumn get url => text().withDefault(const Constant(''))();
  TextColumn get file => text().withDefault(const Constant(''))();
  TextColumn get path => text().withDefault(const Constant(''))();
  IntColumn get bpm => integer().withDefault(const Constant(0))();
  IntColumn get bitrate => integer().withDefault(const Constant(0))();
  IntColumn get sampleRate => integer().withDefault(const Constant(0))();
  RealColumn get replayGainDb => real().withDefault(const Constant(0.0))();
  IntColumn get rating => integer().nullable().customConstraint(
    'CHECK (rating IS NULL OR (rating >= 0 AND rating <= 100))',
  )();
  TextColumn get mbids => text().nullable()();

  /// Library membership/scan bookkeeping (not part of domain Track):
  /// unavailable rows are retained (playlists/stats may reference them)
  /// but hidden from the available library.
  BoolColumn get available => boolean().withDefault(const Constant(true))();

  /// Position within the available library (scan order).
  IntColumn get ordinal => integer().withDefault(const Constant(0))();

  /// Sort keys: [sortTitleFor] of artist / title / album respectively.
  TextColumn get artistNorm => text().withDefault(const Constant(''))();
  TextColumn get titleNorm => text().withDefault(const Constant(''))();
  TextColumn get albumNorm => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PlaylistRow')
class Lists extends Table {
  @override
  String get tableName => 'lists';

  /// Case-insensitive identity (COLLATE NOCASE): `Favs` and `favs` are
  /// the same list; first-inserted casing is retained.
  TextColumn get name => text().collate(Collate.noCase)();

  @override
  Set<Column> get primaryKey => {name};
}

@DataClassName('PlaylistEntryRow')
@TableIndex(name: 'idx_list_entries_list_pos', columns: {#listName, #position})
class ListEntries extends Table {
  @override
  String get tableName => 'list_entries';

  TextColumn get listName =>
      text().references(Lists, #name, onDelete: KeyAction.cascade)();
  TextColumn get trackId =>
      text().references(Tracks, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {listName, trackId};
}

/// Listen history. Deliberately no FK to tracks: listens may reference
/// ephemeral ids (radio/YouTube plays) that are not library rows.
@DataClassName('ListenRow')
@TableIndex(
  name: 'idx_listens_track_stamp',
  columns: {
    #trackId,
    IndexedColumn(#stamp, orderBy: OrderingMode.desc),
  },
)
class Listens extends Table {
  @override
  String get tableName => 'listens';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get trackId => text().withDefault(const Constant(''))();
  IntColumn get stamp => integer().withDefault(const Constant(0))();
  IntColumn get seconds => integer().withDefault(const Constant(0))();
}

/// Cached lyrics. No FK to tracks (see [Listens]).
@DataClassName('LyricsRow')
class Lyrics extends Table {
  @override
  String get tableName => 'lyrics';

  TextColumn get trackId => text()();
  TextColumn get body => text().withDefault(const Constant(''))();
  TextColumn get source => text().withDefault(const Constant(''))();
  IntColumn get fetchedAt => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {trackId};
}

/// User bookmarks (position marks). No FK to tracks (see [Listens]).
@DataClassName('BookmarkRow')
@TableIndex(name: 'idx_bookmarks_track_ms', columns: {#trackId, #ms})
class Bookmarks extends Table {
  @override
  String get tableName => 'bookmarks';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get trackId => text().withDefault(const Constant(''))();
  IntColumn get ms => integer().withDefault(const Constant(0))();
}

/// Per-pair / per-playlist transition rules. Null keys are wildcards:
/// (playlist, from, to) specific → (playlist, null, null) → (null, from,
/// to) → (null, null, null) global default. Note SQLite treats NULLs as
/// distinct in UNIQUE, so the repository upserts null-keyed rules
/// manually (find-then-insert/update) rather than relying on conflict
/// handling.
@DataClassName('TransitionRow')
class Transitions extends Table {
  @override
  String get tableName => 'transitions';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get playlist => text().nullable()();
  TextColumn get fromId => text().nullable()();
  TextColumn get toId => text().nullable()();
  TextColumn get mode => text().withDefault(const Constant('crossfade'))();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  TextColumn get curveIn => text().nullable()();
  TextColumn get curveOut => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {playlist, fromId, toId},
  ];
}

@DataClassName('ColorMemoryRow')
class ColorMemory extends Table {
  @override
  String get tableName => 'color_memory';

  TextColumn get albumKey => text()();
  IntColumn get seedArgb => integer().withDefault(const Constant(0))();
  IntColumn get updatedAt => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {albumKey};
}

/// Sonata database, schema v1.
///
/// Omission by design: there is no `rawJson` column — every piece of
/// metadata is a typed column (see [Tracks]).
@DriftDatabase(
  tables: [
    Tracks,
    Lists,
    ListEntries,
    Listens,
    Lyrics,
    Bookmarks,
    Transitions,
    ColorMemory,
  ],
)
class AppDatabase extends _$AppDatabase {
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
    // Drift routes both directions through onUpgrade. A downgrade
    // here means a pre-scrap WIP build wrote this same file
    // (`sonata.sqlite`) at user_version 2 with a different schema.
    // That data was orphaned by the rebuild (tracks re-index from
    // MediaStore on first scan); the default downgrade throws and
    // the app cannot start, so drop everything and recreate at v1.
    onUpgrade: (m, from, to) async {
      if (from < to) return;
      await customStatement('DROP TABLE IF EXISTS tracks_fts');
      for (final table in const [
        'list_entries',
        'bookmarks',
        'listens',
        'lyrics',
        'transitions',
        'color_memory',
        'lists',
        'tracks',
      ]) {
        await m.deleteTable(table);
      }
      await m.createAll();
      await _createFts();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> _createFts() async {
    await customStatement(
      "CREATE VIRTUAL TABLE IF NOT EXISTS tracks_fts "
      "USING fts5(title, artist, tokenize='unicode61 remove_diacritics 2')",
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS tracks_fts_ai AFTER INSERT ON tracks BEGIN '
      'INSERT INTO tracks_fts(rowid, title, artist) '
      'VALUES (new.rowid, new.title, new.artist); END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS tracks_fts_au AFTER UPDATE ON tracks BEGIN '
      'DELETE FROM tracks_fts WHERE rowid = old.rowid; '
      'INSERT INTO tracks_fts(rowid, title, artist) '
      'VALUES (new.rowid, new.title, new.artist); END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS tracks_fts_ad AFTER DELETE ON tracks BEGIN '
      'DELETE FROM tracks_fts WHERE rowid = old.rowid; END',
    );
  }

  /// Rebuilds the standalone FTS index from [Tracks] (recovery path if
  /// triggers are ever bypassed, e.g. bulk restore).
  Future<void> rebuildFts() async {
    await customStatement('DELETE FROM tracks_fts');
    await customStatement(
      'INSERT INTO tracks_fts(rowid, title, artist) '
      'SELECT rowid, title, artist FROM tracks',
    );
  }

  /// Full-text search over title+artist.
  ///
  /// Each whitespace token becomes a prefix term (`"token"*`) and tokens
  /// are ANDed; ordering is FTS rank (best first). When FTS finds nothing
  /// (e.g. the query is a mid-word substring, which prefix terms cannot
  /// match), falls back to a case-insensitive LIKE substring search over
  /// title/artist/album ordered by sort keys. Empty/whitespace queries
  /// and `limit <= 0` return an empty list.
  Future<List<TrackRow>> searchFts(String query, {int limit = 50}) async {
    if (limit <= 0) return const [];
    final tokens = _ftsTokens(query);
    if (tokens.isEmpty) return const [];

    var ids = <String>[];
    final match = tokens.map((t) => '"$t"*').join(' AND ');
    try {
      final rows = await customSelect(
        'SELECT t.id AS tid FROM tracks_fts '
        'JOIN tracks t ON t.rowid = tracks_fts.rowid '
        'WHERE tracks_fts MATCH ? ORDER BY rank LIMIT ?',
        variables: [Variable.withString(match), Variable.withInt(limit)],
        readsFrom: {tracks},
      ).get();
      ids = rows.map((r) => r.read<String>('tid')).toList();
    } on Exception {
      // Malformed MATCH (defensive; tokens are sanitized) — LIKE fallback.
      ids = [];
    }

    if (ids.isEmpty) {
      final params = <Variable<Object>>[];
      final conds = <String>[];
      for (final tok in tokens) {
        final p = '%${_escapeLike(tok)}%';
        conds.add(
          r"(t.title LIKE ? ESCAPE '\' OR t.artist LIKE ? ESCAPE '\' "
          r"OR t.album LIKE ? ESCAPE '\')",
        );
        params.addAll([
          Variable.withString(p),
          Variable.withString(p),
          Variable.withString(p),
        ]);
      }
      params.add(Variable.withInt(limit));
      final rows = await customSelect(
        'SELECT t.id AS tid FROM tracks t WHERE ${conds.join(' AND ')} '
        'ORDER BY t.artist_norm, t.title_norm LIMIT ?',
        variables: params,
        readsFrom: {tracks},
      ).get();
      ids = rows.map((r) => r.read<String>('tid')).toList();
    }

    if (ids.isEmpty) return const [];
    final found = await (select(tracks)..where((t) => t.id.isIn(ids))).get();
    final byId = {for (final row in found) row.id: row};
    return [
      for (final id in ids)
        if (byId[id] != null) byId[id]!,
    ];
  }
}
