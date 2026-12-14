/// Search model and ranking for the Settings screen.
///
/// `settings.dart` builds its rows by hand, so there is no widget tree to mine
/// for labels. Instead every row is registered once in [settingsEntries],
/// tagged with its section id (which doubles as the scroll anchor used when a
/// result is tapped) plus EN/AR titles and extra keywords.
///
/// This file is pure Dart on purpose — no Flutter imports — so the ranking can
/// be unit-tested without a widget harness.
library;

import 'dart:math' as math;

/// A titled block of the Settings screen.
///
/// [id] is stable: the screen attaches a `GlobalKey` per section id and jumps
/// to it when a search result is chosen.
class SettingsSection {
  const SettingsSection(this.id, this.titleEn, this.titleAr);
  final String id, titleEn, titleAr;

  String title(bool arabic) => arabic ? titleAr : titleEn;
}

/// The sections in the order they appear on screen.
///
/// The `id…` constants exist so [settingsEntries] can stay `const`.
abstract final class SettingsSections {
  static const idAppearance = 'appearance';
  static const idLayout = 'layout';
  static const idLanguage = 'language';
  static const idFilters = 'filters';
  static const idAccess = 'access';
  static const idServer = 'server';
  static const idJellyfin = 'jellyfin';
  static const idAi = 'ai';
  static const idBackup = 'backup';
  static const idIntegrations = 'integrations';
  static const idLicences = 'licences';

  static const appearance = SettingsSection(
    idAppearance,
    'Appearance',
    'المظهر',
  );
  static const layout = SettingsSection(idLayout, 'Layout', 'التخطيط');
  static const language = SettingsSection(idLanguage, 'Language', 'اللغة');
  static const filters = SettingsSection(
    idFilters,
    'Library filters',
    'مرشحات المكتبة',
  );
  static const access = SettingsSection(
    idAccess,
    'All-files access',
    'وصول كامل للملفات',
  );
  static const server = SettingsSection(
    idServer,
    'Personal server',
    'خادمك الشخصي',
  );
  static const jellyfin = SettingsSection(
    idJellyfin,
    'Jellyfin server',
    'خادم Jellyfin',
  );
  static const ai = SettingsSection(
    idAi,
    'AI provider',
    'موفر الذكاء الاصطناعي',
  );
  static const backup = SettingsSection(
    idBackup,
    'Online playlist backup',
    'نسخ قوائم الإنترنت',
  );
  static const integrations = SettingsSection(
    idIntegrations,
    'Integrations',
    'التكاملات',
  );
  static const licences = SettingsSection(idLicences, 'Licences', 'التراخيص');

  static const all = <SettingsSection>[
    appearance,
    layout,
    language,
    filters,
    access,
    server,
    jellyfin,
    ai,
    backup,
    integrations,
    licences,
  ];
}

final Map<String, SettingsSection> _sectionsById = {
  for (final section in SettingsSections.all) section.id: section,
};

/// The section registered under [id], or a neutral fallback for stale ids.
SettingsSection settingsSection(String id) =>
    _sectionsById[id] ??
    const SettingsSection('other', 'Settings', 'الإعدادات');

String settingsSectionTitle(String id, bool arabic) =>
    settingsSection(id).title(arabic);

/// One searchable row of the Settings screen.
class SettingsEntry {
  const SettingsEntry(
    this.id,
    this.section,
    this.titleEn,
    this.titleAr, {
    this.keywords = const [],
  });

  /// Stable dotted id, e.g. `server.address`.
  final String id;

  /// [SettingsSection.id] the row lives under.
  final String section;
  final String titleEn, titleAr;

  /// Extra search terms (English and Arabic) beyond the visible title.
  final List<String> keywords;

  String title(bool arabic) => arabic ? titleAr : titleEn;
}

/// Every user-visible row of the Settings screen.
///
/// Only the *rows* are listed, not the surrounding prose, so a result always
/// points at something that exists on that section.
const settingsEntries = <SettingsEntry>[
  // Appearance.
  SettingsEntry(
    'appearance.theme',
    SettingsSections.idAppearance,
    'Theme',
    'السمة',
    keywords: [
      'mode',
      'dark',
      'light',
      'system',
      'paper',
      'midnight',
      'ليلي',
      'ورقي',
      'داكن',
    ],
  ),
  SettingsEntry(
    'appearance.black',
    SettingsSections.idAppearance,
    'Pure black in dark mode',
    'خلفية سوداء للوضع الليلي',
    keywords: ['oled', 'amoled', 'background', 'battery'],
  ),
  SettingsEntry(
    'appearance.dynamic-color',
    SettingsSections.idAppearance,
    'Dynamic color from artwork',
    'لون ديناميكي من الغلاف',
    keywords: ['album art', 'material you', 'palette', 'cover'],
  ),
  // Layout.
  SettingsEntry(
    'layout.now-playing',
    SettingsSections.idLayout,
    'Now playing layout',
    'تخطيط قيد التشغيل',
    keywords: [
      'player',
      'layout',
      'immersive',
      'lyrics first',
      'video first',
      'classic',
      'now playing',
    ],
  ),
  SettingsEntry(
    'layout.background',
    SettingsSections.idLayout,
    'Player background',
    'خلفية المشغّل',
    keywords: ['artwork blur', 'gradient', 'background', 'blur'],
  ),
  SettingsEntry(
    'layout.gestures',
    SettingsSections.idLayout,
    'Artwork gestures',
    'إيماءات الغلاف',
    keywords: ['swipe', 'double tap', 'gesture', 'next', 'previous', 'scroll'],
  ),
  // Language.
  SettingsEntry(
    'language.app',
    SettingsSections.idLanguage,
    'Language',
    'اللغة',
    keywords: ['english', 'arabic', 'locale', 'عربي', 'إنجليزي'],
  ),
  // Library filters.
  SettingsEntry(
    'filters.excluded',
    SettingsSections.idFilters,
    'Excluded folders',
    'مجلدات مستبعدة',
    keywords: ['ignore', 'skip', 'scan', 'path', 'library filters'],
  ),
  SettingsEntry(
    'filters.min-duration',
    SettingsSections.idFilters,
    'Minimum duration',
    'أدنى مدة',
    keywords: ['short tracks', 'seconds', 'length', 'skip snippets'],
  ),
  SettingsEntry(
    'filters.min-size',
    SettingsSections.idFilters,
    'Minimum file size',
    'أدنى حجم ملف',
    keywords: ['kilobytes', 'megabytes', 'mb', 'kb', 'storage'],
  ),
  SettingsEntry(
    'filters.apply',
    SettingsSections.idFilters,
    'Apply filters',
    'تطبيق المرشحات',
    keywords: ['rescan', 'refresh library', 'rebuild'],
  ),
  // All-files access.
  SettingsEntry(
    'access.all-files',
    SettingsSections.idAccess,
    'All-files access',
    'وصول كامل للملفات',
    keywords: ['permission', 'storage', 'tags', 'mp3', 'write'],
  ),
  // Personal server.
  SettingsEntry(
    'server.personal',
    SettingsSections.idServer,
    'Personal server',
    'خادمك الشخصي',
    keywords: ['opensubsonic', 'subsonic', 'navidrome', 'gonic', 'streaming'],
  ),
  SettingsEntry(
    'server.address',
    SettingsSections.idServer,
    'Server address',
    'عنوان الخادم',
    keywords: ['url', 'endpoint', 'host', 'http', 'port'],
  ),
  SettingsEntry(
    'server.username',
    SettingsSections.idServer,
    'Server username',
    'اسم مستخدم الخادم',
    keywords: ['login', 'credentials', 'account', 'user'],
  ),
  SettingsEntry(
    'server.password',
    SettingsSections.idServer,
    'Server password',
    'كلمة مرور الخادم',
    keywords: ['login', 'credentials', 'secret', 'pass'],
  ),
  SettingsEntry(
    'server.test',
    SettingsSections.idServer,
    'Test connection',
    'اختبار الاتصال',
    keywords: ['ping', 'verify', 'reachable'],
  ),
  SettingsEntry(
    'server.save',
    SettingsSections.idServer,
    'Save server',
    'حفظ الخادم',
    keywords: ['store', 'connect', 'apply'],
  ),
  // Jellyfin server.
  SettingsEntry(
    'jellyfin.server',
    SettingsSections.idJellyfin,
    'Jellyfin server',
    'خادم Jellyfin',
    keywords: [
      'jellyfin',
      'emby',
      'media server',
      'streaming',
      'music library',
    ],
  ),
  SettingsEntry(
    'jellyfin.address',
    SettingsSections.idJellyfin,
    'Jellyfin server address',
    'عنوان خادم Jellyfin',
    keywords: ['url', 'endpoint', 'host', 'http', 'port', '8096'],
  ),
  SettingsEntry(
    'jellyfin.username',
    SettingsSections.idJellyfin,
    'Jellyfin username',
    'اسم مستخدم Jellyfin',
    keywords: ['login', 'credentials', 'account', 'user'],
  ),
  SettingsEntry(
    'jellyfin.password',
    SettingsSections.idJellyfin,
    'Jellyfin password',
    'كلمة مرور Jellyfin',
    keywords: ['login', 'credentials', 'secret', 'pass'],
  ),
  SettingsEntry(
    'jellyfin.connect',
    SettingsSections.idJellyfin,
    'Connect to Jellyfin',
    'الاتصال بـ Jellyfin',
    keywords: [
      'connect',
      'sign in',
      'login',
      'authenticate',
      'test connection',
    ],
  ),
  SettingsEntry(
    'jellyfin.disconnect',
    SettingsSections.idJellyfin,
    'Disconnect from Jellyfin',
    'قطع الاتصال بـ Jellyfin',
    keywords: ['disconnect', 'sign out', 'logout', 'remove', 'clear'],
  ),
  // AI provider.
  SettingsEntry(
    'ai.provider',
    SettingsSections.idAi,
    'AI provider',
    'موفر الذكاء الاصطناعي',
    keywords: ['openai', 'gemini', 'nvidia', 'nim', 'llm', 'studio'],
  ),
  SettingsEntry(
    'ai.endpoint',
    SettingsSections.idAi,
    'Endpoint',
    'العنوان',
    keywords: ['url', 'api', 'base address'],
  ),
  SettingsEntry(
    'ai.model',
    SettingsSections.idAi,
    'Model',
    'النموذج',
    keywords: ['gpt', 'llama', 'model name'],
  ),
  SettingsEntry(
    'ai.key',
    SettingsSections.idAi,
    'API key (optional)',
    'مفتاح API (اختياري)',
    keywords: ['token', 'secret', 'credential'],
  ),
  SettingsEntry(
    'ai.save',
    SettingsSections.idAi,
    'Save provider',
    'حفظ الموفر',
    keywords: ['store', 'apply', 'remove'],
  ),
  // Online playlist backup.
  SettingsEntry(
    'backup.playlists',
    SettingsSections.idBackup,
    'Online playlist backup',
    'نسخ قوائم الإنترنت',
    keywords: ['cloud', 'sync', 'restore', 'firebase', 'playlists'],
  ),
  SettingsEntry(
    'backup.google',
    SettingsSections.idBackup,
    'Continue with Google',
    'المتابعة مع Google',
    keywords: ['sign in', 'account', 'login', 'auth'],
  ),
  SettingsEntry(
    'backup.restore',
    SettingsSections.idBackup,
    'Restore',
    'استعادة',
    keywords: ['download', 'merge', 'backup'],
  ),
  SettingsEntry(
    'backup.replace',
    SettingsSections.idBackup,
    'Replace backup',
    'استبدال النسخة',
    keywords: ['upload', 'overwrite', 'sync'],
  ),
  SettingsEntry(
    'backup.sign-out',
    SettingsSections.idBackup,
    'Sign out',
    'خروج',
    keywords: ['logout', 'account'],
  ),
  // Integrations (scrobbling).
  SettingsEntry(
    'integrations.listenbrainz',
    SettingsSections.idIntegrations,
    'ListenBrainz scrobbling',
    'تسجيل الاستماع في ListenBrainz',
    keywords: ['listenbrainz', 'scrobble', 'musicbrainz', 'listens'],
  ),
  SettingsEntry(
    'integrations.token',
    SettingsSections.idIntegrations,
    'ListenBrainz token',
    'رمز ListenBrainz',
    keywords: ['listenbrainz token', 'api token', 'access token', 'secret'],
  ),
  SettingsEntry(
    'integrations.test',
    SettingsSections.idIntegrations,
    'Test ListenBrainz connection',
    'اختبار اتصال ListenBrainz',
    keywords: ['validate token', 'ping', 'verify', 'valid'],
  ),
  SettingsEntry(
    'integrations.pending',
    SettingsSections.idIntegrations,
    'Pending listens',
    'الاستماعات المعلقة',
    keywords: ['queue', 'pending', 'submit now', 'flush', 'unsent'],
  ),
  SettingsEntry(
    'integrations.subsonic',
    SettingsSections.idIntegrations,
    'Subsonic scrobbling',
    'تسجيل الاستماع في Subsonic',
    keywords: ['subsonic', 'opensubsonic', 'scrobble', 'personal server'],
  ),
  // Licences.
  SettingsEntry(
    'licences.licences',
    SettingsSections.idLicences,
    'Licences',
    'التراخيص',
    keywords: ['license', 'open source', 'credits', 'legal'],
  ),
];

/// Ranking tiers; higher is better. Scores returned by [scoreSettingsEntry]
/// sit inside one of these tiers (fuzzy scores lose a little per edit).
const settingsScoreExact = 100;
const settingsScorePrefix = 80;
const settingsScoreSubstring = 60;
const settingsScoreTokens = 40;
const settingsScoreFuzzy = 20;

/// Ceiling for "related" hits — rows that only match through their section
/// title. Kept below every direct tier so related results always sort last.
const settingsScoreRelated = 15;

/// Arabic letters that should fold together for matching.
///
/// Teh marbuta reads as heh at the end of a word, and the alef forms all read
/// as bare alef, so users type them interchangeably.
const _arabicFolds = <String, String>{
  '\u0622': '\u0627', // alef with madda
  '\u0623': '\u0627', // alef with hamza above
  '\u0625': '\u0627', // alef with hamza below
  '\u0671': '\u0627', // alef wasla
  '\u0629': '\u0647', // teh marbuta → heh
  '\u0649': '\u064a', // alef maqsura → yeh
};

final _diacritics = RegExp(r'[\u064B-\u0652\u0670\u0653-\u0655\u0640]');
final _combining = RegExp(r'[\u0300-\u036F]');
final _nonWord = RegExp(r'[^a-z0-9\u0621-\u064a\u0660-\u0669]+');

/// Lowercases, strips Arabic harakat/tatweel, folds alef and teh-marbuta
/// variants, and collapses punctuation and whitespace to single spaces.
///
/// Arabic substring matching needs no stemmer: folding the few variant letters
/// is enough for the settings labels.
String normalizeSettingsText(String text) {
  final lowered = text.toLowerCase().replaceAll(_diacritics, '');
  final buffer = StringBuffer();
  for (final rune in lowered.replaceAll(_combining, '').runes) {
    final char = String.fromCharCode(rune);
    buffer.write(_arabicFolds[char] ?? char);
  }
  return buffer.toString().replaceAll(_nonWord, ' ').trim();
}

/// Bounded Levenshtein edit distance between [a] and [b].
///
/// Plain two-row DP, which is plenty for single words. Pass [limit] to stop as
/// soon as the distance is known to exceed it: the result is then `limit + 1`.
/// Inputs are compared as-is, so callers normalize and lowercase first.
int levenshtein(String a, String b, {int? limit}) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  if (limit != null && (a.length - b.length).abs() > limit) return limit + 1;
  var previous = List<int>.generate(b.length + 1, (i) => i);
  var current = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    current[0] = i;
    var rowMin = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      current[j] = math.min(
        math.min(current[j - 1] + 1, previous[j] + 1),
        previous[j - 1] + cost,
      );
      rowMin = math.min(rowMin, current[j]);
    }
    // Row minima never decrease, so an over-limit row stays over limit.
    if (limit != null && rowMin > limit) return limit + 1;
    final swap = previous;
    previous = current;
    current = swap;
  }
  return previous[b.length];
}

/// Scores one normalized query against one normalized field.
int _scoreField(String field, String query, List<String> queryTokens) {
  final text = normalizeSettingsText(field);
  if (text.isEmpty) return 0;
  if (text == query) return settingsScoreExact;
  final tokens = text.split(' ');
  if (text.startsWith(query)) return settingsScorePrefix;
  for (final token in tokens) {
    if (token.startsWith(query)) return settingsScorePrefix;
  }
  if (text.contains(query)) return settingsScoreSubstring;
  // Every query word starts some field word ("pure black" → "Pure black in…").
  if (queryTokens.every((q) => tokens.any((t) => t.startsWith(q)))) {
    return settingsScoreTokens;
  }
  // Typo tolerance: every query word is within two edits of a field word.
  if (queryTokens.any((q) => q.length < 3)) return 0;
  var worst = 0;
  for (final q in queryTokens) {
    var best = 3;
    for (final token in tokens) {
      if ((token.length - q.length).abs() > 2) continue;
      best = math.min(best, levenshtein(q, token, limit: 2));
      if (best == 0) break;
    }
    if (best > 2) return 0;
    worst = math.max(worst, best);
  }
  return settingsScoreFuzzy - worst;
}

/// Ranks [entry] for an already-normalized [query]; null means "no match".
///
/// Direct hits score in the title/keyword tiers; a row whose own labels miss
/// but whose section heading matches is returned as [ScoredEntry.related] with
/// a capped score, so related hits always trail direct ones.
ScoredEntry? _rank(SettingsEntry entry, String query, List<String> tokens) {
  var best = 0;
  for (final field in [entry.titleEn, entry.titleAr, ...entry.keywords]) {
    best = math.max(best, _scoreField(field, query, tokens));
    if (best == settingsScoreExact) break;
  }
  if (best > 0) return (entry: entry, score: best, related: false);
  final section = settingsSection(entry.section);
  final heading = math.max(
    _scoreField(section.titleEn, query, tokens),
    _scoreField(section.titleAr, query, tokens),
  );
  if (heading == 0) return null;
  return (
    entry: entry,
    score: math.max(1, math.min(heading ~/ 2, settingsScoreRelated)),
    related: true,
  );
}

/// Best score this row earns for [query]; 0 means "no match".
int scoreSettingsEntry(SettingsEntry entry, String query) {
  final normalized = normalizeSettingsText(query);
  if (normalized.isEmpty) return 0;
  return _rank(entry, normalized, normalized.split(' '))?.score ?? 0;
}

/// A ranked hit. [related] marks rows that only matched via their section.
typedef ScoredEntry = ({SettingsEntry entry, int score, bool related});

/// Ranks [entries] for [query], best first, keeping registry order on ties.
///
/// Empty or whitespace-only queries return no hits, so the screen can fall back
/// to its normal layout. [limit] caps the result count when given.
List<ScoredEntry> searchSettings(
  List<SettingsEntry> entries,
  String query, {
  int? limit,
}) {
  final normalized = normalizeSettingsText(query);
  if (normalized.isEmpty) return const [];
  final tokens = normalized.split(' ');
  final ranked = <({int order, ScoredEntry hit})>[];
  for (var i = 0; i < entries.length; i++) {
    final hit = _rank(entries[i], normalized, tokens);
    if (hit != null) ranked.add((order: i, hit: hit));
  }
  ranked.sort((a, b) {
    final byScore = b.hit.score.compareTo(a.hit.score);
    return byScore != 0 ? byScore : a.order.compareTo(b.order);
  });
  final hits = [for (final item in ranked) item.hit];
  if (limit != null && limit >= 0 && hits.length > limit) {
    return hits.sublist(0, limit);
  }
  return hits;
}
