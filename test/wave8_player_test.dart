// Wave 8 player: pure helpers for the lyrics parser, LRCLIB scoring,
// seekbar math, queue filtering and sound gain mapping. No widgets,
// no platform channels — everything here is deterministic logic.
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/audio/sound_control.dart';
import 'package:sonata/data/lyrics_client.dart';
import 'package:sonata/domain/lyrics.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/ui/player/player_screen.dart' show trackHasVideo;
import 'package:sonata/ui/player/queue_view.dart';
import 'package:sonata/ui/player/seekbar.dart';
import 'package:sonata/ui/player/sound_screen.dart';

Track _track({
  String id = 'content://media/external/audio/media/1',
  String title = 'Song One',
  String artist = 'Artist One',
  String album = 'Album One',
  int ms = 200000,
  String format = 'MP3',
}) => Track(
  id: id,
  title: title,
  artist: artist,
  album: album,
  ms: ms,
  format: format,
);

void main() {
  group('parseEnhancedLrc', () {
    test('parses plain timed lines', () {
      final lines = parseEnhancedLrc(
        '[00:01.00]First line\n[00:05.50]Second line\n',
      );
      expect(lines, hasLength(2));
      expect(lines[0].startMs, 1000);
      expect(lines[0].text, 'First line');
      expect(lines[1].startMs, 5500);
      expect(lines.every((l) => !l.untimed), isTrue);
    });

    test('fraction digits pad to milliseconds (.5 = 500ms)', () {
      final lines = parseEnhancedLrc('[00:01.5]Half\n[00:02.05]Five cs\n');
      expect(lines[0].startMs, 1500);
      expect(lines[1].startMs, 2050);
    });

    test('word tags carry timings and ends chain to the next word', () {
      final lines = parseEnhancedLrc(
        '[00:10.00]<00:10.00>Hel<00:10.20>lo <00:10.60>world',
      );
      expect(lines, hasLength(1));
      final line = lines.single;
      expect(line.text, 'Hello world');
      expect(line.words, hasLength(3));
      expect(line.words[0], const LyricWord('Hel', 10000, endMs: 10200));
      expect(line.words[1], const LyricWord('lo ', 10200, endMs: 10600));
      expect(line.words[2].text, 'world');
      expect(line.words[2].endMs, isNull);
      expect(line.wordAt(const Duration(milliseconds: 10250))?.text, 'lo ');
      expect(line.wordAt(const Duration(milliseconds: 9000)), isNull);
      expect(line.wordAt(const Duration(milliseconds: 11000))?.text, 'world');
    });

    test('multiple stamps on one row repeat the line', () {
      final lines = parseEnhancedLrc('[00:01.00][00:30.00]Chorus');
      expect(lines.map((l) => l.startMs), [1000, 30000]);
      expect(lines.every((l) => l.text == 'Chorus'), isTrue);
    });

    test('bg and voice marks are decoded and stripped', () {
      final lines = parseEnhancedLrc(
        '[00:01.00][bg:]Backing vocal\n[00:02.00]v2:Second voice\n',
      );
      expect(lines[0].background, isTrue);
      expect(lines[0].text, 'Backing vocal');
      expect(lines[1].voice, 2);
      expect(lines[1].text, 'Second voice');
    });

    test('duplicate-timestamp row becomes the translation', () {
      final lines = parseEnhancedLrc(
        '[00:01.00]Original line\n[00:01.00]Translated line\n'
        '[00:02.00]Next\n',
      );
      expect(lines, hasLength(2));
      expect(lines[0].translation, 'Translated line');
      expect(lines[1].text, 'Next');
    });

    test('[tr:] row attaches regardless of its own timestamp', () {
      final lines = parseEnhancedLrc(
        '[00:01.00]Bonjour\n[00:01.50][tr:]Hello\n',
      );
      expect(lines, hasLength(1));
      expect(lines.single.translation, 'Hello');
    });

    test('[ro:] row attaches as romanization', () {
      final lines = parseEnhancedLrc(
        '[00:01.00]Line\n[00:01.50][ro:]Rainomanization\n',
      );
      expect(lines.single.romanization, 'Rainomanization');
    });

    test('headers stay untimed and in source order', () {
      final lines = parseEnhancedLrc(
        '[ti:My Song]\n[ar:Some Artist]\n[00:01.00]Line\n',
      );
      expect(lines[0].untimed, isTrue);
      expect(lines[0].startMs, untimedMs);
      expect(lines[0].text, '[ti:My Song]');
      expect(lines[2].text, 'Line');
    });

    test('timed rows sort chronologically, untimed keep their slots', () {
      final lines = parseEnhancedLrc(
        '[00:30.00]Late\nplain note\n[00:01.00]Early\n',
      );
      final texts = lines.map((l) => l.text);
      // Timed subsequence is sorted into the timed slots; the untimed
      // row keeps its middle slot.
      expect(texts, ['Early', 'plain note', 'Late']);
      final timed = [
        for (final l in lines)
          if (!l.untimed) l.startMs,
      ];
      expect(timed, [1000, 30000]);
    });

    test('plain body parses as untimed lines', () {
      final lines = parseEnhancedLrc('just some words\nsecond row');
      expect(lines.every((l) => l.untimed), isTrue);
      expect(plainTextOf(lines), 'just some words\nsecond row');
    });

    test('empty and malformed bodies never throw', () {
      expect(parseEnhancedLrc(''), isEmpty);
      expect(parseEnhancedLrc('\n\n  \n'), isEmpty);
      expect(parseEnhancedLrc('[99:99]Broken?'), hasLength(1));
      expect(parseEnhancedLrc('[offset:120]\n[00:01.00]Line'), hasLength(2));
    });

    test('stripWordTags removes only timestamp-shaped tags', () {
      expect(
        stripWordTags('[00:01.00]<00:01.00>Hi <there>'),
        '[00:01.00]Hi <there>',
      );
    });

    test('activeLyricIndex finds the last started timed line', () {
      final lines = parseEnhancedLrc(
        '[ti:Header]\n[00:01.00]One\n[00:05.00]Two\n[00:09.00]Three\n',
      );
      expect(activeLyricIndex(lines, 0), -1);
      expect(activeLyricIndex(lines, 1000), 1);
      expect(activeLyricIndex(lines, 4999), 1);
      expect(activeLyricIndex(lines, 5000), 2);
      expect(activeLyricIndex(lines, 99999), 3);
    });
  });

  group('LRCLIB scoring', () {
    final track = _track();

    Map<String, Object?> candidate({
      String trackName = 'Song One',
      String artistName = 'Artist One',
      String albumName = 'Album One',
      double duration = 200,
      Object? synced = '[00:01.00]words',
      bool instrumental = false,
    }) => {
      'trackName': trackName,
      'artistName': artistName,
      'albumName': albumName,
      'duration': duration,
      'syncedLyrics': synced,
      'plainLyrics': 'plain words',
      'instrumental': instrumental,
    };

    test('lyricsBodyOf prefers synced, falls back to plain, else null', () {
      expect(lyricsBodyOf(candidate()), '[00:01.00]words');
      expect(lyricsBodyOf(candidate(synced: '  ')), 'plain words');
      expect(lyricsBodyOf({'syncedLyrics': '', 'plainLyrics': ''}), isNull);
      expect(lyricsBodyOf(const {}), isNull);
    });

    test('normalizeLyricsField drops qualifiers and feat tails', () {
      expect(normalizeLyricsField('Song (Remastered)'), 'song');
      expect(normalizeLyricsField('Song feat. Someone'), 'song');
      expect(normalizeLyricsField('Song - Live'), 'song');
      expect(normalizeLyricsField('  THE   Song!! '), 'the song');
    });

    test('exact match needs equal title+artist and close duration', () {
      expect(isExactLyricsMatch(track, candidate()), isTrue);
      expect(isExactLyricsMatch(track, candidate(duration: 210)), isFalse);
      expect(
        isExactLyricsMatch(track, candidate(artistName: 'Other')),
        isFalse,
      );
      expect(
        isExactLyricsMatch(track, candidate(trackName: 'Different')),
        isFalse,
      );
    });

    test('perfect candidate outscores instrumental and mismatched ones', () {
      final perfect = scoreLyricsCandidate(track, candidate());
      final instrumental = scoreLyricsCandidate(
        track,
        candidate(instrumental: true),
      );
      final wrong = scoreLyricsCandidate(
        track,
        candidate(trackName: 'Completely Different', artistName: 'Nobody'),
      );
      expect(perfect, greaterThan(instrumental));
      expect(perfect, greaterThan(wrong));
      expect(instrumental, perfect - 200);
    });

    test('duration closeness and album agreement move the score', () {
      final close = scoreLyricsCandidate(
        track,
        candidate(duration: 200, albumName: 'Album One'),
      );
      final far = scoreLyricsCandidate(
        track,
        candidate(duration: 400, albumName: 'Other Album'),
      );
      expect(close, greaterThan(far));
    });

    test('text score: exact 100, containment 70, blank neutral 40', () {
      expect(lyricsTextScore('Song One', 'Song One'), 100);
      expect(lyricsTextScore('Song One', 'Song'), 70);
      expect(lyricsTextScore('', 'Song'), 40);
      expect(lyricsTextScore('Song', ''), 40);
      expect(lyricsTextScore('alpha beta', 'beta gamma'), 13);
    });
  });

  group('seekbar math', () {
    test('fraction from offset clamps and guards zero width', () {
      expect(seekFractionForOffset(50, 200), 0.25);
      expect(seekFractionForOffset(-10, 200), 0);
      expect(seekFractionForOffset(300, 200), 1);
      expect(seekFractionForOffset(50, 0), 0);
    });

    test('position from fraction rounds and clamps', () {
      expect(
        seekPositionForFraction(0.5, 200000),
        const Duration(milliseconds: 100000),
      );
      expect(
        seekPositionForFraction(1.5, 200000),
        const Duration(milliseconds: 200000),
      );
      expect(seekPositionForFraction(0.5, 0), Duration.zero);
    });

    test('playback fraction guards unknown totals', () {
      expect(playbackFraction(50000, 200000), 0.25);
      expect(playbackFraction(50000, 0), 0);
      expect(playbackFraction(300000, 200000), 1);
    });

    test('seeded bars are deterministic, ranged and id-sensitive', () {
      final a = seededBarsForId('track-a');
      final b = seededBarsForId('track-a');
      final c = seededBarsForId('track-b');
      expect(a, b);
      expect(a, isNot(c));
      expect(a, hasLength(56));
      expect(a.every((v) => v >= 0.18 && v <= 1.0), isTrue);
      expect(seededBarsForId('x', count: 8), hasLength(8));
    });

    test('barsOrSeeded prefers usable native bars, clamped', () {
      final real = [for (var i = 0; i < 80; i++) i / 40 - 0.5]; // -0.5..1.475
      final bars = barsOrSeeded(real, 'track-a');
      expect(bars, hasLength(80));
      expect(bars.first, 0);
      expect(bars.last, 1);
      expect(
        barsOrSeeded(const [0.1, 0.2], 'track-a'),
        seededBarsForId('track-a'),
      );
      expect(barsOrSeeded(null, 'track-a'), seededBarsForId('track-a'));
    });

    test('chapter ticks keep only interior starts, sorted', () {
      expect(
        chapterTickFractions([30000, 0, 10000, 200000, -5, 50000], 200000),
        [0.05, 0.15, 0.25],
      );
      expect(chapterTickFractions([1000], 0), isEmpty);
    });

    test('bookmark ticks include 0 and the exact end', () {
      expect(bookmarkTickFractions([0, 50000, 200000, 300000], 200000), [
        0,
        0.25,
        1.0,
      ]);
      expect(bookmarkTickFractions([1000], 0), isEmpty);
    });
  });

  group('queue helpers', () {
    final tracks = [
      _track(id: 'a', title: 'Alpha', artist: 'One'),
      _track(id: 'b', title: 'Beta', artist: 'Two'),
      _track(id: 'a', title: 'Alpha', artist: 'One'),
      _track(id: 'c', title: 'Gamma Rays', artist: 'Three'),
    ];

    test('blank query matches everything in order', () {
      expect(queueFilterIndices(tracks, ''), [0, 1, 2, 3]);
      expect(queueFilterIndices(tracks, '   '), [0, 1, 2, 3]);
      expect(isQueueFiltering(''), isFalse);
      expect(isQueueFiltering(' x '), isTrue);
    });

    test('query matches title or artist case-insensitively', () {
      expect(queueFilterIndices(tracks, 'ALPHA'), [0, 2]);
      expect(queueFilterIndices(tracks, 'two'), [1]);
      expect(queueFilterIndices(tracks, 'gamma'), [3]);
      expect(queueFilterIndices(tracks, 'zzz'), <int>[]);
    });

    test('visible index maps back to original indices', () {
      final visible = queueFilterIndices(tracks, 'alpha');
      expect(queueVisibleIndexOf(visible, 2), 1);
      expect(queueVisibleIndexOf(visible, 1), -1);
      expect(queueVisibleIndexOf(visible, 99), -1);
    });

    test('row keys are occurrence-unique per track id', () {
      expect(queueRowKey(tracks, 0), 'a#0');
      expect(queueRowKey(tracks, 1), 'b#0');
      expect(queueRowKey(tracks, 2), 'a#1');
      expect(queueRowKey(tracks, 3), 'c#0');
      expect(queueRowKey(tracks, 99), '');
      expect(queueRowKey(tracks, -1), '');
    });

    test('remaining sums durations after the current index', () {
      final timed = [
        _track(id: 'a', ms: 1000),
        _track(id: 'b', ms: 2000),
        _track(id: 'c', ms: 0),
        _track(id: 'd', ms: 4000),
      ];
      expect(queueRemainingMs(timed, 0), 6000);
      expect(queueRemainingMs(timed, 3), 0);
      expect(queueRemainingMs(timed, 99), 0);
    });

    test('queue names are cleaned or rejected', () {
      expect(tryCleanQueueName('  Morning Drive  '), 'Morning Drive');
      expect(tryCleanQueueName('a\tb'), 'ab');
      expect(tryCleanQueueName('   '), isNull);
      expect(tryCleanQueueName(''), isNull);
    });
  });

  group('sound gain mapping', () {
    test('device presets are complete 10-band curves', () {
      expect(
        kDeviceEqPresets.map((p) => p.name),
        containsAll([
          'Flat',
          'Rock',
          'Pop',
          'Jazz',
          'Classical',
          'Electronic',
          'Bass',
          'Treble',
          'Vocal',
        ]),
      );
      for (final preset in kDeviceEqPresets) {
        expect(preset.gains, hasLength(kCanonicalEqFrequencies.length));
      }
      expect(kCanonicalEqFrequencies, hasLength(10));
    });

    test('gainsForPreset maps canonical bands 1:1 when bands match', () {
      final rock = kDeviceEqPresets.firstWhere((p) => p.name == 'Rock');
      final mapped = gainsForPreset(
        rock,
        kCanonicalEqFrequencies,
        minDb: -15,
        maxDb: 15,
      );
      expect(mapped, rock.gains);
    });

    test('gainsForPreset picks nearest log band and clamps', () {
      final bass = kDeviceEqPresets.firstWhere((p) => p.name == 'Bass');
      // 5 device bands -> nearest canonical picks for 60/230/910/3.6k/14k
      // are the 62/250/1000/4000/16000 bands: gains 9/3/0/0/0.
      final mapped = gainsForPreset(
        bass,
        const [60, 230, 910, 3600, 14000],
        minDb: -15,
        maxDb: 15,
      );
      expect(mapped, [9, 3, 0, 0, 0]);
      final clamped = gainsForPreset(bass, const [31], minDb: -2, maxDb: 4);
      expect(clamped, [4]);
      expect(gainsForPreset(bass, const [], minDb: -15, maxDb: 15), isEmpty);
    });

    test('display gains: stored wins, live is the fallback, else zeros', () {
      const freqs = [31.0, 62.0];
      expect(
        soundBandGainsForDisplay(
          storedGains: const [3, -3],
          liveGains: const [1, 1],
          bandFrequenciesHz: freqs,
          minDb: -15,
          maxDb: 15,
        ),
        [3, -3],
      );
      expect(
        soundBandGainsForDisplay(
          storedGains: const [],
          liveGains: const [2, 2],
          bandFrequenciesHz: freqs,
          minDb: -15,
          maxDb: 15,
        ),
        [2, 2],
      );
      expect(
        soundBandGainsForDisplay(
          storedGains: const [],
          liveGains: const [],
          bandFrequenciesHz: freqs,
          minDb: -15,
          maxDb: 15,
        ),
        [0, 0],
      );
      expect(
        soundBandGainsForDisplay(
          storedGains: const [1],
          liveGains: const [],
          bandFrequenciesHz: const [],
          minDb: -15,
          maxDb: 15,
        ),
        isEmpty,
      );
    });

    test('stored canonical gains map onto fewer device bands', () {
      final mapped = mapStoredGainsToDeviceBands(
        const [5, 4, 3, 1, -1, -1, 1, 3, 4, 5],
        const [60, 230, 910, 3600, 14000],
        minDb: -15,
        maxDb: 15,
      );
      expect(mapped, [4, 1, -1, 3, 5]);
    });

    test('withBand replaces one clamped gain, ignores bad indices', () {
      expect(
        soundBandGainsWithBand(const [0, 0, 0], 1, 99, minDb: -12, maxDb: 12),
        [0, 12, 0],
      );
      expect(
        soundBandGainsWithBand(const [1, 2], 5, 3, minDb: -12, maxDb: 12),
        [1, 2],
      );
      expect(
        soundBandGainsWithBand(const [], 0, 3, minDb: -12, maxDb: 12),
        isEmpty,
      );
    });

    test('override patches merge without dropping other fields', () {
      var overrides = soundOverrideWithSpeed(null, 1.5);
      expect(overrides.speed, 1.5);
      expect(overrides.pitch, isNull);
      overrides = soundOverrideWithPitch(overrides, 0.8);
      expect(overrides.speed, 1.5);
      expect(overrides.pitch, 0.8);
      overrides = soundOverrideWithEqGains(overrides, const [1, 2]);
      expect(overrides.eqGains, [1, 2]);
      expect(overrides.speed, 1.5);
      // Resolved over a global: unset fields inherit.
      const global = SoundSettings(speed: 1.2, pitch: 1.1, volume: 0.9);
      final resolved = global.applyOverrides(overrides);
      expect(resolved.speed, 1.5);
      expect(resolved.pitch, 0.8);
      expect(resolved.volume, 0.9);
    });
  });

  group('trackHasVideo', () {
    test('youtube and device video qualify, plain audio does not', () {
      expect(trackHasVideo(_track(id: 'youtube:abc123')), isTrue);
      expect(trackHasVideo(_track(format: 'video/mp4')), isTrue);
      expect(
        trackHasVideo(_track(id: 'content://media/external/video/media/9')),
        isTrue,
      );
      expect(trackHasVideo(_track()), isFalse);
      expect(trackHasVideo(_track(id: 'server:jellyfin:x')), isFalse);
      expect(trackHasVideo(_track(id: 'radio:station1')), isFalse);
    });
  });
}
