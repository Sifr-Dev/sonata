import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/studio.dart';
import 'package:sonata/domain/nlp_mixer.dart';
import 'package:sonata/domain/smart_playlists.dart';
import 'package:sonata/domain/track.dart';

Track _t(
  String id,
  String title,
  String artist, {
  String genre = '',
  int bpm = 0,
  int year = 0,
  int ms = 180000,
  String album = '',
}) => Track(
  id,
  title,
  artist,
  album: album,
  genre: genre,
  bpm: bpm,
  year: year,
  ms: ms,
);

/// Fabricated 15-track library: classical/ambient calm cluster (three
/// Clara Reeves tracks for the diversity test), fast/slow rock with
/// the same artist, one metal, two pop (same artist), electronic,
/// acoustic, hip hop, a rare-token blues track, and a soul ballad.
/// `love` appears in three titles so its IDF is well below the
/// single-document `zebraquill`.
List<Track> _fixture() => [
  _t(
    'c1',
    'Quiet Moonlight Piano',
    'Clara Reeves',
    genre: 'Classical',
    bpm: 72,
    year: 1998,
    album: 'Nocturnes',
  ),
  _t(
    'c2',
    'Soft Rain Prelude',
    'Clara Reeves',
    genre: 'Classical',
    bpm: 68,
    year: 2005,
    album: 'Nocturnes',
  ),
  _t(
    'c3',
    'Gentle Harp Dawn',
    'Clara Reeves',
    genre: 'Classical',
    bpm: 66,
    year: 2019,
    album: 'Dawns',
  ),
  _t(
    'amb1',
    'Calm Horizons',
    'Ambient Union',
    genre: 'Ambient',
    bpm: 75,
    year: 2010,
    album: 'Horizons',
  ),
  _t(
    'j1',
    'Quiet Kind Blue',
    'The Kind Quartet',
    genre: 'Jazz',
    bpm: 95,
    year: 1985,
    album: 'Evening',
  ),
  _t(
    'r1',
    'Electric Youth',
    'Volt Avenue',
    genre: 'Rock',
    bpm: 140,
    year: 1994,
    album: 'Voltage',
  ),
  _t(
    'r2',
    'Slow Stone Ballad',
    'Volt Avenue',
    genre: 'Rock',
    bpm: 70,
    year: 1994,
    album: 'Stones',
  ),
  _t(
    'm1',
    'Iron Voltage',
    'Grinder',
    genre: 'Metal',
    bpm: 150,
    year: 2018,
    album: 'Iron',
  ),
  _t(
    'p1',
    'Sunny Love Parade',
    'Poppy Lark',
    genre: 'Pop',
    bpm: 118,
    year: 2020,
    album: 'Parade',
  ),
  _t(
    'p2',
    'Bright Celebration',
    'Poppy Lark',
    genre: 'Pop',
    bpm: 122,
    year: 2021,
    album: 'Parade',
  ),
  _t(
    'e1',
    'Neon Dancefloor',
    'Circuit Rey',
    genre: 'Electronic',
    bpm: 128,
    year: 2015,
    album: 'Neon',
  ),
  _t(
    'a1',
    'Love Letters Goodbye',
    'Sadie Vale',
    genre: 'Acoustic',
    bpm: 65,
    year: 2012,
    album: 'Letters',
  ),
  _t(
    'h1',
    'Street Rhythm Verse',
    'MC Meridian',
    genre: 'Hip Hop',
    bpm: 92,
    year: 2008,
    album: 'Streets',
  ),
  _t(
    'rare1',
    'Zebraquill Anthem',
    'Zephyr Quill',
    genre: 'Blues',
    bpm: 80,
    year: 1975,
    album: 'Zoo',
  ),
  _t(
    's1',
    'Endless Love Song',
    'Rosa Mar',
    genre: 'Soul',
    bpm: 72,
    year: 1979,
    album: 'Endless',
  ),
];

int _maxRun(List<Track> tracks) {
  var best = 0;
  var run = 0;
  String? last;
  for (final t in tracks) {
    run = t.artist == last ? run + 1 : 1;
    last = t.artist;
    if (run > best) best = run;
  }
  return best;
}

void main() {
  final tracks = _fixture();

  group('tokenizer + stemmer', () {
    test('lowercases, strips punctuation, keeps arabic + digits', () {
      expect(nlpTokens('Playing, ROCK! 90s'), ['playing', 'rock', '90s']);
      expect(nlpTokens('موسيقى هادئة!'), contains('هادئه'));
    });

    test('conservative stemmer rules', () {
      expect(nlpStem('playing'), 'play');
      expect(nlpStem('running'), 'run');
      expect(nlpStem('seeing'), 'see');
      expect(nlpStem('dances'), 'dance');
      expect(nlpStem('classes'), 'class');
      expect(nlpStem('blues'), 'blues'); // protected genre word
      expect(nlpStem('moods'), 'mood');
    });
  });

  group('TF-IDF index', () {
    test('rare token outweighs a common one', () {
      final index = LibraryIndex.build(tracks);
      expect(index.idfOf('zebraquill'), greaterThan(index.idfOf('love')));
      expect(index.containsToken('zebraquill'), isTrue);
      expect(index.containsToken('qqzzx'), isFalse);
    });

    test('rare-token query ranks its track first', () {
      final result = nlpMix(prompt: 'zebraquill', tracks: tracks);
      expect(result, isNotEmpty);
      expect(result.first.id, 'rare1');
    });

    test('signature changes with count / modified only', () {
      final index = LibraryIndex.build(tracks);
      expect(
        LibraryIndex.signatureOf(tracks),
        LibraryIndex.signatureOf(tracks),
      );
      final touched = [
        tracks.first.copyWith(modified: tracks.first.modified + 1),
        ...tracks.skip(1),
      ];
      expect(
        LibraryIndex.signatureOf(touched),
        isNot(LibraryIndex.signatureOf(tracks)),
      );
      expect(index.length, 15);
    });
  });

  group('intent + ranking', () {
    test('mood query picks the calm genre cluster', () {
      final result = nlpMix(prompt: 'calm peaceful music', tracks: tracks);
      expect(result, isNotEmpty);
      final top3 = [for (final t in result.take(3)) t.id];
      final calmish = {'c1', 'c2', 'c3', 'amb1'};
      expect(
        top3.where(calmish.contains).length,
        greaterThanOrEqualTo(2),
        reason: 'top3=$top3',
      );
      expect(result.take(3).map((t) => t.genre), isNot(contains('Metal')));
    });

    test('arabic mood word also hits the calm cluster', () {
      final result = nlpMix(prompt: 'موسيقى هادئة', tracks: tracks);
      expect(result, isNotEmpty);
      expect(
        result.first.genre,
        anyOf('Classical', 'Ambient'),
        reason: 'result=${result.map((t) => t.id).toList()}',
      );
    });

    test('negation excludes hard, even under a tempo query', () {
      final result = nlpMix(prompt: 'fast music without rock', tracks: tracks);
      expect(result, isNotEmpty);
      expect(result.map((t) => t.genre), isNot(contains('Rock')));
      expect(result.map((t) => t.id), isNot(contains('r1')));
      expect(result.every((t) => t.bpm >= 120), isTrue);
    });

    test('negated title token is excluded from a love query', () {
      final result = nlpMix(
        prompt: 'love songs without endless',
        tracks: tracks,
      );
      expect(result.map((t) => t.id), isNot(contains('s1')));
    });

    test('decade mention is a hard year filter', () {
      final result = nlpMix(prompt: '90s rock music', tracks: tracks);
      expect(result, isNotEmpty);
      expect(result.every((t) => t.year >= 1990 && t.year <= 1999), isTrue);
      expect(result.every((t) => t.genre == 'Rock'), isTrue);
    });

    test('1990s long form also filters the decade', () {
      final intent = parseNlpIntent(
        '1990s please',
        index: LibraryIndex.build(tracks),
      );
      expect(intent.yearMin, 1990);
      expect(intent.yearMax, 1999);
      expect(intent.hasSignal, isTrue);
    });

    test('tempo words are hard BPM filters', () {
      final fast = nlpMix(prompt: 'fast rock music', tracks: tracks);
      expect(fast.map((t) => t.id), ['r1']);
      final slow = nlpMix(prompt: 'slow rock music', tracks: tracks);
      expect(slow.map((t) => t.id), ['r2']);
    });

    test('like <artist> boosts that artist to the top', () {
      final result = nlpMix(
        prompt: 'play something like Volt Avenue',
        tracks: tracks,
      );
      expect(result.first.artist, 'Volt Avenue');
    });

    test('no-signal prompts return [] for fall-through', () {
      expect(nlpMix(prompt: 'blah zzzqqq nonsense', tracks: tracks), isEmpty);
      expect(nlpMix(prompt: '', tracks: tracks), isEmpty);
      expect(nlpMix(prompt: 'music please', tracks: tracks), isEmpty);
      expect(
        parseNlpIntent('blah zzz', index: LibraryIndex.build(tracks)).hasSignal,
        isFalse,
      );
    });

    test('diversity: no >2 same artist consecutively when avoidable', () {
      final result = nlpMix(prompt: 'calm music', tracks: tracks);
      expect(result, isNotEmpty);
      expect(_maxRun(result), lessThanOrEqualTo(2));
    });

    test('targetMinutes budget is respected', () {
      final result = nlpMix(
        prompt: 'calm music',
        tracks: tracks,
        targetMinutes: 4,
      );
      expect(result, isNotEmpty);
      final total = result.fold<int>(0, (sum, t) => sum + t.ms);
      expect(total, lessThanOrEqualTo(4 * 60000));
    });

    test('prompt duration is parsed when no targetMinutes given', () {
      final result = nlpMix(prompt: 'calm music for 4 minutes', tracks: tracks);
      final total = result.fold<int>(0, (sum, t) => sum + t.ms);
      expect(total, lessThanOrEqualTo(4 * 60000));
      expect(parseNlpMinutes('for 2 hours'), 120);
    });

    test('freshness demotes a just-played track within its band', () {
      const now = 1000000000000;
      final a = _t(
        'fa',
        'Same Song',
        'Alpha One',
        genre: 'Rock',
        bpm: 100,
        year: 2000,
      );
      final b = _t(
        'fb',
        'Same Song',
        'Beta Two',
        genre: 'Rock',
        bpm: 100,
        year: 2000,
      );
      final pair = [a, b];
      final plain = nlpMix(prompt: 'rock', tracks: pair, nowMs: now);
      final fresh = nlpMix(
        prompt: 'rock',
        tracks: pair,
        nowMs: now,
        listens: {'fa': ListenAgg(count: 3, seconds: 500, lastMs: now)},
      );
      // Identical base scores: order is the id tie-break without
      // listens, and the demoted 'fa' drops behind 'fb' with them.
      expect(plain.first.id, 'fa');
      expect(fresh.first.id, 'fb');
    });
  });

  group('Studio tier-0 compatibility', () {
    test('Arranger.arrange accepts nlpMix output within budget', () {
      final offline = nlpMix(prompt: 'calm music', tracks: tracks);
      expect(offline, isNotEmpty);
      final arranged = Arranger.arrange((
        terms: const <String>[],
        minutes: 4,
        before: 0,
        ai: false,
      ), offline);
      final total = arranged.fold<int>(0, (sum, t) => sum + t.ms);
      expect(total, lessThanOrEqualTo(4 * 60000));
      expect(_maxRun(arranged), lessThanOrEqualTo(1));
    });
  });
}
