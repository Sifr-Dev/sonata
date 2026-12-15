import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/cast/castv2.dart';
import 'package:sonata/data/cast/chromecast_client.dart';
import 'package:sonata/domain/track.dart';

void main() {
  group('CastMessage wire codec', () {
    test('string payload round-trips through framing', () {
      const message = CastMessage(
        sourceId: 'sender-1',
        destinationId: 'receiver-0',
        namespace: CastNamespaces.receiver,
        payloadUtf8: '{"type":"GET_STATUS","requestId":7}',
      );
      final framed = frameCastMessage(message);
      final decoded = CastFrameDecoder().add(framed);
      expect(decoded, hasLength(1));
      expect(decoded.single.sourceId, 'sender-1');
      expect(decoded.single.destinationId, 'receiver-0');
      expect(decoded.single.namespace, CastNamespaces.receiver);
      expect(decoded.single.jsonPayload()['requestId'], 7);
    });

    test('binary payload round-trips', () {
      final message = CastMessage(
        sourceId: 'a',
        destinationId: 'b',
        namespace: 'urn:x-cast:test',
        payloadBinary: Uint8List.fromList([0, 1, 2, 250, 251]),
      );
      final decoded = decodeCastMessage(encodeCastMessage(message));
      expect(decoded.payloadBinary, [0, 1, 2, 250, 251]);
      expect(decoded.payloadUtf8, isNull);
    });

    test('decoder buffers partial frames and splits coalesced ones', () {
      const first = CastMessage(
        sourceId: 's',
        destinationId: 'd',
        namespace: 'n1',
        payloadUtf8: '{"type":"PING"}',
      );
      const second = CastMessage(
        sourceId: 's',
        destinationId: 'd',
        namespace: 'n2',
        payloadUtf8: '{"type":"PONG"}',
      );
      final a = frameCastMessage(first);
      final b = frameCastMessage(second);
      final decoder = CastFrameDecoder();
      expect(decoder.add(a.sublist(0, 3)), isEmpty);
      expect(decoder.add(a.sublist(3)), hasLength(1));
      final both = decoder.add([...b, ...b]);
      expect(both.map((m) => m.namespace), ['n2', 'n2']);
    });

    test('jsonPayload tolerates garbage', () {
      const m = CastMessage(
        sourceId: 's',
        destinationId: 'd',
        namespace: 'n',
        payloadUtf8: 'not json',
      );
      expect(m.jsonPayload(), isEmpty);
    });
  });

  group('DNS-SD parsing', () {
    // Hand-built response: question _googlecast._tcp.local; answers
    // use compression pointers throughout (0xC00C = question name,
    // offset 29 = the `local` label inside the question).
    Uint8List buildPacket() {
      final out = BytesBuilder();
      final header = Uint8List(12);
      final hd = ByteData.sublistView(header);
      hd.setUint16(0, 0x1234);
      hd.setUint16(4, 1); // qdcount
      hd.setUint16(6, 5); // ancount
      out.add(header);
      void label(String text) {
        out.addByte(text.length);
        out.add(utf8.encode(text));
      }

      void pointer(int offset) {
        out.addByte(0xc0 | (offset >> 8));
        out.addByte(offset & 0xff);
      }

      // Question (starts at 12; `local` label starts at 28).
      label('_googlecast');
      label('_tcp');
      label('local');
      out.addByte(0);
      out.add([0, 12, 0, 1]);

      void instanceWire() {
        // "Living Room TV" + pointer to question name.
        label('Living Room TV');
        pointer(12);
      }

      void record(void Function() owner, int type, List<int> rdata) {
        owner();
        final tail = Uint8List(10);
        final td = ByteData.sublistView(tail);
        td.setUint16(0, type);
        td.setUint16(2, 1);
        td.setUint32(4, 120);
        td.setUint16(8, rdata.length);
        out.add(tail);
        out.add(rdata);
      }

      // PTR: service -> instance (suffix via pointer).
      final ptrRdata = BytesBuilder();
      ptrRdata.addByte(14);
      ptrRdata.add(utf8.encode('Living Room TV'));
      ptrRdata.add([0xc0, 12]);
      record(() => pointer(12), 12, ptrRdata.toBytes());
      // PTR: a second instance with no SRV/A (must be dropped).
      final ghostRdata = BytesBuilder();
      ghostRdata.addByte(5);
      ghostRdata.add(utf8.encode('Ghost'));
      ghostRdata.add([0xc0, 12]);
      record(() => pointer(12), 12, ghostRdata.toBytes());
      // SRV: instance -> castdevice.local:8009.
      final srvRdata = BytesBuilder();
      srvRdata.add([0, 0, 0, 0, 0x1f, 0x49]); // prio/weight/port 8009
      srvRdata.addByte(10);
      srvRdata.add(utf8.encode('castdevice'));
      srvRdata.add([0xc0, 29]); // -> "local"
      srvRdata.addByte(0);
      record(instanceWire, 33, srvRdata.toBytes());
      // TXT: instance -> fn/md/id.
      final txtRdata = BytesBuilder();
      for (final s in [
        'fn=Living Room TV',
        'md=Chromecast Ultra',
        'id=abc123',
      ]) {
        txtRdata.addByte(s.length);
        txtRdata.add(utf8.encode(s));
      }
      record(instanceWire, 16, txtRdata.toBytes());
      // A: castdevice.local -> 192.168.1.60.
      record(
        () {
          label('castdevice');
          pointer(29);
        },
        1,
        [192, 168, 1, 60],
      );
      return out.toBytes();
    }

    test('parses compressed records into a device', () {
      final records = parseDnsRecords(buildPacket());
      expect(records.length, 5);
      final devices = devicesFromDnsRecords(records);
      expect(devices, hasLength(1));
      expect(devices.single.name, 'Living Room TV');
      expect(devices.single.host, '192.168.1.60');
      expect(devices.single.port, 8009);
      expect(devices.single.model, 'Chromecast Ultra');
      expect(devices.single.deviceId, 'abc123');
    });

    test('malformed packets yield no records', () {
      expect(parseDnsRecords(Uint8List(0)), isEmpty);
      expect(parseDnsRecords(Uint8List.fromList([1, 2, 3])), isEmpty);
    });

    test('buildMdnsQuery encodes a unicast-requested question', () {
      final query = buildMdnsQuery('_googlecast._tcp.local', 12, id: 0xbeef);
      final data = ByteData.sublistView(query);
      expect(data.getUint16(0), 0xbeef);
      expect(data.getUint16(4), 1);
      expect(utf8.decode(query.sublist(12, 24)), contains('_googlecast'));
      // qclass (last 2 bytes) has QU bit + IN.
      expect(data.getUint16(query.length - 2), 0x8001);
    });
  });

  group('ChromecastCastSession (fake transport)', () {
    const device = ChromecastDevice(
      name: 'Living Room TV',
      host: '192.168.1.60',
    );
    const track = Track(
      id: 'yt:abc',
      title: 'Song Title',
      artist: 'The Band',
      album: 'The Album',
      ms: 180000,
      art: 'https://img.example.com/cover.jpg',
    );

    test('launch + LOAD handoff + transport + position + stop', () async {
      final fake = _FakeReceiver();
      final session = ChromecastCastSession(
        device,
        connector: (host, port) async => fake,
      );
      addTearDown(session.close);

      await session.playTrack(
        'https://example.com/song.mp3',
        track,
        startAt: const Duration(seconds: 90),
      );
      final types = fake.sentTypes;
      expect(types, ['CONNECT', 'GET_STATUS', 'LAUNCH', 'CONNECT', 'LOAD']);
      final load = fake.sentPayloads.last;
      expect(load['media']['contentId'], 'https://example.com/song.mp3');
      expect(load['media']['contentType'], 'audio/mpeg');
      expect(load['media']['metadata']['title'], 'Song Title');
      expect(load['media']['metadata']['artist'], 'The Band');
      expect(
        load['media']['metadata']['images'][0]['url'],
        'https://img.example.com/cover.jpg',
      );
      expect(load['currentTime'], 90.0);
      expect(session.currentTrack, track);
      expect(session.deviceName, 'Living Room TV');

      await session.pause();
      expect(fake.sentTypes.last, 'PAUSE');
      await session.resume();
      expect(fake.sentTypes.last, 'PLAY');
      await session.seek(const Duration(seconds: 120));
      expect(fake.sentTypes.last, 'SEEK');

      final position = await session.getPosition();
      expect(fake.sentTypes.last, 'GET_STATUS');
      expect(position.position, const Duration(seconds: 120));
      expect(position.duration, const Duration(seconds: 180));
      expect(position.state, 'playing');

      // Heartbeat PING answered with PONG.
      fake.pushInbound(
        const CastMessage(
          sourceId: 'fixture-transport-1',
          destinationId: 'sender-x',
          namespace: CastNamespaces.heartbeat,
          payloadUtf8: '{"type":"PING"}',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(fake.sentTypes, contains('PONG'));

      await session.stop();
      expect(fake.sentTypes, containsAllInOrder(['STOP', 'STOP']));
      expect(session.currentTrack, isNull);
    });

    test('skips LAUNCH when the media app is already running', () async {
      final fake = _FakeReceiver(appRunning: true);
      final session = ChromecastCastSession(
        device,
        connector: (host, port) async => fake,
      );
      addTearDown(session.close);
      await session.playTrack('https://example.com/x.flac', track);
      expect(fake.sentTypes, ['CONNECT', 'GET_STATUS', 'CONNECT', 'LOAD']);
      expect(fake.sentPayloads.last['media']['contentType'], 'audio/flac');
      await session.stop();
    });
  });
}

/// Scripted CASTV2 receiver: decodes every frame the session sends,
/// records payloads, and answers per the section-4 flow.
class _FakeReceiver implements CastTransport {
  _FakeReceiver({this.appRunning = false});

  final bool appRunning;
  final StreamController<List<int>> _inbound =
      StreamController<List<int>>.broadcast();
  final CastFrameDecoder _decoder = CastFrameDecoder();
  final List<CastMessage> sent = [];

  String _playerState = 'IDLE';
  double _currentTime = 0;
  String _contentId = '';
  bool _launched = false;

  List<String> get sentTypes =>
      sent.map((m) => m.jsonPayload()['type'] as String).toList();
  List<Map<String, dynamic>> get sentPayloads =>
      sent.map((m) => m.jsonPayload()).toList();

  @override
  Stream<List<int>> get stream => _inbound.stream;

  @override
  void add(List<int> data) {
    for (final message in _decoder.add(data)) {
      sent.add(message);
      _respond(message);
    }
  }

  @override
  Future<void> close() async {}

  void pushInbound(CastMessage message) {
    _inbound.add(frameCastMessage(message));
  }

  void _reply(
    CastMessage request,
    String source,
    Map<String, dynamic> payload,
  ) {
    pushInbound(
      CastMessage(
        sourceId: source,
        destinationId: request.sourceId,
        namespace: request.namespace,
        payloadUtf8: jsonEncode(payload),
      ),
    );
  }

  List<Map<String, dynamic>> _apps() => (_launched || appRunning)
      ? [
          {
            'appId': CastNamespaces.defaultMediaReceiverAppId,
            'sessionId': 'fixture-session-1',
            'transportId': 'fixture-transport-1',
          },
        ]
      : [];

  void _respond(CastMessage message) {
    final payload = message.jsonPayload();
    final type = payload['type'] as String? ?? '';
    switch (message.namespace) {
      case CastNamespaces.receiver:
        if (type == 'GET_STATUS') {
          _reply(message, 'receiver-0', {
            'type': 'RECEIVER_STATUS',
            'requestId': payload['requestId'],
            'status': {'applications': _apps()},
          });
        } else if (type == 'LAUNCH') {
          _launched = true;
          _reply(message, 'receiver-0', {
            'type': 'RECEIVER_STATUS',
            'requestId': payload['requestId'],
            'status': {'applications': _apps()},
          });
        } else if (type == 'STOP') {
          _launched = false;
        }
      case CastNamespaces.media:
        switch (type) {
          case 'LOAD':
            _contentId = payload['media']['contentId'] as String;
            _currentTime = (payload['currentTime'] as num? ?? 0).toDouble();
            _playerState = 'PLAYING';
          case 'PLAY':
            _playerState = 'PLAYING';
          case 'PAUSE':
            _playerState = 'PAUSED';
          case 'SEEK':
            _currentTime = (payload['currentTime'] as num? ?? 0).toDouble();
          case 'STOP':
            _playerState = 'IDLE';
        }
        _reply(message, 'fixture-transport-1', {
          'type': 'MEDIA_STATUS',
          'requestId': payload['requestId'],
          'status': [
            {
              'media': {'contentId': _contentId, 'duration': 180},
              'playerState': _playerState,
              'currentTime': _currentTime,
              'playbackRate': 1,
            },
          ],
        });
    }
  }
}
