package app.sifrmusic.sonata

import com.ryanheise.audioservice.AudioServiceActivity

/**
 * Android TV entry activity.
 *
 * Extends [AudioServiceActivity] so it shares the audio_service cached
 * engine (AudioServicePlugin rejects any other engine in configure()).
 * The shared engine always boots Dart `main()`; this activity only
 * changes the initial route to "/tv", and main() dispatches to the TV
 * bootstrap (runTvApp in tv_main.dart) when it sees that route.
 * Cold launch from TV therefore renders the TV UI; if the phone UI
 * engine is already running in the same process, both activities attach
 * to it (v1 limitation — TV and phone shells are not meant to coexist).
 */
class TvActivity : AudioServiceActivity() {
    override fun getInitialRoute(): String = "/tv"
}
