import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/core/errors.dart';
import 'package:sonata/data/downloads/downloader.dart';
import 'package:sonata/data/youtube/youtube_client.dart';
import 'package:sonata/domain/track.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _bytesBody(List<int> bytes, int statusCode) =>
    ResponseBody.fromBytes(
      bytes,
      statusCode,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
        Headers.contentTypeHeader: ['audio/mpeg'],
      },
    );

class _FakeYoutubeClient extends YoutubeClient {
  _FakeYoutubeClient(super.http, this._url);

  final String? _url;
  String? lastVideoId;

  @override
  Future<String?> resolveAudio(String videoId) async {
    lastVideoId = videoId;
    return _url;
  }
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('sonata_downloader_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  DownloadService serviceFor(_FakeAdapter adapter, {YoutubeClient? youtube}) {
    final http = Dio()..httpClientAdapter = adapter;
    return DownloadService(
      http: http,
      musicDir: () async => tempDir,
      youtube: youtube,
    );
  }

  List<File> partFiles() =>
      Directory(tempDir.path)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.part'))
          .toList();

  group('sanitizeDownloadBaseName', () {
    test('replaces forbidden characters and control chars with -', () {
      expect(
        sanitizeDownloadBaseName('a/b\\c:d*e?f"g<h>i|j'),
        'a-b-c-d-e-f-g-h-i-j',
      );
      expect(sanitizeDownloadBaseName('AC/DC: Live?'), 'AC-DC- Live');
      expect(sanitizeDownloadBaseName('a\u0001b\tc\nd'), 'a-b-c-d');
    });

    test('collapses spaces and trims', () {
      expect(sanitizeDownloadBaseName('  hello    world  '), 'hello world');
      expect(sanitizeDownloadBaseName('Song...'), 'Song');
    });

    test('empty input falls back to Untitled', () {
      expect(sanitizeDownloadBaseName(''), 'Untitled');
      expect(sanitizeDownloadBaseName('   '), 'Untitled');
      expect(sanitizeDownloadBaseName('///'), 'Untitled');
      expect(sanitizeDownloadBaseName('\u0000'), 'Untitled');
    });

    test('caps at 120 chars', () {
      final result = sanitizeDownloadBaseName('a' * 130);
      expect(result.length, 120);
      expect(result, 'a' * 120);
    });
  });

  group('downloadExtensionFor', () {
    Track trackWithFormat(String format) =>
        Track(id: 'server:1', format: format);

    test('URL path extension wins over the format hint', () {
      expect(
        downloadExtensionFor(
          trackWithFormat('flac'),
          'https://x.example/audio.mp3?token=abc',
        ),
        '.mp3',
      );
      expect(
        downloadExtensionFor(
          trackWithFormat('mp3'),
          'https://x.example/Track.FLAC',
        ),
        '.flac',
      );
      expect(
        downloadExtensionFor(
          trackWithFormat('mp3'),
          'https://x.example/clip.webm',
        ),
        '.webm',
      );
    });

    test('falls back to track.format when the URL has no known ext', () {
      expect(
        downloadExtensionFor(
          trackWithFormat('Ogg'),
          'https://x.example/stream',
        ),
        '.ogg',
      );
      expect(
        downloadExtensionFor(
          trackWithFormat('m4a'),
          'https://x.example/file.xyz',
        ),
        '.m4a',
      );
      expect(
        downloadExtensionFor(trackWithFormat('.opus'), 'https://x/stream'),
        '.opus',
      );
    });

    test('falls back to .mp3 when nothing is known', () {
      const youtubeTrack = Track(id: 'youtube:abc123', format: 'YouTube');
      expect(
        downloadExtensionFor(
          youtubeTrack,
          'https://r1.example.com/videoplayback?expire=1&itag=251',
        ),
        '.mp3',
      );
      expect(
        downloadExtensionFor(trackWithFormat(''), 'https://x/stream'),
        '.mp3',
      );
      expect(downloadExtensionFor(trackWithFormat(''), ''), '.mp3');
    });
  });

  group('resolveDownloadSource', () {
    test('server tracks use their http(s) url', () {
      const track = Track(
        id: 'server:1',
        url: 'https://music.example/stream.view?id=1',
      );
      expect(
        resolveDownloadSource(track),
        'https://music.example/stream.view?id=1',
      );
    });

    test('youtube tracks use the resolved url, never the watch page', () {
      final track = Track.youtubeRow(videoId: 'abc123');
      expect(resolveDownloadSource(track), isNull);
      expect(
        resolveDownloadSource(track, youtubeUrl: 'https://media.example/audio'),
        'https://media.example/audio',
      );
      expect(resolveDownloadSource(track, youtubeUrl: '  '), isNull);
    });

    test('non-http urls are unresolvable', () {
      const radio = Track(id: 'radio:1', url: '');
      expect(resolveDownloadSource(radio), isNull);
      const device = Track(
        id: 'content://media/external/audio/media/7',
        url: 'content://media/external/audio/media/7',
      );
      expect(resolveDownloadSource(device), isNull);
    });
  });

  group('download()', () {
    final payload = utf8.encode('fake-audio-bytes-12345');

    test(
      'downloads to Sonata/, reports progress and cleans the .part',
      () async {
        final adapter = _FakeAdapter((_) async => _bytesBody(payload, 200));
        final service = serviceFor(adapter);
        const track = Track(
          id: 'server:track1',
          title: 'My Song',
          artist: 'The Artist',
          format: 'mp3',
          url: 'https://example.com/stream?id=1',
        );

        final progress = <double>[];
        final result = await service.download(track, onProgress: progress.add);

        expect(result.bytesWritten, payload.length);
        expect(result.file.path, endsWith('The Artist - My Song.mp3'));
        expect(
          result.file.path,
          contains('${Platform.pathSeparator}Sonata${Platform.pathSeparator}'),
        );
        expect(await result.file.readAsBytes(), payload);
        expect(await result.file.readAsString(), 'fake-audio-bytes-12345');
        expect(partFiles(), isEmpty);
        expect(progress, isNotEmpty);
        expect(progress.last, 1.0);
        expect(progress.every((p) => p >= 0 && p <= 1), isTrue);
        expect(adapter.requests, hasLength(1));
        expect(
          adapter.requests.single.uri.toString(),
          'https://example.com/stream?id=1',
        );
      },
    );

    test('second download of the same name gets a (2) suffix', () async {
      final adapter = _FakeAdapter((_) async => _bytesBody(payload, 200));
      final service = serviceFor(adapter);
      const track = Track(
        id: 'server:track1',
        title: 'My Song',
        artist: 'The Artist',
        format: 'mp3',
        url: 'https://example.com/stream?id=1',
      );

      final first = await service.download(track);
      final second = await service.download(track);

      expect(first.file.path, endsWith('The Artist - My Song.mp3'));
      expect(second.file.path, endsWith('The Artist - My Song (2).mp3'));
      expect(first.file.existsSync(), isTrue);
      expect(second.file.existsSync(), isTrue);
      expect(await second.file.readAsBytes(), payload);
      expect(partFiles(), isEmpty);
    });

    test('sanitizes artist and title in the file name', () async {
      final adapter = _FakeAdapter((_) async => _bytesBody(payload, 200));
      final service = serviceFor(adapter);
      const track = Track(
        id: 'server:track2',
        title: 'A/B: C?',
        artist: 'X/Y',
        format: 'flac',
        url: 'https://example.com/stream?id=2',
      );

      final result = await service.download(track);

      expect(result.file.path, endsWith('X-Y - A-B- C.flac'));
    });
  });

  group('download() YouTube', () {
    final payload = utf8.encode('youtube-audio-bytes');

    test('resolves via YoutubeClient and downloads the stream', () async {
      final adapter = _FakeAdapter((_) async => _bytesBody(payload, 200));
      final http = Dio()..httpClientAdapter = adapter;
      final youtube = _FakeYoutubeClient(
        http,
        'https://media.example.com/videoplayback?video=dQw4w9WgXcQ',
      );
      final service = serviceFor(adapter, youtube: youtube);
      final track = Track.youtubeRow(
        videoId: 'dQw4w9WgXcQ',
        title: 'YT Song',
        artist: 'YT Artist',
      );

      final result = await service.download(track);

      expect(youtube.lastVideoId, 'dQw4w9WgXcQ');
      expect(result.file.path, endsWith('YT Artist - YT Song.mp3'));
      expect(await result.file.readAsBytes(), payload);
      expect(partFiles(), isEmpty);
      expect(adapter.requests, hasLength(1));
      expect(
        adapter.requests.single.uri.queryParameters['video'],
        'dQw4w9WgXcQ',
      );
    });

    test('null resolution throws DownloadException with no file', () async {
      final adapter = _FakeAdapter((_) async => _bytesBody(payload, 200));
      final http = Dio()..httpClientAdapter = adapter;
      final youtube = _FakeYoutubeClient(http, null);
      final service = serviceFor(adapter, youtube: youtube);
      final track = Track.youtubeRow(
        videoId: 'dQw4w9WgXcQ',
        title: 'YT Song',
        artist: 'YT Artist',
      );

      await expectLater(
        service.download(track),
        throwsA(
          isA<DownloadException>().having(
            (e) => e.failure,
            'failure',
            Failure.missing,
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
      expect(partFiles(), isEmpty);
    });
  });

  group('download() failures', () {
    test('youtube track without a client throws DownloadException', () async {
      final adapter = _FakeAdapter((_) async => _bytesBody(const [], 200));
      final service = serviceFor(adapter);
      final track = Track.youtubeRow(videoId: 'abc123');

      await expectLater(
        service.download(track),
        throwsA(
          isA<DownloadException>().having(
            (e) => e.failure,
            'failure',
            Failure.access,
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
    });

    test('radio track with an empty url throws DownloadException', () async {
      final adapter = _FakeAdapter((_) async => _bytesBody(const [], 200));
      final service = serviceFor(adapter);
      const track = Track(
        id: 'radio:1',
        title: 'Some Station',
        artist: 'Radio',
        url: '',
      );

      await expectLater(
        service.download(track),
        throwsA(
          isA<DownloadException>().having(
            (e) => e.failure,
            'failure',
            Failure.missing,
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
      expect(partFiles(), isEmpty);
    });

    test('HTTP 404 throws DownloadException and leaves no partial', () async {
      final adapter = _FakeAdapter(
        (_) async => _bytesBody(utf8.encode('not found'), 404),
      );
      final service = serviceFor(adapter);
      const track = Track(
        id: 'server:gone',
        title: 'Gone Song',
        artist: 'Gone Artist',
        format: 'mp3',
        url: 'https://example.com/missing?id=9',
      );

      await expectLater(
        service.download(track),
        throwsA(
          isA<DownloadException>().having(
            (e) => e.failure,
            'failure',
            Failure.missing,
          ),
        ),
      );

      final sonataDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}Sonata',
      );
      expect(sonataDir.existsSync(), isTrue);
      expect(sonataDir.listSync(recursive: true), isEmpty);
      expect(partFiles(), isEmpty);
    });
  });
}
