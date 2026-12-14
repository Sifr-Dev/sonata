/// Track artwork thumbnail: device bytes via `artworkProvider`, network
/// artwork via `Image.network`, and a token-styled placeholder otherwise.
///
/// Bucket memoization: the pixel bucket requested from the artwork
/// pipeline is [bucketForWidth] — the display size in device pixels
/// clamped to 160..720 — so a 48dp list-tile cover on a mid-density phone
/// asks for ~160px instead of a full-resolution image, and a hero cover
/// never asks for more than 720px. Riverpod's family cache keys on
/// `(id, bucket)`, which is what makes repeated tiles cheap.
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/sonata_tokens.dart';
import '../../domain/track.dart';

/// Pixel bucket for a cover displayed at logical [size] on a screen with
/// [devicePixelRatio]: `(size * dpr).round()` clamped to 160..720.
///
/// Non-finite/non-positive inputs collapse to the 160 floor so callers
/// never request a degenerate decode size.
int bucketForWidth(double size, double devicePixelRatio) {
  if (!size.isFinite ||
      size <= 0 ||
      !devicePixelRatio.isFinite ||
      devicePixelRatio <= 0) {
    return 160;
  }
  final px = (size * devicePixelRatio).round();
  if (px < 160) return 160;
  if (px > 720) return 720;
  return px;
}

/// Whether [track] carries remote artwork (http/https URL) that should be
/// loaded with `Image.network` rather than the device artwork pipeline.
bool trackArtIsNetwork(Track track) =>
    track.art.startsWith('http://') || track.art.startsWith('https://');

/// Square artwork cover for [track] at logical [size]px.
///
/// * Network art (`http(s)://…` in [Track.art], e.g. YouTube thumbnails):
///   `Image.network` with a decode `cacheWidth` of [bucketForWidth].
/// * Device art: bytes from `artworkProvider((id: track.id, bucket: …))`
///   decoded with `Image.memory` at the same `cacheWidth`.
/// * Missing/failed art: a `surfaceContainer` tile with a music note.
///
/// Corners default to the theme's `SonataTokens.artworkRadius`.
class Cover extends ConsumerWidget {
  const Cover({super.key, required this.track, this.size = 54, this.radius});

  final Track track;

  /// Logical square edge length.
  final double size;

  /// Corner radius; null → `SonataTokens.artworkRadius` from the theme.
  final double? radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final corner = radius ?? tokens.artworkRadius;
    final bucket = bucketForWidth(size, MediaQuery.devicePixelRatioOf(context));

    Widget placeholder() => Container(
      color: theme.colorScheme.surfaceContainer,
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        color: theme.colorScheme.onSurfaceVariant,
        size: size * 0.42,
      ),
    );

    final Widget image;
    if (trackArtIsNetwork(track)) {
      image = Image.network(
        track.art,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: bucket,
        errorBuilder: (_, _, _) => placeholder(),
        frameBuilder: (_, child, frame, _) =>
            frame == null ? placeholder() : child,
      );
    } else {
      final bytes = ref
          .watch(artworkProvider((id: track.id, bucket: bucket)))
          .value;
      image = bytes == null
          ? placeholder()
          : Image.memory(
              bytes,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: bucket,
              errorBuilder: (_, _, _) => placeholder(),
            );
    }

    return SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(corner),
        child: image,
      ),
    );
  }
}
