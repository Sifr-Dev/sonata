/// Chapter markers: immutable model, YouTube-description parser, and
/// navigation helpers.
///
/// Pure Dart (`dart:convert` only) so the model is unit-testable without
/// Flutter. Chapters are intentionally NOT a field on `Track`: they are
/// fetched lazily by the player layer (YouTube tracks parse them from the
/// video description via `YoutubeStreams.fetchChapters`; manual chapters
/// are persisted as JSON in preferences under `chapters.<trackId>`).
library;

import 'dart:convert';

/// One chapter of a track: a title and its start offset.
///
/// [endMs] is null when unknown (the parser leaves the last chapter open
/// unless a duration is supplied; see [withEnds]).
class Chapter {
  const Chapter(this.title, this.startMs, {this.endMs});

  /// Chapter title as written after the timestamp (never empty for
  /// parser-produced chapters).
  final String title;

  /// Absolute start offset from the beginning of the track.
  final int startMs;

  /// Absolute end offset in milliseconds, or null when unknown.
  final int? endMs;

  Duration get start => Duration(milliseconds: startMs);

  Duration? get end => endMs == null ? null : Duration(milliseconds: endMs!);

  /// [endMs] minus [startMs], or null when the end is unknown.
  int? get durationMs => endMs == null ? null : endMs! - startMs;

  Chapter copyWith({String? title, int? startMs, int? endMs}) => Chapter(
    title ?? this.title,
    startMs ?? this.startMs,
    endMs: endMs ?? this.endMs,
  );

  Map<String, dynamic> toJson() => {
    'title': title,
    'startMs': startMs,
    if (endMs != null) 'endMs': endMs,
  };

  /// Tolerant reader for the [toJson] shape (the `start_ms`/`end_ms`,
  /// `start`/`end` and `text` aliases are also accepted). Missing or
  /// mistyped fields fall back to empty/zero instead of throwing.
  factory Chapter.fromJson(Map<String, dynamic> json) {
    int asInt(Object? value) => value is num ? value.toInt() : 0;
    final rawTitle = json['title'] ?? json['text'];
    final end = json['endMs'] ?? json['end_ms'] ?? json['end'];
    return Chapter(
      rawTitle is String ? rawTitle : '',
      asInt(json['startMs'] ?? json['start_ms'] ?? json['start']),
      endMs: end is num ? end.toInt() : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Chapter &&
      other.title == title &&
      other.startMs == startMs &&
      other.endMs == endMs;

  @override
  int get hashCode => Object.hash(title, startMs, endMs);

  @override
  String toString() =>
      'Chapter($title, $startMs${endMs == null ? '' : '..$endMs'})';
}

/// Returns [chapters] with each end filled in: a chapter ends where the
/// next one starts, and the last chapter ends at [durationMs] when a
/// usable duration is known (positive and past the last start), otherwise
/// its end stays null. Existing ends are recomputed, never trusted.
/// Input order is preserved (callers pass ascending chapters).
List<Chapter> withEnds(List<Chapter> chapters, int? durationMs) {
  if (chapters.isEmpty) return const [];
  final out = <Chapter>[];
  for (var i = 0; i < chapters.length; i++) {
    final chapter = chapters[i];
    final int? end;
    if (i + 1 < chapters.length) {
      end = chapters[i + 1].startMs;
    } else if (durationMs != null && durationMs > chapter.startMs) {
      end = durationMs;
    } else {
      end = null;
    }
    out.add(Chapter(chapter.title, chapter.startMs, endMs: end));
  }
  return List.unmodifiable(out);
}

/// Line-start chapter timestamp: `M:SS`/`MM:SS` or `H:MM:SS`, optionally
/// preceded by spaces and one bullet (`-`, `•`, `*`). Seconds (and the
/// minutes of the three-part form) must be real clock values; the
/// timestamp must be followed by whitespace, a separator, or end of line.
final RegExp _chapterLine = RegExp(
  r'^\s*(?:[-•*]\s*)?(\d+):([0-5]\d)(?::([0-5]\d))?(?=$|[\s\-–—•:])\s*(.*)$',
);

/// A title that is nothing but another timestamp.
final RegExp _timestampOnly = RegExp(r'^\d+:[0-5]\d(?::[0-5]\d)?$');

/// One leading separator between timestamp and title (`-`, `–`, `—`, `•`
/// or `:` followed by whitespace or end of line).
final RegExp _titleSeparator = RegExp(r'^[-–—•:](?:\s+|$)');

String _chapterTitle(String rest) =>
    rest.trim().replaceFirst(_titleSeparator, '').trim();

/// Parses YouTube-style chapters from a video [desc]ription.
///
/// Rules (YouTube's chapter conventions):
///
///  * a chapter line starts (after optional spaces and one `-`/`•`/`*`
///    bullet) with a timestamp `MM:SS` or `H:MM:SS`; the rest of the line
///    is the title. Timestamps elsewhere in a line are prose, not chapters.
///  * at least two chapters are required;
///  * starts must be strictly increasing — one duplicate or step backwards
///    rejects the whole list (empty result, never a partial guess);
///  * the first chapter must start at or before 10 s, otherwise the list
///    is rejected (it is a tracklist/link list, not chapters);
///  * rows without a title — including trailing rows whose "title" is just
///    another timestamp — are dropped;
///  * when [durationMs] is known (positive), chapters starting at or after
///    it are dropped and the last chapter ends there (see [withEnds]);
///    otherwise every chapter but the last still ends at the next start.
///
/// Malformed input never throws; unparseable descriptions return `[]`.
List<Chapter> parseChaptersFromDescription(String desc, {int? durationMs}) {
  final candidates = <Chapter>[];
  for (final rawLine in desc.split('\n')) {
    final line = rawLine.replaceAll('\r', '');
    final match = _chapterLine.firstMatch(line);
    if (match == null) continue;
    final first = int.tryParse(match.group(1)!);
    final second = int.tryParse(match.group(2)!);
    final third = match.group(3) == null ? null : int.tryParse(match.group(3)!);
    if (first == null ||
        second == null ||
        (match.group(3) != null && third == null)) {
      continue;
    }
    final startSeconds = third != null
        ? first * 3600 + second * 60 + third
        : first * 60 + second;
    if (startSeconds < 0) continue;
    final title = _chapterTitle(match.group(4) ?? '');
    if (title.isEmpty || _timestampOnly.hasMatch(title)) continue;
    candidates.add(Chapter(title, startSeconds * 1000));
  }

  final usableDuration = durationMs != null && durationMs > 0
      ? durationMs
      : null;
  final chapters = usableDuration == null
      ? candidates
      : [
          for (final c in candidates)
            if (c.startMs < usableDuration) c,
        ];
  if (chapters.length < 2) return const [];
  if (chapters.first.startMs > 10000) return const [];
  for (var i = 1; i < chapters.length; i++) {
    if (chapters[i].startMs <= chapters[i - 1].startMs) return const [];
  }
  return withEnds(chapters, usableDuration);
}

/// Decodes persisted chapters from a JSON string, a decoded list, or a
/// wrapped `{'chapters': [...]}` map — the shapes a preferences value or a
/// sidecar file can plausibly carry. Entries without a title or with a
/// negative start are skipped; anything unparseable yields `[]` instead of
/// throwing. Order is preserved (sorting is the caller's choice).
List<Chapter> chaptersFromJson(Object? raw) {
  Object? decoded = raw;
  if (raw is String) {
    if (raw.trim().isEmpty) return const [];
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return const [];
    }
  }
  if (decoded is Map) decoded = decoded['chapters'];
  if (decoded is! List) return const [];
  final out = <Chapter>[];
  for (final entry in decoded) {
    if (entry is! Map) continue;
    final chapter = Chapter.fromJson(
      entry.map((key, value) => MapEntry('$key', value)),
    );
    if (chapter.title.trim().isEmpty || chapter.startMs < 0) continue;
    out.add(chapter);
  }
  return List.unmodifiable(out);
}

/// JSON shape of [chapters] for persistence (see [encodeChapters]).
List<Map<String, dynamic>> chaptersToJson(List<Chapter> chapters) => [
  for (final chapter in chapters) chapter.toJson(),
];

/// Encodes [chapters] as a JSON string for preferences/sidecar storage.
String encodeChapters(List<Chapter> chapters) =>
    jsonEncode(chaptersToJson(chapters));

/// Index of the chapter playing at [positionMs]: the last chapter whose
/// start is at or before the position, or -1 when the position precedes
/// the first chapter (or the list is empty). Assumes ascending starts,
/// as produced by [parseChaptersFromDescription].
int chapterAt(List<Chapter> chapters, int positionMs) {
  var index = -1;
  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].startMs > positionMs) break;
    index = i;
  }
  return index;
}

/// Index of the next chapter to seek to from [positionMs], or -1 when
/// already in (or past) the last chapter. Before the first chapter this
/// is 0.
int nextChapter(List<Chapter> chapters, int positionMs) {
  final next = chapterAt(chapters, positionMs) + 1;
  return next < chapters.length ? next : -1;
}

/// How far into a chapter the player must be before "previous chapter"
/// restarts the current chapter instead of jumping back (standard player
/// behaviour, matching the conductor's 3-second previous-track rule).
const int prevChapterRestartThresholdMs = 3000;

/// Index of the chapter "previous" seeks to from [positionMs], or -1:
/// more than [prevChapterRestartThresholdMs] into the current chapter
/// restarts it; otherwise the previous chapter (which is -1 — nothing to
/// seek to — when already in the first chapter).
int prevChapter(List<Chapter> chapters, int positionMs) {
  final current = chapterAt(chapters, positionMs);
  if (current < 0) return -1;
  if (positionMs - chapters[current].startMs > prevChapterRestartThresholdMs) {
    return current;
  }
  return current - 1;
}
