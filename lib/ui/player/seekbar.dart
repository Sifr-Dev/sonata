/// Waveform seekbar: peak bars, tap/drag seeking, chapter ticks and
/// bookmark markers.
///
/// Bars come from the global `waveformProvider`
/// (`lib/core/providers.dart`, native `sonata/library` `waveform`
/// call); when the native side has no peaks for a track, deterministic
/// seeded bars derived from the track id stand in so the surface never
/// looks broken. Bookmarks come from `trackBookmarksProvider` below
/// (the global `bookmarkRepositoryProvider`).
///
/// The widget itself is conductor-free: the caller passes the position
/// stream, the track length and an `onSeek` callback, which keeps the
/// gesture math unit-testable (see the pure helpers at the top).
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/db/repositories.dart';
import '../../domain/track.dart';

// ---------------------------------------------------------------------------
// Pure helpers (unit-tested in test/wave8_player_test.dart)
// ---------------------------------------------------------------------------

/// Fraction (0..1) for a horizontal pointer offset [dx] inside a bar of
/// [width] logical pixels. Non-positive widths collapse to 0.
double seekFractionForOffset(double dx, double width) {
  if (width <= 0 || !width.isFinite || !dx.isFinite) return 0;
  return (dx / width).clamp(0.0, 1.0).toDouble();
}

/// Position for a seek [fraction] (clamped 0..1) of [totalMs].
/// Non-positive totals seek to zero.
Duration seekPositionForFraction(double fraction, int totalMs) {
  if (totalMs <= 0) return Duration.zero;
  final f = fraction.isFinite ? fraction.clamp(0.0, 1.0).toDouble() : 0.0;
  return Duration(milliseconds: (f * totalMs).round());
}

/// Playback progress as a fraction (0..1); 0 when the total is unknown.
double playbackFraction(int positionMs, int totalMs) {
  if (totalMs <= 0) return 0;
  return (positionMs / totalMs).clamp(0.0, 1.0).toDouble();
}

/// Deterministic pseudo-waveform bars for [trackId] (FNV-1a seeded —
/// stable across runs, unlike `String.hashCode`). Values are in
/// roughly 0.18..1.0. Used whenever the native peaks are unavailable.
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

/// The bars to draw: the native [realBars] (clamped to 0..1) when they
/// exist and are usable (at least 8 peaks), otherwise seeded bars for
/// [trackId].
List<double> barsOrSeeded(List<double>? realBars, String trackId) {
  if (realBars != null && realBars.length >= 8) {
    return [
      for (final b in realBars) b.isFinite ? b.clamp(0.0, 1.0).toDouble() : 0.0,
    ];
  }
  return seededBarsForId(trackId);
}

/// Chapter tick fractions for chapter starts in [chapterStartsMs]:
/// sorted, only strictly inside the track (edge ticks delimit
/// nothing). Empty when the total is unknown.
List<double> chapterTickFractions(List<int> chapterStartsMs, int totalMs) {
  if (totalMs <= 0) return const [];
  final fractions = [
    for (final ms in chapterStartsMs)
      if (ms > 0 && ms < totalMs) ms / totalMs,
  ]..sort();
  return fractions;
}

/// Bookmark marker fractions for bookmark positions in [bookmarkMsList]
/// (sorted input assumed; fractions clamped into 0..1, out-of-range
/// positions dropped). A bookmark at 0 is meaningful and kept.
List<double> bookmarkTickFractions(List<int> bookmarkMsList, int totalMs) {
  if (totalMs <= 0) return const [];
  return [
    for (final ms in bookmarkMsList)
      if (ms >= 0 && ms <= totalMs) ms / totalMs,
  ];
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------

/// Bookmarks of one track, for seekbar markers.
final trackBookmarksProvider = FutureProvider.autoDispose
    .family<List<BookmarkData>, String>(
      (ref, trackId) => ref.watch(bookmarkRepositoryProvider).forTrack(trackId),
    );

// ---------------------------------------------------------------------------
// Widget
// ---------------------------------------------------------------------------

/// Waveform seekbar with tap/drag seeking.
///
/// [positionStream] drives the playhead (the caller typically passes
/// the conductor's); [totalMs] is the track length in milliseconds
/// (0 while unknown — scrubbing is disabled then). [chapterFractions]
/// are optional chapter-boundary ticks in 0..1. Bookmark markers are
/// read internally from [trackBookmarksProvider] for [trackId].
class WaveformSeekbar extends ConsumerStatefulWidget {
  const WaveformSeekbar({
    super.key,
    required this.trackId,
    required this.positionStream,
    required this.initialPosition,
    required this.totalMs,
    required this.onSeek,
    this.chapterFractions = const [],
    // One-handed floor: 52dp tall waveform = comfortable thumb scrub.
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

  void _seekToFraction(double fraction) {
    widget.onSeek(seekPositionForFraction(fraction, widget.totalMs));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final realBars = ref.watch(waveformProvider(widget.trackId)).value;
    final bars = barsOrSeeded(realBars, widget.trackId);
    final bookmarks =
        ref.watch(trackBookmarksProvider(widget.trackId)).value ??
        const <BookmarkData>[];
    final bookmarkFractions = bookmarkTickFractions([
      for (final b in bookmarks) b.ms,
    ], widget.totalMs);
    final scrubbingEnabled = widget.totalMs > 0;

    return StreamBuilder<Duration>(
      stream: widget.positionStream,
      initialData: widget.initialPosition,
      builder: (context, snapshot) {
        final positionMs = snapshot.data?.inMilliseconds ?? 0;
        final fraction =
            (_dragFraction ?? playbackFraction(positionMs, widget.totalMs))
                .clamp(0.0, 1.0)
                .toDouble();
        final shownPosition = seekPositionForFraction(fraction, widget.totalMs);
        return Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LayoutBuilder(
                builder: (context, box) {
                  final width = box.maxWidth;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: scrubbingEnabled
                        ? (e) => _seekToFraction(
                            seekFractionForOffset(e.localPosition.dx, width),
                          )
                        : null,
                    onHorizontalDragStart: scrubbingEnabled
                        ? (d) => setState(
                            () => _dragFraction = seekFractionForOffset(
                              d.localPosition.dx,
                              width,
                            ),
                          )
                        : null,
                    onHorizontalDragUpdate: scrubbingEnabled
                        ? (d) => setState(
                            () => _dragFraction = seekFractionForOffset(
                              d.localPosition.dx,
                              width,
                            ),
                          )
                        : null,
                    onHorizontalDragEnd: scrubbingEnabled
                        ? (_) {
                            final pending = _dragFraction;
                            if (pending != null) _seekToFraction(pending);
                            setState(() => _dragFraction = null);
                          }
                        : null,
                    onHorizontalDragCancel: scrubbingEnabled
                        ? () => setState(() => _dragFraction = null)
                        : null,
                    child: SizedBox(
                      height: widget.height,
                      width: width,
                      child: CustomPaint(
                        painter: _WaveformPainter(
                          bars: bars,
                          progress: fraction,
                          played: scheme.primary,
                          rest: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                          bookmarkFractions: bookmarkFractions,
                          chapterFractions: widget.chapterFractions,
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
                    Text(clock(shownPosition)),
                    Text(clock(Duration(milliseconds: widget.totalMs))),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.bars,
    required this.progress,
    required this.played,
    required this.rest,
    this.bookmarkFractions = const [],
    this.chapterFractions = const [],
  });

  final List<double> bars;
  final double progress;
  final Color played;
  final Color rest;
  final List<double> bookmarkFractions;
  final List<double> chapterFractions;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || size.width <= 0) return;
    final slot = size.width / bars.length;
    final playedX = size.width * progress;
    final paint = Paint();
    for (var i = 0; i < bars.length; i++) {
      final h = 4 + bars[i].clamp(0.0, 1.0) * (size.height - 8);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          i * slot + 1,
          (size.height - h) / 2,
          (slot - 2).clamp(1.0, slot),
          h,
        ),
        const Radius.circular(2),
      );
      paint.color = (i + 1) * slot <= playedX ? played : rest;
      canvas.drawRRect(rect, paint);
    }
    // Bookmark markers: full-height lines through the bars.
    paint
      ..color = played
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (final f in bookmarkFractions) {
      final x = f.clamp(0.0, 1.0) * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    // Chapter boundaries: short filled ticks hanging from the top
    // edge, distinct from the full-height bookmark lines.
    paint.style = PaintingStyle.fill;
    for (final f in chapterFractions) {
      if (f <= 0 || f >= 1) continue;
      final x = f * size.width;
      final tick = Path()
        ..moveTo(x - 3, 0)
        ..lineTo(x + 3, 0)
        ..lineTo(x, 6)
        ..close();
      canvas.drawPath(tick, paint);
    }
  }

  static bool _sameFractions(List<double> a, List<double> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.progress != progress ||
      !identical(old.bars, bars) ||
      old.played != played ||
      old.rest != rest ||
      !_sameFractions(old.bookmarkFractions, bookmarkFractions) ||
      !_sameFractions(old.chapterFractions, chapterFractions);
}
