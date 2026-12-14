import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../data/catalog.dart' show Feed;
import '../state.dart';
import '../domain/home_mixes.dart';
import '../domain/track.dart';
import 'music.dart';
import 'style.dart';

const editions = [
  (nocturne, 'Nocturne', 'ليليّات', 'Chopin'),
  (pastoral, 'Pastoral', 'رعويّات', 'acoustic'),
  (overture, 'Overture', 'افتتاحيّات', 'symphony'),
];

class Home extends ConsumerWidget {
  const Home({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final name = ref.watch(settings.select((p) => p.name));
    final local = ref.watch(collection).value ?? [];
    final listens = ref.watch(history(0)).value ?? [];
    // Home mixes (wave 8): deterministic generators over the collection
    // tracks unioned with history tracks (history can carry streamed
    // tracks the device collection does not), lifetime listen aggregates
    // and the favourites shelf. Computed fresh per build: five small
    // sorts over at most a few thousand tracks are cheaper than a cache
    // keyed on lengths (which would go stale on a favourite toggle at
    // identical lengths), and Home only rebuilds when collection,
    // history, shelves or settings change.
    final homeMixes = buildHomeMixes(
      HomeMixInput(
        tracks: unique([...local, for (final l in listens) l.track]),
        listens: listenAggsFromHistory(listens),
        favouriteIds: favouriteIdsOf(
          ref.watch(shelves).value ?? const <String, List<Track>>{},
        ),
        nowMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    final recent = listens.map((l) => l.track).take(6).toList();
    final byCount = [...listens]..sort((a, b) => b.count.compareTo(a.count));
    final smart = <(String, String, List<Track>)>[
      if (listens.isNotEmpty)
        (
          c.tr('Recently played', 'شُغّل مؤخراً'),
          c.tr('Recently played', 'شُغّل مؤخراً'),
          listens.map((l) => l.track).take(12).toList(),
        ),
      if (byCount.any((l) => l.count >= 2))
        (
          c.tr('On repeat', 'على التكرار'),
          c.tr('On repeat', 'على التكرار'),
          byCount
              .where((l) => l.count >= 2)
              .map((l) => l.track)
              .take(12)
              .toList(),
        ),
      if (listens.any((l) => l.count == 1))
        (
          c.tr('Rediscover', 'إعادة اكتشاف'),
          c.tr('Rediscover', 'إعادة اكتشاف'),
          ([...listens]..sort((a, b) => a.last.compareTo(b.last)))
              .where((l) => l.count == 1)
              .map((l) => l.track)
              .take(12)
              .toList(),
        ),
      if (duplicateGroups(local).isNotEmpty)
        (
          c.tr('Possible duplicates', 'تكرارات محتملة'),
          c.tr('Possible duplicates', 'تكرارات محتملة'),
          duplicateGroups(local).expand((g) => g).take(24).toList(),
        ),
      if (local.isNotEmpty)
        (
          c.tr('Fresh in library', 'جديد في المكتبة'),
          c.tr('Fresh in library', 'جديد في المكتبة'),
          ([...local]..sort((a, b) => b.modified.compareTo(a.modified)))
              .take(12)
              .toList(),
        ),
    ];
    final (path, title, arabic, query) = editions[0];
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(history(0));
          await ref.read(collection.notifier).scan(prompt: false);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 6),
              child: Row(
                children: [
                  Expanded(child: Text('Sonata', style: c.type.headlineLarge)),
                  IconButton(
                    tooltip: c.tr('Statistics', 'الإحصائيات'),
                    onPressed: () => c.push('/stats'),
                    icon: const Icon(Icons.bar_chart),
                  ),
                  IconButton(
                    tooltip: c.tr('Settings', 'الإعدادات'),
                    onPressed: () => c.push('/settings'),
                    icon: const Icon(Icons.tune),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(),
                  Text(
                    c.tr('Welcome, $name', 'أهلاً، $name'),
                    style: c.type.bodyLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 18),
                  GestureDetector(
                    onTap: () => c.push('/edition', extra: query),
                    child: Container(
                      height: (MediaQuery.sizeOf(c).width * .5).clamp(180, 300),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            c.colors.primaryContainer,
                            c.colors.secondaryContainer,
                          ],
                        ),
                      ),
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            c.tr('FEATURED EDITION', 'إصدار مميز'),
                            style: c.type.labelSmall,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            c.tr(title, arabic),
                            style: c.type.headlineLarge,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            c.tr('Chopin in the Archive', 'شوبان في الأرشيف'),
                            style: c.type.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Heading(
              c.tr('On this device', 'على هذا الجهاز'),
              action: IconButton(
                tooltip: c.tr('Library', 'المكتبة'),
                onPressed: () => c.go('/library'),
                icon: const Icon(Icons.arrow_forward),
              ),
            ),
            if (local.isEmpty) const ScanButton() else _Rail(local),
            if (recent.isNotEmpty) ...[
              Heading(c.tr('Listen again', 'استمع مجدداً')),
              for (final (i, _) in recent.indexed) Song(recent, i),
            ],
            if (homeMixes.isNotEmpty || smart.isNotEmpty) ...[
              Heading(c.tr('Made for you', 'صُنع لك')),
              if (homeMixes.isNotEmpty) _HomeMixRow(homeMixes),
              for (final (shelfName, _, tracks) in smart)
                _SmartShelf(shelfName, tracks),
            ],
            Heading(c.tr('The programme', 'البرنامج')),
            for (final (art, en, ar, q) in editions.skip(1))
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.asset(
                    art,
                    width: 80,
                    height: 52,
                    fit: BoxFit.cover,
                  ),
                ),
                title: Text(c.tr(en, ar), style: c.type.titleLarge),
                subtitle: Text(
                  q == 'acoustic'
                      ? c.tr('Acoustic', 'صوتيات')
                      : c.tr('Symphonic', 'سيمفونيات'),
                ),
                trailing: const Icon(Icons.arrow_outward),
                onTap: () => c.push('/edition', extra: q),
              ),
          ],
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail(this.items);
  final List<Track> items;
  @override
  Widget build(BuildContext c) => SizedBox(
    height: 150 + MediaQuery.textScalerOf(c).scale(35),
    child: ListView.builder(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      itemCount: items.take(12).length,
      itemBuilder: (c, i) => InkWell(
        onTap: () => c.push('/recording', extra: items[i]),
        child: SizedBox(
          width: 146,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Cover(items[i], size: 132),
              const SizedBox(height: 6),
              Text(
                items[i].title,
                style: c.type.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                items[i].artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A rule-generated shelf (recents, on-repeat, rediscover, fresh).
class _SmartShelf extends StatelessWidget {
  const _SmartShelf(this.name, this.tracks);
  final String name;
  final List<Track> tracks;

  @override
  Widget build(BuildContext c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
          child: Row(
            children: [
              Expanded(child: Text(name, style: c.type.titleMedium)),
              IconButton(
                tooltip: name,
                onPressed: () => c.push(
                  '/shelf',
                  extra: (name: name, tracks: tracks, editable: false),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 148,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: tracks.length,
            itemBuilder: (c, i) => InkWell(
              onTap: () => c.push(
                '/shelf',
                extra: (name: name, tracks: tracks, editable: false),
              ),
              child: SizedBox(
                width: 128,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Cover(tracks[i], size: 112),
                      const SizedBox(height: 6),
                      Text(
                        tracks[i].title,
                        style: c.type.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        tracks[i].artist,
                        style: c.type.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Localized title for one Home mix generator kind (see home_mixes.dart).
String _mixTitle(BuildContext c, String kind) => switch (kind) {
  'nowAgo' => c.tr('Now Ago', 'في مثل هذا الوقت'),
  'lostMemories' => c.tr('Lost Memories', 'ذكريات مفقودة'),
  'underrated' => c.tr('Underrated', 'غير مقدّرة'),
  'hourCompanions' => c.tr('Hour Companions', 'رفقاء الساعة'),
  'rediscover' => c.tr('Rediscover', 'إعادة اكتشاف'),
  _ => kind,
};

/// Icon for one Home mix generator kind.
IconData _mixIcon(String kind) => switch (kind) {
  'nowAgo' => Icons.schedule,
  'lostMemories' => Icons.history,
  'underrated' => Icons.star_outline,
  'hourCompanions' => Icons.access_time,
  'rediscover' => Icons.explore_outlined,
  _ => Icons.queue_music,
};

/// Deterministic Home mixes as a horizontal row of cards under the
/// "Made for you" heading. Tapping a card (or its play button) starts
/// the mix via `conductor.start`, the same entry point the smart-shelf
/// play actions use; there is no pin-to-Home shelf mechanism, so the
/// row is recomputed from collection/history/favourites on each build.
class _HomeMixRow extends ConsumerWidget {
  const _HomeMixRow(this.mixes);
  final List<HomeMix> mixes;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    void play(HomeMix mix) => ref.read(conductor).start(mix.tracks, 0);
    return SizedBox(
      height: 150 + MediaQuery.textScalerOf(c).scale(35),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: mixes.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (c, i) {
          final mix = mixes[i];
          return InkWell(
            onTap: () => play(mix),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 172,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: c.colors.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(_mixIcon(mix.kind), color: c.colors.primary),
                      const Spacer(),
                      IconButton(
                        tooltip: c.tr('Play', 'تشغيل'),
                        onPressed: () => play(mix),
                        icon: const Icon(Icons.play_arrow_rounded),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    _mixTitle(c, mix.kind),
                    style: c.type.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${mix.tracks.length} ${c.tr('tracks', 'مقطع')}',
                    style: c.type.bodySmall,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class ScanButton extends ConsumerWidget {
  const ScanButton({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final list = ref.watch(collection);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (list.hasError) Text(c.error(list.error!)),
          if (list.isLoading)
            const LinearProgressIndicator()
          else
            OutlinedButton.icon(
              onPressed: () async {
                await ref.read(collection.notifier).scan();
                if (c.mounted && ref.read(collection).value?.isEmpty == true) {
                  c.notice(
                    c.tr(
                      'No songs found in Android Music.',
                      'لا توجد مقاطع موسيقية على الهاتف.',
                    ),
                  );
                }
              },
              icon: const Icon(Icons.library_music_outlined),
              label: Text(c.tr('Scan for music', 'البحث عن الموسيقى')),
            ),
        ],
      ),
    );
  }
}

class Discover extends ConsumerStatefulWidget {
  const Discover({super.key, this.initial});
  final String? initial;
  @override
  ConsumerState<Discover> createState() => _DiscoverState();
}

class _DiscoverState extends ConsumerState<Discover> {
  late final _search = TextEditingController(text: widget.initial ?? '');
  late Feed _feed = (query: widget.initial ?? '', provider: 'archive');
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _run(String query) {
    setState(() => _feed = (query: query.trim(), provider: _feed.provider));
  }

  @override
  Widget build(BuildContext c) {
    final provider = discovery(_feed);
    final data = ref.watch(provider);
    final page = data.value?.page;
    void reload() => ref.invalidate(provider);
    void more() => ref.read(provider.notifier).more();
    return Scaffold(
      appBar: AppBar(title: Text(c.tr('Discover', 'اكتشف'))),
      body: RefreshIndicator(
        onRefresh: () async {
          reload();
          try {
            await ref.read(provider.future);
          } catch (_) {
            /* AsyncValue renders the retry state. */
          }
        },
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) {
            if (n.metrics.axis == Axis.vertical &&
                n.metrics.extentAfter < 400 &&
                data.value?.error == null) {
              more();
            }
            return false;
          },
          child: ListView.builder(
            key: ValueKey(_feed),
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: (page?.tracks.length ?? 0) + 2,
            itemBuilder: (c, i) {
              if (i == 0) {
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _search,
                        onSubmitted: _run,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: switch (_feed.provider) {
                            'radio' => c.tr('Station name', 'اسم المحطة'),
                            'youtube' => c.tr(
                              'Search YouTube Music',
                              'البحث في يوتيوب ميوزيك',
                            ),
                            'server' => c.tr(
                              'Search your server',
                              'ابحث في خادمك',
                            ),
                            'archive' => c.tr(
                              'Search the Archive',
                              'البحث في الأرشيف',
                            ),
                            _ => c.tr(
                              'Search YouTube Music',
                              'البحث في يوتيوب ميوزيك',
                            ),
                          },
                          prefixIcon: IconButton(
                            icon: const Icon(Icons.search),
                            onPressed: () => _run(_search.text),
                          ),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              _run('');
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final p in [
                            ('archive', c.tr('Archive', 'الأرشيف')),
                            ('youtube', c.tr('YouTube Music', 'يوتيوب ميوزيك')),
                            ('server', c.tr('My server', 'خادمي')),
                            ('radio', c.tr('Radio', 'الراديو')),
                          ])
                            ChoiceChip(
                              label: Text(p.$2),
                              selected: _feed.provider == p.$1,
                              onSelected: (_) => setState(
                                () => _feed = (
                                  query: _search.text.trim(),
                                  provider: p.$1,
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (_feed.query.isEmpty)
                        Text(switch (_feed.provider) {
                          'radio' => c.tr('Live stations', 'محطات مباشرة'),
                          'youtube' => c.tr(
                            'On YouTube Music',
                            'على يوتيوب ميوزيك',
                          ),
                          'server' => c.tr('On your server', 'على خادمك'),
                          'archive' => c.tr('From the Archive', 'من الأرشيف'),
                          _ => c.tr('Top tracks', 'أفضل المقطوعات'),
                        }, style: c.type.titleLarge),
                    ],
                  ),
                );
              }
              if (page != null && i <= page.tracks.length) {
                return Song(page.tracks, i - 1);
              }
              if (data.isLoading || data.value?.loading == true) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (data.hasError) {
                return Message(c.error(data.error!), retry: reload);
              }
              if (data.value?.error case final e?) {
                return Message(c.error(e), retry: more);
              }
              return Column(
                children: [
                  if (page!.tracks.isEmpty)
                    Message(
                      c.tr(
                        'No playable matches. Try another search.',
                        'لا توجد نتائج متاحة. جرّب بحثاً آخر.',
                      ),
                    ),
                  if (page.more)
                    TextButton(
                      onPressed: more,
                      child: Text(c.tr('Load more', 'عرض المزيد')),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
