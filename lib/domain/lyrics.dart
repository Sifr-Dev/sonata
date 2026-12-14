/// Word-timed lyrics: an immutable model plus parsers for the enhanced-LRC
/// and Kugou (`.krc`) formats.
///
/// Pure Dart (`dart:core` only) so the model is unit-testable without Flutter
/// and can be consumed by the legacy `verse.dart` path through
/// [plainTextOf].
library;

/// Sentinel [SyncedLine.startMs] for header/plain rows without a timestamp.
const int untimedMs = -1;

/// A single word (or syllable) of a synced line.
class LyricWord {
  const LyricWord(this.text, this.startMs, {this.endMs});

  /// Authored text including trailing spaces, so [text]s concatenate to the
  /// line text verbatim.
  final String text;

  /// Absolute offset from the start of the track, in milliseconds.
  final int startMs;

  /// Absolute end offset in milliseconds when the format carries one (Kugou
  /// word durations, or the next word's start in enhanced LRC). Null means
  /// "until the next word or the end of the line".
  final int? endMs;

  /// [endMs] minus [startMs], or 0 when the end is unknown.
  int get durationMs => endMs == null ? 0 : endMs! - startMs;

  @override
  bool operator ==(Object other) =>
      other is LyricWord &&
      other.text == text &&
      other.startMs == startMs &&
      other.endMs == endMs;

  @override
  int get hashCode => Object.hash(text, startMs, endMs);

  @override
  String toString() =>
      'LyricWord($text, $startMs${endMs == null ? '' : '..$endMs'})';
}

/// One lyric line: plain, word-timed, or an untimed header.
class SyncedLine {
  SyncedLine(
    this.startMs,
    this.text, {
    List<LyricWord> words = const [],
    this.translation,
    this.romanization,
    this.voice,
    this.background = false,
    this.untimed = false,
  }) : words = List<LyricWord>.unmodifiable(words);

  /// Absolute start offset in milliseconds, or [untimedMs] for [untimed] rows.
  final int startMs;

  /// Visible line text with word tags and format prefixes removed.
  final String text;

  /// Word timings; empty when the line is only line-timed.
  final List<LyricWord> words;

  /// Translated line, when the file pairs one with the original.
  final String? translation;

  /// Romanized line, when the file pairs one with the original.
  final String? romanization;

  /// 1 or 2 for duet lines carrying a `v1:`/`v2:` prefix.
  final int? voice;

  /// `[bg:]` backing-vocal line.
  final bool background;

  /// Header (`[ti:…]`) or plain line with no timestamp of its own.
  final bool untimed;

  bool get hasWords => words.isNotEmpty;

  Duration get start => Duration(milliseconds: startMs < 0 ? 0 : startMs);

  /// End of the last word when known, else null.
  int? get endMs => words.isEmpty ? null : words.last.endMs;

  /// The word playing at [position], or null outside the line's word timings.
  ///
  /// A word with no [LyricWord.endMs] lasts until the next word starts; the
  /// final word of a line lasts until the line scrolls away.
  LyricWord? wordAt(Duration position) {
    final ms = position.inMilliseconds;
    LyricWord? hit;
    for (var i = 0; i < words.length; i++) {
      final word = words[i];
      if (word.startMs > ms) break;
      final end =
          word.endMs ?? (i + 1 < words.length ? words[i + 1].startMs : null);
      if (end == null || ms < end) hit = word;
    }
    return hit;
  }

  SyncedLine copyWith({
    int? startMs,
    String? text,
    List<LyricWord>? words,
    String? translation,
    String? romanization,
    int? voice,
    bool? background,
    bool? untimed,
  }) => SyncedLine(
    startMs ?? this.startMs,
    text ?? this.text,
    words: words ?? this.words,
    translation: translation ?? this.translation,
    romanization: romanization ?? this.romanization,
    voice: voice ?? this.voice,
    background: background ?? this.background,
    untimed: untimed ?? this.untimed,
  );

  @override
  bool operator ==(Object other) {
    if (other is! SyncedLine) return false;
    if (other.startMs != startMs ||
        other.text != text ||
        other.translation != translation ||
        other.romanization != romanization ||
        other.voice != voice ||
        other.background != background ||
        other.untimed != untimed ||
        other.words.length != words.length) {
      return false;
    }
    for (var i = 0; i < words.length; i++) {
      if (other.words[i] != words[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    startMs,
    text,
    translation,
    romanization,
    voice,
    background,
    untimed,
    Object.hashAll(words),
  );

  @override
  String toString() =>
      'SyncedLine($startMs, ${untimed ? 'untimed, ' : ''}$text'
      '${words.isEmpty ? '' : ', ${words.length} words'}'
      '${voice == null ? '' : ', v$voice'}'
      '${background ? ', bg' : ''}'
      '${translation == null ? '' : ', tr: $translation'})';
}

/// `[mm:ss.xx]` as understood by `verse.dart` (hundredths, `:` or `.`).
final RegExp _leadStamp = RegExp(r'^\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]');
final RegExp _wordStamp = RegExp(r'<(\d+):(\d{2})(?:[.:](\d{1,3}))?>');
final RegExp _voice = RegExp(r'^[vV]([12])\s*:\s*');

/// `[bg:]`, `[tr:]`, `[ro:]` (colon optional, case-insensitive).
final RegExp _bracketTag = RegExp(
  r'^\[(bg|tr|ro)\s*:?\s*\]',
  caseSensitive: false,
);

/// Kugou line header `[startMs,durationMs]`.
final RegExp _krcLine = RegExp(r'^\[(\d+),(\d+)\]');

/// Kugou word `<offsetMs,durationMs,0>`.
final RegExp _krcWord = RegExp(r'<(\d+),(\d+)(?:,\d+)?>');

int _int(String? digits) =>
    digits == null || digits.isEmpty ? 0 : (int.tryParse(digits) ?? 0);

/// Mirrors `parseLyrics` in `verse.dart`: `.5` is 500 ms, `.12` is 120 ms.
int _stampMs(String minutes, String seconds, String? fraction) =>
    60000 * _int(minutes) +
    1000 * _int(seconds) +
    _int((fraction ?? '').padRight(3, '0'));

String _two(int value) => value.toString().padLeft(2, '0');

String _stamp(int ms) {
  final minutes = ms ~/ 60000;
  final seconds = (ms ~/ 1000) % 60;
  final centis = (ms % 1000) ~/ 10;
  return '[${_two(minutes)}:${_two(seconds)}.${_two(centis)}]';
}

/// Removes `<mm:ss.xx>` word tags, leaving the words and line timestamps.
///
/// Only timestamp-shaped tags are stripped so prose containing angle brackets
/// survives intact.
String stripWordTags(String line) => line.replaceAll(_wordStamp, '');

/// A parsed row before assembly: a timed line, an untimed line, or a line that
/// is meant to merge into the previous timed line.
class _Slot {
  _Slot(
    this.ms,
    this.line, {
    this.translationOfPrev = false,
    this.romanizationOfPrev = false,
  });

  final int? ms;
  SyncedLine line;
  final bool translationOfPrev;
  final bool romanizationOfPrev;
}

/// Merges translation/romanization rows into their original line, then sorts
/// timed rows chronologically while untimed rows keep their source slots.
List<SyncedLine> _assemble(
  List<_Slot> slots, {
  bool mergeDuplicateTimestamps = false,
}) {
  final kept = <_Slot>[];
  for (final slot in slots) {
    if (kept.isEmpty) {
      kept.add(slot);
      continue;
    }
    final prev = kept.last;
    final timedPrev = prev.ms != null && !prev.line.untimed;
    if (timedPrev) {
      if (slot.translationOfPrev) {
        if (prev.line.translation == null) {
          prev.line = prev.line.copyWith(translation: slot.line.text);
          continue;
        }
      } else if (slot.romanizationOfPrev) {
        if (prev.line.romanization == null) {
          prev.line = prev.line.copyWith(romanization: slot.line.text);
          continue;
        }
      } else if (mergeDuplicateTimestamps &&
          slot.ms == prev.ms &&
          prev.line.translation == null &&
          !slot.line.hasWords &&
          slot.line.voice == null &&
          !slot.line.background) {
        prev.line = prev.line.copyWith(translation: slot.line.text);
        continue;
      }
    }
    kept.add(slot);
  }

  final timed = [
    for (final slot in kept)
      if (slot.ms != null) slot,
  ];
  // Stable chronological order: equal timestamps keep source order.
  final order = [for (var i = 0; i < timed.length; i++) i];
  order.sort((a, b) {
    final byTime = timed[a].ms!.compareTo(timed[b].ms!);
    return byTime != 0 ? byTime : a.compareTo(b);
  });
  final queue = [for (final i in order) timed[i].line];
  var next = 0;
  return [for (final slot in kept) slot.ms == null ? slot.line : queue[next++]];
}

/// Parses enhanced LRC.
///
/// Handled forms, in this order:
///  * `[mm:ss.xx]` line timestamps; a line with several stamps yields one entry
///    per stamp (standard LRC "repeat this line" semantics);
///  * `<mm:ss.xx>word` word tags inside a line — each tag times the text that
///    follows it, and each word ends where the next word starts;
///  * `[bg:]` marks a backing-vocal line;
///  * `v1:`/`v2:` after the timestamp (or before it) marks a duet voice;
///  * `[tr:]` / `[ro:]` attach the line to the previous timed line as its
///    translation / romanization, whatever timestamp the tag line carries;
///  * an unmarked line that repeats the previous timed line's timestamp and
///    follows it immediately is attached as that line's translation (the common
///    enhanced-LRC export shape), provided it has no word tags of its own.
///
/// Lines without a timestamp (`[ti:…]`, `[offset:…]`, plain prose) are kept in
/// source order as [SyncedLine.untimed] rows with `startMs == -1`. Timed rows
/// are returned sorted by start time. Malformed input never throws.
List<SyncedLine> parseEnhancedLrc(String body) {
  final slots = <_Slot>[];
  for (final raw in body.split('\n')) {
    var line = raw.replaceAll('\r', '').trim();
    if (line.isEmpty) continue;

    int? voice;
    final leadingVoice = _voice.firstMatch(line);
    if (leadingVoice != null) {
      voice = _int(leadingVoice[1]);
      line = line.substring(leadingVoice.end).trimLeft();
    }

    final stamps = <int>[];
    while (true) {
      final match = _leadStamp.firstMatch(line);
      if (match == null) break;
      stamps.add(_stampMs(match[1]!, match[2]!, match[3]));
      line = line.substring(match.end).trimLeft();
    }

    var background = false;
    var translationOfPrev = false;
    var romanizationOfPrev = false;
    while (true) {
      final tag = _bracketTag.firstMatch(line);
      if (tag != null) {
        switch (tag[1]!.toLowerCase()) {
          case 'bg':
            background = true;
          case 'tr':
            translationOfPrev = true;
          case 'ro':
            romanizationOfPrev = true;
        }
        line = line.substring(tag.end).trimLeft();
        continue;
      }
      final spoken = _voice.firstMatch(line);
      if (spoken != null) {
        voice = _int(spoken[1]);
        line = line.substring(spoken.end).trimLeft();
        continue;
      }
      break;
    }

    final text = stripWordTags(line).trim();
    if (text.isEmpty) continue;

    if (stamps.isEmpty) {
      slots.add(
        _Slot(
          null,
          SyncedLine(
            untimedMs,
            text,
            voice: voice,
            background: background,
            untimed: true,
          ),
        ),
      );
      continue;
    }
    final words = _enhancedWords(line, stamps.first);
    for (final ms in stamps) {
      slots.add(
        _Slot(
          ms,
          SyncedLine(
            ms,
            text,
            words: words,
            voice: voice,
            background: background,
          ),
          translationOfPrev: translationOfPrev,
          romanizationOfPrev: romanizationOfPrev,
        ),
      );
    }
  }
  return _assemble(slots, mergeDuplicateTimestamps: true);
}

List<LyricWord> _enhancedWords(String line, int lineStartMs) {
  final matches = _wordStamp.allMatches(line).toList();
  if (matches.isEmpty) return const [];

  final segments = <({int ms, String text})>[];
  final lead = line.substring(0, matches.first.start);
  if (lead.trim().isNotEmpty) segments.add((ms: lineStartMs, text: lead));
  for (var i = 0; i < matches.length; i++) {
    final match = matches[i];
    final end = i + 1 < matches.length ? matches[i + 1].start : line.length;
    segments.add((
      ms: _stampMs(match[1]!, match[2]!, match[3]),
      text: line.substring(match.end, end),
    ));
  }

  final words = <LyricWord>[];
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    if (segment.text.trim().isEmpty) continue;
    final next = i + 1 < segments.length ? segments[i + 1].ms : null;
    words.add(
      LyricWord(
        segment.text,
        segment.ms,
        endMs: next != null && next > segment.ms ? next : null,
      ),
    );
  }
  return words;
}

/// Parses Kugou `.krc` (already decrypted — the XOR/hex envelope is out of
/// scope here).
///
/// Grammar: a timed line is `[startMs,durationMs]` followed by repeated
/// `<offsetMs,durationMs,0>text` segments. Offsets are relative to the line
/// start, as in the published `krc` lyric format; word end times are therefore
/// `startMs + offsetMs + durationMs`. Text before the first segment is timed
/// at the line start. Anything without a `[start,duration]` header (`[ti:…]`,
/// `[offset:…]`, `[language:…]`, prose) is preserved as an untimed row.
List<SyncedLine> parseKugou(String body) {
  final slots = <_Slot>[];
  for (final raw in body.split('\n')) {
    var line = raw.replaceAll('\r', '').trim();
    if (line.isEmpty) continue;

    final header = _krcLine.firstMatch(line);
    if (header == null) {
      slots.add(_Slot(null, SyncedLine(untimedMs, line, untimed: true)));
      continue;
    }
    final startMs = _int(header[1]);
    line = line.substring(header.end);

    final text = line.replaceAll(_krcWord, '').trim();
    final words = _kugouWords(line, startMs);
    if (text.isEmpty && words.isEmpty) continue;
    slots.add(_Slot(startMs, SyncedLine(startMs, text, words: words)));
  }
  return _assemble(slots);
}

List<LyricWord> _kugouWords(String line, int lineStartMs) {
  final matches = _krcWord.allMatches(line).toList();
  if (matches.isEmpty) return const [];

  final words = <LyricWord>[];
  final lead = line.substring(0, matches.first.start);
  if (lead.trim().isNotEmpty) {
    final end = lineStartMs + _int(matches.first[1]);
    words.add(
      LyricWord(lead, lineStartMs, endMs: end > lineStartMs ? end : null),
    );
  }
  for (var i = 0; i < matches.length; i++) {
    final match = matches[i];
    final end = i + 1 < matches.length ? matches[i + 1].start : line.length;
    final text = line.substring(match.end, end);
    if (text.isEmpty) continue;
    final start = lineStartMs + _int(match[1]);
    final duration = _int(match[2]);
    words.add(
      LyricWord(text, start, endMs: start + (duration < 0 ? 0 : duration)),
    );
  }
  return words;
}

/// Flattens enhanced LRC into the plain, line-timed text `verse.dart` expects.
///
/// Word tags and `[bg:]`/`v1:`/`v2:` prefixes are removed, `[mm:ss.xx]` stamps
/// are kept (re-emitted as `[mm:ss.cc]`), untimed lines pass through verbatim,
/// and source order is preserved — `parseLyrics` sorts on its own.
String plainTextOf(String enhancedLrcBody) {
  final out = <String>[];
  for (final raw in enhancedLrcBody.split('\n')) {
    var line = raw.replaceAll('\r', '').trim();
    if (line.isEmpty) continue;

    final voice = _voice.firstMatch(line);
    if (voice != null) line = line.substring(voice.end).trimLeft();

    final stamps = <int>[];
    while (true) {
      final match = _leadStamp.firstMatch(line);
      if (match == null) break;
      stamps.add(_stampMs(match[1]!, match[2]!, match[3]));
      line = line.substring(match.end).trimLeft();
    }
    while (true) {
      final tag = _bracketTag.firstMatch(line);
      if (tag != null) {
        line = line.substring(tag.end).trimLeft();
        continue;
      }
      final spoken = _voice.firstMatch(line);
      if (spoken != null) {
        line = line.substring(spoken.end).trimLeft();
        continue;
      }
      break;
    }

    final text = stripWordTags(line).trim();
    if (stamps.isEmpty) {
      out.add(line.trim());
      continue;
    }
    if (text.isEmpty) continue;
    for (final ms in stamps) {
      out.add('${_stamp(ms)}$text');
    }
  }
  return out.join('\n');
}

/// First line at or after [position] (untimed rows are skipped), for the
/// karaoke view. Returns null when the position precedes every line.
SyncedLine? lineAt(List<SyncedLine> lines, Duration position) {
  SyncedLine? hit;
  for (final line in lines) {
    if (line.untimed) continue;
    if (line.startMs > position.inMilliseconds) break;
    hit = line;
  }
  return hit;
}
