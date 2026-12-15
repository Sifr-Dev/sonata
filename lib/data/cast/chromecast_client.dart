/// Chromecast casting: DNS-SD discovery (`_googlecast._tcp`) +
/// CASTV2 media sessions over TLS — pure Dart, `dart:io` only
/// (wire codec in `castv2.dart`).
///
/// Discovery is hand-rolled mDNS: a PTR query for
/// `_googlecast._tcp.local` to 224.0.0.251:5353 with the QU bit set
/// (unicast responses requested on our ephemeral socket, same
/// trick as the DLNA SSDP pass). The native multicast lock is
/// held for the collection window and the socket joins
/// 224.0.0.251 (see `multicast_lock.dart`), so receivers that
/// answer only via multicast are reachable too; APs with client
/// isolation can still block delivery. Replies are parsed with
/// full name-compression support and grouped PTR → SRV/TXT → A
/// into [ChromecastDevice]s.
///
/// The session speaks the standard sender flow against the
/// Default Media Receiver (`CC1AD845`): CONNECT → GET_STATUS →
/// LAUNCH (when no media app is running) → CONNECT to the app
/// transport → LOAD/PLAY/PAUSE/SEEK/STOP on the media namespace,
/// with heartbeat PING/PONG at 5s intervals.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../domain/track.dart';
import 'cast_file_server.dart';
import 'cast_session.dart';
import 'castv2.dart';
import 'multicast_lock.dart';

/// DNS-SD service type Chromecast receivers advertise.
const String kGooglecastServiceType = '_googlecast._tcp.local';

/// Standard CASTV2 receiver port.
const int kChromecastPort = 8009;

/// A discovered (or manually entered) Chromecast receiver.
class ChromecastDevice {
  const ChromecastDevice({
    required this.name,
    required this.host,
    this.port = kChromecastPort,
    this.model,
    this.deviceId,
  });

  /// Friendly name (TXT `fn=`), instance-name fallback.
  final String name;

  /// IPv4 address of the receiver.
  final String host;

  /// CASTV2 port (8009 unless SRV says otherwise).
  final int port;

  /// Model string from TXT (`md=`), when advertised.
  final String? model;

  /// Hardware device id from TXT (`id=`), when advertised.
  final String? deviceId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChromecastDevice &&
          other.name == name &&
          other.host == host &&
          other.port == port &&
          other.model == model &&
          other.deviceId == deviceId;

  @override
  int get hashCode => Object.hash(name, host, port, model, deviceId);

  @override
  String toString() => 'ChromecastDevice($name, $host:$port)';
}

/// A CASTV2 failure (connection, launch or media command).
class CastException implements Exception {
  const CastException(this.message);

  final String message;

  @override
  String toString() => 'CastException: $message';
}

// ---------------------------------------------------------------------------
// DNS wire parsing (subset needed for DNS-SD)
// ---------------------------------------------------------------------------

/// One parsed DNS resource record. [data] is decoded by type:
/// PTR → target name [String]; SRV → `({int port, String target})`;
/// TXT → [List<String>] raw `key=value` strings; A → dotted IPv4
/// [String]; anything else → raw [Uint8List].
class DnsRecord {
  const DnsRecord({
    required this.name,
    required this.type,
    required this.ttl,
    required this.data,
  });

  /// Owner name, lower-cased, no trailing dot.
  final String name;

  /// RR type (1 = A, 12 = PTR, 16 = TXT, 33 = SRV).
  final int type;

  final int ttl;
  final Object data;

  @override
  String toString() => 'DnsRecord($name type=$type $data)';
}

/// Builds a single-question mDNS query for [name]/[type] with the
/// QU bit set (unicast response requested).
Uint8List buildMdnsQuery(String name, int type, {int? id}) {
  final out = BytesBuilder();
  final header = Uint8List(12);
  final headerData = ByteData.sublistView(header);
  headerData.setUint16(0, id ?? Random().nextInt(0xffff));
  headerData.setUint16(4, 1); // qdcount
  out.add(header);
  for (final label in name.split('.')) {
    if (label.isEmpty) continue;
    out.addByte(label.length);
    out.add(utf8.encode(label));
  }
  out.addByte(0);
  final tail = Uint8List(4);
  final tailData = ByteData.sublistView(tail);
  tailData.setUint16(0, type);
  tailData.setUint16(2, 0x8001); // QU (unicast) + IN
  out.add(tail);
  return out.toBytes();
}

/// Parses all answer/authority/additional records in a DNS packet.
/// Returns `[]` on malformed input (discovery just ignores junk).
List<DnsRecord> parseDnsRecords(Uint8List packet) {
  try {
    if (packet.length < 12) return const [];
    final data = ByteData.sublistView(packet);
    final qd = data.getUint16(4);
    final an = data.getUint16(6);
    final ns = data.getUint16(8);
    final ar = data.getUint16(10);
    var offset = 12;
    for (var i = 0; i < qd; i++) {
      offset = _skipName(packet, offset) + 4;
    }
    final records = <DnsRecord>[];
    for (var i = 0, total = an + ns + ar; i < total; i++) {
      final (name, afterName) = _readName(packet, offset);
      if (afterName + 10 > packet.length) return records;
      final type = data.getUint16(afterName);
      // class at +2 (ignored; cache-flush bit masked out implicitly)
      final ttl = data.getUint32(afterName + 4);
      final rdlen = data.getUint16(afterName + 8);
      final rdataStart = afterName + 10;
      final rdataEnd = rdataStart + rdlen;
      if (rdataEnd > packet.length) return records;
      records.add(
        DnsRecord(
          name: name,
          type: type,
          ttl: ttl,
          data: _decodeRdata(packet, type, rdataStart, rdataEnd),
        ),
      );
      offset = rdataEnd;
    }
    return records;
  } catch (_) {
    return const [];
  }
}

Object _decodeRdata(Uint8List packet, int type, int start, int end) {
  switch (type) {
    case 1: // A
      if (end - start == 4) {
        return packet.sublist(start, end).join('.');
      }
      return Uint8List.sublistView(packet, start, end);
    case 12: // PTR
      return _readName(packet, start).$1;
    case 33: // SRV: priority(2) weight(2) port(2) target(name)
      if (end - start < 6) return '';
      final port = ByteData.sublistView(packet).getUint16(start + 4);
      final target = _readName(packet, start + 6).$1;
      return (port: port, target: target);
    case 16: // TXT: length-prefixed strings
      final strings = <String>[];
      var pos = start;
      while (pos < end) {
        final len = packet[pos++];
        if (pos + len > end) break;
        strings.add(utf8.decode(packet.sublist(pos, pos + len)));
        pos += len;
      }
      return strings;
    default:
      return Uint8List.sublistView(packet, start, end);
  }
}

/// Reads a (possibly compressed) DNS name at [offset]; returns the
/// lower-cased name without trailing dot and the offset just past
/// the name in the original stream (past the first pointer when
/// compression is used).
(String, int) _readName(Uint8List packet, int offset) {
  final labels = <String>[];
  var pos = offset;
  var jumped = false;
  var endPos = offset;
  var jumps = 0;
  while (true) {
    if (pos >= packet.length) {
      throw const FormatException('dns name out of bounds');
    }
    final length = packet[pos];
    if (length == 0) {
      if (!jumped) endPos = pos + 1;
      break;
    }
    if ((length & 0xc0) == 0xc0) {
      if (pos + 1 >= packet.length) {
        throw const FormatException('dns pointer out of bounds');
      }
      final pointer = ((length & 0x3f) << 8) | packet[pos + 1];
      if (!jumped) endPos = pos + 2;
      jumped = true;
      if (++jumps > 16) {
        throw const FormatException('dns pointer loop');
      }
      pos = pointer;
      continue;
    }
    if ((length & 0xc0) != 0) {
      throw const FormatException('dns label type invalid');
    }
    if (pos + 1 + length > packet.length) {
      throw const FormatException('dns label out of bounds');
    }
    labels.add(utf8.decode(packet.sublist(pos + 1, pos + 1 + length)));
    pos += 1 + length;
  }
  return (labels.join('.').toLowerCase(), endPos);
}

int _skipName(Uint8List packet, int offset) => _readName(packet, offset).$2;

/// Groups parsed DNS records into Chromecast devices via
/// PTR (service → instance) + SRV (instance → host:port) +
/// TXT (instance → fn/md/id) + A (host → IPv4). Instances without
/// a resolvable A record are dropped.
List<ChromecastDevice> devicesFromDnsRecords(List<DnsRecord> records) {
  final instances = <String>{};
  for (final record in records) {
    if (record.type == 12 && record.name == kGooglecastServiceType) {
      instances.add(record.data as String);
    }
  }
  final devices = <ChromecastDevice>[];
  for (final instance in instances) {
    String? hostName;
    var port = kChromecastPort;
    final txt = <String, String>{};
    for (final record in records) {
      if (record.type == 33 && record.name == instance) {
        final srv = record.data as ({int port, String target});
        hostName = srv.target;
        port = srv.port;
      }
      if (record.type == 16 && record.name == instance) {
        for (final raw in (record.data as List<String>)) {
          final eq = raw.indexOf('=');
          if (eq > 0) txt[raw.substring(0, eq)] = raw.substring(eq + 1);
        }
      }
    }
    String? ip;
    if (hostName != null) {
      for (final record in records) {
        if (record.type == 1 && record.name == hostName) {
          ip = record.data as String;
          break;
        }
      }
    }
    if (ip == null) continue;
    final name =
        txt['fn'] ??
        (instance.contains('.') ? instance.split('.').first : instance);
    devices.add(
      ChromecastDevice(
        name: name,
        host: ip,
        port: port,
        model: txt['md'],
        deviceId: txt['id'],
      ),
    );
  }
  devices.sort((a, b) => a.name.compareTo(b.name));
  return devices;
}

/// mDNS discovery pass: PTR query at t=0, a second PTR + per-instance
/// ANY queries halfway (some receivers only answer follow-ups),
/// unicast replies collected until [timeout].
Future<List<ChromecastDevice>> discoverChromecastDevices({
  Duration timeout = const Duration(seconds: 4),
}) async {
  final records = <DnsRecord>[];
  final seen = <String>{};
  RawDatagramSocket? socket;
  final group = InternetAddress('224.0.0.251');
  // Hold the Wi-Fi multicast lock so multicast mDNS replies reach
  // this socket on Android; no-op off-device (see multicast_lock).
  await acquireDiscoveryMulticastLock();
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      socket.joinMulticast(group);
    } catch (_) {
      // Best-effort: QU unicast replies still arrive.
    }
    void sendQuery(String name, int type) {
      try {
        socket!.send(buildMdnsQuery(name, type), group, 5353);
      } catch (_) {
        // Best-effort discovery.
      }
    }

    sendQuery(kGooglecastServiceType, 12);
    final followUp = Timer(timeout ~/ 2, () {
      sendQuery(kGooglecastServiceType, 12);
      final instances = <String>{
        for (final r in records)
          if (r.type == 12 && r.name == kGooglecastServiceType)
            r.data as String,
      };
      for (final instance in instances) {
        sendQuery(instance, 255);
      }
    });
    final done = Completer<void>();
    final sub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket!.receive();
      if (datagram == null) return;
      for (final record in parseDnsRecords(Uint8List.fromList(datagram.data))) {
        final key = '${record.name}|${record.type}|${record.data}';
        if (seen.add(key)) records.add(record);
      }
    });
    unawaited(
      Future<void>.delayed(timeout).then((_) {
        followUp.cancel();
        if (!done.isCompleted) done.complete();
      }),
    );
    await done.future;
    await sub.cancel();
  } catch (_) {
    // Fall through with whatever was collected.
  } finally {
    socket?.close();
    await releaseDiscoveryMulticastLock();
  }
  return devicesFromDnsRecords(records);
}

// ---------------------------------------------------------------------------
// CASTV2 session
// ---------------------------------------------------------------------------

/// Byte transport under a CASTV2 session (TLS socket in production,
/// in-memory fake in tests).
abstract interface class CastTransport {
  Stream<List<int>> get stream;
  void add(List<int> data);
  Future<void> close();
}

/// Opens a [CastTransport] to a receiver. Injectable for tests.
typedef CastConnector = Future<CastTransport> Function(String host, int port);

class _SecureCastTransport implements CastTransport {
  _SecureCastTransport(this._socket);

  final SecureSocket _socket;

  @override
  Stream<List<int>> get stream => _socket;

  @override
  void add(List<int> data) => _socket.add(data);

  @override
  Future<void> close() => _socket.close();
}

Future<CastTransport> _secureConnector(String host, int port) async {
  // Receiver certificates are self-signed; a cast sender must accept
  // them (the channel is authenticated by the pairing ceremony, not
  // the cert chain) — same posture as every open-source sender.
  final socket = await SecureSocket.connect(
    host,
    port,
    onBadCertificate: (_) => true,
  );
  return _SecureCastTransport(socket);
}

/// Content type for a LOAD media descriptor, from the URL path
/// extension (query strings stripped). Stream URLs with no usable
/// extension default to `audio/mpeg` — receivers sniff the actual
/// stream regardless.
String chromecastContentTypeFor(String url) {
  final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
  if (path.endsWith('.mp3')) return 'audio/mpeg';
  if (path.endsWith('.flac')) return 'audio/flac';
  if (path.endsWith('.m4a') || path.endsWith('.aac')) return 'audio/mp4';
  if (path.endsWith('.ogg') || path.endsWith('.opus')) return 'audio/ogg';
  if (path.endsWith('.wav')) return 'audio/x-wav';
  if (path.endsWith('.mp4') || path.endsWith('.m4v')) return 'video/mp4';
  if (path.endsWith('.webm')) return 'video/webm';
  return 'audio/mpeg';
}

/// A casting session against one Chromecast receiver, speaking to
/// the Default Media Receiver app.
class ChromecastCastSession implements CastSession {
  ChromecastCastSession(
    this.device, {
    CastConnector? connector,
    CastFileServer? fileServer,
    Random? random,
  }) : _connector = connector ?? _secureConnector,
       // Public param name differs from the private field by design.
       // ignore: prefer_initializing_formals
       _fileServer = fileServer,
       _random = random ?? Random();

  final ChromecastDevice device;
  final CastConnector _connector;
  final Random _random;

  CastFileServer? _fileServer;

  /// LAN file server backing [playLocalTrack] (created lazily).
  CastFileServer get fileServer => _fileServer ??= CastFileServer();

  @override
  String get deviceName => device.name;

  @override
  Track? currentTrack;

  String? currentUrl;

  /// Whether a track has been loaded and not yet stopped.
  bool get isActive => currentTrack != null && currentUrl != null;

  late final String _senderId =
      'sender-${_random.nextInt(0xffffffff).toRadixString(16)}';

  CastTransport? _transport;
  StreamSubscription<List<int>>? _sub;
  Timer? _heartbeat;
  final CastFrameDecoder _decoder = CastFrameDecoder();
  final StreamController<CastMessage> _inbound =
      StreamController<CastMessage>.broadcast();

  String? _appTransportId;
  String? _appSessionId;
  Future<void>? _connecting;
  int _requestCounter = 0;

  int _nextRequestId() => ++_requestCounter;

  bool get _connected => _transport != null && _appTransportId != null;

  // -- connection lifecycle ---------------------------------------------------

  void _send(
    String destinationId,
    String namespace,
    Map<String, dynamic> payload,
  ) {
    final transport = _transport;
    if (transport == null) {
      throw const CastException('cast transport not open');
    }
    transport.add(
      frameCastMessage(
        CastMessage(
          sourceId: _senderId,
          destinationId: destinationId,
          namespace: namespace,
          payloadUtf8: jsonEncode(payload),
        ),
      ),
    );
  }

  /// First inbound message matching [test]/`namespace`, subscribing
  /// before the caller sends its request so no reply is missed.
  Future<CastMessage> _awaitMessage(
    bool Function(CastMessage message) test, {
    required Duration timeout,
    required String description,
  }) async {
    try {
      return await _inbound.stream.firstWhere(test).timeout(timeout);
    } on TimeoutException {
      throw CastException('timed out waiting for $description');
    }
  }

  bool _isReceiverStatus(CastMessage m) =>
      m.namespace == CastNamespaces.receiver &&
      m.jsonPayload()['type'] == 'RECEIVER_STATUS';

  List<dynamic> _applicationsOf(CastMessage message) =>
      _applicationsOfPayload(message.jsonPayload());

  List<dynamic> _applicationsOfPayload(Map<String, dynamic> payload) {
    final statusMap = payload['status'];
    if (statusMap is Map) {
      final apps = statusMap['applications'];
      if (apps is List) return apps;
    }
    return const [];
  }

  Map<String, dynamic>? _findMediaApp(List<dynamic> apps) {
    for (final app in apps) {
      if (app is Map &&
          app['appId'] == CastNamespaces.defaultMediaReceiverAppId &&
          app['transportId'] is String &&
          app['transportId'].toString().isNotEmpty) {
        return app.cast<String, dynamic>();
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> _receiverStatus() {
    final waiter = _awaitMessage(
      _isReceiverStatus,
      timeout: const Duration(seconds: 10),
      description: 'RECEIVER_STATUS',
    );
    _send(CastNamespaces.receiverId, CastNamespaces.receiver, {
      'type': 'GET_STATUS',
      'requestId': _nextRequestId(),
    });
    return waiter.then((m) => m.jsonPayload());
  }

  Future<void> _ensureConnected() async {
    if (_connected) return;
    final connecting = _connecting;
    if (connecting != null) return connecting;
    final future = _connect();
    _connecting = future;
    try {
      await future;
    } finally {
      if (identical(_connecting, future)) _connecting = null;
    }
  }

  Future<void> _connect() async {
    // Reuse an already-open transport (stop() tears down only the
    // app session; the socket/heartbeat stay usable).
    if (_transport == null) {
      _transport = await _connector(device.host, device.port);
      _sub = _transport!.stream.listen(
        (chunk) {
          List<CastMessage> messages;
          try {
            messages = _decoder.add(chunk);
          } catch (_) {
            return; // Drop undecodable garbage; heartbeat keeps us honest.
          }
          for (final message in messages) {
            _handleInbound(message);
          }
        },
        onError: (_) => _onTransportGone(),
        onDone: () => _onTransportGone(),
      );
      _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) {
        try {
          _send(CastNamespaces.receiverId, CastNamespaces.heartbeat, {
            'type': 'PING',
          });
          final appId = _appTransportId;
          if (appId != null) {
            _send(appId, CastNamespaces.heartbeat, {'type': 'PING'});
          }
        } catch (_) {
          // Gone; next play re-connects.
        }
      });
    }

    _send(CastNamespaces.receiverId, CastNamespaces.connection, {
      'type': 'CONNECT',
    });
    final status = await _receiverStatus();
    var app = _findMediaApp(_applicationsOfPayload(status));
    if (app == null) {
      final launched = _awaitMessage(
        (m) =>
            _isReceiverStatus(m) && _findMediaApp(_applicationsOf(m)) != null,
        timeout: const Duration(seconds: 10),
        description: 'media receiver launch',
      );
      _send(CastNamespaces.receiverId, CastNamespaces.receiver, {
        'type': 'LAUNCH',
        'appId': CastNamespaces.defaultMediaReceiverAppId,
        'requestId': _nextRequestId(),
      });
      final launchedMsg = await launched;
      app = _findMediaApp(_applicationsOf(launchedMsg));
    }
    if (app == null) {
      throw const CastException('media receiver app did not launch');
    }
    _appSessionId = app['sessionId'] as String?;
    _appTransportId = app['transportId'] as String;
    _send(_appTransportId!, CastNamespaces.connection, {'type': 'CONNECT'});
  }

  void _onTransportGone() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _transport = null;
    _appTransportId = null;
    _appSessionId = null;
    _connecting = null;
    if (!_inbound.isClosed) {
      // Broadcast listeners simply stop receiving; pending awaiters
      // time out with a CastException.
    }
  }

  void _handleInbound(CastMessage message) {
    final payload = message.jsonPayload();
    if (message.namespace == CastNamespaces.heartbeat) {
      if (payload['type'] == 'PING') {
        try {
          _send(message.sourceId, CastNamespaces.heartbeat, {'type': 'PONG'});
        } catch (_) {
          // Transport already gone.
        }
      }
      return;
    }
    if (!_inbound.isClosed) _inbound.add(message);
  }

  /// Waits for the MEDIA_STATUS acknowledging [requestId] (or a
  /// status whose media is [contentId]), subscribing before the
  /// caller sends the request.
  Future<Map<String, dynamic>> _awaitMediaAck(
    int requestId, {
    String? contentId,
    Duration timeout = const Duration(seconds: 8),
  }) {
    bool matches(CastMessage m) {
      if (m.namespace != CastNamespaces.media) return false;
      final payload = m.jsonPayload();
      if (payload['type'] != 'MEDIA_STATUS') return false;
      if (payload['requestId'] == requestId) return true;
      final status = payload['status'];
      if (contentId != null &&
          status is List &&
          status.isNotEmpty &&
          status.first is Map) {
        final media = (status.first as Map)['media'];
        if (media is Map && media['contentId'] == contentId) return true;
      }
      return false;
    }

    return _awaitMessage(
      matches,
      timeout: timeout,
      description: 'MEDIA_STATUS',
    ).then((m) {
      final status = m.jsonPayload()['status'];
      if (status is List && status.isNotEmpty && status.first is Map) {
        return (status.first as Map).cast<String, dynamic>();
      }
      return const <String, dynamic>{};
    });
  }

  // -- CastSession ------------------------------------------------------------

  @override
  Future<void> playTrack(
    String trackUrl,
    Track track, {
    Duration? startAt,
  }) async {
    await _ensureConnected();
    final requestId = _nextRequestId();
    final ack = _awaitMediaAck(requestId, contentId: trackUrl);
    final media = <String, dynamic>{
      'contentId': trackUrl,
      'streamType': 'BUFFERED',
      'contentType': chromecastContentTypeFor(trackUrl),
      'metadata': {
        'metadataType': 3, // music track
        'title': track.title,
        if (track.artist.isNotEmpty) 'artist': track.artist,
        if (track.album.isNotEmpty) 'albumName': track.album,
        if (track.art.startsWith('http'))
          'images': [
            {'url': track.art},
          ],
      },
    };
    if (track.ms > 0) media['duration'] = track.ms / 1000;
    _send(_appTransportId!, CastNamespaces.media, {
      'type': 'LOAD',
      'requestId': requestId,
      'media': media,
      'autoplay': true,
      'currentTime': (startAt?.inMilliseconds ?? 0) / 1000,
    });
    await ack;
    currentTrack = track;
    currentUrl = trackUrl;
  }

  @override
  Future<void> playLocalTrack(Track track, {Duration? startAt}) async {
    final url = await fileServer.urlForTrack(track);
    await playTrack(url.toString(), track, startAt: startAt);
  }

  Future<void> _mediaCommand(
    String type, [
    Map<String, dynamic> extra = const {},
  ]) async {
    await _ensureConnected();
    final requestId = _nextRequestId();
    final ack = _awaitMediaAck(requestId, timeout: const Duration(seconds: 5));
    _send(_appTransportId!, CastNamespaces.media, {
      'type': type,
      'requestId': requestId,
      ...extra,
    });
    await ack;
  }

  @override
  Future<void> pause() => _mediaCommand('PAUSE');

  @override
  Future<void> resume() => _mediaCommand('PLAY');

  @override
  Future<void> seek(Duration position) =>
      _mediaCommand('SEEK', {'currentTime': position.inMilliseconds / 1000});

  @override
  Future<CastPosition> getPosition() async {
    if (!_connected) {
      throw const CastException('not connected to a receiver');
    }
    final requestId = _nextRequestId();
    final ack = _awaitMediaAck(requestId, timeout: const Duration(seconds: 3));
    _send(_appTransportId!, CastNamespaces.media, {
      'type': 'GET_STATUS',
      'requestId': requestId,
    });
    final status = await ack;
    return _positionFromStatus(status);
  }

  CastPosition _positionFromStatus(Map<String, dynamic> status) {
    final currentTime = status['currentTime'];
    final media = status['media'];
    final duration = media is Map ? media['duration'] : null;
    Duration toDuration(Object? value) => value is num
        ? Duration(milliseconds: (value * 1000).round())
        : Duration.zero;
    final state = '${status['playerState'] ?? 'unknown'}'.toLowerCase();
    return (
      position: toDuration(currentTime),
      duration: toDuration(duration),
      state: state,
    );
  }

  @override
  Future<void> stop() async {
    final transportId = _appTransportId;
    final sessionId = _appSessionId;
    if (_transport != null && transportId != null) {
      try {
        final requestId = _nextRequestId();
        final ack = _awaitMediaAck(
          requestId,
          timeout: const Duration(seconds: 2),
        );
        _send(transportId, CastNamespaces.media, {
          'type': 'STOP',
          'requestId': requestId,
        });
        await ack;
      } catch (_) {
        // Best effort: receiver-app STOP below is the real teardown.
      }
      try {
        _send(CastNamespaces.receiverId, CastNamespaces.receiver, {
          'type': 'STOP',
          'sessionId': ?sessionId,
        });
      } catch (_) {
        // Already gone.
      }
    }
    currentTrack = null;
    currentUrl = null;
    _appTransportId = null;
    _appSessionId = null;
  }

  @override
  Future<void> close() async {
    _heartbeat?.cancel();
    _heartbeat = null;
    await _sub?.cancel();
    _sub = null;
    try {
      await _transport?.close();
    } catch (_) {
      // Already closed.
    }
    _transport = null;
    _appTransportId = null;
    _appSessionId = null;
    if (!_inbound.isClosed) await _inbound.close();
    await _fileServer?.close();
    _fileServer = null;
  }
}
