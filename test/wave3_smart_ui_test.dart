import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sonata/data/library.dart';
import 'package:sonata/domain/smart_playlists.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/state.dart';

const int day = msPerDay;

/// Fixed evaluation clock: 2026-06-15T12:00Z.
final int now = DateTime.utc(2026, 6, 15, 12).millisecondsSinceEpoch;

int daysAgo(int n) => now - n * day;

Track track(String id, {String title = 'Title'}) =>
    Track(id, title, 'Artist', ms: 180000);

/// a: favourite, 5 plays, 60d ago.      b: 12 plays, 2d ago.
/// c: never played.                     d: 1 play, 1d ago.
/// e: 2 plays, 6d ago.                  f: favourite, 3 plays, 40d ago.
/// g: favourite, never played.          h: NOT favourite, 4 plays, 45d ago.
final List<Track> fixture = [
  track('a', title: 'Alpha'),
  track('b', title: 'Beta'),
  track('c', title: 'Gamma'),
  track('d', title: 'Delta'),
  track('e', title: 'Epsilon'),
  track('f', title: 'Zeta'),
  track('g', title: 'Eta'),
  track('h', title: 'Theta'),
];

final Map<String, ListenAgg> fixtureListens = {
  'a': ListenAgg(count: 5, seconds: 900, lastMs: daysAgo(60)),
  'b': ListenAgg(count: 12, seconds: 3000, lastMs: daysAgo(2)),
  'd': ListenAgg(count: 1, seconds: 180, lastMs: daysAgo(1)),
  'e': ListenAgg(count: 2, seconds: 360, lastMs: daysAgo(6)),
  'f': ListenAgg(count: 3, seconds: 540, lastMs: daysAgo(40)),
  'h': ListenAgg(count: 4, seconds: 720, lastMs: daysAgo(45)),
};

const Set<String> fixtureFavourites = {'a', 'f', 'g'};

List<SmartShelf> fixtureShelves({List<SmartPlaylistDef> userDefs = const []}) =>
    buildSmartShelves(
      tracks: fixture,
      listens: fixtureListens,
      favouriteIds: fixtureFavourites,
      userDefs: userDefs,
      nowMs: now,
    );

SmartShelf shelfById(List<SmartShelf> shelves, String id) =>
    shelves.singleWhere((s) => s.id == id);

List<String> ids(List<Track> tracks) => [for (final t in tracks) t.id];

Track recTrack(String suffix, String title) => Track(
  'content://media/external/audio/media/$suffix',
  title,
  'Artist $suffix',
  album: 'Album',
  ms: 180000,
  modified: 1000,
  format: 'audio/mpeg',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Shared in-memory Library for the history/notifier integration tests.
  late final Library dbLib;
  late final Future<void> Function() closeDb;
  late final Track rec1;
  late final Track rec2;
  late final Track rec3;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final rawDb = await openDatabase(
      inMemoryDatabasePath,
      version: 1,
      onCreate: Library.initialize,
    );
    closeDb = rawDb.close;
    dbLib = Library(rawDb);
    rec1 = recTrack('r1', 'Recorded One');
    rec2 = recTrack('r2', 'Recorded Two');
    rec3 = recTrack('r3', 'Recorded Three');
    await dbLib.index([rec1, rec2, rec3]);
    await dbLib.save(Library.likes, [rec1]);
    await dbLib.record(rec1, 30);
    await dbLib.record(rec1, 12);
    await dbLib.record(rec2, 10);
  });

  tearDownAll(() => closeDb());

  group('history mapping (Library.history rows -> ListenAgg)', () {
    test('maps count/seconds/last, firstMs stays 0', () {
      final rows = <Listen>[
        (track: fixture[0], count: 5, seconds: 900, last: daysAgo(60)),
        (track: fixture[1], count: 12, seconds: 3000, last: daysAgo(2)),
      ];
      final aggs = listenAggsFromHistory(rows);
      expect(
        aggs['a'],
        ListenAgg(count: 5, seconds: 900, lastMs: daysAgo(60), firstMs: 0),
      );
      expect(aggs['b']!.count, 12);
      expect(aggs['b']!.seconds, 3000);
      expect(aggs['b']!.lastMs, daysAgo(2));
      expect(listenAggsFromHistory(const []), isEmpty);
    });

    test('smartInputFor combines tracks, aggs and favourites', () {
      final input = smartInputFor(
        tracks: fixture,
        historyRows: [
          (track: fixture[3], count: 1, seconds: 180, last: daysAgo(1)),
        ],
        favouriteIds: fixtureFavourites,
        nowMs: now,
      );
      expect(input.tracks, fixture);
      expect(input.favouriteIds, fixtureFavourites);
      expect(input.aggFor('d')!.count, 1);
      expect(input.aggFor('c'), isNull);
      expect(ids(evaluate(SmartRules.neverPlayed(), input)), [
        'a',
        'b',
        'c',
        'e',
        'f',
        'g',
        'h',
      ]);
    });

    test('favouriteIdsOf reads only the likes shelf', () {
      final lists = <String, List<Track>>{
        Library.likes: [fixture[0], fixture[5]],
        'Mix': [fixture[1]],
      };
      expect(favouriteIdsOf(lists), {'a', 'f'});
      expect(favouriteIdsOf(const {}), isEmpty);
    });

    test('end-to-end over an in-memory Library', () async {
      final rows = await dbLib.history(0);
      final aggs = listenAggsFromHistory(rows);
      expect(aggs[rec1.id]!.count, 2);
      expect(aggs[rec1.id]!.seconds, 42);
      expect(aggs[rec1.id]!.firstMs, 0);
      expect(aggs[rec1.id]!.lastMs, greaterThan(0));
      expect(aggs[rec2.id]!.count, 1);
      expect(aggs.containsKey(rec3.id), isFalse);

      final lists = await dbLib.lists();
      final shelves = buildSmartShelves(
        tracks: await dbLib.device(),
        listens: aggs,
        favouriteIds: favouriteIdsOf(lists),
        userDefs: const [],
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
      expect(
        ids(shelfById(shelves, smartBuiltinRecentlyPlayedId).tracks).toSet(),
        {rec1.id, rec2.id},
      );
      expect(ids(shelfById(shelves, smartBuiltinNeverPlayedId).tracks), [
        rec3.id,
      ]);
      expect(shelfById(shelves, smartBuiltinForgottenId).tracks, isEmpty);
    });
  });

  group('builtins via buildSmartShelves', () {
    test('all five builtins are always present, in order', () {
      final shelves = fixtureShelves();
      expect(shelves.map((s) => s.id), [
        smartBuiltinForgottenId,
        smartBuiltinNewGemsId,
        smartBuiltinTopPlayedId,
        smartBuiltinRecentlyPlayedId,
        smartBuiltinNeverPlayedId,
      ]);
      expect(shelves.every((s) => s.builtin), isTrue);
      expect(shelves.map((s) => s.name), [
        'Forgotten Favorites',
        'New Gems',
        'Top Played',
        'Recently Played',
        'Never Played',
      ]);
    });

    test('forgottenFavorites(days:30) is used as-is (not favourite-only)', () {
      // 'h' is not a favourite but still qualifies: the builtin's
      // favouriteOnly defaults to false, so it matches >=1 play, >30d ago.
      final forgotten = shelfById(
        fixtureShelves(),
        smartBuiltinForgottenId,
      ).tracks;
      expect(ids(forgotten).toSet(), {'a', 'f', 'h'});
      expect(forgotten, hasLength(3));
    });

    test('newGems (max 2 plays, played at least once)', () {
      expect(ids(shelfById(fixtureShelves(), smartBuiltinNewGemsId).tracks), [
        'd',
        'e',
      ]);
    });

    test('topPlayed (30d, min 3 plays) sorted playsDesc', () {
      expect(ids(shelfById(fixtureShelves(), smartBuiltinTopPlayedId).tracks), [
        'b',
      ]);
    });

    test('recentlyPlayed (7d) sorted lastPlayedDesc', () {
      expect(
        ids(shelfById(fixtureShelves(), smartBuiltinRecentlyPlayedId).tracks),
        ['d', 'b', 'e'],
      );
    });

    test('neverPlayed sorted titleAsc', () {
      // Eta (g) before Gamma (c).
      expect(
        ids(shelfById(fixtureShelves(), smartBuiltinNeverPlayedId).tracks),
        ['g', 'c'],
      );
    });

    test('empty library -> every shelf present but empty (cheap guard)', () {
      final shelves = buildSmartShelves(
        tracks: const [],
        listens: const {},
        favouriteIds: const {},
        userDefs: [
          SmartPlaylistDef(name: 'Heavy', rules: SmartRules.neverPlayed()),
        ],
        nowMs: now,
      );
      expect(shelves, hasLength(6));
      expect(shelves.every((s) => s.tracks.isEmpty), isTrue);
      expect(
        evaluateSmartRules(
          SmartRules.neverPlayed(),
          SmartInput(tracks: const [], nowMs: now),
        ),
        isEmpty,
      );
    });
  });

  group('user defs evaluation', () {
    test('sort + maxTracks cap applied', () {
      final def = SmartPlaylistDef(
        name: 'Heavy',
        rules: SmartRules.simple([const SmartRule.minPlays(2)]),
        sort: SmartSort.playsDesc,
        maxTracks: 2,
      );
      final shelf = shelfById(fixtureShelves(userDefs: [def]), 'user:Heavy');
      expect(shelf.builtin, isFalse);
      expect(ids(shelf.tracks), ['b', 'a']);
    });

    test('maxMs cap applied in sorted order', () {
      final def = SmartPlaylistDef(
        name: 'Short',
        rules: SmartRules.simple([const SmartRule.minPlays(1)]),
        sort: SmartSort.titleAsc,
        maxMs: 500000,
      );
      final shelf = shelfById(fixtureShelves(userDefs: [def]), 'user:Short');
      // Title order a(180k) + b(180k in this fixture) fits; +d would cross.
      expect(ids(shelf.tracks), ['a', 'b']);
    });
  });

  group('persistence (smart.playlists.v1)', () {
    final def = SmartPlaylistDef(
      name: 'Heavy',
      rules: SmartRules.topPlayed(days: 14, minPlays: 2),
      sort: SmartSort.playsDesc,
      maxTracks: 10,
      maxMs: 3600000,
    );

    test('toJson shape and round-trip', () async {
      final json = def.toJson();
      expect(
        json.keys,
        containsAll(['name', 'rules', 'sort', 'maxTracks', 'maxMs']),
      );
      expect(json['name'], 'Heavy');
      expect(json['sort'], 'playsDesc');
      final decoded = decodeSmartPlaylistDefs(encodeSmartPlaylistDefs([def]));
      expect(decoded, [def]);
      // Also survives a raw JSON string round-trip.
      final raw = jsonEncode([json]);
      expect(decodeSmartPlaylistDefs(raw), [def]);
    });

    test('corrupt entries are skipped, valid ones kept', () {
      final raw = jsonEncode([
        def.toJson(),
        {
          'name': 'BadRule',
          'rules': {
            'groups': [
              {
                'logic': 'all',
                'rules': [
                  {'field': 'mood', 'op': 'eq', 'value': 1},
                ],
              },
            ],
          },
          'sort': 'titleAsc',
        },
        {'rules': def.rules.toJson()}, // no name
        'junk',
        42,
      ]);
      expect(decodeSmartPlaylistDefs(raw), [def]);
      expect(decodeSmartPlaylistDefs('not json'), isEmpty);
      expect(decodeSmartPlaylistDefs('{}'), isEmpty);
      expect(decodeSmartPlaylistDefs(null), isEmpty);
      expect(decodeSmartPlaylistDefs(''), isEmpty);
    });

    test('loadSmartPlaylistDefs reads the prefs key', () async {
      SharedPreferences.setMockInitialValues({
        smartPlaylistsPrefsKey: encodeSmartPlaylistDefs([def]),
      });
      final prefs = await SharedPreferences.getInstance();
      expect(loadSmartPlaylistDefs(prefs), [def]);

      SharedPreferences.setMockInitialValues({});
      final empty = await SharedPreferences.getInstance();
      expect(loadSmartPlaylistDefs(empty), isEmpty);
    });
  });

  group('CRUD pure helpers', () {
    SmartPlaylistDef named(String name, {int minPlays = 1}) => SmartPlaylistDef(
      name: name,
      rules: SmartRules.simple([SmartRule.minPlays(minPlays)]),
    );

    test('upsert adds, then replaces case-insensitively', () {
      var defs = upsertSmartPlaylistDefs(const [], named('Heavy'));
      defs = upsertSmartPlaylistDefs(defs, named('heavy', minPlays: 9));
      expect(defs, hasLength(1));
      expect(defs.single.name, 'heavy');
      expect(defs.single.rules, named('heavy', minPlays: 9).rules);
    });

    test('upsert with replaceName renames in place', () {
      final defs = upsertSmartPlaylistDefs(
        [named('Heavy'), named('Other')],
        named('Renamed'),
        replaceName: 'heavy',
      );
      expect(defs.map((d) => d.name), ['Renamed', 'Other']);
    });

    test('rename onto an existing name keeps names unique', () {
      final defs = upsertSmartPlaylistDefs(
        [named('Heavy'), named('Other')],
        named('Other', minPlays: 3),
        replaceName: 'Heavy',
      );
      expect(defs, hasLength(1));
      expect(defs.single.rules, named('Other', minPlays: 3).rules);
    });

    test('remove is case-insensitive; empty names are ignored', () {
      final defs = [named('Heavy'), named('Other')];
      expect(removeSmartPlaylistDef(defs, 'HEAVY'), [named('Other')]);
      expect(upsertSmartPlaylistDefs(defs, named('  ')), defs);
    });
  });

  group('v1 templates', () {
    test('rules match the builtin constructors', () {
      expect(
        smartRulesForTemplate('forgotten', days: 14, minPlays: 2),
        SmartRules.forgottenFavorites(days: 14, minPlays: 2),
      );
      expect(
        smartRulesForTemplate('topPlayed', days: 14, minPlays: 2),
        SmartRules.topPlayed(days: 14, minPlays: 2),
      );
      expect(
        smartRulesForTemplate('recentlyPlayed', days: 3),
        SmartRules.recentlyPlayed(days: 3),
      );
      expect(smartRulesForTemplate('neverPlayed'), SmartRules.neverPlayed());
      expect(
        smartRulesForTemplate('newGems', maxPlays: 5, minPlays: 99, days: 999),
        SmartRules.newGems(maxPlays: 5),
      );
      expect(
        smartRulesForTemplate('custom', days: 9, minPlays: 2),
        SmartRules.simple([
          const SmartRule.minPlays(2),
          const SmartRule.playedWithinDays(9),
        ]),
      );
    });

    test('sorts per template, unknown template throws', () {
      expect(smartSortForTemplate('forgotten'), SmartSort.randomDaily);
      expect(smartSortForTemplate('newGems'), SmartSort.lastPlayedDesc);
      expect(smartSortForTemplate('topPlayed'), SmartSort.playsDesc);
      expect(smartSortForTemplate('recentlyPlayed'), SmartSort.lastPlayedDesc);
      expect(smartSortForTemplate('neverPlayed'), SmartSort.titleAsc);
      expect(smartSortForTemplate('custom'), SmartSort.lastPlayedDesc);
      expect(() => smartRulesForTemplate('nope'), throwsArgumentError);
      expect(() => smartSortForTemplate('nope'), throwsArgumentError);
      expect(smartTemplateIds, [
        'forgotten',
        'newGems',
        'topPlayed',
        'recentlyPlayed',
        'neverPlayed',
        'custom',
      ]);
    });
  });

  group('Shelves/SmartShelves notifiers (ProviderContainer)', () {
    test('add/update/delete smart playlist flows into smartShelves', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          preferences.overrideWithValue(prefs),
          library.overrideWithValue(dbLib),
        ],
      );
      addTearDown(container.dispose);

      await container.read(shelves.future);
      var shelvesNow = await container.read(smartShelves.future);
      expect(shelvesNow.where((s) => !s.builtin), isEmpty);
      expect(
        ids(shelfById(shelvesNow, smartBuiltinRecentlyPlayedId).tracks).toSet(),
        {rec1.id, rec2.id},
      );

      await container
          .read(shelves.notifier)
          .addSmartPlaylist(
            SmartPlaylistDef(
              name: 'Recent Mix',
              rules: SmartRules.recentlyPlayed(days: 7),
              sort: SmartSort.lastPlayedDesc,
            ),
          );
      shelvesNow = await container.read(smartShelves.future);
      final added = shelfById(shelvesNow, 'user:Recent Mix');
      expect(ids(added.tracks).toSet(), {rec1.id, rec2.id});
      // Persisted under the v1 key.
      expect(loadSmartPlaylistDefs(prefs).map((d) => d.name), ['Recent Mix']);

      await container
          .read(shelves.notifier)
          .updateSmartPlaylist(
            'Recent Mix',
            SmartPlaylistDef(
              name: 'Unplayed Mix',
              rules: SmartRules.neverPlayed(),
            ),
          );
      shelvesNow = await container.read(smartShelves.future);
      expect(shelvesNow.any((s) => s.id == 'user:Recent Mix'), isFalse);
      expect(ids(shelfById(shelvesNow, 'user:Unplayed Mix').tracks), [rec3.id]);

      await container
          .read(shelves.notifier)
          .deleteSmartPlaylist('unplayed mix');
      shelvesNow = await container.read(smartShelves.future);
      expect(shelvesNow.where((s) => !s.builtin), isEmpty);
      expect(loadSmartPlaylistDefs(prefs), isEmpty);
    });
  });
}
