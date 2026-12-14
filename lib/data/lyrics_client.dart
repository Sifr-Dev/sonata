/// LRCLIB lyrics client: exact `/api/get` first, scored `/api/search`
/// second.
///
/// Returns the raw body verbatim — synced (enhanced LRC) lyrics when
/// available, else plain lyrics — so word tags survive the database
/// cache and the karaoke view can highlight words. Callers parse with
/// `parseEnhancedLrc` (`lib/domain/lyrics.dart`); [fetchSyncedLines]
/// is the parsed convenience.
///
/// Scoring (higher is better): title ×3 and artist ×2 on a
/// 100/70/token-overlap scale (40 when either side is blank), duration
/// closeness (100 within a second, decaying past a minute), album
/// ±15, synced lyrics +30, instrumental −200. A normalized-exact
/// `/api/get` hit (title + artist equal, duration within 3 s) skips
/// the search entirely.
///
/// Requests are rate-limited to one per 300 ms and concurrent fetches
/// for the same track coalesce into one request sequence.
library;

import 'package:dio/dio.dart';

import '../core/errors.dart';
import '../domain/lyrics.dart';
import '../domain/track.dart';

/// Minimum spacing between LRCLIB requests from one client.
const Duration kLyricsMinInterval = Duration(milliseconds: 300);

class LyricsClient {
  LyricsClient(this.http);

  final Dio http;

  DateTime? _lastRequestAt;
  final Map<String, Future<String?>> _inFlight = {};

  Options get _options => Options(
    headers: const {'User-Agent': 'Sonata/1.0.0'},
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
  );

  /// Raw LRCLIB body for [track] (synced when available, else plain),
  /// or null when LRCLIB has nothing usable. Throws the [Failure]
  /// vocabulary value from `problem(...)` when every request fails.
  Future<String?> fetchBody(Track track) {
    final key =
        '${track.id}\x00${track.title}\x00${track.artist}'
        '\x00${track.album}\x00${track.ms}';
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final future = _fetch(track);
    _inFlight[key] = future;
    future.then(
      (_) => _inFlight.remove(key),
      onError: (_) => _inFlight.remove(key),
    );
    return future;
  }

  /// Word-timed lines for [track]; empty when no candidate has lyrics.
  /// Plain (unsynced) results parse as untimed lines.
  Future<List<SyncedLine>> fetchSyncedLines(Track track) async {
    final body = await fetchBody(track);
    if (body == null) return const [];
    return parseEnhancedLrc(body);
  }

  Future<void> _waitForSlot() async {
    final last = _lastRequestAt;
    if (last != null) {
      final remaining = kLyricsMinInterval - DateTime.now().difference(last);
      if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    }
    _lastRequestAt = DateTime.now();
  }

  Future<String?> _fetch(Track track) async {
    final params = <String, Object?>{
      'track_name': track.title,
      'artist_name': track.artist,
      if (track.album.isNotEmpty) 'album_name': track.album,
      if (track.ms > 0) 'duration': track.ms ~/ 1000,
    };

    ({int score, String body})? best;
    Object? firstError;

    void consider(Map<String, Object?> candidate) {
      final body = lyricsBodyOf(candidate);
      if (body == null) return;
      final score = scoreLyricsCandidate(track, candidate);
      if (best == null || score > best!.score) {
        best = (score: score, body: body);
      }
    }

    Map<String, Object?>? getCandidate;
    await _waitForSlot();
    try {
      final response = await http.get<dynamic>(
        'https://lrclib.net/api/get',
        queryParameters: params,
        options: _options,
      );
      getCandidate = _asObjectMap(response.data);
      if (getCandidate != null) consider(getCandidate);
    } on DioException catch (e) {
      // 404 simply means "ask search"; anything else is remembered and
      // only surfaced if search cannot produce lyrics either.
      if (e.response?.statusCode != 404) firstError = e;
    } catch (e) {
      firstError = e;
    }

    // A normalized-exact get hit needs no second opinion.
    if (getCandidate != null &&
        lyricsBodyOf(getCandidate) != null &&
        isExactLyricsMatch(track, getCandidate)) {
      return lyricsBodyOf(getCandidate);
    }

    await _waitForSlot();
    try {
      final response = await http.get<dynamic>(
        'https://lrclib.net/api/search',
        queryParameters: params,
        options: _options,
      );
      final data = response.data;
      if (data is List) {
        for (final row in data) {
          final candidate = _asObjectMap(row);
          if (candidate != null) consider(candidate);
        }
      }
    } on DioException catch (e) {
      if (e.response?.statusCode != 404 && best == null) {
        throw problem(firstError ?? e);
      }
    } catch (e) {
      if (best == null) throw problem(firstError ?? e);
    }

    if (best != null) return best!.body;
    if (firstError != null) throw problem(firstError);
    return null;
  }
}

Map<String, Object?>? _asObjectMap(Object? value) =>
    value is Map ? value.map((k, v) => MapEntry('$k', v)) : null;

/// The usable body of an LRCLIB candidate: synced lyrics win over
/// plain, blank strings count as absent (a candidate with neither
/// yields null).
String? lyricsBodyOf(Map<String, Object?> candidate) {
  final synced = candidate['syncedLyrics'];
  if (synced is String && synced.trim().isNotEmpty) return synced;
  final plain = candidate['plainLyrics'];
  if (plain is String && plain.trim().isNotEmpty) return plain;
  return null;
}

/// True when [candidate] matches [track] exactly after normalization:
/// equal normalized title and artist, and durations within 3 s when
/// both are known.
bool isExactLyricsMatch(Track track, Map<String, Object?> candidate) {
  final title = normalizeLyricsField('${candidate['trackName'] ?? ''}');
  if (title.isEmpty || title != normalizeLyricsField(track.title)) {
    return false;
  }
  final artist = normalizeLyricsField('${candidate['artistName'] ?? ''}');
  if (artist.isEmpty || artist != normalizeLyricsField(track.artist)) {
    return false;
  }
  final seconds = _candidateSeconds(candidate);
  if (track.ms > 0 && seconds > 0 && (track.ms ~/ 1000 - seconds).abs() > 3) {
    return false;
  }
  return true;
}

int _candidateSeconds(Map<String, Object?> candidate) {
  final raw = candidate['duration'];
  return raw is num ? raw.toInt() : 0;
}

/// Scores an LRCLIB [candidate] against [track] (see file header).
/// Higher is better; instrumental entries score −200 extra.
int scoreLyricsCandidate(Track track, Map<String, Object?> candidate) {
  var score =
      3 * lyricsTextScore(track.title, '${candidate['trackName'] ?? ''}');
  score +=
      2 * lyricsTextScore(track.artist, '${candidate['artistName'] ?? ''}');
  final seconds = _candidateSeconds(candidate);
  if (track.ms > 0 && seconds > 0) {
    final diff = (track.ms / 1000 - seconds).abs();
    score += switch (diff) {
      <= 1 => 100,
      <= 3 => 80,
      <= 5 => 65,
      <= 10 => 45,
      <= 20 => 25,
      <= 60 => 0,
      _ => -(((diff - 60) / 10).round().clamp(0, 50)),
    };
  }
  final album = normalizeLyricsField('${candidate['albumName'] ?? ''}');
  if (track.album.isNotEmpty && album.isNotEmpty) {
    score += album == normalizeLyricsField(track.album) ? 15 : -15;
  }
  final synced = candidate['syncedLyrics'];
  if (synced is String && synced.trim().isNotEmpty) score += 30;
  if (candidate['instrumental'] == true) score -= 200;
  return score;
}

/// Text similarity on a 0..100 scale: exact normalized equality 100,
/// containment 70, otherwise token overlap scaled to 40. When either
/// side normalizes to nothing the score is a neutral 40 (missing
/// metadata must not sink an otherwise good candidate).
int lyricsTextScore(String wanted, String got) {
  final a = normalizeLyricsField(wanted);
  final b = normalizeLyricsField(got);
  if (a.isEmpty || b.isEmpty) return 40;
  if (a == b) return 100;
  if (a.contains(b) || b.contains(a)) return 70;
  final wantedTokens = a.split(' ').toSet();
  final gotTokens = b.split(' ').toSet();
  final union = wantedTokens.union(gotTokens);
  if (union.isEmpty) return 0;
  return (40 * wantedTokens.intersection(gotTokens).length / union.length)
      .round();
}

/// Lowercases, drops parenthesized/bracketed qualifiers and
/// feat./remaster/live tails, then keeps alphanumerics and single
/// spaces.
String normalizeLyricsField(String value) {
  var text = value.toLowerCase();
  text = text.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ');
  text = text.replaceAll(RegExp(r'\b(feat|ft|featuring)\b.*$'), ' ');
  text = text.replaceAll(
    RegExp(r'[-–—]\s*(remaster.*|live.*|radio edit.*|single version.*)$'),
    ' ',
  );
  text = text.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
  return text.trim().replaceAll(RegExp(r'\s+'), ' ');
}
