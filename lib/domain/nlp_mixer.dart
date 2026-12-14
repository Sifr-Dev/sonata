import 'dart:math' as math;

import 'smart_playlists.dart' show ListenAgg;
import 'track.dart';

/// Offline, rule-based NLP mixer (Studio tier-0, clean-room).
///
/// Pure Dart: no Flutter, no I/O, no network, no LLM. Turns a free-text
/// prompt ("calm piano, no metal, fast 90s songs") into a ranked local
/// playlist using a small TF-IDF index over the device library.
///
/// ## Pipeline
///
/// 1. Tokenize (lowercase, punctuation stripped, light Arabic
///    normalization) and stem conservatively.
/// 2. Parse intent: moods (hand-authored synonym table, EN + common AR),
///    explicit genres, negation (hard exclude), tempo words (BPM ranges),
///    decade mentions (year ranges), `like <artist/song>` boosts, and a
///    duration (`45 minutes` / `ساعة`).
/// 3. Score with TF-IDF cosine over title+artist+album+genre+folder,
///    apply expressed constraints as HARD filters, bucket scores into
///    relevance bands by quantile, then order within each band with a
///    small freshness demotion and greedy same-artist avoidance.
///    Freshness/diversity never pull a lower-band track above a
///    higher-band track.
///
/// ## Signal rule
///
/// [nlpMix] returns `[]` unless the prompt carries signal: a recognized
/// mood, a tempo or decade constraint, or at least one positive /
/// boosted / genre token present in the library vocabulary. Negation
/// alone is not signal, and gibberish with no vocabulary hit falls
/// through to the next planner in the Studio chain. Constraint-only
/// prompts (e.g. "fast", "90s") still rank: tracks satisfying every
/// hard constraint get a small floor score so they can be ordered by
/// diversity/freshness.
///
/// ## Limits (v1, deliberate)
///
/// * Stemmer is suffix-only (`-ing/-ed/-es/-s`, conservative lengths,
///   double-letter undoubling, no Arabic stemming). It conflates some
///   forms (`running`->`run`) and misses irregular ones (`better`).
/// * Negation scopes to the next content token (`no X`, `without X`,
///   `not X`, `لا X`, `بدون X`); "anything but X" / lists are not parsed.
/// * Minute/tempo/decade numbers are read from the first match only.
/// * Hard filters exclude unknown metadata: a tempo/decade/genre query
///   drops tracks with `bpm == 0` / `year == 0` / mismatched genre
///   rather than guessing. If everything is unknown the result is `[]`
///   and the Studio chain continues — never a fabricated offline mix.
/// * Mood expansion is soft text evidence only (synonym -> likely
///   genre/title words in the library), not audio-feature analysis.
/// * `like <...>` boosts at most the next 3 content tokens.

/// English + Arabic stopwords (stored normalized; see [_normalize]).
final Set<String> nlpStopwords = <String>{
  ..._stopEn,
  ..._normalizedSet(const [
    'من',
    'إلى',
    'في',
    'على',
    'أن',
    'إن',
    'مع',
    'هذا',
    'هذه',
    'أي',
    'شيء',
    'موسيقى',
    'أغنية',
    'أغاني',
    'شغل',
    'لي',
    'لنا',
    'ما',
  ]),
};

const Set<String> _stopEn = {
  'a',
  'an',
  'the',
  'and',
  'or',
  'but',
  'with',
  'for',
  'to',
  'of',
  'in',
  'on',
  'at',
  'by',
  'from',
  'some',
  'any',
  'all',
  'play',
  'playing',
  'played',
  'music',
  'song',
  'songs',
  'track',
  'tracks',
  'tune',
  'tunes',
  'playlist',
  'mix',
  'mixtape',
  'make',
  'give',
  'me',
  'please',
  'i',
  'you',
  'we',
  'want',
  'wants',
  'need',
  'needs',
  'something',
  'anything',
  'stuff',
  'listen',
  'listening',
  'hear',
  'let',
  'lets',
  'just',
  'really',
  'very',
  'so',
  'now',
  'min',
  'mins',
  'minute',
  'minutes',
  'hour',
  'hours',
  'before',
  'after',
};

final Set<String> _negators = <String>{
  'no',
  'not',
  'without',
  'never',
  'dont',
  'non',
  'exclude',
  'excluding',
  ..._normalizedSet(const ['لا', 'بدون', 'غير', 'دون']),
};

final Set<String> _fastTempo = <String>{
  'fast',
  'quick',
  'speedy',
  'rapid',
  'uptempo',
  ..._normalizedSet(const ['سريع', 'سريعة', 'سريعا']),
};

final Set<String> _slowTempo = <String>{
  'slow',
  'slowed',
  'downtempo',
  ..._normalizedSet(const ['بطيء', 'بطيئة', 'بطيئا']),
};

const Map<String, int> _decadeWordsEn = {
  'nineties': 1990,
  'eighties': 1980,
  'seventies': 1970,
  'sixties': 1960,
  'fifties': 1950,
  'forties': 1940,
  'thirties': 1930,
  'twenties': 1920,
  'noughties': 2000,
};

final Map<String, int> _decadeWords = <String, int>{
  ..._decadeWordsEn,
  for (final e in const <String, int>{
    'تسعينيات': 1990,
    'ثمانينيات': 1980,
    'سبعينيات': 1970,
    'ستينيات': 1960,
  }.entries)
    _normalize(e.key): e.value,
};

/// Hand-authored mood table: canonical id -> English synonyms, Arabic
/// equivalents (common moods only), and soft expansion terms matched
/// against library text (genre/title/artist/album/folder tokens).
const Map<String, ({List<String> en, List<String> ar, List<String> expand})>
_moodTable = {
  'calm': (
    en: ['calm', 'relaxing', 'relaxed', 'soothing', 'quiet', 'peaceful'],
    ar: ['هادئ', 'هادئة', 'هدوء', 'مطمئن'],
    expand: [
      'calm',
      'quiet',
      'gentle',
      'soft',
      'ambient',
      'classical',
      'piano',
      'acoustic',
      'lofi',
    ],
  ),
  'sad': (
    en: ['sad', 'melancholy', 'melancholic', 'sorrowful', 'downcast', 'blue'],
    ar: ['حزين', 'حزينة', 'حزن', 'كئيب'],
    expand: [
      'sad',
      'melancholy',
      'piano',
      'acoustic',
      'ballad',
      'slow',
      'lonely',
    ],
  ),
  'happy': (
    en: ['happy', 'cheerful', 'joyful', 'joyous', 'glad'],
    ar: ['سعيد', 'سعيدة', 'سعادة', 'فرح', 'مبتهج'],
    expand: ['happy', 'cheerful', 'sunny', 'pop', 'upbeat', 'joyful'],
  ),
  'energetic': (
    en: ['energetic', 'energy', 'pumped', 'hyped', 'dynamic'],
    ar: ['نشيط', 'نشيطة', 'طاقة', 'حماس'],
    expand: [
      'energetic',
      'dance',
      'electronic',
      'pop',
      'rock',
      'edm',
      'upbeat',
    ],
  ),
  'sleepy': (
    en: ['sleepy', 'drowsy', 'bedtime', 'lullaby', 'nap', 'tired'],
    ar: ['نعسان', 'نعسانة', 'نوم', 'مهدئ'],
    expand: ['sleepy', 'lullaby', 'ambient', 'piano', 'soft', 'calm'],
  ),
  'romantic': (
    en: ['romantic', 'romance', 'love', 'loving', 'intimate', 'affectionate'],
    ar: ['رومانسي', 'رومانسية', 'حب', 'عشق'],
    expand: ['love', 'romantic', 'ballad', 'soul', 'slow', 'tender'],
  ),
  'angry': (
    en: ['angry', 'anger', 'furious', 'rage', 'mad'],
    ar: ['غاضب', 'غاضبة', 'غضب'],
    expand: ['angry', 'metal', 'rock', 'punk', 'aggressive', 'hardcore'],
  ),
  'focused': (
    en: ['focused', 'focus', 'concentration', 'study', 'studying', 'work'],
    ar: ['مركز', 'تركيز', 'دراسة', 'مذاكرة'],
    expand: ['focus', 'study', 'classical', 'ambient', 'piano', 'instrumental'],
  ),
  'workout': (
    en: ['workout', 'gym', 'exercise', 'training', 'fitness', 'running'],
    ar: ['تمرين', 'رياضة', 'جري', 'تدريب'],
    expand: ['workout', 'gym', 'dance', 'electronic', 'energetic', 'pop'],
  ),
  'party': (
    en: [
      'party',
      'dance',
      'dancing',
      'club',
      'fiesta',
      'celebrate',
      'celebration',
    ],
    ar: ['حفلة', 'رقص', 'احتفال'],
    expand: [
      'party',
      'dance',
      'pop',
      'electronic',
      'disco',
      'funk',
      'celebration',
    ],
  ),
  'nostalgic': (
    en: ['nostalgic', 'nostalgia', 'reminiscent', 'vintage', 'oldies'],
    ar: ['حنين', 'نوستالجيا'],
    expand: ['nostalgic', 'vintage', 'oldies', 'classic', 'ballad'],
  ),
  'dreamy': (
    en: ['dreamy', 'dream', 'ethereal', 'floating', 'airy'],
    ar: ['حالم', 'أحلام'],
    expand: ['dreamy', 'ethereal', 'ambient', 'dream', 'soft'],
  ),
  'dark': (
    en: ['dark', 'darkness', 'shadowy', 'morbid', 'grim'],
    ar: ['مظلم', 'ظلام', 'قاتم'],
    expand: ['dark', 'metal', 'electronic', 'moody', 'gothic'],
  ),
  'uplifting': (
    en: ['uplifting', 'inspiring', 'inspired', 'motivational'],
    ar: ['ملهم', 'ملهمة'],
    expand: ['uplifting', 'happy', 'pop', 'hopeful', 'bright'],
  ),
  'lonely': (
    en: ['lonely', 'loneliness', 'alone', 'solitary', 'isolated'],
    ar: ['وحيد', 'وحيدة', 'وحدة'],
    expand: ['lonely', 'alone', 'sad', 'acoustic', 'ballad', 'piano'],
  ),
  'epic': (
    en: ['epic', 'grand', 'majestic', 'powerful', 'heroic', 'cinematic'],
    ar: ['ملحمي', 'عظيم', 'أسطوري'],
    expand: ['epic', 'cinematic', 'orchestral', 'classical', 'soundtrack'],
  ),
  'funky': (
    en: ['funky', 'groovy', 'funk'],
    ar: [],
    expand: ['funky', 'funk', 'disco', 'soul', 'groove'],
  ),
  'soulful': (
    en: ['soulful', 'sincere'],
    ar: ['صادق'],
    expand: ['soulful', 'soul', 'ballad', 'blues', 'romantic'],
  ),
  'playful': (
    en: ['playful', 'fun', 'whimsical', 'cheeky'],
    ar: ['مرح', 'لعوب'],
    expand: ['playful', 'fun', 'pop', 'happy', 'bright'],
  ),
  'mysterious': (
    en: ['mysterious', 'mystery', 'secret', 'intrigue', 'enigmatic'],
    ar: ['غامض', 'غموض', 'سري'],
    expand: ['mysterious', 'dark', 'ambient', 'jazz', 'cinematic'],
  ),
  'hopeful': (
    en: ['hopeful', 'hope', 'optimistic', 'positive'],
    ar: ['متفائل', 'أمل'],
    expand: ['hopeful', 'happy', 'uplifting', 'bright', 'pop'],
  ),
  'tense': (
    en: ['tense', 'tension', 'anxious', 'anxiety', 'suspense', 'nervous'],
    ar: ['متوتر', 'توتر', 'قلق'],
    expand: ['tense', 'dark', 'cinematic', 'electronic', 'suspense'],
  ),
  'chill': (
    en: ['chill', 'chilled', 'laidback', 'mellow'],
    ar: ['مسترخي', 'استرخاء'],
    expand: ['chill', 'lofi', 'ambient', 'acoustic', 'soft', 'calm'],
  ),
  'bright': (
    en: ['bright', 'brilliant', 'radiant', 'vivid'],
    ar: ['مشرق', 'مضيء'],
    expand: ['bright', 'happy', 'pop', 'sunny', 'cheerful'],
  ),
  'emotional': (
    en: ['emotional', 'emotion', 'feeling', 'feelings'],
    ar: ['عاطفي', 'مشاعر'],
    expand: ['emotional', 'ballad', 'soul', 'romantic', 'piano'],
  ),
  'adventurous': (
    en: ['adventurous', 'adventure', 'explorer', 'wild', 'escape'],
    ar: ['مغامرة', 'مغامر'],
    expand: ['adventurous', 'epic', 'rock', 'folk', 'cinematic'],
  ),
  'lively': (
    en: ['lively', 'vibrant', 'vivacious', 'spirited'],
    ar: ['حيوي', 'نشاط'],
    expand: ['lively', 'energetic', 'pop', 'dance', 'happy'],
  ),
  'moody': (
    en: ['moody', 'mood', 'brooding', 'sullen'],
    ar: ['متقلب', 'مزاج'],
    expand: ['moody', 'dark', 'sad', 'jazz', 'blues'],
  ),
  'aggressive': (
    en: ['aggressive', 'aggression', 'fierce', 'intense', 'hardcore'],
    ar: ['عدواني', 'عنيف'],
    expand: ['aggressive', 'metal', 'rock', 'punk', 'hardcore'],
  ),
  'serene': (
    en: ['serene', 'serenity', 'tranquil', 'tranquillity'],
    ar: ['ساكن', 'سكون'],
    expand: ['serene', 'calm', 'ambient', 'classical', 'piano'],
  ),
};

final Map<String, String> _moodByToken = _buildMoodLookup();

Map<String, String> _buildMoodLookup() {
  final out = <String, String>{};
  for (final entry in _moodTable.entries) {
    for (final syn in entry.value.en) {
      out.putIfAbsent(nlpStem(syn), () => entry.key);
    }
    for (final syn in entry.value.ar) {
      out.putIfAbsent(_normalize(syn), () => entry.key);
    }
  }
  return Map.unmodifiable(out);
}

// --- Tokenization / stemming ------------------------------------------------

/// Lowercase, punctuation-stripped, light Arabic normalization
/// (tatweel/diacritics removed, alef variants folded, `ى`->`ي`,
/// `ة`->`ه`). Applied identically to prompts and library text, so
/// `هادئة` and `هادئه` tokenize the same. English apostrophes are
/// dropped (`don't` -> `dont`) so negators survive.
String _normalize(String text) => text
    .toLowerCase()
    .replaceAll('ـ', '')
    .replaceAll(RegExp(r'[ً-ٰٟ]'), '')
    .replaceAll("'", '')
    .replaceAll('’', '')
    .replaceAll(RegExp(r'[إأآ]'), 'ا')
    .replaceAll('ى', 'ي')
    .replaceAll('ة', 'ه');

Set<String> _normalizedSet(Iterable<String> words) => {
  for (final w in words) _normalize(w),
};

/// Raw normalized tokens: punctuation split away, empty and
/// single-letter tokens dropped (digits kept, `90s` kept). No stemming
/// or stopword filtering — see [nlpStem].
List<String> nlpTokens(String text) =>
    _normalize(text)
        .split(RegExp(r'[^a-z0-9\u0600-\u06FF]+'))
        .where((t) => t.length > 1 || RegExp(r'^[0-9]$').hasMatch(t))
        .toList();

const Set<String> _stemProtection = {'blues', 'jazz', 'series'};

/// Conservative suffix stemmer. Limits: `-ing` needs length >= 6,
/// `-ed/-ies` >= 5, `-s` >= 4 (never `ss/us/is`); doubled consonants
/// undouble after `-ing/-ed` (`running`->`run`, `seeing`->`see`).
/// Arabic and non-letter tokens pass through; known genre words
/// ([_stemProtection]) are never stripped.
String nlpStem(String token) {
  final t = _normalize(token);
  if (t.isEmpty ||
      _stemProtection.contains(t) ||
      !RegExp(r'^[a-z]+$').hasMatch(t)) {
    return t;
  }
  String undouble(String s) {
    if (s.length >= 2 &&
        s[s.length - 1] == s[s.length - 2] &&
        !'aeiou'.contains(s[s.length - 1])) {
      return s.substring(0, s.length - 1);
    }
    return s;
  }

  if (t.length >= 6 && t.endsWith('ing')) {
    return undouble(t.substring(0, t.length - 3));
  }
  if (t.length >= 5 && t.endsWith('ied')) {
    return '${t.substring(0, t.length - 3)}y';
  }
  if (t.length >= 5 && t.endsWith('ed')) {
    return undouble(t.substring(0, t.length - 2));
  }
  if (t.length >= 5 && t.endsWith('ies')) {
    return '${t.substring(0, t.length - 3)}y';
  }
  if (t.length >= 6 &&
      (t.endsWith('sses') ||
          t.endsWith('xes') ||
          t.endsWith('zes') ||
          t.endsWith('ches') ||
          t.endsWith('shes'))) {
    return t.substring(0, t.length - 2);
  }
  if (t.length >= 4 &&
      t.endsWith('s') &&
      !t.endsWith('ss') &&
      !t.endsWith('us') &&
      !t.endsWith('is')) {
    return t.substring(0, t.length - 1);
  }
  return t;
}

/// Requested duration in minutes from [prompt] (`45 minutes`,
/// `1 hour`, `ساعة`, `دقائق`), clamped to 240 like Studio plans.
/// 0 when unspecified. First match only.
int parseNlpMinutes(String prompt) {
  final lower = _normalize(prompt);
  final minutes = RegExp(r'(\d+)\s*(?:min|minute|minutes|دقيقه|دقائق)')
      .firstMatch(lower);
  if (minutes != null) {
    return int.parse(minutes.group(1)!).clamp(0, 240);
  }
  final hours = RegExp(r'(\d+)\s*(?:hours?|hrs?|ساعه|ساعات)').firstMatch(lower);
  if (hours != null) {
    return (int.parse(hours.group(1)!) * 60).clamp(0, 240);
  }
  return 0;
}

// --- TF-IDF library index -----------------------------------------------------

/// TF-IDF index over a library snapshot, keyed by [Track.id].
///
/// Documents are title+artist+album+genre+folder tokens with field
/// weights (title/artist 3, album/genre 2, folder 1), so a title hit
/// outweighs a folder hit like the existing offline scorer. Stopwords
/// never enter the vocabulary.
///
/// Build once per library change and reuse: compare [signatureOf]
/// (count + sum of `modified`, a cheap collision-prone cache key —
/// fine for "did the library change since last prompt", not a
/// content hash) against the signature the index was built from.
class LibraryIndex {
  LibraryIndex._({
    required this.tracks,
    required this.idf,
    required this.docTf,
    required this.docNorms,
    required this.docStems,
    required this.genreStemsByTrack,
    required this.genres,
    required this.genreStems,
  });

  /// De-duplicated tracks the index was built from.
  final List<Track> tracks;

  /// Stem -> inverse document frequency (always >= 1).
  final Map<String, double> idf;

  /// Track id -> stem -> field-weighted term frequency.
  final Map<String, Map<String, double>> docTf;

  /// Track id -> L2 norm of its TF-IDF vector.
  final Map<String, double> docNorms;

  /// Track id -> all stems in its document.
  final Map<String, Set<String>> docStems;

  /// Track id -> stems of its genre field (empty when unknown).
  final Map<String, Set<String>> genreStemsByTrack;

  /// Distinct normalized genre strings present in the library.
  final Set<String> genres;

  /// Union of [genreStemsByTrack] values.
  final Set<String> genreStems;

  /// All indexed stems.
  Set<String> get vocabulary => idf.keys.toSet();

  int get length => tracks.length;

  /// Cheap cache key: track count folded with the sum of
  /// [Track.modified] stamps. Equal arrays give equal signatures;
  /// collisions across different libraries are possible by design.
  static int signatureOf(List<Track> tracks) {
    var sum = 0;
    for (final t in tracks) {
      sum = (sum + t.modified) & 0xffffffff;
    }
    return (tracks.length * 1000003 ^ sum) & 0xffffffff;
  }

  factory LibraryIndex.build(List<Track> input) {
    final tracks = List<Track>.unmodifiable(unique(input));
    final df = <String, int>{};
    final docTf = <String, Map<String, double>>{};
    final docStems = <String, Set<String>>{};
    final genreStemsByTrack = <String, Set<String>>{};
    final genres = <String>{};
    final genreStems = <String>{};

    void addTokens(Map<String, double> weights, String text, double w) {
      for (final tok in nlpTokens(text)) {
        if (nlpStopwords.contains(tok)) continue;
        final stem = nlpStem(tok);
        weights[stem] = (weights[stem] ?? 0) + w;
      }
    }

    for (final t in tracks) {
      final weights = <String, double>{};
      addTokens(weights, t.title, 3);
      addTokens(weights, t.artist, 3);
      addTokens(weights, t.album, 2);
      addTokens(weights, t.genre, 2);
      addTokens(weights, t.folder, 1);
      docTf[t.id] = Map.unmodifiable(weights);
      docStems[t.id] = Set.unmodifiable(weights.keys);
      for (final stem in weights.keys) {
        df[stem] = (df[stem] ?? 0) + 1;
      }
      final trackGenres = <String>{
        for (final tok in nlpTokens(t.genre))
          if (!nlpStopwords.contains(tok)) nlpStem(tok),
      };
      genreStemsByTrack[t.id] = Set.unmodifiable(trackGenres);
      genreStems.addAll(trackGenres);
      if (t.genre.trim().isNotEmpty) {
        genres.add(_normalize(t.genre.trim()));
      }
    }

    final n = tracks.length;
    final idf = <String, double>{
      for (final e in df.entries) e.key: math.log((n + 1) / (e.value + 1)) + 1,
    };
    final docNorms = <String, double>{
      for (final t in tracks)
        t.id: math.sqrt(
          docTf[t.id]!.entries.fold<double>(
            0,
            (sum, e) => sum + math.pow(e.value * (idf[e.key] ?? 1), 2),
          ),
        ),
    };

    return LibraryIndex._(
      tracks: tracks,
      idf: Map.unmodifiable(idf),
      docTf: Map.unmodifiable(docTf),
      docNorms: Map.unmodifiable(docNorms),
      docStems: Map.unmodifiable(docStems),
      genreStemsByTrack: Map.unmodifiable(genreStemsByTrack),
      genres: Set.unmodifiable(genres),
      genreStems: Set.unmodifiable(genreStems),
    );
  }

  /// Whether [rawToken] (stemmed here) is in the library vocabulary.
  bool containsToken(String rawToken) => idf.containsKey(nlpStem(rawToken));

  /// IDF of [rawToken] (stemmed here); unseen tokens get the maximum
  /// IDF, since a rare-or-absent term carries the most information.
  double idfOf(String rawToken) =>
      idf[nlpStem(rawToken)] ?? idf[rawToken] ?? math.log(length + 1) + 1;

  /// TF-IDF cosine of [queryWeights] (stem -> weight) against one
  /// document. Returns 0 for unknown tracks / zero norms.
  double cosine(String trackId, Map<String, double> queryWeights) {
    final doc = docTf[trackId];
    final norm = docNorms[trackId] ?? 0;
    if (doc == null || norm == 0) return 0;
    var dot = 0.0;
    var qNormSq = 0.0;
    for (final e in queryWeights.entries) {
      final q = e.value * (idf[e.key] ?? (math.log(length + 1) + 1));
      qNormSq += q * q;
      final tf = doc[e.key];
      if (tf != null) dot += q * tf * (idf[e.key] ?? 1);
    }
    if (qNormSq == 0) return 0;
    return dot / (math.sqrt(qNormSq) * norm);
  }
}

// --- Intent parsing -----------------------------------------------------------

/// Parsed prompt intent. See the library doc for the signal rule.
class NlpIntent {
  const NlpIntent({
    required this.positiveStems,
    required this.boostedStems,
    required this.negatedStems,
    required this.moodIds,
    required this.positiveGenres,
    required this.positiveGenreStems,
    required this.bpmMin,
    required this.bpmMax,
    required this.yearMin,
    required this.yearMax,
    required this.minutes,
    required this.hasSignal,
  });

  /// Content stems (moods, genres, artists, titles…) in prompt order.
  final List<String> positiveStems;

  /// Stems after `like`/`similar`, boosted heavily in scoring.
  final Set<String> boostedStems;

  /// Stems excluded by negation — hard filter.
  final Set<String> negatedStems;

  /// Canonical mood ids recognized in the prompt.
  final Set<String> moodIds;

  /// Explicit genre strings matched against the library (raw lower).
  final Set<String> positiveGenres;

  /// Stems of [positiveGenres] plus genre-token hits — hard filter.
  final Set<String> positiveGenreStems;

  /// Inclusive tempo bounds from tempo words / `NNN bpm`; null = open.
  final int? bpmMin;
  final int? bpmMax;

  /// Inclusive year bounds from a decade mention; null = open.
  final int? yearMin;
  final int? yearMax;

  /// Duration requested in the prompt, 0 = unspecified.
  final int minutes;

  /// Mood, tempo, decade, or a vocabulary hit — see library doc.
  final bool hasSignal;

  bool get hasTempo => bpmMin != null || bpmMax != null;
  bool get hasDecade => yearMin != null || yearMax != null;

  /// Expressed hard constraints a track can satisfy with no lexical
  /// evidence (tempo/decade/genre floor-score path).
  bool get hasConstraints =>
      hasTempo || hasDecade || positiveGenreStems.isNotEmpty;
}

bool _isDecadeToken(String tok) => RegExp(r'^(\d{4}|\d{2})s$').hasMatch(tok);

int? _decadeStart(String promptLower, List<String> tokens) {
  final four = RegExp(r'(\d{4})s\b').firstMatch(promptLower);
  if (four != null) {
    final y = int.parse(four.group(1)!);
    return y - y % 10;
  }
  final two = RegExp(r'(?:^|[^\d])(\d{2})s\b').firstMatch(promptLower);
  if (two != null) {
    final yy = int.parse(two.group(1)!);
    return yy < 30 ? 2000 + yy : 1900 + yy;
  }
  for (final tok in tokens) {
    final start = _decadeWords[tok];
    if (start != null) return start;
  }
  return null;
}

/// Parse [prompt] into an [NlpIntent]. Pass [index] for genre hits and
/// the full signal rule; without it only mood/tempo/decade signal.
NlpIntent parseNlpIntent(String prompt, {LibraryIndex? index}) {
  final tokens = nlpTokens(prompt);
  final lower = _normalize(prompt);

  // Negation: next content token after a negator (within 3 slots so
  // stopwords between negator and target, "without any rock", work).
  final negatedRaw = <String>{};
  for (var i = 0; i < tokens.length; i++) {
    if (!_negators.contains(tokens[i])) continue;
    var j = i + 1;
    while (j < tokens.length &&
        j <= i + 3 &&
        nlpStopwords.contains(tokens[j])) {
      j++;
    }
    if (j < tokens.length && j <= i + 3) negatedRaw.add(tokens[j]);
  }
  final negatedStems = {for (final t in negatedRaw) nlpStem(t)};

  bool isNegated(String tok) => negatedRaw.contains(tok);

  // Tempo: explicit words (never when negated — "not fast" does not
  // invert to slow, it just drops the tempo constraint) and `NNN bpm`.
  int? bpmMin;
  int? bpmMax;
  void tighten(int? lo, int? hi) {
    if (lo != null) bpmMin = bpmMin == null || lo > bpmMin! ? lo : bpmMin;
    if (hi != null) bpmMax = bpmMax == null || hi < bpmMax! ? hi : bpmMax;
  }

  for (var i = 0; i < tokens.length; i++) {
    final tok = tokens[i];
    if (isNegated(tok)) continue;
    if (_fastTempo.contains(tok)) tighten(120, null);
    if (_slowTempo.contains(tok)) tighten(null, 90);
    if (tok == 'moderate' || tok == 'medium' || tok == 'midtempo') {
      tighten(91, 119);
    }
    if (tok == 'high' && i + 1 < tokens.length && tokens[i + 1] == 'tempo') {
      tighten(120, null);
    }
    if (tok == 'low' && i + 1 < tokens.length && tokens[i + 1] == 'tempo') {
      tighten(null, 90);
    }
  }
  final bpmMatch = RegExp(r'(\d{2,3})\s*bpm').firstMatch(lower);
  if (bpmMatch != null) {
    final target = int.parse(bpmMatch.group(1)!);
    tighten(target - 15, target + 15);
  }

  // Decade.
  final decadeStart = _decadeStart(lower, tokens);
  final yearMin = decadeStart;
  final yearMax = decadeStart == null ? null : decadeStart + 9;

  // Like-boost: next 3 content tokens after like/similar.
  final boostedRaw = <String>{};
  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i] != 'like' && tokens[i] != 'similar') continue;
    var taken = 0;
    for (var j = i + 1; j < tokens.length && taken < 3; j++) {
      final t = tokens[j];
      if (nlpStopwords.contains(t) || _negators.contains(t)) continue;
      if (isNegated(t)) continue;
      boostedRaw.add(t);
      taken++;
    }
  }
  final boostedStems = {for (final t in boostedRaw) nlpStem(t)};

  // Moods.
  final moodIds = <String>{};
  for (final tok in tokens) {
    if (isNegated(tok) || nlpStopwords.contains(tok)) continue;
    final mood = _moodByToken[nlpStem(tok)] ?? _moodByToken[tok];
    if (mood != null) moodIds.add(mood);
  }

  // Genres: whole-string (word-boundary) match for multiword genres,
  // plus per-token genre-vocabulary hits.
  final positiveGenres = <String>{};
  final positiveGenreStems = <String>{};
  if (index != null) {
    for (final genre in index.genres) {
      if (genre.length < 3) continue;
      final pattern = RegExp(
        r'(?:^|[^a-z0-9\u0600-\u06FF])' +
            RegExp.escape(genre) +
            r'(?:[^a-z0-9\u0600-\u06FF]|$)',
      );
      if (!pattern.hasMatch(lower)) continue;
      final stems = {
        for (final t in nlpTokens(genre))
          if (!nlpStopwords.contains(t)) nlpStem(t),
      };
      if (stems.any(negatedStems.contains)) continue;
      positiveGenres.add(genre);
      positiveGenreStems.addAll(stems);
    }
    for (final tok in tokens) {
      if (isNegated(tok) || nlpStopwords.contains(tok)) continue;
      final stem = nlpStem(tok);
      if (index.genreStems.contains(stem)) positiveGenreStems.add(stem);
    }
  }

  // Positive content stems.
  final positiveStems = <String>[];
  final seen = <String>{};
  for (final tok in tokens) {
    if (nlpStopwords.contains(tok) ||
        _negators.contains(tok) ||
        isNegated(tok) ||
        tok == 'like' ||
        tok == 'similar' ||
        _fastTempo.contains(tok) ||
        _slowTempo.contains(tok) ||
        tok == 'moderate' ||
        tok == 'medium' ||
        tok == 'midtempo' ||
        _decadeWords.containsKey(tok) ||
        _isDecadeToken(tok) ||
        RegExp(r'^\d+$').hasMatch(tok)) {
      continue;
    }
    final stem = nlpStem(tok);
    if (seen.add(stem)) positiveStems.add(stem);
  }

  final vocabHit =
      index != null &&
      (positiveStems.any(index.idf.containsKey) ||
          boostedStems.any(index.idf.containsKey) ||
          positiveGenreStems.any(index.idf.containsKey));
  final hasSignal =
      moodIds.isNotEmpty ||
      bpmMin != null ||
      bpmMax != null ||
      decadeStart != null ||
      vocabHit;

  return NlpIntent(
    positiveStems: List.unmodifiable(positiveStems),
    boostedStems: Set.unmodifiable(boostedStems),
    negatedStems: Set.unmodifiable(negatedStems),
    moodIds: Set.unmodifiable(moodIds),
    positiveGenres: Set.unmodifiable(positiveGenres),
    positiveGenreStems: Set.unmodifiable(positiveGenreStems),
    bpmMin: bpmMin,
    bpmMax: bpmMax,
    yearMin: yearMin,
    yearMax: yearMax,
    minutes: parseNlpMinutes(prompt),
    hasSignal: hasSignal,
  );
}

// --- Ranking ------------------------------------------------------------------

class _Scored {
  _Scored(this.track, this.score, this.adjusted);
  final Track track;
  final double score;
  double adjusted;
  int band = 2;
}

double _quantile(List<double> sortedAsc, double q) {
  if (sortedAsc.isEmpty) return 0;
  if (sortedAsc.length == 1) return sortedAsc.first;
  final pos = q * (sortedAsc.length - 1);
  final lo = pos.floor();
  final hi = pos.ceil();
  if (lo == hi) return sortedAsc[lo];
  final frac = pos - lo;
  return sortedAsc[lo] * (1 - frac) + sortedAsc[hi] * frac;
}

/// Rank [tracks] for [prompt] with the offline NLP mixer.
///
/// Returns `[]` when the prompt has no signal (see library doc) so a
/// caller can fall through to the next planner. [targetMinutes] is the
/// duration budget; null parses it from the prompt (0 = unlimited,
/// as is an explicit 0). Tracks with unknown duration are skipped
/// under a budget, mirroring `Arranger.arrange`. [listens] freshness
/// only demotes recently played tracks *within* a relevance band
/// (<1 day: x0.85, <7 days: x0.93, <30 days: x0.97; inject [nowMs]
/// for reproducible tests). Live/radio tracks are excluded.
/// Pass a prebuilt [index] to reuse a cached [LibraryIndex].
List<Track> nlpMix({
  required String prompt,
  required List<Track> tracks,
  Map<String, ListenAgg>? listens,
  int? targetMinutes,
  int maxResults = 60,
  LibraryIndex? index,
  int? nowMs,
}) {
  if (prompt.trim().isEmpty || tracks.isEmpty || maxResults <= 0) {
    return const <Track>[];
  }
  final idx = index ?? LibraryIndex.build(tracks);
  if (idx.length == 0) return const <Track>[];
  final intent = parseNlpIntent(prompt, index: idx);
  if (!intent.hasSignal) return const <Track>[];

  // Query vector: positives 1.0, genre stems +0.5, mood expansions
  // 0.7, tempo expansions 0.4, like-boosts +3.0 (heavy).
  final query = <String, double>{};
  void add(String stem, double w) => query[stem] = (query[stem] ?? 0) + w;
  for (final s in intent.positiveStems) {
    add(s, 1.0);
  }
  for (final s in intent.positiveGenreStems) {
    add(s, 0.5);
  }
  for (final mood in intent.moodIds) {
    add(mood, 0.5);
    for (final term in _moodTable[mood]?.expand ?? const <String>[]) {
      add(nlpStem(term), 0.7);
    }
  }
  if (intent.bpmMin != null && intent.bpmMin! >= 120) {
    for (final term in const ['energetic', 'dance', 'upbeat']) {
      add(nlpStem(term), 0.4);
    }
  } else if (intent.bpmMax != null && intent.bpmMax! <= 90) {
    for (final term in const ['calm', 'slow', 'ballad']) {
      add(nlpStem(term), 0.4);
    }
  }
  for (final s in intent.boostedStems) {
    add(s, 3.0);
  }

  final candidates = <_Scored>[];
  for (final t in idx.tracks) {
    if (t.live) continue;
    final docStems = idx.docStems[t.id] ?? const <String>{};
    // Hard: negation.
    if (intent.negatedStems.isNotEmpty &&
        docStems.intersection(intent.negatedStems).isNotEmpty) {
      continue;
    }
    // Hard: explicit genre (genre field, or any field when the
    // genre field is unknown).
    if (intent.positiveGenreStems.isNotEmpty) {
      final trackGenres = idx.genreStemsByTrack[t.id] ?? const <String>{};
      final genreOk =
          trackGenres.intersection(intent.positiveGenreStems).isNotEmpty ||
          (t.genre.trim().isEmpty &&
              docStems.intersection(intent.positiveGenreStems).isNotEmpty);
      if (!genreOk) continue;
    }
    // Hard: tempo (unknown BPM never satisfies).
    if (intent.bpmMin != null && (t.bpm == 0 || t.bpm < intent.bpmMin!)) {
      continue;
    }
    if (intent.bpmMax != null && (t.bpm == 0 || t.bpm > intent.bpmMax!)) {
      continue;
    }
    // Hard: decade (unknown year never satisfies).
    if (intent.yearMin != null &&
        (t.year == 0 || t.year < intent.yearMin! || t.year > intent.yearMax!)) {
      continue;
    }

    var score = idx.cosine(t.id, query);
    if (score <= 0) {
      // Constraint-only prompts still rank their satisfying tracks.
      if (!intent.hasConstraints) continue;
      score = 0.05;
    }
    candidates.add(_Scored(t, score, score));
  }
  if (candidates.isEmpty) return const <Track>[];

  // Relevance bands by score quantile (median / lower quartile),
  // widened to a relative-to-max floor (35% / 15% of the best score):
  // coarse bands leave diversity room inside a band instead of
  // stranding same-artist runs across a narrow band boundary, while
  // still keeping weak matches below every strong one.
  final sortedScores = [for (final c in candidates) c.score]..sort();
  final maxScore = sortedScores.last;
  final topBand = math.min(_quantile(sortedScores, 0.50), maxScore * 0.35);
  final midBand = math.min(_quantile(sortedScores, 0.25), maxScore * 0.15);
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  for (final c in candidates) {
    c.band = c.score >= topBand ? 0 : (c.score >= midBand ? 1 : 2);
    c.adjusted = c.score;
    final agg = listens?[c.track.id];
    if (agg != null && agg.lastMs > 0 && now > 0) {
      final ageMs = now - agg.lastMs;
      const dayMs = 86400000;
      final factor = ageMs < dayMs
          ? 0.85
          : ageMs < 7 * dayMs
          ? 0.93
          : ageMs < 30 * dayMs
          ? 0.97
          : 1.0;
      c.adjusted = c.score * factor;
    }
  }

  final effectiveMinutes = targetMinutes ?? intent.minutes;
  var remainingMs = effectiveMinutes > 0 ? effectiveMinutes * 60000 : null;

  final result = <Track>[];
  String? lastArtist;
  for (var band = 0; band <= 2; band++) {
    final pool = candidates.where((c) => c.band == band).toList()
      ..sort((a, b) {
        final byScore = b.adjusted.compareTo(a.adjusted);
        return byScore != 0 ? byScore : a.track.id.compareTo(b.track.id);
      });
    // Greedy diversity: prefer a different artist than the previous
    // pick whenever the band offers one (strong adjacency penalty);
    // bands are emitted in order, so diversity can never promote a
    // lower-band track over a higher-band one.
    while (pool.isNotEmpty && result.length < maxResults) {
      final pick = pool.indexWhere(
        (c) => c.track.artist.trim().toLowerCase() != lastArtist,
      );
      final chosen = pool.removeAt(pick < 0 ? 0 : pick);
      if (remainingMs != null) {
        final ms = chosen.track.ms;
        if (ms <= 0 || ms > remainingMs) continue;
        remainingMs -= ms;
      }
      result.add(chosen.track);
      lastArtist = chosen.track.artist.trim().toLowerCase();
    }
    if (result.length >= maxResults) break;
  }
  return result;
}
