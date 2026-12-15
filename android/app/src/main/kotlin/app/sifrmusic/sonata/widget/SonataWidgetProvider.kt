package app.sifrmusic.sonata.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.widget.RemoteViews
import app.sifrmusic.sonata.MainActivity
import app.sifrmusic.sonata.R
import java.io.File

/**
 * Now-playing home-screen widget (standard [RemoteViews]).
 *
 * Data contract (written by `Conductor._publishHomeWidget` in
 * `lib/audio/conductor.dart` via `HomeWidget.saveWidgetData`):
 * - `widget_title`: String
 * - `widget_artist`: String
 * - `widget_playing`: Boolean
 * - `widget_art_uri`: String, optional. Only a plain file path or a
 *   `file://` URI is decoded; `content://`/`https://` values and
 *   missing files leave the layout's solid placeholder untouched.
 *
 * Storage note: home_widget 0.10.0's Android plugin stores keys
 * verbatim (no prefix) in the `HomeWidgetPreferences` file
 * (`HomeWidgetPlugin.PREFERENCES`). Integrations based on the
 * `shared_preferences` file store the same keys under a `flutter.`
 * prefix in `FlutterSharedPreferences`, so reads check that file
 * second. See [readWidgetString]/[readWidgetBoolean].
 *
 * Clicks: play/pause and next are broadcast [PendingIntent]s to this
 * provider. [onReceive] forwards `WIDGET_PLAY_PAUSE` / `WIDGET_NEXT`
 * by starting [MainActivity] with the extra `widget_action`
 * (`play_pause`/`next`); MainActivity bridges it to Dart over the
 * "sonata/widget" channel (cold-start pull + warm push), where
 * `main.dart` routes it to the Conductor. Android 10+ background
 * activity-start restrictions may still block the [startActivity]
 * hop from a receiver when the app is fully backgrounded, in which
 * case the tap is dropped. Body/artwork taps open the app via an
 * activity [PendingIntent] directly.
 *
 * Artwork placeholder: `android.R.drawable` has no music-note
 * drawable (`ic_menu_music` does not exist in the SDK), so when no
 * bitmap can be decoded the layout's solid placeholder background
 * is left as-is rather than setting a resource.
 */
class SonataWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            appWidgetManager.updateAppWidget(appWidgetId, buildRemoteViews(context))
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val widgetAction = when (intent.action) {
            ACTION_PLAY_PAUSE -> VALUE_PLAY_PAUSE
            ACTION_NEXT -> VALUE_NEXT
            else -> null
        }
        if (widgetAction != null) {
            startMainActivity(context, widgetAction)
        } else {
            super.onReceive(context, intent)
        }
    }

    private fun buildRemoteViews(context: Context): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.sonata_widget)

        val title = readWidgetString(context, KEY_TITLE).ifBlank { "Sonata" }
        views.setTextViewText(R.id.widget_title, title)
        views.setTextViewText(R.id.widget_artist, readWidgetString(context, KEY_ARTIST))

        val playing = readWidgetBoolean(context, KEY_PLAYING)
        views.setImageViewResource(
            R.id.widget_play_pause,
            if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
        )
        views.setImageViewResource(R.id.widget_next, android.R.drawable.ic_media_next)

        // Null bitmap: leave the layout placeholder untouched.
        loadArtworkBitmap(readWidgetString(context, KEY_ART_URI))?.let { bitmap ->
            views.setImageViewBitmap(R.id.widget_artwork, bitmap)
        }

        val openIntent = activityPendingIntent(context, REQUEST_OPEN, widgetAction = null)
        views.setOnClickPendingIntent(R.id.widget_artwork, openIntent)
        views.setOnClickPendingIntent(R.id.widget_title, openIntent)
        views.setOnClickPendingIntent(R.id.widget_artist, openIntent)
        views.setOnClickPendingIntent(
            R.id.widget_play_pause,
            broadcastPendingIntent(context, ACTION_PLAY_PAUSE, REQUEST_PLAY_PAUSE),
        )
        views.setOnClickPendingIntent(
            R.id.widget_next,
            broadcastPendingIntent(context, ACTION_NEXT, REQUEST_NEXT),
        )
        return views
    }

    private fun mainActivityIntent(context: Context, widgetAction: String?): Intent {
        return Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            if (widgetAction != null) {
                putExtra(EXTRA_WIDGET_ACTION, widgetAction)
            }
        }
    }

    private fun activityPendingIntent(
        context: Context,
        requestCode: Int,
        widgetAction: String?,
    ): PendingIntent {
        return PendingIntent.getActivity(
            context,
            requestCode,
            mainActivityIntent(context, widgetAction),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun broadcastPendingIntent(
        context: Context,
        broadcastAction: String,
        requestCode: Int,
    ): PendingIntent {
        val intent = Intent(context, SonataWidgetProvider::class.java).apply {
            action = broadcastAction
        }
        return PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun startMainActivity(context: Context, widgetAction: String) {
        try {
            context.startActivity(mainActivityIntent(context, widgetAction))
        } catch (_: Exception) {
            // Best effort only: background activity-start restrictions
            // (Android 10+) or a missing activity drop the tap. Dart
            // does not consume `widget_action` yet either (follow-up).
        }
    }

    private fun readWidgetString(context: Context, key: String): String {
        val sources = listOf(
            PREFS_HOME_WIDGET to key,
            PREFS_FLUTTER to FLUTTER_PREFIX + key,
        )
        for ((prefsName, storedKey) in sources) {
            try {
                val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
                if (prefs.contains(storedKey)) {
                    return prefs.getString(storedKey, "") ?: ""
                }
            } catch (_: Exception) {
                // Type mismatch or unreadable file: try the next source.
            }
        }
        return ""
    }

    private fun readWidgetBoolean(context: Context, key: String): Boolean {
        val sources = listOf(
            PREFS_HOME_WIDGET to key,
            PREFS_FLUTTER to FLUTTER_PREFIX + key,
        )
        for ((prefsName, storedKey) in sources) {
            try {
                val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
                if (prefs.contains(storedKey)) {
                    return prefs.getBoolean(storedKey, false)
                }
            } catch (_: Exception) {
                // Type mismatch or unreadable file: try the next source.
            }
        }
        return false
    }

    /**
     * Downsampled decode of a local artwork file (path or `file://`
     * URI), or null for anything else. Guarded: decode failures and
     * out-of-memory leave the widget placeholder in place.
     */
    private fun loadArtworkBitmap(rawArtUri: String): Bitmap? {
        val value = rawArtUri.trim()
        if (value.isEmpty()) return null
        val path = when {
            value.startsWith("/") -> value
            value.startsWith("file://") -> try {
                Uri.parse(value).path
            } catch (_: Exception) {
                null
            }
            else -> null
        } ?: return null
        return try {
            val file = File(path)
            if (!file.isFile) {
                null
            } else {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                var sampleSize = 1
                val longestSide = maxOf(bounds.outWidth, bounds.outHeight)
                while (sampleSize < 64 && longestSide > MAX_ARTWORK_PX * sampleSize) {
                    sampleSize *= 2
                }
                val options = BitmapFactory.Options().apply {
                    inSampleSize = sampleSize
                }
                BitmapFactory.decodeFile(path, options)
            }
        } catch (_: Throwable) {
            null
        }
    }

    private companion object {
        const val ACTION_PLAY_PAUSE = "app.sifrmusic.sonata.WIDGET_PLAY_PAUSE"
        const val ACTION_NEXT = "app.sifrmusic.sonata.WIDGET_NEXT"
        const val EXTRA_WIDGET_ACTION = "widget_action"
        const val VALUE_PLAY_PAUSE = "play_pause"
        const val VALUE_NEXT = "next"

        const val KEY_TITLE = "widget_title"
        const val KEY_ARTIST = "widget_artist"
        const val KEY_PLAYING = "widget_playing"
        const val KEY_ART_URI = "widget_art_uri"

        const val PREFS_HOME_WIDGET = "HomeWidgetPreferences"
        const val PREFS_FLUTTER = "FlutterSharedPreferences"
        const val FLUTTER_PREFIX = "flutter."

        const val MAX_ARTWORK_PX = 256
        const val REQUEST_OPEN = 4100
        const val REQUEST_PLAY_PAUSE = 4101
        const val REQUEST_NEXT = 4102
    }
}
