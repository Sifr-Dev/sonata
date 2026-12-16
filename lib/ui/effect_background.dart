/// Animated effect player backgrounds: aurora blobs and falling
/// snow, Namida-style ambience. Placement math is pure
/// (seed, t) → offset, unit-tested; animations-disabled renders a
/// single static frame.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Snowflake offset at loop time [t] (0..1) in a size box.
Offset snowOffset(int seed, double t, Size size) {
  final phase = (seed * 0.6180339887) % 1.0;
  final speed = 0.6 + ((seed * 37) % 10) / 25.0;
  final y01 = (phase + t * speed) % 1.0;
  final sway = math.sin((t * 2 + seed) * math.pi * 2) * 0.02 * size.width;
  final xBase = ((seed * 0.1234567) % 1.0) * size.width;
  return Offset(
    (xBase + sway).clamp(0, size.width).toDouble(),
    y01 * size.height,
  );
}

/// Aurora blob center at loop time [t], Lissajous drift in-box.
Offset auroraCenter(int seed, double t, Size size) {
  final cx = 0.2 + 0.6 * ((seed * 0.37) % 1.0);
  final cy = 0.25 + 0.5 * ((seed * 0.53) % 1.0);
  final dx = math.sin((t + seed * 0.13) * math.pi * 2) * 0.16 * size.width;
  final dy = math.cos((t + seed * 0.29) * math.pi * 2) * 0.14 * size.height;
  return Offset(
    (cx * size.width + dx).clamp(0, size.width).toDouble(),
    (cy * size.height + dy).clamp(0, size.height).toDouble(),
  );
}

/// Animated effect backdrop (`aurora` or `snow`).
class AnimatedEffectBackground extends StatefulWidget {
  const AnimatedEffectBackground({super.key, required this.kind});

  final String kind;

  @override
  State<AnimatedEffectBackground> createState() =>
      _AnimatedEffectBackgroundState();
}

class _AnimatedEffectBackgroundState extends State<AnimatedEffectBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _controller.stop();
      _controller.value = 0.25;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => CustomPaint(
        painter: _EffectPainter(
          kind: widget.kind,
          t: _controller.value,
          scheme: Theme.of(context).colorScheme,
        ),
      ),
    );
  }
}

class _EffectPainter extends CustomPainter {
  _EffectPainter({required this.kind, required this.t, required this.scheme});

  final String kind;
  final double t;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = scheme.surface.withValues(alpha: 0.55),
    );
    switch (kind) {
      case 'snow':
        final paint = Paint()..color = Colors.white.withValues(alpha: 0.75);
        for (var i = 0; i < 90; i++) {
          canvas.drawCircle(snowOffset(i, t, size), 1.2 + (i % 3), paint);
        }
      case 'aurora':
        final colors = [scheme.primary, scheme.tertiary, scheme.secondary];
        for (var i = 0; i < 3; i++) {
          final center = auroraCenter(i, t, size);
          final radius = size.longestSide * (0.45 + i * 0.12);
          final shader = RadialGradient(
            colors: [
              colors[i].withValues(alpha: 0.5),
              colors[i].withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius));
          canvas.drawCircle(center, radius, Paint()..shader = shader);
        }
    }
  }

  @override
  bool shouldRepaint(_EffectPainter old) =>
      old.t != t || old.kind != kind || old.scheme != scheme;
}
