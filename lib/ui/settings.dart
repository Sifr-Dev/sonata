import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../data/studio.dart';
import '../data/cloud.dart';
import '../data/server.dart';
import 'sonata_profile.dart';
import 'style.dart';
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
                const Divider(height: 38),
                KeyedSubtree(
                  key: _anchors[SettingsSections.idAi],
                  child: const _AiProvider(),
                ),
                if (Cloud.enabled)
                  KeyedSubtree(
                    key: _anchors[SettingsSections.idBackup],
                    child: const _Backup(),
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
