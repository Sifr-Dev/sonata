/// Sonata agent: OpenAI-compatible chat completions client with a
/// fully local tier-0 planner underneath (see `local_planner.dart`).
///
/// Tier order:
/// 1. **Local planner (tier-0)** — `build_mix` always runs the offline
///    TF-IDF/intent mixer first; it is also the whole agent when no
///    endpoint is configured.
/// 2. **Remote endpoint (opt-in)** — when the user configures an
///    OpenAI-compatible endpoint, chat goes through
///    `POST {endpoint}/chat/completions` with function tools. Tool
///    calls execute locally (every tool is local and auditable in the
///    Studio UI as call/result cards), results flow back into the
///    conversation, up to 5 rounds. Any failure (network, 5xx, bad
///    shape) falls back to the local planner — [chat] never throws;
///    the terminal [AgentDoneEvent] carries [AgentResult.usedLocal].
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../data/db/repositories.dart' show ListenAgg;
import '../../domain/track.dart';
import 'local_planner.dart';

export 'local_planner.dart'
    show
        LibrarySearcherCallback,
        LibrarySnapshotProvider,
        ListenSnapshotProvider,
        LocalPlanner,
        nlpPromptIsArabic;

/// Secure-storage keys for the agent configuration.
const String kAgentEndpointKey = 'agent.endpoint';
const String kAgentApiKeyKey = 'agent.api_key';
const String kAgentModelKey = 'agent.model';

/// Default OpenAI-compatible model when the user has not picked one.
const String kAgentDefaultModel = 'gpt-4o-mini';

/// Reads one secure-storage value by key.
typedef SecureReader = Future<String?> Function(String key);

/// Writes one secure-storage value; null deletes the key.
typedef SecureWriter = Future<void> Function(String key, String? value);

/// Appends tracks to the playback queue (production: conductor).
typedef EnqueueTracksCallback = Future<void> Function(List<Track> tracks);

/// Starts [tracks] at [index] (production: conductor.start).
typedef PlayTracksCallback = Future<void> Function(
  List<Track> tracks,
  int index,
);

/// Toggles playback (production: conductor play/pause).
typedef PlayPauseCallback = Future<void> Function();

/// Agent endpoint configuration. A null [endpoint] means fully local
/// mode: the tier-0 planner answers everything, nothing leaves the
/// device. No key is ever required.
class AgentConfig {
  const AgentConfig({
    this.endpoint,
    this.apiKey,
    this.model = kAgentDefaultModel,
  });

  final String? endpoint;
  final String? apiKey;
  final String model;

  bool get hasEndpoint => endpoint != null && endpoint!.trim().isNotEmpty;

  AgentConfig copyWith({String? endpoint, String? apiKey, String? model}) =>
      AgentConfig(
        endpoint: endpoint ?? this.endpoint,
        apiKey: apiKey ?? this.apiKey,
        model: model ?? this.model,
      );

  @override
  bool operator ==(Object other) =>
      other is AgentConfig &&
      other.endpoint == endpoint &&
      other.apiKey == apiKey &&
      other.model == model;

  @override
  int get hashCode => Object.hash(endpoint, apiKey, model);

  @override
  String toString() =>
      'AgentConfig(endpoint: $endpoint, hasKey: ${apiKey != null && apiKey!.isNotEmpty}, '
      'model: $model)';
}

// ---------------------------------------------------------------------------
// Events & results
// ---------------------------------------------------------------------------

/// One auditable step in an agent turn. Sealed so the Studio UI can
/// switch exhaustively.
sealed class AgentEvent {
  const AgentEvent();
}

/// Assistant prose (a full message, not a token delta).
final class AgentTextEvent extends AgentEvent {
  const AgentTextEvent(this.text);
  final String text;
}

/// The agent is about to execute a local tool.
final class AgentToolCallEvent extends AgentEvent {
  const AgentToolCallEvent(this.call);
  final AgentToolCall call;
}

/// A tool executed; [summary] is the human-readable card body,
/// [tracks] the tracks the tool touched (empty for pure transport).
final class AgentToolResultEvent extends AgentEvent {
  const AgentToolResultEvent({
    required this.call,
    required this.summary,
    this.tracks = const [],
  });
  final AgentToolCall call;
  final String summary;
  final List<Track> tracks;
}

/// Terminal event of a turn.
final class AgentDoneEvent extends AgentEvent {
  const AgentDoneEvent(this.result);
  final AgentResult result;
}

/// A single function/tool invocation (local or model-requested).
class AgentToolCall {
  const AgentToolCall({this.id, required this.name, this.arguments = const {}});

  /// Provider-assigned call id (remote turns), null for local calls.
  final String? id;
  final String name;
  final Map<String, Object?> arguments;

  Map<String, Object?> toJson() => {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': jsonEncode(arguments)},
  };

  @override
  String toString() => 'AgentToolCall($name, $arguments)';
}

/// Final outcome of [SonataAgent.chat].
class AgentResult {
  const AgentResult({
    required this.text,
    this.tracks = const [],
    required this.usedLocal,
    this.toolCalls = const [],
  });

  final String text;

  /// Tracks from the last mix/search tool (empty for pure chat).
  final List<Track> tracks;

  /// True when the tier-0 local planner answered (no endpoint, or the
  /// remote call failed). False only when a remote endpoint answered.
  final bool usedLocal;

  /// Every tool call executed during the turn, in order.
  final List<AgentToolCall> toolCalls;
}

/// Outcome of one local tool execution.
class AgentToolOutcome {
  const AgentToolOutcome({required this.summary, this.tracks = const []});
  final String summary;
  final List<Track> tracks;

  /// JSON-encodable payload fed back to a remote model.
  Map<String, Object?> toModelJson() => {
    'summary': summary,
    'track_ids': [for (final t in tracks) t.id],
    'tracks': [
      for (final t in tracks)
        {
          'id': t.id,
          'title': t.title,
          'artist': t.artist,
          'album': t.album,
          'genre': t.genre,
          'year': t.year,
          if (t.bpm > 0) 'bpm': t.bpm,
        },
    ],
  };
}

// ---------------------------------------------------------------------------
// Tool schemas (OpenAI function-calling shape)
// ---------------------------------------------------------------------------

Map<String, Object?> _functionSchema(
  String name,
  String description,
  Map<String, Object?> properties,
  List<String> required,
) => {
  'type': 'function',
  'function': {
    'name': name,
    'description': description,
    'parameters': {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    },
  },
};

/// Schemas advertised to a remote model. Every tool executes locally
/// against the device library/playback and is auditable in the UI.
final List<Map<String, Object?>> kAgentToolSchemas = [
  _functionSchema(
    'search_library',
    'Search the local music library.',
    {
      'query': {'type': 'string', 'description': 'Free-text search query.'},
    },
    ['query'],
  ),
  _functionSchema(
    'build_mix',
    'Build a listening mix from a natural-language prompt using the '
        'offline planner. Returns ranked tracks.',
    {
      'prompt': {'type': 'string', 'description': 'The mix request.'},
      'target_minutes': {
        'type': 'integer',
        'description': 'Optional target mix length in minutes (max 240).',
      },
    },
    ['prompt'],
  ),
  _functionSchema(
    'explain_pick',
    'Explain why a track fits the request, using local metadata only.',
    {
      'track_id': {'type': 'string', 'description': 'Track id to explain.'},
      'prompt': {'type': 'string', 'description': 'The original request.'},
    },
    ['track_id'],
  ),
  _functionSchema(
    'queue_add',
    'Append tracks (by id) to the playback queue.',
    {
      'track_ids': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'Track ids to queue, in order.',
      },
    },
    ['track_ids'],
  ),
  _functionSchema(
    'play_track',
    'Start playing a track list at an index. Uses track_ids when '
        'given, otherwise the most recent mix.',
    {
      'index': {'type': 'integer', 'description': 'Index to start at.'},
      'track_ids': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'Optional track ids forming the play list.',
      },
    },
    ['index'],
  ),
  _functionSchema(
    'play_pause',
    'Toggle playback (play or pause).',
    const {},
    const [],
  ),
];

const String _systemPrompt =
    'You are Sonata, a music-library agent on the user device. '
    'Use the provided tools to search the local library, build mixes, '
    'explain picks and control the queue. Every tool runs locally; '
    'only call tools with ids returned by earlier tools. Keep answers '
    'short. Never invent track ids.';

// ---------------------------------------------------------------------------
// Agent
// ---------------------------------------------------------------------------

/// The built-in agent. See the file header for the tier order.
class SonataAgent {
  SonataAgent({
    Dio? dio,
    AgentConfig? config,
    LocalPlanner? planner,
    LibrarySnapshotProvider? tracksProvider,
    ListenSnapshotProvider? listensProvider,
    LibrarySearcherCallback? searcher,
    this.enqueueTracks,
    this.playTracks,
    this.playPause,
    SecureReader? secureRead,
    SecureWriter? secureWrite,
  }) : _dio = dio ?? Dio(),
       _config = config ?? const AgentConfig(),
       _configLoaded = config != null,
       _secureRead = secureRead ?? _defaultSecureRead,
       _secureWrite = secureWrite ?? _defaultSecureWrite {
    _planner =
        planner ??
        LocalPlanner(
          tracksProvider: tracksProvider ?? (() async => const <Track>[]),
          listensProvider: listensProvider,
          searcher: searcher,
        );
  }

  final Dio _dio;
  late final LocalPlanner _planner;
  AgentConfig _config;
  bool _configLoaded;
  final SecureReader _secureRead;
  final SecureWriter _secureWrite;

  /// Track snapshot callback given at construction (planner-owned when
  /// a planner was injected directly).
  final EnqueueTracksCallback? enqueueTracks;
  final PlayTracksCallback? playTracks;
  final PlayPauseCallback? playPause;

  List<Track> _lastTracks = const [];
  List<Track> _lastQueued = const [];

  /// The tier-0 local planner backing this agent.
  LocalPlanner get planner => _planner;

  /// Current configuration (endpoint null = local mode).
  AgentConfig get config => _config;

  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static Future<String?> _defaultSecureRead(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _defaultSecureWrite(String key, String? value) async {
    try {
      if (value == null || value.isEmpty) {
        await _storage.delete(key: key);
      } else {
        await _storage.write(key: key, value: value);
      }
    } catch (_) {
      // Secure storage unavailable (desktop/tests): config still
      // applies in-memory for this session.
    }
  }

  /// Loads persisted endpoint/key/model from secure storage (once per
  /// agent unless [force]). Stored values win over constructor ones;
  /// blanks normalize to null endpoint/key and the default model.
  Future<AgentConfig> loadConfig({bool force = false}) async {
    if (_configLoaded && !force) return _config;
    _configLoaded = true;
    try {
      final endpoint = await _secureRead(kAgentEndpointKey);
      final apiKey = await _secureRead(kAgentApiKeyKey);
      final model = await _secureRead(kAgentModelKey);
      _config = AgentConfig(
        endpoint: (endpoint != null && endpoint.trim().isNotEmpty)
            ? endpoint.trim()
            : _config.endpoint,
        apiKey: (apiKey != null && apiKey.trim().isNotEmpty)
            ? apiKey.trim()
            : _config.apiKey,
        model: (model != null && model.trim().isNotEmpty)
            ? model.trim()
            : _config.model,
      );
    } catch (_) {
      // Keep the constructor config.
    }
    return _config;
  }

  /// Persists and applies a new endpoint (null/blank = local mode).
  Future<void> setEndpoint(String? endpoint) async {
    final value = (endpoint != null && endpoint.trim().isNotEmpty)
        ? endpoint.trim()
        : null;
    _config = _config.copyWith(endpoint: value);
    await _secureWrite(kAgentEndpointKey, value);
  }

  /// Persists and applies a new API key (null/blank clears it).
  Future<void> setApiKey(String? apiKey) async {
    final value = (apiKey != null && apiKey.trim().isNotEmpty)
        ? apiKey.trim()
        : null;
    _config = _config.copyWith(apiKey: value);
    await _secureWrite(kAgentApiKeyKey, value);
  }

  /// Persists and applies a new model (blank = default model; the
  /// copyWith-empty guard keeps the previous model, so rebuild).
  Future<void> setModel(String? model) async {
    final value = (model != null && model.trim().isNotEmpty)
        ? model.trim()
        : kAgentDefaultModel;
    _config = AgentConfig(
      endpoint: _config.endpoint,
      apiKey: _config.apiKey,
      model: value,
    );
    await _secureWrite(kAgentModelKey, value);
  }

  /// Tool schemas advertised to a remote model.
  List<Map<String, Object?>> get toolSchemas => kAgentToolSchemas;

  // -- direct local operations (tier-0, no network) -------------------------

  /// Builds a mix locally. See `LocalPlanner.buildMix`.
  Future<List<Track>> buildMix(
    String prompt, {
    int? targetMinutes,
    int maxResults = 50,
  }) async {
    final tracks = await _planner.buildMix(
      prompt,
      targetMinutes: targetMinutes,
      maxResults: maxResults,
    );
    if (tracks.isNotEmpty) _lastTracks = tracks;
    return tracks;
  }

  /// Local DJ mode: seed first, then similar tracks (artist/genre/BPM
  /// proximity + freshness rotation). Local only.
  Stream<Track> djStream(Track seed, {int count = 20}) async* {
    final queue = await _planner.dj(seed, count: count, known: _lastTracks);
    yield* Stream.fromIterable(queue);
  }

  /// Executes one tool call locally and reports the outcome. Public
  /// so the Studio UI/driving tests can run tools without a model.
  Future<AgentToolOutcome> executeTool(AgentToolCall call) async {
    switch (call.name) {
      case 'search_library':
        final query = '${call.arguments['query'] ?? ''}';
        final found = await _planner.searchLibrary(query);
        if (found.isNotEmpty) _lastTracks = found;
        return AgentToolOutcome(
          summary: found.isEmpty
              ? 'No tracks found for "$query".'
              : 'Found ${found.length} track${found.length == 1 ? '' : 's'} '
                    'for "$query".',
          tracks: found,
        );
      case 'build_mix':
        final prompt = '${call.arguments['prompt'] ?? ''}';
        final rawMinutes = call.arguments['target_minutes'];
        final minutes = rawMinutes is num ? rawMinutes.toInt() : null;
        final tracks = await buildMix(prompt, targetMinutes: minutes);
        return AgentToolOutcome(
          summary: _planner.describeMix(prompt, tracks),
          tracks: tracks,
        );
      case 'explain_pick':
        final trackId = '${call.arguments['track_id'] ?? ''}';
        final prompt = '${call.arguments['prompt'] ?? ''}';
        final track = await _planner.findTrack(trackId, known: _lastTracks);
        if (track == null) {
          return AgentToolOutcome(summary: 'Track "$trackId" was not found.');
        }
        final text = await _planner.explainPickAsync(track, prompt: prompt);
        return AgentToolOutcome(summary: text, tracks: [track]);
      case 'queue_add':
        final ids = _stringList(call.arguments['track_ids']);
        final tracks = await _resolveIds(ids);
        if (tracks.isEmpty) {
          return AgentToolOutcome(summary: 'No matching tracks to queue.');
        }
        final enqueue = enqueueTracks;
        if (enqueue != null) await enqueue(tracks);
        _lastQueued = tracks;
        return AgentToolOutcome(
          summary:
              'Queued ${tracks.length} track${tracks.length == 1 ? '' : 's'}.',
          tracks: tracks,
        );
      case 'play_track':
        final index = (call.arguments['index'] as num?)?.toInt() ?? 0;
        final ids = _stringList(call.arguments['track_ids']);
        var tracks = ids.isEmpty ? _lastTracks : await _resolveIds(ids);
        if (tracks.isEmpty) tracks = _lastQueued;
        if (tracks.isEmpty) {
          return AgentToolOutcome(summary: 'Nothing to play yet.');
        }
        final clamped = index.clamp(0, tracks.length - 1);
        final play = playTracks;
        if (play != null) await play(tracks, clamped);
        final current = tracks[clamped];
        return AgentToolOutcome(
          summary: 'Playing "${current.title}" by ${current.artist}.',
          tracks: tracks,
        );
      case 'play_pause':
        final toggle = playPause;
        if (toggle != null) await toggle();
        return const AgentToolOutcome(summary: 'Toggled playback.');
      default:
        return AgentToolOutcome(summary: 'Unknown tool "${call.name}".');
    }
  }

  Future<List<Track>> _resolveIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final wanted = ids.toSet();
    final found = <String, Track>{
      for (final t in _lastTracks)
        if (wanted.contains(t.id)) t.id: t,
      for (final t in _lastQueued)
        if (wanted.contains(t.id)) t.id: t,
    };
    final missing = [
      for (final id in wanted)
        if (!found.containsKey(id)) id,
    ];
    if (missing.isNotEmpty) {
      final snapshot = await _planner.tracksProvider();
      for (final t in snapshot) {
        if (wanted.contains(t.id)) found[t.id] = t;
      }
    }
    // Preserve caller order.
    return [
      for (final id in ids)
        if (found[id] != null) found[id]!,
    ];
  }

  List<String> _stringList(Object? value) {
    if (value is List) return [for (final v in value) '$v'];
    return const [];
  }

  // -- chat --------------------------------------------------------------------

  /// One chat turn. Streams [AgentTextEvent]/[AgentToolCallEvent]/
  /// [AgentToolResultEvent] steps and ends with exactly one
  /// [AgentDoneEvent]. Never throws: endpoint failures degrade to the
  /// local planner (`usedLocal: true`).
  Stream<AgentEvent> chat(String message) async* {
    await loadConfig();
    if (!_config.hasEndpoint) {
      yield* _localChat(message);
      return;
    }
    try {
      await for (final event in _remoteChat(message)) {
        yield event;
      }
    } catch (_) {
      yield* _localChat(message);
    }
  }

  /// Runs the local planner for [message] and streams its auditable
  /// steps. Public for the Studio offline path and tests.
  Stream<AgentEvent> localChat(String message) => _localChat(message);

  Stream<AgentEvent> _localChat(String message) async* {
    final prompt = message.trim();
    final call = AgentToolCall(
      name: 'build_mix',
      arguments: {'prompt': prompt},
    );
    yield AgentToolCallEvent(call);
    final tracks = await buildMix(prompt);
    final summary = _planner.describeMix(prompt, tracks);
    yield AgentToolResultEvent(call: call, summary: summary, tracks: tracks);
    yield AgentTextEvent(summary);
    if (tracks.isNotEmpty) {
      Map<String, ListenAgg> listens = const {};
      try {
        listens = await _planner.listensProvider?.call() ?? const {};
      } catch (_) {
        listens = const {};
      }
      final lines = <String>[
        for (final t in tracks.take(3))
          _planner.explainPick(t, prompt: prompt, agg: listens[t.id]),
      ];
      final text = lines.join(' ');
      if (text.isNotEmpty) yield AgentTextEvent(text);
    }
    yield AgentDoneEvent(
      AgentResult(
        text: summary,
        tracks: tracks,
        usedLocal: true,
        toolCalls: [call],
      ),
    );
  }

  Stream<AgentEvent> _remoteChat(String message) async* {
    final toolCallsDone = <AgentToolCall>[];
    var resultTracks = const <Track>[];
    final messages = <Map<String, Object?>>[
      {'role': 'system', 'content': _systemPrompt},
      {'role': 'user', 'content': message},
    ];
    String? finalText;

    for (var round = 0; round < 5; round++) {
      final response = await _postChat(messages);
      final data = response.data;
      if (data is! Map) throw StateError('Unexpected chat response shape.');
      final choices = data['choices'];
      if (choices is! List || choices.isEmpty) {
        throw StateError('Chat response has no choices.');
      }
      final first = choices.first;
      if (first is! Map) throw StateError('Chat choice is not an object.');
      final assistant = first['message'];
      if (assistant is! Map) throw StateError('Chat message is not an object.');

      final calls = _parseToolCalls(assistant['tool_calls']);
      if (calls.isEmpty) {
        final content = assistant['content'];
        finalText = content is String && content.trim().isNotEmpty
            ? content.trim()
            : 'Done.';
        break;
      }

      messages.add({
        'role': 'assistant',
        'content': assistant['content'],
        'tool_calls': assistant['tool_calls'],
      });
      for (final call in calls) {
        toolCallsDone.add(call);
        yield AgentToolCallEvent(call);
        final outcome = await executeTool(call);
        if (outcome.tracks.isNotEmpty) resultTracks = outcome.tracks;
        yield AgentToolResultEvent(
          call: call,
          summary: outcome.summary,
          tracks: outcome.tracks,
        );
        messages.add({
          'role': 'tool',
          'tool_call_id': call.id ?? call.name,
          'content': jsonEncode(outcome.toModelJson()),
        });
      }
    }

    final text = finalText ?? _planner.describeMix(message, resultTracks);
    yield AgentTextEvent(text);
    yield AgentDoneEvent(
      AgentResult(
        text: text,
        tracks: resultTracks,
        usedLocal: false,
        toolCalls: toolCallsDone,
      ),
    );
  }

  /// Ends the endpoint at `/chat/completions` without doubling it.
  String _chatUrl(String endpoint) {
    var base = endpoint.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/chat/completions')) return base;
    return '$base/chat/completions';
  }

  Future<Response<dynamic>> _postChat(List<Map<String, Object?>> messages) {
    final headers = <String, Object?>{'Content-Type': 'application/json'};
    final key = _config.apiKey;
    if (key != null && key.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${key.trim()}';
    }
    return _dio.post<dynamic>(
      _chatUrl(_config.endpoint!),
      options: Options(headers: headers),
      data: {
        'model': _config.model,
        'messages': messages,
        'tools': kAgentToolSchemas,
        'temperature': 0.2,
      },
    );
  }

  List<AgentToolCall> _parseToolCalls(Object? raw) {
    if (raw is! List) return const [];
    final out = <AgentToolCall>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final fn = entry['function'];
      if (fn is! Map) continue;
      final name = '${fn['name'] ?? ''}';
      if (name.isEmpty) continue;
      out.add(
        AgentToolCall(
          id: entry['id'] is String ? entry['id'] as String : null,
          name: name,
          arguments: _parseArguments(fn['arguments']),
        ),
      );
    }
    return out;
  }

  Map<String, Object?> _parseArguments(Object? raw) {
    if (raw is Map) {
      return raw.map((k, v) => MapEntry('$k', v));
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return decoded.map((k, v) => MapEntry('$k', v));
        }
      } catch (_) {
        // Malformed arguments: treat as empty rather than crashing.
      }
    }
    return const {};
  }
}
