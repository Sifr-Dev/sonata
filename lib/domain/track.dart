enum Source { device, audius, radio }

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
  });
  final String id, title, artist, album, art, folder, format, url, genre;
  final int ms, year, number, modified, size;
  Source get source => id.startsWith('content://')
      ? Source.device
      : id.startsWith('radio:')
      ? Source.radio
      : Source.audius;
  bool get live => source == Source.radio;
  Uri get uri => switch (source) {
    Source.device => Uri.parse(id),
    Source.radio => Uri.parse(url),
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
