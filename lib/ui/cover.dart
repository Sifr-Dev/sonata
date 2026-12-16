/// Track artwork rendering (fresh front-end, wave 1): network art
/// via Image.network, embedded art via the artwork bytes provider,
/// placeholder otherwise.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/theme/sonata_tokens.dart';
import '../domain/track.dart';

/// Pixel bucket for a cover at logical [size] × [devicePixelRatio],
/// clamped to 160..720 (non-finite/non-positive → 160 floor).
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

/// Whether [track]'s artwork is a remote http(s) URL.
bool trackArtIsNetwork(Track track) =>
    track.art.startsWith('http://') || track.art.startsWith('https://');

/// Square artwork tile with rounded corners.
class Cover extends ConsumerWidget {
  const Cover({
    super.key,
    required this.track,
    required this.size,
    this.radius,
  });

  final Track track;
  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;
    final r = radius ?? tokens.radiusMd;
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(r),
      ),
      child: Icon(
        Icons.music_note_rounded,
        size: size * 0.45,
        color: scheme.onSurfaceVariant,
      ),
    );
    if (trackArtIsNetwork(track)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(r),
        child: Image.network(
          track.art,
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 2).round(),
          errorBuilder: (_, _, _) => placeholder,
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : placeholder,
        ),
      );
    }
    final bucket = artworkBucketForSize((size * 2).round());
    final bytes = ref.watch(artworkProvider((id: track.id, bucket: bucket)));
    final data = bytes.value;
    if (data == null || data.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(r),
      child: Image.memory(
        data,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}
