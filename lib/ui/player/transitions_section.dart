/// Transitions editor section for the Sound screen: the global /
/// per-playlist default rule, per-pair rules, and pure helpers.
///
/// Persisted through `TransitionRepository` (`lib/data/db/
/// repositories.dart`, stringly-typed rows) and resolved by the
/// engine model in `lib/audio/transitions.dart` (typed rules).
/// After every write the conductor's transition cache is dropped
/// (`invalidateTransitionCache`) so the next skip re-resolves.
///
/// v1 honesty notes (see `conductor.dart`): the conductor always
/// resolves with `playlist: null` (it tracks no queue-origin
/// playlist), so per-playlist rules are stored now but only take
/// effect once queue origin is tracked; `overlap` is performed by
/// the single engine as fade-in-out (labelled "Overlap (fade)").
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/transitions.dart';
import '../../core/providers.dart';
import '../../data/db/repositories.dart' as db show TransitionRule;
import '../../domain/track.dart';

// ---------------------------------------------------------------------------
// Pure helpers (unit-tested in test/wave10_transitions_ui_test.dart)
// ---------------------------------------------------------------------------

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Slider range for a rule duration: 0..12 s in 0.5 s steps.
const double kTransitionSliderMaxSeconds = 12;

/// Converts a slider position (seconds, 0..12) to stored milliseconds.
int transitionDurationMsForSliderSeconds(double seconds) =>
    (seconds.clamp(0, kTransitionSliderMaxSeconds) * 1000).round();

/// Converts stored milliseconds to a slider position in seconds
/// (clamped to the slider range; 0 = inherit).
double transitionSliderSecondsForMs(int durationMs) =>
    (durationMs / 1000).clamp(0, kTransitionSliderMaxSeconds).toDouble();

/// Human label for a transition mode. Overlap is labelled honestly:
/// the v1 single engine performs it as a fade.
String transitionModeLabel(TransitionMode mode, {bool arabic = false}) =>
    switch (mode) {
      TransitionMode.none => _tr(arabic, 'None', 'لا انتقال'),
      TransitionMode.fadeInOut => _tr(arabic, 'Fade in-out', 'تلاشي دخول/خروج'),
      TransitionMode.overlap => _tr(arabic, 'Overlap (fade)', 'تداخل (تلاشي)'),
      TransitionMode.smooth => _tr(arabic, 'Smooth', 'سلس'),
    };

/// Human label for a curve; null reads as "inherit".
String transitionCurveLabel(TransitionCurve? curve, {bool arabic = false}) =>
    switch (curve) {
      null => _tr(arabic, 'Inherit', 'موروث'),
      TransitionCurve.linear => _tr(arabic, 'Linear', 'خطي'),
      TransitionCurve.exp => _tr(arabic, 'Exp', 'أسي'),
      TransitionCurve.log => _tr(arabic, 'Log', 'لوغاريتمي'),
      TransitionCurve.sCurve => _tr(arabic, 'S-Curve', 'منحنى S'),
    };

/// Human label for a stored duration; 0 means "inherit the base".
String transitionDurationLabel(int durationMs, {bool arabic = false}) {
  if (durationMs <= 0) return _tr(arabic, 'Inherit base', 'يرث الأساسي');
  if (durationMs % 1000 == 0) return '${durationMs ~/ 1000}s';
  final seconds = durationMs / 1000;
  final text = seconds == seconds.roundToDouble()
      ? '${seconds.round()}'
      : seconds.toStringAsFixed(1);
  return '${text}s';
}

/// One-line summary of a rule's fields (row subtitles / previews).
String transitionRuleSummary({
  required TransitionMode mode,
  required int durationMs,
  TransitionCurve? curveIn,
  TransitionCurve? curveOut,
  bool arabic = false,
}) =>
    '${transitionModeLabel(mode, arabic: arabic)} · '
    '${transitionDurationLabel(durationMs, arabic: arabic)} · '
    '${_tr(arabic, 'in', 'دخول')}: ${transitionCurveLabel(curveIn, arabic: arabic)} · '
    '${_tr(arabic, 'out', 'خروج')}: ${transitionCurveLabel(curveOut, arabic: arabic)}';

/// One-line preview of a fully resolved spec.
String transitionSpecSummary(TransitionSpec spec, {bool arabic = false}) =>
    transitionRuleSummary(
      mode: spec.mode,
      durationMs: spec.durationMs,
      curveIn: spec.curveIn,
      curveOut: spec.curveOut,
      arabic: arabic,
    );

/// A stored row is a pair rule when either endpoint is pinned.
bool isTransitionPairRule(db.TransitionRule rule) =>
    rule.fromId != null || rule.toId != null;

/// The scope-default row (both endpoints wildcards) for [playlist]
/// (null = the global default), or null when unset.
db.TransitionRule? transitionScopeRuleFor(
  List<db.TransitionRule> rules,
  String? playlist,
) {
  for (final rule in rules) {
    if (rule.playlist == playlist && rule.fromId == null && rule.toId == null) {
      return rule;
    }
  }
  return null;
}

/// Editable draft of one rule's fields (mode/duration/curves),
/// independent of its scope/endpoints.
class TransitionDraft {
  const TransitionDraft({
    this.mode = TransitionMode.fadeInOut,
    this.durationMs = 0,
    this.curveIn,
    this.curveOut,
  });

  /// Builds a draft from a stored (repository) row, tolerantly.
  factory TransitionDraft.fromStoredRule(db.TransitionRule rule) =>
      TransitionDraft(
        mode: transitionModeFromString(rule.mode),
        durationMs: rule.durationMs < 0 ? 0 : rule.durationMs,
        curveIn: transitionCurveFromString(rule.curveIn),
        curveOut: transitionCurveFromString(rule.curveOut),
      );

  final TransitionMode mode;

  /// Requested fade length; 0 inherits the base/smart fade.
  final int durationMs;
  final TransitionCurve? curveIn;
  final TransitionCurve? curveOut;

  /// The typed engine rule equivalent of this draft (`<= 0` and
  /// over-range durations clamp into inherit / the slider max).
  TransitionRule get asTypedRule => TransitionRule(
    mode: mode,
    durationMs: durationMs.clamp(0, 12000),
    curveIn: curveIn,
    curveOut: curveOut,
  );

  /// The effective spec this draft resolves to over [baseDurationMs]
  /// (typically `crossfadeSeconds * 1000` for a preview).
  TransitionSpec specForBase(int baseDurationMs) =>
      resolveTransition(pairRule: asTypedRule, baseDurationMs: baseDurationMs);

  TransitionDraft copyWith({
    TransitionMode? mode,
    int? durationMs,
    TransitionCurve? curveIn,
    bool clearCurveIn = false,
    TransitionCurve? curveOut,
    bool clearCurveOut = false,
  }) => TransitionDraft(
    mode: mode ?? this.mode,
    durationMs: durationMs ?? this.durationMs,
    curveIn: clearCurveIn ? null : (curveIn ?? this.curveIn),
    curveOut: clearCurveOut ? null : (curveOut ?? this.curveOut),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TransitionDraft &&
          other.mode == mode &&
          other.durationMs == durationMs &&
          other.curveIn == curveIn &&
          other.curveOut == curveOut;

  @override
  int get hashCode => Object.hash(mode, durationMs, curveIn, curveOut);

  @override
  String toString() =>
      'TransitionDraft(${mode.name} ${durationMs}ms, '
      'in: ${curveIn?.name}, out: ${curveOut?.name})';
}

// ---------------------------------------------------------------------------
// Section widget
// ---------------------------------------------------------------------------

class TransitionsSection extends ConsumerStatefulWidget {
  const TransitionsSection({super.key});

  @override
  ConsumerState<TransitionsSection> createState() => _TransitionsSectionState();
}

class _TransitionsSectionState extends ConsumerState<TransitionsSection> {
  List<String> _playlists = const [];
  String? _selectedPlaylist;
  List<db.TransitionRule> _rules = const [];
  Map<String, String> _titles = const {};
  TransitionDraft _draft = const TransitionDraft();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final playlistsRepo = ref.read(playlistRepositoryProvider);
    List<String> names;
    try {
      names = await playlistsRepo.watchListNames().first;
    } catch (_) {
      names = await playlistsRepo.listNames();
    }
    final rules = await ref.read(transitionRepositoryProvider).listRules();
    final titles = await _resolveTitles(rules);
    if (!mounted) return;
    setState(() {
      _playlists = names;
      _rules = rules;
      _titles = titles;
      _loaded = true;
      _applyScopeDraft();
    });
  }

  /// Resolves display titles for pair-rule endpoints (id fallback).
  Future<Map<String, String>> _resolveTitles(
    List<db.TransitionRule> rules,
  ) async {
    final ids = <String>{
      for (final r in rules) ...[?r.fromId, ?r.toId],
    };
    if (ids.isEmpty) return const {};
    final repo = ref.read(trackRepositoryProvider);
    final titles = <String, String>{};
    for (final id in ids) {
      try {
        final track = await repo.byId(id);
        if (track != null) titles[id] = track.title;
      } catch (_) {
        // Keep the id fallback below.
      }
    }
    return titles;
  }

  void _applyScopeDraft() {
    final rule = transitionScopeRuleFor(_rules, _selectedPlaylist);
    _draft = rule != null
        ? TransitionDraft.fromStoredRule(rule)
        : const TransitionDraft();
  }

  Future<void> _reloadRules() async {
    final rules = await ref.read(transitionRepositoryProvider).listRules();
    final titles = await _resolveTitles(rules);
    if (!mounted) return;
    setState(() {
      _rules = rules;
      _titles = titles;
    });
  }

  void _invalidate() => ref.read(conductorProvider).invalidateTransitionCache();

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveScope(bool arabic) async {
    await ref
        .read(transitionRepositoryProvider)
        .upsertRule(
          playlist: _selectedPlaylist,
          mode: _draft.mode.name,
          durationMs: _draft.durationMs,
          curveIn: _draft.curveIn?.name,
          curveOut: _draft.curveOut?.name,
        );
    _invalidate();
    await _reloadRules();
    if (mounted) {
      _notice(_tr(arabic, 'Transition saved', 'تم حفظ الانتقال'));
    }
  }

  Future<void> _editPairRule(db.TransitionRule rule, bool arabic) async {
    var draft = TransitionDraft.fromStoredRule(rule);
    final fromLabel = _titles[rule.fromId] ?? rule.fromId ?? '';
    final toLabel = _titles[rule.toId] ?? rule.toId ?? '';
    final outcome = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('$fromLabel → $toLabel'),
          content: SingleChildScrollView(
            child: _DraftFields(
              draft: draft,
              arabic: arabic,
              onChanged: (d) => setDialogState(() => draft = d),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'delete'),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(dialogContext).colorScheme.error,
              ),
              child: Text(_tr(arabic, 'Delete', 'حذف')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'save'),
              child: Text(_tr(arabic, 'Save', 'حفظ')),
            ),
          ],
        ),
      ),
    );
    if (outcome == null || !mounted) return;
    final repo = ref.read(transitionRepositoryProvider);
    if (outcome == 'delete') {
      await repo.deleteRule(rule.id);
    } else {
      await repo.upsertRule(
        playlist: rule.playlist,
        fromId: rule.fromId,
        toId: rule.toId,
        mode: draft.mode.name,
        durationMs: draft.durationMs,
        curveIn: draft.curveIn?.name,
        curveOut: draft.curveOut?.name,
      );
    }
    _invalidate();
    await _reloadRules();
  }

  Future<void> _addPairRule(bool arabic) async {
    Track? fromTrack;
    Track? toTrack;
    var fromHits = <Track>[];
    var toHits = <Track>[];
    var draft = const TransitionDraft();

    Future<List<Track>> search(String query) async {
      final q = query.trim();
      if (q.isEmpty) return const [];
      try {
        return await ref.read(trackRepositoryProvider).searchFts(q, limit: 8);
      } catch (_) {
        return const [];
      }
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(_tr(arabic, 'Add pair rule', 'إضافة قاعدة زوج')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _trackPicker(
                  label: _tr(arabic, 'From track', 'المقطع الأول'),
                  selected: fromTrack,
                  hits: fromHits,
                  arabic: arabic,
                  onSearch: (q) async {
                    fromHits = await search(q);
                    setDialogState(() {});
                  },
                  onPick: (t) => setDialogState(() => fromTrack = t),
                ),
                const SizedBox(height: 8),
                _trackPicker(
                  label: _tr(arabic, 'To track', 'المقطع التالي'),
                  selected: toTrack,
                  hits: toHits,
                  arabic: arabic,
                  onSearch: (q) async {
                    toHits = await search(q);
                    setDialogState(() {});
                  },
                  onPick: (t) => setDialogState(() => toTrack = t),
                ),
                const SizedBox(height: 8),
                _DraftFields(
                  draft: draft,
                  arabic: arabic,
                  onChanged: (d) => setDialogState(() => draft = d),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: fromTrack == null || toTrack == null
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: Text(_tr(arabic, 'Save', 'حفظ')),
            ),
          ],
        ),
      ),
    );
    if (saved != true || fromTrack == null || toTrack == null || !mounted) {
      return;
    }
    await ref
        .read(transitionRepositoryProvider)
        .upsertRule(
          playlist: _selectedPlaylist,
          fromId: fromTrack!.id,
          toId: toTrack!.id,
          mode: draft.mode.name,
          durationMs: draft.durationMs,
          curveIn: draft.curveIn?.name,
          curveOut: draft.curveOut?.name,
        );
    _invalidate();
    await _reloadRules();
  }

  Widget _trackPicker({
    required String label,
    required Track? selected,
    required List<Track> hits,
    required bool arabic,
    required ValueChanged<String> onSearch,
    required ValueChanged<Track> onPick,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextField(
        decoration: InputDecoration(
          labelText: selected == null ? label : '$label: ${selected.title}',
          hintText: _tr(arabic, 'Search tracks', 'بحث في المقاطع'),
        ),
        onChanged: onSearch,
      ),
      for (final track in hits)
        ListTile(
          dense: true,
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          selected: selected?.id == track.id,
          onTap: () => onPick(track),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final arabic =
        ref.watch(settingsProvider).value?.locale.languageCode == 'ar';
    final conductor = ref.watch(conductorProvider);
    final baseMs = conductor.crossfadeSeconds * 1000;
    final pairRules = [
      for (final r in _rules)
        if (isTransitionPairRule(r)) r,
    ];
    final hasScopeRule =
        transitionScopeRuleFor(_rules, _selectedPlaylist) != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
          child: Text(
            _tr(arabic, 'Transitions', 'الانتقالات'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (!_loaded)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: CircularProgressIndicator(),
          )
        else ...[
          // Scope picker: Global (null playlist) or a named playlist.
          DropdownButtonHideUnderline(
            child: DropdownButton<String?>(
              isExpanded: true,
              value: _playlists.contains(_selectedPlaylist)
                  ? _selectedPlaylist
                  : null,
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(_tr(arabic, 'Global', 'عام')),
                ),
                for (final name in _playlists)
                  DropdownMenuItem<String?>(value: name, child: Text(name)),
              ],
              onChanged: (value) => setState(() {
                _selectedPlaylist = value;
                _applyScopeDraft();
              }),
            ),
          ),
          if (_selectedPlaylist != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _tr(
                  arabic,
                  'Playlist rules are stored now; the v1 engine '
                      'resolves global/pair rules until queue origin '
                      'is tracked.',
                  'تُحفظ قواعد قائمة التشغيل الآن؛ يعالج المحرك '
                      'حاليا القواعد العامة والزوجية حتى يتم تتبع '
                      'مصدر القائمة.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          _DraftFields(
            draft: _draft,
            arabic: arabic,
            onChanged: (d) => setState(() => _draft = d),
          ),
          Text(
            '${_tr(arabic, 'Preview', 'معاينة')}: '
            '${transitionSpecSummary(_draft.specForBase(baseMs), arabic: arabic)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (!hasScopeRule)
            Text(
              _tr(
                arabic,
                'No rule for this scope yet — defaults apply.',
                'لا توجد قاعدة لهذا النطاق بعد — تُطبق الافتراضيات.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => _saveScope(arabic),
            child: Text(_tr(arabic, 'Save transition', 'حفظ الانتقال')),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
            child: Text(
              _tr(arabic, 'Pair rules', 'قواعد الأزواج'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (pairRules.isEmpty)
            Text(
              _tr(arabic, 'No pair rules yet.', 'لا توجد قواعد أزواج بعد.'),
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final rule in pairRules)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${_titles[rule.fromId] ?? rule.fromId ?? '…'} → '
                  '${_titles[rule.toId] ?? rule.toId ?? '…'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${transitionRuleSummary(mode: transitionModeFromString(rule.mode), durationMs: rule.durationMs, curveIn: transitionCurveFromString(rule.curveIn), curveOut: transitionCurveFromString(rule.curveOut), arabic: arabic)}'
                  '${rule.playlist != null ? ' · ${_tr(arabic, 'playlist', 'قائمة')}: ${rule.playlist}' : ''}',
                ),
                onTap: () => _editPairRule(rule, arabic),
              ),
          TextButton(
            onPressed: () => _addPairRule(arabic),
            child: Text(_tr(arabic, '+ Add pair rule', '‏+ إضافة قاعدة زوج')),
          ),
        ],
      ],
    );
  }
}

/// Mode/duration/curve editors for one [TransitionDraft].
class _DraftFields extends StatelessWidget {
  const _DraftFields({
    required this.draft,
    required this.onChanged,
    this.arabic = false,
  });

  final TransitionDraft draft;
  final ValueChanged<TransitionDraft> onChanged;
  final bool arabic;

  Widget _curveDropdown({
    required String label,
    required TransitionCurve? value,
    required ValueChanged<TransitionCurve?> onPicked,
  }) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<TransitionCurve?>(
        isExpanded: true,
        value: value,
        items: [
          DropdownMenuItem<TransitionCurve?>(
            value: null,
            child: Text(transitionCurveLabel(null, arabic: arabic)),
          ),
          for (final curve in TransitionCurve.values)
            DropdownMenuItem<TransitionCurve?>(
              value: curve,
              child: Text(transitionCurveLabel(curve, arabic: arabic)),
            ),
        ],
        onChanged: onPicked,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final mode in TransitionMode.values)
            ChoiceChip(
              label: Text(transitionModeLabel(mode, arabic: arabic)),
              selected: draft.mode == mode,
              onSelected: (_) => onChanged(draft.copyWith(mode: mode)),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        '${_tr(arabic, 'Duration', 'المدة')}   '
        '${transitionDurationLabel(draft.durationMs, arabic: arabic)}',
      ),
      Slider(
        min: 0,
        max: kTransitionSliderMaxSeconds,
        divisions: 24,
        value: transitionSliderSecondsForMs(draft.durationMs),
        onChanged: (v) => onChanged(
          draft.copyWith(durationMs: transitionDurationMsForSliderSeconds(v)),
        ),
      ),
      Row(
        children: [
          Expanded(
            child: _curveDropdown(
              label: _tr(arabic, 'Curve in', 'منحنى الدخول'),
              value: draft.curveIn,
              onPicked: (curve) => onChanged(
                curve == null
                    ? draft.copyWith(clearCurveIn: true)
                    : draft.copyWith(curveIn: curve),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _curveDropdown(
              label: _tr(arabic, 'Curve out', 'منحنى الخروج'),
              value: draft.curveOut,
              onPicked: (curve) => onChanged(
                curve == null
                    ? draft.copyWith(clearCurveOut: true)
                    : draft.copyWith(curveOut: curve),
              ),
            ),
          ),
        ],
      ),
    ],
  );
}
