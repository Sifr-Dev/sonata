/// Draggable parametric EQ curve editor (Super-Namida Phase 5).
///
/// Nodes are peaking filters positioned on a log-frequency × gain
/// grid; the drawn curve is the summed RBJ magnitude response of
/// all nodes (the same math `fitAutoEqToBands` samples when the
/// curve is applied to the device's fixed bands). Dragging a node
/// moves frequency+gain; dragging empty canvas creates a new
/// filter at that spot. Frequency/gain/Q precision editing stays
/// on the sliders in the Sound screen — this surface is for
/// shaping.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../domain/autoeq.dart';

/// Frequency axis bounds (Hz).
const double paraMinFreqHz = 20;
const double paraMaxFreqHz = 20000;

/// Gain axis bounds (dB).
const double paraMinGainDb = -12;
const double paraMaxGainDb = 12;

/// Maps [freq] (Hz, log scale) to an x offset within [width].
double paraFreqToX(double freq, double width) {
  final t =
      math.log(freq.clamp(paraMinFreqHz, paraMaxFreqHz) / paraMinFreqHz) /
      math.log(paraMaxFreqHz / paraMinFreqHz);
  return (t * width).clamp(0, width).toDouble();
}

/// Maps [gain] dB to a y offset within [height] (inverted: +12 top).
double paraGainToY(double gain, double height) {
  final t =
      (gain.clamp(paraMinGainDb, paraMaxGainDb) - paraMinGainDb) /
      (paraMaxGainDb - paraMinGainDb);
  return ((1 - t) * height).clamp(0, height).toDouble();
}

/// Inverse of [paraFreqToX]; x is clamped into the plot first.
double paraXToFreq(double x, double width) {
  final t = width <= 0 ? 0.0 : (x / width).clamp(0.0, 1.0);
  return paraMinFreqHz * math.pow(paraMaxFreqHz / paraMinFreqHz, t).toDouble();
}

/// Inverse of [paraGainToY]; y is clamped into the plot first.
double paraYToGain(double y, double height) {
  final t = height <= 0 ? 0.5 : (y / height).clamp(0.0, 1.0);
  return paraMaxGainDb - t * (paraMaxGainDb - paraMinGainDb);
}

/// Index of the nearest filter node within [radius] logical pixels
/// of [point] (plot coords in [size]), or -1 when the point is on
/// empty canvas.
int paraHitNode(
  Offset point,
  List<({double freq, double gain, double q})> filters,
  Size size, {
  double radius = 26,
}) {
  var best = -1;
  var bestDist = radius;
  for (var i = 0; i < filters.length; i++) {
    final center = Offset(
      paraFreqToX(filters[i].freq, size.width),
      paraGainToY(filters[i].gain, size.height),
    );
    final dist = (point - center).distance;
    if (dist <= bestDist) {
      bestDist = dist;
      best = i;
    }
  }
  return best;
}

/// Summed response profile for the curve painter.
AutoEqProfile paraFiltersToProfile(
  List<({double freq, double gain, double q})> filters,
) => AutoEqProfile(
  preampDb: 0,
  filters: [
    for (final f in filters)
      AutoEqFilter(type: 'PK', freqHz: f.freq, q: f.q, gainDb: f.gain),
  ],
);

/// The curve editor surface. [filters] is owned by the parent;
/// callbacks mutate it (records are replaced, list identity kept).
class ParametricCurveEditor extends StatefulWidget {
  const ParametricCurveEditor({
    super.key,
    required this.filters,
    required this.selectedIndex,
    required this.onSelect,
    required this.onMove,
    required this.onCreate,
    required this.onDragEnd,
  });

  final List<({double freq, double gain, double q})> filters;
  final int selectedIndex;
  final void Function(int index) onSelect;
  final void Function(int index, double freq, double gain) onMove;
  final void Function(double freq, double gain) onCreate;
  final VoidCallback onDragEnd;

  @override
  State<ParametricCurveEditor> createState() => _ParametricCurveEditorState();
}

class _ParametricCurveEditorState extends State<ParametricCurveEditor> {
  int _dragIndex = -1;

  /// Plot area excludes the 16px axis-label strip at the bottom;
  /// gesture mapping must match the painter's plot height.
  Size _plotOf(Size size) => Size(size.width, size.height - 16);

  void _applyLocal(Offset local, Size size) {
    if (_dragIndex < 0) return;
    final plot = _plotOf(size);
    widget.onMove(
      _dragIndex,
      paraXToFreq(local.dx, plot.width),
      paraYToGain(local.dy, plot.height),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final size = Size(box.maxWidth, 190);
          final plot = _plotOf(size);
          // The editor lives inside the Sound screen's ListView:
          // a plain pan recognizer loses the arena to the scroller
          // on diagonal drags. The node recognizer only accepts
          // pointers that start on a node and claims with a 4px
          // threshold (vs the scroller's ~18px slop), so node
          // drags always win; empty-canvas creation is a tap.
          return RawGestureDetector(
            gestures: <Type, GestureRecognizerFactory>{
              _EditorPanRecognizer:
                  GestureRecognizerFactoryWithHandlers<_EditorPanRecognizer>(
                    () => _EditorPanRecognizer(),
                    (instance) {
                      instance.isOnNode = (local) =>
                          paraHitNode(local, widget.filters, plot) >= 0;
                      instance.onStart = (details) {
                        final hit = paraHitNode(
                          details.localPosition,
                          widget.filters,
                          plot,
                        );
                        if (hit < 0) return;
                        _dragIndex = hit;
                        widget.onSelect(hit);
                        _applyLocal(details.localPosition, size);
                      };
                      instance.onUpdate = (details) =>
                          _applyLocal(details.localPosition, size);
                      instance.onEnd = (_) {
                        _dragIndex = -1;
                        widget.onDragEnd();
                      };
                      instance.onCancel = () {
                        _dragIndex = -1;
                        widget.onDragEnd();
                      };
                    },
                  ),
              TapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    () => TapGestureRecognizer(),
                    (instance) {
                      instance.onTapDown = (details) {
                        final local = details.localPosition;
                        if (paraHitNode(local, widget.filters, plot) >= 0) {
                          return;
                        }
                        widget.onCreate(
                          paraXToFreq(local.dx, plot.width),
                          paraYToGain(local.dy, plot.height),
                        );
                        widget.onDragEnd();
                      };
                    },
                  ),
            },
            child: CustomPaint(
              size: size,
              painter: _CurvePainter(
                profile: paraFiltersToProfile(widget.filters),
                filters: widget.filters,
                selectedIndex: widget.selectedIndex,
                scheme: scheme,
                textStyle:
                    Theme.of(context).textTheme.labelSmall ??
                    const TextStyle(fontSize: 10),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Pan recognizer gated to node hits with a small accept
/// threshold, so node drags beat the parent ListView's scroller
/// (default pan recognizers lose that arena on diagonal drags).
class _EditorPanRecognizer extends PanGestureRecognizer {
  static const _acceptDistance = 4.0;

  bool Function(Offset localPosition) isOnNode = (_) => false;
  Offset? _downPosition;
  double _movedDistance = 0.0;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      isOnNode(event.localPosition) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _downPosition = event.position;
    _movedDistance = 0.0;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    final down = _downPosition;
    if (event is PointerMoveEvent && down != null) {
      _movedDistance = (event.position - down).distance;
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) => _movedDistance > _acceptDistance;
}

class _CurvePainter extends CustomPainter {
  _CurvePainter({
    required this.profile,
    required this.filters,
    required this.selectedIndex,
    required this.scheme,
    required this.textStyle,
  });

  final AutoEqProfile profile;
  final List<({double freq, double gain, double q})> filters;
  final int selectedIndex;
  final ColorScheme scheme;
  final TextStyle textStyle;

  void _label(Canvas canvas, String text, Offset offset, Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: textStyle.copyWith(color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = scheme.onSurfaceVariant.withValues(alpha: 0.18)
      ..strokeWidth = 1;
    final zeroPaint = Paint()
      ..color = scheme.onSurfaceVariant.withValues(alpha: 0.45)
      ..strokeWidth = 1.2;

    for (final f in const [
      20,
      50,
      100,
      200,
      500,
      1000,
      2000,
      5000,
      10000,
      20000,
    ]) {
      final x = paraFreqToX(f.toDouble(), size.width);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height - 16), gridPaint);
    }
    for (final g in const [-12.0, -6.0, 0.0, 6.0, 12.0]) {
      final y = paraGainToY(g, size.height - 16);
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        g == 0 ? zeroPaint : gridPaint,
      );
    }

    // Summed response curve, log-sampled.
    if (filters.isNotEmpty) {
      final path = Path();
      const samples = 72;
      for (var i = 0; i <= samples; i++) {
        final t = i / samples;
        final freq =
            paraMinFreqHz *
            math.pow(paraMaxFreqHz / paraMinFreqHz, t).toDouble();
        final gain = autoEqGainAt(profile, freq).clamp(-14, 14).toDouble();
        final x = paraFreqToX(freq, size.width);
        final y = paraGainToY(gain, size.height - 16);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = scheme.primary
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // Axis labels.
    final muted = scheme.onSurfaceVariant;
    _label(canvas, '20', Offset(2, size.height - 14), muted);
    _label(
      canvas,
      '100',
      Offset(paraFreqToX(100, size.width) - 8, size.height - 14),
      muted,
    );
    _label(
      canvas,
      '1k',
      Offset(paraFreqToX(1000, size.width) - 6, size.height - 14),
      muted,
    );
    _label(
      canvas,
      '10k',
      Offset(paraFreqToX(10000, size.width) - 10, size.height - 14),
      muted,
    );
    _label(canvas, '+12', const Offset(4, 2), muted);
    _label(canvas, '0', Offset(4, paraGainToY(0, size.height - 16) - 6), muted);
    _label(canvas, '-12', Offset(4, size.height - 30), muted);

    // Filter nodes.
    for (var i = 0; i < filters.length; i++) {
      final center = Offset(
        paraFreqToX(filters[i].freq, size.width),
        paraGainToY(filters[i].gain, size.height - 16),
      );
      final selected = i == selectedIndex;
      canvas.drawCircle(
        center,
        selected ? 13 : 11,
        Paint()..color = selected ? scheme.primary : scheme.surface,
      );
      canvas.drawCircle(
        center,
        selected ? 13 : 11,
        Paint()
          ..color = scheme.primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
      canvas.drawCircle(center, 3.5, Paint()..color = scheme.primary);
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.filters.length != filters.length ||
      old.selectedIndex != selectedIndex ||
      _sameFilters(old.filters, filters) == false;

  static bool _sameFilters(
    List<({double freq, double gain, double q})> a,
    List<({double freq, double gain, double q})> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
