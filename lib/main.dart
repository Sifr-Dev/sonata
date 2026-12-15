/// Sonata phone bootstrap.
///
/// Order: binding → database → prefs → Dio/YouTube/engine →
/// repositories derived from the database → [Conductor] (via
/// `AudioService.init` on Android, bare elsewhere) → `ProviderScope`
/// overrides → [SonataApp].
///
/// The template's `LicenseRegistry` block is dropped: the bundled
/// `assets/fonts/OFL.txt` license asset was deleted in the scrap, so
/// there is no license file to register (re-add when fonts land).
///
/// TV: `lib/tv_main.dart` + `TvActivity` dispatch on the `/tv`
/// initial route below (shared cached engine, leanback launcher).
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/conductor.dart';
import 'audio/just_audio_engine.dart';
import 'core/providers.dart';
import 'data/db/app_db.dart';
import 'data/db/repositories.dart';
import 'data/youtube/youtube_client.dart';
import 'tv_main.dart' show runTvApp;
import 'ui/shell/app_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // TV: TvActivity (AudioServiceActivity) supplies only the "/tv"
  // initial route on the shared cached engine; dispatch BEFORE opening
  // the database/prefs so runTvApp is the sole opener on this path.
  if (WidgetsBinding.instance.platformDispatcher.defaultRouteName == '/tv') {
    await runTvApp();
    return;
  }

  // Drift database (drift_flutter resolves the on-device path; the
  // AppDatabase default constructor uses driftDatabase(name: 'sonata')).
  final database = AppDatabase();
  final prefs = await SharedPreferences.getInstance();

  final http = Dio();
  final youtube = YoutubeClient(http);
  final engine = JustAudioEngine();

  final tracks = DriftTrackRepository(database);
  final playlists = DriftPlaylistRepository(database);
  final listens = DriftListenRepository(database);
  final lyrics = DriftLyricsRepository(database);
  final bookmarks = DriftBookmarkRepository(database);
  final transitions = DriftTransitionRepository(database);

  Conductor makeConductor() => Conductor(
    tracksRepo: tracks,
    playlists: playlists,
    listens: listens,
    lyrics: lyrics,
    bookmarks: bookmarks,
    transitions: transitions,
    prefs: prefs,
    engine: engine,
    youtube: youtube,
    http: http,
    artworkBytes: const MethodChannelArtworkSource().artwork,
  );

  final Conductor conductor;
  if (defaultTargetPlatform == TargetPlatform.android) {
    conductor = await AudioService.init<Conductor>(
      builder: makeConductor,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'app.sifrmusic.sonata.playback',
        androidNotificationChannelName: 'Sonata',
        androidNotificationOngoing: true,
      ),
    );
  } else {
    conductor = makeConductor();
  }

  // Restore the persisted session queue (paused) without blocking
  // first frame: restore resolves/loads in the background, and the
  // generation guard in start() lets a user tap supersede it.
  unawaited(conductor.restore().catchError((Object _) {}));

  runApp(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        prefsProvider.overrideWithValue(prefs),
        conductorProvider.overrideWithValue(conductor),
      ],
      child: const SonataApp(),
    ),
  );

  // Home-widget play/next taps arrive as MainActivity intent extras,
  // bridged over the "sonata/widget" channel (cold-start pull +
  // warm push). Route them to the conductor; never throw.
  _wireWidgetActions(conductor);
}

/// Routes one home-widget action (`play_pause` / `next`) to
/// [conductor]. Unknown/missing actions are ignored.
Future<void> _handleWidgetAction(Conductor conductor, Object? action) async {
  try {
    switch (action) {
      case 'play_pause':
        if (conductor.playing) {
          await conductor.pause();
        } else {
          await conductor.play();
        }
      case 'next':
        await conductor.skipToNext();
    }
  } catch (_) {
    // Widget taps must never break the session.
  }
}

void _wireWidgetActions(Conductor conductor) {
  const channel = MethodChannel('sonata/widget');
  channel.setMethodCallHandler((call) async {
    if (call.method == 'widgetAction') {
      await _handleWidgetAction(conductor, call.arguments);
    }
  });
  unawaited(() async {
    try {
      final pending = await channel.invokeMethod<String>('takePendingAction');
      if (pending != null) await _handleWidgetAction(conductor, pending);
    } catch (_) {
      // No native side (tests/desktop): widget actions unavailable.
    }
  }());
}
