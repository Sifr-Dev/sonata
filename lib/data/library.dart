import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../domain/track.dart';
import 'catalog.dart' show Failure;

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

  Future<Uint8List?> artwork(String id) =>
      channel.invokeMethod<Uint8List>('cover', id);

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

typedef Playlists = Map<String, List<Track>>;
typedef Listen = ({Track track, int count, int seconds, int last});

class Library {
  Library(this.db);
  final Database db;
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
  Future<void> index(List<Track> tracks) => db.transaction((tx) async {
    final known = {
      for (final row in await tx.query(
        'songs',
        columns: ['id', 'modified', 'json'],
        where: 'available=1',
      ))
        row['id']: row,
    };
    final batch = tx.batch();
    for (final t in tracks) {
      final existing = known.remove(t.id);
      // Skip only when file and stored metadata both match, so TagLib
      // enrichment (and metadata edits) actually persist on rescan.
      if (existing != null &&
          existing['modified'] == t.modified &&
          existing['json'] == jsonEncode(t.toJson())) {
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

  /// Persists display metadata edits for an indexed track. The next
  /// MediaStore scan keeps the edit until the underlying file changes.
  Future<void> updateMetadata(Track track) async {
    await db.update(
      'songs',
      {'json': jsonEncode(track.toJson())},
      where: 'id=?',
      whereArgs: [track.id],
    );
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

  Future<void> save(String name, List<Track> tracks) =>
      db.transaction((tx) async {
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
  Future<void> delete(String name) => db.transaction((tx) async {
    if (name == likes || name == session) return;
    await tx.delete('entries', where: 'name=?', whereArgs: [name]);
    await tx.delete('lists', where: 'name=?', whereArgs: [name]);
  });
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
    final b = db.batch();
    _cache(b, t);
    b.insert('listens', {
      'id': t.id,
      'stamp': DateTime.now().millisecondsSinceEpoch,
      'seconds': seconds,
    });
    await b.commit(noResult: true);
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

  Future<void> addBookmark(String trackId, int ms) =>
      db.insert('bookmarks', {'track': trackId, 'ms': ms});

  Future<List<int>> bookmarks(String trackId) async => (await db.query(
    'bookmarks',
    columns: ['ms'],
    where: 'track=?',
    whereArgs: [trackId],
    orderBy: 'ms',
  )).map((r) => r['ms'] as int).toList();

  Future<void> deleteBookmark(String trackId, int ms) => db.delete(
    'bookmarks',
    where: 'track=? AND ms=?',
    whereArgs: [trackId, ms],
  );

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
  Future<void> cacheLyrics(String id, String text) => db.insert('lyric', {
    'id': id,
    'body': text,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}
