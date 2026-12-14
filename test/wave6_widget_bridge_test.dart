import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/widget_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('buildWidgetPayload', () {
    test('defaults empty art/next and omits unset bg', () {
      final payload = buildWidgetPayload(
        title: 'Song',
        artist: 'Artist',
        isPlaying: true,
      );
      expect(payload, {
        'title': 'Song',
        'artist': 'Artist',
        'artUri': '',
        'isPlaying': true,
        'nextTitle': '',
        'nextArtist': '',
      });
      expect(payload.containsKey('widget_bg'), isFalse);
    });

    test('carries art, bg and up-next when present', () {
      final payload = buildWidgetPayload(
        title: 'Song',
        artist: 'Artist',
        artUri: 'https://example.test/art.jpg',
        isPlaying: false,
        bgArgb: 0xFF1B1F24,
        nextTitle: 'Next Song',
        nextArtist: 'Next Artist',
      );
      expect(payload['artUri'], 'https://example.test/art.jpg');
      expect(payload['widget_bg'], 0xFF1B1F24);
      expect(payload['nextTitle'], 'Next Song');
      expect(payload['nextArtist'], 'Next Artist');
      expect(payload['isPlaying'], isFalse);
    });
  });

  group('WidgetBridge.push', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('sonata/widget');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      // home_widget's own channel; the bridge treats failures here as
      // best-effort, so a handler is installed only to keep logs clean.
      messenger.setMockMethodCallHandler(
        const MethodChannel('home_widget'),
        (call) async => true,
      );
    });

    tearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(
        const MethodChannel('home_widget'),
        null,
      );
    });

    test('invokes saveWidgetState with the built payload', () async {
      final bridge = WidgetBridge(channel: channel);
      await bridge.push(
        title: 'Song',
        artist: 'Artist',
        artUri: 'https://example.test/art.jpg',
        isPlaying: true,
        bgArgb: 0xFF1B1F24,
      );
      expect(calls, hasLength(1));
      expect(calls.single.method, 'saveWidgetState');
      final args = calls.single.arguments as Map<dynamic, dynamic>;
      expect(args['title'], 'Song');
      expect(args['widget_bg'], 0xFF1B1F24);
    });

    test('dedupes an unchanged payload, sends a changed one', () async {
      final bridge = WidgetBridge(channel: channel);
      await bridge.push(title: 'Song', artist: 'Artist', isPlaying: true);
      await bridge.push(title: 'Song', artist: 'Artist', isPlaying: true);
      expect(calls, hasLength(1));
      await bridge.push(title: 'Song', artist: 'Artist', isPlaying: false);
      expect(calls, hasLength(2));
    });

    test('swallows platform failures', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'unavailable');
      });
      final bridge = WidgetBridge(channel: channel);
      await expectLater(
        bridge.push(title: 'Song', artist: 'Artist', isPlaying: true),
        completes,
      );
    });
  });
}
