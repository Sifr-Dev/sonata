/// Miniplayer variant preference (Super-Namida customization):
/// how much transport furniture the above-the-nav miniplayer
/// carries. One-handed users on small screens may prefer the
/// minimal play-only row; power users keep every button.
library;

/// Miniplayer density variant.
enum MiniplayerStyle {
  /// Cover + title + play/pause only.
  minimal,

  /// + next-track button.
  standard,

  /// + queue button (full controls).
  full;

  /// Tolerant parse of a stored name; unknown/missing → [full].
  static MiniplayerStyle fromStored(String? value) => MiniplayerStyle.values
      .firstWhere((s) => s.name == value, orElse: () => MiniplayerStyle.full);

  /// Whether the queue shortcut button is shown.
  bool get showQueue => this == MiniplayerStyle.full;

  /// Whether the next-track button is shown.
  bool get showNext => this != MiniplayerStyle.minimal;
}

/// Prefs key for the miniplayer style.
abstract final class MiniplayerKeys {
  static const String style = 'miniplayer.style.v1';
}
