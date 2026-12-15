/// Wallpaper background preferences (Super-Namida customization
/// engine): a user-picked image layered behind the player, with
/// blur + dim controls. Keys and clamps live here so the settings
/// UI, the player background and tests share one definition.
library;

/// Prefs keys for wallpaper customization.
abstract final class WallpaperKeys {
  static const String path = 'appearance.wallpaperPath.v1';
  static const String blur = 'appearance.wallpaperBlur.v1';
  static const String dim = 'appearance.wallpaperDim.v1';
}

/// Blur amount 0..1 → gaussian sigma 0..24 (0 = sharp image).
double wallpaperBlurSigma(double value) {
  if (value.isNaN) return 12;
  return value.clamp(0.0, 1.0) * 24;
}

/// Dim amount clamped to 0..0.9 (NaN → 0.45 default overlay).
double clampWallpaperDim(double value) {
  if (value.isNaN) return 0.45;
  return value.clamp(0.0, 0.9);
}

/// Blur preference clamped to 0..1 (NaN → 0.5).
double clampWallpaperBlur(double value) {
  if (value.isNaN) return 0.5;
  return value.clamp(0.0, 1.0);
}
