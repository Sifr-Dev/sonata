/// Downloads service (N5): saves a streamed [Track] to device storage
/// for offline playback.
///
/// The service is deliberately UI-free (only `dart:io`, Dio, the domain
/// [Track], the YouTube client and the shared [Failure] vocabulary):
/// the caller supplies the [Dio] transport, a [musicDir] resolver that
/// returns the folder downloads should live under, and optionally a
/// [YoutubeClient] used to resolve YouTube tracks. Files are written
/// to `<musicDir>/Sonata/` as `<artist> - <title><ext>` and made
/// visible atomically: the transfer lands in a `<file>.part` sibling
/// which is renamed over the final name only on success, so a failed
/// or interrupted download never leaves a playable-looking partial
/// file behind.
///
/// Source resolution:
/// - YouTube tracks (`youtube:` ids) are resolved through
///   [YoutubeClient.resolveAudio] with the video id from the track id;
///   without a client (or when resolution yields nothing usable) the
///   download throws [DownloadException] instead of falling back to
///   the watch-page URL in [Track.url], which is not a stream.
/// - Every other track uses [Track.url] when it is an http(s) URL.
///   Server tracks already carry authed stream URLs there. Radio
///   tracks with an empty/non-http URL are unresolvable by design.
library;

import 'dart:io';

import 'package:dio/dio.dart';

import '../../core/errors.dart';
import '../../domain/track.dart';
import '../youtube/youtube_client.dart';

/// Audio/container extensions the downloader recognises when picking
/// a file extension (from the URL path first, then the track format).
const Set<String> _knownAudioExtensions = {
  'mp3',
  'flac',
  'm4a',
  'ogg',
  'opus',
  'mp4',
  'webm',
  'wav',
  'aac',
};

/// Maximum length of a sanitized file base name (without extension).
const int _maxBaseNameLength = 120;

/// Base name used when sanitization leaves nothing usable.
const String _fallbackBaseName = 'Untitled';

/// Sanitizes [input] into a safe file base name:
///
/// - `/`, `\`, `:`, `*`, `?`, `"`, `<`, `>`, `|`, and control
///   characters (U+0000–U+001F, U+007F) become `-`;
/// - runs of whitespace collapse to a single space;
/// - leading/trailing spaces, dots and dashes are trimmed (a name
///   made only of those would be empty or a hidden/trailing-dot
///   file);
/// - the result is capped at 120 characters (re-trimmed after the
///   cut);
/// - an empty result falls back to `Untitled`.
String sanitizeDownloadBaseName(String input) {
  var result = input.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1F\x7F]'), '-');
  result = result.replaceAll(RegExp(r'\s+'), ' ').trim();
  result = result
      .replaceAll(RegExp(r'^[\s.\-]+'), '')
      .replaceAll(RegExp(r'[\s.\-]+$'), '');
  if (result.isEmpty) return _fallbackBaseName;
  if (result.length > _maxBaseNameLength) {
    result = result.substring(0, _maxBaseNameLength);
    result = result.replaceAll(RegExp(r'[\s.\-]+$'), '');
    if (result.isEmpty) return _fallbackBaseName;
  }
  return result;
}

/// Picks the extension (including the leading dot) for a download of
/// [track] from [url]:
///
/// 1. the extension of the last URL path segment, when it is a known
///    audio/container extension (query parameters are ignored);
/// 2. otherwise [Track.format] (leading dot stripped, lowercased),
///    when it names a known extension;
/// 3. otherwise `.mp3` — the simple, predictable fallback for
///    extension-less stream URLs (including resolved YouTube audio
///    URLs, whose `videoplayback` paths carry no extension).
String downloadExtensionFor(Track track, String url) {
  final parsed = Uri.tryParse(url.trim());
  if (parsed != null && parsed.pathSegments.isNotEmpty) {
    final last = parsed.pathSegments.last;
    final dot = last.lastIndexOf('.');
    if (dot > 0 && dot < last.length - 1) {
      final ext = last.substring(dot + 1).toLowerCase();
      if (_knownAudioExtensions.contains(ext)) return '.$ext';
    }
  }
  var format = track.format.trim().toLowerCase();
  if (format.startsWith('.')) format = format.substring(1);
  final match = RegExp(r'^[a-z0-9]+').firstMatch(format);
  final formatExt = match?.group(0) ?? '';
  if (_knownAudioExtensions.contains(formatExt)) return '.$formatExt';
  return '.mp3';
}

/// Pure source-URL choice for [track], mirroring the resolution rules
/// in the library doc: YouTube tracks use [youtubeUrl] (the already
/// resolved stream URL — the watch page in [Track.url] is never a
/// download source); other tracks use [Track.url]. Returns the
/// trimmed URL when it is a usable http(s) URL, else null.
String? resolveDownloadSource(Track track, {String? youtubeUrl}) {
  if (track.source == TrackSource.youtube) {
    final candidate = youtubeUrl?.trim() ?? '';
    return _isHttpUrl(candidate) ? candidate : null;
  }
  final candidate = track.url.trim();
  return _isHttpUrl(candidate) ? candidate : null;
}

bool _isHttpUrl(String value) {
  if (value.isEmpty) return false;
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

/// `<sanitized artist> - <sanitized title>` (artist omitted when the
/// track has none, `Untitled` when the title is empty), capped at
/// 120 characters as a whole.
String _baseNameFor(Track track) {
  final artist = track.artist.trim();
  final title = track.title.trim();
  final artistPart = artist.isEmpty ? '' : sanitizeDownloadBaseName(artist);
  final titlePart = title.isEmpty
      ? _fallbackBaseName
      : sanitizeDownloadBaseName(title);
  final combined = artistPart.isEmpty ? titlePart : '$artistPart - $titlePart';
  return sanitizeDownloadBaseName(combined);
}

String _joinPath(String dir, String name) {
  if (dir.endsWith(Platform.pathSeparator) || dir.endsWith('/')) {
    return '$dir$name';
  }
  return '$dir${Platform.pathSeparator}$name';
}

/// First free `<base><ext>` / `<base> (2)<ext>` / … path in [dir].
File _uniqueFile(Directory dir, String base, String ext) {
  var candidate = File(_joinPath(dir.path, '$base$ext'));
  var suffix = 2;
  while (candidate.existsSync()) {
    candidate = File(_joinPath(dir.path, '$base ($suffix)$ext'));
    suffix++;
  }
  return candidate;
}

/// Maps a caught error onto the [Failure] vocabulary: filesystem
/// errors are [Failure.storage]; everything transport-shaped goes
/// through [problem] (404 → [Failure.missing], 401/403 →
/// [Failure.access], timeouts, offline, …).
Failure _failureFor(Object error) {
  if (error is FileSystemException) return Failure.storage;
  return problem(error);
}

Future<void> _deleteIfExists(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } catch (_) {
    // Best-effort cleanup: the original failure is what matters.
  }
}

/// A completed download: the final [file] and its size on disk.
class DownloadResult {
  DownloadResult({required this.file, required this.bytesWritten});

  /// The downloaded file (already renamed from its `.part` sibling).
  final File file;

  /// Bytes written to [file].
  final int bytesWritten;
}

/// Download failure, carrying a user-presentable [message] and, when
/// the cause mapped onto one, the [Failure] vocabulary value (see
/// [problem]) for the caller to localise.
class DownloadException implements Exception {
  const DownloadException(this.message, {this.failure});

  final String message;
  final Failure? failure;

  @override
  String toString() => failure == null
      ? 'DownloadException: $message'
      : 'DownloadException(${failure!.name}): $message';
}

/// Downloads streamed tracks to `<musicDir>/Sonata/` for offline use.
///
/// Construct with the shared [http] transport and a [musicDir]
/// resolver (e.g. one wrapping `getApplicationDocumentsDirectory()`
/// from path_provider, decided by the caller), plus a [youtube]
/// client when YouTube tracks should be downloadable.
class DownloadService {
  DownloadService({required this.http, required this.musicDir, this.youtube});

  /// Shared transport used for the file transfer.
  final Dio http;

  /// Resolves the folder under which the `Sonata/` download folder
  /// is created (injected so tests can use a temp directory).
  final Future<Directory> Function() musicDir;

  /// Optional YouTube stream resolver; YouTube tracks fail with
  /// [DownloadException] when this is null.
  final YoutubeClient? youtube;

  /// Download session folder name under [musicDir].
  static const String folderName = 'Sonata';

  /// Downloads [track] to `<musicDir>/Sonata/<artist> - <title><ext>`
  /// (colliding names gain a ` (2)`, ` (3)`, … suffix) and returns
  /// the resulting [DownloadResult].
  ///
  /// [onProgress], when supplied, receives fractions in `0..1` as
  /// bytes arrive; it is only called when the response carries a
  /// usable content length. The transfer is written to a `.part`
  /// sibling and renamed atomically on success; on any failure the
  /// partial file is deleted and a [DownloadException] is thrown.
  Future<DownloadResult> download(
    Track track, {
    void Function(double progress)? onProgress,
  }) async {
    final url = await _resolveUrl(track);

    final Directory dir;
    try {
      final root = await musicDir();
      dir = Directory(_joinPath(root.path, folderName));
      await dir.create(recursive: true);
    } catch (e) {
      final failure = _failureFor(e);
      throw DownloadException(
        'Could not prepare the download folder (${failure.name}): $e',
        failure: failure,
      );
    }

    final ext = downloadExtensionFor(track, url);
    final file = _uniqueFile(dir, _baseNameFor(track), ext);
    final temp = File('${file.path}.part');

    try {
      await http.download(
        url,
        temp.path,
        onReceiveProgress: (received, total) {
          if (onProgress == null || total <= 0) return;
          onProgress((received / total).clamp(0.0, 1.0));
        },
      );
    } catch (e) {
      await _deleteIfExists(temp);
      final failure = _failureFor(e);
      throw DownloadException(
        'Download failed (${failure.name}): $e',
        failure: failure,
      );
    }

    try {
      await temp.rename(file.path);
    } catch (e) {
      await _deleteIfExists(temp);
      throw DownloadException(
        'Could not save the downloaded file: $e',
        failure: Failure.storage,
      );
    }

    return DownloadResult(file: file, bytesWritten: await file.length());
  }

  Future<String> _resolveUrl(Track track) async {
    if (track.source == TrackSource.youtube) {
      final client = youtube;
      if (client == null) {
        throw const DownloadException(
          'YouTube downloads need a YouTube client, which is not configured.',
          failure: Failure.access,
        );
      }
      const prefix = 'youtube:';
      final videoId = track.id.startsWith(prefix)
          ? track.id.substring(prefix.length).trim()
          : '';
      if (videoId.isEmpty) {
        throw const DownloadException(
          'YouTube track is missing its video id.',
          failure: Failure.missing,
        );
      }
      final String? resolvedUrl;
      try {
        resolvedUrl = await client.resolveAudio(videoId);
      } catch (e) {
        final failure = _failureFor(e);
        throw DownloadException(
          'Could not resolve the YouTube audio stream (${failure.name}): $e',
          failure: failure,
        );
      }
      final url = resolveDownloadSource(track, youtubeUrl: resolvedUrl);
      if (url == null) {
        throw const DownloadException(
          'Could not resolve a downloadable audio URL for this YouTube track.',
          failure: Failure.missing,
        );
      }
      return url;
    }

    final url = resolveDownloadSource(track);
    if (url == null) {
      throw DownloadException(
        'Track has no downloadable http(s) URL (source: ${track.source.name}).',
        failure: Failure.missing,
      );
    }
    return url;
  }
}
