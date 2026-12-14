import 'track.dart';

/// Deterministic smart-playlist rule engine (Namida-style filters, clean-room).
///
/// Pure Dart: no Flutter imports, no I/O, no clock reads unless a caller omits
/// `nowMs`. Everything funnels through [evaluate], [sortSmart] and
/// [applyLimit], so a playlist is reproducible from its [SmartRules] JSON plus
/// the same [SmartInput].
///
/// ## Approximations (v1)
///
/// * **Totals only.** [ListenAgg] carries lifetime aggregates, not per-listen
///   rows. "Plays in the last N days" therefore cannot be measured exactly;
///   [SmartRules.topPlayed] approximates it as *last play inside the window
///   and lifetime count at least a threshold*. [SmartRules.forgottenFavorites]
///   is exact in the other direction: a last play older than N days plus a
///   lifetime minimum is enough.
/// * **Added date.** Sonata does not persist an added timestamp for remote
///   sources, so `addedDaysAgo` uses [Track.modified] as a proxy and treats a
///   zero stamp as unknown. Local files are close enough; streaming rows may
///   have no value at all.
/// * **No rating field.** [Track] has no user rating, so there is no
///   `ratingMin` field in v1. `favourite` (membership of
///   `Library.likes`) is the only user-signal the model supports; it is not a
///   substitute for stars, so a rating filter is deferred rather than faked.
/// * **Unknown metadata is zero.** `year`, `bpm` and `ms` default to 0 when a
///   source does not report them, and 0 is compared like any other number. A
///   `durationMaxMs` bound will therefore admit radio items with unknown
///   length; callers that care should pre-filter with `Track.isFullLength`.
/// * **Never played.** A track with no [ListenAgg] (or a zero count) has no
///   play date. Date rules treat it as infinitely long ago: `withinDays` and
///   `lt`/`lte`/`eq` do not match, `gt`/`gte` do.
/// * **Day numbers** are whole UTC days since the epoch (`ms ~/ 86400000`), so
///   `randomDaily` reshuffles at UTC midnight, not local midnight.

const int msPerDay = 86400000;

/// Lifetime listening totals for one track id.
///
/// Mirrors `Library.history`'s aggregate row (`count`, `seconds`, newest
/// stamp) plus an optional first-listen stamp that current queries do not
/// expose yet; integration may pass 0 for [firstMs].
class ListenAgg {
  const ListenAgg({
    required this.count,
    required this.seconds,
    required this.lastMs,
    this.firstMs = 0,
  });

  /// Number of logged listen sessions.
  final int count;

  /// Total seconds listened.
  final int seconds;

  /// Epoch milliseconds of the most recent listen, 0 when unknown.
  final int lastMs;

  /// Epoch milliseconds of the first listen, 0 when unknown.
  final int firstMs;

  @override
  bool operator ==(Object other) =>
      other is ListenAgg &&
      other.count == count &&
      other.seconds == seconds &&
      other.lastMs == lastMs &&
      other.firstMs == firstMs;

  @override
  int get hashCode => Object.hash(count, seconds, lastMs, firstMs);

  @override
  String toString() =>
      'ListenAgg(count: $count, seconds: $seconds, lastMs: $lastMs, '
      'firstMs: $firstMs)';
}

/// Everything a rule can consult, plus the clock the evaluation is pinned to.
class SmartInput {
  const SmartInput({
    required this.tracks,
    this.listens = const {},
    this.favouriteIds = const {},
    required this.nowMs,
  });

  /// Candidate library, in the order [evaluate] preserves.
  final List<Track> tracks;

  /// Lifetime aggregates keyed by [Track.id].
  final Map<String, ListenAgg> listens;

  /// Ids in the favourites shelf (`Library.likes`).
  final Set<String> favouriteIds;

  /// Evaluation clock; injected so results are reproducible.
  final int nowMs;

  ListenAgg? aggFor(String trackId) => listens[trackId];
}

/// Boolean mode for [SmartGroup.rules] and [SmartRules.groups].
enum Logic { all, any }

/// Field addressed by a [SmartRule].
///
/// Bounds are expressed through [SmartOp]: `yearMin` is
/// `field: year, op: gte`, `durationMaxMs` is `field: durationMs, op: lte`,
/// and so on. Named constructors below spell the common bounds out.
enum SmartField {
  plays,
  secondsListened,
  lastPlayedDaysAgo,
  addedDaysAgo,
  neverPlayed,
  favourite,
  title,
  artist,
  album,
  genre,
  year,
  durationMs,
  bpm,
}

/// Comparison applied by a [SmartRule].
enum SmartOp {
  gt,
  gte,
  lt,
  lte,
  eq,
  contains,
  notContains,
  isTrue,
  isFalse,

  /// "at most N days ago"; also the only date op a missing stamp can satisfy.
  withinDays,
}

/// How a [SmartField] is read, so a UI can pick the right editor widget.
enum SmartKind { number, date, flag, text }

const Map<SmartField, SmartKind> _kinds = {
  SmartField.plays: SmartKind.number,
  SmartField.secondsListened: SmartKind.number,
  SmartField.lastPlayedDaysAgo: SmartKind.date,
  SmartField.addedDaysAgo: SmartKind.date,
  SmartField.neverPlayed: SmartKind.flag,
  SmartField.favourite: SmartKind.flag,
  SmartField.title: SmartKind.text,
  SmartField.artist: SmartKind.text,
  SmartField.album: SmartKind.text,
  SmartField.genre: SmartKind.text,
  SmartField.year: SmartKind.number,
  SmartField.durationMs: SmartKind.number,
  SmartField.bpm: SmartKind.number,
};

/// One immutable comparison.
///
/// Numbers and days use [value]; text uses [text]; flags use [op] only.
/// [fromJson] throws [FormatException] on an unknown field or op so a corrupt
/// stored playlist fails loudly instead of matching everything.
class SmartRule {
  const SmartRule(this.field, this.op, {this.value, this.text});

  const SmartRule.number(this.field, this.op, num amount)
    : value = amount,
      text = null;

  const SmartRule.textual(this.field, this.op, String needle)
    : text = needle,
      value = null;

  const SmartRule.flag(this.field, {bool expected = true})
    : op = expected ? SmartOp.isTrue : SmartOp.isFalse,
      value = null,
      text = null;

  /// `plays >= n`.
  const SmartRule.minPlays(int n)
    : this.number(SmartField.plays, SmartOp.gte, n);

  /// `plays <= n`.
  const SmartRule.maxPlays(int n)
    : this.number(SmartField.plays, SmartOp.lte, n);

  /// Last play within [days] (never played does not match).
  const SmartRule.playedWithinDays(int days)
    : this.number(SmartField.lastPlayedDaysAgo, SmartOp.withinDays, days);

  /// Last play strictly older than [days].
  const SmartRule.lastPlayedBeforeDays(int days)
    : this.number(SmartField.lastPlayedDaysAgo, SmartOp.gt, days);

  const SmartRule.neverPlayed() : this.flag(SmartField.neverPlayed);

  const SmartRule.favourite() : this.flag(SmartField.favourite);

  /// `year >= y`.
  const SmartRule.yearMin(int y) : this.number(SmartField.year, SmartOp.gte, y);

  /// `year <= y`.
  const SmartRule.yearMax(int y) : this.number(SmartField.year, SmartOp.lte, y);

  const SmartRule.durationMinMs(int ms)
    : this.number(SmartField.durationMs, SmartOp.gte, ms);

  const SmartRule.durationMaxMs(int ms)
    : this.number(SmartField.durationMs, SmartOp.lte, ms);

  const SmartRule.bpmMin(int bpm)
    : this.number(SmartField.bpm, SmartOp.gte, bpm);

  const SmartRule.bpmMax(int bpm)
    : this.number(SmartField.bpm, SmartOp.lte, bpm);

  const SmartRule.titleContains(String needle)
    : this.textual(SmartField.title, SmartOp.contains, needle);

  const SmartRule.artistContains(String needle)
    : this.textual(SmartField.artist, SmartOp.contains, needle);

  const SmartRule.albumContains(String needle)
    : this.textual(SmartField.album, SmartOp.contains, needle);

  const SmartRule.genreContains(String needle)
    : this.textual(SmartField.genre, SmartOp.contains, needle);

  final SmartField field;
  final SmartOp op;

  /// Right-hand side for number and day comparisons.
  final num? value;

  /// Right-hand side for text comparisons.
  final String? text;

  SmartKind get kind => _kinds[field] ?? SmartKind.number;

  Map<String, dynamic> toJson() => {
    'field': field.name,
    'op': op.name,
    if (value != null) 'value': value,
    if (text != null) 'text': text,
  };

  factory SmartRule.fromJson(Map<String, dynamic> json) {
    final fieldName = json['field'];
    final opName = json['op'];
    final field = SmartField.values.asNameMap()[fieldName];
    final op = SmartOp.values.asNameMap()[opName];
    if (field == null || op == null) {
      throw FormatException('Unknown smart rule', json);
    }
    final value = json['value'];
    final text = json['text'];
    return SmartRule(
      field,
      op,
      value: value is num ? value : null,
      text: text is String ? text : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SmartRule &&
      other.field == field &&
      other.op == op &&
      other.value == value &&
      other.text == text;

  @override
  int get hashCode => Object.hash(field, op, value, text);

  @override
  String toString() =>
      'SmartRule(${field.name} ${op.name} ${text ?? value ?? ''})'.trim();
}

/// A set of rules combined with a single [logic].
class SmartGroup {
  const SmartGroup(this.rules, {this.logic = Logic.all});

  final List<SmartRule> rules;
  final Logic logic;

  /// Groups with no rules are ignored by [SmartRules.matches].
  bool get isEmpty => rules.isEmpty;

  bool matches(SmartInput input, Track track) {
    if (rules.isEmpty) return false;
    return logic == Logic.all
        ? rules.every((r) => _matches(r, input, track))
        : rules.any((r) => _matches(r, input, track));
  }

  Map<String, dynamic> toJson() => {
    'logic': logic.name,
    'rules': [for (final r in rules) r.toJson()],
  };

  factory SmartGroup.fromJson(Map<String, dynamic> json) {
    final logicName = json['logic'];
    final raw = (json['rules'] as List?) ?? const [];
    return SmartGroup([
      for (final r in raw)
        SmartRule.fromJson(Map<String, dynamic>.from(r as Map)),
    ], logic: Logic.values.asNameMap()[logicName] ?? Logic.all);
  }

  @override
  bool operator ==(Object other) =>
      other is SmartGroup &&
      other.logic == logic &&
      _sameItems(rules, other.rules);

  @override
  int get hashCode => Object.hash(logic, Object.hashAll(rules));
}

/// A whole smart playlist: groups combined by [across].
class SmartRules {
  const SmartRules(this.groups, {this.across = Logic.all});

  /// A single all-group, the common case.
  factory SmartRules.simple(List<SmartRule> rules) =>
      SmartRules([SmartGroup(rules)]);

  final List<SmartGroup> groups;
  final Logic across;

  bool get isEmpty => groups.every((g) => g.isEmpty);

  /// Track matches when every/any non-empty group matches it. Empty groups are
  /// ignored; a ruleset with no usable group matches nothing.
  bool matches(SmartInput input, Track track) {
    final active = groups.where((g) => !g.isEmpty).toList();
    if (active.isEmpty) return false;
    return across == Logic.all
        ? active.every((g) => g.matches(input, track))
        : active.any((g) => g.matches(input, track));
  }

  Map<String, dynamic> toJson() => {
    'across': across.name,
    'groups': [for (final g in groups) g.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is SmartRules &&
      other.across == across &&
      _sameItems(other.groups, groups);

  @override
  int get hashCode => Object.hash(across, Object.hashAll(groups));

  factory SmartRules.fromJson(Map<String, dynamic> json) {
    final raw = (json['groups'] as List?) ?? const [];
    return SmartRules([
      for (final g in raw)
        SmartGroup.fromJson(Map<String, dynamic>.from(g as Map)),
    ], across: Logic.values.asNameMap()[json['across']] ?? Logic.all);
  }

  // --- Builtins -------------------------------------------------------------

  /// Played at least [minPlays] times but not in the last [days] days.
  ///
  /// The canonical "rediscover" filter; [favouriteOnly] narrows it to tracks
  /// already marked favourite. Sort with [SmartSort.randomDaily] or
  /// [SmartSort.lastPlayedDesc] for a pleasant shelf.
  static SmartRules forgottenFavorites({
    int days = 30,
    int minPlays = 1,
    bool favouriteOnly = false,
  }) => SmartRules.simple([
    SmartRule.minPlays(minPlays),
    SmartRule.lastPlayedBeforeDays(days),
    if (favouriteOnly) const SmartRule.favourite(),
  ]);

  /// Played, but only [maxPlays] times at most: promising, not yet worn out.
  ///
  /// Unplayed tracks are excluded — they belong to [neverPlayed] — because
  /// "new gem" implies a good first impression. Sonata keeps no added date for
  /// streaming rows, so freshness is approximated by a low play count.
  static SmartRules newGems({int maxPlays = 2}) => SmartRules.simple([
    const SmartRule.minPlays(1),
    SmartRule.maxPlays(maxPlays),
  ]);

  /// Most played, restricted to tracks heard in the last [days] days.
  ///
  /// Approximation: aggregates are lifetime totals, so a track's plays inside
  /// the window cannot be counted. Requiring a recent play plus a lifetime
  /// [minPlays] threshold keeps the shelf honest without per-listen rows.
  /// Sort with [SmartSort.playsDesc].
  static SmartRules topPlayed({int days = 30, int minPlays = 3}) =>
      SmartRules.simple([
        SmartRule.minPlays(minPlays),
        SmartRule.playedWithinDays(days),
      ]);

  /// Heard in the last [days] days. Sort with [SmartSort.lastPlayedDesc].
  static SmartRules recentlyPlayed({int days = 7}) =>
      SmartRules.simple([SmartRule.playedWithinDays(days)]);

  /// Never logged a listen.
  static SmartRules neverPlayed() =>
      SmartRules.simple([const SmartRule.neverPlayed()]);
}

/// Orders accepted by [sortSmart].
enum SmartSort {
  playsDesc,
  lastPlayedDesc,
  titleAsc,

  /// Stable per UTC day: same day gives the same order, a new day reshuffles.
  randomDaily,
}

// --- Evaluation -------------------------------------------------------------

bool _numbers(num actual, SmartRule rule) {
  final v = rule.value;
  if (v == null) return false;
  return switch (rule.op) {
    SmartOp.gt => actual > v,
    SmartOp.gte => actual >= v,
    SmartOp.lt => actual < v,
    SmartOp.lte => actual <= v,
    SmartOp.eq => actual == v,
    _ => false,
  };
}

bool _texts(String actual, SmartRule rule) {
  final needle = (rule.text ?? '').toLowerCase();
  final haystack = actual.toLowerCase();
  return switch (rule.op) {
    SmartOp.contains => haystack.contains(needle),
    SmartOp.notContains => !haystack.contains(needle),
    SmartOp.eq => haystack == needle,
    _ => false,
  };
}

bool _flags(bool actual, SmartRule rule) => switch (rule.op) {
  SmartOp.isTrue => actual,
  SmartOp.isFalse => !actual,
  SmartOp.eq => actual == ((rule.value ?? 0) != 0),
  _ => false,
};

/// Whole days since [stamp], clamped at 0; null when the stamp is unknown.
int? _daysAgo(int? stamp, int nowMs) {
  if (stamp == null || stamp <= 0) return null;
  final days = (nowMs - stamp) ~/ msPerDay;
  return days < 0 ? 0 : days;
}

/// Date comparison; a missing stamp ("never") is infinitely long ago.
bool _dates(int? days, SmartRule rule) {
  if (days == null) {
    return rule.op == SmartOp.gt || rule.op == SmartOp.gte;
  }
  if (rule.op == SmartOp.withinDays) {
    final window = rule.value;
    return window != null && days <= window;
  }
  return _numbers(days, rule);
}

bool _matches(SmartRule rule, SmartInput input, Track track) {
  final agg = input.listens[track.id];
  return switch (rule.field) {
    SmartField.plays => _numbers(agg?.count ?? 0, rule),
    SmartField.secondsListened => _numbers(agg?.seconds ?? 0, rule),
    SmartField.lastPlayedDaysAgo => _dates(
      _daysAgo(agg?.lastMs, input.nowMs),
      rule,
    ),
    SmartField.addedDaysAgo => _dates(
      _daysAgo(track.modified, input.nowMs),
      rule,
    ),
    SmartField.neverPlayed => _flags(agg == null || agg.count == 0, rule),
    SmartField.favourite => _flags(input.favouriteIds.contains(track.id), rule),
    SmartField.title => _texts(track.title, rule),
    SmartField.artist => _texts(track.artist, rule),
    SmartField.album => _texts(track.album, rule),
    SmartField.genre => _texts(track.genre, rule),
    SmartField.year => _numbers(track.year, rule),
    SmartField.durationMs => _numbers(track.ms, rule),
    SmartField.bpm => _numbers(track.bpm, rule),
  };
}

/// Tracks matching [rules], in [SmartInput.tracks] order.
List<Track> evaluate(SmartRules rules, SmartInput input) => [
  for (final t in input.tracks)
    if (rules.matches(input, t)) t,
];

// --- Sorting ----------------------------------------------------------------

int _byTitle(Track a, Track b) {
  final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
  return c != 0 ? c : a.id.compareTo(b.id);
}

/// FNV-1a over UTF-16 code units, folded to 32 bits so results are exact on
/// every platform (including the web).
int _hash32(String value) {
  var h = 0x811c9dc5;
  for (final unit in value.codeUnits) {
    for (final byte in [unit & 0xff, (unit >> 8) & 0xff]) {
      h = ((h ^ byte) * 0x01000193) & 0xffffffff;
    }
  }
  return h;
}

/// Deterministic per-track, per-day ordering key.
int _dailyKey(String id, int day) {
  var x = (_hash32(id) ^ ((day * 0x9e3779b1) & 0xffffffff)) & 0xffffffff;
  x = ((x ^ (x >> 16)) * 0x7feb352d) & 0xffffffff;
  x = ((x ^ (x >> 15)) * 0x846ca68b) & 0xffffffff;
  return (x ^ (x >> 16)) & 0xffffffff;
}

/// Sorts a copy of [tracks]. Play-based orders need the same [listens] map the
/// playlist was evaluated with; [randomDaily] needs [nowMs] to be the same
/// value on every run of the day (defaults to the wall clock).
List<Track> sortSmart(
  List<Track> tracks,
  SmartSort sort, {
  Map<String, ListenAgg> listens = const {},
  int? nowMs,
}) {
  final out = [...tracks];
  int plays(Track t) => listens[t.id]?.count ?? 0;
  int last(Track t) => listens[t.id]?.lastMs ?? 0;
  switch (sort) {
    case SmartSort.playsDesc:
      out.sort((a, b) {
        final c = plays(b).compareTo(plays(a));
        return c != 0 ? c : _byTitle(a, b);
      });
    case SmartSort.lastPlayedDesc:
      out.sort((a, b) {
        final c = last(b).compareTo(last(a));
        return c != 0 ? c : _byTitle(a, b);
      });
    case SmartSort.titleAsc:
      out.sort(_byTitle);
    case SmartSort.randomDaily:
      final day = (nowMs ?? DateTime.now().millisecondsSinceEpoch) ~/ msPerDay;
      out.sort((a, b) {
        final c = _dailyKey(a.id, day).compareTo(_dailyKey(b.id, day));
        return c != 0 ? c : a.id.compareTo(b.id);
      });
  }
  return out;
}

// --- Limits -----------------------------------------------------------------

/// Caps a playlist by track count and/or total duration.
///
/// Tracks are taken in order until either cap would be exceeded. The first
/// track is always kept, even if it alone exceeds [maxMs], so a limit never
/// yields an empty playlist. Unknown durations (`ms == 0`) add nothing.
List<Track> applyLimit(List<Track> tracks, {int? maxTracks, int? maxMs}) {
  if (maxTracks == null && maxMs == null) return [...tracks];
  final out = <Track>[];
  var total = 0;
  for (final t in tracks) {
    if (maxTracks != null && out.length >= maxTracks) break;
    if (maxMs != null && out.isNotEmpty && total + t.ms > maxMs) break;
    out.add(t);
    total += t.ms;
  }
  return out;
}

bool _sameItems<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
