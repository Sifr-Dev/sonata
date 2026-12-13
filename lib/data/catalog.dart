import 'package:dio/dio.dart';

import '../domain/track.dart';
import 'server.dart';

enum Failure {
  offline,
  timeout,
  server,
  access,
  limit,
  format,
  missing,
  playback,
  storage,
}

Failure problem(Object error) {
  if (error is Failure) return error;
  if (error is! DioException) return Failure.format;
  return switch (error.type) {
    DioExceptionType.connectionError => Failure.offline,
    DioExceptionType.connectionTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.transformTimeout => Failure.timeout,
    _ => switch (error.response?.statusCode) {
      401 || 403 => Failure.access,
      404 => Failure.missing,
      429 => Failure.limit,
      _ => Failure.server,
    },
  };
}

/// A browse request: [provider] is `deezer`, `itunes`, `archive` or `radio`.
typedef Feed = ({String query, String provider});
typedef Page = ({List<Track> tracks, int next, bool more});

/// Crowd-sourced and open music catalogs, behind one paginated interface.
///
/// - **Deezer** — charts and search (30s previews, rich artwork).
/// - **iTunes Search** — mainstream catalog (30s previews).
/// - **Internet Archive** — full-length public-domain recordings
///   (MusOpen classical collection and friends) served as direct files.
/// - **Radio Browser** — live stations.
class Catalog {
  Catalog(this.http, {this.loadServer});
  final Dio http;

  /// Supplies the personal-server config (secure storage) on demand.
  final Future<ServerConfig> Function()? loadServer;
  static const size = 20;

  Future<Page> browse(Feed feed, int offset) async {
    try {
      return await switch (feed.provider) {
        'itunes' => _itunes(feed.query, offset),
        'archive' => _archive(feed.query, offset),
        'radio' => _radio(feed.query, offset),
        'youtube' => _youtube(feed.query, offset),
        'server' => _server(feed.query, offset),
        _ => _deezer(feed.query, offset),
      };
    } on DioException catch (e) {
      throw problem(e);
    } on TypeError {
      throw Failure.format;
    }
  }

  Future<Page> _deezer(String query, int offset) async {
    final q = query.trim();
    final response = await http.get(
      q.isEmpty
          ? 'https://api.deezer.com/chart/0/tracks'
          : 'https://api.deezer.com/search',
      queryParameters: {
        'index': offset,
        'limit': size,
        if (q.isNotEmpty) 'q': q,
      },
    );
    final data = response.data;
    if (data is! Map<String, dynamic> || data['data'] is! List) {
      throw Failure.format;
    }
    final raw = data['data'] as List;
    final tracks = raw
        .whereType<Map<String, dynamic>>()
        .map(Track.deezer)
        .whereType<Track>()
        .toList();
    final total = (data['total'] as num?)?.toInt() ?? raw.length;
    return (
      tracks: unique(tracks),
      next: offset + raw.length,
      // Chart totals report page size; search totals are global.
      more: q.isEmpty ? raw.length == size : offset + raw.length < total,
    );
  }

  Future<Page> _itunes(String query, int offset) async {
    final q = query.trim();
    final response = await http.get(
      'https://itunes.apple.com/search',
      queryParameters: {
        'term': q.isEmpty ? 'classical music' : q,
        'media': 'music',
        'entity': 'song',
        'limit': size,
        'offset': offset,
        'country': 'US',
      },
    );
    final data = response.data;
    if (data is! Map<String, dynamic> || data['results'] is! List) {
      throw Failure.format;
    }
    final raw = data['results'] as List;
    final tracks = raw
        .whereType<Map<String, dynamic>>()
        .map(Track.itunes)
        .whereType<Track>()
        .toList();
    return (
      tracks: unique(tracks),
      next: offset + raw.length,
      more: raw.length == size,
    );
  }

  Future<Page> _archive(String query, int offset) async {
    final q = query.trim();
    final terms = q.isEmpty
        ? 'collection:musopen AND mediatype:audio AND format:mp3'
        : '${q.split(RegExp(r'\s+')).map((w) => '($w)').join(' AND ')} AND mediatype:audio';
    final page = offset ~/ size + 1;
    final response = await http.get(
      'https://archive.org/advancedsearch.php',
      queryParameters: {
        'q': terms,
        'fl[0]': 'identifier',
        'fl[1]': 'title',
        'fl[2]': 'creator',
        'fl[3]': 'date',
        'rows': size,
        'page': page,
        'output': 'json',
      },
    );
    final body = response.data;
    if (body is! Map<String, dynamic>) throw Failure.format;
    final resp = body['response'];
    if (resp is! Map<String, dynamic>) throw Failure.format;
    final found = resp['docs'];
    if (found is! List) throw Failure.format;
    final numFound = (resp['numFound'] as num?)?.toInt() ?? found.length;

    final perItem = await Future.wait(
      found.whereType<Map<String, dynamic>>().map(_archiveItemTracks),
    );
    final tracks = unique(perItem.expand((tracks) => tracks));
    return (
      tracks: tracks,
      next: offset + found.length,
      more: offset + found.length < numFound,
    );
  }

  Future<List<Track>> _archiveItemTracks(Map<String, dynamic> doc) async {
    final identifier = doc['identifier'] as String? ?? '';
    if (identifier.isEmpty) return const [];
    try {
      final response = await http.get(
        'https://archive.org/metadata/$identifier',
      );
      final body = response.data;
      if (body is! Map<String, dynamic>) return const [];
      final files = (body['files'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .where((f) {
            final name = (f['name'] as String? ?? '').toLowerCase();
            return name.endsWith('.mp3') ||
                name.endsWith('.flac') ||
                name.endsWith('.ogg');
          })
          .toList();
      if (files.isEmpty) return const [];
      // Prefer MP3, and drop per-channel (L/R) duplicates when a
      // combined file exists.
      files.sort((a, b) {
        int rank(Map<String, dynamic> f) =>
            (f['name'] as String).toLowerCase().endsWith('.mp3') ? 0 : 1;
        return rank(a).compareTo(rank(b));
      });
      final channelFree = files
          .where(
            (f) => !RegExp(
              r'[._-][LR]\.(mp3|flac|ogg)$',
              caseSensitive: false,
            ).hasMatch(f['name'] as String),
          )
          .toList();
      final chosen = (channelFree.isNotEmpty ? channelFree : files).take(4);

      final meta = body['metadata'] as Map<String, dynamic>? ?? const {};
      final rawCreator = meta['creator'];
      final creator = rawCreator is List
          ? rawCreator.join(', ')
          : rawCreator as String? ?? '';
      final docTitle =
          doc['title'] as String? ?? meta['title'] as String? ?? '';
      final album = docTitle
          .replaceFirst('MUSOPEN: ', '')
          .replaceFirst(RegExp(r'\s*\(compressed\)$', caseSensitive: false), '')
          .trim();
      final artist = creator.isNotEmpty
          ? creator
          : (docTitle.contains(':')
                ? docTitle.split(':')[1].trim().split(':').first.trim()
                : '');
      final year = int.tryParse(
        ((doc['date'] as String?) ?? '').padRight(4).substring(0, 4),
      );
      final server = body['server'] as String? ?? '';
      final dir = body['dir'] as String? ?? '';

      return [
        for (final f in chosen)
          Track.archiveTrack(
            identifier: identifier,
            file: f['name'] as String,
            title: '',
            artist: artist,
            album: album,
            url: server.isNotEmpty
                ? 'https://$server$dir/${Uri.encodeComponent(f['name'] as String)}'
                : 'https://archive.org/download/$identifier/${Uri.encodeComponent(f['name'] as String)}',
            year: year ?? 0,
          ),
      ];
    } on DioException {
      return const [];
    }
  }

  /// YouTube Music search via public Invidious instances (failover list).
  /// Results open in YouTube Music — Sonata does not extract audio streams.
  static const _invidiousBases = [
    'https://inv.nadeko.net',
    'https://yewtu.be',
    'https://inv.tux.pizza',
    'https://vid.puffyan.us',
  ];

  Future<Page> _youtube(String query, int offset) async {
    final q = query.trim();
    Object? lastError;
    for (final base in _invidiousBases) {
      try {
        final response = await http.get(
          '$base/api/v1/search',
          queryParameters: {
            'q': q.isEmpty ? 'classical music' : q,
            'type': 'video',
            'page': offset ~/ size + 1,
            'fields': 'title,videoId,author,lengthSeconds,videoThumbnails',
          },
        );
        final raw = response.data;
        if (raw is! List) throw Failure.format;
        final tracks = raw
            .whereType<Map<String, dynamic>>()
            .map(Track.youtube)
            .whereType<Track>()
            .toList();
        return (
          tracks: unique(tracks),
          next: offset + raw.length,
          more: raw.length == size,
        );
      } on DioException catch (e) {
        lastError = e;
        continue;
      }
    }
    throw lastError is DioException ? problem(lastError) : Failure.server;
  }

  /// Personal OpenSubsonic server (Navidrome, Gonic, …) via `search3`.
  Future<Page> _server(String query, int offset) async {
    final config = await loadServer?.call();
    if (config == null || config.url.isEmpty || config.user.isEmpty) {
      throw Failure.access;
    }
    final auth = serverAuth(config);
    final q = query.trim();
    final response = await http.get(
      serverEndpoint(config.url, 'search3.view', {
        ...auth,
        'query': q.isEmpty ? '*' : q,
        'artistCount': '0',
        'albumCount': '0',
        'songCount': '$size',
        'songOffset': '$offset',
      }),
    );
    final body = response.data;
    if (body is! Map<String, dynamic>) throw Failure.format;
    final result = body['subsonic-response'];
    if (result is! Map<String, dynamic>) throw Failure.format;
    final songs = (result['searchResult3'] as Map?)?['song'];
    if (songs is! List) throw Failure.format;
    final tracks = <Track>[];
    for (final row in songs.whereType<Map<String, dynamic>>()) {
      final id = row['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final coverArt = row['coverArt']?.toString() ?? '';
      tracks.add(
        Track(
          'server:$id',
          row['title']?.toString() ?? 'Unknown title',
          row['artist']?.toString() ?? 'Unknown artist',
          album: row['album']?.toString() ?? '',
          ms: ((row['duration'] as num?)?.toInt() ?? 0) * 1000,
          art: coverArt.isEmpty
              ? ''
              : serverEndpoint(config.url, 'getCoverArt.view', {
                  ...auth,
                  'id': coverArt,
                }),
          url: serverEndpoint(config.url, 'stream.view', {...auth, 'id': id}),
          format: (row['suffix']?.toString() ?? '').toUpperCase(),
          year: (row['year'] as num?)?.toInt() ?? 0,
          genre: row['genre']?.toString() ?? '',
        ),
      );
    }
    return (
      tracks: unique(tracks),
      next: offset + songs.length,
      more: songs.length == size,
    );
  }

  Future<Page> _radio(String query, int offset) async {
    final response = await http.get(
      'https://de1.api.radio-browser.info/json/stations/search',
      queryParameters: {
        'limit': size,
        'offset': offset,
        'hidebroken': true,
        'order': 'votes',
        'reverse': true,
        'name': query.trim(),
      },
    );
    final raw = response.data as List;
    final tracks = raw
        .whereType<Map<String, dynamic>>()
        .map(Track.station)
        .whereType<Track>()
        .toList();
    return (
      tracks: unique(tracks),
      next: offset + raw.length,
      more: raw.length == size,
    );
  }

  Future<String?> lyrics(Track track) async {
    try {
      final response = await http.get(
        'https://lrclib.net/api/get',
        queryParameters: {
          'track_name': track.title,
          'artist_name': track.artist,
          if (track.album.isNotEmpty) 'album_name': track.album,
          if (track.ms > 0) 'duration': track.ms ~/ 1000,
        },
      );
      return response.data['syncedLyrics'] ?? response.data['plainLyrics'];
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      throw problem(e);
    }
  }
}
