/// Word-timed lyrics model and the enhanced-LRC parser (pure Dart).
///
/// This is the domain vocabulary for synced lyrics: [SyncedLine] rows with
/// optional per-word timings ([LyricWord]), an optional translation /
/// romanization paired onto the line, duet-voice and backing-vocal marks,
/// and untimed header/plain rows. [parseEnhancedLrc] turns a raw LRCLIB
/// body (enhanced LRC, standard LRC, or plain text) into these rows; it
/// never throws on malformed input, it just keeps what it can parse.
///
/// Kept Flutter-free so the UI (karaoke view), the LRCLIB client
/// (`lib/data/lyrics_client.dart`) and tests share one parser.
library;

/// Sentinel [SyncedLine.startMs] for rows that carry no timestamp of
/// their own (headers such as `[ti:...]` and plain-text lines).
const int untimedMs = -1;

final RegExp _leadStamp = RegExp(r'^\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final RegExp _wordStamp = RegExp(r'<(\d+):(\d{1,2})(?:[.:](\d{1,3}))?>');
final RegExp _voicePrefix = RegExp(r'^[vV]([12])\s*:\s*');
final RegExp _bracketTag = RegExp(
  r'^\[(bg|tr|ro)\s*:?\s*\]',
  caseSensitive: false,
);

int _digits(String? s) => s == null || s.isEmpty ? 0 : (int.tryParse(s) ?? 0);

/// `[mm:ss.xx]` → milliseconds. The fraction is right-padded to
/// milliseconds, so `.5` is 500 ms and `.12` is 120 ms.
int _stampToMs(String minutes, String seconds, String? fraction) =>
    _digits(minutes) * 60000 +
    _digits(seconds) * 1000 +
    _digits((fraction ?? '').padRight(3, '0'));

/// One word (or syllable) of a synced line.
class LyricWord {
  const LyricWord(this.text, this.startMs, {this.endMs});

  /// Word text, including any trailing space, so the words of a line
  /// concatenate back to the line text verbatim.
  final String text;

  /// Absolute offset from the start of the track, in milliseconds.
  final int startMs;

  /// Absolute end offset when the format carries one, or the next word's
  /// start (enhanced LRC). Null on the final word: it lasts until the
  /// line scrolls away.
  final int? endMs;

  /// [endMs] − [startMs], or 0 when the end is unknown.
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
      'LyricWord("$text", $startMs${endMs == null ? '' : '..$endMs'})';
}

const Object _unset = Object();

/// One lyric line: plain, word-timed, a translation pair, or an untimed
/// header row.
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

  /// Absolute start offset in milliseconds, or [untimedMs] for [untimed]
  /// rows.
  final int startMs;

  /// Visible line text with word tags and format prefixes removed.
  final String text;

  /// Word timings; empty when the line is only line-timed.
  final List<LyricWord> words;

  /// Translated text paired with this line, when the body carries one
  /// (a `[tr:]` row, or a duplicate-timestamp row — see
  /// [parseEnhancedLrc]).
  final String? translation;

  /// Romanized text paired with this line (a `[ro:]` row).
  final String? romanization;

  /// 1 or 2 for duet lines carrying a `v1:`/`v2:` prefix.
  final int? voice;

  /// Backing-vocal line (`[bg:]`).
  final bool background;

  /// Header or plain line with no timestamp of its own.
  final bool untimed;

  bool get hasWords => words.isNotEmpty;

  Duration get start => Duration(milliseconds: startMs < 0 ? 0 : startMs);

  /// End of the last word when known, else null.
  int? get endMs => words.isEmpty ? null : words.last.endMs;

  /// The word sounding at [position], or null outside the word timings.
  /// A word without [LyricWord.endMs] lasts until the next word starts;
  /// the final word lasts until the line scrolls away.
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
    Object? translation = _unset,
    Object? romanization = _unset,
    Object? voice = _unset,
    bool? background,
    bool? untimed,
  }) => SyncedLine(
    startMs ?? this.startMs,
    text ?? this.text,
    words: words ?? this.words,
    translation: identical(translation, _unset)
        ? this.translation
        : translation as String?,
    romanization: identical(romanization, _unset)
        ? this.romanization
        : romanization as String?,
    voice: identical(voice, _unset) ? this.voice : voice as int?,
    background: background ?? this.background,
    untimed: untimed ?? this.untimed,
  );

  @override
  bool operator ==(Object other) {
    if (other is! SyncedLine) return false;
    if (startMs != other.startMs ||
        text != other.text ||
        translation != other.translation ||
        romanization != other.romanization ||
        voice != other.voice ||
        background != other.background ||
        untimed != other.untimed ||
        words.length != other.words.length) {
      return false;
    }
    for (var i = 0; i < words.length; i++) {
      if (words[i] != other.words[i]) return false;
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
      'SyncedLine($startMs, "$text"'
      '${untimed ? ', untimed' : ''}'
      '${words.isEmpty ? '' : ', ${words.length} words'}'
      '${voice == null ? '' : ', v$voice'}'
      '${background ? ', bg' : ''}'
      '${translation == null ? '' : ', tr: "$translation"'})';
}

/// Removes `<mm:ss.xx>` word tags, leaving words and line timestamps.
/// Only timestamp-shaped tags are stripped so prose containing angle
/// brackets survives intact.
String stripWordTags(String line) => line.replaceAll(_wordStamp, '');

/// Plain-text rendering of parsed [lines]: one line's text per row,
/// tags already gone. Untimed rows are included in source order.
String plainTextOf(List<SyncedLine> lines) =>
    lines.map((l) => l.text).join('\n');

/// Index of the active line at [positionMs]: the last timed line whose
/// start is at or before the position, or -1 before the first line.
/// Untimed rows never become active but keep their list positions, so
/// the returned index addresses [lines] directly.
int activeLyricIndex(List<SyncedLine> lines, int positionMs) {
  var active = -1;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.untimed || line.startMs < 0) continue;
    if (line.startMs <= positionMs) active = i;
  }
  return active;
}

/// A parsed row before assembly.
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

/// Parses words out of a line body that may carry `<mm:ss.xx>` tags.
/// Each tag times the text that follows it; each word ends where the
/// next word starts (the last word's end stays null).
List<LyricWord> _wordsIn(String body, int lineStartMs) {
  final matches = _wordStamp.allMatches(body).toList();
  if (matches.isEmpty) return const [];

  final segments = <({int ms, String text})>[];
  final lead = body.substring(0, matches.first.start);
  if (lead.trim().isNotEmpty) segments.add((ms: lineStartMs, text: lead));
  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final end = i + 1 < matches.length ? matches[i + 1].start : body.length;
    final text = body.substring(m.end, end);
    if (text.trim().isNotEmpty) {
      segments.add((ms: _stampToMs(m[1]!, m[2]!, m[3]), text: text));
    }
  }
  return [
    for (var i = 0; i < segments.length; i++)
      LyricWord(
        segments[i].text,
        segments[i].ms,
        endMs: i + 1 < segments.length ? segments[i + 1].ms : null,
      ),
  ];
}

/// Merges translation/romanization slots into the previous timed line,
/// then stable-sorts the timed lines chronologically while untimed
/// rows keep their source slots.
List<SyncedLine> _assemble(List<_Slot> slots) {
  final kept = <_Slot>[];
  for (final slot in slots) {
    if (kept.isNotEmpty) {
      final prev = kept.last;
      final prevTimed = prev.ms != null && !prev.line.untimed;
      if (prevTimed) {
        if (slot.translationOfPrev && prev.line.translation == null) {
          prev.line = prev.line.copyWith(translation: slot.line.text);
          continue;
        }
        if (slot.romanizationOfPrev && prev.line.romanization == null) {
          prev.line = prev.line.copyWith(romanization: slot.line.text);
          continue;
        }
        // The common enhanced-LRC export shape: the translation repeats
        // the original's timestamp on the very next row, with no word
        // tags, voice or background marks of its own.
        if (!slot.translationOfPrev &&
            !slot.romanizationOfPrev &&
            slot.ms != null &&
            slot.ms == prev.ms &&
            prev.line.translation == null &&
            !slot.line.hasWords &&
            slot.line.voice == null &&
            !slot.line.background) {
          prev.line = prev.line.copyWith(translation: slot.line.text);
          continue;
        }
      }
    }
    kept.add(slot);
  }

  // Stable chronological order for the timed subsequence.
  final timedSlots = [
    for (final s in kept)
      if (s.ms != null) s,
  ];
  final order = [for (var i = 0; i < timedSlots.length; i++) i]
    ..sort((a, b) {
      final byTime = timedSlots[a].ms!.compareTo(timedSlots[b].ms!);
      return byTime != 0 ? byTime : a.compareTo(b);
    });
  final sortedTimed = [for (final i in order) timedSlots[i].line];
  var next = 0;
  return [
    for (final slot in kept) slot.ms == null ? slot.line : sortedTimed[next++],
  ];
}

/// Parses an enhanced-LRC body into synced lines.
///
/// Handled, in order per row:
/// * `[mm:ss.xx]` line timestamps — several stamps on one row yield one
///   entry per stamp (standard LRC "repeat this line" semantics);
/// * `<mm:ss.xx>word` word tags inside the row;
/// * `[bg:]` backing-vocal rows; `v1:`/`v2:` duet prefixes (before or
///   after the timestamps);
/// * `[tr:]` / `[ro:]` rows attach to the previous timed line as its
///   translation / romanization, whatever timestamp the tag row
///   carries;
/// * an unmarked row repeating the previous timed row's timestamp
///   attaches as its translation (see [_assemble]).
///
/// Rows without a timestamp (`[ti:...]`, `[offset:...]`, plain prose)
/// are kept in source order as untimed rows. Timed rows come back
/// sorted by start time. Malformed input never throws.
List<SyncedLine> parseEnhancedLrc(String body) {
  final slots = <_Slot>[];
  for (final raw in body.split('\n')) {
    var line = raw.replaceAll('\r', '').trim();
    if (line.isEmpty) continue;

    int? voice;
    final leadingVoice = _voicePrefix.firstMatch(line);
    if (leadingVoice != null) {
      voice = int.tryParse(leadingVoice[1]!);
      line = line.substring(leadingVoice.end).trimLeft();
    }

    final stamps = <int>[];
    while (true) {
      final m = _leadStamp.firstMatch(line);
      if (m == null) break;
      stamps.add(_stampToMs(m[1]!, m[2]!, m[3]));
      line = line.substring(m.end).trimLeft();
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
      final spoken = _voicePrefix.firstMatch(line);
      if (spoken != null) {
        voice = int.tryParse(spoken[1]!);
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

    final words = _wordsIn(line, stamps.first);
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
  return _assemble(slots);
}
