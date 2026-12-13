import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/library.dart';
import '../data/youtube.dart';
import '../domain/track.dart';

/// One player shared by Android's media session and all the Flutter routes.
class Conductor extends BaseAudioHandler with QueueHandler {
  Conductor(this.library, this.prefs) {
    engine = AudioPlayer(
      audioPipeline: AudioPipeline(androidAudioEffects: [equalizer, loudness]),
    );
    _subscriptions.addAll([
      engine.playbackEventStream.listen((_) => _publish()),
      engine.errorStream.listen((_) => _failed()),
      engine.currentIndexStream.listen((_) {
        if (!_changing) _publish();
      }),
      engine.positionStream.listen(_position),
    ]);
  }
  final Library library;
  final SharedPreferences prefs;
  final equalizer = AndroidEqualizer();
  final loudness = AndroidLoudnessEnhancer();
  late final YoutubeStreams streams = YoutubeStreams(
    Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 25),
      ),
    ),
  );

  /// Manual-skip crossfade length in seconds (0 = instant gapless skip).
  int get crossfadeSeconds => prefs.getInt('crossfade') ?? 0;
  Future<void> setCrossfadeSeconds(int seconds) async {
    await prefs.setInt('crossfade', seconds.clamp(0, 12));
    _notify();
  }

  late final AudioPlayer engine;
  final _subscriptions = <StreamSubscription>[];
  List<Track> tracks = const [];
  int get index => engine.currentIndex ?? 0;
  Track? get current => tracks.elementAtOrNull(index);
  Timer? _sleep;
  DateTime? sleepAt;
  Duration? pointA, pointB;
  final Stopwatch _listened = Stopwatch();
  Track? _last;
  bool _changing = false;
  int _checkpoint = -1;
  bool failed = false;
  final updates = StreamController<int>.broadcast();
  int _revision = 0;
  void _notify() => updates.add(++_revision);

  void _position(Duration pos) {
    if (_changing || current == null) return;
    final b = pointB;
    if (b != null && pos >= b) {
      seek(pointA!);
      return;
    }
    if (_checkpoint != pos.inSeconds ~/ 5) {
      _checkpoint = pos.inSeconds ~/ 5;
      _savePosition();
    }
  }

  void _savePosition() {
    if (current != null) {
      prefs.setString(
        'cursor',
        '${current!.id}|${engine.position.inMilliseconds}',
      );
    }
  }

  void _flush() {
    _listened.stop();
    final t = _last;
    if (t != null && _listened.elapsed.inSeconds >= 3) {
      unawaited(
        library.record(t, _listened.elapsed.inSeconds).then((_) => _notify()),
      );
    }
    _listened.reset();
  }

  void _publish() {
    if (_changing) return;
    final t = current;
    if (_last?.id != t?.id) {
      _flush();
      _last = t;
      pointA = pointB = null;
      _savePosition();
    }
    final processing = engine.processingState;
    final active = engine.playing && processing != ProcessingState.completed;
    if (active && processing == ProcessingState.ready) {
      _listened.start();
    } else {
      _listened.stop();
    }
    if (processing == ProcessingState.completed) _flush();
    if (t != null) mediaItem.add(_media(t, engine.duration));
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          active ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        androidCompactActionIndices: const [0, 1, 2],
        systemActions: {if (t?.live == false) MediaAction.seek},
        playing: active,
        queueIndex: t == null ? null : index,
        speed: engine.speed,
        bufferedPosition: engine.bufferedPosition,
        updatePosition: engine.position,
        processingState: switch (processing) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.completed => AudioProcessingState.completed,
        },
      ),
    );
    _notify();
  }

  void _failed() {
    failed = true;
    _notify();
  }

  MediaItem _media(Track t, [Duration? duration]) => MediaItem(
    id: t.id,
    title: t.title,
    artist: t.artist,
    album: t.album,
    duration: (t.live || t.isPreview)
        ? null
        : duration ?? Duration(milliseconds: t.ms),
    artUri: t.art.startsWith('https://') ? Uri.tryParse(t.art) : null,
  );
  AudioSource _source(Track t) => AudioSource.uri(t.uri, tag: t);
  Future<void> _persist() async {
    queue.add(tracks.map((t) => _media(t)).toList());
    _savePosition();
    await library.save(Library.session, tracks);
  }

  Future<void> restore() async {
    final items = (await library.lists(queue: true))[Library.session] ?? [];
    final cursor = prefs.getString('cursor')?.split('|') ?? [];
    final i = items.indexWhere((t) => t.id == cursor.firstOrNull);
    final ms = int.tryParse(cursor.lastOrNull ?? '') ?? 0;
    if (items.isNotEmpty) {
      await start(
        items,
        i < 0 ? 0 : i,
        resumeMs: i >= 0 && !items[i].live && ms < items[i].ms ? ms : 0,
        paused: true,
      );
    }
  }

  Future<void> start(
    List<Track> items,
    int initial, {
    int resumeMs = 0,
    bool paused = false,
  }) async {
    if (_changing || items.isEmpty) return;
    final tapped = items[initial.clamp(0, items.length - 1).toInt()];
    _changing = true;
    failed = false;
    try {
      // Resolve YouTube tracks to direct audio streams up front; a track
      // whose stream cannot be resolved is skipped (or fails the tap).
      final resolved = <Track>[];
      for (final t in items) {
        if (t.source == Source.youtube) {
          final url = await streams.resolve(t.id.substring('youtube:'.length));
          if (url == null) {
            if (t.id == tapped.id) {
              // Keep the tapped track queued so the player shows a
              // visible retry instead of silently doing nothing.
              tracks = [t];
              _failed();
              return;
            }
            continue;
          }
          resolved.add(t.copyWith(url: url));
        } else {
          resolved.add(t);
        }
      }
      if (resolved.isEmpty) {
        _failed();
        return;
      }
      final selected = resolved.any((t) => t.id == tapped.id)
          ? tapped
          : resolved.first;
      items = resolved;
      await engine.pause();
      _flush();
      _last = null;
      tracks = unique(items);
      _notify();
      await engine.setAudioSources(
        tracks.map(_source).toList(),
        initialIndex: tracks.indexWhere((t) => t.id == selected.id),
        initialPosition: Duration(milliseconds: resumeMs),
        preload: false,
      );
      _changing = false;
      _publish();
      if (!paused) await play();
      await _persist();
    } catch (_) {
      _failed();
    } finally {
      _changing = false;
      _publish();
    }
  }

  Future<void> _ramp(double target, Duration span) async {
    final from = engine.volume;
    const steps = 10;
    for (var i = 1; i <= steps; i++) {
      await engine.setVolume(from + (target - from) * i / steps);
      await Future<void>.delayed(span ~/ steps);
    }
  }

  @override
  Future<void> play() async {
    if (current == null) return;
    if (failed) {
      failed = false;
      await engine.stop();
    }
    if (engine.processingState == ProcessingState.completed) {
      await engine.seek(Duration.zero, index: 0);
    }
    // just_audio's play future completes on pause/finish, not on start.
    unawaited(engine.play().catchError((Object e) => _failed()));
    await engine.setVolume(0);
    unawaited(_ramp(1, const Duration(milliseconds: 350)));
  }

  @override
  Future<void> pause() async {
    if (engine.playing) {
      await _ramp(0, const Duration(milliseconds: 250));
    }
    await engine.pause();
    await engine.setVolume(1);
    _savePosition();
    _flush();
  }

  /// Manual skip honoring the crossfade preference: fade the current
  /// track down, change track, fade back in. Automatic advance stays
  /// gapless (the engine concatenates sources).
  Future<void> fadeNext() => _fadeSkip(true);
  Future<void> fadePrevious() => _fadeSkip(false);

  Future<void> _fadeSkip(bool next) async {
    final seconds = crossfadeSeconds;
    if (seconds <= 0) {
      if (next) {
        await skipToNext();
      } else {
        await skipToPrevious();
      }
      return;
    }
    await _ramp(0, Duration(seconds: seconds));
    if (next) {
      await skipToNext();
    } else {
      await skipToPrevious();
    }
    unawaited(_ramp(1, Duration(seconds: seconds > 3 ? 3 : seconds)));
  }

  @override
  Future<void> stop() async {
    await pause();
    await engine.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => engine.seek(position);
  @override
  Future<void> skipToNext() async {
    if (engine.hasNext) await engine.seekToNext();
  }

  @override
  Future<void> skipToPrevious() async {
    if (engine.position.inSeconds > 3 && !current!.live) {
      await seek(Duration.zero);
    } else if (engine.hasPrevious) {
      await engine.seekToPrevious();
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= tracks.length) return;
    await engine.seek(Duration.zero, index: index);
    await play();
  }

  Future<void> enqueue(Track t, {bool next = false}) async {
    if (t.source == Source.youtube) {
      final url = await streams.resolve(t.id.substring('youtube:'.length));
      if (url == null) {
        _failed();
        return;
      }
      t = t.copyWith(url: url);
    }
    if (tracks.isEmpty) return start([t], 0, paused: true);
    final existing = tracks.indexWhere((item) => item.id == t.id);
    if (existing == index) return;
    final at = next ? index + 1 : tracks.length;
    if (existing >= 0) return move(existing, at);
    await _edit(
      [...tracks]..insert(at, t),
      () => engine.insertAudioSource(at, _source(t)),
    );
  }

  Future<void> move(int from, int before) async {
    final list = [...tracks];
    final to = before > from ? before - 1 : before;
    list.insert(to, list.removeAt(from));
    await _edit(list, () => engine.moveAudioSource(from, to));
  }

  Future<void> remove(int at) async {
    if (tracks.length == 1) {
      await stop();
    }
    await _edit(
      [...tracks]..removeAt(at),
      () => engine.removeAudioSourceAt(at),
    );
    if (tracks.isEmpty) mediaItem.add(null);
  }

  Future<void> _edit(
    List<Track> updated,
    Future<void> Function() action,
  ) async {
    if (_changing) return;
    _changing = true;
    try {
      await action();
      tracks = updated;
      await _persist();
    } catch (_) {
      _failed();
    } finally {
      _changing = false;
      _publish();
    }
  }

  Future<void> shuffle() async {
    if (!engine.shuffleModeEnabled) await engine.shuffle();
    await engine.setShuffleModeEnabled(!engine.shuffleModeEnabled);
    _notify();
  }

  Future<void> repeat() async {
    await engine.setLoopMode(switch (engine.loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    });
    _notify();
  }

  void loopPoints() {
    if (pointB != null) {
      pointA = pointB = null;
    } else if (pointA == null) {
      pointA = engine.position;
    } else if (engine.position > pointA! + const Duration(milliseconds: 500)) {
      pointB = engine.position;
    } else {
      pointA = null;
    }
    _notify();
  }

  void sleep(int minutes) {
    _sleep?.cancel();
    sleepAt = null;
    if (minutes > 0) {
      final span = Duration(minutes: minutes);
      sleepAt = DateTime.now().add(span);
      _sleep = Timer(span, () {
        pause();
        sleep(0);
      });
    }
    _notify();
  }

  Future<void> dispose() async {
    _sleep?.cancel();
    for (final s in _subscriptions) {
      await s.cancel();
    }
    await engine.dispose();
    await updates.close();
  }
}
