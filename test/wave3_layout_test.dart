import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/ui/settings_search.dart';
import 'package:sonata/ui/sonata_profile.dart';

void main() {
  group('layout defaults', () {
    test('default profile is classic / none / 160', () {
      const p = SonataProfile();
      expect(p.layout.nowPlaying, SonataNowPlayingLayout.classic);
      expect(p.layout.playerBackground, SonataPlayerBackground.none);
      expect(p.layout.gridExtent, 160);
      // Flat convenience aliases agree with the section.
      expect(p.nowPlayingLayout, p.layout.nowPlaying);
      expect(p.playerBackground, p.layout.playerBackground);
      expect(p.gridExtent, 160);
      expect(p.schemaVersion, 1);
    });

    test('empty and pre-Wave-3 JSON load the layout defaults', () {
      expect(SonataProfile.fromJson({}).layout, const SonataLayout());
      // A Wave-2 era payload: no layout/gestures keys at all.
      final legacy = SonataProfile.fromJson({
        'schemaVersion': 1,
        'mode': 'dark',
        'seedSource': 'artwork',
        'variant': 'expressive',
        'contrastLevel': 0.0,
        'artworkScope': 'appWide',
        'amoled': true,
        'shapePreset': 'standard',
        'radiusMultiplier': 1.0,
        'typeScale': 'standard',
        'font': 'system',
        'interfaceScale': 1.0,
        'density': 'comfortable',
      });
      expect(legacy.layout, const SonataLayout());
      expect(legacy.gestures, sonataDefaultGestures);
      expect(legacy.mode, SonataColorMode.dark);
      expect(legacy.amoled, isTrue);
    });
  });

  group('layout JSON round-trip', () {
    test('every layout/background combination round-trips', () {
      for (final nowPlaying in SonataNowPlayingLayout.values) {
        for (final background in SonataPlayerBackground.values) {
          final p = SonataProfile(
            layout: SonataLayout(
              nowPlaying: nowPlaying,
              playerBackground: background,
              gridExtent: 180,
            ),
          );
          expect(SonataProfile.fromJson(p.toJson()), p);
        }
      }
    });

    test('toJson writes flat dotted keys and stays scalar-only', () {
      const p = SonataProfile(
        layout: SonataLayout(
          nowPlaying: SonataNowPlayingLayout.lyricsFirst,
          playerBackground: SonataPlayerBackground.gradient,
          gridExtent: 200,
        ),
      );
      final json = p.toJson();
      expect(json['layout.nowPlaying'], 'lyricsFirst');
      expect(json['layout.playerBackground'], 'gradient');
      expect(json['layout.gridExtent'], 200);
      // Wave-2 invariant: persisted values are only scalars (no nested
      // maps), which the flat dotted keys preserve.
      for (final value in json.values) {
        expect(
          value == null || value is bool || value is num || value is String,
          isTrue,
          reason: 'unexpected JSON value: $value',
        );
      }
    });

    test('nested layout map and bare aliases are also accepted', () {
      final nested = SonataProfile.fromJson({
        'layout': {
          'nowPlaying': 'minimal',
          'playerBackground': 'gradient',
          'gridExtent': 140,
        },
      });
      expect(nested.layout.nowPlaying, SonataNowPlayingLayout.minimal);
      expect(nested.layout.playerBackground, SonataPlayerBackground.gradient);
      expect(nested.layout.gridExtent, 140);

      final aliased = SonataProfile.fromJson({
        'nowPlayingLayout': 'immersive',
        'playerBackground': 'artworkBlur',
        'gridExtent': 121,
      });
      expect(aliased.layout.nowPlaying, SonataNowPlayingLayout.immersive);
      expect(
        aliased.layout.playerBackground,
        SonataPlayerBackground.artworkBlur,
      );
      expect(aliased.layout.gridExtent, 121);
    });
  });

  group('layout tolerance', () {
    test('unknown layout/background fall back to classic/none', () {
      final p = SonataProfile.fromJson({
        'layout.nowPlaying': 'widescreen',
        'layout.playerBackground': 'sparkles',
      });
      expect(p.layout.nowPlaying, SonataNowPlayingLayout.classic);
      expect(p.layout.playerBackground, SonataPlayerBackground.none);

      final nested = SonataProfile.fromJson({
        'layout': {'nowPlaying': 42, 'playerBackground': true},
      });
      expect(nested.layout, const SonataLayout());
    });

    test('gridExtent clamps to 120..220 and defaults on garbage', () {
      double extentOf(Object? raw) =>
          SonataProfile.fromJson({'layout.gridExtent': raw}).layout.gridExtent;
      expect(extentOf(50), 120);
      expect(extentOf(999), 220);
      expect(extentOf(160), 160);
      expect(extentOf('wide'), 160);
      expect(extentOf(double.nan), 160);
      expect(extentOf(double.infinity), 160);
      expect(extentOf(null), 160);

      expect(const SonataLayout(gridExtent: 0).gridExtent, 120);
      expect(const SonataLayout(gridExtent: 500).gridExtent, 220);
    });
  });

  group('gestures', () {
    test('defaults reproduce the pre-profile artwork/mini behaviour', () {
      expect(const SonataProfile().gestures, sonataDefaultGestures);
      expect(sonataDefaultGestures['playerArtwork.swipeStart'], 'previous');
      expect(sonataDefaultGestures['playerArtwork.swipeEnd'], 'next');
      expect(sonataDefaultGestures['playerArtwork.swipeDown'], 'pop');
      expect(sonataDefaultGestures['playerArtwork.doubleTap'], 'none');
      expect(sonataDefaultGestures['miniplayer.swipeUp'], 'open');
    });

    test('custom gestures round-trip through JSON', () {
      final p = SonataProfile().copyWith(
        gestures: {
          ...sonataDefaultGestures,
          'playerArtwork.doubleTap': 'playPause',
          'playerArtwork.swipeDown': 'toggleLyrics',
          'miniplayer.swipeUp': 'none',
        },
      );
      final restored = SonataProfile.fromJson(p.toJson());
      expect(restored, p);
      expect(restored.gestures['playerArtwork.doubleTap'], 'playPause');
      expect(restored.gestures['playerArtwork.swipeDown'], 'toggleLyrics');
      expect(restored.gestures['miniplayer.swipeUp'], 'none');
      // Untouched keys keep their defaults.
      expect(restored.gestures['playerArtwork.swipeEnd'], 'next');
      expect(p.toJson()['gestures.playerArtwork.doubleTap'], 'playPause');
    });

    test('partial nested and flat dotted gesture maps merge over defaults', () {
      final nested = SonataProfile.fromJson({
        'gestures': {'playerArtwork.doubleTap': 'like'},
      });
      expect(nested.gestures['playerArtwork.doubleTap'], 'like');
      expect(nested.gestures['playerArtwork.swipeEnd'], 'next');

      final deep = SonataProfile.fromJson({
        'gestures': {
          'playerArtwork': {'swipeDown': 'seekBack10'},
        },
      });
      expect(deep.gestures['playerArtwork.swipeDown'], 'seekBack10');

      final flat = SonataProfile.fromJson({
        'gestures.playerArtwork.swipeStart': 'seekForward10',
      });
      expect(flat.gestures['playerArtwork.swipeStart'], 'seekForward10');
      expect(flat.gestures['playerArtwork.swipeEnd'], 'next');
    });

    test('unknown actions and keys are filtered to the defaults', () {
      final p = SonataProfile.fromJson({
        'gestures': {
          'playerArtwork.swipeEnd': 'explode',
          'playerArtwork.doubleTap': 'bogus',
          'playerArtwork.swipeUp': 'next',
          'bogus.surface': 'next',
          'miniplayer.swipeUp': 7,
        },
      });
      expect(p.gestures['playerArtwork.swipeEnd'], 'next');
      expect(p.gestures['playerArtwork.doubleTap'], 'none');
      expect(p.gestures['miniplayer.swipeUp'], 'open');
      expect(p.gestures.containsKey('playerArtwork.swipeUp'), isFalse);
      expect(p.gestures.containsKey('bogus.surface'), isFalse);
      for (final action in p.gestures.values) {
        expect(sonataGestureActions, contains(action));
      }

      // Filtering also applies to direct construction/copyWith, and a fully
      // filtered map compares equal to the defaults.
      const direct = SonataProfile(
        gestures: {'playerArtwork.swipeEnd': 'explode'},
      );
      expect(direct, const SonataProfile());
      expect(direct.hashCode, const SonataProfile().hashCode);
    });

    test('every known action id survives filtering', () {
      for (final action in sonataGestureActions) {
        final p = SonataProfile.fromJson({
          'gestures': {'playerArtwork.doubleTap': action},
        });
        expect(p.gestures['playerArtwork.doubleTap'], action, reason: action);
      }
    });

    test('copyWith changes gestures/layout without touching the rest', () {
      const p = SonataProfile.brandPaper();
      final changed = p.copyWith(
        layout: const SonataLayout(
          nowPlaying: SonataNowPlayingLayout.videoFirst,
        ),
        gestures: {...p.gestures, 'playerArtwork.doubleTap': 'bookmark'},
      );
      expect(changed.layout.nowPlaying, SonataNowPlayingLayout.videoFirst);
      expect(changed.layout.playerBackground, SonataPlayerBackground.none);
      expect(changed.gestures['playerArtwork.doubleTap'], 'bookmark');
      expect(changed.variant, p.variant);
      expect(changed, isNot(p));
      expect(p.copyWith(), p);
      expect(p.copyWith().hashCode, p.hashCode);
    });
  });

  group('presets', () {
    test('only artworkExpressive leaves classic/none', () {
      const classicPresets = [
        SonataProfile.brandPaper(),
        SonataProfile.brandMidnight(),
        SonataProfile.monochrome(),
        SonataProfile.fruitSalad(),
      ];
      for (final preset in classicPresets) {
        expect(preset.layout.nowPlaying, SonataNowPlayingLayout.classic);
        expect(preset.layout.playerBackground, SonataPlayerBackground.none);
        expect(preset.layout.gridExtent, 160);
        expect(preset.gestures, sonataDefaultGestures);
        expect(SonataProfile.fromJson(preset.toJson()), preset);
      }

      const expressive = SonataProfile.artworkExpressive();
      expect(expressive.layout.nowPlaying, SonataNowPlayingLayout.immersive);
      expect(
        expressive.layout.playerBackground,
        SonataPlayerBackground.artworkBlur,
      );
      expect(expressive.layout.gridExtent, 160);
      expect(SonataProfile.fromJson(expressive.toJson()), expressive);
    });
  });

  group('settings search registry', () {
    test('layout section and its rows are registered', () {
      expect(SettingsSections.idLayout, 'layout');
      expect(SettingsSections.all, contains(SettingsSections.layout));
      expect(settingsSectionTitle('layout', false), 'Layout');
      expect(settingsSectionTitle('layout', true), 'التخطيط');

      final ids = [
        for (final entry in settingsEntries)
          if (entry.section == SettingsSections.idLayout) entry.id,
      ];
      expect(
        ids,
        containsAll(<String>[
          'layout.now-playing',
          'layout.background',
          'layout.gestures',
        ]),
      );
    });

    test('layout rows are findable by fuzzy search', () {
      final immersive = searchSettings(settingsEntries, 'immersive');
      expect(
        immersive.map((hit) => hit.entry.id),
        contains('layout.now-playing'),
      );
      final swipe = searchSettings(settingsEntries, 'swipe');
      expect(swipe.map((hit) => hit.entry.id), contains('layout.gestures'));
      final blur = searchSettings(settingsEntries, 'artwork blur');
      expect(blur.map((hit) => hit.entry.id), contains('layout.background'));
    });
  });
}
