// Wave 10 DLNA casting: SSDP header parsing, description-XML regex
// extraction, DIDL-Lite builder, castable-URL resolution, and SOAP
// envelope shape via a recording fake post (no network, no socket).
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/cast/dlna_client.dart';
import 'package:sonata/domain/track.dart';

Track _track({
  String id = 'server:subsonic:42',
  String title = 'Song One',
  String artist = 'Artist One',
  String album = 'Album One',
  int ms = 200000,
  String url = 'https://music.example.com/stream?id=42&fmt=mp3',
}) =>
    Track(id: id, title: title, artist: artist, album: album, ms: ms, url: url);

final _device = DlnaDevice(
  name: 'Living Room TV',
  location: Uri.parse('http://192.168.1.50:1900/desc.xml'),
  deviceType: 'urn:schemas-upnp-org:device:MediaRenderer:1',
  controlUrl: Uri.parse('http://192.168.1.50:1900/upnp/control/avtransport1'),
  eventSubUrl: Uri.parse('http://192.168.1.50:1900/upnp/event/avtransport1'),
);

void main() {
  group('SSDP response parsing', () {
    const datagram =
        'HTTP/1.1 200 OK\r\n'
        'CACHE-CONTROL: max-age=1800\r\n'
        'LOCATION: http://192.168.1.50:1900/desc.xml\r\n'
        'ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n'
        'USN: uuid:1234::urn:schemas-upnp-org:device:MediaRenderer:1\r\n'
        'SERVER: Linux/4 UPnP/1.1 TestRenderer/1.0\r\n'
        '\r\n';

    test('headers parse case-insensitively, status line skipped', () {
      final headers = parseSsdpHeaders(datagram);
      expect(headers['location'], 'http://192.168.1.50:1900/desc.xml');
      expect(headers['st'], 'urn:schemas-upnp-org:device:MediaRenderer:1');
      expect(headers['cache-control'], 'max-age=1800');
      expect(headers.containsKey('http/1.1 200 ok'), isFalse);
    });

    test('response record exposes location/st/usn', () {
      final parsed = parseSsdpResponse(datagram);
      expect(parsed.location, 'http://192.168.1.50:1900/desc.xml');
      expect(parsed.st, 'urn:schemas-upnp-org:device:MediaRenderer:1');
      expect(parsed.usn, contains('uuid:1234'));
    });

    test('malformed lines never throw', () {
      expect(parseSsdpHeaders('garbage\n:no-key\nHTTP/1.1 200 OK'), isEmpty);
      expect(parseSsdpResponse('').location, isNull);
    });
  });

  group('description XML parsing', () {
    const xml = '''<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
    <friendlyName>Living Room &amp; Kitchen TV</friendlyName>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
        <controlURL>/upnp/control/rendering1</controlURL>
        <eventSubURL>/upnp/event/rendering1</eventSubURL>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
        <controlURL>/upnp/control/avtransport1</controlURL>
        <eventSubURL>/upnp/event/avtransport1</eventSubURL>
      </service>
    </serviceList>
  </device>
</root>''';

    test('extracts friendlyName (entity-decoded) and deviceType', () {
      final parsed = parseDlnaDescription(
        xml,
        Uri.parse('http://192.168.1.50:1900/desc.xml'),
      );
      expect(parsed.friendlyName, 'Living Room & Kitchen TV');
      expect(parsed.deviceType, 'urn:schemas-upnp-org:device:MediaRenderer:1');
    });

    test('picks the AVTransport controlURL, resolved absolute', () {
      final parsed = parseDlnaDescription(
        xml,
        Uri.parse('http://192.168.1.50:1900/desc.xml'),
      );
      expect(
        parsed.controlUrl,
        Uri.parse('http://192.168.1.50:1900/upnp/control/avtransport1'),
      );
      expect(
        parsed.eventSubUrl,
        Uri.parse('http://192.168.1.50:1900/upnp/event/avtransport1'),
      );
    });

    test('tolerates namespaces, entities in URLs, and extra services', () {
      // Samsung-style messy doc: prefixed service elements, an
      // entity-escaped controlURL query, AVTransport not first.
      const messy = '''<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
    <friendlyName>Badger &amp; Sons TV</friendlyName>
    <serviceList>
      <upnp:service>
        <upnp:serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</upnp:serviceType>
        <upnp:controlURL>/ctl/cm?x=1&amp;y=2</upnp:controlURL>
      </upnp:service>
      <upnp:service>
        <upnp:serviceType>urn:schemas-upnp-org:service:AVTransport:1</upnp:serviceType>
        <upnp:controlURL>/ctl/avt?a=1&amp;b=2</upnp:controlURL>
        <upnp:eventSubURL>/evt/avt</upnp:eventSubURL>
      </upnp:service>
    </serviceList>
  </device>
</root>''';
      final parsed = parseDlnaDescription(
        messy,
        Uri.parse('http://192.168.1.60:7676/desc.xml'),
      );
      expect(parsed.friendlyName, 'Badger & Sons TV');
      expect(
        parsed.controlUrl.toString(),
        'http://192.168.1.60:7676/ctl/avt?a=1&b=2',
      );
      expect(parsed.eventSubUrl, Uri.parse('http://192.168.1.60:7676/evt/avt'));
    });

    test('URLBase wins as the resolution base', () {
      const withBase = '''<root><URLBase>http://10.0.0.9:8080/base/</URLBase>
<device><deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
<friendlyName>Den</friendlyName><serviceList><service>
<serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
<controlURL>ctl/avt</controlURL></service></serviceList></device></root>''';
      final parsed = parseDlnaDescription(
        withBase,
        Uri.parse('http://192.168.1.50:1900/desc.xml'),
      );
      expect(parsed.controlUrl, Uri.parse('http://10.0.0.9:8080/base/ctl/avt'));
    });
  });

  group('DIDL-Lite metadata', () {
    test('carries title/artist/album and escaped res url', () {
      final meta = didLMetadata(
        _track(title: 'A & B <Live>', artist: 'The "Quoted" Ones'),
      );
      expect(meta, contains('<DIDL-Lite'));
      expect(meta, contains('<dc:title>A &amp; B &lt;Live&gt;</dc:title>'));
      expect(
        meta,
        contains('<upnp:artist>The &quot;Quoted&quot; Ones</upnp:artist>'),
      );
      expect(meta, contains('<upnp:album>Album One</upnp:album>'));
      expect(meta, contains('protocolInfo="http-get:*:audio/*:*"'));
      expect(
        meta,
        contains('https://music.example.com/stream?id=42&amp;fmt=mp3'),
      );
      expect(
        meta,
        contains('<upnp:class>object.item.audioItem.musicTrack</upnp:class>'),
      );
    });

    test('trackUrl override beats the track url; empty artist omitted', () {
      final meta = didLMetadata(
        _track(artist: '', url: ''),
        trackUrl: 'https://cdn.example.com/a.mp3',
      );
      expect(meta, isNot(contains('<upnp:artist>')));
      expect(meta, contains('https://cdn.example.com/a.mp3'));
    });

    test('duration attribute comes from track.ms', () {
      expect(didLMetadata(_track(ms: 200000)), contains('duration="0:03:20"'));
      expect(didLMetadata(_track(ms: 0)), isNot(contains('duration=')));
    });
  });

  group('duration format/parse', () {
    test('round-trips H:MM:SS', () {
      expect(
        formatDlnaDuration(const Duration(minutes: 3, seconds: 20)),
        '0:03:20',
      );
      expect(
        formatDlnaDuration(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
      expect(
        parseDlnaDuration('1:02:03'),
        const Duration(hours: 1, minutes: 2, seconds: 3),
      );
      expect(
        parseDlnaDuration('0:03:20.500'),
        const Duration(minutes: 3, seconds: 20, milliseconds: 500),
      );
    });

    test('unknown markers parse to zero', () {
      expect(parseDlnaDuration('NOT_IMPLEMENTED'), Duration.zero);
      expect(parseDlnaDuration(''), Duration.zero);
      expect(parseDlnaDuration(null), Duration.zero);
      expect(parseDlnaDuration('garbage'), Duration.zero);
    });
  });

  group('resolveCastUrl', () {
    test('device tracks are never castable in v1', () async {
      final device = Track(id: 'content://media/external/audio/media/7');
      expect(await resolveCastUrl(device), isNull);
    });

    test('server/radio/archive http(s) urls pass through', () async {
      expect(
        await resolveCastUrl(
          _track(id: 'server:jellyfin:9', url: 'http://nas:8096/stream/9'),
        ),
        'http://nas:8096/stream/9',
      );
      expect(
        await resolveCastUrl(
          _track(id: 'radio:station1', url: 'https://radio.example.com/live'),
        ),
        'https://radio.example.com/live',
      );
      expect(await resolveCastUrl(_track(url: 'content://media/1')), isNull);
    });

    test('youtube resolves through the injected resolver only', () async {
      final yt = Track.youtubeRow(videoId: 'abc123', title: 'Video Song');
      expect(await resolveCastUrl(yt), isNull);
      expect(
        await resolveCastUrl(
          yt,
          youtubeResolver: (videoId) async {
            expect(videoId, 'abc123');
            return 'https://cdn.example.com/audio.m4a';
          },
        ),
        'https://cdn.example.com/audio.m4a',
      );
      expect(
        await resolveCastUrl(yt, youtubeResolver: (_) async => null),
        isNull,
      );
    });
  });

  group('SOAP client (fake post)', () {
    late List<({Uri url, Map<String, String>? headers, String? body})> calls;
    late DlnaClient client;

    DlnaClient fakeClient({String Function(String body)? responder}) {
      return DlnaClient(
        post: (url, {headers, body}) async {
          calls.add((url: url, headers: headers, body: body));
          final action = headers?['SOAPAction'] ?? '';
          return responder?.call(action) ?? '';
        },
      );
    }

    setUp(() {
      calls = [];
      client = fakeClient();
    });

    test(
      'setUri sends quoted SOAPAction + envelope with escaped metadata',
      () async {
        final track = _track(title: 'A & B');
        final metadata = didLMetadata(track);
        await client.setUri(_device, track.url, metadata);

        expect(calls, hasLength(1));
        final call = calls.single;
        expect(call.url, _device.controlUrl);
        expect(
          call.headers?['SOAPAction'],
          '"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI"',
        );
        expect(call.headers?['Content-Type'], contains('text/xml'));
        final body = call.body!;
        expect(body, contains('<u:SetAVTransportURI'));
        expect(body, contains('<InstanceID>0</InstanceID>'));
        expect(
          body,
          contains(
            '<CurrentURI>https://music.example.com/stream?id=42&amp;fmt=mp3</CurrentURI>',
          ),
        );
        // Metadata is XML-escaped into CurrentURIMetaData (double-escaped
        // ampersands prove it was embedded as text, not raw XML).
        expect(body, contains('<CurrentURIMetaData>&lt;DIDL-Lite'));
        expect(body, contains('A &amp;amp; B'));
      },
    );

    test('play/pause/stop/seek carry the right actions and args', () async {
      await client.play(_device);
      await client.pause(_device);
      await client.stop(_device);
      await client.seek(_device, const Duration(minutes: 1, seconds: 5));

      final actions = [for (final c in calls) c.headers?['SOAPAction']];
      expect(actions, [
        '"urn:schemas-upnp-org:service:AVTransport:1#Play"',
        '"urn:schemas-upnp-org:service:AVTransport:1#Pause"',
        '"urn:schemas-upnp-org:service:AVTransport:1#Stop"',
        '"urn:schemas-upnp-org:service:AVTransport:1#Seek"',
      ]);
      expect(calls[0].body, contains('<Speed>1</Speed>'));
      expect(calls[3].body, contains('<Unit>REL_TIME</Unit>'));
      expect(calls[3].body, contains('<Target>0:01:05</Target>'));
    });

    test('getPosition parses RelTime/TrackDuration/state', () async {
      client = fakeClient(
        responder: (action) => action.contains('GetPositionInfo')
            ? '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
                  '<s:Body><u:GetPositionInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">'
                  '<RelTime>0:01:23</RelTime><TrackDuration>0:03:20</TrackDuration>'
                  '</u:GetPositionInfoResponse></s:Body></s:Envelope>'
            : '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
                  '<s:Body><u:GetTransportInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">'
                  '<CurrentTransportState>PLAYING</CurrentTransportState>'
                  '</u:GetTransportInfoResponse></s:Body></s:Envelope>',
      );
      final pos = await client.getPosition(_device);
      expect(pos.position, const Duration(minutes: 1, seconds: 23));
      expect(pos.duration, const Duration(minutes: 3, seconds: 20));
      expect(pos.state, 'PLAYING');
      expect(
        [for (final c in calls) c.headers?['SOAPAction']],
        containsAllInOrder([
          '"urn:schemas-upnp-org:service:AVTransport:1#GetPositionInfo"',
          '"urn:schemas-upnp-org:service:AVTransport:1#GetTransportInfo"',
        ]),
      );
    });

    test('SOAP fault becomes a DlnaException with the faultstring', () async {
      client = fakeClient(
        responder: (_) =>
            '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
            '<s:Body><s:Fault><faultcode>s:Client</faultcode>'
            '<faultstring>UPnPError</faultstring>'
            '<detail><UPnPError xmlns="urn:schemas-upnp-org:control-1-0">'
            '<errorCode>402</errorCode>'
            '<errorDescription>Invalid Args</errorDescription>'
            '</UPnPError></detail></s:Fault></s:Body></s:Envelope>',
      );
      await expectLater(
        client.play(_device),
        throwsA(
          isA<DlnaException>()
              .having((e) => e.message, 'message', 'Invalid Args')
              .having((e) => e.code, 'code', '402'),
        ),
      );
    });

    test('missing control URL fails before any post', () async {
      final noControl = DlnaDevice(
        name: 'No Control',
        location: Uri.parse('http://192.168.1.60/desc.xml'),
        deviceType: 'urn:schemas-upnp-org:device:MediaRenderer:1',
      );
      await expectLater(client.play(noControl), throwsA(isA<DlnaException>()));
      expect(calls, isEmpty);
    });
  });

  group('DlnaCastSession', () {
    test(
      'playTrack sequences SetAVTransportURI then Play and records state',
      () async {
        final actions = <String>[];
        final client = DlnaClient(
          post: (url, {headers, body}) async {
            actions.add(headers?['SOAPAction'] ?? '');
            return '';
          },
        );
        final session = DlnaCastSession(_device, client: client);
        final track = _track();
        await session.playTrack(track.url, track);

        expect(actions, [
          '"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI"',
          '"urn:schemas-upnp-org:service:AVTransport:1#Play"',
        ]);
        expect(session.isActive, isTrue);
        expect(session.currentTrack, track);
        expect(session.currentUrl, track.url);
      },
    );

    test('pause/resume/stop passthroughs; stop clears the track', () async {
      final actions = <String>[];
      final client = DlnaClient(
        post: (url, {headers, body}) async {
          actions.add((headers?['SOAPAction'] ?? '').split('#').last);
          return '';
        },
      );
      final session = DlnaCastSession(_device, client: client);
      await session.playTrack('https://x.example.com/a.mp3', _track());
      await session.pause();
      await session.resume();
      await session.stop();

      expect(actions, [
        'SetAVTransportURI"',
        'Play"',
        'Pause"',
        'Play"',
        'Stop"',
      ]);
      expect(session.isActive, isFalse);
      expect(session.currentTrack, isNull);
    });
  });
}
