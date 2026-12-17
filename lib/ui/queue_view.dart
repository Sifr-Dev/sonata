/// Rebuilt Queue screen: search filter, drag to reorder (when
/// unfiltered), tap to play, swipe to remove. Occurrence-unique
/// row keys (the old white-page bug came from duplicate keys).
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../domain/track.dart';
import 'app.dart' show isArabicLocale;
import 'control_wheel.dart' show ThumbSide, thumbSideProvider;
import 'cover.dart';
import 'track_tile.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Estimated queue row height (scroll-to-current refinement).
const double kQueueRowHeightEstimate = 72;

/// Original indices of [tracks] matching [query] (blank = all).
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

/// Position of [originalIndex] within [visible], or -1.
int queueVisibleIndexOf(List<int> visible, int originalIndex) =>
    visible.indexOf(originalIndex);

/// Occurrence-unique row key `<id>#<n>` for [index].
String queueRowKey(List<Track> tracks, int index) {
  if (index < 0 || index >= tracks.length) return '';
  var occurrence = 0;
  for (var j = 0; j < index; j++) {
    if (tracks[j].id == tracks[index].id) occurrence++;
  }
  return '${tracks[index].id}#$occurrence';
}

/// Total duration (ms) of tracks after [currentIndex].
int queueRemainingMs(List<Track> tracks, int currentIndex) {
  var total = 0;
  for (var i = currentIndex + 1; i < tracks.length; i++) {
    if (i >= 0 && tracks[i].ms > 0) total += tracks[i].ms;
  }
  return total;
}

final RegExp _queueControlChars = RegExp(r'[\x00-\x1F\x7F-\x9F]');

/// Cleaned queue name (control chars stripped), or null if empty.
String? tryCleanQueueName(String name) {
  final clean = name.replaceAll(_queueControlChars, '').trim();
  return clean.isEmpty ? null : clean;
}

/// Saved named queues of the conductor.
final namedQueuesProvider = FutureProvider.autoDispose<List<String>>(
  (ref) => ref.watch(conductorProvider).namedQueues(),
);

class QueueView extends ConsumerStatefulWidget {
  const QueueView({super.key});

  @override
  ConsumerState<QueueView> createState() => _QueueViewState();
}

class _QueueViewState extends ConsumerState<QueueView> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(playbackProvider);
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final conductor = ref.watch(conductorProvider);
    final tracks = conductor.tracks;
    final currentIndex = conductor.index;
    final filtering = isQueueFiltering(_search.text);
    final visible = queueFilterIndices(tracks, _search.text);

    Widget rowFor(int originalIndex) {
      final t = tracks[originalIndex];
      final isCurrent = originalIndex == currentIndex;
      return Dismissible(
        key: ValueKey('q#${queueRowKey(tracks, originalIndex)}'),
        direction: DismissDirection.endToStart,
        confirmDismiss: (_) async {
          await conductor.remove(originalIndex);
          return false;
        },
        background: Container(
          color: Theme.of(context).colorScheme.errorContainer,
          alignment: AlignmentDirectional.centerEnd,
          padding: const EdgeInsetsDirectional.only(end: 16),
          child: Icon(
            Icons.delete_outline_rounded,
            color: Theme.of(context).colorScheme.onErrorContainer,
          ),
        ),
        child: ListTile(
          key: ValueKey('tile#${queueRowKey(tracks, originalIndex)}'),
          leading: Cover(track: t, size: 48),
          title: Text(
            t.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isCurrent ? Theme.of(context).colorScheme.primary : null,
              fontWeight: isCurrent ? FontWeight.w600 : null,
            ),
          ),
          subtitle: Text(
            trackSubtitle(t, arabic: arabic),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: isCurrent
              ? Icon(
                  Icons.equalizer_rounded,
                  color: Theme.of(context).colorScheme.primary,
                )
              : const Icon(Icons.drag_handle_rounded),
          onTap: () => conductor.skipToQueueItem(originalIndex),
        ),
      );
    }

    final thumbRight = ref.watch(thumbSideProvider) == ThumbSide.right;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    // Row starts at the locale's leading edge: place the back button at
    // the physical thumb side regardless of LTR/RTL.
    final backAtStart = thumbRight == isRtl;
    Widget backButton() => IconButton(
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: () => Navigator.of(context).maybePop(),
      icon: const Icon(Icons.arrow_back_rounded),
    );
    return Scaffold(
      appBar: AppBar(title: Text(_tr(arabic, 'Queue', 'قائمة الانتظار'))),
      body: Column(
        children: [
          Expanded(
            child: tracks.isEmpty
                ? Center(
                    child: Text(
                      _tr(arabic, 'Queue is empty', 'القائمة فارغة'),
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  )
                : filtering
                ? ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, i) => rowFor(visible[i]),
                  )
                : ReorderableListView.builder(
                    itemCount: tracks.length,
                    onReorder: (oldIndex, newIndex) {
                      var to = newIndex;
                      if (to > oldIndex) to -= 1;
                      conductor.move(oldIndex, to);
                    },
                    itemBuilder: (context, i) => rowFor(i),
                  ),
          ),
          // Bottom thumb deck: filter field + shuffle (above system nav).
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  if (backAtStart) backButton(),
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: _tr(arabic, 'Filter queue', 'تصفية القائمة'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _tr(arabic, 'Shuffle queue', 'خلط القائمة'),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: tracks.isEmpty ? null : conductor.shuffleQueue,
                    icon: const Icon(Icons.shuffle_rounded),
                  ),
                  if (!backAtStart) backButton(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
