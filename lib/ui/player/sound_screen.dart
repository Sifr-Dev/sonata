/// Sound screen: device EQ, loudness, speed/pitch/volume, per-track
/// overrides, presets, crossfade, ReplayGain and SponsorBlock.
///
/// Bound to the conductor's sound model (`lib/audio/sound_control.dart`
/// as landed): [SoundSettings] carries `volume`, `speed`, `pitch`,
/// `skipSilence`, `eqEnabled`, `eqGains` (per-band dB; empty = the
/// band layout is unknown yet), `loudnessEnabled` and
/// `loudnessGainDb` (−20..20). The global section edits the global
/// profile via `setGlobalSound`; the this-track section edits sparse
/// [SoundOverrides] merged onto the stored per-track override, so
/// untouched fields keep inheriting the global.
///
/// Device EQ preset chips use the local canonical 10-band curves
/// below, mapped onto the device bands by nearest log band
/// ([gainsForPreset]); the conductor's own preset list (built-ins +
/// user presets) applies full settings via `applySoundPreset`.
///
/// Sliders are controlled widgets with local drag state: commits fire
/// on change-end only, so the thumb never snaps back mid-drag while
/// the conductor persists asynchronously.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' show log, pow;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';

import '../../audio/conductor.dart' show Conductor, kReplayGainEnabledKey;
import '../../audio/engine.dart';
import '../../audio/sound_control.dart';
import '../../core/providers.dart';
import '../../domain/autoeq.dart';
import '../../domain/output_info.dart';
import '../widgets/track_tile.dart' show currentIsArabic, isArabicLocaleValue;
import 'parametric_curve_editor.dart';
import 'signal_path_sheet.dart';
import 'transitions_section.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

// ---------------------------------------------------------------------------
// Device EQ presets + pure mapping helpers (unit-tested)
// ---------------------------------------------------------------------------

/// A named 10-band EQ preset (gains in dB at the canonical bands).
typedef DeviceEqPreset = ({String name, List<double> gains});

/// Canonical band center frequencies (Hz) for [kDeviceEqPresets].
const List<double> kCanonicalEqFrequencies = [
  31,
  62,
  125,
  250,
  500,
  1000,
  2000,
  4000,
  8000,
  16000,
];

/// Built-in device EQ presets over the canonical 10 bands. Mapped
/// onto whatever bands the device exposes via [gainsForPreset].
const List<DeviceEqPreset> kDeviceEqPresets = [
  (name: 'Flat', gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  (name: 'Rock', gains: [5, 4, 3, 1, -1, -1, 1, 3, 4, 5]),
  (name: 'Pop', gains: [-1, 2, 4, 5, 5, 4, 2, 1, 2, 2]),
  (name: 'Jazz', gains: [3, 2, 1, 2, -1, -1, 0, 2, 3, 4]),
  (name: 'Classical', gains: [4, 3, 2, 1, -1, -1, 0, 2, 4, 4]),
  (name: 'Electronic', gains: [5, 6, 2, 0, -1, 1, 0, 2, 6, 7]),
  (name: 'Bass', gains: [7, 9, 6, 3, 0, 0, 0, 0, 0, 0]),
  (name: 'Treble', gains: [0, 0, 0, 0, 0, 1, 3, 6, 8, 9]),
  (name: 'Vocal', gains: [-3, -2, -1, 2, 5, 6, 5, 3, 1, 0]),
];

double _clampDb(double v, double lo, double hi) {
  final low = lo <= hi ? lo : hi;
  final high = lo <= hi ? hi : lo;
  if (!v.isFinite) return 0.0.clamp(low, high).toDouble();
  return v.clamp(low, high).toDouble();
}

/// Maps [preset] onto device [bandFrequenciesHz] by nearest log band,
/// clamped to [[minDb], [maxDb]]. A 10-gain preset maps through the
/// canonical table; any other length maps proportionally by index.
/// An empty frequency list yields an empty result.
List<double> gainsForPreset(
  DeviceEqPreset preset,
  List<double> bandFrequenciesHz, {
  required double minDb,
  required double maxDb,
}) {
  if (bandFrequenciesHz.isEmpty || preset.gains.isEmpty) return const [];
  int nearestCanonical(double freq) {
    var best = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < kCanonicalEqFrequencies.length; i++) {
      final ratio = freq / kCanonicalEqFrequencies[i];
      final dist = ratio >= 1 ? ratio : 1 / ratio;
      if (dist < bestDist) {
        bestDist = dist;
        best = i;
      }
    }
    return best;
  }

  final mapped = <double>[];
  for (var i = 0; i < bandFrequenciesHz.length; i++) {
    final gainsIndex = preset.gains.length == kCanonicalEqFrequencies.length
        ? nearestCanonical(bandFrequenciesHz[i])
        : (i * preset.gains.length / bandFrequenciesHz.length)
              .round()
              .clamp(0, preset.gains.length - 1)
              .toInt();
    mapped.add(_clampDb(preset.gains[gainsIndex], minDb, maxDb));
  }
  return mapped;
}

/// Maps stored per-band gains onto the device bands for display:
/// same length applies 1:1, the canonical 10 gains map by nearest
/// log band, any other length maps proportionally. All clamped.
List<double> mapStoredGainsToDeviceBands(
  List<double> storedGains,
  List<double> bandFrequenciesHz, {
  required double minDb,
  required double maxDb,
}) {
  if (bandFrequenciesHz.isEmpty || storedGains.isEmpty) return const [];
  if (storedGains.length == bandFrequenciesHz.length) {
    return [for (final g in storedGains) _clampDb(g, minDb, maxDb)];
  }
  return gainsForPreset(
    (name: '', gains: storedGains),
    bandFrequenciesHz,
    minDb: minDb,
    maxDb: maxDb,
  );
}

/// Gains to display for one editor section: the stored gains mapped
/// onto the device bands, falling back to the live device gains while
/// nothing is stored, else zeros. Empty device bands → empty display.
List<double> soundBandGainsForDisplay({
  required List<double> storedGains,
  required List<double> liveGains,
  required List<double> bandFrequenciesHz,
  required double minDb,
  required double maxDb,
}) {
  if (bandFrequenciesHz.isEmpty) return const [];
  if (storedGains.isNotEmpty) {
    return mapStoredGainsToDeviceBands(
      storedGains,
      bandFrequenciesHz,
      minDb: minDb,
      maxDb: maxDb,
    );
  }
  if (liveGains.isNotEmpty) {
    return mapStoredGainsToDeviceBands(
      liveGains,
      bandFrequenciesHz,
      minDb: minDb,
      maxDb: maxDb,
    );
  }
  return [for (var i = 0; i < bandFrequenciesHz.length; i++) 0.0];
}

/// [displayGains] with band [index] replaced by [gainDb] clamped to
/// the device range. Out-of-range indices return a copy unchanged.
List<double> soundBandGainsWithBand(
  List<double> displayGains,
  int index,
  double gainDb, {
  required double minDb,
  required double maxDb,
}) {
  if (displayGains.isEmpty) return const [];
  final next = [...displayGains];
  if (index >= 0 && index < next.length) {
    next[index] = _clampDb(gainDb, minDb, maxDb);
  }
  return next;
}

/// Sparse per-track patch helpers: merge one field over the stored
/// override (null = none yet) so untouched fields stay unset and keep
/// inheriting the global profile.
SoundOverrides _patch(SoundOverrides? current, SoundOverrides patch) =>
    (current ?? const SoundOverrides()).merge(patch);

SoundOverrides soundOverrideWithVolume(SoundOverrides? current, double v) =>
    _patch(current, SoundOverrides(volume: v));

SoundOverrides soundOverrideWithSpeed(SoundOverrides? current, double v) =>
    _patch(current, SoundOverrides(speed: v));

SoundOverrides soundOverrideWithPitch(SoundOverrides? current, double v) =>
    _patch(current, SoundOverrides(pitch: v));

SoundOverrides soundOverrideWithSkipSilence(SoundOverrides? current, bool v) =>
    _patch(current, SoundOverrides(skipSilence: v));

SoundOverrides soundOverrideWithEqEnabled(SoundOverrides? current, bool v) =>
    _patch(current, SoundOverrides(eqEnabled: v));

SoundOverrides soundOverrideWithEqGains(
  SoundOverrides? current,
  List<double> v,
) => _patch(current, SoundOverrides(eqGains: v));

SoundOverrides soundOverrideWithLoudnessEnabled(
  SoundOverrides? current,
  bool v,
) => _patch(current, SoundOverrides(loudnessEnabled: v));

SoundOverrides soundOverrideWithLoudnessGainDb(
  SoundOverrides? current,
  double v,
) => _patch(current, SoundOverrides(loudnessGainDb: v));

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

/// Prefs key for the SponsorBlock switch. The conductor loads segment
/// data best-effort today; the switch persists the preference here
/// for the skipper to honor.
const String kSponsorBlockPrefsKey = 'sponsorblock';

class SoundScreen extends ConsumerStatefulWidget {
  const SoundScreen({super.key});

  @override
  ConsumerState<SoundScreen> createState() => _SoundScreenState();
}

class _SoundScreenState extends ConsumerState<SoundScreen> {
  /// In-progress slider drags by control key (`g.speed`, `t.bands`, …).
  final _dragValues = <String, double>{};
  final _dragBands = <String, List<double>>{};

  bool _replayGain = true;
  bool _sponsorBlock = true;
  bool _importingAutoEq = false;

  /// Hi-res output info probe result (null until loaded/unavailable).
  AudioOutputInfo? _outputInfo;
  bool _outputLoading = false;

  /// Parametric-curve filters (freq Hz / gain dB / Q), persisted as
  /// JSON under [_kParametricPrefsKey] and fitted onto the device
  /// bands (see `fitAutoEqToBands`) when applied.
  static const _kParametricPrefsKey = 'sound.parametric.v1';
  final List<({double freq, double gain, double q})> _paraFilters = [];
  int _paraSelected = 0;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(prefsProvider);
    _replayGain = prefs.getBool(kReplayGainEnabledKey) ?? true;
    _sponsorBlock = prefs.getBool(kSponsorBlockPrefsKey) ?? true;
    _loadParametric(prefs);
    unawaited(_loadOutputInfo());
  }

  Future<void> _loadOutputInfo() async {
    setState(() => _outputLoading = true);
    AudioOutputInfo? info;
    try {
      info = await ref.read(conductorProvider).fetchOutputInfo();
    } catch (_) {
      info = null;
    }
    if (!mounted) return;
    setState(() {
      _outputInfo = info;
      _outputLoading = false;
    });
  }

  void _loadParametric(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(_kParametricPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final f = (entry['f'] as num?)?.toDouble();
        final g = (entry['g'] as num?)?.toDouble();
        final q = (entry['q'] as num?)?.toDouble();
        if (f == null || g == null || q == null) continue;
        _paraFilters.add((freq: f, gain: g, q: q));
      }
    } catch (_) {
      _paraFilters.clear();
    }
  }

  void _persistParametric() {
    unawaited(
      ref
          .read(prefsProvider)
          .setString(
            _kParametricPrefsKey,
            jsonEncode([
              for (final f in _paraFilters)
                {'f': f.freq, 'g': f.gain, 'q': f.q},
            ]),
          ),
    );
  }

  AutoEqProfile _paraProfile() => AutoEqProfile(
    preampDb: 0,
    filters: [
      for (final f in _paraFilters)
        AutoEqFilter(type: 'PK', freqHz: f.freq, q: f.q, gainDb: f.gain),
    ],
  );

  static double _paraFreqFromSlider(double t) => 20 * pow(1000, t).toDouble();
  static double _paraSliderFromFreq(double f) =>
      log(f.clamp(20, 20000) / 20) / log(1000);
  static double _paraQFromSlider(double t) => 0.3 * pow(8 / 0.3, t).toDouble();
  static double _paraSliderFromQ(double q) =>
      log(q.clamp(0.3, 8) / 0.3) / log(8 / 0.3);

  static String _paraFreqText(double freq) => freq >= 1000
      ? '${(freq / 1000).toStringAsFixed(freq >= 10000 ? 0 : 1)} kHz'
      : '${freq.round()} Hz';

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) => Column(
    children: [
      Text(label),
      Slider(
        min: min,
        max: max,
        divisions: divisions,
        value: value.clamp(min, max).toDouble(),
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    ],
  );

  /// Scalar slider bound to a drag key; [commit] runs on change-end
  /// only. The conductor updates its in-memory settings synchronously
  /// when a commit starts, so clearing the drag right after invoking
  /// [commit] shows the committed value without waiting on storage.
  Widget _boundSlider(
    String dragKey,
    String Function(double shown) label,
    double value, {
    required double min,
    required double max,
    required int divisions,
    required Future<void> Function(double value) commit,
  }) {
    final shown = (_dragValues[dragKey] ?? value).clamp(min, max).toDouble();
    return _slider(
      label: label(shown),
      value: shown,
      min: min,
      max: max,
      divisions: divisions,
      onChanged: (v) => setState(() => _dragValues[dragKey] = v),
      onChangeEnd: (v) {
        final pending = commit(v);
        setState(() => _dragValues.remove(dragKey));
        pending.catchError((_) {});
      },
    );
  }

  Widget _boundBandSlider(
    String dragKey,
    int index,
    List<double> displayGains, {
    required String title,
    required double min,
    required double max,
    required Future<void> Function(List<double> gains) commit,
  }) {
    final gains = _dragBands[dragKey] ?? displayGains;
    if (index >= gains.length) return const SizedBox.shrink();
    final shown = gains[index].clamp(min, max).toDouble();
    return _slider(
      label: '$title   ${shown.toStringAsFixed(1)} dB',
      value: shown,
      min: min,
      max: max,
      divisions: 30,
      onChanged: (v) => setState(() {
        final next = [...(_dragBands[dragKey] ?? displayGains)];
        if (index < next.length) next[index] = v;
        _dragBands[dragKey] = next;
      }),
      onChangeEnd: (v) {
        final edited = soundBandGainsWithBand(
          _dragBands[dragKey] ?? displayGains,
          index,
          v,
          minDb: min,
          maxDb: max,
        );
        final pending = commit(edited);
        setState(() => _dragBands.remove(dragKey));
        pending.catchError((_) {});
      },
    );
  }

  /// EQ switch + band sliders for one section. [bands] is the latest
  /// device snapshot; while it is empty (player not activated yet)
  /// only the [showStatus] section explains the wait.
  Widget _eqControls(
    BuildContext context, {
    required bool showStatus,
    required String bandDragKey,
    required List<BandHandle> bands,
    required bool enabled,
    required List<double> displayGains,
    required ValueChanged<bool> onEqChanged,
    required Future<void> Function(List<double> gains) onBandsCommit,
  }) {
    final arabic = currentIsArabic(ref);
    if (bands.isEmpty) {
      return showStatus
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _tr(
                  arabic,
                  'Equalizer bands appear once playback starts. '
                      'Start a track and reopen Sound.',
                  'تظهر نطاقات المعادل بمجرد بدء التشغيل. '
                      'ابدأ مقطعاً وأعد فتح الصوت.',
                ),
              ),
            )
          : const SizedBox.shrink();
    }
    final minDb = bands.first.minDb;
    final maxDb = bands.first.maxDb;
    return Column(
      children: [
        SwitchListTile(
          title: Text(_tr(arabic, 'Equalizer', 'المعادل')),
          value: enabled,
          onChanged: onEqChanged,
        ),
        if (enabled)
          for (var i = 0; i < bands.length; i++)
            _boundBandSlider(
              bandDragKey,
              i,
              displayGains,
              title: '${bands[i].centerFrequency.round()} Hz',
              min: minDb,
              max: maxDb,
              commit: onBandsCommit,
            ),
      ],
    );
  }

  Widget _sectionHeader(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  Future<void> _savePresetDialog(Conductor conductor) async {
    final arabic = currentIsArabic(ref);
    final controller = TextEditingController();
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          _tr(arabic, 'Save current as preset', 'حفظ الحالي كإعداد مسبق'),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Preset name', 'اسم الإعداد المسبق'),
          ),
          onSubmitted: (v) => Navigator.pop(dialogContext, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(_tr(arabic, 'Save', 'حفظ')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || picked == null) return;
    final name = picked.trim();
    if (name.isEmpty) {
      _notice(_tr(arabic, 'Enter a preset name', 'أدخل اسم الإعداد المسبق'));
      return;
    }
    try {
      await conductor.savePreset(name, conductor.globalSound);
    } on ArgumentError {
      _notice(
        _tr(arabic, 'Invalid preset name', 'اسم الإعداد المسبق غير صالح'),
      );
      return;
    }
    if (mounted) setState(() {});
  }

  Future<void> _confirmDeletePreset(Conductor conductor, String name) async {
    final arabic = currentIsArabic(ref);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_tr(arabic, 'Delete preset?', 'حذف الإعداد المسبق؟')),
        content: Text(name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_tr(arabic, 'Delete', 'حذف')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await conductor.deletePreset(name);
    if (mounted) setState(() {});
  }

  /// Imports an EqualizerAPO (.txt) AutoEQ profile: its response is
  /// sampled onto the device bands, saved as a preset, and applied so
  /// it is audible immediately. The profile preamp is headroom, not
  /// response, so it is reported but not applied.
  Future<void> _importAutoEq(bool arabic) async {
    if (_importingAutoEq) return;
    setState(() => _importingAutoEq = true);
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: _tr(arabic, 'Choose AutoEQ profile', 'اختر ملف AutoEQ'),
        type: FileType.custom,
        allowedExtensions: const ['txt'],
      );
      if (picked.isEmpty || !mounted) return;
      final file = picked.first;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      String text;
      try {
        text = utf8.decode(bytes);
      } catch (_) {
        text = latin1.decode(bytes);
      }
      final profile = parseAutoEq(text);
      if (profile.filters.isEmpty) {
        _notice(
          _tr(
            arabic,
            'No EQ filters found in that file',
            'لم يتم العثور على مرشحات معادل في هذا الملف',
          ),
        );
        return;
      }
      final conductor = ref.read(conductorProvider);
      final bands = conductor.eqBands;
      if (bands.isEmpty) {
        _notice(
          _tr(
            arabic,
            'EQ bands are not available on this device yet',
            'نطاقات المعادل غير متاحة على هذا الجهاز بعد',
          ),
        );
        return;
      }
      final gains = fitAutoEqToBands(
        profile,
        [for (final b in bands) b.centerFrequency],
        minDb: bands.first.minDb,
        maxDb: bands.first.maxDb,
      );
      var base = file.name.trim();
      final dot = base.lastIndexOf('.');
      if (dot >= 0) base = base.substring(0, dot);
      base = base
          .replaceAll(RegExp(r'[/\\]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (base.length > 48) base = base.substring(0, 48).trim();
      if (base.isEmpty) base = 'AutoEQ import';
      final taken = {
        for (final p in conductor.presets) p.name.trim().toLowerCase(),
      };
      var name = base;
      var suffix = 2;
      while (taken.contains(name.toLowerCase())) {
        final tag = ' ($suffix)';
        final stemLimit = 48 - tag.length;
        final stem = base.length > stemLimit
            ? base.substring(0, stemLimit).trim()
            : base;
        name = '$stem$tag';
        suffix++;
      }
      await conductor.savePreset(
        name,
        SoundSettings(eqEnabled: true, eqGains: gains),
      );
      await conductor.applySoundPreset(name);
      if (!mounted) return;
      setState(() {});
      final preamp = profile.preampDb;
      _notice(
        _tr(
          arabic,
          'Imported AutoEQ preset "$name"'
              '${preamp != 0 ? ' (preamp ${preamp.toStringAsFixed(1)} dB not applied)' : ''}',
          'تم استيراد إعداد AutoEQ المسبق "$name"'
              '${preamp != 0 ? ' (لم يُطبق الـpreamp ${preamp.toStringAsFixed(1)} dB)' : ''}',
        ),
      );
    } catch (_) {
      if (mounted) {
        _notice(
          _tr(
            arabic,
            'Could not import the AutoEQ profile',
            'تعذّر استيراد ملف AutoEQ',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importingAutoEq = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final conductor = ref.watch(conductorProvider);
    // Rebuild on conductor revisions so bound values track external
    // applies (preset taps, track changes), not just local drags.
    ref.watch(playbackProvider);
    final global = conductor.globalSound;
    final track = conductor.current;
    final trackId = track?.id ?? '';
    final effective = conductor.effectiveSoundFor(track);
    final trackOverride = trackId.isEmpty
        ? null
        : conductor.itemSoundFor(trackId);

    return Scaffold(
      appBar: AppBar(title: Text(_tr(arabic, 'Sound', 'الصوت'))),
      body: StreamBuilder<List<BandHandle>>(
        stream: conductor.equalizer.bandsStream,
        initialData: conductor.eqBands,
        builder: (context, snapshot) {
          final bands = snapshot.data ?? conductor.eqBands;
          final frequencies = [for (final b in bands) b.centerFrequency];
          final liveGains = [for (final b in bands) b.gainDb];
          final minDb = bands.isEmpty ? -12.0 : bands.first.minDb;
          final maxDb = bands.isEmpty ? 12.0 : bands.first.maxDb;
          final globalDisplay = soundBandGainsForDisplay(
            storedGains: global.eqGains,
            liveGains: liveGains,
            bandFrequenciesHz: frequencies,
            minDb: minDb,
            maxDb: maxDb,
          );
          final trackDisplay = soundBandGainsForDisplay(
            storedGains: effective.eqGains,
            liveGains: liveGains,
            bandFrequenciesHz: frequencies,
            minDb: minDb,
            maxDb: maxDb,
          );

          Future<void> setGlobal(SoundSettings sound) =>
              conductor.setGlobalSound(sound);
          Future<void> setTrack(SoundOverrides patch) =>
              conductor.setItemSound(trackId, patch);

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              // --- All tracks (global profile) ---
              _sectionHeader(
                context,
                _tr(arabic, 'All tracks', 'جميع المقاطع'),
              ),
              _boundSlider(
                'g.volume',
                (v) =>
                    '${_tr(arabic, 'Volume', 'مستوى الصوت')}   ${(v * 100).round()}%',
                global.volume,
                min: 0,
                max: 1,
                divisions: 20,
                commit: (v) => setGlobal(global.copyWith(volume: v)),
              ),
              _boundSlider(
                'g.speed',
                (v) =>
                    '${_tr(arabic, 'Speed', 'السرعة')}   ${v.toStringAsFixed(2)}×',
                global.speed,
                min: 0.5,
                max: 2,
                divisions: 30,
                commit: (v) => setGlobal(global.copyWith(speed: v)),
              ),
              _boundSlider(
                'g.pitch',
                (v) =>
                    '${_tr(arabic, 'Pitch', 'النغمة')}   ${v.toStringAsFixed(2)}×',
                global.pitch,
                min: 0.5,
                max: 2,
                divisions: 30,
                commit: (v) => setGlobal(global.copyWith(pitch: v)),
              ),
              SwitchListTile(
                title: Text(_tr(arabic, 'Skip silence', 'تجاوز الصمت')),
                value: global.skipSilence,
                onChanged: (v) => setGlobal(global.copyWith(skipSilence: v)),
              ),
              SwitchListTile(
                title: Text(_tr(arabic, 'Loudness enhancer', 'محسّن الجهارة')),
                subtitle: Text(
                  _tr(
                    arabic,
                    'Dynamic range compression',
                    'ضغط النطاق الديناميكي',
                  ),
                ),
                value: global.loudnessEnabled,
                onChanged: (v) =>
                    setGlobal(global.copyWith(loudnessEnabled: v)),
              ),
              if (global.loudnessEnabled)
                _boundSlider(
                  'g.loudness',
                  (v) =>
                      '${_tr(arabic, 'Loudness', 'الجهارة')}   ${v.toStringAsFixed(1)} dB',
                  global.loudnessGainDb,
                  min: -20,
                  max: 20,
                  divisions: 40,
                  commit: (v) => setGlobal(global.copyWith(loudnessGainDb: v)),
                ),
              _eqControls(
                context,
                showStatus: true,
                bandDragKey: 'g.bands',
                bands: bands,
                enabled: global.eqEnabled,
                displayGains: globalDisplay,
                onEqChanged: (v) => setGlobal(global.copyWith(eqEnabled: v)),
                onBandsCommit: (gains) =>
                    setGlobal(global.copyWith(eqGains: gains)),
              ),

              // --- This track (sparse override over the global) ---
              if (track != null) ...[
                _sectionHeader(
                  context,
                  _tr(arabic, 'This track', 'هذا المقطع'),
                ),
                Text(
                  track.title,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (trackOverride != null && !trackOverride.isEmpty)
                  Text(
                    _tr(
                      arabic,
                      'Has custom settings for this track',
                      'لديه إعدادات مخصصة لهذا المقطع',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                _boundSlider(
                  't.volume',
                  (v) =>
                      '${_tr(arabic, 'Volume', 'مستوى الصوت')}   ${(v * 100).round()}%',
                  effective.volume,
                  min: 0,
                  max: 1,
                  divisions: 20,
                  commit: (v) =>
                      setTrack(soundOverrideWithVolume(trackOverride, v)),
                ),
                _boundSlider(
                  't.speed',
                  (v) =>
                      '${_tr(arabic, 'Speed', 'السرعة')}   ${v.toStringAsFixed(2)}×',
                  effective.speed,
                  min: 0.5,
                  max: 2,
                  divisions: 30,
                  commit: (v) =>
                      setTrack(soundOverrideWithSpeed(trackOverride, v)),
                ),
                _boundSlider(
                  't.pitch',
                  (v) =>
                      '${_tr(arabic, 'Pitch', 'النغمة')}   ${v.toStringAsFixed(2)}×',
                  effective.pitch,
                  min: 0.5,
                  max: 2,
                  divisions: 30,
                  commit: (v) =>
                      setTrack(soundOverrideWithPitch(trackOverride, v)),
                ),
                SwitchListTile(
                  title: Text(_tr(arabic, 'Skip silence', 'تجاوز الصمت')),
                  value: effective.skipSilence,
                  onChanged: (v) =>
                      setTrack(soundOverrideWithSkipSilence(trackOverride, v)),
                ),
                SwitchListTile(
                  title: Text(
                    _tr(arabic, 'Loudness enhancer', 'محسّن الجهارة'),
                  ),
                  value: effective.loudnessEnabled,
                  onChanged: (v) => setTrack(
                    soundOverrideWithLoudnessEnabled(trackOverride, v),
                  ),
                ),
                if (effective.loudnessEnabled)
                  _boundSlider(
                    't.loudness',
                    (v) =>
                        '${_tr(arabic, 'Loudness', 'الجهارة')}   ${v.toStringAsFixed(1)} dB',
                    effective.loudnessGainDb,
                    min: -20,
                    max: 20,
                    divisions: 40,
                    commit: (v) => setTrack(
                      soundOverrideWithLoudnessGainDb(trackOverride, v),
                    ),
                  ),
                _eqControls(
                  context,
                  showStatus: false,
                  bandDragKey: 't.bands',
                  bands: bands,
                  enabled: effective.eqEnabled,
                  displayGains: trackDisplay,
                  onEqChanged: (v) =>
                      setTrack(soundOverrideWithEqEnabled(trackOverride, v)),
                  onBandsCommit: (gains) =>
                      setTrack(soundOverrideWithEqGains(trackOverride, gains)),
                ),
                TextButton(
                  onPressed: () {
                    conductor.clearItemSound(trackId);
                    setState(() {
                      _dragValues.removeWhere((k, _) => k.startsWith('t.'));
                      _dragBands.remove('t.bands');
                    });
                  },
                  child: Text(
                    _tr(
                      arabic,
                      'Clear this track settings',
                      'مسح إعدادات هذا المقطع',
                    ),
                  ),
                ),
              ],

              // --- Presets ---
              _sectionHeader(
                context,
                _tr(arabic, 'Presets', 'الإعدادات المسبقة'),
              ),
              Text(
                _tr(arabic, 'EQ presets', 'إعدادات المعادل المسبقة'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in kDeviceEqPresets)
                    ActionChip(
                      label: Text(preset.name),
                      onPressed: bands.isEmpty
                          ? null
                          : () {
                              final gains = gainsForPreset(
                                preset,
                                frequencies,
                                minDb: minDb,
                                maxDb: maxDb,
                              );
                              conductor.setGlobalSound(
                                global.copyWith(
                                  eqEnabled: true,
                                  eqGains: gains,
                                ),
                              );
                            },
                    ),
                ],
              ),
              if (bands.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _tr(
                      arabic,
                      'EQ presets need the device bands — start a track first.',
                      'تحتاج إعدادات المعادل المسبقة إلى نطاقات الجهاز — ابدأ مقطعاً أولاً.',
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Text(
                _tr(arabic, 'Saved presets', 'الإعدادات المسبقة المحفوظة'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in conductor.presets)
                    GestureDetector(
                      onLongPress: () =>
                          _confirmDeletePreset(conductor, preset.name),
                      child: ActionChip(
                        label: Text(preset.name),
                        onPressed: () =>
                            conductor.applySoundPreset(preset.name),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => _savePresetDialog(conductor),
                child: Text(
                  _tr(
                    arabic,
                    'Save current as preset',
                    'حفظ الحالي كإعداد مسبق',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _importingAutoEq
                    ? null
                    : () => _importAutoEq(arabic),
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(_tr(arabic, 'Import AutoEQ', 'استيراد AutoEQ')),
              ),
              Text(
                _tr(
                  arabic,
                  'Long-press a saved preset to delete it.',
                  'اضغط مطولاً على إعداد مسبق محفوظ لحذفه.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),

              // --- Parametric curve (fitted onto device bands) ---
              _sectionHeader(
                context,
                _tr(arabic, 'Parametric curve', 'منحنى بارامتري'),
              ),
              Text(
                _tr(
                  arabic,
                  'Peaking filters fitted onto this device’s EQ bands. '
                      'Apply replaces the global EQ gains.',
                  'مرشحات ذروة مُلائمة لنطاقات معادل هذا الجهاز. '
                      'التطبيق يستبدل كسب المعادل العام.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              // Draggable curve editor: drag empty canvas to add a
              // node, drag nodes to shape freq/gain (Q via slider).
              ParametricCurveEditor(
                filters: _paraFilters,
                selectedIndex: _paraFilters.isEmpty
                    ? -1
                    : _paraSelected.clamp(0, _paraFilters.length - 1),
                onSelect: (i) => setState(() => _paraSelected = i),
                onMove: (i, freq, gain) => setState(() {
                  if (i < 0 || i >= _paraFilters.length) return;
                  _paraFilters[i] = (
                    freq: freq,
                    gain: gain,
                    q: _paraFilters[i].q,
                  );
                }),
                onCreate: (freq, gain) => setState(() {
                  _paraFilters.add((freq: freq, gain: gain, q: 1.4));
                  _paraSelected = _paraFilters.length - 1;
                }),
                onDragEnd: () => _persistParametric(),
              ),
              const SizedBox(height: 4),
              Text(
                _tr(
                  arabic,
                  'Drag a node to shape the curve · tap the canvas to add a filter',
                  'اسحب عقدة لتشكيل المنحنى · اضغط على اللوحة لإضافة مرشح',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              if (_paraFilters.isEmpty)
                Text(
                  _tr(
                    arabic,
                    'No filters yet — add one to shape the curve.',
                    'لا توجد مرشحات بعد — أضف واحداً لتشكيل المنحنى.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < _paraFilters.length; i++)
                      ChoiceChip(
                        label: Text(
                          '${_paraFreqText(_paraFilters[i].freq)} '
                          '${_paraFilters[i].gain >= 0 ? '+' : ''}'
                          '${_paraFilters[i].gain.toStringAsFixed(1)}dB '
                          'Q${_paraFilters[i].q.toStringAsFixed(1)}',
                        ),
                        selected: i == _paraSelected,
                        onSelected: (_) => setState(() => _paraSelected = i),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                _slider(
                  label: _tr(
                    arabic,
                    'Frequency ${_paraFreqText(_paraFilters[_paraSelected].freq)}',
                    'التردد ${_paraFreqText(_paraFilters[_paraSelected].freq)}',
                  ),
                  value: _paraSliderFromFreq(_paraFilters[_paraSelected].freq),
                  min: 0,
                  max: 1,
                  divisions: 100,
                  onChanged: (v) => setState(() {
                    final f = _paraFilters[_paraSelected];
                    _paraFilters[_paraSelected] = (
                      freq: _paraFreqFromSlider(v),
                      gain: f.gain,
                      q: f.q,
                    );
                  }),
                  onChangeEnd: (_) => _persistParametric(),
                ),
                _slider(
                  label: _tr(
                    arabic,
                    'Gain ${_paraFilters[_paraSelected].gain.toStringAsFixed(1)} dB',
                    'الكسب ${_paraFilters[_paraSelected].gain.toStringAsFixed(1)} dB',
                  ),
                  value: _paraFilters[_paraSelected].gain,
                  min: -12,
                  max: 12,
                  divisions: 48,
                  onChanged: (v) => setState(() {
                    final f = _paraFilters[_paraSelected];
                    _paraFilters[_paraSelected] = (
                      freq: f.freq,
                      gain: v,
                      q: f.q,
                    );
                  }),
                  onChangeEnd: (_) => _persistParametric(),
                ),
                _slider(
                  label: _tr(
                    arabic,
                    'Q ${_paraFilters[_paraSelected].q.toStringAsFixed(1)}',
                    'Q ${_paraFilters[_paraSelected].q.toStringAsFixed(1)}',
                  ),
                  value: _paraSliderFromQ(_paraFilters[_paraSelected].q),
                  min: 0,
                  max: 1,
                  divisions: 100,
                  onChanged: (v) => setState(() {
                    final f = _paraFilters[_paraSelected];
                    _paraFilters[_paraSelected] = (
                      freq: f.freq,
                      gain: f.gain,
                      q: _paraQFromSlider(v),
                    );
                  }),
                  onChangeEnd: (_) => _persistParametric(),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _paraFilters.removeAt(_paraSelected);
                        if (_paraSelected >= _paraFilters.length) {
                          _paraSelected = _paraFilters.length - 1;
                        }
                      });
                      _persistParametric();
                    },
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(_tr(arabic, 'Remove filter', 'إزالة المرشح')),
                  ),
                ),
                if (bands.isNotEmpty)
                  Text(
                    'Fit: ${fitAutoEqToBands(_paraProfile(), frequencies, minDb: minDb, maxDb: maxDb).map((g) => '${g >= 0 ? '+' : ''}${g.toStringAsFixed(1)}').join(' · ')}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      setState(() {
                        _paraFilters.add((freq: 1000, gain: 0, q: 1.4));
                        _paraSelected = _paraFilters.length - 1;
                      });
                      _persistParametric();
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: Text(_tr(arabic, 'Add filter', 'إضافة مرشح')),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: (bands.isEmpty || _paraFilters.isEmpty)
                        ? null
                        : () {
                            final fitted = fitAutoEqToBands(
                              _paraProfile(),
                              frequencies,
                              minDb: minDb,
                              maxDb: maxDb,
                            );
                            conductor.setGlobalSound(
                              global.copyWith(eqEnabled: true, eqGains: fitted),
                            );
                            _notice(
                              _tr(
                                arabic,
                                'Parametric curve applied',
                                'طُبّق المنحنى البارامتري',
                              ),
                            );
                          },
                    icon: const Icon(Icons.tune_rounded),
                    label: Text(_tr(arabic, 'Apply curve', 'تطبيق المنحنى')),
                  ),
                ],
              ),

              // --- Per-output profiles (applied on route change) ---
              _sectionHeader(
                context,
                _tr(arabic, 'Output profiles', 'ملفات تعريف الإخراج'),
              ),
              Text(
                _tr(
                  arabic,
                  'Applied automatically when the audio output changes.',
                  'يُطبَّق تلقائياً عند تغيّر إخراج الصوت.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              for (final output in const [
                'wired',
                'bluetooth',
                'usb',
                'speaker',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _tr(
                            arabic,
                            switch (output) {
                              'wired' => 'Wired',
                              'bluetooth' => 'Bluetooth',
                              'usb' => 'USB',
                              _ => 'Speaker',
                            },
                            switch (output) {
                              'wired' => 'سلكي',
                              'bluetooth' => 'بلوتوث',
                              'usb' => 'USB',
                              _ => 'مكبر الصوت',
                            },
                          ),
                        ),
                      ),
                      DropdownButton<String?>(
                        value: () {
                          final mapped = conductor.outputProfiles[output];
                          return conductor.presets.any((p) => p.name == mapped)
                              ? mapped
                              : null;
                        }(),
                        hint: const Text('—'),
                        items: [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text(_tr(arabic, 'None', 'لا شيء')),
                          ),
                          for (final preset in conductor.presets)
                            DropdownMenuItem<String?>(
                              value: preset.name,
                              child: Text(preset.name),
                            ),
                        ],
                        onChanged: (name) {
                          conductor.setOutputProfile(output, name);
                          setState(() {});
                        },
                      ),
                    ],
                  ),
                ),

              // --- Hi-res output info (probed from the platform) ---
              _sectionHeader(
                context,
                _tr(arabic, 'Audio output', 'إخراج الصوت'),
              ),
              if (_outputInfo == null)
                Text(
                  _outputLoading
                      ? _tr(arabic, 'Probing output…', 'جارٍ فحص الإخراج…')
                      : _tr(
                          arabic,
                          'Output info unavailable on this device.',
                          'معلومات الإخراج غير متاحة على هذا الجهاز.',
                        ),
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else ...[
                Text(
                  [
                    if (_outputInfo!.deviceName != null &&
                        _outputInfo!.deviceName!.isNotEmpty)
                      _outputInfo!.deviceName!,
                    _outputInfo!.type,
                  ].join(' · '),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  _outputInfo!.describe(),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: _outputLoading ? null : _loadOutputInfo,
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(_tr(arabic, 'Refresh', 'تحديث')),
                    ),
                    TextButton.icon(
                      onPressed: () => showSignalPathSheet(
                        context,
                        ref.read(conductorProvider),
                        arabic: arabic,
                      ),
                      icon: const Icon(Icons.route_rounded),
                      label: Text(_tr(arabic, 'Signal path', 'مسار الإشارة')),
                    ),
                  ],
                ),
              ),

              // --- Playback behaviour ---
              _sectionHeader(context, _tr(arabic, 'Playback', 'التشغيل')),
              Text(
                _tr(arabic, 'Crossfade on skip', 'انتقال تدريجي عند التخطي'),
              ),
              Text(
                _tr(
                  arabic,
                  'Base duration — used when no transition rule overrides '
                      'it. A rule duration of 0 inherits this base (smart fade).',
                  'المدة الأساسية — تُستخدم عند عدم وجود قاعدة انتقال تتجاوزها. '
                      'مدة القاعدة 0 ترث هذه القاعدة الأساسية (تلاشٍ ذكي).',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final s in const [0, 3, 6, 12])
                    ChoiceChip(
                      label: Text(
                        s == 0 ? _tr(arabic, 'Off', 'إيقاف') : '${s}s',
                      ),
                      selected: conductor.crossfadeSeconds == s,
                      onSelected: (_) => conductor.setCrossfadeSeconds(s),
                    ),
                ],
              ),
              const TransitionsSection(),
              const SizedBox(height: 12),
              SwitchListTile(
                title: const Text('ReplayGain'),
                subtitle: Text(
                  _tr(
                    arabic,
                    'Match loudness between tracks',
                    'مطابقة مستوى الصوت بين المقاطع',
                  ),
                ),
                value: _replayGain,
                onChanged: (v) async {
                  setState(() => _replayGain = v);
                  await ref
                      .read(prefsProvider)
                      .setBool(kReplayGainEnabledKey, v);
                  // Re-apply the current track's volume so the change
                  // is audible immediately, not at the next track.
                  await conductor.refreshSoundForCurrent();
                },
              ),
              SwitchListTile(
                title: Text(
                  _tr(arabic, 'Skip sponsor segments', 'تخطي المقاطع المموّلة'),
                ),
                subtitle: Text(
                  _tr(
                    arabic,
                    'YouTube only, via SponsorBlock',
                    'يوتيوب فقط، عبر SponsorBlock',
                  ),
                ),
                value: _sponsorBlock,
                onChanged: (v) {
                  setState(() => _sponsorBlock = v);
                  ref.read(prefsProvider).setBool(kSponsorBlockPrefsKey, v);
                },
              ),
              TextButton(
                onPressed: () {
                  conductor.setGlobalSound(const SoundSettings());
                  conductor.setCrossfadeSeconds(0);
                  setState(() {
                    _dragValues.clear();
                    _dragBands.clear();
                  });
                },
                child: Text(_tr(arabic, 'Reset sound', 'إعادة ضبط الصوت')),
              ),
            ],
          );
        },
      ),
    );
  }
}
