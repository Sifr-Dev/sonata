import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// hide the transitions `bpmCompatible` re-exported by conductor: the
// tolerance-taking version under test lives in context_modes.dart.
import 'package:sonata/audio/conductor.dart' hide bpmCompatible;
import 'package:sonata/audio/engine.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/data/youtube/youtube_client.dart';
import 'package:sonata/domain/context_modes.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/core/profile/sonata_profile.dart';

// ---------------------------------------------------------------------------
// Minimal fake engine (records volume/speed; no platform players).
// ---------------------------------------------------------------------------

class _FakeBandEq implements EqualizerHandle {
  bool _enabled = false;
  @override
  List<BandHandle> get bands => const [];
  @override
  Stream<List<BandHandle>> get bandsStream => const Stream.empty();
  @override
  int get bandCount => 0;
  @override
  List<double> get centerFrequencies => const [];
  @override
  List<double> get gains => const [];
  @override
  double? get minDecibels => null;
  @override
  double? get maxDecibels => null;
  @override
  bool get enabled => _enabled;
  @override
  Future<void> setEnabled(bool on) async => _enabled = on;
}

class _FakeLoudness implements LoudnessHandle {
  bool _enabled = false;
  double _target = 0;
  @override
  bool get enabled => _enabled;
  @override
  Future<void> setEnabled(bool on) async => _enabled = on;
  @override
  double get targetGainDb => _target;
  @override
  Future<void> setTargetGainDb(double db) async => _target = db;
}

class _FakeEngine implements PlaybackEngine {
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration?>.broadcast();
  final _playingCtrl = StreamController<bool>.broadcast();
  final _indexCtrl = StreamController<int>.broadcast();
  final _processingCtrl = StreamController<Processing>.broadcast();
  final _videoCtrl = StreamController<VideoInfo?>.broadcast();
  final _eq = _FakeBandEq();
  final _loudness = _FakeLoudness();

  List<EngineSource> sources = [];
  int? _index;
  Duration _position = Duration.zero;
  Duration? _duration;
  bool _playing = false;
  int pauseCalls = 0;
  final List<double> volumes = [];
  final List<double> speeds = [];

  @override
  Future<void> setQueue(
    List<EngineSource> newSources, {
    required int initialIndex,
    Duration initialPosition = Duration.zero,
  }) async {
    sources = List.of(newSources);
    _index = initialIndex;
    _position = initialPosition;
    _duration = const Duration(seconds: 180);
    _indexCtrl.add(initialIndex);
  }

  @override
  Future<void> addToQueue(EngineSource s) async => sources.add(s);
  @override
  Future<void> removeFromQueueAt(int i) async => sources.removeAt(i);
  @override
  Future<void> moveInQueue(int from, int to) async =>
      sources.insert(to, sources.removeAt(from));
  @override
  Future<void> play() async {
    _playing = true;
    _playingCtrl.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    _playing = false;
    _playingCtrl.add(false);
  }

  @override
  Future<void> seek(Duration position) async => _position = position;
  @override
  Future<void> seekToIndex(int i) async {
    _index = i;
    _position = Duration.zero;
    _indexCtrl.add(i);
  }

  @override
  Future<void> seekToNext() async {
    if (hasNext) await seekToIndex(_index! + 1);
  }

  @override
  Future<void> seekToPrevious() async {
    if (hasPrevious) await seekToIndex(_index! - 1);
  }

  @override
  Stream<Duration> get positionStream => _positionCtrl.stream;
  @override
  Stream<Duration?> get durationStream => _durationCtrl.stream;
  @override
  Stream<bool> get playingStream => _playingCtrl.stream;
  @override
  Stream<int> get indexStream => _indexCtrl.stream;
  @override
  Stream<Processing> get processingStream => _processingCtrl.stream;
  @override
  int? get currentIndex => _index;
  @override
  bool get hasNext => _index != null && _index! < sources.length - 1;
  @override
  bool get hasPrevious => _index != null && _index! > 0;
  @override
  Duration get position => _position;
  @override
  Duration? get duration => _duration;
  @override
  bool get playing => _playing;
  @override
  Future<void> setVolume(double v) async => volumes.add(v);
  @override
  Future<void> setSpeed(double s) async => speeds.add(s);
  @override
  Future<void> setPitch(double p) async {}
  @override
  Future<void> setSkipSilence(bool on) async {}
  @override
  EqualizerHandle get equalizer => _eq;
  @override
  LoudnessHandle get loudness => _loudness;
  @override
  Stream<VideoInfo?> get videoInfoStream => _videoCtrl.stream;
  @override
  Future<void> setVideoSource(
    EngineSource? s, {
    bool videoOnly = false,
    bool loop = false,
  }) async {}

  @override
  Future<void> dispose() async {
    await _positionCtrl.close();
    await _durationCtrl.close();
    await _playingCtrl.close();
    await _indexCtrl.close();
    await _processingCtrl.close();
    await _videoCtrl.close();
  }
}

Track _track(String id, {int bpm = 0, int sizeBytes = 0}) =>
    Track(id: id, title: 'T$id', artist: 'A', bpm: bpm, sizeBytes: sizeBytes);

Future<void> _pump() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

// ---------------------------------------------------------------------------

void main() {
  group('windDownFactors curve', () {
    const window = kDefaultWindDownWindowMs; // 5 min

    test('table: full / half / deadline', () {
      // At or beyond the window start: untouched.
      expect(windDownFactors(remainingMs: window + 60000), (
        gain: 1.0,
        tempo: 1.0,
      ));
      expect(windDownFactors(remainingMs: window), (gain: 1.0, tempo: 1.0));
      // Halfway: smoothstep(0.5) == 0.5.
      final half = windDownFactors(remainingMs: window ~/ 2);
      expect(half.gain, closeTo(0.625, 1e-9));
      expect(half.tempo, closeTo(0.95, 1e-9));
      // Deadline (and past it): floors.
      expect(windDownFactors(remainingMs: 0), (gain: 0.25, tempo: 0.9));
      expect(windDownFactors(remainingMs: -5000), (gain: 0.25, tempo: 0.9));
    });

    test('quarter point uses smoothstep easing', () {
      // remaining = 75% of window -> progress 0.25 -> smoothstep 0.15625.
      final q = windDownFactors(remainingMs: (window * 0.75).round());
      expect(q.gain, closeTo(1 - 0.75 * 0.15625, 1e-9));
      expect(q.tempo, closeTo(1 - 0.1 * 0.15625, 1e-9));
    });

    test('monotonic non-increasing as deadline approaches', () {
      var prevGain = double.infinity;
      var prevTempo = double.infinity;
      for (var remaining = window; remaining >= 0; remaining -= 1000) {
        final f = windDownFactors(remainingMs: remaining);
        expect(f.gain, lessThanOrEqualTo(prevGain));
        expect(f.tempo, lessThanOrEqualTo(prevTempo));
        expect(f.gain, inInclusiveRange(0.25, 1.0));
        expect(f.tempo, inInclusiveRange(0.9, 1.0));
        prevGain = f.gain;
        prevTempo = f.tempo;
      }
    });

    test('custom window + degenerate zero window', () {
      final f = windDownFactors(remainingMs: 500, windowMs: 1000);
      expect(f.gain, closeTo(0.625, 1e-9));
      expect(windDownFactors(remainingMs: 1, windowMs: 0), (
        gain: 1.0,
        tempo: 1.0,
      ));
      expect(windDownFactors(remainingMs: 0, windowMs: 0), (
        gain: 0.25,
        tempo: 0.9,
      ));
    });
  });

  group('workout cadence presets + bpmCompatible', () {
    test('bpmForCadence presets, aliases, numeric, unknown', () {
      expect(bpmForCadence('walk'), 100);
      expect(bpmForCadence('jog'), 140);
      expect(bpmForCadence('run'), 160);
      expect(bpmForCadence('sprint'), 180);
      expect(bpmForCadence('  RUN '), 160);
      expect(bpmForCadence('walking'), 100);
      expect(bpmForCadence('running'), 160);
      expect(bpmForCadence('160'), 160);
      expect(bpmForCadence('170 spm'), 170);
      expect(bpmForCadence('150bpm'), 150);
      expect(bpmForCadence('swim'), isNull);
      expect(bpmForCadence(''), isNull);
      expect(bpmForCadence('0'), isNull);
      for (final entry in kCadenceBpmPresets.entries) {
        expect(bpmForCadence(entry.key), entry.value);
      }
    });

    test('bpmCompatible octave-folds half/double time', () {
      expect(bpmCompatible(120, 120), isTrue);
      expect(bpmCompatible(240, 120), isTrue); // double-time
      expect(bpmCompatible(60, 120), isTrue); // half-time
      expect(bpmCompatible(80, 160), isTrue);
      expect(bpmCompatible(320, 160), isTrue);
      expect(bpmCompatible(129, 120), isTrue); // +7.5% within 8%
      expect(bpmCompatible(111, 120), isTrue); // -7.5%
      expect(bpmCompatible(135, 120), isFalse); // +12.5%
      expect(bpmCompatible(100, 140), isFalse);
      expect(bpmCompatible(0, 120), isFalse); // unknown never compatible
      expect(bpmCompatible(120, 0), isFalse);
    });

    test('bpmCompatible tolerance handling', () {
      expect(bpmCompatible(135, 120, tolerance: 0.2), isTrue);
      expect(bpmCompatible(121, 120, tolerance: 0), isFalse);
      expect(bpmCompatible(120, 120, tolerance: -1), isTrue); // clamped to 0
      expect(bpmCompatible(121, 120, tolerance: -1), isFalse);
    });

    test('local octave fold agrees with conductor foldedTempoRatio', () {
      const pairs = [
        (120, 120),
        (120, 240),
        (120, 60),
        (120, 180),
        (90, 171),
        (0, 120),
        (140, 70),
      ];
      for (final (a, b) in pairs) {
        expect(
          octaveFoldedTempoRatio(a, b),
          closeTo(foldedTempoRatio(a, b), 1e-12),
          reason: '$a->$b',
        );
      }
    });

    test('workoutTargetBpmFor only in workout mode', () {
      expect(workoutTargetBpmFor(ContextMode.workout), 140);
      expect(
        workoutTargetBpmFor(ContextMode.workout, cadenceLabel: 'sprint'),
        180,
      );
      expect(workoutTargetBpmFor(ContextMode.none), isNull);
      expect(workoutTargetBpmFor(ContextMode.sleep), isNull);
      expect(workoutTargetBpmFor(ContextMode.driving), isNull);
    });
  });

  group('context mode prefs helpers', () {
    test('encode/parse round-trip + tolerant decode', () {
      for (final mode in ContextMode.values) {
        expect(parseContextMode(encodeContextMode(mode)), mode);
      }
      expect(kContextModePrefsKey, 'context.mode');
      expect(parseContextMode(null), ContextMode.none);
      expect(parseContextMode(''), ContextMode.none);
      expect(parseContextMode('bogus'), ContextMode.none);
      expect(parseContextMode(' Sleep '), ContextMode.sleep);
      expect(parseContextMode(42), ContextMode.none);
    });

    test('read/write helpers round-trip through a backing map', () async {
      final backing = <String, String>{};
      String? read(String key) => backing[key];
      Future<void> write(String key, String value) async =>
          backing[key] = value;

      expect(readContextModePref(read), ContextMode.none);
      await writeContextModePref(ContextMode.workout, write);
      expect(backing[kContextModePrefsKey], 'workout');
      expect(readContextModePref(read), ContextMode.workout);
      await writeContextModePref(ContextMode.none, write);
      expect(readContextModePref(read), ContextMode.none);
    });
  });

  group('departurePack planner', () {
    final a = _track('a', sizeBytes: 100);
    final b = _track('b', sizeBytes: 200);
    final c = _track('c', sizeBytes: 300);
    final d = _track('d', sizeBytes: 400);
    int sizeOf(Track t) => t.sizeBytes;

    test('budget respected, priority by recent plays desc', () {
      final pack = departurePack(
        candidates: [a, b, c, d],
        budgetBytes: 600,
        sizeOf: sizeOf,
        recentPlays: {'d': 50, 'b': 30, 'a': 10},
      );
      // Priority d(400) > b(200) > a(100) > c(0): d+b fits 600 exactly.
      expect(pack.map((t) => t.id), ['d', 'b']);
      expect(
        pack.fold<int>(0, (s, t) => s + sizeOf(t)),
        lessThanOrEqualTo(600),
      );
    });

    test('oversize single skipped, smaller later track still taken', () {
      final pack = departurePack(
        candidates: [d, a],
        budgetBytes: 150,
        sizeOf: sizeOf,
      );
      expect(pack, [a]);
    });

    test('input order is priority when no plays supplied; ties stable', () {
      final noPlays = departurePack(
        candidates: [b, a, c],
        budgetBytes: 300,
        sizeOf: sizeOf,
      );
      expect(noPlays.map((t) => t.id), ['b', 'a']); // 200+100, c skipped

      final ties = departurePack(
        candidates: [c, a, b],
        budgetBytes: 10000,
        sizeOf: sizeOf,
        recentPlays: {'a': 5, 'b': 5, 'c': 5},
      );
      expect(ties.map((t) => t.id), ['c', 'a', 'b']); // input order kept
    });

    test('maxTracks, empty budgets and negative sizes', () {
      final capped = departurePack(
        candidates: [a, b, c],
        budgetBytes: 100000,
        sizeOf: sizeOf,
        maxTracks: 2,
      );
      expect(capped, hasLength(2));
      expect(
        departurePack(candidates: [a], budgetBytes: 0, sizeOf: sizeOf),
        isEmpty,
      );
      expect(
        departurePack(candidates: [a], budgetBytes: -5, sizeOf: sizeOf),
        isEmpty,
      );
      expect(
        departurePack(
          candidates: [a],
          budgetBytes: 100,
          sizeOf: sizeOf,
          maxTracks: 0,
        ),
        isEmpty,
      );
      final huge = _track('huge', sizeBytes: 999999);
      expect(
        departurePack(candidates: [huge], budgetBytes: 100, sizeOf: sizeOf),
        isEmpty,
      );
    });
  });

  group('SonataProfile.driving preset', () {
    test('layout driving, dark mode, default gestures', () {
      const p = SonataProfile.driving;
      expect(p.layout.nowPlaying, SonataNowPlayingLayout.driving);
      expect(p.color.mode, SonataColorMode.dark);
      expect(p.gestures, SonataProfile.defaultGestures);
      expect(SonataProfile.preset('driving'), p);
      expect(SonataProfile.presets, contains(p));
    });

    test('flat JSON round-trips and tolerant flat parse', () {
      final json = SonataProfile.driving.toJson();
      expect(json['layout.nowPlaying'], 'driving');
      expect(json['color.mode'], 'dark');
      expect(SonataProfile.fromJson(json), SonataProfile.driving);
      expect(
        SonataProfile.fromJson(const {'layout.nowPlaying': 'driving'})
            .layout
            .nowPlaying,
        SonataNowPlayingLayout.driving,
      );
      expect(
        SonataProfile.fromJson(const {
          'layout': {'nowPlaying': 'driving'},
        }).layout.nowPlaying,
        SonataNowPlayingLayout.driving,
      );
    });
  });

  group('Conductor context modes + sleep wind-down', () {
    late AppDatabase db;
    late SharedPreferences prefs;
    late _FakeEngine engine;
    late Conductor conductor;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = AppDatabase(NativeDatabase.memory());
      engine = _FakeEngine();
      conductor = Conductor(
        tracksRepo: DriftTrackRepository(db),
        playlists: DriftPlaylistRepository(db),
        listens: DriftListenRepository(db),
        lyrics: DriftLyricsRepository(db),
        bookmarks: DriftBookmarkRepository(db),
        prefs: prefs,
        engine: engine,
        youtube: YoutubeClient(Dio()),
        http: Dio(),
        random: Random(7),
      );
    });

    tearDown(() async {
      await conductor.dispose();
      await db.close();
    });

    test('contextMode defaults to none and persists; workout target', () async {
      expect(conductor.contextMode, ContextMode.none);
      expect(conductor.workoutTargetBpm, isNull);

      await conductor.setContextMode(ContextMode.workout);
      expect(prefs.getString('context.mode'), 'workout');
      expect(conductor.contextMode, ContextMode.workout);
      expect(conductor.workoutTargetBpm, bpmForCadence('jog'));

      await conductor.setContextMode(ContextMode.driving);
      expect(conductor.contextMode, ContextMode.driving);
      expect(conductor.workoutTargetBpm, isNull);
    });

    test('wind-down only in sleep mode; cancel restores base', () async {
      final track = _track('content://media/external/audio/media/1');
      await conductor.start([track], 0);
      await _pump();
      expect(engine.speeds, isEmpty); // legacy track: no speed calls
      expect(engine.volumes.last, 1.0);

      // Armed sleep outside sleep mode: no wind-down at all.
      await conductor.sleep(
        const Duration(minutes: 1),
        windDownWindowMs: kDefaultWindDownWindowMs,
      );
      expect(conductor.sleepWindDownActive, isFalse);
      expect(engine.speeds, isEmpty);

      // Switching to sleep with the timer armed starts the wind-down:
      // remaining ~60s of a 300s window -> gain ~0.33, tempo ~0.91.
      await conductor.setContextMode(ContextMode.sleep);
      expect(conductor.sleepWindDownActive, isTrue);
      expect(conductor.sleepWindDownFactors.gain, inInclusiveRange(0.25, 0.45));
      expect(conductor.sleepWindDownFactors.tempo, inInclusiveRange(0.9, 0.93));
      expect(
        engine.volumes.last,
        closeTo(conductor.sleepWindDownFactors.gain, 0.02),
      );
      expect(
        engine.speeds.last,
        closeTo(conductor.sleepWindDownFactors.tempo, 0.02),
      );

      // Cancel restores base volume/speed on the engine.
      await conductor.sleep(null);
      expect(conductor.sleepWindDownActive, isFalse);
      expect(conductor.sleepWindDownFactors, (gain: 1.0, tempo: 1.0));
      expect(engine.volumes.last, 1.0);
      expect(engine.speeds.last, 1.0);
    });

    test(
      'wind-down multiplies owned volume/speed; mode switch restores',
      () async {
        await conductor.setGlobalSound(
          const SoundSettings(volume: 0.5, speed: 1.5),
        );
        final track = _track('content://media/external/audio/media/2');
        await conductor.start([track], 0);
        await _pump();
        expect(engine.volumes.last, closeTo(0.5, 1e-9));
        expect(engine.speeds.last, 1.5);

        await conductor.setContextMode(ContextMode.sleep);
        await conductor.sleep(
          const Duration(minutes: 1),
          windDownWindowMs: kDefaultWindDownWindowMs,
        );
        expect(conductor.sleepWindDownActive, isTrue);
        final gain = conductor.sleepWindDownFactors.gain;
        final tempo = conductor.sleepWindDownFactors.tempo;
        expect(engine.volumes.last, closeTo(0.5 * gain, 0.02));
        expect(engine.speeds.last, closeTo(1.5 * tempo, 0.03));

        await conductor.setContextMode(ContextMode.none);
        expect(conductor.sleepWindDownActive, isFalse);
        expect(engine.volumes.last, closeTo(0.5, 1e-9));
        expect(engine.speeds.last, 1.5);
      },
    );

    test('sleep fire restores then pauses', () async {
      final track = _track('content://media/external/audio/media/3');
      await conductor.start([track], 0);
      await _pump();
      await conductor.setContextMode(ContextMode.sleep);
      await conductor.sleep(
        const Duration(milliseconds: 50),
        windDownWindowMs: 60000,
      );
      // 50ms remaining inside a 60s window: essentially at the floor.
      expect(conductor.sleepWindDownActive, isTrue);
      expect(conductor.sleepWindDownFactors.gain, closeTo(0.25, 0.01));

      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _pump();
      expect(conductor.sleepActive, isFalse);
      expect(conductor.sleepWindDownActive, isFalse);
      expect(engine.playing, isFalse);
      expect(engine.pauseCalls, greaterThan(0));
      expect(engine.volumes.last, 1.0); // restored before pause
      expect(engine.speeds.last, 1.0);
    });
  });
}
