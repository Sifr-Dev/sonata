// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:math' as math;

import 'package:flutter/material.dart' show Offset, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/autoeq.dart';
import 'package:sonata/domain/output_info.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/player/parametric_curve_editor.dart';
import 'package:sonata/ui/player/signal_path_sheet.dart';

void main() {
  group('parametric curve mappings', () {
    test('frequency endpoints + log midpoint', () {
      expect(paraFreqToX(20, 800), 0);
      expect(paraFreqToX(20000, 800), 800);
      final expected1000 = 800 * math.log(1000 / 20) / math.log(1000);
      expect(paraFreqToX(1000, 800), closeTo(expected1000, 0.01));
    });

    test('gain endpoints + center', () {
      expect(paraGainToY(12, 174), 0);
      expect(paraGainToY(-12, 174), 174);
      expect(paraGainToY(0, 174), closeTo(87, 0.001));
    });

    test('round-trips within tolerance', () {
      for (final f in [
        20.0,
        55.0,
        100.0,
        440.0,
        1000.0,
        3000.0,
        12000.0,
        20000.0,
      ]) {
        final back = paraXToFreq(paraFreqToX(f, 800), 800);
        expect(back / f, closeTo(1, 0.01), reason: 'freq $f');
      }
      for (final g in [-12.0, -6.0, -1.5, 0.0, 3.25, 12.0]) {
        final back = paraYToGain(paraGainToY(g, 174), 174);
        expect(back, closeTo(g, 0.01), reason: 'gain $g');
      }
    });

    test('inputs clamp into the plot', () {
      expect(paraFreqToX(5, 800), 0);
      expect(paraFreqToX(99999, 800), 800);
      expect(paraXToFreq(-100, 800), 20);
      expect(paraXToFreq(9999, 800), 20000);
      expect(paraYToGain(-50, 174), 12);
      expect(paraYToGain(9999, 174), -12);
    });
  });

  group('paraHitNode', () {
    final filters = [
      (freq: 1000.0, gain: 0.0, q: 1.4),
      (freq: 5000.0, gain: 6.0, q: 1.4),
    ];
    const size = Size(800, 174);

    test('hits nearest node, misses empty canvas', () {
      final c0 = Offset(paraFreqToX(1000, 800), paraGainToY(0, 174));
      expect(paraHitNode(c0, filters, size), 0);
      final c1 = Offset(paraFreqToX(5000, 800), paraGainToY(6, 174));
      expect(paraHitNode(c1 + const Offset(10, 6), filters, size), 1);
      expect(paraHitNode(const Offset(30, 160), filters, size), -1);
      expect(paraHitNode(c0, const [], size), -1);
    });
  });

  group('paraFiltersToProfile response', () {
    test('peaking boost peaks near its center frequency', () {
      final profile = paraFiltersToProfile([(freq: 1000.0, gain: 6.0, q: 1.4)]);
      expect(profile.filters.single.type, 'PK');
      final atCenter = autoEqGainAt(profile, 1000);
      final atEdge = autoEqGainAt(profile, 6000);
      expect(atCenter, greaterThan(3));
      expect(atCenter, greaterThan(atEdge));
    });
  });

  group('signalPathRows', () {
    Track deviceTrack() => const Track(
      id: 'content://media/external/audio/media/7',
      title: 'Flac Song',
      artist: 'Someone',
      format: 'FLAC',
      bitrate: 1411,
      sampleRate: 44100,
      ms: 64000,
    );

    Map<String, String> byLabel(List<({String label, String value})> rows) => {
      for (final r in rows) r.label: r.value,
    };

    List<({String label, String value})> rowsFor(
      Track? track, {
      AudioOutputInfo? output,
    }) => signalPathRows(
      track: track,
      output: output,
      eqEnabled: true,
      loudnessEnabled: true,
      loudnessGainDb: 3.0,
      replayGainEnabled: false,
      crossfadeLabel: '3s',
      arabic: false,
    );

    test('device file row set', () {
      final rows = byLabel(
        rowsFor(
          deviceTrack(),
          output: const AudioOutputInfo(
            type: 'usb',
            sampleRateHz: 192000,
            bitsPerSample: 24,
            channels: 2,
            deviceName: 'DAC X',
          ),
        ),
      );
      expect(rows['Track'], 'Flac Song');
      expect(rows['Source'], 'Device file');
      expect(rows['Container'], 'FLAC');
      expect(rows['Bitrate'], '1411 kbps');
      expect(rows['Sample rate'], '44100 Hz');
      expect(rows['Duration'], '01:04');
      expect(rows['Output device'], 'DAC X');
      expect(rows['Output format'], '192 kHz · 24-bit · 2 ch');
      expect(rows['Equalizer'], contains('On'));
      expect(rows['Loudness'], '+3.0 dB');
      expect(rows['ReplayGain'], 'Off');
      expect(rows['Crossfade'], '3s');
    });

    test('youtube row reports adaptive bitrate', () {
      final yt = Track.youtubeRow(
        videoId: 'abc123XYZ09',
        title: 'Stream Song',
        artist: 'Channel',
      );
      final rows = byLabel(rowsFor(yt));
      expect(rows['Source'], 'YouTube Music');
      expect(rows['Bitrate'], contains('Adaptive'));
      expect(rows['Output format'], 'Unknown format');
      expect(rows['Output device'], 'Unknown');
    });

    test('null track degrades to dashes', () {
      final rows = byLabel(rowsFor(null));
      expect(rows['Track'], '—');
      expect(rows['Source'], '—');
      expect(rows['Bitrate'], '—');
    });
  });
}
