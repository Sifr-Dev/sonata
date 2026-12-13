import 'track.dart';

typedef M3uDoc = ({String name, List<Track> tracks, int unresolved});

String _normPath(String path) {
  var p = path.trim();
  if (p.startsWith('file://')) {
    p = Uri.parse(p).path;
  }
  if (p.startsWith('content://')) return p;
  p = p.replaceAll('\\', '/');
  if (p.startsWith('primary:')) {
    p = '/storage/emulated/0/${p.substring(8)}';
  }
  return p;
}

/// Parses an extended M3U playlist and resolves entries against the
/// library (longest suffix match, then filename match, then URL match).
M3uDoc parseM3u(String text, List<Track> library) {
  String? name;
  final entries = <String>[];
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#PLAYLIST:')) {
      name = line.substring('#PLAYLIST:'.length).trim();
    } else if (!line.startsWith('#')) {
      entries.add(line);
    }
  }

  final tracks = <Track>[];
  var unresolved = 0;
  for (final entry in entries) {
    final normalized = _normPath(entry);
    Track? match;
    var best = -1;
    for (final t in library) {
      final candidate = t.file.isNotEmpty
          ? _normPath('${t.folder}${t.file}')
          : t.url;
      if (candidate.isEmpty || normalized.isEmpty) continue;
      if (normalized == candidate || t.url == entry) {
        match = t;
        best = 1 << 30;
        break;
      }
      if (normalized.endsWith(candidate) || candidate.endsWith(normalized)) {
        final score = candidate.length < normalized.length
            ? candidate.length
            : normalized.length;
        if (score > best) {
          best = score;
          match = t;
        }
      } else if (t.file.isNotEmpty && normalized.split('/').last == t.file) {
        if (best < 1) {
          best = 1;
          match = t;
        }
      }
    }
    if (match != null) {
      tracks.add(match);
    } else {
      unresolved++;
    }
  }
  return (
    name: name ?? 'Imported playlist',
    tracks: tracks,
    unresolved: unresolved,
  );
}

String exportM3u(String name, List<Track> tracks) {
  final lines = <String>['#EXTM3U', '#PLAYLIST:$name'];
  for (final t in tracks) {
    final seconds = t.ms ~/ 1000;
    lines.add('#EXTINF:$seconds,${t.artist} - ${t.title}');
    lines.add(t.file.isNotEmpty ? '${t.folder}${t.file}' : t.url);
  }
  return '${lines.join('\n')}\n';
}
