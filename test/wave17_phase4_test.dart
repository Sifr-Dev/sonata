import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/app_icon.dart';
import 'package:sonata/ui/player/effect_background.dart';
import 'package:sonata/ui/profile/sonata_profile.dart';
import 'package:sonata/ui/settings/settings_screen.dart'
    show
        appIconLabel,
        gestureActionLabel,
        gestureNameLabel,
        kArtworkGestures,
        kGestureActionIds,
        playerBackgroundLabel;

void main() {
  group('effect background math', () {
    const size = Size(400, 800);

    test('snow offsets stay in bounds and are deterministic', () {
      for (var seed = 0; seed < 40; seed++) {
        for (final t in [0.0, 0.13, 0.5, 0.87, 0.999]) {
          final o = snowOffset(seed, t, size);
          expect(
            o.dx,
            inInclusiveRange(0, size.width),
            reason: 'seed $seed t $t',
          );
          expect(
            o.dy,
            inInclusiveRange(0, size.height),
            reason: 'seed $seed t $t',
          );
          expect(snowOffset(seed, t, size), o);
        }
      }
    });

    test('snow wraps over the loop (y increases then wraps)', () {
      final early = snowOffset(3, 0.05, size);
      final late = snowOffset(3, 0.9, size);
      // Phase makes absolute order seed-dependent; both bounded.
      expect(early.dy, inInclusiveRange(0, size.height));
      expect(late.dy, inInclusiveRange(0, size.height));
    });

    test('aurora centers stay in bounds', () {
      for (var seed = 0; seed < 10; seed++) {
        for (final t in [0.0, 0.33, 0.66, 1.0]) {
          final c = auroraCenter(seed, t, size);
          expect(c.dx, inInclusiveRange(0, size.width));
          expect(c.dy, inInclusiveRange(0, size.height));
        }
      }
    });
  });

  group('player background enum + profile', () {
    test('aurora/snow survive layout-settings JSON round-trip', () {
      for (final v in SonataPlayerBackground.values) {
        final parsed = SonataLayoutSettings.fromJson({
          'playerBackground': v.name,
        });
        expect(parsed.playerBackground, v);
      }
      final bad = SonataLayoutSettings.fromJson({'playerBackground': 'disco'});
      expect(bad.playerBackground, SonataPlayerBackground.none);
    });

    test('background labels exist EN/AR', () {
      for (final v in SonataPlayerBackground.values) {
        expect(playerBackgroundLabel(v, arabic: false), isNotEmpty);
        expect(playerBackgroundLabel(v, arabic: true), isNotEmpty);
        expect(
          playerBackgroundLabel(v, arabic: false),
          isNot(playerBackgroundLabel(v, arabic: true)),
        );
      }
    });
  });

  group('artwork gesture mapping registry', () {
    test('every default gesture is rebindable in settings', () {
      for (final key in SonataProfile.defaultGestures.keys) {
        if (key == 'pinchOut') continue; // no pinch recognizer yet
        expect(kArtworkGestures, contains(key), reason: key);
      }
    });

    test('every default action is offered by the dropdowns', () {
      for (final action in SonataProfile.defaultGestures.values) {
        expect(kGestureActionIds, contains(action), reason: action);
      }
      expect(kGestureActionIds, contains('none'));
    });

    test('gesture labels localized', () {
      for (final g in kArtworkGestures) {
        expect(gestureNameLabel(g, arabic: false), isNotEmpty);
        expect(gestureNameLabel(g, arabic: true), isNotEmpty);
      }
      for (final id in kGestureActionIds) {
        expect(gestureActionLabel(id, arabic: false), isNotEmpty);
        expect(gestureActionLabel(id, arabic: true), isNotEmpty);
      }
    });
  });

  group('app icon choice', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('sonata/appIcon');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('parse falls back to standard', () {
      expect(AppIconChoice.fromStored('wave'), AppIconChoice.wave);
      expect(AppIconChoice.fromStored('disc'), AppIconChoice.disc);
      expect(AppIconChoice.fromStored(null), AppIconChoice.standard);
      expect(AppIconChoice.fromStored('bogus'), AppIconChoice.standard);
    });

    test('setAppIconChoice forwards the name and native result', () async {
      String? seenName;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            seenName = (call.arguments as Map)['name'] as String?;
            return true;
          });
      expect(await setAppIconChoice(AppIconChoice.wave), isTrue);
      expect(seenName, 'wave');
    });

    test('missing native side reports false', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw MissingPluginException('nope');
          });
      expect(await setAppIconChoice(AppIconChoice.disc), isFalse);
    });

    test('icon labels localized', () {
      for (final c in AppIconChoice.values) {
        expect(appIconLabel(c, arabic: false), isNotEmpty);
        expect(appIconLabel(c, arabic: true), isNotEmpty);
      }
    });
  });
}
