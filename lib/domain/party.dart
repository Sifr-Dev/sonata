/// Party mode protocol + replicated room state (Wave 5, LAN sync/party).
///
/// Wire format: UTF-8 JSON `[typeName, rev, payload]`, mirroring the
/// anchor+gate design: the host alone holds authority and emits
/// sequenced events (`rev = previous + 1`); every member applies the
/// same events to an identical [PartyState]. Guests predict movement
/// locally from the host's [PartyAnchor] (`positionMs` at host clock
/// `atMs`, playing or paused) and resync whenever they drift.
///
/// Pure Dart (no IO/Flutter) so the protocol and state machine are
/// unit-testable and shared by the WebSocket transport, the host
/// authority, and the playback binding.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'track.dart';

/// Protocol version carried in the discovery/hello exchange. Bump on
/// breaking payload changes; peers with a different version refuse
/// to join instead of misbehaving.
const int kPartyVersion = 1;

/// Default LAN TCP port for the party WebSocket server.
const int kPartyDefaultPort = 42888;

/// Default UDP port for LAN room discovery broadcasts.
const int kPartyDiscoveryPort = 42889;

/// UDP discovery datagram prefix and response prefix.
const String kPartyDiscoverProbe = 'SONATA-PARTY-DISCOVER:$kPartyVersion';
const String kPartyDiscoverReply = 'SONATA-PARTY-HERE:$kPartyVersion:';

abstract final class PartyLimits {
  static const int maxEntries = 2000;
  static const int maxEntriesPerGuestAdd = 50;
  static const int maxTextLength = 120;
  static const int maxNameLength = 40;
  static const int maxRoomNameLength = 60;
  static const int maxChatLength = 500;
  static const int maxChatHistory = 200;
  static const int snapshotChunkSize = 200;
  static const int maxMessageBytes = 4 * 1024 * 1024;
}

enum PartyRole {
  host,
  admin,
  guest;

  bool get isPrivileged => this != guest;
}

class PartyPermissions {
  const PartyPermissions({
    this.control = false,
    this.add = true,
    this.edit = false,
    this.chat = true,
  });

  final bool control;
  final bool add;
  final bool edit;
  final bool chat;

  factory PartyPermissions.fromBits(int bits) => PartyPermissions(
    control: bits & 1 != 0,
    add: bits & 2 != 0,
    edit: bits & 4 != 0,
    chat: bits & 8 != 0,
  );

  int toBits() =>
      (control ? 1 : 0) | (add ? 2 : 0) | (edit ? 4 : 0) | (chat ? 8 : 0);

  PartyPermissions copyWith({
    bool? control,
    bool? add,
    bool? edit,
    bool? chat,
  }) => PartyPermissions(
    control: control ?? this.control,
    add: add ?? this.add,
    edit: edit ?? this.edit,
    chat: chat ?? this.chat,
  );

  @override
  bool operator ==(Object other) =>
      other is PartyPermissions &&
      other.control == control &&
      other.add == add &&
      other.edit == edit &&
      other.chat == chat;

  @override
  int get hashCode => Object.hash(control, add, edit, chat);
}

class PartyMember {
  const PartyMember({
    required this.n,
    required this.name,
    required this.role,
    required this.listening,
  });

  final int n;
  final String name;
  final PartyRole role;
  final bool listening;

  factory PartyMember.fromList(List list) => PartyMember(
    n: list[0] as int,
    name: _clampText(list[1], PartyLimits.maxNameLength),
    role: PartyRole.values[list[2] as int],
    listening: list[3] == 1,
  );

  List<Object> toList() => [n, name, role.index, listening ? 1 : 0];

  PartyMember copyWith({PartyRole? role, bool? listening}) => PartyMember(
    n: n,
    name: name,
    role: role ?? this.role,
    listening: listening ?? this.listening,
  );
}

String _clampText(Object? value, int max) {
  if (value is! String) return '';
  final trimmed = value.trim();
  return trimmed.length > max ? trimmed.substring(0, max) : trimmed;
}

/// Stable cross-device fingerprint for matching a local track on
/// another party member's device (ids differ per device). FNV-1a over
/// the normalized title/artist/album-ish key; album is intentionally
/// omitted from the key so re-tagged albums still match, duration is
/// rounded to seconds. Result fits in 31 bits so it is JSON/JS-safe.
int partyTrackFingerprint({
  required String title,
  required String artist,
  required int durationMs,
}) {
  final key =
      '${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}|${(durationMs / 1000).round()}';
  var hash = 0xcbf29ce484222325;
  for (final unit in key.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return (hash ^ (hash >> 32)) & 0x7FFFFFFF;
}

class PartyEntry {
  PartyEntry({
    required this.id,
    required this.by,
    required this.trackId,
    required this.fingerprint,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
  });

  final int id;

  /// Member number who added the entry.
  final int by;

  /// Track id on the adding device (host-local for host entries,
  /// member-local for guest entries). Never empty.
  final String trackId;

  /// Cross-device match fingerprint (see [partyTrackFingerprint]).
  final int fingerprint;

  final String title;
  final String artist;
  final String album;
  int durationMs;

  static String _trackId(Object? value) {
    if (value is! String) return '';
    final t = value.trim();
    return t.length > 160 ? t.substring(0, 160) : t;
  }

  /// Throws [FormatException] on malformed input. [id] & [by] override
  /// what the list carries (the host never trusts ids from members).
  factory PartyEntry.fromList(List list, {int? id, int? by}) {
    final trackId = _trackId(list[2]);
    if (trackId.isEmpty) {
      throw const FormatException('party entry without track id');
    }
    final rawFp = list[3];
    final fingerprint = rawFp is int ? rawFp : 0;
    final rawDuration = list[7];
    final durationMs = rawDuration is int ? rawDuration : 0;
    return PartyEntry(
      id: id ?? list[0] as int,
      by: by ?? list[1] as int,
      trackId: trackId,
      fingerprint: fingerprint,
      title: _clampText(list[4], PartyLimits.maxTextLength),
      artist: _clampText(list[5], PartyLimits.maxTextLength),
      album: _clampText(list[6], PartyLimits.maxTextLength),
      durationMs: durationMs < 0 ? 0 : durationMs,
    );
  }

  List<Object?> toList() => [
    id,
    by,
    trackId,
    fingerprint,
    title,
    artist,
    album,
    durationMs,
  ];
}

/// Host playback timeline anchor: [positionMs] was true at the host
/// clock time [atMs]; when [playing] a member predicts the current
/// position as `positionMs + (nowMs - atMs) * speed`.
class PartyAnchor {
  const PartyAnchor({
    required this.entryId,
    required this.positionMs,
    required this.atMs,
    required this.playing,
    this.speed = 1.0,
  });

  final int entryId;
  final int positionMs;
  final int atMs;
  final bool playing;
  final double speed;

  static const PartyAnchor empty = PartyAnchor(
    entryId: 0,
    positionMs: 0,
    atMs: 0,
    playing: false,
  );

  factory PartyAnchor.fromList(List list) => PartyAnchor(
    entryId: list[0] as int,
    positionMs: list[1] as int,
    atMs: list[2] as int,
    playing: list[3] == 1,
    speed: (list[4] as num).toDouble(),
  );

  List<Object> toList() => [entryId, positionMs, atMs, playing ? 1 : 0, speed];

  /// Predicted position at [nowMs]; never negative. Non-positive
  /// elapsed time returns [positionMs] unchanged (clock skew).
  int positionAt(int nowMs) {
    if (!playing) return positionMs < 0 ? 0 : positionMs;
    final elapsed = nowMs - atMs;
    if (elapsed <= 0) return positionMs < 0 ? 0 : positionMs;
    final advanced = positionMs + (elapsed * speed).round();
    return advanced < 0 ? 0 : advanced;
  }

  int positionClamped(int nowMs, int durationMs) {
    final p = positionAt(nowMs);
    if (durationMs <= 0) return p;
    return p > durationMs ? durationMs : p;
  }

  @override
  bool operator ==(Object other) =>
      other is PartyAnchor &&
      other.entryId == entryId &&
      other.positionMs == positionMs &&
      other.atMs == atMs &&
      other.playing == playing &&
      other.speed == speed;

  @override
  int get hashCode => Object.hash(entryId, positionMs, atMs, playing, speed);
}

enum PartyRepeatMode { off, one, all }

class PartyRepeat {
  const PartyRepeat({required this.mode});

  final PartyRepeatMode mode;

  static const PartyRepeat initial = PartyRepeat(mode: PartyRepeatMode.all);

  factory PartyRepeat.fromName(String name) => PartyRepeat(
    mode: PartyRepeatMode.values.firstWhere(
      (m) => m.name == name,
      orElse: () => PartyRepeatMode.all,
    ),
  );

  String toName() => mode.name;

  @override
  bool operator ==(Object other) => other is PartyRepeat && other.mode == mode;

  @override
  int get hashCode => mode.hashCode;
}

class PartyChatMessage {
  const PartyChatMessage({
    required this.n,
    required this.name,
    required this.text,
    required this.atMs,
  });

  final int n;
  final String name;
  final String text;
  final int atMs;

  factory PartyChatMessage.fromList(List list) {
    final rawText = list[2] is String ? list[2] as String : '';
    final text = rawText.length > PartyLimits.maxChatLength
        ? rawText.substring(0, PartyLimits.maxChatLength)
        : rawText;
    return PartyChatMessage(
      n: list[0] as int,
      name: _clampText(list[1], PartyLimits.maxNameLength),
      text: text,
      atMs: list[3] as int,
    );
  }

  List<Object> toList() => [n, name, text, atMs];
}

/// How close this device is to the host timeline.
enum PartySyncState { idle, inSync, catchingUp, pausedLocally, unavailable }

/// Pure drift classification: paused anchor + paused local is in sync;
/// a playing anchor with local paused/behind is catching up; playing
/// within [toleranceMs] is in sync.
PartySyncState partySyncState({
  required PartyAnchor anchor,
  required int nowMs,
  required bool localPlaying,
  required int localPositionMs,
  int toleranceMs = 1200,
}) {
  if (anchor.entryId == 0) return PartySyncState.idle;
  if (!anchor.playing) {
    return localPlaying ? PartySyncState.catchingUp : PartySyncState.inSync;
  }
  if (!localPlaying) return PartySyncState.pausedLocally;
  final drift = (localPositionMs - anchor.positionAt(nowMs)).abs();
  return drift <= toleranceMs
      ? PartySyncState.inSync
      : PartySyncState.catchingUp;
}

enum PartyDenyReason { permission, invalid, queueFull }

enum PartyMsgType {
  // ---- commands, member -> host ----
  hello,
  sync,
  play,
  pause,
  seek,
  skip,
  next,
  previous,
  repeat,
  add,
  remove,
  move,
  setQueue,
  chat,
  listening,
  ended,

  // ---- events, host -> members ----
  snapshot,
  entriesChunk,
  anchor,
  repeatChanged,
  added,
  removed,
  moved,
  queueSet,
  member,
  memberGone,
  permsChanged,
  chatted,
  denied;

  static final Map<String, PartyMsgType> lookupMap = {
    for (final t in values) t.name: t,
  };

  bool get isCommand => index <= ended.index;
}

/// Wire message: JSON `[typeName, rev, payload]`. `rev` is 0 for
/// commands and for chunks of an individually-sent snapshot.
class PartyMsg {
  const PartyMsg(this.type, this.data, {this.rev = 0});

  final PartyMsgType type;
  final int rev;
  final Map<String, dynamic> data;

  static const Map<String, dynamic> _empty = <String, dynamic>{};
  static final JsonEncoder _jsonEncoder = JsonEncoder();
  static const Utf8Decoder _utf8Decoder = Utf8Decoder();

  String toWire() => _jsonEncoder.convert([type.name, rev, data]);

  Uint8List encode() => Uint8List.fromList(utf8.encode(toWire()));

  /// Throws [FormatException] on malformed input.
  static PartyMsg decode(Uint8List bytes) =>
      decodeString(_utf8Decoder.convert(bytes));

  static PartyMsg decodeString(String raw) {
    if (raw.length > PartyLimits.maxMessageBytes) {
      throw const FormatException('party message too large');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List || decoded.length != 3) {
      throw const FormatException('malformed party message');
    }
    final type = PartyMsgType.lookupMap[decoded[0]];
    if (type == null) {
      throw FormatException('unknown party message: ${decoded[0]}');
    }
    final rev = decoded[1];
    final data = decoded[2];
    if (rev is! int || data is! Map) {
      throw const FormatException('malformed party payload');
    }
    return PartyMsg(type, Map<String, dynamic>.from(data), rev: rev);
  }

  PartyMsg withRev(int rev) => PartyMsg(type, data, rev: rev);

  // ---- commands ----

  factory PartyMsg.hello({
    required String name,
    required bool listening,
    required String version,
  }) => PartyMsg(PartyMsgType.hello, {
    'n': _clampText(name, PartyLimits.maxNameLength),
    'l': listening,
    'v': version,
  });

  const PartyMsg.sync() : this(PartyMsgType.sync, _empty);
  const PartyMsg.play() : this(PartyMsgType.play, _empty);
  const PartyMsg.pause() : this(PartyMsgType.pause, _empty);
  factory PartyMsg.seek(int positionMs) =>
      PartyMsg(PartyMsgType.seek, {'p': positionMs});
  factory PartyMsg.skip(int entryId) =>
      PartyMsg(PartyMsgType.skip, {'id': entryId});
  const PartyMsg.next() : this(PartyMsgType.next, _empty);
  const PartyMsg.previous() : this(PartyMsgType.previous, _empty);
  factory PartyMsg.repeat(PartyRepeat repeat) =>
      PartyMsg(PartyMsgType.repeat, {'r': repeat.toName()});

  /// [afterId]: null appends, 0 inserts at the start, -1 inserts after
  /// the current entry, anything else inserts after that entry id.
  factory PartyMsg.add(
    List<PartyEntry> entries, {
    int? afterId,
    int? playIndex,
  }) => PartyMsg(PartyMsgType.add, {
    'e': _entriesToList(entries),
    'a': ?afterId,
    'pi': ?playIndex,
  });

  factory PartyMsg.remove(List<int> ids) =>
      PartyMsg(PartyMsgType.remove, {'ids': ids});
  factory PartyMsg.move(int id, int afterId) =>
      PartyMsg(PartyMsgType.move, {'id': id, 'a': afterId});
  factory PartyMsg.setQueue(
    List<PartyEntry> entries, {
    required int index,
    required int positionMs,
    required bool playing,
  }) => PartyMsg(PartyMsgType.setQueue, {
    'e': _entriesToList(entries),
    'i': index,
    'p': positionMs,
    'pl': playing,
  });

  factory PartyMsg.chat(String text) =>
      PartyMsg(PartyMsgType.chat, {'t': text});
  factory PartyMsg.listening(bool listening) =>
      PartyMsg(PartyMsgType.listening, {'l': listening});
  factory PartyMsg.ended(int entryId) =>
      PartyMsg(PartyMsgType.ended, {'id': entryId});

  // ---- events ----

  factory PartyMsg.snapshot({
    required int epoch,
    required int selfN,
    required String roomName,
    required Iterable<PartyMember> members,
    required PartyPermissions perms,
    required PartyAnchor anchor,
    required PartyRepeat repeat,
    required Iterable<PartyChatMessage> chat,
    required List<PartyEntry> entries,
    required bool more,
  }) => PartyMsg(PartyMsgType.snapshot, {
    'ep': epoch,
    'me': selfN,
    'n': _clampText(roomName, PartyLimits.maxRoomNameLength),
    'ms': [for (final m in members) m.toList()],
    'p': perms.toBits(),
    'a': anchor.toList(),
    'r': repeat.toName(),
    'c': [for (final c in chat) c.toList()],
    'e': _entriesToList(entries),
    'm': more,
  });

  factory PartyMsg.anchor(PartyAnchor anchor) =>
      PartyMsg(PartyMsgType.anchor, {'a': anchor.toList()});
  factory PartyMsg.repeatChanged(PartyRepeat repeat) =>
      PartyMsg(PartyMsgType.repeatChanged, {'r': repeat.toName()});
  factory PartyMsg.added(List<PartyEntry> entries, int index) =>
      PartyMsg(PartyMsgType.added, {'e': _entriesToList(entries), 'i': index});
  factory PartyMsg.removed(List<int> ids, PartyAnchor? anchor) => PartyMsg(
    PartyMsgType.removed,
    {'ids': ids, if (anchor != null) 'a': anchor.toList()},
  );
  factory PartyMsg.moved(int id, int toIndex) =>
      PartyMsg(PartyMsgType.moved, {'id': id, 'i': toIndex});
  factory PartyMsg.queueSet(
    List<PartyEntry> entries,
    PartyAnchor anchor, {
    required bool more,
  }) => PartyMsg(PartyMsgType.queueSet, {
    'e': _entriesToList(entries),
    'a': anchor.toList(),
    'm': more,
  });
  factory PartyMsg.entriesChunk(
    List<PartyEntry> entries, {
    required bool more,
  }) => PartyMsg(PartyMsgType.entriesChunk, {
    'e': _entriesToList(entries),
    'm': more,
  });
  factory PartyMsg.member(PartyMember member) =>
      PartyMsg(PartyMsgType.member, {'m': member.toList()});
  factory PartyMsg.memberGone(int n) =>
      PartyMsg(PartyMsgType.memberGone, {'n': n});
  factory PartyMsg.permsChanged(PartyPermissions perms) =>
      PartyMsg(PartyMsgType.permsChanged, {'p': perms.toBits()});
  factory PartyMsg.chatted(PartyChatMessage message) =>
      PartyMsg(PartyMsgType.chatted, {'c': message.toList()});
  factory PartyMsg.denied(PartyMsgType command, PartyDenyReason reason) =>
      PartyMsg(PartyMsgType.denied, {'c': command.name, 'r': reason.index});

  static List<List<Object?>> _entriesToList(List<PartyEntry> entries) => [
    for (final e in entries) e.toList(),
  ];
}

/// One entry from the wire plus the host-assigned metadata.
List<PartyEntry> partyParseEntries(Object? raw) {
  if (raw is! List) throw const FormatException('entries is not a list');
  return [
    for (final item in raw)
      if (item is List)
        PartyEntry.fromList(item)
      else
        throw const FormatException('entry is not a list'),
  ];
}

/// Replicated room state, identical on every member. Mutated only
/// through [apply] with events authored by the host authority.
class PartyState {
  PartyState({this.selfN = 0});

  /// Called after any accepted mutation (host or listener UI refresh).
  void Function()? listener;

  int selfN;
  int epoch = 0;
  int rev = 0;
  String roomName = '';
  PartyPermissions perms = const PartyPermissions();
  PartyAnchor anchor = PartyAnchor.empty;
  PartyRepeat repeat = PartyRepeat.initial;

  final List<PartyEntry> _entries = [];
  final Map<int, PartyMember> _members = {};
  final List<PartyChatMessage> _chat = [];
  final Map<int, int> _indexById = {};
  bool _indexDirty = false;
  bool _loading = false;

  List<PartyEntry> get entries => List.unmodifiable(_entries);
  Map<int, PartyMember> get members => Map.unmodifiable(_members);
  List<PartyChatMessage> get chat => List.unmodifiable(_chat);
  bool get isLoading => _loading;

  int indexOfId(int id) {
    if (_indexDirty) {
      _indexById.clear();
      for (var i = 0; i < _entries.length; i++) {
        _indexById[_entries[i].id] = i;
      }
      _indexDirty = false;
    }
    return _indexById[id] ?? -1;
  }

  int get currentIndex => indexOfId(anchor.entryId);

  PartyEntry? get currentEntry {
    final i = currentIndex;
    return i < 0 ? null : _entries[i];
  }

  PartyEntry? entryById(int id) {
    final i = indexOfId(id);
    return i < 0 ? null : _entries[i];
  }

  PartyMember? get selfMember => _members[selfN];

  int get maxEntryId {
    var max = 0;
    for (final e in _entries) {
      if (e.id > max) max = e.id;
    }
    return max;
  }

  bool canControl(PartyMember? m) =>
      m != null && (m.role.isPrivileged || perms.control);
  bool canAdd(PartyMember? m) =>
      m != null && (m.role.isPrivileged || perms.add);
  bool canChat(PartyMember? m) =>
      m != null && (m.role.isPrivileged || perms.chat);
  bool canSetQueue(PartyMember? m) => m != null && m.role.isPrivileged;
  bool canEditEntry(PartyMember? m, PartyEntry e) =>
      m != null &&
      (m.role.isPrivileged || perms.edit || (perms.add && e.by == m.n));

  /// Applies [event]; returns false when it cannot be applied (missed
  /// rev, stale epoch, malformed payload) and the member should ask
  /// the host for a fresh snapshot.
  bool apply(PartyMsg event) {
    final type = event.type;
    if (type == PartyMsgType.snapshot) {
      try {
        _applySnapshot(event);
        listener?.call();
        return true;
      } catch (_) {
        return false;
      }
    }
    if (event.rev == 0 && type == PartyMsgType.entriesChunk) {
      try {
        _applyEvent(event);
        listener?.call();
        return true;
      } catch (_) {
        return false;
      }
    }
    if (event.rev != rev + 1) return false;
    try {
      _applyEvent(event);
      rev = event.rev;
      listener?.call();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _applySnapshot(PartyMsg event) {
    final data = event.data;
    final eventEpoch = data['ep'] as int;
    if (eventEpoch < epoch) return; // stale snapshot from an older room
    final membersRaw = data['ms'] as List;
    final members = [
      for (final m in membersRaw) PartyMember.fromList(m as List),
    ];
    final entries = partyParseEntries(data['e']);
    final chatRaw = data['c'] as List;
    final chat = [
      for (final c in chatRaw) PartyChatMessage.fromList(c as List),
    ];

    epoch = eventEpoch;
    rev = event.rev;
    final me = data['me'];
    if (me is int && me > 0) selfN = me;
    roomName = _clampText(data['n'], PartyLimits.maxRoomNameLength);
    perms = PartyPermissions.fromBits(data['p'] as int);
    anchor = PartyAnchor.fromList(data['a'] as List);
    repeat = PartyRepeat.fromName(data['r'] as String? ?? 'all');
    _members
      ..clear()
      ..addEntries(members.map((m) => MapEntry(m.n, m)));
    _chat
      ..clear()
      ..addAll(chat);
    if (_chat.length > PartyLimits.maxChatHistory) {
      _chat.removeRange(0, _chat.length - PartyLimits.maxChatHistory);
    }
    _entries
      ..clear()
      ..addAll(entries);
    _indexDirty = true;
    _loading = data['m'] == true;
  }

  void _applyEvent(PartyMsg event) {
    final data = event.data;
    switch (event.type) {
      case PartyMsgType.anchor:
        anchor = PartyAnchor.fromList(data['a'] as List);
      case PartyMsgType.repeatChanged:
        repeat = PartyRepeat.fromName(data['r'] as String? ?? 'all');
      case PartyMsgType.added:
        final entries = partyParseEntries(data['e']);
        final index = (data['i'] as int).clamp(0, _entries.length);
        _entries.insertAll(index, entries);
        _indexDirty = true;
      case PartyMsgType.removed:
        final ids = (data['ids'] as List).cast<int>().toSet();
        _entries.removeWhere((e) => ids.contains(e.id));
        _indexDirty = true;
        final rawAnchor = data['a'];
        if (rawAnchor is List) anchor = PartyAnchor.fromList(rawAnchor);
      case PartyMsgType.moved:
        final from = indexOfId(data['id'] as int);
        if (from < 0) return;
        if (_entries.isEmpty) return;
        final to = (data['i'] as int).clamp(0, _entries.length - 1);
        if (from == to) return;
        _entries.insert(to, _entries.removeAt(from));
        _indexDirty = true;
      case PartyMsgType.queueSet:
        final entries = partyParseEntries(data['e']);
        anchor = PartyAnchor.fromList(data['a'] as List);
        _entries
          ..clear()
          ..addAll(entries);
        _indexDirty = true;
        _loading = data['m'] == true;
      case PartyMsgType.entriesChunk:
        if (!_loading) return;
        _entries.addAll(partyParseEntries(data['e']));
        _indexDirty = true;
        _loading = data['m'] == true;
      case PartyMsgType.member:
        final member = PartyMember.fromList(data['m'] as List);
        _members[member.n] = member;
      case PartyMsgType.memberGone:
        _members.remove(data['n'] as int);
      case PartyMsgType.permsChanged:
        perms = PartyPermissions.fromBits(data['p'] as int);
      case PartyMsgType.chatted:
        final message = PartyChatMessage.fromList(data['c'] as List);
        _chat.add(message);
        if (_chat.length > PartyLimits.maxChatHistory) {
          _chat.removeAt(0);
        }
      default:
        throw FormatException('not a state event: ${event.type}');
    }
  }
}

/// Playback gate implemented by the party binding and installed on the
/// Conductor. `intercept*` return true when the action was taken over
/// by the party and must not run locally.
abstract class PartyPlaybackGate {
  bool interceptPlay() => false;
  bool interceptPause() => false;
  bool interceptSeek(Duration position) => false;
  bool interceptSkip({int? index, int offset = 0}) => false;
  bool interceptRepeat(int loopModeIndex) => false;
  bool interceptStart(
    List<Track> items,
    int initial, {
    int resumeMs = 0,
    bool paused = false,
  }) => false;
}
