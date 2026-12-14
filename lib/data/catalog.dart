import 'package:dio/dio.dart';

import '../domain/lyrics.dart';
import '../domain/track.dart';
import 'youtube.dart';
import 'server.dart';
import 'jellyfin.dart';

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

/// A browse request: [provider] is `deezer`, `itunes`, `archive`,
/// `radio`, `youtube`, `server` (Subsonic) or `jellyfin` (Jellyfin).
typedef Feed = ({String query, String provider});
typedef Page = ({List<Track> tracks, int next, bool more});

/// Crowd-sourced and open music catalogs, behind one paginated interface.
///
/// - **Internet Archive** — full-length public-domain recordings
///   (MusOpen classical collection and friends) served as direct files.
/// - **Radio Browser** — live stations.
class Catalog {
  Catalog(this.http, {this.loadServer, this.loadJellyfin});
  final Dio http;

  /// Supplies the personal-server config (secure storage) on demand.
  final Future<ServerConfig> Function()? loadServer;

  /// Supplies the Jellyfin config (secure storage) on demand. Null (or
  /// an unconfigured config) makes the `jellyfin` feed fail with
  /// [Failure.access], exactly like `server` without [loadServer].
  final Future<JellyfinConfig?> Function()? loadJellyfin;
  static const size = 20;

  Future<Page> browse(Feed feed, int offset) async {
    try {
      return await switch (feed.provider) {
        'archive' => _archive(feed.query, offset),
        'radio' => _radio(feed.query, offset),
        'youtube' => _youtube(feed.query, offset),
        'server' => _server(feed.query, offset),
        'jellyfin' => _jellyfin(feed.query, offset),
        _ => _youtube(feed.query, offset),
      };
    } on DioException catch (e) {
      throw problem(e);
    } on TypeError {
      throw Failure.format;
    }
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

  /// YouTube Music search: InnerTube (VR client) first, then public
  /// Invidious instances as fallbacks. Tapping a result resolves and
  /// plays its audio stream in-app.
  static const _invidiousBases = [
    'https://yt.chocolatemoo53.com',
    'https://inv.nadeko.net',
    'https://yewtu.be',
    'https://inv.tux.pizza',
    'https://vid.puffyan.us',
  ];

  Future<Page> _youtube(String query, int offset) async {
    final q = query.trim();
    if (offset == 0) {
      try {
        final tracks = await YoutubeStreams(http).searchVideos(q);
        if (tracks.isNotEmpty) {
          return (
            tracks: unique(tracks),
            next: offset + tracks.length,
            more: false,
          );
        }
      } catch (_) {
        // Fall through to instance search.
      }
    }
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

  /// Personal Jellyfin server: audio `searchItems` paged by
  /// `StartIndex`. Tracks carry `server:jellyfin:<itemId>` ids with the
  /// stream URL baked into `Track.url` — see `lib/data/jellyfin.dart`
  /// for why the prefix is load-bearing.
  Future<Page> _jellyfin(String query, int offset) async {
    final config = await loadJellyfin?.call();
    if (config == null || !config.isConfigured) {
      throw Failure.access;
    }
    final items = await JellyfinClient(
      http,
      config,
    ).searchItems(query, startIndex: offset, limit: size);
    return (
      tracks: unique(items),
      next: offset + items.length,
      more: items.length == size,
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

  /// Raw LRCLIB body (enhanced/synced LRC, else plain lyrics) for [track],
  /// or null when LRCLIB has nothing usable. The raw body is returned
  /// verbatim — *not* passed through `plainTextOf` — so word tags survive
  /// the `state.dart` DB cache and the Lyrics screen can highlight words.
  /// Legacy consumers that want line-timed plain text can run the result
  /// through `parseLyrics`/`plainTextOf` themselves.
  Future<String?> lyrics(Track track) => _fetchLyricsBody(track);

  /// Word-timed lines for [track] via the same scored LRCLIB fetch as
  /// [lyrics]; empty when no candidate has lyrics. Plain (unsynced)
  /// results come back as untimed lines.
  Future<List<SyncedLine>> fetchSyncedLines(Track track) async {
    final body = await _fetchLyricsBody(track);
    if (body == null) return const [];
    return parseEnhancedLrc(body);
  }

  /// Minimum spacing between LRCLIB requests from this catalog.
  static const _lyricsMinInterval = Duration(milliseconds: 300);

  DateTime? _lastLyricsAt;

  /// In-flight LRCLIB fetches by track identity, so concurrent lookups for
  /// the same track coalesce into one request sequence.
  final Map<String, Future<String?>> _lyricsInFlight = {};

  Future<void> _awaitLyricsSlot() async {
    final last = _lastLyricsAt;
    if (last != null) {
      final remaining = _lyricsMinInterval - DateTime.now().difference(last);
      if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    }
    _lastLyricsAt = DateTime.now();
  }

  Future<String?> _fetchLyricsBody(Track track) {
    final key =
        '${track.id}\x00${track.title}\x00${track.artist}'
        '\x00${track.album}\x00${track.ms}';
    final pending = _lyricsInFlight[key];
    if (pending != null) return pending;
    final future = _fetchLyricsBodyInner(track);
    _lyricsInFlight[key] = future;
    future.then(
      (_) => _lyricsInFlight.remove(key),
      onError: (_) => _lyricsInFlight.remove(key),
    );
    return future;
  }

  Future<String?> _fetchLyricsBodyInner(Track track) async {
    final params = <String, Object?>{
      'track_name': track.title,
      'artist_name': track.artist,
      if (track.album.isNotEmpty) 'album_name': track.album,
      if (track.ms > 0) 'duration': track.ms ~/ 1000,
    };
    ({int score, String body})? best;
    DioException? getError;

    void consider(Map<String, dynamic> candidate) {
      final body = _lyricsBodyOf(candidate);
      if (body == null) return;
      final scored = (
        score: _scoreLyricsCandidate(track, candidate),
        body: body,
      );
      if (best == null || scored.score > best!.score) best = scored;
    }

    Map<String, dynamic>? getCandidate;
    await _awaitLyricsSlot();
    try {
      final response = await http.get(
        'https://lrclib.net/api/get',
        queryParameters: params,
      );
      final data = response.data;
      if (data is Map<String, dynamic>) {
        getCandidate = data;
        consider(data);
      } else if (data is Map) {
        getCandidate = data.cast<String, dynamic>();
        consider(getCandidate);
      }
    } on DioException catch (e) {
      // 404 simply means "ask search"; anything else is remembered and
      // only surfaced if search cannot produce lyrics either.
      if (e.response?.statusCode != 404) getError = e;
    }

    // A normalized-exact get hit (title + artist, duration within 3 s)
    // needs no second opinion; everything else goes to search scoring.
    if (getCandidate != null &&
        _lyricsBodyOf(getCandidate) != null &&
        _isExactLyricsMatch(track, getCandidate)) {
      return _lyricsBodyOf(getCandidate);
    }

    await _awaitLyricsSlot();
    try {
      final response = await http.get(
        'https://lrclib.net/api/search',
        queryParameters: params,
      );
      final data = response.data;
      if (data is List) {
        for (final row in data) {
          if (row is Map<String, dynamic>) {
            consider(row);
          } else if (row is Map) {
            consider(row.cast<String, dynamic>());
          }
        }
      }
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) {
        if (best == null) throw problem(getError ?? e);
      }
    }

    if (best != null) return best!.body;
    if (getError != null) throw problem(getError);
    return null;
  }

  static String? _lyricsBodyOf(Map<String, dynamic> candidate) {
    final synced = candidate['syncedLyrics'];
    if (synced is String && synced.trim().isNotEmpty) return synced;
    final plain = candidate['plainLyrics'];
    if (plain is String && plain.trim().isNotEmpty) return plain;
    return null;
  }

  static bool _isExactLyricsMatch(Track track, Map<String, dynamic> candidate) {
    final title = _normLyricsField(candidate['trackName']?.toString() ?? '');
    if (title.isEmpty || title != _normLyricsField(track.title)) return false;
    final artist = _normLyricsField(candidate['artistName']?.toString() ?? '');
    if (artist.isEmpty || artist != _normLyricsField(track.artist)) {
      return false;
    }
    final seconds = (candidate['duration'] as num?)?.toInt() ?? 0;
    if (track.ms > 0 && seconds > 0 && (track.ms ~/ 1000 - seconds).abs() > 3) {
      return false;
    }
    return true;
  }

  /// Higher is better: title ×3 (exact 100, containment 70, token overlap
  /// scaled to 40), artist ×2 (same scale, 40 when either side is blank),
  /// duration closeness (100 at ≤1 s decaying to a −50 cap beyond a
  /// minute), ±15 album agreement, +30 for synced over plain lyrics, and
  /// −200 for instrumental entries.
  static int _scoreLyricsCandidate(
    Track track,
    Map<String, dynamic> candidate,
  ) {
    var score =
        3 * _textScore(track.title, candidate['trackName']?.toString() ?? '');
    score +=
        2 * _textScore(track.artist, candidate['artistName']?.toString() ?? '');
    final seconds = (candidate['duration'] as num?)?.toInt() ?? 0;
    if (track.ms > 0 && seconds > 0) {
      final diff = (track.ms / 1000 - seconds).abs();
      score += switch (diff) {
        <= 1 => 100,
        <= 3 => 80,
        <= 5 => 65,
        <= 10 => 45,
        <= 20 => 25,
        <= 60 => 0,
        _ => -(((diff - 60) / 10).round().clamp(0, 50)),
      };
    }
    final album = _normLyricsField(candidate['albumName']?.toString() ?? '');
    if (track.album.isNotEmpty && album.isNotEmpty) {
      score += album == _normLyricsField(track.album) ? 15 : -15;
    }
    final synced = candidate['syncedLyrics'];
    if (synced is String && synced.trim().isNotEmpty) score += 30;
    if (candidate['instrumental'] == true) score -= 200;
    return score;
  }

  static int _textScore(String wanted, String got) {
    final a = _normLyricsField(wanted);
    final b = _normLyricsField(got);
    if (a.isEmpty || b.isEmpty) return 40;
    if (a == b) return 100;
    if (a.contains(b) || b.contains(a)) return 70;
    final wantedTokens = a.split(' ').toSet();
    final gotTokens = b.split(' ').toSet();
    final union = wantedTokens.union(gotTokens);
    if (union.isEmpty) return 0;
    return (40 * wantedTokens.intersection(gotTokens).length / union.length)
        .round();
  }

  /// Lowercase, drop parenthesized/bracketed qualifiers and
  /// feat./remaster/live tails, then keep alphanumerics and single spaces.
  static String _normLyricsField(String value) {
    var text = value.toLowerCase();
    text = text.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ');
    text = text.replaceAll(RegExp(r'\b(feat|ft|featuring)\b.*$'), ' ');
    text = text.replaceAll(
      RegExp(r'[-–—]\s*(remaster.*|live.*|radio edit.*|single version.*)$'),
      ' ',
    );
    text = text.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
    return text.trim().replaceAll(RegExp(r'\s+'), ' ');
  }
}
