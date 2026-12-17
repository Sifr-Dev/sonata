/// Rebuilt Settings: hub + dedicated per-feature pages (Phase 2
/// architecture, fresh implementation). Search filters sections
/// inline when a query is present.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import '../audio/conductor.dart'
    show
        kNotifBadgeKey,
        kNotifOngoingKey,
        kNotifStopOnPauseKey,
        kPlayPauseFadeOptionsMs,
        kReplayGainEnabledKey;
import '../core/profile/sonata_profile.dart';
import '../core/providers.dart';
import '../core/theme/sonata_tokens.dart';
import '../data/app_icon.dart';
import '../data/backup.dart';
import '../data/backup_auto.dart';
import '../data/backup_restore.dart';
import '../data/db/repositories.dart' show ListenAgg, LyricsData;
import '../data/catalog/subsonic_client.dart' show SubsonicStore;
import '../data/jellyfin.dart';
import '../data/repair/repair_bot.dart';
import '../data/scrobble.dart';
import '../domain/miniplayer_style.dart';
import '../domain/swipe_actions.dart';
import '../domain/track.dart' show Track;
import '../domain/wallpaper_prefs.dart';
import '../domain/youtube_quality.dart';
import '../state.dart' show httpProvider;
import 'app.dart'
    show
        isArabicLocale,
        kThumbRailCatalog,
        kThumbRailHiddenKey,
        kThumbRailOrderKey,
        resolveThumbRailVisible,
        thumbRailActionLabel,
        thumbRailFullOrder;
import 'control_wheel.dart'
    show ThumbBackButton, ThumbSide, kThumbSideKey, thumbSideProvider;
import 'track_tile.dart' show swipeActionLabel;

/// App version shown in About.
const String kSettingsAppVersion = '1.0.0';

/// Library scan filter prefs keys.
const String kSettingsExcludedFoldersKey = 'excluded';
const String kSettingsMinDurationMsKey = 'minMs';
const String kSettingsMinSizeKbKey = 'minKb';

/// Crossfade choices (seconds).
const List<int> kSettingsCrossfadeOptions = <int>[0, 3, 6, 12];

/// Minimum-duration choices (ms; 0 = any).
const List<int> kSettingsMinDurationOptionsMs = <int>[0, 30000, 60000];

/// Minimum-size choices (kiB; 0 = any).
const List<int> kSettingsMinSizeOptionsKb = <int>[0, 100, 1024];

/// The 9 scheme-variant names in picker order.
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

/// Raw smart-playlists prefs key (JSON string).
const String kSmartPlaylistsPrefsKey = 'smart.playlists.v1';

/// Profile prefs keys carried by a backup (allowlist).
const List<String> kBackupProfileKeys = <String>[
  'sonata.profile.v1',
  'name',
  'language',
  'theme',
  'black',
  'dynamicColor',
];

/// Metadata for one settings section (hub tile + search filter).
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
  final String summaryEn;
  final String summaryAr;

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

/// Sections in display order.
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
    summaryEn: 'Theme, layout, wallpaper and icons',
    summaryAr: 'السمة والتخطيط والخلفية والأيقونات',
  ),
  SettingsSectionMeta(
    id: 'playback',
    titleEn: 'Playback',
    titleAr: 'التشغيل',
    summaryEn: 'Crossfade, gestures, notifications',
    summaryAr: 'الانتقال والإيماءات والإشعارات',
  ),
  SettingsSectionMeta(
    id: 'library',
    titleEn: 'Library',
    titleAr: 'المكتبة',
    summaryEn: 'Scan filters and track tiles',
    summaryAr: 'مرشحات الفحص وصفوف المقاطع',
  ),
  SettingsSectionMeta(
    id: 'integrations',
    titleEn: 'Integrations',
    titleAr: 'التكاملات',
    summaryEn: 'Servers, scrobbling and repair',
    summaryAr: 'الخوادم والتسجيل والإصلاح',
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

/// Sections matching [query], order preserved.
List<SettingsSectionMeta> filterSettingsSectionMetas(
  List<SettingsSectionMeta> sections,
  String query,
) => [
  for (final s in sections)
    if (s.matchesQuery(query)) s,
];

/// Hub icon per section id.
IconData settingsSectionIcon(String id) => switch (id) {
  'profile' => Icons.person_outline,
  'appearance' => Icons.palette_outlined,
  'playback' => Icons.play_circle_outline,
  'library' => Icons.library_music_outlined,
  'integrations' => Icons.link_outlined,
  'backup' => Icons.backup_outlined,
  'streaming' => Icons.high_quality_outlined,
  'about' => Icons.info_outline,
  _ => Icons.settings_outlined,
};

/// Parses the excluded-folders field (comma-separated, deduped).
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

/// Stored form of the excluded-folders list.
String formatExcludedFolders(Iterable<String> folders) =>
    folders.map((f) => f.trim()).where((f) => f.isNotEmpty).join(', ');

/// Pending-scrobble line for the Integrations section.
String formatPendingScrobbles(int count, {required bool arabic}) {
  if (arabic) return '$count من الاستماعات بانتظار الإرسال إلى ListenBrainz';
  return count == 1
      ? '1 listen waiting to send to ListenBrainz'
      : '$count listens waiting to send to ListenBrainz';
}

/// One-line restore outcome text.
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
    return 'تمت الاستعادة: $playlists قائمة تشغيل، تخطّي $skippedTracks مقاطع، '
        '$lyrics كلمات، $bookmarks إشارة مرجعية، $listens سجل استماع، '
        'الملف الشخصي ($profileKeys مفاتيح)$smartBit';
  }
  final smartBit = smart ? ', smart playlists' : '';
  return 'Restored: $playlists playlists, $skippedTracks tracks skipped, '
      '$lyrics lyrics, $bookmarks bookmarks, $listens listen records, '
      'profile ($profileKeys keys)$smartBit';
}

bool _isBackupScalar(Object? v) => v is String || v is num || v is bool;

Object? _backupJsonValue(Object? v) {
  if (_isBackupScalar(v)) return v;
  if (v is List) {
    final strings = v.whereType<String>().toList();
    if (strings.length == v.length) return strings;
  }
  return null;
}

/// Raw prefs values for [kBackupProfileKeys] only, ready for
/// `settingsSection(...)`. Unrelated prefs never enter a backup.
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

/// The smart-playlists string carried by a backup `smart` section.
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

/// Bookmarks section payload: trackId → positions (ms), empties dropped.
Map<String, Object?> bookmarksSectionPayload(
  Map<String, List<int>> bookmarksByTrackId,
) => <String, Object?>{
  for (final e in bookmarksByTrackId.entries)
    if (e.value.isNotEmpty) e.key: List<int>.of(e.value),
};

String _twoDigits(int value) => value.toString().padLeft(2, '0');

/// `sonata-backup-<yyyy-MM-dd>.sonatabak` export filename.
String backupExportFilename(DateTime when) =>
    'sonata-backup-${when.year}-${_twoDigits(when.month)}-${_twoDigits(when.day)}.sonatabak';

/// `yyyy-MM-dd HH:mm` rendering of a backup creation time.
String formatBackupDateTime(DateTime when) =>
    '${when.year}-${_twoDigits(when.month)}-${_twoDigits(when.day)} '
    '${_twoDigits(when.hour)}:${_twoDigits(when.minute)}';

/// Whether [bytes] carry the SNBK encrypted flag (header byte 5, bit 0).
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

// ---------------------------------------------------------------------------
// Labels
// ---------------------------------------------------------------------------

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// The profile a preset button applies (name/locale preserved by
/// construction — they live outside the profile).
SonataProfile settingsPresetProfile(String name) => SonataProfile.preset(name);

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

String miniplayerStyleLabel(MiniplayerStyle s, {required bool arabic}) =>
    switch (s) {
      MiniplayerStyle.minimal =>
        arabic ? 'مصغّر (تشغيل فقط)' : 'Minimal (play only)',
      MiniplayerStyle.standard => arabic ? 'قياسي' : 'Standard',
      MiniplayerStyle.full => arabic ? 'كامل' : 'Full controls',
    };

String appIconLabel(AppIconChoice c, {required bool arabic}) => switch (c) {
  AppIconChoice.standard => arabic ? 'قياسية' : 'Standard',
  AppIconChoice.wave => arabic ? 'موجات صوتية' : 'Waveform',
  AppIconChoice.disc => arabic ? 'قرص' : 'Disc',
};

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

String thumbSideLabel(ThumbSide s, {required bool arabic}) => switch (s) {
  ThumbSide.right => arabic ? 'اليمين' : 'Right hand',
  ThumbSide.left => arabic ? 'اليسار' : 'Left hand',
};

/// Artwork gestures that can be rebound.
const List<String> kArtworkGestures = <String>[
  'swipeLeft',
  'swipeRight',
  'swipeUp',
  'swipeDown',
  'doubleTap',
  'longPress',
];

/// Player command ids offered by gesture-mapping dropdowns.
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

typedef _SectionBuilder = Widget Function(
  BuildContext context,
  SettingsState settings,
  bool arabic,
  SonataTokens tokens,
);

/// Settings hub + per-feature pages.
class SettingsView extends ConsumerStatefulWidget {
  const SettingsView({super.key});

  @override
  ConsumerState<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends ConsumerState<SettingsView> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _excludedController = TextEditingController();
  final TextEditingController _includedController = TextEditingController();
  bool _respectNoMedia = true;
  final TextEditingController _lbTokenController = TextEditingController();
  final TextEditingController _subUrl = TextEditingController();
  final TextEditingController _subUser = TextEditingController();
  final TextEditingController _subPass = TextEditingController();
  final TextEditingController _jfUrl = TextEditingController();
  final TextEditingController _jfUser = TextEditingController();
  final TextEditingController _jfPass = TextEditingController();
  final FocusNode _nameFocus = FocusNode();
  String _query = '';

  bool _replayGain = true;
  bool _sponsorBlock = true;
  int _crossfadeSeconds = 0;
  int _playPauseFadeMs = 0;
  List<String> _railOrder = [...kThumbRailCatalog];
  final Set<String> _railHidden = {...kThumbRailCatalog};
  bool _notifOngoing = true;
  bool _notifBadge = true;
  bool _notifStopOnPause = false;
  bool _lbEnabled = false;
  bool _subsonicEnabled = false;
  int _pendingScrobbles = 0;
  bool _backupBusy = false;
  final TextEditingController _backupAutoPassword = TextEditingController();
  bool _repairBusy = false;
  int _minMs = 0;
  int _minKb = 0;
  double? _contrastDrag;
  double? _radiusDrag;
  double? _interfaceDrag;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(prefsProvider);
    _excludedController.text =
        prefs.getString(kSettingsExcludedFoldersKey) ?? '';
    _includedController.text = prefs.getString('included') ?? '';
    _respectNoMedia = prefs.getBool('library.respectNoMedia.v1') ?? true;
    _minMs = prefs.getInt(kSettingsMinDurationMsKey) ?? 0;
    _minKb = prefs.getInt(kSettingsMinSizeKbKey) ?? 0;
    _replayGain = prefs.getBool(kReplayGainEnabledKey) ?? true;
    _sponsorBlock = prefs.getBool('sponsorblock') ?? true;
    _notifOngoing = prefs.getBool(kNotifOngoingKey) ?? true;
    _notifBadge = prefs.getBool(kNotifBadgeKey) ?? true;
    _notifStopOnPause = prefs.getBool(kNotifStopOnPauseKey) ?? false;
    _lbEnabled = prefs.getBool(kScrobbleLbEnabledKey) ?? false;
    _subsonicEnabled = prefs.getBool(kScrobbleSubsonicEnabledKey) ?? false;
    _pendingScrobbles = ScrobbleQueue(prefs).length;
    _crossfadeSeconds = ref.read(conductorProvider).crossfadeSeconds;
    _playPauseFadeMs = ref.read(conductorProvider).playPauseFadeMs;
    _railOrder = thumbRailFullOrder(prefs.getString(kThumbRailOrderKey));
    final railVisible = resolveThumbRailVisible(
      prefs.getString(kThumbRailOrderKey),
      prefs.getString(kThumbRailHiddenKey),
    ).toSet();
    _railHidden
      ..clear()
      ..addAll(kThumbRailCatalog.where((id) => !railVisible.contains(id)));
  }

  @override
  void dispose() {
    _searchController.dispose();
    _nameController.dispose();
    _excludedController.dispose();
    _includedController.dispose();
    _backupAutoPassword.dispose();
    _lbTokenController.dispose();
    _subUrl.dispose();
    _subUser.dispose();
    _subPass.dispose();
    _jfUrl.dispose();
    _jfUser.dispose();
    _jfPass.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _saveProfile(SonataProfile profile) =>
      ref.read(settingsProvider.notifier).saveProfile(profile);

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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

  Widget _chipRow<T>({
    required List<T> options,
    required T selected,
    required String Function(T option) label,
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

  void _openSectionPage(SettingsSectionMeta meta, _SectionBuilder builder) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SettingsSectionPage(meta: meta, builder: builder),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    final arabic = isArabicLocale(settings.locale);
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;
    ref.listen(settingsProvider, (_, next) {
      final name = next.value?.name;
      if (name != null &&
          !_nameFocus.hasFocus &&
          _nameController.text != name) {
        _nameController.text = name;
      }
    });

    final sections = <({SettingsSectionMeta meta, _SectionBuilder builder})>[
      (meta: kSettingsSections[0], builder: _profileSection),
      (meta: kSettingsSections[1], builder: _appearanceSection),
      (meta: kSettingsSections[2], builder: _playbackSection),
      (meta: kSettingsSections[3], builder: _librarySection),
      (meta: kSettingsSections[4], builder: _integrationsSection),
      (meta: kSettingsSections[5], builder: _backupSection),
      (meta: kSettingsSections[6], builder: _streamingSection),
      (meta: kSettingsSections[7], builder: _aboutSection),
    ];
    final visible = [
      for (final s in sections)
        if (s.meta.matchesQuery(_query)) s,
    ];

    return Scaffold(
      appBar: AppBar(title: Text(_tr(arabic, 'Settings', 'الإعدادات'))),
      body: Column(
        children: [
          Expanded(
            child: _query.isEmpty
                ? ListView(
                    padding: EdgeInsets.only(top: tokens.spacingSm),
                    children: [
                      for (final s in sections)
                        ListTile(
                          leading: Icon(settingsSectionIcon(s.meta.id)),
                          title: Text(arabic ? s.meta.titleAr : s.meta.titleEn),
                          subtitle: Text(
                            arabic ? s.meta.summaryAr : s.meta.summaryEn,
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          minTileHeight: 64,
                          onTap: () => _openSectionPage(s.meta, s.builder),
                        ),
                    ],
                  )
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
        ],
      ),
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

  // -- Profile ---------------------------------------------------------------

  Widget _profileSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    if (_nameController.text.isEmpty && settings.name.isNotEmpty) {
      _nameController.text = settings.name;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _nameController,
          focusNode: _nameFocus,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Name', 'الاسم'),
            prefixIcon: const Icon(Icons.person_outline),
          ),
          onChanged: (v) => ref.read(settingsProvider.notifier).setName(v),
        ),
        SizedBox(height: tokens.spacingMd),
        Text(
          _tr(arabic, 'Language', 'اللغة'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tokens.spacingXs),
        SegmentedButton<Locale>(
          segments: const [
            ButtonSegment(
              value: Locale('en'),
              label: Text('English'),
              icon: Icon(Icons.language_rounded),
            ),
            ButtonSegment(
              value: Locale('ar'),
              label: Text('العربية'),
              icon: Icon(Icons.language_rounded),
            ),
          ],
          selected: {settings.locale},
          onSelectionChanged: (selection) =>
              ref.read(settingsProvider.notifier).setLocale(selection.first),
        ),
      ],
    );
  }

  // -- Appearance --------------------------------------------------------------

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
    final contrast = _contrastDrag ?? color.contrastLevel;
    final radius = _radiusDrag ?? profile.shape.radiusMultiplier;
    final interfaceScale = _interfaceDrag ?? profile.type.interfaceScale;
    String modeLabel(SonataColorMode m) => switch (m) {
      SonataColorMode.system => arabic ? 'النظام' : 'System',
      SonataColorMode.light => arabic ? 'فاتح' : 'Light',
      SonataColorMode.dark => arabic ? 'داكن' : 'Dark',
    };
    String artworkLabel(SonataArtworkScope s) => switch (s) {
      SonataArtworkScope.off => arabic ? 'إيقاف' : 'Off',
      SonataArtworkScope.miniOnly =>
        arabic ? 'المصغّر فقط' : 'Mini player only',
      SonataArtworkScope.playerOnly => arabic ? 'المشغّل فقط' : 'Player only',
      SonataArtworkScope.appWide => arabic ? 'التطبيق كله' : 'App-wide',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _tr(arabic, 'Theme mode', 'وضع السمة'),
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
        miniGap,
        Text(
          _tr(arabic, 'Color scheme variant', 'نمط الألوان'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        miniGap,
        _chipRow<String>(
          options: kSettingsVariantNames,
          selected: color.variant,
          label: (v) => v,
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
          label: (p) => p.name,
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
          label: (s) => s.name,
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
          label: (f) => f.name,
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
          label: (d) => d.name,
          onSelected: (density) =>
              _saveProfile(profile.copyWith(density: density)),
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
          onChanged: (s) async {
            if (s == null) return;
            await ref
                .read(prefsProvider)
                .setString(MiniplayerKeys.style, s.name);
            if (mounted) setState(() {});
          },
        ),
        gap,
        _dropdown<ThumbSide>(
          label: _tr(arabic, 'Thumb side', 'جهة الإبهام'),
          subtitle: _tr(
            arabic,
            'Side the control wheel parks toward (right = default grip)',
            'الجهة التي يستقر عندها قرص التحكم (اليمين = القبضة الافتراضية)',
          ),
          value: ThumbSide.fromStored(
            ref.read(prefsProvider).getString(kThumbSideKey),
          ),
          items: [
            for (final s in ThumbSide.values)
              DropdownMenuItem<ThumbSide>(
                value: s,
                child: Text(thumbSideLabel(s, arabic: arabic)),
              ),
          ],
          onChanged: (s) async {
            if (s == null) return;
            await ref.read(prefsProvider).setString(kThumbSideKey, s.name);
            ref.invalidate(thumbSideProvider);
            if (mounted) setState(() {});
          },
        ),
        SwitchListTile(
          title: Text(_tr(arabic, 'Thumb rail', 'شريط الإبهام')),
          subtitle: Text(
            _tr(
              arabic,
              'Side rail of quick actions at your thumb edge',
              'شريط جانبي للإجراءات السريعة عند حافة إبهامك',
            ),
          ),
          value:
              ref.read(prefsProvider).getBool('ui.thumbRail.enabled.v1') ??
              true,
          onChanged: (v) async {
            await ref.read(prefsProvider).setBool('ui.thumbRail.enabled.v1', v);
            if (mounted) setState(() {});
          },
        ),
        if ((ref.read(prefsProvider).getBool('ui.thumbRail.enabled.v1') ??
            true))
          for (var i = 0; i < _railOrder.length; i++)
            ListTile(
              dense: true,
              title: Text(thumbRailActionLabel(_railOrder[i], arabic: arabic)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: _tr(arabic, 'Move up', 'نقل لأعلى'),
                    icon: const Icon(Icons.arrow_upward_rounded),
                    onPressed: i == 0
                        ? null
                        : () => _moveThumbRail(_railOrder[i], -1),
                  ),
                  IconButton(
                    tooltip: _tr(arabic, 'Move down', 'نقل لأسفل'),
                    icon: const Icon(Icons.arrow_downward_rounded),
                    onPressed: i == _railOrder.length - 1
                        ? null
                        : () => _moveThumbRail(_railOrder[i], 1),
                  ),
                  Switch(
                    value: !_railHidden.contains(_railOrder[i]),
                    onChanged: (v) {
                      setState(() {
                        if (v) {
                          _railHidden.remove(_railOrder[i]);
                        } else {
                          _railHidden.add(_railOrder[i]);
                        }
                      });
                      unawaited(_persistThumbRail());
                    },
                  ),
                ],
              ),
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
                if (mounted) setState(() {});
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
                selected: false,
                onSelected: (_) => _saveProfile(SonataProfile.preset(name)),
              ),
          ],
        ),
      ],
    );
  }

  // -- Playback --------------------------------------------------------------

  Widget _playbackSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    final conductor = ref.read(conductorProvider);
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
            await conductor.setCrossfadeSeconds(s);
          },
        ),
        Text(
          _tr(arabic, 'Fade on play / pause', 'تلاشٍ عند التشغيل / الإيقاف'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SizedBox(height: tokens.spacingSm),
        _chipRow<int>(
          options: kPlayPauseFadeOptionsMs,
          selected: _playPauseFadeMs,
          label: (ms) => ms == 0 ? _tr(arabic, 'Off', 'إيقاف') : '${ms}ms',
          onSelected: (ms) async {
            setState(() => _playPauseFadeMs = ms);
            await conductor.setPlayPauseFadeMs(ms);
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
          },
        ),
        SwitchListTile(
          title: Text(_tr(arabic, 'SponsorBlock', 'تخطي المقاطع المموّلة')),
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
            await ref.read(prefsProvider).setBool('sponsorblock', v);
          },
        ),
        SizedBox(height: tokens.spacingMd),
        Text(
          _tr(arabic, 'Notifications', 'الإشعارات'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        SwitchListTile(
          title: Text(_tr(arabic, 'Ongoing notification', 'إشعار مستمر')),
          subtitle: Text(
            _tr(
              arabic,
              'Keep the player notification pinned (applies on next start)',
              'إبقاء إشعار المشغّل مثبتاً (يُطبق عند التشغيل التالي)',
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

  // -- Library ---------------------------------------------------------------

  Future<void> _persistThumbRail() async {
    final prefs = ref.read(prefsProvider);
    await prefs.setString(kThumbRailOrderKey, _railOrder.join(','));
    await prefs.setString(kThumbRailHiddenKey, _railHidden.join(','));
    // Pushed section pages only rebuild when a watched provider
    // changes; invalidate so switch/editor states re-read prefs.
    ref.invalidate(settingsProvider);
  }

  void _moveThumbRail(String id, int direction) {
    final i = _railOrder.indexOf(id);
    final j = i + direction;
    if (i < 0 || j < 0 || j >= _railOrder.length) return;
    setState(() {
      _railOrder.removeAt(i);
      _railOrder.insert(j, id);
    });
    unawaited(_persistThumbRail());
  }

  Future<void> _applyLibraryFilters(bool arabic) async {
    final prefs = ref.read(prefsProvider);
    await prefs.setString(
      kSettingsExcludedFoldersKey,
      formatExcludedFolders(parseExcludedFolders(_excludedController.text)),
    );
    await prefs.setInt(kSettingsMinDurationMsKey, _minMs);
    await prefs.setInt(kSettingsMinSizeKbKey, _minKb);
    await prefs.setString(
      'included',
      formatExcludedFolders(parseExcludedFolders(_includedController.text)),
    );
    await prefs.setBool('library.respectNoMedia.v1', _respectNoMedia);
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
    final prefs = ref.read(prefsProvider);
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
        TextField(
          controller: _includedController,
          decoration: InputDecoration(
            labelText: _tr(
              arabic,
              'Included folders only',
              'المجلدات المضمنة فقط',
            ),
            hintText: 'Music, Downloads/Sonata',
            helperText: _tr(
              arabic,
              'When set, only these folders are scanned',
              'عند التعيين، تُمسح هذه المجلدات فقط',
            ),
          ),
        ),
        SwitchListTile(
          title: Text(_tr(arabic, 'Respect .nomedia', 'احترام .nomedia')),
          subtitle: Text(
            _tr(
              arabic,
              'Skip folders containing a .nomedia file',
              'تخطي المجلدات التي تحتوي ملف .nomedia',
            ),
          ),
          value: _respectNoMedia,
          onChanged: (v) => setState(() => _respectNoMedia = v),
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
            prefs.getString(TileCustomizationKeys.swipeStart),
            TileSwipeDefaults.swipeStart,
          ),
          items: [
            for (final a in TileSwipeAction.values)
              DropdownMenuItem<TileSwipeAction>(
                value: a,
                child: Text(swipeActionLabel(a, arabic: arabic)),
              ),
          ],
          onChanged: (a) async {
            if (a == null) return;
            await prefs.setString(TileCustomizationKeys.swipeStart, a.name);
            if (mounted) setState(() {});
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
            prefs.getString(TileCustomizationKeys.swipeEnd),
            TileSwipeDefaults.swipeEnd,
          ),
          items: [
            for (final a in TileSwipeAction.values)
              DropdownMenuItem<TileSwipeAction>(
                value: a,
                child: Text(swipeActionLabel(a, arabic: arabic)),
              ),
          ],
          onChanged: (a) async {
            if (a == null) return;
            await prefs.setString(TileCustomizationKeys.swipeEnd, a.name);
            if (mounted) setState(() {});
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
              prefs.getBool(TileCustomizationKeys.showFavouriteButton) ?? true,
          onChanged: (v) async {
            await prefs.setBool(TileCustomizationKeys.showFavouriteButton, v);
            if (mounted) setState(() {});
          },
        ),
        SwitchListTile(
          title: Text(
            _tr(arabic, 'Duration in tile subtitle', 'المدة في وصف الصف'),
          ),
          value: prefs.getBool(TileCustomizationKeys.showDuration) ?? true,
          onChanged: (v) async {
            await prefs.setBool(TileCustomizationKeys.showDuration, v);
            if (mounted) setState(() {});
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
          value: prefs.getBool(TileCustomizationKeys.showAlbum) ?? false,
          onChanged: (v) async {
            await prefs.setBool(TileCustomizationKeys.showAlbum, v);
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }

  // -- Integrations ----------------------------------------------------------

  Future<void> _runRepairBot(bool arabic) async {
    if (_repairBusy) return;
    setState(() => _repairBusy = true);
    try {
      final tracks = ref.read(collectionProvider).value ?? const <Track>[];
      final bot = RepairBot(http: ref.read(httpProvider));
      final proposals = await bot.scan(tracks);
      if (!mounted) return;
      if (proposals.isEmpty) {
        _notice(
          _tr(arabic, 'No metadata repairs found', 'لم يتم العثور على إصلاحات'),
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
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final p in proposals)
                  ListTile(
                    title: Text(p.repaired.title),
                    subtitle: Text(
                      p.patches
                          .map(
                            (patch) =>
                                '${patch.field}: “${patch.from}” → “${patch.to}”',
                          )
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
              child: Text(_tr(arabic, 'Apply all', 'تطبيق الكل')),
            ),
          ],
        ),
      );
      if (apply != true || !mounted) return;
      await ref.read(trackRepositoryProvider).upsertAll([
        for (final p in proposals) p.repaired,
      ]);
      if (!mounted) return;
      ref.invalidate(collectionProvider);
      _notice(
        _tr(
          arabic,
          'Applied ${proposals.length} repairs',
          'تم تطبيق ${proposals.length} إصلاح',
        ),
      );
    } finally {
      if (mounted) setState(() => _repairBusy = false);
    }
  }

  Widget _integrationsSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    final prefs = ref.read(prefsProvider);
    final gap = SizedBox(height: tokens.spacingMd);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          title: const Text('ListenBrainz'),
          subtitle: Text(
            _tr(
              arabic,
              'Scrobble plays to ListenBrainz',
              'تسجيل الاستماعات في ListenBrainz',
            ),
          ),
          value: _lbEnabled,
          onChanged: (v) async {
            setState(() => _lbEnabled = v);
            await prefs.setBool(kScrobbleLbEnabledKey, v);
          },
        ),
        TextField(
          controller: _lbTokenController,
          obscureText: true,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'ListenBrainz token', 'رمز ListenBrainz'),
          ),
          onSubmitted: (v) async {
            await prefs.setString(kListenBrainzTokenKey, v.trim());
            if (mounted) {
              _notice(_tr(arabic, 'Token saved', 'تم حفظ الرمز'));
            }
          },
        ),
        if (_pendingScrobbles > 0)
          Padding(
            padding: EdgeInsets.only(top: tokens.spacingSm),
            child: Text(
              formatPendingScrobbles(_pendingScrobbles, arabic: arabic),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        SwitchListTile(
          title: Text(_tr(arabic, 'Subsonic scrobbling', 'تسجيل Subsonic')),
          value: _subsonicEnabled,
          onChanged: (v) async {
            setState(() => _subsonicEnabled = v);
            await prefs.setBool(kScrobbleSubsonicEnabledKey, v);
          },
        ),
        gap,
        Text(
          _tr(arabic, 'Subsonic server', 'خادم Subsonic'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        TextField(
          controller: _subUrl,
          decoration: const InputDecoration(
            labelText: 'URL',
            hintText: 'http://nas:4533',
          ),
        ),
        TextField(
          controller: _subUser,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Username', 'اسم المستخدم'),
          ),
        ),
        TextField(
          controller: _subPass,
          obscureText: true,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Password', 'كلمة المرور'),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            FilledButton(
              onPressed: () async {
                await SubsonicStore().put((
                  serverUrl: _subUrl.text.trim(),
                  user: _subUser.text.trim(),
                  password: _subPass.text,
                ));
                if (mounted) {
                  _notice(
                    _tr(
                      arabic,
                      'Subsonic server saved',
                      'تم حفظ خادم Subsonic',
                    ),
                  );
                }
              },
              child: Text(_tr(arabic, 'Connect', 'اتصال')),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () async {
                await SubsonicStore().clear();
                if (mounted) {
                  _notice(_tr(arabic, 'Disconnected', 'تم قطع الاتصال'));
                }
              },
              child: Text(_tr(arabic, 'Disconnect', 'قطع الاتصال')),
            ),
          ],
        ),
        gap,
        Text('Jellyfin', style: Theme.of(context).textTheme.labelLarge),
        TextField(
          controller: _jfUrl,
          decoration: const InputDecoration(
            labelText: 'URL',
            hintText: 'http://nas:8096',
          ),
        ),
        TextField(
          controller: _jfUser,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Username', 'اسم المستخدم'),
          ),
        ),
        TextField(
          controller: _jfPass,
          obscureText: true,
          decoration: InputDecoration(
            labelText: _tr(arabic, 'Password', 'كلمة المرور'),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            FilledButton(
              onPressed: () async {
                try {
                  final base = JellyfinConfig(serverUrl: _jfUrl.text.trim());
                  final authed = await JellyfinClient(
                    ref.read(httpProvider),
                    base,
                  ).authenticate(_jfUser.text.trim(), _jfPass.text);
                  await JellyfinStore().put(authed);
                  if (mounted) {
                    _notice(
                      _tr(
                        arabic,
                        'Connected to Jellyfin',
                        'تم الاتصال بـ Jellyfin',
                      ),
                    );
                  }
                } catch (e) {
                  if (mounted) _notice('$e');
                }
              },
              child: Text(_tr(arabic, 'Connect', 'اتصال')),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () async {
                await JellyfinStore().clear();
                if (mounted) {
                  _notice(_tr(arabic, 'Disconnected', 'تم قطع الاتصال'));
                }
              },
              child: Text(_tr(arabic, 'Disconnect', 'قطع الاتصال')),
            ),
          ],
        ),
        gap,
        OutlinedButton.icon(
          onPressed: _repairBusy ? null : () => _runRepairBot(arabic),
          icon: _repairBusy
              ? const SizedBox.square(
                  dimension: 16,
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
        gap,
        Text(
          _tr(arabic, 'Party mode', 'وضع الحفلة'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 52)),
          onPressed: () => context.push('/party'),
          icon: const Icon(Icons.groups_rounded),
          label: Text(_tr(arabic, 'Open party mode', 'افتح وضع الحفلة')),
        ),
        Text(
          _tr(
            arabic,
            'Host or join a party on your Wi-Fi: shared queue, guest permissions, chat and anchor-synced playback on every device.',
            'استضف حفلة أو انضم إليها على شبكة الواي فاي: قائمة مشتركة وصلاحيات للضيوف ودردشة وتشغيل متزامن على كل الأجهزة.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  // -- Backup ------------------------------------------------------------------

  Map<String, Object?> _profileSectionData(SharedPreferences prefs) {
    return {
      for (final key in kBackupProfileKeys)
        if (prefs.get(key) != null) key: prefs.get(key),
    };
  }

  Future<void> _exportBackup(bool arabic) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final prefs = ref.read(prefsProvider);
      final shelves = ref.read(shelvesProvider).value ?? const {};
      final sections = <String, Object?>{
        'settings': settingsSection(_profileSectionData(prefs)),
        'playlists': playlistsSection([
          for (final e in shelves.entries)
            (name: e.key, trackIds: [for (final t in e.value) t.id]),
        ]),
      };
      final smart = prefs.getString(kSmartPlaylistsPrefsKey);
      if (smart != null) sections['smart'] = smart;
      final aggregates = await ref
          .read(listenRepositoryProvider)
          .aggregates(limit: 10000);
      sections['listens'] = listensSection({
        for (final a in aggregates)
          a.trackId: (count: a.count, seconds: a.seconds, lastMs: a.lastMs),
      });
      final lyricBodies = await ref.read(lyricsRepositoryProvider).allBodies();
      if (lyricBodies.isNotEmpty) {
        sections['lyrics'] = lyricsSection(lyricBodies);
      }
      final bytes = await createBackup(sectionsData: sections);
      final saved = await FilePicker.saveFile(
        dialogTitle: _tr(arabic, 'Save backup', 'حفظ النسخة الاحتياطية'),
        fileName: 'sonata-backup.sonata',
        bytes: bytes,
      );
      if (!mounted) return;
      _notice(
        saved == null
            ? _tr(arabic, 'Export cancelled', 'تم إلغاء التصدير')
            : _tr(arabic, 'Backup saved', 'تم حفظ النسخة الاحتياطية'),
      );
    } catch (e) {
      if (mounted) _notice('$e');
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _importBackup(bool arabic) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: _tr(arabic, 'Choose backup', 'اختر النسخة الاحتياطية'),
        type: FileType.custom,
        allowedExtensions: const ['sonata', 'zip', 'snbk'],
      );
      if (picked.isEmpty || !mounted) return;
      final bytes = await picked.first.readAsBytes();
      if (bytes.isEmpty) {
        _notice(_tr(arabic, 'Could not read that file', 'تعذّر قراءة الملف'));
        return;
      }
      final plan = await planRestore(Uint8List.fromList(bytes));
      final prefs = ref.read(prefsProvider);
      var profileKeys = 0;
      var playlists = 0;
      final settingsSectionData = plan.sections['settings'];
      if (settingsSectionData is Map) {
        for (final entry in settingsSectionData.entries) {
          final key = '${entry.key}';
          final value = entry.value;
          if (value is String) {
            await prefs.setString(key, value);
            profileKeys++;
          } else if (value is bool) {
            await prefs.setBool(key, value);
            profileKeys++;
          } else if (value is num) {
            await prefs.setDouble(key, value.toDouble());
            profileKeys++;
          }
        }
      }
      final playlistsData = plan.sections['playlists'];
      if (playlistsData is Map) {
        final allTracks = ref.read(collectionProvider).value ?? const <Track>[];
        final byId = {for (final t in allTracks) t.id: t};
        for (final entry in playlistsData.entries) {
          final payload = entry.value;
          if (payload is! Map) continue;
          final ids = payload['trackIds'];
          if (ids is! List) continue;
          final resolved = <Track>[for (final id in ids) ?byId['$id']];
          await ref
              .read(shelvesProvider.notifier)
              .save('${entry.key}', resolved);
          playlists++;
        }
      }
      final restoredListens = parseRestoredListens(plan.sections['listens']);
      for (final row in restoredListens) {
        await ref
            .read(listenRepositoryProvider)
            .restoreAggregate(
              row.trackId,
              count: row.count,
              seconds: row.seconds,
              lastMs: row.lastMs,
            );
      }
      final restoredLyrics = parseRestoredLyrics(plan.sections['lyrics']);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final entry in restoredLyrics.entries) {
        await ref
            .read(lyricsRepositoryProvider)
            .put(
              LyricsData(
                trackId: entry.key,
                body: entry.value,
                source: 'backup',
                fetchedAtMs: nowMs,
              ),
            );
      }
      if (!mounted) return;
      _notice(
        restoreResultText(
          playlists: playlists,
          skippedTracks: 0,
          lyrics: restoredLyrics.length,
          bookmarks: 0,
          listens: restoredListens.length,
          profileKeys: profileKeys,
          smart: plan.sections.containsKey('smart'),
          arabic: arabic,
        ),
      );
      ref.invalidate(shelvesProvider);
      ref.invalidate(historyProvider);
    } catch (e) {
      if (mounted) _notice('$e');
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _runAutoBackupNow(bool arabic) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final result = await ref.read(backupAutoRunnerProvider).runNow();
      ref.invalidate(settingsProvider);
      if (!mounted) return;
      _notice(
        result == BackupAutoResult.written
            ? _tr(arabic, 'Auto-backup written', 'تمت كتابة النسخة التلقائية')
            : _tr(arabic, 'Auto-backup failed', 'فشلت النسخة التلقائية'),
      );
      setState(() {});
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _saveAutoPassword(bool arabic) async {
    final value = _backupAutoPassword.text;
    try {
      if (value.isEmpty) {
        await backupAutoSecureStorage.delete(key: kBackupAutoPasswordKey);
      } else {
        await backupAutoSecureStorage.write(
          key: kBackupAutoPasswordKey,
          value: value,
        );
      }
      if (!mounted) return;
      _notice(
        value.isEmpty
            ? _tr(
                arabic,
                'Auto-backup password cleared (plain backups)',
                'تم مسح كلمة مرور النسخ التلقائي (نسخ غير مشفرة)',
              )
            : _tr(
                arabic,
                'Auto-backup password saved (encrypted)',
                'تم حفظ كلمة مرور النسخ التلقائي (مشفرة)',
              ),
      );
    } catch (e) {
      if (mounted) _notice('$e');
    }
  }

  Widget _backupSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _tr(
            arabic,
            'Export settings, smart playlists, listen history and lyrics to a Sonata backup file, or restore from one.',
            'صدّر الإعدادات والقوائم الذكية وتاريخ الاستماع والكلمات إلى ملف نسخ احتياطي، أو استعد منه.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        SizedBox(height: tokens.spacingMd),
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
        SizedBox(height: tokens.spacingLg),
        Text(
          _tr(arabic, 'Automatic backup', 'النسخ الاحتياطي التلقائي'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        SwitchListTile(
          title: Text(_tr(arabic, 'Auto-backup', 'نسخ تلقائي')),
          subtitle: Text(
            _tr(
              arabic,
              'Periodically write an SNBK backup to app-private storage',
              'كتابة نسخة SNBK دورياً في التخزين الخاص بالتطبيق',
            ),
          ),
          // Read live from prefs: pushed section pages do not rebuild
          // on hub setState (see _SettingsSectionPage), so toggles
          // invalidate settingsProvider to rebuild this page.
          value:
              ref.read(prefsProvider).getBool(kBackupAutoEnabledKey) ?? false,
          onChanged: (v) async {
            await ref.read(prefsProvider).setBool(kBackupAutoEnabledKey, v);
            ref.invalidate(settingsProvider);
          },
        ),
        if ((ref.read(prefsProvider).getBool(kBackupAutoEnabledKey) ??
            false)) ...[
          _dropdown<int>(
            label: _tr(arabic, 'Every', 'كل'),
            value: clampBackupAutoIntervalDays(
              ref.read(prefsProvider).getInt(kBackupAutoIntervalDaysKey) ?? 30,
            ),
            items: [
              for (final days in kBackupAutoIntervalOptions)
                DropdownMenuItem<int>(
                  value: days,
                  child: Text(arabic ? '$days أيام' : '$days days'),
                ),
            ],
            onChanged: (v) async {
              if (v == null) return;
              await ref
                  .read(prefsProvider)
                  .setInt(kBackupAutoIntervalDaysKey, v);
              ref.invalidate(settingsProvider);
            },
          ),
          TextField(
            controller: _backupAutoPassword,
            obscureText: true,
            decoration: InputDecoration(
              labelText: _tr(
                arabic,
                'Auto-backup password (blank = plain)',
                'كلمة مرور النسخ التلقائي (فارغة = غير مشفرة)',
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _backupBusy
                      ? null
                      : () => _saveAutoPassword(arabic),
                  icon: const Icon(Icons.lock_outline_rounded),
                  label: Text(_tr(arabic, 'Save password', 'حفظ كلمة المرور')),
                ),
                FilledButton.icon(
                  onPressed: _backupBusy
                      ? null
                      : () => _runAutoBackupNow(arabic),
                  icon: const Icon(Icons.backup_rounded),
                  label: Text(_tr(arabic, 'Back up now', 'انسخ الآن')),
                ),
              ],
            ),
          ),
          Builder(
            builder: (context) {
              final runner = ref.read(backupAutoRunnerProvider);
              final last = runner.lastMs;
              return Text(
                last == null
                    ? _tr(arabic, 'No auto-backup yet', 'لا نسخ تلقائي بعد')
                    : '${_tr(arabic, 'Last auto-backup', 'آخر نسخ تلقائي')}: '
                          '${DateTime.fromMillisecondsSinceEpoch(last)}'
                          '${runner.lastSize != null ? ' · ${runner.lastSize} B' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              );
            },
          ),
        ],
        if (_backupBusy) ...[
          SizedBox(height: tokens.spacingMd),
          const LinearProgressIndicator(),
        ],
      ],
    );
  }

  // -- Streaming ---------------------------------------------------------------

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
          onChanged: (q) async {
            if (q == null) return;
            await prefs.setString(YtQualityKeys.audioQuality, q.name);
            if (mounted) setState(() {});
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
          onChanged: (c) async {
            if (c == null) return;
            await prefs.setString(YtQualityKeys.audioCodec, c.name);
            if (mounted) setState(() {});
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
          onChanged: (q) async {
            if (q == null) return;
            await prefs.setString(YtQualityKeys.artworkQuality, q.name);
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }

  // -- About -------------------------------------------------------------------

  Widget _aboutSection(
    BuildContext context,
    SettingsState settings,
    bool arabic,
    SonataTokens tokens,
  ) {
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

/// Dedicated per-feature settings page.
class _SettingsSectionPage extends ConsumerWidget {
  const _SettingsSectionPage({required this.meta, required this.builder});

  final SettingsSectionMeta meta;
  final _SectionBuilder builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    final arabic = isArabicLocale(settings.locale);
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;
    return Scaffold(
      appBar: AppBar(title: Text(arabic ? meta.titleAr : meta.titleEn)),
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.fromLTRB(
              tokens.spacingMd,
              tokens.spacingMd,
              tokens.spacingMd,
              tokens.spacingLg,
            ),
            children: [builder(context, settings, arabic, tokens)],
          ),
          const ThumbBackButton(),
        ],
      ),
    );
  }
}
