/// Audiobook / podcast ("spoken-word") mode core (Wave 8): pure heuristics
/// for spotting long-form spoken audio, resume-position rules, per-album
/// playback-speed memory, and thin chapter-position wrappers over
/// `chapters.dart`.
///
/// Pure Dart (no Flutter, no I/O) so every rule is unit-testable without a
/// platform engine; `Conductor.restore` is the only wiring into playback
/// (resume position only — speed memory is exposed here for the UI/player
/// layer to apply later, it does not drive the engine by itself).
library;

import 'dart:convert';
import 'dart:math' as math;

import 'chapters.dart';
import 'track.dart';

export 'chapters.dart'
    show Chapter, chapterAt, nextChapter, prevChapter, withEnds;

// ---------------------------------------------------------------------------
// Heuristic scoring
// ---------------------------------------------------------------------------
//
// `audiobookScore` is deliberately conservative: no single signal is enough
// on its own. Signals are summed and `isLikelyAudiobook` needs
// `>= audiobookScoreThreshold` (3):
//
//  * Long duration: +2 at >= 20 min, otherwise +1 at >= 10 min. A single
//    long music track (e.g. a 60 min prog epic) scores only 2 — not enough.
//  * Multi-part album: +2 when the same album (case-insensitive, non-empty)
//    has >= 3 tracks AND is sequential — >= 3 distinct track numbers or
//    title part-numbers (digit/roman/word forms of part/chapter/disc/vol/
//    volume/book/pt, a leading number, or a trailing number), or >= 3 of
//    its tracks are each >= 10 min ("long parts" even when unnumbered).
//  * Spoken-word keywords: +2 when any of [_spokenKeywords] appears in the
//    genre, album, or title (audiobook, podcast, spoken, lecture, sermon,
//    narration, narrated, narrator, storytelling, interview, chapter).
//    A short track with a keyword scores only 2 — not enough.
//  * Archive source: +1 for a `Source.archive` track of >= 10 min. Archive
//    tracks carry no genre and often no duration until the engine loads
//    them (see `Track.archiveTrack`), but a long spoken-word item found via
//    the Internet Archive is still a strong spoken-word hint.
//  * Music-album penalty: -2 when the same album has >= 4 tracks and the
//    majority of its known-duration tracks are short (< 5 min, at least 3
//    of them). This is what keeps ordinary music albums — numbered, hence
//    "sequential", but made of short songs — below the threshold, and it
//    also vetoes one long track filed on an otherwise short-track album.
//
// Live radio is never audiobook-like (`isLikelyAudiobook` gates on
// `!Track.live` even when the raw score would pass).

/// Score at/above which a track counts as audiobook/podcast-like.
const int audiobookScoreThreshold = 3;

/// Duration scoring: +2 at/above this (20 min).
const int audiobookLongMs = 20 * 60 * 1000;

/// Duration scoring: +1 at/above this (10 min); also the "long part" and
/// archive-bonus duration floor.
const int audiobookMediumMs = 10 * 60 * 1000;

/// "Short" for the music-album penalty: tracks below this (5 min).
const int audiobookShortMs = 5 * 60 * 1000;

const List<String> _spokenKeywords = [
  'audiobook',
  'audio book',
  'podcast',
  'spoken',
  'lecture',
  'sermon',
  'narration',
  'narrated',
  'narrator',
  'storytelling',
  'interview',
  'chapter',
];

/// The raw heuristic score for [t] (see the library doc for the rules).
///
/// [albumSiblings] is the cheap context the caller already has — the
/// restored queue in `Conductor.restore`, an album listing in a future UI.
/// Only siblings sharing [t]'s non-empty album (case-insensitive) count;
/// [t] itself is always included (deduplicated by id), so callers may pass
/// a list that excludes it. A null list means "no album context": only
/// [t]'s own duration/keywords/source can score.
int audiobookScore(Track t, {List<Track>? albumSiblings}) {
  var score = 0;
  if (t.ms >= audiobookLongMs) {
    score += 2;
  } else if (t.ms >= audiobookMediumMs) {
    score += 1;
  }

  final album = _sameAlbumTracks(t, albumSiblings);
  if (_isMultiPartAlbum(album)) score += 2;
  if (_looksLikeMusicAlbum(album)) score -= 2;

  final haystack = '${t.genre} ${t.album} ${t.title}'.toLowerCase();
  if (_spokenKeywords.any(haystack.contains)) score += 2;

  if (t.source == Source.archive && t.ms >= audiobookMediumMs) score += 1;

  // Bound the raw score so a pathological tag soup cannot run away; the
  // threshold comparison is unaffected.
  return math.max(-2, math.min(8, score));
}

/// Whether [t] should be treated as audiobook/podcast-like for resume and
/// (future) UI purposes: raw [audiobookScore] >= [audiobookScoreThreshold]
/// and not a live stream. See the library doc for the exact rules.
bool isLikelyAudiobook(Track t, {List<Track>? albumSiblings}) =>
    !t.live &&
    audiobookScore(t, albumSiblings: albumSiblings) >= audiobookScoreThreshold;

/// Same-album pool for [t]: [t] plus any [siblings] sharing its non-empty
/// album (trimmed, case-insensitive), deduplicated by id. With an empty
/// album there is no reliable grouping, so the pool is just [t].
List<Track> _sameAlbumTracks(Track t, List<Track>? siblings) {
  final album = t.album.trim().toLowerCase();
  if (album.isEmpty) return [t];
  final seen = <String>{t.id};
  final out = <Track>[t];
  if (siblings != null) {
    for (final s in siblings) {
      if (s.album.trim().toLowerCase() == album && seen.add(s.id)) out.add(s);
    }
  }
  return out;
}

/// Multi-part album: >= 3 same-album tracks that are sequential (distinct
/// track/title numbers) or all long parts (>= 3 tracks >= 10 min).
bool _isMultiPartAlbum(List<Track> album) {
  if (album.length < 3) return false;
  final longParts = album.where((s) => s.ms >= audiobookMediumMs).length;
  if (longParts >= 3) return true;
  final numbers = <int>{
    for (final s in album) ...[
      if (s.number > 0) s.number,
      ..._titlePartNumbers(s.title),
    ],
  };
  return numbers.length >= 3;
}

/// Music album (penalty): >= 4 same-album tracks, >= 3 of them known and
/// short (< 5 min), and short tracks a majority of the known durations.
bool _looksLikeMusicAlbum(List<Track> album) {
  if (album.length < 4) return false;
  final known = album.where((s) => s.ms > 0).toList();
  final short = known.where((s) => s.ms < audiobookShortMs).length;
  return short >= 3 && short * 2 >= known.length;
}

const Map<String, int> _wordNumbers = {
  'one': 1,
  'two': 2,
  'three': 3,
  'four': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8,
  'nine': 9,
  'ten': 10,
  'eleven': 11,
  'twelve': 12,
};

/// The part-number a title carries, if any: an explicit
/// part/chapter/disc/vol/volume/book/pt marker with a digit, word
/// (`one`..`twelve`), or roman-numeral value, else a leading or trailing
/// number. Returns at most one number per title.
Set<int> _titlePartNumbers(String title) {
  final lower = title.toLowerCase();
  final marked = RegExp(
    r'(?:part|chapter|chap|disc|vol|volume|book|pt)\.?\s*(?:[-#:]\s*)?(\d+|[ivx]+|[a-z]+)',
  ).firstMatch(lower);
  if (marked != null) {
    final token = marked.group(1)!;
    final digit = int.tryParse(token);
    if (digit != null) return {digit};
    final word = _wordNumbers[token];
    if (word != null) return {word};
    final roman = _romanValue(token);
    if (roman != null) return {roman};
    // A marker word with an unrecognized value still proves this title is
    // part-shaped, but contributes no number; fall through is wrong, so
    // bail out with empty rather than guessing from elsewhere in the title.
    return const {};
  }
  final leading = RegExp(r'^\s*(\d+)\s*[-.)]').firstMatch(lower);
  final trailing = RegExp(r'(\d+)\s*$').firstMatch(lower);
  final value = leading?.group(1) ?? trailing?.group(1);
  final parsed = value == null ? null : int.tryParse(value);
  return parsed == null ? const {} : {parsed};
}

/// Value of a lowercase roman numeral made of i/v/x/c (1..89), or null when
/// [token] is not a well-formed numeral in that range.
int? _romanValue(String token) {
  if (token.isEmpty || !RegExp(r'^[ivx]+$').hasMatch(token)) return null;
  const values = {'i': 1, 'v': 5, 'x': 10};
  var total = 0;
  var previous = 0;
  for (var i = token.length - 1; i >= 0; i--) {
    final value = values[token[i]]!;
    if (value < previous) {
      total -= value;
    } else {
      total += value;
      previous = value;
    }
  }
  return total >= 1 && total <= 89 ? total : null;
}

// ---------------------------------------------------------------------------
// Resume rules
// ---------------------------------------------------------------------------
//
// Extracted from `Conductor.restore` (pre-Wave-8):
//
//   resumeMs: i >= 0 && !items[i].live && ms < items[i].ms ? ms : 0
//
// i.e. resume the saved cursor position only when the cursor names a queued
// track that is not live and the position is within the track's known
// duration. (`QueueStore.load` mirrors the same gate with an explicit
// `ms > 0`.) That core gate — saved in (0, duration), live/unknown handled
// by the caller / `durationMs <= 0` — is preserved exactly as the first
// check in [resumePositionMs], so 0, mid-track, at-end, past-end, and
// unknown-duration positions behave exactly as before (see the
// characterization tests). On top of the preserved gate, near-end resets
// are new (the old code had none):
//
//  * Music: reset when within the last [musicNearEndMs] (30 s) OR past
//    [musicNearEndPercent]% (98%) — re-listening to a finished song from
//    its last seconds is never what the user wants on restore.
//  * Audiobook-like: reset only past [audiobookNearEndPercent]% (99%) —
//    still resume deep inside the final minutes (for a <= ~200 min book
//    the 99% line sits inside the last 2 minutes), because stopping a
//    book 90 s from its end should resume, not restart.

/// Music near-end reset window: within this many ms of the end, restart.
const int musicNearEndMs = 30000;

/// Music near-end reset: strictly past this percent of the duration.
const int musicNearEndPercent = 98;

/// Audiobook near-end reset: strictly past this percent of the duration.
const int audiobookNearEndPercent = 99;

/// How deep into the end an audiobook still resumes at the 99% line for
/// typical book lengths (1% of 200 min). Explanatory constant for UI copy;
/// the enforced audiobook rule is [audiobookNearEndPercent].
const int audiobookDeepResumeWindowMs = 120000;

/// The resume position (ms into the track) for a restored cursor.
///
/// Returns 0 ("start from the beginning") when [savedMs] <= 0,
/// [durationMs] <= 0 (unknown duration, including live streams whose `ms`
/// is 0 — the caller additionally gates on `Track.live`, as the old
/// restore did), or [savedMs] >= [durationMs]. Otherwise returns
/// [savedMs], except for the near-end resets documented above: music
/// resets within the last 30 s or past 98%; audiobook-like resets only
/// past 99%.
int resumePositionMs({
  required int savedMs,
  required int durationMs,
  required bool audiobookLike,
}) {
  if (savedMs <= 0 || durationMs <= 0 || savedMs >= durationMs) return 0;
  if (audiobookLike) {
    return savedMs * 100 > durationMs * audiobookNearEndPercent ? 0 : savedMs;
  }
  if (durationMs - savedMs <= musicNearEndMs) return 0;
  if (savedMs * 100 > durationMs * musicNearEndPercent) return 0;
  return savedMs;
}

// ---------------------------------------------------------------------------
// Per-album speed memory (pure store shape; not yet applied to the engine)
// ---------------------------------------------------------------------------
//
// Spoken-word listening speed is a per-book/per-show preference that should
// not leak into music playback. The store is a plain `Map<album, speed>`
// persisted as one JSON string in preferences (key choice is the caller's;
// `Conductor` does not wire this yet — see the UI follow-ups). Speeds are
// clamped to [audiobookMinSpeed]..[audiobookMaxSpeed] on every read/write;
// the recommended first-listen default for audiobook-like tracks is
// [defaultAudiobookSpeedValue] (1.25x), music stays at 1x.

/// Slowest audiobook speed remembered/offered.
const double audiobookMinSpeed = 0.5;

/// Fastest audiobook speed remembered/offered.
const double audiobookMaxSpeed = 3.0;

/// Recommended default speed for a first-listen audiobook-like track.
const double defaultAudiobookSpeedValue = 1.25;

/// Clamps [speed] to [audiobookMinSpeed]..[audiobookMaxSpeed]; NaN and
/// infinities fall back to 1 (normal speed) rather than poisoning the store.
double clampAudiobookSpeed(double speed) {
  if (speed.isNaN || speed.isInfinite) return 1.0;
  return speed.clamp(audiobookMinSpeed, audiobookMaxSpeed).toDouble();
}

/// Recommended default speed when no per-album speed is stored:
/// [defaultAudiobookSpeedValue] for audiobook-like tracks, 1 for music.
double defaultAudiobookSpeed({required bool audiobookLike}) =>
    audiobookLike ? defaultAudiobookSpeedValue : 1.0;

/// The speed to use for [t]: the stored per-album speed for [t]'s album
/// when [albumSpeeds] has one (trimmed, case-insensitive key match; empty
/// albums never match), otherwise [defaultAudiobookSpeed] for the track's
/// audiobook-likeness ([audiobookLike] overrides the heuristic when given).
double audiobookSpeedFor(
  Track t, {
  Map<String, double> albumSpeeds = const {},
  List<Track>? albumSiblings,
  bool? audiobookLike,
}) {
  final stored = _storedSpeedForAlbum(t.album, albumSpeeds);
  if (stored != null) return clampAudiobookSpeed(stored);
  final like =
      audiobookLike ?? isLikelyAudiobook(t, albumSiblings: albumSiblings);
  return defaultAudiobookSpeed(audiobookLike: like);
}

double? _storedSpeedForAlbum(String album, Map<String, double> speeds) {
  final key = album.trim();
  if (key.isEmpty || speeds.isEmpty) return null;
  final exact = speeds[key];
  if (exact != null) return exact;
  final lower = key.toLowerCase();
  for (final entry in speeds.entries) {
    if (entry.key.trim().toLowerCase() == lower) return entry.value;
  }
  return null;
}

/// A copy of [speeds] with [album]'s speed set (clamped; any case-variant
/// of the same album key is replaced). An empty/blank [album] returns the
/// speeds unchanged — unrelated singles must not share a `''` entry.
Map<String, double> withAudiobookSpeed(
  Map<String, double> speeds,
  String album,
  double speed,
) {
  final key = album.trim();
  if (key.isEmpty) return {...speeds};
  final lower = key.toLowerCase();
  return {
    for (final e in speeds.entries)
      if (e.key.trim().toLowerCase() != lower) e.key: e.value,
    key: clampAudiobookSpeed(speed),
  };
}

/// Decodes a per-album speed store from a JSON string (the persisted
/// shape), a decoded `Map`, or anything else (`{}`). Tolerant by design:
/// blank keys and non-numeric/non-finite values are skipped, numeric
/// values are clamped to [audiobookMinSpeed]..[audiobookMaxSpeed].
Map<String, double> decodeAudiobookSpeeds(Object? raw) {
  Object? decoded = raw;
  if (raw is String) {
    if (raw.trim().isEmpty) return {};
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return {};
    }
  }
  if (decoded is! Map) return {};
  final out = <String, double>{};
  for (final entry in decoded.entries) {
    final key = entry.key;
    final value = entry.value;
    if (key is! String || key.trim().isEmpty || value is! num) continue;
    final speed = value.toDouble();
    if (!speed.isFinite) continue;
    out[key.trim()] = clampAudiobookSpeed(speed);
  }
  return out;
}

/// Encodes [speeds] as the persisted JSON string (keys sorted for stable
/// diffs). Values are clamped; non-finite values are skipped.
String encodeAudiobookSpeeds(Map<String, double> speeds) {
  final keys = speeds.keys.toList()..sort();
  return jsonEncode({
    for (final key in keys)
      if (key.trim().isNotEmpty && speeds[key]!.isFinite)
        key.trim(): clampAudiobookSpeed(speeds[key]!),
  });
}

// ---------------------------------------------------------------------------
// Chapter-position helpers (thin wrappers over chapters.dart)
// ---------------------------------------------------------------------------

/// The chapter playing at [positionMs], or null when the position precedes
/// the first chapter (or the list is empty). Delegates to [chapterAt].
Chapter? currentAudiobookChapter(List<Chapter> chapters, int positionMs) {
  final index = chapterAt(chapters, positionMs);
  return index < 0 ? null : chapters[index];
}

/// How far into the current chapter [positionMs] is, or 0 when there is no
/// current chapter.
int audiobookChapterOffsetMs(List<Chapter> chapters, int positionMs) {
  final chapter = currentAudiobookChapter(chapters, positionMs);
  if (chapter == null) return 0;
  final offset = positionMs - chapter.startMs;
  return offset < 0 ? 0 : offset;
}

/// Start offset of the next chapter after [positionMs], or null when
/// already in (or past) the last chapter. Delegates to [nextChapter].
int? nextAudiobookChapterStartMs(List<Chapter> chapters, int positionMs) {
  final index = nextChapter(chapters, positionMs);
  return index < 0 ? null : chapters[index].startMs;
}

/// Start offset that "previous chapter" seeks to from [positionMs]
/// ([prevChapter] semantics: > 3 s into a chapter restarts it), or null
/// when there is nothing to seek to.
int? prevAudiobookChapterStartMs(List<Chapter> chapters, int positionMs) {
  final index = prevChapter(chapters, positionMs);
  return index < 0 ? null : chapters[index].startMs;
}
