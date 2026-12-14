import 'lyrics.dart';

typedef Verse = ({int ms, String text});

/// Legacy line view over [parseEnhancedLrc]: timed lines (word tags and
/// voice/background prefixes already stripped by the enhanced parser)
/// sorted by timestamp, or — when nothing is timed — the whole body as a
/// single untimed verse, exactly as before.
List<Verse> parseLyrics(String body) {
  final timed = <Verse>[
    for (final line in parseEnhancedLrc(body))
      if (!line.untimed && line.text.isNotEmpty)
        (ms: line.startMs, text: line.text),
  ];
  if (timed.isEmpty) return [(ms: -1, text: body)];
  return timed..sort((a, b) => a.ms.compareTo(b.ms));
}
