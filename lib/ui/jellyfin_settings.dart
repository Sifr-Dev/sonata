import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/jellyfin.dart';
import '../state.dart';
import 'style.dart';

/// Normalizes a user-entered Jellyfin server address: trims whitespace,
/// prepends `https://` when no scheme is present (a protocol-relative
/// `//host` becomes `https://host`), and drops trailing slashes (the
/// [JellyfinConfig] constructor would do the last part anyway). An empty
/// (or whitespace-only) input stays empty so callers can show guidance.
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

/// Fixed-mask stand-in for a stored access token: the token itself (and
/// even its length) never reaches the UI.
String maskJellyfinToken(String token) => token.isEmpty ? '' : '••••••••';

/// Jellyfin connection section for the Settings screen.
///
/// Fields for server URL / username / password; Connect authenticates
/// against the server (which doubles as the test-connection step),
/// stores the returned config in secure storage via [JellyfinStore],
/// and shows the saved connection state. Disconnect clears the store.
/// Mirrors `_ServerBox` in `settings.dart` (same `http` provider, same
/// notice/error idioms); the password is never persisted — only the
/// access token returned by the server is.
class JellyfinSection extends ConsumerStatefulWidget {
  const JellyfinSection({super.key, this.store});

  /// Storage seam for tests; production uses a plain [JellyfinStore]
  /// (secure storage), exactly like the catalog loader in `state.dart`.
  final JellyfinStore? store;

  @override
  ConsumerState<JellyfinSection> createState() => _JellyfinSectionState();
}

class _JellyfinSectionState extends ConsumerState<JellyfinSection> {
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  late final JellyfinStore _store = widget.store ?? JellyfinStore();
  JellyfinConfig? _saved;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final config = await _store.read();
    if (!mounted) return;
    setState(() {
      _saved = config;
      if (config.serverUrl.isNotEmpty) _url.text = config.serverUrl;
      if ((config.userName ?? '').isNotEmpty) _user.text = config.userName!;
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final url = normalizeJellyfinUrl(_url.text);
    if (url.isEmpty) {
      context.notice(
        context.tr(
          'Enter your Jellyfin server address, '
              'e.g. https://192.168.1.10:8096',
          'أدخل عنوان خادم Jellyfin، '
              'مثل https://192.168.1.10:8096',
        ),
      );
      return;
    }
    final username = _user.text.trim();
    if (username.isEmpty) {
      context.notice(
        context.tr('Enter your Jellyfin username', 'أدخل اسم مستخدم Jellyfin'),
      );
      return;
    }
    if (_pass.text.isEmpty) {
      context.notice(
        context.tr('Enter your Jellyfin password', 'أدخل كلمة مرور Jellyfin'),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final authed = await JellyfinClient(
        ref.read(http),
        JellyfinConfig(serverUrl: url),
      ).authenticate(username, _pass.text);
      await _store.put(authed);
      ref.invalidate(catalog);
      if (!mounted) return;
      setState(() {
        _saved = authed;
        _url.text = authed.serverUrl;
        _pass.clear();
      });
      final name = (authed.userName ?? '').isNotEmpty
          ? authed.userName!
          : authed.userId;
      context.notice(
        name.isEmpty
            ? context.tr('Connected to Jellyfin', 'تم الاتصال بـ Jellyfin')
            : context.tr(
                'Connected to Jellyfin as $name',
                'تم الاتصال بـ Jellyfin كمستخدم $name',
              ),
      );
    } catch (e) {
      if (mounted) context.notice(context.error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    try {
      await _store.clear();
      ref.invalidate(catalog);
      if (!mounted) return;
      setState(() {
        _saved = null;
        _pass.clear();
      });
      context.notice(
        context.tr('Disconnected from Jellyfin', 'تم قطع الاتصال بـ Jellyfin'),
      );
    } catch (_) {
      if (mounted) {
        context.notice(
          context.tr('Secure storage is unavailable', 'التخزين الآمن غير متاح'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    final saved = _saved;
    final connected = saved != null && saved.isConfigured;
    final who = (saved?.userName ?? '').isNotEmpty
        ? saved!.userName!
        : (saved?.userId ?? '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          c.tr('Jellyfin server', 'خادم Jellyfin'),
          style: c.type.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          c.tr(
            'Browse and play your Jellyfin music library. '
                'Your password is only used to sign in; the access token '
                'stays in secure storage on this device.',
            'تصفح وشغّل مكتبة الموسيقى في Jellyfin. '
                'تُستخدم كلمة المرور لتسجيل الدخول فقط، '
                'ويُحفظ رمز الوصول بأمان على هذا الجهاز.',
          ),
          style: c.type.bodySmall,
        ),
        const SizedBox(height: 12),
        Text(
          connected
              ? c.tr(
                  'Connected to ${saved.serverUrl} as $who '
                      '(token ${maskJellyfinToken(saved.accessToken)})',
                  'متصل بـ ${saved.serverUrl} كمستخدم $who '
                      '(الرمز ${maskJellyfinToken(saved.accessToken)})',
                )
              : c.tr('Not connected', 'غير متصل'),
          style: c.type.bodyMedium,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _url,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: c.tr('Server URL', 'عنوان الخادم'),
            hintText: 'https://192.168.1.10:8096',
            helperText: c.tr(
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
              onPressed: _busy ? null : _connect,
              child: Text(c.tr('Connect', 'اتصال')),
            ),
            if (connected)
              TextButton(
                onPressed: _busy ? null : _disconnect,
                child: Text(c.tr('Disconnect', 'قطع الاتصال')),
              ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
