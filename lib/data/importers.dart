/// Import hub for listening-history / liked-song exports from other
/// services (Spotify, Last.fm, ListenBrainz, YouTube Takeout, Apple
/// Music).
///
/// Pure Dart only: bytes/String in -> normalized [ImportPlan] out.
/// No Flutter, no database, no file-system access. Parsers never throw
/// on malformed input — a bad entry is skipped, and a wholly unreadable
/// document yields an empty plan ([ImportKind.unknown] when even the
/// format cannot be sniffed by [detectImport]).
///
/// Assumed export shapes (best-effort, tolerant of variants):
///
/// - Spotify `Streaming_History_Audio_*.json`: JSON array of objects
///   with `ts` (ISO-8601), `master_metadata_track_name`,
///   `master_metadata_album_artist_name`,
///   `master_metadata_album_album_name`, `ms_played`. Older exports'
///   `track_name`/`artist_name`/`album_name` keys are also accepted.
///   Podcast episodes (`episode_show_name`/`episode_name` non-null)
///   and null-track rows are skipped.
/// - Spotify `Liked_Songs.json`: `{"tracks": [{"track": {"name": …,
///   "artists": [{"name": …}], "album": {"name": …}}}]}` -> liked keys.
/// - Last.fm scrobble CSV: header-less `artist,album,track,date[,duration]`
///   or the same columns with a header row (matched by column name).
///   Dates such as `14 Feb 2024, 21:03` (see [parseListenDate]).
/// - ListenBrainz: `{"payload": {"listens": [{"listened_at": EPOCH_S,
///   "track_metadata": {"track_name": …, "artist_name": …,
///   "release_name": …}}]}}`; flat `{"listens": […]}` / bare arrays are
///   accepted too. Playlist (Troi/JSPF) JSON:
///   `{"playlist": {"title": …, "track": [{"title": …, "creator": …,
///   "album": …, "identifier": [{"identifier": "URL"}]}]}}` —
///   `track`/`tracks`, `creator`/`artist_name`, and string-or-object
///   identifiers are all tolerated; YouTube watch URLs found in an
///   identifier become `videoId`s.
/// - YouTube Takeout watch history (`watch-history.json`): array of
///   `{"title": "Watched …", "titleUrl": "https://www.youtube.com/watch?v=…",
///   "time": "ISO-8601", "subtitles": [{"name": "CHANNEL"}]}`.
///   A leading `Watched ` (or the Arabic equivalent) is stripped.
///   `watch-history.html` is parsed DOM-lessly: watch anchors give the
///   video id + title, the following channel anchor the artist, and a
///   `14 Feb 2024, 21:03:07 UTC`-style date the listen time. A file
///   whose name contains "liked" is treated as *liked videos* and
///   becomes a single `YouTube Liked` playlist instead of listens.
/// - Apple Music `Apple_Music_Play_History.csv`: columns are probed by
///   (case-insensitive) header name — date ~ `date|time|timestamp`,
///   title ~ `title|track|song|name`, artist ~ `artist|performer|channel`,
///   album ~ `album|collection|release`, duration ~ `duration|length|…`.
///   Header-less files fall back to positional
///   `date,title,artist,album[,duration]`.
///
/// Dates are parsed manually ([parseListenDate]) with no `intl`
/// assumption; naive dates are interpreted as local time, `Z`-suffixed
/// timestamps as UTC.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Where an import came from (sniffed by [detectImport]).
enum ImportKind {
  spotifyHistory,
  spotifyLiked,
  lastFm,
  listenBrainz,
  listenBrainzPlaylist,
  youtubeHistory,
  youtubeLiked,
  appleMusic,
  unknown,
}

/// One normalized play (or liked-song / playlist entry).
///
/// [playedSec] is how long the play actually lasted when the source
/// says so (Spotify `ms_played`); [durationSec] is the track's full
/// length when known. Both are nullable — the applier falls back to
/// `playedSec ?? durationSec ?? 30`.
class ImportedListen {
  const ImportedListen({
    this.artist,
    this.title,
    this.album,
    this.listenedAtMs,
    this.durationSec,
    this.playedSec,
    this.videoId,
  });

  final String? artist;
  final String? title;
  final String? album;

  /// Epoch milliseconds of the play when the source carries a date.
  final int? listenedAtMs;

  /// Full track length in seconds, when known.
  final int? durationSec;

  /// Seconds actually played, when known (`ms_played` on Spotify).
  final int? playedSec;

  /// YouTube video id (11 chars) for Takeout / identifier-based rows.
  final String? videoId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImportedListen &&
          other.artist == artist &&
          other.title == title &&
          other.album == album &&
          other.listenedAtMs == listenedAtMs &&
          other.durationSec == durationSec &&
          other.playedSec == playedSec &&
          other.videoId == videoId;

  @override
  int get hashCode => Object.hash(
    artist,
    title,
    album,
    listenedAtMs,
    durationSec,
    playedSec,
    videoId,
  );

  @override
  String toString() =>
      'ImportedListen(artist: $artist, title: $title, album: $album, '
      'listenedAtMs: $listenedAtMs, durationSec: $durationSec, '
      'playedSec: $playedSec, videoId: $videoId)';
}

/// A named playlist from an export (ListenBrainz/Troi, YouTube liked
/// videos). [items] reuse [ImportedListen]; `listenedAtMs` is usually
/// null for playlist entries.
class ImportedPlaylist {
  const ImportedPlaylist({required this.name, required this.items});

  final String name;
  final List<ImportedListen> items;
}

/// The normalized result of parsing one export file.
class ImportPlan {
  const ImportPlan({
    required this.source,
    this.listens = const [],
    this.playlists = const [],
    this.likedKeys = const {},
  });

  /// Sniffed source format ([ImportKind.unknown] for unreadable input).
  final ImportKind source;

  /// Chronological-as-exported plays (YouTube/Spotify/Last.fm/LB/Apple).
  final List<ImportedListen> listens;

  /// Named playlists (ListenBrainz playlists, YouTube liked videos).
  final List<ImportedPlaylist> playlists;

  /// Liked-songs keys in [matchKey] form (`artist|title`, normalized).
  final Set<String> likedKeys;

  bool get isEmpty => listens.isEmpty && playlists.isEmpty && likedKeys.isEmpty;

  /// Total playlist entries across [playlists].
  int get playlistItemCount =>
      playlists.fold(0, (sum, p) => sum + p.items.length);
}

// --- Normalization / matching -------------------------------------------

const _foldA = 'àáâãäåāăąǎȁȃạảấầẩẫậắằẳẵặ';
const _foldE = 'èéêëēĕėęěȅȇẹẻẽếềểễệ';
const _foldI = 'ìíîïĩīĭįıịỉ';
const _foldO = 'òóôõöøōŏőơȍȏọỏốồổỗộớờởỡợ';
const _foldU = 'ùúûüũūŭůűųụủứừửữự';
const _foldY = 'ýÿŷỳỵỷỹ';
const _foldN = 'ñńņňŋ';
const _foldC = 'çćĉċč';
const _foldS = 'śŝşšșſ';
const _foldZ = 'źżž';
const _foldG = 'ĝğġģ';
const _foldH = 'ĥħ';
const _foldJ = 'ĵ';
const _foldK = 'ķ';
const _foldL = 'ĺļľŀł';
const _foldR = 'ŕŗř';
const _foldT = 'ŧț';
const _foldD = 'ďđð';

final _punctuation = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final _apostrophe = RegExp(r"['’‘ʻ′´`]");
final _bracketFeat = RegExp(
  r'[\(\[]\s*(?:feat\.?|featuring|ft\.?)\b[^\)\]]*[\)\]]',
);
final _bracketRemaster = RegExp(
  r'[\(\[][^\)\]]*\bremaster(?:ed)?\b[^\)\]]*[\)\]]',
);
final _trailingFeat = RegExp(r'\s*-?\s*(?:feat\.?|featuring|ft\.?)\s+.*$');
final _trailingRemaster = RegExp(r'(?:\s+-\s+.*)?\bremaster(?:ed)?\b.*$');

String _foldDiacritics(String s) {
  final out = StringBuffer();
  for (final rune in s.runes) {
    final ch = String.fromCharCode(rune);
    switch (ch) {
      case 'æ':
        out.write('ae');
      case 'œ':
        out.write('oe');
      case 'ß':
        out.write('ss');
      case 'þ':
        out.write('th');
      default:
        if (_foldA.contains(ch)) {
          out.write('a');
        } else if (_foldE.contains(ch)) {
          out.write('e');
        } else if (_foldI.contains(ch)) {
          out.write('i');
        } else if (_foldO.contains(ch)) {
          out.write('o');
        } else if (_foldU.contains(ch)) {
          out.write('u');
        } else if (_foldY.contains(ch)) {
          out.write('y');
        } else if (_foldN.contains(ch)) {
          out.write('n');
        } else if (_foldC.contains(ch)) {
          out.write('c');
        } else if (_foldS.contains(ch)) {
          out.write('s');
        } else if (_foldZ.contains(ch)) {
          out.write('z');
        } else if (_foldG.contains(ch)) {
          out.write('g');
        } else if (_foldH.contains(ch)) {
          out.write('h');
        } else if (_foldJ.contains(ch)) {
          out.write('j');
        } else if (_foldK.contains(ch)) {
          out.write('k');
        } else if (_foldL.contains(ch)) {
          out.write('l');
        } else if (_foldR.contains(ch)) {
          out.write('r');
        } else if (_foldT.contains(ch)) {
          out.write('t');
        } else if (_foldD.contains(ch)) {
          out.write('d');
        } else {
          out.write(ch);
        }
    }
  }
  return out.toString();
}

/// Normalizes one match-key part: lowercases, folds common Latin
/// diacritics to ASCII, drops `feat.`/remaster qualifiers (bracketed
/// or trailing), turns `&` into `and`, drops apostrophes, and collapses
/// every remaining run of non-letter/non-digit characters (Unicode
/// letters such as Arabic are kept) to a single space.
String normalizeMatchPart(String? value) {
  var s = _foldDiacritics((value ?? '').trim().toLowerCase());
  s = s.replaceAll(_bracketFeat, ' ');
  s = s.replaceAll(_bracketRemaster, ' ');
  s = s.replaceAll(_trailingFeat, '');
  // Only strip a trailing remaster clause when something precedes it
  // (a title that *is* "Remastered" stays intact-ish rather than empty
  // when it is the whole title with a preceding "- …" qualifier).
  final remaster = _trailingRemaster.firstMatch(s);
  if (remaster != null && remaster.start > 0) {
    s = s.substring(0, remaster.start);
  }
  s = s.replaceAll('&', ' and ');
  s = s.replaceAll(_apostrophe, '');
  s = s.replaceAll(_punctuation, ' ');
  return s.trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// The matching key for a (artist, title) pair: `artist|title` with
/// both parts through [normalizeMatchPart]. A missing artist yields
/// `|title`, which callers can use with a title-only index.
String matchKey(String? artist, String? title) =>
    '${normalizeMatchPart(artist)}|${normalizeMatchPart(title)}';

// --- Small coercion helpers ----------------------------------------------

String? _str(Object? v) {
  if (v is! String) return null;
  final trimmed = v.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _intOf(Object? v) {
  if (v is num) return v.toInt();
  if (v is String) {
    final parsed = int.tryParse(v.trim()) ?? double.tryParse(v.trim());
    return parsed?.toInt();
  }
  return null;
}

Map<String, dynamic>? _mapOf(Object? v) {
  if (v is! Map) return null;
  return {for (final e in v.entries) '${e.key}': e.value};
}

/// A name-ish value that may be a String, a `{name: …}` map, or a list
/// of either (artist lists) — joined with `, `.
String? _nameOf(Object? v) {
  if (v == null) return null;
  if (v is String) return _str(v);
  if (v is Map) return _str(_mapOf(v)?['name'] ?? _mapOf(v)?['title']);
  if (v is List) {
    final parts = <String>[for (final e in v) ?_nameOf(e)];
    return parts.isEmpty ? null : parts.join(', ');
  }
  return null;
}

final _videoQuery = RegExp(r'[?&]v=([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])');
final _videoShort = RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])');

String? _videoIdIn(Object? v) {
  final text = switch (v) {
    String s => s,
    Map map => _str(_mapOf(map)?['identifier'] ?? _mapOf(map)?['url']),
    _ => null,
  };
  if (text == null) return null;
  return _videoQuery.firstMatch(text)?.group(1) ??
      _videoShort.firstMatch(text)?.group(1);
}

/// Parses a duration given as seconds (num/String), a `m:ss` /
/// `h:mm:ss` clock string, or an ISO-8601 `PT#H#M#S` string.
int? parseDurationSec(Object? v) {
  if (v is num) return v.round();
  if (v is! String) return null;
  final s = v.trim();
  if (s.isEmpty) return null;
  final asInt = int.tryParse(s);
  if (asInt != null) return asInt;
  final asDouble = double.tryParse(s);
  if (asDouble != null) return asDouble.round();
  final parts = s.split(':');
  if (parts.length == 2 || parts.length == 3) {
    var seconds = 0;
    var ok = true;
    for (final part in parts) {
      final n = int.tryParse(part.trim());
      if (n == null) {
        ok = false;
        break;
      }
      seconds = seconds * 60 + n;
    }
    if (ok) return seconds;
  }
  final iso = RegExp(
    r'^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?$',
    caseSensitive: false,
  ).firstMatch(s);
  if (iso != null) {
    final h = int.tryParse(iso.group(1) ?? '') ?? 0;
    final m = int.tryParse(iso.group(2) ?? '') ?? 0;
    final sec = double.tryParse(iso.group(3) ?? '') ?? 0;
    return h * 3600 + m * 60 + sec.round();
  }
  return null;
}

// --- Dates ----------------------------------------------------------------

const _months = <String, int>{
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

final _dateDayFirst = RegExp(
  r'^(\d{1,2})\s+([A-Za-z]{3,9})\.?,?\s+(\d{4})'
  r'(?:[,\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([AaPp][Mm])?)?',
);
final _dateMonthFirst = RegExp(
  r'^([A-Za-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})'
  r'(?:[,\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([AaPp][Mm])?)?',
);
final _dateNumeric = RegExp(
  r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4}|\d{2})'
  r'(?:[,\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([AaPp][Mm])?)?',
);
final _epochDigits = RegExp(r'^\d{9,13}$');

int? _makeDateMs(
  int year,
  int month,
  int day,
  String? hourS,
  String? minuteS,
  String? secondS,
  String? amPm,
) {
  var hour = int.tryParse(hourS ?? '') ?? 0;
  final minute = int.tryParse(minuteS ?? '') ?? 0;
  final second = int.tryParse(secondS ?? '') ?? 0;
  if (amPm != null && amPm.isNotEmpty) {
    final pm = amPm.toLowerCase() == 'pm';
    if (pm && hour < 12) hour += 12;
    if (!pm && hour == 12) hour = 0;
  }
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59 || second > 60) {
    return null;
  }
  final dt = DateTime(year, month, day, hour, minute, second);
  // DateTime rolls overflow (31 Feb -> 3 Mar); reject those.
  if (dt.year != year || dt.month != month || dt.day != day) return null;
  return dt.millisecondsSinceEpoch;
}

/// Parses the listen-date strings found in the supported exports:
///
/// - ISO-8601 (`2024-02-14T21:03:00Z`, `2024-02-14 21:03:00`) via
///   [DateTime.tryParse];
/// - `14 Feb 2024, 21:03` / `14 Feb 2024, 21:03:07 UTC` (day-first);
/// - `Feb 14, 2024, 9:03 PM` (month-first, optional AM/PM);
/// - `14/02/2024 21:03` — numeric is assumed **day/month/year**;
/// - bare epoch seconds/milliseconds (9–13 digits).
///
/// Naive dates are local time. Returns epoch milliseconds or null.
int? parseListenDate(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (_epochDigits.hasMatch(s)) {
    final value = int.tryParse(s);
    if (value == null) return null;
    return value < 100000000000 ? value * 1000 : value;
  }
  final iso = DateTime.tryParse(s);
  if (iso != null) return iso.millisecondsSinceEpoch;
  s = s.replaceAll(RegExp(r'\s+(UTC|GMT)$', caseSensitive: false), '');

  final dayFirst = _dateDayFirst.firstMatch(s);
  if (dayFirst != null) {
    final month = _months[dayFirst.group(2)!.toLowerCase().substring(0, 3)];
    if (month == null) return null;
    return _makeDateMs(
      int.parse(dayFirst.group(3)!),
      month,
      int.parse(dayFirst.group(1)!),
      dayFirst.group(4),
      dayFirst.group(5),
      dayFirst.group(6),
      dayFirst.group(7),
    );
  }
  final monthFirst = _dateMonthFirst.firstMatch(s);
  if (monthFirst != null) {
    final month = _months[monthFirst.group(1)!.toLowerCase().substring(0, 3)];
    if (month == null) return null;
    return _makeDateMs(
      int.parse(monthFirst.group(3)!),
      month,
      int.parse(monthFirst.group(2)!),
      monthFirst.group(4),
      monthFirst.group(5),
      monthFirst.group(6),
      monthFirst.group(7),
    );
  }
  final numeric = _dateNumeric.firstMatch(s);
  if (numeric != null) {
    var year = int.parse(numeric.group(3)!);
    if (year < 100) year += 2000;
    return _makeDateMs(
      year,
      int.parse(numeric.group(2)!),
      int.parse(numeric.group(1)!),
      numeric.group(4),
      numeric.group(5),
      numeric.group(6),
      numeric.group(7),
    );
  }
  return null;
}

// --- CSV ------------------------------------------------------------------

/// Minimal CSV reader: quoted fields (commas/newlines inside quotes),
/// `""` escapes, CRLF or LF line endings. Trailing empty line ignored.
List<List<String>> parseCsvRows(String text) {
  final runes = text.runes.toList();
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var dirty = false;

  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    rows.add(row);
    row = <String>[];
    dirty = false;
  }

  for (var i = 0; i < runes.length; i++) {
    final r = runes[i];
    dirty = true;
    if (inQuotes) {
      if (r == 0x22) {
        // '"' — either an escaped "" or the closing quote.
        if (i + 1 < runes.length && runes[i + 1] == 0x22) {
          field.writeCharCode(r);
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.writeCharCode(r);
      }
      continue;
    }
    if (r == 0x22 && field.isEmpty) {
      inQuotes = true;
    } else if (r == 0x2C) {
      endField(); // ','
    } else if (r == 0x0A) {
      endRow(); // '\n'
    } else if (r == 0x0D) {
      // '\r' — swallow; the '\n' (or EOF) ends the row.
      if (i + 1 >= runes.length) endRow();
    } else {
      field.writeCharCode(r);
    }
  }
  if (dirty) endRow();
  return rows;
}

String? _cell(List<String> row, int index) {
  if (index < 0 || index >= row.length) return null;
  final value = row[index].trim();
  return value.isEmpty ? null : value;
}

bool _rowIsBlank(List<String> row) => row.every((c) => c.trim().isEmpty);

/// Normalized header probe: exact match against [names] first (in
/// order), then "header contains name". Returns the column index or -1.
int _headerIndex(List<String> header, List<String> names) {
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final normalized = [for (final h in header) norm(h)];
  for (final name in names) {
    final index = normalized.indexOf(name);
    if (index >= 0) return index;
  }
  for (final name in names) {
    for (var i = 0; i < normalized.length; i++) {
      if (normalized[i].contains(name)) return i;
    }
  }
  return -1;
}

// --- Spotify ---------------------------------------------------------------

/// Parses `Streaming_History_Audio_*.json` (see file docs).
ImportPlan parseSpotifyHistory(String text) {
  final listens = <ImportedListen>[];
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return const ImportPlan(source: ImportKind.spotifyHistory);
  }
  if (decoded is! List) {
    return const ImportPlan(source: ImportKind.spotifyHistory);
  }
  for (final entry in decoded) {
    final m = _mapOf(entry);
    if (m == null) continue;
    // Podcast episodes carry episode fields instead of a track.
    if (m['episode_show_name'] != null || m['episode_name'] != null) {
      continue;
    }
    final title = _str(
      m['master_metadata_track_name'] ?? m['track_name'] ?? m['trackName'],
    );
    if (title == null) continue;
    final tsRaw = m['ts'] ?? m['timestamp'] ?? m['time'];
    final listenedAtMs = switch (tsRaw) {
      int v => v < 100000000000 ? v * 1000 : v,
      String s =>
        DateTime.tryParse(s)?.millisecondsSinceEpoch ?? parseListenDate(s),
      _ => null,
    };
    final msPlayed = _intOf(m['ms_played'] ?? m['msPlayed']);
    final durationMs = _intOf(m['duration_ms']);
    listens.add(
      ImportedListen(
        artist: _str(
          m['master_metadata_album_artist_name'] ??
              m['artist_name'] ??
              m['artistName'],
        ),
        title: title,
        album: _nameOf(
          m['master_metadata_album_album_name'] ??
              m['album_name'] ??
              m['album'],
        ),
        listenedAtMs: listenedAtMs,
        durationSec: parseDurationSec(
          m['duration'] ?? (durationMs == null ? null : durationMs ~/ 1000),
        ),
        playedSec: msPlayed == null ? null : msPlayed ~/ 1000,
        videoId:
            _videoIdIn(m['spotify_track_uri']) ?? _videoIdIn(m['track_uri']),
      ),
    );
  }
  return ImportPlan(
    source: ImportKind.spotifyHistory,
    listens: List.unmodifiable(listens),
  );
}

/// Parses `Liked_Songs.json` into [ImportPlan.likedKeys].
ImportPlan parseSpotifyLiked(String text) {
  final keys = <String>{};
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return const ImportPlan(source: ImportKind.spotifyLiked);
  }
  final List rawTracks;
  if (decoded is Map) {
    final tracks = _mapOf(decoded)?['tracks'];
    if (tracks is! List) {
      return const ImportPlan(source: ImportKind.spotifyLiked);
    }
    rawTracks = tracks;
  } else if (decoded is List) {
    rawTracks = decoded;
  } else {
    return const ImportPlan(source: ImportKind.spotifyLiked);
  }
  for (final entry in rawTracks) {
    final wrapper = _mapOf(entry);
    if (wrapper == null) continue;
    final track = _mapOf(wrapper['track']) ?? wrapper;
    final title = _str(track['name'] ?? track['title']);
    if (title == null) continue;
    final artist =
        _nameOf(track['artists']) ??
        _nameOf(track['artist']) ??
        _nameOf(wrapper['artists']) ??
        _nameOf(wrapper['artist']);
    keys.add(matchKey(artist, title));
  }
  return ImportPlan(
    source: ImportKind.spotifyLiked,
    likedKeys: Set.unmodifiable(keys),
  );
}

// --- Last.fm ---------------------------------------------------------------

/// Parses a Last.fm scrobble CSV (header-less or headed; see docs).
ImportPlan parseLastFm(String text) {
  final rows = parseCsvRows(text).where((r) => !_rowIsBlank(r)).toList();
  if (rows.isEmpty) return const ImportPlan(source: ImportKind.lastFm);

  var artistIdx = 0, albumIdx = 1, trackIdx = 2, dateIdx = 3, durIdx = 4;
  var start = 0;
  final header = rows.first.map((c) => c.toLowerCase()).join(',');
  final isHeader =
      header.contains('artist') &&
      (header.contains('track') || header.contains('title')) &&
      (header.contains('date') || header.contains('timestamp'));
  if (isHeader) {
    start = 1;
    artistIdx = _headerIndex(rows.first, const ['artist', 'performer']);
    albumIdx = _headerIndex(rows.first, const ['album', 'collection']);
    trackIdx = _headerIndex(rows.first, const [
      'track',
      'title',
      'song',
      'name',
    ]);
    dateIdx = _headerIndex(rows.first, const [
      'date',
      'timestamp',
      'time',
      'listenedat',
    ]);
    durIdx = _headerIndex(rows.first, const ['duration', 'length', 'seconds']);
    if (trackIdx < 0 || dateIdx < 0) {
      return const ImportPlan(source: ImportKind.lastFm);
    }
  } else if (rows.first.length < 4) {
    return const ImportPlan(source: ImportKind.lastFm);
  }

  final listens = <ImportedListen>[];
  for (var i = start; i < rows.length; i++) {
    final row = rows[i];
    final title = _cell(row, trackIdx);
    if (title == null) continue;
    final dateText = _cell(row, dateIdx);
    listens.add(
      ImportedListen(
        artist: _cell(row, artistIdx),
        title: title,
        album: _cell(row, albumIdx),
        listenedAtMs: dateText == null ? null : parseListenDate(dateText),
        durationSec: parseDurationSec(_cell(row, durIdx)),
      ),
    );
  }
  return ImportPlan(
    source: ImportKind.lastFm,
    listens: List.unmodifiable(listens),
  );
}

// --- Apple Music -----------------------------------------------------------

/// Parses an Apple Music play-history CSV by probing column names
/// (see file docs for the assumed headers and the positional fallback).
ImportPlan parseAppleMusic(String text) {
  final rows = parseCsvRows(text).where((r) => !_rowIsBlank(r)).toList();
  if (rows.isEmpty) return const ImportPlan(source: ImportKind.appleMusic);

  var dateIdx = 0, titleIdx = 1, artistIdx = 2, albumIdx = 3, durIdx = 4;
  var start = 0;
  var durationMs = false;
  final header = rows.first;
  final probedTitle = _headerIndex(header, const [
    'title',
    'trackname',
    'track',
    'songname',
    'song',
    'name',
  ]);
  final probedDate = _headerIndex(header, const [
    'date',
    'timestamp',
    'time',
    'playedat',
    'listenedat',
  ]);
  if (probedTitle >= 0 && probedDate >= 0) {
    start = 1;
    titleIdx = probedTitle;
    dateIdx = probedDate;
    artistIdx = _headerIndex(header, const [
      'artistname',
      'artist',
      'performer',
      'channel',
    ]);
    albumIdx = _headerIndex(header, const [
      'albumname',
      'album',
      'collectionname',
      'collection',
      'release',
    ]);
    durIdx = _headerIndex(header, const [
      'durationseconds',
      'duration',
      'lengthseconds',
      'length',
      'playduration',
      'millisecondsplayed',
      'msplayed',
      'secondsplayed',
      'totaltime',
    ]);
    final durHeader = durIdx >= 0
        ? header[durIdx].toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')
        : '';
    durationMs = durHeader.contains('millis') || durHeader == 'msplayed';
  } else if (rows.first.length < 3 ||
      parseListenDate(rows.first.first.trim()) == null) {
    // Header-less fallback is positional date,title,… — require the
    // first column to actually look like a date so arbitrary text
    // rows are not misread as plays.
    return const ImportPlan(source: ImportKind.appleMusic);
  }

  final listens = <ImportedListen>[];
  for (var i = start; i < rows.length; i++) {
    final row = rows[i];
    final title = _cell(row, titleIdx);
    if (title == null) continue;
    final dateText = _cell(row, dateIdx);
    var duration = parseDurationSec(_cell(row, durIdx));
    if (durationMs && duration != null) duration = duration ~/ 1000;
    listens.add(
      ImportedListen(
        artist: _cell(row, artistIdx),
        title: title,
        album: _cell(row, albumIdx),
        listenedAtMs: dateText == null ? null : parseListenDate(dateText),
        durationSec: duration,
      ),
    );
  }
  return ImportPlan(
    source: ImportKind.appleMusic,
    listens: List.unmodifiable(listens),
  );
}

// --- ListenBrainz ----------------------------------------------------------

/// Parses a ListenBrainz listen dump (see file docs). `playing_now`
/// entries without `listened_at` are kept with a null date.
ImportPlan parseListenBrainz(String text) {
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return const ImportPlan(source: ImportKind.listenBrainz);
  }
  final List rawListens;
  if (decoded is Map) {
    final map = _mapOf(decoded)!;
    final payload = _mapOf(map['payload']);
    final listens = payload?['listens'] ?? map['listens'];
    if (listens is! List) {
      return const ImportPlan(source: ImportKind.listenBrainz);
    }
    rawListens = listens;
  } else if (decoded is List) {
    rawListens = decoded;
  } else {
    return const ImportPlan(source: ImportKind.listenBrainz);
  }

  final listens = <ImportedListen>[];
  for (final entry in rawListens) {
    final m = _mapOf(entry);
    if (m == null) continue;
    final meta = _mapOf(m['track_metadata']) ?? m;
    final title = _str(
      meta['track_name'] ?? meta['title'] ?? m['track_name'] ?? m['title'],
    );
    if (title == null) continue;
    final at = _intOf(
      m['listened_at'] ?? m['listenedAt'] ?? meta['listened_at'],
    );
    listens.add(
      ImportedListen(
        artist: _str(
          meta['artist_name'] ??
              meta['artist'] ??
              meta['creator'] ??
              m['artist_name'],
        ),
        title: title,
        album: _str(
          meta['release_name'] ??
              meta['album'] ??
              meta['release'] ??
              m['release_name'],
        ),
        listenedAtMs: at == null ? null : (at < 100000000000 ? at * 1000 : at),
        durationSec: parseDurationSec(
          meta['duration'] ?? m['duration'] ?? meta['length'],
        ),
        videoId: _videoIdIn(meta['identifier']) ?? _videoIdIn(m['identifier']),
      ),
    );
  }
  return ImportPlan(
    source: ImportKind.listenBrainz,
    listens: List.unmodifiable(listens),
  );
}

/// Parses a ListenBrainz Troi/JSPF-style playlist (best-effort; see
/// file docs for the assumed shape).
ImportPlan parseListenBrainzPlaylist(String text) {
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return const ImportPlan(source: ImportKind.listenBrainzPlaylist);
  }
  final Map<String, dynamic>? playlistMap;
  final List rawItems;
  if (decoded is Map) {
    final map = _mapOf(decoded)!;
    playlistMap = _mapOf(map['playlist']) ?? map;
    final items = playlistMap['track'] ?? playlistMap['tracks'];
    if (items is! List) {
      return const ImportPlan(source: ImportKind.listenBrainzPlaylist);
    }
    rawItems = items;
  } else if (decoded is List) {
    playlistMap = const {};
    rawItems = decoded;
  } else {
    return const ImportPlan(source: ImportKind.listenBrainzPlaylist);
  }

  final name =
      _str(playlistMap['title'] ?? playlistMap['name']) ??
      'ListenBrainz playlist';
  final items = <ImportedListen>[];
  for (final entry in rawItems) {
    final m = _mapOf(entry);
    if (m == null) continue;
    final nested = _mapOf(m['track']);
    final title = _str(
      m['title'] ??
          m['track_name'] ??
          m['name'] ??
          nested?['title'] ??
          nested?['name'],
    );
    if (title == null) continue;
    String? videoId;
    final identifiers = m['identifier'] ?? nested?['identifier'];
    if (identifiers is List) {
      for (final id in identifiers) {
        videoId = _videoIdIn(id);
        if (videoId != null) break;
      }
    } else {
      videoId = _videoIdIn(identifiers) ?? _videoIdIn(m['url']);
    }
    items.add(
      ImportedListen(
        artist: _nameOf(
          m['creator'] ??
              m['artist_name'] ??
              m['artist'] ??
              nested?['creator'] ??
              nested?['artist_name'],
        ),
        title: title,
        album: _nameOf(
          m['album'] ?? m['release_name'] ?? m['release'] ?? nested?['album'],
        ),
        durationSec: parseDurationSec(m['duration']),
        videoId: videoId,
      ),
    );
  }
  if (items.isEmpty) {
    return const ImportPlan(source: ImportKind.listenBrainzPlaylist);
  }
  return ImportPlan(
    source: ImportKind.listenBrainzPlaylist,
    playlists: List.unmodifiable([
      ImportedPlaylist(name: name, items: List.unmodifiable(items)),
    ]),
  );
}

// --- YouTube Takeout --------------------------------------------------------

String _stripWatched(String title) {
  var s = title.trim();
  // English "Watched X" and the Arabic Takeout prefix.
  for (final prefix in const ['Watched ', 'تمت مشاهدة ']) {
    if (s.toLowerCase().startsWith(prefix.toLowerCase())) {
      s = s.substring(prefix.length).trim();
      break;
    }
  }
  return s;
}

/// Parses the Takeout `watch-history.json` / liked-videos JSON
/// (see file docs). With [liked], the entries become one
/// `YouTube Liked` playlist instead of listens.
ImportPlan parseYoutubeJson(String text, {bool liked = false}) {
  final kind = liked ? ImportKind.youtubeLiked : ImportKind.youtubeHistory;
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return ImportPlan(source: kind);
  }
  if (decoded is! List) return ImportPlan(source: kind);
  final items = <ImportedListen>[];
  for (final entry in decoded) {
    final m = _mapOf(entry);
    if (m == null) continue;
    final rawTitle = _str(m['title']);
    if (rawTitle == null) continue;
    final videoId =
        _videoIdIn(m['titleUrl']) ??
        _videoIdIn(m['url']) ??
        _str(m['videoId']) ??
        _videoIdIn(m['video_id']);
    final watchedPrefix =
        rawTitle.toLowerCase().startsWith('watched ') ||
        rawTitle.startsWith('تمت مشاهدة ');
    // Ads/searches/products carry neither a watch URL nor "Watched …".
    if (videoId == null && !watchedPrefix) continue;
    final title = _stripWatched(rawTitle);
    if (title.isEmpty) continue;
    String? artist;
    final subtitles = m['subtitles'];
    if (subtitles is List && subtitles.isNotEmpty) {
      artist = _nameOf(subtitles.first);
    }
    artist ??= _nameOf(m['artist']) ?? _nameOf(m['channel']);
    final timeRaw = m['time'] ?? m['timestamp'] ?? m['watchedAt'];
    final listenedAtMs = switch (timeRaw) {
      String s => parseListenDate(s),
      num n => n < 100000000000 ? n.toInt() * 1000 : n.toInt(),
      _ => null,
    };
    items.add(
      ImportedListen(
        artist: artist,
        title: title,
        listenedAtMs: listenedAtMs,
        durationSec: parseDurationSec(m['duration']),
        videoId: videoId,
      ),
    );
  }
  if (liked) {
    if (items.isEmpty) return ImportPlan(source: kind);
    return ImportPlan(
      source: kind,
      playlists: List.unmodifiable([
        ImportedPlaylist(
          name: 'YouTube Liked',
          items: List.unmodifiable(items),
        ),
      ]),
    );
  }
  return ImportPlan(source: kind, listens: List.unmodifiable(items));
}

final _anchorPattern = RegExp(
  r'<a\s+[^>]*href\s*=\s*"([^"]+)"[^>]*>(.*?)</a>',
  caseSensitive: false,
  dotAll: true,
);
final _htmlDatePattern = RegExp(
  r'\d{1,2}\s+[A-Za-z]{3,9}\.?,?\s+\d{4}'
  r'(?:,?\s+\d{1,2}:\d{2}(?::\d{2})?\s*(?:[AaPp][Mm])?)?'
  r'|\d{4}-\d{2}-\d{2}[T\s]\d{1,2}:\d{2}(?::\d{2})?',
);
final _numericEntity = RegExp(r'&#(\d+);');
final _hexEntity = RegExp(r'&#[xX]([0-9a-fA-F]+);');
final _namedEntity = RegExp(r'&([A-Za-z]+);');
const _entityNames = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
};

String _decodeHtmlEntities(String s) {
  var out = s.replaceAllMapped(_numericEntity, (match) {
    final code = int.tryParse(match.group(1) ?? '');
    return code == null ? match.group(0)! : String.fromCharCode(code);
  });
  out = out.replaceAllMapped(_hexEntity, (match) {
    final code = int.tryParse(match.group(1) ?? '', radix: 16);
    return code == null ? match.group(0)! : String.fromCharCode(code);
  });
  return out.replaceAllMapped(
    _namedEntity,
    (match) => _entityNames[match.group(1)] ?? match.group(0)!,
  );
}

String _htmlText(String htmlFragment) {
  final text = _decodeHtmlEntities(
    htmlFragment.replaceAll(RegExp(r'<[^>]*>'), ' '),
  );
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _isChannelHref(String href) =>
    href.contains('/channel/') ||
    href.contains('/user/') ||
    href.contains('/c/') ||
    href.contains('youtube.com/@');

/// Parses the Takeout `watch-history.html` DOM-lessly (see file docs).
/// With [liked], the entries become one `YouTube Liked` playlist.
ImportPlan parseYoutubeHtml(String text, {bool liked = false}) {
  final kind = liked ? ImportKind.youtubeLiked : ImportKind.youtubeHistory;
  final anchors = _anchorPattern.allMatches(text).toList();
  final watchIndexes = <int>[
    for (var i = 0; i < anchors.length; i++)
      if (_videoIdIn(anchors[i].group(1)) != null) i,
  ];
  final items = <ImportedListen>[];
  for (var w = 0; w < watchIndexes.length; w++) {
    final match = anchors[watchIndexes[w]];
    final videoId = _videoIdIn(match.group(1))!;
    final title = _stripWatched(_htmlText(match.group(2) ?? ''));
    if (title.isEmpty) continue;
    // The segment until the next watch anchor holds this entry's
    // channel link and date cell.
    final startAnchor = watchIndexes[w];
    final endAnchor = w + 1 < watchIndexes.length
        ? watchIndexes[w + 1]
        : anchors.length;
    String? artist;
    for (var i = startAnchor + 1; i < endAnchor; i++) {
      final href = anchors[i].group(1) ?? '';
      if (_isChannelHref(href)) {
        artist = _str(_htmlText(anchors[i].group(2) ?? ''));
        break;
      }
    }
    final segmentEnd = endAnchor < anchors.length
        ? anchors[endAnchor].start
        : text.length;
    final tail = text.substring(match.end, segmentEnd);
    final dateMatch = _htmlDatePattern.firstMatch(tail);
    items.add(
      ImportedListen(
        artist: artist,
        title: title,
        listenedAtMs: dateMatch == null
            ? null
            : parseListenDate(dateMatch.group(0)!),
        videoId: videoId,
      ),
    );
  }
  if (liked) {
    if (items.isEmpty) return ImportPlan(source: kind);
    return ImportPlan(
      source: kind,
      playlists: List.unmodifiable([
        ImportedPlaylist(
          name: 'YouTube Liked',
          items: List.unmodifiable(items),
        ),
      ]),
    );
  }
  return ImportPlan(source: kind, listens: List.unmodifiable(items));
}

// --- Detection + dispatch ---------------------------------------------------

String _decodeSniff(Uint8List bytes) {
  try {
    return utf8.decode(bytes, allowMalformed: true);
  } catch (_) {
    return '';
  }
}

bool _looksLikeLikedFile(String fileName) {
  final name = fileName.toLowerCase();
  return name.contains('liked') && name.contains('video');
}

/// Sniffs the format of an export file from its content (with an
/// optional file-name hint, used for YouTube liked-videos and Apple).
///
/// Content rules: leading `<` (or an anchor) => YouTube HTML; JSON is
/// classified by its top-level/one-level-down keys (`ts` +
/// `master_metadata_*`, `tracks[].track`, `payload.listens`,
/// `playlist.track`, `titleUrl`/`subtitles`); CSV headers are probed
/// for Last.fm (`artist,album,track,date`) vs Apple (`title|song` +
/// `date|time`), falling back to header-less Last.fm when the 4th
/// column looks like a date. Anything else is [ImportKind.unknown].
ImportKind detectImport(Uint8List bytes, {String? fileName}) {
  final name = (fileName ?? '').toLowerCase();
  final text = _decodeSniff(bytes).replaceFirst('\ufeff', '').trimLeft();
  if (text.isEmpty) return ImportKind.unknown;
  final likedVideos = _looksLikeLikedFile(name);

  if (text.startsWith('<') ||
      (text.contains('<a ') && text.contains('watch?v='))) {
    return likedVideos ? ImportKind.youtubeLiked : ImportKind.youtubeHistory;
  }

  if (text.startsWith('[') || text.startsWith('{')) {
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return ImportKind.unknown;
    }
    if (decoded is List) {
      for (final entry in decoded) {
        final m = _mapOf(entry);
        if (m == null) continue;
        if (m.containsKey('master_metadata_track_name') ||
            m.containsKey('ms_played')) {
          return ImportKind.spotifyHistory;
        }
        if (m.containsKey('titleUrl') || m.containsKey('subtitles')) {
          return likedVideos
              ? ImportKind.youtubeLiked
              : ImportKind.youtubeHistory;
        }
        if (m.containsKey('track_metadata') || m.containsKey('listened_at')) {
          return ImportKind.listenBrainz;
        }
        if (m.containsKey('episode_show_name')) {
          return ImportKind.spotifyHistory;
        }
      }
      if (name.contains('streaming') || name.contains('spotify')) {
        return ImportKind.spotifyHistory;
      }
      return ImportKind.unknown;
    }
    if (decoded is Map) {
      final m = _mapOf(decoded)!;
      final payload = _mapOf(m['payload']);
      if (payload != null && payload['listens'] is List) {
        return ImportKind.listenBrainz;
      }
      if (m['playlist'] is Map || m['playlist'] is List) {
        return ImportKind.listenBrainzPlaylist;
      }
      if (m['listens'] is List) return ImportKind.listenBrainz;
      final tracks = m['tracks'];
      if (tracks is List) {
        for (final entry in tracks) {
          final wrapper = _mapOf(entry);
          final track = wrapper == null ? null : _mapOf(wrapper['track']);
          if (track != null &&
              (track.containsKey('name') || track.containsKey('artists'))) {
            return ImportKind.spotifyLiked;
          }
        }
        if (tracks.isNotEmpty && _mapOf(tracks.first) != null) {
          // A bare {tracks:[…]} that is not a JSPF playlist.
          final first = _mapOf(tracks.first)!;
          if (first.containsKey('name')) return ImportKind.spotifyLiked;
        }
      }
      if (m.containsKey('master_metadata_track_name')) {
        return ImportKind.spotifyHistory;
      }
    }
    return ImportKind.unknown;
  }

  // CSV / plain text.
  final rows = parseCsvRows(text).where((r) => !_rowIsBlank(r)).toList();
  if (rows.isEmpty) return ImportKind.unknown;
  final firstLine = rows.first.map((c) => c.toLowerCase()).join(',');
  if (name.contains('apple')) return ImportKind.appleMusic;
  // Last.fm headed exports are artist,album,track|title,date in order;
  // a title/date header in any other shape is read as Apple Music.
  final cells = rows.first.map((c) => c.trim().toLowerCase()).toList();
  final hasLastFmHeader =
      cells.length >= 4 &&
      cells[0].contains('artist') &&
      cells[1].contains('album') &&
      (cells[2].contains('track') || cells[2].contains('title')) &&
      (cells[3].contains('date') ||
          cells[3].contains('timestamp') ||
          cells[3].contains('time'));
  if (hasLastFmHeader) return ImportKind.lastFm;
  final hasTitleDate =
      (firstLine.contains('title') || firstLine.contains('song')) &&
      (firstLine.contains('date') || firstLine.contains('time'));
  if (hasTitleDate) return ImportKind.appleMusic;
  if (rows.first.length >= 4) {
    final fourth = rows.first[3].trim();
    if (parseListenDate(fourth) != null ||
        RegExp(r'\d{1,2}\s+[A-Za-z]{3,9}\s+\d{4}').hasMatch(fourth)) {
      return ImportKind.lastFm;
    }
  }
  if (name.contains('apple')) return ImportKind.appleMusic;
  if (rows.first.length >= 4 && firstLine.contains(',')) {
    return ImportKind.lastFm;
  }
  return ImportKind.unknown;
}

/// Parses [bytes] according to [detectImport] (pass the picked file's
/// name as [fileName] for YouTube-liked/Apple hints). Never throws;
/// unrecognized input yields an empty plan with
/// [ImportKind.unknown].
ImportPlan parseImport(Uint8List bytes, {String? fileName}) {
  final kind = detectImport(bytes, fileName: fileName);
  final text = _decodeSniff(bytes).replaceFirst('\ufeff', '');
  return switch (kind) {
    ImportKind.spotifyHistory => parseSpotifyHistory(text),
    ImportKind.spotifyLiked => parseSpotifyLiked(text),
    ImportKind.lastFm => parseLastFm(text),
    ImportKind.appleMusic => parseAppleMusic(text),
    ImportKind.listenBrainz => parseListenBrainz(text),
    ImportKind.listenBrainzPlaylist => parseListenBrainzPlaylist(text),
    ImportKind.youtubeHistory => parseYoutubeHtmlOrJson(text),
    ImportKind.youtubeLiked => _likedPlan(text),
    ImportKind.unknown => const ImportPlan(source: ImportKind.unknown),
  };
}

ImportPlan parseYoutubeHtmlOrJson(String text) {
  final trimmed = text.trimLeft();
  if (trimmed.startsWith('<') ||
      (trimmed.contains('<a ') && trimmed.contains('watch?v='))) {
    return parseYoutubeHtml(text);
  }
  return parseYoutubeJson(text);
}

ImportPlan _likedPlan(String text) {
  final trimmed = text.trimLeft();
  if (trimmed.startsWith('<') ||
      (trimmed.contains('<a ') && trimmed.contains('watch?v='))) {
    return parseYoutubeHtml(text, liked: true);
  }
  return parseYoutubeJson(text, liked: true);
}
