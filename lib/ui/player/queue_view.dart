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
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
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
            child: const Text('Cancel'),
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
    final replace = await _confirm(
      title: 'Replace current queue?',
      content: 'Load "$name"? Your current queue will be replaced.',
      confirmLabel: 'Load',
    );
    if (!replace || !mounted) return;
    final ok = await ref.read(conductorProvider).loadQueue(name);
    if (!mounted) return;
    if (!ok) {
      _notice('That queue is empty or no longer available');
      return;
    }
    _clearSearch();
    ref.invalidate(namedQueuesProvider);
    _notice('Queue loaded · $name');
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  Future<void> _deleteNamedQueue(String name) async {
    final confirm = await _confirm(
      title: 'Delete queue?',
      content: 'Delete "$name"? This cannot be undone.',
      confirmLabel: 'Delete',
    );
    if (!confirm || !mounted) return;
    await ref.read(conductorProvider).deleteQueue(name);
    if (!mounted) return;
    ref.invalidate(namedQueuesProvider);
    _notice('Queue deleted · $name');
  }

  Future<void> _showNamedQueueMenu(String name) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.play_arrow),
              title: const Text('Load'),
              onTap: () => Navigator.pop(sheetContext, 'load'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete'),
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
    final raw = await _nameDialog(
      title: 'Save queue as',
      label: 'Queue name',
      saveLabel: 'Save',
    );
    if (!mounted || raw == null) return;
    final clean = tryCleanQueueName(raw);
    if (clean == null) {
      _notice('Enter a queue name');
      return;
    }
    try {
      await ref.read(conductorProvider).saveQueueAs(clean);
    } on ArgumentError {
      _notice('Enter a queue name');
      return;
    } catch (_) {
      _notice('Could not save queue');
      return;
    }
    if (!mounted) return;
    ref.invalidate(namedQueuesProvider);
    _notice('Queue saved · $clean');
  }

  /// Save the live queue into a named playlist (replacing its
  /// contents). This is the queue screen's playlist-picker seam: a
  /// name field today, the library picker can replace it later.
  Future<void> _saveToPlaylist() async {
    final tracks = ref.read(conductorProvider).tracks;
    if (tracks.isEmpty) return;
    final raw = await _nameDialog(
      title: 'Save queue to playlist',
      label: 'Playlist name',
      saveLabel: 'Save',
    );
    if (!mounted || raw == null) return;
    final clean = tryCleanQueueName(raw);
    if (clean == null) {
      _notice('Enter a playlist name');
      return;
    }
    try {
      await ref.read(playlistRepositoryProvider).replaceEntries(clean, tracks);
    } catch (_) {
      _notice('Could not save playlist');
      return;
    }
    if (!mounted) return;
    _notice('Saved ${tracks.length} tracks · $clean');
  }

  Widget _queuesBar(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Queues', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          ref
              .watch(namedQueuesProvider)
              .when(
                loading: () => Wrap(
                  spacing: 8,
                  children: [
                    const Chip(
                      avatar: Icon(Icons.play_circle_outline, size: 18),
                      label: Text('Current session'),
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
                    const Expanded(child: Text('Could not load saved queues')),
                    TextButton(
                      onPressed: () => ref.invalidate(namedQueuesProvider),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
                data: (names) => Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    const Chip(
                      avatar: Icon(Icons.play_circle_outline, size: 18),
                      label: Text('Current session'),
                    ),
                    for (final name in names)
                      GestureDetector(
                        onTap: () => _loadNamedQueue(name),
                        onLongPress: () => _showNamedQueueMenu(name),
                        child: Tooltip(
                          message: 'Tap to load, long-press for more',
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
                      label: const Text('Save'),
                      onPressed: _saveQueueAs,
                    ),
                    if (names.isEmpty)
                      Text(
                        'No saved queues yet',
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: TextField(
        controller: _search,
        onChanged: (value) => setState(() => _query = value),
        textInputAction: TextInputAction.search,
        autocorrect: false,
        decoration: InputDecoration(
          hintText: 'Search queue',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: isQueueFiltering(_query)
              ? IconButton(
                  tooltip: 'Clear',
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
                  tooltip: 'Remove',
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
        title: const Text('Play queue'),
        actions: [
          IconButton(
            tooltip: 'Save queue to playlist',
            onPressed: tracks.isEmpty ? null : _saveToPlaylist,
            icon: const Icon(Icons.playlist_add),
          ),
        ],
      ),
      body: tracks.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Your queue is empty', textAlign: TextAlign.center),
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
                          '${clock(Duration(milliseconds: remaining))} left',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Jump to current',
                        onPressed: _scrollToCurrent,
                        icon: const Icon(Icons.my_location),
                      ),
                      IconButton(
                        tooltip: 'Remove played',
                        onPressed: index > 0 ? conductor.removePlayed : null,
                        icon: const Icon(Icons.done_all),
                      ),
                      IconButton(
                        tooltip: 'Remove upcoming',
                        onPressed: index < tracks.length - 1
                            ? conductor.removeUpcoming
                            : null,
                        icon: const Icon(Icons.playlist_remove),
                      ),
                      IconButton(
                        tooltip: 'Shuffle queue',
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
                      ? const Center(child: Text('No tracks match your search'))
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
