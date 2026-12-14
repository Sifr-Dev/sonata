/// Radio Browser client: live station search by name over the
/// public `de1`/`de2` API mirrors.
///
/// Ordering is by click-count (most-listened first), broken stations
/// are hidden server-side, and the pure parser additionally drops
/// rows whose last check failed or whose stream URL is not HTTPS —
/// playback goes through the URL baked into `Track.url`, so an
/// `http://` station would be a mixed-content playback failure.
library;

import 'package:dio/dio.dart';

import '../../core/errors.dart';
import '../../domain/track.dart';

/// One page of stations (structurally the facade's `Page`).
typedef RadioPage = ({List<Track> tracks, int next, bool more});

const _pageSize = 20;

/// Parses a Radio Browser stations response into tracks.
///
/// Pure: decoded JSON in, tracks out. Rows are skipped when the
/// station uuid is empty, `lastcheckok` is 0, or `url_resolved` is
/// missing/not HTTPS. The favicon is kept only when HTTPS (cleartext
/// artwork over a secure page is blocked by players anyway).
List<Track> parseRadioStations(Object? body) {
  if (body is! List) return const [];
  final tracks = <Track>[];
  for (final row in body.whereType<Map>()) {
    final uuid = row['stationuuid']?.toString().trim() ?? '';
    if (uuid.isEmpty) continue;
    final ok = row['lastcheckok'];
    if (ok is num && ok.toInt() == 0) continue;
    final url = row['url_resolved']?.toString().trim() ?? '';
    if (!url.startsWith('https://')) continue;
    final favicon = row['favicon']?.toString().trim() ?? '';
    tracks.add(
      Track(
        id: 'radio:$uuid',
        title: row['name']?.toString().trim() ?? '',
        artist: row['country']?.toString().trim() ?? '',
        genre: row['tags']?.toString().trim() ?? '',
        art: favicon.startsWith('https://') ? favicon : '',
        format: row['codec']?.toString().trim() ?? '',
        url: url,
      ),
    );
  }
  return tracks;
}

class RadioClient {
  RadioClient(this.http);

  final Dio http;

  static const _hosts = [
    'https://de1.api.radio-browser.info',
    'https://de2.api.radio-browser.info',
  ];

  /// One page of stations matching [query] at [offset].
  ///
  /// Tries `de1` first; on a transport/server failure (offline,
  /// timeout — the cases [problem] maps those to, plus a bare 5xx)
  /// retries the same query against `de2`. Definitive answers
  /// (access/limit/missing) are not retried, and when both hosts
  /// fail the *second* host's failure is reported. `next`/`more`
  /// are computed from the raw row count, before skip-filtering.
  Future<RadioPage> browse(String query, int offset) async {
    DioException? firstError;
    for (var i = 0; i < _hosts.length; i++) {
      try {
        return await _browseHost(_hosts[i], query, offset);
      } on DioException catch (e) {
        if (i == _hosts.length - 1) throw problem(e);
        final failure = problem(e);
        if (failure == Failure.access ||
            failure == Failure.limit ||
            failure == Failure.missing ||
            failure == Failure.format) {
          throw failure;
        }
        firstError = e;
      }
    }
    // Unreachable (the loop throws on the last host), but keeps the
    // analyzer's definite-return analysis happy without a cast.
    throw problem(firstError ?? Failure.server);
  }

  Future<RadioPage> _browseHost(String host, String query, int offset) async {
    final response = await http.get(
      '$host/json/stations/search',
      queryParameters: {
        'notagunknown': true,
        'order': 'clickcount',
        'reverse': true,
        'hidebroken': true,
        'limit': _pageSize,
        'offset': offset,
        'name': query.trim(),
      },
    );
    final raw = response.data;
    final rawLength = raw is List ? raw.length : 0;
    return (
      tracks: parseRadioStations(raw),
      next: offset + rawLength,
      more: rawLength == _pageSize,
    );
  }
}
