/// The `Conductor`: audio_service handler wrapping a [PlaybackEngine].
///
/// Owns the live queue (`tracks`/`index`), queue edits, queue-level
/// shuffle/repeat (never `engine.shuffle` — the fork throws), session
/// persistence (debounced `@queue` list + `cursor` prefs key), named
/// queues (via [QueueStore]), sound settings (via [SoundStore]),
/// A–B loop points, SponsorBlock skipping, cursors, listen tracking,
/// media-session publishing and Android Auto browsing.
///
/// Crossfade (v1, pragmatic): single-engine fade-out → skip →
/// fade-in using [smartFadeMs]. A dual-engine overlap needs swapping
/// engine instances mid-queue, which the engine contract does not
/// support cleanly; [engineFactory] is reserved for that later wave.
///
/// Repeat modes: [loopModeIndex] 0 = off, 1 = all, 2 = one.
/// Prefs keys: `crossfadeSeconds`, `replayGainEnabled` (bool, default
/// true), `loopMode`, `shuffleOn`, plus the `cursor`/`sound.*.v1`
/// keys from `queue_store.dart`/`sound_control.dart`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The DB row model (repositories.dart TransitionRule, stringly
// typed) is hidden here: the typed rule in transitions.dart wins.
import '../data/cast/cast_session.dart';
import '../data/cast/dlna_client.dart';
import '../data/catalog/subsonic_client.dart';
import '../data/db/repositories.dart' hide TransitionRule;
import '../data/scrobble.dart';
import '../data/youtube/youtube_client.dart';
import '../domain/audiobook.dart';
import '../domain/context_modes.dart';
import '../domain/output_info.dart';
import '../domain/party.dart';
import '../domain/track.dart';
import 'auto_browse.dart';
import 'engine.dart';
import 'just_audio_engine.dart';
import 'queue_store.dart';
import 'sound_control.dart';
import 'transitions.dart';

export 'auto_browse.dart' show BrowseRepos;
export 'queue_store.dart' show SavedQueue;
export '../domain/context_modes.dart'
    show ContextMode, kContextModePrefsKey, kDefaultWindDownWindowMs;
export 'sound_control.dart' show SoundOverrides, SoundPreset, SoundSettings;
export 'transitions.dart'
    show
        TransitionCurve,
        TransitionMode,
        TransitionRule,
        TransitionSpec,
        bpmAligned,
        bpmCompatible,
        bpmDeviation,
        curveValue,
        foldedTempoRatio,
        resolveTransition,
        smartFadeMs,
        transitionCurveFromString,
        transitionModeFromString;

/// Creates a fresh engine. Reserved for the dual-engine crossfade
/// refinement; v1 runs a single engine for the whole queue.
typedef PlaybackEngineFactory = PlaybackEngine Function();

/// Media-notification customization (Settings → Playback; applied
/// at `AudioService.init`, so changes take effect on next launch).
/// Per-output sound profiles: JSON `{output: presetName}` applied
/// automatically when the audio output route changes.
const String kOutputProfilesKey = 'sound.outputProfiles.v1';

const String kNotifOngoingKey = 'notif.ongoing';
const String kNotifBadgeKey = 'notif.badge';
const String kNotifStopOnPauseKey = 'notif.stopOnPause';

/// Builds the [AudioServiceConfig] from persisted notification
/// prefs. Defaults preserve the historical behavior (ongoing
/// foreground notification, no launcher badge, stop-on-pause).
/// `ongoing` forces stop-on-pause on (fork assert).
AudioServiceConfig sonataNotificationConfig(SharedPreferences prefs) {
  final ongoing = prefs.getBool(kNotifOngoingKey) ?? true;
  return AudioServiceConfig(
    androidNotificationChannelId: 'app.sifrmusic.sonata.playback',
    androidNotificationChannelName: 'Sonata',
    androidNotificationOngoing: ongoing,
    androidShowNotificationBadge: prefs.getBool(kNotifBadgeKey) ?? false,
    androidStopForegroundOnPause:
        ongoing || (prefs.getBool(kNotifStopOnPauseKey) ?? true),
  );
}

const String kCrossfadeSecondsKey = 'crossfadeSeconds';
const String kPlayPauseFadeMsKey = 'playPauseFadeMs';

/// Allowed play/pause fade choices (ms); 0 = off (legacy behavior).
const List<int> kPlayPauseFadeOptionsMs = [0, 150, 300, 600];

/// Clamps a stored/requested play-pause fade to 0..1000 ms.
int clampPlayPauseFadeMs(int ms) => ms.clamp(0, 1000).toInt();
const String kReplayGainEnabledKey = 'replayGainEnabled';
const String kLoopModePrefsKey = 'loopMode';
const String kShufflePrefsKey = 'shuffleOn';

/// Persisted taste-skip counts (JSON `{trackId: count}`): the signal
/// [TasteInput.skips] always lacked. Written by the Conductor on
/// manual early skips; read by Home's taste shelf.
const String kTasteSkipsPrefsKey = 'taste.skips.v1';

/// A manual skip counts as an early skip when the track played less
/// than this long (and at least [_kTasteSkipMinMs]).
const int kTasteSkipEarlyMs = 10000;
const int _kTasteSkipMinMs = 1000;

/// Cap on persisted skip entries (oldest insertion order dropped).
const int kTasteSkipsMaxEntries = 500;

/// Decodes persisted taste-skip counts; tolerant of missing/corrupt
/// payloads (empty map) and non-integer values (dropped).
Map<String, int> decodeTasteSkips(String? raw) {
  if (raw == null || raw.isEmpty) return const {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const {};
    return {
      for (final entry in decoded.entries)
        if (entry.value is int && (entry.value as int) > 0)
          '${entry.key}': entry.value as int,
    };
  } catch (_) {
    return const {};
  }
}

/// Returns [skips] with [id]'s count incremented, capped at
/// [kTasteSkipsMaxEntries] entries (earliest-inserted dropped).
Map<String, int> bumpTasteSkip(Map<String, int> skips, String id) {
  final next = Map<String, int>.of(skips);
  next[id] = (next[id] ?? 0) + 1;
  while (next.length > kTasteSkipsMaxEntries) {
    next.remove(next.keys.first);
  }
  return next;
}

/// ReplayGain amplitude factor for [db] decibels: `10^(db/20)`, with
/// 0 dB (unknown) mapping to 1.0 and the result clamped to `0.1..10`.
double replayGainFactorForDb(double db) {
  if (db == 0 || !db.isFinite) return 1.0;
  final factor = pow(10.0, db / 20.0).toDouble();
  return factor.clamp(0.1, 10.0).toDouble();
}

// foldedTempoRatio/smartFadeMs moved to transitions.dart (pure
// canonical home, re-exported above) so the tempo math and the
// transition resolver share one file without an import cycle.

/// The YouTube video id of a `youtube:<id>` track (id prefix wins;
/// falls back to the `v` parameter of its watch url). Empty when the
/// track has neither.
String youtubeVideoIdFor(Track track) {
  if (track.id.startsWith('youtube:')) {
    return track.id.substring('youtube:'.length);
  }
  final fromUrl = track.uri.queryParameters['v'];
  if (fromUrl != null && fromUrl.isNotEmpty) return fromUrl;
  return '';
}

/// Wires the native `sonata/audioRoute` channel (registered in
/// `MainActivity`) to [conductor]: applies the current route once
/// at startup, then on every output change. Never throws.
void wireAudioRouteChannel(Conductor conductor) {
  const channel = MethodChannel('sonata/audioRoute');
  channel.setMethodCallHandler((call) async {
    if (call.method == 'routeChanged') {
      await conductor.applyRouteProfile('${call.arguments}');
    }
  });
  unawaited(() async {
    try {
      final route = await channel.invokeMethod<String>('currentRoute');
      if (route != null) await conductor.applyRouteProfile(route);
    } catch (_) {
      // No native side (tests/desktop): route profiles unavailable.
    }
  }());
}

class Conductor extends BaseAudioHandler with QueueHandler {
  Conductor({
    required this.tracksRepo,
    required this.playlists,
    required this.listens,
    required this.lyrics,
    required this.bookmarks,
    this.transitions,
    required this.prefs,
    required this.engine,
    required this.youtube,
    required this.http,
    PlaybackEngineFactory? engineFactory,
    Random? random,
    this.artworkBytes,
  }) : _engineFactory = engineFactory ?? JustAudioEngine.new,
       _random = random ?? Random() {
    _soundStore = SoundStore(
      read: prefs.getString,
      write: (key, value) => prefs.setString(key, value),
      remove: prefs.remove,
    )..load();
    _queueStore = QueueStore(playlists: playlists, prefs: prefs);
    scrobbler = Scrobbler(
      prefs: prefs,
      http: http,
      loadServer: () async => SubsonicStore().read(),
    );
    unawaited(scrobbler.flush());
    _browse = AutoBrowse(
      tracks: tracksRepo,
      playlists: playlists,
      listens: listens,
    );
    _outputProfiles = _loadOutputProfiles(prefs);
    _crossfadeSeconds = (prefs.getInt(kCrossfadeSecondsKey) ?? 0).clamp(0, 30);
    _playPauseFadeMs = clampPlayPauseFadeMs(
      prefs.getInt(kPlayPauseFadeMsKey) ?? 0,
    );
    _loopModeIndex = (prefs.getInt(kLoopModePrefsKey) ?? 0).clamp(0, 2);
    _shuffleOn = prefs.getBool(kShufflePrefsKey) ?? false;
    _subs = [
      engine.indexStream.listen(_onEngineIndex),
      engine.playingStream.listen((_) => _publish()),
      engine.processingStream.listen(_onProcessing),
      engine.positionStream.listen(_onPosition),
      engine.durationStream.listen((_) => _publish()),
      engine.equalizer.bandsStream.listen(_onEqBands),
    ];
    _publish();
  }

  final TrackRepository tracksRepo;
  final PlaylistRepository playlists;
  final ListenRepository listens;
  final LyricsRepository lyrics;
  final BookmarkRepository bookmarks;

  /// Per-pair transition rules. Null (the current `main.dart`
  /// wiring) keeps the legacy smart-fade behavior: resolution
  /// yields the default spec from the `crossfadeSeconds` pref.
  final TransitionRepository? transitions;

  /// Embedded-artwork bytes by track id, for the home widget's
  /// artwork file. Null (tests) disables widget artwork.
  final Future<Uint8List?> Function(String id)? artworkBytes;

  /// Active cast session (DLNA or Chromecast): while set, transport
  /// controls drive the renderer instead of the local engine (local
  /// playback was paused at cast start by the picker). Managed via
  /// [attachCastSession] / [detachCastSession].
  CastSession? castSession;

  /// Resolves a playable URL for streamed tracks while casting
  /// (injected by the cast picker; null = streams uncastable).
  Future<String?> Function(Track track)? castStreamResolver;

  /// Party playback gate (Wave 5): when set, transport/queue actions
  /// are intercepted by the active party binding.
  PartyPlaybackGate? partyGate;

  bool _castPlaying = false;

  /// Whether a cast session is currently attached.
  bool get isCasting => castSession != null;

  /// Per-output preset mapping (`wired`/`bluetooth`/`usb`/`speaker`
  /// → preset name), persisted under [kOutputProfilesKey].
  Map<String, String> _outputProfiles = const {};

  /// Current output-profile mapping (unmodifiable copy).
  Map<String, String> get outputProfiles => Map.unmodifiable(_outputProfiles);

  static Map<String, String> _loadOutputProfiles(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(kOutputProfilesKey);
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final e in decoded.entries)
          if (e.value is String && (e.value as String).isNotEmpty)
            '${e.key}': e.value as String,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Maps [output] (`wired`/`bluetooth`/`usb`/`speaker`) to the
  /// preset applied when that output becomes active; null clears.
  Future<void> setOutputProfile(String output, String? presetName) async {
    final next = Map<String, String>.of(_outputProfiles);
    if (presetName == null || presetName.isEmpty) {
      next.remove(output);
    } else {
      next[output] = presetName;
    }
    _outputProfiles = next;
    await prefs.setString(kOutputProfilesKey, jsonEncode(next));
    _notify();
  }

  // -- video surface -----------------------------------------------------------

  bool _videoEnabled = false;

  /// Whether the video Texture surface is requested for the current
  /// track (player toggle). Reapplied on track changes.
  bool get videoEnabled => _videoEnabled;

  /// Turns the video surface on/off for the current track. On
  /// resolves a muxed/video source (YouTube) or uses the direct
  /// device file; failure leaves audio untouched with video off.
  Future<void> setVideoEnabled(bool on) async {
    _videoEnabled = on;
    if (!on) {
      try {
        await engine.setVideoSource(null);
      } catch (_) {}
      _notify();
      return;
    }
    await _applyVideoSource();
    _notify();
  }

  Future<void> _applyVideoSource() async {
    final track = current;
    if (track == null || !_videoEnabled) return;
    try {
      EngineSource? source;
      if (track.source == TrackSource.youtube) {
        final videoId = youtubeVideoIdFor(track);
        final url = videoId.isEmpty
            ? null
            : await youtube.resolveVideo(videoId);
        if (url != null && url.isNotEmpty) {
          source = EngineSource(
            uri: Uri.parse(url),
            headers: const {'Range': 'bytes=0-'},
            tag: track.id,
          );
        }
      } else {
        source = _directSource(track);
      }
      if (source == null) {
        _videoEnabled = false;
        await engine.setVideoSource(null);
        _notify();
        return;
      }
      await engine.setVideoSource(source);
    } catch (_) {
      _videoEnabled = false;
      _notify();
    }
  }

  /// Applies the preset mapped to [output] (no-op when unmapped or
  /// the preset no longer exists). Called by the native audio-route
  /// bridge on output changes and once at startup.
  Future<void> applyRouteProfile(String output) async {
    final name = _outputProfiles[output];
    if (name == null) return;
    await applySoundPreset(name);
  }

  /// Probes the current audio output (sample rate / bit depth /
  /// channels / device name) via the native route channel.
  /// Null when unavailable (tests/desktop/no native side).
  Future<AudioOutputInfo?> fetchOutputInfo() async {
    try {
      const channel = MethodChannel('sonata/audioRoute');
      final map = await channel.invokeMapMethod<Object?, Object?>('outputInfo');
      if (map == null) return null;
      return AudioOutputInfo.fromMap(map);
    } catch (_) {
      return null;
    }
  }

  /// Attaches [session] as the transport target (cast start).
  void attachCastSession(
    CastSession session, {
    Future<String?> Function(Track track)? streamResolver,
  }) {
    castSession = session;
    castStreamResolver = streamResolver;
    _castPlaying = true;
    _publish();
    _notify();
  }

  /// Detaches the cast session (cast stop), restoring local-engine
  /// transport. Does not touch the renderer or the file server.
  void detachCastSession() {
    castSession = null;
    castStreamResolver = null;
    _castPlaying = false;
  }

  /// Last track id whose artwork was written for the widget, and
  /// the file it was written to (empty = no art for that track).
  String? _widgetArtForId;
  String _widgetArtPath = '';

  final SharedPreferences prefs;
  final PlaybackEngine engine;
  final YoutubeClient youtube;
  final Dio http;

  final PlaybackEngineFactory _engineFactory;
  final Random _random;

  /// Factory for future extra engines (dual-engine crossfade). The
  /// main [engine] passed to the constructor drives playback in v1.
  PlaybackEngineFactory get makeEngine => _engineFactory;

  late final SoundStore _soundStore;
  late final QueueStore _queueStore;
  late final AutoBrowse _browse;
  late final Scrobbler scrobbler;
  late final List<StreamSubscription<dynamic>> _subs;

  // -- state --------------------------------------------------------------------

  /// The live queue, in play order.
  List<Track> tracks = [];

  /// Index of [current] inside [tracks].
  int index = 0;

  /// Name of the playlist/shelf/named-queue the current queue was
  /// launched from, null otherwise. Drives playlist-scoped
  /// transition resolution (see [_transitionRuleFor]).
  String? queueOrigin;

  Track? get current =>
      (index >= 0 && index < tracks.length) ? tracks[index] : null;

  final StreamController<int> _updates = StreamController<int>.broadcast();
  int _revision = 0;

  /// Broadcast revision counter: bumped on every state change so the
  /// UI can rebuild cheaply. Subscribe and take the latest revision.
  Stream<int> get updates => _updates.stream;
  int get revision => _revision;

  bool failed = false;
  bool resolving = false;
  String? resolvingId;

  /// Effective playing state for UI/media-session: while casting
  /// this mirrors the renderer state tracked in [_castPlaying].
  bool get playing => castSession != null ? _castPlaying : engine.playing;
  Stream<Duration> get positionStream => engine.positionStream;

  Processing _processing = Processing.idle;
  bool _engineQueueLoaded = false;

  /// Bumped whenever a new queue load starts. Background source swaps
  /// capture the generation they were launched for and abort once it
  /// moves on, so a stale swap can never edit a newer queue.
  int _queueGeneration = 0;

  /// Serializes whole-queue loads (`setQueue`) so an older start that
  /// resolves late cannot overwrite a newer queue after it.
  Future<void> _queueLoadTail = Future<void>.value();

  /// Serializes background source swaps (append → move → remove), so
  /// two swaps never race over the appended slot.
  Future<void> _sourceSwapTail = Future<void>.value();

  double _engineVolume = 1.0;
  double _currentSpeed = 1.0;
  List<BandHandle> _lastEqBands = const [];

  /// Latest EQ bands reported by the platform (empty until known).
  List<BandHandle> get eqBands => _lastEqBands;

  int _loopModeIndex = 0;
  bool _shuffleOn = false;
  List<String>? _preShuffleOrder;

  int _crossfadeSeconds = 0;
  int _playPauseFadeMs = 0;

  /// Generation token for play/pause volume ramps: a newer play or
  /// pause invalidates a ramp still in flight.
  int _playPauseRampToken = 0;
  bool _fading = false;
  bool _pendingSound = false;
  int? _crossfadeFiredForIndex;

  Duration? pointA;
  Duration? pointB;

  Timer? _sleepTimer;
  Duration? _sleepDuration;
  int? _sleepTracksRemaining;

  // Sleep wind-down (context mode == sleep only): a 5 s ticker applies
  // `windDownFactors` through the normal volume/speed path during the
  // last window before [_sleepDeadline].
  Timer? _windDownTimer;
  DateTime? _sleepDeadline;
  int _sleepWindDownWindowMs = kDefaultWindDownWindowMs;
  bool _sleepWindDownActive = false;
  double _sleepWindDownGain = 1.0;
  double _sleepWindDownTempo = 1.0;

  Duration? get sleepDuration => _sleepDuration;
  int? get sleepTracksRemaining => _sleepTracksRemaining;
  bool get sleepActive => _sleepTimer != null || _sleepTracksRemaining != null;

  /// Whether the sleep wind-down is currently ducking gain/tempo.
  bool get sleepWindDownActive => _sleepWindDownActive;

  /// Live wind-down factors (`gain: 1, tempo: 1` while inactive).
  ({double gain, double tempo}) get sleepWindDownFactors =>
      (gain: _sleepWindDownGain, tempo: _sleepWindDownTempo);

  List<Segment> _segments = const [];
  final Set<String> _skippedUuids = {};
  String? _segmentsForId;

  String? _listenTrackId;
  int _playedMs = 0;
  Duration? _lastPosition;
  int _lastCursorMs = -1;
  bool _loopOneGuard = false;

  Timer? _persistTimer;

  void _notify() {
    _revision++;
    if (!_updates.isClosed) _updates.add(_revision);
  }

  bool get _hasNext =>
      tracks.isNotEmpty &&
      (index < tracks.length - 1 || (_loopModeIndex == 1 && tracks.length > 1));
  bool get _hasPrevious =>
      tracks.isNotEmpty &&
      (index > 0 || (_loopModeIndex == 1 && tracks.length > 1));

  // -- sources --------------------------------------------------------------------

  EngineSource _directSource(Track track) =>
      EngineSource(uri: track.uri, tag: track.id);

  Future<EngineSource?> _sourceOrNull(Track track) async {
    if (track.source != TrackSource.youtube) return _directSource(track);
    final videoId = youtubeVideoIdFor(track);
    if (videoId.isEmpty) return null;
    try {
      final url = await youtube.resolveAudio(videoId);
      if (url == null || url.isEmpty) return null;
      return EngineSource(
        uri: Uri.parse(url),
        headers: const {'Range': 'bytes=0-'},
        tag: track.id,
      );
    } catch (_) {
      return null;
    }
  }

  Future<EngineSource> _sourceForTrack(Track track) async =>
      await _sourceOrNull(track) ?? _directSource(track);

  Future<List<EngineSource?>> _resolveSources(List<Track> items) =>
      Future.wait([for (final t in items) _sourceOrNull(t)]);

  List<EngineSource> _fallbackSources(
    List<Track> items,
    List<EngineSource?> resolved,
  ) => [
    for (var i = 0; i < items.length; i++)
      resolved[i] ?? _directSource(items[i]),
  ];

  /// Runs [action] after every previously started queue load, in call
  /// order. The tail future itself never errors (the load's own future
  /// carries any failure to its caller).
  Future<void> _serializedQueueLoad(Future<void> Function() action) async {
    final previous = _queueLoadTail;
    final release = Completer<void>();
    _queueLoadTail = previous.then((_) => release.future);
    await previous;
    try {
      await action();
    } finally {
      release.complete();
    }
  }

  bool _queueGenerationCurrent(int generation) =>
      generation == _queueGeneration && !_updates.isClosed;

  /// Resolves every remaining YouTube track in the background and swaps
  /// each stream URL into the engine queue in place. Launched after a
  /// tapped-first [start] is already playing, so playback never waits
  /// on the whole list. [resolvedTrack] is the one resolved up front.
  void _launchBackgroundResolution(Track resolvedTrack, int generation) {
    for (final track in List<Track>.of(tracks)) {
      if (track.source != TrackSource.youtube || track == resolvedTrack) {
        continue;
      }
      unawaited(_backgroundResolveAndSwap(track, generation));
    }
  }

  Future<void> _backgroundResolveAndSwap(Track track, int generation) async {
    EngineSource? source;
    try {
      source = await _sourceOrNull(track);
    } catch (_) {
      return;
    }
    if (source == null ||
        !_queueGenerationCurrent(generation) ||
        !_engineQueueLoaded) {
      return;
    }
    final task = _sourceSwapTail.then(
      (_) => _swapResolvedEngineSource(track, source!, generation),
    );
    _sourceSwapTail = task.catchError((Object _) {});
    try {
      await task;
    } catch (_) {
      // Engine edits are best-effort; the fallback source stays queued.
    }
  }

  /// Replaces [track]'s queued (fallback) source with its resolved
  /// stream [source] using the only queue primitives the engine
  /// exposes: append at the end, move into place, remove the stale
  /// copy now sitting right after it. The conductor list order never
  /// changes, so no index book-keeping is needed afterwards. Every
  /// step re-checks the generation so a superseded queue load aborts
  /// cleanly (its replacement `setQueue` overwrites any append).
  Future<void> _swapResolvedEngineSource(
    Track track,
    EngineSource source,
    int generation,
  ) async {
    if (!_queueGenerationCurrent(generation) || !_engineQueueLoaded) return;
    try {
      var targetIndex = tracks.indexOf(track);
      if (targetIndex < 0) return;
      final appendedIndex = tracks.length;
      await engine.addToQueue(source);
      if (!_queueGenerationCurrent(generation)) return;

      targetIndex = tracks.indexOf(track);
      if (targetIndex < 0) {
        try {
          await engine.removeFromQueueAt(appendedIndex);
        } catch (_) {}
        return;
      }
      if (targetIndex != appendedIndex) {
        await engine.moveInQueue(appendedIndex, targetIndex);
      }
      if (!_queueGenerationCurrent(generation)) return;

      targetIndex = tracks.indexOf(track);
      if (targetIndex < 0) return;
      await engine.removeFromQueueAt(targetIndex + 1);
    } catch (_) {
      // Best effort: a failed swap leaves the fallback source queued.
    }
  }

  /// Rebuilds the engine queue from [tracks]/[index] at [position]
  /// (used by shuffle paths; preserves play state via [paused]).
  Future<void> _restartQueue({
    required Duration position,
    required bool paused,
  }) async {
    if (tracks.isEmpty) return;
    // A restart supersedes any background swaps from the previous load.
    final generation = ++_queueGeneration;
    final resolved = await _resolveSources(tracks);
    if (!_queueGenerationCurrent(generation)) return;
    final sources = _fallbackSources(tracks, resolved);
    // The current track must be resolvable; otherwise keep the old
    // engine queue rather than loading a dead source at [index].
    if (resolved[index] == null && current?.source == TrackSource.youtube) {
      failed = true;
      _publish();
      _notify();
      return;
    }
    await _serializedQueueLoad(() async {
      if (!_queueGenerationCurrent(generation)) return;
      await engine.setQueue(
        sources,
        initialIndex: index,
        initialPosition: position,
      );
    });
    if (!_queueGenerationCurrent(generation)) return;
    _engineQueueLoaded = true;
    // Play first, sound right after (see start()).
    if (!paused) await engine.play();
    if (!_queueGenerationCurrent(generation)) return;
    await _applySoundForCurrent(force: true);
    if (!_queueGenerationCurrent(generation)) return;
    _publish();
    _notify();
    _schedulePersistSession();
  }

  // -- transport ------------------------------------------------------------------

  /// Starts [items] at [initial]. Only the tapped track blocks: it is
  /// resolved first (when it is a YouTube track) and playback begins as
  /// soon as its source is ready. The remaining YouTube tracks resolve
  /// in the background and swap into the engine queue in place (see
  /// [_launchBackgroundResolution]), so tapping a song deep in a search
  /// result plays in ~one resolve instead of waiting for all of them.
  ///
  /// When the tapped YouTube track cannot be resolved, [failed] is set
  /// and [tracks] collapses to just that track — the caller can retry
  /// or surface cached/error UI.
  Future<void> start(
    List<Track> items,
    int initial, {
    int resumeMs = 0,
    bool paused = false,
    String? origin,
  }) async {
    final gate = partyGate;
    if (gate != null &&
        gate.interceptStart(
          items,
          initial,
          resumeMs: resumeMs,
          paused: paused,
        )) {
      return;
    }
    if (items.isEmpty) {
      _queueGeneration++;
      tracks = [];
      index = 0;
      queueOrigin = null;
      failed = false;
      resolving = false;
      resolvingId = null;
      _engineQueueLoaded = false;
      _preShuffleOrder = null;
      _resetTrackScopedState();
      _publish();
      _notify();
      return;
    }
    final generation = ++_queueGeneration;
    _engineQueueLoaded = false;
    final clampedInitial = initial.clamp(0, items.length - 1);
    final tapped = items[clampedInitial];
    failed = false;
    resolving = tapped.source == TrackSource.youtube;
    resolvingId = resolving ? tapped.id : null;
    _notify();

    // Tapped track only: one resolve (device tracks answer instantly).
    final tappedSource = await _sourceOrNull(tapped);
    if (!_queueGenerationCurrent(generation)) return;
    resolving = false;
    resolvingId = null;

    if (tapped.source == TrackSource.youtube && tappedSource == null) {
      tracks = [tapped];
      index = 0;
      queueOrigin = origin;
      failed = true;
      _engineQueueLoaded = false;
      _preShuffleOrder = null;
      _resetTrackScopedState();
      _publish();
      _notify();
      return;
    }

    tracks = List<Track>.of(items);
    index = clampedInitial;
    queueOrigin = origin;
    _preShuffleOrder = null;
    _shuffleOn = false;
    unawaited(prefs.setBool(kShufflePrefsKey, false));
    _listenTrackId = tapped.id;
    _playedMs = 0;
    _lastPosition = null;
    _resetTrackScopedState();

    // The tapped track plays its resolved source; everything else gets
    // its direct source for now and swaps in when resolved.
    final sources = [
      for (final item in items)
        item == tapped ? tappedSource! : _directSource(item),
    ];
    final resumePosition = Duration(milliseconds: resumeMs < 0 ? 0 : resumeMs);
    try {
      await _serializedQueueLoad(() async {
        if (!_queueGenerationCurrent(generation)) return;
        await engine.setQueue(
          sources,
          initialIndex: clampedInitial,
          initialPosition: resumePosition,
        );
      });
    } catch (_) {
      if (!_queueGenerationCurrent(generation)) return;
      failed = true;
      _publish();
      _notify();
      return;
    }
    if (!_queueGenerationCurrent(generation)) return;
    _engineQueueLoaded = true;
    // Play before applying sound: audible start must not wait on the
    // EQ/loudness platform round-trips (a few dozen ms of wrong EQ
    // beats a second of silence). Sound follows immediately after.
    if (!paused) await engine.play();
    if (!_queueGenerationCurrent(generation)) return;
    await _applySoundForCurrent(force: true);
    if (!_queueGenerationCurrent(generation)) return;
    _publish();
    _notify();
    _launchBackgroundResolution(tapped, generation);
    _schedulePersistSession();
    unawaited(_writeCursor());
  }

  @override
  Future<void> play() async {
    final gate = partyGate;
    if (gate != null && gate.interceptPlay()) return;
    final session = castSession;
    if (session != null) {
      await session.resume();
      _castPlaying = true;
      _publish();
      _notify();
      return;
    }
    final fadeMs = _playPauseFadeMs;
    final token = ++_playPauseRampToken;
    if (fadeMs > 0 && !_fading) {
      final target = _engineVolume;
      await engine.setVolume(0);
      await engine.play();
      _publish();
      _notify();
      await _rampVolume(0, target, fadeMs, token: token);
      return;
    }
    await engine.play();
    _publish();
    _notify();
  }

  @override
  Future<void> pause() async {
    final gate = partyGate;
    if (gate != null && gate.interceptPause()) return;
    final session = castSession;
    if (session != null) {
      await session.pause();
      _castPlaying = false;
      _publish();
      _notify();
      return;
    }
    await _flushListen();
    final fadeMs = _playPauseFadeMs;
    if (fadeMs > 0 && !_fading) {
      final token = ++_playPauseRampToken;
      final target = _targetVolumeFor(current);
      await _rampVolume(_engineVolume, 0, fadeMs, token: token);
      await engine.pause();
      // Restore the audible target while paused (inaudible) so the
      // next play starts from the right level; kept out of the ramp
      // token so a racing play() simply takes over.
      _engineVolume = target;
      await engine.setVolume(target);
    } else {
      await engine.pause();
    }
    unawaited(_writeCursor());
    _publish();
    _notify();
  }

  @override
  Future<void> stop() async {
    _playPauseRampToken++;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepDuration = null;
    _sleepTracksRemaining = null;
    _windDownTimer?.cancel();
    _windDownTimer = null;
    _sleepDeadline = null;
    await _restoreSleepWindDown();
    await _flushListen();
    await engine.pause();
    _publish();
    _notify();
  }

  @override
  Future<void> seek(Duration position) async {
    final gate = partyGate;
    if (gate != null && gate.interceptSeek(position)) return;
    final clamped = position < Duration.zero ? Duration.zero : position;
    final session = castSession;
    if (session != null) {
      try {
        await session.seek(clamped);
      } catch (_) {
        // Renderer may reject seeks while stopped; local seek below
        // keeps the cursor consistent for stop-cast handoff.
      }
      _publish();
      return;
    }
    await engine.seek(clamped);
    _publish();
    unawaited(_writeCursor());
  }

  /// Renderer position for relative seeks while casting (0 on error).
  Future<Duration> _castPosition() async {
    final session = castSession;
    if (session == null) return engine.position;
    try {
      return (await session.getPosition()).position;
    } catch (_) {
      return engine.position;
    }
  }

  @override
  Future<void> seekForward(bool begin) async {
    if (!begin) return;
    final base = castSession != null ? await _castPosition() : engine.position;
    await seek(base + const Duration(seconds: 10));
  }

  @override
  Future<void> seekBackward(bool begin) async {
    if (!begin) return;
    final base = castSession != null ? await _castPosition() : engine.position;
    final back = base - const Duration(seconds: 10);
    await seek(back < Duration.zero ? Duration.zero : back);
  }

  /// Plays [target] on the renderer (cast transport): local files
  /// via the session file server, streams via [castStreamResolver].
  /// Local engine stays paused; queue index/cursor follow along.
  Future<void> _castPlayAt(int target) async {
    final session = castSession;
    if (session == null || target < 0 || target >= tracks.length) return;
    final track = tracks[target];
    try {
      if (CastFileServer.localFileFor(track) != null) {
        await session.playLocalTrack(track);
      } else {
        final resolver = castStreamResolver;
        final url = resolver == null ? null : await resolver(track);
        if (url == null) {
          failed = true;
          _publish();
          _notify();
          return;
        }
        await session.playTrack(url, track);
      }
    } catch (_) {
      failed = true;
      _publish();
      _notify();
      return;
    }
    failed = false;
    index = target;
    _listenTrackId = track.id;
    _playedMs = 0;
    _lastPosition = null;
    _resetTrackScopedState();
    _castPlaying = true;
    _schedulePersistSession();
    unawaited(_writeCursor());
    _publish();
    _notify();
  }

  @override
  Future<void> skipToNext() async {
    final gate = partyGate;
    if (gate != null && gate.interceptSkip(offset: 1)) return;
    if (!_hasNext) return;
    _noteTasteSkip();
    final target = index >= tracks.length - 1 ? 0 : index + 1;
    if (castSession != null) {
      await _castPlayAt(target);
      return;
    }
    final wraps = target == 0 && index == tracks.length - 1;
    // _fadeSkipTo resolves the effective transition spec for this
    // pair and hard-cuts via [hardSkip] when the spec says so.
    await _fadeSkipTo(
      target,
      hardSkip: () async {
        if (wraps) {
          await engine.seekToIndex(0);
          await engine.play();
        } else {
          await engine.seekToNext();
        }
      },
    );
    _publish();
  }

  @override
  Future<void> skipToPrevious() async {
    final gate = partyGate;
    if (gate != null && gate.interceptSkip(offset: -1)) return;
    if (castSession != null) {
      if ((await _castPosition()) > const Duration(seconds: 3)) {
        await seek(Duration.zero);
        return;
      }
      if (!_hasPrevious) return;
      _noteTasteSkip();
      final target = index <= 0 ? tracks.length - 1 : index - 1;
      await _castPlayAt(target);
      return;
    }
    if (engine.position > const Duration(seconds: 3)) {
      await engine.seek(Duration.zero);
      return;
    }
    if (!_hasPrevious) return;
    _noteTasteSkip();
    final target = index <= 0 ? tracks.length - 1 : index - 1;
    final wraps = target == tracks.length - 1 && index == 0;
    await _fadeSkipTo(
      target,
      hardSkip: () async {
        if (wraps) {
          await engine.seekToIndex(target);
        } else {
          await engine.seekToPrevious();
        }
      },
    );
    _publish();
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    final gate = partyGate;
    if (gate != null && gate.interceptSkip(index: index)) return;
    if (index < 0 || index >= tracks.length || index == this.index) return;
    _noteTasteSkip();
    if (castSession != null) {
      await _castPlayAt(index);
      return;
    }
    await _fadeSkipTo(index, hardSkip: () => engine.seekToIndex(index));
    _publish();
  }

  // -- queue edits ------------------------------------------------------------------

  void _invalidateShuffleOrder() => _preShuffleOrder = null;

  Future<void> _insertTrackAt(Track track, int at) async {
    // Snapshot the index: the engine index event for the move below
    // can land before this await resumes, so the final assignment
    // must be absolute (idempotent), never a relative adjustment.
    final wasEmpty = tracks.isEmpty;
    final oldIndex = index;
    final pos = at.clamp(0, tracks.length);
    tracks.insert(pos, track);
    _invalidateShuffleOrder();
    if (_engineQueueLoaded) {
      final source = await _sourceForTrack(track);
      await engine.addToQueue(source);
      final last = tracks.length - 1;
      if (pos != last) await engine.moveInQueue(last, pos);
    }
    index = wasEmpty ? 0 : (pos <= oldIndex ? oldIndex + 1 : oldIndex);
    _schedulePersistSession();
    _publish();
    _notify();
  }

  Future<void> move(int from, int to) async {
    if (from < 0 || to < 0 || from >= tracks.length || to >= tracks.length) {
      return;
    }
    if (from == to) return;
    // Snapshot: see _insertTrackAt — the engine index event may land
    // mid-await and set [index] first; absolute assignment stays correct.
    final oldIndex = index;
    final track = tracks.removeAt(from);
    tracks.insert(to, track);
    if (_engineQueueLoaded) await engine.moveInQueue(from, to);
    index = oldIndex == from
        ? to
        : (from < oldIndex && oldIndex <= to)
        ? oldIndex - 1
        : (to <= oldIndex && oldIndex < from)
        ? oldIndex + 1
        : oldIndex;
    _invalidateShuffleOrder();
    _schedulePersistSession();
    _publish();
    _notify();
  }

  Future<void> remove(int i) async {
    if (i < 0 || i >= tracks.length) return;
    final oldIndex = index;
    final wasCurrent = i == oldIndex;
    if (wasCurrent) await _flushListen();
    tracks.removeAt(i);
    if (_engineQueueLoaded) {
      try {
        await engine.removeFromQueueAt(i);
      } catch (_) {
        // The engine queue may reject removing its last item; the
        // conductor list stays authoritative.
      }
    }
    // Absolute assignment from the snapshot (see _insertTrackAt).
    if (tracks.isEmpty) {
      index = 0;
    } else if (i < oldIndex) {
      index = oldIndex - 1;
    } else if (wasCurrent && oldIndex >= tracks.length) {
      index = tracks.length - 1;
    } else {
      index = oldIndex;
    }
    if (wasCurrent) {
      pointA = null;
      pointB = null;
      _listenTrackId = current?.id;
      _playedMs = 0;
      _lastPosition = null;
    }
    _invalidateShuffleOrder();
    _schedulePersistSession();
    _publish();
    _notify();
  }

  Future<void> enqueueNext(Track track) => _insertTrackAt(track, index + 1);

  Future<void> enqueueLast(Track track) async {
    tracks.add(track);
    _invalidateShuffleOrder();
    if (_engineQueueLoaded) {
      await engine.addToQueue(await _sourceForTrack(track));
    }
    _schedulePersistSession();
    _publish();
    _notify();
  }

  Future<void> removePlayed() async {
    if (index <= 0) return;
    final count = index;
    tracks.removeRange(0, count);
    index = 0;
    if (_engineQueueLoaded) {
      for (var n = 0; n < count; n++) {
        await engine.removeFromQueueAt(0);
      }
    }
    _invalidateShuffleOrder();
    _schedulePersistSession();
    _publish();
    _notify();
  }

  Future<void> removeUpcoming() async {
    if (index >= tracks.length - 1) return;
    final firstUpcoming = index + 1;
    final count = tracks.length - firstUpcoming;
    tracks.removeRange(firstUpcoming, tracks.length);
    if (_engineQueueLoaded) {
      // Each removal shifts the tail left, so removing at the same
      // index [count] times drains the upcoming tail.
      for (var n = 0; n < count; n++) {
        try {
          await engine.removeFromQueueAt(firstUpcoming);
        } catch (_) {
          break;
        }
      }
    }
    _invalidateShuffleOrder();
    _schedulePersistSession();
    _publish();
    _notify();
  }

  /// Shuffles the upcoming tracks (after [index]) in place, keeping
  /// history + current pinned. Restart-based: position and play
  /// state are preserved across the engine reload.
  Future<void> shuffleQueue() async {
    if (tracks.length <= 2 || index >= tracks.length - 1) {
      _notify();
      return;
    }
    final position = engine.position;
    final wasPlaying = engine.playing;
    final upcoming = tracks.sublist(index + 1)..shuffle(_random);
    tracks = [...tracks.sublist(0, index + 1), ...upcoming];
    _invalidateShuffleOrder();
    if (_engineQueueLoaded) {
      await _restartQueue(position: position, paused: !wasPlaying);
    } else {
      _publish();
      _notify();
    }
    _schedulePersistSession();
  }

  bool get shuffleOn => _shuffleOn;

  /// Queue-level shuffle toggle. ON saves the prior id order and
  /// physically shuffles everything except the current track (pinned
  /// at [index]). OFF restores the saved order (tracks added since
  /// are appended, removed ones dropped) and lands back on the track
  /// that was current. Never touches `engine.shuffle`.
  Future<void> shuffle() async {
    if (tracks.isEmpty) {
      _shuffleOn = !_shuffleOn;
      unawaited(prefs.setBool(kShufflePrefsKey, _shuffleOn));
      _publish();
      _notify();
      return;
    }
    final position = engine.position;
    final wasPlaying = engine.playing;
    if (!_shuffleOn) {
      _preShuffleOrder = [for (final t in tracks) t.id];
      final currentTrack = tracks[index];
      final rest = [
        for (var i = 0; i < tracks.length; i++)
          if (i != index) tracks[i],
      ]..shuffle(_random);
      tracks = [...rest.take(index), currentTrack, ...rest.skip(index)];
      _shuffleOn = true;
    } else {
      _shuffleOn = false;
      final saved = _preShuffleOrder;
      _preShuffleOrder = null;
      if (saved != null) {
        final currentId = current?.id;
        final byId = <String, Track>{};
        for (final t in tracks) {
          byId.putIfAbsent(t.id, () => t);
        }
        final restored = <Track>[];
        final used = <String>{};
        for (final id in saved) {
          final track = byId[id];
          if (track != null && used.add(id)) restored.add(track);
        }
        for (final track in tracks) {
          if (used.add(track.id)) restored.add(track);
        }
        tracks = restored;
        final relocated = currentId == null
            ? -1
            : tracks.indexWhere((t) => t.id == currentId);
        if (relocated >= 0) index = relocated;
      }
    }
    unawaited(prefs.setBool(kShufflePrefsKey, _shuffleOn));
    if (_engineQueueLoaded) {
      await _restartQueue(position: position, paused: !wasPlaying);
    }
    _publish();
    _notify();
    _schedulePersistSession();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    if (shuffleMode == AudioServiceShuffleMode.all && !_shuffleOn) {
      await shuffle();
    } else if (shuffleMode == AudioServiceShuffleMode.none && _shuffleOn) {
      await shuffle();
    }
  }

  /// 0 = off, 1 = all, 2 = one.
  int get loopModeIndex => _loopModeIndex;

  Future<void> cycleRepeat() async {
    final next = (_loopModeIndex + 1) % 3;
    final gate = partyGate;
    if (gate != null && gate.interceptRepeat(next)) return;
    _loopModeIndex = next;
    unawaited(prefs.setInt(kLoopModePrefsKey, _loopModeIndex));
    _publish();
    _notify();
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final target = switch (repeatMode) {
      AudioServiceRepeatMode.none => 0,
      AudioServiceRepeatMode.all => 1,
      AudioServiceRepeatMode.one => 2,
      AudioServiceRepeatMode.group => _loopModeIndex,
    };
    final gate = partyGate;
    if (gate != null && gate.interceptRepeat(target)) return;
    if (target != _loopModeIndex) {
      _loopModeIndex = target;
      unawaited(prefs.setInt(kLoopModePrefsKey, _loopModeIndex));
      _publish();
      _notify();
    }
  }

  // -- session persistence --------------------------------------------------------

  void _schedulePersistSession() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(flushPersist());
    });
  }

  /// Persists the session queue + cursor immediately (cancels any
  /// pending debounced write). Safe to call on pause/dispose.
  Future<void> flushPersist() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    await playlists.replaceEntries(kSessionList, tracks);
    await _writeCursor();
  }

  Future<void> _writeCursor() async {
    final track = current;
    if (track == null) {
      await prefs.remove(kCursorKey);
      return;
    }
    final ms = engine.position.inMilliseconds;
    _lastCursorMs = ms;
    await prefs.setString(kCursorKey, encodeCursor(track.id, ms));
  }

  /// Reloads the persisted session queue + cursor, paused.
  ///
  /// Resume gate (audiobook-aware): live tracks never resume; otherwise
  /// [resumePositionMs] applies the old `0 < saved < duration` gate plus
  /// near-end resets (music: last 30 s or >98%; audiobook-like: >99%),
  /// with [isLikelyAudiobook] scored against the restored queue.
  Future<void> restore() async {
    final entries = await playlists.entries(kSessionList);
    if (entries.isEmpty) return;
    final cursor = decodeCursor(prefs.getString(kCursorKey));
    var initial = 0;
    if (cursor != null) {
      final found = entries.indexWhere((t) => t.id == cursor.id);
      if (found >= 0) initial = found;
    }
    final target = entries[initial];
    final resumeMs = target.isLive
        ? 0
        : resumePositionMs(
            savedMs: cursor?.ms ?? 0,
            durationMs: target.ms,
            audiobookLike: isLikelyAudiobook(target, albumSiblings: entries),
          );
    await start(entries, initial, resumeMs: resumeMs, paused: true);
  }

  // -- named queues -----------------------------------------------------------------

  Future<List<String>> namedQueues() => _queueStore.names();

  Future<void> saveQueueAs(String name) => _queueStore.save(
    name,
    tracks,
    index: index,
    positionMs: engine.position.inMilliseconds,
  );

  /// Loads named queue [name] and starts playing at its saved cursor.
  /// Returns false when the queue is missing/empty.
  Future<bool> loadQueue(String name) async {
    final loaded = await _queueStore.load(name);
    if (loaded == null) return false;
    await start(
      loaded.tracks,
      loaded.index,
      resumeMs: loaded.positionMs,
      origin: name,
    );
    return true;
  }

  Future<void> deleteQueue(String name) => _queueStore.delete(name);

  // -- sound ------------------------------------------------------------------------

  SoundSettings get globalSound => _soundStore.globalOrDefault;
  bool get hasGlobalSound => _soundStore.hasGlobal;

  bool _soundOwnedFor(Track? track) =>
      _soundStore.hasGlobal ||
      (track != null && _soundStore.itemFor(track.id) != null);

  /// Whether [track] has persisted sound settings of its own/global.
  bool soundOwnedFor(Track? track) => _soundOwnedFor(track);

  SoundSettings effectiveSoundFor(Track? track) {
    final global = _soundStore.global;
    final overrides = track == null ? null : _soundStore.itemFor(track.id);
    if (global == null && overrides == null) return const SoundSettings();
    return resolveSound(global ?? const SoundSettings(), overrides);
  }

  Future<void> setGlobalSound(SoundSettings settings) async {
    await _soundStore.saveGlobal(settings);
    await refreshSoundForCurrent();
    _notify();
  }

  Future<void> setItemSound(String trackId, SoundOverrides overrides) async {
    await _soundStore.saveItem(trackId, overrides);
    if (current?.id == trackId) await refreshSoundForCurrent();
    _notify();
  }

  Future<void> clearItemSound(String trackId) async {
    await _soundStore.clearItem(trackId);
    if (current?.id == trackId) await refreshSoundForCurrent();
    _notify();
  }

  SoundOverrides? itemSoundFor(String trackId) => _soundStore.itemFor(trackId);

  /// Built-in presets not shadowed by a user preset, then user presets.
  List<SoundPreset> get presets {
    final user = _soundStore.presets;
    final userNames = {for (final p in user) p.name};
    return [
      for (final p in kBuiltinSoundPresets)
        if (!userNames.contains(p.name)) p,
      ...user,
    ];
  }

  Future<void> savePreset(String name, SoundSettings settings) =>
      _soundStore.savePreset(SoundPreset(name: name, settings: settings));

  Future<void> deletePreset(String name) => _soundStore.deletePreset(name);

  /// Applies preset [name] (user presets shadow built-ins). With
  /// [perItem] the preset becomes an override on the current track;
  /// otherwise it replaces the global. Unknown names are a no-op.
  Future<void> applySoundPreset(String name, {bool perItem = false}) async {
    final preset = _soundStore.presetFor(name) ?? builtinSoundPreset(name);
    if (preset == null) return;
    if (perItem) {
      final track = current;
      if (track == null) return;
      await setItemSound(
        track.id,
        SoundOverrides.fromSettings(preset.settings),
      );
    } else {
      await setGlobalSound(preset.settings);
    }
  }

  Future<void> refreshSoundForCurrent() => _applySoundForCurrent(force: true);

  EqualizerHandle get equalizer => engine.equalizer;

  /// ReplayGain amplitude factor for [track] (1.0 when unknown, the
  /// track is null, or the `replayGainEnabled` pref is off).
  double gainFor(Track? track) {
    if (track == null) return 1.0;
    if (!(prefs.getBool(kReplayGainEnabledKey) ?? true)) return 1.0;
    return replayGainFactorForDb(track.replayGainDb);
  }

  double _targetVolumeFor(Track? track) {
    if (track == null) return 1.0;
    final gain = gainFor(track);
    // Sleep wind-down multiplies the effective volume only while active;
    // inactive playback keeps the exact legacy/owned values above.
    final windDownGain = _sleepWindDownActive ? _sleepWindDownGain : 1.0;
    if (!_soundOwnedFor(track)) {
      // Legacy raw gain (unclamped when not winding down).
      return _sleepWindDownActive
          ? (gain * windDownGain).clamp(0.0, 1.0).toDouble()
          : gain;
    }
    final effective = effectiveSoundFor(track);
    // Parametric preamp is headroom (usually negative): applied as a
    // plain volume factor on top of ReplayGain + user volume.
    final preamp = preampGainFactor(effective.preampDb);
    return (gain * effective.volume * preamp * windDownGain)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  Future<void> _applySoundForCurrent({bool force = false}) async {
    final track = current;
    if (track == null) return;
    if (_fading && !force) {
      _pendingSound = true;
      return;
    }
    final owned = _soundOwnedFor(track);
    final effective = effectiveSoundFor(track);
    final volume = _targetVolumeFor(track); // already wind-down factored
    _engineVolume = volume;
    // Base speed is the owned sound speed (legacy tracks: 1.0); the
    // sleep wind-down tempo factor multiplies it only while active.
    final baseSpeed = owned ? effective.speed : 1.0;
    _currentSpeed =
        baseSpeed * (_sleepWindDownActive ? _sleepWindDownTempo : 1.0);
    await engine.setVolume(volume);
    if (!owned) {
      // Legacy path: ReplayGain volume only — except while winding
      // down, where the tempo factor must still reach the engine.
      if (_sleepWindDownActive) await engine.setSpeed(_currentSpeed);
      return;
    }
    await engine.setSpeed(_currentSpeed);
    await engine.setPitch(effective.pitch);
    await engine.setSkipSilence(effective.skipSilence);
    try {
      await engine.loudness.setEnabled(effective.loudnessEnabled);
      if (effective.loudnessEnabled) {
        await engine.loudness.setTargetGainDb(effective.loudnessGainDb);
      }
    } catch (_) {
      // Loudness may be unavailable until the platform activates the
      // player; failing loud here would break every track change.
    }
    try {
      await engine.equalizer.setEnabled(effective.eqEnabled);
      if (effective.eqEnabled && effective.eqGains.isNotEmpty) {
        await _applyEqGains(effective, engine.equalizer.bands);
      }
    } catch (_) {
      // Same platform-readiness caveat as loudness above.
    }
  }

  Future<void> _applyEqGains(
    SoundSettings effective,
    List<BandHandle> bands,
  ) async {
    for (var i = 0; i < bands.length && i < effective.eqGains.length; i++) {
      var gain = clampEqGainDb(effective.eqGains[i]);
      final band = bands[i];
      if (band.maxDb > band.minDb) {
        gain = gain.clamp(band.minDb, band.maxDb).toDouble();
      }
      await band.setGain(gain);
    }
  }

  void _onEqBands(List<BandHandle> bands) {
    _lastEqBands = bands;
    final track = current;
    if (track == null || !_soundOwnedFor(track)) return;
    final effective = effectiveSoundFor(track);
    if (!effective.eqEnabled || effective.eqGains.isEmpty) return;
    unawaited(_applyEqGains(effective, bands));
  }

  // -- crossfade ---------------------------------------------------------------------

  /// Resolved transition rule per `origin|fromId→toId` pair (null =
  /// no rule row matched). The *rule* is cached, not the spec, so
  /// changing the `crossfadeSeconds` pref re-bases inherited
  /// durations at once. The queue origin ([queueOrigin]) is part of
  /// the key, so a playlist-scoped rule is never served for a
  /// global (null-origin) queue or vice versa; with a null origin
  /// the repository chain collapses to the global pair rule, then
  /// the global default row.
  final Map<String, TransitionRule?> _transitionRuleCache = {};
  final Map<String, Future<TransitionRule?>> _transitionInFlight = {};

  int get crossfadeSeconds => _crossfadeSeconds;

  Future<void> setCrossfadeSeconds(int seconds) async {
    _crossfadeSeconds = seconds.clamp(0, 30);
    await prefs.setInt(kCrossfadeSecondsKey, _crossfadeSeconds);
    _notify();
  }

  /// Play/pause fade length in ms (0 = instant, legacy behavior).
  int get playPauseFadeMs => _playPauseFadeMs;

  Future<void> setPlayPauseFadeMs(int ms) async {
    _playPauseFadeMs = clampPlayPauseFadeMs(ms);
    await prefs.setInt(kPlayPauseFadeMsKey, _playPauseFadeMs);
    _notify();
  }

  /// Drops cached transition rules. Call after editing rules in the
  /// DB so the next skip re-resolves against the repository.
  void invalidateTransitionCache() => _transitionRuleCache.clear();

  /// The effective [TransitionSpec] for a [from] → [to] advance:
  /// the stored rule (pair, then global default via the repository)
  /// resolved over the smart/base fade for the pair's tempos.
  Future<TransitionSpec> transitionSpecFor(Track from, Track to) =>
      _resolveSpecForPair(from, to);

  int _baseFadeMsFor(Track? from, Track? to) => smartFadeMs(
    fadeSeconds: _crossfadeSeconds,
    bpmA: from?.bpm ?? 0,
    bpmB: to?.bpm ?? 0,
  );

  Future<TransitionSpec> _resolveSpecForPair(Track? from, Track? to) async {
    final baseMs = _baseFadeMsFor(from, to);
    if (from == null || to == null) {
      return resolveTransition(baseDurationMs: baseMs);
    }
    final rule = await _transitionRuleFor(from.id, to.id);
    return resolveTransition(pairRule: rule, baseDurationMs: baseMs);
  }

  String _transitionCacheKey(String? origin, String fromId, String toId) =>
      '$origin|$fromId→$toId';

  Future<TransitionRule?> _transitionRuleFor(String fromId, String toId) async {
    // Captured once: the cache key and the repository lookup must
    // agree even if a new queue (with a new origin) starts while
    // the load below is in flight.
    final origin = queueOrigin;
    final key = _transitionCacheKey(origin, fromId, toId);
    if (_transitionRuleCache.containsKey(key)) {
      return _transitionRuleCache[key];
    }
    final pending = _transitionInFlight[key];
    if (pending != null) return pending;
    final future = _loadTransitionRule(key, origin, fromId, toId);
    _transitionInFlight[key] = future;
    try {
      return await future;
    } finally {
      _transitionInFlight.remove(key);
    }
  }

  Future<TransitionRule?> _loadTransitionRule(
    String key,
    String? origin,
    String fromId,
    String toId,
  ) async {
    TransitionRule? rule;
    final repo = transitions;
    if (repo != null) {
      try {
        final stored = await repo.resolve(
          playlist: origin,
          fromId: fromId,
          toId: toId,
        );
        if (stored != null) {
          rule = TransitionRule.fromStored(
            playlist: stored.playlist,
            fromId: stored.fromId,
            toId: stored.toId,
            mode: stored.mode,
            durationMs: stored.durationMs,
            curveIn: stored.curveIn,
            curveOut: stored.curveOut,
          );
        }
      } catch (_) {
        // A DB hiccup must not break playback: no rule resolves to
        // the legacy smart fade (cached so we don't hammer the DB).
        rule = null;
      }
    }
    _transitionRuleCache[key] = rule;
    return rule;
  }

  Future<void> _rampVolume(
    double from,
    double to,
    int ms, {
    TransitionCurve curve = TransitionCurve.linear,
    int? token,
  }) async {
    if (ms <= 0) {
      _engineVolume = to;
      await engine.setVolume(to);
      return;
    }
    const stepMs = 50;
    final steps = ((ms + stepMs - 1) ~/ stepMs).clamp(1, 200);
    for (var i = 1; i <= steps; i++) {
      // A newer play/pause supersedes this ramp (play-pause fades).
      if (token != null && token != _playPauseRampToken) return;
      final value = from + (to - from) * curveValue(curve, i / steps);
      _engineVolume = value;
      await engine.setVolume(value);
      await Future<void>.delayed(const Duration(milliseconds: stepMs));
    }
  }

  /// Fades to [target] per the pair's resolved [TransitionSpec]:
  /// a hard spec (mode none / zero length) cuts via [hardSkip]
  /// (defaults to `engine.seekToIndex(target)`); any other spec
  /// fades out over half its length with `curveOut`, seeks, then
  /// fades in over the other half with `curveIn`. Overlap specs
  /// perform as fadeInOut (single engine, see transitions.dart).
  ///
  /// Owned sound applies are deferred while [_fading] runs and
  /// flushed here after the fade-in (or the hard cut) completes.
  Future<void> _fadeSkipTo(
    int target, {
    Future<void> Function()? hardSkip,
  }) async {
    if (_fading || target < 0 || target >= tracks.length || target == index) {
      return;
    }
    _fading = true;
    _pendingSound = true;
    final spec = await _resolveSpecForPair(current, tracks[target]);
    _crossfadeFiredForIndex = target;
    if (spec.isHardCut) {
      try {
        if (hardSkip != null) {
          await hardSkip();
        } else {
          await engine.seekToIndex(target);
        }
      } catch (_) {
        _fading = false;
        _pendingSound = false;
        _publish();
        return;
      }
      // Let the engine index event land before flushing sound.
      await Future<void>.delayed(Duration.zero);
      _fading = false;
      if (_pendingSound) {
        _pendingSound = false;
        await _applySoundForCurrent(force: true);
      }
      _publish();
      _notify();
      return;
    }
    final halfMs = (spec.durationMs ~/ 2).clamp(0, 15000);
    await _rampVolume(_engineVolume, 0, halfMs, curve: spec.curveOut);
    try {
      await engine.seekToIndex(target);
    } catch (_) {
      _fading = false;
      _pendingSound = false;
      _publish();
      return;
    }
    // Let the engine index event land before computing the new volume.
    await Future<void>.delayed(Duration.zero);
    await _rampVolume(
      0,
      _targetVolumeFor(current),
      halfMs,
      curve: spec.curveIn,
    );
    _fading = false;
    if (_pendingSound) {
      _pendingSound = false;
      await _applySoundForCurrent(force: true);
    }
    _publish();
    _notify();
  }

  void _maybeAutoCrossfade(Duration position) {
    if (_fading ||
        _loopModeIndex == 2 ||
        !_hasNext ||
        index >= tracks.length - 1) {
      return;
    }
    if (_crossfadeFiredForIndex == index) return;
    final duration = _effectiveDuration();
    if (duration == null || duration <= Duration.zero) return;
    final remainingMs = duration.inMilliseconds - position.inMilliseconds;
    if (remainingMs <= 0) return;
    final from = tracks[index];
    final to = tracks[index + 1];
    final baseMs = _baseFadeMsFor(from, to);
    final key = _transitionCacheKey(queueOrigin, from.id, to.id);
    if (!_transitionRuleCache.containsKey(key)) {
      // First tick for this pair: start the (async) rule load now.
      // Until it lands, the legacy base window still triggers the
      // skip, and _fadeSkipTo re-resolves before ramping — a `none`
      // rule still hard-cuts instead of fading.
      unawaited(_transitionRuleFor(from.id, to.id));
      if (baseMs > 0 && remainingMs <= baseMs) {
        _crossfadeFiredForIndex = index;
        unawaited(_fadeSkipTo(index + 1));
      }
      return;
    }
    final spec = resolveTransition(
      pairRule: _transitionRuleCache[key],
      baseDurationMs: baseMs,
    );
    if (!spec.isHardCut && remainingMs <= spec.durationMs) {
      _crossfadeFiredForIndex = index;
      unawaited(_fadeSkipTo(index + 1));
    }
  }

  Duration? _effectiveDuration() {
    final fromEngine = engine.duration;
    if (fromEngine != null && fromEngine > Duration.zero) return fromEngine;
    final track = current;
    if (track != null && track.ms > 0) {
      return Duration(milliseconds: track.ms);
    }
    return null;
  }

  // -- bookmark / A-B loop / sleep ---------------------------------------------------

  Future<void> bookmark() async {
    final track = current;
    if (track == null) return;
    await bookmarks.add(track.id, engine.position.inMilliseconds);
  }

  /// Cycles A–B loop points: unset → set A at the playhead → set B →
  /// clear both. Enforcement (seek back to A at B) lives in the
  /// position handler. [toggleLoopPoint] is an alias.
  Future<void> loopPoints() async {
    if (pointA == null) {
      pointA = engine.position;
      pointB = null;
    } else if (pointB == null) {
      pointB = engine.position;
    } else {
      pointA = null;
      pointB = null;
    }
    _publish();
    _notify();
  }

  Future<void> toggleLoopPoint() => loopPoints();

  void clearLoopPoints() {
    pointA = null;
    pointB = null;
    _notify();
  }

  // -- context modes ----------------------------------------------------------

  /// Selected context mode, persisted under `context.mode`
  /// (default [ContextMode.none] when unset/unknown).
  ContextMode get contextMode => readContextModePref(prefs.getString);

  /// Persists [mode] and reconciles the sleep wind-down: switching
  /// away from sleep ends any active wind-down (base gain/tempo are
  /// restored); switching to sleep with a timed sleep already armed
  /// starts ticking immediately. Driving has no engine-side effect —
  /// the UI reads the `driving` profile preset instead.
  Future<void> setContextMode(ContextMode mode) async {
    await writeContextModePref(mode, prefs.setString);
    if (mode != ContextMode.sleep) {
      _windDownTimer?.cancel();
      _windDownTimer = null;
      await _restoreSleepWindDown();
    } else if (_sleepDeadline != null) {
      _startSleepWindDownTicker();
      await _applySleepWindDownTick();
    }
    _notify();
  }

  /// v1 workout target BPM: the built-in cadence preset (jog) while
  /// the workout mode is selected, otherwise null. Engine-side
  /// cadence matching arrives with the workout planner/sensor wave.
  int? get workoutTargetBpm => workoutTargetBpmFor(contextMode);

  void _resetSleepWindDownFactors() {
    _sleepWindDownActive = false;
    _sleepWindDownGain = 1.0;
    _sleepWindDownTempo = 1.0;
  }

  void _startSleepWindDownTicker() {
    _windDownTimer?.cancel();
    _windDownTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_applySleepWindDownTick());
    });
  }

  /// One wind-down step: recomputes factors from the sleep deadline
  /// and pushes them through the volume/speed path. Outside the
  /// wind-down window (or when the mode/deadline no longer applies)
  /// any active ducking is restored instead.
  Future<void> _applySleepWindDownTick() async {
    final deadline = _sleepDeadline;
    if (deadline == null || contextMode != ContextMode.sleep) {
      _windDownTimer?.cancel();
      _windDownTimer = null;
      await _restoreSleepWindDown();
      return;
    }
    final remainingMs = deadline.difference(DateTime.now()).inMilliseconds;
    if (remainingMs > _sleepWindDownWindowMs) {
      await _restoreSleepWindDown();
      return;
    }
    final factors = windDownFactors(
      remainingMs: remainingMs,
      windowMs: _sleepWindDownWindowMs,
    );
    _sleepWindDownActive = true;
    _sleepWindDownGain = factors.gain;
    _sleepWindDownTempo = factors.tempo;
    final track = current;
    // Mid-crossfade the fade owns the volume; its end reapplies sound
    // through `_targetVolumeFor`, which already includes the factors.
    if (track == null || _fading) return;
    final baseSpeed = _soundOwnedFor(track)
        ? effectiveSoundFor(track).speed
        : 1.0;
    _engineVolume = _targetVolumeFor(track);
    _currentSpeed = baseSpeed * factors.tempo;
    await engine.setVolume(_engineVolume);
    await engine.setSpeed(_currentSpeed);
    _publish();
  }

  /// Clears wind-down factors and restores the base volume/speed on
  /// the engine. A no-op (no engine calls) when not winding down, so
  /// ordinary sleep cancel/fire keeps its exact prior behaviour. The
  /// explicit `setSpeed` matters for legacy tracks, whose normal
  /// apply path never touches speed.
  Future<void> _restoreSleepWindDown() async {
    if (!_sleepWindDownActive) {
      _resetSleepWindDownFactors();
      return;
    }
    _resetSleepWindDownFactors();
    final track = current;
    if (track == null || _fading) return;
    final baseSpeed = _soundOwnedFor(track)
        ? effectiveSoundFor(track).speed
        : 1.0;
    _engineVolume = _targetVolumeFor(track);
    _currentSpeed = baseSpeed;
    await engine.setVolume(_engineVolume);
    await engine.setSpeed(baseSpeed);
    _publish();
  }

  /// Sleep timer: pauses playback after [duration] (null cancels).
  /// While [contextMode] is [ContextMode.sleep], the last
  /// [windDownWindowMs] before the deadline additionally wind down
  /// gain/tempo (see `_applySleepWindDownTick`); cancelled/fired
  /// sleeps restore the base gain/tempo. Also see [sleepAfterTracks]
  /// (track-count sleep has no deadline, so it never winds down).
  Future<void> sleep(
    Duration? duration, {
    int windDownWindowMs = kDefaultWindDownWindowMs,
  }) async {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepDuration = null;
    _windDownTimer?.cancel();
    _windDownTimer = null;
    _sleepDeadline = null;
    _sleepWindDownWindowMs = windDownWindowMs < 0 ? 0 : windDownWindowMs;
    if (duration == null || duration <= Duration.zero) {
      await _restoreSleepWindDown();
      _notify();
      return;
    }
    _sleepDuration = duration;
    _sleepDeadline = DateTime.now().add(duration);
    _sleepTimer = Timer(duration, () {
      unawaited(_sleepFire());
    });
    if (contextMode == ContextMode.sleep) {
      _startSleepWindDownTicker();
      await _applySleepWindDownTick();
    } else {
      // Not sleep mode: no wind-down, but clear any factors a
      // previously armed sleep left on the engine.
      await _restoreSleepWindDown();
    }
    _notify();
  }

  /// Pauses after [n] further track changes (<= 0 pauses now-ish via
  /// the next track change; pass through [sleep] for timed sleep).
  Future<void> sleepAfterTracks(int n) async {
    _sleepTracksRemaining = n > 0 ? n : 0;
    _notify();
  }

  Future<void> _sleepFire() async {
    _sleepTimer = null;
    _sleepDuration = null;
    _windDownTimer?.cancel();
    _windDownTimer = null;
    _sleepDeadline = null;
    await _restoreSleepWindDown();
    await pause();
  }

  // -- engine event handlers ------------------------------------------------------------

  void _resetTrackScopedState() {
    pointA = null;
    pointB = null;
    _segments = const [];
    _skippedUuids.clear();
    _crossfadeFiredForIndex = null;
    _loopOneGuard = false;
    final track = current;
    _segmentsForId = track?.id;
    final sponsorBlockOn = prefs.getBool('sponsorblock') ?? true;
    if (sponsorBlockOn &&
        track != null &&
        track.source == TrackSource.youtube) {
      final videoId = youtubeVideoIdFor(track);
      if (videoId.isNotEmpty) unawaited(_loadSegments(track.id, videoId));
    }
  }

  Future<void> _loadSegments(String trackId, String videoId) async {
    try {
      final segments = await youtube.fetchSegments(videoId);
      if (_segmentsForId == trackId) _segments = segments;
    } catch (_) {
      // SponsorBlock is best-effort; fetchSegments already swallows
      // transport errors, this guards fakes/mocks.
    }
  }

  ({String? id, int ms}) _takeListenSegment() {
    final taken = (id: _listenTrackId, ms: _playedMs);
    _playedMs = 0;
    _lastPosition = null;
    return taken;
  }

  /// Persisted taste-skip counts for the Home taste shelf.
  Map<String, int> tasteSkips() =>
      decodeTasteSkips(prefs.getString(kTasteSkipsPrefsKey));

  /// Records an early manual skip of the current track for the taste
  /// learner: played at least [_kTasteSkipMinMs] but less than
  /// [kTasteSkipEarlyMs] (or the first quarter of a short track).
  /// Natural track-end advances and SponsorBlock segment skips never
  /// reach here — only the manual skip entry points call this.
  void _noteTasteSkip() {
    final id = _listenTrackId;
    if (id == null || id.isEmpty) return;
    final durationMs = _effectiveDuration()?.inMilliseconds ?? 0;
    final earlyMs = durationMs > 0
        ? min(kTasteSkipEarlyMs, durationMs ~/ 4)
        : kTasteSkipEarlyMs;
    if (_playedMs < _kTasteSkipMinMs || _playedMs >= earlyMs) return;
    final next = bumpTasteSkip(tasteSkips(), id);
    unawaited(prefs.setString(kTasteSkipsPrefsKey, jsonEncode(next)));
  }

  Future<void> _flushListen() async {
    final taken = _takeListenSegment();
    final id = taken.id;
    if (id == null || taken.ms < 3000) return;
    try {
      await listens.record(id, seconds: taken.ms ~/ 1000);
    } catch (_) {
      // Listen tracking must never break playback.
    }
    try {
      final at = tracks.indexWhere((track) => track.id == id);
      final t = at >= 0 ? tracks[at] : await tracksRepo.byId(id);
      if (t != null) {
        unawaited(
          scrobbler.maybeEnqueue(
            t,
            taken.ms ~/ 1000,
            DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    } catch (_) {
      // Scrobbling must never break playback.
    }
  }

  void _onEngineIndex(int newIndex) {
    if (newIndex < 0 || newIndex >= tracks.length) return;
    final changed = newIndex != index;
    index = newIndex;
    if (changed) {
      unawaited(_flushListen());
      _listenTrackId = current?.id;
      _playedMs = 0;
      _lastPosition = null;
      _resetTrackScopedState();
      if (_sleepTracksRemaining != null) {
        _sleepTracksRemaining = _sleepTracksRemaining! - 1;
        if (_sleepTracksRemaining! <= 0) {
          _sleepTracksRemaining = null;
          unawaited(_sleepFire());
        }
      }
      unawaited(_applySoundForCurrent());
      if (_videoEnabled) unawaited(_applyVideoSource());
      _schedulePersistSession();
      unawaited(_writeCursor());
    }
    _publish();
    _notify();
  }

  void _onProcessing(Processing state) {
    _processing = state;
    if (state == Processing.completed) unawaited(_onCompleted());
    _publish();
  }

  Future<void> _onCompleted() async {
    await _flushListen();
    if (tracks.isEmpty) return;
    if (_loopModeIndex == 2) {
      await engine.seek(Duration.zero);
      await engine.play();
    } else if (_loopModeIndex == 1 &&
        tracks.length > 1 &&
        index == tracks.length - 1) {
      await engine.seekToIndex(0);
      await engine.play();
    }
  }

  void _onPosition(Duration position) {
    final track = current;
    if (track == null) return;

    // Listen accumulation (only forward, small deltas count).
    if (engine.playing && _lastPosition != null) {
      final deltaMs = position.inMilliseconds - _lastPosition!.inMilliseconds;
      if (deltaMs >= 0 && deltaMs < 2000) _playedMs += deltaMs;
    }
    _lastPosition = position;
    final positionMs = position.inMilliseconds;

    // A–B loop enforcement.
    final a = pointA;
    final b = pointB;
    if (a != null && b != null && b > a && position >= b) {
      unawaited(engine.seek(a));
      return;
    }

    // SponsorBlock skip (once per segment uuid per track).
    for (final segment in _segments) {
      if (_skippedUuids.contains(segment.uuid)) continue;
      if (positionMs >= segment.start && positionMs < segment.end) {
        _skippedUuids.add(segment.uuid);
        unawaited(engine.seek(Duration(milliseconds: segment.end)));
        break;
      }
    }

    // Repeat-one near the end (position-based; the completed-state
    // handler is the backstop).
    if (_loopModeIndex == 2) {
      final duration = _effectiveDuration();
      if (duration != null && duration > Duration.zero) {
        final remainingMs = duration.inMilliseconds - positionMs;
        if (!_loopOneGuard && remainingMs <= 250 && remainingMs >= 0) {
          _loopOneGuard = true;
          unawaited(engine.seek(Duration.zero));
        } else if (remainingMs > 1000) {
          _loopOneGuard = false;
        }
      }
    }

    // Cursor checkpoint every 5 s.
    if (positionMs - _lastCursorMs >= 5000) {
      _lastCursorMs = positionMs;
      unawaited(_writeCursor());
    }

    _maybeAutoCrossfade(position);
  }

  // -- media publishing ------------------------------------------------------------------

  MediaItem _mediaItemFor(Track track) => mediaItemFromTrack(track);

  AudioProcessingState _mapProcessing() {
    if (failed) return AudioProcessingState.error;
    return switch (_processing) {
      Processing.idle => AudioProcessingState.idle,
      Processing.loading => AudioProcessingState.loading,
      Processing.buffering => AudioProcessingState.buffering,
      Processing.ready => AudioProcessingState.ready,
      Processing.completed => AudioProcessingState.completed,
    };
  }

  AudioServiceRepeatMode _mapRepeatMode() => switch (_loopModeIndex) {
    1 => AudioServiceRepeatMode.all,
    2 => AudioServiceRepeatMode.one,
    _ => AudioServiceRepeatMode.none,
  };

  void _publish() {
    final track = current;
    if (track == null) {
      mediaItem.add(null);
      queue.add(const []);
    } else {
      mediaItem.add(_mediaItemFor(track));
      queue.add([for (final t in tracks) _mediaItemFor(t)]);
    }

    final controls = <MediaControl>[
      if (_hasPrevious) MediaControl.skipToPrevious,
      playing ? MediaControl.pause : MediaControl.play,
      if (_hasNext) MediaControl.skipToNext,
      MediaControl.stop,
    ];
    final compact = <int>[];
    for (var i = 0; i < controls.length && compact.length < 3; i++) {
      final action = controls[i].action;
      if (action == MediaAction.skipToPrevious ||
          action == MediaAction.play ||
          action == MediaAction.pause ||
          action == MediaAction.skipToNext) {
        compact.add(i);
      }
    }
    final duration = _effectiveDuration();

    playbackState.add(
      PlaybackState(
        processingState: _mapProcessing(),
        playing: playing,
        controls: controls,
        androidCompactActionIndices: compact,
        systemActions: {
          MediaAction.seek,
          MediaAction.playPause,
          MediaAction.skipToQueueItem,
          MediaAction.setRepeatMode,
          MediaAction.setShuffleMode,
          if (_hasPrevious) MediaAction.skipToPrevious,
          if (_hasNext) MediaAction.skipToNext,
        },
        updatePosition: engine.position,
        bufferedPosition: duration ?? engine.position,
        speed: _currentSpeed,
        errorCode: failed ? 1 : null,
        errorMessage: failed ? 'Playback failed' : null,
        repeatMode: _mapRepeatMode(),
        shuffleMode: _shuffleOn
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        queueIndex: tracks.isEmpty ? null : index,
      ),
    );

    _publishHomeWidget(track);
  }

  /// Publishes now-playing state to the Android home-screen widget
  /// (best-effort: widget failures must never break playback).
  ///
  /// Keys are read by `SonataWidgetProvider.kt`: `widget_title`,
  /// `widget_artist`, `widget_playing` and `widget_art_uri` (a local
  /// file path). All platform-channel failures are swallowed by the
  /// async block's try/catch.
  void _publishHomeWidget(Track? track) {
    // Sequential on purpose: updateWidget must run AFTER the data
    // saves (above all the async artwork fetch) or the provider
    // renders the new title over the previous track's artwork.
    unawaited(() async {
      try {
        await Future.wait<bool?>([
          HomeWidget.saveWidgetData<String>('widget_title', track?.title ?? ''),
          HomeWidget.saveWidgetData<String>(
            'widget_artist',
            track?.artist ?? '',
          ),
          HomeWidget.saveWidgetData<bool>('widget_playing', engine.playing),
        ]);
        final artPath = await _widgetArtUri(track);
        await HomeWidget.saveWidgetData<String>('widget_art_uri', artPath);
        await HomeWidget.updateWidget(
          androidName: 'SonataWidgetProvider',
          qualifiedAndroidName:
              'app.sifrmusic.sonata.widget.SonataWidgetProvider',
        );
      } catch (_) {
        // Widget publishing is best-effort; playback continues.
      }
    }());
  }

  /// Local file path of [track]'s artwork for the widget provider
  /// (`widget_art_uri`): embedded bytes via [artworkBytes] for
  /// device tracks, downloaded from `track.art` for streamed tracks
  /// (YouTube thumbnails, server cover art), written to a stable
  /// temp file and cached per track id so repeated publishes
  /// (play/pause toggles) don't re-fetch. Empty when the track has
  /// no art or no fetcher/network is available.
  Future<String> _widgetArtUri(Track? track) async {
    if (track == null) return '';
    if (_widgetArtForId == track.id) return _widgetArtPath;
    _widgetArtForId = track.id;
    _widgetArtPath = '';
    try {
      Uint8List? bytes;
      final fetcher = artworkBytes;
      if (fetcher != null) bytes = await fetcher(track.id);
      if ((bytes == null || bytes.isEmpty) && _isHttpArtUrl(track.art)) {
        bytes = await _downloadWidgetArt(track.art.trim());
      }
      if (bytes == null || bytes.isEmpty) return '';
      final file = File('${Directory.systemTemp.path}/sonata_widget_art.img');
      await file.writeAsBytes(bytes, flush: true);
      _widgetArtPath = file.path;
      return file.path;
    } catch (_) {
      return '';
    }
  }

  static bool _isHttpArtUrl(String art) {
    final lower = art.trim().toLowerCase();
    return lower.startsWith('http://') || lower.startsWith('https://');
  }

  /// Downloads streamed-track artwork (best-effort, size-capped so a
  /// huge cover cannot stall the publish path).
  Future<Uint8List?> _downloadWidgetArt(String url) async {
    try {
      final response = await http.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
      final data = response.data;
      if (data == null || data.isEmpty || data.length > 2 * 1024 * 1024) {
        return null;
      }
      return Uint8List.fromList(data);
    } catch (_) {
      return null;
    }
  }

  // -- Android Auto / browse overrides ------------------------------------------------------

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) => _browse.browseChildren(parentMediaId);

  @override
  Future<void> playMediaItem(MediaItem mediaItem) =>
      _playFromAnyId(mediaItem.id);

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) => _playFromAnyId(mediaId);

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final track = await _browse.findTrackBySearch(query);
    if (track != null) await start([track], 0);
  }

  @override
  Future<void> playFromUri(Uri uri, [Map<String, dynamic>? extras]) async {
    final track = await _browse.findTrackByUri(uri);
    if (track != null) await start([track], 0);
  }

  Future<void> _playFromAnyId(String id) async {
    final nodeTracks = await _browse.tracksForNode(id);
    if (nodeTracks.isNotEmpty) {
      await start(nodeTracks, 0);
      return;
    }
    final track = await _browse.findTrack(id);
    if (track != null) await start([track], 0);
  }

  // -- QueueHandler item verbs (MediaItem-facing) --------------------------------------------

  @override
  Future<void> addQueueItem(MediaItem mediaItem) async {
    final track = await _browse.findTrack(mediaItem.id);
    if (track != null) await enqueueLast(track);
  }

  @override
  Future<void> addQueueItems(List<MediaItem> mediaItems) async {
    for (final mediaItem in mediaItems) {
      await addQueueItem(mediaItem);
    }
  }

  @override
  Future<void> insertQueueItem(int index, MediaItem mediaItem) async {
    final track = await _browse.findTrack(mediaItem.id);
    if (track == null) return;
    final clamped = index.clamp(0, tracks.length);
    await _insertTrackAt(track, clamped);
  }

  @override
  Future<void> removeQueueItem(MediaItem mediaItem) async {
    final at = tracks.indexWhere((t) => t.id == mediaItem.id);
    if (at >= 0) await remove(at);
  }

  // -- lifecycle --------------------------------------------------------------------------------

  Future<void> dispose() async {
    _queueGeneration++;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _windDownTimer?.cancel();
    _windDownTimer = null;
    _sleepDeadline = null;
    await _flushListen();
    await flushPersist();
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _updates.close();
    await engine.dispose();
  }
}
