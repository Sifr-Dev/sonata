import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../domain/track.dart';
import 'catalog.dart' show Failure;
import 'db/repositories.dart';

class DeviceMusic {
  static const channel = MethodChannel('sonata/library');

  /// Opens the system all-files-access screen so MP3 tags can be written
  /// into the files themselves. Returns whether access is already held.
  Future<bool> requestAllFiles() async =>
      await channel.invokeMethod<bool>('allFiles') ?? false;

  Future<List<Track>?> scan({required bool prompt}) async {
    if (await channel.invokeMethod<bool>('access', prompt) != true) return null;
    final rows = await channel.invokeListMethod<Map>('scan');
    return rows!
        .map((m) => Track.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<Uint8List?> artwork(String id, {int size = 720}) =>
      channel.invokeMethod<Uint8List>('cover', {'id': id, 'size': size});

  /// RMS peaks (80 buckets, 0..1) decoded natively; empty on failure.
  Future<List<double>> waveform(String id) async {
    final raw = await channel.invokeListMethod<num>('waveform', id);
    return raw?.map((n) => n.toDouble()).toList() ?? const <double>[];
  }

  Future<List<Track>> scanVideos() async {
    if (await channel.invokeMethod<bool>('access', false) != true) {
      throw Failure.access;
    }
    final rows = await channel.invokeListMethod<Map>('scanVideos');
    return rows!
        .map((m) => Track.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Current MediaStore generation for the primary external volume
  /// (the one the audio scan reads). 0 means unknown (channel
  /// unavailable, older native side, or any error); callers must never
  /// skip a scan on 0. See [shouldSkipScan].
  Future<int> generation() async {
    try {
      return (await channel.invokeMethod<num>('mediaGeneration'))?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static const _tagChannel = MethodChannel('sonata/tags');

  /// Rewrites the file's own ID3 tags (MP3). Returns false when the file
  /// is read-only for the app; the library-index edit still applies.
  Future<bool> writeTags(Track track) async {
    try {
      return await _tagChannel.invokeMethod<bool>('writeTags', {
            'uri': track.id,
            'title': track.title,
            'artist': track.artist,
            'album': track.album,
            'genre': track.genre,
            'year': track.year,
            'format': track.format,
            'composer': track.composer,
            'bpm': track.bpm,
            'track': track.number,
            'disc': track.disc,
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }
}

/// Modified stamps (MediaStore `DATE_MODIFIED`) by track id.
Map<String, int> modifiedById(List<Track> tracks) => {
  for (final t in tracks) t.id: t.modified,
};

/// Scanned tracks needing (re-)enrichment: new ids, or a modified stamp
/// differing from the stored track. Unchanged tracks are left out — their
/// stored rows already carry TagLib enrichment (see [Library.index]).
List<Track> pathsNeedingEnrichment(List<Track> scanned, List<Track> existing) {
  final known = modifiedById(existing);
  return scanned
      .where((t) => known[t.id] != t.modified)
      .toList(growable: false);
}

/// Whether a MediaStore + TagLib rescan can be skipped: the generation is
/// known (non-zero; 0 means unavailable), unchanged since the last
/// successful scan, and the library is already populated.
bool shouldSkipScan(int generation, int? lastGeneration, bool hasTracks) =>
    hasTracks &&
    generation != 0 &&
    lastGeneration != null &&
    generation == lastGeneration;

typedef Playlists = Map<String, List<Track>>;
typedef Listen = ({Track track, int count, int seconds, int last});

class Library {
  Library(this.db);
  final Database db;

  /// Drift repositories for best-effort dual-writes (see [attachDrift]).
  /// Null until attached, and for any repo not passed to [attachDrift].
  TrackRepository? _driftTracks;
  PlaylistRepository? _driftPlaylists;
  ListenRepository? _driftListens;
  LyricsRepository? _driftLyrics;
  BookmarkRepository? _driftBookmarks;

  /// Attaches Drift repositories that mirror every successful sqflite
  /// write from now on (Wave 5 dual-write cutover prep: writes go to
  /// both stores, reads still come from sqflite in this slice).
  ///
  /// Each omitted/null repo stays detached; calling again replaces the
  /// previous set wholesale. With no repos attached (the default) there
  /// is zero behaviour change. Attached mirrors are unawaited and
  /// best-effort: failures are swallowed and never break or delay the
  /// sqflite path. Callers (main) must run the one-time sqflite -> Drift
  /// import before attaching, so Drift starts as a faithful copy.
  void attachDrift({
    TrackRepository? tracks,
    PlaylistRepository? playlists,
    ListenRepository? listens,
    LyricsRepository? lyrics,
    BookmarkRepository? bookmarks,
  }) {
    _driftTracks = tracks;
    _driftPlaylists = playlists;
    _driftListens = listens;
    _driftLyrics = lyrics;
    _driftBookmarks = bookmarks;
  }

  /// Schedules a dual-write unawaited; any error is swallowed so a
  /// Drift failure can never fail or delay the sqflite operation that
  /// triggered it (that operation has already committed by then).
  void _dualWrite(Future<void> Function() write) {
    unawaited(() async {
      try {
        await write();
      } catch (_) {
        // Best-effort mirror: sqflite remains authoritative this slice.
      }
    }());
  }

  Future<void> _mirrorIndex(Set<String> previouslyKnown) async {
    final repo = _driftTracks;
    if (repo == null) return;
    final current = await device();
    await repo.upsertAll(current, available: true);
    final currentIds = {for (final t in current) t.id};
    for (final id in previouslyKnown.difference(currentIds)) {
      await repo.setAvailable(id, false);
    }
  }

  Future<void> _mirrorUpdateMetadata(Track track) async {
    final repo = _driftTracks;
    if (repo == null) return;
    // byId existence check first: preserve Drift availability for a
    // known row (available() membership is the only availability
    // signal the repository exposes).
    final existing = await repo.byId(track.id);
    if (existing == null) {
      // No Drift row yet: fall back to the sqflite row just updated.
      // No sqflite row either means updateMetadata was a no-op there,
      // so mirror that instead of inventing a Drift track.
      final rows = await db.query(
        'songs',
        columns: ['available'],
        where: 'id=?',
        whereArgs: [track.id],
        limit: 1,
      );
      if (rows.isEmpty) return;
      await repo.upsertAll([track], available: rows.first['available'] == 1);
      return;
    }
    final wasAvailable = (await repo.available()).any((t) => t.id == track.id);
    await repo.upsertAll([track], available: wasAvailable);
  }

  Future<void> _mirrorSave(String name, List<Track> tracks) async {
    final repo = _driftPlaylists;
    if (repo == null) return;
    await repo.replaceEntries(name, tracks);
  }

  Future<void> _mirrorDelete(String name) async {
    final repo = _driftPlaylists;
    if (repo == null) return;
    // deleteList itself guards the likes/session lists, like delete().
    await repo.deleteList(name);
  }

  Future<void> _mirrorRecord(Track track, int seconds, int nowMs) async {
    final listensRepo = _driftListens;
    if (listensRepo != null) {
      await listensRepo.record(track.id, seconds, nowMs);
    }
    // ListenRepository.record does not cache the track (it has none),
    // so cache an unknown track as unavailable, mirroring _cache().
    final tracksRepo = _driftTracks;
    if (tracksRepo != null && await tracksRepo.byId(track.id) == null) {
      await tracksRepo.upsertAll([track], available: false);
    }
  }

  Future<void> _mirrorCacheLyrics(String id, String body) async {
    final repo = _driftLyrics;
    if (repo == null) return;
    await repo.cache(id, body);
  }

  Future<void> _mirrorAddBookmark(String trackId, int ms) async {
    final repo = _driftBookmarks;
    if (repo == null) return;
    await repo.add(trackId, ms);
  }

  Future<void> _mirrorDeleteBookmark(String trackId, int ms) async {
    final repo = _driftBookmarks;
    if (repo == null) return;
    await repo.remove(trackId, ms);
  }

  static Future<Library> open() async => Library(
    await openDatabase(
      p.join(await getDatabasesPath(), 'sonata.db'),
      version: 2,
      onCreate: initialize,
      onUpgrade: (db, old, _) async {
        if (old < 2) {
          await db.execute(
            'CREATE TABLE IF NOT EXISTS bookmarks(id INTEGER PRIMARY KEY AUTOINCREMENT, track TEXT NOT NULL, ms INTEGER NOT NULL)',
          );
        }
      },
    ),
  );
  static Future<void> initialize(Database db, int version) async {
    await db.execute(
      'CREATE TABLE songs(id TEXT PRIMARY KEY, json TEXT NOT NULL, modified INTEGER NOT NULL, ordinal INTEGER NOT NULL, available INTEGER NOT NULL)',
    );
    await db.execute('CREATE INDEX shelf ON songs(available, ordinal)');
    await db.execute(
      'CREATE TABLE lists(name TEXT PRIMARY KEY COLLATE NOCASE)',
    );
    await db.execute(
      'CREATE TABLE entries(name TEXT NOT NULL COLLATE NOCASE, id TEXT NOT NULL, position INTEGER NOT NULL, PRIMARY KEY(name,id))',
    );
    await db.execute('CREATE INDEX sequence ON entries(name,position)');
    await db.execute(
      'CREATE TABLE listens(id TEXT NOT NULL, stamp INTEGER NOT NULL, seconds INTEGER NOT NULL)',
    );
    await db.execute('CREATE INDEX byDate ON listens(stamp,id)');
    await db.execute(
      'CREATE TABLE lyric(id TEXT PRIMARY KEY, body TEXT NOT NULL)',
    );
    await db.insert('lists', {'name': likes});
  }

  static const likes = '♥', session = '@queue';
  static Track _read(Map row) => Track.fromJson(jsonDecode(row['json']));
  Future<void> index(List<Track> tracks) async {
    // Pre-index available ids, captured inside the transaction from
    // the same `known` map the sqflite diff uses (only when attached).
    Set<String>? previouslyKnown;
    await db.transaction((tx) async {
      final known = {
        for (final row in await tx.query(
          'songs',
          columns: ['id', 'modified', 'json'],
          where: 'available=1',
        ))
          row['id']: row,
      };
      if (_driftTracks != null) {
        previouslyKnown = known.keys.whereType<String>().toSet();
      }
      final batch = tx.batch();
      for (final t in tracks) {
        // Seen tracks leave [known] either way, so they stay available;
        // only ids never seen below are marked unavailable.
        final existing = known.remove(t.id);
        // Cheap pre-check: unchanged file (same modified stamp) keeps the
        // stored row verbatim, with no jsonEncode compare. This preserves
        // TagLib enrichment and metadata edits (updateMetadata writes only
        // json) when a rescan carries the plain MediaStore row for an
        // unchanged file — exactly what diff-before-TagLib sends. Changed
        // rows (different modified) take the replace path below, unchanged.
        if (existing != null && existing['modified'] == t.modified) {
          continue;
        }
        batch.insert('songs', {
          'id': t.id,
          'json': jsonEncode(t.toJson()),
          'modified': t.modified,
          'ordinal': -t.modified,
          'available': 1,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final id in known.keys) {
        batch.update('songs', {'available': 0}, where: 'id=?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    });
    final before = previouslyKnown;
    if (before != null) {
      _dualWrite(() => _mirrorIndex(before));
    }
  }

  /// Persists display metadata edits for an indexed track. The next
  /// MediaStore scan keeps the edit until the underlying file changes.
  Future<void> updateMetadata(Track track) async {
    await db.update(
      'songs',
      {'json': jsonEncode(track.toJson())},
      where: 'id=?',
      whereArgs: [track.id],
    );
    _dualWrite(() => _mirrorUpdateMetadata(track));
  }

  Future<List<Track>> device() async => (await db.query(
    'songs',
    columns: ['json'],
    where: 'available=1',
    orderBy: 'ordinal,id',
  )).map(_read).toList();

  /// Any cached track by id, including stream tracks (YouTube, radio,
  /// server) cached when played or saved with available=0.
  Future<Track?> song(String id) async {
    final rows = await db.query(
      'songs',
      columns: ['json'],
      where: 'id=?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _read(rows.first);
  }

  static void _cache(Batch b, Track t) {
    b.insert('songs', {
      'id': t.id,
      'json': jsonEncode(t.toJson()),
      'modified': t.modified,
      'ordinal': 0,
      'available': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> save(String name, List<Track> tracks) async {
    await db.transaction((tx) async {
      final b = tx.batch();
      b.insert('lists', {
        'name': name,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      b.delete('entries', where: 'name=?', whereArgs: [name]);
      for (final (i, t) in unique(tracks).indexed) {
        _cache(b, t);
        b.insert('entries', {'name': name, 'id': t.id, 'position': i});
      }
      await b.commit(noResult: true);
    });
    _dualWrite(() => _mirrorSave(name, tracks));
  }

  Future<void> delete(String name) async {
    await db.transaction((tx) async {
      if (name == likes || name == session) return;
      await tx.delete('entries', where: 'name=?', whereArgs: [name]);
      await tx.delete('lists', where: 'name=?', whereArgs: [name]);
    });
    _dualWrite(() => _mirrorDelete(name));
  }

  Future<Playlists> lists({bool queue = false}) async {
    final rows = await db.rawQuery(
      '''SELECT l.name,s.json FROM lists l LEFT JOIN entries e ON e.name=l.name LEFT JOIN songs s ON s.id=e.id WHERE l.name ${queue ? '=' : '<>'} ? ORDER BY l.name,e.position''',
      [session],
    );
    final result = <String, List<Track>>{};
    for (final row in rows) {
      final list = result.putIfAbsent(row['name'] as String, () => []);
      if (row['json'] != null) list.add(_read(row));
    }
    return result;
  }

  Future<void> record(Track t, int seconds) async {
    if (seconds <= 0) return;
    // One stamp for both stores so the mirror matches the sqflite row.
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final b = db.batch();
    _cache(b, t);
    b.insert('listens', {'id': t.id, 'stamp': nowMs, 'seconds': seconds});
    await b.commit(noResult: true);
    _dualWrite(() => _mirrorRecord(t, seconds, nowMs));
  }

  Future<List<Listen>> history([int days = 0]) async {
    final start = days == 0
        ? 0
        : DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch;
    final rows = await db.rawQuery(
      '''SELECT s.json, count(*) AS n, sum(l.seconds) AS total, max(l.stamp) AS recent FROM listens l JOIN songs s ON l.id=s.id WHERE l.stamp>=? GROUP BY l.id ORDER BY recent DESC''',
      [start],
    );
    return [
      for (final r in rows)
        (
          track: _read(r),
          count: r['n'] as int,
          seconds: r['total'] as int,
          last: r['recent'] as int,
        ),
    ];
  }

  Future<void> addBookmark(String trackId, int ms) async {
    await db.insert('bookmarks', {'track': trackId, 'ms': ms});
    _dualWrite(() => _mirrorAddBookmark(trackId, ms));
  }

  Future<List<int>> bookmarks(String trackId) async => (await db.query(
    'bookmarks',
    columns: ['ms'],
    where: 'track=?',
    whereArgs: [trackId],
    orderBy: 'ms',
  )).map((r) => r['ms'] as int).toList();

  Future<void> deleteBookmark(String trackId, int ms) async {
    await db.delete(
      'bookmarks',
      where: 'track=? AND ms=?',
      whereArgs: [trackId, ms],
    );
    _dualWrite(() => _mirrorDeleteBookmark(trackId, ms));
  }

  /// Total listened seconds per hour of day (24 buckets, local time).
  Future<List<int>> hourlyCounts() async {
    final rows = await db.rawQuery(
      "SELECT CAST(strftime('%H', stamp/1000, 'unixepoch', 'localtime') AS INTEGER) AS h, COALESCE(SUM(seconds),0) AS s FROM listens GROUP BY h",
    );
    final out = List<int>.filled(24, 0);
    for (final r in rows) {
      final h = r['h'] as int? ?? 0;
      if (h >= 0 && h < 24) out[h] = r['s'] as int;
    }
    return out;
  }

  Future<String?> lyrics(String id) async =>
      (await db.query(
            'lyric',
            where: 'id=?',
            whereArgs: [id],
          )).firstOrNull?['body']
          as String?;
  Future<void> cacheLyrics(String id, String text) async {
    await db.insert('lyric', {
      'id': id,
      'body': text,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _dualWrite(() => _mirrorCacheLyrics(id, text));
  }
}
