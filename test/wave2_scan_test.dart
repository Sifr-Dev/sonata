import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/library.dart';
import 'package:sonata/domain/track.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Track dev(
  String id,
  int modified, {
  String title = 'Song',
  String composer = '',
  String path = '',
}) => Track(
  'content://media/external/audio/media/$id',
  title,
  'Performer',
  album: 'Album',
  ms: 60000,
  modified: modified,
  composer: composer,
  path: path,
  format: 'audio/mpeg',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('modifiedById', () {
    test('maps ids to modified stamps', () {
      expect(modifiedById([dev('1', 100), dev('2', 200)]), {
        'content://media/external/audio/media/1': 100,
        'content://media/external/audio/media/2': 200,
      });
      expect(modifiedById(const []), isEmpty);
    });
  });

  group('pathsNeedingEnrichment', () {
    test('empty library: everything needs enrichment', () {
      final scanned = [dev('1', 100), dev('2', 200)];
      expect(pathsNeedingEnrichment(scanned, const []), scanned);
    });

    test('unchanged modified is excluded, changed and new are kept', () {
      final existing = [dev('1', 100), dev('2', 200)];
      final scanned = [
        // Same id + modified: excluded even though the plain MediaStore
        // row differs from the stored enriched row.
        dev('1', 100, title: 'Plain Store Title'),
        dev('2', 201), // changed file
        dev('3', 300), // new id
      ];
      final needing = pathsNeedingEnrichment(scanned, existing);
      expect(needing.map((t) => t.id), [scanned[1].id, scanned[2].id]);
    });

    test('scanned order preserved; vanished tracks ignored', () {
      final existing = [dev('gone', 1), dev('keep', 5)];
      final scanned = [dev('new', 9), dev('keep', 5), dev('keep2', 6)];
      expect(pathsNeedingEnrichment(scanned, existing).map((t) => t.id), [
        scanned[0].id,
        scanned[2].id,
      ]);
      expect(pathsNeedingEnrichment(const [], existing), isEmpty);
    });

    test('returned tracks are the scanned ones (paths intact)', () {
      final scanned = [dev('p', 7, path: '/storage/emulated/0/Music/p.mp3')];
      final needing = pathsNeedingEnrichment(scanned, const []);
      expect(needing.single.path, '/storage/emulated/0/Music/p.mp3');
    });
  });

  group('shouldSkipScan', () {
    test('skips only when known, unchanged and populated', () {
      expect(shouldSkipScan(42, 42, true), isTrue);
    });

    test('generation 0 (unknown) never skips, even when equal', () {
      expect(shouldSkipScan(0, 0, true), isFalse);
      expect(shouldSkipScan(0, null, true), isFalse);
    });

    test('missing or stale stored generation never skips', () {
      expect(shouldSkipScan(42, null, true), isFalse);
      expect(shouldSkipScan(43, 42, true), isFalse);
      expect(shouldSkipScan(42, 0, true), isFalse);
    });

    test('empty library never skips', () {
      expect(shouldSkipScan(42, 42, false), isFalse);
    });
  });

  group('DeviceMusic.generation', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() async {
      messenger.setMockMethodCallHandler(DeviceMusic.channel, null);
    });

    test('returns the native generation', () async {
      String? method;
      messenger.setMockMethodCallHandler(DeviceMusic.channel, (call) async {
        method = call.method;
        return 4242;
      });
      expect(await DeviceMusic().generation(), 4242);
      expect(method, 'mediaGeneration');
    });

    test('null reply (older native side) falls back to 0', () async {
      messenger.setMockMethodCallHandler(
        DeviceMusic.channel,
        (call) async => null,
      );
      expect(await DeviceMusic().generation(), 0);
    });

    test('platform error falls back to 0', () async {
      messenger.setMockMethodCallHandler(DeviceMusic.channel, (call) async {
        throw PlatformException(code: 'media');
      });
      expect(await DeviceMusic().generation(), 0);
    });
  });

  group('Library.index modified pre-check (SQLite)', () {
    late Library lib;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final db = await openDatabase(
        inMemoryDatabasePath,
        version: 1,
        onCreate: Library.initialize,
      );
      lib = Library(db);
    });

    test(
      'unchanged modified keeps stored enrichment on plain rescan',
      () async {
        final enriched = dev('e1', 100, title: 'Tag Title', composer: 'Bach');
        await lib.index([enriched]);
        // A rescan after diff-before-TagLib carries the plain MediaStore
        // row for this unchanged file; the stored row must survive.
        await lib.index([dev('e1', 100, title: 'Store Title')]);
        final got = (await lib.device()).singleWhere(
          (t) => t.id == enriched.id,
        );
        expect(got.title, 'Tag Title');
        expect(got.composer, 'Bach');
      },
    );

    test('metadata edits survive a same-modified rescan', () async {
      final original = dev('u1', 10);
      await lib.index([original]);
      await lib.updateMetadata(original.copyWith(title: 'Renamed'));
      await lib.index([original]);
      final got = (await lib.device()).singleWhere((t) => t.id == original.id);
      expect(got.title, 'Renamed');
    });

    test('changed modified still replaces the stored row', () async {
      await lib.index([dev('c1', 100, title: 'Old')]);
      await lib.index([dev('c1', 200, title: 'New')]);
      final got = (await lib.device()).singleWhere((t) => t.id.endsWith('/c1'));
      expect(got.title, 'New');
      expect(got.modified, 200);
    });

    test('missing tracks become unavailable but stay resolvable', () async {
      final a = dev('m1', 1);
      final b = dev('m2', 2);
      await lib.index([a, b]);
      await lib.index([a]);
      expect((await lib.device()).map((t) => t.id), [a.id]);
      expect((await lib.song(b.id))?.id, b.id);
    });
  });
}
