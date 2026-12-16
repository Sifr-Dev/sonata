import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/agent/agent.dart';
import 'package:sonata/data/db/repositories.dart' show ListenAgg;
import 'package:sonata/domain/track.dart';

Track _t(String id, String title, {String genre = 'Rock', int ms = 180000}) =>
    Track(
      id: id,
      title: title,
      artist: 'Artist $id',
      album: 'Album',
      genre: genre,
      ms: ms,
    );

List<Track> _library() => [
  _t('t1', 'Electric Heart'),
  _t('t2', 'Blue In Green', genre: 'Jazz'),
  _t('t3', 'Quiet Storm', genre: 'Jazz'),
];

SonataAgent _agent({
  List<Track>? library,
  Map<String, ListenAgg>? listens,
  QueueSnapshotCallback? queueSnapshot,
  PlaybackActionCallback? playbackAction,
  FavouriteToggleCallback? favouriteToggle,
  PlaylistSaveCallback? playlistSave,
  SoundPresetApplyCallback? soundPresetApply,
  List<AgentSkill>? enabledSkills,
}) => SonataAgent(
  tracksProvider: () async => library ?? _library(),
  listensProvider: listens == null ? null : () async => listens,
  queueSnapshot: queueSnapshot,
  playbackAction: playbackAction,
  favouriteToggle: favouriteToggle,
  playlistSave: playlistSave,
  soundPresetApply: soundPresetApply,
  enabledSkills: enabledSkills,
  secureRead: (_) async => null,
  secureWrite: (_, _) async {},
);

String _schemaName(Map<String, Object?> schema) =>
    ((schema['function'] as Map)['name'] as String);

void main() {
  group('skills model', () {
    test('decode: null/empty = all builtins, unknown dropped', () {
      expect(decodeEnabledSkills(null), kBuiltinAgentSkills);
      expect(decodeEnabledSkills(''), kBuiltinAgentSkills);
      expect(decodeEnabledSkills('nope'), kBuiltinAgentSkills);
      final some = decodeEnabledSkills('dj, nope, dj');
      expect(some.map((s) => s.id), ['dj']);
    });

    test('tool union + instructions', () {
      final dj = builtinAgentSkill('dj')!;
      final tools = skillToolNames([dj]);
      expect(tools, containsAll(['build_mix', 'play_track']));
      expect(tools, isNot(contains('playlist_create')));
      expect(skillInstructions([dj]), contains('DJ'));
      expect(encodeEnabledSkills(['dj', 'sound']), 'dj,sound');
    });

    test('toolSchemas scoped by enabled skills', () {
      final all = _agent();
      final names = all.toolSchemas.map(_schemaName).toSet();
      expect(
        names,
        containsAll([
          'now_playing',
          'queue_view',
          'playback_control',
          'favourite_toggle',
          'playlist_create',
          'sound_preset',
          'library_stats',
        ]),
      );
      final djOnly = _agent(enabledSkills: [builtinAgentSkill('dj')!]);
      final djNames = djOnly.toolSchemas.map(_schemaName).toSet();
      expect(djNames, contains('build_mix'));
      expect(djNames, isNot(contains('playlist_create')));
      final none = _agent(enabledSkills: const []);
      expect(none.toolSchemas, isEmpty);
    });
  });

  group('new tools', () {
    test('now_playing + queue_view via snapshot callback', () async {
      final lib = _library();
      final agent = _agent(
        queueSnapshot: () async => AgentQueueSnapshot(
          tracks: lib,
          index: 1,
          playing: true,
          positionMs: 42000,
        ),
      );
      final now = await agent.executeTool(
        const AgentToolCall(name: 'now_playing'),
      );
      expect(now.summary, contains('Blue In Green'));
      expect(now.summary, contains('2/3'));
      final queue = await agent.executeTool(
        const AgentToolCall(name: 'queue_view'),
      );
      expect(queue.summary, contains('Quiet Storm'));
      expect(queue.tracks.map((t) => t.id), ['t2', 't3']);
    });

    test('now_playing without callback is honest', () async {
      final out = await _agent().executeTool(
        const AgentToolCall(name: 'now_playing'),
      );
      expect(out.summary, contains('not available'));
    });

    test('playback_control validates action', () async {
      String? seen;
      final agent = _agent(
        playbackAction: (action) async {
          seen = action;
          return 'Did $action.';
        },
      );
      final ok = await agent.executeTool(
        const AgentToolCall(
          name: 'playback_control',
          arguments: {'action': 'NEXT'},
        ),
      );
      expect(ok.summary, 'Did next.');
      expect(seen, 'next');
      final bad = await agent.executeTool(
        const AgentToolCall(
          name: 'playback_control',
          arguments: {'action': 'explode'},
        ),
      );
      expect(bad.summary, contains('Unknown playback action'));
    });

    test('favourite_toggle + playlist_create resolve ids', () async {
      final toggled = <String>[];
      String? savedName;
      List<Track>? savedTracks;
      final agent = _agent(
        favouriteToggle: (t) async => toggled.add(t.id),
        playlistSave: (name, tracks) async {
          savedName = name;
          savedTracks = tracks;
        },
      );
      final fav = await agent.executeTool(
        const AgentToolCall(
          name: 'favourite_toggle',
          arguments: {
            'track_ids': ['t1', 't3'],
          },
        ),
      );
      expect(fav.summary, contains('2 tracks'));
      expect(toggled, ['t1', 't3']);
      final pl = await agent.executeTool(
        const AgentToolCall(
          name: 'playlist_create',
          arguments: {
            'name': 'Night',
            'track_ids': ['t2'],
          },
        ),
      );
      expect(pl.summary, contains('playlist "Night"'));
      expect(savedName, 'Night');
      expect(savedTracks!.map((t) => t.id), ['t2']);
    });

    test('sound_preset delegates and reports misses via callback', () async {
      final agent = _agent(
        soundPresetApply: (name) async => name == 'Rock'
            ? 'Applied sound preset "Rock".'
            : 'No preset named "$name". Available: Rock, Flat.',
      );
      final ok = await agent.executeTool(
        const AgentToolCall(name: 'sound_preset', arguments: {'name': 'Rock'}),
      );
      expect(ok.summary, contains('Applied'));
      final miss = await agent.executeTool(
        const AgentToolCall(name: 'sound_preset', arguments: {'name': 'Nope'}),
      );
      expect(miss.summary, contains('Available: Rock, Flat.'));
    });

    test('library_stats summarizes snapshot + listens', () async {
      final agent = _agent(
        listens: const {
          't2': ListenAgg(
            trackId: 't2',
            count: 12,
            seconds: 1000,
            lastMs: 1,
            firstMs: 1,
          ),
        },
      );
      final out = await agent.executeTool(
        const AgentToolCall(name: 'library_stats'),
      );
      expect(out.summary, contains('3 tracks'));
      expect(out.summary, contains('Jazz (2)'));
      expect(out.summary, contains('Blue In Green'));
      expect(out.tracks.map((t) => t.id), ['t2']);
    });
  });

  group('conversation memory', () {
    test('second remote turn includes first turn pair', () async {
      final requests = <List<Map<String, Object?>>>[];
      final adapter = _CapturingAdapter(requests);
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = adapter;
      final agent = SonataAgent(
        dio: dio,
        config: const AgentConfig(
          endpoint: 'https://example.test/v1',
          model: 'test-model',
        ),
        tracksProvider: () async => _library(),
        secureRead: (_) async => null,
        secureWrite: (_, _) async {},
      );
      await agent.chat('play some jazz').toList();
      await agent.chat('play the second one').toList();
      expect(requests, hasLength(2));
      final secondContents = [for (final m in requests[1]) '${m['content']}'];
      expect(secondContents, contains('play some jazz'));
      expect(secondContents, anyElement(contains('Here is your answer')));
      expect(agent.conversationHistory, hasLength(4));
      agent.clearConversation();
      expect(agent.conversationHistory, isEmpty);
    });

    test('history is capped at 20 pairs', () async {
      final agent = _agent();
      // Local path never remote-calls; drive memory through chats
      // with a tiny library (each chat = one pair).
      for (var i = 0; i < 25; i++) {
        await agent.chat('request $i').toList();
      }
      expect(agent.conversationHistory.length, 40);
      expect(agent.conversationHistory.first.content, 'request 5');
    });
  });
}

class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter(this.requests);
  final List<List<Map<String, Object?>>> requests;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final data = options.data;
    final messages = <Map<String, Object?>>[];
    if (data is Map && data['messages'] is List) {
      for (final m in data['messages'] as List) {
        if (m is Map) {
          messages.add(m.map((k, v) => MapEntry('$k', v)));
        }
      }
    }
    requests.add(messages);
    final body = jsonEncode({
      'choices': [
        {
          'message': {'content': 'Here is your answer.'},
        },
      ],
    });
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
