/// Waveform seekbar + pure seek math (rebuilt front-end).
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../data/db/repositories.dart' show BookmarkData;

/// Fraction (0..1) for a horizontal pointer offset [dx] in [width].
double seekFractionForOffset(double dx, double width) {
  if (width <= 0 || !width.isFinite || !dx.isFinite) return 0;
  return (dx / width).clamp(0.0, 1.0).toDouble();
}

/// Position for a seek [fraction] of [totalMs].
Duration seekPositionForFraction(double fraction, int totalMs) {
  if (totalMs <= 0) return Duration.zero;
  final f = fraction.isFinite ? fraction.clamp(0.0, 1.0).toDouble() : 0.0;
  return Duration(milliseconds: (f * totalMs).round());
}

/// Playback progress fraction (0..1); 0 when total unknown.
double playbackFraction(int positionMs, int totalMs) {
  if (totalMs <= 0) return 0;
  return (positionMs / totalMs).clamp(0.0, 1.0).toDouble();
}

/// Deterministic pseudo-waveform bars for [trackId] (FNV-1a seeded).
List<double> seededBarsForId(String trackId, {int count = 56}) {
  var hash = 0x811c9dc5;
  for (final unit in trackId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  if (hash == 0) hash = 0x9e3779b9;
  int next() {
    hash ^= hash << 13;
    hash &= 0xFFFFFFFF;
    hash ^= hash >> 17;
    hash ^= hash << 5;
    hash &= 0xFFFFFFFF;
    return hash;
  }

  final bars = count < 1 ? 1 : count;
  return List<double>.generate(
    bars,
    (_) => 0.18 + (next() % 1000) / 1000 * 0.82,
  );
}

/// Native [realBars] clamped when usable (≥8 peaks), else seeded.
List<double> barsOrSeeded(List<double>? realBars, String trackId) {
  if (realBars != null && realBars.length >= 8) {
    return [
      for (final b in realBars) b.isFinite ? b.clamp(0.0, 1.0).toDouble() : 0.0,
    ];
  }
  return seededBarsForId(trackId);
}

/// Chapter tick fractions (strictly inside the track, sorted).
List<double> chapterTickFractions(List<int> chapterStartsMs, int totalMs) {
  if (totalMs <= 0) return const [];
  final fractions = [
    for (final ms in chapterStartsMs)
      if (ms > 0 && ms < totalMs) ms / totalMs,
  ]..sort();
  return fractions;
}

/// Bookmark marker fractions (0 is meaningful and kept).
List<double> bookmarkTickFractions(List<int> bookmarkMsList, int totalMs) {
  if (totalMs <= 0) return const [];
  return [
    for (final ms in bookmarkMsList)
      if (ms >= 0 && ms <= totalMs) ms / totalMs,
  ];
}

/// Bookmarks of one track, for seekbar markers.
final trackBookmarksProvider = FutureProvider.autoDispose
    .family<List<BookmarkData>, String>(
      (ref, trackId) => ref.watch(bookmarkRepositoryProvider).forTrack(trackId),
    );

/// Waveform seekbar with tap/drag seeking (52dp tall default).
class WaveformSeekbar extends ConsumerStatefulWidget {
  const WaveformSeekbar({
    super.key,
    required this.trackId,
    required this.positionStream,
    required this.initialPosition,
    required this.totalMs,
    required this.onSeek,
    this.chapterFractions = const [],
    this.height = 52,
    this.showTimes = true,
  });

  final String trackId;
  final Stream<Duration> positionStream;
  final Duration initialPosition;
  final int totalMs;
  final void Function(Duration position) onSeek;
  final List<double> chapterFractions;
  final double height;
  final bool showTimes;

  @override
  ConsumerState<WaveformSeekbar> createState() => _WaveformSeekbarState();
}

class _WaveformSeekbarState extends ConsumerState<WaveformSeekbar> {
  double? _dragFraction;

  void _seekAt(Offset local, double width) {
    if (widget.totalMs <= 0) return;
    final fraction = seekFractionForOffset(local.dx, width);
    setState(() => _dragFraction = fraction);
    widget.onSeek(seekPositionForFraction(fraction, widget.totalMs));
  }

  @override
  Widget build(BuildContext context) {
    final bars = barsOrSeeded(
      ref.watch(waveformProvider(widget.trackId)).value,
      widget.trackId,
    );
    final bookmarks =
        ref.watch(trackBookmarksProvider(widget.trackId)).value ??
        const <BookmarkData>[];
    final bookmarkMs = [for (final b in bookmarks) b.ms];
    return StreamBuilder<Duration>(
      stream: widget.positionStream,
      initialData: widget.initialPosition,
      builder: (context, snapshot) {
        final posMs = snapshot.data?.inMilliseconds ?? 0;
        final fraction =
            _dragFraction ?? playbackFraction(posMs, widget.totalMs);
        final scheme = Theme.of(context).colorScheme;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _seekAt(d.localPosition, box.maxWidth),
                  onHorizontalDragUpdate: (d) =>
                      _seekAt(d.localPosition, box.maxWidth),
                  onHorizontalDragEnd: (_) =>
                      setState(() => _dragFraction = null),
                  child: SizedBox(
                    height: widget.height,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _WaveformPainter(
                        bars: bars,
                        fraction: fraction,
                        chapterFractions: widget.chapterFractions,
                        bookmarkFractions: bookmarkTickFractions(
                          bookmarkMs,
                          widget.totalMs,
                        ),
                        scheme: scheme,
                      ),
                    ),
                  ),
                );
              },
            ),
            if (widget.showTimes)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _clock(Duration(milliseconds: posMs)),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    _clock(Duration(milliseconds: widget.totalMs)),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
          ],
        );
      },
    );
  }

  String _clock(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final h = d.inHours;
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.bars,
    required this.fraction,
    required this.chapterFractions,
    required this.bookmarkFractions,
    required this.scheme,
  });

  final List<double> bars;
  final double fraction;
  final List<double> chapterFractions;
  final List<double> bookmarkFractions;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final slot = size.width / bars.length;
    final barW = math.max(1.5, slot * 0.62);
    final played = Paint()..color = scheme.primary;
    final rest = Paint()
      ..color = scheme.onSurfaceVariant.withValues(alpha: 0.45);
    for (var i = 0; i < bars.length; i++) {
      final frac = bars[i].clamp(0.0, 1.0).toDouble();
      final h = 4 + frac * (size.height - 8);
      final x = i * slot + (slot - barW) / 2;
      final center = (i + 0.5) * slot / size.width;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, (size.height - h) / 2, barW, h),
          Radius.circular(barW / 2),
        ),
        center <= fraction ? played : rest,
      );
    }
    final tick = Paint()
      ..color = scheme.onSurface.withValues(alpha: 0.55)
      ..strokeWidth = 1.5;
    for (final f in chapterFractions) {
      canvas.drawLine(
        Offset(f * size.width, 2),
        Offset(f * size.width, size.height - 2),
        tick,
      );
    }
    final bookmarkPaint = Paint()
      ..color = scheme.tertiary
      ..strokeWidth = 2;
    for (final f in bookmarkFractions) {
      canvas.drawLine(
        Offset(f * size.width, 0),
        Offset(f * size.width, size.height),
        bookmarkPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.bars != bars ||
      old.fraction != fraction ||
      old.chapterFractions != chapterFractions ||
      old.bookmarkFractions != bookmarkFractions ||
      old.scheme != scheme;
}
