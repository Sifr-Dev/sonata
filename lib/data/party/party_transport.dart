/// LAN party transport: UDP broadcast discovery, HTTP `/info`, and a
/// WebSocket room server/client speaking the [PartyMsg] protocol.
///
/// The transport is deliberately thin: it assigns member numbers,
/// forwards commands to [PartyHost], and fans host events out to
/// connected members. All authority/validation lives in the host
/// engine; a malformed frame is dropped rather than crashing a room.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../domain/party.dart';
import 'party_host.dart';

/// A room advertised on the LAN (or passed manually).
class PartyRoomInfo {
  const PartyRoomInfo({
    required this.roomName,
    required this.hostName,
    required this.address,
    required this.port,
    required this.members,
    this.epoch = 0,
    this.rev = 0,
    this.version = kPartyVersion,
  });

  final String roomName;
  final String hostName;
  final String address;
  final int port;
  final int members;
  final int epoch;
  final int rev;
  final int version;

  Map<String, Object?> toJson() => {
    'v': version,
    'room': roomName,
    'host': hostName,
    'address': address,
    'port': port,
    'members': members,
    'epoch': epoch,
    'rev': rev,
  };

  static PartyRoomInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final room = raw['room'];
    final host = raw['host'];
    final port = raw['port'];
    if (room is! String || host is! String || port is! int) return null;
    if (port <= 0 || port > 65535) return null;
    final address = raw['address'] is String ? raw['address'] as String : '';
    final members = raw['members'];
    return PartyRoomInfo(
      roomName: room,
      hostName: host,
      address: address,
      port: port,
      members: members is int ? members : 0,
      epoch: raw['epoch'] is int ? raw['epoch'] as int : 0,
      rev: raw['rev'] is int ? raw['rev'] as int : 0,
      version: raw['v'] is int ? raw['v'] as int : kPartyVersion,
    );
  }

  String get label => '$roomName · $hostName ($members)';
}

/// Parses a host/port address entered by hand. Accepts `host`,
/// `host:port`, `[ipv6]:port` and `ws://host:port`; returns null when
/// empty or the port is invalid. Missing port defaults to
/// [kPartyDefaultPort].
({String host, int port})? parsePartyAddress(
  String raw, {
  int defaultPort = kPartyDefaultPort,
}) {
  var text = raw.trim();
  if (text.isEmpty) return null;
  if (text.startsWith('ws://')) text = text.substring(5);
  if (text.startsWith('http://')) text = text.substring(7);
  text = text.split('/').first;
  String host;
  String? portPart;
  if (text.startsWith('[')) {
    final end = text.indexOf(']');
    if (end < 0) return null;
    host = text.substring(1, end);
    final rest = text.substring(end + 1);
    if (rest.startsWith(':')) portPart = rest.substring(1);
  } else if (text.split(':').length == 2) {
    final parts = text.split(':');
    host = parts[0];
    portPart = parts[1];
  } else {
    host = text;
  }
  host = host.trim();
  if (host.isEmpty) return null;
  var port = defaultPort;
  if (portPart != null && portPart.isNotEmpty) {
    final parsed = int.tryParse(portPart);
    if (parsed == null || parsed <= 0 || parsed > 65535) return null;
    port = parsed;
  }
  return (host: host, port: port);
}

/// Best-effort LAN IPv4 address of this device for display/invites;
/// falls back to loopback when offline or unavailable.
Future<String> detectLanAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final addresses = <String>[
      for (final iface in interfaces)
        for (final addr in iface.addresses) addr.address,
    ];
    bool isPrivate(String a) {
      if (a.startsWith('192.168.') || a.startsWith('10.')) return true;
      if (a.startsWith('172.')) {
        final parts = a.split('.');
        final second = parts.length > 1 ? int.tryParse(parts[1]) : null;
        if (second != null && second >= 16 && second <= 31) return true;
      }
      return false;
    }

    for (final a in addresses) {
      if (isPrivate(a)) return a;
    }
    if (addresses.isNotEmpty) return addresses.first;
  } catch (_) {
    // No network interfaces available.
  }
  return '127.0.0.1';
}

/// Broadcasts a discovery probe and collects replies until [timeout].
Future<List<PartyRoomInfo>> discoverPartyRooms({
  Duration timeout = const Duration(milliseconds: 1400),
  int discoveryPort = kPartyDiscoveryPort,
  InternetAddress? target,
}) async {
  final results = <String, PartyRoomInfo>{};
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final probe = utf8.encode(kPartyDiscoverProbe);
    final targetAddr = target ?? InternetAddress('255.255.255.255');
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? d;
      while ((d = socket!.receive()) != null) {
        final text = utf8.decode(d!.data, allowMalformed: true);
        if (!text.startsWith(kPartyDiscoverReply)) continue;
        final info = _decodeRoomInfo(
          text.substring(kPartyDiscoverReply.length),
          fallbackAddress: d.address.address,
        );
        if (info != null) results['${info.address}:${info.port}'] = info;
      }
    }, onError: (_) {});
    void sendProbe() {
      try {
        socket!.send(probe, targetAddr, discoveryPort);
      } catch (_) {}
    }

    sendProbe();
    final resend = Timer.periodic(
      const Duration(milliseconds: 350),
      (_) => sendProbe(),
    );
    await Future<void>.delayed(timeout);
    resend.cancel();
    socket.close();
    socket = null;
  } catch (_) {
    try {
      socket?.close();
    } catch (_) {}
  }
  return results.values.toList();
}

PartyRoomInfo? _decodeRoomInfo(String jsonText, {String? fallbackAddress}) {
  try {
    final info = PartyRoomInfo.fromJson(jsonDecode(jsonText));
    if (info == null) return null;
    if (info.address.isEmpty && fallbackAddress != null) {
      return PartyRoomInfo(
        roomName: info.roomName,
        hostName: info.hostName,
        address: fallbackAddress,
        port: info.port,
        members: info.members,
        epoch: info.epoch,
        rev: info.rev,
        version: info.version,
      );
    }
    return info;
  } catch (_) {
    return null;
  }
}

/// Answers LAN discovery probes for a hosted room.
class PartyDiscoveryResponder {
  PartyDiscoveryResponder({
    required this.info,
    this.port = kPartyDiscoveryPort,
  });

  final PartyRoomInfo Function() info;
  final int port;
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _sub;

  Future<bool> start() async {
    if (port <= 0) return false;
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
      );
      socket.broadcastEnabled = true;
      _socket = socket;
      _sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? d;
        while ((d = socket.receive()) != null) {
          final text = utf8.decode(d!.data, allowMalformed: true).trim();
          if (text != kPartyDiscoverProbe) continue;
          final payload = PartyRoomInfo(
            roomName: info().roomName,
            hostName: info().hostName,
            address: info().address,
            port: info().port,
            members: info().members,
            epoch: info().epoch,
            rev: info().rev,
          );
          final bytes = utf8.encode(
            '$kPartyDiscoverReply${jsonEncode(payload.toJson())}',
          );
          try {
            socket.send(bytes, d.address, d.port);
          } catch (_) {}
        }
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  void close() {
    _sub?.cancel();
    _sub = null;
    try {
      _socket?.close();
    } catch (_) {}
    _socket = null;
  }
}

/// LAN WebSocket room server implementing [PartyHostDelegate].
class PartyServer implements PartyHostDelegate {
  PartyServer({
    required this.port,
    required this.createHost,
    this.discoveryPort = kPartyDiscoveryPort,
    this.lanAddress = '127.0.0.1',
  });

  /// Requested TCP port (0 lets the OS pick a test port).
  final int port;
  final PartyHost Function(PartyHostDelegate delegate) createHost;
  final int discoveryPort;

  /// Address advertised in discovery/`/info` responses.
  String lanAddress;

  HttpServer? _http;
  PartyDiscoveryResponder? _responder;
  PartyHost? host;
  final Map<int, WebSocket> _sockets = {};
  int _nextN = 2;
  bool _stopped = false;

  int get boundPort => _http?.port ?? 0;
  bool get running => _http != null && !_stopped;

  PartyRoomInfo get roomInfo {
    final h = host;
    return PartyRoomInfo(
      roomName: h?.state.roomName ?? '',
      hostName: h?.state.members[1]?.name ?? 'Host',
      address: lanAddress,
      port: boundPort,
      members: h?.state.members.length ?? 1,
      epoch: h?.state.epoch ?? 0,
      rev: h?.state.rev ?? 0,
    );
  }

  Future<void> start() async {
    _stopped = false;
    _http = await HttpServer.bind(InternetAddress.anyIPv4, port);
    host = createHost(this);
    _http!.listen(_handleRequest);
    if (discoveryPort > 0) {
      _responder = PartyDiscoveryResponder(
        info: () => roomInfo,
        port: discoveryPort,
      );
      await _responder!.start();
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      if (req.uri.path == '/info') {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(roomInfo.toJson()));
        await req.response.close();
        return;
      }
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        _handleSocket(ws);
        return;
      }
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  void _handleSocket(WebSocket ws) {
    int? memberN;
    ws.listen(
      (data) {
        if (data is! String) return;
        PartyMsg msg;
        try {
          msg = PartyMsg.decodeString(data);
        } catch (_) {
          return;
        }
        if (memberN == null) {
          if (msg.type != PartyMsgType.hello) return;
          final version = msg.data['v'];
          if (version != '$kPartyVersion') {
            try {
              ws.add(
                PartyMsg.denied(
                  PartyMsgType.hello,
                  PartyDenyReason.invalid,
                ).toWire(),
              );
              ws.close();
            } catch (_) {}
            return;
          }
          final n = _nextN++;
          memberN = n;
          _sockets[n] = ws;
          final rawName = msg.data['n'];
          final name = rawName is String ? rawName : 'Guest';
          final listening = msg.data['l'] == true;
          host?.join(n, name, listening);
          return;
        }
        if (msg.type.isCommand) {
          host?.onCommand(memberN!, msg);
        }
      },
      onDone: () {
        final n = memberN;
        if (n == null) return;
        if (_sockets.remove(n) != null) {
          host?.onMemberLeft(n);
        }
      },
      onError: (_) {
        final n = memberN;
        if (n == null) return;
        if (_sockets.remove(n) != null) {
          host?.onMemberLeft(n);
        }
      },
      cancelOnError: false,
    );
  }

  @override
  int nowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  void broadcast(PartyMsg event) {
    final text = event.toWire();
    for (final ws in _sockets.values.toList()) {
      try {
        ws.add(text);
      } catch (_) {}
    }
  }

  @override
  void sendTo(int n, PartyMsg event) {
    final ws = _sockets[n];
    if (ws == null) return;
    try {
      ws.add(event.toWire());
    } catch (_) {}
  }

  @override
  void kickMember(int n) {
    final ws = _sockets.remove(n);
    if (ws == null) return;
    try {
      ws.close(4001, 'kicked');
    } catch (_) {}
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    for (final ws in _sockets.values.toList()) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _sockets.clear();
    _responder?.close();
    _responder = null;
    host?.dispose();
    host = null;
    try {
      await _http?.close(force: true);
    } catch (_) {}
    _http = null;
  }
}

/// Connects to a hosted party as a guest.
class PartyClient {
  PartyClient({required this.onMessage, required this.onClosed});

  final void Function(PartyMsg msg) onMessage;
  final void Function(String reason) onClosed;

  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  bool _closed = false;

  bool get connected => _ws != null && !_closed;

  Future<void> connect({
    required String host,
    required int port,
    required String name,
    required bool listening,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final uri = Uri(scheme: 'ws', host: host, port: port, path: '/party');
    final ws = await WebSocket.connect(uri.toString()).timeout(timeout);
    _ws = ws;
    ws.add(
      PartyMsg.hello(
        name: name,
        listening: listening,
        version: '$kPartyVersion',
      ).toWire(),
    );
    _sub = ws.listen(
      (data) {
        if (data is! String) return;
        try {
          final msg = PartyMsg.decodeString(data);
          if (msg.type == PartyMsgType.denied &&
              msg.data['c'] == PartyMsgType.hello.name) {
            _closed = true;
            onClosed('version');
            return;
          }
          onMessage(msg);
        } catch (_) {
          // Ignore malformed frames rather than dropping the room.
        }
      },
      onDone: () {
        if (!_closed) {
          _closed = true;
          _ws = null;
          onClosed('closed');
        }
      },
      onError: (_) {
        if (!_closed) {
          _closed = true;
          _ws = null;
          onClosed('error');
        }
      },
      cancelOnError: false,
    );
  }

  void send(PartyMsg cmd) {
    if (!cmd.type.isCommand || cmd.type == PartyMsgType.hello) return;
    final ws = _ws;
    if (ws == null) return;
    try {
      ws.add(cmd.toWire());
    } catch (_) {}
  }

  Future<void> close() async {
    if (_closed && _ws == null) return;
    _closed = true;
    try {
      await _sub?.cancel();
    } catch (_) {}
    _sub = null;
    final ws = _ws;
    _ws = null;
    try {
      await ws?.close();
    } catch (_) {}
  }
}
