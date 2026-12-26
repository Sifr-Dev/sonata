# Super-Namida rebuild plan

Directive (2026-12-15): scrap the current UI, rebuild Sonata as a
one-handed, fluid Material 3 super MP3 player that matches Namida's
feature/customization surface and exceeds it on audiophile control  - 
full offline + online/self-provided control, a dedicated settings
page per feature area, maximum customizability, and no silent
quality downgrades (the old build hardcoded stream/artwork quality
with no user control).

Reference inventory: Namida source (a local Namida source checkout cloned
for study) exposes 223+ titled settings entries across 8 categories
(Theme, Customization, Playback, Indexer, YouTube, Extras,
Advanced, Backup) plus per-feature pages the old Sonata lacked:
lyrics editor, party mode, queues page, smart playlists, artists
map, moods/tags, signal-path sheet, and a 2,100-line draggable
parametric EQ curve editor.

## What survives the scrap

Backend foundations that already meet or beat the bar stay:
Drift library/FTS, `PlaybackEngine`+Conductor queue/shuffle/
transitions, Innertube YouTube client (now quality-aware, see
Stage 1), catalog servers, DLNA/Chromecast casting with multicast
lock, downloads, repair bot, encrypted backup, taste learner,
home-widget/QS tile, EN/AR localization.

## Stage 1  -  Quality control (this wave)

- `lib/domain/youtube_quality.dart`: typed preferences  - 
  audio quality (Best/Balanced ≤160k/Data saver ≤72k/Lowest),
  preferred codec (Any/Opus/AAC), artwork quality
  (Original/High/Medium/Low) with prefs keys + tolerant parsing.
- `parsers.dart`: `pickAudioUrl`/`pickPipedAudio` take the
  preferences (defaults preserve prior best-pick behavior);
  `rewriteYtArtworkQuality` upgrades/downgrades i.ytimg size
  segments and googleusercontent `w/h` params.
- `YoutubeClient`: reads prefs, cache keys include quality+codec
  (changing quality never serves a stale low-quality URL),
  search/discover artwork rewritten to the chosen quality and the
  synthesized fallback thumbnail honors it instead of always
  `hqdefault`.
- Settings hub gains a **Streaming & quality** section (audio
  quality, codec, artwork quality dropdowns, EN/AR).

## Stage 2  -  Settings architecture (per-feature pages)

Replace the 2,186-line monolithic settings screen with a hub +
dedicated subpages, one per feature area, each owning its keys
(search jumps to the owning page, modified/reset per page à la
Namida's `SettingEntry` model):

Appearance & Theme · Player & Miniplayer · Queue · Lyrics ·
Sound & EQ · Streaming & Quality · Library & Indexer · Cast &
Devices · Notifications & Widget · Gestures & Shortcuts ·
Integrations · Backup & Data · Advanced.

Shared primitives: switch tile, slider row, dropdown tile,
chip row, color/artwork-scope pickers, per-page reset-to-default.

## Stage 3  -  One-handed fluid UI (scrap current surfaces)

Design rules: everything reachable lives in the bottom two-thirds;
60dp+ targets; transport anchored low; primary actions thumb-zone;
swipe-first (track tile swipe actions are configurable), pull-down
dismiss, overscroll glow. Surfaces rebuilt on these rules:

- Shell: bottom nav (thumb) + big draggable miniplayer with
  expanded/minimized variants and artwork-color glow.
- Home: customizable section stack (enable/disable/reorder
  shelves), staggered album grid option, squared/list thumbnails.
- Library: track/album tiles with configurable rows (track
  number, date badge, third-row fields, favourite icon,
  separators), swipe actions left/right, sort/group/filter.
- Player: background modes (artwork blur/glow, visualizer,
  lyrics-fullscreen, plain), artwork gestures (tap/long-press/
  double-tap actions), party mode, waveform seekbar.
- Queue: named queues page, infinity queue, drag reorder.

Status: shell thumb deck (`ThumbNavBar`, 68dp), Library tab strip +
search/sort in a bottom cluster, Home quick-action deck, and the
`oneHanded` player layout (fit-to-screen artwork + bottom thumb
cluster + 68dp transport, now the default for new installs) are
implemented and emulator-verified. Remaining Phase-3 depth:
customizable Home section stack, waveform visualizer backgrounds,
named-queues page.

## Stage 4  -  Customization engine (Namida parity+)

Profile-driven (persisted `sonata.profile.v2`, schema-versioned):
border-radius multiplier, font scale, tile row/height/thumbnail
options, miniplayer style variants, seasonal/effect backgrounds,
wallpaper + blur/dim, app-icon choices, artwork gestures mapping,
home-screen widget variants, lyrics styling/effects, vibration
patterns, search cleanup, romanization toggle.

## Stage 5  -  Audiophile super-charge

- True parametric EQ surface (draggable nodes, per-band
  freq/gain/Q, curve readout) fitted/applied honestly per
  platform limits, plus AutoEQ import (done), per-output
  profiles (done), signal-path sheet (codec/rate/bit-depth per
  track + output device  -  extend hi-res output probe).
- Playback behaviors à la carte: gapless, crossfade curves,
  fade on play/pause, skip-silence, normalize (ReplayGain +
  loudness), volume-zero/interruption/device-connect policies,
  seek-step sizes, listen-count thresholds.

## Stage 6  -  Content super-charge

Lyrics editor (offset/timeline editing, embedded-first priority,
save locations), smart playlists, artists map, moods/tags,
party/queue sharing, YouTube account-less personalization
controls (mixes/shorts visibility, download metadata tagging),
server browsing parity (Subsonic/Jellyfin/Navidrome-class).

## Bare-necessities one-handed audit (2026-12-17)

Stopped feature work to fix core one-handed gaps found across the
whole surface:

- Touch targets: theme button minimum size raised from 40dp to 48dp
  across filled/elevated/outlined/text; icon buttons and segmented
  buttons pinned to >=48dp; library sort popup and lyrics-editor line
  stamp controls enforced at 48dp.
- Thumb back/edit/Studio/minimize actions: every pushed route now has
  a thumb-reachable exit. Queue moved its floating back button into
  the bottom filter deck (mirrored by handedness) so it no longer
  covers controls; lyrics gets a stacked edit button above thumb-back
  and bottom list clearance; stats gets a stacked Studio button;
  lyrics editor moved Undo/Redo/back into a two-row bottom editing dock
  (with Save and Words toggle) and made the app bars passive; player
  title row gains a handedness-mirrored minimize button in addition to
  the artwork swipe-down gesture.
- Clearance/overlap: bottom padding added on Sound, Settings section
  pages, Lyrics and Stats so floating thumb buttons never cover the
  last controls.
- Handedness: the miniplayer strip now fully mirrors (artwork/title
  swap sides and controls/queue/next swap order) for left-handed use,
  matching the rail, wheel, back buttons and queue deck; library
  active-filter chip moved from the top into the bottom thumb cluster;
  app-bar actions removed from Library (stats moved to bottom row) and
  Party/Stats/Lyrics (moved to thumb corner buttons).
- Locale/handedness: physical thumb placement no longer flips in RTL
  locales  -  miniplayer layout is direction-locked with per-text bidi
  direction, and player minimize / queue back compute the physical
  leading edge from handedness vs locale (emulator-verified in
  Arabic: miniplayer pause button and player minimize sit on the
  physical right for right-handed use).
- Left-handed + system-inset audit (2026-12-17, emulator Arabic/RTL
  with handedness left): verified rail/back/edit/Studio/minimize and
  queue deck all sit on the physical left; fixed floating thumb
  buttons being partly covered by the Android 3-button nav bar
  (`ThumbCornerButton` now adds `MediaQuery.padding.bottom`), wrapped
  queue's bottom deck in `SafeArea`, increased floating-button list
  clearance (Sound/settings/party 150dp, Lyrics/Stats 220dp), and
  mirrored the lyrics-editor two-row dock so Back/Save and the Words
  switch sit on the thumb side in RTL (with a compact icon Save below
  400dp width). Verified settings hub bottom search, all 8 settings
  section pages, track options sheet, sleep sheet and create-playlist
  dialog on the emulator.
- Verification: `test/wave33_one_handed_audit_test.dart` asserts all
  button families >=48dp and thumb-corner mirroring/pop behavior.

## Verification per phase

Unit/widget tests per wave, audio/quality behavior proven with
fake-format fixtures, emulator screenshots per surface (light EN +
dark AR), full analyze+test gates, Beta asset refreshed in place
only (no new releases until 1.0 per standing policy).

## Namida parity waves (audit 2026-12-16)

Sonata already leads on: Chromecast/DLNA casting, AI agent,
encrypted backup, live scrobbling, Radio/Archive sources,
per-pair transitions, context modes, taste shelf, animated-cover
convention, Android TV. Gaps by wave:

1. **Lyrics completeness**  -  editor (drafts/undo/word-mode),
   embedded priority, `.lrc` sidecars, stretch-for-spedup.
   *(done 2026-12-17: editor with drafts/undo/redo/word-mode/
   playhead stamp, cache→embedded→sidecar→LRCLIB priority; native
   `readTags` reads ID3v2 USLT + FLAC Vorbis LYRICS, `.lrc` sidecar
   via native + dart:io fallback. Offline lookup is a normal
   `LyricsLookup` result (no provider retry loop) with an
   offline-specific hint. Emulator-verified in airplane mode:
   embedded USLT track shows its lines, `.lrc` sidecar track shows
   its lines. Stretch-for-spedup not yet wired.)*
2. **Library depth + smart playlists**  -  include-folders, `.nomedia`,
   duplicates/missing views, genre grouping, rule-group smart
   playlists; artwork-seed theming (stub in providers).
3. **Sound depth**  -  play/pause fades, dual-engine overlap,
   per-device presets, parametric preamp, effects suite,
   stepped signal-path. *(done 2026-12-16 except dual-engine
   overlap (single-engine fadeInOut documented) and native
   effects beyond EQ/loudness (fork exposes only those):
   preamp end-to-end (settings/overrides/AutoEQ import now
   preserves headroom, applied as volume factor), play/pause
   fade chips (0/150/300/600ms, token-cancelled ramps) in
   Sound + Settings→Playback, stepped numbered signal path
   with preamp/fade rows; per-device presets were already
   wired native-route→conductor.)*
4. **YouTube depth**  -  video Texture UI, wire-or-drop RYD/chapters,
   SponsorBlock categories, download queue+tagging, account.
   *(wired 2026-12-16: chapters sheet (seek + active chapter) with
   RYD dislike footer  -  both clients previously had no callers;
   SponsorBlock categories user-selectable chips (prefs subset,
   legacy=all); video Texture toggle in player thumb row via
   conductor.setVideoEnabled (muxed resolveVideo for YouTube,
   direct file for device video, reapplied on track change,
   artwork fallback when uninitialized). Remaining: download
   queue+tagging polish, account.)*
5. **Sync & Party**  -  LAN sync, party host (anchor+gate pattern).
   *(party mode done 2026-12-17: pure protocol/state engine
   (`domain/party.dart`: JSON `[type, rev, payload]`, replicated
   `PartyState` with rev sequencing + chunked queue snapshots,
   `PartyAnchor.positionAt`, permissions bits, roles, chat,
   fingerprint cross-device matching), host authority
   (`data/party/party_host.dart`: permission-gated commands,
   add/remove/move/setQueue, auto-advance + repeat modes, kick),
   LAN transport (`data/party/party_transport.dart`: WebSocket
   room server/client, HTTP `/info`, UDP broadcast discovery),
   conductor playback gate (`PartyPlaybackGate` hooks in
   play/pause/seek/skip/repeat/start) and controller binding
   (`data/party/party_controller.dart`: host mirrors queue/anchor,
   guest plays only the anchored single track so the host timeline
   stays authoritative, drift correction, sync-state classification).
   UI `/party` (host/join, scan, manual address, live members,
   roles/kick, permission switches, shared queue, chat) reachable
   from Settings→Integrations and the player thumb row. 26 tests in
   `wave32_party_test.dart`. Emulator-verified: host mode served
   `/info` + accepted guest add/chat; guest mode joined a host-side
   party host and followed queue/seek/pause/play/next anchors with
   media-session playback in sync. Remaining: LAN library/playlist/
   listen sync (between Sonata devices).)*
6. **Exceed**  -  cast queue-sync, agent playlist/repair tools,
   SNBK auto-backup, TV browse expansion, stats page.
   *(agent wave-1 done 2026-12-16: skills registry (DJ/Curator/
   Controller/Sound bundles scope advertised tools + append
   instructions, persisted `agent.skills.v1`, Studio chips +
   clear-memory), tools now_playing/queue_view/playback_control/
   favourite_toggle/playlist_create/sound_preset/library_stats
   wired to conductor+repos in Studio, bounded 20-pair
   conversation memory fed to remote turns. Remaining: repair
   tool, connection-test/model-picker UI, SNBK auto-backup,
   stats page, cast queue-sync.)*
   *(also done 2026-12-16/17: read-only `repair_scan` tool
   (Curator skill, Studio wired to RepairBot.scan; applying stays
   user-confirmed), agent connection test + `/models` picker in
   Studio (`fetchModels`/`parseAgentModelIds`), stats page
   (`/stats`, ranges/totals/top tracks/artists/genres/recent),
   thumb rail customization (9-action catalog, reorder/visibility
   prefs).)*
   *(SNBK auto-backup done 2026-12-16: due-logic runner
   (`data/backup_auto.dart`, 7/30-day intervals, startup due-check,
   encrypted when a secure-storage password is set), Settings →
   Backup controls (toggle/interval/password/Back up now/last-run
   line) reading live prefs; emulator-verified: valid `SNBK 01 00`
   backup written to app_flutter. Settings section pages now
   rebuild via settingsProvider invalidation after pref writes.)*
   *(SNBK restore completion 2026-12-17: export now includes
   `listens` aggregates (`ListenRepository.aggregates`) and
   `lyrics` bodies (`LyricsRepository.allBodies`); import applies
   them via tolerant parsers (`data/backup_restore.dart`:
   `parseRestoredListens`/`parseRestoredLyrics`) and
   `ListenRepository.restoreAggregate`, invalidating history.
   10 tests in `wave31_backup_restore_test.dart` cover clamping,
   malformed rows, exact-seconds distribution, round-trip into
   Drift. Remaining: cast queue-sync.)*
7. **Skip:** desktop shells, keyboard shortcuts, eggs, wide layouts.
