import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/errors.dart' show Failure;
import 'package:sonata/core/providers.dart' show lyricsRepositoryProvider;
import 'package:sonata/data/db/repositories.dart';
import 'package:sonata/data/local_lyrics.dart';
import 'package:sonata/data/lyrics_client.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/lyrics_view.dart';

Track _track({String path = ''}) => Track(
  id: 'content://media/external/audio/media/42',
  title: 'Song',
  artist: 'Artist',
  album: 'Album',
  format: 'MP3',
  path: path,
);

class _MemLyricsRepo implements LyricsRepository {
  final Map<String, LyricsData> rows = {};

  @override
  Future<LyricsData?> get(String trackId) async => rows[trackId];

  @override
  Future<void> put(LyricsData lyrics) async => rows[lyrics.trackId] = lyrics;

  @override
  Future<void> remove(String trackId) async => rows.remove(trackId);

  @override
  Future<Map<String, String>> allBodies() async => {
    for (final e in rows.entries) e.key: e.value.body,
  };
}

class _FakeReader implements EmbeddedTagsReader {
  _FakeReader(this.tags);
  final EmbeddedTags? tags;
  int calls = 0;

  @override
  Future<EmbeddedTags?> read(Track track) async {
    calls++;
    return tags;
  }
}

class _FakeClient extends LyricsClient {
  _FakeClient(this.body, {this.error}) : super(Dio());
  final String? body;
  final Object? error;
  int calls = 0;

  @override
  Future<String?> fetchBody(Track track) async {
    calls++;
    if (error != null) throw error!;
    return body;
  }
}

Future<LyricsLookup> _resolveLookup(
  ProviderContainer container,
  Track track,
) async {
  final sub = container.listen(lyricsProvider(track), (_, _) {});
  try {
    return await container.read(lyricsProvider(track).future);
  } finally {
    sub.close();
  }
}

void main() {
  group('local lyrics helpers', () {
    test('cleanEmbeddedLyrics strips BOM/NUL and blanks', () {
      expect(
        cleanEmbeddedLyrics('\uFEFF[00:01.00]Hi\u0000\u0000'),
        '[00:01.00]Hi',
      );
      expect(cleanEmbeddedLyrics('   \n\t '), isNull);
      expect(cleanEmbeddedLyrics(null), isNull);
      expect(cleanEmbeddedLyrics(42), isNull);
    });

    test('sidecarLrcCandidates handles extensions and paths', () {
      expect(sidecarLrcCandidates('/storage/Music/song.mp3'), [
        '/storage/Music/song.lrc',
        '/storage/Music/song.LRC',
        '/storage/Music/song.mp3.lrc',
      ]);
      expect(sidecarLrcCandidates('/storage/Music/song'), [
        '/storage/Music/song.lrc',
      ]);
      expect(sidecarLrcCandidates(''), isEmpty);
      // Dot in a directory name must not be treated as the extension.
      expect(sidecarLrcCandidates('/storage/My.Music/song'), [
        '/storage/My.Music/song.lrc',
      ]);
    });

    test('readSidecarLrcFromPath reads .lrc, .LRC and skips empty', () async {
      final dir = await Directory.systemTemp.createTemp('sonata-lrc-');
      addTearDown(() => dir.delete(recursive: true));
      final audio = File('${dir.path}/track.mp3');
      await audio.writeAsBytes([0]);
      expect(await readSidecarLrcFromPath(audio.path), isNull);

      final upper = File('${dir.path}/track.LRC');
      await upper.writeAsString('  \n  ');
      expect(await readSidecarLrcFromPath(audio.path), isNull);

      await upper.writeAsString('\uFEFF[00:01.00]First line\n[00:05.00]Second');
      expect(
        await readSidecarLrcFromPath(audio.path),
        '[00:01.00]First line\n[00:05.00]Second',
      );
      await upper.delete();
      // UTF-8 non-ASCII survives.
      await File('${dir.path}/track.lrc')
          .writeAsBytes(utf8.encode('[00:02.00]مرحبا'));
      expect(await readSidecarLrcFromPath(audio.path), '[00:02.00]مرحبا');
    });
  });

  group('lyricsProvider priority', () {
    late _MemLyricsRepo repo;

    setUp(() => repo = _MemLyricsRepo());

    ProviderContainer container({
      EmbeddedTags? tags,
      String? remoteBody,
      Object? remoteError,
      _FakeReader? reader,
      _FakeClient? client,
    }) {
      final r = reader ?? _FakeReader(tags);
      final c = client ?? _FakeClient(remoteBody, error: remoteError);
      final ctr = ProviderContainer(
        overrides: [
          lyricsRepositoryProvider.overrideWithValue(repo),
          embeddedTagsReaderProvider.overrideWithValue(r),
          lyricsClientProvider.overrideWithValue(c),
        ],
      );
      addTearDown(ctr.dispose);
      return ctr;
    }

    test('embedded lyrics win and skip the network', () async {
      final reader = _FakeReader(
        const EmbeddedTags(lyrics: '[00:01.00]Embedded'),
      );
      final client = _FakeClient('remote', error: Failure.offline);
      final ctr = container(reader: reader, client: client);
      final track = _track();
      expect((await _resolveLookup(ctr, track)).body, '[00:01.00]Embedded');
      expect(client.calls, 0);
      expect(repo.rows[track.id]!.source, 'embedded');
    });

    test('native sidecar used when no embedded lyrics', () async {
      final reader = _FakeReader(
        const EmbeddedTags(sidecarLyrics: '[00:02.00]Sidecar'),
      );
      final client = _FakeClient('remote');
      final ctr = container(reader: reader, client: client);
      final track = _track();
      expect((await _resolveLookup(ctr, track)).body, '[00:02.00]Sidecar');
      expect(client.calls, 0);
      expect(repo.rows[track.id]!.source, 'sidecar');
    });

    test('file-system sidecar used when native returns nothing', () async {
      final dir = await Directory.systemTemp.createTemp('sonata-src-');
      addTearDown(() => dir.delete(recursive: true));
      final audio = File('${dir.path}/song.mp3');
      await audio.writeAsBytes([0]);
      await File('${dir.path}/song.lrc')
          .writeAsString('[00:03.00]File sidecar');

      final client = _FakeClient('remote');
      final ctr = container(client: client);
      final track = _track(path: audio.path);
      expect((await _resolveLookup(ctr, track)).body, '[00:03.00]File sidecar');
      expect(client.calls, 0);
      expect(repo.rows[track.id]!.source, 'sidecar');
    });

    test('falls back to LRCLIB and caches it', () async {
      final client = _FakeClient('[00:04.00]Remote');
      final ctr = container(client: client);
      final track = _track();
      expect((await _resolveLookup(ctr, track)).body, '[00:04.00]Remote');
      expect(client.calls, 1);
      expect(repo.rows[track.id]!.source, 'lrclib');
    });

    test('cached lyrics win over everything', () async {
      final track = _track();
      await repo.put(
        LyricsData(
          trackId: track.id,
          body: '[00:05.00]Cached',
          source: 'edited',
          fetchedAtMs: 1,
        ),
      );
      final reader = _FakeReader(const EmbeddedTags(lyrics: 'embedded'));
      final client = _FakeClient('remote');
      final ctr = container(reader: reader, client: client);
      expect((await _resolveLookup(ctr, track)).body, '[00:05.00]Cached');
      expect(reader.calls, 0);
      expect(client.calls, 0);
    });

    test(
      'offline lookup reports offline flag when no local lyrics exist',
      () async {
        final client = _FakeClient(null, error: Failure.offline);
        final ctr = container(client: client);
        final lookup = await _resolveLookup(ctr, _track());
        expect(lookup.offline, isTrue);
        expect(lookup.hasBody, isFalse);
        expect(lookup.body, isNull);
      },
    );

    test('non-offline remote failure yields a plain empty lookup', () async {
      final client = _FakeClient(null, error: Failure.server);
      final ctr = container(client: client);
      final lookup = await _resolveLookup(ctr, _track());
      expect(lookup.offline, isFalse);
      expect(lookup.hasBody, isFalse);
    });
  });
}
