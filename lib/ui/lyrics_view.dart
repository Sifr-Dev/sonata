/// Rebuilt Lyrics screen: LRCLIB body (Drift-cached), synced
/// karaoke lines following the playhead, tap a timed line to seek.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/errors.dart' show Failure, problem;
import '../core/providers.dart';
import '../data/db/repositories.dart';
import '../data/local_lyrics.dart';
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

/// Embedded tags + sidecar `.lrc` reader (overridable in tests).
final embeddedTagsReaderProvider = Provider<EmbeddedTagsReader>(
  (ref) => const MethodChannelEmbeddedTagsReader(),
);

/// Resolution outcome for [lyricsProvider]: the body (null when none)
/// and whether the network lookup failed offline (so the UI can show an
/// offline-specific hint instead of claiming the track has no lyrics).
class LyricsLookup {
  const LyricsLookup({this.body, this.offline = false});

  final String? body;
  final bool offline;

  bool get hasBody => body != null && body!.trim().isNotEmpty;
}

/// Lyrics body for [track], offline-first: cache → embedded tag
/// lyrics → sibling `.lrc` sidecar → LRCLIB (cached back). Local
/// sources never touch the network.
final lyricsProvider = FutureProvider.autoDispose.family<LyricsLookup, Track>((
  ref,
  track,
) async {
  // Resolve all dependencies synchronously before the first await:
  // ref.watch after an await re-triggers provider rebuilds.
  final repository = ref.watch(lyricsRepositoryProvider);
  final tagsReader = ref.watch(embeddedTagsReaderProvider);
  final client = ref.watch(lyricsClientProvider);
  final cached = await repository.get(track.id);
  if (cached != null && cached.body.trim().isNotEmpty) {
    return LyricsLookup(body: cached.body);
  }

  Future<void> cacheBody(String body, String source) async {
    try {
      await repository.put(
        LyricsData(
          trackId: track.id,
          body: body,
          source: source,
          fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {
      // Best-effort cache write.
    }
  }

  // 1) Embedded tag lyrics (works fully offline).
  EmbeddedTags? tags;
  try {
    tags = await tagsReader.read(track);
  } catch (_) {
    tags = null;
  }
  final embedded = cleanEmbeddedLyrics(tags?.lyrics);
  if (embedded != null) {
    await cacheBody(embedded, 'embedded');
    return LyricsLookup(body: embedded);
  }

  // 2) Sibling `.lrc` sidecar (native result first, then dart:io).
  final sidecarNative = cleanEmbeddedLyrics(tags?.sidecarLyrics);
  if (sidecarNative != null) {
    await cacheBody(sidecarNative, 'sidecar');
    return LyricsLookup(body: sidecarNative);
  }
  if (track.path.trim().isNotEmpty) {
    final sidecar = await readSidecarLrcFromPath(track.path);
    if (sidecar != null) {
      await cacheBody(sidecar, 'sidecar');
      return LyricsLookup(body: sidecar);
    }
  }

  // 3) LRCLIB network fetch (cached back). Network failures are a
  // normal outcome (offline flag), never a thrown provider error —
  // Riverpod 3 would auto-retry a failed provider forever.
  try {
    final body = await client.fetchBody(track);
    if (body != null) await cacheBody(body, 'lrclib');
    return LyricsLookup(body: body);
  } catch (e) {
    final failure = problem(e);
    final offline = failure == Failure.offline || failure == Failure.timeout;
    return LyricsLookup(offline: offline);
  }
}, retry: (_, _) => null);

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
            error: (e, _) {
              final offline = e == Failure.offline || e == Failure.timeout;
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    offline
                        ? _tr(
                            arabic,
                            'No lyrics available offline. Add embedded lyrics or a .lrc file next to the track, or connect once to fetch them.',
                            'لا كلمات متاحة دون اتصال. أضف كلمات مضمّنة أو ملف ‎.lrc‎ بجانب المقطع، أو اتصل مرة واحدة لجلبها.',
                          )
                        : _tr(
                            arabic,
                            'Could not load lyrics.',
                            'تعذّر تحميل الكلمات.',
                          ),
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            },
            data: (result) {
              if (!result.hasBody) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      result.offline
                          ? _tr(
                              arabic,
                              'No lyrics available offline. Add embedded lyrics or a .lrc file next to the track, or connect once to fetch them.',
                              'لا كلمات متاحة دون اتصال. أضف كلمات مضمّنة أو ملف ‎.lrc‎ بجانب المقطع، أو اتصل مرة واحدة لجلبها.',
                            )
                          : _tr(
                              arabic,
                              'No lyrics found for this track.',
                              'لم يتم العثور على كلمات لهذا المقطع.',
                            ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }
              final text = result.body!;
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
