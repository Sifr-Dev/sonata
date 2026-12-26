# Sonata v1  -  Design & Module Contracts

Fresh rebuild (2026-12-14). Previous app preserved at git tags
`archive-v0.9.7-wip` / `archive-pre-scrap`. This document is the contract
every module implements against. If code and doc disagree, fix the doc in
the same commit.

## Principles

1. **Google Material 3, stock**  -  `package:flutter/material.dart`,
   `useMaterial3`, `ColorScheme.fromSeed` with all 9
   `DynamicSchemeVariant`s. No third-party design-system fork.
2. **Audiophile backend, honest UI**  -  parametric-capable EQ pipeline,
   ReplayGain (track+album), loudness, speed/pitch, crossfade/gapless,
   bit-rate/sample-rate/format always visible in the player.
3. **Own clients**  -  YouTube via a from-scratch Innertube client
   (warmed session + client rotation + strict Songs search). Servers via
   Subsonic/Jellyfin clients. No API keys required anywhere by default.
4. **Built-in AI agent**  -  an in-house agent that works with any
   OpenAI-compatible chat-completions endpoint the user configures
   (Settings), with a capable local offline planner as the default tier.
   Agent tools: library search (FTS), queue building, playback control,
   mix explanation. No key is ever required.
5. **Local-first, private**  -  library, stats, backups on device;
   network only for user-configured sources and explicitly enabled
   metadata lookups.
6. **Fast by construction**  -  Drift (background isolate) + FTS5 from day
   one; artwork/waveform cached on disk; executors separated natively;
   no full-library materialization in `build()`.

## Layers

```
lib/
  main.dart            phone bootstrap (entrypoint main)
  tv_main.dart         Android TV bootstrap (runTvApp; main() dispatches
                       on initial route "/tv")
  core/theme/          design tokens + theme factory (no fork packages)
  core/errors.dart     Failure enum + problem() Dio mapping
  domain/              Track, chapters, lyrics model, smart rules  -  pure
  data/db/             Drift schema (v1, correct from day one) + repositories
  data/library/        MediaStore scan (Kotlin channel), TagLib enrichment
  data/youtube/        Innertube client (session, rotation, search, resolve)
  data/catalog/        Archive, Subsonic, Jellyfin, Radio Browser
  data/agent/          AI agent (OpenAI-compat client + tools + local planner)
  audio/               PlaybackEngine interface + just_audio adapter,
                       queue, crossfade, sound control
  ui/                  NavigationBar shell, Home, Library, Discover,
                       Player (+layouts), Queue, Lyrics, Studio(agent chat),
                       Settings
android/.../sonata/
  MainActivity.kt      MethodChannels: sonata/library (scan, artwork,
                       waveform, generation), sonata/tags (crash-safe
                       tag writers via PendingWriteBack)
  PendingWriteBack.kt  staged+synced tag writes with resume
  TvActivity.kt        AudioServiceActivity + initialRoute "/tv"
  widget/              Glance home widgets
```

Data flow: UI → Riverpod notifiers → repository interfaces →
{Drift, catalog clients, StreamResolver, prefs/secure storage}.
`PlaybackEngine` is wrapped by `Conductor` (audio_service handler)  - 
UI never touches the engine directly.

## Contracts (agents implement exactly these)

### Domain Track (`lib/domain/track.dart`)
Immutable, full `copyWith`, value equality. Fields: id, title, artist,
album, albumArtist, composer, genre, ms, art, folder, format, year,
number, disc, modifiedMs, sizeBytes, url, file, path, bpm, bitrate,
sampleRate, replayGainDb, rating (int? 0..100, null unknown),
mbids (String? JSON `{recording, album, artists[]}`).
`source` derived from id prefix: `youtube:` → youtube, `server:` →
server, `jellyfin:` is NOT used (Jellyfin tracks use `server:jellyfin:<id>`),
`radio:` → radio, `archive:` → archive, else device.
`uri`: url field if non-empty else platform-specific (device content://).

### PlaybackEngine (`lib/audio/engine.dart`)
```dart
abstract class PlaybackEngine {
  // sources
  Future<void> setQueue(List<EngineSource> sources, {required int initialIndex, Duration initialPosition = Duration.zero});
  Future<void> addToQueue(EngineSource s); Future<void> removeFromQueueAt(int i);
  Future<void> moveInQueue(int from, int to);
  // transport
  Future<void> play(); Future<void> pause(); Future<void> seek(Duration);
  Future<void> seekToIndex(int i);
  // state streams
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;
  Stream<bool> get playingStream;
  Stream<int> get indexStream;
  Stream<Processing> get processingStream; // enum: idle|loading|buffering|ready|completed
  bool get hasNext; bool get hasPrevious;
  Duration get position; Duration? get duration; bool get playing;
  // sound
  Future<void> setVolume(double v);
  Future<void> setSpeed(double s); Future<void> setPitch(double p);
  Future<void> setSkipSilence(bool on);
  EqualizerHandle get equalizer; // bands: count, centerFrequencies, min/maxDb, gains, setGain, enabled
  LoudnessHandle get loudness;   // setTargetGainDb, setEnabled
  // video (fork)
  Stream<VideoInfo?> get videoInfoStream;
  Future<void> setVideoSource(EngineSource? s, {bool videoOnly = false});
  Future<void> dispose();
}
class EngineSource { final Uri uri; final Map<String,String>? headers; final Object? tag; }
```
Adapter wraps just_audio fork `AudioPlayer` (AudioVideoSource/Concatenating).
Queue-level shuffle lives ABOVE this interface (engine shuffle is broken
in the fork  -  never call engine.shuffle()).

### Drift (`lib/data/db/`)
Schema v1 (correct from day one  -  no JSON blobs):
tracks (all Track fields as columns incl. rating, mbids; indexes
(available,ordinal), (artist,title), (album,disc,number); FTS5 standalone
`tracks_fts(title, artist)` unicode61 remove_diacritics 2 + triggers),
lists(name PK), list_entries(list_name, track_id, position),
listens(id, track_id, stamp, seconds) idx(track,stamp desc),
lyrics(track_id PK, body, source, fetched_at),
bookmarks(id, track_id, ms),
transitions(id, playlist, from_id, to_id, mode, duration_ms, curve_in, curve_out),
color_memory(album_key PK, seed_argb, updated_at).
Repositories: TrackRepository (watchAvailable/available/byId/searchFts/
upsertAll/setAvailable), PlaylistRepository, ListenRepository
(record/aggregates/hourlyCounts), LyricsRepository, BookmarkRepository,
TransitionRepository. Row↔Track mapping in repositories.dart (columns win).

### YouTube client (`lib/data/youtube/youtube_client.dart`)
```dart
class YoutubeClient {
  YoutubeClient(Dio http);
  Future<String?> resolveAudio(String videoId);   // itag 251/140 plain URL
  Future<String?> resolveVideo(String videoId);   // muxed or video-only
  Future<List<Track>> searchSongs(String query);  // strict official songs
  Future<List<Track>> searchVideos(String query); // fallback/general
  Future<List<Chapter>> fetchChapters(String videoId);
  Future<List<Segment>> fetchSegments(String videoId); // SponsorBlock
  Future<int?> fetchDislikes(String videoId);          // RYD
}
```
Innertube: warmed session (visitorData from watch page + cookie replay),
rotation VisionOS(101) → ANDROID_VR(67), auto re-warm on LOGIN_REQUIRED,
TTL URL cache with in-flight dedup, instance fallbacks (Invidious
yt.chocolatemoo53.com first). Songs search: WEB_REMIX +
`EgWKAQIIAWoMEA4QChADEAQQCRAF`, musicResponsiveListItemRenderer only,
drop non-ATV / non-Song typed items.

### Theme (`lib/core/theme/sonata_theme.dart`)
`buildSonataTheme({required Brightness brightness, required Color seed, DynamicSchemeVariant variant, double contrastLevel, bool amoled, SonataShapePreset shape}) → ThemeData`
+ `SonataTokens` ThemeExtension (radii, spacing, tile metrics).
Type scale standard/emphasized/compact/large; Arabic: letterSpacing 0,
lineHeight +0.15. Use `package:flutter/material.dart` only.

### AI agent (`lib/data/agent/agent.dart`)
```dart
class SonataAgent {
  // config: endpoint?, apiKey?, model  -  from secure storage; null endpoint
  // = fully local mode (offline planner + tools, no network).
  Future<List<Track>> buildMix(String prompt, {int? targetMinutes});
  Stream<AgentEvent> chat(String message); // tool calls streamed to UI
}
```
Tools the agent may call: `search_library(query)`, `queue_add/shuffle/clear`,
`play_pause/next/previous`, `explain_pick(track)`. Every tool is local and
auditable in the chat UI (tool-call cards). Local planner (TF-IDF + intent,
EN/AR) is always available offline and is the default tier-0.

## Waves

- **N0 Scaffold** (this commit): template + deps + manifest + this doc.
- **N1 Foundation** (parallel agents): theme system, audio engine,
  Drift+Track+repositories, YouTube client. Each with unit tests.
- **N2 Shell + Library**: navigation shell, Home, Library (list/grid/
  search), MediaStore scan wiring, artwork pipeline.
- **N3 Player**: layouts (classic/immersive/lyrics-first/video/minimal),
  waveform seekbar, queue UI, lyrics karaoke, chapters, Sound screen
  (EQ presets/loudness/ReplayGain/speed/pitch), transitions engine.
- **N4 Agent + Studio**: agent chat UI, DJ mode, mix building, explanations.
- **N5 Sources**: Subsonic/Jellyfin/Archive/Radio browse+play, downloads.
  _(Done incl. downloads to Music/Sonata with progress UI; verified
  on emulator.)_
- **N6 Surfaces**: widgets, QS tiles, TV polish, notifications customization.
  _(Home widget done with documented click-action limitation; QS
  tiles/custom notifications not done; TV verified on TV image.)_
- **N7 Audiophile**: parametric EQ UI, per-output profiles, AutoEQ import,
  per-pair transitions UI, hi-res output info.
  _(AutoEQ import done  -  APO profiles fitted onto device bands;
  per-pair transitions UI done. Parametric-per-output/hi-res info
  not done: the platform EQ is fixed-band.)_
- **N8 Innovation**: Context Modes, taste learner, repair-bot (MBIDs),
  animated covers, audiobook mode.
  _(All but repair-bot done; `mbids` column reserves room for it.)_

Release discipline: arm64 split APK only (~40MB), R8 on with keep-rules,
analyze + full tests + emulator smoke (playback, Auto browse, YT play,
TV launch) before every publish.
