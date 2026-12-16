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
import 'skills.dart';

export 'skills.dart'
    show
        AgentSkill,
        builtinAgentSkill,
        decodeEnabledSkills,
        encodeEnabledSkills,
        kAgentSkillsPrefsKey,
        kBuiltinAgentSkills,
        skillInstructions,
        skillToolNames;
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

/// Snapshot of the live queue for now_playing/queue_view tools.
class AgentQueueSnapshot {
  const AgentQueueSnapshot({
    required this.tracks,
    required this.index,
    required this.playing,
    this.positionMs = 0,
  });

  final List<Track> tracks;
  final int index;
  final bool playing;
  final int positionMs;
}

/// Reads the live queue snapshot (production: conductor).
typedef QueueSnapshotCallback = Future<AgentQueueSnapshot> Function();

/// Runs a named playback action; returns a summary.
/// Actions: next, previous, shuffle_on, shuffle_off, repeat_off,
/// repeat_all, repeat_one, stop.
typedef PlaybackActionCallback = Future<String> Function(String action);

/// Toggles the favourite state of one track (production: likes).
typedef FavouriteToggleCallback = Future<void> Function(Track track);

/// Saves [tracks] as playlist [name] (create or replace).
typedef PlaylistSaveCallback = Future<void> Function(
  String name,
  List<Track> tracks,
);

/// Applies a sound preset by name; returns a summary sentence.
typedef SoundPresetApplyCallback = Future<String> Function(String name);

/// Scans for metadata repairs WITHOUT applying them (applying stays
/// user-confirmed in Settings); returns a summary sentence.
typedef RepairScanCallback = Future<String> Function();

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

  static const Object _unset = Object();

  /// Sentinel-based copyWith: passing null explicitly CLEARS
  /// endpoint/apiKey (the old `??` merge made clearing impossible
  /// in-session — a P0 privacy bug); omitting keeps the value.
  AgentConfig copyWith({
    Object? endpoint = _unset,
    Object? apiKey = _unset,
    String? model,
  }) => AgentConfig(
    endpoint: identical(endpoint, _unset) ? this.endpoint : endpoint as String?,
    apiKey: identical(apiKey, _unset) ? this.apiKey : apiKey as String?,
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

/// A surfaced failure (endpoint unreachable, HTTP error, malformed
/// response, cancellation). Emitted before the local fallback (or
/// instead of it when cancelled) so the UI can show what happened
/// instead of silently degrading.
final class AgentErrorEvent extends AgentEvent {
  const AgentErrorEvent(this.message, {this.kind});

  final String message;

  /// Machine-readable category: `cancelled`, `http`, `network`,
  /// `shape`, or null for unclassified failures.
  final String? kind;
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

/// Parses an OpenAI-compatible `/models` payload into model ids
/// (tolerant: non-map rows and non-string ids skipped, deduped).
List<String> parseAgentModelIds(Object? payload) {
  if (payload is! Map) return const [];
  final data = payload['data'];
  if (data is! List) return const [];
  final seen = <String>{};
  final out = <String>[];
  for (final entry in data) {
    if (entry is Map && entry['id'] is String) {
      final id = (entry['id'] as String).trim();
      if (id.isNotEmpty && seen.add(id)) out.add(id);
    } else if (entry is String && entry.trim().isNotEmpty) {
      if (seen.add(entry.trim())) out.add(entry.trim());
    }
  }
  return out;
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
  _functionSchema(
    'now_playing',
    'Report the currently playing track, queue position and state.',
    const {},
    const [],
  ),
  _functionSchema(
    'queue_view',
    'List the current playback queue around the current position.',
    const {},
    const [],
  ),
  _functionSchema(
    'playback_control',
    'Transport action: next, previous, shuffle_on, shuffle_off, '
        'repeat_off, repeat_all, repeat_one, stop.',
    {
      'action': {'type': 'string', 'description': 'The action name.'},
    },
    ['action'],
  ),
  _functionSchema(
    'favourite_toggle',
    'Toggle favourites for tracks (by id; defaults to last results).',
    {
      'track_ids': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'Track ids to toggle.',
      },
    },
    const [],
  ),
  _functionSchema(
    'playlist_create',
    'Save tracks as a named playlist (creates or replaces). '
        'track_ids optional: defaults to the most recent results.',
    {
      'name': {'type': 'string', 'description': 'Playlist name.'},
      'track_ids': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'Track ids to save, in order.',
      },
    },
    ['name'],
  ),
  _functionSchema(
    'sound_preset',
    'Apply a sound preset by exact name (e.g. Rock, Flat, Bass boost).',
    {
      'name': {'type': 'string', 'description': 'Preset name.'},
    },
    ['name'],
  ),
  _functionSchema(
    'library_stats',
    'Summarize the library: counts, top genres/artists, most played.',
    const {},
    const [],
  ),
  _functionSchema(
    'repair_scan',
    'Scan for metadata repairs (read-only; applying repairs stays '
        'user-confirmed in Settings).',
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
    this.queueSnapshot,
    this.playbackAction,
    this.favouriteToggle,
    this.playlistSave,
    this.soundPresetApply,
    this.repairScan,
    List<AgentSkill>? enabledSkills,
    SecureReader? secureRead,
    SecureWriter? secureWrite,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               sendTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 45),
             ),
           ),
       _config = config ?? const AgentConfig(),
       _secureRead = secureRead ?? _defaultSecureRead,
       _secureWrite = secureWrite ?? _defaultSecureWrite,
       _enabledSkills = enabledSkills ?? kBuiltinAgentSkills {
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
  bool _configLoaded = false;
  final SecureReader _secureRead;
  final SecureWriter _secureWrite;

  /// Track snapshot callback given at construction (planner-owned when
  /// a planner was injected directly).
  final EnqueueTracksCallback? enqueueTracks;
  final PlayTracksCallback? playTracks;
  final PlayPauseCallback? playPause;
  final QueueSnapshotCallback? queueSnapshot;
  final PlaybackActionCallback? playbackAction;
  final FavouriteToggleCallback? favouriteToggle;
  final PlaylistSaveCallback? playlistSave;
  final SoundPresetApplyCallback? soundPresetApply;
  final RepairScanCallback? repairScan;

  List<AgentSkill> _enabledSkills;

  /// Currently enabled skills (scope tools + system prompt).
  List<AgentSkill> get enabledSkills => List.unmodifiable(_enabledSkills);

  /// Replaces enabled skills (Studio skill chips). Null = all built-ins.
  void setEnabledSkills(List<AgentSkill>? skills) {
    _enabledSkills = skills ?? kBuiltinAgentSkills;
  }

  /// Bounded conversation memory (last 20 turn pairs) fed to remote
  /// turns so follow-ups ('play the second one') resolve.
  final List<({String role, String content})> _history = [];

  /// Read-only view of conversation memory (user/assistant pairs).
  List<({String role, String content})> get conversationHistory =>
      List.unmodifiable(_history);

  /// Drops conversation memory (Studio clear button / config change).
  void clearConversation() => _history.clear();

  void _rememberTurn(String user, String assistant) {
    _history.add((role: 'user', content: user));
    _history.add((role: 'assistant', content: assistant));
    while (_history.length > 40) {
      _history.removeRange(0, 2);
    }
  }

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
      // Null deletes; empty string is stored explicitly so a
      // cleared value stays cleared across restarts (absent ≠ blank
      // in loadConfig semantics).
      if (value == null) {
        await _storage.delete(key: key);
      } else {
        await _storage.write(key: key, value: value);
      }
    } catch (_) {
      // Secure storage unavailable (desktop/tests): config still
      // applies in-memory for this session.
    }
  }

  Future<AgentConfig>? _loadFuture;

  /// Loads persisted endpoint/key/model from secure storage (once
  /// per agent unless [force]; concurrent callers share one
  /// in-flight load). Absent keys keep constructor values; stored
  /// blanks mean CLEARED (null endpoint/key, default model).
  Future<AgentConfig> loadConfig({bool force = false}) {
    if (_configLoaded && !force) return Future.value(_config);
    final running = _loadFuture;
    if (running != null && !force) return running;
    final future = _doLoadConfig();
    _loadFuture = future;
    return future.whenComplete(() {
      if (identical(_loadFuture, future)) _loadFuture = null;
    });
  }

  Future<AgentConfig> _doLoadConfig() async {
    try {
      final endpoint = await _secureRead(kAgentEndpointKey);
      final apiKey = await _secureRead(kAgentApiKeyKey);
      final model = await _secureRead(kAgentModelKey);
      String? storedOrNull(String? stored, String? fallback) {
        if (stored == null) return fallback; // absent → constructor
        final trimmed = stored.trim();
        return trimmed.isEmpty ? null : trimmed; // blank → cleared
      }

      _config = AgentConfig(
        endpoint: storedOrNull(endpoint, _config.endpoint),
        apiKey: storedOrNull(apiKey, _config.apiKey),
        model: storedOrNull(model, _config.model) ?? kAgentDefaultModel,
      );
    } catch (_) {
      // Keep the constructor config.
    }
    _configLoaded = true;
    return _config;
  }

  /// Persists and applies a new endpoint (null/blank = local mode,
  /// effective immediately in-session and across restarts).
  Future<void> setEndpoint(String? endpoint) async {
    final value = (endpoint != null && endpoint.trim().isNotEmpty)
        ? endpoint.trim()
        : null;
    _config = _config.copyWith(endpoint: value);
    await _secureWrite(kAgentEndpointKey, value ?? '');
  }

  /// Persists and applies a new API key (null/blank clears it,
  /// effective immediately in-session and across restarts).
  Future<void> setApiKey(String? apiKey) async {
    final value = (apiKey != null && apiKey.trim().isNotEmpty)
        ? apiKey.trim()
        : null;
    _config = _config.copyWith(apiKey: value);
    await _secureWrite(kAgentApiKeyKey, value ?? '');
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

  /// Fetches model ids from `{endpoint}/models` (OpenAI-compatible
  /// shape: `{data: [{id: ...}]}`). Throws on transport/shape
  /// failures so the Studio UI can surface them honestly.
  Future<List<String>> fetchModels() async {
    await loadConfig();
    if (!_config.hasEndpoint) {
      throw StateError('No endpoint configured (offline mode).');
    }
    final headers = <String, Object?>{};
    final key = _config.apiKey;
    if (key != null && key.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${key.trim()}';
    }
    final response = await _dio.get<dynamic>(
      _modelsUrl(_config.endpoint!),
      options: Options(headers: headers),
    );
    final models = parseAgentModelIds(response.data);
    if (models.isEmpty) {
      throw StateError('Endpoint returned no models.');
    }
    return models;
  }

  String _modelsUrl(String endpoint) {
    var base = endpoint.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/models')) return base;
    if (base.endsWith('/chat/completions')) {
      base = base.substring(0, base.length - '/chat/completions'.length);
    }
    return '$base/models';
  }

  /// Tool schemas advertised to a remote model, scoped by the
  /// enabled skills (union of their tools; no skills = no tools).
  List<Map<String, Object?>> get toolSchemas {
    final allowed = skillToolNames(_enabledSkills);
    if (allowed.isEmpty) return const [];
    return [
      for (final schema in kAgentToolSchemas)
        if (allowed.contains(((schema['function'] as Map)['name'] as String)))
          schema,
    ];
  }

  String get _effectiveSystemPrompt {
    final instructions = skillInstructions(_enabledSkills);
    if (instructions.isEmpty) return _systemPrompt;
    return '$_systemPrompt $instructions';
  }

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
  /// Never throws: failures become structured error outcomes the
  /// model (or UI) can act on instead of aborting the whole turn.
  Future<AgentToolOutcome> executeTool(AgentToolCall call) async {
    try {
      return await _executeToolInner(call);
    } catch (e) {
      return AgentToolOutcome(summary: 'Tool "${call.name}" failed: $e');
    }
  }

  Future<AgentToolOutcome> _executeToolInner(AgentToolCall call) async {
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
        final minutes = _numArg(call.arguments, 'target_minutes')?.toInt();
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
        if (enqueue == null) {
          return const AgentToolOutcome(
            summary: 'Queuing is not available in this session.',
          );
        }
        await enqueue(tracks);
        _lastQueued = tracks;
        final dropped = ids.toSet().difference({
          for (final t in tracks) t.id,
        }).length;
        return AgentToolOutcome(
          summary:
              'Queued ${tracks.length} track${tracks.length == 1 ? '' : 's'}'
              '${dropped > 0 ? ' ($dropped unknown id${dropped == 1 ? '' : 's'} skipped)' : ''}.',
          tracks: tracks,
        );
      case 'play_track':
        final index = (_numArg(call.arguments, 'index') ?? 0).toInt();
        final ids = _stringList(call.arguments['track_ids']);
        var tracks = ids.isEmpty ? _lastTracks : await _resolveIds(ids);
        if (tracks.isEmpty) tracks = _lastQueued;
        if (tracks.isEmpty) {
          return AgentToolOutcome(summary: 'Nothing to play yet.');
        }
        final clamped = index.clamp(0, tracks.length - 1);
        final play = playTracks;
        if (play == null) {
          return const AgentToolOutcome(
            summary: 'Playback is not available in this session.',
          );
        }
        await play(tracks, clamped);
        final current = tracks[clamped];
        return AgentToolOutcome(
          summary: 'Playing "${current.title}" by ${current.artist}.',
          tracks: tracks,
        );
      case 'play_pause':
        final toggle = playPause;
        if (toggle == null) {
          return const AgentToolOutcome(
            summary: 'Playback control is not available in this session.',
          );
        }
        await toggle();
        return const AgentToolOutcome(summary: 'Toggled playback.');
      case 'now_playing':
        final snapshot = queueSnapshot;
        if (snapshot == null) {
          return const AgentToolOutcome(
            summary: 'Queue introspection is not available in this session.',
          );
        }
        final snap = await snapshot();
        if (snap.tracks.isEmpty) {
          return const AgentToolOutcome(summary: 'Nothing is queued.');
        }
        final i = snap.index.clamp(0, snap.tracks.length - 1);
        final t = snap.tracks[i];
        return AgentToolOutcome(
          summary:
              '${snap.playing ? 'Playing' : 'Paused'} '
              '"${t.title}" by ${t.artist} '
              '(${i + 1}/${snap.tracks.length}) at '
              '${(snap.positionMs / 1000).round()}s.',
          tracks: [t],
        );
      case 'queue_view':
        final snapshot = queueSnapshot;
        if (snapshot == null) {
          return const AgentToolOutcome(
            summary: 'Queue introspection is not available in this session.',
          );
        }
        final snap = await snapshot();
        if (snap.tracks.isEmpty) {
          return const AgentToolOutcome(summary: 'The queue is empty.');
        }
        final i = snap.index.clamp(0, snap.tracks.length - 1);
        final upcoming = [
          for (var j = i; j < snap.tracks.length && j < i + 10; j++)
            '${j + 1}. ${snap.tracks[j].title} — ${snap.tracks[j].artist}',
        ];
        return AgentToolOutcome(
          summary:
              'Queue ${i + 1}/${snap.tracks.length}:\n${upcoming.join('\n')}',
          tracks: snap.tracks.sublist(i),
        );
      case 'playback_control':
        final action = '${call.arguments['action'] ?? ''}'.toLowerCase();
        final run = playbackAction;
        if (run == null) {
          return const AgentToolOutcome(
            summary: 'Transport control is not available in this session.',
          );
        }
        const known = {
          'next',
          'previous',
          'shuffle_on',
          'shuffle_off',
          'repeat_off',
          'repeat_all',
          'repeat_one',
          'stop',
        };
        if (!known.contains(action)) {
          return AgentToolOutcome(
            summary: 'Unknown playback action "$action".',
          );
        }
        return AgentToolOutcome(summary: await run(action));
      case 'favourite_toggle':
        var ids = _stringList(call.arguments['track_ids']);
        if (ids.isEmpty) ids = [for (final t in _lastTracks) t.id];
        final tracks = await _resolveIds(ids);
        final toggle = favouriteToggle;
        if (toggle == null) {
          return const AgentToolOutcome(
            summary: 'Favourites are not available in this session.',
          );
        }
        if (tracks.isEmpty) {
          return const AgentToolOutcome(summary: 'No tracks to toggle.');
        }
        for (final t in tracks) {
          await toggle(t);
        }
        return AgentToolOutcome(
          summary:
              'Toggled favourite for ${tracks.length} '
              'track${tracks.length == 1 ? '' : 's'}.',
          tracks: tracks,
        );
      case 'playlist_create':
        final name = '${call.arguments['name'] ?? ''}'.trim();
        if (name.isEmpty) {
          return const AgentToolOutcome(summary: 'Playlist name is empty.');
        }
        final ids = _stringList(call.arguments['track_ids']);
        final tracks = ids.isEmpty ? _lastTracks : await _resolveIds(ids);
        final save = playlistSave;
        if (save == null) {
          return const AgentToolOutcome(
            summary: 'Playlists are not available in this session.',
          );
        }
        if (tracks.isEmpty) {
          return const AgentToolOutcome(summary: 'No tracks to save.');
        }
        await save(name, tracks);
        return AgentToolOutcome(
          summary:
              'Saved ${tracks.length} track${tracks.length == 1 ? '' : 's'} '
              'to playlist "$name".',
          tracks: tracks,
        );
      case 'sound_preset':
        final name = '${call.arguments['name'] ?? ''}'.trim();
        final apply = soundPresetApply;
        if (apply == null) {
          return const AgentToolOutcome(
            summary: 'Sound presets are not available in this session.',
          );
        }
        if (name.isEmpty) {
          return const AgentToolOutcome(summary: 'Preset name is empty.');
        }
        return AgentToolOutcome(summary: await apply(name));
      case 'library_stats':
        return _libraryStats();
      case 'repair_scan':
        final scan = repairScan;
        if (scan == null) {
          return const AgentToolOutcome(
            summary: 'Repair scan is not available in this session.',
          );
        }
        return AgentToolOutcome(summary: await scan());
      default:
        return AgentToolOutcome(summary: 'Unknown tool "${call.name}".');
    }
  }

  Future<AgentToolOutcome> _libraryStats() async {
    final tracks = await _planner.tracksProvider();
    final listens =
        await _planner.listensProvider?.call() ?? const <String, ListenAgg>{};
    if (tracks.isEmpty) {
      return const AgentToolOutcome(summary: 'The library is empty.');
    }
    final byId = {for (final t in tracks) t.id: t};
    final genres = <String, int>{};
    final artists = <String, int>{};
    var totalMs = 0;
    for (final t in tracks) {
      totalMs += t.ms;
      if (t.genre.isNotEmpty) genres[t.genre] = (genres[t.genre] ?? 0) + 1;
      if (t.artist.isNotEmpty) {
        artists[t.artist] = (artists[t.artist] ?? 0) + 1;
      }
    }
    String top(Map<String, int> counts, int n) {
      final entries = counts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return entries.take(n).map((e) => '${e.key} (${e.value})').join(', ');
    }

    final played =
        listens.entries.where((e) => byId.containsKey(e.key)).toList()
          ..sort((a, b) => b.value.count.compareTo(a.value.count));
    final topTracks = [for (final e in played.take(3)) byId[e.key]!];
    final topLine = topTracks.isEmpty
        ? 'No plays recorded yet.'
        : 'Most played: '
              '${topTracks.map((t) => '"${t.title}"').join(', ')}.';
    return AgentToolOutcome(
      summary:
          '${tracks.length} tracks, ${(totalMs / 3600000).toStringAsFixed(1)} hours. '
          'Top genres: ${top(genres, 3)}. '
          'Top artists: ${top(artists, 3)}. $topLine',
      tracks: topTracks,
    );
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

  /// Numeric argument coercion: accepts numbers and numeric
  /// strings (models commonly send `"30"` for target_minutes).
  static double? _numArg(Map<String, Object?> args, String key) {
    final v = args[key];
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.trim());
    return null;
  }

  /// String-list argument, de-duplicated (order preserved) and
  /// capped so unbounded model output cannot flood the queue.
  List<String> _stringList(Object? value) {
    if (value is! List) return const [];
    final seen = <String>{};
    final out = <String>[];
    for (final v in value) {
      final s = '$v';
      if (seen.add(s)) out.add(s);
      if (out.length >= 50) break;
    }
    return out;
  }

  // -- chat --------------------------------------------------------------------

  /// One chat turn. Streams [AgentTextEvent]/[AgentToolCallEvent]/
  /// [AgentToolResultEvent] steps and ends with exactly one
  /// [AgentDoneEvent]. Never throws: endpoint failures surface as
  /// an [AgentErrorEvent] and then degrade to the local planner
  /// (`usedLocal: true`); a cancelled [cancelToken] ends the turn
  /// with a cancelled error and no local fallback.
  Stream<AgentEvent> chat(String message, {CancelToken? cancelToken}) async* {
    await loadConfig();
    if (!_config.hasEndpoint) {
      await for (final event in _localChat(message)) {
        if (event is AgentDoneEvent) {
          _rememberTurn(message, event.result.text);
        }
        yield event;
      }
      return;
    }
    try {
      await for (final event in _remoteChat(message, cancelToken)) {
        if (event is AgentDoneEvent) {
          _rememberTurn(message, event.result.text);
        }
        yield event;
      }
    } catch (e) {
      if (cancelToken?.isCancelled == true ||
          (e is DioException && e.type == DioExceptionType.cancel)) {
        yield const AgentErrorEvent('Cancelled.', kind: 'cancelled');
        yield AgentDoneEvent(
          const AgentResult(text: 'Cancelled.', usedLocal: false),
        );
        return;
      }
      yield AgentErrorEvent(_describeError(e), kind: _errorKind(e));
      yield* _localChat(message);
    }
  }

  String _describeError(Object e) {
    if (e is DioException) {
      final code = e.response?.statusCode;
      if (code != null) return 'Endpoint returned HTTP $code.';
      return 'Network error (${e.type.name}).';
    }
    if (e is StateError) return e.message;
    return '$e';
  }

  String _errorKind(Object e) {
    if (e is DioException) {
      return switch (e.type) {
        DioExceptionType.badResponse => 'http',
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.connectionError => 'network',
        DioExceptionType.cancel => 'cancelled',
        _ => 'network',
      };
    }
    if (e is StateError) return 'shape';
    return 'unknown';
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

  Stream<AgentEvent> _remoteChat(
    String message,
    CancelToken? cancelToken,
  ) async* {
    final toolCallsDone = <AgentToolCall>[];
    var resultTracks = const <Track>[];
    final messages = <Map<String, Object?>>[
      {'role': 'system', 'content': _effectiveSystemPrompt},
      for (final turn in _history) {'role': turn.role, 'content': turn.content},
      {'role': 'user', 'content': message},
    ];
    String? finalText;

    for (var round = 0; round < 5; round++) {
      final response = await _postChat(messages, cancelToken);
      final data = response.data;
      if (data is! Map) throw StateError('Unexpected chat response shape.');
      final errorBody = data['error'];
      if (errorBody is Map) {
        throw StateError(
          'Endpoint error: ${errorBody['message'] ?? 'unknown error'}',
        );
      }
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
        finalText = _contentText(assistant['content']) ?? 'Done.';
        break;
      }

      messages.add({
        'role': 'assistant',
        'content': assistant['content'],
        'tool_calls': assistant['tool_calls'],
      });
      for (var i = 0; i < calls.length; i++) {
        final call = calls[i];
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
          'tool_call_id': call.id ?? 'call_${round}_$i',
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

  /// Assistant content as plain text: string bodies pass through;
  /// OpenAI-style parts arrays are joined on their text fields.
  String? _contentText(Object? content) {
    if (content is String) {
      final trimmed = content.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (content is List) {
      final parts = <String>[
        for (final part in content)
          if (part is Map && part['text'] is String)
            (part['text'] as String).trim(),
      ]..removeWhere((p) => p.isEmpty);
      return parts.isEmpty ? null : parts.join(' ');
    }
    return null;
  }

  Future<Response<dynamic>> _postChat(
    List<Map<String, Object?>> messages,
    CancelToken? cancelToken,
  ) {
    final headers = <String, Object?>{'Content-Type': 'application/json'};
    final key = _config.apiKey;
    if (key != null && key.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${key.trim()}';
    }
    return _dio.post<dynamic>(
      _chatUrl(_config.endpoint!),
      options: Options(headers: headers),
      cancelToken: cancelToken,
      data: {
        'model': _config.model,
        'messages': messages,
        'tools': toolSchemas,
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
