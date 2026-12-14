/// Animated album-cover lookup — the local "Flamingo-style" convention.
///
/// A user who wants a motion cover for an album simply drops an `.mp4`
/// next to the music; no database row, settings entry, or rescan is
/// needed. For a *device* track with file directory `D` (the directory
/// containing [Track.path]), album `A`, and [Track.folder] `F`, the
/// candidates in priority order are:
///
/// 1. `D/anim/<sanitized A>.mp4` — the album's animated cover.
/// 2. `D/anim/<sanitized A>.tall.mp4` — portrait cut of the same cover.
/// 3. `F/anim/cover.mp4` — any track in the folder uses this generic
///    cover; it does not depend on the album name, so it is still
///    offered when the album is empty/unknown.
///
/// When the player is in a portrait immersive layout the tall cut is
/// preferred, so [animatedCoverPathFor] swaps candidates 1 and 2 (the
/// pure builder [animatedCoverCandidates] exposes the same ordering).
/// Candidates are de-duplicated (e.g. an album literally named
/// "cover" in the track's own folder would otherwise list
/// `anim/cover.mp4` twice).
///
/// When [Track.path] carries no usable directory (empty, a bare file
/// name, or a `content://` URI), the album candidates fall back to
/// [Track.folder]; when the folder is also empty there are no
/// candidates. Non-device tracks (YouTube/server/radio/archive) have
/// no local files to derive from and always yield no candidates.
///
/// Everything here is pure string building except
/// [animatedCoverPathFor], which stats at most three paths with
/// synchronous `File.existsSync`. That sync I/O is deliberate and safe
/// at the call site: it runs only when the immersive/videoFirst
/// player layouts build for a track change (never per-frame, never
/// during a scan), and three `stat` calls are far cheaper than the
/// artwork decode the same frame already pays for.
library;

import 'dart:io';

import 'track.dart';

/// Maximum length (in runes) of a sanitized album file name.
const int kAnimatedCoverAlbumNameMaxChars = 80;

/// Rune values replaced with `-` by [sanitizeAlbumFileName]: both path
/// separators plus the characters illegal in file names on common
/// filesystems / Android external storage. Control runes (<= 0x1F and
/// 0x7F) are replaced as well; whitespace controls never reach this
/// check because whitespace runs collapse to a space first.
const Set<int> _illegalRunes = <int>{
  0x2F, // /
  0x5C, // backslash
  0x3A, // :
  0x2A, // *
  0x3F, // ?
  0x22, // "
  0x3C, // <
  0x3E, // >
  0x7C, // |
};

/// Directory part of a `/`-separated file [path], or `''` when there is
/// no usable directory (empty path, bare file name, or a URI such as
/// `content://…`, whose "directory" would be nonsense).
String _dirOfFile(String path) {
  final trimmed = path.trim();
  if (trimmed.isEmpty || trimmed.contains('://')) return '';
  final normalized = trimmed.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  if (slash < 0) return '';
  if (slash == 0) return '/';
  return normalized.substring(0, slash);
}

/// [dir] trimmed of surrounding whitespace, backslashes, and trailing
/// slashes (root `/` is kept; `.` means "no directory").
String _cleanDir(String dir) {
  var s = dir.trim().replaceAll('\\', '/');
  while (s.length > 1 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return (s.isEmpty || s == '.') ? '' : s;
}

/// `<dir>/anim/<fileName>`, or `''` when [dir] is empty.
String _animPath(String dir, String fileName) {
  if (dir.isEmpty) return '';
  if (dir == '/') return '/anim/$fileName';
  return '$dir/anim/$fileName';
}

/// Sanitizes an album name into a file-name stem for the animated
/// cover convention:
///
/// * leading/trailing whitespace is trimmed and every whitespace run
///   collapses to a single space;
/// * path separators and other illegal/control characters
///   (`/ \ : * ? " < > |`) become `-`, and runs of `-` collapse to one;
/// * leading/trailing spaces, `-`, and `.` are stripped;
/// * the result is capped at [kAnimatedCoverAlbumNameMaxChars] runes
///   (never splitting a surrogate pair), then re-trimmed.
///
/// Unicode letters (accents, Arabic, …) are preserved untouched.
/// Returns `''` when nothing usable remains (empty/blank album,
/// separators or dots only).
String sanitizeAlbumFileName(String album) {
  var s = album.trim();
  if (s.isEmpty) return '';
  s = s.replaceAll(RegExp(r'\s+'), ' ');
  final buffer = StringBuffer();
  for (final rune in s.runes) {
    final illegal =
        rune <= 0x1F || rune == 0x7F || _illegalRunes.contains(rune);
    buffer.write(illegal ? '-' : String.fromCharCode(rune));
  }
  s = buffer.toString();
  s = s.replaceAll(RegExp(r'-{2,}'), '-');
  s = s.replaceAll(RegExp(r'^[\s.\-]+'), '');
  s = s.replaceAll(RegExp(r'[\s.\-]+$'), '');
  if (s.isEmpty) return '';
  if (s.runes.length > kAnimatedCoverAlbumNameMaxChars) {
    s = String.fromCharCodes(s.runes.take(kAnimatedCoverAlbumNameMaxChars));
    s = s.replaceAll(RegExp(r'[\s.\-]+$'), '');
  }
  if (s.isEmpty || s == '.' || s == '..') return '';
  return s;
}

/// Ordered candidate paths for [t]'s animated cover (see the file
/// header for the convention). Pure: performs no filesystem access,
/// so it is testable with invented paths. With [portrait] the
/// `.tall.mp4` candidate outranks the square one. Returns an empty
/// list for non-device tracks and when no directory can be derived.
List<String> animatedCoverCandidates(Track t, {bool portrait = false}) {
  if (t.source != TrackSource.device) return const <String>[];

  final sanitized = sanitizeAlbumFileName(t.album);
  var fileDir = _dirOfFile(t.path);
  if (fileDir.isEmpty) fileDir = _cleanDir(t.folder);
  final folderDir = _cleanDir(t.folder);

  final out = <String>[];
  void add(String dir, String fileName) {
    final candidate = _animPath(dir, fileName);
    if (candidate.isNotEmpty && !out.contains(candidate)) {
      out.add(candidate);
    }
  }

  if (sanitized.isNotEmpty) {
    final square = '$sanitized.mp4';
    final tall = '$sanitized.tall.mp4';
    if (portrait) {
      add(fileDir, tall);
      add(fileDir, square);
    } else {
      add(fileDir, square);
      add(fileDir, tall);
    }
  }
  // Generic fallback: beside the track file first (folderDir is only
  // a bare folder NAME for scanned tracks, so a folder-relative
  // candidate would resolve against the process cwd and never hit).
  add(fileDir, 'cover.mp4');
  add(folderDir, 'cover.mp4');
  return out;
}

/// The first existing animated-cover candidate for [t], or null when
/// none of the [animatedCoverCandidates] exists on disk.
///
/// [portrait] must be supplied by the caller (the player knows its
/// layout): portrait immersive players prefer the `.tall.mp4` cut.
/// Uses synchronous `File.existsSync` — see the file header for why
/// that is acceptable on the player-open path. Unreadable paths are
/// treated as absent and the search continues; this never throws.
String? animatedCoverPathFor(Track t, {required bool portrait}) {
  for (final candidate in animatedCoverCandidates(t, portrait: portrait)) {
    try {
      if (File(candidate).existsSync()) return candidate;
    } catch (_) {
      // Treated as absent: fall through to the next candidate.
    }
  }
  return null;
}
