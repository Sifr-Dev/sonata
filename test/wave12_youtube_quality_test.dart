import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/data/youtube/parsers.dart';
import 'package:sonata/data/youtube/youtube_client.dart';
import 'package:sonata/domain/youtube_quality.dart';
import 'package:sonata/ui/settings/settings_screen.dart'
    show ytAudioCodecLabel, ytAudioQualityLabel, ytArtworkQualityLabel;

Map<String, dynamic> fmt(int itag, String mime, int bitrate, String url) => {
  'itag': itag,
  'mimeType': mime,
  'bitrate': bitrate,
  if (url.isNotEmpty) 'url': url,
};

Map<String, dynamic> playerWith(List<Map<String, dynamic>> formats) => {
  'streamingData': {'adaptiveFormats': formats},
};

void main() {
  final pool = playerWith([
    fmt(251, 'audio/webm; codecs="opus"', 160000, 'u251'),
    fmt(141, 'audio/mp4', 256000, 'u141'),
    fmt(140, 'audio/mp4', 128000, 'u140'),
    fmt(250, 'audio/webm; codecs="opus"', 70000, 'u250'),
    fmt(139, 'audio/mp4', 48000, 'u139'),
    // Cipher-only 251 must never win over a plain URL.
    fmt(251, 'audio/webm; codecs="opus"', 160000, ''),
  ]);

  group('pickAudioUrl quality/codec preferences', () {
    test('defaults preserve historical best pick (251)', () {
      expect(pickAudioUrl(pool), 'u251');
    });

    test('best + AAC prefers 140 over 141/251', () {
      expect(pickAudioUrl(pool, codec: YtAudioCodec.aac), 'u140');
    });

    test('best + Opus prefers 251', () {
      expect(pickAudioUrl(pool, codec: YtAudioCodec.opus), 'u251');
    });

    test('balanced caps at 160k (141 excluded)', () {
      expect(pickAudioUrl(pool, quality: YtAudioQuality.balanced), 'u251');
      expect(
        pickAudioUrl(
          pool,
          quality: YtAudioQuality.balanced,
          codec: YtAudioCodec.aac,
        ),
        'u140',
      );
    });

    test('dataSaver caps at 72k and lands on 250 (70k opus)', () {
      expect(pickAudioUrl(pool, quality: YtAudioQuality.dataSaver), 'u250');
      expect(
        pickAudioUrl(
          pool,
          quality: YtAudioQuality.dataSaver,
          codec: YtAudioCodec.opus,
        ),
        'u250',
      );
    });

    test('lowest picks the minimum bitrate', () {
      expect(pickAudioUrl(pool, quality: YtAudioQuality.lowest), 'u139');
    });

    test('codec request falls back to full pool when unmatched', () {
      final mp4Only = playerWith([fmt(140, 'audio/mp4', 128000, 'only140')]);
      expect(pickAudioUrl(mp4Only, codec: YtAudioCodec.opus), 'only140');
    });

    test('pickPipedAudio honors caps', () {
      final piped = {
        'audioStreams': [
          fmt(251, 'audio/webm', 160000, 'p251'),
          fmt(140, 'audio/mp4', 128000, 'p140'),
          fmt(139, 'audio/mp4', 48000, 'p139'),
        ],
      };
      expect(pickPipedAudio(piped), 'p251');
      expect(pickPipedAudio(piped, quality: YtAudioQuality.dataSaver), 'p139');
      expect(pickPipedAudio(piped, quality: YtAudioQuality.lowest), 'p139');
    });
  });

  group('rewriteYtArtworkQuality', () {
    test('i.ytimg size segment rewritten per quality', () {
      const url = 'https://i.ytimg.com/vi/abc123XYZ09/hqdefault.jpg';
      expect(
        rewriteYtArtworkQuality(url, YtArtworkQuality.high),
        'https://i.ytimg.com/vi/abc123XYZ09/sddefault.jpg',
      );
      expect(
        rewriteYtArtworkQuality(url, YtArtworkQuality.low),
        'https://i.ytimg.com/vi/abc123XYZ09/mqdefault.jpg',
      );
      expect(
        rewriteYtArtworkQuality(
          'https://i.ytimg.com/vi/x/maxresdefault.jpg',
          YtArtworkQuality.medium,
        ),
        'https://i.ytimg.com/vi/x/hqdefault.jpg',
      );
    });

    test('original and non-YouTube URLs pass through', () {
      const url = 'https://i.ytimg.com/vi/abc123XYZ09/hqdefault.jpg';
      expect(rewriteYtArtworkQuality(url, YtArtworkQuality.original), url);
      const other = 'https://example.com/cover.jpg';
      expect(rewriteYtArtworkQuality(other, YtArtworkQuality.low), other);
      expect(rewriteYtArtworkQuality('', YtArtworkQuality.low), '');
    });

    test('googleusercontent w/h params rewritten', () {
      const url = 'https://yt3.googleusercontent.com/abc=w60-h60-l90-rj';
      expect(
        rewriteYtArtworkQuality(url, YtArtworkQuality.high),
        'https://yt3.googleusercontent.com/abc=w720-h720-l90-rj',
      );
      expect(
        rewriteYtArtworkQuality(url, YtArtworkQuality.low),
        'https://yt3.googleusercontent.com/abc=w240-h240-l90-rj',
      );
    });
  });

  group('preference parsing + client getters', () {
    test('fromStored tolerates unknowns', () {
      expect(YtAudioQuality.fromStored('balanced'), YtAudioQuality.balanced);
      expect(YtAudioQuality.fromStored('nope'), YtAudioQuality.best);
      expect(YtAudioQuality.fromStored(null), YtAudioQuality.best);
      expect(YtAudioCodec.fromStored('aac'), YtAudioCodec.aac);
      expect(YtAudioCodec.fromStored(''), YtAudioCodec.any);
      expect(YtArtworkQuality.fromStored('low'), YtArtworkQuality.low);
      expect(YtArtworkQuality.fromStored('huge'), YtArtworkQuality.original);
    });

    test('client getters read prefs keys', () async {
      SharedPreferences.setMockInitialValues({
        YtQualityKeys.audioQuality: 'dataSaver',
        YtQualityKeys.audioCodec: 'aac',
        YtQualityKeys.artworkQuality: 'high',
      });
      final prefs = await SharedPreferences.getInstance();
      final client = YoutubeClient(Dio(), prefs: prefs);
      expect(client.audioQuality, YtAudioQuality.dataSaver);
      expect(client.audioCodec, YtAudioCodec.aac);
      expect(client.artworkQuality, YtArtworkQuality.high);

      final bare = YoutubeClient(Dio());
      expect(bare.audioQuality, YtAudioQuality.best);
      expect(bare.audioCodec, YtAudioCodec.any);
      expect(bare.artworkQuality, YtArtworkQuality.original);
    });

    test('settings labels exist in EN and AR', () {
      for (final q in YtAudioQuality.values) {
        expect(ytAudioQualityLabel(q, arabic: false), isNotEmpty);
        expect(ytAudioQualityLabel(q, arabic: true), isNotEmpty);
        expect(
          ytAudioQualityLabel(q, arabic: false),
          isNot(ytAudioQualityLabel(q, arabic: true)),
        );
      }
      for (final c in YtAudioCodec.values) {
        expect(ytAudioCodecLabel(c, arabic: false), isNotEmpty);
      }
      for (final q in YtArtworkQuality.values) {
        expect(ytArtworkQualityLabel(q, arabic: false), isNotEmpty);
      }
    });
  });
}
