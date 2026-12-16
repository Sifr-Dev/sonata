import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/agent/agent.dart';
import 'package:sonata/domain/track.dart';

Track _t(String id, String title) =>
    Track(id: id, title: title, artist: 'A', album: 'B', genre: 'Rock');

List<Track> _library() => [
  _t('rock90a', 'Electric Heart'),
  _t('sunrise', 'Sunrise Avenue'),
  _t('jazz62', 'Blue In Green'),
];

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.status, this.body);

  final int status;
  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(int status, String body) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = _StubAdapter(status, body);
  return dio;
}

void main() {
  group('AgentConfig clear semantics (P0)', () {
    test('copyWith: omitted keeps, explicit null clears', () {
      const base = AgentConfig(endpoint: 'https://x/v1', apiKey: 'k');
      expect(base.copyWith().endpoint, 'https://x/v1');
      expect(base.copyWith().apiKey, 'k');
      expect(base.copyWith(endpoint: null).endpoint, isNull);
      expect(base.copyWith(apiKey: null).apiKey, isNull);
      expect(base.copyWith(endpoint: 'https://y').endpoint, 'https://y');
    });

    test('setEndpoint(null) clears in-session and persists blank', () async {
      final store = <String, String>{};
      Future<String?> read(String k) async => store[k];
      Future<void> write(String k, String? v) async {
        if (v == null) {
          store.remove(k);
        } else {
          store[k] = v;
        }
      }

      final agent = SonataAgent(secureRead: read, secureWrite: write);
      await agent.setEndpoint('https://example.test/v1');
      expect(agent.config.endpoint, 'https://example.test/v1');
      await agent.setEndpoint(null);
      expect(agent.config.endpoint, isNull);
      expect(agent.config.hasEndpoint, isFalse);
      expect(store[kAgentEndpointKey], '');

      // A fresh agent loading the blank store stays cleared (does
      // not resurrect a constructor endpoint).
      final second = SonataAgent(
        config: const AgentConfig(endpoint: 'https://ctor.test/v1'),
        secureRead: read,
        secureWrite: write,
      );
      final loaded = await second.loadConfig();
      expect(loaded.endpoint, isNull);
    });

    test('absent stored keys keep constructor config', () async {
      final agent = SonataAgent(
        config: const AgentConfig(endpoint: 'https://ctor.test/v1'),
        secureRead: (_) async => null,
        secureWrite: (_, _) async {},
      );
      final loaded = await agent.loadConfig();
      expect(loaded.endpoint, 'https://ctor.test/v1');
    });
  });

  group('tool validation (P0)', () {
    SonataAgent agentWith({
      void Function(List<Track>)? onEnqueue,
      void Function(List<Track>, int)? onPlay,
    }) => SonataAgent(
      config: const AgentConfig(),
      tracksProvider: () async => _library(),
      listensProvider: () async => const {},
      enqueueTracks: onEnqueue == null
          ? null
          : (tracks) async => onEnqueue(tracks),
      playTracks: onPlay == null
          ? null
          : (tracks, index) async => onPlay(tracks, index),
    );

    test('play_track accepts numeric-string index', () async {
      (List<Track>, int)? played;
      final agent = agentWith(onPlay: (t, i) => played = (t, i));
      final outcome = await agent.executeTool(
        const AgentToolCall(
          name: 'play_track',
          arguments: {
            'track_ids': ['rock90a', 'sunrise', 'jazz62'],
            'index': '1',
          },
        ),
      );
      expect(played, isNotNull);
      expect(played!.$2, 1);
      expect(outcome.summary, contains('Sunrise Avenue'));
    });

    test('queue_add reports dropped unknown ids', () async {
      final agent = agentWith(onEnqueue: (_) {});
      final outcome = await agent.executeTool(
        const AgentToolCall(
          name: 'queue_add',
          arguments: {
            'track_ids': ['sunrise', 'nope-1', 'nope-2'],
          },
        ),
      );
      expect(outcome.summary, contains('Queued 1 track'));
      expect(outcome.summary, contains('2 unknown ids skipped'));
    });

    test('null callbacks report unavailable instead of fake success', () async {
      final agent = agentWith();
      final q = await agent.executeTool(
        const AgentToolCall(
          name: 'queue_add',
          arguments: {
            'track_ids': ['sunrise'],
          },
        ),
      );
      expect(q.summary, contains('not available'));
      final p = await agent.executeTool(
        const AgentToolCall(
          name: 'play_track',
          arguments: {
            'track_ids': ['sunrise'],
            'index': 0,
          },
        ),
      );
      expect(p.summary, contains('not available'));
      final t = await agent.executeTool(
        const AgentToolCall(name: 'play_pause'),
      );
      expect(t.summary, contains('not available'));
    });

    test('throwing callback becomes structured outcome, not a crash', () async {
      final agent = agentWith(
        onPlay: (_, _) => throw StateError('engine exploded'),
      );
      final outcome = await agent.executeTool(
        const AgentToolCall(
          name: 'play_track',
          arguments: {
            'track_ids': ['sunrise'],
            'index': 0,
          },
        ),
      );
      expect(outcome.summary, contains('failed'));
      expect(outcome.summary, contains('engine exploded'));
    });
  });

  group('error surfacing + cancellation (P0)', () {
    SonataAgent remoteAgent(Dio dio) => SonataAgent(
      dio: dio,
      config: const AgentConfig(endpoint: 'https://example.test/v1'),
      tracksProvider: () async => _library(),
      listensProvider: () async => const {},
    );

    test('HTTP 500 surfaces AgentErrorEvent then local fallback', () async {
      final agent = remoteAgent(_dioWith(500, '{"error":"boom"}'));
      final events = await agent.chat('90s rock').toList();
      final errors = events.whereType<AgentErrorEvent>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.kind, 'http');
      expect(errors.single.message, contains('500'));
      final done = events.whereType<AgentDoneEvent>().single.result;
      expect(done.usedLocal, isTrue);
    });

    test('HTTP 200 error body surfaces as error event', () async {
      final agent = remoteAgent(
        _dioWith(200, '{"error":{"message":"bad model"}}'),
      );
      final events = await agent.chat('90s rock').toList();
      final errors = events.whereType<AgentErrorEvent>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.message, contains('bad model'));
    });

    test('pre-cancelled token ends cancelled without local fallback', () async {
      final agent = remoteAgent(_dioWith(200, '{}'));
      final token = CancelToken()..cancel('test');
      final events = await agent.chat('90s rock', cancelToken: token).toList();
      final errors = events.whereType<AgentErrorEvent>().toList();
      expect(errors.single.kind, 'cancelled');
      final done = events.whereType<AgentDoneEvent>().single.result;
      expect(done.usedLocal, isFalse);
      expect(done.text, 'Cancelled.');
    });
  });
}
