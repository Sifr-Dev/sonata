import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sonata/data/catalog.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/importer.dart';
import 'package:sonata/data/db/reconcile.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/data/library.dart';
import 'package:sonata/domain/smart_playlists.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/state.dart';

/// Device track with every field populated (same shape as Wave 2/3/5).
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

final _moon = _deviceTrack(
  '1',
  'The Moonlight Sonata',
  'Ludwig van Beethoven',
  modified: 3000,
);
final _star = _deviceTrack('2', 'Star Brigade', 'Nova Band', modified: 1000);
final _harbor = _deviceTrack(
  '3',
  'A Quiet Hárbor',
  'Someone Else',
  modified: 2000,
);
final _extra = _deviceTrack(
  '9',
  'Drift Only Extra',
  'Nova Band',
  modified: 4000,
);

List<String> _ids(List<Track> tracks) => [for (final t in tracks) t.id];

/// LRCLIB stub: 404 for everything (api.lyrics then resolves to null).
class _NotFoundAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      '{}',
      404,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

/// LRCLIB stub with one exact-match candidate for any track queried.
class _LyricsAdapter implements HttpClientAdapter {
  String? lastPath;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastPath = options.path;
    final params = options.queryParameters;
    return ResponseBody.fromString(
      jsonEncode({
        'trackName': params['track_name'],
        'artistName': params['artist_name'],
        'albumName': params['album_name'],
        'duration': params['duration'],
        'syncedLyrics': 'api lyric body',
        'plainLyrics': 'plain body',
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

Catalog _catalogWith(HttpClientAdapter adapter) {
  final dio = Dio(BaseOptions());
  dio.httpClientAdapter = adapter;
  return Catalog(dio);
}

Future<Database> _openLegacyInMemory() async {
  final db = await openDatabase(
    inMemoryDatabasePath,
    version: 1,
    onCreate: Library.initialize,
  );
  await db.execute(
    'CREATE TABLE IF NOT EXISTS bookmarks('
    'id INTEGER PRIMARY KEY AUTOINCREMENT, track TEXT NOT NULL, '
    'ms INTEGER NOT NULL)',
  );
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database sqDb;
  late Library sqLib;
  late AppDatabase driftDb;
  late DriftTrackRepository tracksRepo;
  late DriftPlaylistRepository playlistsRepo;
  late DriftListenRepository listensRepo;
  late DriftLyricsRepository lyricsRepo;
  late DriftBookmarkRepository bookmarksRepo;
  late SharedPreferences prefs;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    sqDb = await _openLegacyInMemory();
    sqLib = Library(sqDb);
    driftDb = AppDatabase(NativeDatabase.memory());
    tracksRepo = DriftTrackRepository(driftDb);
    playlistsRepo = DriftPlaylistRepository(driftDb);
    listensRepo = DriftListenRepository(driftDb);
    lyricsRepo = DriftLyricsRepository(driftDb);
    bookmarksRepo = DriftBookmarkRepository(driftDb);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() async {
    await driftDb.close();
    await sqDb.close();
  });

  /// Seeds sqflite, then migrates it to Drift via the real importer
  /// (no attachDrift: later sq writes in a test do not mirror unless
  /// the divergence helpers below write to Drift directly).
  Future<void> seedMigrated() async {
    await sqLib.index([_moon, _star, _harbor]);
    await sqLib.save(Library.likes, [_moon]);
    await sqLib.save('Trip Mix', [_star, _moon, _harbor, _star]);
    await sqLib.record(_moon, 42);
    await sqLib.record(_moon, 8);
    await sqLib.record(_star, 10);
    await sqLib.cacheLyrics(_moon.id, 'sq lyric moon');
    await sqLib.cacheLyrics(_star.id, 'sq lyric star');
    await sqLib.addBookmark(_moon.id, 1234);
    await sqLib.addBookmark(_moon.id, 5678);
    await importFromSqflite(oldDb: sqDb, db: driftDb);
  }

  /// Writes after migration that only Drift has (proves which store a
  /// read came from when the two diverge).
  Future<void> divergeDrift() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await tracksRepo.upsertAll([_extra]);
    await listensRepo.record(_moon.id, 100, now);
    await listensRepo.record(_extra.id, 7, now + 1000);
    await bookmarksRepo.add(_moon.id, 4242);
    await lyricsRepo.cache(_moon.id, 'drift lyric moon');
    await playlistsRepo.replaceEntries('Trip Mix', [_harbor, _moon]);
    await playlistsRepo.replaceEntries(Library.likes, [_star]);
  }

  ProviderContainer makeContainer({
    bool useTracks = true,
    bool usePlaylists = true,
    bool useListens = true,
    bool useLyrics = true,
    bool useBookmarks = true,
    Catalog? catalogOverride,
  }) {
    final container = ProviderContainer(
      overrides: [
        library.overrideWithValue(sqLib),
        preferences.overrideWithValue(prefs),
        catalog.overrideWithValue(
          catalogOverride ?? _catalogWith(_NotFoundAdapter()),
        ),
        if (useTracks) trackRepository.overrideWithValue(tracksRepo),
        if (usePlaylists) playlistRepository.overrideWithValue(playlistsRepo),
        if (useListens) listenRepository.overrideWithValue(listensRepo),
        if (useLyrics) lyricsRepository.overrideWithValue(lyricsRepo),
        if (useBookmarks) bookmarkRepository.overrideWithValue(bookmarksRepo),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> seedFavouriteSmartDef() async {
    await prefs.setString(
      smartPlaylistsPrefsKey,
      encodeSmartPlaylistDefs([
        SmartPlaylistDef(
          name: 'Favs',
          rules: SmartRules.simple([const SmartRule.favourite()]),
        ),
      ]),
    );
  }

  SmartShelf shelfById(List<SmartShelf> shelves, String id) =>
      shelves.singleWhere((s) => s.id == id);

  group('(a) reads via Drift repositories', () {
    test(
      'collection reads Drift available() (incl. Drift-only track)',
      () async {
        await seedMigrated();
        await divergeDrift();
        final container = makeContainer();

        final tracks = await container.read(collection.future);
        // ordinal = -modified: extra (4000) first, then moon/harbor/star.
        expect(_ids(tracks), [_extra.id, _moon.id, _harbor.id, _star.id]);
        expect(tracks, await tracksRepo.available());
        // sqflite never saw the extra track.
        expect(_ids(await sqLib.device()), [_moon.id, _harbor.id, _star.id]);
      },
    );

    test('shelves reads Drift entries per watchListNames name', () async {
      await seedMigrated();
      await divergeDrift();
      final container = makeContainer();

      final lists = await container.read(shelves.future);
      expect(_ids(lists['Trip Mix']!), [_harbor.id, _moon.id]);
      expect(_ids(lists[Library.likes]!), [_star.id]);
      expect(lists.keys, containsAll(['Trip Mix', Library.likes]));
      expect(lists.keys, isNot(contains(Library.session)));
      // sqflite still holds the pre-divergence contents.
      final sqLists = await sqLib.lists();
      expect(_ids(sqLists['Trip Mix']!), [_star.id, _moon.id, _harbor.id]);
    });

    test(
      'history maps Drift aggregates to Listen records (+days filter)',
      () async {
        await seedMigrated();
        await divergeDrift();
        final now = DateTime.now().millisecondsSinceEpoch;
        await listensRepo.record(
          _harbor.id,
          5,
          now - const Duration(days: 40).inMilliseconds,
        );
        final container = makeContainer();

        final rows = await container.read(history(0).future);
        final byId = {for (final r in rows) r.track.id: r};
        expect(byId[_moon.id]?.count, 3);
        expect(byId[_moon.id]?.seconds, 150);
        expect(byId[_moon.id]?.track, _moon);
        expect(byId[_extra.id]?.count, 1);
        expect(byId[_extra.id]?.seconds, 7);
        expect(byId[_extra.id]?.track, _extra);
        expect(byId[_star.id]?.count, 1);
        expect(byId[_star.id]?.seconds, 10);
        expect(byId[_harbor.id]?.count, 1);
        // Aggregates are most-recent-first; extra was stamped latest.
        expect(rows.first.track.id, _extra.id);
        expect(rows.first.last, byId[_extra.id]!.last);

        // days > 0 filters on lastMs (aggregate approximation).
        final week = await container.read(history(7).future);
        expect(
          _ids([for (final r in week) r.track]),
          isNot(contains(_harbor.id)),
        );
        expect(_ids([for (final r in week) r.track]), contains(_moon.id));
      },
    );

    test(
      'history with listen repo only resolves tracks via sqflite song()',
      () async {
        await seedMigrated();
        await divergeDrift();
        final container = makeContainer(useTracks: false);

        final rows = await container.read(history(0).future);
        final byId = {for (final r in rows) r.track.id: r};
        // Moon's track came from sqflite song(); counts came from Drift.
        expect(byId[_moon.id]?.track, _moon);
        expect(byId[_moon.id]?.count, 3);
        // The Drift-only track resolves nowhere (no track repo, not in
        // sqflite) and is skipped, mirroring Library.history's JOIN.
        expect(byId.containsKey(_extra.id), isFalse);
      },
    );

    test('hourly reads Drift hourlyCounts', () async {
      await seedMigrated();
      final container = makeContainer();
      final at13 = DateTime(2026, 6, 15, 13, 30).millisecondsSinceEpoch;
      final before = await listensRepo.hourlyCounts();
      await listensRepo.record(_moon.id, 30, at13);

      final hours = await container.read(hourly.future);
      final expected = await listensRepo.hourlyCounts();
      expect(hours, expected);
      expect(hours[13], before[13] + 30);
    });

    test('bookmarks and lyrics read Drift first', () async {
      await seedMigrated();
      await divergeDrift();
      // A sqflite-only lyric must still be served when Drift misses.
      await sqLib.cacheLyrics(_harbor.id, 'sq only harbor lyric');
      final container = makeContainer();

      expect(await container.read(bookmarks(_moon.id).future), [
        1234,
        4242,
        5678,
      ]);
      expect(await sqLib.bookmarks(_moon.id), [1234, 5678]);

      expect(await container.read(lyrics(_moon).future), 'drift lyric moon');
      expect(
        await container.read(lyrics(_harbor).future),
        'sq only harbor lyric',
      );
      expect(await sqLib.lyrics(_moon.id), 'sq lyric moon');
    });

    test(
      'smartShelves inputs come from Drift aggregates + favourites',
      () async {
        await seedMigrated();
        await divergeDrift();
        await seedFavouriteSmartDef();
        final container = makeContainer();

        final shelvesNow = await container.read(smartShelves.future);
        // Drift moon has 3 plays (sqflite only 2): topPlayed needs >= 3.
        expect(_ids(shelfById(shelvesNow, smartBuiltinTopPlayedId).tracks), [
          _moon.id,
        ]);
        final recent = _ids(
          shelfById(shelvesNow, smartBuiltinRecentlyPlayedId).tracks,
        );
        expect(recent, containsAll([_moon.id, _star.id, _extra.id]));
        expect(recent, isNot(contains(_harbor.id)));
        // Favourites are Drift's likes ([star]), not sqflite's ([moon]).
        expect(_ids(shelfById(shelvesNow, 'user:Favs').tracks), [_star.id]);
      },
    );
  });

  group('(b) null repos fall back to sqflite (identical)', () {
    ProviderContainer fallbackContainer() => makeContainer(
      useTracks: false,
      usePlaylists: false,
      useListens: false,
      useLyrics: false,
      useBookmarks: false,
    );

    test(
      'collection/shelves/history/bookmarks/lyrics/hourly match Library',
      () async {
        await seedMigrated();
        final container = fallbackContainer();

        expect(await container.read(collection.future), await sqLib.device());
        expect(await container.read(shelves.future), await sqLib.lists());

        final rows = await container.read(history(0).future);
        final direct = await sqLib.history(0);
        expect(rows.length, direct.length);
        for (var i = 0; i < rows.length; i++) {
          expect(rows[i].track, direct[i].track);
          expect(rows[i].count, direct[i].count);
          expect(rows[i].seconds, direct[i].seconds);
          expect(rows[i].last, direct[i].last);
        }

        expect(
          await container.read(bookmarks(_moon.id).future),
          await sqLib.bookmarks(_moon.id),
        );
        expect(
          await container.read(lyrics(_moon).future),
          await sqLib.lyrics(_moon.id),
        );
        expect(await container.read(hourly.future), await sqLib.hourlyCounts());
      },
    );

    test('smartShelves model from sqflite history + likes', () async {
      await seedMigrated();
      await seedFavouriteSmartDef();
      final container = fallbackContainer();

      final shelvesNow = await container.read(smartShelves.future);
      // sqflite moon has 2 plays: topPlayed (min 3) stays empty.
      expect(shelfById(shelvesNow, smartBuiltinTopPlayedId).tracks, isEmpty);
      final recent = _ids(
        shelfById(shelvesNow, smartBuiltinRecentlyPlayedId).tracks,
      );
      expect(recent, containsAll([_moon.id, _star.id]));
      // Favourites are sqflite's likes ([moon]).
      expect(_ids(shelfById(shelvesNow, 'user:Favs').tracks), [_moon.id]);
    });

    test(
      'lyrics with Drift+sqflite miss falls through to api.lyrics',
      () async {
        await seedMigrated();
        final adapter = _LyricsAdapter();
        final container = makeContainer(catalogOverride: _catalogWith(adapter));

        final result = await container.read(lyrics(_harbor).future);
        expect(result, 'api lyric body');
        expect(adapter.lastPath, endsWith('/api/get'));
        // Existing caching behaviour preserved (sqflite side).
        expect(await sqLib.lyrics(_harbor.id), 'api lyric body');
      },
    );
  });

  group('(c) reconciliation', () {
    test('needsReconcile is true only when Drift is behind', () {
      expect(needsReconcile(0, 0), isFalse);
      expect(needsReconcile(3, 3), isFalse);
      expect(needsReconcile(3, 2), isTrue);
      expect(needsReconcile(1, 0), isTrue);
      expect(needsReconcile(2, 3), isFalse);
      expect(needsReconcile(0, 1), isFalse);

      final behind = reconcileCounts(
        sqTracks: 3,
        driftTracks: 2,
        sqListens: 2,
        driftListens: 2,
      );
      expect(behind.tracksBehind, isTrue);
      expect(behind.listensBehind, isFalse);
      expect(behind.isBehind, isTrue);

      final ahead = reconcileCounts(
        sqTracks: 2,
        driftTracks: 3,
        sqListens: 1,
        driftListens: 2,
      );
      expect(ahead.isBehind, isFalse);
    });

    ReconcileCounts counts(int sqT, int dT, int sqL, int dL) => reconcileCounts(
      sqTracks: sqT,
      driftTracks: dT,
      sqListens: sqL,
      driftListens: dL,
    );

    test('reconcileDrift: no re-import when equal or ahead', () async {
      var reimports = 0;
      final result = await reconcileDrift(
        readCounts: () async => counts(2, 3, 1, 2),
        reimport: () async => reimports++,
      );
      expect(result.isBehind, isFalse);
      expect(reimports, 0);
    });

    test(
      'reconcileDrift: behind re-imports exactly once then verifies',
      () async {
        final sequence = [counts(3, 2, 2, 2), counts(3, 3, 2, 2)];
        var reads = 0;
        var reimports = 0;
        final result = await reconcileDrift(
          readCounts: () async => sequence[reads++],
          reimport: () async => reimports++,
        );
        expect(result, same(sequence[1]));
        expect(reads, 2);
        expect(reimports, 1);
      },
    );

    test(
      'reconcileDrift: still behind throws StateError after one retry',
      () async {
        var reimports = 0;
        await expectLater(
          reconcileDrift(
            readCounts: () async => counts(3, 2, 2, 1),
            reimport: () async => reimports++,
          ),
          throwsStateError,
        );
        expect(reimports, 1);
      },
    );

    test(
      'reconcileDrift with real stores restores a dropped Drift track',
      () async {
        await seedMigrated();
        // Simulate a mirror that never landed the availability flag.
        await tracksRepo.setAvailable(_moon.id, false);

        Future<ReconcileCounts> readCounts() async => reconcileCounts(
          sqTracks: (await sqLib.device()).length,
          driftTracks: (await tracksRepo.available()).length,
          sqListens: (await sqLib.history(0)).length,
          driftListens: (await listensRepo.aggregates()).length,
        );

        final before = await readCounts();
        expect(before.sqTracks, 3);
        expect(before.driftTracks, 2);
        expect(before.tracksBehind, isTrue);
        expect(before.listensBehind, isFalse);

        final result = await reconcileDrift(
          readCounts: readCounts,
          reimport: () async => importFromSqflite(oldDb: sqDb, db: driftDb),
        );
        expect(result.isBehind, isFalse);
        expect(_ids(await tracksRepo.available()), [
          _moon.id,
          _harbor.id,
          _star.id,
        ]);
        // Re-import is idempotent for listens (rowids preserved).
        expect((await listensRepo.aggregates()).length, 2);
      },
    );
  });
}
