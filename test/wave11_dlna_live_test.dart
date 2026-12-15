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
import 'package:sonata/domain/track.dart';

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

      // Local-file casting: the session serves a device file over
      // LAN HTTP; the renderer receives that URL, and fetching it
      // returns the exact bytes (what a real renderer would play).
      final dir = await Directory.systemTemp.createTemp('dlna_cast');
      addTearDown(() => dir.delete(recursive: true));
      final localFile = File('${dir.path}/local.mp3');
      final payload = List<int>.generate(4096, (i) => i % 251);
      await localFile.writeAsBytes(payload);
      final localTrack = Track(
        id: 'content://media/external/audio/media/4242',
        title: 'Local Song',
        artist: 'Someone',
        path: localFile.path,
      );
      final session = DlnaCastSession(device, client: client);
      addTearDown(session.close);
      await session.playLocalTrack(
        localTrack,
        startAt: const Duration(seconds: 90),
      );

      final castState = await fetchState();
      expect(castState['playing'], isTrue);
      // Handoff: renderer seeked to 0:01:30 between SetURI and Play.
      final actions = castState['actions'] as List;
      expect(actions.sublist(actions.length - 3), [
        'SetAVTransportURI',
        'Seek',
        'Play',
      ]);
      expect(castState['seekTarget'], '0:01:30');
      final servedUrl = castState['currentURI'] as String;
      expect(servedUrl, startsWith('http://'));
      expect(servedUrl, contains('/files/'));

      final servedReq = await http.getUrl(Uri.parse(servedUrl));
      servedReq.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final servedRes = await servedReq.close();
      expect(servedRes.statusCode, 206);
      final servedBytes = await servedRes.fold<List<int>>(
        [],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(servedBytes, payload.sublist(100, 200));

      await session.stop();
    },
    skip: live
        ? false
        : 'set SONATA_DLNA_LIVE=1 (needs python3 + multicast loopback)',
  );
}
