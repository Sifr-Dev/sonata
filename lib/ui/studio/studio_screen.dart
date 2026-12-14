/// Studio: the AI-agent chat surface.
///
/// User/agent bubbles, auditable tool-call cards (tool name + result
/// summary), and — when the agent builds a mix — a result panel with
/// Play / Shuffle play / Save-to-playlist. Endpoint, API key and
/// model live in a settings expansion tile and persist through the
/// agent's secure-storage setters; with no endpoint configured the
/// agent runs fully locally and the app bar shows an Offline badge.
///
/// Localization mirrors the rest of the new tree: there is no global
/// `tr()` helper yet, so strings use the local [_tr] pair helper and
/// the Arabic flag comes from `settingsProvider` (per
/// `isArabicLocaleValue` in `track_tile.dart`).
library;

import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/sonata_tokens.dart';
import '../../data/agent/agent.dart';
import '../../data/db/repositories.dart';
import '../../domain/track.dart';
import '../widgets/cover.dart';
import '../widgets/track_tile.dart' show isArabicLocaleValue, trackSubtitle;

/// Generated playlist name for a saved Studio mix: the prompt (clamped)
/// plus a timestamp so repeated saves never overwrite silently.
String studioMixPlaylistName(String prompt, DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp =
      '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}';
  final base = prompt.trim().isEmpty
      ? 'Studio mix'
      : prompt.trim().length > 40
      ? prompt.trim().substring(0, 40).trim()
      : prompt.trim();
  return '$base · $stamp';
}

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

enum _EntryKind { user, agent, toolCall, toolResult, error }

class _Entry {
  const _Entry(this.kind, this.text, {this.toolName, this.summary});
  final _EntryKind kind;
  final String text;
  final String? toolName;
  final String? summary;
}

/// The Studio tab (`/studio`).
class StudioScreen extends ConsumerStatefulWidget {
  const StudioScreen({super.key});

  @override
  ConsumerState<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends ConsumerState<StudioScreen> {
  final TextEditingController _input = TextEditingController();
  final TextEditingController _endpoint = TextEditingController();
  final TextEditingController _apiKey = TextEditingController();
  final TextEditingController _model = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final Random _random = Random();

  final List<_Entry> _entries = [];
  List<Track> _mix = const [];
  String _lastPrompt = '';
  bool _busy = false;
  bool? _usedLocal;
  SonataAgent? _agent;

  SonataAgent get _sonataAgent {
    final existing = _agent;
    if (existing != null) return existing;
    final agent = SonataAgent(
      dio: Dio(),
      tracksProvider: _librarySnapshot,
      listensProvider: _listenSnapshot,
      searcher: (query) => ref.read(trackRepositoryProvider).searchFts(query),
      enqueueTracks: (tracks) async {
        final conductor = ref.read(conductorProvider);
        for (final track in tracks) {
          await conductor.enqueueLast(track);
        }
      },
      playTracks: (tracks, index) =>
          ref.read(conductorProvider).start(tracks, index),
      playPause: () async {
        final conductor = ref.read(conductorProvider);
        if (conductor.playing) {
          await conductor.pause();
        } else {
          await conductor.play();
        }
      },
    );
    _agent = agent;
    unawaited(_loadAgentConfig(agent));
    return agent;
  }

  Future<List<Track>> _librarySnapshot() async {
    final fromCollection = ref.read(collectionProvider).value;
    if (fromCollection != null) return fromCollection;
    try {
      return await ref.read(trackRepositoryProvider).available();
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, ListenAgg>> _listenSnapshot() async {
    try {
      final aggregates = await ref
          .read(listenRepositoryProvider)
          .aggregates(limit: 1000);
      return {for (final a in aggregates) a.trackId: a};
    } catch (_) {
      return const {};
    }
  }

  Future<void> _loadAgentConfig(SonataAgent agent) async {
    final config = await agent.loadConfig();
    if (!mounted) return;
    setState(() {
      _endpoint.text = config.endpoint ?? '';
      _apiKey.text = config.apiKey ?? '';
      _model.text = config.model;
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _endpoint.dispose();
    _apiKey.dispose();
    _model.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  void _addEntry(_Entry entry) {
    setState(() => _entries.add(entry));
    _scrollToBottom();
  }

  Future<void> _send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _busy) return;
    final arabic = currentArabic;
    _addEntry(_Entry(_EntryKind.user, text));
    _input.clear();
    setState(() {
      _busy = true;
      _lastPrompt = text;
    });
    try {
      await for (final event in _sonataAgent.chat(text)) {
        if (!mounted) return;
        switch (event) {
          case AgentTextEvent(:final text):
            _addEntry(_Entry(_EntryKind.agent, text));
          case AgentToolCallEvent(:final call):
            _addEntry(
              _Entry(
                _EntryKind.toolCall,
                '',
                toolName: call.name,
                summary: _summarizeCall(call),
              ),
            );
          case AgentToolResultEvent(:final call, :final summary, :final tracks):
            _addEntry(
              _Entry(
                _EntryKind.toolResult,
                '',
                toolName: call.name,
                summary: summary,
              ),
            );
            if (tracks.isNotEmpty) setState(() => _mix = tracks);
          case AgentDoneEvent(:final result):
            setState(() {
              _usedLocal = result.usedLocal;
              if (result.tracks.isNotEmpty) _mix = result.tracks;
            });
        }
      }
    } catch (error) {
      if (mounted) {
        _addEntry(
          _Entry(
            _EntryKind.error,
            _tr(arabic, 'Something went wrong: $error', 'حدث خطأ: $error'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _summarizeCall(AgentToolCall call) {
    final args = call.arguments;
    final bits = <String>[for (final e in args.entries) '${e.key}: ${e.value}'];
    return bits.isEmpty ? call.name : '${call.name}(${bits.join(', ')})';
  }

  /// Read (not watch) so event handlers can call it; [build] watches
  /// the settings provider itself to rebuild on locale changes.
  bool get currentArabic =>
      isArabicLocaleValue(ref.read(settingsProvider).value?.locale);

  void _playMix(List<Track> tracks) {
    if (tracks.isEmpty) return;
    ref.read(conductorProvider).start(tracks, 0);
  }

  void _shufflePlay() {
    if (_mix.isEmpty) return;
    final shuffled = [..._mix]..shuffle(_random);
    ref.read(conductorProvider).start(shuffled, 0);
  }

  Future<void> _saveMix() async {
    if (_mix.isEmpty) return;
    final arabic = currentArabic;
    final name = studioMixPlaylistName(_lastPrompt, DateTime.now());
    try {
      await ref.read(playlistRepositoryProvider).replaceEntries(name, _mix);
      ref.invalidate(shelvesProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(_tr(arabic, 'Saved to $name', 'حُفظ في $name')),
          ),
        );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              _tr(arabic, 'Could not save: $error', 'تعذّر الحفظ: $error'),
            ),
          ),
        );
    }
  }

  Future<void> _saveAgentSettings() async {
    final arabic = currentArabic;
    final agent = _sonataAgent;
    await agent.setEndpoint(_endpoint.text);
    await agent.setApiKey(_apiKey.text);
    await agent.setModel(_model.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            _tr(arabic, 'Agent settings saved', 'حُفظت إعدادات الوكيل'),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    ref.watch(settingsProvider);
    final arabic = currentArabic;
    final collection = ref.watch(collectionProvider);
    final libraryReady = (collection.value ?? const <Track>[]).isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(_tr(arabic, 'Studio', 'الاستوديو')),
        actions: [
          if (_usedLocal == true)
            Padding(
              padding: EdgeInsetsDirectional.only(end: tokens.spacingMd),
              child: Chip(
                avatar: const Icon(Icons.cloud_off_rounded, size: 16),
                label: Text(_tr(arabic, 'Offline · local', 'دون اتصال · محلي')),
              ),
            )
          else if (_usedLocal == false)
            Padding(
              padding: EdgeInsetsDirectional.only(end: tokens.spacingMd),
              child: Chip(
                avatar: const Icon(Icons.cloud_rounded, size: 16),
                label: Text(_tr(arabic, 'Agent online', 'الوكيل متصل')),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: EdgeInsets.all(tokens.spacingMd),
              children: [
                if (_entries.isEmpty) _Intro(arabic: arabic, onPick: _send),
                for (final entry in _entries) ...[
                  SizedBox(height: tokens.spacingSm),
                  _entryView(entry, arabic),
                ],
                if (_mix.isNotEmpty) ...[
                  SizedBox(height: tokens.spacingLg),
                  _mixPanel(arabic),
                ],
                if (_busy) ...[
                  SizedBox(height: tokens.spacingMd),
                  const Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          _settingsTile(arabic),
          _composer(arabic, libraryReady),
        ],
      ),
    );
  }

  Widget _entryView(_Entry entry, bool arabic) {
    final theme = Theme.of(context);
    switch (entry.kind) {
      case _EntryKind.user:
        return _bubble(entry.text, user: true);
      case _EntryKind.agent:
        return _bubble(entry.text, user: false);
      case _EntryKind.error:
        return _bubble(
          entry.text,
          user: false,
          color: theme.colorScheme.errorContainer,
        );
      case _EntryKind.toolCall:
        return Card(
          child: ListTile(
            leading: const Icon(Icons.construction_rounded),
            title: Text(entry.toolName ?? 'tool'),
            subtitle: Text(entry.summary ?? ''),
          ),
        );
      case _EntryKind.toolResult:
        return Card(
          color: theme.colorScheme.secondaryContainer,
          child: ListTile(
            leading: const Icon(Icons.check_circle_outline_rounded),
            title: Text(entry.toolName ?? 'tool'),
            subtitle: Text(entry.summary ?? ''),
          ),
        );
    }
  }

  Widget _bubble(String text, {required bool user, Color? color}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Align(
      alignment: user
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.82,
        ),
        child: Material(
          color:
              color ??
              (user ? scheme.primaryContainer : scheme.surfaceContainerHighest),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Text(text, style: theme.textTheme.bodyLarge),
          ),
        ),
      ),
    );
  }

  Widget _mixPanel(bool arabic) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    return Card(
      child: Padding(
        padding: EdgeInsets.all(tokens.spacingMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.queue_music_rounded,
                  color: theme.colorScheme.primary,
                ),
                SizedBox(width: tokens.spacingSm),
                Expanded(
                  child: Text(
                    _tr(arabic, 'Your mix', 'قائمتك'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Chip(
                  label: Text(
                    '${_mix.length} ${_tr(arabic, 'tracks', 'مقطع')}',
                  ),
                ),
              ],
            ),
            SizedBox(height: tokens.spacingSm),
            Wrap(
              spacing: tokens.spacingSm,
              runSpacing: tokens.spacingSm,
              children: [
                FilledButton.icon(
                  onPressed: () => _playMix(_mix),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(_tr(arabic, 'Play', 'تشغيل')),
                ),
                FilledButton.tonalIcon(
                  onPressed: _shufflePlay,
                  icon: const Icon(Icons.shuffle_rounded),
                  label: Text(_tr(arabic, 'Shuffle', 'خلط')),
                ),
                OutlinedButton.icon(
                  onPressed: _saveMix,
                  icon: const Icon(Icons.playlist_add_rounded),
                  label: Text(_tr(arabic, 'Save playlist', 'حفظ قائمة')),
                ),
              ],
            ),
            SizedBox(height: tokens.spacingSm),
            for (var i = 0; i < _mix.length; i++)
              ListTile(
                leading: Cover(track: _mix[i], size: 44),
                title: Text(
                  _mix[i].title.trim().isNotEmpty
                      ? _mix[i].title
                      : _mix[i].artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  trackSubtitle(_mix[i], arabic: arabic),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: _tr(arabic, 'Play from here', 'التشغيل من هنا'),
                  onPressed: () => _playMixAt(i),
                  icon: const Icon(Icons.play_circle_outline_rounded),
                ),
                onTap: () => _playMixAt(i),
              ),
          ],
        ),
      ),
    );
  }

  void _playMixAt(int index) {
    if (index < 0 || index >= _mix.length) return;
    ref.read(conductorProvider).start(_mix, index);
  }

  Widget _settingsTile(bool arabic) {
    return ExpansionTile(
      leading: const Icon(Icons.smart_toy_outlined),
      title: Text(
        _tr(arabic, 'Agent endpoint (optional)', 'نقطة نهاية الوكيل (اختياري)'),
      ),
      subtitle: Text(
        _tr(
          arabic,
          'Leave empty for fully local, offline mode.',
          'اتركه فارغاً للوضع المحلي دون اتصال.',
        ),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            children: [
              TextField(
                controller: _endpoint,
                decoration: InputDecoration(
                  labelText: _tr(arabic, 'Endpoint URL', 'رابط نقطة النهاية'),
                  hintText: 'https://api.openai.com/v1',
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _apiKey,
                decoration: InputDecoration(
                  labelText: _tr(arabic, 'API key', 'مفتاح API'),
                  hintText: _tr(arabic, 'Optional', 'اختياري'),
                ),
                obscureText: true,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _model,
                decoration: InputDecoration(
                  labelText: _tr(arabic, 'Model', 'النموذج'),
                  hintText: kAgentDefaultModel,
                ),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _saveAgentSettings(),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.icon(
                  onPressed: _saveAgentSettings,
                  icon: const Icon(Icons.save_rounded),
                  label: Text(_tr(arabic, 'Save settings', 'حفظ الإعدادات')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _composer(bool arabic, bool libraryReady) {
    final tokens =
        Theme.of(context).extension<SonataTokens>() ?? SonataTokens.standard;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          tokens.spacingMd,
          tokens.spacingSm,
          tokens.spacingMd,
          tokens.spacingMd,
        ),
        child: Column(
          children: [
            if (!libraryReady)
              Padding(
                padding: EdgeInsets.only(bottom: tokens.spacingSm),
                child: Text(
                  _tr(
                    arabic,
                    'Scan your library first so the agent can build mixes.',
                    'امسح مكتبتك أولاً ليتمكن الوكيل من بناء القوائم.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    enabled: !_busy,
                    decoration: InputDecoration(
                      hintText: _tr(
                        arabic,
                        'Ask for a mix… e.g. upbeat 90s rock, 30 minutes',
                        'اطلب قائمة… مثال: روك تسعينيات مبهج، ٣٠ دقيقة',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                    textInputAction: TextInputAction.send,
                    onSubmitted: _send,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : () => _send(_input.text),
                  icon: const Icon(Icons.send_rounded),
                  label: Text(_tr(arabic, 'Send', 'إرسال')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.arabic, required this.onPick});
  final bool arabic;
  final void Function(String prompt) onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.auto_awesome_rounded,
              size: 36,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              _tr(
                arabic,
                'Describe a mood, era or genre',
                'صف مزاجاً أو عصراً أو نوعاً',
              ),
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              _tr(
                arabic,
                'Sonata builds the mix on your device from your library — '
                    'no account or key needed. Try an era (“90s”), a tempo '
                    '(“120 bpm”), or a feeling (“calm piano”).',
                'يبني Sonata القائمة على جهازك من مكتبتك — دون حساب '
                    'أو مفتاح. جرّب عصراً («تسعينيات») أو إيقاعاً '
                    'أو شعوراً («بيانو هادئ»).',
              ),
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (en, ar) in const [
                  (
                    'Upbeat 90s rock, 30 minutes',
                    'روك تسعينيات مبهج، ٣٠ دقيقة',
                  ),
                  ('Calm piano for studying', 'بيانو هادئ للمذاكرة'),
                  ('Fast 120 bpm dance party', 'حفلة رقص سريعة ١٢٠ نبضة'),
                  ('Sad acoustic songs', 'أغانٍ هادئة حزينة'),
                ])
                  ActionChip(
                    label: Text(arabic ? ar : en),
                    onPressed: () => onPick(arabic ? ar : en),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
