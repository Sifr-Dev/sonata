import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/migration_gate.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/data/library.dart';
import 'package:sonata/domain/smart_playlists.dart';
import 'package:sonata/domain/track.dart';

/// A device track with every field populated, including the ones that
/// only survive in `rawJson` (art/folder/size/file/bitrate/sampleRate/
/// replayGainDb).
Track _deviceTrack(
  String suffix,
  String title,
  String artist, {
  int modified = 3000,
}) => Track(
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
  modified: modified,
  size: 12345,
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

Future<void> _waitFor(bool Function() condition, String reason) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('timed out waiting for: $reason');
}

void main() {
  late AppDatabase db;
  late DriftTrackRepository tracks;
  late DriftPlaylistRepository playlists;
  late DriftListenRepository listens;
  late DriftLyricsRepository lyrics;
  late DriftBookmarkRepository bookmarks;

  late final Track moonlight;
  late final Track star;
  late final Track harbor;
  late final Track preview;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    moonlight = _deviceTrack(
      '1',
      'The Moonlight Sonata',
      'Ludwig van Beethoven',
      modified: 3000,
    );
    star = _deviceTrack('2', 'Star Brigade', 'Nova Band', modified: 1000);
    harbor = _deviceTrack(
      '3',
      'A Quiet Hárbor',
      'Someone Else',
      modified: 2000,
    );
    preview = Track(
      'deezer:42',
      'Moon Preview',
      'Preview Artist',
      album: 'Previews',
      ms: 30000,
      art: 'https://example.com/preview.jpg',
      url: 'https://example.com/preview.mp3',
      format: 'Preview',
      size: 999,
      bitrate: 128,
      sampleRate: 44100,
      replayGainDb: 1.5,
    );
  });

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    tracks = DriftTrackRepository(db);
    playlists = DriftPlaylistRepository(db);
    listens = DriftListenRepository(db);
    lyrics = DriftLyricsRepository(db);
    bookmarks = DriftBookmarkRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('TrackRepository', () {
    test('available() is available-only, ordered by ordinal then id', () async {
      await tracks.upsertAll([moonlight, star, harbor]);
      await tracks.upsertAll([preview], available: false);

      // ordinal = -modified, ascending => newest first.
      expect((await tracks.available()).map((t) => t.id), [
        moonlight.id,
        harbor.id,
        star.id,
      ]);
      // The cached preview track is reachable by id, just not listed.
      expect(await tracks.byId(preview.id), preview);
    });

    test('byId round-trips a fully populated track with == equality', () async {
      await tracks.upsertAll([moonlight]);
      final got = await tracks.byId(moonlight.id);
      expect(got, moonlight);
      // Spot-check the rawJson-only fields explicitly.
      expect(got!.art, moonlight.art);
      expect(got.folder, moonlight.folder);
      expect(got.size, moonlight.size);
      expect(got.file, moonlight.file);
      expect(got.bitrate, moonlight.bitrate);
      expect(got.sampleRate, moonlight.sampleRate);
      expect(got.replayGainDb, moonlight.replayGainDb);
      // ...and the promoted columns.
      expect(got.composer, moonlight.composer);
      expect(got.number, moonlight.number);
      expect(got.disc, moonlight.disc);
      expect(got.ms, moonlight.ms);
      expect(got.modified, moonlight.modified);
      expect(got.path, moonlight.path);
    });

    test('watchAvailable emits now and on availability changes', () async {
      await tracks.upsertAll([moonlight, star]);
      final seen = <List<String>>[];
      final sub = tracks.watchAvailable().listen(
        (ts) => seen.add([for (final t in ts) t.id]),
      );
      addTearDown(sub.cancel);

      await _waitFor(() => seen.isNotEmpty, 'first watchAvailable emission');
      expect(seen.first, [moonlight.id, star.id]);

      await tracks.setAvailable(star.id, false);
      await _waitFor(
        () => seen.length > 1 && !seen.last.contains(star.id),
        'emission without star',
      );
      expect(await tracks.available(), [moonlight]);

      await tracks.setAvailable(star.id, true);
      await _waitFor(
        () => seen.length > 2 && seen.last.contains(star.id),
        'emission with star again',
      );
    });

    test('setAvailable on an unknown id is a no-op', () async {
      await tracks.upsertAll([moonlight]);
      await tracks.setAvailable('content://missing', false);
      expect(await tracks.available(), [moonlight]);
    });

    test(
      'promoted columns overlay rawJson; corrupt rawJson falls back',
      () async {
        await tracks.upsertAll([moonlight]);

        // Simulate a future writer updating columns in place: the new
        // title wins, rawJson-only fields still come from rawJson.
        await (db.update(
          db.tracks,
        )..where((t) => t.id.equals(moonlight.id))).write(
          TracksCompanion(
            title: const Value('Overlay Title'),
            titleNorm: Value(normalizeTitle('Overlay Title')),
            sortTitle: Value(sortTitleFor('Overlay Title')),
          ),
        );
        var got = await tracks.byId(moonlight.id);
        expect(got!.title, 'Overlay Title');
        expect(got.art, moonlight.art);
        expect(got.replayGainDb, moonlight.replayGainDb);

        // Corrupt rawJson must not break reads: since schema v2 every
        // field is a column, so columns still give the complete track.
        await (db.update(db.tracks)..where((t) => t.id.equals(moonlight.id)))
            .write(TracksCompanion(rawJson: const Value('not json{{')));
        got = await tracks.byId(moonlight.id);
        expect(got, isNotNull);
        expect(got!.title, 'Overlay Title');
        expect(got.artist, moonlight.artist);
        expect(got.art, moonlight.art);
        expect(got.size, moonlight.size);
        expect(got.bitrate, moonlight.bitrate);
      },
    );

    test('FTS prefix, AND, diacritic, limit and LIKE fallback', () async {
      await tracks.upsertAll([moonlight, star, harbor]);
      await tracks.upsertAll([preview], available: false);

      // Prefix match on a title token and an artist token.
      expect(
        (await tracks.searchFts('moon')).map((t) => t.id),
        contains(moonlight.id),
      );
      expect((await tracks.searchFts('beethoven')).map((t) => t.id), [
        moonlight.id,
      ]);
      // Every token must match (AND of prefix terms).
      expect((await tracks.searchFts('moon sonata')).map((t) => t.id), [
        moonlight.id,
      ]);
      expect(await tracks.searchFts('moon brigade'), isEmpty);
      // Diacritic folding both ways (unicode61 remove_diacritics 2).
      expect((await tracks.searchFts('harbor')).map((t) => t.id), [harbor.id]);
      expect((await tracks.searchFts('hárbor')).map((t) => t.id), [harbor.id]);
      // Available-only: the cached preview is not a search hit.
      expect(
        (await tracks.searchFts('preview')).map((t) => t.id),
        isNot(contains(preview.id)),
      );
      // Limit caps the result count.
      final limited = await tracks.searchFts('o', limit: 2);
      expect(limited, hasLength(2));
      expect(await tracks.searchFts('moon', limit: 0), isEmpty);
      expect(await tracks.searchFts('   '), isEmpty);
      expect(await tracks.searchFts('!!!'), isEmpty);
      // LIKE fallback: a mid-token substring cannot match an FTS prefix
      // term, but the substring fallback finds it in title/artist.
      expect((await tracks.searchFts('oonlight')).map((t) => t.id), [
        moonlight.id,
      ]);
      expect((await tracks.searchFts('thoven')).map((t) => t.id), [
        moonlight.id,
      ]);
    });

    test('re-upserting with a new title updates FTS results', () async {
      await tracks.upsertAll([moonlight]);
      expect((await tracks.searchFts('moon')).map((t) => t.id), [moonlight.id]);

      await tracks.upsertAll([moonlight.copyWith(title: 'Sunlight Sonata')]);
      expect(
        (await tracks.searchFts('moon')).map((t) => t.id),
        isNot(contains(moonlight.id)),
      );
      expect((await tracks.searchFts('sun')).map((t) => t.id), [moonlight.id]);
      expect((await tracks.byId(moonlight.id))!.title, 'Sunlight Sonata');
    });
  });

  group('PlaylistRepository', () {
    test(
      'replaceEntries dedups, keeps order, caches tracks unlisted',
      () async {
        await playlists.replaceEntries('Trip Mix', [
          star,
          moonlight,
          harbor,
          star,
        ]);

        expect((await playlists.entries('Trip Mix')).map((t) => t.id), [
          star.id,
          moonlight.id,
          harbor.id,
        ]);
        // Cached by the playlist path, but not available library tracks.
        expect(await tracks.byId(star.id), star);
        expect(await tracks.available(), isEmpty);
        expect(await playlists.watchListNames().first, ['Trip Mix']);
      },
    );

    test('replaceEntries replaces previous contents entirely', () async {
      await playlists.replaceEntries('Mix', [moonlight, star]);
      await playlists.replaceEntries('Mix', [harbor, moonlight]);
      expect((await playlists.entries('Mix')).map((t) => t.id), [
        harbor.id,
        moonlight.id,
      ]);
    });

    test(
      'watchListNames is name-ordered and hides the session queue',
      () async {
        await playlists.replaceEntries('Zeta', [moonlight]);
        await playlists.replaceEntries('Alpha', [star]);
        await playlists.replaceEntries(Library.session, [harbor]);

        expect(await playlists.watchListNames().first, ['Alpha', 'Zeta']);
        // The queue is hidden from names but fully readable/writable.
        expect((await playlists.entries(Library.session)).map((t) => t.id), [
          harbor.id,
        ]);
        expect(await playlists.entries('no such list'), isEmpty);
      },
    );

    test(
      'deleteList removes a list; likes and session are protected',
      () async {
        await playlists.replaceEntries('♥', [moonlight]);
        await playlists.replaceEntries(Library.session, [star]);
        await playlists.replaceEntries('Temp', [harbor]);

        await playlists.deleteList('Temp');
        expect(await playlists.entries('Temp'), isEmpty);
        expect(await playlists.watchListNames().first, ['♥']);

        // Legacy Library.delete guards: both are no-ops.
        await playlists.deleteList('♥');
        await playlists.deleteList(Library.session);
        expect((await playlists.entries('♥')).map((t) => t.id), [moonlight.id]);
        expect((await playlists.entries(Library.session)).map((t) => t.id), [
          star.id,
        ]);
      },
    );

    test('replaceEntries rejects a blank name', () async {
      expect(
        () => playlists.replaceEntries('   ', [moonlight]),
        throwsArgumentError,
      );
      await playlists.replaceEntries('♥', [moonlight]);
      expect(await playlists.entries('♥'), [moonlight]);
    });
  });

  group('ListenRepository', () {
    test('aggregates SQL values, ordering and ListenAgg conversion', () async {
      const first = 1700000000000;
      const middle = 1700000100000;
      const last = 1700000200000;
      await listens.record(star.id, 10, first);
      await listens.record(moonlight.id, 42, middle);
      await listens.record(moonlight.id, 8, last);

      final aggs = await listens.aggregates();
      expect(aggs.map((a) => a.trackId), [
        moonlight.id,
        star.id,
      ]); // most recent first
      expect(
        aggs.first,
        ListenAggLike(
          trackId: moonlight.id,
          count: 2,
          seconds: 50,
          firstMs: middle,
          lastMs: last,
        ),
      );
      expect(
        aggs.first.toAgg(),
        const ListenAgg(count: 2, seconds: 50, firstMs: middle, lastMs: last),
      );
      expect(
        aggs.last,
        ListenAggLike(
          trackId: star.id,
          count: 1,
          seconds: 10,
          firstMs: first,
          lastMs: first,
        ),
      );
      expect(
        ListenAggLike.fromAgg(
          star.id,
          const ListenAgg(count: 1, seconds: 10, lastMs: first, firstMs: first),
        ),
        aggs.last,
      );
    });

    test('record ignores non-positive seconds (legacy behaviour)', () async {
      await listens.record(moonlight.id, 0, 1700000000000);
      await listens.record(moonlight.id, -5, 1700000000000);
      expect(await listens.aggregates(), isEmpty);
      expect(await listens.hourlyCounts(), List<int>.filled(24, 0));
    });

    test('hourlyCounts has 24 local-time buckets summing to total', () async {
      final at13 = DateTime(2026, 1, 15, 13, 30).millisecondsSinceEpoch;
      final at14 = DateTime(2026, 1, 15, 14, 5).millisecondsSinceEpoch;
      await listens.record(moonlight.id, 30, at13);
      await listens.record(star.id, 12, at14);
      await listens.record(moonlight.id, 8, at13);

      final hours = await listens.hourlyCounts();
      expect(hours, hasLength(24));
      expect(hours[13], 38);
      expect(hours[14], 12);
      expect(hours.fold<int>(0, (a, b) => a + b), 50);
    });
  });

  group('LyricsRepository and BookmarkRepository', () {
    test('lyrics cache round-trips, stores source and fetch stamp', () async {
      expect(await lyrics.cached(moonlight.id), isNull);

      await lyrics.cache(moonlight.id, 'line one\nline two', source: 'lrclib');
      expect(await lyrics.cached(moonlight.id), 'line one\nline two');

      final row = await (db.select(
        db.lyrics,
      )..where((l) => l.trackId.equals(moonlight.id))).getSingle();
      expect(row.source, 'lrclib');
      expect(row.fetchedAt, isNotNull);
      expect(row.fetchedAt, greaterThan(0));

      // Re-caching replaces the body (legacy ConflictAlgorithm.replace).
      await lyrics.cache(moonlight.id, 'new body');
      expect(await lyrics.cached(moonlight.id), 'new body');
    });

    test(
      'bookmarks are ms-ordered; remove deletes all at a position',
      () async {
        expect(await bookmarks.forTrack(moonlight.id), isEmpty);

        await bookmarks.add(moonlight.id, 3000);
        await bookmarks.add(moonlight.id, 1000);
        await bookmarks.add(moonlight.id, 2000);
        await bookmarks.add(star.id, 500);
        expect(await bookmarks.forTrack(moonlight.id), [1000, 2000, 3000]);

        // Legacy plain-insert semantics: duplicates are kept...
        await bookmarks.add(moonlight.id, 2000);
        expect(await bookmarks.forTrack(moonlight.id), [
          1000,
          2000,
          2000,
          3000,
        ]);

        // ...and one remove clears every duplicate at that position.
        await bookmarks.remove(moonlight.id, 2000);
        expect(await bookmarks.forTrack(moonlight.id), [1000, 3000]);
        expect(await bookmarks.forTrack(star.id), [500]);
      },
    );
  });

  group('migration_gate', () {
    Future<({Database oldDb, Track moon, Track star, Track harbor})>
    seedLegacy() async {
      final oldDb = await openDatabase(
        inMemoryDatabasePath,
        version: 1,
        onCreate: Library.initialize,
      );
      // Library.initialize does not create bookmarks (only the upgrade
      // path does); mirror it so the legacy API can seed bookmarks.
      await oldDb.execute(
        'CREATE TABLE IF NOT EXISTS bookmarks('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, track TEXT NOT NULL, '
        'ms INTEGER NOT NULL)',
      );
      final legacy = Library(oldDb);
      await legacy.index([moonlight, star, harbor]);
      await legacy.save('Trip Mix', [star, moonlight, harbor, star]);
      await legacy.record(moonlight, 42);
      await legacy.record(moonlight, 8);
      await legacy.record(star, 10);
      await legacy.cacheLyrics(moonlight.id, 'moonlight line');
      await legacy.cacheLyrics(star.id, 'star lyric');
      await legacy.addBookmark(moonlight.id, 1234);
      await legacy.addBookmark(moonlight.id, 5678);
      return (oldDb: oldDb, moon: moonlight, star: star, harbor: harbor);
    }

    test('imports once, verifies counts, then skips via isDone', () async {
      var done = false;
      var markCount = 0;
      var openCount = 0;
      final progress = <(int, int)>[];

      Future<MigrationReport> run() => ensureImported(
        openLegacy: () async {
          openCount++;
          return (await seedLegacy()).oldDb;
        },
        db: db,
        isDone: () async => done,
        markDone: () async {
          markCount++;
          done = true;
        },
        onProgress: (doneCount, total) => progress.add((doneCount, total)),
      );

      final report = await run();
      expect(report.alreadyImported, isFalse);
      expect(report.legacyTracks, 3);
      expect(report.tracks, 3);
      expect(report.lists, 2); // Trip Mix + seeded ♥
      expect(report.listEntries, 3);
      expect(report.listens, 3);
      expect(report.lyrics, 2);
      expect(report.bookmarks, 2);
      expect(report.importReport!.tracks, 3);
      expect(report.importReport!.skipped, 0);
      expect(progress.last, (3, 3));
      expect(markCount, 1);
      expect(openCount, 1);

      // Imported data is visible through the repositories, exactly.
      expect(await tracks.byId(moonlight.id), moonlight);
      expect((await playlists.entries('Trip Mix')).map((t) => t.id), [
        star.id,
        moonlight.id,
        harbor.id,
      ]);
      expect(await lyrics.cached(star.id), 'star lyric');
      expect(await bookmarks.forTrack(moonlight.id), [1234, 5678]);
      expect((await tracks.searchFts('harbor')).map((t) => t.id), [harbor.id]);

      // Second call: already done, legacy never reopened, counts from DB.
      final skipped = await run();
      expect(skipped.alreadyImported, isTrue);
      expect(skipped.legacyTracks, isNull);
      expect(skipped.importReport, isNull);
      expect(skipped.tracks, 3);
      expect(skipped.lists, 2);
      expect(skipped.listEntries, 3);
      expect(skipped.listens, 3);
      expect(skipped.lyrics, 2);
      expect(skipped.bookmarks, 2);
      expect(markCount, 1);
      expect(openCount, 1);
    });

    test('already-done skips without opening the legacy database', () async {
      await tracks.upsertAll([moonlight, star]);
      await playlists.replaceEntries('Mix', [moonlight]);

      var openCount = 0;
      final report = await ensureImported(
        openLegacy: () async {
          openCount++;
          throw StateError('legacy must not be opened when already done');
        },
        db: db,
        isDone: () async => true,
        markDone: () async => fail('markDone must not be called'),
      );

      expect(openCount, 0);
      expect(report.alreadyImported, isTrue);
      expect(report.tracks, 2);
      expect(report.lists, 1);
      expect(report.listEntries, 1);
      expect(report.listens, 0);
      expect(report.lyrics, 0);
      expect(report.bookmarks, 0);
    });

    test('count mismatch throws StateError and does not mark done', () async {
      // A pre-existing Drift track that is not in the legacy source
      // makes the verified count exceed legacy-minus-skipped.
      await tracks.upsertAll([preview]);

      var done = false;
      await expectLater(
        ensureImported(
          openLegacy: () async => (await seedLegacy()).oldDb,
          db: db,
          isDone: () async => done,
          markDone: () async => done = true,
        ),
        throwsStateError,
      );
      expect(done, isFalse);
    });
  });
}
