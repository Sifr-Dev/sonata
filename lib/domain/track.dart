enum Source { device, audius, radio, deezer, itunes, archive, youtube, server }

class Track {
  const Track(
    this.id,
    this.title,
    this.artist, {
    this.album = '',
    this.ms = 0,
    this.art = '',
    this.folder = '',
    this.format = '',
    this.year = 0,
    this.number = 0,
    this.modified = 0,
    this.size = 0,
    this.url = '',
    this.genre = '',
    this.file = '',
  });
  final String id, title, artist, album, art, folder, format, url, genre, file;
  final int ms, year, number, modified, size;
  Source get source => id.startsWith('content://')
      ? Source.device
      : id.startsWith('radio:')
      ? Source.radio
      : id.startsWith('deezer:')
      ? Source.deezer
      : id.startsWith('itunes:')
      ? Source.itunes
      : id.startsWith('archive:')
      ? Source.archive
      : id.startsWith('youtube:')
      ? Source.youtube
      : id.startsWith('server:')
      ? Source.server
      : Source.audius;
  bool get live => source == Source.radio;

  /// Deezer and iTunes expose 30-second previews, not full recordings.
  bool get isPreview => source == Source.deezer || source == Source.itunes;

  bool get isFullLength => !live && !isPreview;

  Track copyWith({String? url, String? title, String? artist, String? album}) =>
      Track(
        id,
        title ?? this.title,
        artist ?? this.artist,
        album: album ?? this.album,
        ms: ms,
        art: art,
        folder: folder,
        format: format,
        year: year,
        number: number,
        modified: modified,
        size: size,
        url: url ?? this.url,
        genre: genre,
        file: file,
      );
  Uri get uri => switch (source) {
    Source.device => Uri.parse(id),
    Source.radio ||
    Source.deezer ||
    Source.itunes ||
    Source.archive ||
    Source.youtube ||
    Source.server => Uri.parse(url),
    Source.audius => Uri.https(
      'api.audius.co',
      '/v1/tracks/${id.substring(6)}/stream',
    ),
  };
  bool matches(String query) {
    final text = '$title $artist $album $genre $folder $year'.toLowerCase();
    return query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .every(text.contains);
  }

  factory Track.fromJson(Map<String, dynamic> j) => Track(
    j['id'],
    j['title'],
    j['artist'],
    album: j['album'] ?? '',
    ms: j['ms'] ?? 0,
    art: j['art'] ?? '',
    folder: j['folder'] ?? '',
    format: j['format'] ?? '',
    year: j['year'] ?? 0,
    number: j['number'] ?? 0,
    modified: j['modified'] ?? 0,
    size: j['size'] ?? 0,
    url: j['url'] ?? '',
    genre: j['genre'] ?? '',
    file: j['file'] as String? ?? '',
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'album': album,
    'ms': ms,
    'art': art,
    'folder': folder,
    'format': format,
    'year': year,
    'number': number,
    'modified': modified,
    'size': size,
    'url': url,
    'genre': genre,
    'file': file,
  };
  static Track? audius(Map<String, dynamic> j) {
    final id = j['id'];
    if (id is! String ||
        !RegExp(r'^[A-Za-z0-9]+$').hasMatch(id) ||
        j['is_streamable'] != true ||
        j['is_stream_gated'] == true ||
        j['is_available'] == false ||
        j['is_delete'] == true ||
        j['stream_conditions'] != null) {
      return null;
    }
    return Track(
      'audio:$id',
      j['title'],
      j['user']['name'],
      genre: j['genre'] ?? '',
      art: j['artwork']?['480x480'] ?? '',
      ms: ((j['duration'] ?? 0) * 1000).round(),
      format: 'Audius',
    );
  }

  static Track? deezer(Map<String, dynamic> j) {
    final id = (j['id'] as num?)?.toInt() ?? 0;
    final preview = j['preview'] as String? ?? '';
    if (id <= 0 || !preview.startsWith('https://')) return null;
    final artist = j['artist'] as Map<String, dynamic>? ?? const {};
    final album = j['album'] as Map<String, dynamic>? ?? const {};
    return Track(
      'deezer:$id',
      j['title_short'] as String? ?? j['title'] as String? ?? 'Unknown title',
      artist['name'] as String? ?? 'Unknown artist',
      album: album['title'] as String? ?? '',
      ms: ((j['duration'] as num?)?.toInt() ?? 0) * 1000,
      art:
          album['cover_big'] as String? ??
          album['cover_medium'] as String? ??
          '',
      url: preview,
      genre: '',
    );
  }

  static Track? itunes(Map<String, dynamic> j) {
    final id = (j['trackId'] as num?)?.toInt() ?? 0;
    final preview = j['previewUrl'] as String? ?? '';
    if (id <= 0 || !preview.startsWith('https://')) return null;
    var art = j['artworkUrl100'] as String? ?? '';
    art = art.replaceAll(RegExp(r'\d+x\d+bb\.jpg$'), '600x600bb.jpg');
    return Track(
      'itunes:$id',
      j['trackName'] as String? ?? 'Unknown title',
      j['artistName'] as String? ?? 'Unknown artist',
      album: j['collectionName'] as String? ?? '',
      ms: (j['trackTimeMillis'] as num?)?.toInt() ?? 0,
      art: art,
      url: preview,
      genre: j['primaryGenreName'] as String? ?? '',
      year:
          int.tryParse(
            ((j['releaseDate'] as String?) ?? '').padRight(4).substring(0, 4),
          ) ??
          0,
    );
  }

  static Track archiveTrack({
    required String identifier,
    required String file,
    required String title,
    required String artist,
    required String album,
    required String url,
    int year = 0,
  }) {
    final clean = file
        .replaceFirst(RegExp(r'\.(mp3|flac|ogg)$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .trim();
    return Track(
      'archive:$identifier/${Uri.encodeComponent(file)}',
      title.isNotEmpty ? title : clean,
      artist.isNotEmpty ? artist : 'Unknown artist',
      album: album,
      art: '',
      url: url,
      year: year,
      format: file.split('.').last.toUpperCase(),
    );
  }

  static Track? youtube(Map<String, dynamic> j) {
    final videoId = j['videoId'] as String? ?? '';
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId)) return null;
    final thumbnails = j['videoThumbnails'] as List? ?? const [];
    final rawArt = thumbnails.isEmpty
        ? ''
        : ((thumbnails.last as Map?)?['url'] as String? ?? '');
    final art = rawArt.startsWith('//') ? 'https:$rawArt' : rawArt;
    return Track(
      'youtube:$videoId',
      j['title'] as String? ?? 'Unknown title',
      j['author'] as String? ?? 'Unknown artist',
      ms: ((j['lengthSeconds'] as num?)?.toInt() ?? 0) * 1000,
      art: art,
      url: 'https://music.youtube.com/watch?v=$videoId',
      format: 'YouTube Music',
    );
  }

  static Track? station(Map<String, dynamic> j) {
    final url = j['url_resolved'];
    if (url is! String ||
        !url.startsWith('https://') ||
        j['lastcheckok'] == 0) {
      return null;
    }
    return Track(
      'radio:${j['stationuuid']}',
      (j['name'] as String).trim(),
      j['country'] ?? '',
      url: url,
      format: j['codec'] ?? '',
      art: j['favicon'] ?? '',
      genre: j['tags'] ?? '',
    );
  }
}

String clock(Duration time) {
  final s = time.inSeconds.abs();
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${s >= 3600 ? '${s ~/ 3600}:' : ''}${pad(s ~/ 60 % 60)}:${pad(s % 60)}';
}

List<Track> unique(Iterable<Track> tracks) {
  final ids = <String>{};
  return tracks.where((t) => ids.add(t.id)).toList();
}

String _normKeyPart(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

/// Duplicate groups: same normalized title+artist and durations within
/// two seconds (unknown durations always match). Pure heuristic —
/// copies are surfaced for the user to review, never auto-deleted.
List<List<Track>> duplicateGroups(List<Track> tracks) {
  final byKey = <String, List<Track>>{};
  for (final t in tracks) {
    if (t.title.trim().isEmpty) continue;
    final key = '${_normKeyPart(t.title)}|${_normKeyPart(t.artist)}';
    byKey.putIfAbsent(key, () => []).add(t);
  }
  final groups = <List<Track>>[];
  for (final group in byKey.values) {
    if (group.length < 2) continue;
    final sorted = [...group]..sort((a, b) => a.ms.compareTo(b.ms));
    var cluster = <Track>[sorted.first];
    for (final t in sorted.skip(1)) {
      final firstMs = cluster.first.ms;
      if (firstMs == 0 || t.ms == 0 || (t.ms - firstMs).abs() <= 2000) {
        cluster.add(t);
      } else {
        if (cluster.length > 1) groups.add(cluster);
        cluster = [t];
      }
    }
    if (cluster.length > 1) groups.add(cluster);
  }
  groups.sort((a, b) => a.first.title.compareTo(b.first.title));
  return groups;
}

/// Library sort orders (persisted by key name in preferences).
const sortKeys = [
  'title',
  'artist',
  'album',
  'year',
  'recent',
  'duration',
  'size',
];

List<Track> sortTracks(List<Track> tracks, String key) {
  final sorted = [...tracks];
  int byText(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
  switch (key) {
    case 'artist':
      sorted.sort((a, b) {
        final c = byText(a.artist, b.artist);
        return c != 0 ? c : byText(a.title, b.title);
      });
    case 'album':
      sorted.sort((a, b) {
        final c = byText(a.album, b.album);
        return c != 0 ? c : a.number.compareTo(b.number);
      });
    case 'year':
      sorted.sort((a, b) => a.year.compareTo(b.year));
    case 'recent':
      sorted.sort((a, b) => b.modified.compareTo(a.modified));
    case 'duration':
      sorted.sort((a, b) => a.ms.compareTo(b.ms));
    case 'size':
      sorted.sort((a, b) => a.size.compareTo(b.size));
    default:
      sorted.sort((a, b) => byText(a.title, b.title));
  }
  return sorted;
}
