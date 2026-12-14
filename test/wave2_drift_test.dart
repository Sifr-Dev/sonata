import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/importer.dart';
import 'package:sonata/data/library.dart';
import 'package:sonata/domain/track.dart';

Track _deviceTrack(String suffix, String title, String artist) => Track(
  'content://media/external/audio/media/$suffix',
  title,
  artist,
  album: 'Album $suffix',
  ms: 180000,
  art: 'https://example.com/$suffix.jpg',
  folder: '/music/',
  format: 'audio/flac',
  year: 2001,
  number: 3,
  modified: 3000,
  size: 12345,
  url: '',
  genre: 'Classical',
  file: '$suffix.flac',
  path: '/music/$suffix.flac',
  composer: 'Composer $suffix',
  bpm: 120,
  disc: 1,
  bitrate: 900,
  sampleRate: 44100,
  replayGainDb: -5.5,
);

void main() {
  group('normalisation helpers', () {
    test('normalizeTitle lowercases, trims and collapses whitespace', () {
      expect(
        normalizeTitle('  The   Moonlight\t Sonata '),
        'the moonlight sonata',
      );
      expect(normalizeTitle(''), '');
      expect(normalizeTitle('   '), '');
      expect(normalizeTitle('Already lower'), 'already lower');
    });

    test('sortTitleFor strips a leading article only', () {
      expect(sortTitleFor('The Wall'), 'wall');
      expect(sortTitleFor('  THE   Great  Escape '), 'great escape');
      expect(sortTitleFor('A Quiet Harbor'), 'quiet harbor');
      expect(sortTitleFor('An American in Paris'), 'american in paris');
      // Article stripping requires the trailing space: these stay intact.
      expect(sortTitleFor('Theatre'), 'theatre');
      expect(sortTitleFor('The'), 'the');
      expect(sortTitleFor('Apple'), 'apple');
    });
  });

  group('sqflite -> Drift import', () {
    late final Track moonlight;
    late final Track star;
    late final Track harbor;
    late final Library legacy;
    late final Database oldDb;
    late final AppDatabase db;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      oldDb = await openDatabase(
        inMemoryDatabasePath,
        version: 1,
        onCreate: Library.initialize,
      );
      // Library.initialize does not create bookmarks (only the v1->v2
      // upgrade path in Library.open does); mirror that upgrade SQL so
      // the Library API can be used to seed bookmark rows.
      await oldDb.execute(
        'CREATE TABLE IF NOT EXISTS bookmarks('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, track TEXT NOT NULL, '
        'ms INTEGER NOT NULL)',
      );
      legacy = Library(oldDb);

      moonlight = _deviceTrack(
        '1',
        '  The   Moonlight Sonata ',
        'Ludwig van Beethoven',
      );
      star = _deviceTrack('2', 'Star Brigade', 'Nova Band');
      harbor = _deviceTrack('3', 'A Quiet Hárbor', 'Someone Else');

      await legacy.index([moonlight, star, harbor]);
      await legacy.save('Trip Mix', [star, moonlight, harbor, star]);
      await legacy.record(moonlight, 42);
      await legacy.record(moonlight, 8);
      await legacy.record(star, 10);
      await legacy.cacheLyrics(moonlight.id, 'moonlight line one\nline two');
      await legacy.cacheLyrics(star.id, 'star lyric');
      await legacy.addBookmark(moonlight.id, 1234);
      await legacy.addBookmark(moonlight.id, 5678);

      // One bad song row (id is an int in JSON, Track.fromJson throws),
      // one entry pointing at a missing track, one malformed listen.
      await oldDb.insert('songs', {
        'id': 'bad:1',
        'json': '{"id":42,"title":"Bad","artist":"Bad"}',
        'modified': 0,
        'ordinal': 0,
        'available': 0,
      });
      await oldDb.insert('entries', {
        'name': 'Trip Mix',
        'id': 'content://media/external/audio/media/missing',
        'position': 99,
      });
      await oldDb.insert('listens', {
        'id': moonlight.id,
        'stamp': 1,
        'seconds': 'abc',
      });

      db = AppDatabase(NativeDatabase.memory());
    });

    tearDownAll(() async {
      await db.close();
      await oldDb.close();
    });

    test('imports every table with bad rows skipped, in chunks', () async {
      final progress = <(int, int)>[];
      final report = await importFromSqflite(
        oldDb: oldDb,
        db: db,
        chunkSize: 2,
        onProgress: (done, total) => progress.add((done, total)),
      );

      expect(report.tracks, 3);
      expect(report.skippedTracks, 1);
      expect(report.lists, 2); // Trip Mix + the seeded ♥ list
      expect(report.listEntries, 3);
      expect(report.skippedListEntries, 1);
      expect(report.listens, 3);
      expect(report.skippedListens, 1);
      expect(report.lyrics, 2);
      expect(report.bookmarks, 2);
      expect(report.skipped, 3);
      expect(progress.last, (4, 4));
      expect(progress.first, (2, 4));

      expect(await db.select(db.tracks).get(), hasLength(3));
      expect(await db.select(db.lists).get(), hasLength(2));
      expect(await db.select(db.listEntries).get(), hasLength(3));
      expect(await db.select(db.listens).get(), hasLength(3));
      expect(await db.select(db.lyrics).get(), hasLength(2));
      expect(await db.select(db.bookmarks).get(), hasLength(2));
    });

    test('normalised fields and rawJson round-trip a track exactly', () async {
      final row = await (db.select(
        db.tracks,
      )..where((t) => t.id.equals(moonlight.id))).getSingle();

      expect(row.title, moonlight.title);
      expect(row.artistText, 'Ludwig van Beethoven');
      expect(row.albumText, moonlight.album);
      expect(row.composer, moonlight.composer);
      expect(row.genre, moonlight.genre);
      expect(row.year, moonlight.year);
      expect(row.trackNo, moonlight.number);
      expect(row.discNo, moonlight.disc);
      expect(row.durationMs, moonlight.ms);
      expect(row.uri, moonlight.id);
      expect(row.path, moonlight.path);
      expect(row.modifiedMs, moonlight.modified);
      expect(row.format, moonlight.format);
      expect(row.bpm, moonlight.bpm);
      expect(row.source, 'device');
      expect(row.available, isTrue);
      expect(row.ordinal, -moonlight.modified);
      expect(row.titleNorm, 'the moonlight sonata');
      expect(row.sortTitle, 'moonlight sonata');

      final rebuilt = Track.fromJson(
        jsonDecode(row.rawJson!) as Map<String, dynamic>,
      );
      expect(rebuilt, moonlight);
    });

    test('playlist entry order is preserved', () async {
      final entries =
          await (db.select(db.listEntries)
                ..where((e) => e.listName.equals('Trip Mix'))
                ..orderBy([(e) => OrderingTerm.asc(e.position)]))
              .get();
      expect(entries.map((e) => e.trackId), [star.id, moonlight.id, harbor.id]);
      expect(entries.map((e) => e.position), [0, 1, 2]);
    });

    test('FTS5 prefix and diacritic-folded queries find tracks', () async {
      expect((await db.searchFts('moon*')).map((t) => t.id), [moonlight.id]);
      expect((await db.searchFts('beethoven')).map((t) => t.id), [
        moonlight.id,
      ]);
      // unicode61 remove_diacritics 2 folds Hárbor -> harbor.
      expect((await db.searchFts('harbor*')).map((t) => t.id), [harbor.id]);
      expect(await db.searchFts('zz*'), isEmpty);
    });

    test('listens aggregate matches the legacy history', () async {
      final rows = await db
          .customSelect(
            'SELECT track_id, COUNT(*) AS n, SUM(seconds) AS total '
            'FROM listens GROUP BY track_id',
          )
          .get();
      final byTrack = {
        for (final r in rows)
          r.read<String>('track_id'): (r.read<int>('n'), r.read<int>('total')),
      };
      expect(byTrack[moonlight.id], (2, 50));
      expect(byTrack[star.id], (1, 10));
    });

    test('lyrics and bookmarks come across', () async {
      final lyric = await (db.select(
        db.lyrics,
      )..where((l) => l.trackId.equals(star.id))).getSingle();
      expect(lyric.body, 'star lyric');
      expect(lyric.source, isNull);
      expect(lyric.fetchedAt, isNull);

      final marks =
          await (db.select(db.bookmarks)
                ..where((b) => b.trackId.equals(moonlight.id))
                ..orderBy([(b) => OrderingTerm.asc(b.ms)]))
              .get();
      expect(marks.map((b) => b.ms), [1234, 5678]);
    });

    test('re-running the import is idempotent', () async {
      final report = await importFromSqflite(
        oldDb: oldDb,
        db: db,
        chunkSize: 2,
      );
      expect(report.tracks, 3);
      expect(report.listEntries, 3);
      expect(report.listens, 3);
      expect(await db.select(db.tracks).get(), hasLength(3));
      expect(await db.select(db.listEntries).get(), hasLength(3));
      expect(await db.select(db.listens).get(), hasLength(3));
      expect(await db.select(db.bookmarks).get(), hasLength(2));
      expect((await db.searchFts('moon*')).map((t) => t.id), [moonlight.id]);
    });
  });

  test(
    'a legacy DB without a bookmarks table imports as zero bookmarks',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final oldDb = await openDatabase(
        inMemoryDatabasePath,
        version: 1,
        onCreate: Library.initialize,
      );
      addTearDown(oldDb.close);
      final track = _deviceTrack('9', 'Solo', 'One');
      await Library(oldDb).index([track]);

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final report = await importFromSqflite(oldDb: oldDb, db: db);
      expect(report.tracks, 1);
      expect(report.bookmarks, 0);
      expect((await db.searchFts('solo*')).single.id, track.id);
    },
  );
}
