/// Audiobook detection, resume-position and playback-speed memory.
///
/// Pure Dart (depends only on [Track]): no Flutter, no I/O. The Conductor
/// consults [resumePositionMs] + [isLikelyAudiobook] when restoring a
/// session; UI may consult [isLikelyAudiobook] for an "audiobook" badge
/// and [audiobookSpeedFor] for a remembered per-album speed.
///
/// ## Heuristic — `audiobookScore` / `isLikelyAudiobook` (threshold ≥ 3)
///
/// | signal | points |
/// |---|---|
/// | duration ≥ 20 min | +2 |
/// | duration ≥ 10 min | +1 |
/// | multi-part album | +2 |
/// | keyword in genre/album/title | +2 |
/// | `Source.archive` and duration ≥ 10 min | +1 |
/// | music-album penalty | −2 |
/// | live radio (`Track.isLive`) | excluded: score 0, never likely |
///
/// Multi-part album: the track's same-album group (see [_sameAlbumGroup])
/// has ≥ 3 tracks AND at least one of:
/// * ≥ 3 distinct positive track numbers,
/// * ≥ 3 tracks of ≥ 10 min, or
/// * ≥ 2 titles carrying a part marker (`part|chapter|disc|vol|book|pt`
///   followed by a digit, a number word one..twelve, or a roman numeral)
///   or ending in such a number.
///
/// Keywords (substring stems, case-insensitive, genre+album+title):
/// `audiobook`, `audio book`, `audio-book`, `podcast`, `spoken`,
/// `lecture`, `sermon`, `narration`, `narrated`, `narrator`,
/// `storytelling`, `interview`, `chapter`.
///
/// Music-album penalty: same-album group ≥ 4 tracks, ≥ 3 of them
/// known-short (< 5 min, duration > 0), and known-short tracks are a
/// strict majority of the known-duration tracks.
///
/// A single long track therefore scores at most +2 (duration) and is not
/// an audiobook; a short keyword track ("trailer") likewise caps at +2.
///
/// ## Resume — `resumePositionMs`
///
/// Preserves the old Conductor gate away from the end: resume iff
/// `0 < savedMs < durationMs` (unknown/zero duration never resumes; the
/// `!isLive` check stays with the caller). Near the end, the saved
/// position is instead discarded (restart from 0):
/// * music: remaining < 30 s OR `savedMs` strictly > 98% of duration;
/// * audiobook-like: only `savedMs` strictly > 99% of duration.
/// Boundaries are strict: exactly 98% / 99% / 30 s remaining still resume.
///
/// ## Speed memory
///
/// [clampAudiobookSpeed] bounds speeds to 0.5–3.0 (NaN → 1.0);
/// [defaultAudiobookSpeed] is 1.25 for audiobook-like tracks, else 1.0.
/// [audiobookSpeedFor] prefers a remembered per-album speed
/// (case-insensitive album match) over the default.
/// [encodeAudiobookSpeeds] / [decodeAudiobookSpeeds] persist the
/// album→speed map as tolerant JSON.
///
/// ## Chapters
///
/// MERGE POINT: `lib/domain/chapters.dart` does not exist in this tree
/// yet (the stand-in `Chapter` lives in
/// `lib/data/youtube/parsers.dart`). [AudiobookChapter] mirrors its
/// fields (`title`, `startMs`, `endMs`) so that when the domain chapter
/// lands, this section can be deleted and the helpers below retyped to
/// the domain `Chapter` with no logic change.
library;

import 'dart:convert';

import 'track.dart';

/// Score at or above which [isLikelyAudiobook] returns true.
const int kAudiobookScoreThreshold = 3;

const int _tenMinutesMs = 10 * 60 * 1000;
const int _twentyMinutesMs = 20 * 60 * 1000;
const int _fiveMinutesMs = 5 * 60 * 1000;
const int _musicNearEndMs = 30 * 1000;

// ---------------------------------------------------------------------------
// Heuristic
// ---------------------------------------------------------------------------

/// Substring stems searched (case-insensitively) in genre+album+title.
const List<String> _audiobookKeywords = [
  'audiobook',
  'audio book',
  'audio-book',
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

/// `part|chapter|disc|vol|book|pt` followed by a digit, a number word
/// (one..twelve), or a roman numeral.
final RegExp _partMarkerTitleRe = RegExp(
  r'\b(?:part|chapter|disc|vol(?:ume)?|book|pt)\.?\s*(?:#|[-–—:])?\s*'
  r'(?:\d+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|[ivx]+)\b',
  caseSensitive: false,
);

/// Title ending in a digit, a number word one..twelve, or a roman numeral.
final RegExp _numberedEndingRe = RegExp(
  r'(?:\b\d+|'
  r'\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)|'
  r'\b[ivx]+)\s*$',
  caseSensitive: false,
);

String _albumKey(String album) => album.trim().toLowerCase();

/// Same-album group for [t]: every entry of [albumSiblings] whose album
/// matches [t]'s (trimmed, case-insensitive), with [t] itself added when
/// the list does not already contain it (matched by id). A null
/// [albumSiblings] or an empty album yields just `[t]`, which can trigger
/// neither the multi-part signal nor the penalty (both need ≥ 3 / ≥ 4).
List<Track> _sameAlbumGroup(Track t, List<Track>? albumSiblings) {
  final key = _albumKey(t.album);
  final group = <Track>[];
  if (key.isNotEmpty && albumSiblings != null) {
    for (final s in albumSiblings) {
      if (_albumKey(s.album) == key) group.add(s);
    }
  }
  if (!group.any((s) => s.id == t.id)) group.insert(0, t);
  return group;
}

bool _hasPartTitle(String title) {
  final lower = title.toLowerCase();
  return _partMarkerTitleRe.hasMatch(lower) ||
      _numberedEndingRe.hasMatch(lower);
}

/// Multi-part album signal; see the file header for the exact rule.
bool _isMultiPartAlbum(List<Track> group) {
  if (group.length < 3) return false;
  final numbers = <int>{
    for (final s in group)
      if (s.number > 0) s.number,
  };
  if (numbers.length >= 3) return true;
  if (group.where((s) => s.ms >= _tenMinutesMs).length >= 3) return true;
  return group.where((s) => _hasPartTitle(s.title)).length >= 2;
}

/// Music-album penalty; see the file header for the exact rule.
bool _isMusicAlbumPenalty(List<Track> group) {
  if (group.length < 4) return false;
  final known = group.where((s) => s.ms > 0).toList();
  if (known.isEmpty) return false;
  final short = known.where((s) => s.ms < _fiveMinutesMs).length;
  return short >= 3 && short * 2 > known.length;
}

bool _hasAudiobookKeyword(Track t) {
  final haystack = '${t.genre} ${t.album} ${t.title}'.toLowerCase();
  return _audiobookKeywords.any(haystack.contains);
}

/// Heuristic audiobook score for [t]; ≥ [kAudiobookScoreThreshold] means
/// audiobook-like. Live radio always scores 0. [albumSiblings] is the
/// same-album context (typically the full album/queue, including [t]).
int audiobookScore(Track t, {List<Track>? albumSiblings}) {
  if (t.isLive) return 0;
  var score = 0;
  if (t.ms >= _twentyMinutesMs) {
    score += 2;
  } else if (t.ms >= _tenMinutesMs) {
    score += 1;
  }
  final group = _sameAlbumGroup(t, albumSiblings);
  if (_isMultiPartAlbum(group)) score += 2;
  if (_hasAudiobookKeyword(t)) score += 2;
  if (t.source == TrackSource.archive && t.ms >= _tenMinutesMs) score += 1;
  if (_isMusicAlbumPenalty(group)) score -= 2;
  return score;
}

/// Whether [t] is likely an audiobook (score ≥ threshold, never live
/// radio). See [audiobookScore] and the file header table.
bool isLikelyAudiobook(Track t, {List<Track>? albumSiblings}) =>
    !t.isLive &&
    audiobookScore(t, albumSiblings: albumSiblings) >= kAudiobookScoreThreshold;

// ---------------------------------------------------------------------------
// Resume position
// ---------------------------------------------------------------------------

/// Position to resume [Track] playback at, in milliseconds.
///
/// Returns 0 (restart) unless `0 < savedMs < durationMs`; unknown
/// duration (`durationMs <= 0`) never resumes. Live handling is the
/// caller's job (`!track.isLive`), as before. Near-end resets, with
/// strict boundaries (exactly at the boundary still resumes):
/// * music ([audiobookLike] false): reset when the remaining time is
///   < 30 s, or when [savedMs] is > 98% of [durationMs];
/// * audiobook-like: reset only when [savedMs] is > 99% of [durationMs].
/// Away from the end this is exactly the old gate: resume iff
/// `0 < savedMs < durationMs`.
int resumePositionMs({
  int savedMs = 0,
  int durationMs = 0,
  bool audiobookLike = false,
}) {
  if (savedMs <= 0 || durationMs <= 0 || savedMs >= durationMs) return 0;
  if (audiobookLike) {
    return savedMs * 100 > durationMs * 99 ? 0 : savedMs;
  }
  if (durationMs - savedMs < _musicNearEndMs) return 0;
  if (savedMs * 100 > durationMs * 98) return 0;
  return savedMs;
}

// ---------------------------------------------------------------------------
// Speed memory
// ---------------------------------------------------------------------------

/// Clamps an audiobook playback speed to 0.5–3.0; NaN maps to 1.0
/// (infinities clamp to the nearest bound).
double clampAudiobookSpeed(double speed) {
  if (speed.isNaN) return 1.0;
  return speed.clamp(0.5, 3.0).toDouble();
}

/// Default speed for a track: 1.25 when audiobook-like, else 1.0.
double defaultAudiobookSpeed({bool audiobookLike = false}) =>
    audiobookLike ? 1.25 : 1.0;

/// Speed to play [track] at: the remembered per-album speed from
/// [albumSpeeds] (album matched trimmed + case-insensitively; first
/// matching entry wins) when present, otherwise
/// [defaultAudiobookSpeed]. [audiobookLike] overrides detection when
/// given; otherwise [isLikelyAudiobook] decides, using [albumSiblings]
/// as context.
double audiobookSpeedFor(
  Track track, {
  Map<String, double>? albumSpeeds,
  List<Track>? albumSiblings,
  bool? audiobookLike,
}) {
  final key = _albumKey(track.album);
  if (key.isNotEmpty && albumSpeeds != null) {
    for (final entry in albumSpeeds.entries) {
      if (_albumKey(entry.key) == key) {
        return clampAudiobookSpeed(entry.value);
      }
    }
  }
  final like =
      audiobookLike ?? isLikelyAudiobook(track, albumSiblings: albumSiblings);
  return defaultAudiobookSpeed(audiobookLike: like);
}

/// Encodes an album→speed map as JSON, with keys sorted and every value
/// passed through [clampAudiobookSpeed].
String encodeAudiobookSpeeds(Map<String, double> speeds) {
  final keys = speeds.keys.toList()..sort();
  return jsonEncode({for (final k in keys) k: clampAudiobookSpeed(speeds[k]!)});
}

/// Tolerant inverse of [encodeAudiobookSpeeds]: null/empty/invalid JSON
/// and non-object JSON decode to `{}`; values may be numbers or numeric
/// strings and are clamped via [clampAudiobookSpeed]; entries with
/// non-numeric values or blank keys are skipped. Never throws.
Map<String, double> decodeAudiobookSpeeds(String? raw) {
  if (raw == null || raw.trim().isEmpty) return {};
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return {};
  }
  if (decoded is! Map) return {};
  final out = <String, double>{};
  for (final entry in decoded.entries) {
    final key = '${entry.key}';
    if (key.trim().isEmpty) continue;
    final value = entry.value;
    final double? parsed;
    if (value is num) {
      parsed = value.toDouble();
    } else if (value is String) {
      parsed = double.tryParse(value.trim());
    } else {
      parsed = null;
    }
    if (parsed == null) continue;
    out[key] = clampAudiobookSpeed(parsed);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Chapters (local minimal — see MERGE POINT in the file header)
// ---------------------------------------------------------------------------

/// One audiobook chapter marker: title plus start offset
/// ([endMs] null = open end). Mirrors the stand-in `Chapter` in
/// `lib/data/youtube/parsers.dart` pending `lib/domain/chapters.dart`.
class AudiobookChapter {
  const AudiobookChapter(this.title, this.startMs, {this.endMs});

  final String title;
  final int startMs;
  final int? endMs;

  Duration get start => Duration(milliseconds: startMs);
  Duration? get end => endMs == null ? null : Duration(milliseconds: endMs!);
  int? get durationMs => endMs == null ? null : endMs! - startMs;

  @override
  bool operator ==(Object other) =>
      other is AudiobookChapter &&
      other.title == title &&
      other.startMs == startMs &&
      other.endMs == endMs;

  @override
  int get hashCode => Object.hash(title, startMs, endMs);

  @override
  String toString() =>
      'AudiobookChapter($title, $startMs${endMs == null ? '' : '..$endMs'})';
}

/// Chapters sorted by [AudiobookChapter.startMs] (copy; input untouched).
List<AudiobookChapter> _sortedChapters(List<AudiobookChapter> chapters) =>
    List<AudiobookChapter>.of(chapters)
      ..sort((a, b) => a.startMs.compareTo(b.startMs));

/// Index (in start-sorted order) of the chapter current at [positionMs]:
/// the last chapter starting at or before [positionMs], or 0 when
/// [positionMs] precedes the first chapter. -1 when [chapters] is empty.
int audiobookChapterIndexFor(List<AudiobookChapter> chapters, int positionMs) {
  final sorted = _sortedChapters(chapters);
  if (sorted.isEmpty) return -1;
  var index = 0;
  for (var i = 0; i < sorted.length; i++) {
    if (sorted[i].startMs <= positionMs) {
      index = i;
    } else {
      break;
    }
  }
  return index;
}

/// Chapter current at [positionMs] (see [audiobookChapterIndexFor]);
/// null when [chapters] is empty.
AudiobookChapter? currentAudiobookChapter(
  List<AudiobookChapter> chapters,
  int positionMs,
) {
  final sorted = _sortedChapters(chapters);
  if (sorted.isEmpty) return null;
  return sorted[audiobookChapterIndexFor(sorted, positionMs)];
}

/// First chapter starting strictly after [positionMs]; null when there
/// is none (or [chapters] is empty).
AudiobookChapter? nextAudiobookChapter(
  List<AudiobookChapter> chapters,
  int positionMs,
) {
  for (final chapter in _sortedChapters(chapters)) {
    if (chapter.startMs > positionMs) return chapter;
  }
  return null;
}

/// Chapter preceding the one current at [positionMs]; null when the
/// current chapter is the first (or [chapters] is empty). Pure neighbor
/// semantics: callers wanting "restart current chapter" on prev should
/// special-case the null result themselves.
AudiobookChapter? prevAudiobookChapter(
  List<AudiobookChapter> chapters,
  int positionMs,
) {
  final sorted = _sortedChapters(chapters);
  if (sorted.isEmpty) return null;
  final index = audiobookChapterIndexFor(sorted, positionMs);
  return index <= 0 ? null : sorted[index - 1];
}
