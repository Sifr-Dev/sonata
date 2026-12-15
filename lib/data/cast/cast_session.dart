/// Transport-agnostic cast session contract shared by the DLNA and
/// Chromecast implementations.
///
/// The [Conductor] drives whichever session is attached: transport
/// calls (play/pause/seek/skips) forward here instead of the local
/// engine, and next/previous/queue-item loads a new track through
/// [playTrack] / [playLocalTrack]. Local files are served over LAN
/// HTTP by both implementations (see `cast_file_server.dart`).
library;

import '../../domain/track.dart';

/// Renderer playback position snapshot (1:1 with the DLNA
/// `getPosition` record the conductor/picker already consume).
typedef CastPosition = ({Duration position, Duration duration, String state});

/// A live casting session against one renderer/receiver.
abstract interface class CastSession {
  /// Human-readable device name for notices/UI.
  String get deviceName;

  /// Last track handed to the renderer (null before first load).
  Track? get currentTrack;

  /// Loads [trackUrl] (with metadata from [track]) on the renderer
  /// and starts playback, optionally seeking to [startAt] first
  /// (the cast-start handoff).
  Future<void> playTrack(String trackUrl, Track track, {Duration? startAt});

  /// Casts a device-local [track] by serving its file over LAN HTTP.
  /// Throws [StateError] for non-file tracks.
  Future<void> playLocalTrack(Track track, {Duration? startAt});

  /// Pauses renderer playback.
  Future<void> pause();

  /// Resumes renderer playback.
  Future<void> resume();

  /// Seeks the renderer to [position].
  Future<void> seek(Duration position);

  /// Current renderer position/duration/state.
  Future<CastPosition> getPosition();

  /// Stops renderer playback and clears the remembered track. The
  /// underlying connection stays open for a following [close] (or a
  /// re-cast on the same session).
  Future<void> stop();

  /// Releases all resources (connection + file server).
  Future<void> close();
}
