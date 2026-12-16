/// Smart playlists (Super-Namida Wave 2): declarative rule groups
/// over the library, resolved live against tracks + listen stats
/// + favourites. Pure model + resolution, tolerant JSON, stored
/// as one JSON string under `smart.playlists.v1`.
library;

import 'dart:convert';

import 'track.dart';

/// Prefs key holding the encoded smart-playlist definitions.
const String kSmartPlaylistsPrefsKey = 'smart.playlists.v1';

/// How a rule group's rules combine.
enum RuleMode {
  and,
  or;

  static RuleMode fromStored(String? value) => RuleMode.values.firstWhere(
    (m) => m.name == value,
    orElse: () => RuleMode.and,
  );
}

/// Track fields rules can test.
enum SmartField {
  title,
  artist,
  album,
  genre,
  folder,
  year,
  durationMs,
  playCount,
  lastPlayedMs,
  liked,
  rating;

  static SmartField? fromStored(String? value) {
    for (final f in SmartField.values) {
      if (f.name == value) return f;
    }
    return null;
  }
}

/// Comparison operators.
enum SmartOp {
  contains,
  equals,
  greaterThan,
  lessThan,
  isTrue,
  isFalse,
  withinLastDays;

  static SmartOp? fromStored(String? value) {
    for (final o in SmartOp.values) {
      if (o.name == value) return o;
    }
    return null;
  }
}

/// One rule: [field] [op] [value] (value unused for isTrue/isFalse,
/// a day count for withinLastDays).
class SmartRule {
  const SmartRule({required this.field, required this.op, this.value = ''});

  final SmartField field;
  final SmartOp op;
  final String value;

  Map<String, Object?> toJson() => {
    'field': field.name,
    'op': op.name,
    'value': value,
  };

  static SmartRule? fromJson(Object? json) {
    if (json is! Map) return null;
    final field = SmartField.fromStored('${json['field'] ?? ''}');
    final op = SmartOp.fromStored('${json['op'] ?? ''}');
    if (field == null || op == null) return null;
    return SmartRule(field: field, op: op, value: '${json['value'] ?? ''}');
  }

  @override
  bool operator ==(Object other) =>
      other is SmartRule &&
      other.field == field &&
      other.op == op &&
      other.value == value;

  @override
  int get hashCode => Object.hash(field, op, value);
}

/// A rule group + presentation (sort/limit).
class SmartPlaylistDef {
  const SmartPlaylistDef({
    required this.name,
    this.mode = RuleMode.and,
    this.rules = const [],
    this.sortField,
    this.ascending = true,
    this.limit,
  });

  final String name;
  final RuleMode mode;
  final List<SmartRule> rules;

  /// Optional result sort: 'title'|'artist'|'album'|'year'|
  /// 'duration'|'plays'|'recent' (null = library order).
  final String? sortField;
  final bool ascending;
  final int? limit;

  SmartPlaylistDef copyWith({
    String? name,
    RuleMode? mode,
    List<SmartRule>? rules,
    String? sortField,
    bool? ascending,
    int? limit,
  }) => SmartPlaylistDef(
    name: name ?? this.name,
    mode: mode ?? this.mode,
    rules: rules ?? this.rules,
    sortField: sortField ?? this.sortField,
    ascending: ascending ?? this.ascending,
    limit: limit ?? this.limit,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'mode': mode.name,
    'rules': [for (final r in rules) r.toJson()],
    'sortField': sortField,
    'ascending': ascending,
    'limit': limit,
  };

  static SmartPlaylistDef? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    if (name is! String || name.trim().isEmpty) return null;
    final rawRules = json['rules'];
    final rules = <SmartRule>[
      if (rawRules is List)
        for (final r in rawRules) ?SmartRule.fromJson(r),
    ];
    final sortField = json['sortField'];
    final limit = json['limit'];
    return SmartPlaylistDef(
      name: name,
      mode: RuleMode.fromStored('${json['mode'] ?? ''}'),
      rules: rules,
      sortField: sortField is String ? sortField : null,
      ascending: json['ascending'] != false,
      limit: limit is num && limit > 0 ? limit.toInt() : null,
    );
  }
}

/// Built-in smart-playlist templates offered at creation.
const List<SmartPlaylistDef> kSmartPlaylistTemplates = [
  SmartPlaylistDef(
    name: 'Most played',
    rules: [
      SmartRule(
        field: SmartField.playCount,
        op: SmartOp.greaterThan,
        value: '0',
      ),
    ],
    sortField: 'plays',
    ascending: false,
    limit: 50,
  ),
  SmartPlaylistDef(
    name: 'Recently played',
    rules: [
      SmartRule(
        field: SmartField.lastPlayedMs,
        op: SmartOp.withinLastDays,
        value: '30',
      ),
    ],
    sortField: 'recent',
    ascending: false,
    limit: 50,
  ),
  SmartPlaylistDef(
    name: 'Long tracks',
    rules: [
      SmartRule(
        field: SmartField.durationMs,
        op: SmartOp.greaterThan,
        value: '300000',
      ),
    ],
    sortField: 'duration',
    ascending: false,
    limit: 50,
  ),
  SmartPlaylistDef(
    name: 'Favourites',
    rules: [SmartRule(field: SmartField.liked, op: SmartOp.isTrue)],
  ),
  SmartPlaylistDef(
    name: 'Unheard',
    rules: [
      SmartRule(field: SmartField.playCount, op: SmartOp.equals, value: '0'),
    ],
    sortField: 'title',
  ),
];

/// Encodes definitions for prefs storage.
String encodeSmartPlaylists(List<SmartPlaylistDef> defs) => jsonEncode({
  'playlists': [for (final d in defs) d.toJson()],
});

/// Decodes stored definitions (tolerant; malformed → empty).
List<SmartPlaylistDef> decodeSmartPlaylists(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const [];
    final list = decoded['playlists'];
    if (list is! List) return const [];
    return [
      for (final entry in list) ?SmartPlaylistDef.fromJson(entry),
    ];
  } catch (_) {
    return const [];
  }
}

/// Resolves [def] against [tracks] with listen stats + favourites.
/// Empty rule list matches everything (browse-all semantics).
/// Results are deduped by id in library order, then sorted/limited.
List<Track> resolveSmartPlaylist(
  SmartPlaylistDef def,
  List<Track> tracks, {
  Map<String, ({int count, int lastMs})> listens = const {},
  Set<String> favouriteIds = const {},
  required int nowMs,
}) {
  final seen = <String>{};
  final out = <Track>[];
  for (final t in tracks) {
    if (!seen.add(t.id)) continue;
    if (_matches(def, t, listens, favouriteIds, nowMs)) out.add(t);
  }
  final sorted = [...out];
  final sortField = def.sortField;
  if (sortField != null) {
    int byTitle(Track a, Track b) =>
        a.title.toLowerCase().compareTo(b.title.toLowerCase());
    sorted.sort((a, b) {
      final r = switch (sortField) {
        'artist' => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
        'album' => a.album.toLowerCase().compareTo(b.album.toLowerCase()),
        'year' => a.year.compareTo(b.year),
        'duration' => a.ms.compareTo(b.ms),
        'plays' => (listens[a.id]?.count ?? 0).compareTo(
          listens[b.id]?.count ?? 0,
        ),
        'recent' => (listens[a.id]?.lastMs ?? 0).compareTo(
          listens[b.id]?.lastMs ?? 0,
        ),
        _ => byTitle(a, b),
      };
      if (r != 0) return def.ascending ? r : -r;
      return byTitle(a, b);
    });
  }
  final limit = def.limit;
  if (limit != null && limit > 0 && sorted.length > limit) {
    return sorted.sublist(0, limit);
  }
  return sorted;
}

bool _matches(
  SmartPlaylistDef def,
  Track t,
  Map<String, ({int count, int lastMs})> listens,
  Set<String> favouriteIds,
  int nowMs,
) {
  if (def.rules.isEmpty) return true;
  final results = [
    for (final r in def.rules)
      _testRule(r, t, listens[t.id], favouriteIds.contains(t.id), nowMs),
  ];
  return switch (def.mode) {
    RuleMode.and => results.every((r) => r),
    RuleMode.or => results.any((r) => r),
  };
}

bool _testRule(
  SmartRule rule,
  Track t,
  ({int count, int lastMs})? listen,
  bool liked,
  int nowMs,
) {
  final fieldValue = switch (rule.field) {
    SmartField.title => t.title,
    SmartField.artist => t.artist,
    SmartField.album => t.album,
    SmartField.genre => t.genre,
    SmartField.folder => t.folder,
    SmartField.year => '${t.year}',
    SmartField.durationMs => '${t.ms}',
    SmartField.playCount => '${listen?.count ?? 0}',
    SmartField.lastPlayedMs => '${listen?.lastMs ?? 0}',
    SmartField.liked => liked ? 'true' : 'false',
    SmartField.rating => '${t.rating ?? 0}',
  };
  final needle = rule.value.trim();
  final numValue = double.tryParse(fieldValue);
  final numNeedle = double.tryParse(needle);
  return switch (rule.op) {
    SmartOp.contains => fieldValue.toLowerCase().contains(needle.toLowerCase()),
    SmartOp.equals =>
      numValue != null && numNeedle != null
          ? numValue == numNeedle
          : fieldValue.toLowerCase() == needle.toLowerCase(),
    SmartOp.greaterThan =>
      numValue != null && numNeedle != null && numValue > numNeedle,
    SmartOp.lessThan =>
      numValue != null && numNeedle != null && numValue < numNeedle,
    SmartOp.isTrue => fieldValue == 'true',
    SmartOp.isFalse => fieldValue == 'false',
    SmartOp.withinLastDays =>
      numNeedle != null &&
          numValue != null &&
          numValue > 0 &&
          numValue >= nowMs - numNeedle.toInt() * 86400000,
  };
}
