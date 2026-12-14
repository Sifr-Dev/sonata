import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:sonata/audio/engine.dart';
import 'package:sonata/audio/just_audio_engine.dart';

// Pure-logic tests only: no AudioPlayer is ever instantiated here.

void main() {
  group('EngineSource', () {
    final uri = Uri.parse('https://example.com/a.mp3');

    test('headers and tag default to null', () {
      final source = EngineSource(uri: uri);
      expect(source.headers, isNull);
      expect(source.tag, isNull);
    });

    test('equal values are equal with equal hashes', () {
      final a = EngineSource(
        uri: uri,
        headers: const {'Range': 'bytes=0-'},
        tag: 'track-1',
      );
      final b = EngineSource(
        uri: uri,
        headers: const {'Range': 'bytes=0-'},
        tag: 'track-1',
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('headers compare by content, regardless of insertion order', () {
      final a = EngineSource(uri: uri, headers: const {'A': '1', 'B': '2'});
      final b = EngineSource(uri: uri, headers: const {'B': '2', 'A': '1'});
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('null headers differ from empty headers', () {
      expect(
        EngineSource(uri: uri),
        isNot(equals(EngineSource(uri: uri, headers: const {}))),
      );
    });

    test('differs on uri, header value, and tag', () {
      final base = EngineSource(
        uri: uri,
        headers: const {'Range': 'bytes=0-'},
        tag: 'x',
      );
      expect(
        base,
        isNot(
          equals(
            EngineSource(
              uri: Uri.parse('https://example.com/b.mp3'),
              headers: const {'Range': 'bytes=0-'},
              tag: 'x',
            ),
          ),
        ),
      );
      expect(
        base,
        isNot(
          equals(
            EngineSource(
              uri: uri,
              headers: const {'Range': 'bytes=1-'},
              tag: 'x',
            ),
          ),
        ),
      );
      expect(
        base,
        isNot(
          equals(EngineSource(uri: uri, headers: const {'Range': 'bytes=0-'})),
        ),
      );
    });
  });

  group('mapProcessingState', () {
    test('maps every fork state onto the contract enum, exhaustively', () {
      const expected = <ProcessingState, Processing>{
        ProcessingState.idle: Processing.idle,
        ProcessingState.loading: Processing.loading,
        ProcessingState.buffering: Processing.buffering,
        ProcessingState.ready: Processing.ready,
        ProcessingState.completed: Processing.completed,
      };
      expect(ProcessingState.values.length, equals(Processing.values.length));
      for (final state in ProcessingState.values) {
        expect(
          mapProcessingState(state),
          equals(expected[state]),
          reason: 'state $state',
        );
      }
    });
  });

  group('mapVideoInfo', () {
    test('dummy fork data maps to uninitialized', () {
      final info = mapVideoInfo(VideoInfoData.dummy());
      expect(info.initialized, isFalse);
      expect(info.textureId, equals(-1));
      expect(info.aspectRatio, equals(1.0));
    });

    test('initialized fork data keeps ids and dimensions', () {
      const data = VideoInfoData(
        id: '1',
        textureId: 7,
        width: 1920,
        height: 1080,
        frameRate: 30,
        bitrate: 0,
        sampleRate: 0,
        encoderDelay: 0,
        rotationDegrees: 0,
        containerMimeType: '',
        label: '',
        language: '',
      );
      final info = mapVideoInfo(data);
      expect(info.textureId, equals(7));
      expect(info.width, equals(1920));
      expect(info.height, equals(1080));
      expect(info.initialized, isTrue);
      expect(info.aspectRatio, closeTo(16 / 9, 1e-9));
    });
  });

  group('VideoInfo', () {
    test('aspectRatio falls back to 1.0 while uninitialized', () {
      const info = VideoInfo(
        textureId: -1,
        width: 1920,
        height: 1080,
        initialized: false,
      );
      expect(info.aspectRatio, equals(1.0));
    });

    test('aspectRatio falls back to 1.0 for zero dimensions', () {
      const info = VideoInfo(
        textureId: 1,
        width: 0,
        height: 1080,
        initialized: true,
      );
      expect(info.aspectRatio, equals(1.0));
    });

    test('equality and hashCode involve every field', () {
      const a = VideoInfo(
        textureId: 1,
        width: 640,
        height: 480,
        initialized: true,
      );
      const b = VideoInfo(
        textureId: 1,
        width: 640,
        height: 480,
        initialized: true,
      );
      const c = VideoInfo(
        textureId: 2,
        width: 640,
        height: 480,
        initialized: true,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });

  group('validateInitialIndex', () {
    final sources = [
      EngineSource(uri: Uri.parse('https://example.com/a.mp3')),
      EngineSource(uri: Uri.parse('https://example.com/b.mp3')),
    ];

    test('accepts first and last indices', () {
      expect(() => validateInitialIndex(sources, 0), returnsNormally);
      expect(() => validateInitialIndex(sources, 1), returnsNormally);
    });

    test('rejects an empty queue', () {
      expect(() => validateInitialIndex(const [], 0), throwsArgumentError);
    });

    test('rejects negative and out-of-bounds indices', () {
      expect(() => validateInitialIndex(sources, -1), throwsRangeError);
      expect(() => validateInitialIndex(sources, 2), throwsRangeError);
    });
  });
}
