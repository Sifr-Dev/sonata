/// OpenSubsonic personal-server connection section for Settings —
/// the counterpart of `JellyfinSection`. Connect runs `ping.view`
/// via [SubsonicClient.testConnection] and persists the config in
/// secure storage ([SubsonicStore]); the catalog's `server` feed and
/// Subsonic scrobbling read the same store through their `loadServer`
/// loaders, so no cache invalidation is needed after connecting.
library;

import 'package:dio/dio.dart';

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/providers.dart';
import '../../data/catalog/subsonic_client.dart';
import '../jellyfin_settings.dart'
    show jellyfinFailureText, normalizeJellyfinUrl, tr2;

/// URL / username / password form + saved-state display for an
/// OpenSubsonic server (Navidrome, Gonic, Airsonic-Advanced, …).
class SubsonicSection extends ConsumerStatefulWidget {
  const SubsonicSection({super.key, this.store, this.http});

  /// Storage seam for tests; production uses a plain
  /// [SubsonicStore] (secure storage).
  final SubsonicStore? store;

  /// Transport seam for tests; production creates (and closes) its
  /// own [Dio] for the connection test.
  final Dio? http;

  @override
  ConsumerState<SubsonicSection> createState() => _SubsonicSectionState();
}

class _SubsonicSectionState extends ConsumerState<SubsonicSection> {
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();

  late final SubsonicStore _store = widget.store ?? SubsonicStore();
  Dio? _ownHttp;
  ServerConfig? _saved;
  bool _busy = false;

  Dio get _http => widget.http ?? (_ownHttp ??= Dio());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    ServerConfig? config;
    try {
      config = await _store.read();
    } catch (_) {
      return; // Secure storage unavailable (e.g. bare widget test).
    }
    if (!mounted) return;
    setState(() {
      _saved = config;
      if (config != null) {
        _url.text = config.serverUrl;
        _user.text = config.user;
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
          'Enter your Subsonic server address, e.g. https://music.example.com',
          'أدخل عنوان خادم Subsonic، مثل https://music.example.com',
        ),
      );
      return;
    }
    final user = _user.text.trim();
    if (user.isEmpty) {
      _notice(
        tr2(locale, 'Enter your Subsonic username', 'أدخل اسم مستخدم Subsonic'),
      );
      return;
    }
    if (_pass.text.isEmpty) {
      _notice(
        tr2(locale, 'Enter your Subsonic password', 'أدخل كلمة مرور Subsonic'),
      );
      return;
    }
    final config = (serverUrl: url, user: user, password: _pass.text);
    setState(() => _busy = true);
    try {
      final ok = await SubsonicClient(_http).testConnection(config);
      if (!ok) {
        _notice(jellyfinFailureText(Failure.access, arabic: arabic));
        return;
      }
      await _store.put(config);
      if (!mounted) return;
      setState(() {
        _saved = config;
        _url.text = url;
        _pass.clear();
      });
      _notice(
        tr2(
          locale,
          'Connected to Subsonic server as $user',
          'تم الاتصال بخادم Subsonic كمستخدم $user',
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
        tr2(
          locale,
          'Disconnected from Subsonic server',
          'تم قطع الاتصال بخادم Subsonic',
        ),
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
    final connected = saved != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t(
            'Browse and scrobble from your own OpenSubsonic server '
                '(Navidrome, Gonic, …). Credentials stay in secure storage.',
            'تصفح وسجّل التشغيلات من خادم OpenSubsonic الخاص بك '
                '(Navidrome وGonic وغيرهما). تُحفظ بيانات الدخول في التخزين الآمن.',
          ),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _url,
          enabled: !_busy,
          decoration: InputDecoration(
            labelText: t('Server address', 'عنوان الخادم'),
            hintText: 'https://music.example.com',
            prefixIcon: const Icon(Icons.link_rounded),
          ),
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _user,
          enabled: !_busy,
          decoration: InputDecoration(
            labelText: t('Username', 'اسم المستخدم'),
            prefixIcon: const Icon(Icons.person_outline_rounded),
          ),
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pass,
          enabled: !_busy,
          obscureText: true,
          decoration: InputDecoration(
            labelText: t('Password', 'كلمة المرور'),
            prefixIcon: const Icon(Icons.lock_outline_rounded),
          ),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _connect(),
        ),
        const SizedBox(height: 12),
        if (connected)
          Text(
            t(
              'Connected to ${saved.serverUrl} as ${saved.user}',
              'متصل بـ ${saved.serverUrl} كمستخدم ${saved.user}',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _connect,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login_rounded),
              label: Text(t('Connect', 'اتصال')),
            ),
            if (connected) ...[
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _disconnect,
                icon: const Icon(Icons.logout_rounded),
                label: Text(t('Disconnect', 'قطع الاتصال')),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
