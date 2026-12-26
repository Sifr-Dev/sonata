# Sonata  -  Restructure & Surpass-Namida Plan

Status: v0.8.4 (2026-12-14). Owner: Sifr-Dev. License: GPL-3.0.
This plan merges six audits: Namida feature inventory, PixelPlayerOSS code audit,
Sonata architecture audit, competitor innovation survey, UI-customization
research, and Flutter-architecture options research.

## 0. Positioning

Sonata already matches the YouTube-client feature table (local files, YT Music
audio+video via warmed Innertube, Subsonic, Archive, radio, waveform,
bookmarks, smart crossfade, EQ presets, SponsorBlock/RYD, wrapped stats,
keyless layered AI Studio, Android Auto, Firebase backup, EN/AR).

The wedge over Namida is not another source  -  it is:

1. **Queue/rule intelligence over your own library**  -  multiple persistent
   queues, a deterministic smart-playlist rule engine (Namida's strongest
   feature; ours ships free, theirs is partly membership-gated), offline NLP
   mixes that need no network at all.
2. **Social sync**  -  Listen Together rooms, casting, scrobbling, LAN sync.
3. **Lyrics & canvas studio**  -  word-timed karaoke everywhere, translation/
   romanization, share-line images, animated covers.
4. **Deepest-in-class customization**  -  versioned theme profiles (safe JSON),
   9 Material scheme variants, shape/type/density tokens, layout variants,
   gesture mapping, per-instance widgets.
5. **Context Modes** (novel): sleep wind-down (BPM/loudness descent), workout
   cadence matching, driving UI, departure packs  -  built on the existing BPM
   and queue engine.

Non-goals (for now): signed-in YouTube account actions, BotGuard PO-token
generation, Melos monorepo, third-party skin apps, desktop parity beyond the
existing Linux build.

## 1. Target architecture

Single Flutter package, feature-first (no Melos until >15–20k lines or a
second maintainer). Arrows point one way:

```
UI (features/*/presentation)
  → feature notifiers (@riverpod, pilot then rollout)
  → repository interfaces
      → Drift DB (background isolate, normalized + FTS5)
      → Catalog providers (Archive / InnerTube / Subsonic / Radio, Dio+cache)
      → StreamResolver (warmed session, client rotation, TTL cache, dedup)
      → secure storage / prefs (typed repositories)
PlaybackEngine interface ← Conductor adapter ← audio_service handler
Native (Kotlin): MediaStoreScanner / TagWriter (crash-safe) / WaveformDecoder / CoverProvider
```

Key moves, in dependency order:

- **Split god files (move-only):** `player.dart` (997) → player/mini/seek/
  sound/queue/lyrics/watch screens; `music.dart` → tile/cover/options/
  recording/metadata-form; `settings.dart`, `library.dart` UI similarly.
  Conductor free functions → `audio/auto_browse.dart`, `audio/crossfade_math.dart`.
- **Contain extractions:** `SponsorBlockSkipper`, `ListenTracker`,
  `StreamResolver` interface (TTL cache + in-flight dedup; today the URL
  cache has no TTL and three separate `YoutubeStreams` instances exist),
  one shared Dio/Innertube instance lists config, typed `SettingsRepository`
  replacing scattered SharedPreferences keys.
- **Fix latent bugs found by audit:** complete `Track.copyWith` + `==`/`hashCode`
  (metadata edits currently zero `path/file/bitrate/sampleRate/replayGainDb`);
  cloud restore filter mismatch (backup writes YouTube/server tracks, restore
  drops them); Firestore single-doc 1 MiB ceiling → per-playlist docs or
  local encrypted backup (Wave 4).
- **Drift shadow DB:** normalized `tracks` columns promoted out of the JSON
  blob (`raw_json` kept during transition), `lists/list_entries/listens/
  lyrics/bookmarks`, FTS5 external-content (`unicode61 remove_diacritics 2`),
  Arabic-aware normalization (beat PixelPlayer's unicode61). Import from the
  untouched sqflite DB in resumable chunks, verify counts, keep old file one
  release as rollback. Then repositories serve `watch()` streams; notifiers
  codegen rollout feature-by-feature.
  _Superseded:_ the rebuild scrapped the sqflite store outright (no
  dual-write soak, no legacy import  -  upgrading ≤0.9.7 users keep
  onboarding state but re-index from MediaStore; orphaned playlists/
  listens/ratings from the old DB are not carried over). A leftover
  v2 `sonata.sqlite` is handled by an onUpgrade downgrade-recreate
  (`app_db.dart`) so those installs still open.
- **Scan pipeline:** diff MediaStore `modified`/generation *before* TagLib
  (today enrichment runs over everything first), batched TagLib (25–50,
  bounded concurrency) with isolate parse stage, ContentObserver + generation
  snapshots, defer-while-playing. Artwork extracted once to files (hash-named,
  LRU 200–500 MB) instead of 720px re-fetch per row; waveform peaks persisted.
- **Playback decomposition (last, highest risk):** `PlaybackEngine` interface
  wrapping `AudioPlayer`; Conductor → controller + `QueueStore` +
  `CrossfadeController` + `MediaSessionHandler`. Typed `PlaybackState`
  carrying `Failure` replaces `bool failed` and the rebuild-everything
  revision stream. `start()` resolves the tapped track first and plays
  immediately; remaining queue resolves lazily (today it resolves *every*
  YouTube item up-front  -  first-play latency and failure coupling).
- **Hardening:** CI (format/analyze/test/build), fork SHA pinning + diff docs,
  staged R8 re-enablement (shrink → minify with keep rules → device verify),
  upload keystore, Alchemist goldens (CI mode), fake repositories over mocks,
  `dio_cache_interceptor` chain + sized image cache.

## 2. Feature waves (each shippable, versioned)

### Wave 0  -  Hardening & data-safety (v0.8.5)
- CI workflow; pin fork SHAs; `docs/FORKS.md`.
- **Crash-safe tag write-back** (PixelPlayer P0): staged copy + recovery
  record + fsync-before-truncate + resume-on-launch in Kotlin. Current
  writers truncate in place  -  real data-loss hazard.
- `Track` equality + complete `copyWith`; metadata-form field-loss fix.
- Cloud restore filter fix.

### Wave 1  -  Library core (v0.9.0)
- Drift migration (above) behind repositories; FTS5 search (prefix tokens,
  LIKE fallback, debounce + history); fuzzy settings search.
- Incremental MediaStore sync (ContentObserver + generation), diff-before-
  TagLib scan, artwork-on-disk pipeline, persisted waveform peaks.
- Folder rules pro: volume roots, include/exclude UI, locate-playing-song.
- Analyzer additions: `ANALYZE_RHYTHM` writes BPM/key to tags (background);
  fake-lossless flagging as smart-playlist source.

### Wave 2  -  Intelligence: queues, rules, mixes (v0.9.x)
- **Multiple persistent named queues**, each with own position/shuffle;
  queue archive; repeat-N; stop-after-track; insert-after-latest;
  ask-before-replace; queue search-to-jump.
- **Smart playlists v1** (pure Dart engine): All/Any groups; text/number/
  date/condition rules over listens, rating, dates (incl. weekday/clock
  compare-by-parts + Now-relative), Per-aggregation, limits/sorts,
  Random(Daily); builtins (Forgotten Favorites ≥30d, New Gems ≤2 plays,
  Top Played, Rediscoveries); pin to Home; export snapshot to M3U.
- **Smart Search** reusing the rule engine one-shot.
- **Offline NLP mixer** as Studio tier 0 (ahead of LLM chain): TF-IDF index,
  mood synonyms, negation, concept table, relevance-band ranker with
  freshness/diversity; energy+length controls; save as playlist/smart mix.
- Deterministic Home mixes (hour-of-day "Now Ago", Lost Memories,
  co-listening companions) complementing AI Studio.

### Wave 3  -  Lyrics Studio (v0.10.x)
- Word-timed model (`SyncedLine{words, translation, romanization, voice,
  background}`); parsers: enhanced LRC, Kugou, TTML→enhanced, Lyricsfile
  YAML; source priority embedded > sidecar `.lrc` > LRCLIB with scored
  candidates + rate limit; KuGou second source; U+FFFD damage repair.
- Picker (all candidates, mark active, embed, ignore-source), romanization
  for ZH (pinyin table) / KR (Hangul decomposition) in Dart, JA via native
  tokenizer later; translation-under-line formats; duet voices; breakdown
  dots/fades.
- Editor lite → full: tap-sync, word-span timing, waveform strip aids,
  stretch/offset tools, draft autosave, save to `.lrc`/embed.

### Wave 4  -  Sync, backup, social (v0.10.x–0.11.x)
- **Encrypted modular local backup** (Pixel `.pxpl` pattern, clean-room):
  ZIP + manifest sha256 per module, optional AES-256-GCM/PBKDF2-210k,
  selective sections (playlists, settings, favorites, lyrics, transitions,
  stats, EQ, bookmarks), restore with relinking.
- **Scrobbling:** ListenBrainz (+ custom endpoint/Maloja), Subsonic
  play-reporting/star sync, offline queue (cap 3000), threshold rules.
- **Import hub:** Spotify/Last.fm/ListenBrainz/Apple exports, YT Takeout
  (history/liked/playlists/subs), rival-client backups read on-device;
  selective import with pre-import backup + remove-by-source undo.
- **M3U two-way sync:** checkpoint planner (EXPORT/IMPORT/CONFLICT),
  SAF tree grant (small Kotlin helper), debounced + periodic.
- **Listen Together v1:** Firebase rooms (host controls, guest permissions,
  chat/reactions lite, taste-overlap score), local-LAN room without account.
- **LAN device sync (later in wave):** paired, fingerprint matching,
  category toggles, merge semantics (Namida-pattern, clean-room).

### Wave 5  -  Sources & surfaces (v0.11.x)
- Server offline downloads (Subsonic first: state machine, `.part`→rename,
  attempt fencing, transparent local resolve), then Jellyfin sync;
  WebDAV/SAF folders as library sources.
- **Casting:** Chromecast first, DLNA second (FCast later).
- YT downloads + cache tiers (VIP/High/Normal/Low): parallel tasks,
  SponsorBlock chapter-split file ops as stretch.
- Widgets: Glance 3 buckets (Kotlin) + `home_widget` bridge, QS tiles
  (Shuffle All / Last Playlist), launcher icon aliases.
- Android TV surface (Flutter-friendly) after widgets.

### Wave 6  -  Customization engine (v0.11.x, parallelizable with Wave 5)
- `SonataProfile` v1 JSON (enum/number/bool/hex only  -  safe to share):
  color (mode, seed source manual/artwork/wallpaper/brand, all 9
  `DynamicSchemeVariant`s, contrast, artwork scope app/player/mini/off,
  AMOLED full ramp, per-album color memory table), shape presets + radius
  multiplier via `SonataTokens`, type scales (emphasized = M3E weights),
  interfaceScale-via-density, density, Arabic spacing rules.
- Layouts: now-playing classic/immersive/lyrics-first/video-first/minimal;
  player backgrounds; grid extent/square/staggered; tile fields/rows;
  configurable player action row.
- Gestures: logical-direction dispatch table (`surface.gesture → actionId`),
  artwork/miniplayer/track-tile (Dismissible) defaults = today; RTL-safe.
- Profiles: presets gallery, save/import/export/share
  (`sonata-theme-*.json`), live preview swatches. Lockscreen copy stays
  honest: system-styled, ≤2–3 custom media buttons if fork audit allows.

### Wave 7  -  Audiophile depth (v0.12.x, gated on fork work)
- ReplayGain proper: track+album modes, preamp, crossfade-aware apply.
- Per-item Sound Control presets (EQ/speed/pitch/volume bundle) + per-output
  device binding; AutoEQ/APO import-export for system EQ.
- Per-pair transition rules (pair → playlist → global) + curve choices,
  on top of the existing dual-player/smart-BPM planner.
- Parametric EQ (fork AudioSink biquads) and bit-perfect USB exploration  - 
  only when touching the just_audio fork anyway; needs DAC test hardware.

### Wave 8  -  Innovation (v0.12.x+, research-grade items marked)
- **Context Modes:** sleep wind-down, workout cadence (Health Connect),
  driving UI, departure offline packs (storage-aware auto-cache).
- **Taste learner v1:** on-device heuristics from skips/likes/replays with
  explainable picks ("because you replay low-BPM evenings"); embeddings v2
  later.
- **Library repair-bot:** MusicBrainz lookup (fill-missing-only, store
  MBIDs), AcoustID fingerprint proposals, batch-apply with undo; ratings
  (0–100, file-native scales) + moods/tags taxonomy as first-class fields.
- **Animated covers/Canvas-lite:** local `anim/<album>.mp4` convention +
  artwork-motion in player; chapters system (embedded/YT) with seekbar gaps.
- Audiobook/podcast mode (chapters, resume, per-queue speed)  -  fits
  Archive spoken word.
- Research-grade: stem separation, emotion-aware playback, generative
  canvas, Wear OS companion, code-extension ecosystem  -  revisit annually,
  promise nothing.

## 3. Execution model

- **Swarm:** research/audit via explore+general agents; implementation via
  worker1–6 on *disjoint file sets* per wave, no commits from workers  - 
  main session integrates, runs analyze+test, emulator-smokes, then commits.
- **Gates per wave:** `flutter analyze` clean, `flutter test` green (+ new
  tests in wave-specific files), emulator smoke (playback/Auto/YT spot
  checks), release build, changelog in release notes.
- **No big-bang rewrites.** Every phase ships. Old DB file kept one release
  after Drift cutover. Fork changes land behind interfaces.
- **Verification debt acknowledged:** Google sign-in completion and YT
  account features require a physical GMS device (user-verified); emulator
  AOSP cannot complete them.

## 4. Risks

| Risk | Mitigation |
|---|---|
| Drift migration data loss | Shadow DB + chunked import + count checksums + fixture tests + keep old file |
| Git-fork drift (3 MSOB7YY forks on branch refs) | SHA pinning (Wave 0), diff docs, weekly upstream-compat CI build |
| R8 breaks audio_service state (why minify is off today) | Staged shrink→minify with keep rules + device playback verification |
| Google escalates Innertube bot-wall (PO-token) | Rotation + reset + instance fallbacks today; BotGuard is a tracked research item, not a promise |
| Scope creep (Namida does everything) | Waves are independently shippable; P2 audiophile/social-depth items gated on hardware/audience signals |
| Worker swarm file conflicts | Disjoint ownership per wave, named test files, main-session integration only |
