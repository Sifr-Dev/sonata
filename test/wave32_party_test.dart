// Wave 32 (Party mode): protocol/state replication, host authority
// rules (permissions, queue edits, anchor timeline, auto-advance) and
// real-socket LAN transport integration (WebSocket room + HTTP info +
// UDP discovery).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/party/party_host.dart';
import 'package:sonata/data/party/party_transport.dart';
import 'package:sonata/domain/party.dart';

class _FakeDelegate implements PartyHostDelegate {
  int now = 1700000000000;
  final List<PartyMsg> broadcasts = [];
  final List<(int, PartyMsg)> sent = [];
  final List<int> kicked = [];

  @override
  int nowMs() => now;

  @override
  void broadcast(PartyMsg event) => broadcasts.add(event);

  @override
  void sendTo(int n, PartyMsg event) => sent.add((n, event));

  @override
  void kickMember(int n) => kicked.add(n);

  PartyMsg get lastBroadcast => broadcasts.last;

  List<PartyMsg> sentTo(int n) => [
    for (final e in sent)
      if (e.$1 == n) e.$2,
  ];
}

PartyEntry _draft(
  String trackId, {
  String? title,
  String artist = 'Artist',
  String album = 'Album',
  int durationMs = 10000,
}) => PartyEntry(
  id: 0,
  by: 0,
  trackId: trackId,
  fingerprint: partyTrackFingerprint(
    title: title ?? trackId,
    artist: artist,
    durationMs: durationMs,
  ),
  title: title ?? trackId,
  artist: artist,
  album: album,
  durationMs: durationMs,
);

PartyEntry _withId(int id, PartyEntry draft, {int by = 1}) => PartyEntry(
  id: id,
  by: by,
  trackId: draft.trackId,
  fingerprint: draft.fingerprint,
  title: draft.title,
  artist: draft.artist,
  album: draft.album,
  durationMs: draft.durationMs,
);

PartyHost _makeHost(
  PartyState state,
  PartyHostDelegate delegate, {
  String roomName = 'Room',
}) => PartyHost.create(
  state: state,
  selfName: 'Host',
  roomName: roomName,
  listening: true,
  repeat: PartyRepeat.initial,
  delegate: delegate,
);

Future<void> _pumpUntil(
  bool Function() condition, {
  int timeoutMs = 4000,
  String? reason,
}) async {
  final sw = Stopwatch()..start();
  while (!condition()) {
    if (sw.elapsedMilliseconds > timeoutMs) {
      fail('Timed out waiting for ${reason ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

void main() {
  group('party protocol', () {
    test('track fingerprint is stable and distinguishes identity', () {
      final a = partyTrackFingerprint(
        title: 'Song',
        artist: 'Band',
        durationMs: 200000,
      );
      final again = partyTrackFingerprint(
        title: '  song ',
        artist: 'BAND',
        durationMs: 200400,
      );
      final diffTitle = partyTrackFingerprint(
        title: 'Song 2',
        artist: 'Band',
        durationMs: 200000,
      );
      final diffDuration = partyTrackFingerprint(
        title: 'Song',
        artist: 'Band',
        durationMs: 260000,
      );
      expect(a, again);
      expect(a, isNot(diffTitle));
      expect(a, isNot(diffDuration));
      expect(a, inInclusiveRange(0, 0x7FFFFFFF));
    });

    test('anchor predicts positions and clamps for clock skew/duration', () {
      const anchor = PartyAnchor(
        entryId: 3,
        positionMs: 1000,
        atMs: 5000,
        playing: true,
        speed: 1.5,
      );
      expect(anchor.positionAt(5000), 1000);
      expect(anchor.positionAt(3000), 1000); // negative elapsed
      expect(anchor.positionAt(7000), 4000);
      expect(anchor.positionClamped(100000, 5000), 5000);
      expect(anchor.positionClamped(100000, 0), 143500);
      const paused = PartyAnchor(
        entryId: 3,
        positionMs: 2000,
        atMs: 5000,
        playing: false,
      );
      expect(paused.positionAt(999999), 2000);
      expect(PartyAnchor.empty.positionAt(999999), 0);
      expect(PartyAnchor.fromList(anchor.toList()), anchor);
    });

    test('permissions bits round-trip and copyWith', () {
      const p = PartyPermissions(control: true, add: false, edit: true);
      expect(PartyPermissions.fromBits(p.toBits()), p);
      expect(p.toBits(), 1 | 4 | 8);
      final copy = p.copyWith(chat: false, add: true);
      expect(copy.control, isTrue);
      expect(copy.add, isTrue);
      expect(copy.edit, isTrue);
      expect(copy.chat, isFalse);
      expect(const PartyPermissions().add, isTrue);
      expect(const PartyPermissions().control, isFalse);
    });

    test('entry parsing clamps text, overrides ids and rejects empty ids', () {
      final entry = PartyEntry.fromList(
        [99, 77, 'track-1', 123, 'x' * 500, 'Artist', 'Album', 4200],
        id: 5,
        by: 2,
      );
      expect(entry.id, 5);
      expect(entry.by, 2);
      expect(entry.trackId, 'track-1');
      expect(entry.title.length, PartyLimits.maxTextLength);
      expect(entry.durationMs, 4200);
      expect(
        () => PartyEntry.fromList([1, 2, '   ', 0, 't', 'a', 'b', 0]),
        throwsFormatException,
      );
      expect(
        PartyEntry.fromList([1, 2, 't', 0, 't', 'a', 'b', -5]).durationMs,
        0,
      );
    });

    test('message wire round-trip and malformed rejection', () {
      final msgs = <PartyMsg>[
        PartyMsg.add([_draft('t1')]),
        PartyMsg.add([_draft('t2')], afterId: -1, playIndex: 0),
        PartyMsg.repeat(const PartyRepeat(mode: PartyRepeatMode.one)),
        PartyMsg.anchor(
          const PartyAnchor(
            entryId: 2,
            positionMs: 100,
            atMs: 200,
            playing: true,
          ),
        ),
        PartyMsg.denied(PartyMsgType.play, PartyDenyReason.permission),
        PartyMsg.chat('hello'),
      ];
      for (final msg in msgs) {
        final decoded = PartyMsg.decode(msg.encode());
        expect(decoded.type, msg.type);
        expect(decoded.rev, msg.rev);
        expect(decoded.toWire(), msg.toWire());
      }
      expect(
        () => PartyMsg.decodeString('not json'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => PartyMsg.decodeString(jsonEncode(['bogus', 0, {}])),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => PartyMsg.decodeString(jsonEncode(['play', 1, []])),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => PartyMsg.decodeString(jsonEncode(['play', 'x', {}])),
        throwsA(isA<FormatException>()),
      );
    });

    test('sync state classification', () {
      const playing = PartyAnchor(
        entryId: 1,
        positionMs: 10000,
        atMs: 1000,
        playing: true,
      );
      const paused = PartyAnchor(
        entryId: 1,
        positionMs: 5000,
        atMs: 1000,
        playing: false,
      );
      expect(
        partySyncState(
          anchor: PartyAnchor.empty,
          nowMs: 2000,
          localPlaying: false,
          localPositionMs: 0,
        ),
        PartySyncState.idle,
      );
      expect(
        partySyncState(
          anchor: playing,
          nowMs: 2000,
          localPlaying: true,
          localPositionMs: 11000,
        ),
        PartySyncState.inSync,
      );
      expect(
        partySyncState(
          anchor: playing,
          nowMs: 2000,
          localPlaying: true,
          localPositionMs: 15000,
        ),
        PartySyncState.catchingUp,
      );
      expect(
        partySyncState(
          anchor: playing,
          nowMs: 2000,
          localPlaying: false,
          localPositionMs: 11000,
        ),
        PartySyncState.pausedLocally,
      );
      expect(
        partySyncState(
          anchor: paused,
          nowMs: 2000,
          localPlaying: false,
          localPositionMs: 5000,
        ),
        PartySyncState.inSync,
      );
      expect(
        partySyncState(
          anchor: paused,
          nowMs: 2000,
          localPlaying: true,
          localPositionMs: 5000,
        ),
        PartySyncState.catchingUp,
      );
    });
  });

  group('party state replication', () {
    PartyMsg snapshot({
      int epoch = 100,
      int rev = 5,
      bool more = false,
    }) => PartyMsg.snapshot(
      epoch: epoch,
      selfN: 2,
      roomName: 'Room',
      members: const [
        PartyMember(n: 1, name: 'Host', role: PartyRole.host, listening: true),
        PartyMember(
          n: 2,
          name: 'Guest',
          role: PartyRole.guest,
          listening: true,
        ),
      ],
      perms: const PartyPermissions(control: false, add: true, chat: true),
      anchor: const PartyAnchor(
        entryId: 1,
        positionMs: 500,
        atMs: 1000,
        playing: true,
      ),
      repeat: const PartyRepeat(mode: PartyRepeatMode.all),
      chat: const [PartyChatMessage(n: 1, name: 'Host', text: 'hi', atMs: 900)],
      entries: [
        _withId(1, _draft('t1', durationMs: 10000)),
        _withId(2, _draft('t2', durationMs: 10000)),
      ],
      more: more,
    ).withRev(rev);

    test('snapshot populates full room state', () {
      final state = PartyState();
      var changes = 0;
      state.listener = () => changes++;
      expect(state.apply(snapshot()), isTrue);
      expect(changes, 1);
      expect(state.selfN, 2);
      expect(state.epoch, 100);
      expect(state.rev, 5);
      expect(state.roomName, 'Room');
      expect(state.members.length, 2);
      expect(state.selfMember!.name, 'Guest');
      expect(state.entries.length, 2);
      expect(state.currentEntry!.trackId, 't1');
      expect(state.chat.single.text, 'hi');
      expect(state.repeat.mode, PartyRepeatMode.all);
      expect(state.canControl(state.selfMember), isFalse);
      expect(state.canAdd(state.selfMember), isTrue);
      final hostEntry = state.entries.first;
      expect(state.canEditEntry(state.selfMember, hostEntry), isFalse);
      // Guests may edit entries they added themselves when add is allowed.
      final ownEntry = _withId(3, _draft('t3'), by: 2);
      expect(state.canEditEntry(state.selfMember, ownEntry), isTrue);
      expect(state.canSetQueue(state.selfMember), isFalse);
    });

    test('ignores stale epoch snapshot', () {
      final state = PartyState()..apply(snapshot(epoch: 200, rev: 9));
      final before = state.rev;
      expect(state.apply(snapshot(epoch: 100, rev: 1)), isTrue);
      expect(state.epoch, 200);
      expect(state.rev, before);
    });

    test('rejects rev gaps and applies sequenced events', () {
      final state = PartyState()..apply(snapshot());
      final skip = PartyMsg.anchor(
        const PartyAnchor(entryId: 2, positionMs: 0, atMs: 1, playing: true),
      ).withRev(7);
      expect(state.apply(skip), isFalse);
      expect(state.anchor.entryId, 1);
      final ok = PartyMsg.anchor(
        const PartyAnchor(entryId: 2, positionMs: 0, atMs: 1, playing: true),
      ).withRev(6);
      expect(state.apply(ok), isTrue);
      expect(state.anchor.entryId, 2);
      expect(state.rev, 6);

      expect(
        state.apply(PartyMsg.added([_withId(3, _draft('t3'))], 1).withRev(7)),
        isTrue,
      );
      expect(state.entries.length, 3);
      expect(state.entries[1].trackId, 't3');
      final movedId = state.entries[1].id;
      expect(state.apply(PartyMsg.moved(movedId, 2).withRev(8)), isTrue);
      expect(state.entries[2].trackId, 't3');
      expect(state.apply(PartyMsg.removed([movedId], null).withRev(9)), isTrue);
      expect(state.entries.any((e) => e.id == movedId), isFalse);
      expect(
        state.apply(
          PartyMsg.member(
            const PartyMember(
              n: 2,
              name: 'Guest',
              role: PartyRole.admin,
              listening: false,
            ),
          ).withRev(10),
        ),
        isTrue,
      );
      expect(state.members[2]!.role, PartyRole.admin);
      expect(
        state.apply(
          PartyMsg.permsChanged(const PartyPermissions(control: true))
              .withRev(11),
        ),
        isTrue,
      );
      expect(state.perms.control, isTrue);
      expect(
        state.apply(
          PartyMsg.chatted(
            const PartyChatMessage(n: 1, name: 'Host', text: 'yo', atMs: 5),
          ).withRev(12),
        ),
        isTrue,
      );
      expect(state.chat.last.text, 'yo');
      expect(state.apply(PartyMsg.memberGone(2).withRev(13)), isTrue);
      expect(state.members.containsKey(2), isFalse);
      expect(() => state.apply(PartyMsg.play().withRev(14)), returnsNormally);
      expect(state.apply(PartyMsg.play().withRev(14)), isFalse);
    });

    test('queueSet + entriesChunk reassemble large queues', () {
      final state = PartyState()..apply(snapshot());
      final entries = [for (var i = 0; i < 5; i++) _draft('q$i')];
      final anchor = const PartyAnchor(
        entryId: 1,
        positionMs: 0,
        atMs: 1,
        playing: true,
      );
      expect(
        state.apply(
          PartyMsg.queueSet(
            entries.sublist(0, 2),
            anchor,
            more: true,
          ).withRev(6),
        ),
        isTrue,
      );
      expect(state.isLoading, isTrue);
      expect(state.entries.length, 2);
      expect(
        state.apply(
          PartyMsg.entriesChunk(entries.sublist(2), more: false).withRev(7),
        ),
        isTrue,
      );
      expect(state.isLoading, isFalse);
      expect(state.entries.length, 5);
      expect(state.entries.last.trackId, 'q4');

      // Snapshot chunks arrive with rev 0.
      final fresh = PartyState();
      expect(fresh.apply(snapshot(more: true)), isTrue);
      expect(fresh.isLoading, isTrue);
      expect(
        fresh.apply(PartyMsg.entriesChunk([_draft('t3')], more: false)),
        isTrue,
      );
      expect(fresh.isLoading, isFalse);
      expect(fresh.entries.length, 3);
    });
  });

  group('party host authority', () {
    late PartyState state;
    late _FakeDelegate delegate;
    late PartyHost host;

    setUp(() {
      state = PartyState();
      delegate = _FakeDelegate();
      host = _makeHost(state, delegate);
      addTearDown(host.dispose);
    });

    void seedThree() => host.setQueue(
      [_draft('a'), _draft('b'), _draft('c')],
      index: 0,
      positionMs: 0,
      playing: true,
    );

    test('host creates room, joins members and sends snapshots', () {
      expect(state.selfN, 1);
      expect(state.roomName, 'Room');
      expect(state.members[1]!.role, PartyRole.host);
      expect(delegate.broadcasts, isEmpty);

      host.join(2, '  Guest  ', true);
      expect(state.members[2]!.name, 'Guest');
      expect(delegate.lastBroadcast.type, PartyMsgType.member);
      final snaps = delegate.sentTo(2);
      expect(snaps, hasLength(1));
      expect(snaps.single.type, PartyMsgType.snapshot);
      expect(snaps.single.data['me'], 2);
      expect(snaps.single.rev, state.rev);

      host.join(3, '', true);
      expect(state.members[3]!.name, 'Guest');
      host.onMemberLeft(2);
      expect(state.members.containsKey(2), isFalse);
    });

    test('setQueue assigns ids/by and starts anchor on first entry', () {
      seedThree();
      expect(state.entries.map((e) => e.id), [1, 2, 3]);
      expect(state.entries.map((e) => e.by), everyElement(1));
      expect(state.anchor.entryId, 1);
      expect(state.anchor.playing, isTrue);
      expect(state.currentEntry!.trackId, 'a');
      expect(delegate.lastBroadcast.type, PartyMsgType.queueSet);
    });

    test('guest control denied until permission granted', () {
      seedThree();
      host.join(2, 'Guest', true);
      delegate.sent.clear();

      host.onCommand(2, const PartyMsg.pause());
      expect(delegate.sentTo(2).last.type, PartyMsgType.denied);
      expect(
        delegate.sentTo(2).last.data['r'],
        PartyDenyReason.permission.index,
      );
      expect(state.anchor.playing, isTrue);

      host.onCommand(2, const PartyMsg.next());
      expect(state.anchor.entryId, 1); // still denied

      host.setPermissions(const PartyPermissions(control: true));
      expect(delegate.lastBroadcast.type, PartyMsgType.permsChanged);
      expect(state.perms.control, isTrue);

      host.onCommand(2, const PartyMsg.pause());
      expect(state.anchor.playing, isFalse);
      host.onCommand(2, const PartyMsg.play());
      expect(state.anchor.playing, isTrue);
      host.onCommand(2, PartyMsg.seek(999999));
      expect(state.anchor.positionMs, 10000); // clamped to duration
      host.onCommand(2, const PartyMsg.next());
      expect(state.anchor.entryId, 2);
      host.onCommand(2, const PartyMsg.previous());
      expect(state.anchor.entryId, 1);
      host.onCommand(2, PartyMsg.seek(-50));
      expect(state.anchor.positionMs, 0);

      host.onCommand(2, PartyMsg.sync());
      expect(delegate.sentTo(2).last.type, PartyMsgType.snapshot);
    });

    test('add limits, insertion positions and own-entry edits', () {
      seedThree();
      host.join(2, 'Guest', true);
      delegate.sent.clear();

      // Guest add appends and is attributed to the guest.
      host.onCommand(2, PartyMsg.add([_draft('g1')]));
      expect(state.entries.length, 4);
      final added = state.entries.last;
      expect(added.trackId, 'g1');
      expect(added.by, 2);
      expect(added.id, 4);
      expect(delegate.lastBroadcast.type, PartyMsgType.added);

      // afterId: 0 inserts at start; -1 inserts after current.
      host.onCommand(2, PartyMsg.add([_draft('g2')], afterId: 0));
      expect(state.entries.first.trackId, 'g2');
      host.onCommand(2, PartyMsg.add([_draft('g3')], afterId: -1));
      expect(state.entries[2].trackId, 'g3');

      // Per-guest batch cap (50) rejects 51.
      delegate.sent.clear();
      host.onCommand(
        2,
        PartyMsg.add([for (var i = 0; i < 51; i++) _draft('bulk$i')]),
      );
      expect(delegate.sentTo(2).last.data['r'], PartyDenyReason.invalid.index);

      // Guests can remove their own entry, not the host's.
      final before = state.entries.length;
      host.onCommand(2, PartyMsg.remove([added.id]));
      expect(state.entries.length, before - 1);
      delegate.sent.clear();
      host.onCommand(2, PartyMsg.remove([1]));
      expect(
        delegate.sentTo(2).last.data['r'],
        PartyDenyReason.permission.index,
      );
      expect(state.entryById(1), isNotNull);

      // Edit permission lets a guest remove host entries.
      host.setPermissions(const PartyPermissions(edit: true));
      host.onCommand(2, PartyMsg.remove([1]));
      expect(state.entryById(1), isNull);

      // Remove current entry moves anchor to the next surviving one.
      final currentId = state.anchor.entryId;
      host.onCommand(2, PartyMsg.remove([currentId]));
      expect(state.anchor.entryId, isNot(currentId));
      expect(state.entryById(state.anchor.entryId), isNotNull);

      // Move requires edit permission; with it, the entry moves.
      final secondId = state.entries[1].id;
      host.onCommand(2, PartyMsg.move(secondId, 0));
      expect(state.entries.first.id, secondId);
    });

    test('setQueue requires privileged role; admins inherit queue powers', () {
      seedThree();
      host.join(2, 'Guest', true);
      delegate.sent.clear();
      host.onCommand(
        2,
        PartyMsg.setQueue(
          [_draft('x')],
          index: 0,
          positionMs: 0,
          playing: true,
        ),
      );
      expect(
        delegate.sentTo(2).last.data['r'],
        PartyDenyReason.permission.index,
      );
      expect(state.entries.length, 3);

      host.setRole(2, PartyRole.admin);
      expect(state.members[2]!.role, PartyRole.admin);
      delegate.sent.clear();
      host.onCommand(
        2,
        PartyMsg.setQueue(
          [_draft('x'), _draft('y')],
          index: 1,
          positionMs: 250,
          playing: true,
        ),
      );
      expect(delegate.sentTo(2), isEmpty);
      expect(state.entries.map((e) => e.trackId), ['x', 'y']);
      expect(state.entries.first.by, 2);
      expect(state.currentEntry!.trackId, 'y');
      expect(state.anchor.positionMs, 250);
    });

    test('chat is permission-gated, trimmed and length-limited', () {
      host.join(2, 'Guest', true);
      host.onCommand(2, PartyMsg.chat('   '));
      expect(state.chat, isEmpty);
      host.onCommand(2, PartyMsg.chat('hello'));
      expect(state.chat.single.text, 'hello');
      expect(state.chat.single.n, 2);
      expect(state.chat.single.name, 'Guest');

      host.onCommand(2, PartyMsg.chat('z' * 700));
      expect(state.chat.last.text.length, PartyLimits.maxChatLength);

      host.sendChat('host message');
      expect(state.chat.last.name, 'Host');
      host.setPermissions(const PartyPermissions(chat: false));
      delegate.sent.clear();
      host.onCommand(2, PartyMsg.chat('blocked'));
      expect(
        delegate.sentTo(2).last.data['r'],
        PartyDenyReason.permission.index,
      );
    });

    test('kick notifies transport and broadcasts departure', () {
      host.join(2, 'Guest', true);
      host.join(3, 'Other', true);
      delegate.broadcasts.clear();
      host.kick(2);
      expect(delegate.kicked, [2]);
      expect(state.members.containsKey(2), isFalse);
      expect(delegate.lastBroadcast.type, PartyMsgType.memberGone);
      // Kicking the host or unknown member is a no-op.
      host.kick(1);
      host.kick(42);
      expect(delegate.kicked, [2]);
    });

    test('anchor timeline: seek, syncFromLocal, repeat and auto-advance', () {
      host.setQueue(
        [_draft('a', durationMs: 10000), _draft('b', durationMs: 10000)],
        index: 0,
        positionMs: 0,
        playing: true,
      );
      final idA = state.entries[0].id;
      final idB = state.entries[1].id;

      // Early "ended" report is ignored within tolerance.
      host.onPlaybackEnded(idA, positionMs: 5000);
      expect(state.anchor.entryId, idA);
      host.onPlaybackEnded(idB, positionMs: 9000); // not the anchor
      expect(state.anchor.entryId, idA);
      host.onPlaybackEnded(idA, positionMs: 6500);
      expect(state.anchor.entryId, idB);
      expect(state.anchor.playing, isTrue);

      // Repeat all wraps back to A.
      host.onPlaybackEnded(idB, positionMs: 6500);
      expect(state.anchor.entryId, idA);

      // Repeat one restarts the same entry.
      host.setRepeat(const PartyRepeat(mode: PartyRepeatMode.one));
      expect(state.repeat.mode, PartyRepeatMode.one);
      final revBefore = state.rev;
      host.setRepeat(const PartyRepeat(mode: PartyRepeatMode.one));
      expect(state.rev, revBefore);
      host.onPlaybackEnded(idA, positionMs: 6500);
      expect(state.anchor.entryId, idA);
      expect(state.anchor.positionMs, 0);
      expect(state.anchor.playing, isTrue);

      // Repeat off stops at the end of the queue (rewound, paused).
      host.setRepeat(const PartyRepeat(mode: PartyRepeatMode.off));
      host.skipToEntry(idB);
      host.onPlaybackEnded(idB, positionMs: 6500);
      expect(state.anchor.entryId, idA);
      expect(state.anchor.playing, isFalse);
      expect(state.anchor.positionMs, 0);

      // syncFromLocal updates playing/position when it diverges.
      delegate.broadcasts.clear();
      host.syncFromLocal(entryId: idA, positionMs: 2000, playing: true);
      expect(state.anchor.playing, isTrue);
      expect(state.anchor.positionMs, 2000);
      final revAfter = state.rev;
      host.syncFromLocal(entryId: idA, positionMs: 2000, playing: true);
      expect(state.rev, revAfter); // no change -> no event
      host.pause();
      expect(state.anchor.playing, isFalse);
      host.play();
      expect(state.anchor.playing, isTrue);
    });

    test(
      'guest ended report advances only near the end and only if listening',
      () {
        host.setQueue(
          [_draft('a', durationMs: 10000), _draft('b', durationMs: 10000)],
          index: 0,
          positionMs: 0,
          playing: true,
        );
        final idA = state.entries[0].id;
        host.join(2, 'Guest', true);
        // At the start, report is far from the end -> ignored.
        host.onCommand(2, PartyMsg.ended(idA));
        expect(state.anchor.entryId, idA);
        // Jump near the end; the listener advances the room.
        host.seek(9500);
        host.onCommand(2, PartyMsg.ended(idA));
        expect(state.anchor.entryId, isNot(idA));

        // A remote-control member (not listening) cannot advance.
        host.join(3, 'Remote', false);
        final current = state.anchor.entryId;
        host.seek(9500);
        host.onCommand(3, PartyMsg.ended(current));
        expect(state.anchor.entryId, current);
      },
    );

    test(
      'listening flag updates emit member events; bad payloads are denied',
      () {
        host.join(2, 'Guest', true);
        host.onCommand(2, PartyMsg.listening(false));
        expect(state.members[2]!.listening, isFalse);
        final revAfterFirst = state.rev;
        host.onCommand(2, PartyMsg.listening(false));
        expect(state.rev, revAfterFirst);
        delegate.sent.clear();
        host.setPermissions(const PartyPermissions(control: true));
        // Malformed command payload (missing keys) is denied, never throws.
        host.onCommand(2, const PartyMsg(PartyMsgType.seek, {'p': 'nope'}));
        expect(
          delegate.sentTo(2).last.data['r'],
          PartyDenyReason.invalid.index,
        );
      },
    );
  });

  group('party LAN transport', () {
    test('parsePartyAddress handles host/port forms', () {
      expect(parsePartyAddress('192.168.1.5'), (
        host: '192.168.1.5',
        port: kPartyDefaultPort,
      ));
      expect(parsePartyAddress(' 192.168.1.5:5000 '), (
        host: '192.168.1.5',
        port: 5000,
      ));
      expect(parsePartyAddress('ws://nas.local:42888/party'), (
        host: 'nas.local',
        port: 42888,
      ));
      expect(parsePartyAddress('[::1]:9999'), (host: '::1', port: 9999));
      expect(parsePartyAddress(''), isNull);
      expect(parsePartyAddress(':5000'), isNull);
      expect(parsePartyAddress('host:notaport'), isNull);
      expect(parsePartyAddress('host:70000'), isNull);
    });

    test('room info JSON round-trip and label', () {
      const info = PartyRoomInfo(
        roomName: 'Friday',
        hostName: 'Living room',
        address: '192.168.1.5',
        port: 42888,
        members: 3,
        epoch: 12,
        rev: 7,
      );
      final parsed = PartyRoomInfo.fromJson(info.toJson())!;
      expect(parsed.roomName, 'Friday');
      expect(parsed.hostName, 'Living room');
      expect(parsed.address, '192.168.1.5');
      expect(parsed.port, 42888);
      expect(parsed.members, 3);
      expect(parsed.epoch, 12);
      expect(parsed.rev, 7);
      expect(info.label, contains('Friday'));
      expect(PartyRoomInfo.fromJson(null), isNull);
      expect(
        PartyRoomInfo.fromJson({'room': 'x', 'host': 'h', 'port': 0}),
        isNull,
      );
    });

    test('UDP discovery responder answers probes on loopback', () async {
      const port = 42897;
      final responder = PartyDiscoveryResponder(
        info: () => const PartyRoomInfo(
          roomName: 'Discover me',
          hostName: 'HostPC',
          address: '127.0.0.1',
          port: 42888,
          members: 2,
        ),
        port: port,
      );
      final started = await responder.start();
      addTearDown(responder.close);
      expect(started, isTrue);
      final rooms = await discoverPartyRooms(
        timeout: const Duration(milliseconds: 450),
        discoveryPort: port,
        target: InternetAddress.loopbackIPv4,
      );
      expect(rooms, hasLength(1));
      expect(rooms.single.roomName, 'Discover me');
      expect(rooms.single.hostName, 'HostPC');
      expect(rooms.single.port, 42888);
      expect(rooms.single.members, 2);
    });

    test(
      'WebSocket room: join, queue sync, permissions, chat, kick, stop',
      () async {
        final state = PartyState();
        final server = PartyServer(
          port: 0,
          discoveryPort: 0,
          lanAddress: '127.0.0.1',
          createHost: (delegate) => PartyHost.create(
            state: state,
            selfName: 'Host',
            roomName: 'Test room',
            listening: true,
            repeat: PartyRepeat.initial,
            delegate: delegate,
          ),
        );
        await server.start();
        addTearDown(server.stop);
        final port = server.boundPort;
        expect(port, greaterThan(0));

        // HTTP /info advertises the room.
        final http = HttpClient();
        try {
          final req = await http.getUrl(
            Uri.parse('http://127.0.0.1:$port/info'),
          );
          final res = await req.close();
          final body = await res.transform(utf8.decoder).join();
          final json = jsonDecode(body) as Map<String, dynamic>;
          expect(json['room'], 'Test room');
          expect(json['host'], 'Host');
          expect(json['port'], port);
          expect(json['v'], kPartyVersion);
        } finally {
          http.close(force: true);
        }

        final guest2 = PartyState();
        final guest3 = PartyState();
        final denied2 = <PartyMsg>[];
        final closed2 = <String>[];
        final closed3 = <String>[];
        final client2 = PartyClient(
          onMessage: (m) {
            if (m.type == PartyMsgType.denied) {
              denied2.add(m);
            } else {
              guest2.apply(m);
            }
          },
          onClosed: closed2.add,
        );
        final client3 = PartyClient(
          onMessage: (m) {
            if (m.type != PartyMsgType.denied) guest3.apply(m);
          },
          onClosed: closed3.add,
        );
        addTearDown(() async {
          await client2.close();
          await client3.close();
        });

        await client2.connect(
          host: '127.0.0.1',
          port: port,
          name: 'Phone',
          listening: true,
        );
        await _pumpUntil(
          () => guest2.selfN == 2 && guest2.members.length == 2,
          reason: 'client 2 snapshot',
        );
        expect(guest2.roomName, 'Test room');
        expect(guest2.selfMember!.name, 'Phone');
        expect(guest2.entries, isEmpty);

        await client3.connect(
          host: '127.0.0.1',
          port: port,
          name: 'Tablet',
          listening: true,
        );
        await _pumpUntil(
          () => guest3.selfN == 3 && guest2.members.length == 3,
          reason: 'client 3 snapshot',
        );

        // Host queue change fans out with revision + anchor.
        server.host!.setQueue(
          [_draft('s1', durationMs: 20000), _draft('s2', durationMs: 20000)],
          index: 0,
          positionMs: 0,
          playing: true,
        );
        await _pumpUntil(
          () => guest2.entries.length == 2 && guest3.entries.length == 2,
          reason: 'queue broadcast',
        );
        expect(guest3.currentEntry!.trackId, 's1');
        expect(guest3.anchor.playing, isTrue);
        final entryId = guest3.currentEntry!.id;

        // Guest control denied by default.
        client2.send(const PartyMsg.pause());
        await _pumpUntil(() => denied2.isNotEmpty, reason: 'denied reply');
        expect(denied2.single.type, PartyMsgType.denied);
        expect(denied2.single.data['r'], PartyDenyReason.permission.index);
        expect(guest2.anchor.playing, isTrue);

        // Enable control; guest command updates every member's state.
        server.host!.setPermissions(const PartyPermissions(control: true));
        await _pumpUntil(() => guest2.perms.control, reason: 'perms update');
        client2.send(const PartyMsg.pause());
        await _pumpUntil(
          () => !guest2.anchor.playing && !guest3.anchor.playing,
          reason: 'guest pause broadcast',
        );
        client3.send(PartyMsg.seek(4000));
        await _pumpUntil(
          () =>
              guest2.anchor.positionMs == 4000 &&
              guest3.anchor.positionMs == 4000,
          reason: 'guest seek broadcast',
        );

        // Guest add command attributed to guest #3.
        client3.send(PartyMsg.add([_draft('s3', durationMs: 20000)]));
        await _pumpUntil(
          () => guest2.entries.length == 3 && state.entries.length == 3,
          reason: 'guest add broadcast',
        );
        expect(state.entries.last.by, 3);
        expect(guest2.entries.last.trackId, 's3');

        // Chat broadcast.
        client2.send(PartyMsg.chat('hello room'));
        await _pumpUntil(
          () => guest2.chat.isNotEmpty && guest3.chat.isNotEmpty,
          reason: 'chat broadcast',
        );
        expect(guest3.chat.last.text, 'hello room');
        expect(state.chat.last.name, 'Phone');

        // Host skip broadcast (next entry).
        server.host!.skipToEntry(entryId);
        await _pumpUntil(
          () =>
              guest2.anchor.entryId == entryId &&
              guest3.anchor.entryId == entryId,
          reason: 'host skip broadcast',
        );

        // Kick closes client 2 and removes it from remaining members.
        server.host!.kick(2);
        await _pumpUntil(
          () => closed2.isNotEmpty && !state.members.containsKey(2),
          reason: 'kick close',
        );
        await _pumpUntil(
          () => !guest3.members.containsKey(2),
          reason: 'kick memberGone',
        );
        expect(state.members.containsKey(3), isTrue);

        // Guest disconnect reports member gone.
        await client3.close();
        await _pumpUntil(
          () => !state.members.containsKey(3),
          reason: 'disconnect cleanup',
        );

        // Stopping the server closes remaining sockets and frees the port.
        final client4 = PartyClient(onMessage: (_) {}, onClosed: (_) {});
        await client4.connect(
          host: '127.0.0.1',
          port: port,
          name: 'Late',
          listening: true,
        );
        await _pumpUntil(
          () => state.members.containsKey(4),
          reason: 'client 4 join',
        );
        await server.stop();
        expect(server.running, isFalse);
        final probe = await ServerSocket.bind(InternetAddress.anyIPv4, port);
        await probe.close();
        await client4.close();
      },
    );

    test('incompatible protocol version is refused by the server', () async {
      final state = PartyState();
      final server = PartyServer(
        port: 0,
        discoveryPort: 0,
        createHost: (delegate) => _makeHost(state, delegate),
      );
      await server.start();
      addTearDown(server.stop);
      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${server.boundPort}/party',
      );
      final messages = <String>[];
      final done = Completer<void>();
      ws.listen((data) {
        if (data is String) messages.add(data);
      }, onDone: done.complete);
      ws.add(
        PartyMsg.hello(name: 'Old', listening: true, version: '999').toWire(),
      );
      await done.future.timeout(const Duration(seconds: 3));
      expect(messages, hasLength(1));
      final reply = PartyMsg.decodeString(messages.single);
      expect(reply.type, PartyMsgType.denied);
      expect(reply.data['c'], PartyMsgType.hello.name);
      expect(state.members.length, 1);
    });

    test('client reports closed when host disappears', () async {
      final state = PartyState();
      final server = PartyServer(
        port: 0,
        discoveryPort: 0,
        createHost: (delegate) => _makeHost(state, delegate),
      );
      await server.start();
      final port = server.boundPort;
      final closed = <String>[];
      final client = PartyClient(onMessage: (_) {}, onClosed: closed.add);
      await client.connect(
        host: '127.0.0.1',
        port: port,
        name: 'Phone',
        listening: true,
      );
      await _pumpUntil(() => state.members.length == 2);
      await server.stop();
      await _pumpUntil(() => closed.isNotEmpty, reason: 'client closed');
      expect(client.connected, isFalse);
    });
  });
}
