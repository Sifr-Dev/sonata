/// Android Auto browse tree + track lookup helpers for the Conductor.
///
/// Node ids (stable — Android Auto caches them):
///
/// * `''` / `'root'` — folders: Recently played, Favourites, All device
///   music, then one folder per playlist (`list:<name>`, the live
///   session list excluded; Favourites duplicates the likes shelf
///   node, so the `♥` list is not repeated as a shelf).
/// * `'recent'` / `'fav'` / `'device'` / `'list:<name>'` — playable
///   track items.
/// * anything else — a track id; browses to itself when resolvable.
///
/// Playable items carry the [Track.id] as their media id, so
/// `playFromMediaId` resolves through [AutoBrowse.findTrack] (direct
/// byId, then playlist entries, then the available library, then an
/// FTS/song search fallback).
library;

import 'package:audio_service/audio_service.dart';

import '../data/db/repositories.dart';
import 'queue_store.dart' show kQueueListPrefix;
import '../domain/track.dart';

/// Root node id.
const String kBrowseRoot = 'root';

/// Recently-played node id.
const String kBrowseRecent = 'recent';

/// Favourites (likes list) node id.
const String kBrowseFav = 'fav';

/// All-device-music node id.
const String kBrowseDevice = 'device';

/// Playlist node id prefix: `list:<listName>`.
const String kBrowseListPrefix = 'list:';

/// Cap on items returned for one browse node (keeps Auto payloads sane).
const int kBrowseLimit = 500;

/// The repositories [AutoBrowse] needs, bundled for the top-level
/// [browseChildren]/[findTrack] helpers.
class BrowseRepos {
  const BrowseRepos({
    required this.tracks,
    required this.playlists,
    required this.listens,
  });

  final TrackRepository tracks;
  final PlaylistRepository playlists;
  final ListenRepository listens;
}

/// Artwork for media items: https only (native/notification loaders
/// cannot fetch `content://` art reliably through this path).
Uri? httpsArtUri(String art) {
  if (!art.startsWith('https://')) return null;
  return Uri.tryParse(art);
}

/// [MediaItem] for a playable [Track] (its id is the media id).
MediaItem mediaItemFromTrack(Track track, {bool playable = true}) => MediaItem(
  id: track.id,
  title: track.title.isNotEmpty ? track.title : track.id,
  artist: track.artist.isNotEmpty ? track.artist : null,
  album: track.album.isNotEmpty ? track.album : null,
  albumArtist: track.albumArtist.isNotEmpty ? track.albumArtist : null,
  genre: track.genre.isNotEmpty ? track.genre : null,
  duration: track.ms > 0 ? Duration(milliseconds: track.ms) : null,
  artUri: httpsArtUri(track.art),
  playable: playable,
  isLive: track.isLive,
);

/// A non-playable folder [MediaItem] for node [id].
MediaItem browseFolderItem(String id, String title, {String? subtitle}) =>
    MediaItem(id: id, title: title, displaySubtitle: subtitle, playable: false);

/// Display title of a playlist shelf: `queue:<name>` lists read as
/// `<name>`, everything else as-is.
String browseShelfTitle(String listName) =>
    listName.startsWith(kQueueListPrefix)
    ? listName.substring(kQueueListPrefix.length)
    : listName;

/// Android Auto browse + lookup over the library repositories.
class AutoBrowse {
  AutoBrowse({
    required this.tracks,
    required this.playlists,
    required this.listens,
  });

  factory AutoBrowse.fromRepos(BrowseRepos repos) => AutoBrowse(
    tracks: repos.tracks,
    playlists: repos.playlists,
    listens: repos.listens,
  );

  final TrackRepository tracks;
  final PlaylistRepository playlists;
  final ListenRepository listens;

  /// Children of [parentId] (see the file doc for the node scheme).
  Future<List<MediaItem>> browseChildren(String parentId) async {
    final id = parentId.trim();
    if (id.isEmpty || id == kBrowseRoot) {
      final names = await playlists.listNames();
      return [
        browseFolderItem(kBrowseRecent, 'Recently played'),
        browseFolderItem(kBrowseFav, 'Favourites'),
        browseFolderItem(kBrowseDevice, 'All device music'),
        for (final name in names)
          if (name != kSessionList && name != kLikesList)
            browseFolderItem('$kBrowseListPrefix$name', browseShelfTitle(name)),
      ];
    }
    if (id == kBrowseRecent ||
        id == kBrowseFav ||
        id == kBrowseDevice ||
        id.startsWith(kBrowseListPrefix)) {
      final nodeTracks = await tracksForNode(id);
      return [
        for (final t in nodeTracks.take(kBrowseLimit)) mediaItemFromTrack(t),
      ];
    }
    final track = await findTrack(id);
    return track == null ? const [] : [mediaItemFromTrack(track)];
  }

  /// Tracks backing a browse node: the folder nodes resolve to their
  /// track lists; a track id resolves to itself; unknown ids to empty.
  Future<List<Track>> tracksForNode(String parentId) async {
    final id = parentId.trim();
    if (id == kBrowseRecent) {
      final aggregates = await listens.aggregates(limit: kBrowseLimit);
      final sorted = [...aggregates]
        ..sort((a, b) {
          final byLast = b.lastMs.compareTo(a.lastMs);
          return byLast != 0 ? byLast : b.count.compareTo(a.count);
        });
      final recent = <Track>[];
      for (final agg in sorted) {
        final track = await tracks.byId(agg.trackId);
        if (track != null) recent.add(track);
      }
      return recent;
    }
    if (id == kBrowseFav) {
      return (await playlists.entries(kLikesList)).take(kBrowseLimit).toList();
    }
    if (id == kBrowseDevice) {
      return (await tracks.available()).take(kBrowseLimit).toList();
    }
    if (id.startsWith(kBrowseListPrefix)) {
      final name = id.substring(kBrowseListPrefix.length);
      if (name.isEmpty) return const [];
      return (await playlists.entries(name)).take(kBrowseLimit).toList();
    }
    final track = await findTrack(id);
    return track == null ? const [] : [track];
  }

  /// Exact-id lookup with fallbacks, in order:
  /// 1. [TrackRepository.byId] (device `content://`, `youtube:…`,
  ///    `server:…`, `radio:…`, `archive:…` ids all hit here);
  /// 2. playlist entries (every list except the live session);
  /// 3. the available library;
  /// 4. FTS song search — first hit wins (only reached when every
  ///    exact lookup missed, e.g. a bare title-ish media id).
  Future<Track?> findTrack(String id) async {
    final query = id.trim();
    if (query.isEmpty) return null;
    final direct = await tracks.byId(query);
    if (direct != null) return direct;
    for (final name in await playlists.listNames()) {
      if (name == kSessionList) continue;
      for (final track in await playlists.entries(name)) {
        if (track.id == query) return track;
      }
    }
    for (final track in await tracks.available()) {
      if (track.id == query) return track;
    }
    try {
      final hits = await tracks.searchFts(query);
      if (hits.isNotEmpty) return hits.first;
    } catch (_) {
      // Search is a best-effort fallback; a miss is just a miss.
    }
    return null;
  }

  /// Track for a `playFromUri` uri: exact byId on the whole uri string,
  /// a YouTube watch `?v=` id, the last path segment, then the
  /// [findTrack] fallback chain on the full string.
  Future<Track?> findTrackByUri(Uri uri) async {
    final direct = await tracks.byId(uri.toString());
    if (direct != null) return direct;
    final videoId = uri.queryParameters['v'];
    if (videoId != null && videoId.isNotEmpty) {
      final youtubeTrack = await tracks.byId('youtube:$videoId');
      if (youtubeTrack != null) return youtubeTrack;
    }
    if (uri.pathSegments.isNotEmpty) {
      final last = uri.pathSegments.last;
      if (last.isNotEmpty) {
        final bySegment = await tracks.byId(last);
        if (bySegment != null) return bySegment;
        final decoded = Uri.decodeComponent(last);
        if (decoded != last) {
          final byDecoded = await tracks.byId(decoded);
          if (byDecoded != null) return byDecoded;
        }
      }
    }
    return findTrack(uri.toString());
  }

  /// Track for a `playFromSearch` query: FTS first hit, else a
  /// case-insensitive substring match over title/artist/album of the
  /// available library.
  Future<Track?> findTrackBySearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return null;
    try {
      final hits = await tracks.searchFts(q);
      if (hits.isNotEmpty) return hits.first;
    } catch (_) {
      // Fall through to the substring scan.
    }
    final needle = q.toLowerCase();
    for (final track in await tracks.available()) {
      if (track.title.toLowerCase().contains(needle) ||
          track.artist.toLowerCase().contains(needle) ||
          track.album.toLowerCase().contains(needle)) {
        return track;
      }
    }
    return null;
  }
}

/// Top-level [AutoBrowse.browseChildren] over [repos].
Future<List<MediaItem>> browseChildren(BrowseRepos repos, String parentId) =>
    AutoBrowse.fromRepos(repos).browseChildren(parentId);

/// Top-level [AutoBrowse.findTrack] over [repos].
Future<Track?> findTrack(BrowseRepos repos, String id) =>
    AutoBrowse.fromRepos(repos).findTrack(id);
