import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/output_info.dart';

void main() {
  group('AudioOutputInfo.fromMap', () {
    test('parses a full native map', () {
      final info = AudioOutputInfo.fromMap({
        'type': 'bluetooth',
        'sampleRate': 48000,
        'bits': 24,
        'floatPcm': false,
        'channels': 2,
        'deviceName': 'WH-1000XM5',
      });
      expect(info.type, 'bluetooth');
      expect(info.sampleRateHz, 48000);
      expect(info.bitsPerSample, 24);
      expect(info.floatPcm, isFalse);
      expect(info.channels, 2);
      expect(info.deviceName, 'WH-1000XM5');
    });

    test('tolerates missing/wrong-typed fields', () {
      final info = AudioOutputInfo.fromMap({});
      expect(info.type, 'other');
      expect(info.sampleRateHz, 0);
      expect(info.bitsPerSample, isNull);
      expect(info.channels, 0);
      expect(info.deviceName, isNull);

      final weird = AudioOutputInfo.fromMap({
        'type': 'usb',
        'sampleRate': 'high',
        'bits': 'deep',
        'floatPcm': 'yes',
        'channels': true,
      });
      expect(weird.sampleRateHz, 0);
      expect(weird.bitsPerSample, isNull);
      expect(weird.floatPcm, isFalse);
      expect(weird.channels, 0);
    });
  });

  group('AudioOutputInfo.describe', () {
    test('full format line', () {
      const info = AudioOutputInfo(
        type: 'wired',
        sampleRateHz: 192000,
        bitsPerSample: 24,
        channels: 2,
      );
      expect(info.describe(), '192 kHz · 24-bit · 2 ch');
    });

    test('float pcm reads as 32-bit float', () {
      const info = AudioOutputInfo(
        type: 'usb',
        sampleRateHz: 96000,
        bitsPerSample: 32,
        floatPcm: true,
        channels: 2,
      );
      expect(info.describe(), '96 kHz · 32-bit float · 2 ch');
    });

    test('unknown parts omitted; empty is Unknown format', () {
      const bare = AudioOutputInfo(type: 'speaker', sampleRateHz: 0);
      expect(bare.describe(), 'Unknown format');
      const partial = AudioOutputInfo(type: 'speaker', sampleRateHz: 44100);
      expect(partial.describe(), '44.1 kHz');
    });
  });
}
