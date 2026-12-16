/// Rebuilt Lyrics screen: LRCLIB body (Drift-cached), synced
/// karaoke lines following the playhead, tap a timed line to seek.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../data/db/repositories.dart';
import '../data/lyrics_client.dart';
import '../domain/lyrics.dart';
import '../domain/track.dart';
import 'app.dart' show isArabicLocale;
import 'control_wheel.dart' show ThumbBackButton;

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// LRCLIB client (overridable in tests).
final lyricsClientProvider = Provider<LyricsClient>(
  (ref) => LyricsClient(
    Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
      ),
    ),
  ),
);

/// Lyrics body for [track]: cache first, then LRCLIB (cached back).
final lyricsProvider = FutureProvider.autoDispose.family<String?, Track>((
  ref,
  track,
) async {
  final repository = ref.watch(lyricsRepositoryProvider);
  final cached = await repository.get(track.id);
  if (cached != null && cached.body.trim().isNotEmpty) return cached.body;
  final body = await ref.watch(lyricsClientProvider).fetchBody(track);
  if (body != null) {
    try {
      await repository.put(
        LyricsData(
          trackId: track.id,
          body: body,
          source: 'lrclib',
          fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {
      // Best-effort cache write.
    }
  }
  return body;
});

/// Full-screen synced lyrics for [track] (or the current track).
class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({super.key, this.track});

  final Track? track;

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView> {
  final ScrollController _scroll = ScrollController();
  int _lastHighlighted = -1;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToLine(int index) {
    if (!_scroll.hasClients) return;
    final target = (index * 56.0 - 120).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final conductor = ref.watch(conductorProvider);
    final track = widget.track ?? conductor.current;
    if (track == null) {
      return Scaffold(
        appBar: AppBar(title: Text(_tr(arabic, 'Lyrics', 'الكلمات'))),
        body: Center(
          child: Text(_tr(arabic, 'Nothing playing', 'لا شيء يعمل الآن')),
        ),
      );
    }
    final body = ref.watch(lyricsProvider(track));
    return Scaffold(
      appBar: AppBar(
        title: Text(_tr(arabic, 'Lyrics', 'الكلمات')),
        actions: [
          IconButton(
            tooltip: _tr(arabic, 'Edit lyrics', 'تحرير الكلمات'),
            onPressed: () => context.push('/lyrics/edit', extra: track),
            icon: const Icon(Icons.edit_rounded),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(24),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '${track.title} — ${track.artist}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          body.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _tr(arabic, 'Could not load lyrics.', 'تعذّر تحميل الكلمات.'),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            data: (text) {
              if (text == null || text.trim().isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _tr(
                        arabic,
                        'No lyrics found for this track.',
                        'لم يتم العثور على كلمات لهذا المقطع.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }
              final lines = parseEnhancedLrc(text);
              final timed = lines.where((l) => !l.untimed).toList();
              if (timed.isEmpty) {
                return ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    for (final line in lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          line.text,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      ),
                  ],
                );
              }
              final isCurrentTrack = conductor.current?.id == track.id;
              return StreamBuilder<Duration>(
                stream: conductor.positionStream,
                initialData: conductor.engine.position,
                builder: (context, snapshot) {
                  final posMs = snapshot.data?.inMilliseconds ?? 0;
                  var active = 0;
                  for (var i = 0; i < timed.length; i++) {
                    if (posMs >= timed[i].startMs) active = i;
                  }
                  if (active != _lastHighlighted) {
                    _lastHighlighted = active;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _scrollToLine(active);
                    });
                  }
                  final theme = Theme.of(context);
                  return ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 32,
                    ),
                    itemCount: timed.length,
                    itemBuilder: (context, i) {
                      final line = timed[i];
                      final isActive = i == active;
                      return InkWell(
                        onTap: isCurrentTrack
                            ? () => conductor.seek(
                                Duration(milliseconds: line.startMs),
                              )
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Text(
                            line.text,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              color: isActive
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                              fontWeight: isActive ? FontWeight.w700 : null,
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
          const ThumbBackButton(),
        ],
      ),
    );
  }
}
