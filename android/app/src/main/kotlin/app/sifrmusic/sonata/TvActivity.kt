package app.sifrmusic.sonata

import com.ryanheise.audioservice.AudioServiceActivity

/**
 * Android TV entry activity (Wave 8 skeleton).
 *
 * Mirrors [MainActivity]'s embedding exactly — same [AudioServiceActivity]
 * superclass (itself a FlutterActivity), so plugin registration and
 * audio_service media-session/media-button handling behave identically —
 * and differs only in the Dart entrypoint it boots: [getDartEntrypointFunctionName]
 * returns `tvMain` (see lib/tv_main.dart, annotated `@pragma('vm:entry-point')`
 * so it survives tree-shaking in release AOT builds).
 *
 * The sonata/library, sonata/tags and sonata/widget MethodChannels that
 * MainActivity registers in configureFlutterEngine are deliberately NOT
 * duplicated here in v1: the TV UI reads the already-scanned database and
 * never calls DeviceMusic.scan/artwork channel methods that would need
 * them (artwork falls back to a placeholder). Follow-up: extract the
 * channel registration into a helper shared by both activities.
 */
class TvActivity : AudioServiceActivity() {
    override fun getDartEntrypointFunctionName(): String = "tvMain"

    override fun getDartEntrypointLibraryUri(): String = "package:sonata/tv_main.dart"

    override fun getInitialRoute(): String = "/"
}
