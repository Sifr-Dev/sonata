// Wave 9 (NLP mixer + agent): ranking, hard filters (genre/tempo/
// decade/negation), like-boost, signal rule, diversity, duration
// budget, the fake-Dio tool loop, local fallback, DJ queue.
//
// Pure unit tests: no widget pumping, no platform channels. The fake
// Dio adapter mirrors test/foundation_youtube_test.dart.
// ignore: deprecated_member_use
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/agent/agent.dart';
import 'package:sonata/data/db/repositories.dart' show ListenAgg;
import 'package:sonata/domain/nlp_mixer.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/studio/studio_screen.dart' show studioMixPlaylistName;

Track _t(
  String id, {
  String title = '',
  String artist = '',
  String album = '',
  String genre = '',
  int ms = 180000,
  int year = 0,
  int bpm = 0,
  int modifiedMs = 0,
}) => Track(
  id: id,
  title: title,
  artist: artist,
  album: album,
  genre: genre,
  ms: ms,
  year: year,
  bpm: bpm,
  modifiedMs: modifiedMs,
);

/// Shared fixture library. Ids are short slugs.
List<Track> _library() => [
  _t(
    'sunrise',
    title: 'Sunshine Morning',
    artist: 'The Sunnies',
    album: 'Bright Days',
    genre: 'Pop',
    year: 1995,
    bpm: 122,
  ),
  _t(
    'rock90a',
    title: 'Electric Heart',
    artist: 'Volt Avenue',
    album: 'Voltage',
    genre: 'Rock',
    year: 1994,
    bpm: 140,
  ),
  _t(
    'rock90b',
    title: 'Midnight Highway',
    artist: 'Volt Avenue',
    album: 'Voltage',
    genre: 'Rock',
    year: 1996,
    bpm: 98,
  ),
  _t(
    'jazz62',
    title: 'Blue Note Nights',
    artist: 'Miles Quartet',
    album: 'Kind of Blue',
    genre: 'Jazz',
    year: 1962,
    bpm: 84,
  ),
  _t(
    'sadrain',
    title: 'Rainy Tears',
    artist: 'June Hollow',
    album: 'Winter Songs',
    genre: 'Folk',
    year: 2010,
    bpm: 76,
  ),
  _t(
    'piano',
    title: 'Quiet Piano',
    artist: 'Clara Keys',
    album: 'Still',
    genre: 'Classical',
    year: 2018,
    bpm: 68,
  ),
  _t(
    'disco79',
    title: 'Disco Fever Night',
    artist: 'Glitter Band',
    album: 'Saturday',
    genre: 'Disco',
    year: 1979,
    bpm: 128,
  ),
  _t(
    'arab60',
    title: 'ليالي القاهرة',
    artist: 'أم كلثوم',
    album: 'أغاني الزمن الجميل',
    genre: 'طرب',
    year: 1960,
    bpm: 90,
  ),
  _t(
    'hip03',
    title: 'City Lights',
    artist: 'MC Vector',
    album: 'Metropolis',
    genre: 'Hip-Hop',
    year: 2003,
    bpm: 95,
  ),
  _t(
    'mystery',
    title: 'Mystery Song',
    artist: 'Someone',
    album: 'Unknown',
    genre: '',
    year: 0,
    bpm: 0,
  ),
];

List<String> _ids(List<Track> tracks) => [for (final t in tracks) t.id];

void main() {
  group('normalization & stemming', () {
    test('arabic diacritics, tatweel and alef variants fold', () {
      expect(normalizeNlpText('الأَغَانِي'), 'الاغاني');
      expect(normalizeNlpText('كبيــر'), 'كبير');
      expect(normalizeNlpText('إبراهيم'), 'ابراهيم');
      expect(normalizeNlpText('مدرسة'), 'مدرسه');
    });

    test('arabic-indic digits become ascii', () {
      expect(normalizeNlpText('٣٠ دقيقة'), contains('30'));
    });

    test('english stemmer conflates common inflections', () {
      expect(stemNlpToken('dancing'), stemNlpToken('dance'));
      expect(stemNlpToken('running'), 'run');
      expect(stemNlpToken('stories'), 'story');
      expect(stemNlpToken('Queens'), 'queen');
    });

    test('tokenizer drops stopwords and stems', () {
      final tokens = tokenizeNlp('The Dancing Queens');
      expect(tokens, contains(stemNlpToken('dance')));
      expect(tokens, contains('queen'));
      expect(tokens, isNot(contains('the')));
    });
  });

  group('parseNlpIntent', () {
    test('decade + genre', () {
      final intent = parseNlpIntent('90s rock');
      expect(intent.yearRanges, [const NlpYearRange(1990, 1999)]);
      expect(intent.requiredGenres, {'rock'});
    });

    test('arabic decade + genre', () {
      final intent = parseNlpIntent('تسعينيات روك');
      expect(intent.yearRanges, contains(const NlpYearRange(1990, 1999)));
      expect(intent.requiredGenres, contains('rock'));
    });

    test('multiword genre phrase', () {
      final intent = parseNlpIntent('hip hop beats');
      expect(intent.requiredGenres, contains('hip hop'));
    });

    test('tempo words and numeric bpm intersect', () {
      final fast = parseNlpIntent('fast music 128 bpm');
      expect(fast.tempoMin, 120);
      expect(fast.tempoMax, 143);
      final slow = parseNlpIntent('slow songs');
      expect(slow.tempoMax, 90);
      final moderate = parseNlpIntent('moderate tempo');
      expect(moderate.tempoMin, 91);
      expect(moderate.tempoMax, 119);
    });

    test('duration parsing en/ar and clamp', () {
      expect(parseNlpIntent('30 minutes mix').targetMinutes, 30);
      expect(parseNlpIntent('1 hour mix').targetMinutes, 60);
      expect(parseNlpIntent('two hours').targetMinutes, 120);
      expect(parseNlpIntent('٣٠ دقيقة').targetMinutes, 30);
      expect(parseNlpIntent('موسيقى لساعة').targetMinutes, 60);
      expect(parseNlpIntent('500 minutes').targetMinutes, 240);
    });

    test('negation excludes next content token', () {
      final intent = parseNlpIntent('rock music no jazz');
      expect(intent.excludedTokens, contains('jazz'));
      expect(intent.excludedGenres, contains('jazz'));
      expect(intent.positiveTokens, isNot(contains('jazz')));
    });

    test('arabic negation', () {
      final intent = parseNlpIntent('روك بدون جاز');
      expect(intent.excludedGenres, contains('jazz'));
      expect(intent.requiredGenres, isNot(contains('jazz')));
    });

    test('like boosts next tokens x3', () {
      final intent = parseNlpIntent('more like Adele');
      expect(intent.queryWeights[stemNlpToken('adele')], 3.0);
    });

    test('mood synonyms and expansions', () {
      final intent = parseNlpIntent('happy upbeat music');
      expect(intent.moods, contains('happy'));
      expect(intent.queryWeights.keys, contains(stemNlpToken('sunshine')));
    });
  });

  group('nlpMix ranking & hard filters', () {
    test('title/artist match ranks first', () {
      final mix = nlpMix(
        prompt: 'Electric Heart Volt Avenue',
        tracks: _library(),
      );
      expect(mix.first.id, 'rock90a');
    });

    test('expressed genre is a hard filter; unknown genre never passes', () {
      final mix = nlpMix(prompt: 'jazz', tracks: _library());
      expect(_ids(mix), ['jazz62']);
    });

    test('negated token is hard-excluded', () {
      final mix = nlpMix(prompt: 'rock no midnight', tracks: _library());
      expect(_ids(mix), contains('rock90a'));
      expect(_ids(mix), isNot(contains('rock90b')));
    });

    test('decade is a hard filter', () {
      final mix = nlpMix(prompt: '90s rock', tracks: _library());
      expect(mix, isNotEmpty);
      expect(mix.every((t) => t.year >= 1990 && t.year <= 1999), isTrue);
      expect(_ids(mix).toSet(), {'rock90a', 'rock90b'});
    });

    test('tempo: unknown bpm never satisfies', () {
      final mix = nlpMix(prompt: '120 bpm', tracks: _library());
      final ids = _ids(mix).toSet();
      expect(ids, {'sunrise', 'disco79'});
      expect(ids, isNot(contains('mystery')));
      expect(mix.every((t) => t.bpm >= 105 && t.bpm <= 135), isTrue);
    });

    test('slow tempo excludes unknown bpm', () {
      final mix = nlpMix(prompt: 'slow', tracks: _library());
      expect(mix, isNotEmpty);
      expect(mix.every((t) => t.bpm > 0 && t.bpm <= 90), isTrue);
    });

    test('mood alone is signal; gibberish is not', () {
      final happy = nlpMix(prompt: 'happy cheerful', tracks: _library());
      expect(happy, isNotEmpty);
      expect(_ids(happy), contains('sunrise'));
      expect(nlpMix(prompt: 'zxqw blorp', tracks: _library()), isEmpty);
      expect(nlpMix(prompt: '', tracks: _library()), isEmpty);
    });

    test('arabic prompt matches arabic metadata', () {
      final tarab = nlpMix(prompt: 'طرب', tracks: _library());
      expect(_ids(tarab), ['arab60']);
      final byArtist = nlpMix(prompt: 'أم كلثوم', tracks: _library());
      expect(byArtist.first.id, 'arab60');
    });

    test('arabic decade prompt', () {
      final mix = nlpMix(prompt: 'تسعينيات', tracks: _library());
      expect(mix, isNotEmpty);
      expect(mix.every((t) => t.year >= 1990 && t.year <= 1999), isTrue);
    });

    test('like-boosted artist ranks first', () {
      final tracks = [
        _t('hello', title: 'Hello', artist: 'Adele', genre: 'Pop'),
        _t(
          'otherhello',
          title: 'Hello Again',
          artist: 'Bob',
          album: 'Adele Hello',
          genre: 'Pop',
        ),
        _t('unrelated', title: 'Zzz', artist: 'Zed', genre: 'Rock'),
      ];
      final mix = nlpMix(prompt: 'hello like Adele', tracks: tracks);
      expect(mix.first.id, 'hello');
    });

    test('relevance band cannot be crossed by freshness', () {
      final now = DateTime(2026, 1, 1).millisecondsSinceEpoch;
      final hero = _t(
        'hero',
        title: 'Ocean Ocean',
        artist: 'Ocean Band',
        album: 'Ocean',
        genre: 'Rock',
        bpm: 100,
        year: 2000,
        modifiedMs: now - 400 * Duration.millisecondsPerDay,
      );
      final marginal = _t(
        'marginal',
        title: 'Ocean Alpha Bravo Charlie Delta Echo Foxtrot',
        artist: 'Fresh Band',
        genre: 'Rock',
        bpm: 100,
        year: 2000,
        modifiedMs: now - Duration.millisecondsPerDay,
      );
      final fillers = [
        for (var i = 0; i < 6; i++)
          _t(
            'f$i',
            title: 'Filler Number $i',
            artist: 'Filler Band',
            genre: 'Rock',
            bpm: 100,
            year: 2000,
          ),
      ];
      final tracks = [marginal, ...fillers, hero];
      final listens = {
        'hero': ListenAgg(
          trackId: 'hero',
          count: 500,
          seconds: 90000,
          lastMs: now - 3600000,
          firstMs: now - 100000000,
        ),
      };
      final mix = nlpMix(
        prompt: 'ocean',
        tracks: tracks,
        listens: listens,
        nowMs: now,
      );
      final ids = _ids(mix);
      expect(ids.indexOf('hero'), lessThan(ids.indexOf('marginal')));
    });

    test('greedy artist alternation avoids adjacent repeats', () {
      // Identical titles/genres => identical scores => one band, so
      // alternation (which operates inside a band) can fully apply.
      final tracks = [
        _t('a1', title: 'Anthem', artist: 'Alpha', genre: 'Rock'),
        _t('a2', title: 'Anthem', artist: 'Alpha', genre: 'Rock'),
        _t('a3', title: 'Anthem', artist: 'Alpha', genre: 'Rock'),
        _t('b1', title: 'Anthem', artist: 'Beta', genre: 'Rock'),
        _t('b2', title: 'Anthem', artist: 'Beta', genre: 'Rock'),
        _t('b3', title: 'Anthem', artist: 'Beta', genre: 'Rock'),
      ];
      final mix = nlpMix(prompt: 'rock anthem', tracks: tracks);
      expect(mix.length, 6);
      for (var i = 0; i + 1 < mix.length; i++) {
        expect(
          mix[i].artist,
          isNot(mix[i + 1].artist),
          reason: 'adjacent tracks ${mix[i].id} and ${mix[i + 1].id}',
        );
      }
    });

    test('duration budget stops after crossing track', () {
      final tracks = [
        for (var i = 0; i < 10; i++)
          _t(
            's$i',
            title: 'Rock Song $i',
            artist: 'Band $i',
            genre: 'Rock',
            ms: 600000,
          ),
      ];
      final byParam = nlpMix(prompt: 'rock', tracks: tracks, targetMinutes: 15);
      expect(byParam.length, 2);
      final byPrompt = nlpMix(prompt: 'rock 15 minutes', tracks: tracks);
      expect(byPrompt.length, 2);
    });

    test('index signature guards reuse', () {
      final tracks = _library();
      final index = LibraryIndex.build(tracks);
      final mix = nlpMix(
        prompt: 'Electric Heart',
        tracks: tracks,
        index: index,
      );
      expect(mix.first.id, 'rock90a');
      final changed = [...tracks];
      changed[0] = changed[0].copyWith(title: 'Completely Different');
      expect(signatureOf(changed), isNot(signatureOf(tracks)));
      expect(signatureOf(tracks), index.signature);
    });
  });

  group('djQueue', () {
    test('seed first, unique, no immediate artist repeat', () {
      final library = _library();
      final seed = library.firstWhere((t) => t.id == 'rock90a');
      final queue = djQueue(seed, library, count: 4);
      expect(queue.first.id, 'rock90a');
      expect(queue.length, 4);
      expect(_ids(queue).toSet().length, 4);
      expect(queue[1].artist, isNot(seed.artist));
    });

    test('count caps the queue including the seed', () {
      final library = _library();
      final queue = djQueue(library.first, library, count: 1);
      expect(queue, [library.first]);
      expect(djQueue(library.first, library, count: 0), isEmpty);
    });
  });

  group('studio playlist naming', () {
    test('generated name carries prompt and timestamp', () {
      final name = studioMixPlaylistName(
        '90s rock',
        DateTime(2026, 1, 2, 3, 4),
      );
      expect(name, contains('90s rock'));
      expect(name, contains('2026-01-02 03:04'));
    });
  });

  group('SonataAgent local tier', () {
    SonataAgent localAgent({List<Track>? library}) => SonataAgent(
      config: const AgentConfig(),
      tracksProvider: () async => library ?? _library(),
      listensProvider: () async => const {},
      searcher: (q) async => _library()
          .where(
            (t) =>
                t.title.toLowerCase().contains(q.toLowerCase()) ||
                t.artist.toLowerCase().contains(q.toLowerCase()),
          )
          .toList(),
    );

    test('null endpoint: chat ends usedLocal with a local mix', () async {
      final events = await localAgent().chat('90s rock').toList();
      final done = events.whereType<AgentDoneEvent>().single.result;
      expect(done.usedLocal, isTrue);
      expect(done.tracks, isNotEmpty);
      expect(done.tracks.every((t) => t.genre == 'Rock'), isTrue);
      expect(
        events.whereType<AgentToolCallEvent>().map((e) => e.call.name),
        contains('build_mix'),
      );
    });

    test('search and explain tools run locally', () async {
      final agent = localAgent();
      final search = await agent.executeTool(
        const AgentToolCall(
          name: 'search_library',
          arguments: {'query': 'sunshine'},
        ),
      );
      expect(_ids(search.tracks), ['sunrise']);
      final explain = await agent.executeTool(
        const AgentToolCall(
          name: 'explain_pick',
          arguments: {'track_id': 'rock90a', 'prompt': '90s rock'},
        ),
      );
      expect(explain.summary, contains('Electric Heart'));
      expect(explain.summary.toLowerCase(), contains('rock'));
    });

    test('queue_add and play_track invoke callbacks', () async {
      final queued = <List<Track>>[];
      final played = <(List<Track>, int)>[];
      final agent = SonataAgent(
        config: const AgentConfig(),
        tracksProvider: () async => _library(),
        enqueueTracks: (tracks) async => queued.add(tracks),
        playTracks: (tracks, index) async => played.add((tracks, index)),
      );
      await agent.buildMix('90s rock');
      await agent.executeTool(
        const AgentToolCall(
          name: 'queue_add',
          arguments: {
            'track_ids': ['sunrise', 'jazz62'],
          },
        ),
      );
      expect(_ids(queued.single), ['sunrise', 'jazz62']);
      await agent.executeTool(
        const AgentToolCall(name: 'play_track', arguments: {'index': 1}),
      );
      expect(played.single.$2, 1);
      expect(played.single.$1.first.id, 'rock90a');
    });

    test('secure-storage setters persist and reload config', () async {
      final store = <String, String>{};
      Future<String?> read(String k) async => store[k];
      Future<void> write(String k, String? v) async {
        if (v == null) {
          store.remove(k);
        } else {
          store[k] = v;
        }
      }

      final first = SonataAgent(secureRead: read, secureWrite: write);
      await first.setEndpoint(' https://example.test/v1 ');
      await first.setApiKey('secret-key');
      await first.setModel('gpt-test');
      expect(store[kAgentEndpointKey], 'https://example.test/v1');
      expect(store[kAgentApiKeyKey], 'secret-key');
      expect(store[kAgentModelKey], 'gpt-test');

      final second = SonataAgent(secureRead: read, secureWrite: write);
      final loaded = await second.loadConfig();
      expect(loaded.endpoint, 'https://example.test/v1');
      expect(loaded.apiKey, 'secret-key');
      expect(loaded.model, 'gpt-test');
    });

    test('djStream yields seed first without repeats', () async {
      final seed = _library().firstWhere((t) => t.id == 'rock90a');
      final streamed = await localAgent().djStream(seed, count: 3).toList();
      expect(streamed.first.id, 'rock90a');
      expect(streamed.length, 3);
      expect(_ids(streamed).toSet().length, 3);
    });
  });

  group('SonataAgent remote tier', () {
    test('tool-call loop executes locally then answers', () async {
      final requests = <RequestOptions>[];
      final adapter = _FakeAdapter((options) async {
        requests.add(options);
        final body = _bodyOf(options);
        final messages = (body['messages'] as List?) ?? const [];
        final sawTool = messages.any((m) => m is Map && m['role'] == 'tool');
        if (!sawTool) {
          return _jsonBody({
            'choices': [
              {
                'message': {
                  'content': null,
                  'tool_calls': [
                    {
                      'id': 'call_1',
                      'type': 'function',
                      'function': {
                        'name': 'build_mix',
                        'arguments': jsonEncode({'prompt': '90s rock'}),
                      },
                    },
                  ],
                },
              },
            ],
          });
        }
        return _jsonBody({
          'choices': [
            {
              'message': {'content': 'Here is your 90s rock mix.'},
            },
          ],
        });
      });
      final agent = SonataAgent(
        dio: _dioWith(adapter),
        config: const AgentConfig(
          endpoint: 'https://example.test/v1',
          apiKey: 'test-key',
        ),
        tracksProvider: () async => _library(),
      );

      final events = await agent.chat('give me 90s rock').toList();
      final done = events.whereType<AgentDoneEvent>().single.result;
      expect(done.usedLocal, isFalse);
      expect(done.text, 'Here is your 90s rock mix.');
      expect(done.tracks, isNotEmpty);
      expect(done.tracks.every((t) => t.genre == 'Rock'), isTrue);
      expect(
        events.whereType<AgentToolCallEvent>().single.call.name,
        'build_mix',
      );
      expect(
        events.whereType<AgentToolResultEvent>().single.tracks,
        isNotEmpty,
      );

      expect(requests.length, 2);
      expect(requests.first.headers['Authorization'], 'Bearer test-key');
      final secondBody = _bodyOf(requests[1]);
      final secondMessages = (secondBody['messages'] as List).cast<Map>();
      final toolMessage = secondMessages.singleWhere(
        (m) => m['role'] == 'tool',
      );
      expect(toolMessage['tool_call_id'], 'call_1');
      expect('${toolMessage['content']}', contains('track_ids'));
      final tools = (secondBody['tools'] as List).cast<Map>();
      expect(
        tools.map((t) => (t['function'] as Map)['name']),
        containsAll(['search_library', 'build_mix', 'queue_add', 'play_track']),
      );
    });

    test('endpoint 500 falls back to local planner', () async {
      final adapter = _FakeAdapter((options) async {
        return ResponseBody.fromString(
          'server error',
          500,
          headers: const {
            Headers.contentTypeHeader: ['text/plain'],
          },
        );
      });
      final agent = SonataAgent(
        dio: _dioWith(adapter),
        config: const AgentConfig(endpoint: 'https://example.test/v1'),
        tracksProvider: () async => _library(),
      );
      final events = await agent.chat('90s rock').toList();
      final done = events.whereType<AgentDoneEvent>().single.result;
      expect(done.usedLocal, isTrue);
      expect(done.tracks, isNotEmpty);
    });
  });
}

// ---------------------------------------------------------------------------
// Fake Dio plumbing (mirrors test/foundation_youtube_test.dart).
// ---------------------------------------------------------------------------

typedef _Handler = Future<ResponseBody> Function(RequestOptions options);

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);
  final _Handler _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => _handler(options);

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(_FakeAdapter adapter) =>
    Dio(BaseOptions())..httpClientAdapter = adapter;

ResponseBody _jsonBody(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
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
