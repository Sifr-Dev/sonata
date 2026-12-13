import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Extracts one dominant color by decoding the image at 1x1 and averaging.
Future<Color?> dominantColorOf(ImageProvider provider) async {
  try {
    final stream = provider.resolve(const ImageConfiguration());
    final completer = Completer<ui.Image>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(info.image);
      },
      onError: (e, st) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.completeError(e, st);
      },
    );
    stream.addListener(listener);
    final image = await completer.future.timeout(const Duration(seconds: 10));
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      const Rect.fromLTWH(0, 0, 1, 1),
      ui.Paint()..filterQuality = ui.FilterQuality.low,
    );
    final small = await recorder.endRecording().toImage(1, 1);
    final bytes = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    small.dispose();
    image.dispose();
    if (bytes == null || bytes.lengthInBytes < 4) return null;
    return Color.fromARGB(
      255,
      bytes.getUint8(0),
      bytes.getUint8(1),
      bytes.getUint8(2),
    );
  } catch (_) {
    return null;
  }
}

/// Namida-style delightening: pull very dark/light saturated colors
/// toward a mid lightness so derived schemes stay readable.
Color delighten(Color color) {
  final hsl = HSLColor.fromColor(color);
  if (hsl.saturation < 0.08) return color;
  if (hsl.lightness < 0.22 || hsl.lightness > 0.78) {
    return hsl.withLightness(0.45).toColor();
  }
  return color;
}
