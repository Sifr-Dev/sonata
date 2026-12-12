typedef Verse = ({int ms, String text});

List<Verse> parseLyrics(String body) {
  final stamps = RegExp(r'\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]');
  final timed = <Verse>[];
  for (final line in body.split('\n')) {
    final text = line.replaceAll(stamps, '').trim();
    for (final m in stamps.allMatches(line)) {
      final ms =
          60000 * int.parse(m[1]!) +
          1000 * int.parse(m[2]!) +
          int.parse((m[3] ?? '').padRight(3, '0'));
      if (text.isNotEmpty) timed.add((ms: ms, text: text));
    }
  }
  if (timed.isEmpty) return [(ms: -1, text: body)];
  return timed..sort((a, b) => a.ms.compareTo(b.ms));
}
