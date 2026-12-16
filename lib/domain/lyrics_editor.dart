/// Lyrics editor document model (Super-Namida Wave 1, modeled on
/// Namida's lyrics editor blueprint): pure operations over
/// [SyncedLine]s, LRC serialization round-tripping through
/// `parseEnhancedLrc`, a capped undo/redo history, word-timing
/// helpers, and per-track draft persistence shapes.
library;

import 'dart:convert';

import 'lyrics.dart';

/// `[mm:ss.xx]` stamp for [ms] (centisecond precision).
String lrcStamp(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final minutes = clamped ~/ 60000;
  final seconds = (clamped ~/ 1000) % 60;
  final centis = (clamped % 1000) ~/ 10;
  String two(int v) => v.toString().padLeft(2, '0');
  return '[${two(minutes)}:${two(seconds)}.${two(centis)}]';
}

/// `<mm:ss.xx>` word stamp for [ms].
String _wordStamp(int ms) =>
    lrcStamp(ms).replaceAll('[', '<').replaceAll(']', '>');

/// Serializes [lines] to an LRC body: timed lines get stamps,
/// word-timed lines get enhanced `<stamp>word` segments, untimed
/// rows pass through as plain text. Voice/background prefixes and
/// translation/romanization rows are preserved.
String serializeLrc(List<SyncedLine> lines) {
  final out = StringBuffer();
  String voicePrefix(SyncedLine l) => l.voice != null ? 'v${l.voice}: ' : '';
  for (final line in lines) {
    if (line.untimed) {
      if (line.text.trim().isNotEmpty) out.writeln(line.text);
      continue;
    }
    final stamp = lrcStamp(line.startMs);
    final String body;
    if (line.words.isNotEmpty) {
      final buf = StringBuffer();
      for (final w in line.words) {
        buf.write(_wordStamp(w.startMs));
        buf.write(w.text);
      }
      body = buf.toString();
    } else {
      body = line.text;
    }
    final prefix = line.background ? '[bg:]' : voicePrefix(line);
    out.writeln('$stamp$prefix$body');
    if (line.translation != null && line.translation!.trim().isNotEmpty) {
      out.writeln('$stamp${line.translation}');
    }
    if (line.romanization != null && line.romanization!.trim().isNotEmpty) {
      out.writeln('$stamp[ro:]${line.romanization}');
    }
  }
  return out.toString().trim();
}

/// Replaces line [index]'s text (word timings are dropped: they no
/// longer match the words). Out-of-range returns the input copy.
List<SyncedLine> setLineText(List<SyncedLine> lines, int index, String text) {
  if (index < 0 || index >= lines.length) return [...lines];
  final out = [...lines];
  final old = out[index];
  out[index] = SyncedLine(
    old.startMs,
    text,
    translation: old.translation,
    romanization: old.romanization,
    voice: old.voice,
    background: old.background,
    untimed: old.untimed,
  );
  return out;
}

/// Sets line [index]'s start (clamped ≥ 0).
List<SyncedLine> setLineStart(List<SyncedLine> lines, int index, int ms) {
  if (index < 0 || index >= lines.length) return [...lines];
  final out = [...lines];
  final old = out[index];
  out[index] = SyncedLine(
    ms < 0 ? 0 : ms,
    old.text,
    words: _shiftWords(old.words, 0),
    translation: old.translation,
    romanization: old.romanization,
    voice: old.voice,
    background: old.background,
    untimed: old.untimed,
  );
  return out;
}

/// Shifts line [index] by [deltaMs] (clamped ≥ 0); word timings
/// shift by the same effective delta.
List<SyncedLine> nudgeLine(List<SyncedLine> lines, int index, int deltaMs) {
  if (index < 0 || index >= lines.length) return [...lines];
  final old = lines[index];
  final nextStart = old.startMs + deltaMs < 0 ? 0 : old.startMs + deltaMs;
  final applied = nextStart - old.startMs;
  final out = [...lines];
  out[index] = SyncedLine(
    nextStart,
    old.text,
    words: _shiftWords(old.words, applied),
    translation: old.translation,
    romanization: old.romanization,
    voice: old.voice,
    background: old.background,
    untimed: old.untimed,
  );
  return out;
}

List<LyricWord> _shiftWords(List<LyricWord> words, int deltaMs) {
  if (words.isEmpty || deltaMs == 0) return words;
  int shift(int v) => v + deltaMs < 0 ? 0 : v + deltaMs;
  return [
    for (final w in words)
      LyricWord(
        w.text,
        shift(w.startMs),
        endMs: w.endMs == null ? null : shift(w.endMs!),
      ),
  ];
}

/// Inserts an empty timed line after [index] (-1 = at the start).
List<SyncedLine> insertLineAfter(
  List<SyncedLine> lines,
  int index,
  int startMs,
) {
  final out = [...lines];
  final at = (index + 1).clamp(0, out.length);
  out.insert(at, SyncedLine(startMs < 0 ? 0 : startMs, ''));
  return out;
}

/// Removes line [index] (out-of-range returns a copy).
List<SyncedLine> deleteLine(List<SyncedLine> lines, int index) {
  if (index < 0 || index >= lines.length) return [...lines];
  final out = [...lines]..removeAt(index);
  return out;
}

/// Splits [line]'s text into words distributed evenly across
/// [line.startMs, endMs). Returns the line with word timings.
SyncedLine splitWordsEvenly(SyncedLine line, int endMs) {
  final tokens = line.text
      .split(RegExp(r'\s+'))
      .where((s) => s.isNotEmpty)
      .toList();
  if (tokens.isEmpty) {
    return SyncedLine(
      line.startMs,
      line.text,
      translation: line.translation,
      romanization: line.romanization,
      voice: line.voice,
      background: line.background,
      untimed: line.untimed,
    );
  }
  final span = (endMs - line.startMs).clamp(0, 1 << 62);
  final words = <LyricWord>[];
  // Preserve trailing spaces between words like the parser does:
  // each word carries its following space except the last.
  for (var i = 0; i < tokens.length; i++) {
    final start = line.startMs + (span * i ~/ tokens.length);
    final end = i + 1 < tokens.length
        ? line.startMs + (span * (i + 1) ~/ tokens.length)
        : null;
    final text = i + 1 < tokens.length ? '${tokens[i]} ' : tokens[i];
    words.add(LyricWord(text, start, endMs: end));
  }
  return SyncedLine(
    line.startMs,
    line.text,
    words: words,
    translation: line.translation,
    romanization: line.romanization,
    voice: line.voice,
    background: line.background,
    untimed: line.untimed,
  );
}

/// Sets word [wordIndex]'s start to [ms] (clamped ≥ line start);
/// the previous word's end follows it.
List<SyncedLine> setWordStart(
  List<SyncedLine> lines,
  int lineIndex,
  int wordIndex,
  int ms,
) {
  if (lineIndex < 0 || lineIndex >= lines.length) return [...lines];
  final line = lines[lineIndex];
  if (wordIndex < 0 || wordIndex >= line.words.length) return [...lines];
  final start = ms < line.startMs ? line.startMs : ms;
  final words = [...line.words];
  final target = words[wordIndex];
  words[wordIndex] = LyricWord(target.text, start, endMs: target.endMs);
  if (wordIndex > 0) {
    final prev = words[wordIndex - 1];
    words[wordIndex - 1] = LyricWord(prev.text, prev.startMs, endMs: start);
  }
  final out = [...lines];
  out[lineIndex] = SyncedLine(
    line.startMs,
    line.text,
    words: words,
    translation: line.translation,
    romanization: line.romanization,
    voice: line.voice,
    background: line.background,
    untimed: line.untimed,
  );
  return out;
}

/// Capped undo/redo history over document snapshots.
class LyricsEditHistory {
  LyricsEditHistory(List<SyncedLine> initial, {this.cap = 200})
    : _current = List<SyncedLine>.unmodifiable(initial);

  final int cap;
  List<SyncedLine> _current;
  final List<List<SyncedLine>> _undo = [];
  final List<List<SyncedLine>> _redo = [];

  List<SyncedLine> get current => _current;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void commit(List<SyncedLine> next) {
    if (identical(next, _current)) return;
    _undo.add(_current);
    if (_undo.length > cap) _undo.removeAt(0);
    _redo.clear();
    _current = List<SyncedLine>.unmodifiable(next);
  }

  List<SyncedLine>? undo() {
    if (_undo.isEmpty) return null;
    _redo.add(_current);
    _current = _undo.removeLast();
    return _current;
  }

  List<SyncedLine>? redo() {
    if (_redo.isEmpty) return null;
    _undo.add(_current);
    _current = _redo.removeLast();
    return _current;
  }
}

/// Prefs key for a track's editor draft.
String lyricsDraftKey(String trackId) => 'lyrics.draft.v1.$trackId';

/// Encodes a draft payload for [trackId] at [savedAtMs].
Map<String, Object?> lyricsDraftToJson({
  required String trackId,
  required int savedAtMs,
  required String body,
}) => {'trackId': trackId, 'savedAtMs': savedAtMs, 'body': body};

/// Decodes a draft payload; null when malformed or for another track.
({String trackId, int savedAtMs, String body})? lyricsDraftFromJson(
  Object? payload,
) {
  if (payload is! Map) return null;
  final trackId = payload['trackId'];
  final body = payload['body'];
  final saved = payload['savedAtMs'];
  if (trackId is! String || body is! String || saved is! num) return null;
  return (trackId: trackId, savedAtMs: saved.toInt(), body: body);
}

/// JSON string form of a draft (what prefs storage holds).
String encodeLyricsDraft({
  required String trackId,
  required int savedAtMs,
  required String body,
}) => jsonEncode(
  lyricsDraftToJson(trackId: trackId, savedAtMs: savedAtMs, body: body),
);

/// Decodes [encodeLyricsDraft] output; null when malformed.
({String trackId, int savedAtMs, String body})? decodeLyricsDraft(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    return lyricsDraftFromJson(jsonDecode(raw));
  } catch (_) {
    return null;
  }
}
