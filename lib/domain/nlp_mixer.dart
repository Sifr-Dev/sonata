/// Offline NLP mix builder: TF-IDF library index + intent parsing (EN/AR).
///
/// Pure ranking logic — no I/O, no Flutter. The track model and the
/// [ListenAgg] history aggregate are imported from their homes
/// (`lib/domain/track.dart`, `lib/data/db/repositories.dart`).
///
/// Pipeline:
/// 1. [parseNlpIntent] reads a free-form prompt: moods, genres, tempo,
///    decade/year, duration, negation and "like/similar" boosts.
/// 2. [LibraryIndex] builds a field-weighted TF-IDF index over the
///    library (title/artist ×3, album/genre ×2, folder ×1,
///    `idf = log((N+1)/(df+1)) + 1`).
/// 3. [nlpMix] applies hard filters for every constraint the user
///    actually expressed (genre, tempo, decade, negated tokens —
///    unknown metadata never satisfies a hard filter), scores the
///    survivors by cosine similarity, then ranks inside relevance
///    bands (widened quantiles) so freshness and artist alternation
///    can reshuffle a band but never cross a band boundary.
///
/// Signal rule: [nlpMix] returns an empty list unless the prompt
/// expresses a mood/tempo/decade/genre constraint OR at least one
/// positive (non-negated) prompt token exists in the library vocab.
/// That keeps gibberish prompts from returning a random library dump.
library;

import 'dart:math';

import '../data/db/repositories.dart' show ListenAgg;
import 'track.dart';

// ---------------------------------------------------------------------------
// Normalization & tokenization
// ---------------------------------------------------------------------------

/// Normalizes text for matching: lowercases, strips Arabic tatweel and
/// diacritics plus Latin combining marks, folds Arabic alef variants
/// (إ أ آ ٱ → ا), alef maqsura (ى → ي), teh marbuta (ة → ه), waw/hamza
/// carriers (ؤ → و, ئ → ي), and converts Arabic-Indic digits to ASCII.
String normalizeNlpText(String input) {
  final lower = input.toLowerCase();
  final out = StringBuffer();
  for (final rune in lower.runes) {
    if (rune == 0x0640) continue; // tatweel ـ
    if (rune >= 0x064B && rune <= 0x065F) continue; // Arabic diacritics
    if (rune == 0x0670) continue; // superscript alef
    if (rune >= 0x0300 && rune <= 0x036F) continue; // Latin combining marks
    if (rune >= 0x0660 && rune <= 0x0669) {
      out.writeCharCode(0x30 + (rune - 0x0660));
      continue;
    }
    if (rune >= 0x06F0 && rune <= 0x06F9) {
      out.writeCharCode(0x30 + (rune - 0x06F0));
      continue;
    }
    switch (rune) {
      case 0x0622: // آ
      case 0x0623: // أ
      case 0x0625: // إ
      case 0x0671: // ٱ
        out.writeCharCode(0x0627); // ا
      case 0x0649: // ى
        out.writeCharCode(0x064A); // ي
      case 0x0629: // ة
        out.writeCharCode(0x0647); // ه
      case 0x0624: // ؤ
        out.writeCharCode(0x0648); // و
      case 0x0626: // ئ
        out.writeCharCode(0x064A); // ي
      default:
        out.writeCharCode(rune);
    }
  }
  return out.toString();
}

final RegExp _tokenPattern = RegExp(r"[a-z0-9\u00C0-\u024F\u0600-\u06FF]+");

/// Normalized tokens of [input] in order, punctuation dropped, stopwords
/// and stemming NOT applied. This is the stream intent parsing works on
/// (negation/mood/genre detection needs the raw words).
List<String> tokenizeNlpRaw(String input) => _tokenPattern
    .allMatches(normalizeNlpText(input))
    .map((m) => m.group(0)!)
    .toList();

bool _isArabicToken(String token) =>
    token.runes.any((r) => r >= 0x0600 && r <= 0x06FF);

/// Conservative light stemmer.
///
/// English: strips `ies → y`, `ing`, `ed`, `es`, trailing `e`, planned
/// `ly`, and plural `s`, with a small undoubling step (`running → run`,
/// `dancing → danc` matching `dance → danc`).
///
/// Arabic: strips one leading conjunction (و/ف), the definite article
/// (ال), and common pronominal/plural suffixes (ها، هم، ني، نا، ات، ون،
/// ين، ان) when at least three characters remain.
///
/// Limits (documented on purpose): this is NOT Porter stemming and NOT
/// root extraction. Irregular forms are not conflated (`better`/`good`,
/// `children`/`child`), English derivational changes beyond the suffix
/// list are missed, and Arabic broken plurals / verb conjugations are
/// matched only when the surface forms line up after light affix
/// stripping. Query and documents go through the same stemmer, so
/// identical words always match; near-miss morphology may not.
String stemNlpToken(String token) {
  if (token.length <= 2) return token;
  if (_isArabicToken(token)) return _stemArabic(token);
  var t = token.toLowerCase();
  if (!RegExp(r'^[a-z]+$').hasMatch(t)) return t;
  if (t.length > 4 && t.endsWith('ies')) {
    t = '${t.substring(0, t.length - 3)}y';
  } else if (t.length > 5 && t.endsWith('ing')) {
    t = _undouble(t.substring(0, t.length - 3));
  } else if (t.length > 4 && t.endsWith('ed')) {
    t = _undouble(t.substring(0, t.length - 2));
  } else if (t.length > 4 && t.endsWith('es')) {
    t = t.substring(0, t.length - 2);
  }
  if (t.length > 4 && t.endsWith('ly')) t = t.substring(0, t.length - 2);
  if (t.length > 4 && t.endsWith('e')) t = t.substring(0, t.length - 1);
  if (t.length > 3 &&
      t.endsWith('s') &&
      !t.endsWith('ss') &&
      !t.endsWith('us') &&
      !t.endsWith('is')) {
    t = t.substring(0, t.length - 1);
  }
  return t;
}

String _undouble(String t) {
  if (t.length >= 2 && t[t.length - 1] == t[t.length - 2]) {
    final c = t[t.length - 1];
    if (!'aeiou'.contains(c)) return t.substring(0, t.length - 1);
  }
  return t;
}

String _stemArabic(String token) {
  var t = token;
  if (t.length > 4 && (t.startsWith('و') || t.startsWith('ف'))) {
    t = t.substring(1);
  }
  if (t.length > 4 && t.startsWith('ال')) t = t.substring(2);
  const suffixes = ['هما', 'ها', 'هم', 'ني', 'نا', 'ات', 'ون', 'ين', 'ان'];
  for (final s in suffixes) {
    if (t.length - s.length >= 3 && t.endsWith(s)) {
      t = t.substring(0, t.length - s.length);
      break;
    }
  }
  return t;
}

/// EN + AR stopwords, in post-normalization form. Includes time units
/// and tempo/duration markers so they never become content tokens.
const Set<String> kNlpStopwords = {
  // English
  'a', 'an', 'the', 'and', 'or', 'of', 'to', 'in', 'on', 'for', 'with',
  'by', 'at', 'from', 'is', 'are', 'was', 'were', 'be', 'been', 'it',
  'its', 'this', 'that', 'these', 'those', 'i', 'you', 'me', 'my',
  'your', 'we', 'please', 'play', 'mix', 'playlist', 'music', 'song',
  'songs', 'track', 'tracks', 'want', 'need', 'give', 'make', 'build',
  'create', 'find', 'show', 'put', 'let', 'get', 'some', 'any', 'more',
  'very', 'really', 'just', 'something', 'anything', 'feel', 'feeling',
  'feels', 'bpm', 'minutes', 'minute', 'mins', 'min', 'hours', 'hour',
  'hrs', 'hr', 'seconds', 'second',
  // Arabic (normalized forms)
  'في', 'من', 'الى', 'الي', 'على', 'عن', 'مع', 'ان', 'أن', 'إن', 'هو',
  'هي', 'لي', 'لك', 'به', 'بها', 'ما', 'ماذا', 'اريد', 'اود', 'اعطني',
  'اعط', 'شغل', 'شغلي', 'موسيقى', 'موسيقه', 'اغاني', 'اغنيه', 'اغنية',
  'شي', 'شيء', 'اشياء', 'دقيقه', 'دقائق', 'دقايق', 'دقيقتين', 'ساعه',
  'ساعات', 'ساعتين', 'نبضه', 'نبض',
};

/// Content tokens of [input]: normalized, stopwords removed, stemmed.
/// Used identically for query and document text.
List<String> tokenizeNlp(String input) {
  final out = <String>[];
  for (final raw in tokenizeNlpRaw(input)) {
    if (kNlpStopwords.contains(raw)) continue;
    final stem = stemNlpToken(raw);
    if (stem.length < 2 && !RegExp(r'^\d+$').hasMatch(stem)) continue;
    out.add(stem);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Intent vocabulary
// ---------------------------------------------------------------------------

Set<String> _normalizedSet(Set<String> words) => {
  for (final w in words) normalizeNlpText(w),
};

/// Negation tokens: the next content token is hard-excluded.
final Set<String> kNlpNegations = _normalizedSet({
  'no',
  'not',
  'without',
  'never',
  'لا',
  'بدون',
  'غير',
  'دون',
});

/// Boost triggers: the next (up to two) content tokens weigh ×3.
final Set<String> kNlpBoostTriggers = _normalizedSet({'like', 'similar'});

/// Mood synonyms → canonical mood id. ~90 EN/AR surface forms over 15
/// canonical moods. Keys are normalized at build time.
final Map<String, String> _moodSynonyms = _buildMoodSynonyms();

Map<String, String> _buildMoodSynonyms() {
  const raw = <String, List<String>>{
    'happy': [
      'happy',
      'joyful',
      'cheerful',
      'upbeat',
      'sunny',
      'glad',
      'uplifting',
      'optimistic',
      'سعيد',
      'سعيده',
      'مبهج',
      'فرح',
      'سعاده',
    ],
    'sad': [
      'sad',
      'sorrowful',
      'melancholy',
      'gloomy',
      'blue',
      'down',
      'depressing',
      'heartbroken',
      'حزين',
      'حزينه',
      'كئيب',
      'حزن',
    ],
    'calm': [
      'calm',
      'relaxed',
      'relaxing',
      'peaceful',
      'chill',
      'chilling',
      'mellow',
      'soothing',
      'gentle',
      'quiet',
      'هادئ',
      'هادئه',
      'مريح',
      'استرخاء',
      'هدوء',
    ],
    'energetic': [
      'energetic',
      'pumped',
      'hype',
      'workout',
      'driving',
      'متحمس',
      'حماسي',
      'طاقه',
      'نشاط',
    ],
    'romantic': [
      'romantic',
      'love',
      'loving',
      'sensual',
      'intimate',
      'wedding',
      'رومانسي',
      'رومانسيه',
      'حب',
      'عشق',
    ],
    'angry': ['angry', 'rage', 'aggressive', 'furious', 'غاضب', 'غضب', 'عصبي'],
    'sleepy': [
      'sleepy',
      'drowsy',
      'bedtime',
      'lullaby',
      'tired',
      'نعسان',
      'نعاس',
      'نوم',
      'ينعس',
    ],
    'nostalgic': [
      'nostalgic',
      'nostalgia',
      'oldies',
      'vintage',
      'retro',
      'throwback',
      'حنين',
      'ذكريات',
      'قديم',
      'كلاسيكيات',
    ],
    'hopeful': [
      'hopeful',
      'hope',
      'inspiring',
      'inspirational',
      'motivational',
      'امل',
      'مفعم',
    ],
    'focused': [
      'focus',
      'focused',
      'concentration',
      'study',
      'studying',
      'تركيز',
      'مذاكره',
      'دراسه',
    ],
    'party': [
      'party',
      'dance',
      'dancing',
      'club',
      'groovy',
      'funky',
      'حفله',
      'رقص',
      'يرقص',
    ],
    'dark': ['dark', 'moody', 'brooding', 'gothic', 'مظلم', 'ليل', 'غامض'],
    'lonely': [
      'lonely',
      'alone',
      'solitude',
      'isolated',
      'وحيد',
      'وحده',
      'عزله',
    ],
    'dreamy': [
      'dreamy',
      'ethereal',
      'ambient',
      'spacey',
      'حالم',
      'احلام',
      'خيالي',
    ],
    'confident': [
      'confident',
      'proud',
      'powerful',
      'strong',
      'brave',
      'epic',
      'واثق',
      'قوي',
      'شجاع',
      'ملحمي',
    ],
  };
  final out = <String, String>{};
  raw.forEach((mood, words) {
    for (final w in words) {
      out[normalizeNlpText(w)] = mood;
    }
  });
  return out;
}

/// Expansion terms per canonical mood, added to the query vector at
/// weight 0.8 so a mood word can match metadata that never literally
/// says the mood ("happy" → pop/dance/sunshine vocabulary).
const Map<String, List<String>> kNlpMoodExpansions = {
  'happy': ['happy', 'upbeat', 'sunshine', 'pop', 'dance', 'good', 'smile'],
  'sad': ['sad', 'blue', 'tears', 'lonely', 'ballad', 'acoustic', 'rain'],
  'calm': [
    'calm',
    'peaceful',
    'ambient',
    'acoustic',
    'piano',
    'soft',
    'gentle',
  ],
  'energetic': ['power', 'rock', 'dance', 'edm', 'run', 'energy', 'fast'],
  'romantic': ['love', 'romantic', 'heart', 'wedding', 'slow', 'soul'],
  'angry': ['rage', 'metal', 'rock', 'hardcore', 'punk', 'fight'],
  'sleepy': ['sleep', 'night', 'lullaby', 'dream', 'soft', 'piano', 'moon'],
  'nostalgic': ['old', 'memories', 'retro', 'vintage', 'yesterday', 'classic'],
  'hopeful': ['hope', 'rise', 'shine', 'morning', 'believe', 'inspirational'],
  'focused': [
    'focus',
    'study',
    'instrumental',
    'ambient',
    'piano',
    'classical',
  ],
  'party': ['party', 'dance', 'club', 'funk', 'disco', 'fun', 'night'],
  'dark': ['dark', 'night', 'shadow', 'moody', 'metal', 'gothic', 'black'],
  'lonely': ['alone', 'lonely', 'solo', 'empty', 'night', 'blue'],
  'dreamy': ['dream', 'ethereal', 'ambient', 'sky', 'float', 'cloud'],
  'confident': ['power', 'strong', 'brave', 'epic', 'hero', 'win', 'fight'],
};

/// Genre canonical id → aliases (EN + AR). Aliases are matched as whole
/// token sequences over the raw token stream, longest first, so
/// multiword genres ("hip hop", "heavy metal", "هيب هوب") win over
/// their single tokens.
const Map<String, List<String>> _genreAliasesRaw = {
  'rock': ['rock', 'روك'],
  'pop': ['pop', 'بوب'],
  'hip hop': ['hip hop', 'هيب هوب'],
  'rap': ['rap', 'راب'],
  'jazz': ['jazz', 'جاز'],
  'classical': ['classical', 'كلاسيك', 'كلاسيكيه'],
  'electronic': ['electronic', 'electronica', 'الكتروني', 'اليكتروني'],
  'edm': ['edm'],
  'dance': ['dance', 'رقص'],
  'techno': ['techno', 'تكنو'],
  'house': ['house', 'هاوس'],
  'trance': ['trance', 'ترانس'],
  'ambient': ['ambient', 'امبينت'],
  'lofi': ['lofi', 'lo fi', 'لوفاي'],
  'indie': ['indie', 'اندي'],
  'alternative': ['alternative'],
  'metal': ['metal', 'ميتال'],
  'heavy metal': ['heavy metal', 'هيفي ميتال'],
  'punk': ['punk', 'بانك'],
  'folk': ['folk', 'فولك'],
  'country': ['country', 'كانتري'],
  'blues': ['blues', 'بلوز'],
  'rnb': ['rnb', 'r b', 'ار اند بي'],
  'soul': ['soul', 'سول'],
  'funk': ['funk', 'فانك'],
  'disco': ['disco', 'ديسكو'],
  'reggae': ['reggae', 'ريجاي'],
  'latin': ['latin', 'لاتيني'],
  'arabic': ['arabic', 'عربي'],
  'tarab': ['tarab', 'طرب'],
  'shaabi': ['shaabi', 'شعبي'],
  'kpop': ['kpop', 'k pop'],
  'oud': ['oud', 'عود'],
};

/// Canonical genre → alias token sequences (post-normalization).
final Map<String, List<List<String>>> _genreAliasTokens = {
  for (final e in _genreAliasesRaw.entries)
    e.key: [for (final alias in e.value) tokenizeNlpRaw(alias)],
};

/// Single-token alias → canonical genre.
final Map<String, String> _singleGenreTokens = {
  for (final e in _genreAliasTokens.entries)
    for (final alias in e.value)
      if (alias.length == 1) alias.first: e.key,
};

/// Canonical genres detected in free [text] (phrase match longest-first,
/// then single-token aliases). Used for both prompts and track genre
/// fields so the two sides always agree.
Set<String> detectNlpGenres(String text) {
  final tokens = tokenizeNlpRaw(text);
  final occupied = <int>{};
  final out = <String>{};
  final phrases = <({String genre, List<String> tokens})>[
    for (final e in _genreAliasTokens.entries)
      for (final alias in e.value)
        if (alias.length > 1) (genre: e.key, tokens: alias),
  ]..sort((a, b) => b.tokens.length.compareTo(a.tokens.length));
  for (final phrase in phrases) {
    for (var i = 0; i + phrase.tokens.length <= tokens.length; i++) {
      var match = true;
      for (var j = 0; j < phrase.tokens.length; j++) {
        if (tokens[i + j] != phrase.tokens[j]) {
          match = false;
          break;
        }
      }
      if (!match) continue;
      final idxs = [for (var j = 0; j < phrase.tokens.length; j++) i + j];
      if (idxs.any(occupied.contains)) continue;
      occupied.addAll(idxs);
      out.add(phrase.genre);
    }
  }
  for (final t in tokens) {
    final genre = _singleGenreTokens[t];
    if (genre != null) out.add(genre);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Intent
// ---------------------------------------------------------------------------

/// A year range expressed in a prompt (a decade or a single year).
class NlpYearRange {
  const NlpYearRange(this.start, this.end);
  final int start;
  final int end;
  bool contains(int year) => year >= start && year <= end;

  @override
  bool operator ==(Object other) =>
      other is NlpYearRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'NlpYearRange($start-$end)';
}

/// Structured reading of a mix prompt.
class NlpIntent {
  const NlpIntent({
    required this.prompt,
    this.moods = const {},
    this.requiredGenres = const {},
    this.excludedGenres = const {},
    this.excludedTokens = const {},
    this.positiveTokens = const {},
    this.queryWeights = const {},
    this.tempoMin,
    this.tempoMax,
    this.yearRanges = const [],
    this.targetMinutes,
  });

  final String prompt;
  final Set<String> moods;

  /// Canonical genres the user asked for. A track passes when its genre
  /// matches ANY of them (union semantics for "{rock} and {jazz}").
  final Set<String> requiredGenres;
  final Set<String> excludedGenres;

  /// Stemmed tokens hard-excluded by a preceding negation.
  final Set<String> excludedTokens;

  /// Stemmed content tokens accepted as positive signal (boosts
  /// applied in [queryWeights]; expansions live only in the weights).
  final Set<String> positiveTokens;

  /// Query vector: stemmed token → weight (positive tokens at 1.0,
  /// like/similar-boosted at 3.0, mood expansions at 0.8).
  final Map<String, double> queryWeights;

  /// Inclusive tempo bounds; null = unbounded on that side. Unknown
  /// BPM (0) never satisfies an expressed bound.
  final int? tempoMin;
  final int? tempoMax;

  /// Decade/single-year ranges; a track passes on ANY matching range.
  final List<NlpYearRange> yearRanges;

  /// Duration parsed from the prompt (minutes, clamped 1..240).
  final int? targetMinutes;

  /// True when the prompt expresses a mood, genre, tempo or decade
  /// constraint — one arm of the nlpMix signal rule.
  bool get hasConstraint =>
      moods.isNotEmpty ||
      requiredGenres.isNotEmpty ||
      tempoMin != null ||
      tempoMax != null ||
      yearRanges.isNotEmpty;

  bool get hasTempo => tempoMin != null || tempoMax != null;
}

final RegExp _decadeTokenPattern = RegExp(r'^\d{2,4}s$');
final RegExp _decadeWordPattern = RegExp(
  r'^(fifties|sixties|seventies|eighties|nineties|aughts)$',
);
const Map<String, int> _decadeWords = {
  'fifties': 1950,
  'sixties': 1960,
  'seventies': 1970,
  'eighties': 1980,
  'nineties': 1990,
  'aughts': 2000,
};
const Map<String, int> _decadeArabic = {
  'خمسينيات': 1950,
  'ستينيات': 1960,
  'سبعينيات': 1970,
  'ثمانينيات': 1980,
  'تسعينيات': 1990,
  'تسعينات': 1990,
  'ثمانينات': 1980,
  'سبعينات': 1970,
  'ستينات': 1960,
  'الالفينات': 2000,
  'الفينات': 2000,
};

NlpYearRange? _rangeForDecadeStart(int start) =>
    start <= 0 ? null : NlpYearRange(start, start + 9);

/// Parses a prompt into an [NlpIntent]. Pure.
NlpIntent parseNlpIntent(String prompt) {
  final raw = tokenizeNlpRaw(prompt);
  final joined = ' ${raw.join(' ')} ';

  // --- genre phrases (longest first), negation-aware -------------------
  final phraseByIndex = <int, String>{};
  final phraseNegated = <int>{};
  final phraseOccupied = <int>{};
  final requiredGenres = <String>{};
  final excludedGenres = <String>{};
  final phrases = <({String genre, List<String> tokens})>[
    for (final e in _genreAliasTokens.entries)
      for (final alias in e.value)
        if (alias.length > 1) (genre: e.key, tokens: alias),
  ]..sort((a, b) => b.tokens.length.compareTo(a.tokens.length));
  for (final phrase in phrases) {
    for (var i = 0; i + phrase.tokens.length <= raw.length; i++) {
      var match = true;
      for (var j = 0; j < phrase.tokens.length; j++) {
        if (raw[i + j] != phrase.tokens[j]) {
          match = false;
          break;
        }
      }
      if (!match) continue;
      final idxs = [for (var j = 0; j < phrase.tokens.length; j++) i + j];
      if (idxs.any(phraseOccupied.contains)) continue;
      phraseOccupied.addAll(idxs);
      final negated = i > 0 && kNlpNegations.contains(raw[i - 1]);
      for (final idx in idxs) {
        phraseByIndex[idx] = phrase.genre;
        if (negated) phraseNegated.add(idx);
      }
      (negated ? excludedGenres : requiredGenres).add(phrase.genre);
    }
  }

  // --- token scan: negation / boosts / moods / single-token genres -----
  final moods = <String>{};
  final queryWeights = <String, double>{};
  final positiveTokens = <String>{};
  final excludedTokens = <String>{};
  var pendingNegation = false;
  var boostRemaining = 0;
  final numericOnly = RegExp(r'^\d+$');

  void addWeight(String stem, double w) {
    if (stem.isEmpty) return;
    queryWeights[stem] = (queryWeights[stem] ?? 0) + w;
  }

  for (var i = 0; i < raw.length; i++) {
    final token = raw[i];
    if (kNlpNegations.contains(token)) {
      pendingNegation = true;
      continue;
    }
    if (kNlpBoostTriggers.contains(token)) {
      boostRemaining = 2;
      continue;
    }
    if (phraseNegated.contains(i)) {
      excludedTokens.add(stemNlpToken(token));
      pendingNegation = false;
      boostRemaining = 0;
      continue;
    }
    final isContent =
        !kNlpStopwords.contains(token) &&
        !numericOnly.hasMatch(token) &&
        !_decadeTokenPattern.hasMatch(token) &&
        !_decadeWordPattern.hasMatch(token) &&
        !_decadeArabic.containsKey(token);
    if (!isContent) continue;

    final stem = stemNlpToken(token);
    if (pendingNegation) {
      excludedTokens.add(stem);
      final single = _singleGenreTokens[token];
      if (single != null) excludedGenres.add(single);
      pendingNegation = false;
      boostRemaining = 0;
      continue;
    }

    final boosted = boostRemaining > 0;
    if (boosted) boostRemaining--;
    positiveTokens.add(stem);
    addWeight(stem, boosted ? 3.0 : 1.0);
    if (phraseByIndex.containsKey(i)) continue;
    final singleGenre = _singleGenreTokens[token];
    if (singleGenre != null) requiredGenres.add(singleGenre);
    final mood = _moodSynonyms[token];
    if (mood != null) {
      moods.add(mood);
      for (final term in kNlpMoodExpansions[mood] ?? const <String>[]) {
        for (final t in tokenizeNlp(term)) {
          addWeight(t, 0.8);
        }
      }
    }
  }

  // --- tempo -------------------------------------------------------------
  int? tempoMin;
  int? tempoMax;
  void intersectTempo(int? lo, int? hi) {
    if (lo != null) tempoMin = tempoMin == null ? lo : max(tempoMin!, lo);
    if (hi != null) tempoMax = tempoMax == null ? hi : min(tempoMax!, hi);
  }

  final bpmMatch =
      RegExp(r'(\d{2,3})\s*(?:bpm|نبضه|نبضات|نبض)(?=\s|$)')
          .firstMatch(joined) ??
      RegExp(r'\btempo\s*(\d{2,3})\b').firstMatch(joined);
  if (bpmMatch != null) {
    final bpm = int.tryParse(bpmMatch.group(1)!);
    if (bpm != null && bpm >= 40 && bpm <= 300) {
      intersectTempo(bpm - 15, bpm + 15);
    }
  }
  for (final token in raw) {
    switch (token) {
      case 'fast':
      case 'speedy':
      case 'quick':
      case 'rapid':
      case 'swift':
      case 'brisk':
      case 'سريع':
      case 'سريعه':
        intersectTempo(120, null);
      case 'slow':
      case 'slower':
      case 'بطيء':
      case 'بطيئه':
        intersectTempo(null, 90);
      case 'moderate':
      case 'medium':
      case 'متوسط':
      case 'معتدل':
        intersectTempo(91, 119);
    }
  }
  if (raw.join(' ').contains('mid tempo')) intersectTempo(91, 119);
  if (raw.join(' ').contains('high tempo')) intersectTempo(120, null);
  if (raw.join(' ').contains('low tempo')) intersectTempo(null, 90);

  // --- decade / year -------------------------------------------------------
  final yearRanges = <NlpYearRange>{};
  for (final token in raw) {
    final wordStart = _decadeWords[token] ?? _decadeArabic[token];
    if (wordStart != null) {
      yearRanges.add(NlpYearRange(wordStart, wordStart + 9));
      continue;
    }
    if (_decadeTokenPattern.hasMatch(token)) {
      final core = token.substring(0, token.length - 1);
      final n = int.tryParse(core);
      if (n == null) continue;
      final int start;
      if (core.length <= 2) {
        start = n <= 29 ? 2000 + n : 1900 + n;
      } else {
        start = n;
      }
      final range = _rangeForDecadeStart(start);
      if (range != null) yearRanges.add(range);
      continue;
    }
    if (numericOnly.hasMatch(token) && token.length == 4) {
      final y = int.tryParse(token);
      if (y != null && y >= 1900 && y <= 2029) {
        yearRanges.add(NlpYearRange(y, y));
      }
    }
  }

  // --- duration ------------------------------------------------------------
  final targetMinutes = _parseDurationMinutes(raw, joined);

  return NlpIntent(
    prompt: prompt,
    moods: moods,
    requiredGenres: requiredGenres,
    excludedGenres: excludedGenres,
    excludedTokens: excludedTokens,
    positiveTokens: positiveTokens,
    queryWeights: queryWeights,
    tempoMin: tempoMin,
    tempoMax: tempoMax,
    yearRanges: yearRanges.toList(),
    targetMinutes: targetMinutes,
  );
}

const Map<String, int> _wordNumbers = {
  'one': 1,
  'two': 2,
  'three': 3,
  'four': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8,
  'nine': 9,
  'ten': 10,
  'eleven': 11,
  'twelve': 12,
  'an': 1,
  'a': 1,
};

int? _parseDurationMinutes(List<String> raw, String joined) {
  int? clampMinutes(double v) {
    if (v <= 0 || !v.isFinite) return null;
    final m = v.round();
    return m > 240 ? 240 : (m < 1 ? 1 : m);
  }

  final text = raw.join(' ');
  if (text.contains('half an hour') ||
      text.contains('half hour') ||
      text.contains('نصف ساعه')) {
    return 30;
  }
  final numeric = RegExp(
    r'(\d+(?:\.\d+)?)\s*(minutes?|mins?|hours?|hrs?|دقائق|دقيقه|دقايق|ساعات|ساعه)(?=\s|$)',
  ).firstMatch(joined);
  if (numeric != null) {
    final value = double.tryParse(numeric.group(1)!);
    if (value != null) {
      final unit = numeric.group(2)!;
      final isHour =
          unit.startsWith('hour') ||
          unit.startsWith('hr') ||
          unit == 'ساعات' ||
          unit == 'ساعه';
      return clampMinutes(isHour ? value * 60 : value);
    }
  }
  for (var i = 0; i + 1 < raw.length; i++) {
    final n = _wordNumbers[raw[i]];
    if (n == null) continue;
    final unit = raw[i + 1];
    if (unit.startsWith('hour') || unit.startsWith('hr')) {
      return clampMinutes(n * 60.0);
    }
    if (unit.startsWith('minute') || unit.startsWith('min')) {
      return clampMinutes(n.toDouble());
    }
  }
  if (raw.any((t) => t.endsWith('ساعتين'))) return 120;
  // Bare "an hour": also matches clitic-prefixed forms (لساعة، بساعة).
  if (raw.any((t) => t.endsWith('ساعه'))) return 60;
  return null;
}

// ---------------------------------------------------------------------------
// TF-IDF library index
// ---------------------------------------------------------------------------

/// Cache key for an index built over [tracks]: FNV-1a 64 over the fields
/// that feed the index. Deterministic within and across runs.
String signatureOf(List<Track> tracks) {
  var hash = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  void feed(String s) {
    for (final unit in s.codeUnits) {
      hash ^= unit;
      hash *= prime;
    }
    hash ^= 0x1F;
    hash *= prime;
  }

  feed('${tracks.length}');
  for (final t in tracks) {
    feed(t.id);
    feed(t.title);
    feed(t.artist);
    feed(t.album);
    feed(t.albumArtist);
    feed(t.composer);
    feed(t.genre);
    feed(t.folder);
    feed('${t.year}');
    feed('${t.bpm}');
    feed('${t.ms}');
    feed('${t.modifiedMs}');
    hash ^= 0x1E;
    hash *= prime;
  }
  return '${tracks.length}:${hash.toUnsigned(64).toRadixString(16)}';
}

/// Field-weighted TF-IDF index over a fixed track list.
class LibraryIndex {
  LibraryIndex._(
    this.tracks,
    this.signature, {
    required this.vocab,
    required this._vectors,
    required this._norms,
    required this._docTokens,
    required this._docGenres,
    required this._idfByToken,
  });

  /// Builds an index over [tracks]. Duplicate ids keep the first row.
  factory LibraryIndex.build(List<Track> tracks) {
    final seen = <String>{};
    final unique = <Track>[
      for (final t in tracks)
        if (seen.add(t.id)) t,
    ];
    final n = unique.length;
    final weightedCounts = <String, Map<String, double>>{};
    final docTokens = <String, Set<String>>{};
    final docFreq = <String, int>{};
    for (final t in unique) {
      final counts = <String, double>{};
      void addField(String text, double weight) {
        for (final token in tokenizeNlp(text)) {
          counts[token] = (counts[token] ?? 0) + weight;
        }
      }

      addField(t.title, 3);
      addField('${t.artist} ${t.albumArtist} ${t.composer}', 3);
      addField(t.album, 2);
      addField(t.genre, 2);
      addField(t.folder, 1);
      weightedCounts[t.id] = counts;
      docTokens[t.id] = counts.keys.toSet();
      for (final token in counts.keys) {
        docFreq[token] = (docFreq[token] ?? 0) + 1;
      }
    }
    double idfFor(String token) {
      final df = docFreq[token] ?? 0;
      return log((n + 1) / (df + 1)) + 1;
    }

    final vectors = <String, Map<String, double>>{};
    final norms = <String, double>{};
    for (final t in unique) {
      final vec = <String, double>{
        for (final e in weightedCounts[t.id]!.entries)
          e.key: e.value * idfFor(e.key),
      };
      vectors[t.id] = vec;
      norms[t.id] = sqrt(vec.values.fold<double>(0, (s, v) => s + v * v));
    }
    return LibraryIndex._(
      List<Track>.unmodifiable(unique),
      signatureOf(unique),
      vocab: docFreq.keys.toSet(),
      vectors: vectors,
      norms: norms,
      docTokens: docTokens,
      docGenres: {for (final t in unique) t.id: detectNlpGenres(t.genre)},
      idfByToken: {for (final tok in docFreq.keys) tok: idfFor(tok)},
    );
  }

  final List<Track> tracks;
  final String signature;

  /// Every stemmed token present in any document field.
  final Set<String> vocab;

  final Map<String, Map<String, double>> _vectors;
  final Map<String, double> _norms;
  final Map<String, Set<String>> _docTokens;
  final Map<String, Set<String>> _docGenres;
  final Map<String, double> _idfByToken;

  /// IDF of [token] in this index (0 outside the vocab).
  double idf(String token) => _idfByToken[token] ?? 0;

  /// Stemmed tokens of document [trackId] (empty when unknown).
  Set<String> tokensFor(String trackId) => _docTokens[trackId] ?? const {};

  /// Canonical genres of document [trackId] (empty when unknown).
  Set<String> genresFor(String trackId) => _docGenres[trackId] ?? const {};

  /// Cosine similarity between [trackId]'s TF-IDF vector and the query
  /// weights (stemmed token → weight). Out-of-vocab query tokens are
  /// ignored entirely (they cannot match anything). 0 when either side
  /// is empty.
  double cosine(String trackId, Map<String, double> queryWeights) {
    final doc = _vectors[trackId];
    final norm = _norms[trackId] ?? 0;
    if (doc == null || norm == 0 || queryWeights.isEmpty) return 0;
    var dot = 0.0;
    var qNormSq = 0.0;
    queryWeights.forEach((token, weight) {
      final idf = _idfByToken[token];
      if (idf == null) return;
      final q = weight * idf;
      qNormSq += q * q;
      final d = doc[token];
      if (d != null) dot += d * q;
    });
    if (qNormSq == 0) return 0;
    return dot / (norm * sqrt(qNormSq));
  }

  /// Cosine between two documents by id.
  double cosineBetween(String a, String b) {
    final va = _vectors[a];
    final vb = _vectors[b];
    if (va == null || vb == null) return 0;
    final na = _norms[a] ?? 0;
    final nb = _norms[b] ?? 0;
    if (na == 0 || nb == 0) return 0;
    var dot = 0.0;
    // Iterate the smaller vector.
    if (va.length <= vb.length) {
      va.forEach((t, v) {
        final o = vb[t];
        if (o != null) dot += v * o;
      });
    } else {
      vb.forEach((t, v) {
        final o = va[t];
        if (o != null) dot += v * o;
      });
    }
    return dot / (na * nb);
  }
}

// ---------------------------------------------------------------------------
// Freshness
// ---------------------------------------------------------------------------

/// Freshness/rotation multiplier for [track] given its listen
/// aggregate: recently played tracks are demoted (24h ×0.55, 7d ×0.75,
/// 30d ×0.9), heavy repeats decay gently, freshly modified tracks get a
/// small boost. Result clamped to 0.2..1.25. Pure.
double nlpFreshnessFactor(Track track, ListenAgg? agg, int nowMs) {
  var factor = 1.0;
  if (agg != null) {
    final ageMs = nowMs - agg.lastMs;
    if (ageMs >= 0) {
      final days = ageMs / Duration.millisecondsPerDay;
      if (days < 1) {
        factor *= 0.55;
      } else if (days < 7) {
        factor *= 0.75;
      } else if (days < 30) {
        factor *= 0.9;
      }
    }
    if (agg.count > 0) {
      factor *= 1 / (1 + log(1 + agg.count) * 0.08);
    }
  }
  if (track.modifiedMs > 0) {
    final ageMs = nowMs - track.modifiedMs;
    if (ageMs >= 0) {
      final days = ageMs / Duration.millisecondsPerDay;
      if (days < 7) {
        factor *= 1.15;
      } else if (days < 30) {
        factor *= 1.05;
      }
    }
  }
  return factor.clamp(0.2, 1.25).toDouble();
}

String _artistKey(Track t) {
  final a = t.artist.trim().toLowerCase();
  if (a.isNotEmpty) return a;
  return t.albumArtist.trim().toLowerCase();
}

// ---------------------------------------------------------------------------
// nlpMix
// ---------------------------------------------------------------------------

class _Scored {
  _Scored(this.track, this.score, this.band, this.effective, this.freshness);
  final Track track;
  final double score;
  final int band;
  final double effective;
  final double freshness;
}

/// Builds a mix for [prompt] from [tracks].
///
/// Hard filters (unknown metadata never passes): expressed genres
/// (union), tempo bounds, decade/year ranges, negated tokens/genres.
/// Scoring is cosine over [index] (rebuilt when [index] is null or its
/// [signatureOf] does not match [tracks]). Candidates are grouped into
/// relevance bands by widened quantiles (cuts at the 70th/45th/20th
/// percentiles of candidate scores — wider than quartiles); selection
/// drains band 0, then 1, … so freshness demotion and greedy artist
/// alternation reorder only inside a band. Within a band the primary
/// key is `score × freshness`, ties break on freshness, then newest
/// [Track.modifiedMs], then title/id for determinism.
/// [targetMinutes] (or the duration parsed from the prompt, clamped to
/// 240) is a soft budget: selection stops once the accumulated
/// duration reaches it — the crossing track is kept. [maxResults]
/// caps the length regardless.
List<Track> nlpMix({
  required String prompt,
  required List<Track> tracks,
  Map<String, ListenAgg> listens = const {},
  int? targetMinutes,
  int maxResults = 50,
  LibraryIndex? index,
  int? nowMs,
}) {
  if (tracks.isEmpty || maxResults <= 0) return const [];
  final intent = parseNlpIntent(prompt);
  final idx = (index != null && index.signature == signatureOf(tracks))
      ? index
      : LibraryIndex.build(tracks);

  // Signal rule.
  final hasVocabHit = intent.positiveTokens.any(idx.vocab.contains);
  if (!intent.hasConstraint && !hasVocabHit) return const [];

  final candidates = <Track>[
    for (final t in idx.tracks)
      if (_passesHardFilters(t, intent, idx)) t,
  ];
  if (candidates.isEmpty) return const [];

  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final scores = <String, double>{
    for (final t in candidates) t.id: idx.cosine(t.id, intent.queryWeights),
  };
  // Quantiles are taken over POSITIVE scores only: when most
  // candidates score 0 (sparse prompts), zero-inclusive cuts would
  // collapse every band into band 0 and freshness could then cross
  // relevance. Zero-score tracks fall to the last band instead.
  final sortedScores = scores.values.where((s) => s > 0).toList()..sort();
  double quantile(double p) {
    if (sortedScores.isEmpty) return 0;
    final i = ((sortedScores.length - 1) * p).round().clamp(
      0,
      sortedScores.length - 1,
    );
    return sortedScores[i];
  }

  final cutHigh = quantile(0.70);
  final cutMid = quantile(0.45);
  final cutLow = quantile(0.20);
  int bandOf(double s) {
    if (s >= cutHigh) return 0;
    if (s >= cutMid) return 1;
    if (s >= cutLow) return 2;
    return 3;
  }

  final scored = <_Scored>[
    for (final t in candidates)
      () {
        final score = scores[t.id] ?? 0;
        final freshness = nlpFreshnessFactor(t, listens[t.id], now);
        return _Scored(t, score, bandOf(score), score * freshness, freshness);
      }(),
  ];
  int byRank(_Scored a, _Scored b) {
    var c = b.effective.compareTo(a.effective);
    if (c != 0) return c;
    c = b.freshness.compareTo(a.freshness);
    if (c != 0) return c;
    c = b.track.modifiedMs.compareTo(a.track.modifiedMs);
    if (c != 0) return c;
    c = a.track.title.toLowerCase().compareTo(b.track.title.toLowerCase());
    if (c != 0) return c;
    return a.track.id.compareTo(b.track.id);
  }

  final resolvedTargetMinutes = targetMinutes != null
      ? (targetMinutes <= 0 ? null : min(targetMinutes, 240))
      : intent.targetMinutes;
  final budgetMs = resolvedTargetMinutes == null
      ? null
      : resolvedTargetMinutes * Duration.millisecondsPerMinute;

  final out = <Track>[];
  var totalMs = 0;
  var lastArtist = '';
  for (var band = 0; band <= 3; band++) {
    if (out.length >= maxResults) break;
    if (budgetMs != null && totalMs >= budgetMs) break;
    final remaining = [
      for (final s in scored)
        if (s.band == band) s,
    ]..sort(byRank);
    while (remaining.isNotEmpty && out.length < maxResults) {
      if (budgetMs != null && totalMs >= budgetMs) break;
      var pick = 0;
      if (lastArtist.isNotEmpty) {
        final alt = remaining.indexWhere(
          (s) => _artistKey(s.track) != lastArtist,
        );
        if (alt >= 0) pick = alt;
      }
      final chosen = remaining.removeAt(pick);
      out.add(chosen.track);
      lastArtist = _artistKey(chosen.track);
      if (chosen.track.ms > 0) totalMs += chosen.track.ms;
    }
  }
  return out;
}

bool _passesHardFilters(Track t, NlpIntent intent, LibraryIndex idx) {
  if (intent.requiredGenres.isNotEmpty) {
    final genres = idx.genresFor(t.id);
    if (!intent.requiredGenres.any(genres.contains)) return false;
  }
  if (intent.excludedGenres.isNotEmpty &&
      intent.excludedGenres.any(idx.genresFor(t.id).contains)) {
    return false;
  }
  if (intent.excludedTokens.isNotEmpty) {
    final tokens = idx.tokensFor(t.id);
    if (intent.excludedTokens.any(tokens.contains)) return false;
  }
  if (intent.hasTempo) {
    if (t.bpm <= 0) return false;
    if (intent.tempoMin != null && t.bpm < intent.tempoMin!) return false;
    if (intent.tempoMax != null && t.bpm > intent.tempoMax!) return false;
  }
  if (intent.yearRanges.isNotEmpty) {
    if (t.year <= 0) return false;
    if (!intent.yearRanges.any((r) => r.contains(t.year))) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// DJ queue
// ---------------------------------------------------------------------------

/// Local DJ queue seeded by [seed]: seed first, then the most similar
/// tracks from [tracks] — artist match, genre overlap, BPM proximity
/// and TF-IDF cosine to the seed — rotated by freshness (recently/heavily
/// played tracks are demoted) and greedily alternated so the same
/// artist never plays twice in a row when an alternative exists.
/// No track repeats; length is at most [count] (seed included).
List<Track> djQueue(
  Track seed,
  List<Track> tracks, {
  int count = 20,
  Map<String, ListenAgg> listens = const {},
  LibraryIndex? index,
  int? nowMs,
}) {
  if (count <= 0) return const [];
  final idx = (index != null && index.signature == signatureOf(tracks))
      ? index
      : LibraryIndex.build(tracks);
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final seedGenres = detectNlpGenres(seed.genre);
  final seedArtist = _artistKey(seed);
  final knownSeedId = idx.tracks.any((t) => t.id == seed.id);

  double djScore(Track t) {
    var score = 0.0;
    final artist = _artistKey(t);
    if (artist.isNotEmpty && artist == seedArtist) score += 3;
    if (t.albumArtist.trim().isNotEmpty &&
        t.albumArtist.trim().toLowerCase() ==
            seed.albumArtist.trim().toLowerCase() &&
        t.albumArtist.trim().isNotEmpty) {
      score += 1.5;
    }
    final genres = idx.genresFor(t.id);
    if (genres.isNotEmpty && seedGenres.isNotEmpty) {
      final union = genres.union(seedGenres).length;
      final inter = genres.intersection(seedGenres).length;
      if (union > 0) score += 2 * (inter / union);
    }
    if (seed.bpm > 0 && t.bpm > 0) {
      final diff = (t.bpm - seed.bpm).abs();
      score += (2 - diff / 15).clamp(0, 2).toDouble();
    }
    if (knownSeedId) score += 5 * idx.cosineBetween(seed.id, t.id);
    final freshness = nlpFreshnessFactor(t, listens[t.id], now);
    return score * (0.8 + 0.2 * freshness);
  }

  final scored =
      <({Track track, double score})>[
        for (final t in idx.tracks)
          if (t.id != seed.id) (track: t, score: djScore(t)),
      ]..sort((a, b) {
        var c = b.score.compareTo(a.score);
        if (c != 0) return c;
        c = a.track.title.toLowerCase().compareTo(b.track.title.toLowerCase());
        if (c != 0) return c;
        return a.track.id.compareTo(b.track.id);
      });

  final out = <Track>[seed];
  var lastArtist = seedArtist;
  final remaining = [...scored];
  while (remaining.isNotEmpty && out.length < count) {
    var pick = 0;
    if (lastArtist.isNotEmpty) {
      final alt = remaining.indexWhere(
        (s) => _artistKey(s.track) != lastArtist,
      );
      if (alt >= 0) pick = alt;
    }
    final chosen = remaining.removeAt(pick);
    out.add(chosen.track);
    lastArtist = _artistKey(chosen.track);
  }
  return out;
}
