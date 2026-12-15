/// User-controlled YouTube streaming quality preferences.
///
/// Before this model existed, stream picking was hardcoded
/// (itag 251 → 140 → highest bitrate) and fallback artwork was
/// always synthesized at `hqdefault` — users had no way to ask
/// for the best available audio or to trade quality for data.
/// These enums are the typed surface for that control; prefs keys
/// and tolerant parsing live here so the client, settings UI and
/// tests share one definition.
library;

/// Audio stream quality ceiling/selection strategy.
enum YtAudioQuality {
  /// Highest available (preferred itags first, then max bitrate).
  best,

  /// Cap at 160 kbit/s (balanced size vs quality).
  balanced,

  /// Cap at 72 kbit/s (data saver).
  dataSaver,

  /// Lowest available bitrate (metered connections).
  lowest;

  /// Bitrate ceiling in bit/s, or null for uncapped strategies.
  int? get maxBitrate => switch (this) {
    YtAudioQuality.best || YtAudioQuality.lowest => null,
    YtAudioQuality.balanced => 160000,
    YtAudioQuality.dataSaver => 72000,
  };

  /// Tolerant parse of a stored name; unknown/missing → [best].
  static YtAudioQuality fromStored(String? value) => YtAudioQuality.values
      .firstWhere((q) => q.name == value, orElse: () => YtAudioQuality.best);
}

/// Preferred audio codec family for adaptive formats.
enum YtAudioCodec {
  any,
  opus,
  aac;

  /// Tolerant parse of a stored name; unknown/missing → [any].
  static YtAudioCodec fromStored(String? value) => YtAudioCodec.values
      .firstWhere((c) => c.name == value, orElse: () => YtAudioCodec.any);
}

/// Artwork resolution preference for YouTube rows.
enum YtArtworkQuality {
  /// Keep the largest thumbnail the parser found.
  original,

  /// i.ytimg `sddefault` / googleusercontent w720.
  high,

  /// i.ytimg `hqdefault` / googleusercontent w480.
  medium,

  /// i.ytimg `mqdefault` / googleusercontent w240.
  low;

  /// i.ytimg size segment for this quality (null = keep source).
  String? get ytimgSize => switch (this) {
    YtArtworkQuality.original => null,
    YtArtworkQuality.high => 'sddefault',
    YtArtworkQuality.medium => 'hqdefault',
    YtArtworkQuality.low => 'mqdefault',
  };

  /// googleusercontent width for this quality (null = keep source).
  int? get googleArtWidth => switch (this) {
    YtArtworkQuality.original => null,
    YtArtworkQuality.high => 720,
    YtArtworkQuality.medium => 480,
    YtArtworkQuality.low => 240,
  };

  /// Tolerant parse of a stored name; unknown/missing → [original].
  static YtArtworkQuality fromStored(String? value) =>
      YtArtworkQuality.values.firstWhere(
        (q) => q.name == value,
        orElse: () => YtArtworkQuality.original,
      );
}

/// Prefs keys for the three quality preferences.
abstract final class YtQualityKeys {
  static const String audioQuality = 'youtube.audioQuality.v1';
  static const String audioCodec = 'youtube.audioCodec.v1';
  static const String artworkQuality = 'youtube.artworkQuality.v1';
}
