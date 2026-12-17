/// Rebuilt Sound screen: device EQ bands, presets, AutoEQ import,
/// draggable parametric curve (fitted onto device bands),
/// per-output profiles, hi-res output info + signal path, and
/// playback behaviours (crossfade, ReplayGain, SponsorBlock,
/// skip-silence, loudness).
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:math' show log, pow;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../audio/conductor.dart'
    show Conductor, kPlayPauseFadeOptionsMs, kReplayGainEnabledKey;
import '../audio/engine.dart';
import '../audio/sound_control.dart';
import '../core/providers.dart';
import '../data/youtube/youtube_client.dart'
    show kSponsorBlockCategoriesPrefsKey, kSponsorBlockCategoryIds;
import '../domain/autoeq.dart';
import '../domain/output_info.dart';
import 'app.dart' show isArabicLocale;
import 'control_wheel.dart' show ThumbBackButton;
import 'parametric_curve_editor.dart';
import 'signal_path_sheet.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// SponsorBlock skip toggle pref key.
const String kSponsorBlockPrefsKey = 'sponsorblock';

/// Display label for a SponsorBlock category id.
String sbCategoryLabel(String id, bool arabic) {
  if (!arabic) return id;
  return switch (id) {
    'sponsor' => 'رعاية',
    'selfpromo' => 'ترويج ذاتي',
    'interaction' => 'تفاعل',
    'intro' => 'مقدمة',
    'outro' => 'خاتمة',
    'preview' => 'معاينة',
    'hook' => 'جذب',
    'filler' => 'حشو',
    'music_offtopic' => 'خارج الموسيقى',
    _ => id,
  };
}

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

/// Built-in device EQ presets over the canonical 10 bands.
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

/// Maps [preset] onto device [bandFrequenciesHz] by nearest log
/// band (10-gain presets) or proportionally by index, clamped.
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

/// Display gains for the EQ sliders: stored gains mapped onto
/// the device bands, falling back to live gains, else zeros.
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

/// [displayGains] with band [index] replaced (clamped).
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

SoundOverrides soundOverrideWithPreampDb(SoundOverrides? current, double v) =>
    _patch(current, SoundOverrides(preampDb: v));

/// Maps stored per-band gains onto device bands for display.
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

const String _kParametricPrefsKey = 'sound.parametric.v1';

class SoundView extends ConsumerStatefulWidget {
  const SoundView({super.key});

  @override
  ConsumerState<SoundView> createState() => _SoundViewState();
}

class _SoundViewState extends ConsumerState<SoundView> {
  bool _replayGain = true;
  bool _sponsorBlock = true;
  final Set<String> _sbCategories = {...kSponsorBlockCategoryIds};
  bool _importingAutoEq = false;
  AudioOutputInfo? _outputInfo;
  bool _outputLoading = false;
  final List<({double freq, double gain, double q})> _paraFilters = [];
  int _paraSelected = 0;
  double _paraPreampDb = 0;

  Conductor get _conductor => ref.read(conductorProvider);

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(prefsProvider);
    _replayGain = prefs.getBool(kReplayGainEnabledKey) ?? true;
    _sponsorBlock = prefs.getBool(kSponsorBlockPrefsKey) ?? true;
    final storedSb = prefs.getString(kSponsorBlockCategoriesPrefsKey);
    if (storedSb != null && storedSb.trim().isNotEmpty) {
      _sbCategories
        ..clear()
        ..addAll(
          storedSb
              .split(',')
              .map((e) => e.trim().toLowerCase())
              .where(kSponsorBlockCategoryIds.contains),
        );
      if (_sbCategories.isEmpty) {
        _sbCategories.addAll(kSponsorBlockCategoryIds);
      }
    }
    _loadParametric(prefs);
    unawaited(_loadOutputInfo());
  }

  Future<void> _loadOutputInfo() async {
    setState(() => _outputLoading = true);
    AudioOutputInfo? info;
    try {
      info = await _conductor.fetchOutputInfo();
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
      // Current shape: {'filters': [...], 'preamp': dB}; legacy: a
      // bare filter list (preamp defaults to 0).
      List<Object?> filterEntries;
      if (decoded is Map) {
        final preamp = (decoded['preamp'] as num?)?.toDouble();
        if (preamp != null) _paraPreampDb = clampPreampDb(preamp);
        final filters = decoded['filters'];
        if (filters is! List) return;
        filterEntries = filters.cast<Object?>();
      } else if (decoded is List) {
        filterEntries = decoded.cast<Object?>();
      } else {
        return;
      }
      for (final entry in filterEntries) {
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
            jsonEncode({
              'preamp': _paraPreampDb,
              'filters': [
                for (final f in _paraFilters)
                  {'f': f.freq, 'g': f.gain, 'q': f.q},
              ],
            }),
          ),
    );
  }

  AutoEqProfile _paraProfile() => AutoEqProfile(
    preampDb: clampPreampDb(_paraPreampDb),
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
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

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
      final bytes = await picked.first.readAsBytes();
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
            'No filters found in that file',
            'لم يتم العثور على مرشحات في الملف',
          ),
        );
        return;
      }
      final eq = _conductor.equalizer;
      final freqs = eq.centerFrequencies;
      final fitted = fitAutoEqToBands(
        profile,
        freqs,
        minDb: eq.minDecibels ?? -15,
        maxDb: eq.maxDecibels ?? 15,
      );
      final current = _conductor.globalSound;
      await _conductor.setGlobalSound(
        current.copyWith(
          eqEnabled: true,
          eqGains: fitted,
          // AutoEQ preamp is headroom for the boosts: keep it instead
          // of silently dropping it (clamped to the preamp range).
          preampDb: clampPreampDb(profile.preampDb),
        ),
      );
      if (!mounted) return;
      _notice(_tr(arabic, 'AutoEQ profile applied', 'تم تطبيق ملف AutoEQ'));
    } finally {
      if (mounted) setState(() => _importingAutoEq = false);
    }
  }

  Widget _sectionHeader(String title) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final conductor = ref.watch(conductorProvider);
    final global = conductor.globalSound;
    final eq = conductor.equalizer;

    return Scaffold(
      appBar: AppBar(title: Text(_tr(arabic, 'Sound', 'الصوت'))),
      body: Stack(
        children: [
          StreamBuilder<List<BandHandle>>(
            stream: eq.bandsStream,
            initialData: eq.bands,
            builder: (context, snapshot) {
              final bands = snapshot.data ?? eq.bands;
              final frequencies = eq.centerFrequencies;
              final minDb = eq.minDecibels ?? -15.0;
              final maxDb = eq.maxDecibels ?? 15.0;
              final gains = eq.gains;
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 150),
                children: [
                  _sectionHeader(_tr(arabic, 'Equalizer', 'المعادل')),
                  SwitchListTile(
                    title: Text(
                      _tr(arabic, 'Enable equalizer', 'تفعيل المعادل'),
                    ),
                    value: global.eqEnabled,
                    onChanged: (v) =>
                        conductor.setGlobalSound(global.copyWith(eqEnabled: v)),
                  ),
                  if (bands.isEmpty)
                    Text(
                      _tr(
                        arabic,
                        'Device EQ bands appear once playback starts.',
                        'تظهر نطاقات المعادل بعد بدء التشغيل.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    )
                  else
                    for (var i = 0; i < bands.length; i++)
                      _slider(
                        label:
                            '${_paraFreqText(bands[i].centerFrequency)}  ${gains[i] >= 0 ? '+' : ''}${gains[i].toStringAsFixed(1)} dB',
                        value: gains[i],
                        min: minDb,
                        max: maxDb,
                        divisions: 30,
                        onChanged: (_) {},
                        onChangeEnd: (v) async {
                          await bands[i].setGain(v);
                          final next = [...global.eqGains];
                          while (next.length <= i) {
                            next.add(0);
                          }
                          next[i] = v;
                          await conductor.setGlobalSound(
                            global.copyWith(eqGains: next),
                          );
                        },
                      ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final preset in conductor.presets)
                        ActionChip(
                          label: Text(preset.name),
                          onPressed: () =>
                              conductor.applySoundPreset(preset.name),
                        ),
                    ],
                  ),
                  _slider(
                    label:
                        '${_tr(arabic, 'Preamp', 'المعزز المسبق')} '
                        '${global.preampDb >= 0 ? '+' : ''}'
                        '${global.preampDb.toStringAsFixed(1)} dB',
                    value: global.preampDb,
                    min: -12,
                    max: 12,
                    divisions: 48,
                    onChanged: (_) {},
                    onChangeEnd: (v) =>
                        conductor.setGlobalSound(global.copyWith(preampDb: v)),
                  ),
                  Text(
                    _tr(
                      arabic,
                      'Headroom before the EQ boosts — lower it if loud passages clip.',
                      'مساحة أمان قبل تعزيزات المعادل — اخفضه إذا كان الصوت العالي مشوّهاً.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _importingAutoEq
                            ? null
                            : () => _importAutoEq(arabic),
                        icon: _importingAutoEq
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.file_upload_outlined),
                        label: Text(
                          _tr(arabic, 'Import AutoEQ', 'استيراد AutoEQ'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final name = await showDialog<String>(
                            context: context,
                            builder: (_) => _PresetNameDialog(arabic: arabic),
                          );
                          if (name == null || name.trim().isEmpty || !mounted) {
                            return;
                          }
                          await conductor.savePreset(
                            name.trim(),
                            conductor.globalSound,
                          );
                          if (mounted) {
                            _notice(
                              _tr(
                                arabic,
                                'Preset saved',
                                'تم حفظ الإعداد المسبق',
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.save_outlined),
                        label: Text(
                          _tr(arabic, 'Save preset', 'حفظ إعداد مسبق'),
                        ),
                      ),
                    ],
                  ),
                  _sectionHeader(
                    _tr(arabic, 'Parametric curve', 'منحنى بارامتري'),
                  ),
                  Text(
                    _tr(
                      arabic,
                      'Drag nodes to shape the curve, tap the canvas to add a filter. Apply fits it onto this device’s EQ bands.',
                      'اسحب العقد لتشكيل المنحنى، واضغط على اللوحة لإضافة مرشح. التطبيق يلائمه مع نطاقات جهازك.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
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
                  if (_paraFilters.isNotEmpty) ...[
                    const SizedBox(height: 8),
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
                            onSelected: (_) =>
                                setState(() => _paraSelected = i),
                          ),
                      ],
                    ),
                    _slider(
                      label:
                          '${_tr(arabic, 'Curve preamp', 'معزز المنحنى')} '
                          '${_paraPreampDb >= 0 ? '+' : ''}'
                          '${_paraPreampDb.toStringAsFixed(1)} dB',
                      value: _paraPreampDb,
                      min: -12,
                      max: 12,
                      divisions: 48,
                      onChanged: (v) => setState(() => _paraPreampDb = v),
                      onChangeEnd: (_) => _persistParametric(),
                    ),
                    _slider(
                      label: _tr(
                        arabic,
                        'Frequency ${_paraFreqText(_paraFilters[_paraSelected].freq)}',
                        'التردد ${_paraFreqText(_paraFilters[_paraSelected].freq)}',
                      ),
                      value: _paraSliderFromFreq(
                        _paraFilters[_paraSelected].freq,
                      ),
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
                      label:
                          'Q ${_paraFilters[_paraSelected].q.toStringAsFixed(1)}',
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
                      alignment: AlignmentDirectional.centerStart,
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
                        label: Text(
                          _tr(arabic, 'Remove filter', 'إزالة المرشح'),
                        ),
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
                                  global.copyWith(
                                    eqEnabled: true,
                                    eqGains: fitted,
                                    preampDb: clampPreampDb(_paraPreampDb),
                                  ),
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
                        label: Text(
                          _tr(arabic, 'Apply curve', 'تطبيق المنحنى'),
                        ),
                      ),
                    ],
                  ),
                  _sectionHeader(_tr(arabic, 'Audio output', 'إخراج الصوت')),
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
                  Align(
                    alignment: AlignmentDirectional.centerStart,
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
                            conductor,
                            arabic: arabic,
                          ),
                          icon: const Icon(Icons.route_rounded),
                          label: Text(
                            _tr(arabic, 'Signal path', 'مسار الإشارة'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _sectionHeader(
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
                              return conductor.presets.any(
                                    (p) => p.name == mapped,
                                  )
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
                  _sectionHeader(_tr(arabic, 'Playback', 'التشغيل')),
                  Text(
                    _tr(
                      arabic,
                      'Crossfade on skip',
                      'انتقال تدريجي عند التخطي',
                    ),
                  ),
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
                  Text(
                    _tr(
                      arabic,
                      'Fade on play / pause',
                      'تلاشٍ عند التشغيل / الإيقاف',
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final ms in kPlayPauseFadeOptionsMs)
                        ChoiceChip(
                          label: Text(
                            ms == 0 ? _tr(arabic, 'Off', 'إيقاف') : '${ms}ms',
                          ),
                          selected: conductor.playPauseFadeMs == ms,
                          onSelected: (_) => conductor.setPlayPauseFadeMs(ms),
                        ),
                    ],
                  ),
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
                    },
                  ),
                  SwitchListTile(
                    title: Text(_tr(arabic, 'Skip silence', 'تخطي الصمت')),
                    value: global.skipSilence,
                    onChanged: (v) => conductor.setGlobalSound(
                      global.copyWith(skipSilence: v),
                    ),
                  ),
                  SwitchListTile(
                    title: Text(
                      _tr(arabic, 'SponsorBlock', 'تخطي المقاطع المموّلة'),
                    ),
                    subtitle: Text(
                      _tr(
                        arabic,
                        'YouTube only, via SponsorBlock',
                        'يوتيوب فقط، عبر SponsorBlock',
                      ),
                    ),
                    value: _sponsorBlock,
                    onChanged: (v) async {
                      setState(() => _sponsorBlock = v);
                      await ref
                          .read(prefsProvider)
                          .setBool(kSponsorBlockPrefsKey, v);
                    },
                  ),
                  if (_sponsorBlock)
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final id in kSponsorBlockCategoryIds)
                          FilterChip(
                            label: Text(sbCategoryLabel(id, arabic)),
                            selected: _sbCategories.contains(id),
                            onSelected: (on) async {
                              setState(() {
                                if (on) {
                                  _sbCategories.add(id);
                                } else {
                                  _sbCategories.remove(id);
                                }
                              });
                              await ref
                                  .read(prefsProvider)
                                  .setString(
                                    kSponsorBlockCategoriesPrefsKey,
                                    _sbCategories.join(','),
                                  );
                            },
                          ),
                      ],
                    ),
                  SwitchListTile(
                    title: Text(_tr(arabic, 'Loudness', 'محسّن الجهارة')),
                    subtitle: Text(
                      _tr(
                        arabic,
                        'Dynamic-range loudness enhancement',
                        'ضغط النطاق الديناميكي',
                      ),
                    ),
                    value: global.loudnessEnabled,
                    onChanged: (v) => conductor.setGlobalSound(
                      global.copyWith(loudnessEnabled: v),
                    ),
                  ),
                  _slider(
                    label: _tr(
                      arabic,
                      'Loudness gain ${global.loudnessGainDb.toStringAsFixed(1)} dB',
                      'كسب الجهارة ${global.loudnessGainDb.toStringAsFixed(1)} dB',
                    ),
                    value: global.loudnessGainDb,
                    min: -10,
                    max: 10,
                    divisions: 40,
                    onChanged: (_) {},
                    onChangeEnd: (v) => conductor.setGlobalSound(
                      global.copyWith(loudnessGainDb: v),
                    ),
                  ),
                ],
              );
            },
          ),
          const ThumbBackButton(),
        ],
      ),
    );
  }
}

class _PresetNameDialog extends StatefulWidget {
  const _PresetNameDialog({required this.arabic});

  final bool arabic;

  @override
  State<_PresetNameDialog> createState() => _PresetNameDialogState();
}

class _PresetNameDialogState extends State<_PresetNameDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_tr(widget.arabic, 'Save preset', 'حفظ إعداد مسبق')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: _tr(widget.arabic, 'Preset name', 'اسم الإعداد المسبق'),
        ),
        onSubmitted: (_) => Navigator.pop(context, _controller.text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_tr(widget.arabic, 'Cancel', 'إلغاء')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(_tr(widget.arabic, 'Save', 'حفظ')),
        ),
      ],
    );
  }
}
