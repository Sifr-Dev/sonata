import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/smart_playlists.dart' show ListenAgg;
import '../../domain/track.dart';
import '../library.dart' show Library;
import 'app_db.dart';

/// Wave 3 Drift repositories: the typed data-access layer over
/// [AppDatabase] that mirrors the legacy sqflite `Library`
/// (`lib/data/library.dart`) semantics, ready for the cutover wiring in
/// `main.dart`/`state.dart` (a later integration step, not done here).
///
/// ## Row <-> [Track] mapping (one deterministic rule)
///
/// Schema v2 promotes **every** [Track] field to a normalised column.
/// Field-by-field inventory (Track field -> column; every field is
/// promoted, none is rawJson-only after v2):
///
/// | Track field     | Column        | Track field     | Column          |
/// |-----------------|---------------|-----------------|----------------|
/// | id              | id            | genre           | genre           |
/// | title           | title         | file            | fileName        |
/// | artist          | artistText    | path            | path            |
/// | album           | albumText     | composer        | composer        |
/// | ms              | durationMs    | bpm             | bpm             |
/// | art             | artPath       | disc            | discNo          |
/// | folder          | folder        | bitrate         | bitrate         |
/// | format          | format        | sampleRate      | sampleRate      |
/// | year            | year          | replayGainDb    | replayGainDb    |
/// | number          | trackNo       | size            | sizeBytes       |
/// | modified        | modifiedMs    | url             | url             |
///
/// Mapping is therefore:
///
/// * **Write** ([trackToCompanion]): every promoted column above is
///   filled from the [Track], and `rawJson = jsonEncode(track.toJson())`
///   still carries the full lossless payload this wave (round-trip
///   safety while the read cutover settles; see `app_db.dart`).
///   `titleNorm`/`sortTitle` come from [normalizeTitle]/[sortTitleFor],
///   `ordinal = -modifiedMs` (legacy `Library.index` stored
///   `ordinal = -track.modified`, and `device()` ordered by
///   `ordinal, id`), and `source` is `track.source.name`.
///   `albumArtist` has no [Track] field (`Track.toJson()` emits no such
///   key), so a bare [Track] write stores the artist text as the
///   fallback; the optional `albumArtist` parameter (used by the
///   importer with the legacy rawJson value) wins when given. `mbids`
///   likewise has no [Track] field: writes store the optional `mbids`
///   parameter (null by default) — schema room for a future repair bot,
///   which will write the column directly.
/// * **Read** ([trackFromRow]): start from `Track.fromJson` decoded out of
///   `rawJson` when it is present and decodable, then **overlay every
///   promoted column** (the full inventory above) via [Track.copyWith].
///   Promoted columns win, so a writer that updates columns in place
///   (enrichment, future repair bot) is honoured even while `rawJson`
///   is stale. Because v2 columns alone now reconstruct the whole
///   [Track], a null/corrupt `rawJson` falls back to a columns-only
///   track (defaults `''`/`0` only where the columns themselves hold
///   the default) instead of throwing on a read.
/// * Columns that are **not** Track fields are ignored on read: `uri`
///   (derived display URI, [Track.uri] recomputes it from id/url),
///   `source` ([Track.source] derives it from the id prefix),
///   `albumArtist` and `mbids` (no [Track] field to populate), and the
///   storage bookkeeping columns `available`, `ordinal`, `titleNorm`,
///   `sortTitle`.
///
/// Because write-side columns carry every field and `rawJson` is a full
/// `toJson()` encode, a track round-trips with `==` equality (asserted
/// in tests), including for tracks imported by `importer.dart`, whose
/// `rawJson` is the exact legacy string and whose legacy row columns
/// (`modified`, `ordinal`, `available`) were already mapped onto the
/// same columns. Dropping `rawJson` later is safe once columns-only
/// reads are proven (the corrupt-rawJson fallback above is that proof);
/// until then writers keep it updated as a safety net.

/// Lifetime listen aggregate for one track, keyed by [trackId].
///
/// This is the repository-side shape of `smart_playlists.ListenAgg`:
/// that domain type intentionally has no track id (it is meant to be a
/// map value in `SmartInput.listens`), so the repository carries the id
/// alongside the same four counters plus [firstMs]. Convert with
/// [toAgg] to build a `SmartInput`:
///
/// ```dart
/// final input = SmartInput(
///   tracks: tracks,
///   listens: {for (final a in await listens.aggregates()) a.trackId: a.toAgg()},
///   nowMs: DateTime.now().millisecondsSinceEpoch,
/// );
/// ```
class ListenAggLike {
  const ListenAggLike({
    required this.trackId,
    required this.count,
    required this.seconds,
    required this.lastMs,
    this.firstMs = 0,
  });

  factory ListenAggLike.fromAgg(String trackId, ListenAgg agg) => ListenAggLike(
    trackId: trackId,
    count: agg.count,
    seconds: agg.seconds,
    lastMs: agg.lastMs,
    firstMs: agg.firstMs,
  );

  final String trackId;
  final int count;
  final int seconds;
  final int lastMs;
  final int firstMs;

  ListenAgg toAgg() => ListenAgg(
    count: count,
    seconds: seconds,
    lastMs: lastMs,
    firstMs: firstMs,
  );

  @override
  bool operator ==(Object other) =>
      other is ListenAggLike &&
      other.trackId == trackId &&
      other.count == count &&
      other.seconds == seconds &&
      other.lastMs == lastMs &&
      other.firstMs == firstMs;

  @override
  int get hashCode => Object.hash(trackId, count, seconds, lastMs, firstMs);

  @override
  String toString() =>
      'ListenAggLike(trackId: $trackId, count: $count, seconds: $seconds, '
      'lastMs: $lastMs, firstMs: $firstMs)';
}

/// Track catalogue access. Mirrors the `Library` song operations:
/// [available] is `Library.device()` (available-only, `ordinal, id`
/// order), [byId] is `Library.song()` (any cached track).
abstract class TrackRepository {
  /// Emits the available tracks (same order as [available]) now and
  /// whenever the `tracks` table changes.
  Stream<List<Track>> watchAvailable();

  /// Available tracks only, ordered by `ordinal` then `id` — i.e. by
  /// descending [Track.modified], as `Library.device()` did.
  Future<List<Track>> available();

  /// Any cached track by id, available or not; null when absent.
  Future<Track?> byId(String id);

  /// Prefix search over title+artist. The [query] is tokenised on
  /// non-word characters; every token becomes an FTS5 prefix term
  /// (`token*`) combined with `AND`, so multi-word queries must match
  /// every word and single words match by prefix. When FTS finds
  /// nothing, falls back to a substring `LIKE` over title/artist (see
  /// the implementation for the exact rules). Only available tracks
  /// are returned, mirroring the legacy in-memory search over
  /// `device()`. At most [limit] results; a non-positive limit or a
  /// query with no word tokens yields an empty list.
  Future<List<Track>> searchFts(String query, {int limit = 50});

  /// Inserts or replaces [tracks] wholesale (all fields, including
  /// `rawJson`), setting their availability to [available] (`true` by
  /// default, mirroring `Library.index`; pass `false` for
  /// cached-but-not-in-library tracks, mirroring `Library._cache`).
  /// Re-upserting an existing id overwrites its row, including its
  /// availability flag.
  Future<void> upsertAll(List<Track> tracks, {bool available = true});

  /// Sets the availability flag for one track; a no-op for unknown ids.
  Future<void> setAvailable(String id, bool available);
}

/// Playlist (list) access. Mirrors `Library.save`/`lists`/`delete`:
/// entries keep the order they were given, duplicate track ids keep
/// only their first occurrence, and the internal `@queue` session list
/// is hidden from [watchListNames] while remaining readable/writable
/// through [entries]/[replaceEntries].
abstract class PlaylistRepository {
  /// Emits playlist names now and on every change, ordered by name
  /// (legacy `lists()` ordered by `l.name`). The internal session list
  /// (`Library.session`, `@queue`) is excluded, exactly as legacy
  /// `lists()` excluded it unless `queue: true`; the favourites list
  /// (`Library.likes`, `♥`) is included when it exists.
  Stream<List<String>> watchListNames();

  /// Tracks in playlist [name], in stored position order; empty for an
  /// unknown list (or a list whose tracks were all removed).
  Future<List<Track>> entries(String name);

  /// Replaces the contents of [name] with [tracks], in order.
  ///
  /// Mirrors `Library.save`: the list row is created if missing,
  /// duplicates are de-duplicated keeping the first occurrence, and
  /// tracks not yet in the catalogue are cached with
  /// `available = false` (existing rows are left untouched, so an
  /// available device track stays available). Throws [ArgumentError]
  /// for a blank [name]; callers are expected to trim names first, as
  /// `state.dart`'s shelves notifier already does.
  Future<void> replaceEntries(String name, List<Track> tracks);

  /// Deletes a list and its entries. Mirroring `Library.delete`, the
  /// favourites list ([Library.likes]) and the session list
  /// ([Library.session]) are protected: deleting them is a no-op.
  Future<void> deleteList(String name);
}

/// Listen-history access. Mirrors `Library.record`/`history`/
/// `hourlyCounts`, except the caller supplies the stamp (legacy read
/// the wall clock inside `record`) so callers/tests are deterministic.
abstract class ListenRepository {
  /// Logs one listen of [seconds] for [trackId] at [stampMs] (epoch
  /// milliseconds). A non-positive [seconds] is a no-op, as in legacy.
  /// Unlike legacy `record`, this does not cache the track row — it has
  /// no [Track] to cache; callers should [TrackRepository.upsertAll]
  /// the track (e.g. with `available: false`) if it may be unknown.
  Future<void> record(String trackId, int seconds, int stampMs);

  /// One aggregate per listened track — count, total seconds, most and
  /// least recent stamp — from a single `GROUP BY track_id` query,
  /// ordered by most recent listen first (legacy `history` order).
  Future<List<ListenAggLike>> aggregates();

  /// Total listened seconds per hour of day, always 24 buckets in
  /// local time (legacy `hourlyCounts` semantics).
  Future<List<int>> hourlyCounts();
}

/// Cached-lyrics access. Mirrors `Library.lyrics`/`cacheLyrics`.
abstract class LyricsRepository {
  /// Cached lyric body for [trackId], or null when none is cached.
  Future<String?> cached(String trackId);

  /// Caches [body] for [id], replacing any previous entry. [source]
  /// (e.g. the provider name) is stored alongside, and the fetch stamp
  /// is set to now; re-caching without a [source] clears a previously
  /// stored one, matching the legacy schema which had no source at all.
  Future<void> cache(String id, String body, {String? source});
}

/// Per-track bookmark (position) access. Mirrors
/// `Library.addBookmark`/`bookmarks`/`deleteBookmark`.
abstract class BookmarkRepository {
  /// Bookmark positions for [id] in ascending order.
  Future<List<int>> forTrack(String id);

  /// Adds a bookmark at [ms]. Like legacy, this is a plain insert:
  /// duplicate positions are allowed (and [forTrack] will list them
  /// twice), while [remove] deletes every row at that position.
  Future<void> add(String id, int ms);

  /// Removes every bookmark at exactly [ms] for [id].
  Future<void> remove(String id, int ms);
}

/// Derived display URI for storage. Mirrors the importer's `_safeUri`:
/// `Track.uri` can throw for short/foreign Audius ids, in which case
/// the stream URL (or the id itself) is stored instead.
String _safeUri(Track track) {
  try {
    return track.uri.toString();
  } catch (_) {
    return track.url.isNotEmpty ? track.url : track.id;
  }
}

/// Maps a [Track] to its Drift row companion. See the mapping rules at
/// the top of this file. [ordinal] defaults to `-track.modified` (the
/// legacy `index` order); the playlist cache path passes `0` to mirror
/// legacy `Library._cache`.
///
/// [albumArtist] has no [Track] field: pass it to store an explicit
/// value (the importer passes the legacy rawJson `albumArtist`); when
/// omitted it falls back to `track.artist` (the v2 mapping rule:
/// rawJson `albumArtist` if present, else artist text — a bare [Track]
/// has no rawJson albumArtist, so the fallback applies). [mbids]
/// likewise has no [Track] field and defaults to null; it exists so a
/// future repair-bot writer can populate the schema-v2 column through
/// this mapping.
TracksCompanion trackToCompanion(
  Track track, {
  bool available = true,
  int? ordinal,
  String? albumArtist,
  String? mbids,
}) => TracksCompanion(
  id: Value(track.id),
  title: Value(track.title),
  artistText: Value(track.artist),
  albumText: Value(track.album),
  albumArtist: Value(albumArtist ?? track.artist),
  composer: Value(track.composer),
  genre: Value(track.genre),
  year: Value(track.year),
  trackNo: Value(track.number),
  discNo: Value(track.disc),
  durationMs: Value(track.ms),
  uri: Value(_safeUri(track)),
  path: Value(track.path),
  modifiedMs: Value(track.modified),
  format: Value(track.format),
  bpm: Value(track.bpm),
  artPath: Value(track.art),
  folder: Value(track.folder),
  sizeBytes: Value(track.size),
  url: Value(track.url),
  fileName: Value(track.file),
  bitrate: Value(track.bitrate),
  sampleRate: Value(track.sampleRate),
  replayGainDb: Value(track.replayGainDb),
  mbids: Value(mbids),
  source: Value(track.source.name),
  available: Value(available),
  ordinal: Value(ordinal ?? -track.modified),
  titleNorm: Value(normalizeTitle(track.title)),
  sortTitle: Value(sortTitleFor(track.title)),
  rawJson: Value(jsonEncode(track.toJson())),
);

/// Maps a stored row back to a [Track]. See the mapping rules at the
/// top of this file: `rawJson` base (when decodable), promoted columns
/// overlaid on top; columns-only fallback when `rawJson` is unusable.
Track trackFromRow(TrackRow row) {
  Track? base;
  final raw = row.rawJson;
  if (raw != null) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        base = Track.fromJson(decoded);
      }
    } catch (_) {
      base = null;
    }
  }
  // Schema v2: every Track field has a column, so the columns-only
  // fallback below reconstructs the complete track (and the overlay
  // covers the fields v1 could only take from rawJson).
  final fromColumns = Track(
    row.id,
    row.title,
    row.artistText,
    album: row.albumText,
    ms: row.durationMs,
    art: row.artPath,
    folder: row.folder,
    format: row.format,
    year: row.year,
    number: row.trackNo,
    modified: row.modifiedMs,
    size: row.sizeBytes,
    url: row.url,
    genre: row.genre,
    file: row.fileName,
    path: row.path,
    composer: row.composer,
    bpm: row.bpm,
    disc: row.discNo,
    bitrate: row.bitrate,
    sampleRate: row.sampleRate,
    replayGainDb: row.replayGainDb,
  );
  return (base ?? fromColumns).copyWith(
    id: row.id,
    title: row.title,
    artist: row.artistText,
    album: row.albumText,
    composer: row.composer,
    genre: row.genre,
    year: row.year,
    number: row.trackNo,
    disc: row.discNo,
    ms: row.durationMs,
    modified: row.modifiedMs,
    format: row.format,
    bpm: row.bpm,
    path: row.path,
    art: row.artPath,
    folder: row.folder,
    size: row.sizeBytes,
    url: row.url,
    file: row.fileName,
    bitrate: row.bitrate,
    sampleRate: row.sampleRate,
    replayGainDb: row.replayGainDb,
  );
}

/// Splits a free-text [query] into FTS-safe word tokens: runs of
/// letters/digits/underscore (Unicode-aware, so `hárbor` stays one
/// token and the FTS `unicode61` diacritic folding applies to it).
/// Everything else — whitespace, punctuation, FTS operators such as
/// quotes, `*` and `-` — acts as a separator, so the result can be
/// safely turned into `token*` prefix terms.
List<String> _ftsTokens(String query) => query
    .split(RegExp(r'[^\p{L}\p{N}_]+', unicode: true))
    .where((t) => t.isNotEmpty)
    .toList();

/// Drift-backed [TrackRepository] over `AppDatabase.tracks`.
class DriftTrackRepository implements TrackRepository {
  DriftTrackRepository(this.db);

  final AppDatabase db;

  @override
  Stream<List<Track>> watchAvailable() {
    final query = db.select(db.tracks)
      ..where((t) => t.available.equals(true))
      ..orderBy([
        (t) => OrderingTerm.asc(t.ordinal),
        (t) => OrderingTerm.asc(t.id),
      ]);
    return query.watch().map((rows) => [for (final r in rows) trackFromRow(r)]);
  }

  @override
  Future<List<Track>> available() async {
    final rows =
        await (db.select(db.tracks)
              ..where((t) => t.available.equals(true))
              ..orderBy([
                (t) => OrderingTerm.asc(t.ordinal),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
    return [for (final r in rows) trackFromRow(r)];
  }

  @override
  Future<Track?> byId(String id) async {
    final row = await (db.select(
      db.tracks,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : trackFromRow(row);
  }

  @override
  Future<List<Track>> searchFts(String query, {int limit = 50}) async {
    if (limit <= 0) return const [];
    final tokens = _ftsTokens(query);
    if (tokens.isEmpty) return const [];

    // Reuse the Wave 2 helper for the MATCH itself (rank-ordered). It
    // has no LIMIT or availability filter, so those are applied here;
    // that means all matches are fetched before limiting, which is
    // fine at library scale and keeps one authoritative FTS query.
    try {
      final match = tokens.map((t) => '$t*').join(' AND ');
      final rows = await db.searchFts(match);
      final hits = [
        for (final r in rows)
          if (r.available) trackFromRow(r),
      ];
      if (hits.isNotEmpty) return hits.take(limit).toList();
    } catch (_) {
      // A malformed MATCH must never fail a search box: fall through
      // to the LIKE path below.
    }
    return _likeFallback(tokens, limit);
  }

  /// Substring fallback used when FTS finds nothing (or errors): every
  /// token must occur (case-insensitively) in the title or the artist,
  /// mirroring the legacy `Track.matches` substring behaviour that
  /// catches mid-word substrings FTS prefix terms cannot. SQLite
  /// `LIKE`/`LOWER` fold ASCII only, so accented-case folding is
  /// best-effort here; tokens are letters/digits/underscore only (see
  /// [_ftsTokens]), so no `%`/`_` wildcard escaping is needed.
  /// Available-only, ordered by `ordinal, id` like the library list.
  Future<List<Track>> _likeFallback(List<String> tokens, int limit) async {
    final conditions = tokens
        .map((_) => '(LOWER(t.title) LIKE ? OR LOWER(t.artist_text) LIKE ?)')
        .join(' AND ');
    final variables = <Variable>[
      for (final t in tokens) ...[
        Variable.withString('%${t.toLowerCase()}%'),
        Variable.withString('%${t.toLowerCase()}%'),
      ],
      Variable.withInt(limit),
    ];
    final rows = await db
        .customSelect(
          'SELECT t.* FROM tracks t WHERE t.available = 1 '
          'AND $conditions ORDER BY t.ordinal, t.id LIMIT ?',
          variables: variables,
          readsFrom: {db.tracks},
        )
        .get();
    return [for (final r in rows) trackFromRow(db.tracks.map(r.data))];
  }

  @override
  Future<void> upsertAll(List<Track> tracks, {bool available = true}) async {
    if (tracks.isEmpty) return;
    await db.batch(
      (b) => b.insertAll(db.tracks, [
        for (final t in tracks) trackToCompanion(t, available: available),
      ], mode: InsertMode.insertOrReplace),
    );
  }

  @override
  Future<void> setAvailable(String id, bool available) async {
    await (db.update(db.tracks)..where((t) => t.id.equals(id))).write(
      TracksCompanion(available: Value(available)),
    );
  }
}

/// Drift-backed [PlaylistRepository] over `lists`/`list_entries`.
class DriftPlaylistRepository implements PlaylistRepository {
  DriftPlaylistRepository(this.db);

  final AppDatabase db;

  @override
  Stream<List<String>> watchListNames() {
    final query = db.select(db.lists)
      ..where((l) => l.name.equals(Library.session).not())
      ..orderBy([(l) => OrderingTerm.asc(l.name)]);
    return query.watch().map((rows) => [for (final r in rows) r.name]);
  }

  @override
  Future<List<Track>> entries(String name) async {
    final query =
        db.select(db.listEntries).join([
            innerJoin(
              db.tracks,
              db.tracks.id.equalsExp(db.listEntries.trackId),
            ),
          ])
          ..where(db.listEntries.listName.equals(name))
          ..orderBy([OrderingTerm.asc(db.listEntries.position)]);
    final rows = await query.get();
    return [for (final r in rows) trackFromRow(r.readTable(db.tracks))];
  }

  @override
  Future<void> replaceEntries(String name, List<Track> tracks) async {
    if (name.trim().isEmpty) {
      throw ArgumentError.value(
        name,
        'name',
        'playlist name must not be blank',
      );
    }
    final deduped = unique(tracks);
    await db.transaction(() async {
      await db
          .into(db.lists)
          .insert(
            ListsCompanion(name: Value(name)),
            mode: InsertMode.insertOrIgnore,
          );
      if (deduped.isNotEmpty) {
        // Mirror Library._cache: insert missing tracks as unavailable
        // with ordinal 0, never disturb an existing row.
        await db.batch(
          (b) => b.insertAll(db.tracks, [
            for (final t in deduped)
              trackToCompanion(t, available: false, ordinal: 0),
          ], mode: InsertMode.insertOrIgnore),
        );
      }
      await (db.delete(
        db.listEntries,
      )..where((e) => e.listName.equals(name))).go();
      if (deduped.isNotEmpty) {
        await db.batch(
          (b) => b.insertAll(db.listEntries, [
            for (final (i, t) in deduped.indexed)
              ListEntriesCompanion(
                listName: Value(name),
                trackId: Value(t.id),
                position: Value(i),
              ),
          ]),
        );
      }
    });
  }

  @override
  Future<void> deleteList(String name) async {
    // Mirror Library.delete: favourites and the session queue cannot
    // be deleted through this API.
    if (name == Library.likes || name == Library.session) return;
    await db.transaction(() async {
      await (db.delete(
        db.listEntries,
      )..where((e) => e.listName.equals(name))).go();
      await (db.delete(db.lists)..where((l) => l.name.equals(name))).go();
    });
  }
}

/// Drift-backed [ListenRepository] over `listens`.
class DriftListenRepository implements ListenRepository {
  DriftListenRepository(this.db);

  final AppDatabase db;

  @override
  Future<void> record(String trackId, int seconds, int stampMs) async {
    if (seconds <= 0) return;
    await db
        .into(db.listens)
        .insert(
          ListensCompanion(
            trackId: Value(trackId),
            stamp: Value(stampMs),
            seconds: Value(seconds),
          ),
        );
  }

  @override
  Future<List<ListenAggLike>> aggregates() async {
    final rows = await db
        .customSelect(
          'SELECT track_id, COUNT(*) AS n, COALESCE(SUM(seconds), 0) AS total, '
          'MIN(stamp) AS first_stamp, MAX(stamp) AS last_stamp '
          'FROM listens GROUP BY track_id ORDER BY last_stamp DESC',
        )
        .get();
    return [
      for (final r in rows)
        ListenAggLike(
          trackId: r.read<String>('track_id'),
          count: r.read<int>('n'),
          seconds: r.read<int>('total'),
          firstMs: r.read<int>('first_stamp'),
          lastMs: r.read<int>('last_stamp'),
        ),
    ];
  }

  @override
  Future<List<int>> hourlyCounts() async {
    // Same expression as legacy Library.hourlyCounts: local hour of
    // the listen stamp (`stamp/1000` truncates ms to unix seconds).
    final rows = await db
        .customSelect(
          "SELECT CAST(strftime('%H', stamp/1000, 'unixepoch', 'localtime') AS INTEGER) AS h, "
          'COALESCE(SUM(seconds), 0) AS s FROM listens GROUP BY h',
        )
        .get();
    final out = List<int>.filled(24, 0);
    for (final r in rows) {
      final h = r.read<int?>('h') ?? 0;
      if (h >= 0 && h < 24) out[h] = r.read<int>('s');
    }
    return out;
  }
}

/// Drift-backed [LyricsRepository] over `lyrics`.
class DriftLyricsRepository implements LyricsRepository {
  DriftLyricsRepository(this.db);

  final AppDatabase db;

  @override
  Future<String?> cached(String trackId) async {
    final row = await (db.select(
      db.lyrics,
    )..where((l) => l.trackId.equals(trackId))).getSingleOrNull();
    return row?.body;
  }

  @override
  Future<void> cache(String id, String body, {String? source}) async {
    await db
        .into(db.lyrics)
        .insert(
          LyricsCompanion(
            trackId: Value(id),
            body: Value(body),
            source: Value(source),
            fetchedAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
          mode: InsertMode.insertOrReplace,
        );
  }
}

/// Drift-backed [BookmarkRepository] over `bookmarks`.
class DriftBookmarkRepository implements BookmarkRepository {
  DriftBookmarkRepository(this.db);

  final AppDatabase db;

  @override
  Future<List<int>> forTrack(String id) async {
    final rows =
        await (db.select(db.bookmarks)
              ..where((b) => b.trackId.equals(id))
              ..orderBy([(b) => OrderingTerm.asc(b.ms)]))
            .get();
    return [for (final r in rows) r.ms];
  }

  @override
  Future<void> add(String id, int ms) async {
    await db
        .into(db.bookmarks)
        .insert(BookmarksCompanion(trackId: Value(id), ms: Value(ms)));
  }

  @override
  Future<void> remove(String id, int ms) async {
    await (db.delete(
      db.bookmarks,
    )..where((b) => b.trackId.equals(id) & b.ms.equals(ms))).go();
  }
}
