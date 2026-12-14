/// Tier-0 local planner for the Sonata agent: fully offline mix
/// building, search and pick explanations on top of the pure NLP
/// mixer (`lib/domain/nlp_mixer.dart`).
///
/// The planner owns no playback state. The library snapshot and the
/// listen aggregates come through injected callbacks so the same code
/// runs against Drift in production and plain fakes in tests. An
/// injected [LibrarySearcherCallback] (FTS in production) backs
/// `search_library`; without one, search falls back to the NLP mixer
/// over the snapshot.
library;

import '../../data/db/repositories.dart' show ListenAgg;
import '../../domain/nlp_mixer.dart';
import '../../domain/track.dart';

/// Async library snapshot (e.g. `TrackRepository.available`).
typedef LibrarySnapshotProvider = Future<List<Track>> Function();

/// Async per-track listen aggregates keyed by track id.
typedef ListenSnapshotProvider = Future<Map<String, ListenAgg>> Function();

/// Library search (FTS in production).
typedef LibrarySearcherCallback = Future<List<Track>> Function(String query);

/// Whether [text] contains Arabic script (chooses AR explainer copy).
bool nlpPromptIsArabic(String text) =>
    text.runes.any((r) => r >= 0x0600 && r <= 0x06FF);

/// The offline planner. See the file header.
class LocalPlanner {
  LocalPlanner({
    required this.tracksProvider,
    this.listensProvider,
    this.searcher,
  });

  final LibrarySnapshotProvider tracksProvider;
  final ListenSnapshotProvider? listensProvider;
  final LibrarySearcherCallback? searcher;

  LibraryIndex? _cachedIndex;
  String? _cachedSignature;

  Future<Map<String, ListenAgg>> _listens() async {
    final provider = listensProvider;
    if (provider == null) return const {};
    try {
      return await provider();
    } catch (_) {
      return const {};
    }
  }

  Future<List<Track>> _tracks() async {
    try {
      return await tracksProvider();
    } catch (_) {
      return const [];
    }
  }

  LibraryIndex _indexFor(List<Track> tracks) {
    final signature = signatureOf(tracks);
    final cached = _cachedIndex;
    if (cached != null && _cachedSignature == signature) return cached;
    final built = LibraryIndex.build(tracks);
    _cachedIndex = built;
    _cachedSignature = signature;
    return built;
  }

  /// Tier-0 mix building: local TF-IDF + intent over the snapshot.
  /// Never touches the network.
  Future<List<Track>> buildMix(
    String prompt, {
    int? targetMinutes,
    int maxResults = 50,
  }) async {
    final tracks = await _tracks();
    if (tracks.isEmpty) return const [];
    final listens = await _listens();
    return nlpMix(
      prompt: prompt,
      tracks: tracks,
      listens: listens,
      targetMinutes: targetMinutes,
      maxResults: maxResults,
      index: _indexFor(tracks),
    );
  }

  /// `search_library`: injected searcher when present, else the NLP
  /// mixer over the snapshot (token hits rank the results).
  Future<List<Track>> searchLibrary(String query, {int limit = 50}) async {
    final injected = searcher;
    if (injected != null) {
      try {
        return await injected(query);
      } catch (_) {
        // Fall through to the local snapshot search below.
      }
    }
    return buildMix(query, maxResults: limit);
  }

  /// Finds a track by id in the snapshot (or [known] when supplied).
  Future<Track?> findTrack(
    String trackId, {
    List<Track> known = const [],
  }) async {
    for (final t in known) {
      if (t.id == trackId) return t;
    }
    final tracks = await _tracks();
    for (final t in tracks) {
      if (t.id == trackId) return t;
    }
    return null;
  }

  /// Templated, local explanation of why [track] fits [prompt].
  /// Reasons are drawn only from data on the track (genre/artist
  /// overlap with the prompt, play history, rating, BPM, year) — no
  /// network, no model. Pick Arabic copy when [prompt] is Arabic.
  String explainPick(Track track, {String prompt = '', ListenAgg? agg}) {
    final arabic = nlpPromptIsArabic(prompt);
    final reasons = <String>[];
    final promptLower = normalizeNlpText(prompt);
    final promptTokens = tokenizeNlpRaw(prompt).toSet();

    bool mentions(String field) {
      final f = normalizeNlpText(field).trim();
      if (f.isEmpty) return false;
      if (promptLower.contains(f)) return true;
      return tokenizeNlpRaw(field).any(promptTokens.contains);
    }

    if (track.genre.trim().isNotEmpty && mentions(track.genre)) {
      reasons.add(
        arabic
            ? 'لأنه من نوع ${track.genre} الذي طلبته'
            : 'its genre (${track.genre}) matches your request',
      );
    }
    if (track.artist.trim().isNotEmpty && mentions(track.artist)) {
      reasons.add(
        arabic
            ? 'لأنه للفنان ${track.artist}'
            : 'it is by ${track.artist}, whom you named',
      );
    }
    if (agg != null && agg.count > 0) {
      reasons.add(
        arabic
            ? 'لقد استمعت إليه ${agg.count} مرة'
            : 'you have played it ${agg.count} times',
      );
    }
    final rating = track.rating;
    if (rating != null && rating >= 80) {
      reasons.add(
        arabic
            ? 'وهو من مقاطعك عالية التقييم ($rating)'
            : 'it is one of your highly rated tracks ($rating/100)',
      );
    }
    if (track.bpm > 0 && promptLower.contains('bpm')) {
      reasons.add(
        arabic
            ? 'وإيقاعه ${track.bpm} نبضة في الدقيقة'
            : 'its tempo is ${track.bpm} BPM',
      );
    }
    if (track.year > 0 && mentions('${track.year}')) {
      reasons.add(
        arabic ? 'وهو من عام ${track.year}' : 'it is from ${track.year}',
      );
    }
    if (reasons.isEmpty) {
      return arabic
          ? 'اخترت «${track.title}» — ${track.artist} لملاءمته العامة لطلبك.'
          : 'Picked "${track.title}" by ${track.artist} for its overall '
                'match to your request.';
    }
    final head = arabic ? 'اخترت' : 'Picked';
    final tail = arabic
        ? '«${track.title}» — ${track.artist}: ${reasons.join('، ')}.'
        : '"${track.title}" by ${track.artist}: ${reasons.join('; ')}.';
    return '$head $tail';
  }

  /// Async [explainPick] with the aggregate fetched from the snapshot.
  Future<String> explainPickAsync(Track track, {String prompt = ''}) async {
    final listens = await _listens();
    return explainPick(track, prompt: prompt, agg: listens[track.id]);
  }

  /// Short templated summary of a locally built mix.
  String describeMix(String prompt, List<Track> tracks) {
    final arabic = nlpPromptIsArabic(prompt);
    if (tracks.isEmpty) {
      return arabic
          ? 'لم أجد مقاطع تطابق طلبك في مكتبتك.'
          : 'I could not find tracks in your library matching that request.';
    }
    final totalMinutes =
        tracks.fold<int>(0, (s, t) => s + t.ms) ~/
        Duration.millisecondsPerMinute;
    final first = tracks.first;
    return arabic
        ? 'بنيت لك قائمة من ${tracks.length} مقطع (حوالي $totalMinutes دقيقة)، '
              'أولها «${first.title}» — ${first.artist}.'
        : 'Built a mix of ${tracks.length} tracks (about $totalMinutes '
              'minutes), starting with "${first.title}" by ${first.artist}.';
  }

  /// Wait-free DJ queue from a snapshot: see `djQueue` in nlp_mixer.
  /// Kept here so callers have one async entry point for the planner.
  Future<List<Track>> dj(
    Track seed, {
    int count = 20,
    List<Track> known = const [],
  }) async {
    final tracks = known.isNotEmpty ? known : await _tracks();
    final listens = await _listens();
    return djQueue(seed, tracks, count: count, listens: listens);
  }
}
