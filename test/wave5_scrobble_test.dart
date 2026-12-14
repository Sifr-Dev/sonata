import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/data/scrobble.dart';
import 'package:sonata/data/server.dart';
import 'package:sonata/domain/track.dart';

/// Records the last request (uri, headers, JSON body) and replies with a
/// canned status/payload, in the style of `FakeAdapter` in sonata_test.
class RecordingAdapter implements HttpClientAdapter {
  int statusCode = 200;
  Object payload = <String, dynamic>{
    'subsonic-response': <String, dynamic>{'status': 'ok'},
  };
  int calls = 0;
  Uri? lastUri;
  RequestOptions? lastOptions;
  String? lastBody;

  Map<String, dynamic>? get lastJson {
    if (lastBody == null || lastBody!.isEmpty) return null;
    final decoded = jsonDecode(lastBody!);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    lastOptions = options;
    lastUri = options.uri;
    if (requestStream != null) {
      final bytes = <int>[];
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
      lastBody = utf8.decode(bytes);
    } else {
      lastBody = null;
    }
    return ResponseBody.fromString(
      statusCode == 200 ? jsonEncode(payload) : 'error',
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

ScrobbleEntry entry(
  String id, {
  String artist = 'Artist',
  String title = 'Title',
  String album = '',
  int listenedAtMs = 1700000000000,
  String source = 'device',
}) => ScrobbleEntry(
  trackId: id,
  artist: artist,
  title: title,
  album: album,
  listenedAtMs: listenedAtMs,
  source: source,
);

Track deviceTrack({int ms = 200000}) => Track(
  'content://media/external/audio/media/1',
  'Song',
  'Performer',
  album: 'Album',
  ms: ms,
);

Track serverTrack({int ms = 200000}) => Track(
  'server:s9',
  'Home Song',
  'Me',
  album: 'Mine',
  ms: ms,
  url: 'http://server.local:4533/rest/stream.view?id=s9',
);

const cfg = (url: 'http://server.local:4533', user: 'u', pass: 'secret');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  group('shouldScrobble threshold', () {
    final cases = <(String, int, int, bool)>[
      // (label, listenedSeconds, durationMs, expected)
      ('short clip: below half', 14, 30000, false),
      ('short clip: at half', 15, 30000, true),
      ('very short clip', 1, 2000, true),
      ('medium track: below half', 99, 200000, false),
      ('medium track: at half', 100, 200000, true),
      ('long track: half is 300 but cap is 240 (below)', 239, 600000, false),
      ('long track: 240s cap reached', 240, 600000, true),
      ('exactly 480s: half equals cap', 239, 480000, false),
      ('exactly 480s: at cap', 240, 480000, true),
      ('live/zero duration never scrobbles', 9999, 0, false),
      ('negative duration never scrobbles', 9999, -1000, false),
      ('zero listened never scrobbles', 0, 200000, false),
    ];
    for (final (label, listened, durationMs, expected) in cases) {
      test(label, () {
        expect(
          shouldScrobble(listenedSeconds: listened, durationMs: durationMs),
          expected,
        );
      });
    }
  });

  group('ScrobbleQueue persistence', () {
    test('round-trip through SharedPreferences JSON', () async {
      final queue = ScrobbleQueue(prefs);
      final a = entry('a', album: 'Alb');
      final b = entry('b', listenedAtMs: 1700000001000, source: 'youtube');
      await queue.enqueue(a);
      await queue.enqueue(b);

      final reloaded = ScrobbleQueue(prefs);
      expect(reloaded.peek(), [a, b]);
      expect(reloaded.peek(1), [a]);
      expect(reloaded.length, 2);

      final raw = prefs.getString('scrobble.queue.v1');
      expect(raw, isNotNull);
      final decoded = jsonDecode(raw!) as List;
      expect(decoded, hasLength(2));
      final first = decoded.first as Map<String, dynamic>;
      expect(first['trackId'], 'a');
      expect(first['album'], 'Alb');
      expect(first['listenedAtMs'], 1700000000000);
      expect(first['source'], 'device');
      // Empty album is omitted from JSON and decodes back to ''.
      final second = decoded.last as Map<String, dynamic>;
      expect(second.containsKey('album'), isFalse);
      expect(ScrobbleEntry.fromJson(second).album, '');
    });

    test('removeSubmitted, removeFront and clear', () async {
      final queue = ScrobbleQueue(prefs);
      final a = entry('a');
      final b = entry('b');
      final c = entry('c');
      for (final e in [a, b, c]) {
        await queue.enqueue(e);
      }
      await queue.removeSubmitted([b]);
      expect(queue.peek(), [a, c]);
      await queue.removeFront(1);
      expect(queue.peek(), [c]);
      await queue.clear();
      expect(queue.peek(), isEmpty);
      expect(prefs.getString('scrobble.queue.v1'), isNull);
    });

    test('cap evicts oldest entries first', () async {
      final queue = ScrobbleQueue(prefs, cap: 3);
      for (var i = 1; i <= 5; i++) {
        await queue.enqueue(entry('t$i'));
      }
      expect(queue.peek().map((e) => e.trackId), ['t3', 't4', 't5']);
    });

    test('default cap is 3000 and key is stable', () {
      expect(ScrobbleQueue(prefs).cap, 3000);
      expect(ScrobbleQueue.key, 'scrobble.queue.v1');
    });
  });

  group('ListenBrainzScrobbler submit', () {
    test('payload + auth header via fake adapter', () async {
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final lb = ListenBrainzScrobbler(http: dio, token: () async => 'tok123');
      final ok = await lb.submit([
        entry('a', title: 'One', artist: 'A1', album: 'Alb'),
        entry('b', title: 'Two', artist: 'A2', listenedAtMs: 1700000061500),
      ]);
      expect(ok, isTrue);
      expect(adapter.calls, 1);
      expect(adapter.lastUri!.path, '/1/submit-listens');
      expect(adapter.lastUri!.host, 'api.listenbrainz.org');
      expect(adapter.lastOptions!.headers['Authorization'], 'Token tok123');

      final body = adapter.lastJson!;
      expect(body['listen_type'], 'listens');
      final payload = body['payload'] as List;
      expect(payload, hasLength(2));
      final first = payload.first as Map<String, dynamic>;
      expect(first['listened_at'], 1700000000);
      final meta = first['track_metadata'] as Map<String, dynamic>;
      expect(meta['track_name'], 'One');
      expect(meta['artist_name'], 'A1');
      expect(meta['release_name'], 'Alb');
      final second = payload.last as Map<String, dynamic>;
      expect(second['listened_at'], 1700000061);
      final meta2 = second['track_metadata'] as Map<String, dynamic>;
      expect(meta2.containsKey('release_name'), isFalse);
    });

    test('missing token makes no request and returns false', () async {
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final lb = ListenBrainzScrobbler(http: dio, token: () async => null);
      expect(await lb.submit([entry('a')]), isFalse);
      expect(adapter.calls, 0);
    });

    test('500 response returns false', () async {
      final adapter = RecordingAdapter()..statusCode = 500;
      final dio = Dio()..httpClientAdapter = adapter;
      final lb = ListenBrainzScrobbler(http: dio, token: () async => 'tok123');
      expect(await lb.submit([entry('a')]), isFalse);
    });
  });

  group('Scrobbler facade', () {
    test('flag keys/defaults and token reader/writer', () async {
      expect(Scrobbler.lbEnabledKey, 'scrobble.lb.enabled');
      expect(Scrobbler.subsonicEnabledKey, 'scrobble.subsonic.enabled');
      expect(Scrobbler.listenBrainzTokenKey, 'listenbrainz_token');

      var stored = 'initial';
      final scrobbler = Scrobbler(
        prefs: prefs,
        http: Dio(),
        tokenReader: () async => stored,
        tokenWriter: (t) async => stored = t,
      );
      expect(scrobbler.lbEnabled, isFalse);
      expect(scrobbler.subsonicEnabled, isFalse);
      await scrobbler.setLbEnabled(true);
      await scrobbler.setSubsonicEnabled(true);
      expect(prefs.getBool('scrobble.lb.enabled'), isTrue);
      expect(prefs.getBool('scrobble.subsonic.enabled'), isTrue);
      expect(await scrobbler.readToken(), 'initial');
      await scrobbler.writeToken('xyz');
      expect(stored, 'xyz');
      expect(await scrobbler.readToken(), 'xyz');
    });

    test('disabled flags: maybeEnqueue is a no-op', () async {
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final scrobbler = Scrobbler(
        prefs: prefs,
        http: dio,
        tokenReader: () async => 'tok',
        loadServer: () async => cfg,
      );
      await scrobbler.maybeEnqueue(serverTrack(), 150, 1700000000000);
      expect(scrobbler.queue.peek(), isEmpty);
      expect(adapter.calls, 0);
    });

    test(
      'below threshold: maybeEnqueue is a no-op even when enabled',
      () async {
        await prefs.setBool('scrobble.lb.enabled', true);
        final scrobbler = Scrobbler(
          prefs: prefs,
          http: Dio(),
          tokenReader: () async => 'tok',
        );
        await scrobbler.maybeEnqueue(deviceTrack(), 10, 1700000000000);
        expect(scrobbler.queue.peek(), isEmpty);
      },
    );

    test('LB enabled: maybeEnqueue enqueues without submitting', () async {
      await prefs.setBool('scrobble.lb.enabled', true);
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final scrobbler = Scrobbler(
        prefs: prefs,
        http: dio,
        tokenReader: () async => 'tok',
      );
      await scrobbler.maybeEnqueue(deviceTrack(), 150, 1700000000000);
      final queued = scrobbler.queue.peek();
      expect(queued, hasLength(1));
      expect(queued.single.trackId, deviceTrack().id);
      expect(queued.single.title, 'Song');
      expect(queued.single.artist, 'Performer');
      expect(queued.single.album, 'Album');
      expect(queued.single.listenedAtMs, 1700000000000);
      expect(queued.single.source, 'device');
      expect(adapter.calls, 0);
    });

    test('flush keeps queue on 500, clears on 200', () async {
      await prefs.setBool('scrobble.lb.enabled', true);
      final adapter = RecordingAdapter()..statusCode = 500;
      final dio = Dio()..httpClientAdapter = adapter;
      final queue = ScrobbleQueue(prefs);
      await queue.enqueue(entry('a'));
      await queue.enqueue(entry('b'));
      final scrobbler = Scrobbler(
        prefs: prefs,
        http: dio,
        queue: queue,
        tokenReader: () async => 'tok',
      );
      expect(await scrobbler.flush(), 0);
      expect(queue.peek(), hasLength(2));

      adapter.statusCode = 200;
      expect(await scrobbler.flush(), 2);
      expect(queue.peek(), isEmpty);
    });

    test('flush is a no-op when LB disabled or queue empty', () async {
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final queue = ScrobbleQueue(prefs);
      await queue.enqueue(entry('a'));
      final scrobbler = Scrobbler(
        prefs: prefs,
        http: dio,
        queue: queue,
        tokenReader: () async => 'tok',
      );
      expect(await scrobbler.flush(), 0);
      expect(queue.peek(), hasLength(1));
      expect(adapter.calls, 0);

      await queue.clear();
      await prefs.setBool('scrobble.lb.enabled', true);
      expect(await scrobbler.flush(), 0);
      expect(adapter.calls, 0);
    });

    test(
      'subsonic-only: server track scrobbles directly, id stripped',
      () async {
        await prefs.setBool('scrobble.subsonic.enabled', true);
        final adapter = RecordingAdapter();
        final dio = Dio()..httpClientAdapter = adapter;
        final scrobbler = Scrobbler(
          prefs: prefs,
          http: dio,
          tokenReader: () async => 'tok',
          loadServer: () async => cfg,
        );
        await scrobbler.maybeEnqueue(serverTrack(), 150, 1700000000000);
        expect(scrobbler.queue.peek(), isEmpty);
        expect(adapter.calls, 1);
        expect(adapter.lastUri!.path, '/rest/scrobble.view');
        expect(adapter.lastUri!.queryParameters['id'], 's9');
      },
    );

    test(
      'end-to-end: LB queue + subsonic direct + flush with fake token',
      () async {
        await prefs.setBool('scrobble.lb.enabled', true);
        await prefs.setBool('scrobble.subsonic.enabled', true);
        final adapter = RecordingAdapter();
        final dio = Dio()..httpClientAdapter = adapter;
        final scrobbler = Scrobbler(
          prefs: prefs,
          http: dio,
          tokenReader: () async => 'fakeTok',
          loadServer: () async => cfg,
        );

        await scrobbler.maybeEnqueue(serverTrack(), 150, 1700000000000);
        expect(scrobbler.queue.peek(), hasLength(1));
        expect(scrobbler.queue.peek().single.source, 'server');
        expect(adapter.calls, 1);
        expect(adapter.lastUri!.queryParameters['id'], 's9');
        expect(adapter.lastUri!.queryParameters['time'], '1700000000000');
        expect(adapter.lastUri!.queryParameters['submission'], 'true');

        expect(await scrobbler.flush(), 1);
        expect(scrobbler.queue.peek(), isEmpty);
        expect(adapter.calls, 2);
        expect(adapter.lastUri!.path, '/1/submit-listens');
        expect(adapter.lastOptions!.headers['Authorization'], 'Token fakeTok');
        final body = adapter.lastJson!;
        expect(body['listen_type'], 'listens');
        final payload =
            (body['payload'] as List).single as Map<String, dynamic>;
        expect(payload['listened_at'], 1700000000);
        final meta = payload['track_metadata'] as Map<String, dynamic>;
        expect(meta['track_name'], 'Home Song');
        expect(meta['artist_name'], 'Me');
        expect(meta['release_name'], 'Mine');
      },
    );

    test('submitNowPlaying posts playing_now without listened_at', () async {
      await prefs.setBool('scrobble.lb.enabled', true);
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final scrobbler = Scrobbler(
        prefs: prefs,
        http: dio,
        tokenReader: () async => 'tok',
      );
      expect(await scrobbler.submitNowPlaying(deviceTrack()), isTrue);
      final body = adapter.lastJson!;
      expect(body['listen_type'], 'playing_now');
      final payload = (body['payload'] as List).single as Map<String, dynamic>;
      expect(payload.containsKey('listened_at'), isFalse);
      expect(
        (payload['track_metadata'] as Map<String, dynamic>)['track_name'],
        'Song',
      );
    });

    test('submitNowPlaying disabled is a no-op', () async {
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final scrobbler = Scrobbler(
        prefs: prefs,
        http: dio,
        tokenReader: () async => 'tok',
      );
      expect(await scrobbler.submitNowPlaying(deviceTrack()), isFalse);
      expect(adapter.calls, 0);
    });
  });

  group('scrobbleSubsonic', () {
    test('params via fake adapter, server: prefix stripped', () async {
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final ok = await scrobbleSubsonic(dio, cfg, 'server:s1', 1700000000000);
      expect(ok, isTrue);
      expect(adapter.lastUri!.host, 'server.local');
      expect(adapter.lastUri!.path, '/rest/scrobble.view');
      final q = adapter.lastUri!.queryParameters;
      expect(q['id'], 's1');
      expect(q['time'], '1700000000000');
      expect(q['submission'], 'true');
      expect(q['u'], 'u');
      expect(q['t'], serverAuth(cfg)['t']);
      expect(q['s'], 'sonata2026');
      expect(q['f'], 'json');
    });

    test('bare id also works', () async {
      final adapter = RecordingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      expect(await scrobbleSubsonic(dio, cfg, 's1', 1700000000000), isTrue);
      expect(adapter.lastUri!.queryParameters['id'], 's1');
    });

    test('non-ok status field returns false', () async {
      final adapter = RecordingAdapter()
        ..payload = <String, dynamic>{
          'subsonic-response': <String, dynamic>{'status': 'failed'},
        };
      final dio = Dio()..httpClientAdapter = adapter;
      expect(await scrobbleSubsonic(dio, cfg, 's1', 1700000000000), isFalse);
    });

    test('500 returns false instead of throwing', () async {
      final adapter = RecordingAdapter()..statusCode = 500;
      final dio = Dio()..httpClientAdapter = adapter;
      expect(await scrobbleSubsonic(dio, cfg, 's1', 1700000000000), isFalse);
    });
  });
}
