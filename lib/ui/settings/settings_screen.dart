/// Sonata Settings screen (wave 9).
///
/// Sections: Profile (name + language), Appearance (bound to the
/// persisted [SonataProfile] via `settingsProvider.saveProfile`),
/// Playback (crossfade / ReplayGain / SponsorBlock prefs), Library
/// (scan filters) and About. A header search field filters the
/// sections by their EN/AR titles (simple substring match; a full
/// fuzzy registry is a later wave).
///
/// Localization follows the codebase pattern: no l10n catalog yet, so
/// strings are inline EN/AR pairs selected by the settings locale
/// (see `_tr` below, mirroring `library_screen.dart`).
///
/// INTEGRATION MOUNT POINTS: Backup and Integrations
/// (ListenBrainz/Subsonic scrobbling, wave 10) are mounted below;
/// Transitions settings remain absent (no dead tiles) until its
/// backend lands.
library;

import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
// Stock material import pinned by docs/DESIGN.md.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import '../../audio/conductor.dart'
    show
        Conductor,
        kCrossfadeSecondsKey,
        kNotifBadgeKey,
        kNotifOngoingKey,
        kNotifStopOnPauseKey,
        kReplayGainEnabledKey;
import '../../core/providers.dart';
import '../../core/theme/sonata_tokens.dart';
import '../../data/backup.dart';
import '../../data/repair/repair_bot.dart';
import '../../data/db/repositories.dart';
import '../../data/scrobble.dart';
import '../../data/app_icon.dart';
import '../../domain/miniplayer_style.dart';
import '../../domain/swipe_actions.dart';
import '../../domain/track.dart' show Track;
import '../../domain/wallpaper_prefs.dart';
import '../../domain/youtube_quality.dart';
import '../../state.dart' show httpProvider;
import '../jellyfin_settings.dart';
import 'subsonic_settings.dart';
import '../player/sound_screen.dart' show kSponsorBlockPrefsKey;
import '../profile/sonata_profile.dart';
import '../widgets/track_tile.dart' show swipeActionLabel;

// ---------------------------------------------------------------------------
// Constants / pure helpers (unit-tested in test/wave9_settings_test.dart)
// ---------------------------------------------------------------------------

/// App version shown in About (mirrors pubspec `version: 1.0.0+22`).
const String kSettingsAppVersion = '1.0.0';

/// Scan-filter prefs keys. NOTE: `CollectionNotifier` does not yet
/// consume these (the scan path in providers.dart has no filter
/// stage — verified wave 9); the settings UI stores them now and the
/// integration wave wires the filter into `_syncFromDevice`.
const String kSettingsExcludedFoldersKey = 'excluded';
const String kSettingsMinDurationMsKey = 'minMs';
const String kSettingsMinSizeKbKey = 'minKb';

/// Crossfade choices (seconds), matching the sound screen.
const List<int> kSettingsCrossfadeOptions = <int>[0, 3, 6, 12];

/// Minimum-duration choices (milliseconds; 0 = any).
const List<int> kSettingsMinDurationOptionsMs = <int>[0, 30000, 60000];

/// Minimum-size choices (kiB; 0 = any).
const List<int> kSettingsMinSizeOptionsKb = <int>[0, 100, 1024];

/// The 9 scheme-variant names in picker order (same set as
/// [kSonataVariantNames]).
const List<String> kSettingsVariantNames = <String>[
  'tonalSpot',
  'fidelity',
  'monochrome',
  'neutral',
  'vibrant',
  'expressive',
  'content',
  'rainbow',
  'fruitSalad',
];

/// Appearance preset names in picker order.
const List<String> kSettingsPresetNames = <String>[
  'brandPaper',
  'brandMidnight',
  'artworkExpressive',
  'monochrome',
  'fruitSalad',
];

/// The profile a preset button applies. Name/locale live outside the
/// profile (separate prefs keys in settingsProvider), so applying a
/// preset profile preserves them by construction.
SonataProfile settingsPresetProfile(String name) => SonataProfile.preset(name);

/// Metadata for one settings section: stable [id] plus EN/AR titles
/// used by the header search filter.
class SettingsSectionMeta {
  const SettingsSectionMeta({
    required this.id,
    required this.titleEn,
    required this.titleAr,
    this.summaryEn = '',
    this.summaryAr = '',
  });

  final String id;
  final String titleEn;
  final String titleAr;

  /// One-line hub subtitle describing what the page controls.
  final String summaryEn;
  final String summaryAr;

  /// Whether [query] matches this section: trimmed, case-insensitive
  /// substring against either title. Empty query matches everything.
  bool matchesQuery(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return titleEn.toLowerCase().contains(q) ||
        titleAr.toLowerCase().contains(q);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SettingsSectionMeta &&
          other.id == id &&
          other.titleEn == titleEn &&
          other.titleAr == titleAr;

  @override
  int get hashCode => Object.hash(id, titleEn, titleAr);
}

/// The sections this screen renders, in display order.
const List<SettingsSectionMeta> kSettingsSections = <SettingsSectionMeta>[
  SettingsSectionMeta(
    id: 'profile',
    titleEn: 'Profile',
    titleAr: 'الملف الشخصي',
    summaryEn: 'Name, language and onboarding',
    summaryAr: 'الاسم واللغة والبدء',
  ),
  SettingsSectionMeta(
    id: 'appearance',
    titleEn: 'Appearance',
    titleAr: 'المظهر',
    summaryEn: 'Theme, colors, shapes and contrast',
    summaryAr: 'السمة والألوان والأشكال والتباين',
  ),
  SettingsSectionMeta(
    id: 'playback',
    titleEn: 'Playback',
    titleAr: 'التشغيل',
    summaryEn: 'Crossfade, ReplayGain, notifications',
    summaryAr: 'الانتقال التدريجي وReplayGain والإشعارات',
  ),
  SettingsSectionMeta(
    id: 'library',
    titleEn: 'Library',
    titleAr: 'المكتبة',
    summaryEn: 'Scan filters and excluded folders',
    summaryAr: 'مرشحات الفحص والمجلدات المستبعدة',
  ),
  SettingsSectionMeta(
    id: 'jellyfin',
    titleEn: 'Jellyfin server',
    titleAr: 'خادم Jellyfin',
    summaryEn: 'Connect to your Jellyfin server',
    summaryAr: 'اتصل بخادم Jellyfin الخاص بك',
  ),
  SettingsSectionMeta(
    id: 'subsonic',
    titleEn: 'Subsonic server',
    titleAr: 'خادم Subsonic',
    summaryEn: 'Connect to your Subsonic server',
    summaryAr: 'اتصل بخادم Subsonic الخاص بك',
  ),
  SettingsSectionMeta(
    id: 'integrations',
    titleEn: 'Integrations',
    titleAr: 'التكاملات',
    summaryEn: 'ListenBrainz and Subsonic scrobbling',
    summaryAr: 'التسجيل في ListenBrainz وSubsonic',
  ),
  SettingsSectionMeta(
    id: 'backup',
    titleEn: 'Backup',
    titleAr: 'النسخ الاحتياطي',
    summaryEn: 'Encrypted export and restore',
    summaryAr: 'تصدير واستعادة مشفرة',
  ),
  SettingsSectionMeta(
    id: 'streaming',
    titleEn: 'Streaming & quality',
    titleAr: 'البث والجودة',
    summaryEn: 'YouTube audio, codec and artwork quality',
    summaryAr: 'جودة صوت وترميز وغلاف يوتيوب',
  ),
  SettingsSectionMeta(
    id: 'about',
    titleEn: 'About',
    titleAr: 'حول التطبيق',
    summaryEn: 'Version and licenses',
    summaryAr: 'الإصدار والتراخيص',
  ),
];

/// Hub icon per section id.
IconData settingsSectionIcon(String id) => switch (id) {
  'profile' => Icons.person_outline,
  'appearance' => Icons.palette_outlined,
  'playback' => Icons.play_circle_outline,
  'library' => Icons.library_music_outlined,
  'jellyfin' => Icons.dns_outlined,
  'subsonic' => Icons.cloud_outlined,
  'integrations' => Icons.link_outlined,
  'backup' => Icons.backup_outlined,
  'streaming' => Icons.high_quality_outlined,
  'about' => Icons.info_outline,
  _ => Icons.settings_outlined,
};

/// Sections from [sections] matching [query] (see
/// [SettingsSectionMeta.matchesQuery]), order preserved.
List<SettingsSectionMeta> filterSettingsSectionMetas(
  List<SettingsSectionMeta> sections,
  String query,
) => [
  for (final s in sections)
    if (s.matchesQuery(query)) s,
];

/// Artwork gestures that can be rebound (profile gesture keys).
const List<String> kArtworkGestures = <String>[
  'swipeLeft',
  'swipeRight',
  'swipeUp',
  'swipeDown',
  'doubleTap',
  'longPress',
];

/// Player command ids offered by the gesture-mapping dropdowns
/// (must stay in sync with `_runGestureAction` in player_screen).
const List<String> kGestureActionIds = <String>[
  'none',
  'playPause',
  'nextTrack',
  'previousTrack',
  'toggleLyrics',
  'toggleFavorite',
  'bookmark',
  'openQueue',
  'seekForward10',
  'seekBack10',
  'minimizePlayer',
  'showTrackMenu',
  'expandArtwork',
];

String gestureNameLabel(
  String gesture, {
  required bool arabic,
}) => switch (gesture) {
  'swipeLeft' => arabic ? 'المسح لليسار على الغلاف' : 'Swipe left on artwork',
  'swipeRight' => arabic ? 'المسح لليمين على الغلاف' : 'Swipe right on artwork',
  'swipeUp' => arabic ? 'المسح للأعلى على الغلاف' : 'Swipe up on artwork',
  'swipeDown' => arabic ? 'المسح للأسفل على الغلاف' : 'Swipe down on artwork',
  'doubleTap' => arabic ? 'النقر المزدوج على الغلاف' : 'Double-tap artwork',
  'longPress' => arabic ? 'الضغط المطوّل على الغلاف' : 'Long-press artwork',
  _ => gesture,
};

String gestureActionLabel(String id, {required bool arabic}) => switch (id) {
  'none' => arabic ? 'لا شيء' : 'None',
  'playPause' => arabic ? 'تشغيل / إيقاف' : 'Play / pause',
  'nextTrack' => arabic ? 'المقطع التالي' : 'Next track',
  'previousTrack' => arabic ? 'المقطع السابق' : 'Previous track',
  'toggleLyrics' => arabic ? 'الكلمات' : 'Lyrics',
  'toggleFavorite' => arabic ? 'المفضلة' : 'Toggle favourite',
  'bookmark' => arabic ? 'إشارة مرجعية' : 'Bookmark',
  'openQueue' => arabic ? 'قائمة الانتظار' : 'Open queue',
  'seekForward10' => arabic ? 'تقديم 10 ثواني' : 'Seek +10s',
  'seekBack10' => arabic ? 'إرجاع 10 ثواني' : 'Seek −10s',
  'minimizePlayer' => arabic ? 'تصغير المشغّل' : 'Minimize player',
  'showTrackMenu' => arabic ? 'قائمة المقطع' : 'Track menu',
  'expandArtwork' => arabic ? 'تكبير الغلاف' : 'Expand artwork',
  _ => id,
};

/// Display labels for the now-playing layout chips.
String nowPlayingLayoutLabel(
  SonataNowPlayingLayout v, {
  required bool arabic,
}) => switch (v) {
  SonataNowPlayingLayout.classic => arabic ? 'كلاسيكي' : 'Classic',
  SonataNowPlayingLayout.immersive => arabic ? 'غامر' : 'Immersive',
  SonataNowPlayingLayout.lyricsFirst =>
    arabic ? 'الكلمات أولاً' : 'Lyrics first',
  SonataNowPlayingLayout.videoFirst => arabic ? 'الفيديو أولاً' : 'Video first',
  SonataNowPlayingLayout.minimal => arabic ? 'مصغّر' : 'Minimal',
  SonataNowPlayingLayout.driving => arabic ? 'قيادة' : 'Driving',
  SonataNowPlayingLayout.oneHanded => arabic ? 'بيد واحدة' : 'One-handed',
};

/// Display labels for the app-icon dropdown.
String appIconLabel(AppIconChoice c, {required bool arabic}) => switch (c) {
  AppIconChoice.standard => arabic ? 'قياسية' : 'Standard',
  AppIconChoice.wave => arabic ? 'موجات صوتية' : 'Waveform',
  AppIconChoice.disc => arabic ? 'قرص' : 'Disc',
};

/// Display labels for the player-background chips.
String playerBackgroundLabel(
  SonataPlayerBackground v, {
  required bool arabic,
}) => switch (v) {
  SonataPlayerBackground.none => arabic ? 'لا شيء' : 'None',
  SonataPlayerBackground.artworkBlur =>
    arabic ? 'تمويه الغلاف' : 'Artwork blur',
  SonataPlayerBackground.gradient => arabic ? 'تدرّج' : 'Gradient',
  SonataPlayerBackground.aurora => arabic ? 'شفق قطبي' : 'Aurora',
  SonataPlayerBackground.snow => arabic ? 'ثلج' : 'Snow',
};

/// Display labels for the miniplayer-style dropdown.
String miniplayerStyleLabel(MiniplayerStyle s, {required bool arabic}) =>
    switch (s) {
      MiniplayerStyle.minimal =>
        arabic ? 'مصغّر (تشغيل فقط)' : 'Minimal (play only)',
      MiniplayerStyle.standard => arabic ? 'قياسي' : 'Standard',
      MiniplayerStyle.full => arabic ? 'كامل' : 'Full controls',
    };

/// Display labels for the streaming-quality dropdowns.
String ytAudioQualityLabel(YtAudioQuality q, {required bool arabic}) =>
    switch (q) {
      YtAudioQuality.best => arabic ? 'الأفضل المتاح' : 'Best available',
      YtAudioQuality.balanced =>
        arabic ? 'متوازن (حتى 160 كيلوبت)' : 'Balanced (≤160 kbps)',
      YtAudioQuality.dataSaver =>
        arabic ? 'توفير البيانات (حتى 72 كيلوبت)' : 'Data saver (≤72 kbps)',
      YtAudioQuality.lowest => arabic ? 'الأدنى المتاح' : 'Lowest available',
    };

String ytAudioCodecLabel(YtAudioCodec c, {required bool arabic}) => switch (c) {
  YtAudioCodec.any => arabic ? 'أي ترميز' : 'Any codec',
  YtAudioCodec.opus => arabic ? 'الأفضلية: Opus' : 'Prefer Opus',
  YtAudioCodec.aac => arabic ? 'الأفضلية: AAC' : 'Prefer AAC',
};

String ytArtworkQualityLabel(YtArtworkQuality q, {required bool arabic}) =>
    switch (q) {
      YtArtworkQuality.original =>
        arabic ? 'الأصلية (الأكبر)' : 'Original (largest)',
      YtArtworkQuality.high => arabic ? 'عالية' : 'High',
      YtArtworkQuality.medium => arabic ? 'متوسطة' : 'Medium',
      YtArtworkQuality.low => arabic ? 'منخفضة' : 'Low',
    };

/// Parses the excluded-folders field: comma-separated, trimmed,
/// empties dropped, duplicates removed (first occurrence wins).
List<String> parseExcludedFolders(String raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final part in raw.split(',')) {
    final value = part.trim();
    if (value.isEmpty || !seen.add(value)) continue;
    out.add(value);
  }
  return out;
}

/// Stored form of the excluded-folders list (comma-separated).
String formatExcludedFolders(Iterable<String> folders) =>
    folders.map((f) => f.trim()).where((f) => f.isNotEmpty).join(', ');

// ---------------------------------------------------------------------------
// Wave 10 helpers: Integrations + Backup (pure, unit-tested in
// test/wave10_settings_mounts_test.dart)
// ---------------------------------------------------------------------------

/// Pending-scrobble line for the Integrations section.
String formatPendingScrobbles(int count, {required bool arabic}) {
  if (arabic) return '$count من الاستماعات بانتظار الإرسال إلى ListenBrainz';
  return count == 1
      ? '1 listen waiting to send to ListenBrainz'
      : '$count listens waiting to send to ListenBrainz';
}

/// Profile prefs keys carried by a backup (allowlist; only keys actually
/// present in prefs are collected, and only these keys are restored).
const List<String> kBackupProfileKeys = <String>[
  'sonata.profile.v1',
  'name',
  'language',
  'theme',
  'black',
  'dynamicColor',
];

/// Raw smart-playlists prefs key carried by a backup (JSON string).
const String kSmartPlaylistsPrefsKey = 'smart.playlists.v1';

bool _isBackupScalar(Object? v) => v is String || v is num || v is bool;

/// JSON-encodable backup value for [v], or null when unsupported
/// (string lists pass through; other lists do not).
Object? _backupJsonValue(Object? v) {
  if (_isBackupScalar(v)) return v;
  if (v is List) {
    final strings = v.whereType<String>().toList();
    if (strings.length == v.length) return strings;
  }
  return null;
}

/// Raw prefs values for [kBackupProfileKeys] only (present keys, scalars
/// and string lists), ready for `settingsSection(...)`. Unrelated prefs
/// (tokens, queues, flags) never enter a backup.
Map<String, Object?> collectBackupProfile(SharedPreferences prefs) {
  final out = <String, Object?>{};
  for (final key in kBackupProfileKeys) {
    if (!prefs.containsKey(key)) continue;
    final Object? value;
    try {
      value = prefs.get(key);
    } catch (_) {
      continue;
    }
    final json = _backupJsonValue(value);
    if (json != null) out[key] = json;
  }
  return out;
}

/// Allowlist filter for a decoded backup `profile` section payload.
Map<String, Object?> backupProfileToRestore(Object? payload) {
  if (payload is! Map) return const <String, Object?>{};
  final allowed = kBackupProfileKeys.toSet();
  final out = <String, Object?>{};
  for (final entry in payload.entries) {
    final key = entry.key.toString();
    if (!allowed.contains(key)) continue;
    final json = _backupJsonValue(entry.value);
    if (json != null) out[key] = json;
  }
  return out;
}

/// The smart-playlists string carried by a backup `smart` section
/// (raw string payload, or a map holding [kSmartPlaylistsPrefsKey]).
String? backupSmartValue(Object? payload) {
  if (payload is String) return payload.isEmpty ? null : payload;
  if (payload is Map) {
    final value = payload[kSmartPlaylistsPrefsKey];
    return value is String && value.isNotEmpty ? value : null;
  }
  return null;
}

/// Shapes per-track listen aggregates for `listensSection(...)`.
Map<String, ({int count, int seconds, int lastMs})> listenShapeFromAggregates(
  Iterable<ListenAgg> aggregates,
) => <String, ({int count, int seconds, int lastMs})>{
  for (final a in aggregates)
    if (a.trackId.isNotEmpty)
      a.trackId: (count: a.count, seconds: a.seconds, lastMs: a.lastMs),
};

/// Bookmarks section payload: trackId → bookmark positions (ms), empty
/// tracks dropped. (backup.dart has no bookmarks builder; the raw map
/// is the pinned shape.)
Map<String, Object?> bookmarksSectionPayload(
  Map<String, List<int>> bookmarksByTrackId,
) => <String, Object?>{
  for (final e in bookmarksByTrackId.entries)
    if (e.value.isNotEmpty) e.key: List<int>.of(e.value),
};

String _twoDigits(int value) => value.toString().padLeft(2, '0');

/// `sonata-backup-<yyyy-MM-dd>.sonatabak` export filename for [when].
String backupExportFilename(DateTime when) =>
    'sonata-backup-${when.year}-${_twoDigits(when.month)}-${_twoDigits(when.day)}.sonatabak';

/// `yyyy-MM-dd HH:mm` rendering of a backup creation time.
String formatBackupDateTime(DateTime when) =>
    '${when.year}-${_twoDigits(when.month)}-${_twoDigits(when.day)} '
    '${_twoDigits(when.hour)}:${_twoDigits(when.minute)}';

/// Whether [bytes] carry the SNBK encrypted flag (header byte 5, bit 0),
/// peeked before any decryption attempt.
bool backupBytesEncrypted(List<int> bytes) =>
    bytes.length > 5 && (bytes[5] & kBackupFlagEncrypted) != 0;

/// Honest one-line message for a backup export/import failure.
String backupErrorText(Object error, {required bool arabic}) {
  final message = error.toString().toLowerCase();
  if (message.contains('password') || message.contains('decrypt')) {
    return arabic
        ? 'كلمة المرور خاطئة أو النسخة الاحتياطية تالفة'
        : 'Wrong password or corrupted backup';
  }
  return arabic
      ? 'تعذّر إتمام العملية. حاول مرة أخرى.'
      : 'Something went wrong. Please try again.';
}

/// One-line restore outcome (counts applied per section).
String restoreResultText({
  required int playlists,
  required int skippedTracks,
  required int lyrics,
  required int bookmarks,
  required int listens,
  required int profileKeys,
  required bool smart,
  required bool arabic,
}) {
  if (arabic) {
    final smartBit = smart ? '، القوائم الذكية' : '';
    return 'تمت الاستعادة: $playlists قائمة تشغيل، تخطّي $skippedTracks مقطوعات، '
        '$lyrics كلمات، $bookmarks إشارات مرجعية، $listens سجل استماع، '
        'الملف الشخصي ($profileKeys مفاتيح)$smartBit';
  }
  final smartBit = smart ? ', smart playlists' : '';
  return 'Restored: $playlists playlists, $skippedTracks tracks skipped, '
      '$lyrics lyrics, $bookmarks bookmarks, $listens listen records, '
      'profile ($profileKeys keys)$smartBit';
}

// ---------------------------------------------------------------------------
// Localization (inline EN/AR pairs; see file header)
// ---------------------------------------------------------------------------

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

/// Builds one settings section body (hub subpages and the inline
/// search view share these builders).
typedef _SectionBuilder = Widget Function(
  BuildContext context,
  SettingsState settings,
  bool arabic,
  SonataTokens tokens,
);

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _excludedController = TextEditingController();
  final TextEditingController _lbTokenController = TextEditingController();
  final TextEditingController _backupPasswordController =
      TextEditingController();
  final FocusNode _nameFocus = FocusNode();

  String _query = '';
  bool _nameFocused = false;

  // Slider drag overrides (committed on change-end only).
  double? _contrastDrag;
  double? _radiusDrag;
  double? _interfaceDrag;

  // Playback prefs mirrors (source of truth is SharedPreferences).
  int _crossfadeSeconds = 0;
  bool _replayGain = true;
  bool _sponsorBlock = true;

  // Notification customization (applied at AudioService.init).
  bool _notifOngoing = true;
  bool _notifBadge = false;
  bool _notifStopOnPause = true;

  // Library scan filters (stored; see kSettingsExcludedFoldersKey doc).
  int _minMs = 0;
  int _minKb = 0;

  // Integrations (wave 10): mirrors of the Scrobbler prefs flags plus the
  // ListenBrainz pending count (refreshed on open and after a flush).
  bool _lbEnabled = false;
  bool _subsonicEnabled = false;
  int _pendingScrobbles = 0;
  bool _integrationsBusy = false;

  // Backup (wave 10).
  bool _backupBusy = false;

  // Metadata repair bot (N8).
  bool _repairBusy = false;

  Scrobbler? _ownScrobbler;

  /// The conductor's shared [Scrobbler] when one is mounted (its queue
  /// is live); otherwise a lazily built [Scrobbler] over prefs + the
  /// shared http transport ([httpProvider] in lib/state.dart).
  Scrobbler get _scrobbler =>
      _tryConductor()?.scrobbler ??
      (_ownScrobbler ??= Scrobbler(
        prefs: ref.read(prefsProvider),
        http: ref.read(httpProvider),
      ));

  @override
  void initState() {
    super.initState();
    _nameController.text = ref.read(settingsProvider).value?.name ?? '';
    _nameFocus.addListener(() {
      if (_nameFocus.hasFocus != _nameFocused) {
        setState(() => _nameFocused = _nameFocus.hasFocus);
      }
    });
    final prefs = ref.read(prefsProvider);
    _crossfadeSeconds = (prefs.getInt(kCrossfadeSecondsKey) ?? 0).clamp(0, 30);
    _replayGain = prefs.getBool(kReplayGainEnabledKey) ?? true;
    _sponsorBlock = prefs.getBool(kSponsorBlockPrefsKey) ?? true;
    _notifOngoing = prefs.getBool(kNotifOngoingKey) ?? true;
    _notifBadge = prefs.getBool(kNotifBadgeKey) ?? false;
    _notifStopOnPause = prefs.getBool(kNotifStopOnPauseKey) ?? true;
    _excludedController.text = _readExcludedFolders(prefs);
    _minMs = prefs.getInt(kSettingsMinDurationMsKey) ?? 0;
    _minKb = prefs.getInt(kSettingsMinSizeKbKey) ?? 0;
    _lbEnabled = prefs.getBool(kScrobbleLbEnabledKey) ?? false;
    _subsonicEnabled = prefs.getBool(kScrobbleSubsonicEnabledKey) ?? false;
    _pendingScrobbles = ScrobbleQueue(prefs).length;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _nameController.dispose();
    _excludedController.dispose();
    _lbTokenController.dispose();
    _backupPasswordController.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  /// Reads the stored excluded-folders string, tolerating a legacy
  /// string-list value.
  static String _readExcludedFolders(dynamic prefs) {
    try {
      final asString = prefs.getString(kSettingsExcludedFoldersKey) as String?;
      if (asString != null) return asString;
    } catch (_) {
      // Fall through to the list form.
    }
    try {
      final asList =
          prefs.getStringList(kSettingsExcludedFoldersKey) as List<String>?;
      if (asList != null) return asList.join(', ');
    } catch (_) {
      // No stored value.
    }
    return '';
  }

  /// The conductor when provided (live playback state/prefs), else
  /// null — prefs writes below always happen so boot state is right
  /// even without a conductor override.
  Conductor? _tryConductor() {
    try {
      return ref.read(conductorProvider);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveProfile(SonataProfile profile) =>
      ref.read(settingsProvider.notifier).saveProfile(profile);

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Re-reads the durable ListenBrainz queue length from prefs (the
  /// source of truth every Scrobbler instance persists to).
  void _refreshPendingScrobbles() {
    final count = ScrobbleQueue(ref.read(prefsProvider)).length;
    if (mounted) setState(() => _pendingScrobbles = count);
  }

  @override
  Widget build(BuildContext context) {
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    final arabic = settings.locale.languageCode == 'ar';
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;

    // Keep the name field in sync with provider changes made elsewhere
    // (e.g. onboarding) without clobbering an in-progress edit.
    ref.listen(settingsProvider, (_, next) {
      final name = next.value?.name;
      if (name != null && !_nameFocused && _nameController.text != name) {
        _nameController.text = name;
      }
    });

    // Super-Namida Phase 2: hub-and-spoke presentation. Each
    // section's builder is pushed as its own page from the hub;
    // a non-empty search query keeps the legacy inline filtered
    // view so matches are visible without navigation.
    final sections = <({SettingsSectionMeta meta, _SectionBuilder builder})>[
      (meta: kSettingsSections[0], builder: _profileSection),
      (meta: kSettingsSections[1], builder: _appearanceSection),
      (meta: kSettingsSections[2], builder: _playbackSection),
      (meta: kSettingsSections[3], builder: _librarySection),
      (
        meta: kSettingsSections[4],
        builder: (_, _, _, _) => const JellyfinSection(),
      ),
      (
        meta: kSettingsSections[5],
        builder: (_, _, _, _) => const SubsonicSection(),
      ),
      (meta: kSettingsSections[6], builder: _integrationsSection),
      (meta: kSettingsSections[7], builder: _backupSection),
      (meta: kSettingsSections[8], builder: _streamingSection),
      (meta: kSettingsSections[9], builder: _aboutSection),
    ];
    final visible = [
      for (final s in sections)
        if (s.meta.matchesQuery(_query)) s,
    ];

    return Scaffold(
      appBar: AppBar(title: Text(_tr(arabic, 'Settings', 'الإعدادات'))),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spacingMd,
              tokens.spacingSm,
              tokens.spacingMd,
              tokens.spacingSm,
            ),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: _tr(arabic, 'Search settings', 'ابحث في الإعدادات'),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        tooltip: _tr(arabic, 'Clear search', 'مسح البحث'),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
            ),
          ),
          Expanded(
            child: _query.isEmpty
                ? _hubList(context, sections, arabic, tokens)
                : visible.isEmpty
                ? Center(
                    child: Text(
                      _tr(
                        arabic,
                        'No matching settings',
                        'لا توجد إعدادات مطابقة',
                      ),
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  )
                : ListView(
                    padding: EdgeInsets.fromLTRB(
                      tokens.spacingMd,
                      tokens.spacingSm,
                      tokens.spacingMd,
                      tokens.spacingLg,
                    ),
                    children: [
                      for (final s in visible) ...[
                        _sectionHeader(context, s.meta, arabic, tokens),
                        s.builder(context, settings, arabic, tokens),
                        SizedBox(height: tokens.spacingLg),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// Pushes [meta]'s dedicated settings page.
  void _openSectionPage(SettingsSectionMeta meta, _SectionBuilder builder) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SettingsSectionPage(meta: meta, builder: builder),
      ),
    );
  }

  /// Hub list (no search query): one large thumb-friendly tile per
  /// feature area, opening its dedicated page.
  Widget _hubList(
    BuildContext context,
    List<({SettingsSectionMeta meta, _SectionBuilder builder})> sections,
    bool arabic,
    SonataTokens tokens,
  ) {
    return ListView(
      padding: EdgeInsets.only(top: tokens.spacingSm),
      children: [
        for (final s in sections)
          ListTile(
            leading: Icon(settingsSectionIcon(s.meta.id)),
            title: Text(arabic ? s.meta.titleAr : s.meta.titleEn),
            subtitle: Text(arabic ? s.meta.summaryAr : s.meta.summaryEn),
            trailing: const Icon(Icons.chevron_right),
            minTileHeight: 64,
            onTap: () => _openSectionPage(s.meta, s.builder),
          ),
      ],
    );
  }

  Widget _sectionHeader(
    BuildContext context,
    SettingsSectionMeta meta,
    bool arabic,
    SonataTokens tokens,
  ) {
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spacingSm),
      child: Text(
        arabic ? meta.titleAr : meta.titleEn,
        style: Theme.of(context).textTheme.titleLarge,
      ),
    );
  }

  // -- shared controls -------------------------------------------------------

  Widget _chipRow<T>({
    required List<T> options,
    required T selected,
    required String Function(T value) label,
    required ValueChanged<T> onSelected,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final option in options)
          ChoiceChip(
            label: Text(label(option)),
            selected: option == selected,
            onSelected: (_) => onSelected(option),
          ),
      ],
    );
  }

  Widget _dropdown<T>({
    required String label,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
    String? subtitle,
  }) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label, helperText: subtitle),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          isExpanded: true,
          value: value,
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            Text(valueLabel),
          ],
        ),
        Slider(
          min: min,
          max: max,
          divisions: divisions,
          value: value.clamp(min, max).toDouble(),
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      ],
    );
  }

  // -- 1. Profile ------------------------------------------------------------

  Widget _profileSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    final notifier = ref.read(settingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _nameController,
          focusNode: _nameFocus,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Display name', 'اسم العرض'),
            prefixIcon: const Icon(Icons.person_outline),
            suffixIcon: IconButton(
              icon: const Icon(Icons.check),
              tooltip: _tr(arabic, 'Save name', 'حفظ الاسم'),
              onPressed: () async {
                await notifier.setName(_nameController.text);
                _nameFocus.unfocus();
              },
            ),
          ),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) async => notifier.setName(_nameController.text),
        ),
        SizedBox(height: tokens.spacingMd),
        Text(
          _tr(arabic, 'Language', 'اللغة'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tokens.spacingSm),
        SegmentedButton<Locale>(
          segments: const [
            ButtonSegment<Locale>(
              value: Locale('en'),
              label: Text('English'),
              icon: Icon(Icons.language),
            ),
            ButtonSegment<Locale>(
              value: Locale('ar'),
              label: Text('العربية'),
              icon: Icon(Icons.translate),
            ),
          ],
          selected: {settings.locale},
          onSelectionChanged: (selection) =>
              notifier.setLocale(selection.first),
        ),
      ],
    );
  }

  // -- 2. Appearance ---------------------------------------------------------

  Widget _appearanceSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    final profile = settings.profile;
    final color = profile.color;
    final gap = SizedBox(height: tokens.spacingMd);
    final miniGap = SizedBox(height: tokens.spacingSm);

    String modeLabel(SonataColorMode mode) => switch (mode) {
      SonataColorMode.system => _tr(arabic, 'System', 'النظام'),
      SonataColorMode.light => _tr(arabic, 'Light', 'فاتح'),
      SonataColorMode.dark => _tr(arabic, 'Dark', 'داكن'),
    };
    String shapeLabel(SonataShapePreset preset) => switch (preset) {
      SonataShapePreset.sharp => _tr(arabic, 'Sharp', 'حاد'),
      SonataShapePreset.standard => _tr(arabic, 'Standard', 'قياسي'),
      SonataShapePreset.rounded => _tr(arabic, 'Rounded', 'مستدير'),
      SonataShapePreset.pill => _tr(arabic, 'Pill', 'كبسولي'),
    };
    String typeLabel(SonataTypeScale scale) => switch (scale) {
      SonataTypeScale.standard => _tr(arabic, 'Standard', 'قياسي'),
      SonataTypeScale.emphasized => _tr(arabic, 'Emphasized', 'مُبرز'),
      SonataTypeScale.compact => _tr(arabic, 'Compact', 'مضغوط'),
      SonataTypeScale.large => _tr(arabic, 'Large', 'كبير'),
    };
    String fontLabel(SonataFontFamilyPref font) => switch (font) {
      SonataFontFamilyPref.system => _tr(arabic, 'System', 'النظام'),
      SonataFontFamilyPref.noto => 'Noto',
    };
    String densityLabel(SonataDensity density) => switch (density) {
      SonataDensity.comfortable => _tr(arabic, 'Comfortable', 'مريح'),
      SonataDensity.compact => _tr(arabic, 'Compact', 'مضغوط'),
      SonataDensity.spacious => _tr(arabic, 'Spacious', 'واسع'),
    };
    String artworkLabel(SonataArtworkScope scope) => switch (scope) {
      SonataArtworkScope.off => _tr(arabic, 'Off', 'إيقاف'),
      SonataArtworkScope.miniOnly => _tr(arabic, 'Mini only', 'المصغّر فقط'),
      SonataArtworkScope.playerOnly => _tr(
        arabic,
        'Player only',
        'المشغّل فقط',
      ),
      SonataArtworkScope.appWide => _tr(arabic, 'App-wide', 'التطبيق بالكامل'),
    };

    final contrast = _contrastDrag ?? color.contrastLevel;
    final radius = _radiusDrag ?? profile.shape.radiusMultiplier;
    final interfaceScale = _interfaceDrag ?? profile.type.interfaceScale;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _tr(arabic, 'Color mode', 'وضع اللون'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<SonataColorMode>(
          options: SonataColorMode.values,
          selected: color.mode,
          label: modeLabel,
          onSelected: (mode) =>
              _saveProfile(profile.copyWith(color: color.copyWith(mode: mode))),
        ),
        gap,
        Text(
          _tr(arabic, 'Scheme variant', 'نمط الألوان'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<String>(
          options: kSettingsVariantNames,
          selected: color.variant,
          label: (name) => name,
          onSelected: (variant) => _saveProfile(
            profile.copyWith(color: color.copyWith(variant: variant)),
          ),
        ),
        gap,
        _dropdown<SonataArtworkScope>(
          label: _tr(arabic, 'Artwork color', 'لون الغلاف'),
          subtitle: _tr(
            arabic,
            'Artwork color for app theme (player preview next wave)',
            'لون الغلاف لسمة التطبيق (معاينة المشغّل في الموجة القادمة)',
          ),
          value: color.artworkScope,
          items: [
            for (final scope in SonataArtworkScope.values)
              DropdownMenuItem<SonataArtworkScope>(
                value: scope,
                child: Text(artworkLabel(scope)),
              ),
          ],
          onChanged: (scope) {
            if (scope == null) return;
            _saveProfile(
              profile.copyWith(color: color.copyWith(artworkScope: scope)),
            );
          },
        ),
        SwitchListTile(
          title: Text(_tr(arabic, 'AMOLED true black', 'أسود حقيقي AMOLED')),
          subtitle: Text(
            _tr(
              arabic,
              'Pure-black surfaces in dark mode',
              'أسطح سوداء خالصة في الوضع الداكن',
            ),
          ),
          value: color.amoled,
          onChanged: (v) =>
              _saveProfile(profile.copyWith(color: color.copyWith(amoled: v))),
        ),
        _sliderRow(
          label: _tr(arabic, 'Contrast', 'التباين'),
          valueLabel: contrast > 0
              ? '+${contrast.toStringAsFixed(1)}'
              : contrast.toStringAsFixed(1),
          value: contrast,
          min: -1,
          max: 1,
          divisions: 20,
          onChanged: (v) => setState(() => _contrastDrag = v),
          onChangeEnd: (v) {
            setState(() => _contrastDrag = null);
            _saveProfile(
              profile.copyWith(color: color.copyWith(contrastLevel: v)),
            );
          },
        ),
        gap,
        Text(
          _tr(arabic, 'Corner shape', 'شكل الزوايا'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<SonataShapePreset>(
          options: SonataShapePreset.values,
          selected: profile.shape.preset,
          label: shapeLabel,
          onSelected: (preset) => _saveProfile(
            profile.copyWith(shape: profile.shape.copyWith(preset: preset)),
          ),
        ),
        miniGap,
        _sliderRow(
          label: _tr(arabic, 'Corner radius', 'نصف قطر الزوايا'),
          valueLabel: '${radius.toStringAsFixed(1)}×',
          value: radius,
          min: 0.5,
          max: 2,
          divisions: 15,
          onChanged: (v) => setState(() => _radiusDrag = v),
          onChangeEnd: (v) {
            setState(() => _radiusDrag = null);
            _saveProfile(
              profile.copyWith(
                shape: profile.shape.copyWith(radiusMultiplier: v),
              ),
            );
          },
        ),
        gap,
        Text(
          _tr(arabic, 'Text size', 'حجم النص'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<SonataTypeScale>(
          options: SonataTypeScale.values,
          selected: profile.type.scale,
          label: typeLabel,
          onSelected: (scale) => _saveProfile(
            profile.copyWith(type: profile.type.copyWith(scale: scale)),
          ),
        ),
        miniGap,
        Text(
          _tr(arabic, 'Font', 'الخط'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<SonataFontFamilyPref>(
          options: SonataFontFamilyPref.values,
          selected: profile.type.font,
          label: fontLabel,
          onSelected: (font) => _saveProfile(
            profile.copyWith(type: profile.type.copyWith(font: font)),
          ),
        ),
        miniGap,
        _sliderRow(
          label: _tr(arabic, 'Interface scale', 'مقياس الواجهة'),
          valueLabel: '${interfaceScale.toStringAsFixed(2)}×',
          value: interfaceScale,
          min: 0.9,
          max: 1.2,
          divisions: 6,
          onChanged: (v) => setState(() => _interfaceDrag = v),
          onChangeEnd: (v) {
            setState(() => _interfaceDrag = null);
            _saveProfile(
              profile.copyWith(type: profile.type.copyWith(interfaceScale: v)),
            );
          },
        ),
        gap,
        Text(
          _tr(arabic, 'Density', 'الكثافة'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<SonataDensity>(
          options: SonataDensity.values,
          selected: profile.density,
          label: densityLabel,
          onSelected: (density) =>
              _saveProfile(profile.copyWith(density: density)),
        ),
        gap,
        Text(
          _tr(arabic, 'Player background', 'خلفية المشغّل'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<SonataPlayerBackground>(
          options: SonataPlayerBackground.values,
          selected: profile.layout.playerBackground,
          label: (v) => playerBackgroundLabel(v, arabic: arabic),
          onSelected: (v) => _saveProfile(
            profile.copyWith(
              layout: profile.layout.copyWith(playerBackground: v),
            ),
          ),
        ),
        gap,
        Text(
          _tr(arabic, 'Player layout', 'تخطيط المشغّل'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<SonataNowPlayingLayout>(
          options: SonataNowPlayingLayout.values,
          selected: profile.layout.nowPlaying,
          label: (v) => nowPlayingLayoutLabel(v, arabic: arabic),
          onSelected: (v) => _saveProfile(
            profile.copyWith(layout: profile.layout.copyWith(nowPlaying: v)),
          ),
        ),
        gap,
        _dropdown<MiniplayerStyle>(
          label: _tr(arabic, 'Miniplayer style', 'أسلوب المشغّل المصغّر'),
          subtitle: _tr(
            arabic,
            'How much transport furniture the miniplayer carries',
            'مقدار أزرار التحكم في المشغّل المصغّر',
          ),
          value: MiniplayerStyle.fromStored(
            ref.read(prefsProvider).getString(MiniplayerKeys.style),
          ),
          items: [
            for (final s in MiniplayerStyle.values)
              DropdownMenuItem<MiniplayerStyle>(
                value: s,
                child: Text(miniplayerStyleLabel(s, arabic: arabic)),
              ),
          ],
          onChanged: (s) {
            if (s == null) return;
            unawaited(
              ref.read(prefsProvider).setString(MiniplayerKeys.style, s.name),
            );
            setState(() {});
          },
        ),
        gap,
        _dropdown<AppIconChoice>(
          label: _tr(arabic, 'App icon', 'أيقونة التطبيق'),
          subtitle: _tr(
            arabic,
            'Launcher icon shown on your home screen',
            'أيقونة المشغّل المعروضة على الشاشة الرئيسية',
          ),
          value: AppIconChoice.fromStored(
            ref.read(prefsProvider).getString(AppIconKeys.choice),
          ),
          items: [
            for (final c in AppIconChoice.values)
              DropdownMenuItem<AppIconChoice>(
                value: c,
                child: Text(appIconLabel(c, arabic: arabic)),
              ),
          ],
          onChanged: (c) async {
            if (c == null) return;
            await ref.read(prefsProvider).setString(AppIconKeys.choice, c.name);
            await setAppIconChoice(c);
            if (mounted) setState(() {});
          },
        ),
        gap,
        Text(
          _tr(arabic, 'Player wallpaper', 'خلفية المشغّل'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        Row(
          children: [
            Expanded(
              child: Text(
                ref.read(prefsProvider).getString(WallpaperKeys.path) == null
                    ? _tr(arabic, 'No wallpaper chosen', 'لم يتم اختيار خلفية')
                    : _tr(arabic, 'Wallpaper active', 'الخلفية مفعّلة'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            FilledButton.tonal(
              onPressed: () async {
                final picked = await FilePicker.pickFiles(type: FileType.image);
                if (picked.isEmpty || !context.mounted) return;
                final path = picked.first.path;
                if (path == null || !context.mounted) return;
                await ref
                    .read(prefsProvider)
                    .setString(WallpaperKeys.path, path);
                if (mounted) setState(() {});
              },
              child: Text(_tr(arabic, 'Choose image', 'اختر صورة')),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () async {
                await ref.read(prefsProvider).remove(WallpaperKeys.path);
                setState(() {});
              },
              child: Text(_tr(arabic, 'Clear', 'مسح')),
            ),
          ],
        ),
        miniGap,
        _sliderRow(
          label: _tr(arabic, 'Wallpaper blur', 'تمويه الخلفية'),
          valueLabel:
              '${((ref.read(prefsProvider).getDouble(WallpaperKeys.blur) ?? 0.5) * 100).round()}%',
          value: clampWallpaperBlur(
            ref.read(prefsProvider).getDouble(WallpaperKeys.blur) ?? 0.5,
          ),
          min: 0,
          max: 1,
          divisions: 10,
          onChanged: (v) {
            unawaited(ref.read(prefsProvider).setDouble(WallpaperKeys.blur, v));
            setState(() {});
          },
          onChangeEnd: (_) {},
        ),
        _sliderRow(
          label: _tr(arabic, 'Wallpaper dim', 'تعتيم الخلفية'),
          valueLabel:
              '${((ref.read(prefsProvider).getDouble(WallpaperKeys.dim) ?? 0.45) * 100).round()}%',
          value: clampWallpaperDim(
            ref.read(prefsProvider).getDouble(WallpaperKeys.dim) ?? 0.45,
          ),
          min: 0,
          max: 0.9,
          divisions: 9,
          onChanged: (v) {
            unawaited(ref.read(prefsProvider).setDouble(WallpaperKeys.dim, v));
            setState(() {});
          },
          onChangeEnd: (_) {},
        ),
        gap,
        Text(
          _tr(arabic, 'Presets', 'الإعدادات الجاهزة'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in kSettingsPresetNames)
              ChoiceChip(
                label: Text(name),
                selected: profile == settingsPresetProfile(name),
                onSelected: (_) => _saveProfile(settingsPresetProfile(name)),
              ),
          ],
        ),
      ],
    );
  }

  // -- 3. Playback -----------------------------------------------------------

  Widget _playbackSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _tr(arabic, 'Crossfade', 'التلاشي التدريجي'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tokens.spacingSm),
        _chipRow<int>(
          options: kSettingsCrossfadeOptions,
          selected: _crossfadeSeconds,
          label: (s) => s == 0 ? _tr(arabic, 'Off', 'إيقاف') : '${s}s',
          onSelected: (s) async {
            setState(() => _crossfadeSeconds = s);
            await ref.read(prefsProvider).setInt(kCrossfadeSecondsKey, s);
            await _tryConductor()?.setCrossfadeSeconds(s);
          },
        ),
        SwitchListTile(
          title: const Text('ReplayGain'),
          subtitle: Text(
            _tr(
              arabic,
              'Match loudness between tracks',
              'مطابقة مستوى الصوت بين المقاطع',
            ),
          ),
          value: _replayGain,
          onChanged: (v) async {
            setState(() => _replayGain = v);
            await ref.read(prefsProvider).setBool(kReplayGainEnabledKey, v);
            // Re-apply the current track so the change is audible now.
            await _tryConductor()?.refreshSoundForCurrent();
          },
        ),
        SwitchListTile(
          title: Text(
            _tr(arabic, 'Skip sponsor segments', 'تخطي المقاطع المموّلة'),
          ),
          subtitle: Text(
            _tr(
              arabic,
              'YouTube only, via SponsorBlock',
              'يوتيوب فقط، عبر SponsorBlock',
            ),
          ),
          value: _sponsorBlock,
          onChanged: (v) async {
            setState(() => _sponsorBlock = v);
            await ref.read(prefsProvider).setBool(kSponsorBlockPrefsKey, v);
          },
        ),
        const SizedBox(height: 8),
        Text(
          _tr(arabic, 'Notification', 'الإشعارات'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SwitchListTile(
          title: Text(_tr(arabic, 'Ongoing notification', 'إشعار مستمر')),
          subtitle: Text(
            _tr(
              arabic,
              'Keep the media notification in the shade while paused (applies on next start)',
              'إبقاء إشعار الوسائط في الظل أثناء الإيقاف (يُطبق عند التشغيل التالي)',
            ),
          ),
          value: _notifOngoing,
          onChanged: (v) async {
            setState(() => _notifOngoing = v);
            await ref.read(prefsProvider).setBool(kNotifOngoingKey, v);
          },
        ),
        SwitchListTile(
          title: Text(_tr(arabic, 'Notification badge', 'شارة الإشعارات')),
          subtitle: Text(
            _tr(
              arabic,
              'Show a badge on the app icon (applies on next start)',
              'إظهار شارة على أيقونة التطبيق (يُطبق عند التشغيل التالي)',
            ),
          ),
          value: _notifBadge,
          onChanged: (v) async {
            setState(() => _notifBadge = v);
            await ref.read(prefsProvider).setBool(kNotifBadgeKey, v);
          },
        ),
        SwitchListTile(
          title: Text(
            _tr(
              arabic,
              'Stop foreground on pause',
              'إيقاف المقدمة عند الإيقاف المؤقت',
            ),
          ),
          subtitle: Text(
            _tr(
              arabic,
              'Let the service stop when paused (applies on next start)',
              'السماح بتوقف الخدمة عند الإيقاف المؤقت (يُطبق عند التشغيل التالي)',
            ),
          ),
          value: _notifStopOnPause,
          onChanged: (v) async {
            setState(() => _notifStopOnPause = v);
            await ref.read(prefsProvider).setBool(kNotifStopOnPauseKey, v);
          },
        ),
        SizedBox(height: tokens.spacingMd),
        Text(
          _tr(arabic, 'Artwork gestures', 'إيماءات الغلاف'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tokens.spacingSm),
        for (final gesture in kArtworkGestures)
          Padding(
            padding: EdgeInsets.only(bottom: tokens.spacingSm),
            child: _dropdown<String>(
              label: gestureNameLabel(gesture, arabic: arabic),
              value:
                  settings.profile.gestures[gesture] ??
                  SonataProfile.defaultGestures[gesture] ??
                  'none',
              items: [
                for (final id in kGestureActionIds)
                  DropdownMenuItem<String>(
                    value: id,
                    child: Text(gestureActionLabel(id, arabic: arabic)),
                  ),
              ],
              onChanged: (v) {
                if (v == null) return;
                _saveProfile(
                  settings.profile.copyWith(
                    gestures: {...settings.profile.gestures, gesture: v},
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  // -- 4. Library ------------------------------------------------------------

  Future<void> _applyLibraryFilters(bool arabic) async {
    final prefs = ref.read(prefsProvider);
    await prefs.setString(
      kSettingsExcludedFoldersKey,
      formatExcludedFolders(parseExcludedFolders(_excludedController.text)),
    );
    await prefs.setInt(kSettingsMinDurationMsKey, _minMs);
    await prefs.setInt(kSettingsMinSizeKbKey, _minKb);
    ref.invalidate(collectionProvider);
    await ref.read(collectionProvider.notifier).scan();
    _notice(
      _tr(
        arabic,
        'Filters saved — library rescanned',
        'حُفظت المرشحات — أُعيد مسح المكتبة',
      ),
    );
  }

  Widget _librarySection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    String durationLabel(int ms) => switch (ms) {
      0 => _tr(arabic, 'Any', 'أي'),
      30000 => '30s',
      _ => '60s',
    };
    String sizeLabel(int kb) => switch (kb) {
      0 => _tr(arabic, 'Any', 'أي'),
      100 => '100KB',
      _ => '1MB',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _excludedController,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Excluded folders', 'المجلدات المستبعدة'),
            hintText: 'Podcasts, Audiobooks',
            helperText: _tr(
              arabic,
              'Comma-separated folder names or paths',
              'أسماء مجلدات أو مسارات مفصولة بفواصل',
            ),
          ),
        ),
        SizedBox(height: tokens.spacingMd),
        _dropdown<int>(
          label: _tr(arabic, 'Minimum duration', 'الحد الأدنى للمدة'),
          value: _minMs,
          items: [
            for (final ms in kSettingsMinDurationOptionsMs)
              DropdownMenuItem<int>(value: ms, child: Text(durationLabel(ms))),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() => _minMs = v);
          },
        ),
        SizedBox(height: tokens.spacingMd),
        _dropdown<int>(
          label: _tr(arabic, 'Minimum size', 'الحد الأدنى للحجم'),
          value: _minKb,
          items: [
            for (final kb in kSettingsMinSizeOptionsKb)
              DropdownMenuItem<int>(value: kb, child: Text(sizeLabel(kb))),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() => _minKb = v);
          },
        ),
        SizedBox(height: tokens.spacingMd),
        FilledButton.icon(
          onPressed: () => _applyLibraryFilters(arabic),
          icon: const Icon(Icons.refresh),
          label: Text(_tr(arabic, 'Apply and rescan', 'تطبيق وإعادة المسح')),
        ),
        SizedBox(height: tokens.spacingMd),
        // Track-tile customization (Super-Namida Phase 3/4).
        _dropdown<TileSwipeAction>(
          label: _tr(
            arabic,
            'Swipe right on a track',
            'التمرير لليمين على مقطع',
          ),
          subtitle: _tr(
            arabic,
            'Action when a track row is swiped towards the end',
            'الإجراء عند تمرير صف المقطع باتجاه النهاية',
          ),
          value: TileSwipeAction.fromStored(
            ref.read(prefsProvider).getString(TileCustomizationKeys.swipeStart),
            TileSwipeDefaults.swipeStart,
          ),
          items: [
            for (final a in TileSwipeAction.values)
              DropdownMenuItem<TileSwipeAction>(
                value: a,
                child: Text(swipeActionLabel(a, arabic: arabic)),
              ),
          ],
          onChanged: (a) {
            if (a == null) return;
            unawaited(
              ref
                  .read(prefsProvider)
                  .setString(TileCustomizationKeys.swipeStart, a.name),
            );
            setState(() {});
          },
        ),
        SizedBox(height: tokens.spacingMd),
        _dropdown<TileSwipeAction>(
          label: _tr(
            arabic,
            'Swipe left on a track',
            'التمرير لليسار على مقطع',
          ),
          subtitle: _tr(
            arabic,
            'Action when a track row is swiped towards the start',
            'الإجراء عند تمرير صف المقطع باتجاه البداية',
          ),
          value: TileSwipeAction.fromStored(
            ref.read(prefsProvider).getString(TileCustomizationKeys.swipeEnd),
            TileSwipeDefaults.swipeEnd,
          ),
          items: [
            for (final a in TileSwipeAction.values)
              DropdownMenuItem<TileSwipeAction>(
                value: a,
                child: Text(swipeActionLabel(a, arabic: arabic)),
              ),
          ],
          onChanged: (a) {
            if (a == null) return;
            unawaited(
              ref
                  .read(prefsProvider)
                  .setString(TileCustomizationKeys.swipeEnd, a.name),
            );
            setState(() {});
          },
        ),
        SwitchListTile(
          title: Text(
            _tr(arabic, 'Favourite button on tiles', 'زر المفضلة على الصفوف'),
          ),
          subtitle: Text(
            _tr(
              arabic,
              'Show the heart button on every track row',
              'إظهار زر القلب على كل صف مقطع',
            ),
          ),
          value:
              ref
                  .read(prefsProvider)
                  .getBool(TileCustomizationKeys.showFavouriteButton) ??
              true,
          onChanged: (v) {
            unawaited(
              ref
                  .read(prefsProvider)
                  .setBool(TileCustomizationKeys.showFavouriteButton, v),
            );
            setState(() {});
          },
        ),
        SwitchListTile(
          title: Text(
            _tr(arabic, 'Duration in tile subtitle', 'المدة في وصف الصف'),
          ),
          value:
              ref
                  .read(prefsProvider)
                  .getBool(TileCustomizationKeys.showDuration) ??
              true,
          onChanged: (v) {
            unawaited(
              ref
                  .read(prefsProvider)
                  .setBool(TileCustomizationKeys.showDuration, v),
            );
            setState(() {});
          },
        ),
        SwitchListTile(
          title: Text(
            _tr(arabic, 'Album in tile subtitle', 'الألبوم في وصف الصف'),
          ),
          subtitle: Text(
            _tr(
              arabic,
              'Adds the album name between artist and duration',
              'يضيف اسم الألبوم بين الفنان والمدة',
            ),
          ),
          value:
              ref
                  .read(prefsProvider)
                  .getBool(TileCustomizationKeys.showAlbum) ??
              false,
          onChanged: (v) {
            unawaited(
              ref
                  .read(prefsProvider)
                  .setBool(TileCustomizationKeys.showAlbum, v),
            );
            setState(() {});
          },
        ),
        SizedBox(height: tokens.spacingMd),
        OutlinedButton.icon(
          onPressed: _repairBusy ? null : () => _runRepairBot(arabic),
          icon: _repairBusy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.healing_rounded),
          label: Text(
            _tr(
              arabic,
              'Repair metadata (MusicBrainz)',
              'إصلاح البيانات الوصفية',
            ),
          ),
        ),
        Text(
          _tr(
            arabic,
            'Uses stored MusicBrainz IDs to correct titles, artists and albums. Nothing changes without your confirmation.',
            'يستخدم معرّفات MusicBrainz المحفوظة لتصحيح العناوين والفنانين والألبومات. لا شيء يتغيّر دون تأكيدك.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  /// Runs the MBID repair bot over the library, shows proposals for
  /// confirmation, and applies accepted repairs to the database.
  Future<void> _runRepairBot(bool arabic) async {
    if (_repairBusy) return;
    setState(() => _repairBusy = true);
    try {
      final tracks = ref.read(collectionProvider).value ?? const <Track>[];
      final bot = RepairBot(http: ref.read(httpProvider));
      final candidates = tracks.where(bot.isCandidate).length;
      if (candidates == 0) {
        if (!mounted) return;
        _notice(
          _tr(
            arabic,
            'No tracks with MusicBrainz IDs to repair',
            'لا توجد مقاطع بمعرّفات MusicBrainz للإصلاح',
          ),
        );
        return;
      }
      final proposals = await bot.scan(tracks);
      if (!mounted) return;
      if (proposals.isEmpty) {
        _notice(
          _tr(
            arabic,
            'All metadata already matches MusicBrainz',
            'كل البيانات مطابقة لـ MusicBrainz',
          ),
        );
        return;
      }
      final apply = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            _tr(arabic, 'Metadata repairs', 'إصلاحات البيانات الوصفية'),
          ),
          content: SizedBox(
            width: 420,
            height: 320,
            child: ListView(
              children: [
                for (final proposal in proposals)
                  ListTile(
                    dense: true,
                    title: Text(proposal.original.title),
                    subtitle: Text(
                      proposal.patches
                          .map((p) => '${p.field}: "${p.from}" → "${p.to}"')
                          .join('\n'),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                _tr(
                  arabic,
                  'Apply ${proposals.length} repairs',
                  'تطبيق الإصلاحات',
                ),
              ),
            ),
          ],
        ),
      );
      if (!mounted || apply != true) return;
      await ref.read(trackRepositoryProvider).upsertAll([
        for (final p in proposals) p.repaired,
      ]);
      ref.invalidate(collectionProvider);
      if (!mounted) return;
      _notice(
        _tr(
          arabic,
          'Repaired ${proposals.length} tracks',
          'تم إصلاح ${proposals.length} مقطع',
        ),
      );
    } catch (_) {
      if (mounted) {
        _notice(
          _tr(arabic, 'Metadata repair failed', 'فشل إصلاح البيانات الوصفية'),
        );
      }
    } finally {
      if (mounted) setState(() => _repairBusy = false);
    }
  }

  // -- 5. Integrations -------------------------------------------------------

  void _setLbEnabled(bool value) {
    setState(() => _lbEnabled = value);
    _scrobbler.lbEnabled = value;
  }

  void _setSubsonicEnabled(bool value) {
    setState(() => _subsonicEnabled = value);
    _scrobbler.subsonicEnabled = value;
  }

  Future<void> _saveLbToken(bool arabic) async {
    if (_integrationsBusy) return;
    setState(() => _integrationsBusy = true);
    final typed = _lbTokenController.text.trim();
    try {
      await _scrobbler.writeToken(typed);
      if (!mounted) return;
      _notice(
        _tr(
          arabic,
          typed.isEmpty ? 'Token cleared' : 'Token saved',
          typed.isEmpty ? 'مُسح الرمز' : 'حُفظ الرمز',
        ),
      );
    } catch (_) {
      if (mounted) {
        _notice(_tr(arabic, 'Could not save the token', 'تعذّر حفظ الرمز'));
      }
    } finally {
      if (mounted) setState(() => _integrationsBusy = false);
    }
  }

  Future<void> _testLbToken(bool arabic) async {
    if (_integrationsBusy) return;
    setState(() => _integrationsBusy = true);
    try {
      final typed = _lbTokenController.text.trim();
      final token = typed.isNotEmpty ? typed : await _scrobbler.readToken();
      if (!mounted) return;
      if (token == null || token.isEmpty) {
        _notice(
          _tr(
            arabic,
            'Enter or save a ListenBrainz token first',
            'أدخل رمز ListenBrainz أو احفظه أولاً',
          ),
        );
        return;
      }
      final validMsg = _tr(
        arabic,
        'ListenBrainz token is valid',
        'رمز ListenBrainz صالح',
      );
      final invalidMsg = _tr(
        arabic,
        'ListenBrainz token is invalid',
        'رمز ListenBrainz غير صالح',
      );
      final failedMsg = _tr(
        arabic,
        'Could not validate the token. Check your connection.',
        'تعذّر التحقق من الرمز. تحقق من الاتصال.',
      );
      try {
        final response = await ref
            .read(httpProvider)
            .get<dynamic>(
              '$kListenBrainzEndpoint/1/validate-token',
              options: Options(
                headers: <String, Object?>{'Authorization': 'Token $token'},
              ),
            );
        final data = response.data;
        final status = response.statusCode ?? 0;
        final valid =
            status >= 200 &&
            status < 300 &&
            data is Map &&
            data['valid'] == true;
        if (mounted) _notice(valid ? validMsg : invalidMsg);
      } on DioException catch (error) {
        if (!mounted) return;
        _notice(error.response?.statusCode == 401 ? invalidMsg : failedMsg);
      } catch (_) {
        if (mounted) _notice(failedMsg);
      }
    } finally {
      if (mounted) setState(() => _integrationsBusy = false);
    }
  }

  Future<void> _submitScrobblesNow(bool arabic) async {
    if (_integrationsBusy) return;
    setState(() => _integrationsBusy = true);
    try {
      final submitted = await _scrobbler.flush();
      if (!mounted) return;
      _refreshPendingScrobbles();
      final pending = _pendingScrobbles;
      final String message;
      if (submitted > 0) {
        message = _tr(
          arabic,
          'Submitted $submitted listen(s) — $pending pending',
          'أُرسل $submitted — ما زال $pending بانتظار الإرسال',
        );
      } else if (pending == 0) {
        message = _tr(
          arabic,
          'Nothing waiting to submit',
          'لا شيء بانتظار الإرسال',
        );
      } else {
        message = _tr(
          arabic,
          'Could not submit listens — still $pending pending. '
              'Check ListenBrainz is on and the token is saved.',
          'تعذّر إرسال الاستماعات — ما زال $pending بانتظار الإرسال. '
              'تحقق من تفعيل ListenBrainz وحفظ الرمز.',
        );
      }
      _notice(message);
    } finally {
      if (mounted) setState(() => _integrationsBusy = false);
    }
  }

  Widget _integrationsSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    final gap = SizedBox(height: tokens.spacingMd);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          title: const Text('ListenBrainz'),
          subtitle: Text(
            _tr(
              arabic,
              'Send your listening history to ListenBrainz',
              'إرسال سجل الاستماع إلى ListenBrainz',
            ),
          ),
          value: _lbEnabled,
          onChanged: _integrationsBusy ? null : _setLbEnabled,
        ),
        TextField(
          controller: _lbTokenController,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'ListenBrainz token', 'رمز ListenBrainz'),
            helperText: _tr(
              arabic,
              'Saved securely on this device. Saving it empty clears '
                  'the token.',
              'يُحفظ بأمان على هذا الجهاز. حفظه فارغاً يمسح الرمز.',
            ),
            prefixIcon: const Icon(Icons.key_outlined),
          ),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _saveLbToken(arabic),
        ),
        SizedBox(height: tokens.spacingSm),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _integrationsBusy ? null : () => _saveLbToken(arabic),
              icon: const Icon(Icons.save_outlined),
              label: Text(_tr(arabic, 'Save token', 'حفظ الرمز')),
            ),
            OutlinedButton.icon(
              onPressed: _integrationsBusy ? null : () => _testLbToken(arabic),
              icon: const Icon(Icons.verified_outlined),
              label: Text(_tr(arabic, 'Test token', 'اختبار الرمز')),
            ),
          ],
        ),
        gap,
        Text(formatPendingScrobbles(_pendingScrobbles, arabic: arabic)),
        SizedBox(height: tokens.spacingSm),
        FilledButton.icon(
          onPressed: _integrationsBusy
              ? null
              : () => _submitScrobblesNow(arabic),
          icon: const Icon(Icons.cloud_upload_outlined),
          label: Text(_tr(arabic, 'Submit now', 'إرسال الآن')),
        ),
        gap,
        SwitchListTile(
          title: Text(
            _tr(arabic, 'Subsonic scrobbling', 'التسجيل في Subsonic'),
          ),
          subtitle: Text(
            _tr(
              arabic,
              'Also report plays to your Subsonic server — set up that '
                  'server in the server section above',
              'أبلغ عن التشغيلات إلى خادم Subsonic أيضاً — هيّئ ذلك '
                  'الخادم في قسم الخادم أعلاه',
            ),
          ),
          value: _subsonicEnabled,
          onChanged: _integrationsBusy ? null : _setSubsonicEnabled,
        ),
        if (_integrationsBusy) ...[gap, const LinearProgressIndicator()],
      ],
    );
  }

  // -- 6. Backup -------------------------------------------------------------

  Future<Map<String, Object?>> _collectBackupSections() async {
    final playlistsRepo = ref.read(playlistRepositoryProvider);
    final tracksRepo = ref.read(trackRepositoryProvider);
    final listensRepo = ref.read(listenRepositoryProvider);
    final lyricsRepo = ref.read(lyricsRepositoryProvider);
    final bookmarksRepo = ref.read(bookmarkRepositoryProvider);
    final prefs = ref.read(prefsProvider);

    List<String> names;
    try {
      names = await playlistsRepo.watchListNames().first;
    } catch (_) {
      names = await playlistsRepo.listNames();
    }
    final playlistData = <({String name, List<String> trackIds})>[];
    final playlistTrackIds = <String>{};
    for (final name in names) {
      final ids = [for (final t in await playlistsRepo.entries(name)) t.id];
      playlistTrackIds.addAll(ids);
      playlistData.add((name: name, trackIds: ids));
    }

    final availableIds = [for (final t in await tracksRepo.available()) t.id];

    final lyricsByTrack = <String, String>{};
    for (final id in availableIds) {
      final data = await lyricsRepo.get(id);
      if (data != null && data.body.isNotEmpty) {
        lyricsByTrack[data.trackId] = data.body;
      }
    }

    final bookmarksByTrack = <String, List<int>>{};
    for (final id in <String>{...availableIds, ...playlistTrackIds}) {
      final rows = await bookmarksRepo.forTrack(id);
      if (rows.isNotEmpty) {
        bookmarksByTrack[id] = [for (final r in rows) r.ms];
      }
    }

    final aggregates = await listensRepo.aggregates(limit: 100000);
    final sections = <String, Object?>{
      'playlists': playlistsSection(playlistData),
      'lyrics': lyricsSection(lyricsByTrack),
      'bookmarks': bookmarksSectionPayload(bookmarksByTrack),
      'listens': listensSection(listenShapeFromAggregates(aggregates)),
    };
    final profile = collectBackupProfile(prefs);
    if (profile.isNotEmpty) sections['profile'] = settingsSection(profile);
    String? smart;
    try {
      smart = prefs.getString(kSmartPlaylistsPrefsKey);
    } catch (_) {
      smart = null;
    }
    if (smart != null && smart.isNotEmpty) sections['smart'] = smart;
    return sections;
  }

  /// Writes [bytes] to a user-chosen `.sonatabak` file via the system
  /// save dialog (file_picker 13: `saveFile` takes the bytes and
  /// returns the saved [Uri], writing them itself — SAF on Android).
  /// For `file://` results the write is verified/completed with
  /// dart:io so a path-only picker cannot leave an empty file; when
  /// `saveFile` throws, a directory-picker + manual write fallback
  /// runs. False = cancelled or failed.
  Future<bool> _saveBackupBytes(
    Uint8List bytes,
    String filename,
    bool arabic,
  ) async {
    Uri? savedUri;
    var saveThrew = false;
    try {
      savedUri = await FilePicker.saveFile(
        dialogTitle: _tr(arabic, 'Save backup', 'حفظ النسخة الاحتياطية'),
        fileName: filename,
        bytes: bytes,
        mimeType: 'application/octet-stream',
      );
    } catch (_) {
      saveThrew = true;
    }
    if (savedUri != null) {
      if (savedUri.scheme == 'file') {
        try {
          final file = File(savedUri.toFilePath());
          if (await file.exists() && await file.length() == bytes.length) {
            return true;
          }
          await file.writeAsBytes(bytes, flush: true);
          return true;
        } catch (_) {
          return false;
        }
      }
      return true;
    }
    if (!saveThrew) return false; // User cancelled the save dialog.
    Uri? dirUri;
    try {
      dirUri = await FilePicker.pickDirectory(
        dialogTitle: _tr(
          arabic,
          'Choose backup folder',
          'اختر مجلد النسخة الاحتياطية',
        ),
      );
    } catch (_) {
      dirUri = null;
    }
    // A content:// tree cannot be written with dart:io.
    if (dirUri == null || dirUri.scheme != 'file') return false;
    try {
      await File(p.join(dirUri.toFilePath(), filename))
          .writeAsBytes(bytes, flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _exportBackup(bool arabic) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final sections = await _collectBackupSections();
      final password = _backupPasswordController.text;
      final bytes = await createBackup(
        sectionsData: sections,
        password: password.isEmpty ? null : password,
      );
      if (!mounted) return;
      final saved = await _saveBackupBytes(
        bytes,
        backupExportFilename(DateTime.now()),
        arabic,
      );
      if (!mounted) return;
      _notice(
        saved
            ? _tr(arabic, 'Backup exported', 'تم تصدير النسخة الاحتياطية')
            : _tr(
                arabic,
                'Backup export cancelled or failed',
                'أُلغي تصدير النسخة الاحتياطية أو فشل',
              ),
      );
    } catch (error) {
      if (mounted) _notice(backupErrorText(error, arabic: arabic));
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<String?> _promptBackupPassword(bool arabic) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          _tr(arabic, 'Backup password', 'كلمة مرور النسخة الاحتياطية'),
        ),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Password', 'كلمة المرور'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: Text(_tr(arabic, 'Continue', 'متابعة')),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<bool> _confirmRestore(RestorePlan plan, bool arabic) async {
    String sectionLabel(String name) => switch (name) {
      'playlists' => _tr(arabic, 'Playlists', 'قوائم التشغيل'),
      'listens' => _tr(arabic, 'Listening history', 'سجل الاستماع'),
      'lyrics' => _tr(arabic, 'Lyrics', 'الكلمات'),
      'bookmarks' => _tr(arabic, 'Bookmarks', 'الإشارات المرجعية'),
      'profile' => _tr(arabic, 'Profile settings', 'إعدادات الملف الشخصي'),
      'smart' => _tr(arabic, 'Smart playlists', 'القوائم الذكية'),
      _ => name,
    };
    final created = formatBackupDateTime(
      DateTime.fromMillisecondsSinceEpoch(plan.createdAtMs).toLocal(),
    );
    final names = plan.counts.keys.toList()..sort();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          _tr(arabic, 'Restore backup?', 'استعادة النسخة الاحتياطية؟'),
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${_tr(arabic, 'Created', 'أُنشئت في')}: $created'),
              Text(
                '${_tr(arabic, 'Encrypted', 'مشفرة')}: '
                '${plan.encrypted ? _tr(arabic, 'yes', 'نعم') : _tr(arabic, 'no', 'لا')}',
              ),
              const SizedBox(height: 12),
              Text(
                _tr(arabic, 'Contents', 'المحتويات'),
                style: Theme.of(dialogContext).textTheme.titleSmall,
              ),
              if (names.isEmpty)
                Text(
                  _tr(arabic, 'No sections to restore', 'لا أقسام للاستعادة'),
                ),
              for (final name in names)
                Text('${sectionLabel(name)}: ${plan.counts[name]}'),
              const SizedBox(height: 12),
              Text(
                _tr(
                  arabic,
                  'Listening history is restored as one summarized '
                      'listen per track (total seconds at its last listen). '
                      'Bookmarks are merged with existing ones. Playlist '
                      'tracks missing from this library are skipped and '
                      'reported.',
                  'يُستعاد سجل الاستماع كاستماع واحد مُلخّص لكل مقطوعة '
                      '(إجمالي الثواني عند آخر تشغيل). تُدمج الإشارات '
                      'المرجعية مع الموجودة. وتُتخطّى مقطوعات قوائم '
                      'التشغيل غير الموجودة في هذه المكتبة ويُبلَّغ عنها.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(_tr(arabic, 'Restore', 'استعادة')),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<
    ({
      int playlists,
      int skippedTracks,
      int lyrics,
      int bookmarks,
      int listens,
      int profileKeys,
      bool smart,
      int failures,
    })
  >
  _applyRestorePlan(RestorePlan plan) async {
    final tracksRepo = ref.read(trackRepositoryProvider);
    final playlistsRepo = ref.read(playlistRepositoryProvider);
    final listensRepo = ref.read(listenRepositoryProvider);
    final lyricsRepo = ref.read(lyricsRepositoryProvider);
    final bookmarksRepo = ref.read(bookmarkRepositoryProvider);
    final prefs = ref.read(prefsProvider);

    var playlists = 0;
    var skippedTracks = 0;
    var lyrics = 0;
    var bookmarks = 0;
    var listens = 0;
    var profileKeys = 0;
    var failures = 0;
    var smartDone = false;

    Future<void> section(Future<void> Function() run) async {
      try {
        await run();
      } catch (_) {
        failures++;
      }
    }

    await section(() async {
      final payload = plan.sections['playlists'];
      if (payload is! Map) return;
      for (final entry in payload.entries) {
        final name = entry.key.toString();
        if (name.isEmpty) continue;
        final raw = entry.value is Map
            ? (entry.value as Map)['trackIds']
            : null;
        final ids = raw is List
            ? raw.whereType<String>().toList()
            : const <String>[];
        final resolved = <Track>[];
        var missing = 0;
        for (final id in ids) {
          final track = await tracksRepo.byId(id);
          if (track == null) {
            missing++;
          } else {
            resolved.add(track);
          }
        }
        skippedTracks += missing;
        // Preserve an existing list when every backed-up track is gone.
        if (ids.isNotEmpty && resolved.isEmpty) continue;
        await playlistsRepo.replaceEntries(name, resolved);
        playlists++;
      }
    });

    await section(() async {
      final payload = plan.sections['lyrics'];
      if (payload is! Map) return;
      for (final entry in payload.entries) {
        final body = entry.value;
        if (body is! String || body.isEmpty) continue;
        await lyricsRepo.put(
          LyricsData(
            trackId: entry.key.toString(),
            body: body,
            fetchedAtMs: plan.createdAtMs,
          ),
        );
        lyrics++;
      }
    });

    await section(() async {
      final payload = plan.sections['bookmarks'];
      if (payload is! Map) return;
      for (final entry in payload.entries) {
        final trackId = entry.key.toString();
        final raw = entry.value;
        if (trackId.isEmpty || raw is! List) continue;
        final existing = {
          for (final b in await bookmarksRepo.forTrack(trackId)) b.ms,
        };
        for (final value in raw) {
          if (value is! num) continue;
          final ms = value.toInt();
          if (ms < 0 || existing.contains(ms)) continue;
          await bookmarksRepo.add(trackId, ms);
          existing.add(ms);
          bookmarks++;
        }
      }
    });

    await section(() async {
      final payload = plan.sections['listens'];
      if (payload is! Map) return;
      for (final entry in payload.entries) {
        final trackId = entry.key.toString();
        final value = entry.value;
        if (trackId.isEmpty || value is! Map) continue;
        final seconds = value['seconds'] is num
            ? (value['seconds'] as num).toInt()
            : 0;
        final lastRaw = value['lastMs'] is num
            ? (value['lastMs'] as num).toInt()
            : 0;
        // Approximation: one summarized listen per track (see dialog).
        await listensRepo.record(
          trackId,
          stampMs: lastRaw > 0 ? lastRaw : plan.createdAtMs,
          seconds: seconds,
        );
        listens++;
      }
    });

    await section(() async {
      final values = backupProfileToRestore(plan.sections['profile']);
      if (values.isEmpty) return;
      for (final entry in values.entries) {
        final v = entry.value;
        if (v is bool) {
          await prefs.setBool(entry.key, v);
        } else if (v is int) {
          await prefs.setInt(entry.key, v);
        } else if (v is double) {
          await prefs.setDouble(entry.key, v);
        } else if (v is String) {
          await prefs.setString(entry.key, v);
        } else if (v is List<String>) {
          await prefs.setStringList(entry.key, v);
        }
      }
      profileKeys = values.length;
      ref.invalidate(settingsProvider);
    });

    await section(() async {
      final smart = backupSmartValue(plan.sections['smart']);
      if (smart == null) return;
      await prefs.setString(kSmartPlaylistsPrefsKey, smart);
      smartDone = true;
    });

    return (
      playlists: playlists,
      skippedTracks: skippedTracks,
      lyrics: lyrics,
      bookmarks: bookmarks,
      listens: listens,
      profileKeys: profileKeys,
      smart: smartDone,
      failures: failures,
    );
  }

  Future<void> _importBackup(bool arabic) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final pickedFiles = await FilePicker.pickFiles(
        dialogTitle: _tr(arabic, 'Choose backup', 'اختر النسخة الاحتياطية'),
        type: FileType.custom,
        allowedExtensions: const ['sonatabak'],
      );
      if (pickedFiles.isEmpty) return;
      final bytes = await pickedFiles.first.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          _notice(
            _tr(
              arabic,
              'Could not read the selected backup file',
              'تعذّرت قراءة ملف النسخة الاحتياطية المحدد',
            ),
          );
        }
        return;
      }
      var password = _backupPasswordController.text;
      if (backupBytesEncrypted(bytes) && password.isEmpty) {
        if (!mounted) return;
        final prompted = await _promptBackupPassword(arabic);
        if (prompted == null) return;
        if (prompted.isEmpty) {
          if (mounted) {
            _notice(
              _tr(
                arabic,
                'Enter the backup password',
                'أدخل كلمة مرور النسخة الاحتياطية',
              ),
            );
          }
          return;
        }
        password = prompted;
      }
      final plan = await planRestore(
        bytes,
        password: password.isEmpty ? null : password,
      );
      if (!mounted) return;
      final confirmed = await _confirmRestore(plan, arabic);
      if (!confirmed || !mounted) return;
      final applied = await _applyRestorePlan(plan);
      if (!mounted) return;
      var message = restoreResultText(
        playlists: applied.playlists,
        skippedTracks: applied.skippedTracks,
        lyrics: applied.lyrics,
        bookmarks: applied.bookmarks,
        listens: applied.listens,
        profileKeys: applied.profileKeys,
        smart: applied.smart,
        arabic: arabic,
      );
      if (applied.failures > 0) {
        message += _tr(
          arabic,
          ' Some sections failed.',
          ' تعذّرت بعض الأقسام.',
        );
      }
      _notice(message);
    } catch (error) {
      if (mounted) _notice(backupErrorText(error, arabic: arabic));
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Widget _backupSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    final gap = SizedBox(height: tokens.spacingMd);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _tr(
            arabic,
            'Export playlists, lyrics, bookmarks, listening history, '
                'profile settings and smart playlists into a single '
                'backup file.',
            'صدّر قوائم التشغيل والكلمات والإشارات المرجعية وسجل '
                'الاستماع وإعدادات الملف الشخصي والقوائم الذكية في ملف '
                'نسخ احتياطي واحد.',
          ),
        ),
        gap,
        TextField(
          controller: _backupPasswordController,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: _tr(
              arabic,
              'Backup password (optional)',
              'كلمة مرور النسخة الاحتياطية (اختياري)',
            ),
            helperText: _tr(
              arabic,
              'Encrypts on export and decrypts on import. Leave empty '
                  'for a plain (unencrypted) backup.',
              'يُشفّر عند التصدير ويفكّ التشفير عند الاستيراد. اتركه '
                  'فارغاً لنسخة احتياطية عادية (غير مشفرة).',
            ),
            prefixIcon: const Icon(Icons.lock_outline),
          ),
          textInputAction: TextInputAction.done,
        ),
        gap,
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _backupBusy ? null : () => _exportBackup(arabic),
              icon: const Icon(Icons.file_upload_outlined),
              label: Text(
                _tr(arabic, 'Export backup', 'تصدير النسخة الاحتياطية'),
              ),
            ),
            OutlinedButton.icon(
              onPressed: _backupBusy ? null : () => _importBackup(arabic),
              icon: const Icon(Icons.file_download_outlined),
              label: Text(
                _tr(arabic, 'Import backup', 'استيراد النسخة الاحتياطية'),
              ),
            ),
          ],
        ),
        if (_backupBusy) ...[gap, const LinearProgressIndicator()],
      ],
    );
  }

  // -- 8. Streaming & quality ---------------------------------------------

  Widget _streamingSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    final prefs = ref.read(prefsProvider);
    final gap = SizedBox(height: tokens.spacingSm);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _dropdown<YtAudioQuality>(
          label: _tr(arabic, 'YouTube audio quality', 'جودة صوت يوتيوب'),
          subtitle: _tr(
            arabic,
            'Applies to new plays and downloads; changing it refreshes cached streams',
            'ينطبق على التشغيلات الجديدة والتنزيلات؛ تغييره يحدّث الروابط المخزّنة',
          ),
          value: YtAudioQuality.fromStored(
            prefs.getString(YtQualityKeys.audioQuality),
          ),
          items: [
            for (final q in YtAudioQuality.values)
              DropdownMenuItem<YtAudioQuality>(
                value: q,
                child: Text(ytAudioQualityLabel(q, arabic: arabic)),
              ),
          ],
          onChanged: (q) {
            if (q == null) return;
            unawaited(prefs.setString(YtQualityKeys.audioQuality, q.name));
            setState(() {});
          },
        ),
        gap,
        _dropdown<YtAudioCodec>(
          label: _tr(arabic, 'Preferred codec', 'الترميز المفضّل'),
          subtitle: _tr(
            arabic,
            'Opus usually sounds best per bit; AAC for maximum device compatibility',
            'Opus عادةً أفضل صوتاً لكل بت؛ وAAC لأعلى توافق مع الأجهزة',
          ),
          value: YtAudioCodec.fromStored(
            prefs.getString(YtQualityKeys.audioCodec),
          ),
          items: [
            for (final c in YtAudioCodec.values)
              DropdownMenuItem<YtAudioCodec>(
                value: c,
                child: Text(ytAudioCodecLabel(c, arabic: arabic)),
              ),
          ],
          onChanged: (c) {
            if (c == null) return;
            unawaited(prefs.setString(YtQualityKeys.audioCodec, c.name));
            setState(() {});
          },
        ),
        gap,
        _dropdown<YtArtworkQuality>(
          label: _tr(arabic, 'YouTube artwork quality', 'جودة غلاف يوتيوب'),
          subtitle: _tr(
            arabic,
            'Resolution for thumbnails in search, Discover and the player',
            'دقة الصور المصغّرة في البحث والاكتشاف والمشغّل',
          ),
          value: YtArtworkQuality.fromStored(
            prefs.getString(YtQualityKeys.artworkQuality),
          ),
          items: [
            for (final q in YtArtworkQuality.values)
              DropdownMenuItem<YtArtworkQuality>(
                value: q,
                child: Text(ytArtworkQualityLabel(q, arabic: arabic)),
              ),
          ],
          onChanged: (q) {
            if (q == null) return;
            unawaited(prefs.setString(YtQualityKeys.artworkQuality, q.name));
            setState(() {});
          },
        ),
      ],
    );
  }

  // -- 9. About --------------------------------------------------------------

  Widget _aboutSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    // No external-link tile: url_launcher is not a dependency; the
    // integration wave can add one if it becomes available.
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: Text(_tr(arabic, 'Version', 'الإصدار')),
          subtitle: const Text('Sonata $kSettingsAppVersion'),
        ),
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: Text(_tr(arabic, 'Licenses', 'التراخيص')),
          subtitle: Text(
            _tr(arabic, 'Open-source licenses', 'تراخيص المصادر المفتوحة'),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'Sonata',
            applicationVersion: kSettingsAppVersion,
          ),
        ),
      ],
    );
  }
}

/// Dedicated per-feature settings page (Super-Namida Phase 2):
/// hosts one section body on its own route with its own AppBar.
/// Watches [settingsProvider] so controls stay live while open;
/// the section builder closure belongs to the hub State, whose
/// controllers/prefs access remains the source of truth.
class _SettingsSectionPage extends ConsumerWidget {
  const _SettingsSectionPage({required this.meta, required this.builder});

  final SettingsSectionMeta meta;
  final _SectionBuilder builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    final arabic = settings.locale.languageCode == 'ar';
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;
    return Scaffold(
      appBar: AppBar(title: Text(arabic ? meta.titleAr : meta.titleEn)),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          tokens.spacingMd,
          tokens.spacingMd,
          tokens.spacingMd,
          tokens.spacingLg,
        ),
        children: [builder(context, settings, arabic, tokens)],
      ),
    );
  }
}
