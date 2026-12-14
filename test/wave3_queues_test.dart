// Wave 3 named queues: tests the QueueStore persistence layer only.
//
// Conductor.saveQueueAs/loadQueue/deleteQueue/namedQueues delegate to
// QueueStore, but Conductor's constructor builds a live AudioPlayer
// engine, so it cannot be instantiated here. The conductor wiring is
// covered by static analysis; the storage/round-trip behaviour it
// delegates to is verified below.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sonata/audio/queue_store.dart';
import 'package:sonata/data/library.dart';
import 'package:sonata/domain/track.dart';

Track t(String id, {int ms = 60000}) => Track(
  'content://media/external/audio/media/$id',
  'Song $id',
  'Performer',
  album: 'Album',
  ms: ms,
  modified: 1,
  format: 'audio/mpeg',
);

Track live(String id) =>
    Track('radio:$id', 'Live $id', 'DJ', url: 'https://example.com/$id');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Library library;
  late SharedPreferences prefs;
  late QueueStore store;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final db = await openDatabase(
      inMemoryDatabasePath,
      version: 1,
      onCreate: Library.initialize,
    );
    library = Library(db);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    store = QueueStore(library, prefs);
  });

  group('QueueStore save/load', () {
    test(
      'round-trip preserves order, dedups, and restores the cursor',
      () async {
        final a = t('rt-a');
        final b = t('rt-b');
        final c = t('rt-c');
        await store.save(
          'RoundTrip',
          [b, a, b, c, a],
          currentId: a.id,
          positionMs: 12345,
        );

        // Storage format: queue:<name> list + queuecursor:<name> pref.
        expect((await library.lists()).keys, contains('queue:RoundTrip'));
        expect(prefs.getString('queuecursor:RoundTrip'), '${a.id}|12345');
        expect(await store.exists('RoundTrip'), isTrue);

        final loaded = await store.load('RoundTrip');
        expect(loaded, isNotNull);
        expect(loaded!.tracks.map((e) => e.id), [b.id, a.id, c.id]);
        expect(loaded.index, 1);
        expect(loaded.positionMs, 12345);
      },
    );

    test('dedup keeps the first occurrence', () async {
      final first = Track(
        'content://media/external/audio/media/dd-1',
        'First Title',
        'Performer',
      );
      const dupe = Track(
        'content://media/external/audio/media/dd-1',
        'Second Title',
        'Performer',
      );
      await store.save('DedupFirst', [first, dupe]);
      final loaded = await store.load('DedupFirst');
      expect(loaded!.tracks.single.title, 'First Title');
    });

    test('save without currentId resumes the first track', () async {
      final a = t('df-a');
      final b = t('df-b');
      await store.save('DefaultsFirst', [a, b], positionMs: 4000);
      final loaded = await store.load('DefaultsFirst');
      expect(loaded!.tracks.map((e) => e.id), [a.id, b.id]);
      expect(loaded.index, 0);
      expect(loaded.positionMs, 4000);
    });

    test('re-saving replaces tracks and cursor', () async {
      final a = t('rs-a');
      final b = t('rs-b');
      final c = t('rs-c');
      await store.save('Resave', [a, b], currentId: b.id, positionMs: 1000);
      await store.save('Resave', [b, c], currentId: c.id, positionMs: 2000);

      final loaded = await store.load('Resave');
      expect(loaded!.tracks.map((e) => e.id), [b.id, c.id]);
      expect(loaded.index, 1);
      expect(loaded.positionMs, 2000);
      expect((await store.names()).where((n) => n == 'Resave'), hasLength(1));
    });

    test('load resolves names case-insensitively like Library lists', () async {
      final a = t('ci-a');
      await store.save('CaseQ', [a], currentId: a.id, positionMs: 500);
      final loaded = await store.load('caseq');
      expect(loaded!.tracks.single.id, a.id);
      expect(loaded.index, 0);
      expect(loaded.positionMs, 500);
      expect(await store.exists('CASEQ'), isTrue);
    });

    test('load position clamps like Conductor.restore', () async {
      final short = t('clamp-short', ms: 60000);
      final unknown = t('clamp-unknown', ms: 0);
      final radio = live('clamp-live');
      await store.save(
        'ClampQ',
        [short, unknown, radio],
        currentId: short.id,
        positionMs: 999999, // beyond the track duration
      );
      var loaded = await store.load('ClampQ');
      expect(loaded!.index, 0);
      expect(loaded.positionMs, 0);

      // Unknown duration: any stored position is out of range.
      await prefs.setString('queuecursor:ClampQ', '${unknown.id}|5000');
      loaded = await store.load('ClampQ');
      expect(loaded!.index, 1);
      expect(loaded.positionMs, 0);

      // Live tracks never resume mid-stream.
      await prefs.setString('queuecursor:ClampQ', '${radio.id}|5000');
      loaded = await store.load('ClampQ');
      expect(loaded!.index, 2);
      expect(loaded.positionMs, 0);

      // Negative positions clamp to 0.
      await prefs.setString('queuecursor:ClampQ', '${short.id}|-100');
      loaded = await store.load('ClampQ');
      expect(loaded!.index, 0);
      expect(loaded.positionMs, 0);
    });

    test('load falls back to index 0 for a stale cursor track', () async {
      final a = t('stale-a');
      await store.save('StaleCursor', [a]);
      await prefs.setString(
        'queuecursor:StaleCursor',
        'content://media/external/audio/media/stale-gone|5000',
      );
      final loaded = await store.load('StaleCursor');
      expect(loaded!.tracks.single.id, a.id);
      expect(loaded.index, 0);
      expect(loaded.positionMs, 0);
    });
  });

  group('QueueStore names/exists/delete', () {
    test(
      'names excludes the session list, likes, and plain playlists',
      () async {
        final a = t('nm-a');
        await library.save(Library.session, [a]);
        await library.save('PlainPlaylist', [a]);
        await store.save('OnlyQueue', [a]);

        final names = await store.names();
        expect(names, contains('OnlyQueue'));
        expect(names, isNot(contains(Library.session)));
        expect(names, isNot(contains(Library.likes)));
        expect(names, isNot(contains('PlainPlaylist')));
        // No queue: prefix leaks into the reported names.
        expect(names.any((n) => n.startsWith('queue:')), isFalse);
      },
    );

    test('load of a missing queue returns null', () async {
      expect(await store.load('NoSuchQueueXYZ'), isNull);
      expect(await store.exists('NoSuchQueueXYZ'), isFalse);
    });

    test('delete removes both the list and the cursor pref', () async {
      final a = t('del-a');
      await store.save('DeleteMe', [a], currentId: a.id, positionMs: 7000);
      expect(await store.exists('DeleteMe'), isTrue);
      expect(prefs.getString('queuecursor:DeleteMe'), isNotNull);

      await store.delete('DeleteMe');

      expect(await store.exists('DeleteMe'), isFalse);
      expect(await store.load('DeleteMe'), isNull);
      expect((await store.names()), isNot(contains('DeleteMe')));
      expect((await library.lists()).keys, isNot(contains('queue:DeleteMe')));
      expect(prefs.getString('queuecursor:DeleteMe'), isNull);
    });
  });

  group('QueueStore name validation', () {
    test('empty, blank, control-only, and overlong names throw', () async {
      final a = t('nv-a');
      for (final bad in ['', '   ', '\n\t\x00', 'x' * 41]) {
        await expectLater(store.save(bad, [a]), throwsArgumentError);
        await expectLater(store.load(bad), throwsArgumentError);
        await expectLater(store.delete(bad), throwsArgumentError);
        await expectLater(store.exists(bad), throwsArgumentError);
      }
      expect(() => QueueStore.validateName('\n\t'), throwsArgumentError);
    });

    test(
      'names are trimmed, control-stripped, and capped at 40 chars',
      () async {
        final a = t('nv-b');
        await store.save('  A\nB  ', [a]);
        expect(await store.names(), contains('AB'));
        expect(await store.exists('AB'), isTrue);

        final forty = 'x' * 40;
        await store.save(forty, [a]);
        expect(await store.exists(forty), isTrue);
        expect(QueueStore.validateName('  $forty '), forty);
      },
    );
  });
}
