import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../data/studio.dart';
import '../data/cloud.dart';
import 'style.dart';

class PreferencesView extends ConsumerWidget {
  const PreferencesView({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = ref.watch(settings);
    final change = ref.read(settings.notifier);
    return Scaffold(
      appBar: AppBar(title: Text(c.tr('Settings', 'الإعدادات'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(p.name, style: c.type.headlineMedium),
          const SizedBox(height: 24),
          Text(c.tr('Appearance', 'المظهر'), style: c.type.titleLarge),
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
            value: p.black,
            onChanged: (v) => change.update(black: v),
          ),
          Text(c.tr('Language', 'اللغة'), style: c.type.titleLarge),
          Wrap(
            spacing: 10,
            children: [
              for (final code in ['en', 'ar'])
                ChoiceChip(
                  selected: Localizations.localeOf(c).languageCode == code,
                  onSelected: (_) => change.update(language: code),
                  label: Text(code == 'en' ? 'English' : 'العربية'),
                ),
            ],
          ),
          const Divider(height: 38),
          const _NimKey(),
          if (Cloud.enabled) const _Backup(),
          const Divider(height: 36),
          ListTile(
            title: Text(c.tr('Licences', 'التراخيص')),
            leading: Image.asset('assets/plates/lyre.png', width: 44),
            onTap: () => showLicensePage(
              context: c,
              applicationName: 'Sonata',
              applicationVersion: '0.1.0',
            ),
          ),
        ],
      ),
    );
  }
}

class _NimKey extends ConsumerStatefulWidget {
  const _NimKey();
  @override
  ConsumerState<_NimKey> createState() => _NimKeyState();
}

class _NimKeyState extends ConsumerState<_NimKey> {
  final _value = TextEditingController();
  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  Future<void> save(String key) async {
    try {
      await ref.read(keys).put(key);
      if (!mounted) return;
      _value.clear();
      ref.invalidate(hasKey);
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

  @override
  Widget build(BuildContext c) {
    final present = ref.watch(hasKey).value ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('NVIDIA NIM', style: c.type.titleLarge),
        const SizedBox(height: 10),
        TextField(
          controller: _value,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: present
                ? c.tr('Replace saved key', 'تغيير المفتاح')
                : 'nvapi-…',
          ),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: () {
                final key = _value.text.trim();
                if (!key.startsWith('nvapi-') || key.length < 12) {
                  c.notice(
                    c.tr(
                      'Enter a valid NVIDIA API key',
                      'أدخل مفتاح NVIDIA صالحاً',
                    ),
                  );
                  return;
                }
                save(key);
              },
              child: Text(c.tr('Save key', 'حفظ المفتاح')),
            ),
            if (present)
              TextButton(
                onPressed: () => save(''),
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
