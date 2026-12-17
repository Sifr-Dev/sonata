/// Lyrics editor (Super-Namida Wave 1): line + word timing edits
/// over the shared SyncedLine model, debounced per-track drafts,
/// capped undo/redo, playhead stamping, and save-through to the
/// lyrics cache. Modeled on Namida's editor blueprint, rebuilt
/// for one-thumb operation (bottom toolbar deck).
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../data/db/repositories.dart';
import '../domain/lyrics.dart';
import '../domain/lyrics_editor.dart';
import '../domain/track.dart';
import 'app.dart' show isArabicLocale;
import 'control_wheel.dart' show ThumbSide, thumbSideProvider;
import 'lyrics_view.dart' show lyricsProvider;

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

String _stampText(int ms) {
  final m = (ms ~/ 60000).toString().padLeft(2, '0');
  final s = ((ms ~/ 1000) % 60).toString().padLeft(2, '0');
  final t = ((ms % 1000) ~/ 100).toString();
  return '$m:$s.$t';
}

class LyricsEditorView extends ConsumerStatefulWidget {
  const LyricsEditorView({super.key, required this.track});

  final Track track;

  @override
  ConsumerState<LyricsEditorView> createState() => _LyricsEditorViewState();
}

class _LyricsEditorViewState extends ConsumerState<LyricsEditorView> {
  LyricsEditHistory? _history;
  final Map<int, TextEditingController> _controllers = {};
  int _selected = 0;
  int _selectedWord = -1;
  bool _wordMode = false;
  bool _loading = true;
  bool _restoredDraft = false;
  Timer? _draftTimer;

  List<SyncedLine> get _lines => _history?.current ?? const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = ref.read(prefsProvider);
    final draft = decodeLyricsDraft(
      prefs.getString(lyricsDraftKey(widget.track.id)),
    );
    String? body;
    if (draft != null && draft.trackId == widget.track.id) {
      body = draft.body;
      _restoredDraft = true;
    } else {
      try {
        body = (await ref.read(lyricsProvider(widget.track).future)).body;
      } catch (_) {
        body = null;
      }
    }
    if (!mounted) return;
    final parsed = (body == null || body.trim().isEmpty)
        ? [SyncedLine(0, '')]
        : parseEnhancedLrc(body);
    setState(() {
      _history = LyricsEditHistory(
        parsed.isEmpty ? [SyncedLine(0, '')] : parsed,
      );
      _loading = false;
    });
    _syncControllers();
  }

  TextEditingController _controllerFor(int index) {
    return _controllers.putIfAbsent(
      index,
      () => TextEditingController(text: _lines[index].text),
    );
  }

  void _syncControllers() {
    for (var i = 0; i < _lines.length; i++) {
      final c = _controllerFor(i);
      if (c.text != _lines[i].text && !c.selection.isValid) {
        c.text = _lines[i].text;
      }
    }
    // Drop controllers for deleted trailing lines.
    final stale = _controllers.keys.where((k) => k >= _lines.length).toList();
    for (final k in stale) {
      _controllers.remove(k)?.dispose();
    }
  }

  void _commit(List<SyncedLine> next) {
    _history?.commit(next);
    _syncControllers();
    _scheduleDraftSave();
  }

  /// History lines with live controller text merged in (typing
  /// updates controllers on every keystroke; history commits on
  /// focus loss).
  List<SyncedLine> _liveLines() {
    final h = _history;
    if (h == null) return const [];
    return [
      for (var i = 0; i < h.current.length; i++)
        if (_controllers[i] != null &&
            _controllers[i]!.text != h.current[i].text)
          setLineText(h.current, i, _controllers[i]!.text)[i]
        else
          h.current[i],
    ];
  }

  void _scheduleDraftSave() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(seconds: 1), () {
      if (_history == null || !mounted) return;
      unawaited(
        ref
            .read(prefsProvider)
            .setString(
              lyricsDraftKey(widget.track.id),
              encodeLyricsDraft(
                trackId: widget.track.id,
                savedAtMs: DateTime.now().millisecondsSinceEpoch,
                body: serializeLrc(_liveLines()),
              ),
            ),
      );
    });
  }

  void _apply(List<SyncedLine> next) {
    if (!mounted) return;
    setState(() => _commit(next));
  }

  Future<void> _save() async {
    if (_history == null) return;
    final body = serializeLrc(_liveLines());
    await ref
        .read(lyricsRepositoryProvider)
        .put(
          LyricsData(
            trackId: widget.track.id,
            body: body,
            source: 'edited',
            fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await ref.read(prefsProvider).remove(lyricsDraftKey(widget.track.id));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _tr(
            isArabicLocale(ref.read(settingsProvider).value?.locale),
            'Lyrics saved',
            'تم حفظ الكلمات',
          ),
        ),
      ),
    );
    ref.invalidate(lyricsProvider(widget.track));
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _lineRow(int index, bool arabic) {
    final line = _lines[index];
    final selected = index == _selected;
    final controller = _controllerFor(index);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: selected
            ? Theme.of(context).colorScheme.primaryContainer
            : Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                onPressed: () => setState(() => _selected = index),
                child: Text(_stampText(line.startMs)),
              ),
              IconButton(
                tooltip: '-100ms',
                onPressed: () => _apply(nudgeLine(_lines, index, -100)),
                icon: const Icon(Icons.remove_rounded),
              ),
              IconButton(
                tooltip: '+100ms',
                onPressed: () => _apply(nudgeLine(_lines, index, 100)),
                icon: const Icon(Icons.add_rounded),
              ),
              const Spacer(),
              IconButton(
                tooltip: _tr(arabic, 'Split words evenly', 'توزيع الكلمات'),
                onPressed: () {
                  final end = index + 1 < _lines.length
                      ? _lines[index + 1].startMs
                      : line.startMs + 4000;
                  final next = [..._lines];
                  next[index] = splitWordsEvenly(line, end);
                  _apply(next);
                },
                icon: const Icon(Icons.auto_fix_high_rounded),
              ),
              IconButton(
                tooltip: _tr(arabic, 'Delete line', 'حذف السطر'),
                onPressed: () {
                  _apply(deleteLine(_lines, index));
                  setState(() {
                    if (_selected >= _lines.length) {
                      _selected = _lines.isEmpty ? 0 : _lines.length - 1;
                    }
                  });
                },
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          Focus(
            onFocusChange: (focused) {
              if (!focused) {
                _apply(setLineText(_lines, index, controller.text));
              }
            },
            child: TextField(
              controller: controller,
              maxLines: null,
              onTap: () => setState(() => _selected = index),
              onChanged: (_) => _scheduleDraftSave(),
              onEditingComplete: () {
                final next = setLineText(_lines, index, controller.text);
                _apply(next);
              },
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          if (_wordMode && line.words.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var w = 0; w < line.words.length; w++)
                  ChoiceChip(
                    label: Text(
                      '${line.words[w].text.trim()} · ${_stampText(line.words[w].startMs)}',
                    ),
                    selected: selected && _selectedWord == w,
                    onSelected: (_) => setState(() {
                      _selected = index;
                      _selectedWord = w;
                    }),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final conductor = ref.watch(conductorProvider);
    final isCurrent = conductor.current?.id == widget.track.id;
    final history = _history;
    return Scaffold(
      appBar: AppBar(title: Text(_tr(arabic, 'Edit lyrics', 'تحرير الكلمات'))),
      body: _loading || history == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_restoredDraft)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Chip(
                        avatar: const Icon(Icons.drafts_rounded, size: 18),
                        label: Text(
                          _tr(arabic, 'Draft restored', 'تمت استعادة المسودة'),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _lines.length,
                    itemBuilder: (context, i) => _lineRow(i, arabic),
                  ),
                ),
                // Bottom thumb toolbar: every editing action lives in
                // the thumb arc. Ordering is physical and handedness-aware
                // (locale RTL must not move Back/Save away from the thumb).
                SafeArea(
                  top: false,
                  child: Material(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                      child: Builder(
                        builder: (context) {
                          final thumbRight =
                              ref.watch(thumbSideProvider) == ThumbSide.right;
                          final isRtl =
                              Directionality.of(context) == TextDirection.rtl;
                          List<Widget> physical(List<Widget> children) =>
                              isRtl ? children.reversed.toList() : children;
                          final backButton = IconButton(
                            tooltip: MaterialLocalizations.of(context)
                                .backButtonTooltip,
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(Icons.arrow_back_rounded),
                          );
                          final undoButton = IconButton(
                            tooltip: _tr(arabic, 'Undo', 'تراجع'),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: history.canUndo
                                ? () => setState(() {
                                    history.undo();
                                    _syncControllers();
                                  })
                                : null,
                            icon: const Icon(Icons.undo_rounded),
                          );
                          final redoButton = IconButton(
                            tooltip: _tr(arabic, 'Redo', 'إعادة'),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: history.canRedo
                                ? () => setState(() {
                                    history.redo();
                                    _syncControllers();
                                  })
                                : null,
                            icon: const Icon(Icons.redo_rounded),
                          );
                          final insertButton = IconButton(
                            tooltip: _tr(
                              arabic,
                              'Insert line below',
                              'إدراج سطر أسفل',
                            ),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () {
                              final at = _lines.isEmpty
                                  ? 0
                                  : _lines[_selected.clamp(
                                          0,
                                          _lines.length - 1,
                                        )]
                                        .startMs;
                              _apply(insertLineAfter(_lines, _selected, at));
                            },
                            icon: const Icon(Icons.playlist_add_rounded),
                          );
                          final stampButton = IconButton(
                            tooltip: _tr(
                              arabic,
                              'Stamp at playhead',
                              'ختم عند موضع التشغيل',
                            ),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: (isCurrent && _lines.isNotEmpty)
                                ? () => _apply(
                                    setLineStart(
                                      _lines,
                                      _selected,
                                      conductor.engine.position.inMilliseconds,
                                    ),
                                  )
                                : null,
                            icon: const Icon(Icons.my_location_rounded),
                          );
                          final nudgeMinus = IconButton(
                            tooltip: '-100ms',
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () {
                              final line = _lines[_selected];
                              final w = line.words[_selectedWord];
                              _apply(
                                setWordStart(
                                  _lines,
                                  _selected,
                                  _selectedWord,
                                  w.startMs - 100,
                                ),
                              );
                            },
                            icon: const Icon(Icons.remove_rounded),
                          );
                          final nudgePlus = IconButton(
                            tooltip: '+100ms',
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () {
                              final line = _lines[_selected];
                              final w = line.words[_selectedWord];
                              _apply(
                                setWordStart(
                                  _lines,
                                  _selected,
                                  _selectedWord,
                                  w.startMs + 100,
                                ),
                              );
                            },
                            icon: const Icon(Icons.add_rounded),
                          );
                          final wordsLabel = Text(
                            _tr(arabic, 'Words', 'الكلمات'),
                            style: Theme.of(context).textTheme.labelLarge,
                          );
                          final wordsSwitch = Switch(
                            value: _wordMode,
                            onChanged: (v) => setState(() => _wordMode = v),
                          );
                          return LayoutBuilder(
                            builder: (context, constraints) {
                              final compactSave = constraints.maxWidth < 400;
                              final saveButton = compactSave
                                  ? IconButton.filled(
                                      tooltip: _tr(arabic, 'Save', 'حفظ'),
                                      style: IconButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: _save,
                                      icon: const Icon(Icons.save_rounded),
                                    )
                                  : FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: _save,
                                      icon: const Icon(Icons.save_rounded),
                                      label: Text(_tr(arabic, 'Save', 'حفظ')),
                                    );
                              final rowA = thumbRight
                                  ? [
                                      undoButton,
                                      redoButton,
                                      insertButton,
                                      stampButton,
                                      const Spacer(),
                                      saveButton,
                                      backButton,
                                    ]
                                  : [
                                      backButton,
                                      saveButton,
                                      const Spacer(),
                                      stampButton,
                                      insertButton,
                                      redoButton,
                                      undoButton,
                                    ];
                              final showNudge = _wordMode && _selectedWord >= 0;
                              final rowB = thumbRight
                                  ? [
                                      if (showNudge) nudgeMinus,
                                      if (showNudge) nudgePlus,
                                      const Spacer(),
                                      wordsLabel,
                                      wordsSwitch,
                                    ]
                                  : [
                                      wordsSwitch,
                                      wordsLabel,
                                      if (showNudge) nudgePlus,
                                      if (showNudge) nudgeMinus,
                                      const Spacer(),
                                    ];
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(children: physical(rowA)),
                                  Row(children: physical(rowB)),
                                ],
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
