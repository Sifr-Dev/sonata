package app.sifrmusic.sonata

/**
 * Android TV entrypoint (Leanback launcher).
 *
 * Deliberately overrides ONLY [getInitialRoute] → `"/tv"`. The
 * audio_service plugin rejects any engine other than the shared cached
 * engine, so this activity must NOT supply its own engine via
 * `provideFlutterEngine` — the shared engine boots `main()`, whose
 * first check (`defaultRouteName == '/tv'`) dispatches to
 * `runTvApp()` in `lib/tv_main.dart`.
 *
 * Cold launch from the TV launcher runs that path. If the process is
 * already alive (e.g. started from `MainActivity`), switching to this
 * activity attaches the existing engine (audio_service v1 documented
 * limitation — the running route wins).
 *
 * Extends [MainActivity] (not bare AudioServiceActivity) so a cold TV
 * launch — where this activity creates the engine — inherits
 * `configureFlutterEngine` and with it the `sonata/library` +
 * `sonata/tags` MethodChannel registrations. Without this the TV
 * library scan silently fails (MissingPluginException) and the
 * albums grid stays permanently empty on TV-only installs.
 */
class TvActivity : MainActivity() {
    override fun getInitialRoute(): String = "/tv"
}
