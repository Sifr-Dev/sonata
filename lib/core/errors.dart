/// Failure taxonomy shared by every network/catalog client.
///
/// Clients throw a [Failure] *value* (not an exception type) so UI code
/// can switch on a small, stable vocabulary and show one honest message
/// per case. [problem] is the single mapping from transport errors to
/// that vocabulary — same semantics as the pre-rebuild app
/// (`archive-v0.9.7-wip`): connection failures are [Failure.offline],
/// timeouts are [Failure.timeout], HTTP 401/403 [Failure.access],
/// 404 [Failure.missing], 429 [Failure.limit], everything else from
/// the transport is [Failure.server], and non-Dio errors (malformed
/// payloads, programming errors in parsers) are [Failure.format].
library;

import 'package:dio/dio.dart';

enum Failure {
  /// No connection at all (DNS/socket unreachable).
  offline,

  /// Connect/send/receive/transform deadline exceeded.
  timeout,

  /// The server answered something unexpected (5xx, no status, …).
  server,

  /// Credentials missing/rejected, or the feature is not configured.
  access,

  /// Rate limited (HTTP 429).
  limit,

  /// Payload could not be understood (or a non-network error occurred).
  format,

  /// The requested thing does not exist (HTTP 404).
  missing,

  /// Playback could not start / continued (reserved for the audio layer).
  playback,

  /// Local storage failure (reserved for the data layer).
  storage,
}

/// Maps any thrown transport/parse error onto the [Failure] vocabulary.
///
/// A [Failure] passes through unchanged, so re-wrapping at each layer
/// is safe. Dio connection errors become [Failure.offline]; the four
/// timeout kinds become [Failure.timeout]; otherwise the HTTP status
/// decides (401/403 → [Failure.access], 404 → [Failure.missing],
/// 429 → [Failure.limit], anything else → [Failure.server]).
/// Non-Dio errors are [Failure.format].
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
