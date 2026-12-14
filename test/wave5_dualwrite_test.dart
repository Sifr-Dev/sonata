import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/data/library.dart';
import 'package:sonata/domain/track.dart';

/// A device track with every field populated, including rawJson-only
/// ones (same shape as the Wave 2/3 tests).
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
final _preview = Track(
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

/// Dual-writes are unawaited by design, so tests poll Drift (with a
/// generous bound) instead of asserting immediately after a Library
/// call returns.
Future<void> _eventually(Future<bool> Function() check, String reason) async {
  for (var i = 0; i < 400; i++) {
    var ok = false;
    try {
      ok = await check();
    } catch (_) {
      ok = false;
    }
    if (ok) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('timed out waiting for: $reason');
}

Future<Database> _openLegacyInMemory() async {
  final db = await openDatabase(
    inMemoryDatabasePath,
    version: 1,
    onCreate: Library.initialize,
  );
  // Library.initialize does not create bookmarks (only the v1->v2
  // upgrade path in Library.open does); mirror that upgrade SQL so
  // the Library API can be used (same pattern as the Wave 2/3 tests).
  await db.execute(
    'CREATE TABLE IF NOT EXISTS bookmarks('
    'id INTEGER PRIMARY KEY AUTOINCREMENT, track TEXT NOT NULL, '
    'ms INTEGER NOT NULL)',
  );
  return db;
}

void main() {
  late Database oldDb;
  late Library lib;
  late AppDatabase driftDb;
  late DriftTrackRepository tracksRepo;
  late DriftPlaylistRepository playlistsRepo;
  late DriftListenRepository listensRepo;
  late DriftLyricsRepository lyricsRepo;
  late DriftBookmarkRepository bookmarksRepo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    oldDb = await _openLegacyInMemory();
    lib = Library(oldDb);
    driftDb = AppDatabase(NativeDatabase.memory());
    tracksRepo = DriftTrackRepository(driftDb);
    playlistsRepo = DriftPlaylistRepository(driftDb);
    listensRepo = DriftListenRepository(driftDb);
    lyricsRepo = DriftLyricsRepository(driftDb);
    bookmarksRepo = DriftBookmarkRepository(driftDb);
    lib.attachDrift(
      tracks: tracksRepo,
      playlists: playlistsRepo,
      listens: listensRepo,
      lyrics: lyricsRepo,
      bookmarks: bookmarksRepo,
    );
  });

  tearDown(() async {
    await driftDb.close();
    await oldDb.close();
  });

  test('index mirrors to Drift byId, order and availability diff', () async {
    await lib.index([_moon, _star, _harbor]);

    await _eventually(() async {
      return await tracksRepo.byId(_moon.id) == _moon &&
          await tracksRepo.byId(_star.id) == _star &&
          await tracksRepo.byId(_harbor.id) == _harbor;
    }, 'index dual-write to reach Drift');

    // ordinal = -modified, ascending: newest first, like device().
    expect((await tracksRepo.available()).map((t) => t.id), [
      _moon.id,
      _harbor.id,
      _star.id,
    ]);
    expect((await lib.device()).map((t) => t.id), [
      _moon.id,
      _harbor.id,
      _star.id,
    ]);

    // A track dropped by the next index becomes unavailable in Drift
    // (pre-index known ids diffed against the post-index device list),
    // while remaining cached by id.
    await lib.index([_moon, _star]);
    await _eventually(() async {
      final available = await tracksRepo.available();
      return available.map((t) => t.id).join(',') == '${_moon.id},${_star.id}';
    }, 'dropped track to become unavailable in Drift');
    expect(await tracksRepo.byId(_harbor.id), _harbor);
    expect(await lib.song(_harbor.id), _harbor);
    expect((await lib.device()).map((t) => t.id), [_moon.id, _star.id]);
  });

  test('save mirrors playlist entries in order (deduped)', () async {
    await lib.save('Trip Mix', [_star, _moon, _harbor, _star]);

    await _eventually(() async {
      final entries = await playlistsRepo.entries('Trip Mix');
      return entries.map((t) => t.id).join(',') ==
          '${_star.id},${_moon.id},${_harbor.id}';
    }, 'playlist dual-write to reach Drift');

    // sqflite (the read path this slice) is unchanged.
    expect((await lib.lists())['Trip Mix']!.map((t) => t.id), [
      _star.id,
      _moon.id,
      _harbor.id,
    ]);
    // Never indexed, so the playlist cache path leaves them
    // unavailable in Drift.
    expect(await tracksRepo.available(), isEmpty);
    expect(await tracksRepo.byId(_star.id), _star);
  });

  test('record mirrors aggregates and caches unknown tracks', () async {
    await lib.record(_moon, 42);
    await lib.record(_moon, 8);
    await lib.record(_star, 10);
    await lib.record(_preview, 7);

    await _eventually(() async {
      final aggs = await listensRepo.aggregates();
      final byId = {for (final a in aggs) a.trackId: a};
      return byId[_moon.id]?.count == 2 &&
          byId[_moon.id]?.seconds == 50 &&
          byId[_star.id]?.count == 1 &&
          byId[_star.id]?.seconds == 10 &&
          byId[_preview.id]?.seconds == 7;
    }, 'listen dual-writes to reach Drift aggregates');

    // ListenRepository.record caches no track row, so the mirror
    // upserts unknown tracks as unavailable (legacy _cache semantics).
    await _eventually(() async {
      return await tracksRepo.byId(_preview.id) == _preview;
    }, 'recorded stream track to be cached in Drift');
    expect(
      (await tracksRepo.available()).map((t) => t.id),
      isNot(contains(_preview.id)),
    );

    // sqflite history agrees with the Drift aggregates.
    final history = await lib.history();
    final byId = {for (final h in history) h.track.id: h};
    expect(byId[_moon.id]?.count, 2);
    expect(byId[_moon.id]?.seconds, 50);
    expect(byId[_star.id]?.seconds, 10);
  });

  test('cacheLyrics mirrors to Drift', () async {
    await lib.cacheLyrics(_moon.id, 'line one\nline two');

    await _eventually(() async {
      return await lyricsRepo.cached(_moon.id) == 'line one\nline two';
    }, 'lyrics dual-write to reach Drift');
    expect(await lib.lyrics(_moon.id), 'line one\nline two');

    // Re-caching replaces on both sides.
    await lib.cacheLyrics(_moon.id, 'replaced body');
    await _eventually(() async {
      return await lyricsRepo.cached(_moon.id) == 'replaced body';
    }, 'lyrics replacement to reach Drift');
    expect(await lib.lyrics(_moon.id), 'replaced body');
  });

  test('bookmark add/remove mirror to Drift', () async {
    await lib.addBookmark(_moon.id, 1234);
    await lib.addBookmark(_moon.id, 5678);

    await _eventually(() async {
      return (await bookmarksRepo.forTrack(_moon.id)).join(',') == '1234,5678';
    }, 'bookmark dual-writes to reach Drift');
    expect(await lib.bookmarks(_moon.id), [1234, 5678]);

    await lib.deleteBookmark(_moon.id, 1234);
    await _eventually(() async {
      return (await bookmarksRepo.forTrack(_moon.id)).join(',') == '5678';
    }, 'bookmark removal to reach Drift');
    expect(await lib.bookmarks(_moon.id), [5678]);
  });

  test('delete mirrors list removal; likes stay guarded', () async {
    await lib.save('Temp', [_moon, _star]);
    await _eventually(() async {
      final entries = await playlistsRepo.entries('Temp');
      return entries.map((t) => t.id).join(',') == '${_moon.id},${_star.id}';
    }, 'Temp playlist to reach Drift');

    await lib.delete('Temp');
    await _eventually(() async {
      final entries = await playlistsRepo.entries('Temp');
      final names = await playlistsRepo.watchListNames().first;
      return entries.isEmpty && !names.contains('Temp');
    }, 'list deletion to reach Drift');
    expect((await lib.lists()).containsKey('Temp'), isFalse);

    // The ♥ list is protected on both sides (repo guard mirrors
    // Library.delete), so a delete of it changes nothing in Drift.
    await lib.save(Library.likes, [_moon]);
    await _eventually(() async {
      final entries = await playlistsRepo.entries(Library.likes);
      return entries.map((t) => t.id).join(',') == _moon.id;
    }, 'likes playlist to reach Drift');
    await lib.delete(Library.likes);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await playlistsRepo.entries(Library.likes)).map((t) => t.id), [
      _moon.id,
    ]);
    expect((await lib.lists())[Library.likes]!.map((t) => t.id), [_moon.id]);
  });

  test('updateMetadata mirrors title and preserves availability', () async {
    await lib.index([_moon]);
    await _eventually(() async {
      return await tracksRepo.byId(_moon.id) == _moon;
    }, 'indexed track to reach Drift');

    final renamedMoon = _moon.copyWith(title: 'Renamed Moon');
    await lib.updateMetadata(renamedMoon);
    await _eventually(() async {
      return await tracksRepo.byId(_moon.id) == renamedMoon;
    }, 'metadata edit to reach Drift');
    // Still available: the edit must not flip availability either way.
    expect((await tracksRepo.available()).map((t) => t.id), [_moon.id]);

    // An unavailable cached track (recorded stream track) stays
    // unavailable after a metadata edit.
    await lib.record(_preview, 5);
    await _eventually(() async {
      return await tracksRepo.byId(_preview.id) == _preview;
    }, 'preview track to be cached in Drift');
    final renamedPreview = _preview.copyWith(title: 'Renamed Preview');
    await lib.updateMetadata(renamedPreview);
    await _eventually(() async {
      return await tracksRepo.byId(_preview.id) == renamedPreview;
    }, 'preview metadata edit to reach Drift');
    expect(
      (await tracksRepo.available()).map((t) => t.id),
      isNot(contains(_preview.id)),
    );
    expect(await lib.song(_preview.id), renamedPreview);
  });

  test('unattached Library smoke (sqflite-only, unchanged)', () async {
    final smokeDb = await _openLegacyInMemory();
    addTearDown(smokeDb.close);
    final smoke = Library(smokeDb);

    await smoke.index([_moon, _star]);
    expect((await smoke.device()).map((t) => t.id), [_moon.id, _star.id]);

    await smoke.save('Mix', [_star, _moon]);
    expect((await smoke.lists())['Mix']!.map((t) => t.id), [
      _star.id,
      _moon.id,
    ]);

    await smoke.record(_moon, 12);
    final history = await smoke.history();
    expect(history, hasLength(1));
    expect(history.single.track, _moon);
    expect(history.single.seconds, 12);

    await smoke.cacheLyrics(_moon.id, 'smoke lyric');
    expect(await smoke.lyrics(_moon.id), 'smoke lyric');

    await smoke.addBookmark(_moon.id, 999);
    expect(await smoke.bookmarks(_moon.id), [999]);
    await smoke.deleteBookmark(_moon.id, 999);
    expect(await smoke.bookmarks(_moon.id), isEmpty);

    final renamed = _star.copyWith(title: 'Renamed Star');
    await smoke.updateMetadata(renamed);
    expect(await smoke.song(_star.id), renamed);

    await smoke.delete('Mix');
    expect((await smoke.lists()).containsKey('Mix'), isFalse);
  });
}
