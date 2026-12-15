/// Configurable track-tile swipe actions (Super-Namida
/// customization engine, tile slice).
///
/// Historical behavior was hardcoded: swipe end→start queued the
/// track to play next, and there was no start→end action. Both
/// directions are now user-configurable in Settings → Library,
/// with the historical end→start = play-next kept as the default
/// so existing muscle memory survives the upgrade.
library;

/// What a horizontal swipe on a track tile does.
enum TileSwipeAction {
  /// No action (direction disabled).
  none,

  /// Queue to play immediately after the current track.
  playNext,

  /// Append to the end of the playback queue.
  addToQueue,

  /// Toggle the favourites (♥) membership.
  favourite,

  /// Download streamed tracks to device storage.
  download;

  /// Tolerant parse of a stored name; unknown/missing → [fallback].
  static TileSwipeAction fromStored(String? value, TileSwipeAction fallback) =>
      TileSwipeAction.values.firstWhere(
        (a) => a.name == value,
        orElse: () => fallback,
      );
}

/// Defaults + prefs keys for tile swipe customization.
abstract final class TileSwipeDefaults {
  /// Swipe start→end (rightward in LTR): toggle favourites.
  static const TileSwipeAction swipeStart = TileSwipeAction.favourite;

  /// Swipe end→start (leftward in LTR): play next (historical).
  static const TileSwipeAction swipeEnd = TileSwipeAction.playNext;
}

/// Prefs keys for tile customization.
abstract final class TileCustomizationKeys {
  static const String swipeStart = 'tiles.swipeStart.v1';
  static const String swipeEnd = 'tiles.swipeEnd.v1';
  static const String showFavouriteButton = 'tiles.showFavourite.v1';
  static const String showDuration = 'tiles.showDuration.v1';
  static const String showAlbum = 'tiles.showAlbum.v1';
}
