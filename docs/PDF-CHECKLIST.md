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
| Firebase | **FAIL (accepted)** | Deliberately absent since the rebuild: no account system. Substituted by local encrypted backup (`.sonatabak`) + opt-in ListenBrainz/Subsonic scrobbling. README no longer claims Firebase. Re-adding means `flutterfire configure` + auth deps — a product decision, not scheduled |
| Localization EN/AR | PASS | Core screens incl. player/queue/sound/lyrics cluster localized; `ReplayGain` and brand names intentionally literal |
| Dark mode | PASS | System/light/dark + AMOLED |
| Pull-to-refresh | PASS | Home, Library, Discover |
| Animations/Hero | PASS | Hero artwork transitions, staggered shelves, layout-specific player motion |
| Custom fonts | PASS | Bundled Noto Sans + Noto Naskh Arabic (`pubspec.yaml` fonts) |
| Widget tests | PASS | Welcome validation + Discover error/Retry (`test/wave11_widget_test.dart`) |
| Clean architecture | PASS | `core/domain/data/audio/ui` layering; services behind providers |

## Legacy data (≤0.9.7 upgraders)

**FAIL (accepted):** the rebuild scrapped the sqflite store with no
importer. Upgrading users keep onboarding state, libraries re-index
from MediaStore, but old playlists/likes/listens/bookmarks/ratings do
not carry over. Crash-safety is handled: a leftover v2 `sonata.sqlite`
is recreated cleanly on open (downgrade handler + regression test).
Restoring a one-time importer (read-only via the bundled `sqlite3`
package) remains possible follow-up work; it is **not** in Beta.

## Hardware verification

| Surface | Verdict | Evidence |
|---|---|---|
| DLNA casting | NOT VERIFIED (hardware) | Protocol-verified locally: live test against a real UPnP MediaRenderer process (SSDP discovery, description, SetAVTransportURI/Play/Stop) — `SONATA_DLNA_LIVE=1 flutter test test/wave11_dlna_live_test.dart`. No physical renderer tested; casting local device files not implemented (streamed tracks only) |
| Android TV | NOT VERIFIED (hardware) | Leanback launch + D-pad navigation verified on the phone emulator by injecting TvActivity D-pad keyevents; a TV system image (API 36 android-tv x86_64) is installed on the dev host for a future TV-AVD smoke. Real TV hardware behavior (focus restore, row scrolling off-viewport) unproven |
| Animated covers | PASS (emulator) | Seeded `anim/<Album>.mp4` played as the immersive background texture (frame-diff measured), loop plumbed to the fork; needs All-files access for direct reads |
| YouTube Music playback | PASS (emulator) | Tap→PLAYING ~1–3s; skip-next plays background-resolved tracks; strict Songs list verified clean on device |

## Release policy

One **Beta** release exists. **1.0 stable** ships only when the
revision is complete; no per-fix releases in between.
