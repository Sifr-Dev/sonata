import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/miniplayer_style.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/domain/wallpaper_prefs.dart';
import 'package:sonata/ui/settings/settings_screen.dart'
    show miniplayerStyleLabel;
import 'package:sonata/ui/widgets/track_tile.dart' show trackSubtitle;

void main() {
  group('trackSubtitle customization', () {
    const track = Track(
      id: 't1',
      title: 'Song',
      artist: 'The Band',
      album: 'The Album',
      ms: 64000,
    );

    test('defaults preserve historical subtitle', () {
      expect(trackSubtitle(track), 'The Band · 01:04');
    });

    test('includeDuration=false drops the duration', () {
      expect(trackSubtitle(track, includeDuration: false), 'The Band');
    });

    test('includeAlbum inserts album before duration', () {
      expect(
        trackSubtitle(track, includeAlbum: true),
        'The Band · The Album · 01:04',
      );
      expect(
        trackSubtitle(track, includeAlbum: true, includeDuration: false),
        'The Band · The Album',
      );
    });

    test('live streams ignore duration toggle', () {
      const live = Track(
        id: 't2',
        title: 'Radio',
        artist: 'FM',
        url: 'https://x',
      );
      // isLive derives from source/url shape; subtitle must not crash
      // and must start with the artist either way.
      expect(trackSubtitle(live, includeDuration: false), startsWith('FM'));
    });
  });

  group('MiniplayerStyle', () {
    test('parses stored names with full fallback', () {
      expect(MiniplayerStyle.fromStored('minimal'), MiniplayerStyle.minimal);
      expect(MiniplayerStyle.fromStored('standard'), MiniplayerStyle.standard);
      expect(MiniplayerStyle.fromStored(null), MiniplayerStyle.full);
      expect(MiniplayerStyle.fromStored('bogus'), MiniplayerStyle.full);
    });

    test('button visibility per variant', () {
      expect(MiniplayerStyle.minimal.showQueue, isFalse);
      expect(MiniplayerStyle.minimal.showNext, isFalse);
      expect(MiniplayerStyle.standard.showQueue, isFalse);
      expect(MiniplayerStyle.standard.showNext, isTrue);
      expect(MiniplayerStyle.full.showQueue, isTrue);
      expect(MiniplayerStyle.full.showNext, isTrue);
    });

    test('labels exist EN/AR', () {
      for (final s in MiniplayerStyle.values) {
        expect(miniplayerStyleLabel(s, arabic: false), isNotEmpty);
        expect(miniplayerStyleLabel(s, arabic: true), isNotEmpty);
        expect(
          miniplayerStyleLabel(s, arabic: false),
          isNot(miniplayerStyleLabel(s, arabic: true)),
        );
      }
    });
  });

  group('wallpaper prefs math', () {
    test('blur sigma scales 0..24 and tolerates NaN', () {
      expect(wallpaperBlurSigma(0), 0);
      expect(wallpaperBlurSigma(1), 24);
      expect(wallpaperBlurSigma(2), 24);
      expect(wallpaperBlurSigma(double.nan), 12);
    });

    test('clamps bound blur/dim and tolerate NaN', () {
      expect(clampWallpaperBlur(-1), 0);
      expect(clampWallpaperBlur(2), 1);
      expect(clampWallpaperBlur(double.nan), 0.5);
      expect(clampWallpaperDim(-0.5), 0);
      expect(clampWallpaperDim(2), 0.9);
      expect(clampWallpaperDim(double.nan), 0.45);
    });

    test('keys are distinct', () {
      final keys = {WallpaperKeys.path, WallpaperKeys.blur, WallpaperKeys.dim};
      expect(keys, hasLength(3));
    });
  });
}
