import 'package:shared_preferences/shared_preferences.dart';

import '../data/library.dart';
import '../domain/track.dart';

/// Persistent named playback queues (Wave 3, Musicolet/OuterTune pattern).
///
/// Storage format:
/// - Tracks live in a [Library] list named `queue:<name>`
///   ([Library.save] / [Library.lists] / [Library.delete]); entry order is
///   the queue order, de-duplicated by track id via [unique].
/// - The per-queue resume cursor lives in preferences under
///   `queuecursor:<name>` with the same `trackId|positionMs` value format
///   as the active session's `cursor` key used by `Conductor.restore`.
///   [load] parses it at the last `|`, so track ids containing `|` still
///   resolve (the existing restore split cannot).
///
/// The active session queue is untouched: [Library.session] (`@queue`)
/// plus the `cursor` pref remain owned by `Conductor._persist`/`restore`.
/// A named queue is a snapshot — [loadQueue] in `Conductor` copies it into
/// the active session via `start`, and [Conductor.saveQueueAs] snapshots
/// the active session back out. Listening progress does not continuously
/// update a named queue's cursor; re-save it to refresh the resume point.
///
/// Names are validated by [validateName] in every name-taking method:
/// control characters are stripped and the name is trimmed, after which
/// it must be non-empty and at most [maxNameLength] characters, otherwise
/// an [ArgumentError] is thrown. List names are case-insensitive in
/// [Library] (`COLLATE NOCASE`), so lookups resolve the stored casing and
/// use it for the cursor key as well.
class QueueStore {
  QueueStore(this.library, this.prefs);

  final Library library;
  final SharedPreferences prefs;

  /// Prefix of the [Library] list holding a named queue's tracks.
  static const prefix = 'queue:';

  /// Prefix of the preferences key holding a named queue's resume cursor.
  static const cursorPrefix = 'queuecursor:';

  /// Maximum length of a (cleaned) queue name.
  static const maxNameLength = 40;

  static final _controlChars = RegExp(r'[\x00-\x1F\x7F-\x9F]');

  /// Cleans [name] (strips control characters, trims) and returns it.
  ///
  /// Throws [ArgumentError] when the cleaned name is empty or longer
  /// than [maxNameLength] characters.
  static String validateName(String name) {
    final clean = name.replaceAll(_controlChars, '').trim();
    if (clean.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Queue name must not be empty');
    }
    if (clean.length > maxNameLength) {
      throw ArgumentError.value(
        name,
        'name',
        'Queue name must be at most $maxNameLength characters',
      );
    }
    return clean;
  }

  static String _listName(String clean) => '$prefix$clean';

  String _cursorKey(String clean) => '$cursorPrefix$clean';

  /// Stored list key for [clean] (case-insensitive, matching [Library]'s
  /// `COLLATE NOCASE`), or null when no such named queue exists.
  Future<String?> _storedListName(String clean) async {
    final wanted = _listName(clean).toLowerCase();
    for (final key in (await library.lists()).keys) {
      if (key.toLowerCase() == wanted) return key;
    }
    return null;
  }

  /// Names of all saved queues (without the `queue:` prefix), in stored
  /// order. The active session list ([Library.session]) and ordinary
  /// playlists are excluded.
  Future<List<String>> names() async {
    return [
      for (final key in (await library.lists()).keys)
        if (key.startsWith(prefix) &&
            key != Library.session &&
            key.length > prefix.length)
          key.substring(prefix.length),
    ];
  }

  /// Whether a queue named [name] exists. Throws [ArgumentError] on an
  /// invalid name (see [validateName]).
  Future<bool> exists(String name) async {
    final clean = validateName(name);
    return await _storedListName(clean) != null;
  }

  /// Saves [tracks] as the named queue [name], replacing any previous
  /// queue of that name (de-duplicated by track id, order preserved).
  ///
  /// [currentId] and [positionMs] become the queue's resume cursor. When
  /// [currentId] is omitted, the cursor defaults to the first track;
  /// when [tracks] is empty, any previous cursor is removed. A negative
  /// [positionMs] is clamped to 0. Throws [ArgumentError] on an invalid
  /// name (see [validateName]).
  Future<void> save(
    String name,
    List<Track> tracks, {
    String? currentId,
    int positionMs = 0,
  }) async {
    final clean = validateName(name);
    final deduped = unique(tracks);
    final stored = await _storedListName(clean) ?? _listName(clean);
    final actualClean = stored.substring(prefix.length);
    await library.save(stored, deduped);
    final cursorId = currentId ?? (deduped.isEmpty ? null : deduped.first.id);
    if (cursorId == null) {
      await prefs.remove(_cursorKey(actualClean));
    } else {
      await prefs.setString(
        _cursorKey(actualClean),
        '$cursorId|${positionMs < 0 ? 0 : positionMs}',
      );
    }
  }

  /// Loads the named queue [name], or null when it does not exist.
  ///
  /// `index` is the position of the cursor's track (0 when the cursor is
  /// missing, malformed, or names a track no longer in the queue).
  /// `positionMs` mirrors `Conductor.restore`: it is the stored cursor
  /// position only when that track is found, is not live, and the
  /// position is within the track's known duration; otherwise 0.
  /// An existing but empty queue loads as an empty track list.
  /// Throws [ArgumentError] on an invalid name (see [validateName]).
  Future<({List<Track> tracks, int index, int positionMs})?> load(
    String name,
  ) async {
    final clean = validateName(name);
    final all = await library.lists();
    String? stored;
    final wanted = _listName(clean).toLowerCase();
    for (final key in all.keys) {
      if (key.toLowerCase() == wanted) {
        stored = key;
        break;
      }
    }
    if (stored == null) return null;
    final tracks = all[stored] ?? const <Track>[];
    final actualClean = stored.substring(prefix.length);
    final cursor = prefs.getString(_cursorKey(actualClean)) ?? '';
    final pipe = cursor.lastIndexOf('|');
    final cursorId = pipe >= 0 ? cursor.substring(0, pipe) : cursor;
    final ms = pipe >= 0 ? (int.tryParse(cursor.substring(pipe + 1)) ?? 0) : 0;
    final i = cursorId.isEmpty
        ? -1
        : tracks.indexWhere((t) => t.id == cursorId);
    if (i < 0) return (tracks: tracks, index: 0, positionMs: 0);
    final track = tracks[i];
    final position = !track.live && ms > 0 && ms < track.ms ? ms : 0;
    return (tracks: tracks, index: i, positionMs: position);
  }

  /// Deletes the named queue [name]: both its [Library] list and its
  /// resume-cursor preference. Throws [ArgumentError] on an invalid name
  /// (see [validateName]).
  Future<void> delete(String name) async {
    final clean = validateName(name);
    final stored = await _storedListName(clean);
    await library.delete(_listName(clean));
    await prefs.remove(_cursorKey(clean));
    final actual = stored?.substring(prefix.length);
    if (actual != null && actual != clean) {
      await prefs.remove(_cursorKey(actual));
    }
  }
}
