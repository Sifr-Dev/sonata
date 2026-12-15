import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/data/repair/repair_bot.dart';
import 'package:sonata/domain/track.dart';

const _mbid = 'a4fd9f68-0907-47ee-a30d-5ce6185b25da';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    calls++;
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Object? payload, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(payload),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

Map<String, dynamic> _recordingJson() => {
  'id': _mbid,
  'title': 'Never Gonna Give You Up',
  'length': 213000,
  'artist-credit': [
    {
      'name': 'Rick Astley',
      'joinphrase': '',
      'artist': {'id': 'artist-1', 'name': 'Rick Astley'},
    },
  ],
  'releases': [
    {'id': 'rel-1', 'title': 'Whenever You Need Somebody'},
  ],
};

Track _track({
  String id = 'content://media/external/audio/media/1',
  String title = 'Wrong Title',
  String artist = 'Wrong Artist',
  String album = 'Wrong Album',
  int ms = 180000,
  String? mbids = '{"recording": "$_mbid"}',
}) => Track(
  id: id,
  title: title,
  artist: artist,
  album: album,
  albumArtist: artist,
  ms: ms,
  mbids: mbids,
);

void main() {
  group('recordingMbidOf', () {
    test('extracts from bare, object, array, and nested shapes', () {
      expect(recordingMbidOf(_track(mbids: _mbid)), _mbid);
      expect(recordingMbidOf(_track(mbids: '{"recording":"$_mbid"}')), _mbid);
      expect(recordingMbidOf(_track(mbids: '{"id":"$_mbid"}')), _mbid);
      expect(recordingMbidOf(_track(mbids: '["$_mbid"]')), _mbid);
      expect(recordingMbidOf(_track(mbids: '[{"track":"$_mbid"}]')), _mbid);
      expect(recordingMbidOf(_track(mbids: '"$_mbid"')), _mbid);
    });

    test('null for missing/garbage mbids', () {
      expect(recordingMbidOf(_track(mbids: null)), isNull);
      expect(recordingMbidOf(_track(mbids: '')), isNull);
      expect(recordingMbidOf(_track(mbids: 'not-an-mbid')), isNull);
      expect(recordingMbidOf(_track(mbids: '{"recording":"nope"}')), isNull);
    });
  });

  group('RepairBot.propose', () {
    test('diffs title/artist/album/ms against MusicBrainz', () async {
      final adapter = _FakeAdapter((options) async {
        expect(options.uri.toString(), contains('/ws/2/recording/$_mbid'));
        expect(options.uri.queryParameters['inc'], contains('artist-credits'));
        return _jsonBody(_recordingJson());
      });
      final bot = RepairBot(
        http: Dio()..httpClientAdapter = adapter,
        delay: Duration.zero,
      );
      final proposal = await bot.propose(_track());
      expect(proposal, isNotNull);
      expect(proposal!.repaired.title, 'Never Gonna Give You Up');
      expect(proposal.repaired.artist, 'Rick Astley');
      expect(proposal.repaired.album, 'Whenever You Need Somebody');
      expect(proposal.repaired.albumArtist, 'Rick Astley');
      expect(proposal.repaired.ms, 213000);
      expect(
        proposal.patches.map((p) => p.field),
        containsAll(['title', 'artist', 'album', 'albumArtist', 'ms']),
      );
      expect(proposal.repaired.mbids, _track().mbids);
    });

    test('returns null when metadata already matches', () async {
      final adapter = _FakeAdapter((_) async => _jsonBody(_recordingJson()));
      final bot = RepairBot(
        http: Dio()..httpClientAdapter = adapter,
        delay: Duration.zero,
      );
      final proposal = await bot.propose(
        _track(
          title: 'Never Gonna Give You Up',
          artist: 'Rick Astley',
          album: 'Whenever You Need Somebody',
          ms: 213000,
        ),
      );
      expect(proposal, isNull);
    });

    test('returns null without MBID and makes no request', () async {
      final adapter = _FakeAdapter((_) async => _jsonBody(_recordingJson()));
      final bot = RepairBot(
        http: Dio()..httpClientAdapter = adapter,
        delay: Duration.zero,
      );
      expect(await bot.propose(_track(mbids: null)), isNull);
      expect(adapter.calls, 0);
    });

    test('lookup failure degrades to null proposal', () async {
      final adapter = _FakeAdapter((_) async => _jsonBody({}, status: 404));
      final bot = RepairBot(
        http: Dio()..httpClientAdapter = adapter,
        delay: Duration.zero,
      );
      expect(await bot.propose(_track()), isNull);
    });
  });

  group('RepairBot.scan', () {
    test('only queries MBID candidates, throttles between calls', () async {
      final adapter = _FakeAdapter((_) async => _jsonBody(_recordingJson()));
      final delays = <Duration>[];
      final bot = RepairBot(
        http: Dio()..httpClientAdapter = adapter,
        delay: const Duration(seconds: 1),
        sleeper: (d) async => delays.add(d),
      );
      final proposals = await bot.scan([
        _track(),
        _track(id: 'content://media/external/audio/media/2', mbids: null),
        _track(id: 'content://media/external/audio/media/3'),
      ]);
      expect(proposals, hasLength(2));
      expect(adapter.calls, 2);
      expect(delays, [const Duration(seconds: 1)]);
    });
  });

  test('applying a proposal updates Drift and preserves mbids', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = DriftTrackRepository(db);
    final original = _track();
    await repo.upsertAll([original]);

    final adapter = _FakeAdapter((_) async => _jsonBody(_recordingJson()));
    final bot = RepairBot(
      http: Dio()..httpClientAdapter = adapter,
      delay: Duration.zero,
    );
    final proposal = await bot.propose(original);
    expect(proposal, isNotNull);
    await repo.upsertAll([proposal!.repaired]);

    final stored = await repo.byId(original.id);
    expect(stored, isNotNull);
    expect(stored!.title, 'Never Gonna Give You Up');
    expect(stored.artist, 'Rick Astley');
    expect(stored.mbids, original.mbids);
  });
}
