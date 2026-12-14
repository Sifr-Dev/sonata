/// Internet Archive client: `advancedsearch.php` fan-out to per-item
/// `metadata/<id>` lookups, picking one playable audio file per item.
///
/// Search returns one page of item docs (identifier/title/creator/
/// year); each item then needs its own metadata request to learn
/// which audio files it carries — the N+1 the pre-rebuild app had,
/// now bounded: at most 4 metadata requests in flight, and a single
/// failing item is skipped instead of failing the whole page.
///
/// Tracks are built directly (the current `Track` has no
/// `archiveTrack` factory): `archive:<identifier>` id,
/// `https://archive.org/download/<id>/<file>` URL, services-img
/// artwork, extension as format, duration parsed from the chosen
/// file's metadata `duration` string ([archiveDurationMs]).
library;

import 'package:dio/dio.dart';

import '../../core/errors.dart';
import '../../domain/track.dart';

/// One page of archive results (structurally the facade's `Page`).
typedef ArchivePage = ({List<Track> tracks, int next, bool more});

const _pageSize = 20;
const _maxInFlight = 4;

/// Parses an Internet Archive duration into milliseconds.
///
/// Accepts the forms the archive emits in file metadata —
/// `M:SS`, `H:MM:SS`, optionally with a fractional part (`3:45.12`) —
/// plus plain second counts: a [num] (seconds) or a bare numeric
/// string. Anything unparsable, empty, or negative yields 0
/// ("unknown"), matching the `Track.ms` convention.
int archiveDurationMs(Object? value) {
  if (value is num) {
    if (value.isNaN || value.isInfinite || value < 0) return 0;
    return (value * 1000).round();
  }
  if (value is! String) return 0;
  final text = value.trim();
  if (text.isEmpty) return 0;
  // Bare seconds: "213" or "213.5".
  final bare = double.tryParse(text);
  if (bare != null) return bare < 0 ? 0 : (bare * 1000).round();
  var totalSeconds = 0.0;
  for (final part in text.split(':')) {
    final seconds = double.tryParse(part.trim());
    if (seconds == null || seconds < 0) return 0;
    totalSeconds = totalSeconds * 60 + seconds;
  }
  return (totalSeconds * 1000).round();
}

/// Preference tier for one metadata file entry, or -1 for non-audio.
///
/// Tier 0 is the archive's transcoded `VBR MP3` (the file every
/// MusOpen-style item carries); then plain MP3, Ogg, FLAC in that
/// order. The tier is read from the entry's `format` when it names a
/// known audio format, and from the file extension otherwise; files
/// matching neither are skipped by the caller.
int _audioTier(Map<String, dynamic> file) {
  final format = (file['format'] as String? ?? '').toUpperCase();
  final name = (file['name'] as String? ?? '').toLowerCase();
  bool has(String needle) => format.contains(needle);
  bool ends(String ext) => name.endsWith(ext);
  if (has('VBR MP3')) return 0;
  if (has('MP3') || ends('.mp3')) return 1;
  if (has('OGG') || ends('.ogg')) return 2;
  if (has('FLAC') || ends('.flac')) return 3;
  return -1;
}

/// Picks the one audio file to play for an archive item: lowest
/// [_audioTier] wins, and within a tier a combined stereo file beats
/// per-channel (`…_L.mp3` / `…_R.flac`) splits — the pre-rebuild
/// app's rule. Returns null when the item carries no MP3/Ogg/FLAC.
Map<String, dynamic>? pickArchiveAudioFile(List<Map<String, dynamic>> files) {
  final channelRank = RegExp(
    r'[._-][LR]\.(mp3|flac|ogg)$',
    caseSensitive: false,
  );
  Map<String, dynamic>? best;
  var bestTier = 1 << 30;
  var bestChannel = 1 << 30;
  for (final file in files) {
    final tier = _audioTier(file);
    if (tier < 0) continue;
    if ((file['name'] as String? ?? '').isEmpty) continue;
    final channel = channelRank.hasMatch(file['name'] as String) ? 1 : 0;
    if (tier < bestTier || (tier == bestTier && channel < bestChannel)) {
      best = file;
      bestTier = tier;
      bestChannel = channel;
    }
  }
  return best;
}

String _text(Object? value) => value is String ? value.trim() : '';

/// Author fields arrive as a string or a list of strings.
String _joinedText(Object? value) {
  if (value is List) {
    return value.map((v) => '$v').where((s) => s.trim().isNotEmpty).join(', ');
  }
  return _text(value);
}

int _yearOf(Object? value) {
  if (value is num) return value.toInt();
  final text = _text(value);
  if (text.isEmpty) return 0;
  return int.tryParse(text.length >= 4 ? text.substring(0, 4) : text) ?? 0;
}

int _sizeOf(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse(_text(value)) ?? 0;
}

/// Builds the [Track] for one advancedsearch doc + its metadata body,
/// or null when the metadata carries no playable audio file.
///
/// Pure: all network work lives in [ArchiveClient]; tests drive this
/// with hand-built fixtures.
Track? trackFromArchiveMetadata({
  required Map<String, dynamic> doc,
  required Object? metadataBody,
}) {
  if (metadataBody is! Map) return null;
  final body = metadataBody.map((k, v) => MapEntry('$k', v));
  final identifier = _text(doc['identifier']).isNotEmpty
      ? _text(doc['identifier'])
      : _text(body['identifier']);
  if (identifier.isEmpty) return null;
  final files = (body['files'] as List? ?? const [])
      .whereType<Map>()
      .map((f) => f.map((k, v) => MapEntry('$k', v)))
      .toList();
  final chosen = pickArchiveAudioFile(files);
  if (chosen == null) return null;
  final fileName = chosen['name'] as String;

  final meta = (body['metadata'] as Map? ?? const {}).map(
    (k, v) => MapEntry('$k', v),
  );
  final title = _text(doc['title']).isNotEmpty
      ? _text(doc['title'])
      : (_text(meta['title']).isNotEmpty
            ? _text(meta['title'])
            : _fileTitle(fileName));
  final artist = _joinedText(doc['creator']).isNotEmpty
      ? _joinedText(doc['creator'])
      : (_joinedText(meta['creator']).isNotEmpty
            ? _joinedText(meta['creator'])
            : 'Unknown artist');
  final genre = _joinedText(meta['genre']);
  final fileMs = archiveDurationMs(chosen['duration'] ?? chosen['length']);
  final ms = fileMs != 0 ? fileMs : archiveDurationMs(meta['duration']);
  final year = _yearOf(doc['year']) != 0
      ? _yearOf(doc['year'])
      : (_yearOf(doc['date']) != 0
            ? _yearOf(doc['date'])
            : (_yearOf(meta['date']) != 0
                  ? _yearOf(meta['date'])
                  : _yearOf(meta['year'])));

  final dot = fileName.lastIndexOf('.');
  return Track(
    id: 'archive:$identifier',
    title: title.isNotEmpty ? title : 'Unknown title',
    artist: artist,
    album: _text(meta['album']),
    genre: genre,
    ms: ms,
    art: 'https://archive.org/services/img/${Uri.encodeComponent(identifier)}',
    format: dot >= 0 && dot < fileName.length - 1
        ? fileName.substring(dot + 1).toUpperCase()
        : '',
    year: year,
    sizeBytes: _sizeOf(chosen['size']),
    url:
        'https://archive.org/download/${Uri.encodeComponent(identifier)}/'
        '${Uri.encodeComponent(fileName)}',
  );
}

/// `01_-_Song.mp3` → `01 Song` (fallback title when no doc title).
String _fileTitle(String fileName) => fileName
    .replaceFirst(RegExp(r'\.(mp3|flac|ogg)$', caseSensitive: false), '')
    .replaceAll(RegExp(r'[_-]+'), ' ')
    .trim();

class ArchiveClient {
  ArchiveClient(this.http);

  final Dio http;

  /// One page of full-length public-domain audio for [query] at
  /// [offset] (page = offset / 20 + 1 on the archive side).
  ///
  /// `next` advances by the number of *docs* returned (not tracks
  /// kept — items without audio are skipped), and `more` compares
  /// that against the response's `numFound`. Throws a [Failure] via
  /// [problem] when the search request itself fails.
  Future<ArchivePage> search(String query, int offset) async {
    final q = query.trim();
    final terms = q.isEmpty ? 'mediatype:audio' : '$q AND mediatype:audio';
    final page = offset ~/ _pageSize + 1;
    final Map<String, dynamic> resp;
    try {
      final response = await http.get(
        'https://archive.org/advancedsearch.php',
        queryParameters: {
          'q': terms,
          'fl[]': const ['identifier', 'title', 'creator', 'year'],
          'rows': _pageSize,
          'page': page,
          'output': 'json',
        },
      );
      final body = response.data;
      if (body is! Map) throw Failure.format;
      final rawResp = body['response'];
      if (rawResp is! Map) throw Failure.format;
      resp = rawResp.map((k, v) => MapEntry('$k', v));
    } on DioException catch (e) {
      throw problem(e);
    }
    final docs = (resp['docs'] as List? ?? const [])
        .whereType<Map>()
        .map((d) => d.map((k, v) => MapEntry('$k', v)))
        .toList();
    final numFound = (resp['numFound'] as num?)?.toInt() ?? docs.length;

    // Bounded fan-out: metadata lookups run in chunks of [_maxInFlight]
    // so a 20-doc page never opens 20 sockets at once; order of docs
    // is preserved across chunks.
    final tracks = <Track>[];
    for (var start = 0; start < docs.length; start += _maxInFlight) {
      final chunk = docs.skip(start).take(_maxInFlight);
      final chunkTracks = await Future.wait(chunk.map(_itemTrack));
      tracks.addAll(chunkTracks.whereType<Track>());
    }
    return (
      tracks: tracks,
      next: offset + docs.length,
      more: offset + docs.length < numFound,
    );
  }

  /// Metadata lookup for one doc; any failure (HTTP, malformed body,
  /// no audio file) yields null so one bad item never fails the page.
  Future<Track?> _itemTrack(Map<String, dynamic> doc) async {
    final identifier = _text(doc['identifier']);
    if (identifier.isEmpty) return null;
    try {
      final response = await http.get(
        'https://archive.org/metadata/${Uri.encodeComponent(identifier)}',
      );
      return trackFromArchiveMetadata(doc: doc, metadataBody: response.data);
    } catch (_) {
      return null;
    }
  }
}
