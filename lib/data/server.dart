import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'catalog.dart';

/// Connection details for a personal OpenSubsonic server (Navidrome,
/// Gonic, Airsonic-Advanced, …), stored in secure storage.
typedef ServerConfig = ({String url, String user, String pass});

class ServerStore {
  static const _secure = FlutterSecureStorage();
  static const _urlKey = 'server_url';
  static const _userKey = 'server_user';
  static const _passKey = 'server_pass';

  Future<ServerConfig> read() async => (
    url: await _secure.read(key: _urlKey) ?? '',
    user: await _secure.read(key: _userKey) ?? '',
    pass: await _secure.read(key: _passKey) ?? '',
  );

  Future<void> put(ServerConfig config) async {
    Future<void> putOrDelete(String k, String v) =>
        v.isEmpty ? _secure.delete(key: k) : _secure.write(key: k, value: v);
    await putOrDelete(_urlKey, config.url.trim());
    await putOrDelete(_userKey, config.user.trim());
    await putOrDelete(_passKey, config.pass);
  }
}

/// OpenSubsonic token auth: `t = md5(password + salt)`.
Map<String, String> serverAuth(
  ServerConfig config, {
  String salt = 'sonata2026',
}) {
  final token = md5.convert(utf8.encode('${config.pass}$salt')).toString();
  return {
    'u': config.user,
    't': token,
    's': salt,
    'v': '1.16.1',
    'c': 'Sonata',
    'f': 'json',
  };
}

String serverEndpoint(String base, String action, Map<String, String> params) {
  final root = base.trim().replaceFirst(RegExp(r'/+$'), '');
  final query = params.entries
      .map(
        (e) =>
            '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
      )
      .join('&');
  return '$root/rest/$action?$query';
}

/// Pings the server (`ping.view`) to verify URL + credentials.
Future<bool> testServer(Dio http, ServerConfig config) async {
  try {
    final response = await http.get(
      serverEndpoint(config.url, 'ping.view', serverAuth(config)),
    );
    final body = response.data;
    if (body is! Map<String, dynamic>) return false;
    final result = body['subsonic-response'];
    return result is Map && result['status'] == 'ok';
  } on DioException catch (e) {
    throw problem(e);
  }
}

/// Reports a finished listen to the personal server (`scrobble.view`
/// with `submission=true`); [serverTrackId] may carry the `server:`
/// prefix used by in-app track ids. Best-effort: returns false instead
/// of throwing on any failure.
Future<bool> scrobbleSubsonic(
  Dio http,
  ServerConfig cfg,
  String serverTrackId,
  int listenedAtMs,
) async {
  final id = serverTrackId.startsWith('server:')
      ? serverTrackId.substring(7)
      : serverTrackId;
  if (id.isEmpty || cfg.url.trim().isEmpty || cfg.user.isEmpty) {
    return false;
  }
  try {
    final response = await http.get(
      serverEndpoint(cfg.url, 'scrobble.view', {
        ...serverAuth(cfg),
        'id': id,
        'time': '$listenedAtMs',
        'submission': 'true',
      }),
    );
    final code = response.statusCode;
    if (code != null && (code < 200 || code >= 300)) return false;
    final body = response.data;
    if (body is Map) {
      final result = body['subsonic-response'];
      if (result is Map) return result['status'] == 'ok';
    }
    return true;
  } catch (_) {
    return false;
  }
}
