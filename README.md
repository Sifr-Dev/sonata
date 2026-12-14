# Sonata

**A listening room for your own music — with independent streaming, live radio, and an AI conductor.**

Sonata is an Android-first, offline-first music player built with Flutter. It indexes the music already on your phone (complete with embedded artwork and tags), plays it without any network connection, and adds full-length Internet Archive recordings, YouTube Music with in-app audio and video, your own Subsonic/Jellyfin servers, internet radio, synchronized lyrics, an editable queue, a real waveform seekbar, listening statistics, and an AI Studio that turns natural-language requests into playable mixes from *your own library*.

The interface is stock Google Material 3 (`package:flutter/material.dart`, no widget kit) with system typography plus bundled Noto families, dynamic color derived from artwork, full light/dark/AMOLED modes, and English/Arabic layouts with RTL support. The lyre emblem is original artwork generated in-repo (`assets/images/lyre.png`).

## Screenshots

| Welcome | Home | Now playing |
| --- | --- | --- |
| ![Welcome](docs/screenshots/welcome.png) | ![Home](docs/screenshots/home.png) | ![Now playing](docs/screenshots/player.png) |

| Library | Discover | Studio |
| --- | --- | --- |
| ![Library](docs/screenshots/library.png) | ![Discover](docs/screenshots/discover.png) | ![Studio](docs/screenshots/studio.png) |

## Why Sonata

- **Your files, played properly.** Android MediaStore indexing with incremental updates (the app asks for media access before scanning), embedded cover art, album/artist/folder/year browsing, in-app metadata editing that can write real ID3 tags back into MP3/FLAC files (with all-files access), M3U/M3U8 playlist import (Library → upload button; entries match by path → filename → artist/title, stream URLs become radio tracks), and full offline playback through a persistent background media session (notification + lock-screen controls verified with `dumpsys media_session`).
- **A queue you control.** Named queues, drag to reorder, play next, insert, remove, search-to-jump, follow-current — and the queue is restored after a force-stop. Shuffle is queue-level (the audio fork's shuffle throws on concatenating sources, so Sonata owns it) and visibly restores order when toggled off.
- **Sound tools.** Android equalizer with per-band gains and presets, loudness enhancer, ReplayGain (track/album), speed/pitch, skip-silence, A–B loop points, per-pair transitions with curves, Context Modes (sleep wind-down, workout cadence matching, driving preset), and a sleep timer.
- **Waveform seekbar & bookmarks.** A real decoded waveform for device tracks drives the seekbar (seeded fallback for streams); bookmark any moment from the player.
- **Lyrics that keep time.** Synced/word-timed/plain lyrics from LRCLIB, cached on-device, tap any line to seek.
- **A listening journal + taste.** Play counts and history charts, plus an on-device taste learner (genre/artist affinity, tempo, novelty) powering an explainable "For You" shelf on Home.
- **Discovery beyond your folder.** One paginated Discover tab over four sources: YouTube Music (strict Songs scope — official tracks only, with duration/mix guards), the Internet Archive's public-domain recordings, live radio from Radio Browser, and your own OpenSubsonic or Jellyfin server (connect in Settings). YouTube playback resolves through a warmed Innertube session with client rotation (VisionOS → Android VR) and Invidious/Piped fallbacks; tapping a song plays after resolving just that track, the rest swap in from the background.
- **Studio (AI).** Describe a mood or duration ("45 minutes of quiet piano before 1950"). Your own OpenAI-compatible endpoint/key (Settings, stored in secure storage) gets first refusal; an on-device planner answers keyless/offline. Matching and ordering always happen locally, so results are real playable tracks and only your prompt text ever leaves the phone.
- **Cast & TV.** DLNA casting to MediaRenderers on your network (streamed tracks), animated album covers (`anim/<album>.mp4` beside your music, looping in immersive layouts), and an Android TV leanback shell with D-pad navigation.
- **Bilingual by design.** English/Arabic interface with RTL layouts (player/queue/sound strings are the remaining localization backlog).

## Optional cloud

None required. Sonata has no account system: backups are local and encrypted (password-protected `.sonatabak` export/import in Settings), and listen scrobbling to ListenBrainz/Subsonic is opt-in.

## Architecture

```
lib/
  main.dart            bootstrap: DB, prefs, AudioService.init, router + onboarding guard (/tv dispatch)
  tv_main.dart         Android TV entrypoint (shared engine, leanback route)
  state.dart           shared Dio transport + catalog facade providers
  core/
    providers.dart     Riverpod graph: settings/profile, collection scan, shelves, artwork cache
    theme/             stock Material 3 theme factory (9 scheme variants), tokens, motion
    errors.dart        Failure enum + DioException→message mapping
  domain/
    track.dart         unified Track model (device / YouTube / Archive / radio / server)
    chapters.dart      SponsorBlock segments/chapters, taste.dart learner, animated_art.dart
  data/
    db/                Drift schema v2 (normalized tracks, FTS5, transitions, color memory)
    catalog/           Internet Archive, Radio Browser, OpenSubsonic clients + facade
    youtube/           warmed-session Innertube client (strict Songs, rotation, fallbacks)
    jellyfin.dart      Jellyfin client + secure-store config
    agent/             in-house OpenAI-compatible agent + offline local planner
    cast/              DLNA discovery/control (SSDP/SOAP)
    import/m3u.dart    M3U/M3U8 parser + library resolver
    backup.dart        encrypted local backup, scrobble.dart scrobbling queue
  audio/
    engine.dart        PlaybackEngine contract (no fork types leak out)
    conductor.dart     queue, shuffle, transitions, sound, session restore, media-session publishing
    just_audio_engine.dart  MSOB7YY fork adapter (audio + video + effects)
  ui/
    shell/             go_router shell, onboarding guard, Welcome (validated Form)
    home/ library/ discover/ player/ studio/ settings/ profile/ widgets/
android/               MainActivity (MediaStore scan, TagLib writes, waveform), TvActivity
```

### State management: why Riverpod

State flows one way: platform/Dio services → repositories → Riverpod notifiers → widgets; playback commands go through `Conductor`, the single audio handler shared by the UI and Android's media session. Riverpod was chosen because it is compile-safe (no build-context lookups), natively supports the async/scan/search flows this app is built on (`AsyncNotifier` for the collection, `FutureProvider.family` for per-track lyrics/artwork), keeps test overrides trivial (the widget tests override `catalogProvider` and `prefsProvider` directly), and needs no code generation. Networking lives in service classes (`YoutubeClient`, `ArchiveClient`, `RadioClient`, `SubsonicClient`, `JellyfinClient`, `Catalog`) behind providers — widgets never call Dio directly.

### Packages of note

| Package | Role |
| --- | --- |
| `flutter_riverpod` | state management (see above) |
| `go_router` | navigation + onboarding redirect guard, data passing via extras/path params |
| `dio` | all HTTP (YouTube, Archive, Radio, Subsonic, Jellyfin, LRCLIB, agent) |
| `drift` + `sqlite3` | normalized local DB, FTS5 search |
| `just_audio` / `audio_service` (pinned MSOB7YY forks) | audio+video engine, background media session, Android Auto |
| `flutter_taglib` (pinned fork) | reading embedded tags/artwork |
| `shared_preferences` | settings/profile/session persistence |
| `flutter_secure_storage` | API keys, server credentials, scrobble tokens |
| `file_picker` | backup + M3U import/export |
| `cryptography` / `crypto` / `archive` | encrypted backup format |

## Build & run

Requires Flutter 3.50+ (Dart 3.14) and JDK 17+ (the current environment uses JDK 25 for release lint).

```bash
flutter pub get
flutter analyze
flutter test
flutter run                                   # Android device/emulator
flutter build apk --release --split-per-abi   # release splits (arm64 asset is the published one)
```

Optional integrations are entered on-device (Settings → AI provider / servers); no secrets live in the repo and no build-time keys are required. Release builds use R8 minification with bridge keep-rules (`android/app/proguard-rules.pro`).

## Honest limitations & roadmap

- YouTube playback uses a warmed Innertube session (visitor data + cookies) with automatic client rotation (VisionOS → Android VR), session reset on bot-wall responses, and instance fallbacks. A minority of videos may still be restricted by YouTube and show a retry state. In-app video covers device video files and YouTube (resolved audio paired with the video surface). Sonata is Android-first; desktop builds are not shipped.
- Until the header-proxy cleartext allowance (loopback only, `network_security_config.xml`) media playback of header-carrying streams is impossible on Android — that allowance is required and shipped.
- DLNA casting covers streamed tracks; casting local device files needs a LAN file server (follow-up), and Chromecast is not implemented.
- Native tag writing covers MP3 (ID3v2.3) and FLAC (Vorbis comments: composer, BPM, track/disc, ReplayGain) and needs all-files access for MP3s; other formats keep library-index edits.
- Physical-device verification is still pending for TV D-pad flow, DLNA against a real renderer, and animated-cover playback.
- The release APKs are signed with the debug key; use your own upload keystore for store publication.

## License

GPL-3.0 License (see `LICENSE`).

