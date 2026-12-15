// Live Chromecast test against the CASTV2 fixture receiver
// (test/fixtures/chromecast_receiver.py): real TLS + protobuf,
// CONNECT -> GET_STATUS -> LAUNCH -> LOAD (with handoff time) ->
// PAUSE/SEEK/GET_STATUS/PLAY -> STOP. The fixture logs every
// payload; assertions read the log back.
//
// Gated behind SONATA_CAST_LIVE=1 (needs python3 + openssl).
// Run: SONATA_CAST_LIVE=1 flutter test test/wave11_chromecast_live_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/cast/chromecast_client.dart';
import 'package:sonata/domain/track.dart';

void main() {
  final live = Platform.environment['SONATA_CAST_LIVE'] == '1';

  test('casts to the fixture receiver over CASTV2/TLS', () async {
    final dir = await Directory.systemTemp.createTemp('cast_live');
    addTearDown(() => dir.delete(recursive: true));
    final logPath = '${dir.path}/actions.jsonl';
    const port = 18009;

    final process = await Process.start('python3', [
      'test/fixtures/chromecast_receiver.py',
      '--port',
      '$port',
      '--log',
      logPath,
    ]);
    addTearDown(() => process.kill());
    final portLine = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((line) => line.startsWith('PORT '));
    expect(portLine, 'PORT $port');

    Future<List<Map<String, dynamic>>> readLog() async {
      final file = File(logPath);
      if (!await file.exists()) return [];
      final lines = await file.readAsLines();
      return lines
          .where((l) => l.trim().isNotEmpty)
          .map((l) => jsonDecode(l) as Map<String, dynamic>)
          .toList();
    }

    final session = ChromecastCastSession(
      const ChromecastDevice(
        name: 'Fixturecast',
        host: '127.0.0.1',
        port: port,
      ),
    );
    addTearDown(session.close);

    const track = Track(
      id: 'yt:xyz',
      title: 'Live Song',
      artist: 'Live Band',
      ms: 200000,
    );
    await session.playTrack(
      'https://example.com/live.mp3',
      track,
      startAt: const Duration(seconds: 30),
    );
    expect(session.currentTrack, track);

    var log = await readLog();
    final types = log.map((e) => e['type'] as String).toList();
    expect(
      types,
      containsAllInOrder([
        'CONNECT',
        'GET_STATUS',
        'LAUNCH',
        'CONNECT',
        'LOAD',
      ]),
    );
    final load = log.firstWhere((e) => e['type'] == 'LOAD');
    expect(load['contentId'], 'https://example.com/live.mp3');
    expect(load['currentTime'], 30);

    await session.pause();
    await session.seek(const Duration(seconds: 45));
    final position = await session.getPosition();
    expect(position.position, const Duration(seconds: 45));
    expect(position.state, 'paused');

    await session.resume();
    final playing = await session.getPosition();
    expect(playing.state, 'playing');

    await session.stop();
    log = await readLog();
    final afterTypes = log.map((e) => e['type'] as String).toList();
    expect(afterTypes, containsAllInOrder(['PAUSE', 'SEEK', 'PLAY', 'STOP']));
    expect(session.currentTrack, isNull);
  }, skip: live ? false : 'set SONATA_CAST_LIVE=1 (needs python3 + openssl)');
}
