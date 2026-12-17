/// Pure parsers for SNBK restore sections: listens aggregates and
/// lyrics, tolerant to malformed rows (clamped/skipped) so a hand-edited
/// or older backup cannot crash or poison the database.
library;

/// One restored per-track listen aggregate.
class RestoredListenAgg {
  const RestoredListenAgg({
    required this.trackId,
    required this.count,
    required this.seconds,
    required this.lastMs,
  });

  final String trackId;
  final int count;
  final int seconds;
  final int lastMs;

  @override
  bool operator ==(Object other) =>
      other is RestoredListenAgg &&
      other.trackId == trackId &&
      other.count == count &&
      other.seconds == seconds &&
      other.lastMs == lastMs;

  @override
  int get hashCode => Object.hash(trackId, count, seconds, lastMs);
}

int _intValue(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim()) ?? 0;
  return 0;
}

/// Parses a `listens` backup section (`trackId -> {count, seconds,
/// lastMs}`) into clamped rows. Entries with empty ids or non-positive
/// counts are skipped; counts cap at 10000 and seconds at 10 years.
List<RestoredListenAgg> parseRestoredListens(Object? section) {
  if (section is! Map) return const [];
  final out = <RestoredListenAgg>[];
  for (final entry in section.entries) {
    final trackId = '${entry.key}'.trim();
    if (trackId.isEmpty) continue;
    final payload = entry.value;
    if (payload is! Map) continue;
    final count = _intValue(payload['count']).clamp(0, 10000);
    if (count <= 0) continue;
    final seconds = _intValue(payload['seconds']).clamp(0, 315360000);
    final lastMs = _intValue(payload['lastMs']).clamp(0, 1 << 52);
    out.add(
      RestoredListenAgg(
        trackId: trackId,
        count: count,
        seconds: seconds,
        lastMs: lastMs,
      ),
    );
  }
  return out;
}

/// Parses a `lyrics` backup section (`trackId -> body`) into a map of
/// non-empty ids to non-empty bodies (empty bodies skipped).
Map<String, String> parseRestoredLyrics(Object? section) {
  if (section is! Map) return const {};
  final out = <String, String>{};
  for (final entry in section.entries) {
    final trackId = '${entry.key}'.trim();
    final body = entry.value;
    if (trackId.isEmpty || body is! String || body.trim().isEmpty) continue;
    out[trackId] = body;
  }
  return out;
}
