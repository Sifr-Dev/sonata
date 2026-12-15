/// CASTV2 wire codec: minimal hand-rolled protobuf + length-prefix
/// framing for `CastMessage` (the protocol Chromecast receivers
/// speak on TCP port 8009, TLS-wrapped).
///
/// Wire format (clean-room from the public protocol shape):
/// each frame is a 4-byte big-endian length followed by a protobuf
/// message:
///   field 1: protocol_version (enum, CASTV2 = 0)
///   field 2: source_id (string)
///   field 3: destination_id (string)
///   field 4: namespace (string)
///   field 5: payload_type (enum: STRING = 0, BINARY = 1)
///   field 6: payload_utf8 (string, when STRING)
///   field 7: payload_binary (bytes, when BINARY)
///
/// Only the subset of protobuf this message needs is implemented:
/// varint (wire 0) and length-delimited (wire 2) encoding, tolerant
/// decoding that skips unknown fields of any wire type.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Well-known CASTV2 namespaces.
abstract final class CastNamespaces {
  static const String connection = 'urn:x-cast:com.google.cast.tp.connection';
  static const String heartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
  static const String receiver = 'urn:x-cast:com.google.cast.receiver';
  static const String media = 'urn:x-cast:com.google.cast.media';

  /// Destination id of the platform receiver itself.
  static const String receiverId = 'receiver-0';

  /// App id of the Default Media Receiver (plays arbitrary URLs).
  static const String defaultMediaReceiverAppId = 'CC1AD845';
}

/// One decoded/encodable CASTV2 message.
class CastMessage {
  const CastMessage({
    required this.sourceId,
    required this.destinationId,
    required this.namespace,
    this.payloadUtf8,
    this.payloadBinary,
  });

  final String sourceId;
  final String destinationId;
  final String namespace;

  /// JSON payload (payload_type STRING), when present.
  final String? payloadUtf8;

  /// Binary payload (payload_type BINARY), when present.
  final Uint8List? payloadBinary;

  /// Payload parsed as JSON object ({} when absent/not an object).
  Map<String, dynamic> jsonPayload() {
    final raw = payloadUtf8;
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }

  @override
  String toString() =>
      'CastMessage($sourceId -> $destinationId [$namespace] '
      '${payloadUtf8 ?? '<binary ${payloadBinary?.length ?? 0}B>'})';
}

/// Encodes [message] to its protobuf bytes (no framing prefix).
Uint8List encodeCastMessage(CastMessage message) {
  final out = BytesBuilder();
  void tag(int field, int wire) => out.add(_encodeVarint((field << 3) | wire));
  void varintField(int field, int value) {
    tag(field, 0);
    out.add(_encodeVarint(value));
  }

  void bytesField(int field, List<int> bytes) {
    tag(field, 2);
    out.add(_encodeVarint(bytes.length));
    out.add(bytes);
  }

  varintField(1, 0); // protocol_version = CASTV2
  bytesField(2, utf8.encode(message.sourceId));
  bytesField(3, utf8.encode(message.destinationId));
  bytesField(4, utf8.encode(message.namespace));
  final binary = message.payloadBinary;
  if (binary != null) {
    varintField(5, 1); // payload_type = BINARY
    bytesField(7, binary);
  } else {
    varintField(5, 0); // payload_type = STRING
    bytesField(6, utf8.encode(message.payloadUtf8 ?? ''));
  }
  return out.toBytes();
}

/// Decodes one protobuf [CastMessage] from [bytes]. Tolerates
/// unknown fields and fields in any order; throws [FormatException]
/// on truncated/malformed input.
CastMessage decodeCastMessage(List<int> bytes) {
  String? sourceId;
  String? destinationId;
  String? namespace;
  String? payloadUtf8;
  Uint8List? payloadBinary;
  final reader = _PbReader(Uint8List.fromList(bytes));
  while (!reader.atEnd) {
    final tag = reader.readVarint();
    final field = tag >> 3;
    final wire = tag & 0x7;
    switch (wire) {
      case 0:
        reader.readVarint();
        break;
      case 1:
        reader.skip(8);
        break;
      case 5:
        reader.skip(4);
        break;
      case 2:
        final data = reader.readBytes();
        switch (field) {
          case 2:
            sourceId = utf8.decode(data);
          case 3:
            destinationId = utf8.decode(data);
          case 4:
            namespace = utf8.decode(data);
          case 6:
            payloadUtf8 = utf8.decode(data);
          case 7:
            payloadBinary = data;
        }
        break;
      default:
        throw FormatException('unsupported protobuf wire type $wire');
    }
  }
  return CastMessage(
    sourceId: sourceId ?? '',
    destinationId: destinationId ?? '',
    namespace: namespace ?? '',
    payloadUtf8: payloadUtf8,
    payloadBinary: payloadBinary,
  );
}

/// Encodes [message] with the 4-byte big-endian framing prefix.
Uint8List frameCastMessage(CastMessage message) {
  final body = encodeCastMessage(message);
  final out = Uint8List(body.length + 4);
  ByteData.sublistView(out).setUint32(0, body.length);
  out.setRange(4, out.length, body);
  return out;
}

/// Streaming frame decoder: feed arbitrary TCP chunks via [add],
/// complete frames come back as decoded messages. Partial trailing
/// data is buffered across calls.
class CastFrameDecoder {
  final List<int> _buffer = [];

  List<CastMessage> add(List<int> chunk) {
    _buffer.addAll(chunk);
    final messages = <CastMessage>[];
    while (_buffer.length >= 4) {
      final length =
          (_buffer[0] << 24) |
          (_buffer[1] << 16) |
          (_buffer[2] << 8) |
          _buffer[3];
      if (_buffer.length < 4 + length) break;
      final body = _buffer.sublist(4, 4 + length);
      _buffer.removeRange(0, 4 + length);
      messages.add(decodeCastMessage(body));
    }
    return messages;
  }
}

Uint8List _encodeVarint(int value) {
  final out = <int>[];
  var v = value;
  do {
    var byte = v & 0x7f;
    v >>= 7;
    if (v != 0) byte |= 0x80;
    out.add(byte);
  } while (v != 0);
  return Uint8List.fromList(out);
}

class _PbReader {
  _PbReader(this._bytes);

  final Uint8List _bytes;
  int _pos = 0;

  bool get atEnd => _pos >= _bytes.length;

  int readVarint() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (_pos >= _bytes.length) {
        throw const FormatException('truncated protobuf varint');
      }
      final byte = _bytes[_pos++];
      result |= (byte & 0x7f) << shift;
      if ((byte & 0x80) == 0) return result;
      shift += 7;
      if (shift > 63) {
        throw const FormatException('protobuf varint too long');
      }
    }
  }

  Uint8List readBytes() {
    final length = readVarint();
    if (_pos + length > _bytes.length) {
      throw const FormatException('truncated protobuf field');
    }
    final out = Uint8List.sublistView(_bytes, _pos, _pos + length);
    _pos += length;
    return out;
  }

  void skip(int count) {
    if (_pos + count > _bytes.length) {
      throw const FormatException('truncated protobuf field');
    }
    _pos += count;
  }
}
