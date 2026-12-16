/// Agent skills (Wave Agent-1): named capability bundles that
/// scope the tools advertised to a remote model and append
/// role instructions to the system prompt. Pure model + tolerant
/// prefs encoding (`agent.skills.v1`, CSV of enabled skill ids;
/// absent = all built-ins enabled, legacy behavior).
library;

import 'dart:convert';

/// Prefs key for enabled skill ids (comma-separated).
const String kAgentSkillsPrefsKey = 'agent.skills.v1';

/// One skill bundle.
class AgentSkill {
  const AgentSkill({
    required this.id,
    required this.name,
    required this.description,
    required this.instructions,
    required this.tools,
  });

  final String id;
  final String name;
  final String description;

  /// Appended to the system prompt when enabled.
  final String instructions;

  /// Tool names this skill unlocks.
  final Set<String> tools;

  @override
  bool operator ==(Object other) => other is AgentSkill && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Built-in skills shipped with the agent.
const List<AgentSkill> kBuiltinAgentSkills = [
  AgentSkill(
    id: 'dj',
    name: 'DJ',
    description: 'Builds and plays mixes from requests.',
    instructions:
        'As DJ: prefer build_mix then play_track; explain picks briefly.',
    tools: {'build_mix', 'play_track', 'queue_add', 'explain_pick'},
  ),
  AgentSkill(
    id: 'curator',
    name: 'Curator',
    description: 'Searches, organizes and saves to playlists.',
    instructions:
        'As Curator: search first, save durable results with '
        'playlist_create, mark gems with favourite_toggle.',
    tools: {
      'search_library',
      'playlist_create',
      'favourite_toggle',
      'library_stats',
      'repair_scan',
    },
  ),
  AgentSkill(
    id: 'controller',
    name: 'Controller',
    description: 'Transport and queue control.',
    instructions:
        'As Controller: check now_playing/queue_view before changing '
        'transport; keep actions minimal and confirm by summary.',
    tools: {
      'now_playing',
      'queue_view',
      'playback_control',
      'play_pause',
      'play_track',
    },
  ),
  AgentSkill(
    id: 'sound',
    name: 'Sound',
    description: 'Applies sound presets by name.',
    instructions:
        'As Sound: apply presets only by exact names sound_preset '
        'reports; never claim a preset you did not apply.',
    tools: {'sound_preset', 'explain_pick'},
  ),
];

/// Built-in skill with [id], or null.
AgentSkill? builtinAgentSkill(String id) {
  for (final skill in kBuiltinAgentSkills) {
    if (skill.id == id) return skill;
  }
  return null;
}

/// Encodes enabled ids for prefs storage.
String encodeEnabledSkills(Iterable<String> ids) => ids.join(',');

/// Decodes stored CSV into enabled builtin skills. Null/empty =
/// all built-ins (legacy). Unknown ids dropped; if nothing valid
/// remains, falls back to all built-ins.
List<AgentSkill> decodeEnabledSkills(String? raw) {
  if (raw == null || raw.trim().isEmpty) return kBuiltinAgentSkills;
  final out = <AgentSkill>[];
  final seen = <String>{};
  for (final part in raw.split(',')) {
    final id = part.trim().toLowerCase();
    final skill = builtinAgentSkill(id);
    if (skill != null && seen.add(id)) out.add(skill);
  }
  return out.isEmpty ? kBuiltinAgentSkills : out;
}

/// Union of tool names unlocked by [skills].
Set<String> skillToolNames(List<AgentSkill> skills) => {
  for (final skill in skills) ...skill.tools,
};

/// Combined role instructions for [skills] ('' when none).
String skillInstructions(List<AgentSkill> skills) =>
    [for (final skill in skills) skill.instructions].join(' ');

/// Tolerant JSON encode of enabled ids (for backup/export reuse).
String encodeEnabledSkillsJson(Iterable<String> ids) => jsonEncode({
  'skills': [for (final id in ids) id],
});
