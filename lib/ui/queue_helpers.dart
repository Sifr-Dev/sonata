import '../audio/queue_store.dart';
import '../domain/track.dart';

/// Approximate height of one queue row (`Song` ListTile with cover,
/// title and subtitle). Used only as the fallback scroll estimate when
/// the current row has not been built yet, so [Scrollable.ensureVisible]
/// has no context to target; the exact scroll is refined once the row
/// is built at that offset.
const double kQueueRowHeightEstimate = 72;

/// Original indices of [tracks] that match [query] and should be shown
/// in the queue list.
///
/// An empty or whitespace-only query matches every track (the plain,
/// reorderable queue). Otherwise a track matches when its title or
/// artist contains the trimmed query, case-insensitively. The result
/// preserves queue order, so a visible position maps back to the
/// original index via `visible[visibleIndex]` — important for tap /
/// remove / jump while filtering, which must address the original
/// queue, not the filtered subset.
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

/// Position of [originalIndex] within [visible] (the result of
/// [queueFilterIndices]), or -1 when that track is not currently
/// shown (filtered out, or out of range).
int queueVisibleIndexOf(List<int> visible, int originalIndex) =>
    visible.indexOf(originalIndex);

/// Stable row key for the track at [index] in [tracks]: the track id
/// with an occurrence suffix (`<id>#<n>`, counting earlier duplicates),
/// so duplicate tracks in one queue still get unique keys. Returns
/// the empty string for an out-of-range [index].
String queueRowKey(List<Track> tracks, int index) {
  if (index < 0 || index >= tracks.length) return '';
  var occ = 0;
  for (var j = 0; j < index; j++) {
    if (tracks[j].id == tracks[index].id) occ++;
  }
  return '${tracks[index].id}#$occ';
}

/// The cleaned queue name for [name] (control characters stripped,
/// trimmed — exactly [QueueStore.validateName]), or null when the
/// name is invalid (empty after cleaning, or over
/// [QueueStore.maxNameLength]). A pure passthrough of the backend
/// validation so the UI can reject a name before calling
/// `Conductor.saveQueueAs`, which throws [ArgumentError] on the same
/// conditions.
String? tryCleanQueueName(String name) {
  try {
    return QueueStore.validateName(name);
  } on ArgumentError {
    return null;
  }
}
