// Widget-level smoke tests (the PDF audit found zero): the Welcome
// onboarding guard renders its validated form, and Discover surfaces
// a catalog failure as an error view with a working Retry affordance.

import 'package:dio/dio.dart';
// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/core/errors.dart';
import 'package:sonata/core/providers.dart';
import 'package:sonata/data/catalog/catalog.dart';
import 'package:sonata/data/youtube/youtube_client.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/state.dart';
import 'package:sonata/ui/discover/discover_screen.dart';
import 'package:sonata/ui/shell/app_shell.dart';

class _ThrowingCatalog extends Catalog {
  _ThrowingCatalog() : super(http: Dio(), archive: ArchiveClient(Dio()));

  @override
  Future<Page> browse(Feed feed, int offset) async => throw Failure.offline;
}

class _EmptyYoutubeClient extends YoutubeClient {
  _EmptyYoutubeClient() : super(Dio());

  @override
  Future<List<Track>> searchSongs(String query) async => const [];
}

void main() {
  testWidgets('WelcomeScreen renders and validates the name field', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: const MaterialApp(home: WelcomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome to Sonata'), findsOneWidget);
    expect(find.byType(Form), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);

    // Empty name -> inline validation error, no navigation.
    await tester.tap(find.text('Start'));
    await tester.pump();
    expect(find.text('Please enter your name'), findsOneWidget);
    expect(find.text('Welcome to Sonata'), findsOneWidget);
  });

  testWidgets('Discover shows error + Retry when the catalog fails', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          catalogProvider.overrideWithValue(_ThrowingCatalog()),
          discoverYoutubeClientProvider.overrideWithValue(
            _EmptyYoutubeClient(),
          ),
        ],
        child: const MaterialApp(home: DiscoverScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // All four source chips render; YouTube (empty) is the default.
    expect(find.text('YouTube Music'), findsOneWidget);
    expect(find.text('Archive'), findsOneWidget);
    expect(find.text('Radio'), findsOneWidget);
    expect(find.text('My server'), findsOneWidget);

    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();

    expect(
      find.text('No connection. Check your network and try again.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
  });
}
