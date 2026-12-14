import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

/// Dart side of the home-screen widget (Wave 6).
///
/// Data flow (single primary mechanism): [push] writes the current
/// playback snapshot through the `sonata/widget` platform channel
/// (`saveWidgetState` in MainActivity.kt), which mirrors it into both
/// the home_widget SharedPreferences file and every Glance widget
/// instance's [Preferences] state, then asks Glance to recompose. The
/// per-key `HomeWidget.saveWidgetData` calls are the belt to that
/// braces: they keep the home_widget plugin's own storage in sync for
/// any future home_widget-native widgets and background callbacks.
///
/// Identical consecutive payloads are dropped: `_publish` in the
/// conductor fires on every playback event, and a widget recompose
/// (plus an artwork decode) per event would be wasteful.
class WidgetBridge {
  WidgetBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  /// Platform channel registered in MainActivity.kt.
  static const String channelName = 'sonata/widget';

  /// home_widget storage keys (kept identical to the Kotlin keys).
  static const String keyTitle = 'title';
  static const String keyArtist = 'artist';
  static const String keyArtUri = 'artUri';
  static const String keyIsPlaying = 'isPlaying';
  static const String keyBgArgb = 'widget_bg';
  static const String keyNextTitle = 'nextTitle';
  static const String keyNextArtist = 'nextArtist';

  final MethodChannel _channel;
  Map<String, Object?>? _lastPayload;

  Future<void> push({
    required String title,
    required String artist,
    String? artUri,
    required bool isPlaying,
    int? bgArgb,
    String? nextTitle,
    String? nextArtist,
  }) async {
    final payload = buildWidgetPayload(
      title: title,
      artist: artist,
      artUri: artUri,
      isPlaying: isPlaying,
      bgArgb: bgArgb,
      nextTitle: nextTitle,
      nextArtist: nextArtist,
    );
    if (_payloadEquals(_lastPayload, payload)) return;
    _lastPayload = payload;
    try {
      await HomeWidget.saveWidgetData(keyTitle, title);
      await HomeWidget.saveWidgetData(keyArtist, artist);
      await HomeWidget.saveWidgetData(keyArtUri, artUri ?? '');
      await HomeWidget.saveWidgetData(keyIsPlaying, isPlaying);
      if (bgArgb != null) {
        await HomeWidget.saveWidgetData(keyBgArgb, bgArgb);
      }
      await HomeWidget.saveWidgetData(keyNextTitle, nextTitle ?? '');
      await HomeWidget.saveWidgetData(keyNextArtist, nextArtist ?? '');
    } catch (_) {
      // Best-effort: the platform channel below is the primary path,
      // and a missing home_widget registration must never break audio.
    }
    try {
      await _channel.invokeMethod<void>('saveWidgetState', payload);
    } catch (_) {
      // Widget not placed / native side unavailable: publishing is
      // fire-and-forget from the conductor's point of view.
    }
  }
}

/// The `saveWidgetState` argument map, exactly as MainActivity.kt reads
/// it. `bgArgb` is omitted (not null) when unset so a push without a
/// configured background never clears a previously configured one.
Map<String, Object?> buildWidgetPayload({
  required String title,
  required String artist,
  String? artUri,
  required bool isPlaying,
  int? bgArgb,
  String? nextTitle,
  String? nextArtist,
}) {
  final payload = <String, Object?>{
    WidgetBridge.keyTitle: title,
    WidgetBridge.keyArtist: artist,
    WidgetBridge.keyArtUri: artUri ?? '',
    WidgetBridge.keyIsPlaying: isPlaying,
    WidgetBridge.keyNextTitle: nextTitle ?? '',
    WidgetBridge.keyNextArtist: nextArtist ?? '',
  };
  if (bgArgb != null) payload[WidgetBridge.keyBgArgb] = bgArgb;
  return payload;
}

bool _payloadEquals(Map<String, Object?>? a, Map<String, Object?>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) return false;
  }
  return true;
}

/// Entry point home_widget would invoke for background widget taps.
///
/// Registered nowhere yet: v1 transport (play/pause/next/previous) is
/// handled natively by replaying media buttons, so this is a safe
/// no-op stub. A later wave registers it from main.dart
/// (`HomeWidget.registerInteractivityCallback(widgetBackgroundCallback)`;
/// `registerBackgroundCallback` is deprecated in home_widget 0.10)
/// to add the favourite action in Dart.
@pragma('vm:entry-point')
Future<void> widgetBackgroundCallback(Uri? uri) async {}
