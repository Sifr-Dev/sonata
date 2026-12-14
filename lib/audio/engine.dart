/// Playback engine contract (`docs/DESIGN.md`, section PlaybackEngine).
///
/// The UI and the `Conductor` (audio_service handler) talk only to this
/// interface; `just_audio_engine.dart` adapts the just_audio fork to it.
/// No fork types leak into this file.
///
/// Deliberate deviations/additions forced or justified by the fork:
///
/// * `indexStream` is `Stream<int>` per DESIGN, but the fork emits
///   `Stream<int?>` (`null` while no source is loaded). Adapters filter the
///   nulls, so no event is emitted in that state.
/// * [EqualizerHandle.enabled] / [LoudnessHandle.enabled] have no sync
///   setter in the fork, only `Future<void> setEnabled(bool)`; setting is
///   therefore async here too, so platform errors propagate.
/// * [BandHandle.minDb]/[BandHandle.maxDb]: the fork reports the decibel
///   range once per equalizer, not per band; handles broadcast the
///   equalizer-level range onto every band.
/// * Additive (not in DESIGN): [PlaybackEngine.currentIndex],
///   [PlaybackEngine.seekToNext], [PlaybackEngine.seekToPrevious]. The
///   conductor needs the sync index and the fork's guarded next/previous.
/// * Queue-level shuffle is NOT part of this interface: the fork's
///   `AudioPlayer.shuffle()` throws on device for concatenating sources,
///   so shuffle is owned by the Conductor above this interface.
abstract class PlaybackEngine {
  // sources
  Future<void> setQueue(
    List<EngineSource> sources, {
    required int initialIndex,
    Duration initialPosition = Duration.zero,
  });
  Future<void> addToQueue(EngineSource s);
  Future<void> removeFromQueueAt(int i);

  /// Moves the item at [from] so it ends up at index [to] in the resulting
  /// queue (the fork's `ConcatenatingSource.move` semantics).
  Future<void> moveInQueue(int from, int to);

  // transport
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> seekToIndex(int i);
  Future<void> seekToNext();
  Future<void> seekToPrevious();

  // state streams
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;
  Stream<bool> get playingStream;

  /// Index of the current item. Emits nothing while no queue is loaded
  /// (see file doc about the fork's nullable stream).
  Stream<int> get indexStream;
  Stream<Processing> get processingStream;

  // sync state
  /// Current queue index, or `null` when no source is loaded.
  int? get currentIndex;
  bool get hasNext;
  bool get hasPrevious;
  Duration get position;
  Duration? get duration;
  bool get playing;

  // sound
  Future<void> setVolume(double v);
  Future<void> setSpeed(double s);
  Future<void> setPitch(double p);
  Future<void> setSkipSilence(bool on);
  EqualizerHandle get equalizer;
  LoudnessHandle get loudness;

  // video (fork)
  Stream<VideoInfo?> get videoInfoStream;
  Future<void> setVideoSource(
    EngineSource? s, {
    bool videoOnly = false,
    bool loop = false,
  });
  Future<void> dispose();
}

/// One playable item. [headers] are forwarded to the fork's header proxy
/// (which lets ExoPlayer's own `Range` win on seeks, so a preset
/// `Range: bytes=0-` for YouTube URLs is safe and is the caller's job to
/// set, not the engine's). [tag] is opaque and passed through untouched.
class EngineSource {
  const EngineSource({required this.uri, this.headers, this.tag});

  final Uri uri;
  final Map<String, String>? headers;
  final Object? tag;

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is EngineSource &&
      other.uri == uri &&
      _headersEqual(other.headers, headers) &&
      other.tag == tag;

  @override
  int get hashCode => Object.hash(
    uri,
    headers == null
        ? 0
        : Object.hashAllUnordered(
            headers!.entries.map((e) => Object.hash(e.key, e.value)),
          ),
    tag,
  );

  @override
  String toString() => 'EngineSource($uri, headers: $headers, tag: $tag)';
}

bool _headersEqual(Map<String, String>? a, Map<String, String>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

/// Validates `setQueue` arguments before any platform call. Pure.
void validateInitialIndex(List<EngineSource> sources, int initialIndex) {
  if (sources.isEmpty) {
    throw ArgumentError.value(sources, 'sources', 'must not be empty');
  }
  if (initialIndex < 0 || initialIndex >= sources.length) {
    throw RangeError.range(
      initialIndex,
      0,
      sources.length - 1,
      'initialIndex',
      'queue has ${sources.length} source(s)',
    );
  }
}

/// Processing states, mirroring the fork's `ProcessingState` one-to-one.
enum Processing { idle, loading, buffering, ready, completed }

/// One equalizer band. Band objects are snapshots: re-read
/// [EqualizerHandle.bands] after a `bandsStream` event; [gainDb] itself is
/// live while the snapshot is current.
abstract class BandHandle {
  double get centerFrequency;
  double get gainDb;

  /// Equalizer-level range (see file doc), in decibels.
  double get minDb;
  double get maxDb;
  Future<void> setGain(double gainDb);
}

abstract class EqualizerHandle {
  /// Bands known so far; empty until the platform reports parameters
  /// (which happens once the player activates on Android).
  List<BandHandle> get bands;

  /// Emits a fresh band list whenever the platform reports parameters.
  Stream<List<BandHandle>> get bandsStream;
  int get bandCount;
  List<double> get centerFrequencies;
  List<double> get gains;

  /// Equalizer range in decibels, or `null` until parameters are known.
  double? get minDecibels;
  double? get maxDecibels;
  bool get enabled;
  Future<void> setEnabled(bool on);
}

abstract class LoudnessHandle {
  bool get enabled;
  Future<void> setEnabled(bool on);
  double get targetGainDb;
  Future<void> setTargetGainDb(double gainDb);
}

/// Video surface info. Mirrors the fork's `VideoDataMessage` fields used
/// for rendering a `Texture`; [initialized] is its `isInitialized`
/// (texture id valid).
class VideoInfo {
  const VideoInfo({
    required this.textureId,
    required this.width,
    required this.height,
    required this.initialized,
  });

  final int textureId;
  final int width;
  final int height;
  final bool initialized;

  /// `width / height`, or 1.0 while uninitialized/unknown (fork fallback).
  double get aspectRatio =>
      (!initialized || width <= 0 || height <= 0) ? 1.0 : width / height;

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is VideoInfo &&
      other.textureId == textureId &&
      other.width == width &&
      other.height == height &&
      other.initialized == initialized;

  @override
  int get hashCode => Object.hash(textureId, width, height, initialized);

  @override
  String toString() =>
      'VideoInfo(textureId: $textureId, ${width}x$height, '
      'initialized: $initialized)';
}
