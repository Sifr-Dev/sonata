/// Pure parsing helpers for the Innertube client.
///
/// Everything here is side-effect free: JSON blobs / HTML strings in,
/// plain rows, URLs, segments or chapters out. No network, no Flutter,
/// no Track construction (the client maps rows through
/// `Track.youtubeRow`), which keeps every rule below unit-testable
/// with hand-built fixtures.
library;

import 'dart:convert';

import '../../domain/youtube_quality.dart';

/// One SponsorBlock skip segment, offsets in milliseconds.
typedef Segment = ({int start, int end, String uuid});

final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

bool isValidVideoId(String videoId) => _videoIdPattern.hasMatch(videoId);

/// `4:11:04` / `12:34` style length labels to seconds (0 when malformed).
int ytLengthSeconds(String label) {
  var seconds = 0;
  for (final part in label.trim().split(':')) {
    final value = int.tryParse(part.trim());
    if (value == null) return 0;
    seconds = seconds * 60 + value;
  }
  return seconds;
}

// ---------------------------------------------------------------------------
// Small tolerant accessors over decoded JSON.
// ---------------------------------------------------------------------------

Map<String, dynamic>? _stringMap(dynamic value) =>
    value is Map ? value.map((k, v) => MapEntry('$k', v)) : null;

/// Walks nested maps/lists along [path]; null when any step is absent.
dynamic _at(dynamic node, List<Object> path) {
  var current = node;
  for (final step in path) {
    if (current is Map) {
      current = current[step];
    } else if (current is List &&
        step is int &&
        step >= 0 &&
        step < current.length) {
      current = current[step];
    } else {
      return null;
    }
    if (current == null) return null;
  }
  return current;
}

int? _itagOf(Map<String, dynamic> format) {
  final raw = format['itag'];
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw);
  return null;
}

int _bitrateOf(Map<String, dynamic> format) =>
    (format['bitrate'] as num?)?.toInt() ?? 0;

/// Plain (non-ciphered) URL only: formats that carry just a
/// `signatureCipher`/`cipher` field have no usable `url` and are skipped.
String? _plainUrl(Map<String, dynamic> format) {
  final url = format['url'];
  return url is String && url.isNotEmpty ? url : null;
}

bool _mimeStartsWith(Map<String, dynamic> format, String prefix) {
  final mime = format['mimeType'] ?? format['mime'];
  return mime is String && mime.startsWith(prefix);
}

/// Format maps from every shape the client may see: Innertube nests them
/// under `streamingData` (`adaptiveFormats` plus the muxed `formats`
/// list where itag 18/22 live), Invidious/Piped put lists at the top.
List<Map<String, dynamic>> _formatPool(Map<String, dynamic> json) {
  final pool = <Map<String, dynamic>>[];
  void collect(dynamic list) {
    if (list is! List) return;
    for (final entry in list) {
      final map = _stringMap(entry);
      if (map != null) pool.add(map);
    }
  }

  collect(json['adaptiveFormats']);
  collect(_at(json, ['streamingData', 'adaptiveFormats']));
  collect(json['formats']);
  collect(_at(json, ['streamingData', 'formats']));
  return pool;
}

String? _firstItagUrl(
  Iterable<Map<String, dynamic>> candidates,
  List<int> preferredItags,
) {
  for (final itag in preferredItags) {
    for (final format in candidates) {
      if (_itagOf(format) == itag) {
        final url = _plainUrl(format);
        if (url != null) return url;
      }
    }
  }
  return null;
}

String? _highestBitrateUrl(Iterable<Map<String, dynamic>> candidates) {
  String? bestUrl;
  var bestBitrate = -1;
  for (final format in candidates) {
    final url = _plainUrl(format);
    if (url == null) continue;
    final bitrate = _bitrateOf(format);
    if (bitrate > bestBitrate) {
      bestBitrate = bitrate;
      bestUrl = url;
    }
  }
  return bestUrl;
}

String? _lowestBitrateUrl(Iterable<Map<String, dynamic>> candidates) {
  String? bestUrl;
  var bestBitrate = 1 << 62;
  for (final format in candidates) {
    final url = _plainUrl(format);
    if (url == null) continue;
    final bitrate = _bitrateOf(format);
    if (bitrate < bestBitrate) {
      bestBitrate = bitrate;
      bestUrl = url;
    }
  }
  return bestUrl;
}

/// Preferred itags per codec preference, best first.
List<int> _preferredAudioItags(YtAudioCodec codec) => switch (codec) {
  YtAudioCodec.any => const [251, 141, 140],
  YtAudioCodec.opus => const [251, 250, 249],
  YtAudioCodec.aac => const [140, 141],
};

bool _matchesCodec(Map<String, dynamic> format, YtAudioCodec codec) {
  final mime = (format['mimeType'] ?? format['mime'] ?? '')
      .toString()
      .toLowerCase();
  return switch (codec) {
    YtAudioCodec.any => true,
    YtAudioCodec.opus => mime.contains('opus'),
    YtAudioCodec.aac => mime.contains('aac') || mime.contains('mp4'),
  };
}

/// Quality/codec-aware pick from an audio format pool. [quality]
/// caps bitrate for balanced/dataSaver and inverts the search for
/// lowest; [codec] narrows the pool first (falling back to all
/// audio when nothing matches the requested codec).
String? _pickAudioFromPool(
  List<Map<String, dynamic>> audios,
  YtAudioQuality quality,
  YtAudioCodec codec,
) {
  if (audios.isEmpty) return null;
  var pool = audios.where((f) => _matchesCodec(f, codec)).toList();
  if (pool.isEmpty) pool = audios;
  final preferred = _preferredAudioItags(codec);
  switch (quality) {
    case YtAudioQuality.best:
      return _firstItagUrl(pool, preferred) ?? _highestBitrateUrl(pool);
    case YtAudioQuality.lowest:
      return _lowestBitrateUrl(pool);
    case YtAudioQuality.balanced || YtAudioQuality.dataSaver:
      final cap = quality.maxBitrate!;
      final within = pool.where((f) => _bitrateOf(f) <= cap).toList();
      final scoped = within.isEmpty ? pool : within;
      return _firstItagUrl(scoped, preferred) ?? _highestBitrateUrl(scoped);
  }
}

// ---------------------------------------------------------------------------
// Format picking (Innertube player + Invidious shapes, Piped shapes).
// ---------------------------------------------------------------------------

/// Best plain audio URL from a player/Invidious payload: itag 251 (Opus)
/// first, then 140 (AAC), then the highest-bitrate audio format.
/// [quality]/[codec] apply the user's streaming preferences (see
/// `domain/youtube_quality.dart`); defaults preserve the historical
/// best-pick behavior for existing callers/tests.
String? pickAudioUrl(
  Map<String, dynamic> playerJson, {
  YtAudioQuality quality = YtAudioQuality.best,
  YtAudioCodec codec = YtAudioCodec.any,
}) {
  final audios = _formatPool(playerJson)
      .where((f) => _mimeStartsWith(f, 'audio/') && _plainUrl(f) != null)
      .toList();
  return _pickAudioFromPool(audios, quality, codec);
}

/// Preferred video URL from a player payload: muxed 18, then 22, then
/// the video-only 136/135 tracks (paired with [pickAudioUrl] by the
/// caller when no muxed track exists).
String? pickVideoUrl(Map<String, dynamic> playerJson) {
  final videos = _formatPool(playerJson)
      .where((f) => _mimeStartsWith(f, 'video/') && _plainUrl(f) != null)
      .toList();
  return _firstItagUrl(videos, const [18, 22, 136, 135]);
}

/// Plain audio URL from a Piped `/streams` payload, honoring the
/// user's [quality]/[codec] preferences (defaults: best).
String? pickPipedAudio(
  Map<String, dynamic> streamsJson, {
  YtAudioQuality quality = YtAudioQuality.best,
  YtAudioCodec codec = YtAudioCodec.any,
}) {
  final audios = <Map<String, dynamic>>[];
  final raw = streamsJson['audioStreams'];
  if (raw is List) {
    for (final entry in raw) {
      final map = _stringMap(entry);
      if (map == null || _plainUrl(map) == null) continue;
      final mime = map['mimeType'] ?? map['mime'];
      if (mime is String && !mime.startsWith('audio/')) continue;
      audios.add(map);
    }
  }
  return _pickAudioFromPool(audios, quality, codec);
}

/// Rewrites a YouTube artwork URL to [quality]'s size: i.ytimg
/// size segments (`maxresdefault`/`sddefault`/`hqdefault`/
/// `mqdefault`/`default`) and googleusercontent `=w…-h…` params.
/// [YtArtworkQuality.original] and non-YouTube URLs pass through
/// unchanged (parser output is already the largest available).
String rewriteYtArtworkQuality(String url, YtArtworkQuality quality) {
  if (url.isEmpty || quality == YtArtworkQuality.original) return url;
  final ytimgSize = quality.ytimgSize;
  if (ytimgSize != null && url.contains('i.ytimg.com/vi/')) {
    return url.replaceFirstMapped(
      RegExp(
        r'/(?:maxresdefault|sddefault|hqdefault|mqdefault|default)(\.jpg)',
      ),
      (m) => '/$ytimgSize${m[1]}',
    );
  }
  final width = quality.googleArtWidth;
  if (width != null && url.contains('googleusercontent.com')) {
    return url.replaceFirstMapped(
      RegExp(r'=w\d+(?:-h\d+)?'),
      (m) => '=w$width-h$width',
    );
  }
  return url;
}

/// Muxed video URL from a Piped `/streams` payload: itag 18, then 22.
String? pickPipedVideo(Map<String, dynamic> streamsJson) {
  final videos = <Map<String, dynamic>>[];
  final raw = streamsJson['videoStreams'];
  if (raw is List) {
    for (final entry in raw) {
      final map = _stringMap(entry);
      if (map != null && _plainUrl(map) != null) videos.add(map);
    }
  }
  return videos.isEmpty ? null : _firstItagUrl(videos, const [18, 22]);
}

// ---------------------------------------------------------------------------
// SponsorBlock.
// ---------------------------------------------------------------------------

/// All SponsorBlock category ids Sonata knows (legacy default: all).
const List<String> kSponsorBlockCategoryIds = [
  'sponsor',
  'selfpromo',
  'interaction',
  'intro',
  'outro',
  'preview',
  'hook',
  'filler',
  'music_offtopic',
];

/// Prefs key for the user's SponsorBlock category subset (CSV).
const String kSponsorBlockCategoriesPrefsKey = 'sponsorblock.categories.v1';

/// Resolves stored [raw] CSV prefs to the active category list:
/// unknown ids dropped, duplicates removed; null/empty/all-unknown
/// falls back to [kSponsorBlockCategoryIds] (legacy behavior).
List<String> resolveSponsorBlockCategories(String? raw) {
  if (raw == null || raw.trim().isEmpty) return kSponsorBlockCategoryIds;
  final picked = <String>[];
  for (final part in raw.split(',')) {
    final id = part.trim().toLowerCase();
    if (kSponsorBlockCategoryIds.contains(id) && !picked.contains(id)) {
      picked.add(id);
    }
  }
  return picked.isEmpty ? kSponsorBlockCategoryIds : picked;
}

/// Index of the chapter active at [positionMs] (-1 when before the
/// first chapter or the list is empty).
int chapterIndexAt(List<Chapter> chapters, int positionMs) {
  var active = -1;
  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].startMs <= positionMs) {
      active = i;
    } else {
      break;
    }
  }
  return active;
}

/// Parses a SponsorBlock `skipSegments` response (seconds on the wire,
/// milliseconds out), sorted by start; malformed rows are skipped.
List<Segment> parseSegments(dynamic json) {
  if (json is! List) return const [];
  final out = <Segment>[];
  for (final row in json) {
    final map = _stringMap(row);
    if (map == null) continue;
    final segment = map['segment'];
    final uuid = (map['UUID'] ?? map['uuid'])?.toString() ?? '';
    if (segment is! List ||
        segment.length != 2 ||
        segment[0] is! num ||
        segment[1] is! num ||
        uuid.isEmpty) {
      continue;
    }
    final start = ((segment[0] as num).toDouble() * 1000).round();
    final end = ((segment[1] as num).toDouble() * 1000).round();
    if (end > start) out.add((start: start, end: end, uuid: uuid));
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

// ---------------------------------------------------------------------------
// Watch-page extraction: session warming + description.
// ---------------------------------------------------------------------------

/// visitorData token embedded in watch/embed page HTML, if present.
String? extractVisitorData(String html) =>
    RegExp(r'"visitorData"\s*:\s*"([^"]+)"').firstMatch(html)?.group(1);

/// Builds a `Cookie:` header value from raw `Set-Cookie` strings:
/// `name=value` pairs only, attributes (`Path=`, `HttpOnly`, …) dropped.
String? sessionCookieHeader(Iterable<String> setCookies) {
  final pairs = <String>[];
  for (final raw in setCookies) {
    final pair = raw.split(';').first.trim();
    if (pair.contains('=')) pairs.add(pair);
  }
  return pairs.isEmpty ? null : pairs.join('; ');
}

/// Full authored description from watch-page HTML. Tries the
/// `videoDetails.shortDescription` JSON string first, then the
/// description renderer's `simpleText` form; values are JSON string
/// content, so the capture honours `\"`/`\\` escapes and the result is
/// unescaped. Null when neither shape carries a non-empty description.
String? extractVideoDescription(String html) {
  final patterns = [
    RegExp(r'"shortDescription"\s*:\s*"((?:\\.|[^"\\])*)"'),
    RegExp(r'"description"\s*:\s*\{\s*"simpleText"\s*:\s*"((?:\\.|[^"\\])*)"'),
  ];
  for (final pattern in patterns) {
    for (final match in pattern.allMatches(html)) {
      final decoded = _unquoteJsonString(match.group(1)!);
      if (decoded != null && decoded.trim().isNotEmpty) return decoded;
    }
  }
  return null;
}

String? _unquoteJsonString(String content) {
  try {
    final decoded = jsonDecode('"$content"');
    if (decoded is String) return decoded;
  } catch (_) {
    // Fall through to manual single-pass unescaping (truncated captures).
  }
  try {
    return content.replaceAllMapped(
      RegExp(r'\\(u[0-9a-fA-F]{4}|.)', dotAll: true),
      (match) {
        final escape = match.group(1)!;
        if (escape.startsWith('u')) {
          return String.fromCharCode(int.parse(escape.substring(1), radix: 16));
        }
        return switch (escape) {
          'n' => '\n',
          't' => '\t',
          'r' => '\r',
          'b' => '\b',
          'f' => '\f',
          _ => escape,
        };
      },
    );
  } catch (_) {
    return null;
  }
}

// ---------------------------------------------------------------------------
// Search parsing.
// ---------------------------------------------------------------------------

String _runsText(dynamic node) {
  if (node is String) return node;
  if (node is Map) {
    final simple = node['simpleText'];
    if (simple is String) return simple;
    final runs = node['runs'];
    if (runs is List) {
      return runs
          .map((r) => r is Map ? (r['text'] as String? ?? '') : '')
          .join();
    }
  }
  return '';
}

/// Generic Innertube search rows for `Track.youtubeRow`:
/// `{videoId, title, author, lengthSeconds}`. Walks the renderer tree
/// for `compactVideoRenderer` / `videoRenderer` nodes (the VR videos
/// scope shape), deduped by videoId in document order.
List<Map<String, dynamic>> parseInnerTubeSearch(Map<String, dynamic> json) {
  final out = <Map<String, dynamic>>[];
  final seen = <String>{};
  final stack = <dynamic>[json];
  while (stack.isNotEmpty) {
    final node = stack.removeLast();
    if (node is Map) {
      for (final key in const ['compactVideoRenderer', 'videoRenderer']) {
        final renderer = _stringMap(node[key]);
        if (renderer == null) continue;
        final videoId = renderer['videoId'] as String? ?? '';
        if (videoId.isNotEmpty && seen.add(videoId)) {
          out.add({
            'videoId': videoId,
            'title': _runsText(renderer['title']),
            'author': _runsText(
              renderer['shortBylineText'] ?? renderer['longBylineText'],
            ),
            'lengthSeconds': ytLengthSeconds(_runsText(renderer['lengthText'])),
          });
        }
      }
      // Push reversed so pop order stays document order.
      final values = node.values.toList();
      for (var i = values.length - 1; i >= 0; i--) {
        stack.add(values[i]);
      }
    } else if (node is List) {
      for (var i = node.length - 1; i >= 0; i--) {
        stack.add(node[i]);
      }
    }
  }
  return out;
}

/// Strict YouTube Music *Songs*-scope rows for `Track.youtubeRow`:
/// `{videoId, title, artist, album, lengthSeconds, artUrl, typeLabel}`.
///
/// Acceptance rule (official tracks only, probed against
/// music.youtube.com WEB_REMIX):
///  * a present `musicVideoType` other than `MUSIC_VIDEO_TYPE_ATV`
///    drops the item (UGC/OMV videos, podcast episodes);
///  * a leading type label other than `Song` drops it (Video, Podcast,
///    Episode, Album, Single, EP, Artist, Playlist, Profile, Station);
///  * with no type label the item is kept only when an album segment
///    is present — a run linking to an `MPRE…`/`release_detail`
///    browseId, or a plain segment after the artist segment that is
///    not a views/year/duration segment (songs-scope rows always
///    carry one; videos-scope rows never do);
///  * type-labelled `Song` rows need no album segment;
///  * rows longer than 15 minutes, or with a parenthetical "(… Mix)"
///    title, drop even when Song-labelled — compilations, live sets
///    and DJ mixes leak into the songs scope with a Song label
///    (observed on device: a 1:00:21 "Top 100" row and 6:38 dance-mix
///    rows). "(… Remix)" survives: the pattern needs a word boundary
///    before "mix".
/// Items with a malformed videoId or empty title are skipped; kept
/// rows are deduped by videoId in document order. In the songs scope
/// `flexColumns[1]` is `artist • album • duration`, so album/art are
/// carried on the row.
List<Map<String, dynamic>> parseMusicSearch(Map<String, dynamic> json) {
  final out = <Map<String, dynamic>>[];
  final seen = <String>{};
  final stack = <dynamic>[json];
  while (stack.isNotEmpty) {
    final node = stack.removeLast();
    if (node is Map) {
      final renderer = _stringMap(node['musicResponsiveListItemRenderer']);
      if (renderer != null) {
        final row = _musicSearchRow(renderer);
        if (row != null && seen.add(row['videoId'] as String)) out.add(row);
      }
      final values = node.values.toList();
      for (var i = values.length - 1; i >= 0; i--) {
        stack.add(values[i]);
      }
    } else if (node is List) {
      for (var i = node.length - 1; i >= 0; i--) {
        stack.add(node[i]);
      }
    }
  }
  return out;
}

const _typeLabels = {
  'Song',
  'Video',
  'Podcast',
  'Episode',
  'Album',
  'Single',
  'EP',
  'Artist',
  'Playlist',
  'Profile',
  'Station',
};

final _durationText = RegExp(r'^\d+(?::\d+){1,2}$');
final _viewsText = RegExp(
  r'^[\d.,]+[KMB]?\s+(views|plays)$',
  caseSensitive: false,
);
final _yearText = RegExp(r'^\d{4}$');

String _runText(dynamic run) =>
    run is Map ? (run['text'] as String? ?? '') : '';

String? _runBrowseId(dynamic run) {
  final browseId = _at(run, [
    'navigationEndpoint',
    'browseEndpoint',
    'browseId',
  ]);
  return browseId is String ? browseId : null;
}

List<dynamic> _columnRuns(Map<String, dynamic> renderer, String kind, int i) {
  final columns = renderer[kind];
  if (columns is! List || i < 0 || i >= columns.length) return const [];
  final inner = kind == 'flexColumns'
      ? 'musicResponsiveListItemFlexColumnRenderer'
      : 'musicResponsiveListItemFixedColumnRenderer';
  final runs = _at(columns[i], [inner, 'text', 'runs']);
  return runs is List ? runs : const [];
}

/// One `•`-separated segment of a flex column.
class _Segment {
  _Segment(this.runs);
  final List<dynamic> runs;
  String get text => runs.map(_runText).join().trim();
  bool get hasAlbumLink => runs.any((run) {
    final browseId = _runBrowseId(run);
    return browseId != null &&
        (browseId.startsWith('MPRE') || browseId.contains('release_detail'));
  });
}

List<_Segment> _segmentsOf(List<dynamic> runs) {
  final segments = <_Segment>[];
  var current = <dynamic>[];
  void flush() {
    if (current.isNotEmpty) segments.add(_Segment(current));
    current = <dynamic>[];
  }

  for (final run in runs) {
    if (_runText(run).trim() == '•') {
      flush();
    } else {
      current.add(run);
    }
  }
  flush();
  return segments.where((s) => s.text.isNotEmpty).toList();
}

Map<String, dynamic>? _watchEndpointOf(Map<String, dynamic> renderer) {
  final paths = <List<Object>>[
    [
      'overlay',
      'musicItemThumbnailOverlayRenderer',
      'content',
      'musicPlayButtonRenderer',
      'playNavigationEndpoint',
      'watchEndpoint',
    ],
    ['navigationEndpoint', 'watchEndpoint'],
  ];
  for (final path in paths) {
    final watch = _stringMap(_at(renderer, path));
    if (watch != null) return watch;
  }
  for (final run in _columnRuns(renderer, 'flexColumns', 0)) {
    final watch = _stringMap(_at(run, ['navigationEndpoint', 'watchEndpoint']));
    if (watch != null) return watch;
  }
  return null;
}

String _largestArtUrl(Map<String, dynamic> renderer) {
  final thumbnails = _at(renderer, [
    'thumbnail',
    'musicThumbnailRenderer',
    'thumbnail',
    'thumbnails',
  ]);
  if (thumbnails is! List) return '';
  var best = '';
  var bestWidth = -1;
  for (final thumb in thumbnails) {
    final map = _stringMap(thumb);
    final url = map?['url'];
    if (map == null || url is! String) continue;
    final width = (map['width'] as num?)?.toInt() ?? 0;
    if (best.isEmpty || width >= bestWidth) {
      best = url;
      bestWidth = width;
    }
  }
  return best;
}

/// One strict song row from a `musicResponsiveListItemRenderer`, or
/// null when the item fails the rule on [parseMusicSearch].
Map<String, dynamic>? _musicSearchRow(Map<String, dynamic> renderer) {
  final title = _columnRuns(
    renderer,
    'flexColumns',
    0,
  ).map(_runText).join().trim();
  if (title.isEmpty) return null;

  final watch = _watchEndpointOf(renderer);
  final videoId = watch?['videoId'] as String? ?? '';
  if (!isValidVideoId(videoId)) return null;

  final videoType = _at(watch, [
    'watchEndpointMusicSupportedConfigs',
    'watchEndpointMusicConfig',
    'musicVideoType',
  ]);
  if (videoType is String &&
      videoType.isNotEmpty &&
      videoType != 'MUSIC_VIDEO_TYPE_ATV') {
    return null;
  }

  var segments = _segmentsOf(_columnRuns(renderer, 'flexColumns', 1));
  var typeLabel = '';
  if (segments.length > 1) {
    final first = segments.first;
    final firstRun = first.runs.first;
    if (first.runs.length == 1 &&
        !(firstRun is Map && firstRun['navigationEndpoint'] is Map) &&
        _typeLabels.contains(first.text)) {
      typeLabel = first.text;
      segments = segments.sublist(1);
    }
  }
  if (typeLabel.isNotEmpty && typeLabel != 'Song') return null;

  var artist = '';
  var album = '';
  var albumSegment = false;
  var lengthSeconds = 0;
  for (final segment in segments) {
    final text = segment.text;
    if (segment.hasAlbumLink) {
      albumSegment = true;
      if (album.isEmpty) album = text;
    } else if (_durationText.hasMatch(text)) {
      if (lengthSeconds == 0) lengthSeconds = ytLengthSeconds(text);
    } else if (_viewsText.hasMatch(text) || _yearText.hasMatch(text)) {
      continue;
    } else if (artist.isEmpty) {
      artist = text;
    } else if (album.isEmpty) {
      // Plain album segment after the artist (songs-scope album run
      // without an MPRE browse link).
      album = text;
      albumSegment = true;
    }
  }
  if (typeLabel.isEmpty && !albumSegment) return null;

  if (lengthSeconds == 0) {
    // Duration fallback for shelf shapes outside the probed search
    // response (plays runs in flexColumns[2] never match this).
    final fallbackColumns = <(String, int)>[
      ('fixedColumns', 0),
      ('fixedColumns', 1),
      ('flexColumns', 2),
    ];
    for (final (kind, index) in fallbackColumns) {
      for (final run in _columnRuns(renderer, kind, index)) {
        final text = _runText(run).trim();
        if (_durationText.hasMatch(text)) {
          lengthSeconds = ytLengthSeconds(text);
          break;
        }
      }
      if (lengthSeconds > 0) break;
    }
  }

  // Strictness guard (see library doc): compilations/live sets and
  // DJ mixes can carry a Song label in the songs scope.
  if (lengthSeconds > 900) return null;
  if (_mixTitlePattern.hasMatch(title)) return null;

  return {
    'videoId': videoId,
    'title': title,
    'artist': artist,
    'album': album,
    'lengthSeconds': lengthSeconds,
    'artUrl': _largestArtUrl(renderer),
    'typeLabel': typeLabel,
  };
}

/// Parenthetical mix titles: "(Club Mix)", "(Extended Mix)", … The
/// word boundary keeps "(Remix)" — a legitimate song credit — alive.
final _mixTitlePattern = RegExp(
  r'\(\s*[\w][\w ]*?\bmix\b\s*\)',
  caseSensitive: false,
);

// ---------------------------------------------------------------------------
// Chapters: LOCAL stand-in parser.
//
// MERGE POINT: `lib/domain/chapters.dart` is owned by another wave and
// did not exist when this file was written. When it lands, delete this
// section (`Chapter`, `parseChaptersFromDescription`) and import the
// domain types in youtube_client.dart instead — the signature and
// behaviour below intentionally mirror the domain contract so the swap
// is mechanical.
// ---------------------------------------------------------------------------

/// One chapter marker: title plus start offset ([endMs] null = open end).
class Chapter {
  const Chapter(this.title, this.startMs, {this.endMs});

  final String title;
  final int startMs;
  final int? endMs;

  Duration get start => Duration(milliseconds: startMs);
  Duration? get end => endMs == null ? null : Duration(milliseconds: endMs!);
  int? get durationMs => endMs == null ? null : endMs! - startMs;

  Chapter copyWith({String? title, int? startMs, int? endMs}) => Chapter(
    title ?? this.title,
    startMs ?? this.startMs,
    endMs: endMs ?? this.endMs,
  );

  Map<String, dynamic> toJson() => {
    'title': title,
    'startMs': startMs,
    if (endMs != null) 'endMs': endMs,
  };

  factory Chapter.fromJson(Map<String, dynamic> json) {
    int asInt(Object? v) => v is num ? v.toInt() : 0;
    final rawTitle = json['title'] ?? json['text'];
    final end = json['endMs'] ?? json['end_ms'] ?? json['end'];
    return Chapter(
      rawTitle is String ? rawTitle : '',
      asInt(json['startMs'] ?? json['start_ms'] ?? json['start']),
      endMs: end is num ? end.toInt() : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Chapter &&
      other.title == title &&
      other.startMs == startMs &&
      other.endMs == endMs;

  @override
  int get hashCode => Object.hash(title, startMs, endMs);

  @override
  String toString() =>
      'Chapter($title, $startMs${endMs == null ? '' : '..$endMs'})';
}

final _chapterLine = RegExp(
  r'^\s*(?:[-•*]\s*)?(\d+):([0-5]\d)(?::([0-5]\d))?(?=$|[\s\-–—•:])\s*(.*)$',
);
final _timestampOnly = RegExp(r'^\d+:[0-5]\d(?::[0-5]\d)?$');
final _titleSeparator = RegExp(r'^[-–—•:](?:\s+|$)');

/// Parses YouTube-style chapters from a video description.
///
/// A chapter line starts (after optional spaces and one `-`/`•`/`*`
/// bullet) with `MM:SS` or `H:MM:SS`; the rest of the line is the
/// title. The list is accepted only with at least two titled chapters,
/// strictly increasing starts, and a first start at or before 10 s —
/// otherwise the description is a tracklist/link list, not chapters,
/// and the result is `[]`. Each chapter ends at the next start; with
/// a positive [durationMs] chapters at/after it are dropped and the
/// last chapter ends there. Malformed input never throws.
List<Chapter> parseChaptersFromDescription(String desc, {int? durationMs}) {
  final found = <Chapter>[];
  for (final rawLine in desc.split('\n')) {
    final match = _chapterLine.firstMatch(rawLine.replaceAll('\r', ''));
    if (match == null) continue;
    final head = int.tryParse(match.group(1)!);
    final mid = int.tryParse(match.group(2)!);
    final tail = match.group(3) == null ? null : int.tryParse(match.group(3)!);
    if (head == null ||
        mid == null ||
        (match.group(3) != null && tail == null)) {
      continue;
    }
    final startSeconds = tail != null
        ? head * 3600 + mid * 60 + tail
        : head * 60 + mid;
    final title = (match.group(4) ?? '')
        .trim()
        .replaceFirst(_titleSeparator, '')
        .trim();
    if (title.isEmpty || _timestampOnly.hasMatch(title)) continue;
    found.add(Chapter(title, startSeconds * 1000));
  }

  final limit = durationMs != null && durationMs > 0 ? durationMs : null;
  final chapters = limit == null
      ? found
      : found.where((c) => c.startMs < limit).toList();
  if (chapters.length < 2 || chapters.first.startMs > 10000) return const [];
  for (var i = 1; i < chapters.length; i++) {
    if (chapters[i].startMs <= chapters[i - 1].startMs) return const [];
  }
  return [
    for (var i = 0; i < chapters.length; i++)
      Chapter(
        chapters[i].title,
        chapters[i].startMs,
        endMs: i + 1 < chapters.length
            ? chapters[i + 1].startMs
            : limit != null && limit > chapters[i].startMs
            ? limit
            : null,
      ),
  ];
}
