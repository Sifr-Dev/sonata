/// Adapter from the just_audio MSOB7YY fork to [PlaybackEngine].
///
/// Fork facts this file is built on (pub-cache `just_audio.dart` @2e4a652):
/// the concatenating type is `ConcatenatingSource` (not
/// `ConcatenatingAudioSource`); every leaf source is created via
/// `AudioVideoSource.uri`; `AudioPlayer.shuffle()` is never called (it
/// throws on device — queue shuffle belongs to the Conductor). Platform
/// exceptions propagate; wrapping is the Conductor's job.
library;

import 'dart:async';

import 'package:just_audio/just_audio.dart';

import 'engine.dart';

/// Maps the fork's processing state onto the contract enum (1:1).
/// Pure and top-level so it can be unit-tested without a player.
Processing mapProcessingState(ProcessingState state) => switch (state) {
  ProcessingState.idle => Processing.idle,
  ProcessingState.loading => Processing.loading,
  ProcessingState.buffering => Processing.buffering,
  ProcessingState.ready => Processing.ready,
  ProcessingState.completed => Processing.completed,
};

/// Maps fork video data onto [VideoInfo]. Pure; see [mapProcessingState].
VideoInfo mapVideoInfo(VideoInfoData data) => VideoInfo(
  textureId: data.textureId,
  width: data.width,
  height: data.height,
  initialized: data.isInitialized,
);

class JustAudioEngine implements PlaybackEngine {
  JustAudioEngine() {
    _player = AudioPlayer(
      audioPipeline: AudioPipeline(
        androidAudioEffects: [_equalizerFx, _loudnessFx],
      ),
    );
    _equalizerHandle = _ForkEqualizerHandle(_equalizerFx);
    _loudnessHandle = _ForkLoudnessHandle(_loudnessFx);
  }

  final AndroidEqualizer _equalizerFx = AndroidEqualizer();
  final AndroidLoudnessEnhancer _loudnessFx = AndroidLoudnessEnhancer();
  late final AudioPlayer _player;
  late final EqualizerHandle _equalizerHandle;
  late final LoudnessHandle _loudnessHandle;

  /// Live concatenating source; kept so queue edits can mutate it in place
  /// instead of reloading the whole queue.
  ConcatenatingSource? _queue;
  bool _disposed = false;

  static AudioVideoSource _forkSource(EngineSource s) =>
      AudioVideoSource.uri(s.uri, headers: s.headers, tag: s.tag);

  ConcatenatingSource get _requireQueue {
    final queue = _queue;
    if (queue == null) {
      throw StateError('JustAudioEngine: no queue; call setQueue first');
    }
    return queue;
  }

  // sources

  @override
  Future<void> setQueue(
    List<EngineSource> sources, {
    required int initialIndex,
    Duration initialPosition = Duration.zero,
  }) async {
    validateInitialIndex(sources, initialIndex);
    final queue = ConcatenatingSource(
      children: [for (final s in sources) _forkSource(s)],
    );
    _queue = queue;
    // Fork default preload=true: this completes once loaded, or throws.
    await _player.setSource(
      queue,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
    );
  }

  @override
  Future<void> addToQueue(EngineSource s) async {
    final queue = _queue;
    if (queue == null) {
      await setQueue([s], initialIndex: 0);
      return;
    }
    await queue.add(_forkSource(s));
  }

  @override
  Future<void> removeFromQueueAt(int i) async {
    await _requireQueue.removeAt(i);
  }

  @override
  Future<void> moveInQueue(int from, int to) async {
    await _requireQueue.move(from, to);
  }

  // transport

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> seekToIndex(int i) async {
    final queue = _queue;
    if (queue != null) RangeError.checkValidIndex(i, queue.length, 'i');
    await _player.seek(Duration.zero, index: i);
  }

  @override
  Future<void> seekToNext() => _player.seekToNext();

  @override
  Future<void> seekToPrevious() => _player.seekToPrevious();

  // state streams

  @override
  Stream<Duration> get positionStream => _player.positionStream;

  @override
  Stream<Duration?> get durationStream => _player.durationStream;

  @override
  Stream<bool> get playingStream => _player.playingStream;

  @override
  Stream<int> get indexStream =>
      _player.currentIndexStream.where((i) => i != null).cast<int>();

  @override
  Stream<Processing> get processingStream =>
      _player.processingStateStream.map(mapProcessingState);

  // sync state

  @override
  int? get currentIndex => _player.currentIndex;

  @override
  bool get hasNext => _player.hasNext;

  @override
  bool get hasPrevious => _player.hasPrevious;

  @override
  Duration get position => _player.position;

  @override
  Duration? get duration => _player.duration;

  @override
  bool get playing => _player.playing;

  // sound

  @override
  Future<void> setVolume(double v) => _player.setVolume(v);

  @override
  Future<void> setSpeed(double s) => _player.setSpeed(s);

  @override
  Future<void> setPitch(double p) => _player.setPitch(p);

  @override
  Future<void> setSkipSilence(bool on) => _player.setSkipSilenceEnabled(on);

  @override
  EqualizerHandle get equalizer => _equalizerHandle;

  @override
  LoudnessHandle get loudness => _loudnessHandle;

  // video (fork)

  @override
  Stream<VideoInfo?> get videoInfoStream =>
      _player.videoInfoStream.map(mapVideoInfo);

  @override
  Future<void> setVideoSource(EngineSource? s, {bool videoOnly = false}) {
    if (s == null) return _player.setVideo(null);
    // `loop` is required by the fork's VideoSourceOptions; DESIGN has no
    // loop knob, so it is pinned false (matches the prior app's usage).
    return _player.setVideo(
      VideoSourceOptions(
        source: _forkSource(s),
        videoOnly: videoOnly,
        loop: false,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _queue = null;
    await (_equalizerHandle as _ForkEqualizerHandle)._dispose();
    await _player.dispose();
  }
}

class _ForkBandHandle implements BandHandle {
  _ForkBandHandle(this._band, this._parameters);

  final AndroidEqualizerBand _band;
  final AndroidEqualizerParameters _parameters;

  @override
  double get centerFrequency => _band.centerFrequency;

  @override
  double get gainDb => _band.gain;

  @override
  double get minDb => _parameters.minDecibels;

  @override
  double get maxDb => _parameters.maxDecibels;

  @override
  Future<void> setGain(double gainDb) => _band.setGain(gainDb);
}

class _ForkEqualizerHandle implements EqualizerHandle {
  _ForkEqualizerHandle(this._effect) {
    _subscription = _effect.parametersStream.listen((p) => _parameters = p);
  }

  final AndroidEqualizer _effect;
  late final StreamSubscription<AndroidEqualizerParameters> _subscription;
  AndroidEqualizerParameters? _parameters;

  Future<void> _dispose() => _subscription.cancel();

  List<BandHandle> _bandsOf(AndroidEqualizerParameters p) => [
    for (final b in p.bands) _ForkBandHandle(b, p),
  ];

  @override
  List<BandHandle> get bands {
    final p = _parameters;
    return p == null ? const [] : _bandsOf(p);
  }

  @override
  Stream<List<BandHandle>> get bandsStream =>
      _effect.parametersStream.map(_bandsOf);

  @override
  int get bandCount => bands.length;

  @override
  List<double> get centerFrequencies => [
    for (final b in bands) b.centerFrequency,
  ];

  @override
  List<double> get gains => [for (final b in bands) b.gainDb];

  @override
  double? get minDecibels => _parameters?.minDecibels;

  @override
  double? get maxDecibels => _parameters?.maxDecibels;

  @override
  bool get enabled => _effect.enabled;

  @override
  Future<void> setEnabled(bool on) => _effect.setEnabled(on);
}

class _ForkLoudnessHandle implements LoudnessHandle {
  _ForkLoudnessHandle(this._effect);

  final AndroidLoudnessEnhancer _effect;

  @override
  bool get enabled => _effect.enabled;

  @override
  Future<void> setEnabled(bool on) => _effect.setEnabled(on);

  @override
  double get targetGainDb => _effect.targetGain;

  @override
  Future<void> setTargetGainDb(double gainDb) => _effect.setTargetGain(gainDb);
}
