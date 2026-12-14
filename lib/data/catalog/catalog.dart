/// Catalog facade: one paginated browse interface over every
/// non-YouTube source — Internet Archive, Radio Browser, and the
/// user's personal OpenSubsonic and Jellyfin servers.
///
/// Provider wiring (by `Feed.provider`):
/// - `archive` → [ArchiveClient.search]
/// - `radio` → [RadioClient.browse]
/// - `server` → [SubsonicClient.search] with the config from
///   `loadServer` (null loader/config → [Failure.access])
/// - `jellyfin` → [JellyfinClient.searchItems] with the config
///   from `loadJellyfin` (null loader/config or unconfigured →
///   [Failure.access], zero traffic; tracks keep the
///   `server:jellyfin:<id>` id convention — see `Track.source`)
/// - `youtube` is deliberately NOT here: the Discover UI wires
///   `YoutubeClient.searchSongs` directly (different paging shape).
library;

import 'package:dio/dio.dart';

import '../../core/errors.dart';
import '../../domain/track.dart';
import '../jellyfin.dart';
import 'archive_client.dart';
import 'radio_client.dart';
import 'subsonic_client.dart';

export 'archive_client.dart'
    show
        ArchiveClient,
        ArchivePage,
        archiveDurationMs,
        pickArchiveAudioFile,
        trackFromArchiveMetadata;
export 'radio_client.dart' show RadioClient, RadioPage, parseRadioStations;
export 'subsonic_client.dart'
    show
        ServerConfig,
        SubsonicClient,
        SubsonicPage,
        SubsonicStore,
        parseSubsonicSearch3,
        serverAuth,
        serverEndpoint,
        subsonicSalt;
export '../jellyfin.dart'
    show
        JellyfinClient,
        JellyfinConfig,
        JellyfinStore,
        isJellyfinTrack,
        jellyfinItemIdOf,
        jellyfinTrackId,
        parseJellyfinAuth,
        parseJellyfinItems;

/// A browse request: [query] text for [provider]
/// (`archive` | `radio` | `server` | `jellyfin`; `youtube` is not
/// served here — see the library doc).
typedef Feed = ({String query, String provider});

/// One page of browse results: [tracks] kept, [next] the offset for
/// the following page, [more] whether another page may exist.
typedef Page = ({List<Track> tracks, int next, bool more});

/// Drops later tracks whose id was already seen (first wins).
/// Exported for UI reuse: providers can repeat rows across pages.
List<Track> unique(Iterable<Track> tracks) {
  final seen = <String>{};
  return tracks.where((t) => seen.add(t.id)).toList();
}

class Catalog {
  Catalog({
    required this.http,
    required this.archive,
    RadioClient? radio,
    SubsonicClient? subsonic,
    this.loadServer,
    this.loadJellyfin,
  }) : radio = radio ?? RadioClient(http),
       subsonic = subsonic ?? SubsonicClient(http);

  /// Shared transport, also used to build the default clients.
  final Dio http;

  final ArchiveClient archive;
  final RadioClient radio;
  final SubsonicClient subsonic;

  /// Supplies the personal-server config (secure storage) on demand.
  /// Null (or a loader returning null / an unconfigured config)
  /// makes the `server` feed throw [Failure.access] without any
  /// network traffic.
  final Future<ServerConfig?> Function()? loadServer;

  /// Supplies the Jellyfin config (secure storage) on demand. Null
  /// (or a loader returning null / an unconfigured config) makes
  /// the `jellyfin` feed throw [Failure.access] without any network
  /// traffic.
  final Future<JellyfinConfig?> Function()? loadJellyfin;

  /// Page size every provider asks for.
  static const size = 20;

  /// Browses [feed] at [offset]. Transport errors surface as a
  /// thrown [Failure] via [problem]; malformed payloads throw
  /// [Failure.format]. Unknown providers (including `youtube`)
  /// throw [Failure.format] — see the library doc.
  Future<Page> browse(Feed feed, int offset) async {
    try {
      return await switch (feed.provider) {
        'archive' => _toPage(archive.search(feed.query, offset)),
        'radio' => _toPage(radio.browse(feed.query, offset)),
        'server' => _server(feed.query, offset),
        'jellyfin' => _jellyfin(feed.query, offset),
        _ => throw Failure.format,
      };
    } on DioException catch (e) {
      throw problem(e);
    } on TypeError {
      throw Failure.format;
    }
  }

  /// Client pages share [Page]'s record shape; this re-wraps one
  /// so the switch branches have a single static type.
  Future<Page> _toPage(
    Future<({List<Track> tracks, int next, bool more})> page,
  ) async {
    final p = await page;
    return (tracks: p.tracks, next: p.next, more: p.more);
  }

  Future<Page> _server(String query, int offset) async {
    final config = await loadServer?.call();
    if (config == null ||
        config.serverUrl.trim().isEmpty ||
        config.user.isEmpty) {
      throw Failure.access;
    }
    final page = await subsonic.search(config, query, offset);
    return (tracks: page.tracks, next: page.next, more: page.more);
  }

  Future<Page> _jellyfin(String query, int offset) async {
    final config = await loadJellyfin?.call();
    if (config == null || !config.isConfigured) {
      throw Failure.access;
    }
    final tracks = await JellyfinClient(
      http,
      config,
    ).searchItems(query, startIndex: offset, limit: Catalog.size);
    return (
      tracks: tracks,
      next: offset + tracks.length,
      more: tracks.length == Catalog.size,
    );
  }
}
