import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/smart_playlists.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/library_view.dart';

Track _t(
  String id,
  String title, {
  String artist = 'A',
  String album = 'Al',
  String genre = 'Rock',
  int year = 1990,
  int ms = 180000,
  String folder = '/music/rock',
}) => Track(
  id: id,
  title: title,
  artist: artist,
  album: album,
  genre: genre,
  year: year,
  ms: ms,
  folder: folder,
);

void main() {
  final tracks = [
    _t('1', 'Sunrise Avenue', year: 1995),
    _t(
      '2',
      'Blue In Green',
      artist: 'Miles',
      genre: 'Jazz',
      year: 1959,
      ms: 320000,
    ),
    _t('3', 'Electric Heart', year: 1992),
    _t('4', 'Quiet Storm', genre: 'Jazz', year: 1971, ms: 240000),
  ];
  const listens = <String, ({int count, int lastMs})>{
    '1': (count: 9, lastMs: 1700000000000),
    '3': (count: 2, lastMs: 1000),
  };
  const now = 1700000000000;

  group('resolveSmartPlaylist', () {
    test('AND contains + year greaterThan', () {
      const def = SmartPlaylistDef(
        name: 'x',
        rules: [
          SmartRule(field: SmartField.genre, op: SmartOp.equals, value: 'rock'),
          SmartRule(
            field: SmartField.year,
            op: SmartOp.greaterThan,
            value: '1993',
          ),
        ],
      );
      final out = resolveSmartPlaylist(
        def,
        tracks,
        listens: listens,
        nowMs: now,
      );
      expect(out.map((t) => t.id), ['1']);
    });

    test('OR mode matches either rule', () {
      const def = SmartPlaylistDef(
        name: 'x',
        mode: RuleMode.or,
        rules: [
          SmartRule(field: SmartField.genre, op: SmartOp.equals, value: 'Jazz'),
          SmartRule(
            field: SmartField.playCount,
            op: SmartOp.greaterThan,
            value: '5',
          ),
        ],
      );
      final out = resolveSmartPlaylist(
        def,
        tracks,
        listens: listens,
        nowMs: now,
      );
      expect(out.map((t) => t.id), containsAll(['1', '2', '4']));
      expect(out.map((t) => t.id), isNot(contains('3')));
    });

    test('liked isTrue + withinLastDays', () {
      const favs = SmartPlaylistDef(
        name: 'f',
        rules: [SmartRule(field: SmartField.liked, op: SmartOp.isTrue)],
      );
      expect(
        resolveSmartPlaylist(
          favs,
          tracks,
          listens: listens,
          favouriteIds: {'2'},
          nowMs: now,
        ).map((t) => t.id),
        ['2'],
      );
      const recent = SmartPlaylistDef(
        name: 'r',
        rules: [
          SmartRule(
            field: SmartField.lastPlayedMs,
            op: SmartOp.withinLastDays,
            value: '30',
          ),
        ],
      );
      expect(
        resolveSmartPlaylist(
          recent,
          tracks,
          listens: listens,
          nowMs: now,
        ).map((t) => t.id),
        ['1'],
      );
    });

    test('sort + limit + dedupe', () {
      const def = SmartPlaylistDef(
        name: 'x',
        sortField: 'plays',
        ascending: false,
        limit: 2,
      );
      final dupes = [...tracks, tracks.first];
      final out = resolveSmartPlaylist(
        def,
        dupes,
        listens: listens,
        nowMs: now,
      );
      expect(out.length, 2);
      expect(out.first.id, '1'); // most played first
    });

    test('empty rules match all (browse semantics)', () {
      const def = SmartPlaylistDef(name: 'all');
      expect(resolveSmartPlaylist(def, tracks, nowMs: now), hasLength(4));
    });
  });

  group('smart playlist JSON', () {
    test('round-trip preserves rules/sort/limit', () {
      const defs = [
        SmartPlaylistDef(
          name: 'Mix',
          mode: RuleMode.or,
          rules: [
            SmartRule(
              field: SmartField.genre,
              op: SmartOp.contains,
              value: 'rock',
            ),
            SmartRule(field: SmartField.liked, op: SmartOp.isTrue),
          ],
          sortField: 'plays',
          ascending: false,
          limit: 25,
        ),
      ];
      final decoded = decodeSmartPlaylists(encodeSmartPlaylists(defs));
      expect(decoded, hasLength(1));
      expect(decoded.single, isNotNull);
      final d = decoded.single;
      expect(d.name, 'Mix');
      expect(d.mode, RuleMode.or);
      expect(d.rules, hasLength(2));
      expect(d.rules.first.field, SmartField.genre);
      expect(d.rules.last.op, SmartOp.isTrue);
      expect(d.sortField, 'plays');
      expect(d.ascending, isFalse);
      expect(d.limit, 25);
    });

    test('malformed inputs decode to empty/skip', () {
      expect(decodeSmartPlaylists(null), isEmpty);
      expect(decodeSmartPlaylists(''), isEmpty);
      expect(decodeSmartPlaylists('{bad json'), isEmpty);
      expect(
        decodeSmartPlaylists('{"playlists":[{"name":""},{"x":1}]}'),
        isEmpty,
      );
      expect(
        decodeSmartPlaylists(
          '{"playlists":[{"name":"ok","rules":[{"field":"nope","op":"contains"}]}]}',
        ).single.rules,
        isEmpty,
      );
    });

    test('templates are well-formed', () {
      expect(kSmartPlaylistTemplates, isNotEmpty);
      for (final t in kSmartPlaylistTemplates) {
        expect(t.name, isNotEmpty);
        expect(t.rules, isNotEmpty);
      }
    });
  });

  group('duplicateGroups', () {
    test('groups same title+artist+duration, skips unknown duration', () {
      final lib = [
        _t('a', 'Song', ms: 100000),
        _t('b', 'Song', ms: 100000),
        _t('c', 'Song', ms: 200000),
        _t('d', 'Other', ms: 0),
        _t('e', 'Other', ms: 0),
        _t('f', 'Solo', ms: 50000),
      ];
      final groups = duplicateGroups(lib);
      expect(groups, hasLength(1));
      expect(groups.single.tracks.map((t) => t.id), ['a', 'b']);
    });

    test('ordered by count desc then title', () {
      final lib = [
        _t('a', 'Beta', ms: 100000),
        _t('b', 'Beta', ms: 100000),
        _t('c', 'Alpha', ms: 90000),
        _t('d', 'Alpha', ms: 90000),
        _t('e', 'Alpha', ms: 90000),
      ];
      final groups = duplicateGroups(lib);
      expect(groups.first.title, 'Alpha');
      expect(groups.first.tracks, hasLength(3));
    });
  });
}
