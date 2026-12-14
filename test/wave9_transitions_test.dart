import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/audio/conductor.dart';
import 'package:sonata/audio/engine.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart' hide TransitionRule;
import 'package:sonata/data/youtube/youtube_client.dart';
import 'package:sonata/domain/track.dart';

// ---------------------------------------------------------------------------
// Pure model: curves
// ---------------------------------------------------------------------------

void main() {
  group('curveValue', () {
    test('linear is identity on 0..1', () {
      for (final t in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        expect(curveValue(TransitionCurve.linear, t), t);
      }
    });

    test('exp is pow(t, 2): slow start', () {
      expect(curveValue(TransitionCurve.exp, 0), 0);
      expect(curveValue(TransitionCurve.exp, 0.25), closeTo(0.0625, 1e-12));
      expect(curveValue(TransitionCurve.exp, 0.5), closeTo(0.25, 1e-12));
      expect(curveValue(TransitionCurve.exp, 1), 1);
    });

    test('log is pow(t, 0.5): fast start', () {
      expect(curveValue(TransitionCurve.log, 0), 0);
      expect(curveValue(TransitionCurve.log, 0.25), closeTo(0.5, 1e-12));
      expect(curveValue(TransitionCurve.log, 0.5), closeTo(0.7071, 1e-4));
      expect(curveValue(TransitionCurve.log, 1), 1);
    });

    test('sCurve smoothstep: midpoint exactly 0.5', () {
      expect(curveValue(TransitionCurve.sCurve, 0), 0);
      expect(curveValue(TransitionCurve.sCurve, 0.25), closeTo(0.15625, 1e-12));
      expect(curveValue(TransitionCurve.sCurve, 0.5), 0.5);
      expect(curveValue(TransitionCurve.sCurve, 0.75), closeTo(0.84375, 1e-12));
      expect(curveValue(TransitionCurve.sCurve, 1), 1);
    });

    test('all curves clamp input and stay monotonic', () {
      for (final curve in TransitionCurve.values) {
        expect(curveValue(curve, -0.5), 0, reason: '$curve below range');
        expect(curveValue(curve, 1.5), 1, reason: '$curve above range');
        expect(curveValue(curve, double.nan), 0, reason: '$curve NaN');
        expect(curveValue(curve, double.infinity), 1, reason: '$curve +inf');
        var prev = curveValue(curve, 0);
        for (var i = 1; i <= 20; i++) {
          final v = curveValue(curve, i / 20);
          expect(v, greaterThanOrEqualTo(prev), reason: '$curve at $i/20');
          expect(v, inInclusiveRange(0.0, 1.0), reason: '$curve at $i/20');
          prev = v;
        }
        expect(prev, 1, reason: '$curve endpoint');
      }
    });
  });

  group('TransitionRule parsing', () {
    test('JSON round-trip preserves every field', () {
      const rule = TransitionRule(
        playlist: 'P',
        fromId: 'a',
        toId: 'b',
        mode: TransitionMode.smooth,
        durationMs: 2500,
        curveIn: TransitionCurve.exp,
        curveOut: TransitionCurve.log,
      );
      final decoded = TransitionRule.fromJson(rule.toJson());
      expect(decoded, rule);
      expect(decoded.hashCode, rule.hashCode);
    });

    test('fromJson tolerates aliases, numeric strings, unknowns', () {
      final rule = TransitionRule.fromJson({
        'from_id': 'a',
        'to': 'b',
        'mode': 'crossfade',
        'durationMs': '1500',
        'curve_in': 's-curve',
        'curveOut': 'weird',
        'playlist': '  ',
      });
      expect(rule.fromId, 'a');
      expect(rule.toId, 'b');
      expect(rule.playlist, isNull);
      expect(rule.mode, TransitionMode.fadeInOut);
      expect(rule.durationMs, 1500);
      expect(rule.curveIn, TransitionCurve.sCurve);
      expect(rule.curveOut, isNull); // unknown curve = inherit
    });

    test('fromStored maps DB strings (incl. legacy default)', () {
      final legacy = TransitionRule.fromStored(mode: 'crossfade');
      expect(legacy.mode, TransitionMode.fadeInOut);
      expect(legacy.durationMs, 0);

      final stored = TransitionRule.fromStored(
        playlist: 'P',
        fromId: 'a',
        toId: 'b',
        mode: 'overlap',
        durationMs: -5,
        curveIn: 'exp',
        curveOut: 'log',
      );
      expect(stored.mode, TransitionMode.overlap);
      expect(stored.durationMs, 0); // negative clamps to inherit
      expect(stored.curveIn, TransitionCurve.exp);
      expect(stored.curveOut, TransitionCurve.log);
    });

    test('mode/curve string parsers', () {
      expect(transitionModeFromString('none'), TransitionMode.none);
      expect(
        transitionModeFromString(' Fade-In-Out '),
        TransitionMode.fadeInOut,
      );
      expect(transitionModeFromString('smooth'), TransitionMode.smooth);
      expect(transitionModeFromString('bogus'), TransitionMode.fadeInOut);
      expect(transitionModeFromString(null), TransitionMode.fadeInOut);
      expect(
        transitionModeFromString('bogus', fallback: TransitionMode.none),
        TransitionMode.none,
      );
      expect(transitionCurveFromString('linear'), TransitionCurve.linear);
      expect(transitionCurveFromString('scurve'), TransitionCurve.sCurve);
      expect(transitionCurveFromString('bogus'), isNull);
      expect(transitionCurveFromString(null), isNull);
    });
  });

  group('resolveTransition chain', () {
    test('no rules: base fade or hard cut', () {
      final withBase = resolveTransition(baseDurationMs: 6000);
      expect(withBase.mode, TransitionMode.fadeInOut);
      expect(withBase.durationMs, 6000);
      expect(withBase.curveIn, TransitionCurve.linear);
      expect(withBase.curveOut, TransitionCurve.linear);
      expect(withBase.isHardCut, isFalse);

      final noBase = resolveTransition(baseDurationMs: 0);
      expect(noBase.mode, TransitionMode.none);
      expect(noBase.durationMs, 0);
      expect(noBase.isHardCut, isTrue);

      final negative = resolveTransition(baseDurationMs: -5);
      expect(negative.durationMs, 0);
      expect(negative.isHardCut, isTrue);
    });

    test('pair beats playlist beats global (mode)', () {
      const pair = TransitionRule(mode: TransitionMode.none);
      const playlist = TransitionRule(mode: TransitionMode.smooth);
      const global = TransitionRule(mode: TransitionMode.overlap);

      expect(
        resolveTransition(
          pairRule: pair,
          playlistRule: playlist,
          globalRule: global,
          baseDurationMs: 6000,
        ).mode,
        TransitionMode.none,
      );
      expect(
        resolveTransition(
          playlistRule: playlist,
          globalRule: global,
          baseDurationMs: 6000,
        ).mode,
        TransitionMode.smooth,
      );
      expect(
        resolveTransition(globalRule: global, baseDurationMs: 6000).mode,
        TransitionMode.overlap,
      );
    });

    test('duration: first positive wins, 0 inherits to base', () {
      const pairZero = TransitionRule(mode: TransitionMode.fadeInOut);
      const playlistRule = TransitionRule(
        mode: TransitionMode.fadeInOut,
        durationMs: 4000,
      );
      const globalRule = TransitionRule(
        mode: TransitionMode.fadeInOut,
        durationMs: 9000,
      );

      // pair 0 -> playlist 4000 beats global 9000 and base 6000.
      expect(
        resolveTransition(
          pairRule: pairZero,
          playlistRule: playlistRule,
          globalRule: globalRule,
          baseDurationMs: 6000,
        ).durationMs,
        4000,
      );
      // pair positive beats everything below.
      const pairRule = TransitionRule(
        mode: TransitionMode.fadeInOut,
        durationMs: 2000,
      );
      expect(
        resolveTransition(
          pairRule: pairRule,
          playlistRule: playlistRule,
          baseDurationMs: 6000,
        ).durationMs,
        2000,
      );
      // all zero -> base.
      expect(
        resolveTransition(pairRule: pairZero, baseDurationMs: 6000).durationMs,
        6000,
      );
      // explicit rule duration applies even with no base fade.
      expect(
        resolveTransition(
          playlistRule: playlistRule,
          baseDurationMs: 0,
        ).durationMs,
        4000,
      );
    });

    test('curves cascade per side; smooth defaults to sCurve', () {
      const pair = TransitionRule(
        mode: TransitionMode.smooth,
        curveIn: TransitionCurve.exp,
      );
      const playlist = TransitionRule(
        mode: TransitionMode.fadeInOut,
        curveOut: TransitionCurve.log,
      );
      final spec = resolveTransition(
        pairRule: pair,
        playlistRule: playlist,
        baseDurationMs: 6000,
      );
      expect(spec.mode, TransitionMode.smooth);
      expect(spec.curveIn, TransitionCurve.exp); // from pair
      expect(spec.curveOut, TransitionCurve.log); // inherited down-chain

      // smooth with no curves anywhere -> sCurve both sides.
      final smoothDefault = resolveTransition(
        pairRule: const TransitionRule(mode: TransitionMode.smooth),
        baseDurationMs: 6000,
      );
      expect(smoothDefault.curveIn, TransitionCurve.sCurve);
      expect(smoothDefault.curveOut, TransitionCurve.sCurve);

      // fadeInOut with no curves -> linear (legacy ramps).
      final fadeDefault = resolveTransition(
        pairRule: const TransitionRule(mode: TransitionMode.fadeInOut),
        baseDurationMs: 6000,
      );
      expect(fadeDefault.curveIn, TransitionCurve.linear);
      expect(fadeDefault.curveOut, TransitionCurve.linear);
    });

    test('overlap preserves requested mode, performs as fadeInOut', () {
      final spec = resolveTransition(
        pairRule: const TransitionRule(
          mode: TransitionMode.overlap,
          durationMs: 3000,
        ),
        baseDurationMs: 0,
      );
      expect(spec.mode, TransitionMode.overlap);
      expect(spec.effectiveMode, TransitionMode.fadeInOut);
      expect(spec.isHardCut, isFalse);
    });

    test('none mode hard-cuts even with a duration', () {
      final spec = resolveTransition(
        pairRule: const TransitionRule(
          mode: TransitionMode.none,
          durationMs: 5000,
        ),
        baseDurationMs: 6000,
      );
      expect(spec.isHardCut, isTrue);
    });
  });

  group('tempo math (moved from conductor, behavior identical)', () {
    test('foldedTempoRatio table', () {
      expect(foldedTempoRatio(120, 120), 1.0);
      expect(foldedTempoRatio(60, 120), 1.0);
      expect(foldedTempoRatio(120, 60), closeTo(1.0, 1e-9));
      expect(foldedTempoRatio(120, 240), closeTo(1.0, 1e-9));
      expect(foldedTempoRatio(90, 120), closeTo(4 / 3, 1e-9));
      expect(foldedTempoRatio(0, 120), 1.0);
      expect(foldedTempoRatio(120, 0), 1.0);
    });

    test('smartFadeMs spot checks', () {
      expect(smartFadeMs(fadeSeconds: 0, bpmA: 120, bpmB: 120), 0);
      expect(smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 120), 10000);
      expect(smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 240), 10000);
      expect(smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 0), 10000);
      expect(
        smartFadeMs(fadeSeconds: 10, bpmA: 120, bpmB: 180),
        closeTo(5850, 5),
      );
      expect(smartFadeMs(fadeSeconds: 3), 3000);
    });

    test('bpmAligned (<=4%) / bpmCompatible (<=10%)', () {
      expect(bpmAligned(120, 120), isTrue);
      expect(bpmAligned(60, 120), isTrue); // octave-folded match
      expect(bpmAligned(120, 124), isTrue); // +3.3%
      expect(bpmAligned(120, 125), isFalse); // +4.2%
      expect(bpmCompatible(120, 125), isTrue);
      expect(bpmCompatible(120, 131), isTrue); // +9.2%
      expect(bpmCompatible(90, 120), isFalse); // folded clash, +33%
      expect(bpmDeviation(90, 120), closeTo(1 / 3, 1e-9));
      // Unknown tempo reads as matched (same convention as folded).
      expect(bpmAligned(0, 120), isTrue);
      expect(bpmDeviation(0, 0), 0);
    });
  });

  // -------------------------------------------------------------------------
  // Conductor integration (fake engine + real Drift transition repo)
  // -------------------------------------------------------------------------

  group('Conductor transitions (fake engine, in-memory Drift)', () {
    late AppDatabase db;
    late TransitionRepository transitionsRepo;
    late SharedPreferences prefs;
    late FakePlaybackEngine engine;
    late Conductor conductor;

    Track device(int n) =>
        Track(id: 'content://media/external/audio/media/$n', title: 'T$n');

    Future<void> pump() async {
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = AppDatabase(NativeDatabase.memory());
      transitionsRepo = DriftTransitionRepository(db);
      engine = FakePlaybackEngine();
      conductor = Conductor(
        tracksRepo: DriftTrackRepository(db),
        playlists: DriftPlaylistRepository(db),
        listens: DriftListenRepository(db),
        lyrics: DriftLyricsRepository(db),
        bookmarks: DriftBookmarkRepository(db),
        transitions: transitionsRepo,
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

    test('pair none rule hard-cuts a manual skip (no ramp)', () async {
      final a = device(1);
      final b = device(2);
      await transitionsRepo.upsertRule(
        fromId: a.id,
        toId: b.id,
        mode: 'none',
        durationMs: 4000,
      );
      await conductor.start([a, b], 0);
      await pump();
      engine.volumes.clear();

      await conductor.skipToNext();
      await pump();

      expect(engine.seekToNextCalls, hasLength(1));
      expect(conductor.index, 1);
      // At most the post-cut sound flush at unity — never a ramp.
      expect(engine.volumes, everyElement(closeTo(1.0, 1e-9)));
    });

    test('pair fade rule drives curved ramps on a manual skip', () async {
      final a = device(1);
      final b = device(2);
      await transitionsRepo.upsertRule(
        fromId: a.id,
        toId: b.id,
        mode: 'fadeInOut',
        durationMs: 400,
        curveOut: 'exp',
        curveIn: 'linear',
      );
      await conductor.start([a, b], 0);
      await pump();
      engine.volumes.clear();

      await conductor.skipToNext();
      await pump();

      expect(engine.seekToIndexCalls, [1]);
      expect(conductor.index, 1);
      // Out-ramp (exp, 4 steps): 1 - t^2. In-ramp (linear): t.
      expect(engine.volumes.length, greaterThanOrEqualTo(8));
      expect(engine.volumes.sublist(0, 4), [
        closeTo(0.9375, 1e-9),
        closeTo(0.75, 1e-9),
        closeTo(0.4375, 1e-9),
        closeTo(0.0, 1e-9),
      ]);
      expect(engine.volumes.sublist(4, 8), [
        closeTo(0.25, 1e-9),
        closeTo(0.5, 1e-9),
        closeTo(0.75, 1e-9),
        closeTo(1.0, 1e-9),
      ]);
    });

    test('global smooth default resolves and fades with sCurve', () async {
      final a = device(1);
      final b = device(2);
      await transitionsRepo.upsertRule(mode: 'smooth', durationMs: 200);

      final spec = await conductor.transitionSpecFor(a, b);
      expect(spec.mode, TransitionMode.smooth);
      expect(spec.durationMs, 200);
      expect(spec.curveIn, TransitionCurve.sCurve);
      expect(spec.curveOut, TransitionCurve.sCurve);

      await conductor.start([a, b], 0);
      await pump();
      engine.volumes.clear();
      await conductor.skipToNext();
      await pump();
      expect(engine.seekToIndexCalls, [1]);
      expect(conductor.index, 1);
      // sCurve midpoint of each 100ms half (2 steps) is 0.5 volume.
      expect(engine.volumes, contains(closeTo(0.5, 1e-9)));
      expect(engine.volumes, contains(closeTo(0.0, 1e-9)));
    });

    test(
      'playlist-scoped rules do not leak into a null-origin queue',
      () async {
        final a = device(1);
        final b = device(2);
        await transitionsRepo.upsertRule(
          playlist: 'P',
          mode: 'none',
          durationMs: 9999,
        );
        await conductor.setCrossfadeSeconds(3);

        // No start with an origin: queueOrigin is null, so
        // resolve(playlist: null) never sees the 'P' row: the spec is
        // the plain smart fade.
        expect(conductor.queueOrigin, isNull);
        final spec = await conductor.transitionSpecFor(a, b);
        expect(spec.mode, TransitionMode.fadeInOut);
        expect(spec.durationMs, 3000);
      },
    );

    test(
      'playlist origin resolves playlist pair rule over global pair',
      () async {
        final a = device(1);
        final b = device(2);
        await transitionsRepo.upsertRule(
          playlist: 'Trip',
          fromId: a.id,
          toId: b.id,
          mode: 'fadeInOut',
          durationMs: 4000,
        );
        await transitionsRepo.upsertRule(
          fromId: a.id,
          toId: b.id,
          mode: 'none',
          durationMs: 9000,
        );

        await conductor.start([a, b], 0, origin: 'Trip');
        await pump();
        expect(conductor.queueOrigin, 'Trip');
        var spec = await conductor.transitionSpecFor(a, b);
        expect(spec.mode, TransitionMode.fadeInOut);
        expect(spec.durationMs, 4000);

        // Null origin: the global pair rule wins (and the cached
        // 'Trip' rule must not be served for this queue).
        await conductor.start([a, b], 0);
        await pump();
        expect(conductor.queueOrigin, isNull);
        spec = await conductor.transitionSpecFor(a, b);
        expect(spec.mode, TransitionMode.none);
        expect(spec.durationMs, 9000);
        expect(spec.isHardCut, isTrue);

        // Origin-keyed cache: the 'Trip' entry is still intact.
        await conductor.start([a, b], 0, origin: 'Trip');
        await pump();
        expect(conductor.queueOrigin, 'Trip');
        spec = await conductor.transitionSpecFor(a, b);
        expect(spec.mode, TransitionMode.fadeInOut);
        expect(spec.durationMs, 4000);

        // An empty start clears the origin.
        await conductor.start([], 0);
        expect(conductor.queueOrigin, isNull);
        expect(conductor.tracks, isEmpty);
      },
    );

    test('loadQueue sets queueOrigin to the named queue', () async {
      final a = device(1);
      final b = device(2);
      await conductor.tracksRepo.upsertAll([a, b]);
      await transitionsRepo.upsertRule(
        playlist: 'Trip',
        fromId: a.id,
        toId: b.id,
        mode: 'fadeInOut',
        durationMs: 4000,
      );
      await transitionsRepo.upsertRule(
        fromId: a.id,
        toId: b.id,
        mode: 'none',
        durationMs: 9000,
      );
      await conductor.start([a, b], 0);
      await pump();
      await conductor.saveQueueAs('Trip');

      await conductor.start([a, b], 0);
      await pump();
      expect(conductor.queueOrigin, isNull);
      expect(await conductor.loadQueue('Trip'), isTrue);
      await pump();
      expect(conductor.queueOrigin, 'Trip');
      final spec = await conductor.transitionSpecFor(a, b);
      expect(spec.mode, TransitionMode.fadeInOut);
      expect(spec.durationMs, 4000);
    });

    test('invalidateTransitionCache re-resolves edited rules', () async {
      final a = device(1);
      final b = device(2);
      await transitionsRepo.upsertRule(mode: 'smooth', durationMs: 200);
      expect(
        (await conductor.transitionSpecFor(a, b)).mode,
        TransitionMode.smooth,
      );

      await transitionsRepo.upsertRule(mode: 'none');
      // Cached rule still wins until invalidated.
      expect(
        (await conductor.transitionSpecFor(a, b)).mode,
        TransitionMode.smooth,
      );
      conductor.invalidateTransitionCache();
      expect(
        (await conductor.transitionSpecFor(a, b)).mode,
        TransitionMode.none,
      );
    });

    test('auto crossfade fires from the cached spec near track end', () async {
      final a = device(1);
      final b = device(2);
      await transitionsRepo.upsertRule(
        fromId: a.id,
        toId: b.id,
        mode: 'fadeInOut',
        durationMs: 800,
      );
      await conductor.start([a, b], 0);
      await pump();
      // Prime the cache (the auto trigger reads it synchronously).
      final spec = await conductor.transitionSpecFor(a, b);
      expect(spec.durationMs, 800);
      engine.volumes.clear();

      // Fake engine duration is 180s; 0.5s remaining is inside the
      // 800ms spec window (and the crossfade pref is still 0).
      engine.emitPosition(const Duration(seconds: 179, milliseconds: 500));
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      await pump();

      expect(engine.seekToIndexCalls, contains(1));
      expect(conductor.index, 1);
    });

    test('no repository: legacy smart fade from the pref', () async {
      final legacy = Conductor(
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
      addTearDown(() async => legacy.dispose());
      final a = device(1);
      final b = device(2);
      await legacy.setCrossfadeSeconds(1);
      await legacy.start([a, b], 0);
      await pump();
      engine.volumes.clear();

      await legacy.skipToNext();
      await pump();

      expect(engine.seekToIndexCalls, [1]);
      expect(legacy.index, 1);
      expect(engine.volumes.first, lessThan(1.0));
      expect(engine.volumes, contains(closeTo(0.0, 1e-9)));
      expect(engine.volumes.last, closeTo(1.0, 1e-9));
    });
  });
}

// ---------------------------------------------------------------------------
// Minimal fake engine (trimmed copy of the wave8 pattern; no platform
// players). Records seeks/volumes; duration is a fixed 180s.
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

  @override
  Future<void> setGain(double gain) async {
    gainDb = gain;
  }
}

class FakeEqualizer implements EqualizerHandle {
  final List<FakeBand> fakeBands = [FakeBand(60, 0), FakeBand(1000, 0)];
  final StreamController<List<BandHandle>> _bandsCtrl =
      StreamController<List<BandHandle>>.broadcast();
  bool _enabled = false;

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
  }
}

class FakeLoudness implements LoudnessHandle {
  bool _enabled = false;
  double _targetDb = 0;

  @override
  bool get enabled => _enabled;

  @override
  Future<void> setEnabled(bool on) async {
    _enabled = on;
  }

  @override
  double get targetGainDb => _targetDb;

  @override
  Future<void> setTargetGainDb(double gainDb) async {
    _targetDb = gainDb;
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

  final List<int> seekToIndexCalls = [];
  final List<int> seekToNextCalls = [];
  final List<int> seekToPreviousCalls = [];
  final List<double> volumes = [];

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
    _positionCtrl.add(_position);
    _durationCtrl.add(_duration);
    _processingCtrl.add(Processing.ready);
  }

  @override
  Future<void> addToQueue(EngineSource s) async {
    sources.add(s);
    _index ??= 0;
  }

  @override
  Future<void> removeFromQueueAt(int i) async {
    sources.removeAt(i);
  }

  @override
  Future<void> moveInQueue(int from, int to) async {
    final source = sources.removeAt(from);
    sources.insert(to, source);
  }

  @override
  Future<void> play() async {
    _playing = true;
    _playingCtrl.add(true);
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _playingCtrl.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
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
    seekToNextCalls.add(_index ?? 0);
    if (hasNext) await seekToIndex(_index! + 1);
  }

  @override
  Future<void> seekToPrevious() async {
    seekToPreviousCalls.add(_index ?? 0);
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
  Future<void> setSpeed(double s) async {}

  @override
  Future<void> setPitch(double p) async {}

  @override
  Future<void> setSkipSilence(bool on) async {}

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

  void emitPosition(Duration d) {
    _position = d;
    _positionCtrl.add(d);
  }
}
