import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

import '../../domain/track.dart';
import 'app_db.dart';
import 'repositories.dart';

/// Outcome of [importFromSqflite]: rows written per Drift table, plus
/// rows skipped per table (bad source row, or — for playlist entries —
/// a reference to a track/list that was not imported).
class ImportReport {
  const ImportReport({
    required this.tracks,
    required this.lists,
    required this.listEntries,
    required this.listens,
    required this.lyrics,
    required this.bookmarks,
    required this.skippedTracks,
    required this.skippedLists,
    required this.skippedListEntries,
    required this.skippedListens,
    required this.skippedLyrics,
    required this.skippedBookmarks,
  });

  final int tracks;
  final int lists;
  final int listEntries;
  final int listens;
  final int lyrics;
  final int bookmarks;
  final int skippedTracks;
  final int skippedLists;
  final int skippedListEntries;
  final int skippedListens;
  final int skippedLyrics;
  final int skippedBookmarks;

  int get skipped =>
      skippedTracks +
      skippedLists +
      skippedListEntries +
      skippedListens +
      skippedLyrics +
      skippedBookmarks;

  Map<String, int> toJson() => {
    'tracks': tracks,
    'lists': lists,
    'listEntries': listEntries,
    'listens': listens,
    'lyrics': lyrics,
    'bookmarks': bookmarks,
    'skippedTracks': skippedTracks,
    'skippedLists': skippedLists,
    'skippedListEntries': skippedListEntries,
    'skippedListens': skippedListens,
    'skippedLyrics': skippedLyrics,
    'skippedBookmarks': skippedBookmarks,
  };

  @override
  String toString() => 'ImportReport(${toJson()})';
}

/// Schema-v2 `albumArtist` for an imported track: the legacy payload's
/// `albumArtist` when it is a non-empty string, else the artist text.
/// (`Track` itself has no album-artist field, and `Track.fromJson`
/// ignores the extra key, so this reads the decoded legacy map.)
String _albumArtistFromRaw(Map<String, dynamic> decoded, Track track) {
  final value = decoded['albumArtist'];
  return value is String && value.isNotEmpty ? value : track.artist;
}

/// Schema-v2 `mbids` for an imported track: the legacy payload's
/// `mbids` value when present — verbatim when it is already a string,
/// JSON-encoded when it is an object/array — else null. Room for the
/// future repair bot; `Track` has no MBID field.
String? _mbidsFromRaw(Map<String, dynamic> decoded) {
  final value = decoded['mbids'];
  if (value is String) return value.isNotEmpty ? value : null;
  if (value is Map || value is List) return jsonEncode(value);
  return null;
}

int? _asInt(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  _ => null,
};

/// Copies the legacy sqflite database ([oldDb], schema v2 as created by
/// `Library.initialize`) into the Drift shadow database ([db]).
///
/// Semantics:
///
/// * Songs are decoded with `Track.fromJson` and stored both normalised
///   (see `Tracks` in `app_db.dart`) and losslessly in `rawJson` — the
///   exact legacy `songs.json` string, not a re-encode, so a track
///   rebuilt from `rawJson` is equal to the original. Legacy row columns
///   (`id`, `modified`, `ordinal`, `available`) are authoritative where
///   present; `Track` fields fill the metadata columns, including every
///   schema-v2 promoted column (`artPath`, `folder`, `sizeBytes`, `url`,
///   `fileName`, `bitrate`, `sampleRate`, `replayGainDb`). The mapping
///   itself is reused from `repositories.dart` (`trackToCompanion`, plus
///   companion overrides for the legacy-authoritative columns, the
///   exact raw string, and the rawJson-only `albumArtist`/`mbids`
///   values). Existing Drift v1 databases do not need this importer for
///   the v2 columns: the `AppDatabase` 1->2 migration backfills them
///   from `rawJson` in place (see `trackV2BackfillFromRawJson`).
/// * A single bad row never aborts the import: decoding/mapping is
///   wrapped per row and failures are counted as skipped for that
///   table. `Track.fromJson` force-casts, so malformed JSON types land
///   here rather than in a transaction.
/// * Playlist entries referencing a track (or list) that was not
///   imported are skipped and counted; entry order is preserved.
///   Listens/lyrics/bookmarks are imported regardless of whether their
///   track was imported, matching the legacy schema which declares no
///   foreign keys for them.
/// * The legacy `bookmarks` table is only created on the v1→v2 upgrade
///   path, so a missing table is treated as zero rows, not an error.
/// * Reading and writing are both paged/chunked by [chunkSize] rows
///   (one Drift batch — an implicit transaction — per chunk).
///   [onProgress] reports songs
///   examined vs total song rows after each chunk.
/// * Idempotent/resumable-ish: every write is insert-or-replace on the
///   table's primary key (tracks `id`, lists `name`, entries
///   `(listName, trackId)`, lyrics `trackId`), and listens/bookmarks
///   preserve the legacy rowid/`id` as their autoincrement key, so
///   re-running the whole import (or resuming after a crash between
///   chunks) converges to the same state instead of duplicating rows.
/// * The FTS index is rebuilt wholesale at the end via
///   `AppDatabase.rebuildFts`.
Future<ImportReport> importFromSqflite({
  required sqflite.Database oldDb,
  required AppDatabase db,
  int chunkSize = 500,
  void Function(int done, int total)? onProgress,
}) async {
  if (chunkSize <= 0) {
    throw ArgumentError.value(chunkSize, 'chunkSize', 'must be positive');
  }

  var tracks = 0;
  var skippedTracks = 0;
  var lists = 0;
  var skippedLists = 0;
  var listEntries = 0;
  var skippedListEntries = 0;
  var listens = 0;
  var skippedListens = 0;
  var lyrics = 0;
  var skippedLyrics = 0;
  var bookmarks = 0;
  var skippedBookmarks = 0;

  final importedTrackIds = <String>{};
  final importedListNamesLower = <String>{};

  Future<int> countRows(String table) async {
    final rows = await oldDb.rawQuery('SELECT COUNT(*) AS c FROM $table');
    return _asInt(rows.first['c']) ?? 0;
  }

  // --- Tracks (songs) -------------------------------------------------
  final totalTracks = await countRows('songs');
  if (totalTracks == 0) onProgress?.call(0, 0);
  var offset = 0;
  var examined = 0;
  while (true) {
    final rows = await oldDb.query(
      'songs',
      columns: ['id', 'json', 'modified', 'ordinal', 'available'],
      orderBy: 'id',
      limit: chunkSize,
      offset: offset,
    );
    if (rows.isEmpty) break;
    final companions = <TracksCompanion>[];
    for (final row in rows) {
      examined++;
      try {
        final rawJson = row['json'];
        if (rawJson is! String) {
          throw const FormatException('songs.json is not text');
        }
        final decoded = jsonDecode(rawJson);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('songs.json is not an object');
        }
        final track = Track.fromJson(decoded);
        final rowId = row['id'];
        final id = rowId is String ? rowId : track.id;
        // Reuse the repository mapping (all v1 + v2 promoted columns,
        // derived uri/source, titleNorm/sortTitle; albumArtist/mbids
        // passed in from the decoded legacy payload), then override
        // with the legacy-authoritative values: row id/modified/
        // ordinal/available and the exact legacy rawJson string.
        companions.add(
          trackToCompanion(
            track,
            albumArtist: _albumArtistFromRaw(decoded, track),
            mbids: _mbidsFromRaw(decoded),
          ).copyWith(
            id: Value(id),
            modifiedMs: Value(_asInt(row['modified']) ?? track.modified),
            available: Value((_asInt(row['available']) ?? 0) != 0),
            ordinal: Value(_asInt(row['ordinal']) ?? 0),
            rawJson: Value(rawJson),
          ),
        );
        importedTrackIds.add(id);
      } catch (_) {
        // The id is only recorded after the companion is built, so a
        // failed row never enters importedTrackIds.
        skippedTracks++;
      }
    }
    if (companions.isNotEmpty) {
      await db.batch(
        (b) => b.insertAll(
          db.tracks,
          companions,
          mode: InsertMode.insertOrReplace,
        ),
      );
      tracks += companions.length;
    }
    offset += rows.length;
    onProgress?.call(examined, totalTracks);
    if (rows.length < chunkSize) break;
  }

  // --- Playlists (lists) ----------------------------------------------
  offset = 0;
  while (true) {
    final rows = await oldDb.query(
      'lists',
      columns: ['name'],
      orderBy: 'name',
      limit: chunkSize,
      offset: offset,
    );
    if (rows.isEmpty) break;
    final companions = <ListsCompanion>[];
    for (final row in rows) {
      try {
        final name = row['name'];
        if (name is! String || name.isEmpty) {
          throw const FormatException('lists.name is not non-empty text');
        }
        companions.add(ListsCompanion(name: Value(name)));
        importedListNamesLower.add(name.toLowerCase());
      } catch (_) {
        skippedLists++;
      }
    }
    if (companions.isNotEmpty) {
      await db.batch(
        (b) =>
            b.insertAll(db.lists, companions, mode: InsertMode.insertOrReplace),
      );
      lists += companions.length;
    }
    offset += rows.length;
    if (rows.length < chunkSize) break;
  }

  // --- Playlist entries ------------------------------------------------
  offset = 0;
  while (true) {
    final rows = await oldDb.query(
      'entries',
      columns: ['name', 'id', 'position'],
      orderBy: 'name, position, id',
      limit: chunkSize,
      offset: offset,
    );
    if (rows.isEmpty) break;
    final companions = <ListEntriesCompanion>[];
    for (final row in rows) {
      try {
        final name = row['name'];
        final trackId = row['id'];
        final position = _asInt(row['position']);
        if (name is! String ||
            trackId is! String ||
            position == null ||
            !importedTrackIds.contains(trackId) ||
            !importedListNamesLower.contains(name.toLowerCase())) {
          throw const FormatException('entry reference not imported');
        }
        companions.add(
          ListEntriesCompanion(
            listName: Value(name),
            trackId: Value(trackId),
            position: Value(position),
          ),
        );
      } catch (_) {
        skippedListEntries++;
      }
    }
    if (companions.isNotEmpty) {
      await db.batch(
        (b) => b.insertAll(
          db.listEntries,
          companions,
          mode: InsertMode.insertOrReplace,
        ),
      );
      listEntries += companions.length;
    }
    offset += rows.length;
    if (rows.length < chunkSize) break;
  }

  // --- Listens ---------------------------------------------------------
  offset = 0;
  while (true) {
    final rows = await oldDb.query(
      'listens',
      columns: ['rowid', 'id', 'stamp', 'seconds'],
      orderBy: 'rowid',
      limit: chunkSize,
      offset: offset,
    );
    if (rows.isEmpty) break;
    final companions = <ListensCompanion>[];
    for (final row in rows) {
      try {
        final trackId = row['id'];
        final stamp = _asInt(row['stamp']);
        final seconds = _asInt(row['seconds']);
        if (trackId is! String || stamp == null || seconds == null) {
          throw const FormatException('bad listens row');
        }
        final rowid = _asInt(row['rowid']);
        companions.add(
          ListensCompanion(
            id: rowid == null ? const Value.absent() : Value(rowid),
            trackId: Value(trackId),
            stamp: Value(stamp),
            seconds: Value(seconds),
          ),
        );
      } catch (_) {
        skippedListens++;
      }
    }
    if (companions.isNotEmpty) {
      await db.batch(
        (b) => b.insertAll(
          db.listens,
          companions,
          mode: InsertMode.insertOrReplace,
        ),
      );
      listens += companions.length;
    }
    offset += rows.length;
    if (rows.length < chunkSize) break;
  }

  // --- Lyrics (legacy table name is singular: lyric) ------------------
  offset = 0;
  while (true) {
    final rows = await oldDb.query(
      'lyric',
      columns: ['id', 'body'],
      orderBy: 'id',
      limit: chunkSize,
      offset: offset,
    );
    if (rows.isEmpty) break;
    final companions = <LyricsCompanion>[];
    for (final row in rows) {
      try {
        final trackId = row['id'];
        final body = row['body'];
        if (trackId is! String || body is! String) {
          throw const FormatException('bad lyric row');
        }
        companions.add(
          LyricsCompanion(
            trackId: Value(trackId),
            body: Value(body),
            source: const Value<String?>(null),
            fetchedAt: const Value<int?>(null),
          ),
        );
      } catch (_) {
        skippedLyrics++;
      }
    }
    if (companions.isNotEmpty) {
      await db.batch(
        (b) => b.insertAll(
          db.lyrics,
          companions,
          mode: InsertMode.insertOrReplace,
        ),
      );
      lyrics += companions.length;
    }
    offset += rows.length;
    if (rows.length < chunkSize) break;
  }

  // --- Bookmarks -------------------------------------------------------
  // The table only exists in legacy DBs that took the v1->v2 upgrade
  // path (see Library.initialize/onUpgrade); treat its absence as an
  // empty table rather than failing the whole import.
  var bookmarksTableExists = true;
  try {
    await oldDb.query('bookmarks', columns: ['id'], limit: 1);
  } catch (_) {
    bookmarksTableExists = false;
  }
  if (bookmarksTableExists) {
    offset = 0;
    while (true) {
      final rows = await oldDb.query(
        'bookmarks',
        columns: ['id', 'track', 'ms'],
        orderBy: 'id',
        limit: chunkSize,
        offset: offset,
      );
      if (rows.isEmpty) break;
      final companions = <BookmarksCompanion>[];
      for (final row in rows) {
        try {
          final trackId = row['track'];
          final ms = _asInt(row['ms']);
          if (trackId is! String || ms == null) {
            throw const FormatException('bad bookmarks row');
          }
          final id = _asInt(row['id']);
          companions.add(
            BookmarksCompanion(
              id: id == null ? const Value.absent() : Value(id),
              trackId: Value(trackId),
              ms: Value(ms),
            ),
          );
        } catch (_) {
          skippedBookmarks++;
        }
      }
      if (companions.isNotEmpty) {
        await db.batch(
          (b) => b.insertAll(
            db.bookmarks,
            companions,
            mode: InsertMode.insertOrReplace,
          ),
        );
        bookmarks += companions.length;
      }
      offset += rows.length;
      if (rows.length < chunkSize) break;
    }
  }

  await db.rebuildFts();

  return ImportReport(
    tracks: tracks,
    lists: lists,
    listEntries: listEntries,
    listens: listens,
    lyrics: lyrics,
    bookmarks: bookmarks,
    skippedTracks: skippedTracks,
    skippedLists: skippedLists,
    skippedListEntries: skippedListEntries,
    skippedListens: skippedListens,
    skippedLyrics: skippedLyrics,
    skippedBookmarks: skippedBookmarks,
  );
}
