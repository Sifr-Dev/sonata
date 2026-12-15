import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/profile/sonata_profile.dart';
import 'package:sonata/ui/settings/settings_screen.dart'
    show nowPlayingLayoutLabel;

void main() {
  group('one-handed layout default', () {
    test('new profiles default to oneHanded', () {
      expect(
        const SonataProfile().layout.nowPlaying,
        SonataNowPlayingLayout.oneHanded,
      );
      expect(
        SonataLayoutSettings().nowPlaying,
        SonataNowPlayingLayout.oneHanded,
      );
    });

    test('missing/invalid stored layout falls back to oneHanded', () {
      expect(
        SonataLayoutSettings.fromJson({}).nowPlaying,
        SonataNowPlayingLayout.oneHanded,
      );
      expect(
        SonataLayoutSettings.fromJson({'nowPlaying': 'sideways'}).nowPlaying,
        SonataNowPlayingLayout.oneHanded,
      );
    });

    test('explicit stored layouts are preserved', () {
      for (final v in SonataNowPlayingLayout.values) {
        expect(
          SonataLayoutSettings.fromJson({'nowPlaying': v.name}).nowPlaying,
          v,
        );
      }
    });
  });

  group('layout labels', () {
    test('every layout labelled EN/AR', () {
      for (final v in SonataNowPlayingLayout.values) {
        final en = nowPlayingLayoutLabel(v, arabic: false);
        final ar = nowPlayingLayoutLabel(v, arabic: true);
        expect(en, isNotEmpty, reason: v.name);
        expect(ar, isNotEmpty, reason: v.name);
        expect(en, isNot(ar), reason: v.name);
      }
      expect(
        nowPlayingLayoutLabel(SonataNowPlayingLayout.oneHanded, arabic: false),
        'One-handed',
      );
    });
  });
}
