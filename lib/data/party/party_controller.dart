/// Party controller: binds the LAN transport + host authority to the
/// local [Conductor] through the anchor+gate pattern.
///
/// * Host: owns [PartyHost] + [PartyServer]; local player actions are
///   intercepted by the gate, pushed to the host authority as anchor
///   updates, then re-applied under a guard so host and guests share
///   one timeline. Natural track ends reported by the conductor move
///   the party anchor immediately.
/// * Guest: owns a [PartyClient] + replicated [PartyState]; transport
///   commands are forwarded through the gate (honoring permissions)
///   and incoming anchors drive the local player to the predicted
///   position, rebuilding the local queue from resolvable entries.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../audio/conductor.dart';
import '../../domain/party.dart';
import '../../domain/track.dart';
import 'party_host.dart';
import 'party_transport.dart';

enum PartyMode { idle, host, guest }

class PartyController extends ChangeNotifier implements PartyPlaybackGate {
  PartyController({
    required this.conductor,
    required this.trackById,
    required this.loadTracks,
    this.deviceName = 'Sonata',
  }) {
    _updatesSub = conductor.updates.listen((_) => _onConductorUpdate());
  }

  final Conductor conductor;
  final Future<Track?> Function(String id) trackById;
  final Future<List<Track>> Function() loadTracks;
  String deviceName;

  StreamSubscription<int>? _updatesSub;
  Timer? _syncTimer;
  Timer? _resyncDebounce;

  PartyMode _mode = PartyMode.idle;
  PartyState? _state;
  PartyHost? _host;
  PartyServer? _server;
  PartyClient? _client;
  String? _error;
  String? _statusMessage;
  String? _hostAddress;
  int? _hostPort;
  bool _busy = false;
  bool _discovering = false;
  List<PartyRoomInfo> _discoveredRooms = const [];
  PartySyncState _syncState = PartySyncState.idle;

  // Playback binding state.
  bool _applying = false;
  bool _applyRunning = false;
  bool _applyPending = false;
  bool _applyScheduled = false;
  bool _disposed = false;
  List<int> _localQueueEntryIds = [];

  // Local track resolution caches.
  bool _libraryLoaded = false;
  bool _guestSynced = false;
  Map<String, Track> _libraryById = {};
  Map<int, List<Track>> _byFingerprint = {};

  static const int _driftToleranceMs = 1200;
  static const int _hardDriftMs = 4000;

  // ---- getters ---------------------------------------------------------

  PartyMode get mode => _mode;
  bool get isIdle => _mode == PartyMode.idle;
  bool get isHosting => _mode == PartyMode.host;
  bool get isGuest => _mode == PartyMode.guest;
  bool get inParty => _mode != PartyMode.idle;
  PartyState? get state => _state;
  PartyHost? get host => _host;
  String? get error => _error;
  String? get statusMessage => _statusMessage;
  String? get hostAddress => _hostAddress;
  int? get hostPort => _hostPort;
  bool get busy => _busy;
  bool get discovering => _discovering;
  List<PartyRoomInfo> get discoveredRooms => _discoveredRooms;
  PartySyncState get syncState => _syncState;
  int get selfN => _state?.selfN ?? 0;
  PartyMember? get selfMember => _state?.selfMember;
  String get roomName => _state?.roomName ?? '';

  /// Whether the local member may control playback.
  bool get canControl {
    final s = _state;
    if (s == null) return false;
    if (_mode == PartyMode.host) return true;
    return s.canControl(s.selfMember);
  }

  bool get canAdd {
    final s = _state;
    if (s == null) return false;
    if (_mode == PartyMode.host) return true;
    return s.canAdd(s.selfMember);
  }

  bool get canChat {
    final s = _state;
    if (s == null) return false;
    if (_mode == PartyMode.host) return true;
    return s.canChat(s.selfMember);
  }

  bool get canManage => _mode == PartyMode.host;

  // ---- lifecycle -------------------------------------------------------

  Future<void> _ensureLibrary({bool refresh = false}) async {
    if (_libraryLoaded && !refresh) return;
    try {
      final tracks = await loadTracks();
      _libraryById = {for (final t in tracks) t.id: t};
      final byFp = <int, List<Track>>{};
      for (final t in tracks) {
        final fp = _fpForTrack(t);
        (byFp[fp] ??= []).add(t);
      }
      _byFingerprint = byFp;
      _libraryLoaded = true;
    } catch (_) {
      // Keep any previous cache; resolution falls back to the queue.
    }
  }

  int _fpForTrack(Track t) =>
      partyTrackFingerprint(title: t.title, artist: t.artist, durationMs: t.ms);

  Track? _resolveEntry(PartyEntry entry) {
    final byId = _libraryById[entry.trackId];
    if (byId != null) return byId;
    for (final t in conductor.tracks) {
      if (t.id == entry.trackId) return t;
    }
    final fp = entry.fingerprint;
    if (fp != 0) {
      final matched = _byFingerprint[fp];
      if (matched != null && matched.isNotEmpty) {
        // Prefer the same duration when several tracks share the key.
        for (final t in matched) {
          if (t.ms == entry.durationMs) return t;
        }
        return matched.first;
      }
      for (final t in conductor.tracks) {
        if (_fpForTrack(t) == fp) return t;
      }
    }
    return null;
  }

  PartyEntry _draftForTrack(Track t) => PartyEntry(
    id: 0,
    by: 0,
    trackId: t.id,
    fingerprint: _fpForTrack(t),
    title: t.title,
    artist: t.artist,
    album: t.album,
    durationMs: t.ms,
  );

  PartyRepeat _repeatFromConductor() {
    final mode = switch (conductor.loopModeIndex) {
      2 => PartyRepeatMode.one,
      1 => PartyRepeatMode.all,
      _ => PartyRepeatMode.off,
    };
    return PartyRepeat(mode: mode);
  }

  void _attachState(PartyState state) {
    state.listener = _onStateChanged;
  }

  void _onStateChanged() {
    if (_disposed) return;
    notifyListeners();
    _scheduleApplyAnchor();
  }

  /// Starts hosting a party room on the LAN with the current queue.
  Future<bool> startHost({
    required String roomName,
    String? hostName,
    int port = kPartyDefaultPort,
    int discoveryPort = kPartyDiscoveryPort,
  }) async {
    if (_busy) return false;
    await _ensureLibrary(refresh: true);
    await _stopSession(notify: false);
    final name = (hostName ?? deviceName).trim();
    final hostNameClean = name.isEmpty ? 'Host' : name;
    final room = roomName.trim().isEmpty
        ? "$hostNameClean's party"
        : roomName.trim();
    _busy = true;
    _error = null;
    _statusMessage = null;
    _hostAddress = null;
    _hostPort = null;
    _syncState = PartySyncState.idle;
    notifyListeners();

    final state = PartyState(selfN: 1);
    final lanAddress = await detectLanAddress();
    final server = PartyServer(
      port: port,
      discoveryPort: discoveryPort,
      lanAddress: lanAddress,
      createHost: (delegate) => PartyHost.create(
        state: state,
        selfName: hostNameClean,
        roomName: room,
        listening: true,
        repeat: _repeatFromConductor(),
        delegate: delegate,
      ),
    );
    try {
      await server.start();
      _server = server;
      _host = server.host;
      _state = state;
      _mode = PartyMode.host;
      _hostAddress = server.lanAddress;
      _hostPort = server.boundPort;
      _localQueueEntryIds = [];
      _attachState(state);
      conductor.partyGate = this;
      _seedQueueFromConductor();
      _startSyncTimer();
      _busy = false;
      notifyListeners();
      return true;
    } catch (e) {
      await server.stop();
      _mode = PartyMode.idle;
      _state = null;
      _error = _friendlyError(e);
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  void _seedQueueFromConductor() {
    final host = _host;
    if (host == null) return;
    final drafts = [for (final t in conductor.tracks) _draftForTrack(t)];
    host.setQueue(
      drafts,
      index: conductor.index,
      positionMs: conductor.engine.position.inMilliseconds,
      playing: conductor.playing,
      by: 1,
    );
    final state = _state;
    if (state != null) {
      _localQueueEntryIds = [for (final e in state.entries) e.id];
    }
  }

  /// Replaces the party queue with the host device's current queue.
  void syncQueueToParty() {
    if (_mode != PartyMode.host) return;
    _seedQueueFromConductor();
  }

  /// Joins a hosted party at [address] (`host`, `host:port`, ...).
  Future<bool> joinRoom({
    required String address,
    String? name,
    bool listening = true,
  }) async {
    if (_busy) return false;
    final parsed = parsePartyAddress(address);
    if (parsed == null) {
      _error = 'Enter a valid host address';
      notifyListeners();
      return false;
    }
    await _ensureLibrary(refresh: true);
    await _stopSession(notify: false);
    final cleanName = (name ?? deviceName).trim();
    final nameToUse = cleanName.isEmpty ? 'Guest' : cleanName;
    _busy = true;
    _error = null;
    _statusMessage = null;
    _syncState = PartySyncState.idle;
    notifyListeners();

    final state = PartyState();
    final client = PartyClient(
      onMessage: _onClientMessage,
      onClosed: _onClientClosed,
    );
    _state = state;
    _client = client;
    _mode = PartyMode.guest;
    _guestSynced = false;
    _localQueueEntryIds = [];
    _attachState(state);
    try {
      await client.connect(
        host: parsed.host,
        port: parsed.port,
        name: nameToUse,
        listening: listening,
      );
      _hostAddress = parsed.host;
      _hostPort = parsed.port;
      conductor.partyGate = this;
      _startSyncTimer();
      _busy = false;
      notifyListeners();
      return true;
    } catch (e) {
      _mode = PartyMode.idle;
      _state = null;
      _client = null;
      state.listener = null;
      await client.close();
      if (identical(conductor.partyGate, this)) {
        conductor.partyGate = null;
      }
      _error = _friendlyError(e);
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  void _onClientMessage(PartyMsg msg) {
    if (_disposed || _mode != PartyMode.guest) return;
    final state = _state;
    if (state == null) return;
    if (msg.type == PartyMsgType.denied) {
      _statusMessage = _deniedMessage(msg);
      notifyListeners();
      return;
    }
    final ok = state.apply(msg);
    if (msg.type == PartyMsgType.snapshot && ok) {
      _guestSynced = true;
      return;
    }
    // Events broadcast before our first snapshot (e.g. our own join
    // member event) cannot be applied yet; the snapshot is on its way.
    if (!ok && _guestSynced) {
      _requestResync();
    }
  }

  void _requestResync() {
    _resyncDebounce?.cancel();
    _resyncDebounce = Timer(const Duration(milliseconds: 300), () {
      if (_mode == PartyMode.guest && _client != null) {
        _client!.send(const PartyMsg.sync());
      }
    });
  }

  String _deniedMessage(PartyMsg msg) {
    final command = msg.data['c'] as String? ?? '';
    final reason = msg.data['r'] is int
        ? PartyDenyReason.values[(msg.data['r'] as int).clamp(
            0,
            PartyDenyReason.values.length - 1,
          )]
        : PartyDenyReason.invalid;
    return switch (reason) {
      PartyDenyReason.permission =>
        'The host did not allow that action ($command)',
      PartyDenyReason.queueFull => 'The party queue is full',
      PartyDenyReason.invalid => 'The host rejected that request ($command)',
    };
  }

  void _onClientClosed(String reason) {
    if (_disposed || _mode != PartyMode.guest) return;
    final message = switch (reason) {
      'version' => 'This host runs an incompatible party version',
      'closed' => 'The host ended the party',
      _ => 'Lost connection to the party host',
    };
    unawaited(_stopSession(notify: false));
    _error = message;
    notifyListeners();
  }

  Future<void> leaveParty() => _stopSession();

  Future<void> _stopSession({bool notify = true}) async {
    _syncTimer?.cancel();
    _syncTimer = null;
    _resyncDebounce?.cancel();
    _resyncDebounce = null;
    final server = _server;
    final client = _client;
    final host = _host;
    final state = _state;
    _server = null;
    _client = null;
    _host = null;
    _state = null;
    _mode = PartyMode.idle;
    _guestSynced = false;
    _syncState = PartySyncState.idle;
    _localQueueEntryIds = [];
    _hostAddress = null;
    _hostPort = null;
    state?.listener = null;
    if (identical(conductor.partyGate, this)) {
      conductor.partyGate = null;
    }
    host?.dispose();
    try {
      await server?.stop();
    } catch (_) {}
    try {
      await client?.close();
    } catch (_) {}
    if (notify && !_disposed) notifyListeners();
  }

  void _startSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 1), (_) => _syncTick());
  }

  void _syncTick() {
    if (_disposed) return;
    final state = _state;
    if (state == null) return;
    if (state.isLoading) return;
    final anchor = state.anchor;
    if (anchor.entryId == 0) {
      _setSyncState(PartySyncState.idle);
      return;
    }
    final entry = state.entryById(anchor.entryId);
    if (entry == null || _resolveEntry(entry) == null) {
      _setSyncState(PartySyncState.unavailable);
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final localPos = conductor.engine.position.inMilliseconds;
    final next = partySyncState(
      anchor: anchor,
      nowMs: now,
      localPlaying: conductor.playing,
      localPositionMs: localPos,
    );
    _setSyncState(next);
    // Guests catch up automatically when far behind the timeline.
    if (_mode == PartyMode.guest &&
        anchor.playing &&
        !_applying &&
        (localPos - anchor.positionAt(now)).abs() > _hardDriftMs) {
      _scheduleApplyAnchor();
    }
  }

  void _setSyncState(PartySyncState next) {
    if (_syncState == next) return;
    _syncState = next;
    if (!_disposed) notifyListeners();
  }

  // ---- playback gate (host + guest) -------------------------------------

  @override
  bool interceptPlay() {
    if (_mode == PartyMode.idle || _applying) return false;
    if (_mode == PartyMode.host) {
      _host?.play();
      return true;
    }
    _guestControl(const PartyMsg.play());
    return true;
  }

  @override
  bool interceptPause() {
    if (_mode == PartyMode.idle || _applying) return false;
    if (_mode == PartyMode.host) {
      _host?.pause();
      return true;
    }
    _guestControl(const PartyMsg.pause());
    return true;
  }

  @override
  bool interceptSeek(Duration position) {
    if (_mode == PartyMode.idle || _applying) return false;
    final ms = math.max(0, position.inMilliseconds);
    if (_mode == PartyMode.host) {
      _host?.seek(ms);
      return true;
    }
    _guestControl(PartyMsg.seek(ms));
    return true;
  }

  @override
  bool interceptSkip({int? index, int offset = 0}) {
    if (_mode == PartyMode.idle || _applying) return false;
    if (_mode == PartyMode.host) {
      final host = _host;
      if (host == null) return true;
      if (index != null) {
        if (index >= 0 && index < _localQueueEntryIds.length) {
          host.skipToEntry(_localQueueEntryIds[index]);
        }
      } else if (offset > 0) {
        host.next();
      } else if (offset < 0) {
        host.previous();
      }
      return true;
    }
    if (index != null) {
      if (index >= 0 && index < _localQueueEntryIds.length) {
        _guestControl(PartyMsg.skip(_localQueueEntryIds[index]));
      }
    } else if (offset > 0) {
      _guestControl(const PartyMsg.next());
    } else if (offset < 0) {
      _guestControl(const PartyMsg.previous());
    }
    return true;
  }

  @override
  bool interceptRepeat(int loopModeIndex) {
    if (_mode == PartyMode.idle || _applying) return false;
    final repeat = PartyRepeat(
      mode: switch (loopModeIndex) {
        2 => PartyRepeatMode.one,
        1 => PartyRepeatMode.all,
        _ => PartyRepeatMode.off,
      },
    );
    if (_mode == PartyMode.host) {
      _host?.setRepeat(repeat);
      return true;
    }
    _guestControl(PartyMsg.repeat(repeat));
    return true;
  }

  @override
  bool interceptStart(
    List<Track> items,
    int initial, {
    int resumeMs = 0,
    bool paused = false,
  }) {
    if (_mode == PartyMode.idle || _applying) return false;
    if (_mode == PartyMode.host) {
      final host = _host;
      if (host != null) {
        host.setQueue(
          [for (final t in items) _draftForTrack(t)],
          index: initial,
          positionMs: resumeMs,
          playing: !paused,
          by: 1,
        );
      }
      return true;
    }
    final state = _state;
    if (state != null && state.canSetQueue(state.selfMember)) {
      _client?.send(
        PartyMsg.setQueue(
          [for (final t in items) _draftForTrack(t)],
          index: initial,
          positionMs: resumeMs,
          playing: !paused,
        ),
      );
    } else {
      _setStatusMessage('Only the host can replace the party queue');
    }
    return true;
  }

  void _guestControl(PartyMsg cmd) {
    final state = _state;
    if (state == null) return;
    if (!state.canControl(state.selfMember)) {
      _setStatusMessage('The host controls playback in this party');
      return;
    }
    _client?.send(cmd);
  }

  void _setStatusMessage(String? message) {
    if (_statusMessage == message) return;
    _statusMessage = message;
    if (!_disposed) notifyListeners();
  }

  void clearStatusMessage() {
    if (_statusMessage == null) return;
    _statusMessage = null;
    if (!_disposed) notifyListeners();
  }

  // ---- member actions from the party page -------------------------------

  /// Adds the current track (host: into the room queue directly;
  /// guest: as an `add` command subject to permissions).
  void addCurrentTrack() {
    final track = conductor.current;
    if (track == null) return;
    _addTracks([track]);
  }

  /// Adds the host/guest conductor queue to the party queue.
  void addCurrentQueue() {
    if (conductor.tracks.isEmpty) return;
    _addTracks(conductor.tracks);
  }

  void _addTracks(List<Track> tracks) {
    if (_mode == PartyMode.idle || tracks.isEmpty) return;
    final drafts = [for (final t in tracks) _draftForTrack(t)];
    if (_mode == PartyMode.host) {
      _host?.addFromHost(drafts);
      return;
    }
    final state = _state;
    if (state == null) return;
    if (!state.canAdd(state.selfMember)) {
      _setStatusMessage('The host did not allow guests to add tracks');
      return;
    }
    _client?.send(PartyMsg.add(drafts));
  }

  void removeEntry(int entryId) {
    if (_mode == PartyMode.idle) return;
    if (_mode == PartyMode.host) {
      _host?.removeFromHost([entryId]);
      return;
    }
    final state = _state;
    if (state == null) return;
    final entry = state.entryById(entryId);
    if (entry == null) return;
    if (!state.canEditEntry(state.selfMember, entry)) {
      _setStatusMessage('You can only remove tracks you added');
      return;
    }
    _client?.send(PartyMsg.remove([entryId]));
  }

  void moveEntry(int entryId, int afterId) {
    if (_mode != PartyMode.host) return;
    _host?.moveFromHost(entryId, afterId);
  }

  void skipToEntry(int entryId) {
    if (_mode == PartyMode.host) {
      _host?.skipToEntry(entryId);
      return;
    }
    _guestControl(PartyMsg.skip(entryId));
  }

  void setRepeatMode(PartyRepeatMode mode) {
    if (_mode == PartyMode.host) {
      _host?.setRepeat(PartyRepeat(mode: mode));
      return;
    }
    _guestControl(PartyMsg.repeat(PartyRepeat(mode: mode)));
  }

  void setPermissions(PartyPermissions perms) {
    if (_mode == PartyMode.host) _host?.setPermissions(perms);
  }

  void setRole(int n, PartyRole role) {
    if (_mode == PartyMode.host) _host?.setRole(n, role);
  }

  void kick(int n) {
    if (_mode == PartyMode.host) _host?.kick(n);
  }

  void sendChat(String text) {
    final clean = text.trim();
    if (clean.isEmpty || _mode == PartyMode.idle) return;
    if (_mode == PartyMode.host) {
      _host?.sendChat(clean);
      return;
    }
    final state = _state;
    if (state == null) return;
    if (!state.canChat(state.selfMember)) {
      _setStatusMessage('The host disabled chat in this party');
      return;
    }
    _client?.send(PartyMsg.chat(clean));
  }

  Future<void> scanRooms({
    Duration timeout = const Duration(milliseconds: 1400),
  }) async {
    if (_discovering) return;
    _discovering = true;
    _error = null;
    notifyListeners();
    try {
      final rooms = await discoverPartyRooms(timeout: timeout);
      _discoveredRooms = [
        for (final r in rooms)
          if (r.version == kPartyVersion) r,
      ];
    } catch (_) {
      _discoveredRooms = const [];
    }
    _discovering = false;
    if (!_disposed) notifyListeners();
  }

  // ---- conductor binding ------------------------------------------------

  void _scheduleApplyAnchor() {
    if (_applyScheduled || _disposed) return;
    _applyScheduled = true;
    scheduleMicrotask(() {
      _applyScheduled = false;
      if (_disposed) return;
      _applyPending = true;
      unawaited(_runApplyLoop());
    });
  }

  Future<void> _runApplyLoop() async {
    if (_applyRunning) return;
    _applyRunning = true;
    try {
      while (_applyPending && !_disposed && _mode != PartyMode.idle) {
        _applyPending = false;
        await _applyAnchorOnce();
      }
    } catch (_) {
      // A playback failure must never crash the party page.
    } finally {
      _applyRunning = false;
    }
  }

  Future<void> _applyAnchorOnce() async {
    final state = _state;
    if (state == null || _mode == PartyMode.idle) return;
    if (state.isLoading) return;
    final anchor = state.anchor;
    if (anchor.entryId == 0) {
      _setSyncState(PartySyncState.idle);
      return;
    }
    final entry = state.entryById(anchor.entryId);
    if (entry == null) {
      _setSyncState(PartySyncState.unavailable);
      return;
    }
    // Host: mirror all resolvable party entries into the local queue
    // so the host engine's natural auto-advance can drive the party.
    // Guest: the host anchor is fully authoritative, so play ONLY the
    // anchored track — the local engine must never auto-advance to a
    // guessed "next" track ahead of the host timeline.
    final isGuest = _mode == PartyMode.guest;
    final localTracks = <Track>[];
    final localEntryIds = <int>[];
    Track? targetTrack;
    var targetIndex = -1;
    if (isGuest) {
      final t = _resolveEntry(entry);
      if (t != null) {
        targetTrack = t;
        targetIndex = 0;
        localTracks.add(t);
        localEntryIds.add(entry.id);
      }
    } else {
      for (final e in state.entries) {
        final t = _resolveEntry(e);
        if (t == null) continue;
        if (e.id == anchor.entryId) {
          targetTrack = t;
          targetIndex = localTracks.length;
        }
        localTracks.add(t);
        localEntryIds.add(e.id);
      }
    }
    if (targetTrack == null || targetIndex < 0) {
      // This device does not own the current party track.
      _setSyncState(PartySyncState.unavailable);
      if (conductor.playing) {
        _applying = true;
        try {
          await conductor.pause();
        } catch (_) {
        } finally {
          _applying = false;
        }
      }
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final targetPos = anchor.positionClamped(now, entry.durationMs);
    final current = conductor.current;
    final sameTrack = current != null && current.id == targetTrack.id;

    _applying = true;
    try {
      if (!sameTrack) {
        await conductor.start(
          localTracks,
          targetIndex,
          resumeMs: targetPos,
          paused: !anchor.playing,
        );
        _localQueueEntryIds = localEntryIds;
        if (anchor.playing && !conductor.playing) {
          await conductor.play();
        } else if (!anchor.playing && conductor.playing) {
          await conductor.pause();
        }
        final desired = anchor.positionClamped(
          DateTime.now().millisecondsSinceEpoch,
          entry.durationMs,
        );
        final actual = conductor.engine.position.inMilliseconds;
        if ((actual - desired).abs() > 300) {
          await conductor.seek(Duration(milliseconds: desired));
        }
      } else {
        if (anchor.playing && !conductor.playing) {
          await conductor.play();
        } else if (!anchor.playing && conductor.playing) {
          await conductor.pause();
        }
        final desired = anchor.positionClamped(
          DateTime.now().millisecondsSinceEpoch,
          entry.durationMs,
        );
        final actual = conductor.engine.position.inMilliseconds;
        if ((actual - desired).abs() > _driftToleranceMs) {
          await conductor.seek(Duration(milliseconds: desired));
        }
      }
    } catch (_) {
      // Source load failures surface through conductor.failed.
    } finally {
      _applying = false;
    }
    if (_disposed || _mode == PartyMode.idle) return;
    final nowAfter = DateTime.now().millisecondsSinceEpoch;
    _setSyncState(
      partySyncState(
        anchor: anchor,
        nowMs: nowAfter,
        localPlaying: conductor.playing,
        localPositionMs: conductor.engine.position.inMilliseconds,
      ),
    );
  }

  void _onConductorUpdate() {
    if (_disposed || _applying) return;
    if (_mode == PartyMode.guest) {
      // If the local engine ever drifts off the anchored track (for
      // example a stale queue item), snap back to the anchor.
      final state = _state;
      if (state == null || state.isLoading) return;
      final entry = state.currentEntry;
      if (entry == null) return;
      final target = _resolveEntry(entry);
      final current = conductor.current;
      if (target != null && current != null && current.id != target.id) {
        _scheduleApplyAnchor();
      }
      return;
    }
    if (_mode != PartyMode.host) return;
    final host = _host;
    final state = _state;
    if (host == null || state == null) return;
    if (state.isLoading) return;
    final current = conductor.current;
    if (current == null) return;
    final idx = conductor.index;
    int? entryId;
    if (idx >= 0 && idx < _localQueueEntryIds.length) {
      final candidate = _localQueueEntryIds[idx];
      if (state.entryById(candidate) != null) entryId = candidate;
    }
    if (entryId == null) {
      for (final e in state.entries) {
        if (e.trackId == current.id) {
          entryId = e.id;
          break;
        }
      }
    }
    if (entryId == null) {
      // The local queue diverged from the party queue (e.g. new start
      // slipped past the gate); re-seed so members follow.
      if (state.entries.isNotEmpty) _seedQueueFromConductor();
      return;
    }
    final pos = conductor.engine.position.inMilliseconds;
    final playing = conductor.playing;
    final anchor = state.anchor;
    if (anchor.entryId != entryId) {
      host.skipToEntry(
        entryId,
        positionMs: pos < 0 ? 0 : pos,
        playing: playing,
      );
      return;
    }
    host.syncFromLocal(
      entryId: entryId,
      positionMs: pos < 0 ? 0 : pos,
      playing: playing,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _syncTimer?.cancel();
    _resyncDebounce?.cancel();
    _updatesSub?.cancel();
    final state = _state;
    state?.listener = null;
    if (identical(conductor.partyGate, this)) {
      conductor.partyGate = null;
    }
    final host = _host;
    final server = _server;
    final client = _client;
    _host = null;
    _server = null;
    _client = null;
    _state = null;
    _mode = PartyMode.idle;
    host?.dispose();
    if (server != null) {
      unawaited(server.stop().catchError((_) {}));
    }
    if (client != null) {
      unawaited(client.close().catchError((_) {}));
    }
    super.dispose();
  }

  String _friendlyError(Object e) {
    if (e is SocketException) {
      return 'Could not reach the party host — check the address and Wi-Fi';
    }
    if (e is TimeoutException) {
      return 'Timed out reaching the party host';
    }
    if (e is WebSocketException) {
      return 'Could not connect to the party host';
    }
    return '$e';
  }
}
