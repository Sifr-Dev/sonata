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
/// INTEGRATION MOUNT POINTS (next wave, intentionally absent here —
/// no dead tiles): Backup, Scrobbling, Jellyfin/server and
/// Transitions settings sections. Add them as further entries in
/// `SettingsScreen`'s section list once their backends land.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/conductor.dart'
    show Conductor, kCrossfadeSecondsKey, kReplayGainEnabledKey;
import '../../core/providers.dart';
import '../../core/theme/sonata_tokens.dart';
import '../jellyfin_settings.dart';
import '../player/sound_screen.dart' show kSponsorBlockPrefsKey;
import '../profile/sonata_profile.dart';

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
  });

  final String id;
  final String titleEn;
  final String titleAr;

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
  ),
  SettingsSectionMeta(
    id: 'appearance',
    titleEn: 'Appearance',
    titleAr: 'المظهر',
  ),
  SettingsSectionMeta(id: 'playback', titleEn: 'Playback', titleAr: 'التشغيل'),
  SettingsSectionMeta(id: 'library', titleEn: 'Library', titleAr: 'المكتبة'),
  SettingsSectionMeta(
    id: 'jellyfin',
    titleEn: 'Jellyfin server',
    titleAr: 'خادم Jellyfin',
  ),
  SettingsSectionMeta(id: 'about', titleEn: 'About', titleAr: 'حول التطبيق'),
];

/// Sections from [sections] matching [query] (see
/// [SettingsSectionMeta.matchesQuery]), order preserved.
List<SettingsSectionMeta> filterSettingsSectionMetas(
  List<SettingsSectionMeta> sections,
  String query,
) => [
  for (final s in sections)
    if (s.matchesQuery(query)) s,
];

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
// Localization (inline EN/AR pairs; see file header)
// ---------------------------------------------------------------------------

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _excludedController = TextEditingController();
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

  // Library scan filters (stored; see kSettingsExcludedFoldersKey doc).
  int _minMs = 0;
  int _minKb = 0;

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
    _excludedController.text = _readExcludedFolders(prefs);
    _minMs = prefs.getInt(kSettingsMinDurationMsKey) ?? 0;
    _minKb = prefs.getInt(kSettingsMinSizeKbKey) ?? 0;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _nameController.dispose();
    _excludedController.dispose();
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

    final sections = <({SettingsSectionMeta meta, Widget body})>[
      (
        meta: kSettingsSections[0],
        body: _profileSection(context, settings, arabic, tokens),
      ),
      (
        meta: kSettingsSections[1],
        body: _appearanceSection(context, settings, arabic, tokens),
      ),
      (
        meta: kSettingsSections[2],
        body: _playbackSection(context, settings, arabic, tokens),
      ),
      (
        meta: kSettingsSections[3],
        body: _librarySection(context, settings, arabic, tokens),
      ),
      (meta: kSettingsSections[4], body: const JellyfinSection()),
      (
        meta: kSettingsSections[5],
        body: _aboutSection(context, settings, arabic, tokens),
      ),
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
            child: visible.isEmpty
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
                        s.body,
                        SizedBox(height: tokens.spacingLg),
                      ],
                    ],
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
      ],
    );
  }

  // -- 5. About --------------------------------------------------------------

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
