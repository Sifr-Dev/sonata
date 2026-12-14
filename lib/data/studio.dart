import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/nlp_mixer.dart';
import '../domain/track.dart';
import '../state.dart';
import 'catalog.dart';

typedef Plan = ({List<String> terms, int minutes, int before, bool ai});

/// A user-configured OpenAI-compatible endpoint (Settings → AI provider).
typedef AiConfig = ({String endpoint, String model, String key});

/// Turns a mood prompt into catalog search terms + constraints.
///
/// Provider chain (first success wins, local planner last):
/// 0. the offline NLP mixer (`domain/nlp_mixer`) over the local
///    collection when the prompt has detected signal and a local hit,
/// 1. the user's own OpenAI-compatible endpoint from Settings,
/// 2. a developer key baked in at build time (`--dart-define=NIM_API_KEY=…`
///    or `GEMINI_API_KEY=…`) so installed apps work with no setup,
/// 3. Pollinations' anonymous OpenAI-compatible endpoint (no key),
/// 4. an on-device keyword planner (always works offline).
///
/// Only the prompt text ever leaves the device; track matching and
/// ordering happen locally, so mixtapes are always real playable tracks.
/// Offline relevance score: title/artist hits weigh most, then
/// album/genre, then folder context.
int scoreTrack(Track t, List<String> terms) {
  var score = 0;
  final title = t.title.toLowerCase();
  final artist = t.artist.toLowerCase();
  final album = t.album.toLowerCase();
  final genre = t.genre.toLowerCase();
  final folder = t.folder.toLowerCase();
  for (final term in terms) {
    final needle = term.trim().toLowerCase();
    if (needle.isEmpty) continue;
    if (title.contains(needle)) score += 3;
    if (artist.contains(needle)) score += 3;
    if (album.contains(needle) || genre.contains(needle)) score += 2;
    if (folder.contains(needle)) score += 1;
  }
  return score;
}

class Arranger {
  Arranger(this.client);
  final Dio client;

  static const _system =
      'Interpret a music request. Output only JSON: {"terms":["search phrase"],"minutes":0,"before":0}. Up to 4 short artist names, titles or genres for search. Use requested minutes and cutoff year or 0 for unspecified.';
  static const _nimModels = [
    String.fromEnvironment(
      'NIM_MODEL',
      defaultValue: 'meta/llama-3.3-70b-instruct',
    ),
    'meta/llama-3.1-8bit-instruct',
  ];
  static const _nimKey = String.fromEnvironment('NIM_API_KEY');
  static const _geminiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const _geminiModel = String.fromEnvironment(
    'GEMINI_MODEL',
    defaultValue: 'gemini-2.5-flash',
  );

  static Plan parse(String message) {
    try {
      final json = jsonDecode(
        message.substring(message.indexOf('{'), message.lastIndexOf('}') + 1),
      );
      final terms = (json['terms'] as List)
          .whereType<String>()
          .map((t) => t.trim())
          .where((s) => s.isNotEmpty && s.length <= 60)
          .take(4)
          .toList();
      if (terms.isEmpty) throw Failure.format;
      return (
        terms: terms,
        minutes: ((json['minutes'] ?? 0) as int).clamp(0, 240),
        before: ((json['before'] ?? 0) as int).clamp(0, 3000),
        ai: true,
      );
    } catch (_) {
      throw Failure.format;
    }
  }

  Future<Plan> plan(String prompt, {AiConfig? custom}) async {
    final attempts = <Future<Plan> Function()>[];
    if (custom != null && custom.endpoint.isNotEmpty) {
      attempts.add(
        () => _openAi(custom.endpoint, custom.model, custom.key, prompt),
      );
    }
    if (_nimKey.isNotEmpty) {
      attempts.add(() => _nim(prompt));
    }
    if (_geminiKey.isNotEmpty) {
      attempts.add(() => _gemini(prompt));
    }
    attempts.add(
      () => _openAi(
        'https://text.pollinations.ai/openai',
        'openai-fast',
        '',
        prompt,
      ),
    );
    for (final attempt in attempts) {
      try {
        return await attempt();
      } catch (_) {
        continue;
      }
    }
    return localPlan(prompt);
  }

  Future<Plan> _openAi(
    String endpoint,
    String model,
    String key,
    String prompt,
  ) async {
    var base = endpoint.trim().replaceFirst(RegExp(r'/+$'), '');
    if (!base.endsWith('/chat/completions')) base = '$base/chat/completions';
    final response = await client.post(
      base,
      options: Options(
        headers: {
          'Accept': 'application/json',
          if (key.isNotEmpty) 'Authorization': 'Bearer $key',
        },
      ),
      data: {
        'model': model.isEmpty ? 'openai-fast' : model,
        'max_tokens': 250,
        'temperature': .45,
        'messages': [
          {'role': 'system', 'content': _system},
          {'role': 'user', 'content': prompt},
        ],
      },
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) throw Failure.format;
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) throw Failure.format;
    final message = (choices.first as Map)['message'];
    final content = message is Map ? message['content'] : null;
    final text = content is String
        ? content
        : content is List
        ? content.whereType<Map>().map((p) => p['text'] ?? '').join()
        : '';
    return parse(text);
  }

  Future<Plan> _nim(String prompt) async {
    Object? lastError;
    for (final model in _nimModels.toSet()) {
      try {
        return await _openAi(
          'https://integrate.api.nvidia.com/v1',
          model,
          _nimKey,
          prompt,
        );
      } on DioException catch (e) {
        lastError = e;
        if (e.response?.statusCode != 404) rethrow;
      }
    }
    throw lastError ?? Failure.server;
  }

  Future<Plan> _gemini(String prompt) async {
    final response = await client.post(
      'https://generativelanguage.googleapis.com/v1beta/models/$_geminiModel:generateContent',
      options: Options(
        headers: {
          'x-goog-api-key': _geminiKey,
          'Content-Type': 'application/json',
        },
      ),
      data: {
        'contents': [
          {
            'parts': [
              {'text': '$_system\n\nRequest: $prompt'},
            ],
          },
        ],
        'generationConfig': {
          'temperature': .45,
          'maxOutputTokens': 250,
          'responseMimeType': 'application/json',
        },
      },
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) throw Failure.format;
    final candidates = data['candidates'];
    if (candidates is! List || candidates.isEmpty) throw Failure.format;
    final parts = (candidates.first as Map)['content']?['parts'];
    if (parts is! List || parts.isEmpty) throw Failure.format;
    return parse((parts.first as Map)['text'] as String? ?? '');
  }

  static const _stop = {
    'the',
    'and',
    'with',
    'for',
    'music',
    'songs',
    'song',
    'play',
    'some',
    'min',
    'mins',
    'minute',
    'minutes',
    'hour',
    'hours',
    'before',
    'after',
    'من',
    'إلى',
    'دقيقة',
    'دقائق',
    'ساعة',
  };

  /// Offline planner: significant prompt words become search terms, and
  /// durations / year cutoffs are read directly from the request.
  Plan localPlan(String prompt) {
    final lower = prompt.toLowerCase();
    final minutesMatch = RegExp(r'(\d+)\s*(min|minute|minutes|دقيقة)')
        .firstMatch(lower);
    final beforeMatch = RegExp(r'(?:before|قبل)\s+(\d{4})').firstMatch(lower);
    final terms = lower
        .split(RegExp(r'[^a-z0-9\u0600-\u06FF+.]+'))
        .where(
          (w) => w.length > 2 && !_stop.contains(w) && int.tryParse(w) == null,
        )
        .take(4)
        .toList();
    return (
      terms: terms.isEmpty ? [prompt.trim()] : terms,
      minutes: minutesMatch == null
          ? 0
          : int.parse(minutesMatch.group(1)!).clamp(0, 240),
      before: beforeMatch == null ? 0 : int.parse(beforeMatch.group(1)!),
      ai: false,
    );
  }

  static List<Track> arrange(Plan plan, List<Track> tracks) {
    final candidates = unique(tracks)
        .where(
          (t) =>
              !t.live &&
              (plan.before == 0 || t.year > 0 && t.year < plan.before),
        )
        .toList();
    final output = <Track>[];
    var remaining = plan.minutes * 60000;
    while (candidates.isNotEmpty && output.length < 60) {
      final index = candidates.indexWhere(
        (t) => output.lastOrNull?.artist != t.artist,
      );
      final t = candidates.removeAt(index < 0 ? 0 : index);
      if (plan.minutes > 0 && (t.ms <= 0 || t.ms > remaining)) continue;
      output.add(t);
      remaining -= t.ms;
    }
    return output;
  }
}

class KeyStore {
  static const _secure = FlutterSecureStorage();
  static const _endpointKey = 'ai_endpoint';
  static const _modelKey = 'ai_model';
  static const _apiKey = 'ai_key';

  Future<AiConfig> read() async {
    var endpoint = await _secure.read(key: _endpointKey) ?? '';
    var model = await _secure.read(key: _modelKey) ?? '';
    var key = await _secure.read(key: _apiKey) ?? '';
    if (endpoint.isEmpty && key.isEmpty) {
      // Migrate the earlier single-field NIM key storage.
      final legacy = await _secure.read(key: 'nim') ?? '';
      if (legacy.isNotEmpty) {
        endpoint = 'https://integrate.api.nvidia.com/v1';
        model = 'meta/llama-3.3-70b-instruct';
        key = legacy;
      }
    }
    return (endpoint: endpoint, model: model, key: key);
  }

  Future<void> put(AiConfig config) async {
    Future<void> putOrDelete(String k, String v) =>
        v.isEmpty ? _secure.delete(key: k) : _secure.write(key: k, value: v);
    await putOrDelete(_endpointKey, config.endpoint.trim());
    await putOrDelete(_modelKey, config.model.trim());
    await putOrDelete(_apiKey, config.key.trim());
  }
}

final keys = Provider((_) => KeyStore());

/// True when any cloud planner is reachable (custom endpoint, developer
/// key, or the anonymous endpoint). The local planner always backs up.
final aiReady = FutureProvider<bool>((ref) async {
  final config = await ref.watch(keys).read();
  if (config.endpoint.isNotEmpty ||
      Arranger._nimKey.isNotEmpty ||
      Arranger._geminiKey.isNotEmpty) {
    return true;
  }
  // The anonymous endpoint needs no configuration and is always attempted;
  // the local planner covers its absence.
  return true;
});

final arrangement = FutureProvider.autoDispose
    .family<List<Track>, ({String text, bool online})>((ref, request) async {
      final arranger = Arranger(ref.watch(http));
      final api = ref.watch(catalog);
      final local = ref.watch(collection).value ?? [];
      // Tier-0: offline NLP over the local collection only. nlpMix
      // returns [] without detected signal, so a miss (or an empty
      // library) falls through to the network chain below unchanged.
      // The hit is re-arranged through Arranger for the existing
      // duration budget + artist alternation; no listen history is
      // watched here, so tier-0 adds no rebuild churn (the domain
      // freshness demotion stays available to direct callers).
      final offline = nlpMix(prompt: request.text, tracks: local);
      if (offline.isNotEmpty) {
        return Arranger.arrange((
          terms: const <String>[],
          minutes: parseNlpMinutes(request.text),
          before: 0,
          ai: false,
        ), offline);
      }
      final custom = await ref.watch(keys).read();
      final plan = await arranger.plan(
        request.text,
        custom: custom.endpoint.isEmpty ? null : custom,
      );
      final matches = local.where((t) => plan.terms.any(t.matches)).toList();
      if (request.online) {
        final pages = await Future.wait([
          for (final q in plan.terms)
            api.browse((query: q, provider: 'youtube'), 0),
          if (plan.terms.isNotEmpty)
            api.browse((query: plan.terms.first, provider: 'archive'), 0),
        ]);
        for (int i = 0; i < Catalog.size; i++) {
          for (final page in pages) {
            if (page.tracks.length > i) matches.add(page.tracks[i]);
          }
        }
      }
      final scored = [...matches]
        ..sort(
          (a, b) =>
              scoreTrack(b, plan.terms).compareTo(scoreTrack(a, plan.terms)),
        );
      return Arranger.arrange(plan, scored);
    });
