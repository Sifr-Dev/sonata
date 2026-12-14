import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/domain/track.dart';

Track _track(
  String id, {
  String title = 'Title',
  String artist = 'Artist',
  String album = 'Album',
}) => Track(id: id, title: title, artist: artist, album: album, ms: 180000);

Track _full() => const Track(
  id: 'content://media/external/audio/media/42',
  title: 'Halo',
  artist: 'Beyoncé',
  album: 'I Am... Sasha Fierce',
  albumArtist: 'Beyoncé',
  composer: 'Ryan Tedder',
  genre: 'Pop',
  ms: 261000,
  art: 'content://media/external/audio/media/42/art',
  folder: 'Music',
  format: 'MP3',
  year: 2008,
  number: 3,
  disc: 1,
  modifiedMs: 1700000000000,
  sizeBytes: 6291456,
  file: 'halo.mp3',
  path: '/storage/emulated/0/Music/halo.mp3',
  bpm: 121,
  bitrate: 320,
  sampleRate: 44100,
  replayGainDb: -7.25,
  rating: 83,
  mbids: '{"recording":"r1","album":"a1","artists":["ar1"]}',
);

void main() {
  group('Track domain', () {
    test('source derived from id prefix', () {
      expect(Track(id: 'youtube:abc').source, TrackSource.youtube);
      expect(Track(id: 'server:jellyfin:xyz').source, TrackSource.server);
      expect(Track(id: 'server:subsonic:1').source, TrackSource.server);
      expect(Track(id: 'radio:uuid').source, TrackSource.radio);
      expect(Track(id: 'archive:id/f.mp3').source, TrackSource.archive);
      expect(
        Track(id: 'content://media/external/audio/media/1').source,
        TrackSource.device,
      );
      // Bare jellyfin: is not a used convention (server:jellyfin: is).
      expect(Track(id: 'jellyfin:xyz').source, TrackSource.device);
    });

    test('uri prefers url, falls back to parsing id', () {
      expect(
        Track(id: 'content://media/1').uri.toString(),
        'content://media/1',
      );
      expect(
        Track(id: 'youtube:x', url: 'https://example.com/a').uri.toString(),
        'https://example.com/a',
      );
    });

    test('isLive / isFullLength', () {
      expect(Track(id: 'radio:x').isLive, isTrue);
      expect(Track(id: 'radio:x', ms: 1000).isLive, isFalse);
      expect(Track(id: 'content://m/1', ms: 1000).isFullLength, isTrue);
      expect(Track(id: 'content://m/1').isFullLength, isFalse);
    });

    test('clock formatting', () {
      expect(clock(Duration.zero), '00:00');
      expect(clock(const Duration(seconds: 65)), '01:05');
      expect(clock(const Duration(seconds: 600)), '10:00');
      expect(clock(const Duration(seconds: 3661)), '1:01:01');
      expect(clock(const Duration(seconds: -65)), '01:05');
      expect(clockMs(61000), '01:01');
    });

    test('copyWith covers all fields and can clear nullables', () {
      final t = _full();
      expect(t.copyWith(), t);
      expect(t.copyWith().hashCode, t.hashCode);
      final cleared = t.copyWith(rating: null);
      expect(cleared.rating, isNull);
      expect(cleared.mbids, t.mbids);
      expect(cleared.title, t.title);
      expect(t.copyWith(mbids: null).mbids, isNull);
      expect(t.copyWith(title: 'New').title, 'New');
      expect(t.copyWith(rating: 150).rating, 100);
    });

    test('toJson/fromJson round-trip loses nothing', () {
      final t = _full();
      expect(Track.fromJson(t.toJson()), t);
    });

    test('fromJson is tolerant of types and aliases', () {
      final t = Track.fromJson({
        'id': 42,
        'title': 'X',
        'durationMs': '61000',
        'number': '3/12',
        'rating': 150,
        'mbids': {'recording': 'r1'},
        'replayGainDb': '-7.5 dB',
      });
      expect(t.id, '42');
      expect(t.ms, 61000);
      expect(t.number, 3);
      expect(t.rating, 100);
      expect(t.mbids, contains('r1'));
      expect(t.replayGainDb, -7.5);
      expect(Track.fromJson(const {}).id, '');
      expect(Track.fromJson(const {'rating': -5}).rating, 0);
    });

    test('youtubeRow factory', () {
      final t = Track.youtubeRow(
        videoId: 'dQw4w9WgXcQ',
        title: 'Song',
        artist: 'Artist',
        album: 'Album',
        lengthSeconds: 213,
      );
      expect(t.id, 'youtube:dQw4w9WgXcQ');
      expect(t.source, TrackSource.youtube);
      expect(t.ms, 213000);
      expect(t.art, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg');
      expect(t.url, 'https://music.youtube.com/watch?v=dQw4w9WgXcQ');
    });

    test('deviceRow maps the scan channel contract', () {
      final t = Track.deviceRow({
        'id': 123,
        'title': 'Song',
        'artist': 'Artist',
        'album': 'Album',
        'albumArtist': 'Album Artist',
        'composer': 'Composer',
        'genre': 'Rock',
        'durationMs': 234000,
        'artUri': 'content://media/external/audio/media/123/art',
        'folder': 'Music/Rock',
        'year': 2011,
        'track': 7,
        'disc': 2,
        'modifiedMs': 1700000000000,
        'sizeBytes': 100000,
        'dataPath': '/storage/emulated/0/Music/Rock/song.mp3',
        'displayName': 'song.mp3',
      });
      expect(t.id, 'content://media/external/audio/media/123');
      expect(t.source, TrackSource.device);
      expect(t.ms, 234000);
      expect(t.art, 'content://media/external/audio/media/123/art');
      expect(t.number, 7);
      expect(t.disc, 2);
      expect(t.path, '/storage/emulated/0/Music/Rock/song.mp3');
      expect(t.file, 'song.mp3');
      expect(t.format, 'MP3'); // derived from displayName extension
      expect(t.rating, isNull);
      expect(t.bpm, 0);

      expect(
        Track.deviceRow({'id': '999'}).id,
        'content://media/external/audio/media/999',
      );
      expect(
        Track.deviceRow({'id': 'content://media/external/audio/media/5'}).id,
        'content://media/external/audio/media/5',
      );
    });

    test('reserved list consts', () {
      expect(kLikesList, '♥');
      expect(kSessionList, '@queue');
    });
  });

  group('normalization', () {
    test('normalizeTitle folds diacritics and collapses space', () {
      expect(normalizeTitle('  Beyoncé   LIVE '), 'beyonce live');
      expect(normalizeTitle('Æsir'), 'aesir');
    });

    test('sortTitleFor strips one leading article', () {
      expect(sortTitleFor('The Beatles'), 'beatles');
      expect(sortTitleFor('A Day in the Life'), 'day in the life');
      expect(sortTitleFor('An American in Paris'), 'american in paris');
      expect(sortTitleFor('Another One'), 'another one');
      expect(sortTitleFor('The'), 'the');
    });
  });

  group('database + repositories', () {
    late AppDatabase db;
    late TrackRepository tracks;
    late PlaylistRepository playlists;
    late ListenRepository listens;
    late LyricsRepository lyrics;
    late BookmarkRepository bookmarks;
    late TransitionRepository transitions;
    late ColorMemoryRepository colorMemory;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      tracks = DriftTrackRepository(db);
      playlists = DriftPlaylistRepository(db);
      listens = DriftListenRepository(db);
      lyrics = DriftLyricsRepository(db);
      bookmarks = DriftBookmarkRepository(db);
      transitions = DriftTransitionRepository(db);
      colorMemory = DriftColorMemoryRepository(db);
    });

    tearDown(() async => db.close());

    test('upsert -> byId round-trips every field', () async {
      final t = _full();
      await tracks.upsertAll([t]);
      expect(await tracks.byId(t.id), t);
      expect(await tracks.byId('missing'), isNull);
    });

    test('norm sort-key columns derive from sortTitleFor', () async {
      await tracks.upsertAll([
        _track(
          'x1',
          title: 'The Song',
          artist: 'The Beatles',
          album: 'The Album',
        ),
      ]);
      final row = await (db.select(
        db.tracks,
      )..where((t) => t.id.equals('x1'))).getSingle();
      expect(row.artistNorm, 'beatles');
      expect(row.titleNorm, 'song');
      expect(row.albumNorm, 'album');
    });

    test('upsert preserves enrichment, full overwrite clears it', () async {
      final t = _full();
      await tracks.upsertAll([t]);
      // Rescan-style row: new title, enrichment unknown (bpm reset to 0).
      final rescanned = t.copyWith(
        title: 'Halo (Remaster)',
        rating: null,
        bpm: 0,
      );
      await tracks.upsertAll([rescanned]);
      final after = await tracks.byId(t.id);
      expect(after?.title, 'Halo (Remaster)');
      expect(after?.rating, 83);
      expect(after?.mbids, t.mbids);
      expect(after?.bpm, 121);

      await tracks.upsertAll([rescanned], preserveEnrichment: false);
      expect((await tracks.byId(t.id))?.rating, isNull);
      expect((await tracks.byId(t.id))?.bpm, 0);
    });

    test('available ordering and setAvailable', () async {
      final a = _track('a');
      final b = _track('b');
      await tracks.upsertAll([b, a]);
      expect((await tracks.available()).map((t) => t.id), ['b', 'a']);
      expect((await tracks.watchAvailable().first).map((t) => t.id), [
        'b',
        'a',
      ]);
      await tracks.setAvailable(['b'], false);
      expect((await tracks.available()).map((t) => t.id), ['a']);
      // Row retained for playlist/stats references.
      expect(await tracks.byId('b'), b);
    });

    test('FTS prefix, diacritics, multi-token and LIKE fallback', () async {
      await tracks.upsertAll([
        _track('u1', title: 'Halo', artist: 'Beyoncé'),
        _track('u2', title: 'Hello', artist: 'Adele'),
        _track('u3', title: 'Yellow', artist: 'Coldplay'),
      ]);
      Future<List<String>> ids(String q) async =>
          (await tracks.searchFts(q)).map((t) => t.id).toList();

      expect(await ids('bey'), contains('u1')); // prefix
      expect(await ids('beyonce'), contains('u1')); // diacritic-folded
      expect(await ids('beyonce halo'), contains('u1')); // AND tokens
      expect(await ids('adele hell'), contains('u2'));
      expect(await ids('yonc'), contains('u1')); // LIKE fallback (mid-word)
      expect(await ids('cold'), contains('u3'));
      expect(await ids('nomatchxyz'), isEmpty);
      expect(await ids('   '), isEmpty);
      expect((await tracks.searchFts('halo', limit: 0)), isEmpty);
    });

    test('FTS index follows updates', () async {
      final t = _track('u1', title: 'Alpha Song', artist: 'Someone');
      await tracks.upsertAll([t]);
      expect((await tracks.searchFts('alpha')).map((x) => x.id), ['u1']);
      await tracks.upsertAll([t.copyWith(title: 'Beta Song')]);
      expect(await tracks.searchFts('alpha'), isEmpty);
      expect((await tracks.searchFts('beta')).map((x) => x.id), ['u1']);
    });

    test('playlist order, dedupe and case-insensitive names', () async {
      final a = _track('a');
      final b = _track('b');
      final c = _track('c');
      await tracks.upsertAll([a, b, c]);

      await playlists.replaceEntries('Favs', [b, a, b, c, a]);
      expect((await playlists.entries('FAVS')).map((t) => t.id), [
        'b',
        'a',
        'c',
      ]);
      expect(await playlists.listNames(), ['Favs']);
      expect(await playlists.watchListNames().first, ['Favs']);
      expect((await playlists.watchEntries('favs').first).map((t) => t.id), [
        'b',
        'a',
        'c',
      ]);

      await playlists.replaceEntries('favs', [c]);
      expect(await playlists.listNames(), ['Favs']); // original casing kept
      expect((await playlists.entries('Favs')).map((t) => t.id), ['c']);
      expect(await playlists.entries('missing'), isEmpty);
    });

    test('deleteList cascades entries; reserved lists are protected', () async {
      final a = _track('a');
      final b = _track('b');
      await tracks.upsertAll([a, b]);

      await playlists.replaceEntries('Temp', [a, b]);
      await playlists.deleteList('temp'); // case-insensitive
      expect(await playlists.listNames(), isEmpty);
      expect(await playlists.entries('Temp'), isEmpty);
      // Entries physically gone (FK cascade), tracks retained.
      expect(await db.select(db.listEntries).get(), isEmpty);
      expect(await tracks.byId('a'), a);

      await playlists.replaceEntries(kLikesList, [a]);
      await playlists.deleteList(kLikesList);
      expect(await playlists.listNames(), contains(kLikesList));
      expect((await playlists.entries(kLikesList)).map((t) => t.id), ['a']);

      await playlists.replaceEntries(kSessionList, [a]);
      await playlists.deleteList('@QUEUE');
      expect(await playlists.listNames(), contains(kSessionList));
    });

    test('deleting a track cascades its playlist entries', () async {
      final a = _track('a');
      await tracks.upsertAll([a]);
      await playlists.replaceEntries('P', [a]);
      await (db.delete(db.tracks)..where((t) => t.id.equals('a'))).go();
      expect(await playlists.entries('P'), isEmpty);
      expect(await playlists.listNames(), ['P']); // list itself survives
    });

    test('listen aggregates', () async {
      await listens.record('t1', stampMs: 1000, seconds: 10);
      await listens.record('t1', stampMs: 3000, seconds: 30);
      await listens.record('t1', stampMs: 2000, seconds: 20);
      await listens.record('t2', stampMs: 5000, seconds: 99);
      await listens.record('', stampMs: 9000, seconds: 5); // ignored

      final aggs = await listens.aggregates();
      expect(aggs, hasLength(2));
      expect(
        aggs.first,
        const ListenAgg(
          trackId: 't1',
          count: 3,
          seconds: 60,
          lastMs: 3000,
          firstMs: 1000,
        ),
      );
      expect(aggs[1].trackId, 't2');

      final recent = await listens.aggregates(sinceMs: 2500);
      expect(recent.map((a) => a.trackId), containsAll(['t1', 't2']));
      expect(recent.firstWhere((a) => a.trackId == 't1').count, 1);
    });

    test('hourly counts produce 24 local-time buckets', () async {
      int at(int hour) => DateTime(2026, 3, 4, hour).millisecondsSinceEpoch;
      await listens.record('t1', stampMs: at(5), seconds: 10);
      await listens.record('t2', stampMs: at(5), seconds: 10);
      await listens.record('t1', stampMs: at(23), seconds: 10);

      final buckets = await listens.hourlyCounts();
      expect(buckets, hasLength(24));
      expect(buckets[5], 2);
      expect(buckets[23], 1);
      expect(buckets.fold<int>(0, (s, n) => s + n), 3);
    });

    test('transitions resolve chain pair > playlist > global > null', () async {
      expect(
        await transitions.resolve(playlist: 'P', fromId: 'a', toId: 'b'),
        isNull,
      );
      await transitions.upsertRule(mode: 'default', durationMs: 100);
      await transitions.upsertRule(playlist: 'P', mode: 'playlist-generic');
      await transitions.upsertRule(fromId: 'a', toId: 'b', mode: 'global-pair');
      final pairId = await transitions.upsertRule(
        playlist: 'P',
        fromId: 'a',
        toId: 'b',
        mode: 'pair',
        durationMs: 250,
        curveIn: 'in',
        curveOut: 'out',
      );

      expect(
        (await transitions.resolve(
          playlist: 'P',
          fromId: 'a',
          toId: 'b',
        ))?.mode,
        'pair',
      );
      expect(
        (await transitions.resolve(
          playlist: 'P',
          fromId: 'x',
          toId: 'b',
        ))?.mode,
        'playlist-generic',
      );
      expect(
        (await transitions.resolve(
          playlist: 'Q',
          fromId: 'a',
          toId: 'b',
        ))?.mode,
        'global-pair',
      );
      expect(
        (await transitions.resolve(
          playlist: 'Q',
          fromId: 'x',
          toId: 'y',
        ))?.mode,
        'default',
      );
      expect(
        (await transitions.resolve(fromId: 'x', toId: 'y'))?.mode,
        'default',
      );

      // Same keys update in place instead of duplicating.
      final again = await transitions.upsertRule(
        playlist: 'P',
        fromId: 'a',
        toId: 'b',
        mode: 'pair-updated',
      );
      expect(again, pairId);
      expect(await transitions.listRules(), hasLength(4));
      expect(
        (await transitions.resolve(
          playlist: 'P',
          fromId: 'a',
          toId: 'b',
        ))?.mode,
        'pair-updated',
      );

      await transitions.deleteRule(pairId);
      expect(
        (await transitions.resolve(
          playlist: 'P',
          fromId: 'a',
          toId: 'b',
        ))?.mode,
        'playlist-generic',
      );
    });

    test('lyrics, bookmarks and color memory repositories', () async {
      const data = LyricsData(
        trackId: 't1',
        body: 'line one\nline two',
        source: 'lrclib',
        fetchedAtMs: 123,
      );
      await lyrics.put(data);
      expect(await lyrics.get('t1'), data);
      await lyrics.put(data.copyWithBody('new body'));
      expect((await lyrics.get('t1'))?.body, 'new body');
      await lyrics.remove('t1');
      expect(await lyrics.get('t1'), isNull);

      final id1 = await bookmarks.add('t1', 5000);
      final id2 = await bookmarks.add('t1', 1000);
      expect(id1, greaterThan(0));
      expect((await bookmarks.forTrack('t1')).map((b) => b.ms), [1000, 5000]);
      await bookmarks.remove(id2);
      expect((await bookmarks.forTrack('t1')).map((b) => b.ms), [5000]);
      expect(await bookmarks.forTrack('other'), isEmpty);

      expect(await colorMemory.seedFor('album-key'), isNull);
      await colorMemory.put('album-key', 0xFF112233, updatedAtMs: 7);
      expect(await colorMemory.seedFor('album-key'), 0xFF112233);
      await colorMemory.put('album-key', 0xFF445566, updatedAtMs: 8);
      expect(await colorMemory.seedFor('album-key'), 0xFF445566);
    });
  });
}

extension on LyricsData {
  LyricsData copyWithBody(String body) => LyricsData(
    trackId: trackId,
    body: body,
    source: source,
    fetchedAtMs: fetchedAtMs,
  );
}
