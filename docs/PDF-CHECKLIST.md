# PDF checklist adjudication (vs `Flutter Final Project Requirements.pdf`)

Status as of the Beta build. **PASS** = done and verified in tree/tests;
**FAIL (accepted)** = deliberately not done, decision recorded;
**NOT VERIFIED** = implemented, device evidence missing.

## Mandatory requirements

| Item | Verdict | Evidence |
|---|---|---|
| 3–4+ screens, go_router, data passing, redirect guard | PASS | 9 routes + shell branches; onboarding redirect; `/lyrics` receives `state.extra` track; `/shelf/:name` param |
| Row/Column/Stack/ListView/GridView, no overflow | PASS | Used throughout; grids bounded by max-extent/column-count helpers |
| Form + TextFormField + GlobalKey<FormState> + validation | PASS | Welcome name form (widget-tested); Jellyfin/Subsonic connect forms validate |
| dio networking, fromJson models, service classes, pagination | PASS | Archive/Radio/Subsonic/Jellyfin/YouTube/LRCLIB clients; Discover infinite scroll; DioException→message mapping in `core/errors.dart` |
| Loading/error/empty states + retry | PASS | Home/Library/Discover/Lyrics/Queue/Player states; Discover error+Retry widget-tested |
| shared_preferences persistence | PASS | Profile/onboarding/scan/settings/session keys |
| Centralized theming | PASS | `buildSonataTheme` from profile; zero hardcoded `Color(0x…)` in `lib/ui` |
| Assets registered + `Image.asset` | PASS | Lyre on Welcome, launcher/adaptive icons, TV banner; Noto fonts registered |

## Bonus items

| Item | Verdict | Evidence / decision |
|---|---|---|
| AI integration | PASS | In-house agent: any OpenAI-compatible endpoint/key (secure storage) + keyless offline local planner; drives real playback |
| Firebase | **FAIL (accepted)** | Deliberately absent since the rebuild: no account system. Substituted by local encrypted backup (`.sonatabak`) + opt-in ListenBrainz/Subsonic scrobbling. README no longer claims Firebase. Re-adding means `flutterfire configure` + auth deps  -  a product decision, not scheduled |
| Localization EN/AR | PASS | Core screens incl. player/queue/sound/lyrics cluster localized; `ReplayGain` and brand names intentionally literal |
| Dark mode | PASS | System/light/dark + AMOLED |
| Pull-to-refresh | PASS | Home, Library, Discover |
| Animations/Hero | PASS | Hero artwork transitions, staggered shelves, layout-specific player motion |
| Custom fonts | PASS | Bundled Noto Sans + Noto Naskh Arabic (`pubspec.yaml` fonts) |
| Widget tests | PASS | Welcome validation + Discover error/Retry (`test/wave11_widget_test.dart`) |
| Clean architecture | PASS | `core/domain/data/audio/ui` layering; services behind providers |

## Legacy data (≤0.9.7 upgraders)

**DROPPED (user decision):** there is no legacy user base to ship to,
so no importer will be built. The rebuild scrapped the sqflite store;
upgrading installs keep onboarding state and re-index from MediaStore,
but old playlists/likes/listens/bookmarks/ratings do not carry over.
Crash-safety is handled: a leftover v2 `sonata.sqlite` is recreated
cleanly on open (downgrade handler + regression test).

## Hardware verification

| Surface | Verdict | Evidence |
|---|---|---|
| DLNA casting | NOT VERIFIED (hardware) | Protocol-verified locally: live test against a real UPnP MediaRenderer process (SSDP discovery, description, SetAVTransportURI/Play/Stop)  -  `SONATA_DLNA_LIVE=1 flutter test test/wave11_dlna_live_test.dart`. Local device files cast via `CastFileServer` (LAN HTTP + Range; live test byte-verifies a ranged fetch). Cast-start handoff implemented: renderer seeks to the local position between SetURI and Play, local playback pauses after a successful cast start, and stop-cast seeks local playback to the renderer position (resuming if it was playing)  -  live-verified (Seek `0:01:30` ordering). While casting, player/media-session transport (play/pause/seek/±10s/next/previous/queue-item) forwards to the renderer via `Conductor.attachCastSession` (UI + media-session state mirror the renderer; local engine untouched)  -  conductor-tested with a recording fake session. Manual renderer-address entry in the cast picker (`deviceFromDescriptionUrl`) bypasses SSDP: verified from the phone emulator against the host fixture via `10.0.2.2`  -  manual connect, cast start (SetURI+Seek+Play with a real googlevideo URL), and transport forwarding (media-key pause/play reached the renderer) all confirmed. Discovery hardened for real-world renderers: `ssdp:all` fallback pass (description-filtered) when the MediaRenderer-targeted search finds nothing, namespace-prefixed service parsing, and entity-unescaped control URLs. Native MulticastLock follow-up done: the `sonata/multicast` channel (`MainActivity.kt`) holds a reference-counted `WifiManager.MulticastLock` across discovery windows (new `CHANGE_WIFI_MULTICAST_STATE` permission; force-released in `onDestroy`), Dart acquires/releases around SSDP + mDNS collection (`lib/data/cast/multicast_lock.dart`, no-op off-device), sockets join 239.255.255.250 / 224.0.0.251, and SSDP NOTIFY advertisements are now consumed (`ssdpAdvertisement`: NT-matched `ssdp:alive` tracked, `ssdp:byebye` withdrawn  -  unit-tested alongside mock-channel lock-helper tests). Emulator logcat proof: concurrent DLNA + Chromecast passes logged `multicast lock acquire count=1/2 held=true`, fallback re-acquire, releases to 0; gated DLNA/CAST live tests still pass with the lock helper in the loop. No physical renderer tested. Chromecast sender now implemented (same `CastSession` interface/picker/transport forwarding as DLNA): hand-rolled DNS-SD discovery for `_googlecast._tcp` (QU unicast replies, compression-aware parser, PTR→SRV/TXT→A grouping, unit-tested with a crafted compressed packet) + CASTV2 over TLS (hand-rolled protobuf/framing codec in `lib/data/cast/castv2.dart`, Default Media Receiver launch flow CONNECT→GET_STATUS→LAUNCH→CONNECT→LOAD with position handoff, PLAY/PAUSE/SEEK/STOP with MEDIA_STATUS acks, 5s heartbeat PING/PONG, `getPosition` via GET_STATUS). Verified three ways: 9 unit tests (wire codec round-trips/partial frames, DNS grouping, scripted fake-transport session incl. already-running-app path); live test against a Python CASTV2/TLS fixture receiver (`SONATA_CAST_LIVE=1 flutter test test/wave11_chromecast_live_test.dart`  -  LOAD at 30s handoff, pause/seek-45s/position/resume/stop all asserted from the fixture log); and from the phone emulator app via manual `10.0.2.2:8009` entry against the host fixture  -  fixture recorded CONNECT/GET_STATUS/LAUNCH/CONNECT/LOAD (real resolved googlevideo URL) + heartbeats, player pause/play forwarded (PAUSE/PLAY), stop-cast produced GET_STATUS position poll + media STOP + receiver STOP. Manual entry in the picker accepts bare `host[:port]` for Chromecast or a DLNA description URL. Not yet verified against physical Chromecast hardware; mDNS discovery holds the native multicast lock and joins 224.0.0.251 (see DLNA paragraph above) |
| Android TV | PASS (TV image emulator) | API 36 `android-tv` x86_64 AVD (1920×1080): cold leanback launch → Albums grid populated by the bootstrap scan (after fixing channel registration: `TvActivity` now extends `MainActivity` so a cold TV launch registers `sonata/library`+`sonata/tags`  -  previously the scan silently failed with MissingPluginException and the grid stayed empty) → focused tile border → D-pad Enter starts playback and navigates to NowPlaying → Back returns with focus restored to the originating tile. Real TV hardware still unproven |
| Animated covers | PASS (emulator) | Seeded `anim/<Album>.mp4` played as the immersive background texture (frame-diff measured), loop plumbed to the fork; needs All-files access for direct reads |
| YouTube Music playback | PASS (emulator) | Tap→PLAYING ~1–3s; skip-next plays background-resolved tracks; strict Songs list verified clean on device |

## Core-player performance measurements (emulator, debug build)

Measured on the API 35 emulator with `-gpu host` (RTX 4060); the
SwiftShader renderer segfaulted three times under scroll load, so
gfxinfo/HWUI frame stats never accumulated Impeller frames  -  numbers
below come from `screenrecord` frame-interval analysis instead
(continuous Library flings, active window only):

- **Library scroll:** 406 frames, median 16.7ms, p90 17.8ms,
  p95 18.7ms, p99 21.3ms, max 33.4ms; 0.2% of intervals >33ms.
  Effectively locked 60fps in a *debug* build.
- **Home scroll:** initially p95 83ms with 37 intervals >50ms  - 
  caused by synchronous mixes+taste recomputation on every Home
  build plus the σ14-blurred hero repainting during scroll. Fixed
  by memoizing sections in `homeSectionsProvider` (recompute only
  when collection/history/shelves change) and wrapping the hero in
  a `RepaintBoundary`. After: p95 18.1ms, 0 intervals >50ms.
- **Queue scroll:** smooth paused (p95 18.0ms, 0 >50ms). While
  playing, naive whole-window stats show p95 83ms  -  bisected and
  attributed to a *measurement artifact*: the 6-track queue fits
  the screen, so after the flings settle the only frames produced
  are offscreen MiniPlayer progress repaints at the fork's ~12Hz
  position-tick cadence, which screenrecord captures as 83ms
  intervals. During the active-scroll window itself Queue-while-
  playing is smooth (p95 17.4ms, max 31ms, 0 intervals >50ms,
  identical on 2 and 4 cores). Bisects that changed nothing:
  MiniPlayer progress stubbed static, QueueView
  `playbackProvider` watch removed.
- **Library-while-playing attribution (bisected):** baseline
  p95 34ms / 9.6% >33ms (vs 18.7ms paused). Stubbing MiniPlayer's
  per-tick progress rebuild: p95 23.4ms / 2.7% >33ms (partial,
  within run variance). Additionally stubbing Conductor
  `_onPosition` per-tick work: p95 32.4ms / 3.3%  -  no further
  gain, so neither MiniPlayer ticks nor conductor tick handling
  is the dominant tax. Residual degradation is consistent with
  guest CPU contention (audio decode + screenrecord encode on a
  2-vCPU emulator). Both stubs reverted; no app-side offender
  found, no code change shipped on this evidence.
  **Profile-build re-measure:** Library-while-playing on a
  `--profile` build is smooth during actual scrolling
  (active window p95 18.0ms, 1.6% >33ms, max 84ms once)  - 
  matching the paused debug numbers. Remaining >40ms intervals
  cluster exclusively in the idle head and settled tail
  (position-tick repaints at ~12Hz filling static screenrecord
  time), i.e. debug-build overhead + capture artifact, not
  app-side jank. No fix shipped; nothing to fix.
- **Cold start → Home:** ~2.7s (incl. probe overhead);
  `am start -W` TotalTime 2841ms (debug build, to first frame).
  Profile build breakdown (temporary instrumentation, reverted):
  TotalTime 803–909ms, of which Dart bootstrap to first frame is
  only ~172–205ms (prefs load 22–119ms, `AudioService.init`
  72–131ms, runApp→first frame ~15–19ms); the remainder is
  process/engine start. No app-side stall worth restructuring  - 
  the debug number is JIT overhead, not app work.
- **Player-open transition:** Hero flight verified mid-animation
  (artwork flies from the miniplayer into the full player over
  the library; settled frame correct). Frame-interval stats in
  the transition window are dominated by settled-state sparse
  capture, not measurable jank.
- **Seek responsiveness:** tap at ~75% of the seekbar lands
  (position jumps to 51.6s of 64s) within one 0.45s poll.
- **Tap → PLAYING (local track):** ~0.9s after the
  play-before-sound reorder (was 1.14s).
- **Session restore:** phone cold start now restores the paused
  queue (was missing; only TV restored)  -  verified across
  force-stop/relaunch.

Caveat: emulator + host GPU ≠ real mid-range phones; treat as a
smoke signal, not a benchmark.

## Wave-plan remaining items (DESIGN.md N5–N8)

| Item | Verdict | Evidence |
|---|---|---|
| Downloads (N5) | PASS | `DownloadService` (atomic .part→rename, Failure-mapped errors) + track-menu Download with progress dialog; verified on emulator (YouTube track → 2.5MB file in Music/Sonata) |
| Home widget (N6) | PASS (limited) | RemoteViews now-playing widget + Conductor publish hook; provider registered and placed on the emulator launcher showing live title/artist/state and artwork. Play/pause and next actions consumed end-to-end (provider broadcast → MainActivity `widget_action` extra → `sonata/widget` channel → Conductor): verified by tapping the placed widget  -  pause, resume, and next all changed playback state in `media_session`. Artwork: Conductor fetches embedded art bytes for device tracks and downloads `track.art` for streamed tracks (YouTube/server), writes a cached temp file per track, publishes `widget_art_uri`, and clears it for art-less tracks  -  verified on device for both device art (rendered, cleared on track change) and YouTube thumbnails (Life Goes On → Chicago artwork changed correctly after serializing the publish order). Limitation: background-start restrictions may drop taps when the app is fully backgrounded |
| QS tile (N6) | PASS | `SonataTileService`: label/subtitle/icon/state refresh from the widget prefs contract on panel open; tap toggles playback via the `widget_action` bridge. Verified on emulator (added via `cmd statusbar add-tile`; tile showed live title/artist + pause icon; tap paused playback). Notification customization: PASS (restart-applied)  -  Settings → Playback toggles for ongoing notification, launcher badge, and stop-foreground-on-pause, persisted in prefs and read at `AudioService.init` via `sonataNotificationConfig` (ongoing forces stop-on-pause per the fork assert). Badge toggle verified on device (prefs persisted); changes apply on next app start by design |
| AutoEQ import (N7) | PASS | APO parser + RBJ response fitting onto device bands; Sound screen import saves+applies preset  -  verified on emulator (fitted gains persisted + applied globally) |
| Parametric EQ surface (N7) | PASS (fitted) | Sound screen "Parametric curve" editor: peaking filters (log-freq/gain/Q sliders, persisted to prefs) fitted onto device bands via the AutoEQ RBJ math; Apply writes global EQ gains. Verified on emulator (add filter → persisted; fit readout live; Apply changed global gains; Gain drag → +10dB persisted). True parametric DSP is impossible on the fixed-band platform EQ  -  this is the honest approximation. Per-output profiles also done (native route bridge auto-applies mapped presets on output change; wired/Bluetooth/USB/speaker rows in Sound, persisted, unit-tested). Hi-res output info now done: native `outputInfo` probe on the `sonata/audioRoute` channel (preferred output device's sample rates, PCM encodings → bits/float, channel masks → count, platform product name, output sample-rate property fallback) → `AudioOutputInfo` model (`lib/domain/output_info.dart`, tolerant parse + `describe()` formatting, unit-tested) → Sound screen "Audio output" section (device · route, format line, Refresh) with AR localization. Verified on the phone emulator: section rendered `Android SDK built for x86_64 · speaker` / `48 kHz` (emulator speaker exposes no bit-depth/channel info, so those parts are honestly omitted). |
| Repair bot (N8) | PASS | MBID extraction from the `mbids` room (bare/object/array shapes), MusicBrainz lookup (throttled, failure-tolerant), field-level diff proposals with confirm dialog, apply via repository upsert preserving enrichment. Unit-tested (8 tests incl. in-memory Drift apply); verified on emulator: seeded a wrong-metadata track with a real recording MBID → proposal dialog showed title/artist/album diffs → applied row reads `Never Gonna Give You Up / Rick Astley / Ten Years of Pop` |

## Whole-UI polish pass (comparative capture)

Captured Home/Library/Player/Queue/Sound/Settings/Discover in
light+EN and dark+AR on the phone emulator. One visible defect
found and fixed: Home mixes cards overflowed by 20px
(`BOTTOM OVERFLOWED BY 20 PIXELS` banner) when a mix title wrapped
to two lines  -  fixed by raising the shelf height 156→180.
Re-capture confirms the overflow is gone in both themes.
Dark+AR surfaces mirror correctly (RTL nav, right-aligned rows,
Arabic strings); light surfaces were clean (player hero/seekbar,
queue, sound sliders, settings, discover all render as designed).

## Release policy

One **Beta** release exists. **1.0 stable** ships only when the
revision is complete; no per-fix releases in between.
