// Regression: a pre-scrap WIP build wrote `sonata.sqlite` at
// user_version 2. Opening it with today's schemaVersion 1 must
// recreate the schema instead of throwing on the downgrade.

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

void main() {
  test('v2 file reopens: downgrade handler recreates schema', () async {
    final dir = await Directory.systemTemp.createTemp('sonata_downgrade');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/sonata.sqlite');

    // Craft the foreign v2 file: user_version 2, incompatible tracks.
    final raw = sqlite3.sqlite3.open(file.path);
    raw.execute('PRAGMA user_version = 2');
    raw.execute('CREATE TABLE tracks (id TEXT PRIMARY KEY, rawJson TEXT)');
    raw.execute("INSERT INTO tracks VALUES ('legacy1', '{}')");
    raw.close();

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);

    // First query triggers open + migration; must not throw.
    final rows = await db.select(db.tracks).get();
    expect(rows, isEmpty);

    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.first, 1);

    // FTS recreated alongside.
    final fts = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='tracks_fts'",
        )
        .get();
    expect(fts, hasLength(1));
  });
}
