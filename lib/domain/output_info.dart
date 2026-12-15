/// Audio output information for the current playback route
/// (sample rate, bit depth, channel count) as reported by the
/// platform audio HAL via the `sonata/audioRoute` channel.
///
/// Pure model + formatting; the native probe lives in
/// `MainActivity.kt` (`outputInfo`).
library;

/// Immutable snapshot of the active audio output device/format.
class AudioOutputInfo {
  const AudioOutputInfo({
    required this.type,
    required this.sampleRateHz,
    this.bitsPerSample,
    this.floatPcm = false,
    this.channels = 0,
    this.deviceName,
  });

  /// Route class: `wired` / `bluetooth` / `usb` / `speaker` / `other`.
  final String type;

  /// Output sample rate in Hz (0 = unknown).
  final int sampleRateHz;

  /// Bits per sample for PCM (16/24/32), null when unknown.
  final int? bitsPerSample;

  /// True when the format is IEEE float PCM (bits read as 32F).
  final bool floatPcm;

  /// Channel count from the device channel mask (0 = unknown).
  final int channels;

  /// Platform product name of the output device, when available.
  final String? deviceName;

  /// Tolerant parse of the native `outputInfo` map.
  factory AudioOutputInfo.fromMap(Map<Object?, Object?> map) {
    int asInt(Object? v) => v is num ? v.toInt() : 0;
    return AudioOutputInfo(
      type: '${map['type'] ?? 'other'}',
      sampleRateHz: asInt(map['sampleRate']),
      bitsPerSample: map['bits'] is num ? (map['bits'] as num).toInt() : null,
      floatPcm: map['floatPcm'] == true,
      channels: asInt(map['channels']),
      deviceName: map['deviceName'] as String?,
    );
  }

  /// Compact one-line description, e.g. `48 kHz · 24-bit · 2.0 ch`.
  /// Unknown parts are omitted; all-unknown yields `Unknown format`.
  String describe() {
    final parts = <String>[];
    if (sampleRateHz > 0) {
      parts.add(
        sampleRateHz % 1000 == 0
            ? '${sampleRateHz ~/ 1000} kHz'
            : '${(sampleRateHz / 1000).toStringAsFixed(1)} kHz',
      );
    }
    if (floatPcm) {
      parts.add('32-bit float');
    } else if (bitsPerSample != null && bitsPerSample! > 0) {
      parts.add('$bitsPerSample-bit');
    }
    if (channels > 0) {
      parts.add('$channels ch');
    }
    return parts.isEmpty ? 'Unknown format' : parts.join(' · ');
  }

  @override
  bool operator ==(Object other) =>
      other is AudioOutputInfo &&
      other.type == type &&
      other.sampleRateHz == sampleRateHz &&
      other.bitsPerSample == bitsPerSample &&
      other.floatPcm == floatPcm &&
      other.channels == channels &&
      other.deviceName == deviceName;

  @override
  int get hashCode => Object.hash(
    type,
    sampleRateHz,
    bitsPerSample,
    floatPcm,
    channels,
    deviceName,
  );

  @override
  String toString() =>
      'AudioOutputInfo($type, $sampleRateHz Hz, bits=$bitsPerSample, '
      'float=$floatPcm, ch=$channels, device=$deviceName)';
}
