/// Signal-path sheet (Super-Namida Phase 5): one screen showing
/// exactly how the current track is being played — source file/
/// stream, container, bitrate/sample-rate (as tagged), the output
/// device's negotiated format, and the active sound chain (EQ,
/// loudness, ReplayGain, crossfade). Modeled on audiophile
/// players' signal-path readouts, using the native hi-res output
/// probe (`AudioOutputInfo`) when available.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../audio/conductor.dart';
import '../../domain/output_info.dart';
import '../../domain/track.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Label/value rows for the signal-path sheet. Pure formatting so
/// every combination (device file, YouTube adaptive stream, radio
/// live, unknown output) is unit-testable.
List<({String label, String value})> signalPathRows({
  required Track? track,
  required AudioOutputInfo? output,
  required bool eqEnabled,
  required bool loudnessEnabled,
  required double loudnessGainDb,
  required bool replayGainEnabled,
  required String crossfadeLabel,
  required bool arabic,
}) {
  String dash(String v) => v.isEmpty ? '—' : v;
  final source = switch (track?.source) {
    TrackSource.device => _tr(arabic, 'Device file', 'ملف على الجهاز'),
    TrackSource.youtube => _tr(arabic, 'YouTube Music', 'يوتيوب ميوزك'),
    TrackSource.server => _tr(arabic, 'Server stream', 'بث الخادم'),
    TrackSource.radio => _tr(arabic, 'Radio stream', 'بث إذاعي'),
    TrackSource.archive => _tr(arabic, 'Internet Archive', 'أرشيف الإنترنت'),
    null => '—',
  };
  final bitrate = track == null
      ? '—'
      : track.bitrate > 0
      ? '${track.bitrate} kbps'
      : track.source == TrackSource.youtube
      ? _tr(arabic, 'Adaptive (quality setting)', 'تكيّفي (وفق إعداد الجودة)')
      : '—';
  final sampleRate = (track != null && track.sampleRate > 0)
      ? '${track.sampleRate} Hz'
      : '—';
  final duration = track == null
      ? '—'
      : track.isLive
      ? _tr(arabic, 'Live', 'مباشر')
      : track.ms > 0
      ? clockMs(track.ms)
      : '—';
  final deviceName =
      output?.deviceName ?? output?.type ?? _tr(arabic, 'Unknown', 'غير معروف');
  return [
    (
      label: _tr(arabic, 'Track', 'المقطع'),
      value: dash(track?.title.trim() ?? ''),
    ),
    (label: _tr(arabic, 'Source', 'المصدر'), value: source),
    (
      label: _tr(arabic, 'Container', 'الحاوية'),
      value: dash(track?.format.trim() ?? ''),
    ),
    (label: _tr(arabic, 'Bitrate', 'معدل البت'), value: bitrate),
    (label: _tr(arabic, 'Sample rate', 'معدل العينة'), value: sampleRate),
    (label: _tr(arabic, 'Duration', 'المدة'), value: duration),
    (
      label: _tr(arabic, 'Output device', 'جهاز الإخراج'),
      value: dash(deviceName),
    ),
    (
      label: _tr(arabic, 'Output format', 'صيغة الإخراج'),
      value:
          output?.describe() ??
          _tr(arabic, 'Unknown format', 'صيغة غير معروفة'),
    ),
    (
      label: _tr(arabic, 'Equalizer', 'المعادل'),
      value: eqEnabled
          ? _tr(arabic, 'On (device bands)', 'يعمل (نطاقات الجهاز)')
          : _tr(arabic, 'Off', 'متوقف'),
    ),
    (
      label: 'Loudness',
      value: loudnessEnabled
          ? '${loudnessGainDb >= 0 ? '+' : ''}${loudnessGainDb.toStringAsFixed(1)} dB'
          : _tr(arabic, 'Off', 'متوقف'),
    ),
    (
      label: 'ReplayGain',
      value: replayGainEnabled
          ? _tr(arabic, 'On', 'يعمل')
          : _tr(arabic, 'Off', 'متوقف'),
    ),
    (
      label: _tr(arabic, 'Crossfade', 'الانتقال التدريجي'),
      value: crossfadeLabel,
    ),
  ];
}

/// Opens the signal-path bottom sheet for the conductor's current
/// track (probing the output device live).
Future<void> showSignalPathSheet(
  BuildContext context,
  Conductor conductor, {
  required bool arabic,
}) async {
  AudioOutputInfo? output;
  try {
    output = await conductor.fetchOutputInfo();
  } catch (_) {
    output = null;
  }
  if (!context.mounted) return;
  final sound = conductor.globalSound;
  final crossfadeSeconds = conductor.prefs.getInt(kCrossfadeSecondsKey) ?? 0;
  final rows = signalPathRows(
    track: conductor.current,
    output: output,
    eqEnabled: sound.eqEnabled,
    loudnessEnabled: sound.loudnessEnabled,
    loudnessGainDb: sound.loudnessGainDb,
    replayGainEnabled: conductor.prefs.getBool(kReplayGainEnabledKey) ?? true,
    crossfadeLabel: crossfadeSeconds > 0
        ? '${crossfadeSeconds}s'
        : _tr(arabic, 'Smart fade', 'تلاشٍ ذكي'),
    arabic: arabic,
  );
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        children: [
          Row(
            children: [
              const Icon(Icons.route_rounded),
              const SizedBox(width: 10),
              Text(
                _tr(arabic, 'Signal path', 'مسار الإشارة'),
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 130,
                    child: Text(
                      row.label,
                      style: Theme.of(sheetContext).textTheme.bodyMedium
                          ?.copyWith(
                            color: Theme.of(sheetContext)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      row.value,
                      style: Theme.of(sheetContext).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
