import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/library.dart';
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
    final tracks = (data.value ?? []).where((t) => t.matches(query)).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(c.tr('Library', 'المكتبة')),
        actions: [
          IconButton(
            tooltip: c.tr('New playlist', 'قائمة جديدة'),
            onPressed: () => pickPlaylist(c, ref, [], create: true),
            icon: const Icon(Icons.playlist_add),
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
              return Column(
                children: [
                  const SizedBox(height: 28),
                  Text(
                    clock(Duration(seconds: total)),
                    style: c.type.headlineLarge,
                  ),
                  Text(c.tr('Time listening', 'وقت الاستماع')),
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
