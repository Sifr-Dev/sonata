/// Catalog facade: one paginated browse interface over every
/// non-YouTube source — Internet Archive, Radio Browser, and the
/// user's personal OpenSubsonic server.
///
/// Provider wiring (by `Feed.provider`):
/// - `archive` → [ArchiveClient.search]
/// - `radio` → [RadioClient.browse]
/// - `server` → [SubsonicClient.search] with the config from
///   `loadServer` (null loader/config → [Failure.access])
/// - `youtube` is deliberately NOT here: the Discover UI wires
///   `YoutubeClient.searchSongs` directly (different paging shape).
/// - `jellyfin` is the documented extension point for the next
///   wave: add a `JellyfinClient`, a `loadJellyfin` loader, and a
///   `'jellyfin'` case below (tracks keep the `server:jellyfin:<id>`
///   id convention — see `Track.source`). Until then it falls into
///   the default case and throws [Failure.format].
library;

import 'package:dio/dio.dart';

import '../../core/errors.dart';
import '../../domain/track.dart';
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
        parseSubsonicSearch3,
        serverAuth,
        serverEndpoint,
        subsonicSalt;

/// A browse request: [query] text for [provider]
/// (`archive` | `radio` | `server`; `youtube`/`jellyfin` are not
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

  /// Page size every provider asks for.
  static const size = 20;

  /// Browses [feed] at [offset]. Transport errors surface as a
  /// thrown [Failure] via [problem]; malformed payloads throw
  /// [Failure.format]. Unknown providers (including `youtube` and
  /// `jellyfin`) throw [Failure.format] — see the library doc.
  Future<Page> browse(Feed feed, int offset) async {
    try {
      return await switch (feed.provider) {
        'archive' => _toPage(archive.search(feed.query, offset)),
        'radio' => _toPage(radio.browse(feed.query, offset)),
        'server' => _server(feed.query, offset),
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
}
