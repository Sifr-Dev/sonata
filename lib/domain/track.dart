import 'dart:convert';

/// Reserved playlist names (legacy `Library.likes` / session queue).
///
/// These lists may be created and populated like any other playlist, but
/// [PlaylistRepository.deleteList] (see `lib/data/db/repositories.dart`)
/// refuses to delete them.
const String kLikesList = '♥';
const String kSessionList = '@queue';

/// Where a [Track] comes from, derived from the [Track.id] prefix.
enum TrackSource { device, youtube, server, radio, archive }

/// Alias matching the shorthand used in DESIGN.md ("Source enum").
typedef Source = TrackSource;

/// Immutable track metadata. Value equality over every field, so a track
/// rebuilt from the database compares equal to the original it was
/// written from.
///
/// Field conventions: empty string / 0 means "unknown" for the non-nullable
/// fields. [rating] is null when unknown, otherwise 0..100. [mbids] is null
/// when unknown, otherwise a JSON string `{"recording":..,"album":..,
/// "artists":[..]}`. [bpm]/[bitrate]/[sampleRate] are 0 when unknown
/// (bitrate in kbps, sampleRate in Hz); [replayGainDb] is 0 when unknown.
class Track {
  const Track({
    required this.id,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.albumArtist = '',
    this.composer = '',
    this.genre = '',
    this.ms = 0,
    this.art = '',
    this.folder = '',
    this.format = '',
    this.year = 0,
    this.number = 0,
    this.disc = 0,
    this.modifiedMs = 0,
    this.sizeBytes = 0,
    this.url = '',
    this.file = '',
    this.path = '',
    this.bpm = 0,
    this.bitrate = 0,
    this.sampleRate = 0,
    this.replayGainDb = 0,
    this.rating,
    this.mbids,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final String composer;
  final String genre;

  /// Duration in milliseconds; 0 for live/unknown-length streams.
  final int ms;
  final String art;
  final String folder;
  final String format;
  final int year;
  final int number;
  final int disc;
  final int modifiedMs;
  final int sizeBytes;

  /// Playback/page URL when the source provides one. For YouTube rows this
  /// is the watch page; the stream resolver keys off [id], not this URL.
  final String url;
  final String file;
  final String path;
  final int bpm;
  final int bitrate;
  final int sampleRate;
  final double replayGainDb;

  /// User rating 0..100, null when unknown. Clamped at the parsing/upsert
  /// boundaries ([fromJson], [deviceRow], DB CHECK); direct construction
  /// trusts the caller.
  final int? rating;

  /// MusicBrainz ids as a JSON string, or null when unknown.
  final String? mbids;

  /// Derived from the [id] prefix:
  /// `youtube:` → youtube, `server:` → server (this includes the
  /// `server:jellyfin:<id>` convention — a bare `jellyfin:` prefix is NOT
  /// used), `radio:` → radio, `archive:` → archive, anything else → device.
  TrackSource get source {
    if (id.startsWith('youtube:')) return TrackSource.youtube;
    if (id.startsWith('server:')) return TrackSource.server;
    if (id.startsWith('radio:')) return TrackSource.radio;
    if (id.startsWith('archive:')) return TrackSource.archive;
    return TrackSource.device;
  }

  /// Live stream: a radio track with unknown (0) duration.
  bool get isLive => ms == 0 && source == TrackSource.radio;

  /// Has a real recording duration.
  bool get isFullLength => ms > 0;

  /// [url] when non-empty, otherwise [id] parsed as a URI (device tracks
  /// carry a `content://` MediaStore URI as their id). Falls back to a
  /// path URI for bare ids that do not parse.
  Uri get uri {
    final u = url.trim();
    if (u.isNotEmpty) {
      final parsed = Uri.tryParse(u);
      if (parsed != null) return parsed;
    }
    return Uri.tryParse(id) ?? Uri(path: id);
  }

  static const Object _unset = Object();

  /// Full copy: every field is covered. Pass `rating: null` /
  /// `mbids: null` explicitly to clear those nullable fields (a sentinel
  /// distinguishes "omitted" from "explicitly null").
  Track copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? composer,
    String? genre,
    int? ms,
    String? art,
    String? folder,
    String? format,
    int? year,
    int? number,
    int? disc,
    int? modifiedMs,
    int? sizeBytes,
    String? url,
    String? file,
    String? path,
    int? bpm,
    int? bitrate,
    int? sampleRate,
    double? replayGainDb,
    Object? rating = _unset,
    Object? mbids = _unset,
  }) {
    return Track(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      albumArtist: albumArtist ?? this.albumArtist,
      composer: composer ?? this.composer,
      genre: genre ?? this.genre,
      ms: ms ?? this.ms,
      art: art ?? this.art,
      folder: folder ?? this.folder,
      format: format ?? this.format,
      year: year ?? this.year,
      number: number ?? this.number,
      disc: disc ?? this.disc,
      modifiedMs: modifiedMs ?? this.modifiedMs,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      url: url ?? this.url,
      file: file ?? this.file,
      path: path ?? this.path,
      bpm: bpm ?? this.bpm,
      bitrate: bitrate ?? this.bitrate,
      sampleRate: sampleRate ?? this.sampleRate,
      replayGainDb: replayGainDb ?? this.replayGainDb,
      rating: identical(rating, _unset)
          ? this.rating
          : _clampRating(rating as int?),
      mbids: identical(mbids, _unset) ? this.mbids : mbids as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Track &&
          other.id == id &&
          other.title == title &&
          other.artist == artist &&
          other.album == album &&
          other.albumArtist == albumArtist &&
          other.composer == composer &&
          other.genre == genre &&
          other.ms == ms &&
          other.art == art &&
          other.folder == folder &&
          other.format == format &&
          other.year == year &&
          other.number == number &&
          other.disc == disc &&
          other.modifiedMs == modifiedMs &&
          other.sizeBytes == sizeBytes &&
          other.url == url &&
          other.file == file &&
          other.path == path &&
          other.bpm == bpm &&
          other.bitrate == bitrate &&
          other.sampleRate == sampleRate &&
          other.replayGainDb == replayGainDb &&
          other.rating == rating &&
          other.mbids == mbids;

  @override
  int get hashCode => Object.hashAll([
    id,
    title,
    artist,
    album,
    albumArtist,
    composer,
    genre,
    ms,
    art,
    folder,
    format,
    year,
    number,
    disc,
    modifiedMs,
    sizeBytes,
    url,
    file,
    path,
    bpm,
    bitrate,
    sampleRate,
    replayGainDb,
    rating,
    mbids,
  ]);

  @override
  String toString() => 'Track($id, "$title" — $artist)';

  /// Tolerant JSON decode: missing keys default, numbers may arrive as
  /// strings/doubles, `durationMs`/`track`/`modified`/`size` are accepted
  /// as aliases for `ms`/`number`/`modifiedMs`/`sizeBytes`, [rating] is
  /// clamped to 0..100, and a structured [mbids] map/list is encoded.
  factory Track.fromJson(Map<String, Object?> j) => Track(
    id: _asString(j['id']),
    title: _asString(j['title']),
    artist: _asString(j['artist']),
    album: _asString(j['album']),
    albumArtist: _asString(j['albumArtist']),
    composer: _asString(j['composer']),
    genre: _asString(j['genre']),
    ms: _asInt(j['ms'] ?? j['durationMs'] ?? j['duration']),
    art: _asString(j['art']),
    folder: _asString(j['folder']),
    format: _asString(j['format']),
    year: _asInt(j['year']),
    number: _asInt(j['number'] ?? j['track']),
    disc: _asInt(j['disc']),
    modifiedMs: _asInt(j['modifiedMs'] ?? j['modified']),
    sizeBytes: _asInt(j['sizeBytes'] ?? j['size']),
    url: _asString(j['url']),
    file: _asString(j['file']),
    path: _asString(j['path']),
    bpm: _asInt(j['bpm']),
    bitrate: _asInt(j['bitrate']),
    sampleRate: _asInt(j['sampleRate']),
    replayGainDb: _asDouble(j['replayGainDb']),
    rating: _ratingFrom(j['rating']),
    mbids: _mbidsFrom(j['mbids']),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'album': album,
    'albumArtist': albumArtist,
    'composer': composer,
    'genre': genre,
    'ms': ms,
    'art': art,
    'folder': folder,
    'format': format,
    'year': year,
    'number': number,
    'disc': disc,
    'modifiedMs': modifiedMs,
    'sizeBytes': sizeBytes,
    'url': url,
    'file': file,
    'path': path,
    'bpm': bpm,
    'bitrate': bitrate,
    'sampleRate': sampleRate,
    'replayGainDb': replayGainDb,
    'rating': rating,
    'mbids': mbids,
  };

  /// YouTube search-result row. [videoId] becomes the `youtube:<id>` track
  /// id; [url] is the watch page (the resolver keys off the id).
  factory Track.youtubeRow({
    required String videoId,
    String title = '',
    String artist = '',
    String album = '',
    int lengthSeconds = 0,
    String artUrl = '',
  }) => Track(
    id: 'youtube:$videoId',
    title: title,
    artist: artist,
    album: album,
    ms: lengthSeconds > 0 ? lengthSeconds * 1000 : 0,
    art: artUrl.isNotEmpty
        ? artUrl
        : (videoId.isNotEmpty
              ? 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg'
              : ''),
    url: videoId.isNotEmpty ? 'https://music.youtube.com/watch?v=$videoId' : '',
    format: 'YouTube',
  );

  /// Device (MediaStore scan) row.
  ///
  /// Channel contract — the `sonata/library` MethodChannel `scan` call
  /// returns a list of maps; each map is converted to
  /// `Map<String, Object?>` and passed here. Keys and expected types
  /// (any key may be absent or null; numeric strings are tolerated):
  ///
  /// | key          | type       | maps to    |
  /// |--------------|------------|------------|
  /// | `id`         | int/String | id (see below) |
  /// | `title`      | String?    | title      |
  /// | `artist`     | String?    | artist     |
  /// | `album`      | String?    | album      |
  /// | `albumArtist`| String?    | albumArtist|
  /// | `composer`   | String?    | composer   |
  /// | `genre`      | String?    | genre      |
  /// | `durationMs` | int        | ms         |
  /// | `artUri`     | String?    | art        |
  /// | `folder`     | String?    | folder     |
  /// | `format`     | String?    | format (derived from file extension when empty) |
  /// | `year`       | int        | year       |
  /// | `track`      | int        | number     |
  /// | `disc`       | int        | disc       |
  /// | `modifiedMs` | int        | modifiedMs |
  /// | `sizeBytes`  | int        | sizeBytes  |
  /// | `dataPath`   | String?    | path       |
  /// | `displayName`| String?    | file       |
  ///
  /// `id` handling: an int or all-digit string is a MediaStore `_ID` and
  /// becomes `content://media/external/audio/media/<id>`; a string
  /// containing `://` is used as-is; any other non-empty string is used
  /// as-is. Aliases `ms`, `art`, `number`, `modified`, `size`, `path`,
  /// `file` are also accepted for the corresponding keys. Enrichment
  /// fields (bpm/bitrate/sampleRate/replayGainDb/rating/mbids) are not
  /// part of the scan map and default to unknown.
  factory Track.deviceRow(Map<String, Object?> m) {
    final file = _asString(m['displayName'] ?? m['file']);
    final path = _asString(m['dataPath'] ?? m['path']);
    var format = _asString(m['format']);
    if (format.isEmpty) {
      final name = file.isNotEmpty ? file : path;
      final dot = name.lastIndexOf('.');
      final slash = name.lastIndexOf('/');
      if (dot > slash && dot >= 0 && dot < name.length - 1) {
        format = name.substring(dot + 1).toUpperCase();
      }
    }
    return Track(
      id: _deviceId(m['id']),
      title: _asString(m['title']),
      artist: _asString(m['artist']),
      album: _asString(m['album']),
      albumArtist: _asString(m['albumArtist']),
      composer: _asString(m['composer']),
      genre: _asString(m['genre']),
      ms: _asInt(m['durationMs'] ?? m['ms']),
      art: _asString(m['artUri'] ?? m['art']),
      folder: _asString(m['folder']),
      format: format,
      year: _asInt(m['year']),
      number: _asInt(m['track'] ?? m['number']),
      disc: _asInt(m['disc']),
      modifiedMs: _asInt(m['modifiedMs'] ?? m['modified']),
      sizeBytes: _asInt(m['sizeBytes'] ?? m['size']),
      file: file,
      path: path,
    );
  }
}

/// Formats a duration as `mm:ss`, or `h:mm:ss` at/above one hour.
/// Negative durations are shown by magnitude. Kept here so player,
/// queue and list UIs share one formatter.
String clock(Duration time) {
  final s = time.inSeconds.abs();
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${s >= 3600 ? '${s ~/ 3600}:' : ''}${pad(s ~/ 60 % 60)}:${pad(s % 60)}';
}

/// [clock] for millisecond values such as [Track.ms].
String clockMs(int ms) => clock(Duration(milliseconds: ms));

int? _clampRating(int? v) =>
    v == null ? null : (v < 0 ? 0 : (v > 100 ? 100 : v));

int? _ratingFrom(Object? v) {
  if (v == null) return null;
  if (v is String && v.trim().isEmpty) return null;
  return _clampRating(_asInt(v));
}

String? _mbidsFrom(Object? v) {
  if (v == null) return null;
  if (v is Map || v is List) return jsonEncode(v);
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

String _deviceId(Object? v) {
  if (v == null) return '';
  if (v is num) return 'content://media/external/audio/media/${v.toInt()}';
  final s = v.toString().trim();
  if (s.isEmpty) return '';
  if (s.contains('://')) return s;
  if (RegExp(r'^\d+$').hasMatch(s)) {
    return 'content://media/external/audio/media/$s';
  }
  return s;
}

String _asString(Object? v) {
  if (v == null) return '';
  if (v is String) return v;
  if (v is num && v == v.roundToDouble()) return v.toInt().toString();
  return v.toString();
}

int _asInt(Object? v) {
  if (v == null) return 0;
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) {
    final s = v.trim().split('/').first.trim();
    final i = int.tryParse(s);
    if (i != null) return i;
    return double.tryParse(s)?.round() ?? 0;
  }
  return 0;
}

double _asDouble(Object? v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  if (v is String) {
    final s = v.trim();
    final direct = double.tryParse(s);
    if (direct != null) return direct;
    final m = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(s);
    return m == null ? 0 : double.parse(m.group(0)!);
  }
  return 0;
}
