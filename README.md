# Sonata

**A listening room for your own music — with independent streaming, live radio, and an AI conductor.**

Sonata is an Android-first, offline-first music player built with Flutter. It indexes the music already on your phone (complete with embedded artwork and tags), plays it without any network connection, and adds full-length Internet Archive recordings, YouTube Music with in-app audio and video, your own Subsonic server, internet radio, synchronized lyrics, an editable queue, a real waveform seekbar, listening statistics, and an AI Studio that turns natural-language requests into playable mixes from *your own library*.

The lyre emblem is original artwork drawn by code (`art/lyre.svg`, `art/plates.py`). The interface uses standard Material 3 theming with system typography, dynamic color derived from artwork, full light/dark/AMOLED modes, and complete English/Arabic RTL layouts.

## Screenshots

| Welcome | Home | Now playing |
| --- | --- | --- |
| ![Welcome](docs/screenshots/welcome.png) | ![Home](docs/screenshots/home.png) | ![Now playing](docs/screenshots/player.png) |

| Library | Discover | Studio |
| --- | --- | --- |
| ![Library](docs/screenshots/library.png) | ![Discover](docs/screenshots/discover.png) | ![Studio](docs/screenshots/studio.png) |

## Why Sonata

- **Your files, played properly.** Android MediaStore indexing with incremental updates, embedded cover art, album/artist/folder/year browsing, in-app metadata editing that can write real ID3 tags back into MP3 files (with all-files access), and full offline playback through a persistent background media session (notification + lock-screen controls verified with `dumpsys media_session`).
- **A queue you control.** Drag to reorder, play next, insert into the queue, remove, undo-free live editing without restarting the current song — and the queue, track and position are restored after a force-stop.
- **Android Auto.** Browse tree (Recently played / Favourites / All device music / playlists) served through the media session, with play-from-car support for device files, radio, server and YouTube tracks.
- **Sound tools.** Android equalizer with per-band gains and presets (Rock, Pop, Jazz, Classical, Bass boost…), loudness enhancer, ReplayGain, speed and pitch control, skip-silence, shuffle, repeat-one/all, A–B loop points, fade on pause/resume, BPM-aware smart crossfade on automatic advance (whole-bar fades when tempos match), and a sleep timer.
- **Waveform seekbar & bookmarks.** A real decoded waveform for device tracks drives the seekbar (seeded fallback for streams); bookmark any moment from the player and jump back to it from the Recording screen.
- **Lyrics that keep time.** Synced/word-timed/plain lyrics from LRCLIB, cached on-device, tap any line to seek.
- **A listening journal.** Listening time, play counts and most-played charts (7d / 30d / year / all time), a wrapped-style summary (peak listening hour, top genre, hourly chart), recorded only after a real three-second session.
- **Discovery beyond your folder.** Four sources behind one paginated interface: the Internet Archive's public-domain recordings (full-length, e.g. MusOpen classical), YouTube Music search with in-app audio playback and video (InnerTube resolution with Piped/Invidious fallbacks), your own OpenSubsonic personal server (Navidrome, Gonic…), and live radio from Radio Browser.
- **Studio (AI).** Describe a mood or duration ("45 minutes of quiet piano before 1950"). A layered planner turns it into search terms + constraints: your own OpenAI-compatible endpoint (Settings) → a developer key baked in at build time (NVIDIA NIM or Gemini) → an anonymous endpoint that needs no key → an on-device keyword planner. Matching and ordering always happen locally, so results are real playable tracks and only your prompt text ever leaves the phone.
- **Bilingual by design.** Complete English/Arabic interface with RTL layouts, using platform typography for both scripts.

## Optional cloud

Sonata works fully without an account. Optional cloud backup uses Firebase (project `sonata-bf99d`): email or Google sign-in from Settings, with playlist backup/restore to Firestore (online recordings only; device files never leave the phone).

## Architecture

```
lib/
  main.dart            bootstrap: DB, prefs, AudioService.init, router + guard
  state.dart           Riverpod graph: settings, collection, shelves, discovery, lyrics
  domain/track.dart    unified Track model (device / YouTube / Archive / radio / server), preview vs full-length rules
  domain/verse.dart    synced-lyrics parser
  data/library.dart    SQLite library (tracks, playlists, listens, lyric cache)
  data/catalog.dart    Dio services: Internet Archive, YouTube Music, Subsonic server, Radio Browser, LRCLIB
  data/studio.dart     layered AI planners (custom endpoint → developer NIM/Gemini → anonymous → local) + arrangement rules
  data/cloud.dart      Firebase backup via generated FlutterFire options (project sonata-bf99d)
  audio/conductor.dart forked just_audio + audio_service bridge (one unified audio/video engine), equalizer, queue edits, crossfade
  ui/                  welcome, browse (home/discover), library, player, studio, settings, music, style
android/.../MainActivity.kt
                       MediaStore scan + permission + embedded-cover extraction, waveform decoding, MP3/FLAC tag writing
art/                   reproducible original artwork (lyre.svg, plates.py)
```

State flows one way: platform/Dio services → SQLite/Riverpod notifiers → widgets. Playback commands go through `Conductor`, the single audio handler shared by the UI and Android's media session.

## Build & run

Requires Flutter 3.50+ (Dart 3.14) and JDK 17+ (the current environment uses JDK 25 for release lint).

```bash
flutter pub get
flutter analyze
flutter test
flutter run                                   # Android device/emulator
flutter build apk --release
```

Optional integrations are injected at build time — no secrets live in the repo:

```bash
# Developer AI keys baked into your own build (app users never enter a key)
flutter run --dart-define=NIM_API_KEY=...   # or --dart-define=GEMINI_API_KEY=...

# Firebase is preconfigured via lib/firebase_options.dart (FlutterFire CLI).
# To point at another project: flutterfire configure --project=<id> --android-package-name=app.sifrmusic.sonata
```

`firestore.rules` are deployed to sonata-bf99d. A custom AI endpoint/key can be entered in **Settings → AI provider** and is stored in secure storage on-device.

## Honest limitations & roadmap

- Legacy Audius tracks already in saved queues still play, but Audius is no longer a browse provider.
- Radio streams depend on third-party station uptime; HTTP-only stations are excluded for Android cleartext policy.
- YouTube playback uses a warmed Innertube session (visitor data + cookies) with automatic client rotation (VisionOS → Android VR), session reset on bot-wall responses, and instance fallbacks. A minority of videos may still be restricted by YouTube and show a retry state. In-app video covers device video files and YouTube (video stream paired with resolved audio). Sonata is Android-first; desktop builds are not currently shipped.
- Native tag writing covers MP3 (ID3v2.3) and FLAC (Vorbis comments: composer, BPM, track/disc, ReplayGain) and needs all-files access for MP3s; other formats keep library-index edits.
- The release APK is signed with the debug key; use your own upload keystore for store publication.

## License

GPL-3.0 License (see `LICENSE`). Original artwork in `art/` is part of this repository.
