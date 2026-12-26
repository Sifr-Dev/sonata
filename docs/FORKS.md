# Forks

Sonata plays audio and video with three **personal forks** of popular audio
packages. None of them are on pub.dev, and all three are consumed straight from
GitHub in `pubspec.yaml`.

Each dependency is pinned to a **full commit SHA** rather than a branch. A
branch ref like `ref: video` is a pointer that moves whenever the fork owner
pushes, so `flutter pub upgrade` used to silently swap the code underneath the
app. Pinning makes a checkout reproducible from `pubspec.yaml` alone, and CI
fails if the resolved commit in `pubspec.lock` ever changes.

| Dependency | Repository / path | Branch | Pinned commit | Package version |
| --- | --- | --- | --- | --- |
| `just_audio` | `MSOB7YY/just_audio`, `just_audio/` | `video` | `2e4a652d14ccb01d131fc7f74740c070fb6b04de` (2026-12-13) | 0.12.31 |
| `audio_service` | `MSOB7YY/audio_service`, `audio_service/` | `minor` | `84f38b00d346c2fdc48a365d309420ea6824ede3` (2026-11-14) | 0.18.18+16 |
| `flutter_taglib` | `MSOB7YY/flutter_taglib`, repository root | `custom_taglib` | `29b89bc1e23474e0186d9f430d56b8c2527f154d` (2026-11-27) | 1.9.4 |

All three branch heads matched the pinned commits when this page was written
(verified with `git ls-remote`), so the pins are simply the current fork state  - 
not a retreat to older code.

## Transitive git dependencies (read this before bumping)

Two of the forks pull their own sibling packages from the same fork repository,
and those sibling references are **branch refs, not pins**:

- `just_audio` depends on `just_audio_platform_interface` and `just_audio_web`
  from `MSOB7YY/just_audio` at `ref: video`.
- `audio_service` depends on `audio_service_platform_interface` and
  `audio_service_web` from `MSOB7YY/audio_service` with **no ref at all**, i.e.
  whatever the repository's default branch (`HEAD`) is.

Sonata cannot pin those from `pubspec.yaml`  -  they are not direct dependencies.
`pubspec.lock` still records their `resolved-ref`, which is what makes a plain
`flutter pub get` reproducible, and the CI job asserts that `pubspec.lock` does
not change after resolving. But `flutter pub upgrade` can move them, and they
can move independently of the three pinned SHAs above. Check those lock entries
whenever you bump a fork:

```
flutter pub deps --no-dev | grep -A2 -E 'just_audio|audio_service'
```

## `just_audio`  -  `video` @ `2e4a652`

**Why:** upstream `just_audio` (latest on pub.dev: 0.10.6) is audio-only. The
`video` fork turns the player into a unified audio/video engine, which is what
Sonata's music-video screen needs: a YouTube video ID is resolved to a separate
muxed video URL, muted video is rendered into a Flutter `Texture` while the
audio path keeps the loudness/ReplayGain/crossfade pipeline.

**Key diffs vs upstream.** The fork branched from upstream around 0.9.35 and
carries ~150 commits of its own (153 of the 992 commits in its history are
authored on the fork):

- **`AudioSource` becomes `AudioVideoSource`.** The old factories survive as
  `AudioVideoSource.uri(...)`, `.file(...)`, `.asset(...)`, and the source
  hierarchy hangs off the new base (`UriSource` → `ProgressiveSource` /
  `DashSource` / `HlsSource`, plus `IndexedSource`, `ConcatenatingSource`,
  `LoopingSource`). Code written against upstream's `AudioSource` type has to be
  renamed, but call sites using the factories compile unchanged.
- **Video playback API.** `AudioPlayer.setVideo(VideoSourceOptions?)` attaches a
  video track to the current audio source (or creates a video-only player);
  `VideoSourceOptions` carries `source`, `videoOnly`, `loop`, `durationMS`,
  `startOffsetMS`. `VideoLoadRequest` (platform interface) is the wire format.
- **Video info stream.** `player.videoInfoStream` / `player.videoInfo` emit
  `VideoDataMessage` (typedef'd here as `VideoInfoData`) with `textureId`,
  `width`, `height`, `frameRate`, `bitrate`, `rotationDegrees`, `aspectRatio`
  and `isInitialized`  -  enough to `Texture(textureId: …)` with the right aspect
  ratio. Sonata uses exactly this in `lib/ui/player.dart`
  (`setVideo(VideoSourceOptions(...))`, then `StreamBuilder<VideoInfoData>` →
  `Texture`).
- **Header proxy: preset `Range` yields to ExoPlayer.** Upstream's cleartext
  proxy applies user-supplied headers **last**, so a hard-coded `Range` header
  would override ExoPlayer's own range on every seek and break playback. The
  fork applies supplied headers **first** and then lets the incoming request
  headers win (`_proxyHandlerForUri` in `lib/just_audio.dart`). That makes
  `headers: {'Range': 'bytes=0-'}` a *default* that satisfies servers which
  reject requests without `Range` (googlevideo's VR-client URLs) while seeks
  still send ExoPlayer's `bytes=N-`. Sonata relies on this in
  `lib/audio/conductor.dart` (`_source`) and `lib/ui/player.dart`.
- **Custom Android engine.** The fork resolves patched `androidx.media3`
  artifacts from a ~22 MB maven repo checked into `just_audio/android/repo`
  (declared as an `exclusiveContent` repository so `google()` cannot win), adds
  an FFmpeg fallback extractor/decoder for formats media3 cannot open (WMA/WMV,
  APE, WavPack, live-stream windows), a `preferSWDecoders` option, and a
  bit-perfect **USB audio output** path (`UsbDirectManager`, `UsbAudioDevice`,
  device picking, sample-rate fallback). It also adds sound effects
  (reverb), a parametric equalizer, gapless/auto-transition status broadcasts,
  and an option to disable the video renderer while the app is in the
  background.
- **Not in the fork:** the running `CHANGELOG.md` stops at 0.9.35 while the
  package version is 0.12.31, so the changelog is **not** a reliable description
  of the fork state. Use `git log` in the fork checkout.

## `audio_service`  -  `minor` @ `84f38b0`

**Why:** Sonata runs playback in a foreground service with a MediaSession, a
persistent notification and an Android Auto browse tree. Upstream
`audio_service` (latest: 0.18.19) has long-standing Android notification and
OEM quirks that break that flow; the `minor` fork is 25 commits of targeted
fixes on top of 0.18.18.

**Key diffs vs upstream.** The diff against the published 0.18.19 release is
tight: `lib/audio_service.dart`, `AudioService.java` and
`AudioServicePlugin.java` only.

- **`MediaItem.albumArtist`**  -  exposed and forwarded to the platform, so
  Android Auto / Bluetooth show the album artist separately from the track
  artist.
- **`AudioService.forceStop()`**  -  force-stops the service and removes the
  notification even when the session is in a bad state (`stopService()` alone
  left the notification behind on several OEMs).
- **`AudioService.evictArtworkCache()`**  -  drops cached artwork bitmaps; needed
  after changing the notification image.
- **`AudioService.setLockScreenArtwork(bool)`**  -  toggle lockscreen/notification
  artwork at runtime (Sonata's artwork path also hits the fork's fix for loading
  artwork bitmaps from files whose paths contain URL-ish characters).
- **`AudioService.setNotificationTicker(String?)`**  -  status-bar ticker text on
  ROMs that support it (Meizu/Flyme), returns `false` when unsupported.
- **`AudioService.setSkipIntervals(...)`**  -  iOS/macOS only, updates the skip
  intervals after `AudioServiceConfig` is fixed.
- **`AudioServicePlugin.setFlutterEngineConfigurator(...)`**  -  run code before
  the Dart entrypoint for engines the service creates on its own (background
  start).
- **Android reliability fixes:** null-safe `setState` when no audio handler is
  attached yet, notification created only once metadata exists (SystemUI crash
  on some OEMs), custom actions not rendering on some ROMs, `MediaSessionCompat`
  built from the package name, notification fully removed on stop (including
  from `onCustomAction`), media session forced active/tagged early, play action
  in the notification fixed on Android 14, wakelock released sooner and after a
  delay, and browsables fixes (`fix: fixes for browsables`, the very commit this
  is pinned to)  -  all of which Sonata's Android Auto tree in
  `lib/audio/conductor.dart` depends on.
- **Metadata/UX:** notification ticker, `albumArtist` sharing, user rating
  exposure, a custom `skip`/`position` correctness fix.

## `flutter_taglib`  -  `custom_taglib` @ `29b89bc`

**Why:** the local library is indexed from MediaStore, which is inconsistent
about tags and slow to query per file. Sonata enriches every scan with TagLib
metadata (title/artist/album/genre/year/track numbers, bitrate, sample rate,
chapters, ratings) so the device library looks the same as the Audius side.
Upstream is on pub.dev at 1.7.0; the fork is 1.9.4, 49 commits ahead of its own
`master` (29 of them authored on the fork, the rest merged from upstream).

**Key diffs vs upstream.**

- **`TagLibFile.readBatchNative(paths, threads:, audioPropertiesStyle:,
  readCover:, readChapters:, headers:, httpTimeout:)`**  -  the batch API Sonata
  actually uses (`lib/state.dart`). It reads many files on a pool of native
  threads and streams `TagLibBatchResult`s as they complete, in completion
  order. No isolate is spawned: the Dart side only decodes results, which is
  why a 4-thread scan of a large library is cheap. Each result carries `index`,
  `path`, `audioInfo`, `properties`, `chapters`, `popularimeters`,
  `asfSharedUserRating` and optional `coverData` (front cover bytes).
- **Content-based format detection**  -  files whose extension lies (m4a named
  `.mp3`, mp3 named `.wav`, webm named `.m4a`) are read by content, with ID3v2
  tags in front still honoured.
- **Ratings and advisory:** ID3v2 `POPM` (`readPopularimeters` /
  `setPopularimeters`), `WM/SharedUserRating` for ASF/WMA, and `ITUNESADVISORY`
  (`rtng` atom) for explicit content.
- **Pictures:** `coverIndexOf`, `pictureOfType`, and a `setCover` that replaces
  only the chosen cover and keeps back covers/other pictures.
- **Chapters** and `getTagType` (which tag format a file keeps its data in).
- **Perf/build:** local files are read through a block-cached stream with
  positional reads (much less I/O on Android SD cards), build hooks compile in
  parallel, `libcurl` is loaded at runtime instead of linked, and prebuilt
  binaries cover Linux arm64. HTTP(S) range-request reading came from upstream
  and is present here too.

## Bumping a fork

1. See what the branch head is now:
   `git ls-remote https://github.com/MSOB7YY/just_audio refs/heads/video`
   (same for `audio_service minor`, `flutter_taglib custom_taglib`).
2. Review the new commits in a throwaway clone  -  there is no changelog to trust
   for `just_audio`, and the pinned versions are ahead of what pub.dev knows:
   `git clone --depth=200 -b video https://github.com/MSOB7YY/just_audio /tmp/ja && git -C /tmp/ja log --oneline`
3. Temporarily set `ref:` back to the branch in `pubspec.yaml`, run
   `flutter pub get`, then read the new `resolved-ref` (and the sibling
   `just_audio_platform_interface` / `audio_service_platform_interface` refs)
   from `pubspec.lock`.
4. Put the full SHA back into `pubspec.yaml`, run `flutter pub get` again, and
   confirm with `git diff pubspec.lock` that the only changes are the SHAs you
   intended. Commit `pubspec.yaml` and `pubspec.lock` together.
5. Run the checklist below before committing to `main`.

### Test checklist

- `dart format --output=none --set-exit-if-changed lib test`
- `flutter analyze`  -  must be clean
- `flutter test`  -  the suite covers the domain/queue logic; it will not catch
  native regressions
- **Playback smoke (device, not emulator):** local FLAC/MP3/M4A start, seek,
  gapless advance, crossfade (including seek during a fade), ReplayGain, and
  speed/pitch changes.
- **YouTube:** a music video opens the video screen, `Texture` renders with the
  right aspect ratio, seek works while video is attached (this is where a
  broken header-proxy `Range` behaviour shows up), and returning from the
  screen detaches video without killing audio.
- **Notification / MediaSession:** play/pause/next from the notification,
  lockscreen artwork and controls, notification disappears on stop, survives
  an app-kill/restore, and behaves after `AudioService.forceStop()`.
- **Android Auto:** browse root → Recent / Favourites / Device / shelves, pick a
  track, verify metadata (album artist) and that browsables survive a
  disconnect/reconnect.
- **Release build with minification off:** `flutter build apk --release`, then
  install that APK and repeat the notification smoke test  -  this is the exact
  configuration `android/app/build.gradle.kts` keeps `isMinifyEnabled = false`
  for (`audio_service`'s platform channel loses playback-state updates under
  R8). Debug builds will not reproduce that failure.
- **Library scan:** `readBatchNative` still returns properties/bitrate for a
  mixed library (mp3/m4a/flac/wav) and does not throw on unreadable files.

## Risk notes

- **Single-maintainer forks.** All three are maintained by one person, off the
  upstream release process: no pub.dev verification, no versioned releases, no
  changelog discipline for `just_audio`, and fixes are pushed straight to
  branches. There is no guarantee the branches keep building against future
  Flutter SDKs, and no upstream review of the native/Android changes  -  the
  `just_audio` fork ships a patched `androidx.media3` maven repo and a large
  FFmpeg/USB audio surface inside the app.
- **Availability.** A pinned SHA is immutable content-wise, but it is only
  reachable while the repository exists. If a repo is deleted or a branch is
  force-pushed and garbage-collected, every build (and CI) breaks with no local
  fallback. Mitigation if that day comes: mirror the three repos (or vendor the
  packages under `third_party/` via `path:` overrides) and keep the pinned SHAs
  listed here.
- **Silent transitive drift.** The sibling packages (`*_platform_interface`,
  `audio_service_web`) are branch/default-branch refs inside the forks; only
  `pubspec.lock` pins them. Never `pub upgrade` without re-reading the lock, and
  never commit a lock file you did not inspect.
- **Merging upstream is manual.** These forks carry local patches on top of
  upstream releases (e.g. `audio_service` on 0.18.18 while 0.18.19 exists, and
  `flutter_taglib` merges upstream with Chinese-language commit history). Any
  upstream security or playback fix has to be re-applied by the fork owner;
  assume there is a lag between an upstream release and this repo.
