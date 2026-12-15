package app.sifrmusic.sonata.tile

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import app.sifrmusic.sonata.MainActivity

/**
 * Quick Settings tile: shows the now-playing title/artist and
 * toggles playback on tap.
 *
 * State source is the same prefs contract the home widget reads
 * (`widget_title` / `widget_artist` / `widget_playing`, written by
 * `Conductor._publishHomeWidget` on every publish), so the tile is
 * fresh whenever the QS panel opens ([onStartListening]) without a
 * live subscription. A tap forwards `widget_action=play_pause`
 * through [MainActivity]'s existing bridge to the Dart Conductor —
 * the exact path the home widget's play/pause button uses.
 */
class SonataTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        updateTileFromPrefs()
    }

    override fun onClick() {
        super.onClick()
        val intent = Intent(applicationContext, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra("widget_action", "play_pause")
        }
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                val pendingIntent = PendingIntent.getActivity(
                    applicationContext,
                    REQUEST_TOGGLE,
                    intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                startActivityAndCollapse(pendingIntent)
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(intent)
            }
        } catch (_: Exception) {
            // Best effort: background-start restrictions may drop the
            // tap on some builds; the tile state still refreshes on
            // the next QS-open.
        }
        updateTileFromPrefs()
    }

    private fun updateTileFromPrefs() {
        val tile = qsTile ?: return
        val title = readWidgetString(KEY_TITLE).ifBlank { "Sonata" }
        val artist = readWidgetString(KEY_ARTIST)
        val playing = readWidgetBoolean(KEY_PLAYING)
        tile.label = title
        if (Build.VERSION.SDK_INT >= 29) {
            tile.subtitle = artist
        }
        tile.icon = Icon.createWithResource(
            applicationContext,
            if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
        )
        tile.state = if (playing) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.updateTile()
    }

    // Same dual-source reads as SonataWidgetProvider: home_widget's
    // verbatim HomeWidgetPreferences first, then the flutter.-
    // prefixed FlutterSharedPreferences mirror.
    private fun readWidgetString(key: String): String {
        val sources = listOf(
            PREFS_HOME_WIDGET to key,
            PREFS_FLUTTER to FLUTTER_PREFIX + key,
        )
        for ((prefsName, storedKey) in sources) {
            try {
                val prefs = getSharedPreferences(prefsName, Context.MODE_PRIVATE)
                if (prefs.contains(storedKey)) {
                    return prefs.getString(storedKey, "") ?: ""
                }
            } catch (_: Exception) {
                // Type mismatch or unreadable file: try the next source.
            }
        }
        return ""
    }

    private fun readWidgetBoolean(key: String): Boolean {
        val sources = listOf(
            PREFS_HOME_WIDGET to key,
            PREFS_FLUTTER to FLUTTER_PREFIX + key,
        )
        for ((prefsName, storedKey) in sources) {
            try {
                val prefs = getSharedPreferences(prefsName, Context.MODE_PRIVATE)
                if (prefs.contains(storedKey)) {
                    return prefs.getBoolean(storedKey, false)
                }
            } catch (_: Exception) {
                // Type mismatch or unreadable file: try the next source.
            }
        }
        return false
    }

    private companion object {
        const val KEY_TITLE = "widget_title"
        const val KEY_ARTIST = "widget_artist"
        const val KEY_PLAYING = "widget_playing"

        const val PREFS_HOME_WIDGET = "HomeWidgetPreferences"
        const val PREFS_FLUTTER = "FlutterSharedPreferences"
        const val FLUTTER_PREFIX = "flutter."

        const val REQUEST_TOGGLE = 4200
    }
}
