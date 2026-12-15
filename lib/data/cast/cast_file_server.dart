/// LAN HTTP file server for DLNA casting of local device files.
///
/// A DLNA renderer fetches media over HTTP, so casting a file that
/// lives on this device needs the file served from a URL the renderer
/// can reach. This server binds all IPv4 interfaces on an ephemeral
/// port, serves only explicitly registered files under
/// `/files/<token>`, and honors single-range `Range: bytes=a-b`
/// requests (206 Partial Content) so renderers can seek.
///
/// Audio tracks only in v1 scope terms of content types, but any
/// registered file is served with its extension's media type.
library;

import 'dart:io';

import '../../domain/track.dart';

/// Parses a single-range `Range` header against a body of [length]
/// bytes. Returns the inclusive `[start, end]` byte window, or null
/// when the header is absent/malformed (serve the full body).
/// A [start] beyond the body yields `(-1, -1)` (caller answers 416).
({int start, int end})? parseHttpRange(String? header, int length) {
  if (header == null || length <= 0) return null;
  final trimmed = header.trim();
  if (!trimmed.startsWith('bytes=')) return null;
  final spec = trimmed.substring('bytes='.length).trim();
  if (spec.contains(',')) return null; // multi-range: serve full body
  final dash = spec.indexOf('-');
  if (dash < 0) return null;
  final startText = spec.substring(0, dash).trim();
  final endText = spec.substring(dash + 1).trim();

  int? start;
  int? end;
  if (startText.isEmpty) {
    // Suffix range: last N bytes.
    final suffix = int.tryParse(endText);
    if (suffix == null || suffix <= 0) return null;
    start = suffix >= length ? 0 : length - suffix;
    end = length - 1;
  } else {
    start = int.tryParse(startText);
    if (start == null || start < 0) return null;
    if (start >= length) return (start: -1, end: -1);
    end = endText.isEmpty ? length - 1 : int.tryParse(endText);
    if (end == null || end < start) return null;
    if (end >= length) end = length - 1;
  }
  return (start: start, end: end);
}

/// Content type for a served file path (extension-based, octet-stream
/// fallback).
String castContentTypeFor(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.mp3')) return 'audio/mpeg';
  if (lower.endsWith('.flac')) return 'audio/flac';
  if (lower.endsWith('.m4a') || lower.endsWith('.aac')) return 'audio/mp4';
  if (lower.endsWith('.ogg') || lower.endsWith('.opus')) return 'audio/ogg';
  if (lower.endsWith('.wav')) return 'audio/x-wav';
  if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
  if (lower.endsWith('.webm')) return 'video/webm';
  if (lower.endsWith('.mkv')) return 'video/x-matroska';
  return 'application/octet-stream';
}

/// First private IPv4 address of a non-loopback interface (the one a
/// LAN renderer can reach), or 127.0.0.1 when none is available.
Future<String> lanAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (!addr.isLoopback) return addr.address;
      }
    }
  } catch (_) {
    // Fall through to loopback.
  }
  return '127.0.0.1';
}

/// Serves registered local files to DLNA renderers over LAN HTTP.
class CastFileServer {
  HttpServer? _server;
  Uri? _baseUrl;
  final Map<String, File> _files = {};
  int _counter = 0;

  bool get isRunning => _server != null;

  /// The base URL renderers can reach, after [start].
  Uri? get baseUrl => _baseUrl;

  /// The local [File] backing [track] when it is a servable device
  /// file (MediaStore DATA path, or a `file://` URI), else null.
  static File? localFileFor(Track track) {
    if (track.source != TrackSource.device) return null;
    final path = track.path.trim();
    if (path.isNotEmpty && !path.contains('://')) return File(path);
    final uri = track.uri;
    if (uri.isScheme('file')) return File(uri.toFilePath());
    return null;
  }

  /// Binds the server (idempotent) and returns its base URL.
  Future<Uri> start() async {
    final existing = _baseUrl;
    if (existing != null && _server != null) return existing;
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    _server = server;
    final host = await lanAddress();
    _baseUrl = Uri.parse(
      'http://${host.isEmpty ? '127.0.0.1' : host}:${server.port}',
    );
    server.listen(_handle);
    return _baseUrl!;
  }

  /// Registers [file] for serving and returns its renderer URL.
  Future<Uri> urlFor(File file) async {
    final base = await start();
    final token = 't${_counter++}';
    _files[token] = file;
    return base.resolve('/files/$token');
  }

  /// Registers [track]'s local file; throws [StateError] when the
  /// track is not a servable device file.
  Future<Uri> urlForTrack(Track track) async {
    final file = localFileFor(track);
    if (file == null) {
      throw StateError('Track is not a local file: ${track.id}');
    }
    return urlFor(file);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final segments = request.uri.pathSegments;
      final file = (segments.length == 2 && segments.first == 'files')
          ? _files[segments[1]]
          : null;
      if (file == null || !await file.exists()) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final length = await file.length();
      final range = parseHttpRange(
        request.headers.value(HttpHeaders.rangeHeader),
        length,
      );
      final response = request.response;
      response.headers.set('Accept-Ranges', 'bytes');
      response.headers.set(
        HttpHeaders.contentTypeHeader,
        castContentTypeFor(file.path),
      );
      if (range != null && range.start < 0) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        await response.close();
        return;
      }
      final start = range?.start ?? 0;
      final end = range?.end ?? length - 1;
      if (range != null) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$length',
        );
      }
      response.contentLength = end - start + 1;
      if (request.method.toUpperCase() == 'HEAD') {
        await response.close();
        return;
      }
      await response.addStream(file.openRead(start, end + 1));
      await response.close();
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {
        // Client already gone.
      }
    }
  }

  /// Stops the server and drops every registered file.
  Future<void> close() async {
    _files.clear();
    _baseUrl = null;
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }
}
