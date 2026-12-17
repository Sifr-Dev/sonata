/// Offline-first lyrics sources: embedded tags (ID3v2 USLT / FLAC
/// Vorbis LYRICS) via the native `sonata/tags` channel, plus sibling
/// `.lrc` sidecar files next to the audio file. Both are pure helpers
/// plus thin IO wrappers so the resolution rules stay unit-testable.
library;

import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/services.dart';

import '../domain/track.dart';

/// Embedded/sidecar lyrics read for one track.
class EmbeddedTags {
  const EmbeddedTags({this.lyrics, this.sidecarLyrics});

  /// Embedded USLT / Vorbis LYRICS text (timed or plain), if any.
  final String? lyrics;

  /// Text of a sibling `.lrc` file resolved natively, if any.
  final String? sidecarLyrics;
}

/// Reader for embedded tags + native sidecar (injectable for tests).
abstract class EmbeddedTagsReader {
  Future<EmbeddedTags?> read(Track track);
}

/// Cleans raw lyrics text from tags/sidecars: strips BOM/NUL padding
/// and surrounding whitespace; blank counts as absent.
String? cleanEmbeddedLyrics(Object? raw) {
  if (raw is! String) return null;
  final cleaned = raw.replaceAll('\uFEFF', '').replaceAll('\u0000', '').trim();
  return cleaned.isEmpty ? null : cleaned;
}

/// Candidate sidecar paths for an audio file: replace the extension
/// with `.lrc` (lower and upper case), then `<path>.lrc`. Pure.
List<String> sidecarLrcCandidates(String audioPath) {
  final trimmed = audioPath.trim();
  if (trimmed.isEmpty) return const [];
  final slash = trimmed.lastIndexOf('/');
  final backslash = trimmed.lastIndexOf('\\');
  final sep = slash > backslash ? slash : backslash;
  final dot = trimmed.lastIndexOf('.');
  final out = <String>[];
  if (dot > sep) {
    final base = trimmed.substring(0, dot);
    out
      ..add('$base.lrc')
      ..add('$base.LRC');
  }
  out.add('$trimmed.lrc');
  return out;
}

/// Reads the first readable, non-empty sidecar `.lrc` for [audioPath]
/// via dart:io (works where the process can read the audio's folder;
/// returns null on any error).
Future<String?> readSidecarLrcFromPath(String audioPath) async {
  for (final candidate in sidecarLrcCandidates(audioPath)) {
    try {
      final file = File(candidate);
      if (!await file.exists()) continue;
      if (await file.length() > 2 * 1024 * 1024) continue;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) continue;
      final text = cleanEmbeddedLyrics(_decodeText(bytes));
      if (text != null) return text;
    } catch (_) {
      // Unreadable candidate: try the next one.
    }
  }
  return null;
}

String _decodeText(List<int> bytes) {
  // Strip a UTF-8 BOM if present, then decode leniently.
  final start =
      bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? 3
      : 0;
  return utf8.decode(bytes.sublist(start), allowMalformed: true);
}

/// [EmbeddedTagsReader] backed by the native `sonata/tags` channel
/// (`readTags`). Returns null off-platform / on any failure.
class MethodChannelEmbeddedTagsReader implements EmbeddedTagsReader {
  const MethodChannelEmbeddedTagsReader([
    this._channel = const MethodChannel('sonata/tags'),
  ]);

  final MethodChannel _channel;

  @override
  Future<EmbeddedTags?> read(Track track) async {
    // Only device files carry embedded tags/sidecars.
    if (track.id.startsWith('youtube:') ||
        track.id.startsWith('server:') ||
        track.id.startsWith('radio:') ||
        track.id.startsWith('archive:')) {
      return null;
    }
    try {
      final map = await _channel.invokeMapMethod<Object?, Object?>(
        'readTags',
        <String, Object?>{
          'uri': track.id,
          'id': track.id,
          if (track.path.isNotEmpty) 'path': track.path,
        },
      );
      if (map == null) return null;
      return EmbeddedTags(
        lyrics: cleanEmbeddedLyrics(map['lyrics']),
        sidecarLyrics: cleanEmbeddedLyrics(map['sidecarLyrics']),
      );
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
