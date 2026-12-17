/// Circular thumb control center — the centerpiece of the rebuilt
/// one-handed front-end.
///
/// An iPod-click-wheel-inspired pad: center button = play/pause,
/// six ring segments (clockwise from top: lyrics, next, queue,
/// sound, favourite, previous), rotary thumb sweeps around the
/// ring seek in ±10s steps. Segment/angle/seek math is pure below
/// (unit-tested); the widget is a gesture+painter shell.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../audio/conductor.dart';
import '../core/providers.dart';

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

  /// Horizontal alignment factor (-1 left, +1 right).
  double get alignmentX => this == ThumbSide.left ? -0.45 : 0.45;
}

/// Thumb side from prefs (right-hand default).
ThumbSide thumbSideOf(WidgetRef ref) {
  try {
    return ThumbSide.fromStored(
      ref.read(prefsProvider).getString(kThumbSideKey),
    );
  } catch (_) {
    return ThumbSide.right;
  }
}

/// Reactive thumb-side provider: re-reads the pref whenever
/// settings change (and when invalidated by the settings writer),
/// so wheel/rail/swipe mirroring actually reacts to the toggle.
final thumbSideProvider = Provider<ThumbSide>((ref) {
  ref.watch(settingsProvider);
  try {
    return ThumbSide.fromStored(
      ref.read(prefsProvider).getString(kThumbSideKey),
    );
  } catch (_) {
    return ThumbSide.right;
  }
});

/// Actions bound to the six ring segments (clockwise from top).
enum WheelSegmentAction {
  lyrics,
  next,
  queue,
  sound,
  favourite,
  previous;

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

/// Signed smallest rotation from [fromDeg] to [toDeg] (-180..180).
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

/// Accumulates rotary drag degrees into discrete seek steps.
class WheelSeekAccumulator {
  WheelSeekAccumulator({this.stepDegrees = 30});

  final double stepDegrees;
  double _carry = 0.0;

  int add(double deltaDegrees) {
    _carry += deltaDegrees;
    final steps = (_carry / stepDegrees).truncate();
    if (steps != 0) _carry -= steps * stepDegrees;
    return steps;
  }

  void reset() => _carry = 0;
}

/// Miniplayer horizontal-fling decision (shared with the mini
/// player in app.dart): left fling = next, right = previous.
enum MiniPlayerSwipe { next, previous, none }

MiniPlayerSwipe miniPlayerSwipeSkip(double? primaryVelocity) {
  if (primaryVelocity == null || primaryVelocity.abs() <= 250) {
    return MiniPlayerSwipe.none;
  }
  return primaryVelocity < 0 ? MiniPlayerSwipe.next : MiniPlayerSwipe.previous;
}

/// The circular control pad.
class ControlWheel extends ConsumerStatefulWidget {
  const ControlWheel({
    super.key,
    required this.conductor,
    required this.onLyrics,
    required this.onQueue,
    required this.onSound,
    required this.onFavourite,
    this.arabic = false,
  });

  final Conductor conductor;
  final VoidCallback onLyrics;
  final VoidCallback onQueue;
  final VoidCallback onSound;
  final VoidCallback onFavourite;
  final bool arabic;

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
                // Center transport: the button itself owns the tap
                // (no parent onTapDown double-toggle).
                SizedBox(
                  width: 76,
                  height: 76,
                  child: IconButton.filled(
                    tooltip: failed
                        ? (widget.arabic ? 'إعادة المحاولة' : 'Retry')
                        : playing
                        ? (widget.arabic ? 'إيقاف مؤقت' : 'Pause')
                        : (widget.arabic ? 'تشغيل' : 'Play'),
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
                // Ring segments as real 56dp buttons: the pan
                // recognizer above still wins rotary drags that
                // start on a segment once the thumb moves.
                for (var i = 0; i < 6; i++)
                  Positioned(
                    left:
                        center.dx +
                        (diameter / 2 - 34) *
                            math.sin((i * 60 + 30) * math.pi / 180) -
                        28,
                    top:
                        center.dy -
                        (diameter / 2 - 34) *
                            math.cos((i * 60 + 30) * math.pi / 180) -
                        28,
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: IconButton(
                        tooltip: _segmentLabel(
                          WheelSegmentAction.order[i],
                          arabic: widget.arabic,
                        ),
                        onPressed: () =>
                            _runSegment(WheelSegmentAction.order[i]),
                        icon: Icon(
                          _segmentIcon(WheelSegmentAction.order[i]),
                          size: 28,
                          color: scheme.onSurfaceVariant,
                        ),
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

String _segmentLabel(WheelSegmentAction action, {required bool arabic}) =>
    switch (action) {
      WheelSegmentAction.lyrics => arabic ? 'الكلمات' : 'Lyrics',
      WheelSegmentAction.next => arabic ? 'التالي' : 'Next',
      WheelSegmentAction.queue => arabic ? 'قائمة الانتظار' : 'Queue',
      WheelSegmentAction.sound => arabic ? 'الصوت' : 'Sound',
      WheelSegmentAction.favourite => arabic ? 'المفضلة' : 'Favourite',
      WheelSegmentAction.previous => arabic ? 'السابق' : 'Previous',
    };

/// A 56dp circular action parked at the bottom corner on the user's
/// thumb side (mirrored by the handedness preference). Place inside a
/// Stack; use [bottom] to stack a second thumb action above another.
class ThumbCornerButton extends ConsumerWidget {
  const ThumbCornerButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.bottom = 16,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double bottom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final side = ref.watch(thumbSideProvider);
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Positioned(
      left: side == ThumbSide.left ? 16 : null,
      right: side == ThumbSide.right ? 16 : null,
      bottom: bottom + safeBottom,
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        shape: const CircleBorder(),
        elevation: 3,
        child: IconButton(
          tooltip: tooltip,
          style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
          onPressed: onPressed,
          icon: Icon(icon),
        ),
      ),
    );
  }
}

/// Thumb-corner back button for pushed screens whose AppBar back
/// arrow sits out of thumb reach: a 56dp circle parked at the
/// bottom corner on the user's thumb side. Place inside a Stack.
class ThumbBackButton extends ConsumerWidget {
  const ThumbBackButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ThumbCornerButton(
      icon: Icons.arrow_back_rounded,
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      onPressed: () => Navigator.of(context).maybePop(),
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
    canvas.drawCircle(center, 38, Paint()..color = scheme.surfaceContainerHigh);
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
