/// Party host authority: the single source of truth for a party room.
///
/// Every mutation (host action or guest command) is validated here and
/// turned into a sequenced event applied to the host's own [PartyState]
/// first and then broadcast to members, so host and guests can never
/// diverge. Guests' commands are checked against [PartyPermissions] /
/// [PartyRole] and denied with a reason instead of silently dropped.
library;

import 'dart:async';

import '../../domain/party.dart';

/// Transport hooks the host authority needs. Implemented by the LAN
/// WebSocket server (or a test double).
abstract class PartyHostDelegate {
  /// Host clock used for anchors and chat timestamps.
  int nowMs();
  void broadcast(PartyMsg event);
  void sendTo(int n, PartyMsg event);

  /// Close (and optionally ban) a member's transport connection.
  void kickMember(int n);
}

class PartyHost {
  PartyHost._(this.state, this.selfN, this._delegate)
    : _nextEntryId = state.maxEntryId + 1;

  final PartyState state;
  final int selfN;
  final PartyHostDelegate _delegate;
  int _nextEntryId;
  Timer? _advanceTimer;

  static const int advanceGraceMs = 600;
  static const int endedToleranceMs = 4000;

  factory PartyHost.create({
    required PartyState state,
    required String selfName,
    required String roomName,
    required bool listening,
    required PartyRepeat repeat,
    required PartyHostDelegate delegate,
  }) {
    final now = delegate.nowMs();
    final name = selfName.trim().isEmpty ? 'Host' : selfName.trim();
    final room = roomName.trim().isEmpty ? 'Sonata party' : roomName.trim();
    final snapshot = PartyMsg.snapshot(
      epoch: now,
      selfN: 1,
      roomName: room,
      members: [
        PartyMember(
          n: 1,
          name: name.length > PartyLimits.maxNameLength
              ? name.substring(0, PartyLimits.maxNameLength)
              : name,
          role: PartyRole.host,
          listening: listening,
        ),
      ],
      perms: const PartyPermissions(),
      anchor: PartyAnchor.empty,
      repeat: repeat,
      chat: const [],
      entries: const [],
      more: false,
    );
    state.selfN = 1;
    state.apply(snapshot);
    final host = PartyHost._(state, 1, delegate);
    host._scheduleAdvance();
    return host;
  }

  void dispose() {
    _advanceTimer?.cancel();
    _advanceTimer = null;
  }

  // ---- membership ----------------------------------------------------

  /// Registers a connected member (called after a valid `hello`) and
  /// sends it the current snapshot. Guests always start as guests;
  /// a reconnecting member number keeps its existing role.
  void join(int n, String name, bool listening) {
    if (n <= 0 || n == selfN) return;
    final clean = name.trim();
    final cleanName = clean.isEmpty
        ? 'Guest'
        : clean.substring(
            0,
            clean.length > PartyLimits.maxNameLength
                ? PartyLimits.maxNameLength
                : clean.length,
          );
    final existing = state.members[n];
    final member = PartyMember(
      n: n,
      name: cleanName,
      role: existing?.role ?? PartyRole.guest,
      listening: listening,
    );
    _emit(PartyMsg.member(member));
    _sendSnapshotTo(n);
  }

  void onMemberLeft(int n) {
    if (state.members[n] == null) return;
    _emit(PartyMsg.memberGone(n));
  }

  // ---- host actions (local UI / binding) ------------------------------

  void play() {
    final anchor = state.anchor;
    final current = state.currentEntry;
    if (current == null || anchor.entryId != current.id) return;
    if (anchor.playing) return;
    _setAnchor(anchor.entryId, anchor.positionAt(_delegate.nowMs()), true);
  }

  void pause() {
    final anchor = state.anchor;
    final current = state.currentEntry;
    if (current == null || anchor.entryId != current.id) return;
    if (!anchor.playing) return;
    _setAnchor(
      anchor.entryId,
      anchor.positionClamped(_delegate.nowMs(), current.durationMs),
      false,
    );
  }

  /// Sets playing state/position directly from the host device's local
  /// playback (used by the playback binding for external changes).
  void syncFromLocal({
    required int entryId,
    required int positionMs,
    required bool playing,
  }) {
    final entry = state.entryById(entryId);
    if (entry == null) return;
    final p = positionMs < 0 ? 0 : positionMs;
    final anchor = state.anchor;
    if (anchor.entryId == entryId &&
        anchor.playing == playing &&
        !_positionDiffers(anchor, p)) {
      return;
    }
    _setAnchor(entryId, p, playing);
  }

  bool _positionDiffers(PartyAnchor anchor, int positionMs) {
    final predicted = anchor.positionAt(_delegate.nowMs());
    return (predicted - positionMs).abs() > 1200;
  }

  void seek(int positionMs) {
    final entry = state.currentEntry;
    if (entry == null) return;
    var p = positionMs < 0 ? 0 : positionMs;
    if (entry.durationMs > 0 && p > entry.durationMs) {
      p = entry.durationMs;
    }
    _setAnchor(entry.id, p, state.anchor.playing);
  }

  void skipToEntry(int entryId, {int positionMs = 0, bool? playing}) {
    final entry = state.entryById(entryId);
    if (entry == null) return;
    _setAnchor(entryId, positionMs, playing ?? true);
  }

  void next() => _skipBy(1);
  void previous() => _skipBy(-1);

  void setRepeat(PartyRepeat repeat) {
    if (state.repeat == repeat) return;
    _emit(PartyMsg.repeatChanged(repeat));
    _scheduleAdvance();
  }

  void setPermissions(PartyPermissions perms) {
    if (state.perms == perms) return;
    _emit(PartyMsg.permsChanged(perms));
  }

  void setRole(int n, PartyRole role) {
    final target = state.members[n];
    if (target == null || target.role == PartyRole.host) return;
    if (role == PartyRole.host) return;
    if (target.role == role) return;
    _emit(PartyMsg.member(target.copyWith(role: role)));
  }

  void kick(int n) {
    final target = state.members[n];
    if (target == null || target.n == selfN) return;
    if (target.role == PartyRole.host) return;
    _delegate.kickMember(n);
    onMemberLeft(n);
  }

  void sendChat(String text) =>
      _emitChat(selfN, state.members[selfN]?.name ?? 'Host', text);

  /// Replaces the room queue with [drafts] (ids/by from transport are
  /// ignored; the host assigns them).
  void setQueue(
    List<PartyEntry> drafts, {
    required int index,
    required int positionMs,
    required bool playing,
    int by = 1,
  }) {
    if (drafts.length > PartyLimits.maxEntries) {
      drafts = drafts.sublist(0, PartyLimits.maxEntries);
    }
    final entries = _assignIds(drafts, by);
    final PartyAnchor anchor;
    if (entries.isEmpty) {
      anchor = PartyAnchor.empty;
    } else {
      final i = index.clamp(0, entries.length - 1);
      final p = positionMs < 0 ? 0 : positionMs;
      anchor = _anchorOf(entries[i].id, p, playing);
    }
    _emitQueue(entries, anchor);
  }

  /// Adds [drafts] on behalf of the host (unrestricted).
  void addFromHost(List<PartyEntry> drafts, {int? afterId}) {
    final host = state.members[selfN]!;
    _add(host, {
      'e': [for (final d in drafts) d.toList()],
      'a': ?afterId,
    });
  }

  void removeFromHost(List<int> ids) {
    final host = state.members[selfN]!;
    _remove(host, ids);
  }

  void moveFromHost(int id, int afterId) {
    final host = state.members[selfN]!;
    _move(host, id, afterId);
  }

  // ---- incoming guest commands ----------------------------------------

  void onCommand(int fromN, PartyMsg cmd) {
    final member = state.members[fromN];
    if (member == null || !cmd.type.isCommand) return;
    PartyDenyReason? denied;
    try {
      denied = _handle(member, cmd);
    } catch (_) {
      denied = PartyDenyReason.invalid;
    }
    if (denied != null) {
      _delegate.sendTo(fromN, PartyMsg.denied(cmd.type, denied));
    }
  }

  PartyDenyReason? _handle(PartyMember member, PartyMsg cmd) {
    final data = cmd.data;
    switch (cmd.type) {
      case PartyMsgType.hello:
        return PartyDenyReason.invalid;
      case PartyMsgType.sync:
        _sendSnapshotTo(member.n);
      case PartyMsgType.play:
        if (!state.canControl(member)) return PartyDenyReason.permission;
        _setPlaying(true);
      case PartyMsgType.pause:
        if (!state.canControl(member)) return PartyDenyReason.permission;
        _setPlaying(false);
      case PartyMsgType.seek:
        if (!state.canControl(member)) return PartyDenyReason.permission;
        final entry = state.currentEntry;
        if (entry == null) return PartyDenyReason.invalid;
        var position = data['p'] as int;
        if (position < 0) position = 0;
        if (entry.durationMs > 0 && position > entry.durationMs) {
          position = entry.durationMs;
        }
        _setAnchor(entry.id, position, state.anchor.playing);
      case PartyMsgType.skip:
        if (!state.canControl(member)) return PartyDenyReason.permission;
        final entry = state.entryById(data['id'] as int);
        if (entry == null) return PartyDenyReason.invalid;
        _setAnchor(entry.id, 0, true);
      case PartyMsgType.next:
        if (!state.canControl(member)) return PartyDenyReason.permission;
        _skipBy(1);
      case PartyMsgType.previous:
        if (!state.canControl(member)) return PartyDenyReason.permission;
        _skipBy(-1);
      case PartyMsgType.repeat:
        if (!state.canControl(member)) return PartyDenyReason.permission;
        final repeat = PartyRepeat.fromName(data['r'] as String? ?? 'all');
        _emit(PartyMsg.repeatChanged(repeat));
      case PartyMsgType.add:
        return _add(member, data);
      case PartyMsgType.remove:
        return _remove(member, (data['ids'] as List).cast<int>());
      case PartyMsgType.move:
        return _move(member, data['id'] as int, data['a'] as int);
      case PartyMsgType.setQueue:
        return _setQueue(member, data);
      case PartyMsgType.chat:
        if (!state.canChat(member)) return PartyDenyReason.permission;
        final text = (data['t'] as String).trim();
        if (text.isEmpty) return PartyDenyReason.invalid;
        _emitChat(member.n, member.name, text);
      case PartyMsgType.listening:
        _setListening(member, data['l'] == true);
      case PartyMsgType.ended:
        if (!member.listening) return null;
        _onEndedReport(data['id'] as int);
      default:
        return PartyDenyReason.invalid;
    }
    return null;
  }

  // ---- internals -------------------------------------------------------

  void _emitChat(int n, String name, String text) {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final limited = clean.length > PartyLimits.maxChatLength
        ? clean.substring(0, PartyLimits.maxChatLength)
        : clean;
    _emit(
      PartyMsg.chatted(
        PartyChatMessage(
          n: n,
          name: name,
          text: limited,
          atMs: _delegate.nowMs(),
        ),
      ),
    );
  }

  void _setListening(PartyMember member, bool listening) {
    if (member.listening == listening) return;
    _emit(PartyMsg.member(member.copyWith(listening: listening)));
  }

  void _setPlaying(bool playing) {
    final anchor = state.anchor;
    final current = state.currentEntry;
    if (current == null || anchor.entryId != current.id) return;
    if (anchor.playing == playing) return;
    _setAnchor(anchor.entryId, anchor.positionAt(_delegate.nowMs()), playing);
  }

  void _skipBy(int offset) {
    final length = state.entries.length;
    if (length == 0) return;
    final current = state.currentIndex;
    final index = current < 0 ? 0 : (current + offset) % length;
    _setAnchor(state.entries[index].id, 0, true);
  }

  void _setAnchor(int entryId, int positionMs, bool playing) {
    _emit(PartyMsg.anchor(_anchorOf(entryId, positionMs, playing)));
    _scheduleAdvance();
  }

  PartyAnchor _anchorOf(int entryId, int positionMs, bool playing) =>
      PartyAnchor(
        entryId: entryId,
        positionMs: positionMs,
        atMs: _delegate.nowMs(),
        playing: playing,
      );

  void _scheduleAdvance() {
    _advanceTimer?.cancel();
    _advanceTimer = null;
    final anchor = state.anchor;
    if (!anchor.playing) return;
    final entry = state.currentEntry;
    if (entry == null || entry.durationMs <= 0) return;
    final remaining = entry.durationMs - anchor.positionAt(_delegate.nowMs());
    final delay = remaining + advanceGraceMs;
    final entryId = entry.id;
    _advanceTimer = Timer(
      Duration(milliseconds: delay < 0 ? 0 : delay),
      () => _autoAdvance(entryId),
    );
  }

  /// Called by the playback binding when the host device's player
  /// reaches the end of [entryId] (position optional for the tolerance
  /// check; when omitted the anchor's predicted position is used).
  void onPlaybackEnded(int entryId, {int? positionMs}) {
    final anchor = state.anchor;
    if (!anchor.playing || anchor.entryId != entryId) return;
    final entry = state.currentEntry;
    if (entry == null || entry.id != entryId) return;
    final pos = positionMs ?? anchor.positionAt(_delegate.nowMs());
    if (entry.durationMs > 0 && pos < entry.durationMs - endedToleranceMs) {
      return;
    }
    _autoAdvance(entryId);
  }

  void _onEndedReport(int entryId) {
    final anchor = state.anchor;
    if (!anchor.playing || anchor.entryId != entryId) return;
    final entry = state.currentEntry;
    if (entry == null || entry.id != entryId) return;
    if (entry.durationMs > 0 &&
        anchor.positionAt(_delegate.nowMs()) <
            entry.durationMs - endedToleranceMs) {
      return;
    }
    _autoAdvance(entryId);
  }

  void _autoAdvance(int entryId) {
    if (state.anchor.entryId != entryId) return;
    final entries = state.entries;
    if (entries.isEmpty) return;
    switch (state.repeat.mode) {
      case PartyRepeatMode.one:
        _setAnchor(entryId, 0, true);
      case PartyRepeatMode.all:
        final current = state.currentIndex;
        final next = current < 0 ? 0 : (current + 1) % entries.length;
        _setAnchor(entries[next].id, 0, true);
      case PartyRepeatMode.off:
        final current = state.currentIndex;
        if (current >= 0 && current < entries.length - 1) {
          _setAnchor(entries[current + 1].id, 0, true);
        } else {
          _emit(PartyMsg.anchor(_anchorOf(entries.first.id, 0, false)));
        }
    }
  }

  List<PartyEntry> _assignIds(List<PartyEntry> drafts, int by) => [
    for (final d in drafts)
      PartyEntry(
        id: _nextEntryId++,
        by: by,
        trackId: d.trackId,
        fingerprint: d.fingerprint,
        title: d.title,
        artist: d.artist,
        album: d.album,
        durationMs: d.durationMs,
      ),
  ];

  PartyDenyReason? _add(PartyMember member, Map<String, dynamic> data) {
    if (!state.canAdd(member)) return PartyDenyReason.permission;
    final raw = data['e'];
    if (raw is! List || raw.isEmpty) return PartyDenyReason.invalid;
    if (!member.role.isPrivileged &&
        raw.length > PartyLimits.maxEntriesPerGuestAdd) {
      return PartyDenyReason.invalid;
    }
    if (state.entries.length + raw.length > PartyLimits.maxEntries) {
      return PartyDenyReason.queueFull;
    }
    final drafts = <PartyEntry>[];
    for (final item in raw) {
      if (item is! List) return PartyDenyReason.invalid;
      drafts.add(PartyEntry.fromList(item));
    }
    final entries = _assignIds(drafts, member.n);
    final rawAfter = data['a'];
    final int index;
    if (rawAfter == null) {
      index = state.entries.length;
    } else if (rawAfter == 0) {
      index = 0;
    } else {
      final after = state.indexOfId(
        rawAfter == -1 ? state.anchor.entryId : rawAfter as int,
      );
      index = after < 0 ? state.entries.length : after + 1;
    }
    final wasEmpty = state.entries.isEmpty;
    _emit(PartyMsg.added(entries, index));
    if (wasEmpty) {
      _setAnchor(entries.first.id, 0, true);
    } else {
      final rawPlayIndex = data['pi'];
      if (rawPlayIndex is int &&
          rawPlayIndex >= 0 &&
          rawPlayIndex < entries.length &&
          state.canControl(member)) {
        _setAnchor(entries[rawPlayIndex].id, 0, true);
      }
    }
    return null;
  }

  PartyDenyReason? _remove(PartyMember member, List<int> ids) {
    final allowed = <int>{};
    for (final id in ids) {
      final entry = state.entryById(id);
      if (entry != null && state.canEditEntry(member, entry)) {
        allowed.add(id);
      }
    }
    if (allowed.isEmpty) {
      return ids.isEmpty ? PartyDenyReason.invalid : PartyDenyReason.permission;
    }
    PartyAnchor? newAnchor;
    final anchor = state.anchor;
    if (allowed.contains(anchor.entryId)) {
      final entries = state.entries;
      final length = entries.length;
      final current = state.currentIndex;
      PartyEntry? next;
      for (var i = 1; i < length; i++) {
        final candidate = entries[(current + i) % length];
        if (!allowed.contains(candidate.id)) {
          next = candidate;
          break;
        }
      }
      newAnchor = next == null
          ? PartyAnchor.empty
          : _anchorOf(next.id, 0, anchor.playing);
    }
    _emit(PartyMsg.removed(allowed.toList(growable: false), newAnchor));
    if (newAnchor != null) _scheduleAdvance();
    return null;
  }

  PartyDenyReason? _move(PartyMember member, int id, int afterId) {
    final entry = state.entryById(id);
    if (entry == null || id == afterId) return PartyDenyReason.invalid;
    if (!state.canEditEntry(member, entry)) return PartyDenyReason.permission;
    final from = state.indexOfId(id);
    final int to;
    if (afterId == 0) {
      to = 0;
    } else {
      final after = state.indexOfId(afterId);
      if (after < 0) return PartyDenyReason.invalid;
      to = after < from ? after + 1 : after;
    }
    if (to != from) _emit(PartyMsg.moved(id, to));
    return null;
  }

  PartyDenyReason? _setQueue(PartyMember member, Map<String, dynamic> data) {
    if (!state.canSetQueue(member)) return PartyDenyReason.permission;
    final raw = data['e'];
    if (raw is! List) return PartyDenyReason.invalid;
    if (raw.length > PartyLimits.maxEntries) {
      return PartyDenyReason.queueFull;
    }
    final drafts = <PartyEntry>[];
    for (final item in raw) {
      if (item is! List) return PartyDenyReason.invalid;
      drafts.add(PartyEntry.fromList(item));
    }
    final entries = _assignIds(drafts, member.n);
    final PartyAnchor anchor;
    if (entries.isEmpty) {
      anchor = PartyAnchor.empty;
    } else {
      final rawIndex = data['i'];
      final index = rawIndex is int ? rawIndex.clamp(0, entries.length - 1) : 0;
      final rawPos = data['p'];
      final pos = rawPos is int && rawPos > 0 ? rawPos : 0;
      anchor = _anchorOf(entries[index].id, pos, data['pl'] == true);
    }
    _emitQueue(entries, anchor);
    return null;
  }

  void _emitQueue(List<PartyEntry> entries, PartyAnchor anchor) {
    const chunk = PartyLimits.snapshotChunkSize;
    final firstEnd = entries.length < chunk ? entries.length : chunk;
    _emit(
      PartyMsg.queueSet(
        entries.sublist(0, firstEnd),
        anchor,
        more: firstEnd < entries.length,
      ),
    );
    for (var start = firstEnd; start < entries.length; start += chunk) {
      final end = start + chunk < entries.length
          ? start + chunk
          : entries.length;
      _emit(
        PartyMsg.entriesChunk(
          entries.sublist(start, end),
          more: end < entries.length,
        ),
      );
    }
    _scheduleAdvance();
  }

  void _emit(PartyMsg event) {
    final withRev = event.withRev(state.rev + 1);
    if (!state.apply(withRev)) return;
    _delegate.broadcast(withRev);
  }

  void _sendSnapshotTo(int n) {
    if (n == selfN) return;
    _forEachSnapshotChunk(n, (msg) => _delegate.sendTo(n, msg));
  }

  /// Broadcasts a fresh snapshot to everyone (used after host changes
  /// that are not expressible as a delta).
  void broadcastSnapshot() {
    for (final m in state.members.values) {
      if (m.n == selfN) continue;
      _sendSnapshotTo(m.n);
    }
  }

  void _forEachSnapshotChunk(int n, void Function(PartyMsg msg) send) {
    final entries = state.entries;
    const chunk = PartyLimits.snapshotChunkSize;
    final firstEnd = entries.length < chunk ? entries.length : chunk;
    final snapshot = PartyMsg.snapshot(
      epoch: state.epoch,
      selfN: n,
      roomName: state.roomName,
      members: state.members.values,
      perms: state.perms,
      anchor: state.anchor,
      repeat: state.repeat,
      chat: state.chat,
      entries: entries.sublist(0, firstEnd),
      more: firstEnd < entries.length,
    ).withRev(state.rev);
    send(snapshot);
    for (var start = firstEnd; start < entries.length; start += chunk) {
      final end = start + chunk < entries.length
          ? start + chunk
          : entries.length;
      send(
        PartyMsg.entriesChunk(
          entries.sublist(start, end),
          more: end < entries.length,
        ),
      );
    }
  }
}
