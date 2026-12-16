import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/agent/agent.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.body, this.status);
  final String body;
  final int status;
  final List<String> paths = [];
  final List<String?> authHeaders = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.path);
    authHeaders.add(options.headers['authorization']?.toString());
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

SonataAgent _agent(_Adapter adapter, {String? apiKey}) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
    ..httpClientAdapter = adapter;
  return SonataAgent(
    dio: dio,
    config: AgentConfig(
      endpoint: 'https://example.test/v1',
      apiKey: apiKey,
      model: 'm',
    ),
    secureRead: (_) async => null,
    secureWrite: (_, _) async {},
  );
}

void main() {
  group('parseAgentModelIds', () {
    test('openai shape, dedupe, tolerant rows', () {
      expect(
        parseAgentModelIds({
          'data': [
            {'id': 'gpt-4o-mini'},
            {'id': 'gpt-4o-mini'},
            {'id': 42},
            {'name': 'x'},
            'plain-id',
            {'id': '  spaced  '},
          ],
        }),
        ['gpt-4o-mini', 'plain-id', 'spaced'],
      );
      expect(parseAgentModelIds(null), isEmpty);
      expect(parseAgentModelIds({'data': 'nope'}), isEmpty);
      expect(parseAgentModelIds('[]'), isEmpty);
    });
  });

  group('fetchModels', () {
    test('hits /models with bearer key and parses ids', () async {
      final adapter = _Adapter(
        jsonEncode({
          'data': [
            {'id': 'alpha'},
            {'id': 'beta'},
          ],
        }),
        200,
      );
      final models = await _agent(adapter, apiKey: 'secret').fetchModels();
      expect(models, ['alpha', 'beta']);
      expect(adapter.paths.single, contains('/models'));
      expect(adapter.authHeaders.single, contains('secret'));
    });

    test('empty model list throws StateError', () async {
      final adapter = _Adapter(jsonEncode({'data': []}), 200);
      expect(() => _agent(adapter).fetchModels(), throwsStateError);
    });

    test('repair_scan delegates read-only and curator skill owns it', () async {
      final agent = SonataAgent(
        repairScan: () async =>
            'Found 2 repair proposal(s). Review in Settings.',
        secureRead: (_) async => null,
        secureWrite: (_, _) async {},
      );
      final out = await agent.executeTool(
        const AgentToolCall(name: 'repair_scan'),
      );
      expect(out.summary, contains('Found 2 repair proposal'));
      final curator = builtinAgentSkill('curator')!;
      expect(curator.tools, contains('repair_scan'));
      final names = agent.toolSchemas
          .map((s) => ((s['function'] as Map)['name'] as String))
          .toSet();
      expect(names, contains('repair_scan'));
    });

    test('offline (no endpoint) throws before any request', () async {
      final adapter = _Adapter('{}', 200);
      final agent = SonataAgent(
        dio: Dio(BaseOptions())..httpClientAdapter = adapter,
        secureRead: (_) async => null,
        secureWrite: (_, _) async {},
      );
      expect(() => agent.fetchModels(), throwsStateError);
      expect(adapter.paths, isEmpty);
    });
  });
}
