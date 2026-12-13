import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/library.dart';

import 'dart:convert';

import 'package:file_picker/file_picker.dart';

import '../domain/m3u.dart';
import '../domain/track.dart';
import '../state.dart';
import 'browse.dart';
import 'music.dart';
import 'style.dart';

typedef Shelf = ({String name, List<Track> tracks, bool editable});
String label(BuildContext c, String name) =>
    name == Library.likes ? c.tr('Favourites', 'المفضلة') : name;

class MyMusic extends ConsumerStatefulWidget {
  const MyMusic({super.key});
  @override
  ConsumerState<MyMusic> createState() => _MyMusicState();
}

class _MyMusicState extends ConsumerState<MyMusic> {
  String query = '';
  int tab = 0;
  String sortKey = 'title';

  @override
  void initState() {
    super.initState();
    sortKey = ref.read(preferences).getString('sortKey') ?? 'title';
  }

  Future<void> _setSort(String key) async {
    setState(() => sortKey = key);
    await ref.read(preferences).setString('sortKey', key);
  }

  @override
  Widget build(BuildContext c) {
    final data = ref.watch(collection);
    final titles = [
      c.tr('Tracks', 'مقاطع'),
      c.tr('Playlists', 'قوائم'),
      c.tr('Albums', 'ألبومات'),
      c.tr('Artists', 'فنانون'),
      c.tr('Folders', 'مجلدات'),
      c.tr('Years', 'سنوات'),
      c.tr('Videos', 'فيديو'),
    ];
    final tracks = sortTracks(
      (data.value ?? []).where((t) => t.matches(query)).toList(),
      sortKey,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(c.tr('Library', 'المكتبة')),
        actions: [
          IconButton(
            tooltip: c.tr('New playlist', 'قائمة جديدة'),
            onPressed: () => pickPlaylist(c, ref, [], create: true),
            icon: const Icon(Icons.playlist_add),
          ),
          PopupMenuButton<String>(
            tooltip: c.tr('Sort', 'فرز'),
            icon: const Icon(Icons.sort),
            onSelected: _setSort,
            itemBuilder: (c) => [
              for (final key in sortKeys)
                PopupMenuItem(
                  value: key,
                  child: Row(
                    children: [
                      if (key == sortKey) const Icon(Icons.check, size: 18),
                      const SizedBox(width: 8),
                      Text(switch (key) {
                        'artist' => c.tr('Artist', 'الفنان'),
                        'album' => c.tr('Album', 'الألبوم'),
                        'year' => c.tr('Year', 'السنة'),
                        'recent' => c.tr('Recently added', 'الأحدث إضافة'),
                        'duration' => c.tr('Duration', 'المدة'),
                        'size' => c.tr('Size', 'الحجم'),
                        _ => c.tr('Title', 'العنوان'),
                      }),
                    ],
                  ),
                ),
            ],
          ),
          IconButton(
            tooltip: c.tr('Scan', 'بحث'),
            onPressed: () => ref.read(collection.notifier).scan(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: c.tr('Search your library', 'بحث في مكتبتك'),
              ),
              onChanged: (s) => setState(() => query = s),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Row(
              spacing: 8,
              children: [
                for (final (i, t) in titles.indexed)
                  ChoiceChip(
                    label: Text(t),
                    selected: i == tab,
                    onSelected: (_) => setState(() => tab = i),
                  ),
              ],
            ),
          ),
          Expanded(
            child: tab == 6
                ? _VideosView(query)
                : tab == 1
                ? _Playlists(query)
                : data.isLoading
                ? const Center(child: CircularProgressIndicator())
                : tracks.isEmpty
                ? ListView(
                    children: [
                      Message(
                        c.tr('No tracks found', 'لم يتم العثور على مقاطع'),
                      ),
                      const ScanButton(),
                    ],
                  )
                : tab == 0
                ? RefreshIndicator(
                    onRefresh: () => ref.read(collection.notifier).scan(),
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: tracks.length,
                      itemBuilder: (_, i) => Song(tracks, i),
                    ),
                  )
                : _Groups(tracks, tab),
          ),
        ],
      ),
    );
  }
}

class _VideosView extends ConsumerWidget {
  const _VideosView(this.query);
  final String query;
  @override
  Widget build(BuildContext c, WidgetRef ref) => ref
      .watch(videos)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            Message(c.error(e), retry: () => ref.invalidate(videos)),
        data: (all) {
          final items = all.where((t) => t.matches(query)).toList();
          if (items.isEmpty) {
            return Message(c.tr('No videos found', 'لا توجد مقاطع فيديو'));
          }
          return ListView.builder(
            itemCount: items.length,
            itemBuilder: (c, i) => Song(
              items,
              i,
              trailing: const Icon(Icons.play_circle_outline),
              onTap: () => c.push('/watch', extra: items[i]),
            ),
          );
        },
      );
}

Future<void> _importM3u(BuildContext c, WidgetRef ref) async {
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['m3u', 'm3u8'],
  );
  if (picked.isEmpty || !c.mounted) return;
  final bytes = await picked.first.readAsBytes();
  if (!c.mounted) return;
  final doc = parseM3u(
    utf8.decode(bytes),
    ref.read(collection).value ?? const <Track>[],
  );
  await ref.read(shelves.notifier).save(doc.name, doc.tracks);
  if (c.mounted) {
    c.notice(
      '${doc.tracks.length} ${c.tr('tracks', 'مقطع')} · ${doc.unresolved} ${c.tr('unresolved', 'دون حل')}',
    );
  }
}

class _Playlists extends ConsumerWidget {
  const _Playlists(this.query);
  final String query;
  @override
  Widget build(BuildContext c, WidgetRef ref) => ref
      .watch(shelves)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            Message(c.error(e), retry: () => ref.invalidate(shelves)),
        data: (lists) => ListView(
          children: [
            ListTile(
              leading: const Icon(Icons.file_download_outlined),
              title: Text(c.tr('Import M3U playlist', 'استيراد قائمة M3U')),
              onTap: () => _importM3u(c, ref),
            ),
            for (final MapEntry(key: n, value: tracks) in lists.entries)
              if (label(c, n).toLowerCase().contains(query.toLowerCase()))
                ListTile(
                  leading: Icon(
                    n == Library.likes ? Icons.favorite : Icons.queue_music,
                  ),
                  title: Text(label(c, n)),
                  trailing: Text('${tracks.length}'),
                  onTap: () => c.push(
                    '/shelf',
                    extra: (name: n, tracks: tracks, editable: true),
                  ),
                ),
            TextButton.icon(
              onPressed: () => pickPlaylist(c, ref, [], create: true),
              icon: const Icon(Icons.add),
              label: Text(c.tr('New playlist', 'قائمة جديدة')),
            ),
          ],
        ),
      );
}

class _Groups extends StatelessWidget {
  const _Groups(this.tracks, this.tab);
  final List<Track> tracks;
  final int tab;
  @override
  Widget build(BuildContext c) {
    final groups = <String, List<Track>>{};
    for (final t in tracks) {
      final name = switch (tab) {
        2 => t.album,
        3 => t.artist,
        4 => t.folder,
        _ => t.year == 0 ? '' : '${t.year}',
      };
      groups
          .putIfAbsent(
            name.isEmpty ? c.tr('Unknown', 'غير معروف') : name,
            () => [],
          )
          .add(t);
    }
    final names = groups.keys.toList()..sort();
    return GridView.builder(
      padding: const EdgeInsets.all(14),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 220,
        mainAxisSpacing: 14,
        crossAxisSpacing: 12,
        childAspectRatio: .8,
      ),
      itemCount: names.length,
      itemBuilder: (c, i) {
        final n = names[i];
        final songs = groups[n]!;
        return InkWell(
          onTap: () {
            if (tab == 2) songs.sort((a, b) => a.number.compareTo(b.number));
            c.push('/shelf', extra: (name: n, tracks: songs, editable: false));
          },
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (_, box) => Cover(
                    songs.first,
                    size: box.biggest.shortestSide,
                    radius: tab == 3 ? 180 : 6,
                  ),
                ),
              ),
              Text(n, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text('${songs.length}', style: c.type.bodySmall),
            ],
          ),
        );
      },
    );
  }
}

class ShelfView extends ConsumerWidget {
  const ShelfView(this.shelf, {super.key});
  final Shelf shelf;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final n = shelf.name;
    final tracks = shelf.editable
        ? (ref.watch(shelves).value?[n] ?? <Track>[])
        : shelf.tracks;
    final lists = ref.read(shelves.notifier);
    return Scaffold(
      appBar: AppBar(
        title: Text(label(c, n)),
        actions: [
          if (tracks.isNotEmpty)
            IconButton(
              tooltip: c.tr('Play all', 'تشغيل الكل'),
              onPressed: () => ref.read(conductor).start(tracks, 0),
              icon: const Icon(Icons.play_arrow),
            ),
          if (shelf.editable)
            IconButton(
              tooltip: c.tr('Export M3U', 'تصدير M3U'),
              icon: const Icon(Icons.file_upload_outlined),
              onPressed: () async {
                try {
                  final saved = await FilePicker.saveFile(
                    dialogTitle: c.tr('Export playlist', 'تصدير القائمة'),
                    fileName: '$n.m3u',
                    bytes: utf8.encode(exportM3u(n, tracks)),
                  );
                  if (c.mounted && saved != null) {
                    c.notice(c.tr('Playlist exported', 'تم تصدير القائمة'));
                  }
                } catch (_) {
                  if (c.mounted) c.notice(c.tr('Export failed', 'فشل التصدير'));
                }
              },
            ),
          if (shelf.editable && n != Library.likes)
            IconButton(
              tooltip: c.tr('Delete playlist', 'حذف القائمة'),
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: c,
                  builder: (d) => AlertDialog(
                    title: Text(c.tr('Delete $n?', 'حذف $n؟')),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(d),
                        child: Text(c.tr('Cancel', 'إلغاء')),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(d, true),
                        child: Text(c.tr('Delete', 'حذف')),
                      ),
                    ],
                  ),
                );
                if (ok == true && c.mounted) {
                  c.pop();
                  await lists.delete(n);
                }
              },
            ),
        ],
      ),
      body: tracks.isEmpty
          ? Message(
              c.tr(
                'Use the ••• menu on a track to add it here.',
                'استخدم قائمة المقطع لإضافته هنا.',
              ),
            )
          : !shelf.editable
          ? ListView.builder(
              itemCount: tracks.length,
              itemBuilder: (_, i) => Song(tracks, i),
            )
          : ReorderableListView.builder(
              itemCount: tracks.length,
              buildDefaultDragHandles: false,
              onReorderItem: (from, to) {
                final copy = [...tracks];
                copy.insert(to, copy.removeAt(from));
                lists.save(n, copy);
              },
              itemBuilder: (_, i) => Song(
                tracks,
                i,
                key: ValueKey(tracks[i].id),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () => lists.toggle(n, tracks[i]),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    ReorderableDragStartListener(
                      index: i,
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.drag_handle),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class Statistics extends ConsumerStatefulWidget {
  const Statistics({super.key});
  @override
  ConsumerState<Statistics> createState() => _StatisticsState();
}

class _StatisticsState extends ConsumerState<Statistics> {
  int days = 7;
  @override
  Widget build(BuildContext c) {
    final data = ref.watch(history(days));
    return Scaffold(
      appBar: AppBar(title: Text(c.tr('Listening journal', 'سجل الاستماع'))),
      body: ListView(
        children: [
          Center(
            child: Wrap(
              spacing: 8,
              children: [
                for (final n in [7, 30, 365, 0])
                  ChoiceChip(
                    label: Text(
                      n > 0 ? c.tr('$n d', '$n يوم') : c.tr('All', 'الكل'),
                    ),
                    selected: days == n,
                    onSelected: (_) => setState(() => days = n),
                  ),
              ],
            ),
          ),
          data.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) =>
                Message(c.error(e), retry: () => ref.invalidate(history(days))),
            data: (rows) {
              if (rows.isEmpty) {
                return Message(
                  c.tr(
                    'Listen for at least three seconds and pause to log a session.',
                    'استمع لثلاث ثوانٍ ثم أوقف التشغيل مؤقتاً لتسجيل جلسة.',
                  ),
                );
              }
              final sorted = [...rows]
                ..sort((a, b) => b.seconds.compareTo(a.seconds));
              final total = rows.fold(0, (n, r) => n + r.seconds);
              final tracks = sorted.map((r) => r.track).toList();
              final genreCounts = <String, int>{};
              for (final r in rows) {
                final g = r.track.genre.trim();
                if (g.isNotEmpty) genreCounts[g] = (genreCounts[g] ?? 0) + 1;
              }
              final topGenre = genreCounts.entries.isEmpty
                  ? null
                  : (genreCounts.entries.toList()
                          ..sort((a, b) => b.value.compareTo(a.value)))
                        .first
                        .key;
              return Column(
                children: [
                  const SizedBox(height: 28),
                  Text(
                    clock(Duration(seconds: total)),
                    style: c.type.headlineLarge,
                  ),
                  Text(c.tr('Time listening', 'وقت الاستماع')),
                  if (days == 0) ...[
                    const SizedBox(height: 16),
                    ref
                        .watch(hourly)
                        .maybeWhen(
                          data: (hours) {
                            final peak = hours.indexOf(
                              hours.reduce((a, b) => a > b ? a : b),
                            );
                            final maxH = hours.reduce((a, b) => a > b ? a : b);
                            return Column(
                              children: [
                                Text(
                                  '${c.tr('Peak hour', 'ذروة الاستماع')} · ${peak.toString().padLeft(2, '0')}:00',
                                  style: c.type.titleMedium,
                                ),
                                if (topGenre != null)
                                  Text(
                                    '${c.tr('Top genre', 'أفضل نوع')} · $topGenre',
                                    style: c.type.bodySmall,
                                  ),
                                const SizedBox(height: 10),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      for (final h in hours)
                                        Expanded(
                                          child: Container(
                                            height: maxH == 0
                                                ? 4
                                                : 4 + 44 * h / maxH,
                                            margin: const EdgeInsets.symmetric(
                                              horizontal: 1,
                                            ),
                                            decoration: BoxDecoration(
                                              color: c.colors.primary
                                                  .withValues(
                                                    alpha: h == hours[peak]
                                                        ? 1
                                                        : 0.45,
                                                  ),
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                          orElse: () => const SizedBox.shrink(),
                        ),
                  ],
                  Heading(c.tr('Most played', 'الأكثر استماعاً')),
                  for (final (i, r) in sorted.take(25).indexed) ...[
                    Song(tracks, i, trailing: Text('${r.count} ×  ')),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: LinearProgressIndicator(
                        value: r.seconds / sorted.first.seconds,
                        minHeight: 2,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
