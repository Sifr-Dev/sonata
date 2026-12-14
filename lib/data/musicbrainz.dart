import 'package:dio/dio.dart';

import '../domain/track.dart';
import 'catalog.dart' show problem;

/// MusicBrainz identification required by their API policy: a descriptive
/// User-Agent with a contact URL, one request per second at most.
const mbUserAgent = 'Sonata/0.9.4 (https://github.com/Sifr-Dev/sonata)';

/// Minimum spacing between MusicBrainz requests (policy: 1 req/s).
const mbDefaultMinInterval = Duration(milliseconds: 1100);

/// Placeholder strings some sources store instead of real metadata.
/// Compared trimmed and lower-cased; applied per-field by
/// [applyMbFillMissing] (title/artist/album all treat the whole set as
/// missing, so a stray 'Unknown artist' in a title is also filled).
const mbMissingValues = {
  '',
  'unknown',
  'unknown title',
  'unknown artist',
  'unknown album',
  'unknown track',
};

bool _isMissing(String value) =>
    mbMissingValues.contains(value.trim().toLowerCase());

/// Escapes a term for a quoted Lucene phrase: backslashes first, then
/// embedded quotes, so `a"b\c` searches literally inside `"<term>"`.
String escapeMbLuceneTerm(String term) =>
    term.replaceAll(r'\', r'\\').replaceAll('"', r'\"');

/// Builds the recording search query: `recording:"<q>"` plus, when an
/// artist is known, `artist:"<a>"`. Missing/placeholder terms are
/// omitted; returns '' when neither title nor artist is usable.
String buildMbRecordingQuery({required String title, String? artist}) {
  final parts = <String>[
    if (!_isMissing(title)) 'recording:"${escapeMbLuceneTerm(title.trim())}"',
    if (artist != null && !_isMissing(artist))
      'artist:"${escapeMbLuceneTerm(artist.trim())}"',
  ];
  return parts.join(' AND ');
}

/// One MusicBrainz recording candidate. [artists] holds the credit names
/// in order; [artistCreditJoined] preserves the as-given joinphrases
/// (', ' / ' & ') between them and is what display/apply use.
/// [artistMbidsJoined] is the artist MBIDs comma-joined.
///
/// MBIDs are lookup-only in v1: [Track] has no MBID fields, so nothing
/// here is persisted into the library row. Storing them (the Drift
/// extraJson/rawJson room) is a schema-v2 follow-up.
class MbRecording {
  const MbRecording({
    required this.mbid,
    required this.title,
    this.artists = const [],
    this.album,
    this.albumMbid,
    this.artistMbidsJoined,
    this.artistCreditJoined,
    this.year,
    this.trackNumber,
    this.discNumber,
    this.score = 0,
  });

  final String mbid;
  final String title;
  final List<String> artists;
  final String? album;
  final String? albumMbid;
  final String? artistMbidsJoined;
  final String? artistCreditJoined;
  final int? year;
  final int? trackNumber;
  final int? discNumber;
  final double score;

  /// Artist credit with joinphrases, falling back to a plain join of
  /// [artists] for hand-built candidates.
  String get artistDisplay {
    final joined = artistCreditJoined?.trim() ?? '';
    if (joined.isNotEmpty) return joined;
    return artists.join(', ');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MbRecording &&
          other.mbid == mbid &&
          other.title == title &&
          _sameStrings(other.artists, artists) &&
          other.album == album &&
          other.albumMbid == albumMbid &&
          other.artistMbidsJoined == artistMbidsJoined &&
          other.artistCreditJoined == artistCreditJoined &&
          other.year == year &&
          other.trackNumber == trackNumber &&
          other.discNumber == discNumber &&
          other.score == score;

  @override
  int get hashCode => Object.hash(
    mbid,
    title,
    Object.hashAll(artists),
    album,
    albumMbid,
    artistMbidsJoined,
    artistCreditJoined,
    year,
    trackNumber,
    discNumber,
    score,
  );

  @override
  String toString() =>
      'MbRecording($mbid, $title, $artistDisplay, album: $album, '
      'year: $year, track: $trackNumber, disc: $discNumber, '
      'score: $score)';
}

bool _sameStrings(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

int? _mbYear(Object? value) {
  final text = (value as String?)?.trim() ?? '';
  if (text.length < 4) return null;
  final year = int.tryParse(text.substring(0, 4));
  return year != null && year > 0 ? year : null;
}

/// Pure parser for a MusicBrainz recording-search JSON body
/// (`recordings[]` with `inc=artists+releases`). Defensive throughout:
/// malformed entries are skipped or defaulted, never thrown on, so one
/// odd candidate cannot sink the rest.
List<MbRecording> parseMbRecordings(Map<String, dynamic> json) {
  final recordings = json['recordings'];
  if (recordings is! List) return const [];

  final out = <MbRecording>[];
  for (final raw in recordings) {
    final rec = _asMap(raw);
    final mbid = rec['id'] as String? ?? '';
    if (mbid.isEmpty) continue;

    // Artist credits: names in order, joinphrase kept between them.
    final artists = <String>[];
    final artistMbids = <String>[];
    final credit = StringBuffer();
    final credits = rec['artist-credit'];
    if (credits is List) {
      for (final rawCredit in credits) {
        final entry = _asMap(rawCredit);
        final artist = _asMap(entry['artist']);
        final name =
            (entry['name'] as String?) ?? artist['name'] as String? ?? '';
        if (name.trim().isNotEmpty) artists.add(name.trim());
        final artistMbid = artist['id'] as String? ?? '';
        if (artistMbid.isNotEmpty) artistMbids.add(artistMbid);
        credit
          ..write(name)
          ..write(entry['joinphrase'] as String? ?? '');
      }
    }
    final creditJoined = credit.toString().trim();

    // First release supplies album + (when the payload carries media
    // tracks) the position of this recording on that release.
    String? album;
    String? albumMbid;
    int? trackNumber;
    int? discNumber;
    final releases = rec['releases'];
    Map<String, dynamic>? release;
    if (releases is List && releases.isNotEmpty) {
      release = _asMap(releases.first);
      album = (release['title'] as String?)?.trim();
      if (album != null && album.isEmpty) album = null;
      albumMbid = release['id'] as String?;
      if (albumMbid != null && albumMbid.isEmpty) albumMbid = null;

      final media = release['media'];
      if (media is List) {
        for (var m = 0; m < media.length && trackNumber == null; m++) {
          final tracks = _asMap(media[m])['tracks'];
          if (tracks is! List) continue;
          for (final rawTrack in tracks) {
            final track = _asMap(rawTrack);
            final recordingId =
                _asMap(track['recording'])['id'] as String? ?? '';
            if (recordingId != mbid) continue;
            trackNumber =
                int.tryParse('${track['position'] ?? ''}') ??
                int.tryParse('${track['number'] ?? ''}'.split('/').first);
            discNumber = m + 1;
            break;
          }
        }
      }
    }

    out.add(
      MbRecording(
        mbid: mbid,
        title: rec['title'] as String? ?? '',
        artists: artists,
        album: album,
        albumMbid: albumMbid,
        artistMbidsJoined: artistMbids.isEmpty ? null : artistMbids.join(','),
        artistCreditJoined: creditJoined.isEmpty ? null : creditJoined,
        year: _mbYear(rec['first-release-date']) ?? _mbYear(release?['date']),
        trackNumber: trackNumber,
        discNumber: discNumber,
        score: (rec['score'] as num?)?.toDouble() ?? 0,
      ),
    );
  }
  return out;
}

/// Fill-missing apply: returns [t] with ONLY its missing/unknown fields
/// taken from [r] — title/artist/album that are empty or a placeholder
/// (see [mbMissingValues]), year/number/disc that are 0. Non-empty user
/// values are never overwritten. MBIDs from [r] are not persisted (see
/// [MbRecording]); this is a lookup-only assist in v1.
Track applyMbFillMissing(Track t, MbRecording r) {
  final artist = r.artistDisplay.trim();
  final album = r.album?.trim() ?? '';
  return t.copyWith(
    title: _isMissing(t.title) && r.title.trim().isNotEmpty
        ? r.title.trim()
        : null,
    artist: _isMissing(t.artist) && artist.isNotEmpty ? artist : null,
    album: _isMissing(t.album) && album.isNotEmpty ? album : null,
    year: t.year == 0 && r.year != null && r.year! > 0 ? r.year : null,
    number: t.number == 0 && r.trackNumber != null && r.trackNumber! > 0
        ? r.trackNumber
        : null,
    disc: t.disc == 0 && r.discNumber != null && r.discNumber! > 0
        ? r.discNumber
        : null,
  );
}

/// Minimal MusicBrainz recording-search client.
///
/// [minInterval] defaults to [mbDefaultMinInterval]; [clock]/[delay] are
/// injectable so tests can prove the spacing without real waiting.
/// Requests are serialized through a slot chain (the catalog lyrics
/// guard pattern): each call waits until at least [minInterval] has
/// passed since the previous call's slot, so back-to-back searches
/// cannot burst past the 1 req/s policy.
class MusicBrainz {
  MusicBrainz(
    this.http, {
    this.minInterval = mbDefaultMinInterval,
    DateTime Function()? clock,
    Future<void> Function(Duration)? delay,
  }) : _now = clock ?? DateTime.now,
       _delay = delay ?? ((d) => Future<void>.delayed(d));

  final Dio http;
  final Duration minInterval;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;

  DateTime? _lastCallAt;
  Future<void> _slotChain = Future<void>.value();

  Future<void> _awaitSlot() {
    final run = _slotChain.then((_) async {
      final last = _lastCallAt;
      if (last != null) {
        final remaining = minInterval - _now().difference(last);
        if (remaining > Duration.zero) await _delay(remaining);
      }
      _lastCallAt = _now();
    });
    // Keep the chain alive after a failed slot; the caller still sees
    // the error via [run].
    _slotChain = run.catchError((_) {});
    return run;
  }

  /// Searches recordings by [title] (and [artist] when known). Returns
  /// an empty list without a request when neither term is usable.
  /// Throws a catalog `Failure` (via [problem]) on transport errors.
  Future<List<MbRecording>> searchRecording({
    required String title,
    String? artist,
    int limit = 5,
  }) async {
    final query = buildMbRecordingQuery(title: title, artist: artist);
    if (query.isEmpty) return const [];

    await _awaitSlot();
    try {
      final response = await http.get(
        'https://musicbrainz.org/ws/2/recording/',
        queryParameters: {
          'query': query,
          'fmt': 'json',
          'limit': limit.clamp(1, 100),
          'inc': 'artists+releases',
        },
        options: Options(
          headers: {'User-Agent': mbUserAgent, 'Accept': 'application/json'},
        ),
      );
      final data = response.data;
      if (data is! Map) {
        throw const FormatException('MusicBrainz response is not an object');
      }
      return parseMbRecordings(Map<String, dynamic>.from(data));
    } on DioException catch (e) {
      throw problem(e);
    }
  }
}
