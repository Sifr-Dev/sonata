// Live DLNA test against a real (fixture) MediaRenderer process:
// SSDP discovery over multicast loopback, description parse, then
// SetAVTransportURI + Play + Stop over SOAP. The renderer records
// every action; assertions read its /state endpoint back.
//
// Gated behind SONATA_DLNA_LIVE=1 (needs python3 + multicast loopback
// on the host). Run:
//   SONATA_DLNA_LIVE=1 flutter test test/wave11_dlna_live_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/cast/dlna_client.dart';

void main() {
  final live = Platform.environment['SONATA_DLNA_LIVE'] == '1';

  test(
    'discovers the fixture renderer and casts via AVTransport SOAP',
    () async {
      final process = await Process.start('python3', [
        'test/fixtures/dlna_renderer.py',
      ]);
      addTearDown(() => process.kill());
      final portLine = await process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((line) => line.startsWith('PORT '));
      final port = int.parse(portLine.substring('PORT '.length).trim());
      // Give the SSDP socket a moment to join the group.
      await Future<void>.delayed(const Duration(milliseconds: 800));

      final client = DlnaClient();
      final devices = await client.discover(
        timeout: const Duration(seconds: 6),
      );
      final device = devices
          .where((d) => d.name == 'Sonata Test Renderer')
          .firstOrNull;
      expect(device, isNotNull, reason: 'SSDP discovery failed: $devices');
      expect(device!.controlUrl, isNotNull);

      const trackUrl = 'https://example.com/song.mp3';
      await client.setUri(device, trackUrl, '<DIDL-Lite/>');
      await client.play(device);

      final http = HttpClient();
      addTearDown(http.close);
      Future<Map<String, dynamic>> fetchState() async {
        final request = await http.getUrl(
          Uri.parse('http://127.0.0.1:$port/state'),
        );
        final response = await request.close();
        final body = await response.transform(utf8.decoder).join();
        return jsonDecode(body) as Map<String, dynamic>;
      }

      final state = await fetchState();
      expect(
        state['actions'],
        containsAllInOrder(['SetAVTransportURI', 'Play']),
      );
      expect(state['currentURI'], trackUrl);
      expect(state['playing'], isTrue);

      await client.stop(device);
      final afterStop = await fetchState();
      expect((afterStop['actions'] as List).last, 'Stop');
      expect(afterStop['playing'], isFalse);
    },
    skip: live
        ? false
        : 'set SONATA_DLNA_LIVE=1 (needs python3 + multicast loopback)',
  );
}
