// Wave 31: SNBK backup restore — tolerant purely-parsed sections and
// Drift persistence for listens aggregates + lyrics.

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/backup.dart';
import 'package:sonata/data/backup_restore.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart';

void main() {
  group('parseRestoredListens', () {
    test('parses valid rows including string/number coercion', () {
      final rows = parseRestoredListens(<Object?, Object?>{
        't1': <String, Object?>{
          'count': 3,
          'seconds': 90,
          'lastMs': 1700000000000,
        },
        ' t2 ': <String, Object?>{
          'count': '4',
          'seconds': 12.0,
          'lastMs': '1700000001000',
        },
      });
      expect(rows, <RestoredListenAgg>[
        const RestoredListenAgg(
          trackId: 't1',
          count: 3,
          seconds: 90,
          lastMs: 1700000000000,
        ),
        const RestoredListenAgg(
          trackId: 't2',
          count: 4,
          seconds: 12,
          lastMs: 1700000001000,
        ),
      ]);
    });

    test('skips malformed entries and non-map sections', () {
      expect(parseRestoredListens(null), isEmpty);
      expect(parseRestoredListens('nope'), isEmpty);
      expect(parseRestoredListens(<Object?>[]), isEmpty);
      final rows = parseRestoredListens(<Object?, Object?>{
        '': <String, Object?>{'count': 2},
        'zero': <String, Object?>{'count': 0, 'seconds': 10},
        'neg': <String, Object?>{'count': -3, 'seconds': 10},
        'notMap': 'garbage',
        'badNum': <String, Object?>{'count': 'abc'},
        'ok': <String, Object?>{'count': 1},
      });
      expect(rows, hasLength(1));
      expect(rows.single.trackId, 'ok');
      expect(rows.single.seconds, 0);
      expect(rows.single.lastMs, 0);
    });

    test('clamps extreme values', () {
      final rows = parseRestoredListens(<Object?, Object?>{
        'big': <String, Object?>{
          'count': 999999,
          'seconds': 1 << 40,
          'lastMs': 1 << 60,
        },
      });
      expect(rows.single.count, 10000);
      expect(rows.single.seconds, 315360000);
      expect(rows.single.lastMs, 1 << 52);
    });
  });

  group('parseRestoredLyrics', () {
    test('keeps non-empty ids/bodies and trims ids', () {
      final out = parseRestoredLyrics(<Object?, Object?>{
        ' t1 ': '[00:01.00]Hi',
        'empty': '   ',
        'notString': 42,
        '': 'body',
        'multi': 'line1\nline2',
      });
      expect(out, <String, String>{
        't1': '[00:01.00]Hi',
        'multi': 'line1\nline2',
      });
    });

    test('returns empty for non-map sections', () {
      expect(parseRestoredLyrics(null), isEmpty);
      expect(parseRestoredLyrics(3), isEmpty);
    });
  });

  group('backup round-trip into Drift', () {
    test('restores listens aggregates and lyrics from SNBK sections', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final listens = DriftListenRepository(db);
      final lyrics = DriftLyricsRepository(db);

      final bytes = await createBackup(
        sectionsData: <String, Object?>{
          'listens': listensSection(
            <String, ({int count, int seconds, int lastMs})>{
              't1': (count: 3, seconds: 90, lastMs: 1700000000000),
              't2': (count: 1, seconds: 12, lastMs: 1700000001000),
            },
          ),
          'lyrics': lyricsSection(<String, String>{
            't1': '[00:01.00]La la la',
            't2': '[00:02.00]Second',
          }),
        },
        createdAtMs: 1700000000000,
      );
      final plan = await planRestore(bytes);

      final restored = parseRestoredListens(plan.sections['listens']);
      for (final row in restored) {
        await listens.restoreAggregate(
          row.trackId,
          count: row.count,
          seconds: row.seconds,
          lastMs: row.lastMs,
        );
      }
      final aggs = {
        for (final a in await listens.aggregates(limit: 10)) a.trackId: a,
      };
      expect(aggs['t1']!.count, 3);
      expect(aggs['t1']!.seconds, 90);
      expect(aggs['t1']!.lastMs, 1700000000000);
      expect(aggs['t2']!.count, 1);
      expect(aggs['t2']!.seconds, 12);
      expect(aggs['t2']!.lastMs, 1700000001000);

      final bodies = parseRestoredLyrics(plan.sections['lyrics']);
      for (final entry in bodies.entries) {
        await lyrics.put(
          LyricsData(trackId: entry.key, body: entry.value, source: 'backup'),
        );
      }
      expect(await lyrics.allBodies(), <String, String>{
        't1': '[00:01.00]La la la',
        't2': '[00:02.00]Second',
      });
    });

    test(
      'restoreAggregate ignores empty ids and non-positive counts',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final listens = DriftListenRepository(db);
        await listens.restoreAggregate('', count: 2, seconds: 10, lastMs: 1);
        await listens.restoreAggregate('t1', count: 0, seconds: 10, lastMs: 1);
        await listens.restoreAggregate('t1', count: -2, seconds: 10, lastMs: 1);
        expect(await listens.aggregates(limit: 10), isEmpty);
      },
    );

    test(
      'restoreAggregate distributes seconds exactly and preserves lastMs',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final listens = DriftListenRepository(db);
        await listens.restoreAggregate(
          't1',
          count: 4,
          seconds: 10,
          lastMs: 1700000005000,
        );
        final agg = (await listens.aggregates(limit: 10)).single;
        expect(agg.count, 4);
        expect(agg.seconds, 10);
        expect(agg.lastMs, 1700000005000);
        expect(agg.firstMs, 1700000004997);
      },
    );

    test(
      'restoreAggregate clamps huge counts and handles missing lastMs',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final listens = DriftListenRepository(db);
        await listens.restoreAggregate(
          't1',
          count: 50000,
          seconds: -5,
          lastMs: 0,
        );
        final agg = (await listens.aggregates(limit: 10)).single;
        expect(agg.count, 10000);
        expect(agg.seconds, 0);
        expect(agg.lastMs, greaterThan(1700000000000));
      },
    );
  });

  group('LyricsRepository.allBodies', () {
    test('skips blank bodies and reflects overwrites/removals', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final lyrics = DriftLyricsRepository(db);
      await lyrics.put(
        LyricsData(trackId: 't1', body: 'hello', source: 'lrclib'),
      );
      await lyrics.put(
        LyricsData(trackId: 'blank', body: '   ', source: 'lrclib'),
      );
      expect(await lyrics.allBodies(), <String, String>{'t1': 'hello'});
      await lyrics.remove('t1');
      expect(await lyrics.allBodies(), isEmpty);
    });
  });
}
