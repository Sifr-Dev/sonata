/// Synced lyrics screen and the embeddable lyrics pane.
///
/// Body source: the Drift cache first ([lyricsRepositoryProvider]),
/// then the LRCLIB client ([LyricsClient]) via [lyricsProvider];
/// network hits are written back to the cache best-effort. Timed
/// bodies render as karaoke lines: auto-scroll follows the playhead,
/// the active line is highlighted and its current word is bolded
/// primary (word timings come from enhanced-LRC word tags via
/// `parseEnhancedLrc`). Untimed (plain) bodies render as plain
/// paragraphs. Tapping a timed line seeks — but only while that track
/// is the one playing.
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';

import '../../core/providers.dart';
import '../../data/db/repositories.dart';
import '../../data/lyrics_client.dart';
import '../../domain/lyrics.dart';
import '../../domain/track.dart';
import '../widgets/track_tile.dart' show isArabicLocaleValue;

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// LRCLIB client shared by [lyricsProvider]; overridable in tests.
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

/// Raw lyrics body for [track]: cache first, then LRCLIB; network hits
/// are cached back for the next visit.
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
      // Caching is best-effort; the fetched body still displays.
    }
  }
  return body;
});

/// Full-screen lyrics for [track] — or for the conductor's current
/// track when [track] is omitted (the `/lyrics` route wiring passes
/// no argument today and resolves through the conductor).
class LyricsView extends ConsumerWidget {
  const LyricsView({super.key, this.track});

  final Track? track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final effective = track ?? ref.watch(conductorProvider).current;
    return Scaffold(
      appBar: AppBar(
        title: Text(effective?.title ?? _tr(arabic, 'Lyrics', 'الكلمات')),
      ),
      body: effective == null
          ? _LyricsMessage(
              icon: Icons.lyrics_outlined,
              text: _tr(
                arabic,
                'Nothing is playing right now.',
                'لا يتم تشغيل أي شيء الآن.',
              ),
            )
          : LyricsBody(effective),
    );
  }
}

/// Lyrics pane without chrome: used full-screen by [LyricsView] and
/// embedded at 55% height by the lyrics-first player layout.
class LyricsBody extends ConsumerStatefulWidget {
  const LyricsBody(this.track, {super.key});

  final Track track;

  @override
  ConsumerState<LyricsBody> createState() => _LyricsBodyState();
}

/// Approximate row height, only for the fallback scroll estimate when
/// the active row has not been built yet.
const double _kRowHeightEstimate = 66;

/// How long auto-follow stays paused after the user scrolls manually.
const Duration _kFollowPause = Duration(seconds: 3);

class _LyricsBodyState extends ConsumerState<LyricsBody> {
  final _controller = ScrollController();
  final _rowKeys = <int, GlobalKey>{};
  int _lastActive = -1;
  DateTime _pauseFollowUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Start offsets of the timed rows currently rendered (index-aligned
  /// with the list when timed lyrics are shown).
  List<int> _lineStarts = const [];

  GlobalKey _keyFor(int index) => _rowKeys.putIfAbsent(index, GlobalKey.new);

  void _followPosition(Duration position) {
    if (_lineStarts.isEmpty) return;
    var active = -1;
    for (var i = 0; i < _lineStarts.length; i++) {
      if (_lineStarts[i] <= position.inMilliseconds) active = i;
    }
    if (active == _lastActive || active < 0) return;
    _lastActive = active;
    if (DateTime.now().isBefore(_pauseFollowUntil)) return;
    _scrollToIndex(active);
  }

  void _scrollToIndex(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final contextForRow = _rowKeys[index]?.currentContext;
      if (contextForRow != null) {
        Scrollable.ensureVisible(
          contextForRow,
          alignment: 0.35,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
        return;
      }
      if (!_controller.hasClients) return;
      final target =
          (index * _kRowHeightEstimate -
                  _controller.position.viewportDimension * 0.35)
              .clamp(0.0, _controller.position.maxScrollExtent)
              .toDouble();
      _controller
          .animateTo(
            target,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          )
          .whenComplete(() {
            if (!mounted) return;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              final refined = _rowKeys[index]?.currentContext;
              if (refined != null) {
                Scrollable.ensureVisible(
                  refined,
                  alignment: 0.35,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOut,
                );
              }
            });
          });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );
    final conductor = ref.watch(conductorProvider);
    final track = widget.track;
    return ref
        .watch(lyricsProvider(track))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => _LyricsMessage(
            icon: Icons.cloud_off_outlined,
            text: _tr(arabic, 'Could not load lyrics.', 'تعذر تحميل الكلمات.'),
            actionLabel: _tr(arabic, 'Retry', 'إعادة المحاولة'),
            onAction: () => ref.invalidate(lyricsProvider(track)),
          ),
          data: (body) {
            if (body == null || body.trim().isEmpty) {
              return _LyricsMessage(
                icon: Icons.lyrics_outlined,
                text: _tr(
                  arabic,
                  'No lyrics found for this track.',
                  'لم يتم العثور على كلمات لهذا المقطع.',
                ),
                hint: _tr(
                  arabic,
                  'Lyrics are fetched from LRCLIB and matched by '
                      'title, artist and duration.',
                  'يتم جلب الكلمات من LRCLIB ومطابقتها '
                      'بالعنوان والفنان والمدة.',
                ),
              );
            }
            final parsed = parseEnhancedLrc(body);
            final timed = [
              for (final line in parsed)
                if (!line.untimed && line.text.isNotEmpty) line,
            ];
            final useTimed = timed.isNotEmpty;
            final rows = useTimed ? timed : parsed;
            _lineStarts = useTimed
                ? [for (final line in rows) line.startMs]
                : const [];
            _rowKeys.removeWhere((index, _) => index >= rows.length);

            return StreamBuilder<Duration>(
              stream: conductor.positionStream,
              initialData: conductor.engine.position,
              builder: (context, snapshot) {
                final position = snapshot.data ?? Duration.zero;
                final active = useTimed
                    ? activeLyricIndex(rows, position.inMilliseconds)
                    : -1;
                // Keep auto-follow in step with the playhead even when
                // the subscription-free StreamBuilder rebuilds us.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _followPosition(position);
                });
                final isCurrentTrack = conductor.current?.id == track.id;
                return NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification is UserScrollNotification) {
                      _pauseFollowUntil = DateTime.now().add(_kFollowPause);
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: _controller,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 16,
                    ),
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final line = rows[index];
                      return Padding(
                        key: _keyFor(index),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: useTimed && isCurrentTrack
                              ? () => conductor.seek(
                                  Duration(milliseconds: line.startMs),
                                )
                              : null,
                          child: _LyricsRow(
                            line: line,
                            active: index == active,
                            position: position,
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            );
          },
        );
  }
}

class _LyricsRow extends StatelessWidget {
  const _LyricsRow({
    required this.line,
    required this.active,
    required this.position,
  });

  final SyncedLine line;
  final bool active;
  final Duration position;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final Color mainColor;
    if (active) {
      mainColor = scheme.primary;
    } else {
      mainColor = scheme.onSurfaceVariant.withValues(alpha: 0.55);
    }
    final baseStyle = textTheme.titleLarge?.copyWith(
      color: mainColor,
      fontWeight: active ? FontWeight.w600 : FontWeight.normal,
      fontStyle: line.background ? FontStyle.italic : FontStyle.normal,
      fontSize: line.background
          ? (textTheme.titleLarge?.fontSize ?? 22) * 0.82
          : null,
    );

    final Widget mainText = active && line.hasWords
        ? _karaokeText(context, baseStyle)
        : Text(line.text, style: baseStyle);

    final alignEnd = line.voice == 2;
    return Align(
      alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: alignEnd
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          mainText,
          if (line.translation != null)
            Text(
              line.translation!,
              style: textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant.withValues(
                  alpha: active ? 0.85 : 0.5,
                ),
                fontStyle: FontStyle.italic,
              ),
            ),
          if (line.romanization != null)
            Text(
              line.romanization!,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant.withValues(
                  alpha: active ? 0.75 : 0.45,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Active line with the currently sung word in heavy weight (the
  /// line itself is already primary-coloured). Falls back to plain
  /// text when the words do not reconstruct the line (defensive
  /// against odd exports) or none covers [position] yet.
  Widget _karaokeText(BuildContext context, TextStyle? baseStyle) {
    final hit = line.wordAt(position);
    if (hit == null) return Text(line.text, style: baseStyle);
    if (line.words.map((w) => w.text).join().trim() != line.text.trim()) {
      return Text(line.text, style: baseStyle);
    }
    final hotStyle = baseStyle?.copyWith(fontWeight: FontWeight.w900);
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          for (final word in line.words)
            TextSpan(
              text: word.text,
              style: identical(word, hit) ? hotStyle : null,
            ),
        ],
      ),
      style: baseStyle,
    );
  }
}

class _LyricsMessage extends StatelessWidget {
  const _LyricsMessage({
    required this.icon,
    required this.text,
    this.hint,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String text;
  final String? hint;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(
              text,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            if (hint != null) ...[
              const SizedBox(height: 8),
              Text(
                hint!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
