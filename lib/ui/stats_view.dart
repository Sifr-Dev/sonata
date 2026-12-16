/// Listening stats (Wave-6 exceed): totals, top tracks/artists/
/// genres and recent plays over a selectable range, computed
/// from listen aggregates. Pure helpers + one-thumb page.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../domain/track.dart';
import 'app.dart' show isArabicLocale;
import 'control_wheel.dart' show ThumbBackButton;
import 'track_tile.dart' show SongTile;

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Totals over [records]: (plays, listening seconds, unique tracks).
({int plays, int seconds, int unique}) statsTotals(List<ListenRecord> records) {
  var plays = 0;
  var seconds = 0;
  for (final r in records) {
    plays += r.count;
    seconds += r.seconds;
  }
  return (plays: plays, seconds: seconds, unique: records.length);
}

List<({String name, int plays})> _topByPlays(
  List<ListenRecord> records,
  String Function(Track track) keyOf,
  int n,
) {
  final counts = <String, int>{};
  for (final r in records) {
    final key = keyOf(r.track).trim();
    if (key.isEmpty) continue;
    counts[key] = (counts[key] ?? 0) + r.count;
  }
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final byPlays = b.value.compareTo(a.value);
      if (byPlays != 0) return byPlays;
      return a.key.toLowerCase().compareTo(b.key.toLowerCase());
    });
  return [for (final e in entries.take(n)) (name: e.key, plays: e.value)];
}

/// Play-weighted top artists.
List<({String name, int plays})> topStatsArtists(
  List<ListenRecord> records,
  int n,
) => _topByPlays(records, (t) => t.artist, n);

/// Play-weighted top genres.
List<({String name, int plays})> topStatsGenres(
  List<ListenRecord> records,
  int n,
) => _topByPlays(records, (t) => t.genre, n);

/// Most recently played records first.
List<ListenRecord> recentStatsRecords(List<ListenRecord> records, int n) {
  final sorted = [...records]..sort((a, b) => b.lastMs.compareTo(a.lastMs));
  return sorted.take(n).toList();
}

/// Listening-time label: hours with one decimal, else minutes.
String statsListeningLabel(int seconds, {required bool arabic}) {
  if (seconds >= 3600) {
    final hours = (seconds / 3600).toStringAsFixed(1);
    return arabic ? '$hours ساعة' : '$hours hours';
  }
  final minutes = (seconds / 60).round();
  return arabic ? '$minutes دقيقة' : '$minutes minutes';
}

class StatsView extends ConsumerStatefulWidget {
  const StatsView({super.key});

  @override
  ConsumerState<StatsView> createState() => _StatsViewState();
}

class _StatsViewState extends ConsumerState<StatsView> {
  int _days = 0;

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final records = ref.watch(historyProvider(_days)).value ?? const [];
    final totals = statsTotals(records);
    final topTracks = records.take(20).toList();
    final artists = topStatsArtists(records, 5);
    final genres = topStatsGenres(records, 5);
    final recent = recentStatsRecords(records, 10);
    final theme = Theme.of(context);

    Widget statCard(String label, String value, IconData icon) => Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          child: Column(
            children: [
              Icon(icon),
              const SizedBox(height: 6),
              Text(
                value,
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );

    Widget rankedList(String title, List<({String name, int plays})> rows) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
            for (final row in rows)
              ListTile(
                leading: const Icon(Icons.leaderboard_rounded),
                title: Text(
                  row.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Text('${row.plays}'),
              ),
          ],
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(_tr(arabic, 'Your stats', 'إحصاءاتك')),
        actions: [
          IconButton(
            tooltip: _tr(arabic, 'Open Studio', 'افتح الاستوديو'),
            onPressed: () => context.go('/studio'),
            icon: const Icon(Icons.auto_awesome_rounded),
          ),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.only(bottom: 96),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final option in const [
                      (days: 0, en: 'All time', ar: 'كل الوقت'),
                      (days: 7, en: '7 days', ar: '٧ أيام'),
                      (days: 30, en: '30 days', ar: '٣٠ يوماً'),
                    ])
                      ChoiceChip(
                        label: Text(arabic ? option.ar : option.en),
                        selected: _days == option.days,
                        onSelected: (_) => setState(() => _days = option.days),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: Row(
                  children: [
                    statCard(
                      _tr(arabic, 'Plays', 'تشغيلات'),
                      '${totals.plays}',
                      Icons.play_arrow_rounded,
                    ),
                    const SizedBox(width: 8),
                    statCard(
                      _tr(arabic, 'Listening', 'استماع'),
                      statsListeningLabel(totals.seconds, arabic: arabic),
                      Icons.schedule_rounded,
                    ),
                    const SizedBox(width: 8),
                    statCard(
                      _tr(arabic, 'Tracks played', 'مقاطع مشغّلة'),
                      '${totals.unique}',
                      Icons.music_note_rounded,
                    ),
                  ],
                ),
              ),
              if (records.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    _tr(
                      arabic,
                      'No listening history in this range yet.',
                      'لا سجل استماع في هذا النطاق بعد.',
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge,
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                  child: Text(
                    _tr(arabic, 'Top tracks', 'أفضل المقاطع'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                for (var i = 0; i < topTracks.length; i++)
                  SongTile(
                    track: topTracks[i].track,
                    tracks: [for (final r in topTracks) r.track],
                    index: i,
                  ),
                if (artists.isNotEmpty)
                  rankedList(
                    _tr(arabic, 'Top artists', 'أفضل الفنانين'),
                    artists,
                  ),
                if (genres.isNotEmpty)
                  rankedList(_tr(arabic, 'Top genres', 'أفضل الأنواع'), genres),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                  child: Text(
                    _tr(arabic, 'Recently played', 'شُغّل حديثاً'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                for (final r in recent)
                  ListTile(
                    leading: const Icon(Icons.history_rounded),
                    title: Text(
                      r.track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${r.track.artist} · ${r.count}×',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(() {
                      final d = DateTime.fromMillisecondsSinceEpoch(r.lastMs);
                      return '${d.day}/${d.month}';
                    }()),
                  ),
              ],
            ],
          ),
          const ThumbBackButton(),
        ],
      ),
    );
  }
}
