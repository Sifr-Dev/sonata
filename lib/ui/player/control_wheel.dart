/// Circular thumb control center (Super-Namida one-handed revamp).
///
/// An iPod-click-wheel-inspired pad anchored in the thumb arc at
/// the bottom of the player: center button = play/pause, six ring
/// segments = next / queue / sound / favourite / previous /
/// lyrics (clockwise from top), and rotary thumb sweeps around
/// the ring seek by ±10s steps. Segment placement and rotary
/// accumulation are pure functions below (unit-tested); the widget
/// is a thin gesture/painter shell over them.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/conductor.dart';
import '../../core/providers.dart';

/// Prefs key for the thumb side (`right`/`left`).
const String kThumbSideKey = 'ui.thumbSide.v1';

/// Which hand holds the phone (wheel parks toward that thumb).
enum ThumbSide {
  right,
  left;

  static ThumbSide fromStored(String? value) => ThumbSide.values.firstWhere(
    (s) => s.name == value,
    orElse: () => ThumbSide.right,
  );

  /// Horizontal alignment factor for the wheel (-1 left, +1 right).
  double get alignmentX => this == ThumbSide.left ? -0.45 : 0.45;
}

/// Actions bound to the six ring segments (clockwise from top).
enum WheelSegmentAction {
  lyrics,
  next,
  queue,
  sound,
  favourite,
  previous;

  /// Segment index (0 = top, clockwise) → action.
  static const List<WheelSegmentAction> order = [
    WheelSegmentAction.lyrics,
    WheelSegmentAction.next,
    WheelSegmentAction.queue,
    WheelSegmentAction.sound,
    WheelSegmentAction.favourite,
    WheelSegmentAction.previous,
  ];
}

/// Normalized angle in degrees: 0° = up, clockwise positive.
double wheelAngleOf(Offset local, Offset center) {
  final dx = local.dx - center.dx;
  final dy = local.dy - center.dy;
  var deg = math.atan2(dx, -dy) * 180 / math.pi;
  if (deg < 0) deg += 360;
  return deg;
}

/// Signed smallest rotation from [fromDeg] to [toDeg] in degrees
/// (-180..180), clockwise positive.
double wheelAngleDelta(double fromDeg, double toDeg) {
  var delta = (toDeg - fromDeg) % 360;
  if (delta > 180) delta -= 360;
  if (delta < -180) delta += 360;
  return delta;
}

/// Segment index for [angleDeg] (0 = top segment, clockwise).
int wheelSegmentAt(double angleDeg, {int segments = 6}) {
  final normalized = ((angleDeg % 360) + 360) % 360;
  return (normalized / (360 / segments)).floor() % segments;
}

/// Accumulates rotary drag degrees into discrete seek steps:
/// every [stepDegrees] of accumulated rotation emits one step
/// (±1 = ±10s at the widget layer); the remainder carries over.
class WheelSeekAccumulator {
  WheelSeekAccumulator({this.stepDegrees = 30});

  final double stepDegrees;
  double _carry = 0.0;

  /// Adds a rotation delta; returns whole steps to apply now.
  int add(double deltaDegrees) {
    _carry += deltaDegrees;
    final steps = (_carry / stepDegrees).truncate();
    if (steps != 0) _carry -= steps * stepDegrees;
    return steps;
  }

  void reset() => _carry = 0;
}

/// The circular control pad. Actions are injected by the player
/// screen (it owns routing/like helpers); transport goes through
/// the conductor directly.
class ControlWheel extends ConsumerStatefulWidget {
  const ControlWheel({
    super.key,
    required this.conductor,
    required this.onLyrics,
    required this.onQueue,
    required this.onSound,
    required this.onFavourite,
  });

  final Conductor conductor;
  final VoidCallback onLyrics;
  final VoidCallback onQueue;
  final VoidCallback onSound;
  final VoidCallback onFavourite;

  @override
  ConsumerState<ControlWheel> createState() => _ControlWheelState();
}

class _ControlWheelState extends ConsumerState<ControlWheel> {
  final WheelSeekAccumulator _seek = WheelSeekAccumulator();
  double? _lastAngle;
  Duration? _seekBase;
  double? _markerAngle;

  Conductor get _conductor => widget.conductor;

  void _runSegment(WheelSegmentAction action) {
    switch (action) {
      case WheelSegmentAction.lyrics:
        widget.onLyrics();
      case WheelSegmentAction.next:
        _conductor.skipToNext();
      case WheelSegmentAction.queue:
        widget.onQueue();
      case WheelSegmentAction.sound:
        widget.onSound();
      case WheelSegmentAction.favourite:
        widget.onFavourite();
      case WheelSegmentAction.previous:
        _conductor.skipToPrevious();
    }
  }

  void _togglePlay() {
    if (_conductor.failed || !_conductor.playing) {
      _conductor.play();
    } else {
      _conductor.pause();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playing = _conductor.playing;
    final failed = _conductor.failed;
    return LayoutBuilder(
      builder: (context, box) {
        final diameter = (box.maxWidth - 16).clamp(220.0, 300.0).toDouble();
        final center = Offset(diameter / 2, diameter / 2);
        const centerRadius = 34.0;

        bool inCenter(Offset local) =>
            (local - center).distance <= centerRadius + 10;

        return SizedBox(
          width: diameter,
          height: diameter,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (details) {
              final local = details.localPosition;
              if (inCenter(local)) return;
              _lastAngle = wheelAngleOf(local, center);
              _seekBase = _conductor.engine.position;
              _seek.reset();
              setState(() => _markerAngle = _lastAngle);
            },
            onPanUpdate: (details) {
              final last = _lastAngle;
              if (last == null) return;
              final local = details.localPosition;
              final angle = wheelAngleOf(local, center);
              final steps = _seek.add(wheelAngleDelta(last, angle));
              _lastAngle = angle;
              setState(() => _markerAngle = angle);
              if (steps != 0 && _seekBase != null) {
                final target = _seekBase! + Duration(seconds: steps * 10);
                _conductor.seek(
                  target < Duration.zero ? Duration.zero : target,
                );
              }
            },
            onPanEnd: (_) {
              _lastAngle = null;
              _seekBase = null;
              setState(() => _markerAngle = null);
            },
            onPanCancel: () {
              _lastAngle = null;
              _seekBase = null;
              setState(() => _markerAngle = null);
            },
            onTapDown: (details) {
              final local = details.localPosition;
              if (inCenter(local)) {
                _togglePlay();
                return;
              }
              final segment = wheelSegmentAt(wheelAngleOf(local, center));
              _runSegment(WheelSegmentAction.order[segment]);
            },
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: Size(diameter, diameter),
                  painter: _WheelPainter(
                    scheme: scheme,
                    markerAngle: _markerAngle,
                  ),
                ),
                // Center transport button.
                SizedBox(
                  width: 76,
                  height: 76,
                  child: IconButton.filled(
                    onPressed: _togglePlay,
                    icon: Icon(
                      failed
                          ? Icons.refresh_rounded
                          : playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 40,
                    ),
                  ),
                ),
                // Ring segment icons (visual anchors; the gesture
                // layer above handles taps by angle).
                for (var i = 0; i < 6; i++)
                  Positioned(
                    left:
                        center.dx +
                        (diameter / 2 - 34) *
                            math.sin((i * 60 + 30) * math.pi / 180) -
                        14,
                    top:
                        center.dy -
                        (diameter / 2 - 34) *
                            math.cos((i * 60 + 30) * math.pi / 180) -
                        14,
                    child: IgnorePointer(
                      child: Icon(
                        _segmentIcon(WheelSegmentAction.order[i]),
                        size: 28,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

IconData _segmentIcon(WheelSegmentAction action) => switch (action) {
  WheelSegmentAction.lyrics => Icons.lyrics_outlined,
  WheelSegmentAction.next => Icons.skip_next_rounded,
  WheelSegmentAction.queue => Icons.queue_music_rounded,
  WheelSegmentAction.sound => Icons.equalizer_rounded,
  WheelSegmentAction.favourite => Icons.favorite_border_rounded,
  WheelSegmentAction.previous => Icons.skip_previous_rounded,
};

class _WheelPainter extends CustomPainter {
  _WheelPainter({required this.scheme, required this.markerAngle});

  final ColorScheme scheme;
  final double? markerAngle;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = size.shortestSide / 2;
    // Ring disc.
    canvas.drawCircle(
      center,
      outer,
      Paint()..color = scheme.surfaceContainerHighest,
    );
    canvas.drawCircle(
      center,
      outer,
      Paint()
        ..color = scheme.outlineVariant
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    // Segment dividers.
    final divider = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.6)
      ..strokeWidth = 1.2;
    for (var i = 0; i < 6; i++) {
      final rad = i * 60 * math.pi / 180;
      final dx = math.sin(rad);
      final dy = -math.cos(rad);
      canvas.drawLine(
        center + Offset(dx * 46, dy * 46),
        center + Offset(dx * outer, dy * outer),
        divider,
      );
    }
    // Center button well.
    canvas.drawCircle(center, 44, Paint()..color = scheme.surfaceContainerHigh);
    // Rotary drag marker.
    final angle = markerAngle;
    if (angle != null) {
      final rad = angle * math.pi / 180;
      final point =
          center + Offset(math.sin(rad), -math.cos(rad)) * (outer - 16);
      canvas.drawCircle(point, 7, Paint()..color = scheme.primary);
    }
  }

  @override
  bool shouldRepaint(_WheelPainter old) => old.markerAngle != markerAngle;
}

/// Reads the thumb-side preference (right-hand default).
ThumbSide thumbSideOf(WidgetRef ref) {
  try {
    return ThumbSide.fromStored(
      ref.read(prefsProvider).getString(kThumbSideKey),
    );
  } catch (_) {
    return ThumbSide.right;
  }
}
