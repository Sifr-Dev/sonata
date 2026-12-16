// Logic-only boot/provider tests: settings persistence round-trip,
// scan-skip helper, and theme resolution through the provider graph.
// No widget tests — the app needs platform channels (documented in
// app_shell.dart), so the router/shell are covered by analyze only.
//
// ignore_for_file: deprecated_member_use

import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/core/providers.dart';
import 'package:sonata/core/theme/sonata_theme.dart';
import 'package:sonata/data/db/app_db.dart';
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/core/profile/sonata_profile.dart';

Future<SharedPreferences> _mockPrefs([
  Map<String, Object> values = const {},
]) async {
  SharedPreferences.setMockInitialValues(values);
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return prefs;
}

ProviderContainer _container(
  SharedPreferences prefs, {
  AppDatabase? database,
  Brightness? platformBrightness,
}) {
  final db = database ?? AppDatabase(NativeDatabase.memory());
  if (database == null) addTearDown(db.close);
  return ProviderContainer(
    overrides: [
      prefsProvider.overrideWithValue(prefs),
      appDatabaseProvider.overrideWithValue(db),
      if (platformBrightness != null)
        platformBrightnessProvider.overrideWithValue(platformBrightness),
    ],
  );
}

Future<SettingsState> _loadedSettings(ProviderContainer container) async {
  final subscription = container.listen(settingsProvider, (_, _) {});
  addTearDown(subscription.close);
  return container.read(settingsProvider.future);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('settings persistence', () {
    test('defaults when prefs are empty (legacy tolerance)', () async {
      final prefs = await _mockPrefs();
      final container = _container(prefs);
      addTearDown(container.dispose);

      final state = await _loadedSettings(container);
      expect(state.profile, SonataProfile.fromJson(const <String, dynamic>{}));
      expect(state.name, '');
      expect(state.locale, const Locale('en'));
      expect(state.onboardingDone, isFalse);
    });

    test('corrupt stored profile JSON falls back to defaults', () async {
      final prefs = await _mockPrefs({kSonataProfilePrefsKey: '{not json'});
      final container = _container(prefs);
      addTearDown(container.dispose);

      final state = await _loadedSettings(container);
      expect(state.profile, SonataProfile.fromJson(const <String, dynamic>{}));
    });

    test(
      'profile/name/locale/onboarding round-trip via a fresh container',
      () async {
        final prefs = await _mockPrefs();
        final database = AppDatabase(NativeDatabase.memory());
        addTearDown(database.close);
        final first = _container(prefs, database: database);
        addTearDown(first.dispose);
        await _loadedSettings(first);

        final profile = SonataProfile.brandMidnight;
        final notifier = first.read(settingsProvider.notifier);
        await notifier.saveProfile(profile);
        await notifier.setName('  Ada  ');
        await notifier.setLocale(const Locale('ar'));
        await notifier.setOnboardingDone(true);

        // Raw persisted forms (the documented keys).
        expect(prefs.getString(kSonataNamePrefsKey), 'Ada');
        expect(prefs.getString(kSonataLanguagePrefsKey), 'ar');
        expect(prefs.getBool(kSonataOnboardingPrefsKey), isTrue);
        final storedProfile = jsonDecode(
          prefs.getString(kSonataProfilePrefsKey)!,
        ) as Map<String, dynamic>;
        expect(SonataProfile.fromJson(storedProfile), profile);

        final inFirst = first.read(settingsProvider).value!;
        expect(inFirst.profile, profile);
        expect(inFirst.name, 'Ada');
        expect(inFirst.locale, const Locale('ar'));
        expect(inFirst.onboardingDone, isTrue);

        // A fresh container over the same prefs reloads the same state.
        final second = _container(prefs, database: database);
        addTearDown(second.dispose);
        final reloaded = await _loadedSettings(second);
        expect(reloaded, inFirst);
      },
    );

    test('pure encode/decode helpers round-trip every preset', () {
      for (final preset in SonataProfile.presets) {
        expect(decodeSonataProfile(encodeSonataProfile(preset)), preset);
      }
      expect(
        decodeSonataProfile(null),
        SonataProfile.fromJson(const <String, dynamic>{}),
      );
      expect(
        decodeSonataProfile('nonsense'),
        SonataProfile.fromJson(const <String, dynamic>{}),
      );
      expect(localeFromLanguageCode('ar'), const Locale('ar'));
      expect(localeFromLanguageCode('fr'), const Locale('en'));
      expect(languageCodeForLocale(const Locale('ar')), 'ar');
      expect(languageCodeForLocale(const Locale('de')), 'en');
    });

    test('completeOnboarding records name and flips the guard flag', () async {
      final prefs = await _mockPrefs();
      final container = _container(prefs);
      addTearDown(container.dispose);
      await _loadedSettings(container);

      await container
          .read(settingsProvider.notifier)
          .completeOnboarding(name: 'Sam');

      final state = container.read(settingsProvider).value!;
      expect(state.name, 'Sam');
      expect(state.onboardingDone, isTrue);
    });
  });

  group('shouldSkipScan (pure)', () {
    test('skips only when generation matches and tracks exist', () {
      expect(shouldSkipScan(7, 7, true), isTrue);
      expect(shouldSkipScan('7', '7', true), isTrue);
      expect(shouldSkipScan(7, 8, true), isFalse);
      expect(shouldSkipScan(7, 7, false), isFalse);
      expect(shouldSkipScan(null, 7, true), isFalse);
      expect(shouldSkipScan(7, null, true), isFalse);
      expect(shouldSkipScan(null, null, false), isFalse);
    });
  });

  group('theme resolution', () {
    test('brightness resolution honours mode then platform', () {
      expect(
        resolveSonataBrightness(SonataColorMode.system, Brightness.dark),
        Brightness.dark,
      );
      expect(
        resolveSonataBrightness(SonataColorMode.system, Brightness.light),
        Brightness.light,
      );
      expect(
        resolveSonataBrightness(SonataColorMode.light, Brightness.dark),
        Brightness.light,
      );
      expect(
        resolveSonataBrightness(SonataColorMode.dark, Brightness.light),
        Brightness.dark,
      );
    });

    test(
      'seed resolution: manual / brand presets / artwork+wallpaper stub',
      () {
        // brandPaper carries 0xFF673AB7, brandMidnight 0xFF3949AB.
        expect(
          resolveSonataSeedArgb(SonataProfile.brandPaper, Brightness.light),
          0xFF673AB7,
        );
        expect(
          resolveSonataSeedArgb(SonataProfile.brandMidnight, Brightness.dark),
          0xFF3949AB,
        );
        // Brand with no carried seed falls back per-brightness.
        const bareBrand = SonataProfile(
          color: SonataColorSettings(seedSource: SonataSeedSource.brand),
        );
        expect(resolveSonataSeedArgb(bareBrand, Brightness.light), 0xFF673AB7);
        expect(resolveSonataSeedArgb(bareBrand, Brightness.dark), 0xFF3949AB);
        // Manual wins; manual with no seed falls back to brand.
        const manual = SonataProfile(
          color: SonataColorSettings(
            seedSource: SonataSeedSource.manual,
            manualSeedArgb: 0xFF112233,
          ),
        );
        expect(resolveSonataSeedArgb(manual, Brightness.dark), 0xFF112233);
        const manualUnset = SonataProfile(
          color: SonataColorSettings(seedSource: SonataSeedSource.manual),
        );
        expect(
          resolveSonataSeedArgb(manualUnset, Brightness.light),
          0xFF673AB7,
        );
        // Artwork/wallpaper are brand stubs this wave.
        expect(
          resolveSonataSeedArgb(
            SonataProfile.artworkExpressive,
            Brightness.light,
          ),
          0xFF673AB7,
        );
        const wallpaper = SonataProfile(
          color: SonataColorSettings(
            seedSource: SonataSeedSource.wallpaper,
            manualSeedArgb: 0xFF112233,
          ),
        );
        expect(resolveSonataSeedArgb(wallpaper, Brightness.dark), 0xFF3949AB);
      },
    );

    test(
      'themeProvider/light/dark resolve variant + AMOLED from profile',
      () async {
        final prefs = await _mockPrefs({
          kSonataProfilePrefsKey: jsonEncode(
            SonataProfile.brandMidnight.toJson(),
          ),
          kSonataLanguagePrefsKey: 'en',
        });
        // Platform says light, but brandMidnight forces dark + AMOLED.
        final container = _container(
          prefs,
          platformBrightness: Brightness.light,
        );
        addTearDown(container.dispose);
        await _loadedSettings(container);

        final expected = buildSonataThemeFromProfile(
          SonataProfile.brandMidnight,
          brightness: Brightness.dark,
          seed: const Color(0xFF3949AB),
        );

        final active = container.read(themeProvider);
        expect(active.brightness, Brightness.dark);
        expect(active.colorScheme.primary, expected.colorScheme.primary);
        expect(active.colorScheme.surface, const Color(0xFF000000)); // AMOLED
        expect(container.read(themeModeProvider), ThemeMode.dark);

        final dark = container.read(darkThemeProvider);
        expect(dark.brightness, Brightness.dark);
        expect(dark.colorScheme.surface, const Color(0xFF000000));

        final light = container.read(lightThemeProvider);
        expect(light.brightness, Brightness.light);
        // AMOLED is ignored in light mode.
        expect(light.colorScheme.surface, isNot(const Color(0xFF000000)));
      },
    );

    test('expressive variant + Arabic fixes flow through the graph', () async {
      final prefs = await _mockPrefs({
        kSonataProfilePrefsKey: jsonEncode(
          SonataProfile.artworkExpressive.toJson(),
        ),
        kSonataLanguagePrefsKey: 'ar',
      });
      final container = _container(prefs, platformBrightness: Brightness.light);
      addTearDown(container.dispose);
      await _loadedSettings(container);

      final expected = buildSonataThemeFromProfile(
        SonataProfile.artworkExpressive,
        brightness: Brightness.light,
        seed: const Color(kSonataBrandLightSeedArgb),
      );
      final light = container.read(lightThemeProvider);
      expect(light.colorScheme.primary, expected.colorScheme.primary);
      // Arabic: letter-spacing zeroed by providers.dart.
      expect(light.textTheme.bodyLarge!.letterSpacing, 0);
    });
  });

  group('collection boot (no native channel in tests)', () {
    test(
      'build falls back to repository rows when the channel is absent',
      () async {
        final database = AppDatabase(NativeDatabase.memory());
        addTearDown(database.close);
        final prefs = await _mockPrefs();
        const track = Track(
          id: 'content://media/external/audio/media/1',
          title: 'One',
          artist: 'Artist',
          ms: 1000,
        );
        await DriftTrackRepository(database).upsertAll(const [track]);

        final container = _container(prefs, database: database);
        addTearDown(container.dispose);
        final subscription = container.listen(collectionProvider, (_, _) {});
        addTearDown(subscription.close);

        final tracks = await container.read(collectionProvider.future);
        expect(tracks, [track]);
      },
    );
  });

  group('artwork LRU cache (pure)', () {
    test('evicts least-recently-used and honours the byte cap', () {
      final cache = ArtworkLruCache(10);
      cache.put((id: 'a', bucket: 128), Uint8List(4));
      cache.put((id: 'b', bucket: 128), Uint8List(4));
      // Touch 'a' so 'b' becomes the LRU entry.
      expect(cache.get((id: 'a', bucket: 128)), isNotNull);
      cache.put((id: 'c', bucket: 128), Uint8List(4));
      expect(cache.get((id: 'b', bucket: 128)), isNull);
      expect(cache.get((id: 'a', bucket: 128)), isNotNull);
      expect(cache.get((id: 'c', bucket: 128)), isNotNull);
      expect(cache.byteSize, 8);
      // Oversized entries are never stored.
      cache.put((id: 'big', bucket: 128), Uint8List(11));
      expect(cache.get((id: 'big', bucket: 128)), isNull);
      cache.clear();
      expect(cache.length, 0);
      expect(cache.byteSize, 0);
    });

    test('bucket ladder', () {
      expect(artworkBucketForSize(0), 128);
      expect(artworkBucketForSize(200), 256);
      expect(artworkBucketForSize(512), 512);
      expect(artworkBucketForSize(900), 1024);
      expect(artworkBucketForSize(4000), 2048);
    });
  });
}
