import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/track.dart';
import '../state.dart';
import 'catalog.dart';

typedef Plan = ({List<String> terms, int minutes, int before});

class Arranger {
  Arranger(this.client);
  final Dio client;
  static const model = String.fromEnvironment(
    'NIM_MODEL',
    defaultValue: 'meta/llama-3.3-70b-instruct',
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
      );
    } catch (_) {
      throw Failure.format;
    }
  }

  Future<Plan> plan(String prompt, String key) async {
    try {
      final response = await client.post(
        'https://integrate.api.nvidia.com/v1/chat/completions',
        options: Options(
          followRedirects: false,
          headers: {'Authorization': 'Bearer $key'},
        ),
        data: {
          'model': model,
          'max_tokens': 250,
          'temperature': .45,
          'messages': [
            {
              'role': 'system',
              'content': 'Interpret a music request. Output only JSON: {"terms":["search phrase"],"minutes":0,"before":0}. Up to 4 short artist names, titles or genres for search. Use requested minutes and cutoff year or 0 for unspecified.',
            },
            {'role': 'user', 'content': prompt},
          ],
        },
      );
      return parse(response.data['choices'][0]['message']['content']);
    } on DioException catch (e) {
      throw problem(e);
    }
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
  Future<String?> read() => _secure.read(key: 'nim');
  Future<void> put(String value) => value.isEmpty
      ? _secure.delete(key: 'nim')
      : _secure.write(key: 'nim', value: value);
}

final keys = Provider((_) => KeyStore());
final hasKey = FutureProvider(
  (ref) async => (await ref.watch(keys).read())?.isNotEmpty ?? false,
);
final arrangement = FutureProvider.autoDispose
    .family<List<Track>, ({String text, bool online})>((ref, request) async {
      final arranger = Arranger(ref.watch(http));
      final api = ref.watch(catalog);
      final local = ref.watch(collection).value ?? [];
      final key = await ref.watch(keys).read();
      final Plan plan = key == null
          ? (terms: [request.text], minutes: 0, before: 0)
          : await arranger.plan(request.text, key);
      final matches = local.where((t) => plan.terms.any(t.matches)).toList();
      if (request.online) {
        final pages = await Future.wait(
          plan.terms.map((q) => api.browse((query: q, provider: 'deezer'), 0)),
        );
        for (int i = 0; i < Catalog.size; i++) {
          for (final page in pages) {
            if (page.tracks.length > i) matches.add(page.tracks[i]);
          }
        }
      }
      return Arranger.arrange(plan, matches);
    });
