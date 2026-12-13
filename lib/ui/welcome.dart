import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import 'style.dart';

class Welcome extends ConsumerStatefulWidget {
  const Welcome({super.key});
  @override
  ConsumerState<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends ConsumerState<Welcome> {
  final _key = GlobalKey<FormState>();
  String _name = '';
  void _enter() {
    if (!_key.currentState!.validate()) return;
    _key.currentState!.save();
    ref.read(settings.notifier).update(name: _name);
  }

  @override
  Widget build(BuildContext c) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        c.tr('OPUS   •   01', 'المصنف   •   ٠١'),
                        style: c.type.labelSmall,
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => ref
                            .read(settings.notifier)
                            .update(language: c.arabic ? 'en' : 'ar'),
                        child: Text(c.tr('العربية', 'English')),
                      ),
                    ],
                  ),
                  const Divider(),
                  Center(
                    child: Image.asset(
                      'assets/plates/lyre-3d.png',
                      height: 68,
                      fit: BoxFit.contain,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Sonata',
                    textAlign: TextAlign.center,
                    style: c.type.displayLarge,
                  ),
                  const SizedBox(height: 20),
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(220),
                    ),
                    child: Image.asset(
                      nocturne,
                      fit: BoxFit.cover,
                      height: (MediaQuery.sizeOf(c).height * .25).clamp(
                        150,
                        260,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    c.tr('I.   Nocturne', '١.   ليلية'),
                    style: c.type.titleLarge?.copyWith(
                      fontStyle: FontStyle.italic,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    c.tr('Your listening room', 'غرفة الاستماع الخاصة بك'),
                    style: c.type.headlineMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    c.tr(
                      'Play music from your phone, explore independent releases, or tune in to live radio.',
                      'استمع إلى موسيقى هاتفك واكتشف الإصدارات المستقلة أو محطات الراديو المباشرة.',
                    ),
                  ),
                  const SizedBox(height: 20),
                  Form(
                    key: _key,
                    child: TextFormField(
                      maxLength: 30,
                      textCapitalization: TextCapitalization.words,
                      onSaved: (v) => _name = v!.trim(),
                      onFieldSubmitted: (_) => _enter(),
                      validator: (v) => v!.trim().isEmpty
                          ? c.tr('Enter a display name', 'أدخل اسم العرض')
                          : null,
                      decoration: InputDecoration(
                        labelText: c.tr('Display name', 'اسم العرض'),
                        counterText: '',
                        helperText: c.tr(
                          'Stored on this device',
                          'يُحفظ على هذا الجهاز',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: _enter,
                    child: Text(c.tr('Start listening', 'ابدأ الاستماع')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
