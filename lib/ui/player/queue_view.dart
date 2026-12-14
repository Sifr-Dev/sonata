/// Play queue: reorderable queue list with search-to-jump, named
/// queues and queue-wide actions.
///
/// Rows are keyed on the TOP-LEVEL widget returned by the item
/// builder with an occurrence-unique [ValueKey] (duplicate tracks in
/// one queue must not collide — a nested key silently blanks the
/// reorderable list in release builds). A per-row [GlobalKey] nests
/// inside for follow-current scrolling.
///
/// Filtering shows a plain (non-reorderable) list: reorder indices
/// computed against a filtered subset would lie about original
/// positions and corrupt the queue. Tap/remove always address
/// original queue indices via [queueFilterIndices].
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/sonata_tokens.dart';
import '../../domain/track.dart';
import '../widgets/cover.dart';
import '../widgets/track_tile.dart' show currentIsArabic, isArabicLocaleValue;

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

// ---------------------------------------------------------------------------
// Pure helpers (unit-tested in test/wave8_player_test.dart)
// ---------------------------------------------------------------------------

/// Approximate height of one queue row (`Cover` + title/subtitle tile).
/// Used only as the fallback scroll estimate when the current row has
/// not been built yet; [Scrollable.ensureVisible] refines it.
const double kQueueRowHeightEstimate = 72;

/// Original indices of [tracks] matching [query]: every track for a
/// blank query, else tracks whose title or artist contains the
/// trimmed query, case-insensitively, in queue order.
List<int> queueFilterIndices(List<Track> tracks, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) {
    return [for (var i = 0; i < tracks.length; i++) i];
  }
  return [
    for (var i = 0; i < tracks.length; i++)
      if (tracks[i].title.toLowerCase().contains(needle) ||
          tracks[i].artist.toLowerCase().contains(needle))
        i,
  ];
}

/// Whether [query] is an active search filter (non-blank).
bool isQueueFiltering(String query) => query.trim().isNotEmpty;

/// Position of [originalIndex] within [visible] (from
/// [queueFilterIndices]), or -1 when filtered out / out of range.
int queueVisibleIndexOf(List<int> visible, int originalIndex) =>
    visible.indexOf(originalIndex);

/// Stable occurrence-unique row key for the track at [index]:
/// `<id>#<n>` counting earlier duplicates of the same id, so the same
/// track queued twice still gets distinct keys. Empty for an
/// out-of-range index.
String queueRowKey(List<Track> tracks, int index) {
  if (index < 0 || index >= tracks.length) return '';
  var occurrence = 0;
  for (var j = 0; j < index; j++) {
    if (tracks[j].id == tracks[index].id) occurrence++;
  }
  return '${tracks[index].id}#$occurrence';
}

/// Total duration (ms) of the tracks after [currentIndex]. Unknown
/// lengths (live rows) contribute 0.
int queueRemainingMs(List<Track> tracks, int currentIndex) {
  var total = 0;
  for (var i = currentIndex + 1; i < tracks.length; i++) {
    if (i >= 0 && tracks[i].ms > 0) total += tracks[i].ms;
  }
  return total;
}

final RegExp _queueControlChars = RegExp(r'[\x00-\x1F\x7F-\x9F]');

/// The cleaned queue name for [name] (control characters stripped,
/// trimmed), or null when nothing usable remains. Mirrors the
/// conductor-side `QueueStore` validation, which also rejects only
/// emptiness after trimming — the store re-validates on save.
String? tryCleanQueueName(String name) {
  final clean = name.replaceAll(_queueControlChars, '').trim();
  return clean.isEmpty ? null : clean;
}

/// Saved named queues of the conductor (local provider so the queue
/// screen owns its refresh cycle).
final namedQueuesProvider = FutureProvider.autoDispose<List<String>>(
  (ref) => ref.watch(conductorProvider).namedQueues(),
);

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

class QueueView extends ConsumerStatefulWidget {
  const QueueView({super.key});

  @override
  ConsumerState<QueueView> createState() => _QueueViewState();
}

class _QueueViewState extends ConsumerState<QueueView> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _rowKeys = <int, GlobalKey>{};
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  GlobalKey _keyFor(int originalIndex) =>
      _rowKeys.putIfAbsent(originalIndex, GlobalKey.new);

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _clearSearch() {
    _search.clear();
    if (mounted) setState(() => _query = '');
  }

  /// Scrolls the current track into the middle of the list. Rows
  /// carry a per-original-index [GlobalKey] nested inside the
  /// top-level [ValueKey], so a built row can be targeted exactly
  /// with [Scrollable.ensureVisible]; a far-off row is not built by
  /// the lazy list yet, so we animate by the estimated row height
  /// first and refine once the row exists. While a search filter
  /// hides the current track, jumping clears the filter and retries.
  void _scrollToCurrent() {
    if (!mounted) return;
    final conductor = ref.read(conductorProvider);
    if (conductor.tracks.isEmpty) return;
    final visible = queueFilterIndices(conductor.tracks, _query);
    final visiblePos = queueVisibleIndexOf(visible, conductor.index);
    if (visiblePos < 0) {
      if (isQueueFiltering(_query)) {
        _clearSearch();
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
      }
      return;
    }
    final currentIndex = conductor.index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rowContext = _rowKeys[currentIndex]?.currentContext;
      if (rowContext != null) {
        Scrollable.ensureVisible(
          rowContext,
          alignment: 0.5,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
        return;
      }
      if (!_scroll.hasClients) return;
      final target = (visiblePos * kQueueRowHeightEstimate)
          .clamp(0.0, _scroll.position.maxScrollExtent)
          .toDouble();
      _scroll
          .animateTo(
            target,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          )
          .whenComplete(() {
            if (!mounted) return;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              final refined =
                  _rowKeys[ref.read(conductorProvider).index]?.currentContext;
              if (refined != null) {
                Scrollable.ensureVisible(
                  refined,
                  alignment: 0.5,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOut,
                );
              }
            });
          });
    });
  }

  Future<bool> _confirm({
    required String title,
    required String content,
    required String confirmLabel,
  }) async {
    final arabic = currentIsArabic(ref);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<String?> _nameDialog({
    required String title,
    required String label,
    required String saveLabel,
  }) {
    final arabic = currentIsArabic(ref);
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(saveLabel),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  Future<void> _loadNamedQueue(String name) async {
    final arabic = currentIsArabic(ref);
    final replace = await _confirm(
      title: _tr(
        arabic,
        'Replace current queue?',
        'استبدال قائمة الانتظار الحالية؟',
      ),
      content: _tr(
        arabic,
        'Load "$name"? Your current queue will be replaced.',
        'تحميل "$name"؟ سيتم استبدال قائمة الانتظار الحالية.',
      ),
      confirmLabel: _tr(arabic, 'Load', 'تحميل'),
    );
    if (!replace || !mounted) return;
    final ok = await ref.read(conductorProvider).loadQueue(name);
    if (!mounted) return;
    if (!ok) {
      _notice(
        _tr(
          arabic,
          'That queue is empty or no longer available',
          'تلك القائمة فارغة أو لم تعد متاحة',
        ),
      );
      return;
    }
    _clearSearch();
    ref.invalidate(namedQueuesProvider);
    _notice(_tr(arabic, 'Queue loaded · $name', 'تم تحميل القائمة · $name'));
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  Future<void> _deleteNamedQueue(String name) async {
    final arabic = currentIsArabic(ref);
    final confirm = await _confirm(
      title: _tr(arabic, 'Delete queue?', 'حذف القائمة؟'),
      content: _tr(
        arabic,
        'Delete "$name"? This cannot be undone.',
        'حذف "$name"؟ لا يمكن التراجع عن هذا.',
      ),
      confirmLabel: _tr(arabic, 'Delete', 'حذف'),
    );
    if (!confirm || !mounted) return;
    await ref.read(conductorProvider).deleteQueue(name);
    if (!mounted) return;
    ref.invalidate(namedQueuesProvider);
    _notice(_tr(arabic, 'Queue deleted · $name', 'تم حذف القائمة · $name'));
  }

  Future<void> _showNamedQueueMenu(String name) async {
    final arabic = currentIsArabic(ref);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.play_arrow),
              title: Text(_tr(arabic, 'Load', 'تحميل')),
              onTap: () => Navigator.pop(sheetContext, 'load'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(_tr(arabic, 'Delete', 'حذف')),
              onTap: () => Navigator.pop(sheetContext, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'load') {
      await _loadNamedQueue(name);
    } else if (choice == 'delete') {
      await _deleteNamedQueue(name);
    }
  }

  Future<void> _saveQueueAs() async {
    final arabic = currentIsArabic(ref);
    final raw = await _nameDialog(
      title: _tr(arabic, 'Save queue as', 'حفظ القائمة باسم'),
      label: _tr(arabic, 'Queue name', 'اسم القائمة'),
      saveLabel: _tr(arabic, 'Save', 'حفظ'),
    );
    if (!mounted || raw == null) return;
    final clean = tryCleanQueueName(raw);
    if (clean == null) {
      _notice(_tr(arabic, 'Enter a queue name', 'أدخل اسم القائمة'));
      return;
    }
    try {
      await ref.read(conductorProvider).saveQueueAs(clean);
    } on ArgumentError {
      _notice(_tr(arabic, 'Enter a queue name', 'أدخل اسم القائمة'));
      return;
    } catch (_) {
      _notice(_tr(arabic, 'Could not save queue', 'تعذر حفظ القائمة'));
      return;
    }
    if (!mounted) return;
    ref.invalidate(namedQueuesProvider);
    _notice(_tr(arabic, 'Queue saved · $clean', 'تم حفظ القائمة · $clean'));
  }

  /// Save the live queue into a named playlist (replacing its
  /// contents). This is the queue screen's playlist-picker seam: a
  /// name field today, the library picker can replace it later.
  Future<void> _saveToPlaylist() async {
    final arabic = currentIsArabic(ref);
    final tracks = ref.read(conductorProvider).tracks;
    if (tracks.isEmpty) return;
    final raw = await _nameDialog(
      title: _tr(
        arabic,
        'Save queue to playlist',
        'حفظ القائمة في قائمة تشغيل',
      ),
      label: _tr(arabic, 'Playlist name', 'اسم قائمة التشغيل'),
      saveLabel: _tr(arabic, 'Save', 'حفظ'),
    );
    if (!mounted || raw == null) return;
    final clean = tryCleanQueueName(raw);
    if (clean == null) {
      _notice(_tr(arabic, 'Enter a playlist name', 'أدخل اسم قائمة التشغيل'));
      return;
    }
    try {
      await ref.read(playlistRepositoryProvider).replaceEntries(clean, tracks);
    } catch (_) {
      _notice(_tr(arabic, 'Could not save playlist', 'تعذر حفظ قائمة التشغيل'));
      return;
    }
    if (!mounted) return;
    _notice(
      _tr(
        arabic,
        'Saved ${tracks.length} tracks · $clean',
        'تم حفظ ${tracks.length} مقطع · $clean',
      ),
    );
  }

  Widget _queuesBar(BuildContext context) {
    final arabic = currentIsArabic(ref);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _tr(arabic, 'Queues', 'قوائم الانتظار'),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          ref
              .watch(namedQueuesProvider)
              .when(
                loading: () => Wrap(
                  spacing: 8,
                  children: [
                    Chip(
                      avatar: const Icon(Icons.play_circle_outline, size: 18),
                      label: Text(
                        _tr(arabic, 'Current session', 'الجلسة الحالية'),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.all(10),
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ],
                ),
                error: (_, _) => Row(
                  children: [
                    Expanded(
                      child: Text(
                        _tr(
                          arabic,
                          'Could not load saved queues',
                          'تعذر تحميل القوائم المحفوظة',
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => ref.invalidate(namedQueuesProvider),
                      child: Text(_tr(arabic, 'Retry', 'إعادة المحاولة')),
                    ),
                  ],
                ),
                data: (names) => Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(
                      avatar: const Icon(Icons.play_circle_outline, size: 18),
                      label: Text(
                        _tr(arabic, 'Current session', 'الجلسة الحالية'),
                      ),
                    ),
                    for (final name in names)
                      GestureDetector(
                        onTap: () => _loadNamedQueue(name),
                        onLongPress: () => _showNamedQueueMenu(name),
                        child: Tooltip(
                          message: _tr(
                            arabic,
                            'Tap to load, long-press for more',
                            'اضغط للتحميل، واضغط مطولاً للمزيد',
                          ),
                          child: Chip(
                            label: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 220),
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 18),
                      label: Text(_tr(arabic, 'Save', 'حفظ')),
                      onPressed: _saveQueueAs,
                    ),
                    if (names.isEmpty)
                      Text(
                        _tr(
                          arabic,
                          'No saved queues yet',
                          'لا توجد قوائم محفوظة بعد',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Widget _searchField(BuildContext context) {
    final arabic = currentIsArabic(ref);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: TextField(
        controller: _search,
        onChanged: (value) => setState(() => _query = value),
        textInputAction: TextInputAction.search,
        autocorrect: false,
        decoration: InputDecoration(
          hintText: _tr(arabic, 'Search queue', 'بحث في القائمة'),
          prefixIcon: const Icon(Icons.search),
          suffixIcon: isQueueFiltering(_query)
              ? IconButton(
                  tooltip: _tr(arabic, 'Clear', 'مسح'),
                  icon: const Icon(Icons.close),
                  onPressed: _clearSearch,
                )
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    ref.watch(playbackProvider);
    final conductor = ref.watch(conductorProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final tracks = conductor.tracks;
    final index = conductor.index;
    _rowKeys.removeWhere((i, _) => i >= tracks.length);

    final filtering = isQueueFiltering(_query);
    final visible = queueFilterIndices(tracks, _query);
    final remaining = queueRemainingMs(tracks, index);

    Widget rowBuilder(int visibleIndex) {
      final i = visible[visibleIndex];
      final track = tracks[i];
      final isCurrent = i == index;
      return Opacity(
        // TOP-LEVEL key (required by ReorderableListView) and
        // occurrence-unique so duplicate tracks never collide.
        key: ValueKey(queueRowKey(tracks, i)),
        opacity: i < index ? 0.45 : 1,
        child: KeyedSubtree(
          key: _keyFor(i),
          child: ListTile(
            selected: isCurrent,
            selectedTileColor: scheme.primary.withValues(alpha: 0.12),
            leading: Cover(track: track, size: 46),
            title: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: isCurrent
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : null,
            ),
            subtitle: Text(
              track.ms > 0
                  ? '${track.artist} • ${clockMs(track.ms)}'
                  : track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isCurrent)
                  Icon(Icons.play_circle_fill, color: scheme.primary, size: 20),
                IconButton(
                  tooltip: _tr(arabic, 'Remove', 'إزالة'),
                  icon: const Icon(Icons.close),
                  onPressed: () => conductor.remove(i),
                ),
                if (!filtering)
                  ReorderableDragStartListener(
                    index: visibleIndex,
                    child: const Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(Icons.drag_handle),
                    ),
                  ),
              ],
            ),
            onTap: () => conductor.skipToQueueItem(i),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_tr(arabic, 'Play queue', 'تشغيل القائمة')),
        actions: [
          IconButton(
            tooltip: _tr(
              arabic,
              'Save queue to playlist',
              'حفظ القائمة في قائمة تشغيل',
            ),
            onPressed: tracks.isEmpty ? null : _saveToPlaylist,
            icon: const Icon(Icons.playlist_add),
          ),
        ],
      ),
      body: tracks.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _tr(arabic, 'Your queue is empty', 'قائمة الانتظار فارغة'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${index + 1} / ${tracks.length}  ·  '
                          '${clock(Duration(milliseconds: remaining))} '
                          '${_tr(arabic, 'left', 'متبقٍ')}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: _tr(
                          arabic,
                          'Jump to current',
                          'الانتقال إلى الحالي',
                        ),
                        onPressed: _scrollToCurrent,
                        icon: const Icon(Icons.my_location),
                      ),
                      IconButton(
                        tooltip: _tr(arabic, 'Remove played', 'إزالة المشغّلة'),
                        onPressed: index > 0 ? conductor.removePlayed : null,
                        icon: const Icon(Icons.done_all),
                      ),
                      IconButton(
                        tooltip: _tr(
                          arabic,
                          'Remove upcoming',
                          'إزالة القادمة',
                        ),
                        onPressed: index < tracks.length - 1
                            ? conductor.removeUpcoming
                            : null,
                        icon: const Icon(Icons.playlist_remove),
                      ),
                      IconButton(
                        tooltip: _tr(
                          arabic,
                          'Shuffle queue',
                          'خلط قائمة الانتظار',
                        ),
                        onPressed: tracks.length > 2
                            ? conductor.shuffleQueue
                            : null,
                        icon: const Icon(Icons.shuffle),
                      ),
                    ],
                  ),
                ),
                _queuesBar(context),
                _searchField(context),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: Text(
                            _tr(
                              arabic,
                              'No tracks match your search',
                              'لا توجد مقاطع مطابقة لبحثك',
                            ),
                          ),
                        )
                      : filtering
                      ? ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.only(bottom: 12),
                          itemCount: visible.length,
                          itemBuilder: (context, visibleIndex) =>
                              rowBuilder(visibleIndex),
                        )
                      : ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          scrollController: _scroll,
                          padding: const EdgeInsets.only(bottom: 12),
                          itemCount: visible.length,
                          // onReorderItem already adjusts newIndex to
                          // the item's final position, which is
                          // exactly conductor.move(from, to).
                          onReorderItem: (from, to) {
                            conductor.move(from, to);
                          },
                          itemBuilder: (context, visibleIndex) =>
                              rowBuilder(visibleIndex),
                        ),
                ),
                SizedBox(height: tokens.spacingXs),
              ],
            ),
    );
  }
}
