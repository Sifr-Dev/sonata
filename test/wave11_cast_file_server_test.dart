import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/cast/dlna_client.dart';
import 'package:sonata/domain/track.dart';

Track _deviceTrack(String path) => Track(
  id: 'content://media/external/audio/media/42',
  title: 'Local Song',
  artist: 'Someone',
  path: path,
);

void main() {
  group('parseHttpRange', () {
    test('open and bounded ranges', () {
      expect(parseHttpRange('bytes=0-3', 10), (start: 0, end: 3));
      expect(parseHttpRange('bytes=5-', 10), (start: 5, end: 9));
      expect(parseHttpRange('bytes=0-999', 10), (start: 0, end: 9));
    });

    test('suffix ranges take the tail', () {
      expect(parseHttpRange('bytes=-4', 10), (start: 6, end: 9));
      expect(parseHttpRange('bytes=-99', 10), (start: 0, end: 9));
    });

    test('malformed/multi ranges fall back to full body', () {
      expect(parseHttpRange(null, 10), isNull);
      expect(parseHttpRange('items=0-3', 10), isNull);
      expect(parseHttpRange('bytes=3-2', 10), isNull);
      expect(parseHttpRange('bytes=0-1,3-4', 10), isNull);
      expect(parseHttpRange('bytes=abc-def', 10), isNull);
      expect(parseHttpRange('bytes=0-3', 0), isNull);
    });

    test('start beyond body signals 416', () {
      expect(parseHttpRange('bytes=10-20', 10), (start: -1, end: -1));
      expect(parseHttpRange('bytes=99-', 10), (start: -1, end: -1));
    });
  });

  group('castContentTypeFor', () {
    test('audio/video extensions, octet-stream fallback', () {
      expect(castContentTypeFor('/a/b.mp3'), 'audio/mpeg');
      expect(castContentTypeFor('/a/b.FLAC'), 'audio/flac');
      expect(castContentTypeFor('/a/b.m4a'), 'audio/mp4');
      expect(castContentTypeFor('/a/b.ogg'), 'audio/ogg');
      expect(castContentTypeFor('/a/b.wav'), 'audio/x-wav');
      expect(castContentTypeFor('/a/b.mp4'), 'video/mp4');
      expect(castContentTypeFor('/a/b.bin'), 'application/octet-stream');
    });
  });

  group('CastFileServer.localFileFor', () {
    test('device tracks resolve via DATA path or file URI', () {
      expect(
        CastFileServer.localFileFor(_deviceTrack('/music/a.mp3'))?.path,
        '/music/a.mp3',
      );
      final byUrl = Track(
        id: 'content://media/external/audio/media/7',
        title: 'T',
        url: 'file:///music/b.mp3',
      );
      expect(CastFileServer.localFileFor(byUrl)?.path, '/music/b.mp3');
      final contentOnly = Track(
        id: 'content://media/external/audio/media/9',
        title: 'T',
      );
      expect(CastFileServer.localFileFor(contentOnly), isNull);
      final youtube = Track.youtubeRow(videoId: 'dQw4w9WgXcQ', title: 'Y');
      expect(CastFileServer.localFileFor(youtube), isNull);
    });
  });

  group('CastFileServer serving', () {
    late Directory dir;
    late File file;
    late CastFileServer server;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cast_server');
      file = File('${dir.path}/song.mp3')..writeAsStringSync('0123456789');
      server = CastFileServer();
    });

    tearDown(() async {
      await server.close();
      await dir.delete(recursive: true);
    });

    test('serves full file with content type and range support', () async {
      final url = await server.urlFor(file);
      expect(url.toString(), contains('/files/'));

      final client = HttpClient();
      addTearDown(client.close);

      final fullReq = await client.getUrl(url);
      final fullRes = await fullReq.close();
      final fullBytes = await fullRes.fold<List<int>>(
        [],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(fullRes.statusCode, 200);
      expect(String.fromCharCodes(fullBytes), '0123456789');
      expect(
        fullRes.headers.value(HttpHeaders.contentTypeHeader),
        'audio/mpeg',
      );
      expect(fullRes.headers.value('accept-ranges'), 'bytes');

      final rangeReq = await client.getUrl(url);
      rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=2-5');
      final rangeRes = await rangeReq.close();
      final rangeBytes = await rangeRes.fold<List<int>>(
        [],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(rangeRes.statusCode, 206);
      expect(String.fromCharCodes(rangeBytes), '2345');
      expect(
        rangeRes.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 2-5/10',
      );

      final outReq = await client.getUrl(url);
      outReq.headers.set(HttpHeaders.rangeHeader, 'bytes=99-100');
      final outRes = await outReq.close();
      expect(outRes.statusCode, 416);
      await outRes.drain<void>();
    });

    test('unknown token is 404', () async {
      final base = await server.start();
      final client = HttpClient();
      addTearDown(client.close);
      final res = await (await client.getUrl(base.resolve('/files/nope')))
          .close();
      expect(res.statusCode, 404);
      await res.drain<void>();
    });

    test('deviceFromDescriptionUrl parses a manual renderer address', () async {
      const xml = '''
<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
    <friendlyName>Fixture Renderer</friendlyName>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
        <controlURL>/ctl</controlURL>
        <eventSubURL>/evt</eventSubURL>
      </service>
    </serviceList>
  </device>
</root>
''';
      final device = await deviceFromDescriptionUrl(
        (url, {headers}) async => xml,
        Uri.parse('http://10.0.2.2:45999/desc.xml'),
      );
      expect(device, isNotNull);
      expect(device!.name, 'Fixture Renderer');
      expect(device.controlUrl.toString(), 'http://10.0.2.2:45999/ctl');
      expect(device.deviceType, kMediaRendererDeviceType);

      final none = await deviceFromDescriptionUrl(
        (url, {headers}) async => '<root><device/></root>',
        Uri.parse('http://10.0.2.2:45999/desc.xml'),
      );
      expect(none, isNull);
    });

    test('urlForTrack registers the track file', () async {
      final url = await server.urlForTrack(_deviceTrack(file.path));
      final client = HttpClient();
      addTearDown(client.close);
      final res = await (await client.getUrl(url)).close();
      expect(res.statusCode, 200);
      await res.drain<void>();
    });
  });
}
