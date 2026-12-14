import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../domain/track.dart';
import '../data/library.dart';
import '../data/musicbrainz.dart';

import 'package:intl/intl.dart';

import 'style.dart';

/// Shared MusicBrainz client (device tracks, Recording screen): one
/// instance per container so its 1 req/s limiter spans lookups.
final musicBrainz = Provider<MusicBrainz>(
  (ref) => MusicBrainz(ref.watch(http)),
);

class Cover extends ConsumerWidget {
  const Cover(this.track, {super.key, this.size = 54, this.radius = 6});
  final Track track;
  final double size, radius;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final width = (size * MediaQuery.devicePixelRatioOf(c))
        .clamp(96, 1000)
        .toInt();
    final fallback = Container(
      color: Theme.of(c).colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note,
        color: Theme.of(c).colorScheme.onSurfaceVariant,
      ),
    );
    Widget image = fallback;
    if (track.source == Source.device) {
      final bytes = ref.watch(artwork((track.id, width))).value;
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
          else if (t.isPreview)
            c.tr('30s preview', 'معاينة ٣٠ ثانية')
          else if (t.ms > 0)
            clock(Duration(milliseconds: t.ms)),
        ].join('   ·   '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing:
          trailing ??
          (ref.watch(conductor).resolving &&
                  ref.read(conductor).resolvingId == t.id
              ? const SizedBox(
                  width: 38,
                  height: 38,
                  child: Padding(
                    padding: EdgeInsets.all(9),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : IconButton(
                  tooltip: c.tr('Track options', 'خيارات المقطع'),
                  icon: const Icon(Icons.more_horiz),
                  onPressed: () => options(c, ref, t),
                )),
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

class Recording extends ConsumerStatefulWidget {
  const Recording(this.track, {super.key});
  final Track track;
  @override
  ConsumerState<Recording> createState() => _RecordingState();
}

class _RecordingState extends ConsumerState<Recording> {
  late Track _track;
  late final Future<int?> _dislikes;
  bool _mbSearching = false;
  @override
  void initState() {
    super.initState();
    _track = widget.track;
    _dislikes = _track.source == Source.youtube
        ? ref
              .read(conductor)
              .streams
              .fetchDislikes(_track.id.substring('youtube:'.length))
        : Future<int?>.value(null);
  }

  Future<void> _edit() async {
    final updated = await showDialog<Track>(
      context: context,
      builder: (_) => _MetadataForm(_track),
    );
    if (updated == null || !mounted) return;
    await _persistUpdated(updated);
  }

  /// The one save path for metadata edits (form and MusicBrainz fill
  /// alike): rewrite MP3/FLAC tags when writable, persist via
  /// [Library.updateMetadata], invalidate the same providers the form
  /// always invalidated, rescan after a file write, then swap the
  /// on-screen track and notice. Keep both callers on this sequence.
  Future<void> _persistUpdated(Track updated) async {
    var writtenToFile = false;
    if (updated.format.toLowerCase().contains('mpeg') ||
        updated.format.toLowerCase().contains('flac')) {
      writtenToFile = await ref.read(device).writeTags(updated);
    }
    await ref.read(library).updateMetadata(updated);
    ref.invalidate(collection);
    ref.invalidate(shelves);
    ref.invalidate(history(0));
    if (writtenToFile) {
      unawaited(ref.read(collection.notifier).scan(prompt: false));
    }
    if (mounted) {
      setState(() => _track = updated);
      context.notice(
        writtenToFile
            ? context.tr('Recording updated', 'تم تحديث التسجيل')
            : context.tr(
                'Saved in Sonata library (file is read-only)',
                'حُفظ في مكتبة سونارا (الملف للقراءة فقط)',
              ),
      );
    }
  }

  /// MusicBrainz lookup assist: search by the current title/artist,
  /// let the user pick a candidate, preview only the missing fields it
  /// would fill, then persist through [_persistUpdated] exactly like a
  /// form edit. Nothing is overwritten (see [applyMbFillMissing]) and
  /// MBIDs are not stored in v1.
  Future<void> _lookupMusicBrainz() async {
    if (_mbSearching) return;
    setState(() => _mbSearching = true);
    try {
      final results = await ref
          .read(musicBrainz)
          .searchRecording(title: _track.title, artist: _track.artist);
      if (!mounted) return;
      setState(() => _mbSearching = false);
      if (results.isEmpty) {
        context.notice(
          context.tr(
            'No MusicBrainz matches found',
            'لم يتم العثور على نتائج في MusicBrainz',
          ),
        );
        return;
      }
      final chosen = await showDialog<MbRecording>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(c.tr('MusicBrainz matches', 'نتائج MusicBrainz')),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final r in results)
                  ListTile(
                    title: Text(
                      '${r.title} — ${r.artistDisplay}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        if (r.album != null && r.album!.isNotEmpty) r.album!,
                        if (r.year != null) '${r.year}',
                        '${r.score.round()}%',
                      ].join(' • '),
                    ),
                    trailing: Text('${r.score.round()}%'),
                    onTap: () => Navigator.pop(c, r),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(c.tr('Cancel', 'إلغاء')),
            ),
          ],
        ),
      );
      if (chosen == null || !mounted) return;

      final updated = applyMbFillMissing(_track, chosen);
      final filled = <(String, String)>[
        if (updated.title != _track.title)
          (context.tr('Title', 'العنوان'), updated.title),
        if (updated.artist != _track.artist)
          (context.tr('Artist', 'الفنان'), updated.artist),
        if (updated.album != _track.album)
          (context.tr('Album', 'الألبوم'), updated.album),
        if (updated.year != _track.year)
          (context.tr('Year', 'السنة'), '${updated.year}'),
        if (updated.number != _track.number)
          (context.tr('Track', 'المقطع'), '${updated.number}'),
        if (updated.disc != _track.disc)
          (context.tr('Disc', 'القرص'), '${updated.disc}'),
      ];
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(c.tr('Fill missing details', 'ملء التفاصيل المفقودة')),
          content: filled.isEmpty
              ? Text(
                  c.tr(
                    'No missing fields to fill',
                    'لا توجد حقول مفقودة لملئها',
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (label, value) in filled)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(label),
                        subtitle: Text(value),
                      ),
                  ],
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(
                filled.isEmpty
                    ? c.tr('Close', 'إغلاق')
                    : c.tr('Cancel', 'إلغاء'),
              ),
            ),
            if (filled.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(c.tr('Apply', 'تطبيق')),
              ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _persistUpdated(updated);
    } catch (e) {
      if (mounted) context.notice(context.error(e));
    } finally {
      if (mounted && _mbSearching) {
        setState(() => _mbSearching = false);
      }
    }
  }

  @override
  Widget build(BuildContext c) {
    final t = _track;
    final ref = this.ref;
    return Scaffold(
      appBar: AppBar(
        title: Text(c.tr('Recording', 'التسجيل')),
        actions: [
          if (t.source == Source.device)
            IconButton(
              tooltip: c.tr('Edit details', 'تعديل التفاصيل'),
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
          Like(t),
        ],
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
          if (t.source == Source.youtube) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => c.push('/watch', extra: t),
              icon: const Icon(Icons.play_circle_outline),
              label: Text(c.tr('Watch video', 'مشاهدة الفيديو')),
            ),
          ],
          if (t.source == Source.youtube)
            FutureBuilder<int?>(
              future: _dislikes,
              builder: (c, snap) {
                final count = snap.data;
                if (count == null) return const SizedBox.shrink();
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(c.tr('Dislikes', 'الاستياء')),
                  subtitle: Text(
                    NumberFormat.decimalPattern(
                      Localizations.localeOf(c).languageCode,
                    ).format(count),
                  ),
                );
              },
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
            c.tr('Composer', 'الملحن'): t.composer,
            'BPM': t.bpm > 0 ? '${t.bpm}' : '',
            c.tr('Bitrate', 'معدل البت'): t.bitrate > 0
                ? '${t.bitrate} kbps'
                : '',
            c.tr('Sample rate', 'معدل العينة'): t.sampleRate > 0
                ? '${t.sampleRate} Hz'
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
          if (t.source == Source.device) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _mbSearching ? null : _lookupMusicBrainz,
              icon: _mbSearching
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.search),
              label: Text(
                _mbSearching
                    ? c.tr(
                        'Searching MusicBrainz…',
                        'جارٍ البحث في MusicBrainz…',
                      )
                    : c.tr('Look up MusicBrainz', 'البحث في MusicBrainz'),
              ),
            ),
          ],
          if (t.source == Source.device) ...[
            const SizedBox(height: 16),
            Text(
              c.tr('Bookmarks', 'الإشارات المرجعية'),
              style: c.type.titleMedium,
            ),
            ref
                .watch(bookmarks(t.id))
                .maybeWhen(
                  data: (marks) => marks.isEmpty
                      ? Text(
                          c.tr(
                            'Add one from the player with the bookmark button.',
                            'أضف واحدة من المشغل بزر الإشارة المرجعية.',
                          ),
                          style: c.type.bodySmall,
                        )
                      : Column(
                          children: [
                            for (final ms in marks)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.bookmark),
                                title: Text(clock(Duration(milliseconds: ms))),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () async {
                                    await ref
                                        .read(library)
                                        .deleteBookmark(t.id, ms);
                                    ref.invalidate(bookmarks(t.id));
                                  },
                                ),
                                onTap: () async {
                                  final player = ref.read(conductor);
                                  await player.start([t], 0);
                                  await Future<void>.delayed(
                                    const Duration(milliseconds: 350),
                                  );
                                  await player.seek(Duration(milliseconds: ms));
                                },
                              ),
                          ],
                        ),
                  orElse: () => const SizedBox.shrink(),
                ),
          ],
        ],
      ),
    );
  }
}

class _MetadataForm extends StatefulWidget {
  const _MetadataForm(this.track);
  final Track track;
  @override
  State<_MetadataForm> createState() => _MetadataFormState();
}

class _MetadataFormState extends State<_MetadataForm> {
  final _key = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.track.title);
  late final _artist = TextEditingController(text: widget.track.artist);
  late final _album = TextEditingController(text: widget.track.album);
  late final _genre = TextEditingController(text: widget.track.genre);
  late final _year = TextEditingController(
    text: widget.track.year > 0 ? '${widget.track.year}' : '',
  );
  late final _composer = TextEditingController(text: widget.track.composer);
  late final _bpm = TextEditingController(
    text: widget.track.bpm > 0 ? '${widget.track.bpm}' : '',
  );
  late final _disc = TextEditingController(
    text: widget.track.disc > 0 ? '${widget.track.disc}' : '',
  );
  late final _trackNo = TextEditingController(
    text: widget.track.number > 0 ? '${widget.track.number}' : '',
  );

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    _album.dispose();
    _genre.dispose();
    _year.dispose();
    _composer.dispose();
    _bpm.dispose();
    _disc.dispose();
    _trackNo.dispose();
    super.dispose();
  }

  String? _required(BuildContext c, String? v) =>
      (v?.trim().isEmpty ?? true) ? c.tr('Required', 'مطلوب') : null;

  void _submit() {
    if (!_key.currentState!.validate()) return;
    // copyWith keeps everything the form does not edit — path, file,
    // bitrate, sample rate, ReplayGain, art, size, modified and ids.
    Navigator.pop(
      context,
      widget.track.copyWith(
        title: _title.text.trim(),
        artist: _artist.text.trim(),
        album: _album.text.trim(),
        genre: _genre.text.trim(),
        year: int.tryParse(_year.text.trim()) ?? 0,
        composer: _composer.text.trim(),
        bpm: int.tryParse(_bpm.text.trim()) ?? 0,
        disc: int.tryParse(_disc.text.trim()) ?? 0,
        number: int.tryParse(_trackNo.text.trim()) ?? 0,
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    InputDecoration dec(String label) =>
        InputDecoration(labelText: label, counterText: '');
    return AlertDialog(
      title: Text(c.tr('Edit details', 'تعديل التفاصيل')),
      content: SingleChildScrollView(
        child: Form(
          key: _key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _title,
                maxLength: 120,
                decoration: dec(c.tr('Title', 'العنوان')),
                validator: (v) => _required(c, v),
              ),
              TextFormField(
                controller: _artist,
                maxLength: 120,
                decoration: dec(c.tr('Artist', 'الفنان')),
                validator: (v) => _required(c, v),
              ),
              TextFormField(
                controller: _album,
                maxLength: 120,
                decoration: dec(c.tr('Album', 'الألبوم')),
              ),
              TextFormField(
                controller: _genre,
                maxLength: 60,
                decoration: dec(c.tr('Genre', 'النوع')),
              ),
              TextFormField(
                controller: _composer,
                maxLength: 120,
                decoration: dec(c.tr('Composer', 'الملحن')),
              ),
              TextFormField(
                controller: _bpm,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: dec('BPM'),
              ),
              TextFormField(
                controller: _trackNo,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: dec(c.tr('Track', 'المقطع')),
              ),
              TextFormField(
                controller: _disc,
                keyboardType: TextInputType.number,
                maxLength: 3,
                decoration: dec(c.tr('Disc', 'القرص')),
              ),
              TextFormField(
                controller: _year,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: dec(c.tr('Year', 'السنة')),
                validator: (v) {
                  final year = int.tryParse(v?.trim() ?? '');
                  return v!.trim().isNotEmpty &&
                          (year == null || year < 1000 || year > 2100)
                      ? c.tr('Four-digit year', 'سنة من أربعة أرقام')
                      : null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(c.tr('Cancel', 'إلغاء')),
        ),
        FilledButton(onPressed: _submit, child: Text(c.tr('Save', 'حفظ'))),
      ],
    );
  }
}
