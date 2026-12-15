import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/audio/auto_browse.dart';
import 'package:sonata/audio/conductor.dart';
import 'package:sonata/audio/engine.dart';
import 'package:sonata/audio/queue_store.dart';
import 'package:sonata/audio/sound_control.dart';
import 'package:sonata/data/cast/dlna_client.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/data/youtube/youtube_client.dart';
import 'package:sonata/domain/track.dart';

// ---------------------------------------------------------------------------
// Fake engine (no platform players anywhere near these tests).
// ---------------------------------------------------------------------------

class FakeBand implements BandHandle {
  FakeBand(this.centerFrequency, this.gainDb);

  @override
  final double centerFrequency;

  @override
  double gainDb;

  @override
  final double minDb = -15;

  @override
  final double maxDb = 15;

  final List<double> setGainCalls = [];

  @override
  Future<void> setGain(double gain) async {
    gainDb = gain;
    setGainCalls.add(gain);
  }
}

class FakeEqualizer implements EqualizerHandle {
  final List<FakeBand> fakeBands = [
    FakeBand(60, 0),
    FakeBand(230, 0),
    FakeBand(910, 0),
    FakeBand(3600, 0),
    FakeBand(14000, 0),
  ];
  final StreamController<List<BandHandle>> _bandsCtrl =
      StreamController<List<BandHandle>>.broadcast();
  bool _enabled = false;
  final List<bool> enabledCalls = [];

  @override
  List<BandHandle> get bands => fakeBands;

  @override
  Stream<List<BandHandle>> get bandsStream => _bandsCtrl.stream;

  @override
  int get bandCount => bands.length;

  @override
  List<double> get centerFrequencies => [
    for (final b in fakeBands) b.centerFrequency,
  ];

  @override
  List<double> get gains => [for (final b in fakeBands) b.gainDb];

  @override
  double? get minDecibels => -15;

  @override
  double? get maxDecibels => 15;

  @override
  bool get enabled => _enabled;

  @override
  Future<void> setEnabled(bool on) async {
    _enabled = on;
    enabledCalls.add(on);
  }
}

class FakeLoudness implements LoudnessHandle {
  bool _enabled = false;
  double _targetDb = 0;
  final List<bool> enabledCalls = [];
  final List<double> targetCalls = [];

  @override
  bool get enabled => _enabled;

  @override
  Future<void> setEnabled(bool on) async {
    _enabled = on;
    enabledCalls.add(on);
  }

  @override
  double get targetGainDb => _targetDb;

  @override
  Future<void> setTargetGainDb(double gainDb) async {
    _targetDb = gainDb;
    targetCalls.add(gainDb);
  }
}

class FakePlaybackEngine implements PlaybackEngine {
  final StreamController<Duration> _positionCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durationCtrl =
      StreamController<Duration?>.broadcast();
  final StreamController<bool> _playingCtrl =
      StreamController<bool>.broadcast();
  final StreamController<int> _indexCtrl = StreamController<int>.broadcast();
  final StreamController<Processing> _processingCtrl =
      StreamController<Processing>.broadcast();
  final StreamController<VideoInfo?> _videoCtrl =
      StreamController<VideoInfo?>.broadcast();

  final FakeEqualizer fakeEq = FakeEqualizer();
  final FakeLoudness fakeLoudness = FakeLoudness();

  List<EngineSource> sources = [];
  int? _index;
  Duration _position = Duration.zero;
  Duration? _duration;
  bool _playing = false;
  Processing _processing = Processing.idle;
  bool disposed = false;

  int setQueueCallCount = 0;
  int? lastInitialIndex;
  Duration? lastInitialPosition;
  int playCalls = 0;
  int pauseCalls = 0;
  final List<Duration> seeks = [];
  final List<int> seekToIndexCalls = [];
  final List<double> volumes = [];
  final List<double> speeds = [];
  final List<double> pitches = [];
  final List<bool> skipSilenceCalls = [];
  EngineSource? lastVideoSource;

  @override
  Future<void> setQueue(
    List<EngineSource> newSources, {
    required int initialIndex,
    Duration initialPosition = Duration.zero,
  }) async {
    sources = List.of(newSources);
    setQueueCallCount++;
    lastInitialIndex = initialIndex;
    lastInitialPosition = initialPosition;
    _index = initialIndex;
    _position = initialPosition;
    _duration = const Duration(seconds: 180);
    _processing = Processing.ready;
    _indexCtrl.add(initialIndex);
    _positionCtrl.add(_position);
    _durationCtrl.add(_duration);
    _processingCtrl.add(_processing);
  }

  @override
  Future<void> addToQueue(EngineSource s) async {
    sources.add(s);
    _index ??= 0;
  }

  @override
  Future<void> removeFromQueueAt(int i) async {
    sources.removeAt(i);
    final current = _index;
    if (current != null) {
      if (i < current) {
        _index = current - 1;
      } else if (i == current &&
          sources.isNotEmpty &&
          _index! >= sources.length) {
        _index = sources.length - 1;
      }
      _indexCtrl.add(_index!);
    }
  }

  @override
  Future<void> moveInQueue(int from, int to) async {
    final source = sources.removeAt(from);
    sources.insert(to, source);
    final current = _index;
    if (current != null) {
      if (current == from) {
        _index = to;
      } else if (from < current && current <= to) {
        _index = current - 1;
      } else if (to <= current && current < from) {
        _index = current + 1;
      }
      _indexCtrl.add(_index!);
    }
  }

  @override
  Future<void> play() async {
    playCalls++;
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
  Future<void> seek(Duration position) async {
    seeks.add(position);
    _position = position;
    _positionCtrl.add(position);
  }

  @override
  Future<void> seekToIndex(int i) async {
    seekToIndexCalls.add(i);
    _index = i;
    _position = Duration.zero;
    _indexCtrl.add(i);
    _positionCtrl.add(_position);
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
  Future<void> setVolume(double v) async {
    volumes.add(v);
  }

  @override
  Future<void> setSpeed(double s) async {
    speeds.add(s);
  }

  @override
  Future<void> setPitch(double p) async {
    pitches.add(p);
  }

  @override
  Future<void> setSkipSilence(bool on) async {
    skipSilenceCalls.add(on);
  }

  @override
  EqualizerHandle get equalizer => fakeEq;

  @override
  LoudnessHandle get loudness => fakeLoudness;

  @override
  Stream<VideoInfo?> get videoInfoStream => _videoCtrl.stream;

  @override
  Future<void> setVideoSource(
    EngineSource? s, {
    bool videoOnly = false,
    bool loop = false,
  }) async {
    lastVideoSource = s;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _positionCtrl.close();
    await _durationCtrl.close();
    await _playingCtrl.close();
    await _indexCtrl.close();
    await _processingCtrl.close();
    await _videoCtrl.close();
  }

  // Test helpers ---------------------------------------------------------

  void emitPosition(Duration d) {
    _position = d;
    _positionCtrl.add(d);
  }

  void emitIndex(int i) {
    _index = i;
    _indexCtrl.add(i);
  }

  Future<void> simulateTrackEnd() async {
    _position = Duration.zero;
    _positionCtrl.add(_position);
    if (hasNext) {
      _index = _index! + 1;
      _indexCtrl.add(_index!);
    }
  }

  List<String?> get sourceTags => [for (final s in sources) s.tag as String?];
}

/// DLNA cast session recording every transport call.
class FakeCastSession extends DlnaCastSession {
  FakeCastSession()
    : super(
        DlnaDevice(
          name: 'Fake Renderer',
          location: Uri.parse('http://127.0.0.1/desc.xml'),
          deviceType: kMediaRendererDeviceType,
        ),
      );

  final List<String> calls = [];
  Duration fakePosition = const Duration(seconds: 42);

  @override
  Future<void> playTrack(String url, Track track, {Duration? startAt}) async {
    calls.add('playTrack:$url@${startAt?.inSeconds}');
    currentTrack = track;
    currentUrl = url;
  }

  @override
  Future<void> playLocalTrack(Track track, {Duration? startAt}) async {
    calls.add('playLocal:${track.id}');
    currentTrack = track;
    currentUrl = 'file://${track.path}';
  }

  @override
  Future<void> resume() async => calls.add('resume');

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> seek(Duration position) async =>
      calls.add('seek:${position.inSeconds}');

  @override
  Future<({Duration position, Duration duration, String state})>
  getPosition() async => (
    position: fakePosition,
    duration: const Duration(minutes: 3),
    state: 'PLAYING',
  );
}

/// YouTube client whose resolutions stay pending until the test
/// completes them, keyed by video id.
class FakeYoutubeClient extends YoutubeClient {
  FakeYoutubeClient() : super(Dio());

  final Map<String, Completer<String?>> completers = {};
  final List<String> calls = [];

  @override
  Future<String?> resolveAudio(String videoId) {
    calls.add(videoId);
    return completers.putIfAbsent(videoId, Completer<String?>.new).future;
  }
}

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

Track _track(
  String id, {
  String? title,
  int bpm = 0,
  double replayGainDb = 0,
  int ms = 180000,
}) => Track(
  id: id,
  title: title ?? 'Title $id',
  artist: 'Artist',
  album: 'Album',
  ms: ms,
  bpm: bpm,
  replayGainDb: replayGainDb,
);

Track _device(int n, {double replayGainDb = 0, String? title}) => _track(
  'content://media/external/audio/media/$n',
  title: title,
  replayGainDb: replayGainDb,
);

Future<void> _pump() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  group('resolveSound merge + clamps', () {
    test('defaults with null/empty overrides', () {
      expect(resolveSound(const SoundSettings()), const SoundSettings());
      expect(
        resolveSound(const SoundSettings(), const SoundOverrides()),
        const SoundSettings(),
      );
    });

    test('override wins per field, rest inherits', () {
      final global = SoundSettings(
        volume: 0.8,
        speed: 1.2,
        eqEnabled: true,
        eqGains: const [1, 2],
      );
      final resolved = resolveSound(
        global,
        const SoundOverrides(volume: 0.3, pitch: 0.9),
      );
      expect(resolved.volume, 0.3);
      expect(resolved.speed, 1.2);
      expect(resolved.pitch, 0.9);
      expect(resolved.eqEnabled, isTrue);
      expect(resolved.eqGains, [1.0, 2.0]);
    });

    test('clamps every numeric field', () {
      final resolved = resolveSound(
        SoundSettings(
          volume: 5,
          speed: 10,
          pitch: 0.01,
          eqGains: const [99, -99],
          loudnessGainDb: 99,
        ),
      );
      expect(resolved.volume, 1.0);
      expect(resolved.speed, 2.0);
      expect(resolved.pitch, 0.5);
      expect(resolved.eqGains, [15.0, -15.0]);
      expect(resolved.loudnessGainDb, 20.0);
    });

    test('fromSettings round-trips through resolve + json', () {
      final settings = SoundSettings(
        volume: 0.4,
        speed: 1.5,
        pitch: 0.8,
        skipSilence: true,
        eqEnabled: true,
        eqGains: const [2, -1],
        loudnessEnabled: true,
        loudnessGainDb: 3,
      );
      expect(
        resolveSound(
          const SoundSettings(),
          SoundOverrides.fromSettings(settings),
        ),
        settings.clamped(),
      );
      expect(SoundSettings.fromJson(settings.toJson()), settings.clamped());
      final overrides = SoundOverrides.fromJson(
        const SoundOverrides(volume: 0.2).toJson(),
      );
      expect(overrides.volume, 0.2);
      expect(overrides.speed, isNull);
    });

    test('SoundStore persists global/items/presets via typedefs', () async {
      final backing = <String, String>{};
      SoundStore store() => SoundStore(
        read: (key) => backing[key],
        write: (k, v) async => backing[k] = v,
        remove: (k) async => backing.remove(k),
      );

      final first = store()..load();
      expect(first.hasGlobal, isFalse);
      expect(first.globalOrDefault, const SoundSettings());

      await first.saveGlobal(const SoundSettings(speed: 1.25));
      await first.saveItem('t1', const SoundOverrides(pitch: 0.75));
      await first.savePreset(
        const SoundPreset(name: 'Mine', settings: SoundSettings(volume: 0.5)),
      );

      final second = store()..load();
      expect(second.hasGlobal, isTrue);
      expect(second.global?.speed, 1.25);
      expect(second.itemFor('t1')?.pitch, 0.75);

      // Saving an empty override clears the item.
      await second.saveItem('t1', const SoundOverrides());
      expect(second.itemFor('t1'), isNull);

      // Preset replace by name, then delete.
      await second.savePreset(
        const SoundPreset(name: 'Mine', settings: SoundSettings(volume: 0.9)),
      );
      expect(second.presetFor('Mine')?.settings.volume, 0.9);
      await second.deletePreset('Mine');
      expect(second.presetFor('Mine'), isNull);
    });
  });

  group('smartFade math', () {
    test('foldedTempoRatio folds octaves to matched', () {
      expect(foldedTempoRatio(120, 120), 1.0);
      expect(foldedTempoRatio(120, 240), closeTo(1.0, 1e-9));
      expect(foldedTempoRatio(120, 60), closeTo(1.0, 1e-9));
      expect(foldedTempoRatio(120, 180), closeTo(0.75, 1e-9));
      expect(foldedTempoRatio(0, 120), 1.0);
      expect(foldedTempoRatio(120, 0), 1.0);
    });

    test('smartFadeMs table', () {
      expect(smartFadeMs(fadeSeconds: 0, bpmA: 120, bpmB: 120), 0);
      expect(smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 120), 10000);
      expect(smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 240), 10000);
      expect(smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 0), 10000);
      expect(
        smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 180),
        closeTo(5850, 5),
      );
      final distant = smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 169);
      expect(distant, inInclusiveRange(4900, 6000));
    });

    test('replayGainFactorForDb', () {
      expect(replayGainFactorForDb(0), 1.0);
      expect(replayGainFactorForDb(-6.020599913279624), closeTo(0.5, 0.001));
      expect(replayGainFactorForDb(6), closeTo(1.995, 0.01));
    });

    test('cursor encode/decode', () {
      expect(encodeCursor('a|b', -5), 'a|b|0');
      expect(decodeCursor('a|b|120'), (id: 'a|b', ms: 120));
      expect(decodeCursor('bare'), (id: 'bare', ms: 0));
      expect(decodeCursor(''), isNull);
      expect(decodeCursor('|5'), isNull);
      expect(decodeCursor(null), isNull);
    });
  });

  group('Conductor (fake engine, in-memory Drift)', () {
    late AppDatabase db;
    late TrackRepository tracksRepo;
    late PlaylistRepository playlists;
    late ListenRepository listens;
    late SharedPreferences prefs;
    late FakePlaybackEngine engine;
    late Conductor conductor;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = AppDatabase(NativeDatabase.memory());
      tracksRepo = DriftTrackRepository(db);
      playlists = DriftPlaylistRepository(db);
      listens = DriftListenRepository(db);
      engine = FakePlaybackEngine();
      conductor = Conductor(
        tracksRepo: tracksRepo,
        playlists: playlists,
        listens: listens,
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

    test('start/play/pause/seek and index advance on track end', () async {
      final a = _device(1);
      final b = _device(2);
      final c = _device(3);
      await tracksRepo.upsertAll([a, b, c]);

      final revisionBefore = conductor.revision;
      await conductor.start([a, b, c], 1);
      await _pump();

      expect(conductor.tracks.map((t) => t.id), [a.id, b.id, c.id]);
      expect(conductor.index, 1);
      expect(conductor.current, b);
      expect(conductor.failed, isFalse);
      expect(engine.lastInitialIndex, 1);
      expect(engine.sources, hasLength(3));
      expect(engine.playing, isTrue);
      expect(conductor.revision, greaterThan(revisionBefore));

      await conductor.pause();
      expect(engine.playing, isFalse);
      await conductor.play();
      expect(engine.playing, isTrue);

      await conductor.seek(const Duration(seconds: 30));
      expect(engine.position, const Duration(seconds: 30));
      expect(engine.seeks, contains(const Duration(seconds: 30)));

      await engine.simulateTrackEnd();
      await _pump();
      expect(conductor.index, 2);
      expect(conductor.current, c);
    });

    test(
      'start resolves tapped YouTube track first, swaps the rest in background',
      () async {
        final ytA = Track.youtubeRow(
          videoId: 'a',
          title: 'A',
          artist: 'Artist',
          lengthSeconds: 180,
        );
        final ytB = Track.youtubeRow(
          videoId: 'b',
          title: 'B',
          artist: 'Artist',
          lengthSeconds: 180,
        );
        final ytC = Track.youtubeRow(
          videoId: 'c',
          title: 'C',
          artist: 'Artist',
          lengthSeconds: 180,
        );
        final fakeYoutube = FakeYoutubeClient();
        final localEngine = FakePlaybackEngine();
        final local = Conductor(
          tracksRepo: tracksRepo,
          playlists: playlists,
          listens: listens,
          lyrics: DriftLyricsRepository(db),
          bookmarks: DriftBookmarkRepository(db),
          prefs: prefs,
          engine: localEngine,
          youtube: fakeYoutube,
          http: Dio(),
          random: Random(7),
        );
        addTearDown(local.dispose);

        // Only the tapped track (b) is requested up front.
        final started = local.start([ytA, ytB, ytC], 1);
        await _pump();
        expect(local.resolving, isTrue);
        expect(localEngine.sources, isEmpty);
        expect(fakeYoutube.calls, ['b']);

        fakeYoutube.completers['b']!.complete('https://stream/b');
        await started;
        await _pump();

        // Playing already, with fallback sources for the rest; the
        // background resolution of a and c has begun.
        expect(localEngine.playing, isTrue);
        expect(local.current, ytB);
        expect(localEngine.sourceTags, [ytA.id, ytB.id, ytC.id]);
        expect(localEngine.sources[1].uri.toString(), 'https://stream/b');
        expect(localEngine.sources[0].uri.toString(), contains('watch?v=a'));
        expect(localEngine.sources[2].uri.toString(), contains('watch?v=c'));
        expect(fakeYoutube.calls, containsAll(<String>['a', 'c']));

        // Background completions swap streams in place: same order,
        // same length, current track untouched.
        fakeYoutube.completers['a']!.complete('https://stream/a');
        fakeYoutube.completers['c']!.complete('https://stream/c');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await _pump();

        expect(localEngine.sources, hasLength(3));
        expect(localEngine.sourceTags, [ytA.id, ytB.id, ytC.id]);
        expect(localEngine.sources.map((s) => s.uri.toString()), [
          'https://stream/a',
          'https://stream/b',
          'https://stream/c',
        ]);
        expect(local.index, 1);
        expect(local.current, ytB);
      },
    );

    test('skipToNext/Previous drive the engine', () async {
      final a = _device(1);
      final b = _device(2);
      final c = _device(3);
      await conductor.start([a, b, c], 0);
      await _pump();

      await conductor.skipToNext();
      await _pump();
      expect(conductor.index, 1);
      expect(conductor.current, b);

      await conductor.skipToPrevious();
      await _pump();
      expect(conductor.index, 0);
      expect(conductor.current, a);
    });

    test('early manual skip records a taste skip; late/end do not', () async {
      final a = _device(1);
      final b = _device(2);
      final c = _device(3);
      await conductor.start([a, b, c], 0);
      await _pump();

      // Play a for ~5s (position deltas must stay under 2s to count).
      for (var s = 1; s <= 5; s++) {
        engine.emitPosition(Duration(seconds: s));
        await _pump();
      }
      await conductor.skipToNext();
      await _pump();
      expect(conductor.tasteSkips()[a.id], 1);

      // Play b for ~30s, then skip: past the early threshold, no record.
      for (var s = 1; s <= 30; s++) {
        engine.emitPosition(Duration(seconds: s));
        await _pump();
      }
      await conductor.skipToNext();
      await _pump();
      expect(conductor.tasteSkips()[b.id], isNull);
      expect(conductor.tasteSkips()[a.id], 1);

      // Natural track end on c is not a skip either.
      for (var s = 1; s <= 5; s++) {
        engine.emitPosition(Duration(seconds: s));
        await _pump();
      }
      await engine.simulateTrackEnd();
      await _pump();
      // simulateTrackEnd at the last index does not advance; still,
      // no skip may be recorded for c via any path above.
      expect(conductor.tasteSkips()[c.id], isNull);
    });

    test('taste skip helpers decode/bump/cap', () {
      expect(decodeTasteSkips(null), isEmpty);
      expect(decodeTasteSkips('not json'), isEmpty);
      expect(decodeTasteSkips('{"a":2,"b":"x","c":0,"d":-1}'), {'a': 2});
      expect(bumpTasteSkip({'a': 1}, 'a'), {'a': 2});
      expect(bumpTasteSkip({'a': 1}, 'b'), {'a': 1, 'b': 1});
      final capped = bumpTasteSkip({
        for (var i = 0; i < kTasteSkipsMaxEntries; i++) 't$i': 1,
      }, 'tNew');
      expect(capped, hasLength(kTasteSkipsMaxEntries));
      expect(capped.containsKey('t0'), isFalse);
      expect(capped['tNew'], 1);
    });

    test('cast transport forwards play/pause/seek/skips to session', () async {
      final a = _device(1);
      final b = _device(2);
      final c = _device(3);
      await conductor.start([a, b, c], 0);
      await _pump();
      expect(engine.playing, isTrue);

      final session = FakeCastSession();
      conductor.attachCastSession(
        session,
        streamResolver: (track) async => 'https://example.com/${track.id}.mp3',
      );
      expect(conductor.isCasting, isTrue);
      expect(conductor.playing, isTrue);

      // Pause/play forward to the renderer, not the local engine.
      final pausesBefore = engine.pauseCalls;
      await conductor.pause();
      expect(session.calls, ['pause']);
      expect(engine.pauseCalls, pausesBefore);
      expect(conductor.playing, isFalse);

      await conductor.play();
      expect(session.calls, ['pause', 'resume']);
      expect(conductor.playing, isTrue);

      // Seek forwards (clamped at zero).
      await conductor.seek(const Duration(seconds: 30));
      await conductor.seek(const Duration(seconds: -5));
      expect(session.calls, containsAll(['seek:30', 'seek:0']));

      // Skip-next while casting plays the next track on the renderer
      // and moves the conductor index without touching the engine.
      final engineSkipsBefore = engine.seekToIndexCalls.length;
      await conductor.skipToNext();
      await _pump();
      expect(conductor.index, 1);
      expect(session.calls.last, contains('playTrack:https://example.com/'));
      expect(engine.seekToIndexCalls.length, engineSkipsBefore);

      // Skip-previous with renderer position >3s restarts the track.
      session.fakePosition = const Duration(seconds: 42);
      await conductor.skipToPrevious();
      expect(session.calls.last, 'seek:0');
      expect(conductor.index, 1);

      // Detach restores local-engine transport.
      conductor.detachCastSession();
      expect(conductor.isCasting, isFalse);
      final playsBefore = engine.playCalls;
      await conductor.play();
      expect(engine.playCalls, playsBefore + 1);
    });

    test('output profiles persist and apply on route change', () async {
      final a = _device(1);
      await conductor.start([a], 0);
      await _pump();

      await conductor.savePreset(
        'Bathroom',
        const SoundSettings(eqEnabled: true, eqGains: [6, 3, 0, -3, -6]),
      );
      await conductor.setOutputProfile('speaker', 'Bathroom');
      expect(conductor.outputProfiles['speaker'], 'Bathroom');
      expect(prefs.getString(kOutputProfilesKey), contains('Bathroom'));

      await conductor.applyRouteProfile('speaker');
      await _pump();
      expect(conductor.globalSound.eqEnabled, isTrue);
      expect(conductor.globalSound.eqGains, [6.0, 3.0, 0.0, -3.0, -6.0]);

      // Unmapped output: no-op.
      await conductor.applyRouteProfile('bluetooth');
      expect(conductor.globalSound.eqGains, [6.0, 3.0, 0.0, -3.0, -6.0]);

      // Clearing the mapping persists and stops future applies.
      await conductor.setOutputProfile('speaker', null);
      expect(conductor.outputProfiles.containsKey('speaker'), isFalse);
      await conductor.setGlobalSound(const SoundSettings());
      await conductor.applyRouteProfile('speaker');
      expect(conductor.globalSound.eqGains, isEmpty);
    });

    test(
      'queue edits keep conductor + engine order in sync and persist',
      () async {
        final a = _device(1);
        final b = _device(2);
        final c = _device(3);
        final d = _device(4);
        final e = _device(5);
        final f = _device(6);
        await tracksRepo.upsertAll([a, b, c, d, e, f]);
        await conductor.start([a, b, c, d], 1);
        await _pump();
        expect(conductor.current, b);

        await conductor.move(3, 1);
        expect(conductor.tracks.map((t) => t.id), [a.id, d.id, b.id, c.id]);
        expect(conductor.index, 2);
        expect(engine.sourceTags, conductor.tracks.map((t) => t.id).toList());

        await conductor.remove(0);
        expect(conductor.tracks.map((t) => t.id), [d.id, b.id, c.id]);
        expect(conductor.index, 1);
        expect(engine.sourceTags, conductor.tracks.map((t) => t.id).toList());

        await conductor.enqueueLast(e);
        expect(conductor.tracks.last, e);
        await conductor.enqueueNext(f);
        expect(conductor.tracks.map((t) => t.id), [
          d.id,
          b.id,
          f.id,
          c.id,
          e.id,
        ]);
        expect(conductor.index, 1);
        expect(engine.sourceTags, conductor.tracks.map((t) => t.id).toList());

        await conductor.removePlayed();
        expect(conductor.tracks.map((t) => t.id), [b.id, f.id, c.id, e.id]);
        expect(conductor.index, 0);

        await conductor.removeUpcoming();
        expect(conductor.tracks, [b]);
        expect(engine.sourceTags, [b.id]);

        await conductor.flushPersist();
        final persisted = await playlists.entries(kSessionList);
        expect(persisted.map((t) => t.id), [b.id]);
        expect(prefs.getString(kCursorKey), startsWith('${b.id}|'));
      },
    );

    test('session persist is debounced (300ms)', () async {
      final a = _device(1);
      await tracksRepo.upsertAll([a]);
      await conductor.start([a], 0);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final persisted = await playlists.entries(kSessionList);
      expect(persisted.map((t) => t.id), [a.id]);
    });

    test('shuffleQueue shuffles upcoming only, preserves position', () async {
      final items = [
        _device(1),
        _device(2),
        _device(3),
        _device(4),
        _device(5),
      ];
      await tracksRepo.upsertAll(items);
      await conductor.start(items, 0);
      await _pump();
      await engine.seek(const Duration(seconds: 42));

      await conductor.shuffleQueue();
      await _pump();

      expect(conductor.tracks.first, items.first);
      expect(conductor.index, 0);
      expect(
        conductor.tracks.map((t) => t.id).toSet(),
        items.map((t) => t.id).toSet(),
      );
      expect(engine.lastInitialPosition, const Duration(seconds: 42));
      expect(engine.sourceTags, conductor.tracks.map((t) => t.id).toList());
      expect(engine.playing, isTrue);
    });

    test('shuffle toggle saves prior order and restores it', () async {
      final items = [
        _device(1),
        _device(2),
        _device(3),
        _device(4),
        _device(5),
      ];
      await tracksRepo.upsertAll(items);
      await conductor.start(items, 1);
      await _pump();
      expect(conductor.shuffleOn, isFalse);

      await conductor.shuffle();
      await _pump();
      expect(conductor.shuffleOn, isTrue);
      expect(conductor.current, items[1]);
      expect(conductor.index, 1);
      expect(
        conductor.tracks.map((t) => t.id).toSet(),
        items.map((t) => t.id).toSet(),
      );
      expect(engine.sourceTags, conductor.tracks.map((t) => t.id).toList());

      await conductor.shuffle();
      await _pump();
      expect(conductor.shuffleOn, isFalse);
      expect(conductor.tracks, items);
      expect(conductor.current, items[1]);
      expect(conductor.index, 1);
    });

    test('named queues save/load/delete via Conductor', () async {
      final a = _device(1);
      final b = _device(2);
      final c = _device(3);
      final x = _device(9);
      await tracksRepo.upsertAll([a, b, c, x]);
      await conductor.start([a, b, c], 1);
      await engine.seek(const Duration(seconds: 12));

      await conductor.saveQueueAs('Trip');
      expect(await conductor.namedQueues(), contains('Trip'));
      expect(await playlists.listNames(), contains('queue:Trip'));
      expect(decodeCursor(prefs.getString('queuecursor:Trip')), (
        id: b.id,
        ms: 12000,
      ));

      await conductor.start([x], 0);
      await _pump();
      expect(await conductor.loadQueue('Trip'), isTrue);
      await _pump();
      expect(conductor.tracks.map((t) => t.id), [a.id, b.id, c.id]);
      expect(conductor.index, 1);
      expect(engine.lastInitialPosition, const Duration(seconds: 12));

      await conductor.deleteQueue('Trip');
      expect(await conductor.namedQueues(), isNot(contains('Trip')));
      expect(await conductor.loadQueue('Trip'), isFalse);
    });

    test('sound applies on start and on track change when owned', () async {
      final a = _device(1, replayGainDb: -6.020599913279624);
      final b = _device(2, replayGainDb: -6.020599913279624);
      await tracksRepo.upsertAll([a, b]);
      await conductor.setGlobalSound(
        SoundSettings(
          volume: 0.5,
          speed: 1.5,
          pitch: 0.8,
          skipSilence: true,
          eqEnabled: true,
          eqGains: const [3, 0, -3],
          loudnessEnabled: true,
          loudnessGainDb: 6,
        ),
      );

      await conductor.start([a, b], 0);
      await _pump();

      // ReplayGain factor 0.5 * volume 0.5, clamped.
      expect(engine.volumes.last, closeTo(0.25, 0.001));
      expect(engine.speeds, contains(1.5));
      expect(engine.pitches, contains(0.8));
      expect(engine.skipSilenceCalls, contains(isTrue));
      expect(engine.fakeEq.enabled, isTrue);
      expect(engine.fakeEq.fakeBands.take(3).map((band) => band.gainDb), [
        3.0,
        0.0,
        -3.0,
      ]);
      expect(engine.fakeLoudness.enabled, isTrue);
      expect(engine.fakeLoudness.targetGainDb, 6.0);

      final speedCallsBefore = engine.speeds.length;
      engine.emitIndex(1);
      await _pump();
      expect(conductor.current, b);
      expect(engine.speeds.length, greaterThan(speedCallsBefore));
      expect(engine.speeds.last, 1.5);
      expect(engine.volumes.last, closeTo(0.25, 0.001));
    });

    test('unowned tracks keep legacy ReplayGain-only volume', () async {
      final a = _device(1, replayGainDb: -6.020599913279624);
      await tracksRepo.upsertAll([a]);
      await conductor.start([a], 0);
      await _pump();

      expect(engine.volumes.last, closeTo(0.5, 0.001));
      expect(engine.speeds, isEmpty);
      expect(engine.pitches, isEmpty);
      expect(conductor.gainFor(a), closeTo(0.5, 0.001));

      await prefs.setBool(kReplayGainEnabledKey, false);
      expect(conductor.gainFor(a), 1.0);
    });

    test('per-item override applies to current track', () async {
      final a = _device(1);
      await tracksRepo.upsertAll([a]);
      await conductor.start([a], 0);
      await _pump();
      expect(engine.speeds, isEmpty);

      await conductor.setItemSound(a.id, const SoundOverrides(speed: 0.75));
      expect(engine.speeds.last, 0.75);
      expect(conductor.itemSoundFor(a.id)?.speed, 0.75);
      expect(conductor.effectiveSoundFor(a).speed, 0.75);

      await conductor.clearItemSound(a.id);
      expect(conductor.itemSoundFor(a.id), isNull);
    });

    test('presets: builtin apply, user save/delete', () async {
      expect(conductor.presets.map((p) => p.name), contains('Rock'));
      await conductor.applySoundPreset('Rock');
      expect(conductor.globalSound.eqEnabled, isTrue);
      expect(conductor.globalSound.eqGains, [5.0, 3.0, -1.0, 3.0, 6.0]);

      await conductor.savePreset('Mine', const SoundSettings(speed: 1.25));
      expect(conductor.presets.map((p) => p.name), contains('Mine'));
      await conductor.applySoundPreset('Mine');
      expect(conductor.globalSound.speed, 1.25);

      await conductor.deletePreset('Mine');
      expect(conductor.presets.map((p) => p.name), isNot(contains('Mine')));
    });

    test('bookmark records at engine position', () async {
      final a = _device(1);
      await tracksRepo.upsertAll([a]);
      await conductor.start([a], 0);
      await engine.seek(const Duration(seconds: 33));
      await conductor.bookmark();
      final repo = DriftBookmarkRepository(db);
      final saved = await repo.forTrack(a.id);
      expect(saved.map((b) => b.ms), [33000]);
    });

    test('browseChildren root/recent/fav/device/lists', () async {
      final a = _device(1, title: 'Alpha');
      final b = _device(2, title: 'Beta');
      final c = _device(3, title: 'Gamma');
      await tracksRepo.upsertAll([a, b, c]);
      await listens.record(a.id, stampMs: 1000, seconds: 10);
      await listens.record(c.id, stampMs: 2000, seconds: 10);
      await listens.record(b.id, stampMs: 3000, seconds: 10);
      await playlists.replaceEntries(kLikesList, [c]);
      await playlists.replaceEntries('Favs', [a, b]);

      final root = await conductor.getChildren('');
      final rootTitles = root.map((m) => m.title).toList();
      expect(
        rootTitles,
        containsAll([
          'Recently played',
          'Favourites',
          'All device music',
          'Favs',
        ]),
      );
      expect(root.any((m) => m.id == kSessionList), isFalse);

      final recent = await conductor.getChildren(kBrowseRecent);
      expect(recent.map((m) => m.id), [b.id, c.id, a.id]);
      expect(recent.every((m) => m.playable == true), isTrue);

      final fav = await conductor.getChildren(kBrowseFav);
      expect(fav.map((m) => m.id), [c.id]);

      final device = await conductor.getChildren(kBrowseDevice);
      expect(device.map((m) => m.id), [a.id, b.id, c.id]);

      final favs = await conductor.getChildren('list:Favs');
      expect(favs.map((m) => m.id), [a.id, b.id]);

      final browse = AutoBrowse(
        tracks: tracksRepo,
        playlists: playlists,
        listens: listens,
      );
      expect(await browse.findTrack(b.id), b);
      expect(await browse.findTrack(''), isNull);
      expect(await browse.browseChildren('no-such-node'), isEmpty);
    });

    test('playFromMediaId / playFromSearch start playback', () async {
      final a = _device(1, title: 'Alpha Song');
      final b = _device(2, title: 'Beta Song');
      await tracksRepo.upsertAll([a, b]);

      await conductor.playFromMediaId(b.id);
      await _pump();
      expect(conductor.tracks, [b]);
      expect(engine.playing, isTrue);

      await conductor.playFromSearch('Alpha');
      await _pump();
      expect(conductor.tracks, [a]);
    });

    test('A-B loop points cycle and seek back at B', () async {
      final a = _device(1);
      await conductor.start([a], 0);
      await _pump();

      await engine.seek(const Duration(seconds: 10));
      await conductor.loopPoints();
      expect(conductor.pointA, const Duration(seconds: 10));
      expect(conductor.pointB, isNull);

      await engine.seek(const Duration(seconds: 20));
      await conductor.loopPoints();
      expect(conductor.pointB, const Duration(seconds: 20));

      engine.emitPosition(const Duration(seconds: 21));
      await _pump();
      expect(engine.seeks, contains(const Duration(seconds: 10)));

      await conductor.loopPoints();
      expect(conductor.pointA, isNull);
      expect(conductor.pointB, isNull);
    });

    test('restore loads session paused at cursor', () async {
      final a = _device(1);
      final b = _device(2);
      await tracksRepo.upsertAll([a, b]);
      await playlists.replaceEntries(kSessionList, [a, b]);
      await prefs.setString(kCursorKey, encodeCursor(b.id, 5000));

      await conductor.restore();
      await _pump();
      expect(conductor.tracks.map((t) => t.id), [a.id, b.id]);
      expect(conductor.index, 1);
      expect(engine.lastInitialPosition, const Duration(seconds: 5));
      expect(engine.playing, isFalse);
    });
  });
}
