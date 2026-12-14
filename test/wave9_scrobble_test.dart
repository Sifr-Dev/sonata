import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/data/catalog/subsonic_client.dart';
import 'package:sonata/data/scrobble.dart';
import 'package:sonata/domain/track.dart';

Track _track(
  String id, {
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
  int ms = 200000,
}) => Track(id: id, title: title, artist: artist, album: album, ms: ms);

ScrobbleEntry _entry(
  String id, {
  String title = 'Title',
  String artist = 'Artist',
  String album = 'Album',
  int listenedAtMs = 1700000000000,
  TrackSource source = TrackSource.device,
}) => ScrobbleEntry(
  trackId: id,
  artist: artist,
  title: title,
  album: album,
  listenedAtMs: listenedAtMs,
  source: source,
);

Future<SharedPreferences> _prefs() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

class _FakeSecure {
  final map = <String, String>{};

  Future<String?> read(String key) async => map[key];

  Future<void> write(String key, String value) async => map[key] = value;
}

Scrobbler _facade(
  SharedPreferences prefs, {
  Dio? http,
  _FakeSecure? secure,
  Future<bool> Function(Track track, int listenedAtMs)? subsonicScrobbler,
  Future<ServerConfig?> Function()? loadServer,
}) {
  final store = secure ?? _FakeSecure();
  return Scrobbler(
    prefs: prefs,
    http: http ?? Dio(),
    tokenReader: store.read,
    tokenWriter: store.write,
    subsonicScrobbler: subsonicScrobbler,
    loadServer: loadServer,
  );
}

void main() {
  group('shouldScrobble threshold table', () {
    test('duration <= 0 never scrobbles', () {
      expect(shouldScrobble(listenedSeconds: 9999, durationMs: 0), isFalse);
      expect(shouldScrobble(listenedSeconds: 9999, durationMs: -5000), isFalse);
    });

    test('half-duration threshold below the 240s cap', () {
      // 200s track -> threshold 100s.
      expect(shouldScrobble(listenedSeconds: 99, durationMs: 200000), isFalse);
      expect(shouldScrobble(listenedSeconds: 100, durationMs: 200000), isTrue);
      expect(shouldScrobble(listenedSeconds: 200, durationMs: 200000), isTrue);
      // 60s track -> threshold 30s.
      expect(shouldScrobble(listenedSeconds: 29, durationMs: 60000), isFalse);
      expect(shouldScrobble(listenedSeconds: 30, durationMs: 60000), isTrue);
      // 10s track -> threshold 5s; 0 listened is not enough.
      expect(shouldScrobble(listenedSeconds: 0, durationMs: 10000), isFalse);
      expect(shouldScrobble(listenedSeconds: 5, durationMs: 10000), isTrue);
    });

    test('240s cap above half duration', () {
      // 600s track -> half is 300s, capped at 240s.
      expect(shouldScrobble(listenedSeconds: 239, durationMs: 600000), isFalse);
      expect(shouldScrobble(listenedSeconds: 240, durationMs: 600000), isTrue);
      // 480s track -> half is exactly 240s.
      expect(shouldScrobble(listenedSeconds: 239, durationMs: 480000), isFalse);
      expect(shouldScrobble(listenedSeconds: 240, durationMs: 480000), isTrue);
      // 1000s track -> still 240s.
      expect(
        shouldScrobble(listenedSeconds: 239, durationMs: 1000000),
        isFalse,
      );
      expect(shouldScrobble(listenedSeconds: 240, durationMs: 1000000), isTrue);
    });
  });

  group('ScrobbleEntry', () {
    test('JSON round-trip preserves every field', () {
      final entry = _entry(
        'server:abc',
        title: 'Blue',
        artist: 'Band',
        album: 'Record',
        listenedAtMs: 1700000000123,
        source: TrackSource.server,
      );
      final decoded = ScrobbleEntry.fromJson(entry.toJson());
      expect(decoded, entry);
      expect(decoded.toJson(), entry.toJson());
    });

    test('fromJson tolerates missing keys and TrackSource. prefix', () {
      final entry = ScrobbleEntry.fromJson({
        'trackId': 'x',
        'source': 'TrackSource.youtube',
        'listenedAtMs': '4242',
      });
      expect(entry.trackId, 'x');
      expect(entry.source, TrackSource.youtube);
      expect(entry.listenedAtMs, 4242);
      expect(entry.album, '');
    });

    test('fromTrack keeps album only when non-empty', () {
      final withAlbum = ScrobbleEntry.fromTrack(
        _track('server:1', album: 'Kind of Blue'),
        listenedAtMs: 111,
      );
      expect(withAlbum.album, 'Kind of Blue');
      expect(withAlbum.source, TrackSource.server);
      expect(withAlbum.listenedAtMs, 111);

      final blank = ScrobbleEntry.fromTrack(
        _track('youtube:v', album: '   '),
        listenedAtMs: 222,
      );
      expect(blank.album, '');
      expect(blank.source, TrackSource.youtube);

      final jellyfin = ScrobbleEntry.fromTrack(
        _track('server:jellyfin:42', album: ''),
        listenedAtMs: 333,
      );
      expect(jellyfin.source, TrackSource.server);
      expect(jellyfin.album, '');
    });
  });

  group('ScrobbleQueue', () {
    test('persistence + cap drops oldest, peek/remove/clear', () async {
      final prefs = await _prefs();
      final queue = ScrobbleQueue(prefs, cap: 3);
      expect(queue.length, 0);
      expect(queue.cap, 3);

      await queue.enqueue(_entry('a'));
      await queue.enqueue(_entry('b'));
      await queue.enqueue(_entry('c'));
      await queue.enqueue(_entry('d'));
      expect(queue.length, 3);
      expect(queue.peek().map((e) => e.trackId), ['b', 'c', 'd']);

      // peek(limit) returns the oldest `limit`.
      expect(queue.peek(2).map((e) => e.trackId), ['b', 'c']);
      expect(queue.peek(0), isEmpty);

      // A fresh instance reloads the persisted JSON list.
      final reloaded = ScrobbleQueue(prefs, cap: 3);
      expect(reloaded.peek(), queue.peek());
      expect(reloaded.peek().first, _entry('b'));

      await reloaded.removeFront(1);
      expect(reloaded.peek().map((e) => e.trackId), ['c', 'd']);

      await reloaded.removeSubmitted([_entry('c')]);
      expect(reloaded.peek().map((e) => e.trackId), ['d']);

      // removeSubmitted matches by value, one copy per submitted entry.
      await reloaded.enqueue(_entry('d'));
      expect(reloaded.length, 2);
      await reloaded.removeSubmitted([_entry('d')]);
      expect(reloaded.peek().map((e) => e.trackId), ['d']);

      await reloaded.clear();
      expect(reloaded.length, 0);
      expect(ScrobbleQueue(prefs, cap: 3).length, 0);
    });

    test('corrupt persisted JSON loads as empty', () async {
      SharedPreferences.setMockInitialValues({kScrobbleQueueKey: 'not-json{'});
      final prefs = await SharedPreferences.getInstance();
      expect(ScrobbleQueue(prefs).length, 0);
    });

    test('default cap is 3000', () async {
      final prefs = await _prefs();
      expect(ScrobbleQueue(prefs).cap, 3000);
    });
  });

  group('ListenBrainzScrobbler', () {
    test('submit posts listens payload with Token auth', () async {
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(200, {'status': 'ok'}),
      );
      final client = ListenBrainzScrobbler(
        http: _dioWith(adapter),
        token: () async => 'tok-123',
        endpoint: 'https://lb.example/',
      );
      final ok = await client.submit([
        _entry(
          'a',
          title: 'Alpha',
          artist: 'Ann',
          album: 'First',
          listenedAtMs: 1700000000123,
        ),
        _entry('b', title: 'Beta', artist: 'Bob', album: ''),
      ]);
      expect(ok, isTrue);
      expect(adapter.requests, hasLength(1));
      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.toString(), 'https://lb.example/1/submit-listens');
      expect(request.headers['Authorization'], 'Token tok-123');

      final body = _bodyOf(request);
      expect(body['listen_type'], 'listens');
      final payload = body['payload'] as List;
      expect(payload, hasLength(2));
      final first = payload[0] as Map;
      expect(first['listened_at'], 1700000000);
      final meta = first['track_metadata'] as Map;
      expect(meta, {
        'track_name': 'Alpha',
        'artist_name': 'Ann',
        'release_name': 'First',
      });
      final secondMeta = (payload[1] as Map)['track_metadata'] as Map;
      expect(secondMeta.containsKey('release_name'), isFalse);
      expect(secondMeta['track_name'], 'Beta');
    });

    test('empty input or missing token sends nothing, returns false', () async {
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(200, {'status': 'ok'}),
      );
      final http = _dioWith(adapter);

      final empty = ListenBrainzScrobbler(http: http, token: () async => 'tok');
      expect(await empty.submit(const []), isFalse);

      final noToken = ListenBrainzScrobbler(
        http: http,
        token: () async => null,
      );
      expect(await noToken.submit([_entry('a')]), isFalse);

      final blankToken = ListenBrainzScrobbler(
        http: http,
        token: () async => '   ',
      );
      expect(await blankToken.submit([_entry('a')]), isFalse);

      expect(adapter.requests, isEmpty);
    });

    test('non-2xx returns false', () async {
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(500, {'error': 'boom'}),
      );
      final client = ListenBrainzScrobbler(
        http: _dioWith(adapter),
        token: () async => 'tok',
      );
      expect(await client.submit([_entry('a')]), isFalse);
      expect(adapter.requests, hasLength(1));
    });

    test('submitNowPlaying sends playing_now without listened_at', () async {
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(200, {'status': 'ok'}),
      );
      final client = ListenBrainzScrobbler(
        http: _dioWith(adapter),
        token: () async => 'tok-9',
      );
      final ok = await client.submitNowPlaying(
        _track('content://1', title: ' live ', artist: 'Act', album: 'Gig'),
      );
      expect(ok, isTrue);
      final request = adapter.requests.single;
      expect(request.headers['Authorization'], 'Token tok-9');
      final body = _bodyOf(request);
      expect(body['listen_type'], 'playing_now');
      final payload = body['payload'] as List;
      expect(payload, hasLength(1));
      final listen = payload.single as Map;
      expect(listen.containsKey('listened_at'), isFalse);
      expect(listen['track_metadata'], {
        'track_name': ' live ',
        'artist_name': 'Act',
        'release_name': 'Gig',
      });

      // No album -> no release_name.
      await client.submitNowPlaying(_track('content://2', album: ''));
      final second = _bodyOf(adapter.requests[1])['payload'] as List;
      final secondMeta = (second.single as Map)['track_metadata'] as Map;
      expect(secondMeta.containsKey('release_name'), isFalse);
    });

    test('submitNowPlaying without token sends nothing', () async {
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(200, {'status': 'ok'}),
      );
      final client = ListenBrainzScrobbler(
        http: _dioWith(adapter),
        token: () async => null,
      );
      expect(await client.submitNowPlaying(_track('x')), isFalse);
      expect(adapter.requests, isEmpty);
    });
  });

  group('Scrobbler facade', () {
    test('flags default off; token round-trips via secure storage', () async {
      final prefs = await _prefs();
      final secure = _FakeSecure();
      final facade = Scrobbler(
        prefs: prefs,
        http: Dio(),
        tokenReader: secure.read,
        tokenWriter: secure.write,
      );
      expect(facade.lbEnabled, isFalse);
      expect(facade.subsonicEnabled, isFalse);
      expect(await facade.readToken(), isNull);

      await facade.writeToken('  secret-token  ');
      expect(secure.map[kListenBrainzTokenKey], 'secret-token');
      expect(await facade.readToken(), 'secret-token');

      facade.lbEnabled = true;
      facade.subsonicEnabled = true;
      expect(prefs.getBool(kScrobbleLbEnabledKey), isTrue);
      expect(prefs.getBool(kScrobbleSubsonicEnabledKey), isTrue);
      expect(facade.lbEnabled, isTrue);
      expect(facade.subsonicEnabled, isTrue);
    });

    test(
      'disabled is a no-op: no queue, no subsonic, flush sends nothing',
      () async {
        final prefs = await _prefs();
        final secure = _FakeSecure()..map[kListenBrainzTokenKey] = 'tok';
        final adapter = _FakeAdapter(
          (_) async => _jsonBody(200, {'status': 'ok'}),
        );
        final subsonicCalls = <String>[];
        final facade = _facade(
          prefs,
          http: _dioWith(adapter),
          secure: secure,
          subsonicScrobbler: (track, _) async {
            subsonicCalls.add(track.id);
            return true;
          },
        );
        // Long listen on a server track would qualify if enabled.
        await facade.maybeEnqueue(_track('server:1'), 500, 1700000000000);
        expect(facade.queue.length, 0);
        expect(subsonicCalls, isEmpty);

        await facade.queue.enqueue(_entry('queued'));
        expect(await facade.flush(), 0);
        expect(facade.queue.length, 1);
        expect(adapter.requests, isEmpty);
      },
    );

    test('flush keeps queue on 500, clears on 200', () async {
      final prefs = await _prefs();
      final secure = _FakeSecure();
      var status = 500;
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(status, {'status': 'x'}),
      );
      final facade = Scrobbler(
        prefs: prefs,
        http: _dioWith(adapter),
        tokenReader: secure.read,
        tokenWriter: secure.write,
      );
      facade.lbEnabled = true;
      await facade.writeToken('tok');
      await facade.queue.enqueue(_entry('a'));
      await facade.queue.enqueue(_entry('b'));

      expect(await facade.flush(), 0);
      expect(facade.queue.length, 2);
      expect(adapter.requests, hasLength(1));

      status = 200;
      expect(await facade.flush(), 2);
      expect(facade.queue.length, 0);
      expect(adapter.requests, hasLength(2));
      // Both listens went in a single batch POST.
      final payload = _bodyOf(adapter.requests[1])['payload'] as List;
      expect(payload, hasLength(2));
    });

    test('flush with no token sends nothing and keeps queue', () async {
      final prefs = await _prefs();
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(200, {'status': 'ok'}),
      );
      final facade = _facade(prefs, http: _dioWith(adapter));
      facade.lbEnabled = true;
      // No token seeded in this facade's secure store.
      await facade.queue.enqueue(_entry('a'));
      expect(await facade.flush(), 0);
      expect(facade.queue.length, 1);
      expect(adapter.requests, isEmpty);
    });

    test('end-to-end: maybeEnqueue -> queue -> flush posts batch', () async {
      final prefs = await _prefs();
      final secure = _FakeSecure();
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(200, {'status': 'ok'}),
      );
      final facade = Scrobbler(
        prefs: prefs,
        http: _dioWith(adapter),
        tokenReader: secure.read,
        tokenWriter: secure.write,
      );
      facade.lbEnabled = true;
      await facade.writeToken('e2e-token');

      // Below threshold (200s track needs >=100s): nothing queued.
      await facade.maybeEnqueue(_track('content://1'), 10, 1700000000000);
      expect(facade.queue.length, 0);

      await facade.maybeEnqueue(
        _track('content://1', title: 'E2E Song'),
        150,
        1700000000123,
      );
      expect(facade.queue.length, 1);
      final queued = facade.queue.peek().single;
      expect(queued.trackId, 'content://1');
      expect(queued.title, 'E2E Song');
      expect(queued.listenedAtMs, 1700000000123);

      expect(await facade.flush(), 1);
      expect(facade.queue.length, 0);
      expect(adapter.requests, hasLength(1));
      final request = adapter.requests.single;
      expect(request.headers['Authorization'], 'Token e2e-token');
      final body = _bodyOf(request);
      expect(body['listen_type'], 'listens');
      final listen = (body['payload'] as List).single as Map;
      expect(listen['listened_at'], 1700000000);
    });
  });

  group('Subsonic scrobble', () {
    const cfg = (
      serverUrl: 'https://music.example/',
      user: 'bob',
      password: 'pw',
    );

    test('scrobbleSubsonic sends id/time/submission with auth', () async {
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(200, {
          'subsonic-response': {'status': 'ok'},
        }),
      );
      final http = _dioWith(adapter);
      expect(
        await scrobbleSubsonic(http, cfg, 'server:abc123', 1700000000456),
        isTrue,
      );
      // Bare ids (no prefix) also work.
      expect(
        await scrobbleSubsonic(http, cfg, 'abc123', 1700000000456),
        isTrue,
      );

      expect(adapter.requests, hasLength(2));
      for (final request in adapter.requests) {
        final uri = request.uri;
        expect(uri.path, '/rest/scrobble.view');
        expect(uri.queryParameters['id'], 'abc123');
        expect(uri.queryParameters['time'], '1700000000456');
        expect(uri.queryParameters['submission'], 'true');
        expect(uri.queryParameters['u'], 'bob');
        expect(uri.queryParameters['s'], 'sonata2026');
        expect(uri.queryParameters['t'], isNotEmpty);
      }
    });

    test(
      'scrobbleSubsonic false on failed status / HTTP 500, never throws',
      () async {
        final failedAdapter = _FakeAdapter(
          (_) async => _jsonBody(200, {
            'subsonic-response': {
              'status': 'failed',
              'error': {'code': 40, 'message': 'nope'},
            },
          }),
        );
        expect(
          await scrobbleSubsonic(_dioWith(failedAdapter), cfg, 'server:x', 1),
          isFalse,
        );

        final errorAdapter = _FakeAdapter(
          (_) async => _jsonBody(500, {'boom': true}),
        );
        expect(
          await scrobbleSubsonic(_dioWith(errorAdapter), cfg, 'server:x', 1),
          isFalse,
        );
      },
    );

    test(
      'jellyfin guard: server:jellyfin: id never reaches Subsonic',
      () async {
        final prefs = await _prefs();
        final calls = <({String id, int listenedAtMs})>[];
        final facade = _facade(
          prefs,
          subsonicScrobbler: (track, listenedAtMs) async {
            calls.add((id: track.id, listenedAtMs: listenedAtMs));
            return true;
          },
        );
        facade.subsonicEnabled = true;

        // Jellyfin-backed server track: eligible source, blocked by guard.
        await facade.maybeEnqueue(
          _track('server:jellyfin:42'),
          500,
          1700000000000,
        );
        expect(calls, isEmpty);

        await facade.maybeEnqueue(_track('server:real1'), 500, 1700000001111);
        expect(calls, [(id: 'server:real1', listenedAtMs: 1700000001111)]);

        // Non-server sources never scrobble to Subsonic.
        await facade.maybeEnqueue(_track('content://1'), 500, 1700000002222);
        await facade.maybeEnqueue(_track('youtube:v1'), 500, 1700000003333);
        await facade.maybeEnqueue(_track('radio:station'), 500, 1700000004444);
        expect(calls, hasLength(1));

        // Below threshold: no call even for a real server track.
        await facade.maybeEnqueue(_track('server:real2'), 5, 1700000005555);
        expect(calls, hasLength(1));
      },
    );

    test('facade Subsonic path via loadServer hits scrobble.view', () async {
      final prefs = await _prefs();
      final adapter = _FakeAdapter(
        (_) async => _jsonBody(200, {
          'subsonic-response': {'status': 'ok'},
        }),
      );
      final facade = _facade(
        prefs,
        http: _dioWith(adapter),
        loadServer: () async => cfg,
      );
      facade.subsonicEnabled = true;

      await facade.maybeEnqueue(_track('server:song9'), 500, 1700000000777);
      expect(adapter.requests, hasLength(1));
      final uri = adapter.requests.single.uri;
      expect(uri.path, '/rest/scrobble.view');
      expect(uri.queryParameters['id'], 'song9');
      expect(uri.queryParameters['time'], '1700000000777');
      expect(uri.queryParameters['submission'], 'true');
    });
  });
}

// ---------------------------------------------------------------------------
// Fake Dio plumbing (pattern copied from foundation_youtube_test.dart).
// ---------------------------------------------------------------------------

typedef _Handler = Future<ResponseBody> Function(RequestOptions options);

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);

  final _Handler _handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(_FakeAdapter adapter) =>
    Dio(BaseOptions())..httpClientAdapter = adapter;

ResponseBody _jsonBody(int status, Object body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: const {
    Headers.contentTypeHeader: ['application/json'],
  },
);

Map<String, dynamic> _bodyOf(RequestOptions options) {
  final data = options.data;
  if (data is Map) return data.map((k, v) => MapEntry('$k', v));
  if (data is String && data.isNotEmpty) {
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map) return decoded.map((k, v) => MapEntry('$k', v));
    } catch (_) {
      // Not JSON.
    }
  }
  return const {};
}
