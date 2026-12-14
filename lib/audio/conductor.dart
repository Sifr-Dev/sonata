import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:just_audio/just_audio.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/library.dart';
import '../data/scrobble.dart';
import '../data/widget_bridge.dart';
import '../data/youtube.dart';
import '../domain/audiobook.dart';
import '../domain/track.dart';
import 'queue_store.dart';
import 'sound_control.dart';

/// One player shared by Android's media session and all the Flutter routes.
class Conductor extends BaseAudioHandler with QueueHandler {
  Conductor(this.library, this.prefs) {
    widgetBridge = WidgetBridge();
    engine = AudioPlayer(
      audioPipeline: AudioPipeline(androidAudioEffects: [equalizer, loudness]),
    );
    _subscriptions.addAll([
      engine.playbackEventStream.listen((_) => _publish()),
      engine.currentIndexStream.listen((_) {
        if (!_changing) _publish();
      }),
      engine.positionStream.listen(_position),
    ]);
    _loadSoundPrefs();
    _subscriptions.add(
      equalizer.parametersStream.listen((params) {
        _liveBandGainsDb = [for (final band in params.bands) band.gain];
      }, onError: (_) {}),
    );
    unawaited(() async {
      try {
        await scrobbler.flush();
      } catch (_) {
        // Scrobble flush is best-effort; playback continues regardless.
      }
    }());
  }
  final Library library;
  final SharedPreferences prefs;
  final equalizer = AndroidEqualizer();
  final loudness = AndroidLoudnessEnhancer();
  final Dio http = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 25),
    ),
  );
  late final YoutubeStreams streams = YoutubeStreams(http);
  late final Scrobbler scrobbler = Scrobbler(prefs: prefs, http: http);
  late final WidgetBridge widgetBridge;

  // --- Sound Control (Wave 7): per-item/global sound state. Pure model
  // and JSON/prefs formats live in sound_control.dart; this conductor
  // owns applying the resolved settings to the engine. ---
  late final SoundStore _soundStore = SoundStore(
    read: (key) => prefs.getString(key),
    write: (key, value) async {
      await prefs.setString(key, value);
    },
    remove: (key) async {
      await prefs.remove(key);
    },
  );
  SoundSettings _globalSound = SoundSettings();
  bool _globalSoundPersisted = false;
  Map<String, SoundOverrides> _itemSounds = {};
  List<SoundPreset> _soundPresets = [];

  /// Latest EQ band gains reported by the device equalizer, used by
  /// [effectiveSoundFor] as the live-band fallback (see there).
  List<double>? _liveBandGainsDb;

  /// A sound apply was deferred because a crossfade was running; flushed
  /// by the next [_publish] once the crossfade finishes.
  bool _soundPending = false;

  /// Manual-skip crossfade length in seconds (0 = instant gapless skip).
  int get crossfadeSeconds => prefs.getInt('crossfade') ?? 0;
  Future<void> setCrossfadeSeconds(int seconds) async {
    await prefs.setInt('crossfade', seconds.clamp(0, 12));
    _notify();
  }

  late final AudioPlayer engine;
  final _subscriptions = <StreamSubscription>[];
  List<Track> tracks = const [];
  int get index => engine.currentIndex ?? 0;
  Track? get current => tracks.elementAtOrNull(index);
  Timer? _sleep;
  DateTime? sleepAt;
  Duration? pointA, pointB;
  final Stopwatch _listened = Stopwatch();
  Track? _last;
  bool _changing = false;
  bool resolving = false;
  String? resolvingId;
  int _startSeq = 0;
  AudioPlayer? _xf;
  List<Segment> _segments = const [];
  final Set<String> _skippedSeg = {};
  bool _xfRunning = false;
  int _checkpoint = -1;
  Timer? _persistTimer;
  String? _lastPersistHash;
  bool _persistPending = false;
  bool _persistWriting = false;
  bool failed = false;
  final updates = StreamController<int>.broadcast();
  int _revision = 0;
  void _notify() => updates.add(++_revision);

  void _position(Duration pos) {
    if (_changing || current == null) return;
    final spanMs = _effectiveFadeMs();
    final durMs = engine.duration?.inMilliseconds ?? 0;
    if (spanMs > 0 &&
        !_xfRunning &&
        engine.playing &&
        engine.hasNext &&
        durMs > spanMs &&
        pos.inMilliseconds >= durMs - spanMs) {
      unawaited(_beginCrossfade());
    }
    final b = pointB;
    if (b != null && pos >= b) {
      seek(pointA!);
      return;
    }
    for (final seg in _segments) {
      final posMs = pos.inMilliseconds;
      if (posMs >= seg.start && posMs < seg.end && _skippedSeg.add(seg.uuid)) {
        seek(Duration(milliseconds: seg.end));
        break;
      }
    }
    if (_checkpoint != pos.inSeconds ~/ 5) {
      _checkpoint = pos.inSeconds ~/ 5;
      _savePosition();
    }
  }

  void _savePosition() {
    if (current != null) {
      prefs.setString(
        'cursor',
        '${current!.id}|${engine.position.inMilliseconds}',
      );
    }
  }

  void _flush() {
    _listened.stop();
    final t = _last;
    if (t != null && _listened.elapsed.inSeconds >= 3) {
      final seconds = _listened.elapsed.inSeconds;
      unawaited(library.record(t, seconds).then((_) => _notify()));
      unawaited(() async {
        try {
          await scrobbler.maybeEnqueue(
            t,
            seconds,
            DateTime.now().millisecondsSinceEpoch,
          );
        } catch (_) {
          // Scrobbling must never break playback.
        }
      }());
    }
    _listened.reset();
  }

  void _publish() {
    if (_changing) return;
    final t = current;
    if (_last?.id != t?.id) {
      _flush();
      _last = t;
      unawaited(_applySoundFor(t));
      pointA = pointB = null;
      _savePosition();
      final next = tracks.elementAtOrNull(index + 1);
      if (next != null && next.source == Source.youtube) {
        unawaited(streams.resolve(next.id.substring('youtube:'.length)));
      }
      _segments = const [];
      _skippedSeg.clear();
      if (t != null &&
          t.source == Source.youtube &&
          (prefs.getBool('sponsorblock') ?? true)) {
        final videoId = t.id.substring('youtube:'.length);
        final trackId = t.id;
        unawaited(() async {
          try {
            final segs = await streams.fetchSegments(videoId);
            if (current?.id == trackId) _segments = segs;
          } catch (_) {
            // SponsorBlock is best-effort; playback continues regardless.
          }
        }());
      }
    }
    final processing = engine.processingState;
    final active = engine.playing && processing != ProcessingState.completed;
    if (active && processing == ProcessingState.ready) {
      _listened.start();
    } else {
      _listened.stop();
    }
    if (processing == ProcessingState.completed) _flush();
    if (t != null) mediaItem.add(_media(t, engine.duration));
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          active ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        androidCompactActionIndices: const [0, 1, 2],
        systemActions: {if (t?.live == false) MediaAction.seek},
        playing: active,
        queueIndex: t == null ? null : index,
        speed: engine.speed,
        bufferedPosition: engine.bufferedPosition,
        updatePosition: engine.position,
        updateTime: DateTime.now(),
        repeatMode: playbackState.value.repeatMode,
        shuffleMode: playbackState.value.shuffleMode,
        processingState: switch (processing) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.completed => AudioProcessingState.completed,
        },
      ),
    );
    // Home-screen widget mirror (fire-and-forget; the bridge dedupes
    // unchanged payloads and swallows platform errors). Device-track
    // artwork is not exposed as a URI here, so only https art travels.
    final upNext = tracks.elementAtOrNull(index + 1);
    unawaited(
      widgetBridge.push(
        title: t?.title ?? 'Sonata',
        artist: t?.artist ?? '',
        artUri: (t != null && t.art.startsWith('https://')) ? t.art : null,
        isPlaying: active,
        bgArgb: prefs.getInt('widget_bg'),
        nextTitle: upNext?.title,
        nextArtist: upNext?.artist,
      ),
    );
    if (_soundPending && !_xfRunning) unawaited(_applySoundFor(current));
    _notify();
  }

  void _failed() {
    failed = true;
    _notify();
  }

  MediaItem _media(Track t, [Duration? duration]) => MediaItem(
    id: t.id,
    title: t.title,
    artist: t.artist,
    album: t.album,
    duration: (t.live || t.isPreview)
        ? null
        : duration ?? Duration(milliseconds: t.ms),
    artUri: t.art.startsWith('https://') ? Uri.tryParse(t.art) : null,
  );

  MediaItem mediaFor(Track t) => _media(t);

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) => browseChildren(library, parentMediaId);

  @override
  Future<void> playMediaItem(MediaItem mediaItem) => _playById(mediaItem.id);

  /// Android Auto/head-units dispatch playFromMediaId (not playMediaItem)
  /// when a browsed track is tapped; without this override the default
  /// handler is a no-op and Auto playback silently does nothing.
  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) => _playById(mediaId);

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return;
    final matches = (await library.device()).where(
      (t) =>
          t.title.toLowerCase().contains(needle) ||
          t.artist.toLowerCase().contains(needle) ||
          t.album.toLowerCase().contains(needle),
    );
    if (matches.isNotEmpty) await start(matches.toList(), 0);
  }

  @override
  Future<void> playFromUri(Uri uri, [Map<String, dynamic>? extras]) =>
      _playById(uri.toString());

  Future<void> _playById(String id) async {
    final queued = tracks.indexWhere((t) => t.id == id);
    if (queued >= 0) {
      await skipToQueueItem(queued);
      return;
    }
    var found = await findTrack(library, id);
    found ??= (await library.device())
        .where((t) => t.uri.toString() == id)
        .cast<Track?>()
        .firstOrNull;
    if (found != null) await start([found], 0);
  }

  int _effectiveFadeMs() {
    final baseMs = crossfadeSeconds * 1000;
    if (baseMs <= 0) return 0;
    final next = tracks.elementAtOrNull(index + 1);
    final durMs = engine.duration?.inMilliseconds ?? current?.ms ?? 0;
    return smartFadeMs(
          baseMs: baseMs,
          trackMs: durMs,
          fromBpm: current?.bpm ?? 0,
          toBpm: next?.bpm ?? 0,
        ) ??
        baseMs;
  }

  Future<void> bookmark() async {
    final t = current;
    if (t == null || t.live) return;
    await library.addBookmark(t.id, engine.position.inMilliseconds);
    _notify();
  }

  Future<void> _cancelCrossfade() async {
    final fade = _xf;
    _xf = null;
    _xfRunning = false;
    if (fade != null) {
      await fade.stop();
      await fade.dispose();
    }
    await engine.setVolume(gainFor(current));
  }

  Future<void> _rampOn(AudioPlayer player, double target, Duration span) async {
    final from = player.volume;
    const steps = 12;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final eased = t * t * (3 - 2 * t); // smoothstep S-curve
      await player.setVolume(from + (target - from) * eased);
      await Future<void>.delayed(span ~/ steps);
    }
  }

  Future<void> _beginCrossfade() async {
    if (_xfRunning) return;
    final secs = crossfadeSeconds;
    if (secs <= 0 || !engine.hasNext || current == null) return;
    _xfRunning = true;
    final next = tracks[index + 1];
    var sourceTrack = next;
    if (next.source == Source.youtube) {
      final url = await streams.resolve(next.id.substring('youtube:'.length));
      if (url == null) {
        _xfRunning = false;
        return;
      }
      sourceTrack = next.copyWith(url: url);
      tracks[index + 1] = sourceTrack;
    }
    final fade = AudioPlayer();
    _xf = fade;
    final fromId = current?.id;
    if (kDebugMode) debugPrint('XF begin ${current?.title} -> ${next.title}');
    try {
      await fade.setVolume(0);
      await fade.setSource(_source(sourceTrack));
      unawaited(fade.play().catchError((Object _) => null));
      final span = Duration(milliseconds: _effectiveFadeMs());
      await Future.wait([_rampOn(engine, 0, span), _rampOn(fade, 1, span)]);
      if (!identical(_xf, fade)) return; // cancelled mid-fade
      await engine.setVolume(gainFor(next));
      // The engine may already have auto-advanced at the natural track
      // end during the ramp; only seek if it is still on the faded track.
      if (current?.id == fromId) await engine.seekToNext();
      if (kDebugMode) {
        debugPrint(
          'XF swap complete -> ${tracks.elementAtOrNull(index)?.title}',
        );
      }
      await fade.stop();
      await fade.dispose();
      _xf = null;
      _xfRunning = false;
      _publish();
    } catch (_) {
      await _cancelCrossfade();
    }
  }

  AudioVideoSource _source(Track t) => AudioVideoSource.uri(
    t.uri,
    tag: t,
    // googlevideo serves VR-client URLs only to range requests, and
    // ExoPlayer omits Range at position 0. The preset range rides the
    // fork's header proxy and yields to ExoPlayer's own Range on seeks.
    headers: t.source == Source.youtube ? const {'Range': 'bytes=0-'} : null,
  );

  ConcatenatingSource? _concat;

  double gainFor(Track? t) {
    if (t == null ||
        !(prefs.getBool('replaygain') ?? true) ||
        t.replayGainDb == 0) {
      return 1.0;
    }
    return replayGainFactor(t.replayGainDb);
  }

  // --- Sound Control region (Wave 7) ---

  void _loadSoundPrefs() {
    try {
      _globalSound = _soundStore.loadGlobal();
      _globalSoundPersisted = _soundStore.hasGlobal;
      _itemSounds = _soundStore.loadItems();
      _soundPresets = _soundStore.loadPresets();
    } catch (e) {
      // Sound state is best-effort; defaults keep playback untouched.
      if (kDebugMode) debugPrint('SOUND: load failed: $e');
    }
  }

  /// The persisted global sound profile (defaults when never set).
  SoundSettings get globalSound => _globalSound;

  /// Saved sound presets, in stored order.
  List<SoundPreset> get presets => List.unmodifiable(_soundPresets);

  /// Per-track overrides keyed by track id (unmodifiable snapshot).
  Map<String, SoundOverrides> get itemSounds => Map.unmodifiable(_itemSounds);

  /// The stored override for [trackId], or null when none is set.
  SoundOverrides? itemSoundFor(String trackId) => _itemSounds[trackId];

  /// Effective settings for [track]: its override (if any) merged over
  /// the global profile, field by field.
  ///
  /// Live-band mitigation: until the Sound screen is wired to
  /// [setGlobalSound] (next wave) it drives the equalizer directly, so
  /// while no global profile has been persisted and the track override
  /// sets no band gains, the device's live band gains are reported
  /// instead of the implicit-default (null) bands — keeping the cached
  /// global from going stale against Sound-screen tweaks. Once a global
  /// profile is persisted it is authoritative and wins as stored.
  SoundSettings effectiveSoundFor(Track? track) {
    final override = track == null ? null : _itemSounds[track.id];
    final resolved = resolveSound(global: _globalSound, perItem: override);
    if (override?.bandGainsDb == null &&
        !_globalSoundPersisted &&
        _liveBandGainsDb != null) {
      return resolved.copyWith(bandGainsDb: _liveBandGainsDb);
    }
    return resolved;
  }

  /// Persists [settings] as the global profile and applies it to the
  /// current track. The future Sound screen calls this; until then the
  /// screen's direct engine calls keep working (see
  /// [effectiveSoundFor] for the band-gain mitigation).
  Future<void> setGlobalSound(SoundSettings settings) async {
    _globalSound = settings;
    _globalSoundPersisted = true;
    try {
      await _soundStore.saveGlobal(settings);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: persist global failed: $e');
    }
    await _applySoundFor(current);
    _notify();
  }

  /// Stores (replacing) the per-track [overrides] for [trackId]; an
  /// empty override clears the entry instead. Applies immediately when
  /// [trackId] is the current track.
  Future<void> setItemSound(String trackId, SoundOverrides overrides) async {
    if (trackId.isEmpty) return;
    if (overrides.isEmpty) {
      await clearItemSound(trackId);
      return;
    }
    _itemSounds = {..._itemSounds, trackId: overrides};
    try {
      await _soundStore.saveItems(_itemSounds);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: persist item failed: $e');
    }
    if (current?.id == trackId) await _applySoundFor(current);
    _notify();
  }

  /// Removes any per-track override for [trackId] (the track falls back
  /// to the global profile). Re-applies immediately for the current track.
  Future<void> clearItemSound(String trackId) async {
    if (!_itemSounds.containsKey(trackId)) return;
    _itemSounds = {..._itemSounds}..remove(trackId);
    try {
      await _soundStore.saveItems(_itemSounds);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: persist item failed: $e');
    }
    if (current?.id == trackId) await _applySoundFor(current);
    _notify();
  }

  /// Saves [settings] under [name] (trimmed; replaces same-name preset
  /// case-insensitively). Throws [ArgumentError] on an invalid name.
  Future<void> savePreset(String name, SoundSettings settings) async {
    final clean = validateSoundPresetName(name);
    _soundPresets = upsertSoundPreset(
      _soundPresets,
      SoundPreset(clean, settings),
    );
    try {
      await _soundStore.savePresets(_soundPresets);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: persist presets failed: $e');
    }
    _notify();
  }

  /// Deletes the named preset (case-insensitive); no-op when absent.
  Future<void> deletePreset(String name) async {
    final next = removeSoundPreset(_soundPresets, name);
    if (identical(next, _soundPresets) || next.length == _soundPresets.length) {
      _soundPresets = next;
      return;
    }
    _soundPresets = next;
    try {
      await _soundStore.savePresets(_soundPresets);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: persist presets failed: $e');
    }
    _notify();
  }

  /// Applies the named preset: globally via [setGlobalSound], or — with
  /// [perItem] — as the current track's override (no-op when nothing is
  /// playing). Unknown names are a no-op.
  Future<void> applySoundPreset(String name, {bool perItem = false}) async {
    final preset = findSoundPreset(_soundPresets, name);
    if (preset == null) return;
    if (!perItem) {
      await setGlobalSound(preset.settings);
      return;
    }
    final trackId = current?.id;
    if (trackId != null) {
      await setItemSound(trackId, preset.settings.toOverrides());
    }
  }

  /// Re-applies the effective sound profile for the current track.
  Future<void> refreshSoundForCurrent() => _applySoundFor(current);

  /// Applies [effectiveSoundFor] for [t] to the engine, best-effort per
  /// effect (a failing effect never breaks playback or the others).
  ///
  /// Called from the [_publish] track-change branch (the same hook that
  /// resets volume and fetches SponsorBlock segments) and after global /
  /// per-item edits. During a crossfade (`_xfRunning`) the apply is
  /// deferred (`_soundPending`) and flushed by the next [_publish] after
  /// the fade — volume in particular must not fight the fade ramps.
  ///
  /// When no profile is configured (no persisted global, no override for
  /// [t]) this keeps the exact legacy behavior: ReplayGain-only volume
  /// (unclamped, as before) and no EQ/speed/pitch/loudness/skip-silence
  /// changes, so the existing Sound screen keeps full ownership of the
  /// engine. When Sound Control does own the track, volume becomes
  /// ReplayGain × sound volume clamped to 0..1 (see [effectiveGainFor]);
  /// the legacy ramp sites (`play`/`pause`/fade-skip) still target the
  /// raw ReplayGain gain and are consolidated when the Sound screen is
  /// wired to this API (next wave).
  Future<void> _applySoundFor(Track? t) async {
    if (_xfRunning) {
      _soundPending = true;
      return;
    }
    _soundPending = false;
    final override = t == null ? null : _itemSounds[t.id];
    if (override == null && !_globalSoundPersisted) {
      try {
        await engine.setVolume(gainFor(t));
      } catch (e) {
        if (kDebugMode) debugPrint('SOUND: volume failed: $e');
      }
      return;
    }
    final eff = effectiveSoundFor(t);
    try {
      await engine.setVolume(effectiveGainFor(gainFor(t), eff));
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: volume failed: $e');
    }
    try {
      await engine.setSpeed(eff.speed);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: speed failed: $e');
    }
    try {
      await engine.setPitch(eff.pitch);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: pitch failed: $e');
    }
    try {
      await engine.setSkipSilenceEnabled(eff.skipSilence);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: skip-silence failed: $e');
    }
    // Loudness (millibels -> dB) and the EQ enable flag are only pushed
    // when Sound Control owns them (track override or persisted global);
    // otherwise the Sound screen's setup is left alone.
    if (override?.loudnessMb != null || _globalSoundPersisted) {
      try {
        await loudness.setTargetGain(eff.loudnessMb / 100);
        await loudness.setEnabled(eff.loudnessMb > 0);
      } catch (e) {
        if (kDebugMode) debugPrint('SOUND: loudness failed: $e');
      }
    }
    try {
      if (override?.eqEnabled != null || _globalSoundPersisted) {
        await equalizer.setEnabled(eff.eqEnabled);
      }
      // Band gains are pushed only when owned; with no owned bands the
      // live device bands stay untouched (see effectiveSoundFor).
      final gains =
          override?.bandGainsDb ??
          (_globalSoundPersisted ? eff.bandGainsDb : null);
      if (gains != null) await _pushBandGains(gains);
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: equalizer failed: $e');
    }
  }

  /// Pushes [gainsDb] onto the device equalizer bands (mapped/clamped
  /// via [mapBandGainsDb]); best-effort when parameters are unavailable.
  Future<void> _pushBandGains(List<double> gainsDb) async {
    try {
      final eq = await equalizer.parameters.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
      if (eq == null || eq.bands.isEmpty) return;
      final mapped = mapBandGainsDb(
        gainsDb,
        [for (final band in eq.bands) band.centerFrequency],
        minDb: eq.minDecibels,
        maxDb: eq.maxDecibels,
      );
      for (var i = 0; i < eq.bands.length && i < mapped.length; i++) {
        try {
          await eq.bands[i].setGain(mapped[i]);
        } catch (_) {
          // One failing band must not block the rest.
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('SOUND: band gains failed: $e');
    }
  }

  /// Debounced session-queue persist: bursts (shuffle/insert/remove
  /// edits via [_edit], [start]) coalesce into one write 300ms after
  /// the last change. [pause], the [start] entry boundary (which
  /// [loadQueue] also goes through) and [dispose] flush a pending
  /// write immediately via [_flushPersist].
  Future<void> _persist() async {
    _persistPending = true;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(_flushPersist());
    });
  }

  Future<void> _flushPersist() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (_persistWriting || !_persistPending) return;
    _persistWriting = true;
    try {
      while (_persistPending) {
        _persistPending = false;
        _persistTimer?.cancel();
        _persistTimer = null;
        final snapshot = tracks;
        final hash = queuePersistHash(snapshot, index);
        queue.add(snapshot.map((t) => _media(t)).toList());
        _savePosition();
        if (hash == _lastPersistHash) continue;
        await library.save(Library.session, snapshot);
        _lastPersistHash = hash;
      }
    } catch (_) {
      // Persistence is best-effort here: the timer path has no caller
      // to propagate to, and pause() must not fail on a DB error.
      _failed();
    } finally {
      _persistWriting = false;
    }
  }

  Future<void> restore() async {
    final items = (await library.lists(queue: true))[Library.session] ?? [];
    final cursor = prefs.getString('cursor')?.split('|') ?? [];
    final i = items.indexWhere((t) => t.id == cursor.firstOrNull);
    final ms = int.tryParse(cursor.lastOrNull ?? '') ?? 0;
    if (items.isNotEmpty) {
      final target = items[i < 0 ? 0 : i];
      // Wave 8: resume threshold lives in domain/audiobook.dart. The
      // non-live gate and the (0, duration) core gate are preserved from
      // the old inline expression; audiobook-like tracks (judged against
      // the restored queue as cheap album context) resume deeper.
      final audiobookLike =
          i >= 0 && isLikelyAudiobook(target, albumSiblings: items);
      await start(
        items,
        i < 0 ? 0 : i,
        resumeMs: i >= 0 && !target.live
            ? resumePositionMs(
                savedMs: ms,
                durationMs: target.ms,
                audiobookLike: audiobookLike,
              )
            : 0,
        paused: true,
      );
    }
  }

  /// Named persistent queues (Wave 3) over this conductor's
  /// [library]/[prefs]; see [QueueStore] for the storage format. The
  /// active session queue ([Library.session] + `cursor`) above is
  /// unchanged: saving snapshots it out, loading copies a snapshot into
  /// it via [start] (which re-persists the session queue as usual).
  late final QueueStore _queueStore = QueueStore(library, prefs);

  /// Snapshots the current queue (tracks, current track, engine
  /// position) as the named queue [name]. No-op when the queue is empty
  /// (the name is still validated). Throws [ArgumentError] on an
  /// invalid name; see [QueueStore.validateName].
  Future<void> saveQueueAs(String name) async {
    QueueStore.validateName(name);
    if (tracks.isEmpty) return;
    await _queueStore.save(
      name,
      tracks,
      currentId: current?.id,
      positionMs: engine.position.inMilliseconds,
    );
  }

  /// Loads the named queue [name] and starts playing it at its saved
  /// resume cursor. Returns false when the queue does not exist or is
  /// empty. Throws [ArgumentError] on an invalid name.
  Future<bool> loadQueue(String name) async {
    final loaded = await _queueStore.load(name);
    if (loaded == null || loaded.tracks.isEmpty) return false;
    await start(loaded.tracks, loaded.index, resumeMs: loaded.positionMs);
    return true;
  }

  /// Deletes the named queue [name] (list + resume cursor).
  Future<void> deleteQueue(String name) => _queueStore.delete(name);

  /// Names of all saved queues, excluding the active session queue.
  Future<List<String>> namedQueues() => _queueStore.names();

  Future<Track?> _resolveTrack(Track t) async {
    if (t.source != Source.youtube) return t;
    final url = await streams.resolve(t.id.substring('youtube:'.length));
    return url == null ? null : t.copyWith(url: url);
  }

  Future<void> start(
    List<Track> items,
    int initial, {
    int resumeMs = 0,
    bool paused = false,
  }) async {
    if (items.isEmpty) return;
    // Flush any debounced persist of the outgoing queue before it is
    // replaced (also covers loadQueue, which delegates to start).
    await _flushPersist();
    final seq = ++_startSeq;
    final tapped = items[initial.clamp(0, items.length - 1).toInt()];
    final hasYoutube = items.any((t) => t.source == Source.youtube);

    // Immediate feedback: the tapped row spins while streams resolve,
    // and a newer tap supersedes this start instead of being swallowed.
    resolving = hasYoutube;
    resolvingId = hasYoutube ? tapped.id : null;
    _notify();

    try {
      final resolved = <Track>[];
      if (hasYoutube) {
        final tappedResolved = await _resolveTrack(tapped);
        if (seq != _startSeq) return;
        if (tappedResolved == null) {
          tracks = [tapped];
          failed = true;
          _notify();
          return;
        }
        final rest = await Future.wait(
          items
              .where((t) => t.id != tapped.id)
              .map((t) async => (await _resolveTrack(t))),
        );
        if (seq != _startSeq) return;
        final byId = <String, Track>{
          tappedResolved.id: tappedResolved,
          for (final t in rest.whereType<Track>()) t.id: t,
        };
        resolved.addAll(items.map((t) => byId[t.id]).whereType<Track>());
      } else {
        resolved.addAll(items);
      }
      if (resolved.isEmpty) {
        _failed();
        return;
      }
      await _cancelCrossfade();
      if (seq != _startSeq) return;
      _changing = true;
      failed = false;
      final selected = resolved.any((t) => t.id == tapped.id)
          ? tapped
          : resolved.first;
      items = resolved;
      await engine.pause();
      _flush();
      _last = null;
      tracks = unique(items);
      _notify();
      _concat = ConcatenatingSource(children: tracks.map(_source).toList());
      await engine.setSource(
        _concat!,
        initialIndex: tracks.indexWhere((t) => t.id == selected.id),
        initialPosition: Duration(milliseconds: resumeMs),
        preload: false,
      );
      if (seq != _startSeq) return;
      _changing = false;
      _publish();
      if (!paused) await play();
      await _persist();
    } catch (_) {
      if (seq == _startSeq) _failed();
    } finally {
      if (seq == _startSeq) {
        _changing = false;
        resolving = false;
        resolvingId = null;
        _publish();
      }
    }
  }

  Future<void> _ramp(double target, Duration span) async {
    final from = engine.volume;
    const steps = 10;
    for (var i = 1; i <= steps; i++) {
      await engine.setVolume(from + (target - from) * i / steps);
      await Future<void>.delayed(span ~/ steps);
    }
  }

  @override
  Future<void> play() async {
    if (current == null) return;
    if (failed) {
      failed = false;
      await engine.stop();
    }
    if (engine.processingState == ProcessingState.completed) {
      await engine.seek(Duration.zero, index: 0);
    }
    // just_audio's play future completes on pause/finish, not on start.
    unawaited(engine.play().catchError((Object e) => _failed()));
    await engine.setVolume(0);
    unawaited(_ramp(gainFor(current), const Duration(milliseconds: 350)));
  }

  @override
  Future<void> pause() async {
    if (engine.playing) {
      await _ramp(0, const Duration(milliseconds: 250));
    }
    await engine.pause();
    await engine.setVolume(gainFor(current));
    _savePosition();
    _flush();
    await _flushPersist();
  }

  /// Manual skip honoring the crossfade preference: fade the current
  /// track down, change track, fade back in. Automatic advance stays
  /// gapless (the engine concatenates sources).
  Future<void> fadeNext() => _fadeSkip(true);
  Future<void> fadePrevious() => _fadeSkip(false);

  Future<void> _fadeSkip(bool next) async {
    final seconds = crossfadeSeconds;
    if (seconds <= 0) {
      if (next) {
        await skipToNext();
      } else {
        await skipToPrevious();
      }
      return;
    }
    await _ramp(0, Duration(seconds: seconds));
    if (next) {
      await skipToNext();
    } else {
      await skipToPrevious();
    }
    unawaited(
      _ramp(gainFor(current), Duration(seconds: seconds > 3 ? 3 : seconds)),
    );
  }

  @override
  Future<void> stop() async {
    await pause();
    await engine.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => engine.seek(position);
  @override
  Future<void> skipToNext() async {
    await _cancelCrossfade();
    if (engine.hasNext) await engine.seekToNext();
  }

  @override
  Future<void> skipToPrevious() async {
    await _cancelCrossfade();
    if (engine.position.inSeconds > 3 && !current!.live) {
      await seek(Duration.zero);
    } else if (engine.hasPrevious) {
      await engine.seekToPrevious();
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= tracks.length) return;
    await engine.seek(Duration.zero, index: index);
    await play();
  }

  Future<void> enqueue(Track t, {bool next = false}) async {
    if (t.source == Source.youtube) {
      final url = await streams.resolve(t.id.substring('youtube:'.length));
      if (url == null) {
        _failed();
        return;
      }
      t = t.copyWith(url: url);
    }
    if (tracks.isEmpty) return start([t], 0, paused: true);
    final existing = tracks.indexWhere((item) => item.id == t.id);
    if (existing == index) return;
    final at = next ? index + 1 : tracks.length;
    if (existing >= 0) return move(existing, at);
    await _edit(
      [...tracks]..insert(at, t),
      () => _concat!.insert(at, _source(t)),
    );
  }

  Future<void> move(int from, int before) async {
    final list = [...tracks];
    final to = before > from ? before - 1 : before;
    list.insert(to, list.removeAt(from));
    await _edit(list, () => _concat!.move(from, to));
  }

  Future<void> remove(int at) async {
    if (tracks.length == 1) {
      await stop();
    }
    await _edit([...tracks]..removeAt(at), () => _concat!.removeAt(at));
    if (tracks.isEmpty) mediaItem.add(null);
  }

  Future<void> shuffleQueue() async {
    if (tracks.length < 3 || current == null) return;
    final cur = current!;
    final rest = tracks.where((t) => t.id != cur.id).toList()..shuffle();
    final pos = engine.position;
    final wasPlaying = engine.playing;
    await start(
      [cur, ...rest],
      0,
      resumeMs: pos.inMilliseconds,
      paused: !wasPlaying,
    );
  }

  Future<void> removePlayed() async {
    for (var i = index - 1; i >= 0; i--) {
      await remove(i);
    }
  }

  Future<void> removeUpcoming() async {
    for (var i = tracks.length - 1; i > index; i--) {
      await remove(i);
    }
  }

  Future<void> _edit(
    List<Track> updated,
    Future<void> Function() action,
  ) async {
    if (_changing) return;
    _changing = true;
    try {
      await action();
      tracks = updated;
      await _persist();
    } catch (_) {
      _failed();
    } finally {
      _changing = false;
      _publish();
    }
  }

  // Queue-level shuffle. The fork's engine.shuffle() throws
  // IllegalArgumentException from setShuffleOrder for our concatenating
  // AudioVideoSources (verified on device), so toggling physically
  // reorders the queue (like shuffleQueue) and restores the saved order.
  bool _shuffleOn = false;
  List<Track>? _preShuffleTracks;
  bool get shuffleOn => _shuffleOn;

  Future<void> shuffle() async {
    try {
      if (!_shuffleOn) {
        if (tracks.length < 2 || current == null) return;
        _preShuffleTracks = List.of(tracks);
        _shuffleOn = true;
        await shuffleQueue();
      } else {
        _shuffleOn = false;
        final cur = current;
        final orig = _preShuffleTracks;
        _preShuffleTracks = null;
        if (cur == null || orig == null) {
          _notify();
          return;
        }
        final pos = engine.position;
        final wasPlaying = engine.playing;
        final idx = orig.indexWhere((t) => t.id == cur.id);
        await start(
          orig,
          idx < 0 ? 0 : idx,
          resumeMs: pos.inMilliseconds,
          paused: !wasPlaying,
        );
      }
    } catch (_) {
      _shuffleOn = false;
      _preShuffleTracks = null;
    }
    _notify();
  }

  Future<void> repeat() async {
    await engine.setLoopMode(switch (engine.loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    });
    _notify();
  }

  void loopPoints() {
    if (pointB != null) {
      pointA = pointB = null;
    } else if (pointA == null) {
      pointA = engine.position;
    } else if (engine.position > pointA! + const Duration(milliseconds: 500)) {
      pointB = engine.position;
    } else {
      pointA = null;
    }
    _notify();
  }

  void sleep(int minutes) {
    _sleep?.cancel();
    sleepAt = null;
    if (minutes > 0) {
      final span = Duration(minutes: minutes);
      sleepAt = DateTime.now().add(span);
      _sleep = Timer(span, () {
        pause();
        sleep(0);
      });
    }
    _notify();
  }

  Future<void> dispose() async {
    await _flushPersist();
    _sleep?.cancel();
    for (final s in _subscriptions) {
      await s.cancel();
    }
    await engine.dispose();
    await updates.close();
  }
}

/// Content key for the debounced session-queue persist: the joined
/// track ids in order plus the current [index]. Equal keys mean the
/// SQLite session write can be skipped; metadata-only changes keep
/// the same key (the session save caches rows with ignore-conflict
/// semantics, so they would not rewrite the stored rows anyway).
String queuePersistHash(List<Track> tracks, int index) =>
    '${tracks.map((t) => t.id).join('\n')}|$index';

/// Whether the seamless crossfade should start now.
bool shouldCrossfade({
  required Duration position,
  required Duration? duration,
  required int seconds,
  required bool running,
  required bool playing,
  required bool hasNext,
}) {
  if (seconds <= 0 || running || !playing || !hasNext || duration == null) {
    return false;
  }
  final span = Duration(seconds: seconds);
  return duration > span && position >= duration - span;
}

MediaItem _folder(String id, String title) =>
    MediaItem(id: id, title: title, playable: false);

/// Android Auto browse tree: root → Recent / Favourites / Device / shelves.
Future<List<MediaItem>> browseChildren(Library library, String parentId) async {
  MediaItem mediaForTrack(Track t) => MediaItem(
    id: t.id,
    title: t.title,
    artist: t.artist,
    album: t.album,
    artUri: t.art.startsWith('https://') ? Uri.tryParse(t.art) : null,
    duration: t.ms > 0 ? Duration(milliseconds: t.ms) : null,
  );
  try {
    switch (parentId) {
      case AudioService.browsableRootId || '' || 'root':
        final lists = await library.lists();
        return [
          _folder('recent', 'Recently played'),
          _folder('fav', 'Favourites'),
          _folder('device', 'All device music'),
          for (final name in lists.keys) _folder('shelf:$name', name),
        ];
      case 'recent':
        final items = await library.history(0);
        return items.take(50).map((l) => mediaForTrack(l.track)).toList();
      case 'fav':
        final lists = await library.lists();
        return (lists[Library.likes] ?? const <Track>[])
            .map(mediaForTrack)
            .toList();
      case 'device':
        final songs = await library.device();
        return songs.take(500).map(mediaForTrack).toList();
      default:
        if (parentId.startsWith('shelf:')) {
          final lists = await library.lists();
          final tracks = lists[parentId.substring(6)] ?? const <Track>[];
          return tracks.map(mediaForTrack).toList();
        }
        return const [];
    }
  } catch (_) {
    return const [];
  }
}

Future<Track?> findTrack(Library library, String id) async {
  for (final t in await library.device()) {
    if (t.id == id) return t;
  }
  for (final list in (await library.lists()).values) {
    for (final t in list) {
      if (t.id == id) return t;
    }
  }
  // Stream tracks (YouTube/radio/server) appear in Android Auto's
  // Recently-played tree via history, but are neither device tracks nor
  // playlist entries — the cache lookup covers them.
  return library.song(id);
}

/// Octave-folded tempo ratio in [1/sqrt(2), sqrt(2)] (DJ half/double trick).
double foldedTempoRatio(double fromBpm, double toBpm) {
  if (fromBpm <= 0 || toBpm <= 0) return 1;
  final ratio = fromBpm / toBpm;
  final octaves = (math.log(ratio) / math.log(2)).round();
  return ratio / math.pow(2, octaves).toDouble();
}

/// Smart crossfade length: whole bars at the outgoing tempo when tempos
/// are beat-compatible (folded ratio within 10%), clamped to 2x the
/// user's setting and 12s. Null keeps the standard path unchanged.
int? smartFadeMs({
  required int baseMs,
  required int trackMs,
  required int fromBpm,
  required int toBpm,
}) {
  if (baseMs <= 0 || fromBpm <= 0 || toBpm <= 0 || trackMs <= 0) return null;
  final distance = (foldedTempoRatio(fromBpm.toDouble(), toBpm.toDouble()) - 1)
      .abs();
  if (distance > 0.10) return null;
  final barMs = 4 * 60000 / fromBpm;
  final wholeBars = (baseMs / barMs).ceil().clamp(1, 1 << 30);
  var fade = (wholeBars * barMs).round();
  final cap = [baseMs * 2, 12000, trackMs].reduce((a, b) => a < b ? a : b);
  if (fade > cap) fade = cap;
  return fade;
}
