/// Rebuilt Studio (AI agent): chat with the in-house agent —
/// any OpenAI-compatible endpoint/key, or keyless offline local
/// planning. Tool calls drive real playback/queueing.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../data/agent/agent.dart';
import '../data/db/repositories.dart' show ListenAgg;
import '../data/repair/repair_bot.dart' show RepairBot;
import '../domain/track.dart';
import '../state.dart' show httpProvider;
import 'app.dart' show isArabicLocale;
import 'track_tile.dart' show playTrackAt, toggleFavourite;

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Generated playlist name for a saved Studio mix: prompt (clamped
/// to 40 chars) plus a timestamp so saves never overwrite silently.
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

class _Entry {
  const _Entry(
    this.text, {
    this.isUser = false,
    this.isTool = false,
    this.isError = false,
  });
  final String text;
  final bool isUser;
  final bool isTool;
  final bool isError;
}

class StudioView extends ConsumerStatefulWidget {
  const StudioView({super.key});

  @override
  ConsumerState<StudioView> createState() => _StudioViewState();
}

class _StudioViewState extends ConsumerState<StudioView> {
  final TextEditingController _prompt = TextEditingController();
  final TextEditingController _endpoint = TextEditingController();
  final TextEditingController _apiKey = TextEditingController();
  final TextEditingController _model = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<_Entry> _entries = [];
  List<Track> _mix = const [];
  bool _busy = false;
  bool _testingModels = false;
  bool? _usedLocal;
  CancelToken? _turnToken;
  SonataAgent? _agent;
  bool _showConfig = false;
  final Set<String> _enabledSkillIds = {
    for (final s in kBuiltinAgentSkills) s.id,
  };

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
      queueSnapshot: () async {
        final conductor = ref.read(conductorProvider);
        return AgentQueueSnapshot(
          tracks: conductor.tracks,
          index: conductor.index,
          playing: conductor.playing,
          positionMs: conductor.engine.position.inMilliseconds,
        );
      },
      playbackAction: (action) async {
        final conductor = ref.read(conductorProvider);
        switch (action) {
          case 'next':
            await conductor.skipToNext();
            return 'Skipped to the next track.';
          case 'previous':
            await conductor.skipToPrevious();
            return 'Went back to the previous track.';
          case 'shuffle_on':
            if (!conductor.shuffleOn) await conductor.shuffle();
            return 'Shuffle on.';
          case 'shuffle_off':
            if (conductor.shuffleOn) await conductor.shuffle();
            return 'Shuffle off.';
          case 'repeat_off':
          case 'repeat_all':
          case 'repeat_one':
            final target = switch (action) {
              'repeat_all' => 1,
              'repeat_one' => 2,
              _ => 0,
            };
            while (conductor.loopModeIndex != target) {
              await conductor.cycleRepeat();
            }
            return 'Repeat: $action.';
          case 'stop':
            await conductor.stop();
            return 'Stopped playback.';
          default:
            return 'Unknown playback action "$action".';
        }
      },
      favouriteToggle: (track) => toggleFavourite(ref, track),
      playlistSave: (name, tracks) =>
          ref.read(playlistRepositoryProvider).replaceEntries(name, tracks),
      soundPresetApply: (name) async {
        final conductor = ref.read(conductorProvider);
        final match = conductor.presets
            .where((p) => p.name.toLowerCase() == name.toLowerCase())
            .firstOrNull;
        if (match == null) {
          final available = conductor.presets.map((p) => p.name).join(', ');
          return 'No preset named "$name". Available: $available.';
        }
        await conductor.applySoundPreset(match.name);
        return 'Applied sound preset "${match.name}".';
      },
      repairScan: () async {
        final tracks = await _librarySnapshot();
        final bot = RepairBot(http: ref.read(httpProvider));
        final proposals = await bot.scan(tracks);
        if (proposals.isEmpty) {
          return 'No metadata repairs found.';
        }
        final titles = proposals
            .take(3)
            .map((p) => '"${p.repaired.title}"')
            .join(', ');
        return 'Found ${proposals.length} repair proposal(s) ($titles). '
            'Review and apply them in Settings → Integrations.';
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
    final prefs = ref.read(prefsProvider);
    final skills = decodeEnabledSkills(prefs.getString(kAgentSkillsPrefsKey));
    agent.setEnabledSkills(skills);
    if (!mounted) return;
    setState(() {
      _endpoint.text = config.endpoint ?? '';
      _apiKey.text = config.apiKey ?? '';
      _model.text = config.model;
      _enabledSkillIds
        ..clear()
        ..addAll(skills.map((s) => s.id));
    });
  }

  Future<void> _toggleSkill(String id, bool on) async {
    setState(() {
      if (on) {
        _enabledSkillIds.add(id);
      } else {
        _enabledSkillIds.remove(id);
      }
    });
    final skills = [
      for (final skillId in _enabledSkillIds) ?builtinAgentSkill(skillId),
    ];
    _sonataAgent.setEnabledSkills(skills);
    await ref
        .read(prefsProvider)
        .setString(kAgentSkillsPrefsKey, encodeEnabledSkills(_enabledSkillIds));
  }

  String _skillLabel(String id, bool arabic) => switch (id) {
    'dj' => 'DJ',
    'curator' => _tr(arabic, 'Curator', 'منسّق'),
    'controller' => _tr(arabic, 'Controller', 'التحكم'),
    'sound' => _tr(arabic, 'Sound', 'الصوت'),
    _ => id,
  };

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _testConnection(bool arabic) async {
    if (_testingModels) return;
    setState(() => _testingModels = true);
    try {
      // Persist fields first so the probe uses what the user typed.
      await _sonataAgent.setEndpoint(_endpoint.text);
      await _sonataAgent.setApiKey(_apiKey.text);
      final models = await _sonataAgent.fetchModels();
      if (!mounted) return;
      _notice(
        _tr(
          arabic,
          'Connected · ${models.length} models available',
          'تم الاتصال · ${models.length} نموذج متاح',
        ),
      );
      await _showModelPicker(models, arabic);
    } catch (e) {
      if (!mounted) return;
      _notice('${_tr(arabic, 'Connection failed', 'فشل الاتصال')}: $e');
    } finally {
      if (mounted) setState(() => _testingModels = false);
    }
  }

  Future<void> _showModelPicker(List<String> models, bool arabic) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_tr(arabic, 'Choose model', 'اختر النموذج')),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: models.length,
            itemBuilder: (context, i) => ListTile(
              leading: Icon(
                models[i] == _model.text.trim()
                    ? Icons.check_circle_rounded
                    : Icons.smart_toy_outlined,
              ),
              title: Text(models[i]),
              onTap: () => Navigator.pop(ctx, models[i]),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _model.text = picked);
    await _sonataAgent.setModel(picked);
    if (mounted) {
      _notice(_tr(arabic, 'Model saved: $picked', 'تم حفظ النموذج: $picked'));
    }
  }

  Future<void> _saveConfig() async {
    final agent = _sonataAgent;
    await agent.setEndpoint(_endpoint.text);
    await agent.setApiKey(_apiKey.text);
    await agent.setModel(_model.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _tr(
            isArabicLocale(ref.read(settingsProvider).value?.locale),
            'Agent settings saved',
            'تم حفظ إعدادات الوكيل',
          ),
        ),
      ),
    );
  }

  Future<void> _send() async {
    final message = _prompt.text.trim();
    if (message.isEmpty || _busy) return;
    _prompt.clear();
    setState(() {
      _busy = true;
      _usedLocal = null;
      _entries.add(_Entry(message, isUser: true));
    });
    final agent = _sonataAgent;
    final token = CancelToken();
    _turnToken = token;
    try {
      await for (final event in agent.chat(message, cancelToken: token)) {
        if (!mounted) return;
        setState(() {
          switch (event) {
            case AgentTextEvent(:final text):
              _entries.add(_Entry(text));
            case AgentToolCallEvent(:final call):
              _entries.add(
                _Entry('⚙ ${call.name}(${call.arguments})', isTool: true),
              );
            case AgentToolResultEvent(:final summary):
              _entries.add(_Entry('↳ $summary', isTool: true));
            case AgentErrorEvent(:final message, :final kind):
              _entries.add(
                _Entry(
                  kind == 'cancelled' ? message : '⚠ $message',
                  isError: true,
                ),
              );
            case AgentDoneEvent(:final result):
              _usedLocal = result.usedLocal;
              _mix = result.tracks;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _entries.add(_Entry('$e', isError: true)));
      }
    } finally {
      if (identical(_turnToken, token)) _turnToken = null;
      if (mounted) setState(() => _busy = false);
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_scroll.hasClients) {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    _turnToken?.cancel('Leaving Studio');
    _prompt.dispose();
    _endpoint.dispose();
    _apiKey.dispose();
    _model.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    return Scaffold(
      appBar: AppBar(title: Text(_tr(arabic, 'Studio', 'الاستوديو'))),
      body: Column(
        children: [
          Expanded(
            child: _entries.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _tr(
                          arabic,
                          'Ask for a mix: “chill evening songs” or “play something energetic”.',
                          'اطلب خلطة: «أغانٍ مسائية هادئة» أو «شغّل شيئاً نشيطاً».',
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    itemCount: _entries.length + (_mix.isEmpty ? 0 : 1),
                    itemBuilder: (context, i) {
                      if (i == _entries.length) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: FilledButton.icon(
                            onPressed: () => playTrackAt(ref, _mix, 0),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(
                              _tr(
                                arabic,
                                'Play mix (${_mix.length})',
                                'تشغيل الخلطة (${_mix.length})',
                              ),
                            ),
                          ),
                        );
                      }
                      final e = _entries[i];
                      return Align(
                        alignment: e.isUser
                            ? AlignmentDirectional.centerEnd
                            : AlignmentDirectional.centerStart,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width * 0.82,
                          ),
                          decoration: BoxDecoration(
                            color: e.isUser
                                ? Theme.of(context).colorScheme.primaryContainer
                                : e.isError
                                ? Theme.of(context).colorScheme.errorContainer
                                : e.isTool
                                ? Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest
                                : Theme.of(context)
                                      .colorScheme
                                      .surfaceContainer,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Text(
                            e.text,
                            style: e.isTool
                                ? Theme.of(context).textTheme.bodySmall
                                : null,
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (_usedLocal != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                _usedLocal!
                    ? _tr(
                        arabic,
                        'Answered offline (local planner)',
                        'تمت الإجابة دون اتصال (المخطط المحلي)',
                      )
                    : _tr(
                        arabic,
                        'Answered by your endpoint',
                        'تمت الإجابة من نقطتك الطرفية',
                      ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (_showConfig)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Column(
                children: [
                  TextField(
                    controller: _endpoint,
                    decoration: InputDecoration(
                      labelText: _tr(
                        arabic,
                        'Endpoint (OpenAI-compatible, blank = offline)',
                        'النقطة الطرفية (متوافقة مع OpenAI، فارغة = دون اتصال)',
                      ),
                      hintText: 'https://api.openai.com/v1',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _apiKey,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: _tr(arabic, 'API key', 'مفتاح API'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _model,
                    decoration: InputDecoration(
                      labelText: _tr(arabic, 'Model', 'النموذج'),
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: _testingModels
                          ? null
                          : () => _testConnection(arabic),
                      icon: _testingModels
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_find_rounded),
                      label: Text(
                        _tr(
                          arabic,
                          'Test connection & pick model',
                          'اختبار الاتصال واختيار النموذج',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      _tr(arabic, 'Agent skills', 'مهارات الوكيل'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final skill in kBuiltinAgentSkills)
                        FilterChip(
                          label: Text(_skillLabel(skill.id, arabic)),
                          selected: _enabledSkillIds.contains(skill.id),
                          onSelected: (on) => _toggleSkill(skill.id, on),
                        ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        onPressed: () {
                          _sonataAgent.clearConversation();
                          _notice(
                            _tr(
                              arabic,
                              'Agent memory cleared',
                              'تم مسح ذاكرة الوكيل',
                            ),
                          );
                        },
                        icon: const Icon(Icons.history_rounded),
                        label: Text(_tr(arabic, 'Clear memory', 'مسح الذاكرة')),
                      ),
                      FilledButton(
                        onPressed: _saveConfig,
                        child: Text(_tr(arabic, 'Save', 'حفظ')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _prompt,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: _tr(arabic, 'Ask for a mix…', 'اطلب خلطة…'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _tr(arabic, 'Agent settings', 'إعدادات الوكيل'),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () => setState(() => _showConfig = !_showConfig),
                    icon: const Icon(Icons.tune_rounded),
                  ),
                  IconButton.filled(
                    tooltip: _busy
                        ? _tr(arabic, 'Stop', 'إيقاف')
                        : _tr(arabic, 'Send', 'إرسال'),
                    onPressed: _busy
                        ? () => _turnToken?.cancel('Cancelled by user')
                        : _send,
                    icon: _busy
                        ? const Icon(Icons.stop_rounded)
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
