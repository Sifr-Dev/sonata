# Sonata

**A listening room for your own music — with independent streaming, live radio, and an AI conductor.**

Sonata is an Android-first, offline-first music player built with Flutter. It indexes the music already on your phone (complete with embedded artwork), plays it without any network connection, and adds Deezer/iTunes previews, full-length Internet Archive recordings, internet radio, synchronized lyrics, an editable queue, listening statistics, and an AI Studio that turns natural-language requests into playable mixes from *your own library*.

All artwork in this repository is original: the engraved landscape plates and the lyre logo are drawn by code (`art/plates.py`, `art/lyre.svg`), and the typography follows the Sifr brand kit (Bricolage Grotesque, Manrope, JetBrains Mono, Noto Kufi Arabic — OFL, see `assets/fonts/OFL.txt`), and the interface uses the Sifr design tokens (paper/ink/ultramarine/verdigris/amber) with brand motion easings.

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
- **Android Auto.** Browse tree (Recent / Favourites / Device / playlists) served through the media session, with play-from-Auto support.
- **Sound tools.** Android equalizer with per-band gains, loudness enhancer, speed and pitch control, skip-silence, shuffle, repeat-one/all, A–B loop points, fade on pause/resume, seamless dual-player crossfade on automatic advance (plus fades on manual skips), and a sleep timer.
- **Lyrics that keep time.** Synced/word-timed/plain lyrics from LRCLIB, cached on-device, tap any line to seek.
- **A listening journal.** Listening time, play counts and most-played charts (7d / 30d / year / all time), recorded only after a real three-second session.
- **Discovery beyond your folder.** Five sources behind one paginated interface: Deezer charts/search, iTunes Search, the Internet Archive's public-domain recordings (full-length, e.g. MusOpen classical), YouTube Music search with in-app audio playback (InnerTube/Piped/Invidious resolution, Namida-style), your own OpenSubsonic personal server, and live radio from Radio Browser. Previews are labelled as previews in the player.
- **Studio (AI).** Describe a mood or duration ("45 minutes of quiet piano before 1950"). A layered planner turns it into search terms + constraints: your own OpenAI-compatible endpoint (Settings) → a developer key baked in at build time (NVIDIA NIM or Gemini) → an anonymous endpoint that needs no key → an on-device keyword planner. Matching and ordering always happen locally, so results are real playable tracks and only your prompt text ever leaves the phone.
- **Bilingual by design.** Complete English/Arabic interface with RTL layouts and Arabic type (Naskh) bundled alongside the Latin text face.

## Optional cloud

Sonata works fully without an account. The Firebase project `sonata-bf99d` is registered (Android app, Firestore database in europe-west1, security rules deployed); Settings gains optional email sign-in and playlist backup/restore to Firestore (online recordings only; device files never leave the phone). Enabling the Email sign-in provider is a one-time toggle in the Firebase console (Authentication → Sign-in method).

## Requirement map (final-project criteria)

| Requirement | Implementation |
| --- | --- |
| 4+ screens, navigation | Home / Library / Discover / Studio shell + Player, Queue, Sound, Lyrics, Recording, Shelf, Statistics, Settings, Welcome — `lib/main.dart` |
| go_router + data passing + route guard | StatefulShellRoute; details receive `Track`/`Shelf` via `extra` with id fallbacks; onboarding guard redirects unnamed users to `/welcome` |
| Responsive layouts | Row/Column/Stack, `ListView.builder`, responsive `GridView`, wide player layout on landscape tablets |
| Forms & validation | Display-name onboarding, playlist creation, metadata editing, AI-provider and cloud account forms (`Form`, `TextFormField`, controllers disposed) |
| Networking with Dio | `lib/data/catalog.dart` (Deezer, iTunes, Internet Archive, Radio Browser, LRCLIB) and `lib/data/studio.dart` (layered AI planners) — services only, paginated `limit`/`offset`, models with parsing, loading/error/empty states, retry everywhere |
| Error handling | Typed `Failure` mapping (offline/timeout/401/404/429/5xx) with localized messages |
| Local storage | `shared_preferences` (name, theme, locale, queue cursor) + SQLite via `sqflite` (library index, playlists, history, lyrics cache) + secure storage for the optional AI endpoint/key |
| Theming | Central `ThemeData` in `lib/ui/style.dart` (paper/midnight/wine/brass), light/dark/AMOLED, no hardcoded widget colors |
| Assets | Original plates + fonts registered in `pubspec.yaml`, used via `Image.asset` |
| Code quality | Feature-layered folders, small reusable widgets, `const`/`super.key`, private state classes, disposed controllers |
| Riverpod | `flutter_riverpod` 3: `Notifier`/`AsyncNotifier`, `FutureProvider.family`, `ref.watch/read/listen` throughout |
| Bonuses | AI integration (layered providers, keyless by default), Firebase backup, dark mode + AMOLED, Hero/animations, pull-to-refresh, custom fonts, EN/AR localization, unit tests, layered architecture |

## Architecture

```
lib/
  main.dart            bootstrap: DB, prefs, AudioService.init, router + guard
  state.dart           Riverpod graph: settings, collection, shelves, discovery, lyrics
  domain/track.dart    unified Track model (device / Deezer / iTunes / Archive / radio), preview vs full-length rules
  domain/verse.dart    synced-lyrics parser
  data/library.dart    SQLite library (tracks, playlists, listens, lyric cache)
  data/catalog.dart    Dio services: Deezer, iTunes, Internet Archive, Radio Browser, LRCLIB
  data/studio.dart     layered AI planners (custom endpoint → developer NIM/Gemini → anonymous → local) + arrangement rules
  data/cloud.dart      Firebase backup via generated FlutterFire options (project sonata-bf99d)
  audio/conductor.dart just_audio + audio_service bridge, equalizer, queue edits
  ui/                  welcome, browse (home/discover), library, player, studio, settings, music, style
android/.../MainActivity.kt
                       MediaStore scan + permission + embedded-cover extraction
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

- Deezer/iTunes streams are 30-second previews (labelled in the player); full-length streaming comes from your files and public-domain Archive recordings.
- Legacy Audius tracks already in saved queues still play, but Audius is no longer a browse provider.
- Radio streams depend on third-party station uptime; HTTP-only stations are excluded for Android cleartext policy.
- YouTube audio resolves via public InnerTube/Piped/Invidious routes; networks that bot-wall those endpoints (some VPNs/emulator NATs) show a retry state instead of playing. In-app video covers device video files and YouTube (video stream paired with resolved audio); desktop builds beyond Linux are roadmap items.
- Native tag writing covers MP3 (ID3v2.3) and needs all-files access; other formats keep library-index edits.
- The release APK is signed with the debug key for coursework distribution; a proper upload keystore is required for Play Store publication.

## License

GPL-3.0 License (see `LICENSE`). Bundled fonts are under the SIL Open Font License 1.1 (`assets/fonts/OFL.txt`). Original artwork in `art/` and `assets/plates/` is part of this repository.
