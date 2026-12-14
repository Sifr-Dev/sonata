/// Named-queue persistence over [PlaylistRepository] + prefs cursors.
///
/// A named queue `<name>` is stored as the playlist list `queue:<name>`
/// with its playback cursor under the prefs key `queuecursor:<name>`
/// (same `id|ms` encoding as the session cursor). The Conductor's
/// live-session persistence (`@queue` list + `cursor` key) stays in
/// the Conductor; this store owns only the named queues.
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../data/db/repositories.dart';
import '../domain/track.dart';

/// Prefs key of the live-session cursor (`"<trackId>|<positionMs>"`).
const String kCursorKey = 'cursor';

/// Prefix of playlist-list names holding named queues.
const String kQueueListPrefix = 'queue:';

/// Prefix of prefs keys holding named-queue cursors.
const String kQueueCursorPrefix = 'queuecursor:';

/// Encodes a cursor as `"<trackId>|<positionMs>"` (negative ms -> 0).
String encodeCursor(String trackId, int positionMs) =>
    '$trackId|${positionMs < 0 ? 0 : positionMs}';

/// Decodes a cursor written by [encodeCursor]. Splits on the *last*
/// `|` so track ids containing `|` survive. A value without `|` is a
/// bare id at position 0. Null/empty/empty-id decode to null.
({String id, int ms})? decodeCursor(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final bar = raw.lastIndexOf('|');
  if (bar < 0) return (id: raw, ms: 0);
  final id = raw.substring(0, bar);
  if (id.isEmpty) return null;
  final ms = int.tryParse(raw.substring(bar + 1)) ?? 0;
  return (id: id, ms: ms < 0 ? 0 : ms);
}

/// One loaded named queue: tracks in order plus its saved cursor,
/// resolved to an index (0 when the cursor track is gone).
class SavedQueue {
  const SavedQueue({
    required this.tracks,
    required this.index,
    required this.positionMs,
  });

  final List<Track> tracks;
  final int index;
  final int positionMs;
}

/// Named queues on top of [PlaylistRepository].
class QueueStore {
  QueueStore({required this.playlists, required this.prefs});

  final PlaylistRepository playlists;
  final SharedPreferences prefs;

  /// Playlist-list name for queue [name]: `queue:<name>`.
  static String listNameFor(String name) => '$kQueueListPrefix${name.trim()}';

  /// Prefs cursor key for queue [name]: `queuecursor:<name>`.
  static String cursorKeyFor(String name) =>
      '$kQueueCursorPrefix${name.trim()}';

  static String _validated(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'queue name must not be empty');
    }
    return trimmed;
  }

  /// Names of all named queues (prefix stripped), in repository order.
  Future<List<String>> names() async {
    final all = await playlists.listNames();
    return [
      for (final name in all)
        if (name.startsWith(kQueueListPrefix) &&
            name.substring(kQueueListPrefix.length).isNotEmpty)
          name.substring(kQueueListPrefix.length),
    ];
  }

  /// Tracks of queue [name] in order (empty when missing).
  Future<List<Track>> entries(String name) =>
      playlists.entries(listNameFor(name));

  /// Replaces queue [name] with [tracks] and stores the cursor at
  /// [index]/[positionMs]. An empty list or out-of-range index clears
  /// the cursor key.
  Future<void> save(
    String name,
    List<Track> tracks, {
    int index = 0,
    int positionMs = 0,
  }) async {
    final trimmed = _validated(name);
    await playlists.replaceEntries(listNameFor(trimmed), tracks);
    final key = cursorKeyFor(trimmed);
    if (tracks.isEmpty || index < 0 || index >= tracks.length) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, encodeCursor(tracks[index].id, positionMs));
    }
  }

  /// Stores only the cursor of queue [name] (queue contents untouched).
  Future<void> saveCursor(String name, String trackId, int positionMs) =>
      prefs.setString(cursorKeyFor(name), encodeCursor(trackId, positionMs));

  /// The saved cursor of queue [name], or null.
  ({String id, int ms})? cursorFor(String name) =>
      decodeCursor(prefs.getString(cursorKeyFor(name)));

  /// Loads queue [name], or null when it has no entries.
  Future<SavedQueue?> load(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final tracks = await playlists.entries(listNameFor(trimmed));
    if (tracks.isEmpty) return null;
    final cursor = cursorFor(trimmed);
    var index = 0;
    if (cursor != null) {
      final found = tracks.indexWhere((t) => t.id == cursor.id);
      if (found >= 0) index = found;
    }
    return SavedQueue(
      tracks: tracks,
      index: index,
      positionMs: cursor?.ms ?? 0,
    );
  }

  /// Deletes queue [name] (list + cursor). Lists named `queue:<name>`
  /// are never the reserved likes/session lists, so deletion goes
  /// through. No-op semantics for a missing name.
  Future<void> delete(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    await playlists.deleteList(listNameFor(trimmed));
    await prefs.remove(cursorKeyFor(trimmed));
  }
}
