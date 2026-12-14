/// Jellyfin connection section for the (forthcoming) Settings
/// screen — self-contained so it can be mounted before that screen
/// exists. Mirrors the old `_ServerBox` pattern from
/// `archive-pre-scrap:lib/ui/settings.dart`.
///
/// ## Mount point (for the settings-screen agent)
///
/// Drop `const JellyfinSection()` into the settings list — e.g.
/// after the personal-server (Subsonic) section, separated by the
/// screen's usual spacing:
/// ```dart
/// const SizedBox(height: 28),
/// const JellyfinSection(),
/// ```
/// No provider overrides are required: the widget reads the locale
/// from `settingsProvider`, authenticates through its own [Dio]
/// (or the injected [http] seam), and persists via [JellyfinStore]
/// (or the injected [store] seam). The catalog's `loadJellyfin`
/// loader reads the same store keys on every browse, so no cache
/// invalidation is needed after Connect/Disconnect.
library;

import 'package:dio/dio.dart';

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../data/jellyfin.dart';

/// EN/AR pair picker. The app has no l10n catalog; screens pick
/// strings by the settings locale (see `home_screen.dart`).
String tr2(Locale? locale, String en, String ar) =>
    locale?.languageCode == 'ar' ? ar : en;

/// Normalizes a user-entered Jellyfin address: trims whitespace,
/// prepends `https://` when no scheme is present (a
/// protocol-relative `//host` becomes `https://host`), and drops
/// trailing slashes. Empty input stays empty.
String normalizeJellyfinUrl(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return '';
  final lower = value.toLowerCase();
  if (lower.startsWith('//')) {
    value = 'https:$value';
  } else if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    value = 'https://$value';
  }
  return value.replaceFirst(RegExp(r'/+$'), '');
}

/// Fixed mask for a stored access token: neither the token nor its
/// length reaches the UI.
String maskJellyfinToken(String token) => token.isEmpty ? '' : '••••••••';

/// Honest one-line message for a [Failure] (EN/AR).
String jellyfinFailureText(Failure failure, {required bool arabic}) =>
    switch (failure) {
      Failure.offline =>
        arabic
            ? 'تعذّر الاتصال بالخادم. تحقق من الاتصال والعنوان.'
            : 'Could not reach the server. Check the connection and address.',
      Failure.timeout =>
        arabic ? 'انتهت مهلة الاتصال بالخادم.' : 'The server timed out.',
      Failure.access =>
        arabic
            ? 'رفض الخادم بيانات الدخول هذه.'
            : 'The server rejected these credentials.',
      Failure.missing =>
        arabic
            ? 'لم يوجد هذا الخادم (404). تحقق من العنوان.'
            : 'No server answered there (404). Check the address.',
      Failure.limit =>
        arabic
            ? 'تم تجاوز حد الطلبات. حاول لاحقاً.'
            : 'Rate limited. Try again later.',
      Failure.server =>
        arabic ? 'أخطأ الخادم في استجابته.' : 'The server returned an error.',
      Failure.format =>
        arabic
            ? 'رد غير متوقع من الخادم.'
            : 'Unexpected response from the server.',
      Failure.playback || Failure.storage =>
        arabic ? 'حدث خطأ محلي.' : 'Something went wrong locally.',
    };

/// URL / username / password form + saved-state display for a
/// Jellyfin server. Connect authenticates (which doubles as the
/// connection test), stores the returned token in secure storage,
/// and clears the password field; Disconnect clears the store.
class JellyfinSection extends ConsumerStatefulWidget {
  const JellyfinSection({super.key, this.store, this.http});

  /// Storage seam for tests; production uses a plain
  /// [JellyfinStore] (secure storage).
  final JellyfinStore? store;

  /// Transport seam for tests; production creates (and closes) its
  /// own [Dio] for the sign-in request.
  final Dio? http;

  @override
  ConsumerState<JellyfinSection> createState() => _JellyfinSectionState();
}

class _JellyfinSectionState extends ConsumerState<JellyfinSection> {
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();

  late final JellyfinStore _store = widget.store ?? JellyfinStore();
  Dio? _ownHttp;
  JellyfinConfig? _saved;
  bool _busy = false;

  Dio get _http => widget.http ?? (_ownHttp ??= Dio());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    JellyfinConfig? config;
    try {
      config = await _store.read();
    } catch (_) {
      return; // Secure storage unavailable (e.g. bare widget test).
    }
    if (!mounted) return;
    setState(() {
      _saved = config;
      if (config != null && config.serverUrl.isNotEmpty) {
        _url.text = config.serverUrl;
      }
      if (config != null && config.userName.isNotEmpty) {
        _user.text = config.userName;
      }
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    _ownHttp?.close(force: true);
    super.dispose();
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _connect() async {
    final locale = ref.read(settingsProvider).value?.locale;
    final arabic = locale?.languageCode == 'ar';
    final url = normalizeJellyfinUrl(_url.text);
    if (url.isEmpty) {
      _notice(
        tr2(
          locale,
          'Enter your Jellyfin server address, e.g. https://192.168.1.10:8096',
          'أدخل عنوان خادم Jellyfin، مثل https://192.168.1.10:8096',
        ),
      );
      return;
    }
    final username = _user.text.trim();
    if (username.isEmpty) {
      _notice(
        tr2(locale, 'Enter your Jellyfin username', 'أدخل اسم مستخدم Jellyfin'),
      );
      return;
    }
    if (_pass.text.isEmpty) {
      _notice(
        tr2(locale, 'Enter your Jellyfin password', 'أدخل كلمة مرور Jellyfin'),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final authed = await JellyfinClient(
        _http,
        JellyfinConfig(serverUrl: url),
      ).authenticate(username, _pass.text);
      await _store.put(authed);
      if (!mounted) return;
      setState(() {
        _saved = authed;
        _url.text = authed.serverUrl;
        _pass.clear();
      });
      final name = authed.userName.isNotEmpty ? authed.userName : authed.userId;
      _notice(
        name.isEmpty
            ? tr2(locale, 'Connected to Jellyfin', 'تم الاتصال بـ Jellyfin')
            : tr2(
                locale,
                'Connected to Jellyfin as $name',
                'تم الاتصال بـ Jellyfin كمستخدم $name',
              ),
      );
    } catch (e) {
      _notice(jellyfinFailureText(problem(e), arabic: arabic));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final locale = ref.read(settingsProvider).value?.locale;
    setState(() => _busy = true);
    try {
      await _store.clear();
      if (!mounted) return;
      setState(() {
        _saved = null;
        _pass.clear();
      });
      _notice(
        tr2(locale, 'Disconnected from Jellyfin', 'تم قطع الاتصال بـ Jellyfin'),
      );
    } catch (_) {
      _notice(
        tr2(locale, 'Secure storage is unavailable', 'التخزين الآمن غير متاح'),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locale =
        ref.watch(settingsProvider).value?.locale ?? const Locale('en');
    String t(String en, String ar) => tr2(locale, en, ar);

    final saved = _saved;
    final connected = saved != null && saved.isConfigured;
    final who = saved == null
        ? ''
        : (saved.userName.isNotEmpty ? saved.userName : saved.userId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t('Jellyfin server', 'خادم Jellyfin'),
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          t(
            'Browse and play your Jellyfin music library. Your password '
                'is only used to sign in; the access token stays in '
                'secure storage on this device.',
            'تصفح وشغّل مكتبة الموسيقى في Jellyfin. تُستخدم كلمة المرور '
                'لتسجيل الدخول فقط، ويُحفظ رمز الوصول بأمان على هذا الجهاز.',
          ),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Text(
          connected
              ? t(
                  'Connected to ${saved.serverUrl} as $who '
                      '(token ${maskJellyfinToken(saved.accessToken)})',
                  'متصل بـ ${saved.serverUrl} كمستخدم $who '
                      '(الرمز ${maskJellyfinToken(saved.accessToken)})',
                )
              : t('Not connected', 'غير متصل'),
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _url,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: t('Server URL', 'عنوان الخادم'),
            hintText: 'https://192.168.1.10:8096',
            helperText: t(
              'https:// is added if omitted.',
              'تُضاف https:// عند غيابها.',
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _user,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: t('Username', 'اسم المستخدم')),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _pass,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: t('Password', 'كلمة المرور')),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: _busy ? null : _connect,
              child: Text(t('Connect', 'اتصال')),
            ),
            if (connected)
              TextButton(
                onPressed: _busy ? null : _disconnect,
                child: Text(t('Disconnect', 'قطع الاتصال')),
              ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
