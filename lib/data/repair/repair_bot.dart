/// MBID-based metadata repair bot (N8): tracks carrying a MusicBrainz
/// recording MBID in their persisted `mbids` room are looked up on
/// MusicBrainz, and authoritative metadata (title, artist, album,
/// album artist, duration) is diffed against the local row. A
/// [RepairProposal] carries the human-verifiable patches; applying
/// one upserts the repaired track (enrichment preserved).
///
/// MusicBrainz etiquette: descriptive User-Agent, sequential
/// requests throttled to ~1/second (the scan delays between calls).
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../../domain/track.dart';

final _uuidPattern = RegExp(
  r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
);

/// Extracts a recording MBID from [track]'s persisted `mbids` room.
///
/// The room may hold a bare UUID string, a JSON object (keys
/// `recording`/`track`/`recording_id`/`id`), a JSON array, or a
/// JSON-encoded string — the shapes the legacy importer preserved.
/// Returns null when nothing UUID-shaped is present.
String? recordingMbidOf(Track track) {
  final raw = track.mbids?.trim();
  if (raw == null || raw.isEmpty) return null;
  final direct = _uuidPattern.firstMatch(raw);
  // A bare UUID (or a string containing one) is authoritative enough;
  // prefer structured keys when the payload is a JSON object.
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      for (final key in const ['recording', 'track', 'recording_id', 'id']) {
        final value = decoded[key];
        if (value is String) {
          final match = _uuidPattern.firstMatch(value.trim());
          if (match != null) return match.group(0);
        }
      }
      return direct?.group(0);
    }
    if (decoded is List) {
      for (final entry in decoded) {
        if (entry is String) {
          final match = _uuidPattern.firstMatch(entry.trim());
          if (match != null) return match.group(0);
        }
        if (entry is Map) {
          for (final key in const ['recording', 'track', 'id']) {
            final value = entry[key];
            if (value is String) {
              final match = _uuidPattern.firstMatch(value.trim());
              if (match != null) return match.group(0);
            }
          }
        }
      }
      return direct?.group(0);
    }
    if (decoded is String) {
      return _uuidPattern.firstMatch(decoded.trim())?.group(0);
    }
  } catch (_) {
    // Not JSON: fall through to the bare-UUID scan below.
  }
  return direct?.group(0);
}

/// One field-level correction from a [RepairProposal].
typedef RepairPatch = ({String field, String from, String to});

/// Proposed corrections for one track, plus the repaired track.
class RepairProposal {
  const RepairProposal({
    required this.original,
    required this.repaired,
    required this.patches,
  });

  final Track original;
  final Track repaired;
  final List<RepairPatch> patches;

  @override
  String toString() =>
      'RepairProposal(${original.id}: ${patches.map((p) => '${p.field}: "${p.from}" -> "${p.to}"').join(', ')})';
}

/// MusicBrainz-backed metadata repair. All network failures degrade
/// to "no proposal for that track" — the bot never breaks the
/// library it is trying to fix.
class RepairBot {
  RepairBot({
    required this.http,
    this.delay = const Duration(seconds: 1),
    Future<void> Function(Duration)? sleeper,
  }) : _sleeper = sleeper ?? Future.delayed;

  final Dio http;

  /// Pause between MusicBrainz requests (1 req/s policy).
  final Duration delay;
  final Future<void> Function(Duration) _sleeper;

  static const _userAgent = 'Sonata/1.0 (repair-bot; music player)';

  /// True when [track] carries a usable recording MBID.
  bool isCandidate(Track track) => recordingMbidOf(track) != null;

  /// Looks up [track]'s recording on MusicBrainz and diffs it.
  /// Returns null when the track has no MBID, the lookup fails, or
  /// the local metadata already matches.
  Future<RepairProposal?> propose(Track track) async {
    final mbid = recordingMbidOf(track);
    if (mbid == null) return null;
    final Map<String, dynamic> body;
    try {
      final response = await http.get<Map<String, dynamic>>(
        'https://musicbrainz.org/ws/2/recording/$mbid',
        queryParameters: const {
          'inc': 'artist-credits+releases',
          'fmt': 'json',
        },
        options: Options(
          headers: {'User-Agent': _userAgent},
          responseType: ResponseType.json,
        ),
      );
      final data = response.data;
      if (data == null) return null;
      body = data;
    } catch (_) {
      return null;
    }

    final title = body['title'] as String?;
    final artist = _artistCreditText(body['artist-credit']);
    final releases = body['releases'];
    final album = releases is List && releases.isNotEmpty
        ? (releases.first as Map)['title'] as String?
        : null;
    final length = body['length'];
    final ms = length is num ? length.toInt() : null;

    final patches = <RepairPatch>[];
    void consider(String field, String? remote, String local) {
      if (remote == null || remote.isEmpty || remote == local) return;
      patches.add((field: field, from: local, to: remote));
    }

    consider('title', title, track.title);
    consider('artist', artist, track.artist);
    consider('album', album, track.album);
    consider('albumArtist', artist, track.albumArtist);
    if (ms != null && ms > 0 && track.ms > 0 && ms != track.ms) {
      patches.add((field: 'ms', from: '${track.ms}', to: '$ms'));
    }
    if (patches.isEmpty) return null;

    return RepairProposal(
      original: track,
      repaired: track.copyWith(
        title: title?.isNotEmpty == true ? title : null,
        artist: artist?.isNotEmpty == true ? artist : null,
        album: album?.isNotEmpty == true ? album : null,
        albumArtist: artist?.isNotEmpty == true ? artist : null,
        ms: ms != null && ms > 0 ? ms : null,
      ),
      patches: patches,
    );
  }

  /// Scans [tracks] sequentially (throttled by [delay]) and returns
  /// a proposal per repairable track. [onProgress] reports
  /// `(examined, candidates)` after each candidate lookup.
  Future<List<RepairProposal>> scan(
    List<Track> tracks, {
    void Function(int examined, int candidates)? onProgress,
  }) async {
    final proposals = <RepairProposal>[];
    var examined = 0;
    var first = true;
    for (final track in tracks) {
      if (!isCandidate(track)) continue;
      if (!first && delay > Duration.zero) await _sleeper(delay);
      first = false;
      examined++;
      final proposal = await propose(track);
      if (proposal != null) proposals.add(proposal);
      onProgress?.call(examined, proposals.length);
    }
    return proposals;
  }
}

String? _artistCreditText(Object? credit) {
  if (credit is! List || credit.isEmpty) return null;
  final buffer = StringBuffer();
  for (final entry in credit) {
    if (entry is! Map) continue;
    final artist = entry['artist'];
    final name = artist is Map ? artist['name'] as String? : null;
    if (name != null && name.isNotEmpty) buffer.write(name);
    final join = entry['joinphrase'] as String?;
    if (join != null) buffer.write(join);
  }
  final text = buffer.toString().trim();
  return text.isEmpty ? null : text;
}
