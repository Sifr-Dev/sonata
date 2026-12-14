import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../data/backup.dart';
import '../data/importers.dart';
import '../data/library.dart' show Library;
import '../data/studio.dart';
import '../data/cloud.dart';
import '../data/scrobble.dart';
import '../data/server.dart';
import '../domain/track.dart';
import 'sonata_profile.dart';
import 'style.dart';
import 'jellyfin_settings.dart';
import 'settings_search.dart';

/// EN/AR labels for the Wave-3 gesture action ids (dropdown display).
(String, String) _gestureActionLabel(String id) => switch (id) {
  'playPause' => ('Play / pause', 'تشغيل / إيقاف'),
  'next' => ('Next', 'التالي'),
  'previous' => ('Previous', 'السابق'),
  'toggleLyrics' => ('Lyrics', 'الكلمات'),
  'like' => ('Like', 'إعجاب'),
  'bookmark' => ('Bookmark', 'إشارة مرجعية'),
  'openQueue' => ('Queue', 'الطابور'),
  'seekForward10' => ('Forward 10 seconds', 'تقديم 10 ثوانٍ'),
  'seekBack10' => ('Back 10 seconds', 'رجوع 10 ثوانٍ'),
  'stopAfterTrack' => ('Stop after track', 'إيقاف بعد المقطع'),
  'pop' => ('Close player', 'إغلاق المشغّل'),
  'open' => ('Open player', 'فتح المشغّل'),
  _ => ('None', 'لا شيء'),
};

class PreferencesView extends ConsumerStatefulWidget {
  const PreferencesView({super.key});
  @override
  ConsumerState<PreferencesView> createState() => _PreferencesViewState();
}

class _PreferencesViewState extends ConsumerState<PreferencesView> {
  /// Enough to show every match for a normal query without turning the screen
  /// into a second settings list.
  static const _resultLimit = 14;

  final _search = TextEditingController();
  final _scroll = ScrollController();

  /// One anchor per section; [SettingsSections.all] is the single source of ids
  /// shared with the search registry.
  final _anchors = {
    for (final section in SettingsSections.all) section.id: GlobalKey(),
  };

  String _query = '';

  /// Live contrast-slider value; persisted on drag end via the profile.
  double? _contrastDraft;

  bool get _searching => _query.trim().isNotEmpty;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _typed(String value) {
    setState(() => _query = value);
    // Results render at the top, so pull the list back up when a search starts.
    if (value.trim().isNotEmpty && _scroll.hasClients && _scroll.offset > 0) {
      _scroll.jumpTo(0);
    }
  }

  void _clear() {
    _search.clear();
    setState(() => _query = '');
  }

  /// Closes search, then scrolls to the section the chosen row lives in.
  void _reveal(BuildContext c, ScoredEntry hit) {
    final section = hit.entry.section;
    FocusScope.of(c).unfocus();
    _clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _anchors[section]?.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.04,
        duration: const Duration(milliseconds: 420),
        curve: sifrEaseOut,
      );
    });
  }

  Widget _searchField(BuildContext c) => TextField(
    controller: _search,
    onChanged: _typed,
    textInputAction: TextInputAction.search,
    autocorrect: false,
    decoration: InputDecoration(
      hintText: c.tr('Search settings', 'ابحث في الإعدادات'),
      prefixIcon: const Icon(Icons.search),
      suffixIcon: _query.isEmpty
          ? null
          : IconButton(
              tooltip: c.tr('Clear', 'مسح'),
              icon: const Icon(Icons.close),
              onPressed: _clear,
            ),
    ),
  );

  Widget _resultTile(BuildContext c, ScoredEntry hit) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      hit.related ? Icons.subdirectory_arrow_right : Icons.tune,
      size: 20,
    ),
    title: Text(hit.entry.title(c.arabic)),
    subtitle: Text(settingsSectionTitle(hit.entry.section, c.arabic)),
    onTap: () => _reveal(c, hit),
  );

  /// Tiny schematic inside each now-playing layout thumbnail.
  Widget _layoutThumb(BuildContext c, SonataNowPlayingLayout layout) {
    Widget bar() => Container(
      height: 5,
      decoration: BoxDecoration(
        color: c.colors.onSurfaceVariant.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(3),
      ),
    );
    Widget square(double side) => Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        color: c.colors.primaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
    );
    final inner = switch (layout) {
      SonataNowPlayingLayout.classic => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              square(20),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  children: [bar(), const SizedBox(height: 4), bar()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          bar(),
        ],
      ),
      SonataNowPlayingLayout.immersive => Container(
        decoration: BoxDecoration(
          color: c.colors.primaryContainer.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Center(
          child: Icon(
            Icons.music_note,
            size: 18,
            color: c.colors.onPrimaryContainer,
          ),
        ),
      ),
      SonataNowPlayingLayout.lyricsFirst => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          bar(),
          const SizedBox(height: 4),
          bar(),
          const SizedBox(height: 6),
          Row(
            children: [
              square(14),
              const SizedBox(width: 6),
              Expanded(child: bar()),
            ],
          ),
        ],
      ),
      SonataNowPlayingLayout.videoFirst => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            height: 28,
            decoration: BoxDecoration(
              color: c.colors.primaryContainer.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Center(
              child: Icon(
                Icons.play_arrow,
                size: 18,
                color: c.colors.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(height: 6),
          bar(),
        ],
      ),
      SonataNowPlayingLayout.minimal => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              square(14),
              const SizedBox(width: 6),
              Expanded(child: bar()),
            ],
          ),
          const SizedBox(height: 8),
          bar(),
        ],
      ),
    };
    return Padding(padding: const EdgeInsets.all(8), child: inner);
  }

  /// Wave-3 Layout section (now-playing layout, player background, artwork
  /// gestures), anchored for settings search under [SettingsSections.idLayout].
  Widget _layoutSection(BuildContext c, Preferences p, Settings change) {
    Widget gestureRow(String key, String en, String ar) {
      final current = p.profile.gestures[key];
      final value = sonataGestureActions.contains(current) ? current! : 'none';
      return Row(
        children: [
          Expanded(child: Text(c.tr(en, ar), style: c.type.bodyMedium)),
          DropdownButton<String>(
            value: value,
            items: [
              for (final id in sonataGestureActions)
                DropdownMenuItem(
                  value: id,
                  child: Text(
                    c.tr(
                      _gestureActionLabel(id).$1,
                      _gestureActionLabel(id).$2,
                    ),
                  ),
                ),
            ],
            onChanged: (v) {
              if (v == null) return;
              change.update(
                profile: p.profile.copyWith(
                  gestures: {...p.profile.gestures, key: v},
                ),
              );
            },
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KeyedSubtree(
          key: _anchors[SettingsSections.idLayout],
          child: Text(c.tr('Layout', 'التخطيط'), style: c.type.titleLarge),
        ),
        const SizedBox(height: 10),
        Text(
          c.tr('Now playing layout', 'تخطيط قيد التشغيل'),
          style: c.type.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (layout, en, ar) in const [
              (SonataNowPlayingLayout.classic, 'Classic', 'كلاسيكي'),
              (SonataNowPlayingLayout.immersive, 'Immersive', 'غامر'),
              (
                SonataNowPlayingLayout.lyricsFirst,
                'Lyrics first',
                'الكلمات أولاً',
              ),
              (
                SonataNowPlayingLayout.videoFirst,
                'Video first',
                'الفيديو أولاً',
              ),
              (SonataNowPlayingLayout.minimal, 'Minimal', 'بسيط'),
            ])
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => change.update(
                  profile: p.profile.copyWith(
                    layout: p.profile.layout.copyWith(nowPlaying: layout),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 76,
                      height: 54,
                      decoration: BoxDecoration(
                        color: c.colors.surfaceContainer,
                        border: Border.all(
                          color: p.profile.layout.nowPlaying == layout
                              ? c.colors.primary
                              : c.colors.outlineVariant,
                          width: p.profile.layout.nowPlaying == layout ? 2 : 1,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: _layoutThumb(c, layout),
                    ),
                    const SizedBox(height: 4),
                    Text(c.tr(en, ar), style: c.type.labelMedium),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          c.tr('Player background', 'خلفية المشغّل'),
          style: c.type.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (background, en, ar) in const [
              (SonataPlayerBackground.none, 'None', 'لا شيء'),
              (
                SonataPlayerBackground.artworkBlur,
                'Artwork blur',
                'ضبابية الغلاف',
              ),
              (SonataPlayerBackground.gradient, 'Gradient', 'متدرج'),
            ])
              ChoiceChip(
                selected: p.profile.layout.playerBackground == background,
                onSelected: (_) => change.update(
                  profile: p.profile.copyWith(
                    layout: p.profile.layout.copyWith(
                      playerBackground: background,
                    ),
                  ),
                ),
                label: Text(c.tr(en, ar)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          c.tr('Artwork gestures', 'إيماءات الغلاف'),
          style: c.type.titleSmall,
        ),
        const SizedBox(height: 4),
        gestureRow(
          'playerArtwork.doubleTap',
          'Double tap artwork',
          'النقر المزدوج على الغلاف',
        ),
        gestureRow(
          'playerArtwork.swipeStart',
          'Artwork swipe to start',
          'سحب الغلاف للبداية',
        ),
        gestureRow(
          'playerArtwork.swipeEnd',
          'Artwork swipe to end',
          'سحب الغلاف للنهاية',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext c) {
    final p = ref.watch(settings);
    final change = ref.read(settings.notifier);
    final searching = _searching;
    final hits = searching
        ? searchSettings(settingsEntries, _query, limit: _resultLimit)
        : const <ScoredEntry>[];
    final direct = [
      for (final hit in hits)
        if (!hit.related) hit,
    ];
    final related = [
      for (final hit in hits)
        if (hit.related) hit,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(c.tr('Settings', 'الإعدادات'))),
      body: ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(20),
        children: [
          _searchField(c),
          if (searching) ...[
            const SizedBox(height: 8),
            if (hits.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  c.tr(
                    'No settings match that search.',
                    'لا توجد إعدادات مطابقة لهذا البحث.',
                  ),
                  style: c.type.bodyMedium,
                ),
              )
            else ...[
              for (final hit in direct) _resultTile(c, hit),
              if (related.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(c.tr('Related', 'ذات صلة'), style: c.type.labelSmall),
                for (final hit in related) _resultTile(c, hit),
              ],
            ],
            const SizedBox(height: 16),
            const Divider(height: 8),
            const SizedBox(height: 8),
          ],
          // Kept mounted while searching so the section forms keep their
          // controllers and unsaved text; only the paint/layout is skipped.
          Offstage(
            offstage: searching,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(p.name, style: c.type.headlineMedium),
                const SizedBox(height: 24),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idAppearance],
                  child: Text(
                    c.tr('Appearance', 'المظهر'),
                    style: c.type.titleLarge,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final mode in ThemeMode.values)
                      ChoiceChip(
                        selected: mode == p.theme,
                        onSelected: (_) => change.update(theme: mode),
                        label: Text(
                          [
                            c.tr('System', 'النظام'),
                            c.tr('Paper', 'ورقي'),
                            c.tr('Midnight', 'ليلي'),
                          ][mode.index],
                        ),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    c.tr('Pure black in dark mode', 'خلفية سوداء للوضع الليلي'),
                  ),
                  // Bound to the profile; update() mirrors legacy `black`.
                  value: p.profile.amoled,
                  onChanged: (v) =>
                      change.update(profile: p.profile.copyWith(amoled: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    c.tr(
                      'Dynamic color from artwork',
                      'لون ديناميكي من الغلاف',
                    ),
                  ),
                  value: p.dynamicColor,
                  onChanged: (v) => change.update(dynamicColor: v),
                ),
                const SizedBox(height: 8),
                Text(
                  c.tr('Color variant', 'نمط اللون'),
                  style: c.type.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (name, en, ar) in const [
                      ('tonalSpot', 'Tonal Spot', 'نغمي هادئ'),
                      ('fidelity', 'Fidelity', 'أصيل'),
                      ('monochrome', 'Monochrome', 'أحادي اللون'),
                      ('neutral', 'Neutral', 'محايد'),
                      ('vibrant', 'Vibrant', 'نابض'),
                      ('expressive', 'Expressive', 'معبّر'),
                      ('content', 'Content', 'محتوى'),
                      ('rainbow', 'Rainbow', 'قوس قزح'),
                      ('fruitSalad', 'Fruit Salad', 'سلطة فواكه'),
                    ])
                      ChoiceChip(
                        selected: p.profile.variant == name,
                        onSelected: (_) => change.update(
                          profile: p.profile.copyWith(variant: name),
                        ),
                        label: Text(c.tr(en, ar)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  c.tr('Color contrast', 'تباين اللون'),
                  style: c.type.titleSmall,
                ),
                Slider(
                  value: _contrastDraft ?? p.profile.contrastLevel,
                  min: -1,
                  max: 1,
                  onChanged: (v) => setState(() => _contrastDraft = v),
                  onChangeEnd: (v) {
                    change.update(
                      profile: p.profile.copyWith(contrastLevel: v),
                    );
                    setState(() => _contrastDraft = null);
                  },
                ),
                const SizedBox(height: 18),
                _layoutSection(c, p, change),
                const SizedBox(height: 18),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idLanguage],
                  child: Text(
                    c.tr('Language', 'اللغة'),
                    style: c.type.titleLarge,
                  ),
                ),
                Wrap(
                  spacing: 10,
                  children: [
                    for (final code in ['en', 'ar'])
                      ChoiceChip(
                        selected:
                            Localizations.localeOf(c).languageCode == code,
                        onSelected: (_) => change.update(language: code),
                        label: Text(code == 'en' ? 'English' : 'العربية'),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idFilters],
                  child: const _Filters(),
                ),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idAccess],
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.folder_open_outlined),
                    title: Text(c.tr('All-files access', 'وصول كامل للملفات')),
                    subtitle: Text(
                      c.tr(
                        'Lets Sonata write edited tags into MP3 files themselves.',
                        'يتيح لسونارا كتابة العلامات المعدلة داخل ملفات MP3 نفسها.',
                      ),
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final held = await ref.read(device).requestAllFiles();
                        if (c.mounted) {
                          c.notice(
                            held
                                ? c.tr('Access granted', 'تم منح الوصول')
                                : c.tr(
                                    'Grant access, then return',
                                    'امنح الوصول ثم عد',
                                  ),
                          );
                        }
                      },
                      child: Text(c.tr('Allow', 'السماح')),
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idServer],
                  child: const _ServerBox(),
                ),
                const SizedBox(height: 28),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idJellyfin],
                  child: const JellyfinSection(),
                ),
                const Divider(height: 38),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idAi],
                  child: const _AiProvider(),
                ),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idBackup],
                  child: const _BackupSection(),
                ),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idIntegrations],
                  child: const _IntegrationsSection(),
                ),
                const Divider(height: 36),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idLicences],
                  child: ListTile(
                    title: Text(c.tr('Licences', 'التراخيص')),
                    leading: Image.asset(
                      'assets/plates/lyre-3d.png',
                      width: 44,
                    ),
                    onTap: () => showLicensePage(
                      context: c,
                      applicationName: 'Sonata',
                      applicationVersion: '0.1.0',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ServerBox extends ConsumerStatefulWidget {
  const _ServerBox();
  @override
  ConsumerState<_ServerBox> createState() => _ServerBoxState();
}

class _ServerBoxState extends ConsumerState<_ServerBox> {
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final config = await ref.read(serverStore).read();
    if (!mounted) return;
    setState(() {
      _url.text = config.url;
      _user.text = config.user;
      _pass.text = config.pass;
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  ServerConfig get _config =>
      (url: _url.text.trim(), user: _user.text.trim(), pass: _pass.text);

  Future<void> _save() async {
    try {
      await ref.read(serverStore).put(_config);
      ref.invalidate(catalog);
      if (mounted) {
        context.notice(context.tr('Server saved', 'حُفظ الخادم'));
      }
    } catch (_) {
      if (mounted) {
        context.notice(
          context.tr('Secure storage is unavailable', 'التخزين الآمن غير متاح'),
        );
      }
    }
  }

  Future<void> _test() async {
    setState(() => _busy = true);
    try {
      final ok = await testServer(ref.read(http), _config);
      if (mounted) {
        context.notice(
          ok
              ? context.tr('Server connected', 'اتصل الخادم')
              : context.tr('Server did not respond', 'لم يستجب الخادم'),
        );
      }
    } catch (e) {
      if (mounted) context.notice(context.error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(c.tr('Personal server', 'خادمك الشخصي'), style: c.type.titleLarge),
        const SizedBox(height: 6),
        Text(
          c.tr(
            'OpenSubsonic server (Navidrome, Gonic…). '
                'Credentials stay in secure storage on this device.',
            'خادم OpenSubsonic (Navidrome وGonic…). '
                'بيانات الدخول محفوظة بأمان على هذا الجهاز.',
          ),
          style: c.type.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _url,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: c.tr('Server address', 'عنوان الخادم'),
            hintText: 'http://192.168.1.10:4533',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _user,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: c.tr('Username', 'اسم المستخدم'),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _pass,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: c.tr('Password', 'كلمة المرور'),
          ),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: _busy ? null : _save,
              child: Text(c.tr('Save server', 'حفظ الخادم')),
            ),
            TextButton(
              onPressed: _busy ? null : _test,
              child: Text(c.tr('Test connection', 'اختبار الاتصال')),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}

class _Filters extends ConsumerStatefulWidget {
  const _Filters();
  @override
  ConsumerState<_Filters> createState() => _FiltersState();
}

class _FiltersState extends ConsumerState<_Filters> {
  final _excluded = TextEditingController();
  @override
  void initState() {
    super.initState();
    _excluded.text = ref.read(settings).excluded;
  }

  @override
  void dispose() {
    _excluded.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final p = ref.watch(settings);
    final change = ref.read(settings.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          c.tr('Library filters', 'مرشحات المكتبة'),
          style: c.type.titleLarge,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _excluded,
          decoration: InputDecoration(
            labelText: c.tr(
              'Excluded folders (comma separated)',
              'مجلدات مستبعدة (مفصولة بفواصل)',
            ),
            hintText: '/storage/emulated/0/Music/Secret',
          ),
        ),
        const SizedBox(height: 10),
        Text(c.tr('Minimum duration', 'أدنى مدة'), style: c.type.titleSmall),
        Wrap(
          spacing: 8,
          children: [
            for (final sec in [0, 30, 60])
              ChoiceChip(
                label: Text(sec == 0 ? c.tr('Any', 'الكل') : '${sec}s'),
                selected: p.minMs == sec * 1000,
                onSelected: (_) => change.update(minMs: sec * 1000),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          c.tr('Minimum file size', 'أدنى حجم ملف'),
          style: c.type.titleSmall,
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final kb in [0, 100, 1024])
              ChoiceChip(
                label: Text(
                  kb == 0
                      ? c.tr('Any', 'الكل')
                      : kb == 1024
                      ? '1 MB'
                      : '$kb KB',
                ),
                selected: p.minKb == kb,
                onSelected: (_) => change.update(minKb: kb),
              ),
          ],
        ),
        TextButton(
          onPressed: () async {
            await change.update(excluded: _excluded.text.trim());
            if (c.mounted) {
              await ref.read(collection.notifier).scan();
              if (c.mounted) {
                c.notice(c.tr('Filters applied', 'طُبقت المرشحات'));
              }
            }
          },
          child: Text(c.tr('Apply filters', 'تطبيق المرشحات')),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

class _AiProvider extends ConsumerStatefulWidget {
  const _AiProvider();
  @override
  ConsumerState<_AiProvider> createState() => _AiProviderState();
}

class _AiProviderState extends ConsumerState<_AiProvider> {
  final _endpoint = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _hasCustom = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final config = await ref.read(keys).read();
    if (!mounted) return;
    setState(() {
      _endpoint.text = config.endpoint;
      _model.text = config.model;
      _hasCustom = config.endpoint.isNotEmpty;
      if (config.key.isNotEmpty) _key.text = config.key;
    });
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final endpoint = _endpoint.text.trim();
    final model = _model.text.trim();
    if (endpoint.isNotEmpty && !endpoint.startsWith('https://')) {
      context.notice(
        context.tr(
          'Endpoint must start with https://',
          'يجب أن يبدأ العنوان بـ https://',
        ),
      );
      return;
    }
    if (endpoint.isNotEmpty && model.isEmpty) {
      context.notice(context.tr('Enter a model name', 'أدخل اسم النموذج'));
      return;
    }
    try {
      await ref.read(keys).put((
        endpoint: endpoint,
        model: model,
        key: _key.text.trim(),
      ));
      if (!mounted) return;
      setState(() => _hasCustom = endpoint.isNotEmpty);
      ref.invalidate(aiReady);
      ref.invalidate(arrangement);
      context.notice(context.tr('Settings saved', 'حُفظت الإعدادات'));
    } catch (_) {
      if (mounted) {
        context.notice(
          context.tr('Secure storage is unavailable', 'التخزين الآمن غير متاح'),
        );
      }
    }
  }

  void _preset(String endpoint, String model) => setState(() {
    _endpoint.text = endpoint;
    _model.text = model;
  });

  @override
  Widget build(BuildContext c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          c.tr('AI provider', 'موفر الذكاء الاصطناعي'),
          style: c.type.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          c.tr(
            'Studio works out of the box. Add your own OpenAI-compatible endpoint to override it — stored only on this device.',
            'يعمل الاستوديو مباشرة. أضف عنوان أي موفر متوافق مع OpenAI لتجاوزه — يُحفظ على هذا الجهاز فقط.',
          ),
          style: c.type.bodySmall,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final preset in [
              (
                'Pollinations',
                'https://text.pollinations.ai/openai',
                'openai-fast',
              ),
              (
                'NVIDIA NIM',
                'https://integrate.api.nvidia.com/v1',
                'meta/llama-3.3-70b-instruct',
              ),
              ('OpenAI', 'https://api.openai.com/v1', 'gpt-4o-mini'),
              (
                'Gemini',
                'https://generativelanguage.googleapis.com/v1beta/openai',
                'gemini-2.5-flash',
              ),
            ])
              ActionChip(
                label: Text(preset.$1),
                onPressed: () => _preset(preset.$2, preset.$3),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _endpoint,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: c.tr('Endpoint', 'العنوان'),
            hintText: 'https://api.openai.com/v1',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _model,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: c.tr('Model', 'النموذج'),
            hintText: 'gpt-4o-mini',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: c.tr('API key (optional)', 'مفتاح API (اختياري)'),
            hintText: _hasCustom
                ? c.tr('Saved on this device', 'محفوظ على الجهاز')
                : 'sk-…',
          ),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: _save,
              child: Text(c.tr('Save provider', 'حفظ الموفر')),
            ),
            if (_hasCustom)
              TextButton(
                onPressed: () async {
                  _endpoint.clear();
                  _model.clear();
                  _key.clear();
                  await _save();
                },
                child: Text(c.tr('Remove', 'إزالة')),
              ),
          ],
        ),
      ],
    );
  }
}

/// Backup section: local `.sonatabak` export/import, with the cloud
/// playlist backup beside it when cloud sync is configured.
class _BackupSection extends StatelessWidget {
  const _BackupSection();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [const _LocalBackup(), if (Cloud.enabled) const _Backup()],
  );
}

class _LocalBackup extends ConsumerStatefulWidget {
  const _LocalBackup();
  @override
  ConsumerState<_LocalBackup> createState() => _LocalBackupState();
}

class _LocalBackupState extends ConsumerState<_LocalBackup> {
  final _backupPassword = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _backupPassword.dispose();
    super.dispose();
  }

  String? get _password =>
      _backupPassword.text.isEmpty ? null : _backupPassword.text;

  /// Collects every section from the library/preferences. Lyrics and
  /// bookmarks are per-track reads (no bulk API exists), so the track-id
  /// universe is the union of device tracks, playlist entries and history.
  Future<Map<String, Object?>> _collect() async {
    final db = ref.read(library);
    final prefs = ref.read(preferences);
    final lists = await db.lists(); // excludes the '@queue' session list
    final playlists = [
      for (final e in lists.entries)
        {
          'name': e.key,
          'trackIds': [for (final t in e.value) t.id],
        },
    ];
    final ids = <String>{
      for (final p in playlists)
        for (final id in p['trackIds'] as List<String>) id,
    };
    for (final t in await db.device()) {
      ids.add(t.id);
    }
    final histRows = await db.history(0);
    for (final r in histRows) {
      ids.add(r.track.id);
    }
    final lyrics = <String, String>{};
    final bookmarks = <String, List<int>>{};
    for (final id in ids) {
      final body = await db.lyrics(id);
      if (body != null && body.isNotEmpty) lyrics[id] = body;
      final marks = await db.bookmarks(id);
      if (marks.isNotEmpty) bookmarks[id] = marks;
    }
    final profile = <String, Object?>{};
    for (final key in [sonataProfilePrefsKey, 'name', 'language']) {
      final value = prefs.get(key);
      if (value is String) profile[key == 'language' ? 'locale' : key] = value;
    }
    for (final key in ['theme', 'black', 'dynamicColor']) {
      final value = prefs.get(key);
      if (value != null) profile[key] = value;
    }
    final sections = <String, Object?>{
      'playlists': playlists,
      if (profile.isNotEmpty) 'profile': profile,
      if (lyrics.isNotEmpty) 'lyrics': lyrics,
      if (bookmarks.isNotEmpty) 'bookmarks': bookmarks,
      if (histRows.isNotEmpty)
        'listens': {
          for (final r in histRows)
            r.track.id: {
              'count': r.count,
              'seconds': r.seconds,
              'lastMs': r.last,
            },
        },
      if ((prefs.getString(smartPlaylistsPrefsKey) ?? '').isNotEmpty)
        'smart': prefs.getString(smartPlaylistsPrefsKey),
    };
    return sections;
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final bytes = await createBackup(
        sectionsData: await _collect(),
        password: _password,
      );
      if (!mounted) return;
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final saved = await FilePicker.saveFile(
        dialogTitle: context.tr('Export local backup', 'تصدير نسخة محلية'),
        fileName:
            'sonata-backup-${now.year}-${two(now.month)}-${two(now.day)}.sonatabak',
        bytes: bytes,
      );
      if (!mounted) return;
      if (saved != null) {
        _backupPassword.clear();
        context.notice(
          context.tr('Local backup exported', 'تم تصدير النسخة المحلية'),
        );
      }
    } catch (_) {
      if (mounted) {
        context.notice(
          context.tr('Local backup failed', 'فشل إنشاء النسخة المحلية'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirm(RestorePlan plan) {
    final labels = <String, (String, String)>{
      'playlists': ('Playlists', 'القوائم'),
      'profile': ('Profile', 'الملف الشخصي'),
      'lyrics': ('Lyrics', 'الكلمات'),
      'bookmarks': ('Bookmarks', 'الإشارات المرجعية'),
      'listens': ('Listening history', 'سجل الاستماع'),
      'smart': ('Smart playlists', 'القوائم الذكية'),
    };
    final order = [...labels.keys];
    final names = [
      for (final name in order)
        if (plan.counts.containsKey(name)) name,
      for (final name in plan.counts.keys.toList()..sort())
        if (!labels.containsKey(name)) name,
    ];
    final created = plan.createdAtMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(plan.createdAtMs)
        : null;
    String two(int v) => v.toString().padLeft(2, '0');
    final meta = [
      plan.encrypted
          ? context.tr('Encrypted', 'مشفرة')
          : context.tr('Not encrypted', 'غير مشفرة'),
      if (created != null)
        '${created.year}-${two(created.month)}-${two(created.day)}',
    ].join(' · ');
    return showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(
          context.tr('Restore local backup?', 'استعادة النسخة المحلية؟'),
        ),
        content: Text(
          [
            meta,
            for (final name in names)
              '${labels[name] != null ? context.tr(labels[name]!.$1, labels[name]!.$2) : name}: ${plan.counts[name]}',
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(context.tr('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(context.tr('Restore', 'استعادة')),
          ),
        ],
      ),
    );
  }

  /// Applies a verified plan. Returns the (EN, AR) result notice.
  Future<(String, String)> _apply(RestorePlan plan) async {
    final db = ref.read(library);
    final prefs = ref.read(preferences);
    var playlistCount = 0, playlistTracks = 0, playlistSkipped = 0;
    var lyricsCount = 0, bookmarksAdded = 0;
    var listensCount = 0, listensSkipped = 0;
    var profileCount = 0, smartCount = 0;

    final rawPlaylists = plan.sections['playlists'];
    if (rawPlaylists is List) {
      for (final entry in rawPlaylists) {
        if (entry is! Map) continue;
        final name = entry['name'];
        if (name is! String || name.trim().isEmpty || name == Library.session) {
          continue;
        }
        final rawIds = entry['trackIds'];
        final resolved = <Track>[];
        var wanted = 0;
        if (rawIds is List) {
          for (final rawId in rawIds) {
            if (rawId is! String) continue;
            wanted++;
            final track = await db.song(rawId);
            if (track == null) {
              playlistSkipped++;
            } else {
              resolved.add(track);
            }
          }
        }
        // Every referenced track is missing here: keep any existing list
        // of this name instead of wiping it with an empty restore.
        if (resolved.isEmpty && wanted > 0) continue;
        await ref.read(shelves.notifier).save(name, resolved);
        playlistCount++;
        playlistTracks += resolved.length;
      }
    }

    final rawLyrics = plan.sections['lyrics'];
    if (rawLyrics is Map) {
      for (final e in rawLyrics.entries) {
        if (e.key is String &&
            e.value is String &&
            (e.value as String).isNotEmpty) {
          await db.cacheLyrics(e.key as String, e.value as String);
          lyricsCount++;
        }
      }
    }

    final rawBookmarks = plan.sections['bookmarks'];
    if (rawBookmarks is Map) {
      for (final e in rawBookmarks.entries) {
        if (e.key is! String || e.value is! List) continue;
        final id = e.key as String;
        final existing = (await db.bookmarks(id)).toSet();
        for (final rawMs in e.value as List) {
          if (rawMs is num && !existing.contains(rawMs.toInt())) {
            await db.addBookmark(id, rawMs.toInt());
            bookmarksAdded++;
          }
        }
        ref.invalidate(bookmarks(id));
      }
    }

    // Approximation: one `record()` row per track with the total seconds;
    // the original per-listen rows and `lastMs` stamp are not reproduced.
    final rawListens = plan.sections['listens'];
    if (rawListens is Map) {
      for (final e in rawListens.entries) {
        if (e.key is! String || e.value is! Map) continue;
        final seconds = ((e.value as Map)['seconds'] as num?)?.toInt() ?? 0;
        final track = await db.song(e.key as String);
        if (track == null) {
          listensSkipped++;
        } else if (seconds > 0) {
          await db.record(track, seconds);
          listensCount++;
        }
      }
      ref.invalidate(history(0));
    }

    final rawProfile = plan.sections['profile'];
    if (rawProfile is Map) {
      final p = rawProfile;
      Future<void> putString(String key, Object? value) async {
        if (value is String) {
          await prefs.setString(key, value);
          profileCount++;
        }
      }

      await putString(sonataProfilePrefsKey, p[sonataProfilePrefsKey]);
      await putString('name', p['name']);
      await putString('language', p['locale'] ?? p['language']);
      final theme = p['theme'];
      if (theme is num) {
        await prefs.setInt('theme', theme.toInt());
        profileCount++;
      }
      for (final key in ['black', 'dynamicColor']) {
        final value = p[key];
        if (value is bool) {
          await prefs.setBool(key, value);
          profileCount++;
        }
      }
      if (profileCount > 0) ref.invalidate(settings);
    }

    final rawSmart = plan.sections['smart'];
    if (rawSmart is String && rawSmart.trim().isNotEmpty) {
      await prefs.setString(smartPlaylistsPrefsKey, rawSmart);
      ref.invalidate(smartShelves);
      try {
        final decoded = jsonDecode(rawSmart);
        smartCount = decoded is List ? decoded.length : 1;
      } catch (_) {
        smartCount = 1;
      }
    } else if (rawSmart is List) {
      await prefs.setString(smartPlaylistsPrefsKey, jsonEncode(rawSmart));
      ref.invalidate(smartShelves);
      smartCount = rawSmart.length;
    }

    return (
      'Restored: $playlistCount playlists ($playlistTracks tracks, '
          '$playlistSkipped skipped), $lyricsCount lyrics, '
          '$bookmarksAdded bookmarks, $listensCount listening histories '
          '($listensSkipped skipped), $profileCount profile keys, '
          '$smartCount smart playlists.',
      'تمت الاستعادة: $playlistCount قائمة ($playlistTracks مقطع، '
          '$playlistSkipped متخطى)، $lyricsCount كلمات، '
          '$bookmarksAdded إشارة مرجعية، $listensCount سجل استماع '
          '($listensSkipped متخطى)، $profileCount إعداد ملف، '
          '$smartCount قائمة ذكية.',
    );
  }

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['sonatabak'],
        dialogTitle: context.tr('Choose a Sonata backup', 'اختر نسخة سونارا'),
      );
      if (picked.isEmpty || !mounted) return;
      final bytes = await picked.first.readAsBytes();
      if (!mounted) return;
      RestorePlan plan;
      try {
        plan = await planRestore(bytes, password: _password);
      } on FormatException {
        if (mounted) {
          context.notice(
            context.tr(
              'This backup is invalid or the password is wrong.',
              'هذه النسخة غير صالحة أو كلمة المرور خاطئة.',
            ),
          );
        }
        return;
      }
      if (!mounted) return;
      if (await _confirm(plan) != true || !mounted) return;
      final (en, ar) = await _apply(plan);
      if (!mounted) return;
      _backupPassword.clear();
      context.notice(context.tr(en, ar));
    } catch (_) {
      if (mounted) {
        context.notice(
          context.tr('Local restore failed', 'فشلت الاستعادة المحلية'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // --- Import from service (Wave 6) --------------------------------------
  //
  // Parsers live in data/importers.dart (pure); this section only picks
  // a file, confirms, offers a pre-import local backup, applies the
  // plan against the library, and reports counts.

  (String, String) _importKindLabel(ImportKind kind) => switch (kind) {
    ImportKind.spotifyHistory => (
      'Spotify streaming history',
      'سجل استماع Spotify',
    ),
    ImportKind.spotifyLiked => ('Spotify liked songs', 'أغاني Spotify المفضلة'),
    ImportKind.lastFm => ('Last.fm scrobbles', 'سجلات استماع Last.fm'),
    ImportKind.listenBrainz => (
      'ListenBrainz listens',
      'استماعات ListenBrainz',
    ),
    ImportKind.listenBrainzPlaylist => (
      'ListenBrainz playlist',
      'قائمة ListenBrainz',
    ),
    ImportKind.youtubeHistory => (
      'YouTube watch history',
      'سجل مشاهدات YouTube',
    ),
    ImportKind.youtubeLiked => (
      'YouTube liked videos',
      'فيديوهات YouTube المفضلة',
    ),
    ImportKind.appleMusic => (
      'Apple Music play history',
      'سجل تشغيل Apple Music',
    ),
    ImportKind.unknown => ('Unknown format', 'تنسيق غير معروف'),
  };

  Future<bool?> _confirmServiceImport(ImportPlan plan) {
    final (kindEn, kindAr) = _importKindLabel(plan.source);
    final lines = <String>[
      context.tr(kindEn, kindAr),
      context.tr(
        'Found ${plan.listens.length} listens, ${plan.likedKeys.length} '
            'liked songs and ${plan.playlistItemCount} tracks in '
            '${plan.playlists.length} playlists.',
        'وُجد ${plan.listens.length} استماعاً و${plan.likedKeys.length} '
            'أغنية مفضلة و${plan.playlistItemCount} مقطعاً في '
            '${plan.playlists.length} قائمة.',
      ),
      context.tr(
        'A local backup will be offered before importing. Imported plays '
            'are stamped with today\'s date (original dates are not stored).',
        'سيُعرض حفظ نسخة محلية قبل الاستيراد. تُختم الاستماعات المستوردة '
            'بتاريخ اليوم ولا تُحفظ تواريخها الأصلية.',
      ),
    ];
    return showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(context.tr('Import from service?', 'الاستيراد من خدمة؟')),
        content: Text(lines.join('\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(context.tr('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(context.tr('Import', 'استيراد')),
          ),
        ],
      ),
    );
  }

  /// Best-effort safety snapshot (same sections as [_export]) offered
  /// via a save dialog before a service import is applied. Returns
  /// false when the user cancels the save or collection fails, in
  /// which case the import is aborted rather than applied blind.
  Future<bool> _offerPreImportBackup() async {
    try {
      final bytes = await createBackup(sectionsData: await _collect());
      if (!mounted) return false;
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final saved = await FilePicker.saveFile(
        dialogTitle: context.tr(
          'Save pre-import backup',
          'حفظ نسخة قبل الاستيراد',
        ),
        fileName:
            'sonata-pre-import-${now.year}-${two(now.month)}-${two(now.day)}.sonatabak',
        bytes: bytes,
      );
      return saved != null;
    } catch (_) {
      return false;
    }
  }

  /// Applies a parsed plan. Returns the (EN, AR) report text.
  ///
  /// Matching is by [matchKey] against an in-memory index over
  /// `device()` plus every shelf track. Unmatched listens carrying a
  /// YouTube video id become `youtube:` stub tracks (cached by
  /// `Library.record`); other unmatched listens are skipped. Plays go
  /// through `Library.record(track, seconds)` ONE row per listen, with
  /// `playedSec ?? durationSec ?? 30` seconds — but `record` stamps
  /// rows with *now* and has no stamp override, so the original
  /// `listenedAtMs` is lost (documented in the confirm/report text).
  Future<(String, String)> _applyServiceImport(ImportPlan plan) async {
    final db = ref.read(library);
    final listsNow = await db.lists();
    final index = <String, Track>{};
    final titleIndex = <String, Track?>{};
    void indexTrack(Track t) {
      index.putIfAbsent(matchKey(t.artist, t.title), () => t);
      final part = normalizeMatchPart(t.title);
      if (part.isEmpty) return;
      if (!titleIndex.containsKey(part)) {
        titleIndex[part] = t;
      } else if (titleIndex[part] case final existing?
          when existing.id != t.id) {
        titleIndex[part] = null; // Ambiguous title: no title-only match.
      }
    }

    for (final t in await db.device()) {
      indexTrack(t);
    }
    for (final tracks in listsNow.values) {
      for (final t in tracks) {
        indexTrack(t);
      }
    }

    final createdStubIds = <String>{};
    (Track, bool)? resolve(ImportedListen item) {
      final exact = index[matchKey(item.artist, item.title)];
      if (exact != null) return (exact, false);
      if ((item.artist ?? '').trim().isEmpty) {
        final byTitle = titleIndex[normalizeMatchPart(item.title)];
        if (byTitle != null) return (byTitle, false);
      }
      final videoId = item.videoId;
      if (videoId != null) {
        final stub = Track.youtube({
          'videoId': videoId,
          'title': item.title ?? 'Unknown title',
          'author': item.artist ?? 'Unknown artist',
        });
        if (stub != null) {
          indexTrack(stub);
          return (stub, createdStubIds.add(stub.id));
        }
      }
      return null;
    }

    var matched = 0, stubbed = 0, skipped = 0;
    for (final item in plan.listens) {
      final resolved = resolve(item);
      if (resolved == null) {
        skipped++;
        continue;
      }
      final (track, isNewStub) = resolved;
      final seconds = item.playedSec ?? item.durationSec ?? 30;
      await db.record(track, seconds);
      if (isNewStub) {
        stubbed++;
      } else {
        matched++;
      }
    }
    if (plan.listens.isNotEmpty) ref.invalidate(history(0));

    var likedAdded = 0, likedSkipped = 0;
    final existingLikes = listsNow[Library.likes] ?? const <Track>[];
    final mergedLikes = [...existingLikes];
    final likeIds = {for (final t in existingLikes) t.id};
    for (final key in plan.likedKeys) {
      final track = index[key];
      if (track == null) {
        likedSkipped++;
        continue;
      }
      if (likeIds.add(track.id)) {
        mergedLikes.add(track);
        likedAdded++;
      }
    }
    if (likedAdded > 0) {
      await ref.read(shelves.notifier).save(Library.likes, mergedLikes);
      listsNow[Library.likes] = mergedLikes;
    }

    var playlistsSaved = 0, playlistsCreated = 0;
    var playlistAdded = 0, playlistSkipped = 0;
    List<Track> existingFor(String name) {
      final wanted = name.trim().toLowerCase();
      for (final e in listsNow.entries) {
        if (e.key.trim().toLowerCase() == wanted) return e.value;
      }
      return const [];
    }

    for (final playlist in plan.playlists) {
      final name = playlist.name.trim();
      if (name.isEmpty || name == Library.session) {
        playlistSkipped += playlist.items.length;
        continue;
      }
      final hadExisting = listsNow.keys.any(
        (k) => k.trim().toLowerCase() == name.toLowerCase(),
      );
      final existing = name == Library.likes ? mergedLikes : existingFor(name);
      final merged = [...existing];
      final ids = {for (final t in existing) t.id};
      for (final item in playlist.items) {
        final resolved = resolve(item);
        if (resolved == null) {
          playlistSkipped++;
          continue;
        }
        if (ids.add(resolved.$1.id)) {
          merged.add(resolved.$1);
          playlistAdded++;
        }
      }
      if (merged.isEmpty) continue;
      await ref.read(shelves.notifier).save(name, merged);
      listsNow[name] = merged;
      playlistsSaved++;
      if (!hadExisting) playlistsCreated++;
    }

    return (
      'Imported: $matched matched plays, $stubbed new YouTube tracks, '
          '$skipped skipped plays; $likedAdded liked songs added '
          '($likedSkipped not found); $playlistsSaved playlists updated '
          '($playlistsCreated new, $playlistAdded tracks added, '
          '$playlistSkipped skipped). Plays are stamped with today\'s date.',
      'تم الاستيراد: $matched استماعاً مطابقاً، $stubbed مقطع يوتيوب جديداً، '
          '$skipped استماعاً متخطى؛ أُضيفت $likedAdded أغنية مفضلة '
          '($likedSkipped غير موجودة)؛ حُدّثت $playlistsSaved قائمة '
          '($playlistsCreated جديدة، أُضيف $playlistAdded مقطعاً، '
          'تُخطي $playlistSkipped). تُختم الاستماعات بتاريخ اليوم.',
    );
  }

  Future<void> _showImportReport(String en, String ar) => showDialog<void>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(context.tr('Import complete', 'اكتمل الاستيراد')),
      content: SingleChildScrollView(child: Text(context.tr(en, ar))),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d),
          child: Text(context.tr('Done', 'تم')),
        ),
      ],
    ),
  );

  Future<void> _importFromService() async {
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json', 'csv', 'html', 'htm'],
        dialogTitle: context.tr('Choose an export file', 'اختر ملف تصدير'),
      );
      if (picked.isEmpty || !mounted) return;
      final fileName = picked.first.name;
      final bytes = await picked.first.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        context.notice(context.tr('That file is empty.', 'ذلك الملف فارغ.'));
        return;
      }
      final plan = parseImport(bytes, fileName: fileName);
      if (!mounted) return;
      if (plan.isEmpty) {
        context.notice(
          context.tr(
            'No listens, liked songs or playlists were found in that '
                'file. Supported: Spotify, Last.fm, ListenBrainz, YouTube '
                'Takeout and Apple Music exports (JSON, CSV or HTML).',
            'لم يُعثر على استماعات أو أغانٍ مفضلة أو قوائم في ذلك الملف. '
                'المدعوم: تصديرات Spotify وLast.fm وListenBrainz وYouTube '
                'وApple Music بصيغ JSON وCSV وHTML.',
          ),
        );
        return;
      }
      if (await _confirmServiceImport(plan) != true || !mounted) return;
      if (await _offerPreImportBackup() != true) {
        if (mounted) {
          context.notice(
            context.tr(
              'Import cancelled: pre-import backup not saved.',
              'أُلغي الاستيراد: لم تُحفظ النسخة السابقة للاستيراد.',
            ),
          );
        }
        return;
      }
      if (!mounted) return;
      final (en, ar) = await _applyServiceImport(plan);
      if (!mounted) return;
      await _showImportReport(en, ar);
    } catch (_) {
      if (mounted) {
        context.notice(
          context.tr('Import from service failed', 'فشل الاستيراد من الخدمة'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(),
      Text(c.tr('Local backup', 'نسخة محلية'), style: c.type.titleLarge),
      const SizedBox(height: 6),
      Text(
        c.tr(
          'Playlists, cached lyrics, bookmarks, listening history, smart '
              'playlists and profile settings in one file. Nothing leaves '
              'this device.',
          'القوائم والكلمات المحفوظة والإشارات وسجل الاستماع والقوائم '
              'الذكية وإعدادات الملف في ملف واحد. لا شيء يغادر هذا الجهاز.',
        ),
        style: c.type.bodySmall,
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _backupPassword,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: c.tr(
            'Backup password (optional)',
            'كلمة مرور النسخة (اختياري)',
          ),
          helperText: c.tr(
            'Leave empty for a plain, unencrypted backup.',
            'اتركه فارغاً لنسخة عادية غير مشفرة.',
          ),
        ),
      ),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.file_upload_outlined),
            label: Text(c.tr('Export local backup', 'تصدير نسخة محلية')),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _import,
            icon: const Icon(Icons.file_download_outlined),
            label: Text(c.tr('Import local backup', 'استيراد نسخة محلية')),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _importFromService,
            icon: const Icon(Icons.playlist_add),
            label: Text(c.tr('Import from service', 'استيراد من خدمة')),
          ),
        ],
      ),
      if (_busy) const LinearProgressIndicator(),
    ],
  );
}

class _Backup extends ConsumerStatefulWidget {
  const _Backup();
  @override
  ConsumerState<_Backup> createState() => _BackupState();
}

class _BackupState extends ConsumerState<_Backup> {
  final email = TextEditingController(), password = TextEditingController();
  bool busy = false;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      if (mounted) {
        password.clear();
        context.notice(context.tr('Done', 'تم'));
      }
    } catch (_) {
      if (mounted) {
        context.notice(
          context.tr(
            'Check your account and connection, then retry.',
            'تحقق من الحساب والاتصال ثم أعد المحاولة.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => ref
      .watch(cloud)
      .when(
        loading: () => const LinearProgressIndicator(),
        error: (e, _) =>
            Message(c.error(e), retry: () => ref.invalidate(cloud)),
        data: (service) => Column(
          children: [
            const Divider(),
            Text(
              c.tr('Online playlist backup', 'نسخ قوائم الإنترنت'),
              style: c.type.titleLarge,
            ),
            if (busy)
              const LinearProgressIndicator()
            else if (service.account == null) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => run(service.enterGoogle),
                  icon: const Icon(Icons.account_circle_outlined),
                  label: Text(
                    c.tr('Continue with Google', 'المتابعة مع Google'),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: email,
                decoration: InputDecoration(
                  labelText: c.tr('Email', 'البريد الإلكتروني'),
                ),
              ),
              TextField(
                controller: password,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: c.tr('Password', 'كلمة المرور'),
                ),
              ),
              Wrap(
                children: [
                  for (final register in [false, true])
                    TextButton(
                      onPressed: () => run(
                        () => service.enter(
                          email.text.trim(),
                          password.text,
                          register,
                        ),
                      ),
                      child: Text(
                        register
                            ? c.tr('Create account', 'حساب جديد')
                            : c.tr('Sign in', 'دخول'),
                      ),
                    ),
                ],
              ),
            ] else ...[
              Text(service.account!),
              Text(
                c.tr(
                  'Only playlist names and online recordings are backed up. Restoring merges with this device.',
                  'نحفظ أسماء القوائم وتسجيلات الإنترنت فقط. تتم الاستعادة بالدمج مع الجهاز.',
                ),
              ),
              Wrap(
                children: [
                  for (final upload in [true, false])
                    TextButton(
                      onPressed: () =>
                          run(() => ref.read(cloudAction).sync(upload)),
                      child: Text(
                        upload
                            ? c.tr('Replace backup', 'استبدال النسخة')
                            : c.tr('Restore', 'استعادة'),
                      ),
                    ),
                  TextButton(
                    onPressed: () => run(service.leave),
                    child: Text(c.tr('Sign out', 'خروج')),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
}

/// EN/AR pending-listen count for the Integrations section.
/// Pure helper (negative counts clamp to 0) so it is unit-testable.
(String, String) pendingScrobblesText(int count) {
  final n = count < 0 ? 0 : count;
  return (
    n == 1 ? '1 listen pending submission' : '$n listens pending submission',
    n == 1 ? 'استماع واحد بانتظار الإرسال' : '$n استماعاً بانتظار الإرسال',
  );
}

/// Whether a ListenBrainz `validate-token` payload reports a valid token.
bool listenBrainzTokenValid(Object? data) =>
    data is Map && data['valid'] == true;

/// Calls `GET /1/validate-token` with [token] on [client]; true only when
/// the API reports the token as valid in its JSON payload. Never throws:
/// transport errors and non-2xx replies read the `valid` flag when the
/// error body carries one, and otherwise return false.
Future<bool> validateListenBrainzToken(Dio client, String token) async {
  final trimmed = token.trim();
  if (trimmed.isEmpty) return false;
  try {
    final response = await client.get(
      'https://api.listenbrainz.org/1/validate-token',
      options: Options(headers: {'Authorization': 'Token $trimmed'}),
    );
    final code = response.statusCode;
    if (code != null && (code < 200 || code >= 300)) return false;
    return listenBrainzTokenValid(response.data);
  } on DioException catch (e) {
    return listenBrainzTokenValid(e.response?.data);
  } catch (_) {
    return false;
  }
}

/// Integrations section (scrobbling): ListenBrainz toggle/token/test/
/// flush plus the personal-server (Subsonic) toggle. Anchored for settings
/// search under [SettingsSections.idIntegrations].
class _IntegrationsSection extends ConsumerStatefulWidget {
  const _IntegrationsSection();
  @override
  ConsumerState<_IntegrationsSection> createState() =>
      _IntegrationsSectionState();
}

class _IntegrationsSectionState extends ConsumerState<_IntegrationsSection> {
  final _token = TextEditingController();
  bool _lbEnabled = false;
  bool _subsonicEnabled = false;
  bool _busy = false;
  int _pending = 0;
  Scrobbler? _scrobbler;

  Scrobbler get _scrobblerInstance => _scrobbler ??= Scrobbler(
    prefs: ref.read(preferences),
    http: ref.read(http),
  );

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  void _refreshPending() {
    _pending = ScrobbleQueue(ref.read(preferences)).length;
  }

  Future<void> _load() async {
    try {
      final scrobbler = _scrobblerInstance;
      final token = await scrobbler.readToken();
      if (!mounted) return;
      setState(() {
        _lbEnabled = scrobbler.lbEnabled;
        _subsonicEnabled = scrobbler.subsonicEnabled;
        _refreshPending();
        if (token != null && token.isNotEmpty) _token.text = token;
      });
    } catch (e) {
      if (mounted) context.notice(context.error(e));
    }
  }

  Future<void> _setLbEnabled(bool enabled) async {
    setState(() => _lbEnabled = enabled);
    try {
      await _scrobblerInstance.setLbEnabled(enabled);
      if (!mounted) return;
      setState(() {
        _lbEnabled = _scrobblerInstance.lbEnabled;
        _refreshPending();
      });
    } catch (e) {
      if (mounted) {
        setState(() => _lbEnabled = _scrobblerInstance.lbEnabled);
        context.notice(context.error(e));
      }
    }
  }

  Future<void> _setSubsonicEnabled(bool enabled) async {
    setState(() => _subsonicEnabled = enabled);
    try {
      await _scrobblerInstance.setSubsonicEnabled(enabled);
      if (!mounted) return;
      setState(() => _subsonicEnabled = _scrobblerInstance.subsonicEnabled);
    } catch (e) {
      if (mounted) {
        setState(() => _subsonicEnabled = _scrobblerInstance.subsonicEnabled);
        context.notice(context.error(e));
      }
    }
  }

  Future<void> _saveToken() async {
    setState(() => _busy = true);
    try {
      await _scrobblerInstance.writeToken(_token.text.trim());
      if (!mounted) return;
      context.notice(
        context.tr('ListenBrainz token saved', 'حُفظ رمز ListenBrainz'),
      );
    } catch (e) {
      if (mounted) context.notice(context.error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testToken() async {
    final typed = _token.text.trim();
    String token = typed;
    if (token.isEmpty) {
      try {
        token = (await _scrobblerInstance.readToken() ?? '').trim();
      } catch (e) {
        if (mounted) context.notice(context.error(e));
        return;
      }
    }
    if (!mounted) return;
    if (token.isEmpty) {
      context.notice(
        context.tr(
          'Enter a ListenBrainz token first',
          'أدخل رمز ListenBrainz أولاً',
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final ok = await validateListenBrainzToken(ref.read(http), token);
      if (!mounted) return;
      context.notice(
        ok
            ? context.tr('ListenBrainz token is valid', 'رمز ListenBrainz صالح')
            : context.tr(
                'ListenBrainz token is invalid',
                'رمز ListenBrainz غير صالح',
              ),
      );
    } catch (e) {
      if (mounted) context.notice(context.error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitNow() async {
    setState(() => _busy = true);
    try {
      final submitted = await _scrobblerInstance.flush();
      if (!mounted) return;
      setState(_refreshPending);
      context.notice(
        context.tr(
          submitted == 1
              ? 'Submitted 1 listen'
              : 'Submitted $submitted listens',
          submitted == 1
              ? 'تم إرسال استماع واحد'
              : 'تم إرسال $submitted استماعاً',
        ),
      );
    } catch (e) {
      if (mounted) context.notice(context.error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    final (pendingEn, pendingAr) = pendingScrobblesText(_pending);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        Text(c.tr('Integrations', 'التكاملات'), style: c.type.titleLarge),
        const SizedBox(height: 6),
        Text(
          c.tr(
            'Scrobbling reports your finished listens to the services you '
                'choose. Nothing is sent unless you turn a service on here.',
            'تسجيل الاستماع يرسل استماعاتك المنتهية إلى الخدمات التي '
                'تختارها. لا يُرسل شيء ما لم تشغّل خدمة هنا.',
          ),
          style: c.type.bodySmall,
        ),
        const SizedBox(height: 10),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            c.tr('ListenBrainz scrobbling', 'تسجيل الاستماع في ListenBrainz'),
          ),
          subtitle: Text(
            c.tr(
              'Queue finished listens and send them to ListenBrainz. '
                  'The token stays in secure storage on this device.',
              'ضع الاستماعات المنتهية في قائمة وأرسلها إلى ListenBrainz. '
                  'يبقى الرمز في التخزين الآمن على هذا الجهاز.',
            ),
          ),
          value: _lbEnabled,
          onChanged: _busy ? null : _setLbEnabled,
        ),
        TextField(
          controller: _token,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: c.tr('ListenBrainz token', 'رمز ListenBrainz'),
            helperText: c.tr(
              'Leave empty and save to remove the saved token.',
              'اتركه فارغاً واحفظ لإزالة الرمز المحفوظ.',
            ),
          ),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: _busy ? null : _saveToken,
              child: Text(c.tr('Save token', 'حفظ الرمز')),
            ),
            TextButton(
              onPressed: _busy ? null : _testToken,
              child: Text(c.tr('Test connection', 'اختبار الاتصال')),
            ),
          ],
        ),
        Text(c.tr(pendingEn, pendingAr), style: c.type.bodyMedium),
        Wrap(
          children: [
            TextButton(
              onPressed: _busy ? null : _submitNow,
              child: Text(c.tr('Submit now', 'أرسل الآن')),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            c.tr('Subsonic scrobbling', 'تسجيل الاستماع في Subsonic'),
          ),
          subtitle: Text(
            c.tr(
              'Report finished listens to your personal server, using '
                  'your personal server configuration above.',
              'أبلغ عن الاستماعات المنتهية إلى خادمك الشخصي، باستخدام '
                  'إعدادات خادمك الشخصي أعلاه.',
            ),
          ),
          value: _subsonicEnabled,
          onChanged: _busy ? null : _setSubsonicEnabled,
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
