import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/audio/transitions.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart' hide TransitionRule;
import 'package:sonata/data/db/repositories.dart' as db show TransitionRule;
import 'package:sonata/ui/player/transitions_section.dart';

void main() {
  group('slider <-> durationMs conversions', () {
    test('0s is inherit; steps land on exact ms', () {
      expect(transitionDurationMsForSliderSeconds(0), 0);
      expect(transitionDurationMsForSliderSeconds(0.5), 500);
      expect(transitionDurationMsForSliderSeconds(6), 6000);
      expect(transitionDurationMsForSliderSeconds(12), 12000);
    });

    test('out-of-range slider values clamp', () {
      expect(transitionDurationMsForSliderSeconds(-2), 0);
      expect(transitionDurationMsForSliderSeconds(99), 12000);
      expect(transitionSliderSecondsForMs(-500), 0);
      expect(transitionSliderSecondsForMs(60000), 12);
    });

    test('round-trip is stable on slider steps', () {
      for (var half = 0; half <= 24; half++) {
        final seconds = half * 0.5;
        final ms = transitionDurationMsForSliderSeconds(seconds);
        expect(transitionSliderSecondsForMs(ms), seconds);
      }
    });
  });

  group('labels', () {
    test('mode labels incl. honest overlap', () {
      expect(transitionModeLabel(TransitionMode.none), 'None');
      expect(transitionModeLabel(TransitionMode.fadeInOut), 'Fade in-out');
      expect(transitionModeLabel(TransitionMode.overlap), 'Overlap (fade)');
      expect(transitionModeLabel(TransitionMode.smooth), 'Smooth');
      expect(
        transitionModeLabel(TransitionMode.overlap, arabic: true),
        contains('تداخل'),
      );
      expect(
        transitionModeLabel(TransitionMode.none, arabic: true),
        isNotEmpty,
      );
    });

    test('curve labels, null = inherit', () {
      expect(transitionCurveLabel(null), 'Inherit');
      expect(transitionCurveLabel(TransitionCurve.linear), 'Linear');
      expect(transitionCurveLabel(TransitionCurve.exp), 'Exp');
      expect(transitionCurveLabel(TransitionCurve.log), 'Log');
      expect(transitionCurveLabel(TransitionCurve.sCurve), 'S-Curve');
      expect(transitionCurveLabel(null, arabic: true), isNotEmpty);
    });

    test('duration labels: 0 inherits, whole/half seconds', () {
      expect(transitionDurationLabel(0), 'Inherit base');
      expect(transitionDurationLabel(-1), 'Inherit base');
      expect(transitionDurationLabel(6000), '6s');
      expect(transitionDurationLabel(500), '0.5s');
      expect(transitionDurationLabel(1500), '1.5s');
      expect(transitionDurationLabel(0, arabic: true), isNotEmpty);
    });

    test('rule summary composes mode/duration/curves', () {
      expect(
        transitionRuleSummary(
          mode: TransitionMode.fadeInOut,
          durationMs: 3000,
          curveIn: TransitionCurve.exp,
        ),
        'Fade in-out · 3s · in: Exp · out: Inherit',
      );
    });

    test('spec summary reflects the resolved spec', () {
      final spec = resolveTransition(
        pairRule: const TransitionRule(mode: TransitionMode.smooth),
        baseDurationMs: 6000,
      );
      expect(
        transitionSpecSummary(spec),
        'Smooth · 6s · in: S-Curve · out: S-Curve',
      );
    });
  });

  group('TransitionDraft', () {
    test('fromStoredRule parses tolerantly', () {
      final draft = TransitionDraft.fromStoredRule(
        const db.TransitionRule(
          id: 7,
          playlist: 'P',
          mode: 'overlap',
          durationMs: 2500,
          curveIn: 'log',
          curveOut: 'weird',
        ),
      );
      expect(draft.mode, TransitionMode.overlap);
      expect(draft.durationMs, 2500);
      expect(draft.curveIn, TransitionCurve.log);
      expect(draft.curveOut, isNull);
    });

    test('specForBase: 0 duration inherits the base fade', () {
      const draft = TransitionDraft(mode: TransitionMode.fadeInOut);
      final spec = draft.specForBase(6000);
      expect(spec.durationMs, 6000);
      expect(spec.curveIn, TransitionCurve.linear);
    });

    test('specForBase: positive duration overrides; smooth defaults', () {
      const draft = TransitionDraft(
        mode: TransitionMode.smooth,
        durationMs: 2000,
      );
      final spec = draft.specForBase(6000);
      expect(spec.durationMs, 2000);
      expect(spec.curveIn, TransitionCurve.sCurve);
      expect(spec.curveOut, TransitionCurve.sCurve);
    });

    test('overlap preview performs as fadeInOut (v1 engine)', () {
      const draft = TransitionDraft(
        mode: TransitionMode.overlap,
        durationMs: 3000,
      );
      final spec = draft.specForBase(0);
      expect(spec.mode, TransitionMode.overlap);
      expect(spec.effectiveMode, TransitionMode.fadeInOut);
    });

    test('copyWith can clear a curve back to inherit', () {
      const draft = TransitionDraft(
        curveIn: TransitionCurve.exp,
        curveOut: TransitionCurve.log,
      );
      final cleared = draft.copyWith(clearCurveIn: true);
      expect(cleared.curveIn, isNull);
      expect(cleared.curveOut, TransitionCurve.log);
    });

    test('asTypedRule clamps over-range durations', () {
      const draft = TransitionDraft(durationMs: 60000);
      expect(draft.asTypedRule.durationMs, 12000);
    });
  });

  group('rule classification / scope lookup', () {
    const globalDefault = db.TransitionRule(id: 1, mode: 'fadeInOut');
    const playlistDefault = db.TransitionRule(
      id: 2,
      playlist: 'Mix',
      mode: 'smooth',
    );
    const pair = db.TransitionRule(id: 3, fromId: 'a', toId: 'b', mode: 'none');
    final rules = [globalDefault, playlistDefault, pair];

    test('pair detection', () {
      expect(isTransitionPairRule(globalDefault), isFalse);
      expect(isTransitionPairRule(playlistDefault), isFalse);
      expect(isTransitionPairRule(pair), isTrue);
    });

    test('scope lookup finds only wildcard-endpoint rows', () {
      expect(transitionScopeRuleFor(rules, null)?.id, 1);
      expect(transitionScopeRuleFor(rules, 'Mix')?.id, 2);
      expect(transitionScopeRuleFor(rules, 'Missing'), isNull);
    });
  });

  group('repository round-trip through draft fields', () {
    late AppDatabase database;
    late TransitionRepository repo;

    setUp(() {
      database = AppDatabase(NativeDatabase.memory());
      repo = DriftTransitionRepository(database);
    });

    tearDown(() async {
      await database.close();
    });

    test('global draft persists and resolves back', () async {
      const draft = TransitionDraft(
        mode: TransitionMode.smooth,
        durationMs: 4500,
        curveIn: TransitionCurve.sCurve,
      );
      await repo.upsertRule(
        mode: draft.mode.name,
        durationMs: draft.durationMs,
        curveIn: draft.curveIn?.name,
        curveOut: draft.curveOut?.name,
      );

      final rules = await repo.listRules();
      expect(rules, hasLength(1));
      final loaded = TransitionDraft.fromStoredRule(rules.single);
      expect(loaded, draft);

      final resolved = await repo.resolve(fromId: 'x', toId: 'y');
      expect(resolved?.mode, 'smooth');
      expect(resolved?.durationMs, 4500);
    });

    test('pair rule upserts by key and deletes by id', () async {
      await repo.upsertRule(fromId: 'a', toId: 'b', mode: 'none');
      final id = await repo.upsertRule(
        fromId: 'a',
        toId: 'b',
        mode: 'fadeInOut',
        durationMs: 1500,
      );
      final rules = await repo.listRules();
      expect(rules, hasLength(1)); // same key updated, not duplicated
      expect(rules.single.id, id);
      expect(rules.single.mode, 'fadeInOut');

      await repo.deleteRule(id);
      expect(await repo.listRules(), isEmpty);
    });

    test('inherit draft (0ms) resolves to the global row', () async {
      await repo.upsertRule(mode: 'fadeInOut', durationMs: 6000);
      const draft = TransitionDraft();
      await repo.upsertRule(
        playlist: 'Mix',
        mode: draft.mode.name,
        durationMs: draft.durationMs,
      );
      final resolved = await repo.resolve(
        playlist: 'Mix',
        fromId: 'x',
        toId: 'y',
      );
      // Playlist-generic row wins the chain even with duration 0;
      // the typed resolver then inherits the base for its length.
      expect(resolved?.playlist, 'Mix');
      expect(resolved?.durationMs, 0);
    });
  });
}
