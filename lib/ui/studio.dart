import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/studio.dart';
import '../state.dart';
import 'music.dart';
import 'style.dart';

class Studio extends ConsumerStatefulWidget {
  const Studio({super.key});
  @override
  ConsumerState<Studio> createState() => _StudioState();
}

class _StudioState extends ConsumerState<Studio> {
  final _prompt = TextEditingController();
  bool online = false;
  String submitted = '';
  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  void _mix() {
    if (_prompt.text.trim().isEmpty) return;
    setState(() => submitted = _prompt.text.trim());
    ref.invalidate(arrangement((text: submitted, online: online)));
  }

  @override
  Widget build(BuildContext c) {
    final ai = ref.watch(aiReady).value ?? true;
    final mix = arrangement((text: submitted, online: online));
    return Scaffold(
      appBar: AppBar(
        title: Text(c.tr('Studio', 'الاستوديو')),
        actions: [
          IconButton(
            onPressed: () => c.push('/settings'),
            icon: const Icon(Icons.tune),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(overture, height: 135, fit: BoxFit.cover),
                ),
                const SizedBox(height: 20),
                Text(
                  ai
                      ? c.tr('AI conductor', 'المايسترو الذكي')
                      : c.tr('Compose a mix', 'أنشئ مزيجاً'),
                  style: c.type.headlineMedium,
                ),
                const SizedBox(height: 10),
                Text(
                  ai
                      ? c.tr(
                          'Only your prompt leaves this phone. Track matching happens locally, so every result can really play.',
                          'يغادر طلبك الهاتف فقط. يجري اختيار المقطوعات محلياً لتعمل النتائج كلها.',
                        )
                      : c.tr(
                          'Enter an artist, title or genre. Add an AI provider in Settings for mood and duration requests.',
                          'أدخل فناناً أو عنواناً أو نوعاً. أضف موفر ذكاء اصطناعي في الإعدادات لطلبات المزاج والمدة.',
                        ),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _prompt,
                  minLines: 1,
                  maxLines: 3,
                  maxLength: 400,
                  decoration: InputDecoration(
                    hintText: ai
                        ? c.tr(
                            '45 minutes of quiet piano…',
                            '٤٥ دقيقة من البيانو الهادئ…',
                          )
                        : 'Chopin',
                  ),
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _mix(),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    c.tr('Include online results', 'تضمين نتائج الإنترنت'),
                  ),
                  value: online,
                  onChanged: (v) => setState(() {
                    online = v;
                    submitted = '';
                  }),
                ),
                FilledButton(
                  onPressed: _mix,
                  child: Text(c.tr('Arrange', 'تنسيق')),
                ),
                const SizedBox(height: 14),
              ],
            ),
          ),
          if (submitted.isNotEmpty)
            ref
                .watch(mix)
                .when(
                  loading: () => const LinearProgressIndicator(),
                  error: (e, _) => Message(c.error(e), retry: _mix),
                  data: (items) => items.isEmpty
                      ? Message(
                          c.tr(
                            'No matches. Try another artist or include online results.',
                            'لا نتائج. جرّب فناناً آخر أو فعّل نتائج الإنترنت.',
                          ),
                        )
                      : Column(
                          children: [
                            Wrap(
                              children: [
                                TextButton.icon(
                                  onPressed: () =>
                                      ref.read(conductor).start(items, 0),
                                  icon: const Icon(Icons.play_arrow),
                                  label: Text(c.tr('Play mix', 'تشغيل')),
                                ),
                                TextButton.icon(
                                  onPressed: () => pickPlaylist(c, ref, items),
                                  icon: const Icon(Icons.playlist_add),
                                  label: Text(c.tr('Save mix', 'حفظ')),
                                ),
                              ],
                            ),
                            for (final (i, _) in items.indexed) Song(items, i),
                          ],
                        ),
                ),
        ],
      ),
    );
  }
}
