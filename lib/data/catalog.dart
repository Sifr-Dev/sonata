import 'package:dio/dio.dart';

import '../domain/track.dart';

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

typedef Feed = ({String query, bool radio});
typedef Page = ({List<Track> tracks, int next, bool more});

class Catalog {
  Catalog(this.http);
  final Dio http;
  static const size = 20;
  Future<Page> browse(Feed feed, int offset) async {
    final q = feed.query.trim();
    final path = feed.radio
        ? 'https://de1.api.radio-browser.info/json/stations/search'
        : 'https://api.audius.co/v1/tracks/${q.isEmpty ? 'trending' : 'search'}';
    try {
      final response = await http.get(
        path,
        queryParameters: {
          'limit': size,
          'offset': offset,
          if (feed.radio) ...{
            'hidebroken': true,
            'order': 'votes',
            'reverse': true,
            'name': q,
          } else if (q.isNotEmpty)
            'query': q,
        },
      );
      final List raw = feed.radio ? response.data : response.data['data'];
      final result = <Track>[];
      for (final row in raw.whereType<Map<String, dynamic>>()) {
        try {
          final t = feed.radio ? Track.station(row) : Track.audius(row);
          if (t != null) result.add(t);
        } on TypeError {
          continue;
        }
      }
      return (
        tracks: unique(result),
        next: offset + raw.length,
        more: raw.length == size,
      );
    } on DioException catch (e) {
      throw problem(e);
    } on TypeError {
      throw Failure.format;
    }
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
