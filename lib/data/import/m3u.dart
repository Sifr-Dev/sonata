/// M3U / M3U8 playlist parsing and library resolution.
///
/// Pure and UI-free so it can be unit-tested: [parseM3u] turns playlist
/// text into entries; [resolveM3uEntries] matches each entry against
/// the device library (exact path, then basename, then title/artist)
/// and turns unmatched stream URLs into radio tracks. Unmatched local
/// files are counted as skipped — cross-device playlists reference
/// paths that usually do not exist here, so title matching is what
/// makes them useful.
library;

import '../../domain/track.dart';

/// One playlist entry: a location plus whatever metadata the file
/// carried (#EXTINF title/duration, group).
class M3uEntry {
  const M3uEntry({
    required this.location,
    this.title,
    this.durationMs,
    this.group,
  });

  /// Raw location line (path or URL), untrimmed of meaning but trimmed
  /// of surrounding whitespace.
  final String location;

  /// #EXTINF title (may itself be "Artist - Title").
  final String? title;

  /// #EXTINF duration in milliseconds; null when unknown (-1).
  final int? durationMs;

  /// #EXTGRP group or `group-title` attribute, when present.
  final String? group;

  /// [title] split into (artist, title) on the first " - " separator.
  /// Falls back to (null, title) when there is no separator.
  ({String? artist, String title}) get artistTitle {
    final t = title?.trim() ?? '';
    final sep = t.indexOf(' - ');
    if (sep <= 0) return (artist: null, title: t);
    return (
      artist: t.substring(0, sep).trim(),
      title: t.substring(sep + 3).trim(),
    );
  }

  bool get isStream {
    final loc = location.trim().toLowerCase();
    return loc.startsWith('http://') || loc.startsWith('https://');
  }
}

/// A parsed playlist file.
class M3uPlaylist {
  const M3uPlaylist({this.title, required this.entries});

  /// `#PLAYLIST:<title>` when the file carries one.
  final String? title;
  final List<M3uEntry> entries;
}

/// Parses M3U/M3U8 text. Tolerates BOM, CRLF, blank lines, unknown
/// directives, and entries without preceding #EXTINF metadata.
M3uPlaylist parseM3u(String content) {
  var text = content;
  if (text.startsWith('\uFEFF')) text = text.substring(1);

  String? playlistTitle;
  final entries = <M3uEntry>[];

  String? pendingTitle;
  int? pendingDurationMs;
  String? pendingGroup;
  String? currentGroup;

  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;

    if (line.startsWith('#PLAYLIST:')) {
      playlistTitle = line.substring('#PLAYLIST:'.length).trim();
      continue;
    }
    if (line.startsWith('#EXTGRP:')) {
      currentGroup = line.substring('#EXTGRP:'.length).trim();
      continue;
    }
    if (line.startsWith('#EXTINF:')) {
      final rest = line.substring('#EXTINF:'.length);
      // Format: <duration>[ <attrs>],<title>. The title comma is the
      // first comma outside double quotes.
      var inQuotes = false;
      var comma = -1;
      for (var i = 0; i < rest.length; i++) {
        final ch = rest[i];
        if (ch == '"') inQuotes = !inQuotes;
        if (ch == ',' && !inQuotes) {
          comma = i;
          break;
        }
      }
      final head = comma >= 0 ? rest.substring(0, comma) : rest;
      pendingTitle = comma >= 0 ? rest.substring(comma + 1).trim() : '';
      final space = head.indexOf(' ');
      final durText = (space >= 0 ? head.substring(0, space) : head).trim();
      final seconds = int.tryParse(durText);
      pendingDurationMs = (seconds != null && seconds > 0)
          ? seconds * 1000
          : null;
      pendingGroup = _attrValue(head, 'group-title') ?? currentGroup;
      continue;
    }
    if (line.startsWith('#')) continue;

    entries.add(
      M3uEntry(
        location: line,
        title: pendingTitle,
        durationMs: pendingDurationMs,
        group: pendingGroup,
      ),
    );
    pendingTitle = null;
    pendingDurationMs = null;
    pendingGroup = null;
  }

  return M3uPlaylist(title: playlistTitle, entries: entries);
}

/// Extracts a double-quoted attribute value from an #EXTINF head.
String? _attrValue(String head, String name) {
  final match = RegExp('${RegExp.escape(name)}="([^"]*)"').firstMatch(head);
  return match?.group(1);
}

/// Outcome of resolving parsed entries against the library.
class M3uResolution {
  const M3uResolution({required this.tracks, required this.skipped});

  /// Resolved tracks in playlist order (duplicates kept; the playlist
  /// repository dedupes on save).
  final List<Track> tracks;

  /// Entries that matched nothing and were not usable streams.
  final int skipped;
}

String _norm(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

String _basename(String path) {
  final unified = path.replaceAll('\\', '/');
  final slash = unified.lastIndexOf('/');
  return slash >= 0 ? unified.substring(slash + 1) : unified;
}

/// Local path of an entry location: strips a `file://` scheme and any
/// query/fragment, percent-decodes leniently.
String _entryPath(String location) {
  var loc = location.trim();
  if (loc.toLowerCase().startsWith('file://')) {
    final uri = Uri.tryParse(loc);
    if (uri != null) return uri.path;
  }
  final hash = loc.indexOf('#');
  if (hash >= 0) loc = loc.substring(0, hash);
  final query = loc.indexOf('?');
  if (query >= 0) loc = loc.substring(0, query);
  return loc;
}

/// Resolves [entries] against [library] (device tracks). Matching
/// order per entry: exact path, basename, artist+title, title-only.
/// Unmatched stream URLs become new radio tracks; unmatched local
/// files are skipped.
M3uResolution resolveM3uEntries(List<M3uEntry> entries, List<Track> library) {
  final byPath = <String, Track>{};
  final byBasename = <String, Track>{};
  final byArtistTitle = <String, Track>{};
  final byTitle = <String, Track>{};
  for (final track in library) {
    final path = _norm(track.uri.path);
    if (path.isNotEmpty) byPath.putIfAbsent(path, () => track);
    final base = _norm(_basename(track.uri.path));
    if (base.isNotEmpty) byBasename.putIfAbsent(base, () => track);
    byArtistTitle.putIfAbsent(
      '${_norm(track.artist)}|${_norm(track.title)}',
      () => track,
    );
    byTitle.putIfAbsent(_norm(track.title), () => track);
  }

  Track? matchLocal(M3uEntry entry) {
    final path = _norm(_entryPath(entry.location));
    if (path.isNotEmpty) {
      final exact = byPath[path] ?? byPath[_norm(Uri.decodeFull(path))];
      if (exact != null) return exact;
      final base = byBasename[_norm(_basename(path))];
      if (base != null) return base;
    }
    final split = entry.artistTitle;
    if (split.artist != null && split.artist!.isNotEmpty) {
      final both =
          byArtistTitle['${_norm(split.artist!)}|${_norm(split.title)}'];
      if (both != null) return both;
    }
    if (split.title.isNotEmpty) {
      final titleOnly = byTitle[_norm(split.title)];
      if (titleOnly != null) return titleOnly;
    }
    return null;
  }

  final tracks = <Track>[];
  var skipped = 0;
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final matched = matchLocal(entry);
    if (matched != null) {
      tracks.add(matched);
      continue;
    }
    if (entry.isStream) {
      final split = entry.artistTitle;
      tracks.add(
        Track(
          id: 'radio:m3u:$i',
          title: split.title.isNotEmpty
              ? split.title
              : _basename(entry.location),
          artist: split.artist ?? '',
          album: entry.group ?? '',
          ms: entry.durationMs ?? 0,
          url: entry.location,
          format: 'Stream',
        ),
      );
      continue;
    }
    skipped++;
  }
  return M3uResolution(tracks: tracks, skipped: skipped);
}

/// Display name for an imported playlist: the file's `#PLAYLIST`
/// title when present, else the file base name without extension.
String m3uPlaylistName(String fileName, String? playlistTitle) {
  final fromFile = playlistTitle?.trim();
  if (fromFile != null && fromFile.isNotEmpty) return fromFile;
  var base = fileName.trim();
  final slash = base.replaceAll('\\', '/').lastIndexOf('/');
  if (slash >= 0) base = base.substring(slash + 1);
  final dot = base.lastIndexOf('.');
  if (dot > 0) base = base.substring(0, dot);
  return base.isEmpty ? 'Imported playlist' : base;
}
