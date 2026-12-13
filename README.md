# Sonata

**A listening room for your own music — with independent streaming, live radio, and an AI conductor.**

Sonata is an Android-first, offline-first music player built with Flutter. It indexes the music already on your phone (complete with embedded artwork), plays it without any network connection, and adds Audius full-length streaming, internet radio, synchronized lyrics, an editable queue, listening statistics, and an AI Studio that turns natural-language requests into playable mixes from *your own library*.

All artwork in this repository is original: the engraved landscape plates and the lyre logo are drawn by code (`art/plates.py`, `art/lyre.svg`), and the typography is the OFL-licensed Noto family (see `assets/fonts/OFL.txt`).

## Screenshots

| Welcome | Home | Now playing |
| --- | --- | --- |
| ![Welcome](docs/screenshots/welcome.png) | ![Home](docs/screenshots/home.png) | ![Now playing](docs/screenshots/player.png) |

| Library | Discover | Studio |
| --- | --- | --- |
| ![Library](docs/screenshots/library.png) | ![Discover](docs/screenshots/discover.png) | ![Studio](docs/screenshots/studio.png) |

## Why Sonata

- **Your files, played properly.** Android MediaStore indexing with incremental updates, embedded cover art, album/artist/folder/year browsing, and full offline playback through a persistent background media session (notification + lock-screen controls verified with `dumpsys media_session`).
- **A queue you control.** Drag to reorder, play next, insert into the queue, remove, undo-free live editing without restarting the current song — and the queue, track and position are restored after a force-stop.
- **Sound tools.** Android equalizer with per-band gains, speed and pitch control, skip-silence, shuffle, repeat-one/all, A–B loop points, and a sleep timer.
- **Lyrics that keep time.** Synced/word-timed/plain lyrics from LRCLIB, cached on-device, tap any line to seek.
- **A listening journal.** Listening time, play counts and most-played charts (7d / 30d / year / all time), recorded only after a real three-second session.
- **Discovery beyond your folder.** Audius trending/search (only streamable, ungated tracks are shown), and live radio from Radio Browser — both paginated.
- **Studio (AI).** Describe a mood or duration ("45 minutes of quiet piano before 1950"). With an [NVIDIA NIM](https://build.nvidia.com) key the request becomes a structured plan; matching and ordering always happen locally against your library and Audius, so results are real playable tracks. Without a key, Studio still works as a local search-and-arrange tool.
- **Bilingual by design.** Complete English/Arabic interface with RTL layouts and Arabic type (Naskh) bundled alongside the Latin text face.

## Optional cloud

Sonata works fully without an account. If Firebase is configured at build time (see below), Settings gains optional email sign-in and playlist backup/restore to Firestore (online recordings only; device files never leave the phone). The app runs identically with no Firebase project — the section simply doesn't appear.

## Requirement map (final-project criteria)

| Requirement | Implementation |
| --- | --- |
| 4+ screens, navigation | Home / Library / Discover / Studio shell + Player, Queue, Sound, Lyrics, Recording, Shelf, Statistics, Settings, Welcome — `lib/main.dart` |
| go_router + data passing + route guard | StatefulShellRoute; details receive `Track`/`Shelf` via `extra` with id fallbacks; onboarding guard redirects unnamed users to `/welcome` |
| Responsive layouts | Row/Column/Stack, `ListView.builder`, responsive `GridView`, wide player layout on landscape tablets |
| Forms & validation | Display-name onboarding, playlist creation, NIM key and cloud account forms (`Form`, `TextFormField`, controllers disposed) |
| Networking with Dio | `lib/data/catalog.dart` (Audius, Radio Browser, LRCLIB) and `lib/data/studio.dart` (NVIDIA NIM) — services only, paginated `limit`/`offset`, models with parsing, loading/error/empty states, retry everywhere |
| Error handling | Typed `Failure` mapping (offline/timeout/401/404/429/5xx) with localized messages |
| Local storage | `shared_preferences` (name, theme, locale, queue cursor) + SQLite via `sqflite` (library index, playlists, history, lyrics cache) + secure storage for the NIM key |
| Theming | Central `ThemeData` in `lib/ui/style.dart` (paper/midnight/wine/brass), light/dark/AMOLED, no hardcoded widget colors |
| Assets | Original plates + fonts registered in `pubspec.yaml`, used via `Image.asset` |
| Code quality | Feature-layered folders, small reusable widgets, `const`/`super.key`, private state classes, disposed controllers |
| Riverpod | `flutter_riverpod` 3: `Notifier`/`AsyncNotifier`, `FutureProvider.family`, `ref.watch/read/listen` throughout |
| Bonuses | AI integration (NIM), optional Firebase, dark mode + AMOLED, Hero/animations, pull-to-refresh, custom fonts, EN/AR localization, unit tests, layered architecture |

## Architecture

```
lib/
  main.dart            bootstrap: DB, prefs, AudioService.init, router + guard
  state.dart           Riverpod graph: settings, collection, shelves, discovery, lyrics
  domain/track.dart    unified Track model (device / Audius / radio), source rules
  domain/verse.dart    synced-lyrics parser
  data/library.dart    SQLite library (tracks, playlists, listens, lyric cache)
  data/catalog.dart    Dio services: Audius, Radio Browser, LRCLIB
  data/studio.dart     NIM planner + local arrangement rules
  data/cloud.dart      optional Firebase backup (no-ops without config)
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
# NVIDIA NIM model id
flutter run --dart-define=NIM_MODEL=meta/llama-3.3-70b-instruct

# Firebase (all four values required; the cloud section stays hidden otherwise)
flutter run \
  --dart-define=FIREBASE_API_KEY=... \
  --dart-define=FIREBASE_APP_ID=... \
  --dart-define=FIREBASE_SENDER_ID=... \
  --dart-define=FIREBASE_PROJECT_ID=...
```

Deploy `firestore.rules` with the Firebase CLI if you enable backup. The NIM key itself is entered in **Settings → NVIDIA NIM** on-device and stored in secure storage.

## Honest limitations & roadmap

- Audius is a community catalog: quality varies, and gated/unavailable tracks are filtered out rather than shown dead.
- Radio streams depend on third-party station uptime; HTTP-only stations are excluded for Android cleartext policy.
- YouTube, video playback, desktop builds and Android Auto are roadmap items, not current features.
- The release APK is signed with the debug key for coursework distribution; a proper upload keystore is required for Play Store publication.

## License

Project code is provided for coursework and personal use. Bundled fonts are under the SIL Open Font License 1.1 (`assets/fonts/OFL.txt`). Original artwork in `art/` and `assets/plates/` belongs to the Sonata project.
