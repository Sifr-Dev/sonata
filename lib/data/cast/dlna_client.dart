/// DLNA (UPnP AVTransport) casting, v1 — pure Dart, `dart:io` only.
///
/// Discovery is SSDP: an M-SEARCH pass for
/// `urn:schemas-upnp-org:device:MediaRenderer:1` to
/// 239.255.255.250:1900, with an `ssdp:all` fallback pass (filtered
/// to actual MediaRenderers by description) when the targeted pass
/// finds nothing. Unicast responses are collected on the bound
/// ephemeral UDP socket, then each unique LOCATION's description XML
/// is fetched and parsed with minimal regex extraction (no XML
/// package).
///
/// Multicast delivery: discovery holds the native
/// `WifiManager.MulticastLock` (via `sonata/multicast`, see
/// `multicast_lock.dart`) and joins the SSDP group
/// 239.255.255.250, so both unicast M-SEARCH replies and multicast
/// NOTIFY advertisements (`ssdp:alive`, withdrawn on `byebye`)
/// reach the collection socket. APs with client isolation or
/// IGMP snooping misconfiguration can still block delivery.
///
/// Casting of device (local file) tracks serves the file from a
/// local LAN HTTP server ([CastFileServer], Range-capable) — see
/// [DlnaCastSession.playLocalTrack]. `content://`-only tracks with
/// no backing file path cannot be served and are rejected.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../domain/track.dart';
import 'cast_file_server.dart';
import 'cast_session.dart';
import 'multicast_lock.dart';

export 'cast_file_server.dart'
    show CastFileServer, castContentTypeFor, parseHttpRange;

/// The UPnP AVTransport service type used for every SOAP action.
const String kAvTransportServiceType =
    'urn:schemas-upnp-org:service:AVTransport:1';

/// SSDP search target for DLNA media renderers.
const String kMediaRendererDeviceType =
    'urn:schemas-upnp-org:device:MediaRenderer:1';

/// Injectable raw HTTP POST: given a URL, headers and an optional body,
/// returns the response body. Tests inject a recording fake; the
/// default implementation uses a one-shot [HttpClient].
typedef DlnaHttpPost = Future<String> Function(
  Uri url, {
  Map<String, String>? headers,
  String? body,
});

/// Injectable raw HTTP GET returning the response body (used for
/// device description XML fetches).
typedef DlnaHttpGet = Future<String> Function(
  Uri url, {
  Map<String, String>? headers,
});

/// A SOAP/transport failure reported by a renderer (or the transport
/// layer), carrying the faultstring/errorDescription when present.
class DlnaException implements Exception {
  const DlnaException(this.message, {this.code});

  final String message;

  /// UPnP error code (`<errorCode>`), when the fault carried one.
  final String? code;

  /// The SOAP faultstring text (same as [message] for readability at
  /// call sites that think in SOAP terms).
  String get faultstring => message;

  @override
  String toString() => code == null
      ? 'DlnaException: $message'
      : 'DlnaException($code): $message';
}

/// A discovered DLNA media renderer.
class DlnaDevice {
  const DlnaDevice({
    required this.name,
    required this.location,
    required this.deviceType,
    this.controlUrl,
    this.eventSubUrl,
  });

  /// Friendly name from the description XML (host-derived fallback
  /// when the description could not be fetched).
  final String name;

  /// Description document URL from the SSDP LOCATION header.
  final Uri location;

  /// Device type (SSDP ST / description `<deviceType>`).
  final String deviceType;

  /// Absolute AVTransport control URL, resolved from the description
  /// XML's `controlURL` (+ `URLBase`). Null when unknown — SOAP calls
  /// then fail with a [DlnaException].
  final Uri? controlUrl;

  /// Absolute AVTransport event subscription URL, when advertised.
  final Uri? eventSubUrl;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DlnaDevice &&
          other.name == name &&
          other.location == location &&
          other.deviceType == deviceType &&
          other.controlUrl == controlUrl &&
          other.eventSubUrl == eventSubUrl;

  @override
  int get hashCode =>
      Object.hash(name, location, deviceType, controlUrl, eventSubUrl);

  @override
  String toString() => 'DlnaDevice($name, $location, control: $controlUrl)';
}

/// Escapes the five predefined XML entities in [text] (element text
/// and attribute safe).
String escapeXml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// Decodes the predefined XML entities (plus `&#39;`) in [text].
String _unescapeXml(String text) => text
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

/// Parses an SSDP/HTTP header block into a map with lower-cased keys.
/// The status line (`HTTP/1.1 200 OK`) is skipped; malformed lines
/// are ignored. Values are trimmed.
Map<String, String> parseSsdpHeaders(String message) {
  final headers = <String, String>{};
  for (final rawLine in message.split(RegExp(r'\r\n|\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('HTTP/')) continue;
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    final key = line.substring(0, colon).trim().toLowerCase();
    final value = line.substring(colon + 1).trim();
    if (key.isNotEmpty) headers[key] = value;
  }
  return headers;
}

/// Parsed SSDP response datagram.
typedef SsdpResponse = ({
  String? location,
  String? st,
  String? usn,
  Map<String, String> headers,
});

/// Parses one SSDP datagram into location/ST/USN + all headers.
SsdpResponse parseSsdpResponse(String message) {
  final headers = parseSsdpHeaders(message);
  return (
    location: headers['location'],
    st: headers['st'],
    usn: headers['usn'],
    headers: headers,
  );
}

/// Classifies one SSDP datagram for discovery collection:
/// an M-SEARCH response (ST header) or a NOTIFY advertisement
/// (NT/NTS headers). [goodbye] marks an `ssdp:byebye`
/// withdrawal of [location]; otherwise [location] is the
/// advertised description URL to track (null when the datagram
/// carries none or names a non-renderer type on a targeted pass).
({Uri? location, bool goodbye}) ssdpAdvertisement(
  SsdpResponse parsed, {
  required bool acceptAnySt,
}) {
  final nts = (parsed.headers['nts'] ?? '').trim().toLowerCase();
  final locationText = (parsed.location ?? '').trim();
  final uri = locationText.isEmpty ? null : Uri.tryParse(locationText);
  if (uri == null) return (location: null, goodbye: false);
  if (nts.contains('byebye')) return (location: uri, goodbye: true);
  // Targeted passes match on ST; NOTIFY advertisements carry NT.
  final type = (parsed.st ?? '').trim().isNotEmpty
      ? parsed.st!.trim()
      : (parsed.headers['nt'] ?? '').trim();
  if (!acceptAnySt && type.isNotEmpty && !type.contains('MediaRenderer')) {
    return (location: null, goodbye: false);
  }
  return (location: uri, goodbye: false);
}

String? _tagText(String xml, String tag) {
  final match = RegExp(
    '<(?:[A-Za-z0-9_-]+:)?$tag(?:\\s[^>]*)?>([^<]*)</(?:[A-Za-z0-9_-]+:)?$tag\\s*>',
    caseSensitive: false,
  ).firstMatch(xml);
  return match?.group(1)?.trim();
}

Uri? _resolveAgainst(Uri base, String? ref) {
  final trimmed = ref?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  return base.resolve(trimmed);
}

/// Extracts the fields v1 needs from a UPnP device description
/// document with minimal regex parsing (no XML package): the first
/// `friendlyName`/`deviceType`, and the AVTransport service's
/// `controlURL`/`eventSubURL`, resolved against `<URLBase>` when
/// present, otherwise against [location].
({String? friendlyName, String? deviceType, Uri? controlUrl, Uri? eventSubUrl})
parseDlnaDescription(String xml, Uri location) {
  final base = _resolveAgainst(location, _tagText(xml, 'URLBase')) ?? location;

  String? control;
  String? eventSub;
  // Prefix-tolerant: some renderers namespace UPnP elements.
  final serviceBlocks = RegExp(
    r'<(?:[A-Za-z0-9_-]+:)?service(?:\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_-]+:)?service\s*>',
    caseSensitive: false,
    dotAll: true,
  ).allMatches(xml);
  for (final block in serviceBlocks) {
    final body = block.group(1) ?? '';
    if (!body.toLowerCase().contains('avtransport')) continue;
    control = _tagText(body, 'controlURL');
    eventSub = _tagText(body, 'eventSubURL');
    break;
  }
  // Fallback: a bare controlURL outside any AVTransport service block.
  control ??= _tagText(xml, 'controlURL');
  eventSub ??= _tagText(xml, 'eventSubURL');
  // Real-world docs entity-escape URLs (&amp; in query strings).
  if (control != null) control = _unescapeXml(control);
  if (eventSub != null) eventSub = _unescapeXml(eventSub);

  final friendly = _tagText(xml, 'friendlyName');
  return (
    friendlyName: friendly == null ? null : _unescapeXml(friendly),
    deviceType: _tagText(xml, 'deviceType'),
    controlUrl: _resolveAgainst(base, control),
    eventSubUrl: _resolveAgainst(base, eventSub),
  );
}

/// Formats [duration] as UPnP `H:MM:SS` (hours unpadded).
String formatDlnaDuration(Duration duration) {
  final clamped = duration.isNegative ? Duration.zero : duration;
  final h = clamped.inHours;
  final m = clamped.inMinutes % 60;
  final s = clamped.inSeconds % 60;
  String pad(int n) => n.toString().padLeft(2, '0');
  return '$h:${pad(m)}:${pad(s)}';
}

/// Parses a UPnP `H:MM:SS` duration (fractional seconds tolerated).
/// Unknown markers (`NOT_IMPLEMENTED`, empty, malformed) → zero.
Duration parseDlnaDuration(String? text) {
  final trimmed = text?.trim() ?? '';
  if (trimmed.isEmpty || trimmed.toUpperCase() == 'NOT_IMPLEMENTED') {
    return Duration.zero;
  }
  final parts = trimmed.split(':');
  if (parts.length != 3) return Duration.zero;
  final hours = int.tryParse(parts[0].trim());
  final minutes = int.tryParse(parts[1].trim());
  final seconds = double.tryParse(parts[2].trim());
  if (hours == null || minutes == null || seconds == null) {
    return Duration.zero;
  }
  return Duration(
    hours: hours,
    minutes: minutes,
    milliseconds: (seconds * 1000).round(),
  );
}

/// DIDL-Lite metadata for [track] describing [trackUrl] (defaults to
/// the track's own http(s) URL / [Track.uri]).
///
/// v1 always advertises `audio/*` in the res `protocolInfo` — even
/// for video-ish tracks — and a `0:00:00`/track-derived duration
/// attribute when [Track.ms] is known. Pure and testable.
String didLMetadata(Track track, {String? trackUrl}) {
  final url =
      trackUrl ??
      (track.url.trim().isNotEmpty ? track.url.trim() : track.uri.toString());
  final title = track.title.isNotEmpty ? track.title : track.id;
  final buffer = StringBuffer()
    ..write(
      '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">',
    )
    ..write('<item id="${escapeXml(track.id)}" parentID="-1" restricted="1">')
    ..write('<dc:title>${escapeXml(title)}</dc:title>');
  if (track.artist.isNotEmpty) {
    buffer.write('<upnp:artist>${escapeXml(track.artist)}</upnp:artist>');
  }
  if (track.album.isNotEmpty) {
    buffer.write('<upnp:album>${escapeXml(track.album)}</upnp:album>');
  }
  buffer.write('<upnp:class>object.item.audioItem.musicTrack</upnp:class>');
  final durationAttr = track.ms > 0
      ? ' duration="${formatDlnaDuration(Duration(milliseconds: track.ms))}"'
      : '';
  buffer.write(
    '<res protocolInfo="http-get:*:audio/*:*"$durationAttr>'
    '${escapeXml(url)}</res>',
  );
  buffer.write('</item></DIDL-Lite>');
  return buffer.toString();
}

/// Alias matching the all-lowercase spelling.
String didlMetadata(Track track, {String? trackUrl}) =>
    didLMetadata(track, trackUrl: trackUrl);

/// The LAN-castable http(s) URL for [track], or null when v1 cannot
/// cast it (device/local tracks, or a YouTube track with no
/// [youtubeResolver] / no resolved stream).
///
/// YouTube tracks resolve through [youtubeResolver] (typically
/// `YoutubeClient.resolveAudio`); server/Jellyfin/radio/archive
/// tracks use their baked-in http(s) URL.
Future<String?> resolveCastUrl(
  Track track, {
  Future<String?> Function(String videoId)? youtubeResolver,
}) async {
  switch (track.source) {
    case TrackSource.device:
      // Local file / content:// — unreachable from a LAN renderer
      // until the local-HTTP-serving wave lands.
      return null;
    case TrackSource.youtube:
      if (youtubeResolver == null) return null;
      var videoId = track.id.startsWith('youtube:')
          ? track.id.substring('youtube:'.length)
          : '';
      if (videoId.isEmpty) {
        videoId = track.uri.queryParameters['v'] ?? '';
      }
      if (videoId.isEmpty) return null;
      final resolved = await youtubeResolver(videoId);
      final trimmed = resolved?.trim() ?? '';
      return trimmed.isEmpty ? null : trimmed;
    case TrackSource.server:
    case TrackSource.radio:
    case TrackSource.archive:
      final candidate = track.url.trim().isNotEmpty
          ? track.url.trim()
          : track.uri.toString();
      final uri = Uri.tryParse(candidate);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        return null;
      }
      return candidate;
  }
}

/// SOAP envelope for AVTransport [action] with [argumentsXml] as the
/// action element's inner XML (already-escaped where needed).
String soapEnvelopeFor(String action, String argumentsXml) =>
    '<?xml version="1.0" encoding="utf-8"?>'
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
    's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
    '<s:Body>'
    '<u:$action xmlns:u="$kAvTransportServiceType">'
    '$argumentsXml'
    '</u:$action>'
    '</s:Body></s:Envelope>';

class _SoapFault {
  const _SoapFault(this.message, this.code);
  final String message;
  final String? code;
}

_SoapFault? _soapFaultIn(String body) {
  final faultString = _tagText(body, 'faultstring');
  final description = _tagText(body, 'errorDescription');
  if (faultString == null && description == null) return null;
  return _SoapFault(
    _unescapeXml(description ?? faultString ?? 'SOAP fault'),
    _tagText(body, 'errorCode'),
  );
}

Future<String> _defaultPost(
  Uri url, {
  Map<String, String>? headers,
  String? body,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.postUrl(url);
    headers?.forEach((name, value) => request.headers.set(name, value));
    if (body != null && body.isNotEmpty) {
      request.contentLength = utf8.encode(body).length;
      request.write(body);
    }
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final fault = _soapFaultIn(text);
      throw DlnaException(
        fault?.message ?? 'HTTP ${response.statusCode} from $url',
        code: fault?.code,
      );
    }
    return text;
  } finally {
    client.close(force: true);
  }
}

Future<String> _defaultGet(Uri url, {Map<String, String>? headers}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(url);
    headers?.forEach((name, value) => request.headers.set(name, value));
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DlnaException('HTTP ${response.statusCode} from $url');
    }
    return text;
  } finally {
    client.close(force: true);
  }
}

/// SSDP discovery + AVTransport SOAP client.
///
/// [post] is injectable for tests (a recording fake asserts the
/// SOAPAction header and envelope body without any network).
class DlnaClient {
  DlnaClient({DlnaHttpPost? post, DlnaHttpGet? get})
    : post = post ?? _defaultPost,
      get = get ?? _defaultGet;

  final DlnaHttpPost post;
  final DlnaHttpGet get;

  /// One SSDP M-SEARCH pass for [st]: holds the multicast lock,
  /// binds an ephemeral socket, joins the SSDP group, sends the
  /// search, and collects unicast replies + NOTIFY advertisements
  /// for [window]. When [acceptAnySt] is false, datagrams whose
  /// ST/NT does not contain "MediaRenderer" are dropped (targeted
  /// pass); when true, any type is accepted (ssdp:all fallback —
  /// filtered later by description).
  Future<Map<String, ({Uri location, String st})>> _ssdpCollect(
    String st,
    Duration window, {
    required bool acceptAnySt,
  }) async {
    final locations = <String, ({Uri location, String st})>{};
    RawDatagramSocket? socket;
    // Hold the Wi-Fi multicast lock for the whole collection
    // window so NOTIFY advertisements (and any multicast replies)
    // reach this socket on Android; no-op off-device.
    await acquireDiscoveryMulticastLock();
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      try {
        socket.joinMulticast(InternetAddress('239.255.255.250'));
      } catch (_) {
        // Best-effort: unicast M-SEARCH replies still arrive.
      }
      final search =
          'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 3\r\n'
          'ST: $st\r\n'
          '\r\n';
      socket.send(search.codeUnits, InternetAddress('239.255.255.250'), 1900);

      final done = Completer<void>();
      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket!.receive();
        if (datagram == null) return;
        final parsed = parseSsdpResponse(utf8.decode(datagram.data));
        final ad = ssdpAdvertisement(parsed, acceptAnySt: acceptAnySt);
        final uri = ad.location;
        if (uri == null) return;
        if (ad.goodbye) {
          locations.remove(uri.toString());
          return;
        }
        final respSt = (parsed.st ?? parsed.headers['nt'] ?? '').trim();
        locations.putIfAbsent(
          uri.toString(),
          () => (location: uri, st: respSt),
        );
      });
      unawaited(
        Future<void>.delayed(window).then((_) {
          if (!done.isCompleted) done.complete();
        }),
      );
      await done.future;
      await sub.cancel();
    } catch (_) {
      return const {};
    } finally {
      socket?.close();
      await releaseDiscoveryMulticastLock();
    }
    return locations;
  }

  /// SSDP M-SEARCH discovery (see library doc): sends one M-SEARCH
  /// for media renderers, collects unicast replies on a bound
  /// ephemeral socket until [timeout], then fetches each unique
  /// LOCATION's description XML. Best-effort: returns `[]` on any
  /// socket failure; a device whose description fetch fails is kept
  /// with a host-derived name and no control URL.
  Future<List<DlnaDevice>> discover({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    // Pass 1: targeted MediaRenderer search. Pass 2 (only when the
    // first finds nothing): ssdp:all — many renderers ignore the
    // device-type ST or only answer rootdevice searches; their
    // descriptions are then filtered to actual MediaRenderers (or
    // anything advertising AVTransport) below.
    var locations = await _ssdpCollect(
      kMediaRendererDeviceType,
      timeout,
      acceptAnySt: false,
    );
    var fallbackPass = locations.isEmpty;
    if (fallbackPass) {
      locations = await _ssdpCollect('ssdp:all', timeout, acceptAnySt: true);
    }

    final devices = <DlnaDevice>[];
    for (final entry in locations.values) {
      final location = entry.location;
      try {
        final xml = await get(location);
        final parsed = parseDlnaDescription(xml, location);
        // ssdp:all fallback surfaces every UPnP device; keep only
        // actual renderers (deviceType or an AVTransport service).
        if (fallbackPass &&
            !(parsed.deviceType?.contains('MediaRenderer') ?? false) &&
            parsed.controlUrl == null) {
          continue;
        }
        devices.add(
          DlnaDevice(
            name: parsed.friendlyName?.trim().isNotEmpty == true
                ? parsed.friendlyName!.trim()
                : (location.host.isNotEmpty
                      ? location.host
                      : location.toString()),
            location: location,
            deviceType: parsed.deviceType?.trim().isNotEmpty == true
                ? parsed.deviceType!.trim()
                : entry.st,
            controlUrl: parsed.controlUrl,
            eventSubUrl: parsed.eventSubUrl,
          ),
        );
      } catch (_) {
        // Keep the device visible (no control URL — SOAP will fail
        // cleanly) rather than dropping a discovered renderer.
        devices.add(
          DlnaDevice(
            name: location.host.isNotEmpty
                ? location.host
                : location.toString(),
            location: location,
            deviceType: entry.st,
          ),
        );
      }
    }
    return devices;
  }

  Uri _controlUrlFor(DlnaDevice device) {
    final url = device.controlUrl;
    if (url == null) {
      throw DlnaException(
        'No AVTransport control URL for ${device.name} — cannot cast',
      );
    }
    return url;
  }

  Future<String> _call(
    DlnaDevice device,
    String action,
    String argumentsXml,
  ) async {
    final envelope = soapEnvelopeFor(action, argumentsXml);
    final response = await post(
      _controlUrlFor(device),
      headers: {
        'Content-Type': 'text/xml; charset="utf-8"',
        'SOAPAction': '"$kAvTransportServiceType#$action"',
      },
      body: envelope,
    );
    final fault = _soapFaultIn(response);
    if (fault != null) {
      throw DlnaException(fault.message, code: fault.code);
    }
    return response;
  }

  /// `SetAVTransportURI` with [trackUrl] + DIDL-Lite [metadataXml]
  /// (metadata is XML-escaped into the envelope by this client).
  Future<void> setUri(
    DlnaDevice device,
    String trackUrl,
    String metadataXml,
  ) async {
    await _call(
      device,
      'SetAVTransportURI',
      '<InstanceID>0</InstanceID>'
          '<CurrentURI>${escapeXml(trackUrl)}</CurrentURI>'
          '<CurrentURIMetaData>${escapeXml(metadataXml)}</CurrentURIMetaData>',
    );
  }

  /// `Play` (speed 1).
  Future<void> play(DlnaDevice device) =>
      _call(device, 'Play', '<InstanceID>0</InstanceID><Speed>1</Speed>');

  /// `Pause`.
  Future<void> pause(DlnaDevice device) =>
      _call(device, 'Pause', '<InstanceID>0</InstanceID>');

  /// `Stop`.
  Future<void> stop(DlnaDevice device) =>
      _call(device, 'Stop', '<InstanceID>0</InstanceID>');

  /// `Seek` to relative [position] (`REL_TIME`).
  Future<void> seek(DlnaDevice device, Duration position) => _call(
    device,
    'Seek',
    '<InstanceID>0</InstanceID><Unit>REL_TIME</Unit>'
        '<Target>${formatDlnaDuration(position)}</Target>',
  );

  /// `GetPositionInfo` + `GetTransportInfo`: current position,
  /// track duration and transport state (e.g. `PLAYING`) — all
  /// best-effort parsed (unknown values degrade to zero/`''`).
  Future<({Duration position, Duration duration, String state})> getPosition(
    DlnaDevice device,
  ) async {
    final info = await _call(
      device,
      'GetPositionInfo',
      '<InstanceID>0</InstanceID>',
    );
    var state = '';
    try {
      final transport = await _call(
        device,
        'GetTransportInfo',
        '<InstanceID>0</InstanceID>',
      );
      state = _tagText(transport, 'CurrentTransportState') ?? '';
    } catch (_) {
      // State is advisory; position/duration already succeeded.
    }
    return (
      position: parseDlnaDuration(_tagText(info, 'RelTime')),
      duration: parseDlnaDuration(_tagText(info, 'TrackDuration')),
      state: state,
    );
  }
}

/// Manual-entry path: fetch + parse the description document at
/// [url] (e.g. `http://192.168.1.50:8200/desc.xml`) into a
/// [DlnaDevice]. Returns null when the document advertises no
/// AVTransport control URL. Used by the cast picker's manual
/// address entry (and by tests against a fixture renderer).
Future<DlnaDevice?> deviceFromDescriptionUrl(DlnaHttpGet get, Uri url) async {
  final xml = await get(url);
  final parsed = parseDlnaDescription(xml, url);
  final controlUrl = parsed.controlUrl;
  if (controlUrl == null) return null;
  final friendly = parsed.friendlyName?.trim();
  return DlnaDevice(
    name: (friendly != null && friendly.isNotEmpty) ? friendly : url.host,
    location: url,
    deviceType: (parsed.deviceType?.trim().isNotEmpty ?? false)
        ? parsed.deviceType!.trim()
        : kMediaRendererDeviceType,
    controlUrl: controlUrl,
    eventSubUrl: parsed.eventSubUrl,
  );
}

/// A casting session against one [device]: remembers the current
/// track/URL and sequences SetAVTransportURI + Play.
class DlnaCastSession implements CastSession {
  DlnaCastSession(this.device, {DlnaClient? client, CastFileServer? fileServer})
    : client = client ?? DlnaClient(),
      // Public param name differs from the private field by design.
      // ignore: prefer_initializing_formals
      _fileServer = fileServer;

  final DlnaDevice device;
  final DlnaClient client;

  CastFileServer? _fileServer;

  /// LAN file server backing [playLocalTrack] (created lazily).
  CastFileServer get fileServer => _fileServer ??= CastFileServer();

  @override
  String get deviceName => device.name;

  @override
  Track? currentTrack;
  String? currentUrl;

  bool get isActive => currentTrack != null && currentUrl != null;

  /// Sets [trackUrl] (with DIDL-Lite metadata built from [track])
  /// on the renderer and starts playback. When [startAt] is given
  /// (and positive), the renderer is seeked there between
  /// SetAVTransportURI and Play — the cast-start handoff, so the
  /// renderer picks up at the local playback position instead of
  /// restarting the track. The session only records the track
  /// after all SOAP calls succeed.
  @override
  Future<void> playTrack(
    String trackUrl,
    Track track, {
    Duration? startAt,
  }) async {
    await client.setUri(
      device,
      trackUrl,
      didLMetadata(track, trackUrl: trackUrl),
    );
    if (startAt != null && startAt > Duration.zero) {
      await client.seek(device, startAt);
    }
    await client.play(device);
    currentTrack = track;
    currentUrl = trackUrl;
  }

  /// Casts a device-local [track] by serving its file from this
  /// device over LAN HTTP (see [CastFileServer]) and handing the
  /// renderer that URL. Throws [StateError] for non-file tracks.
  @override
  Future<void> playLocalTrack(Track track, {Duration? startAt}) async {
    final url = await fileServer.urlForTrack(track);
    await playTrack(url.toString(), track, startAt: startAt);
  }

  /// Releases the LAN file server (call when the picker/session is
  /// discarded; [stop] alone keeps it available for the next cast).
  @override
  Future<void> close() async {
    await _fileServer?.close();
    _fileServer = null;
  }

  @override
  Future<void> pause() => client.pause(device);

  /// Resumes playback (`Play`).
  @override
  Future<void> resume() => client.play(device);

  /// Alias for [resume].
  Future<void> play() => resume();

  @override
  Future<void> seek(Duration position) => client.seek(device, position);

  @override
  Future<CastPosition> getPosition() => client.getPosition(device);

  /// Stops the renderer and clears the remembered track.
  @override
  Future<void> stop() async {
    await client.stop(device);
    currentTrack = null;
    currentUrl = null;
  }
}
