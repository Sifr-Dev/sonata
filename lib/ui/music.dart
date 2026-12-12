import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../domain/track.dart';
import '../data/library.dart';
import 'style.dart';

class Cover extends ConsumerWidget {
  const Cover(this.track, {super.key, this.size = 54, this.radius = 6});
  final Track track;
  final double size, radius;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final width = (size * MediaQuery.devicePixelRatioOf(c))
        .clamp(96, 1000)
        .toInt();
    final fallback = Image.asset(
      [nocturne, pastoral, overture][track.id.hashCode % 3],
      fit: BoxFit.cover,
      cacheWidth: width,
    );
    Widget image = fallback;
    if (track.source == Source.device) {
      final bytes = ref.watch(artwork(track.id)).value;
      if (bytes != null) {
        image = Image.memory(
          bytes,
          fit: BoxFit.cover,
          cacheWidth: width,
          errorBuilder: (_, _, _) => fallback,
        );
      }
    } else if (track.art.startsWith('https://')) {
      image = Image.network(
        track.art,
        fit: BoxFit.cover,
        cacheWidth: width,
        errorBuilder: (_, _, _) => fallback,
        frameBuilder: (_, child, frame, _) => frame == null ? fallback : child,
      );
    }
    return SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: image,
      ),
    );
  }
}

class Like extends ConsumerWidget {
  const Like(this.track, {super.key});
  final Track track;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final saved = ref.watch(
      shelves.select(
        (s) => s.value?[Library.likes]?.any((t) => t.id == track.id) ?? false,
      ),
    );
    return IconButton(
      tooltip: saved ? c.tr('Unlike', 'إلغاء الإعجاب') : c.tr('Like', 'إعجاب'),
      onPressed: () => ref.read(shelves.notifier).toggle(Library.likes, track),
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: Icon(
          saved ? Icons.favorite : Icons.favorite_outline,
          key: ValueKey(saved),
          color: saved ? c.colors.primary : null,
        ),
      ),
    );
  }
}

class Song extends ConsumerWidget {
  const Song(this.items, this.index, {super.key, this.trailing, this.onTap});
  final List<Track> items;
  final int index;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final t = items[index];
    final playing = ref.watch(
      playback.select((_) => ref.read(conductor).current?.id == t.id),
    );
    return ListTile(
      contentPadding: const EdgeInsetsDirectional.only(start: 20, end: 8),
      leading: Cover(t, size: 49),
      selected: playing,
      title: Text(
        t.title,
        style: c.type.titleMedium?.copyWith(
          color: playing ? c.colors.primary : null,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          t.artist,
          if (t.live)
            c.tr('Live', 'مباشر')
          else if (t.ms > 0)
            clock(Duration(milliseconds: t.ms)),
        ].join('   ·   '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing:
          trailing ??
          IconButton(
            tooltip: c.tr('Track options', 'خيارات المقطع'),
            icon: const Icon(Icons.more_horiz),
            onPressed: () => options(c, ref, t),
          ),
      onLongPress: () => options(c, ref, t),
      onTap: onTap ?? () => ref.read(conductor).start(items, index),
    );
  }
}

Future<void> options(BuildContext c, WidgetRef ref, Track t) async {
  final p = ref.read(conductor);
  final choice = await showModalBottomSheet<int>(
    context: c,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (s) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Cover(t),
              title: Text(t.title),
              subtitle: Text(t.artist),
              trailing: Like(t),
            ),
            const Divider(),
            for (final (i, (icon, text)) in [
              (Icons.queue_play_next, c.tr('Play next', 'تشغيل تالياً')),
              (Icons.queue_music, c.tr('Add to queue', 'إضافة إلى الطابور')),
              (Icons.playlist_add, c.tr('Add to playlist', 'إضافة إلى قائمة')),
              (Icons.info_outline, c.tr('Recording details', 'تفاصيل التسجيل')),
            ].indexed)
              ListTile(
                leading: Icon(icon),
                title: Text(text),
                onTap: () => Navigator.pop(s, i),
              ),
          ],
        ),
      ),
    ),
  );
  if (!c.mounted || choice == null) return;
  if (choice < 2) {
    await p.enqueue(t, next: choice == 0);
    if (c.mounted) c.notice(c.tr('Queue updated', 'تم تحديث الطابور'));
    return;
  }
  if (choice == 2) return pickPlaylist(c, ref, [t]);
  if (choice == 3) c.push('/recording', extra: t);
}

Future<void> pickPlaylist(
  BuildContext c,
  WidgetRef ref,
  List<Track> items, {
  bool create = false,
}) async {
  final lists = await ref.read(shelves.future);
  if (!c.mounted) return;
  String? name = create
      ? ''
      : await showModalBottomSheet<String>(
          context: c,
          builder: (s) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text(c.tr('New playlist', 'قائمة جديدة')),
                  onTap: () => Navigator.pop(s, ''),
                ),
                for (final n in lists.keys.where((n) => n != Library.likes))
                  ListTile(title: Text(n), onTap: () => Navigator.pop(s, n)),
              ],
            ),
          ),
        );
  if (!c.mounted || name == null) return;
  if (name.isEmpty) {
    name = await showDialog<String>(
      context: c,
      builder: (_) => _PlaylistForm(lists.keys),
    );
  }
  if (!c.mounted || name == null) return;
  await ref.read(shelves.notifier).save(name, [...?lists[name], ...items]);
  if (c.mounted) c.notice(c.tr('Saved to $name', 'تم الحفظ في $name'));
}

class _PlaylistForm extends StatelessWidget {
  const _PlaylistForm(this.existing);
  final Iterable<String> existing;
  @override
  Widget build(BuildContext c) {
    final key = GlobalKey<FormState>();
    String name = '';
    return AlertDialog(
      title: Text(c.tr('New playlist', 'قائمة جديدة')),
      content: Form(
        key: key,
        child: TextFormField(
          autofocus: true,
          maxLength: 60,
          decoration: InputDecoration(
            labelText: c.tr('Playlist name', 'اسم القائمة'),
          ),
          onSaved: (s) => name = s!.trim(),
          validator: (s) {
            final value = s!.trim();
            if (value.isEmpty || value.startsWith('@')) {
              return c.tr(
                'Enter a name without a leading @',
                'أدخل اسماً لا يبدأ بعلامة @',
              );
            }
            if (existing.any((e) => e.toLowerCase() == value.toLowerCase())) {
              return c.tr('This name is taken', 'الاسم مستخدم');
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(c.tr('Cancel', 'إلغاء')),
        ),
        FilledButton(
          onPressed: () {
            if (key.currentState!.validate()) {
              key.currentState!.save();
              Navigator.pop(c, name);
            }
          },
          child: Text(c.tr('Save', 'حفظ')),
        ),
      ],
    );
  }
}

class Recording extends ConsumerWidget {
  const Recording(this.track, {super.key});
  final Track track;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final t = track;
    return Scaffold(
      appBar: AppBar(
        title: Text(c.tr('Recording', 'التسجيل')),
        actions: [Like(t)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          Center(
            child: Cover(
              t,
              size: (MediaQuery.sizeOf(c).width - 52).clamp(100, 340),
            ),
          ),
          const SizedBox(height: 20),
          Text(t.title, style: c.type.headlineMedium),
          Text(t.artist, style: c.type.titleLarge),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () {
              ref.read(conductor).start([t], 0);
              c.push('/player');
            },
            icon: const Icon(Icons.play_arrow),
            label: Text(c.tr('Play', 'تشغيل')),
          ),
          for (final entry in {
            c.tr('Album', 'الألبوم'): t.album,
            c.tr('Genre', 'النوع'): t.genre,
            c.tr('Year', 'السنة'): t.year > 0 ? '${t.year}' : '',
            c.tr('Format', 'الصيغة'): t.format,
            c.tr('Folder', 'المجلد'): t.folder,
            c.tr('Size', 'الحجم'): t.size > 0
                ? '${(t.size / 1048576).toStringAsFixed(2)} MB'
                : '',
            c.tr('Duration', 'المدة'): t.ms > 0
                ? clock(Duration(milliseconds: t.ms))
                : '',
          }.entries)
            if (entry.value.isNotEmpty)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(entry.key),
                subtitle: Text(entry.value),
              ),
        ],
      ),
    );
  }
}
