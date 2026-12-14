package app.sifrmusic.sonata.widget

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.view.KeyEvent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.ActionParameters
import androidx.glance.action.actionParametersOf
import androidx.glance.action.actionStartActivity
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.state.updateAppWidgetState
import androidx.glance.background
import androidx.glance.currentState
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ContentScale
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.state.GlanceStateDefinition
import androidx.glance.state.PreferencesGlanceStateDefinition
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import app.sifrmusic.sonata.MainActivity
import app.sifrmusic.sonata.R
import java.net.URL

/** Preference keys shared with the Dart bridge (`sonata/widget` channel). */
object SonataWidgetKeys {
    val title = stringPreferencesKey("title")
    val artist = stringPreferencesKey("artist")
    val artUri = stringPreferencesKey("artUri")
    val isPlaying = booleanPreferencesKey("isPlaying")
    val bgArgb = intPreferencesKey("widget_bg")
    val nextTitle = stringPreferencesKey("nextTitle")
    val nextArtist = stringPreferencesKey("nextArtist")

    /**
     * Name of the SharedPreferences file the home_widget plugin uses
     * (verified against home_widget 0.10's HomeWidgetPlugin.PREFERENCES).
     */
    const val HOME_WIDGET_PREFS = "HomeWidgetPreferences"

    /** Prefix of the plugin's per-key "is a Double" marker entries. */
    const val DOUBLE_FLAG_PREFIX = "home_widget.double."
}

object WidgetActions {
    val key = ActionParameters.Key<String>("sonataWidgetAction")
    const val PLAY_PAUSE = "play_pause"
    const val NEXT = "next"
    const val PREVIOUS = "previous"
    // Favourite is intentionally absent in v1: it needs a Dart background
    // callback registered from main.dart (a later wave). Transport goes
    // through the media-button receiver instead (see TransportActionCallback).
}

/**
 * Widget transport: replays the tap as a media-button broadcast addressed
 * to audio_service's exported MediaButtonReceiver — the exact intent shape
 * its own notification buttons use — so no extra permissions, session
 * tokens, or Dart entrypoint registration are needed. When nothing is
 * playing (no audio service instance) the tap is simply dropped.
 */
class TransportActionCallback : ActionCallback {
    override suspend fun onAction(
        context: Context,
        glanceId: GlanceId,
        parameters: ActionParameters,
    ) {
        val keyCode = when (parameters[WidgetActions.key]) {
            WidgetActions.PLAY_PAUSE -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
            WidgetActions.NEXT -> KeyEvent.KEYCODE_MEDIA_NEXT
            WidgetActions.PREVIOUS -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            else -> return
        }
        try {
            val intent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
                component = ComponentName(
                    context,
                    "com.ryanheise.audioservice.MediaButtonReceiver",
                )
                putExtra(
                    Intent.EXTRA_KEY_EVENT,
                    KeyEvent(KeyEvent.ACTION_DOWN, keyCode),
                )
            }
            context.sendBroadcast(intent)
        } catch (_: Throwable) {
            // Best-effort: a dropped tap must never crash the widget host.
        }
    }
}

/** Writes a playback snapshot to every store MainActivity/the widget read. */
object SonataWidgetUpdater {
    suspend fun push(
        context: Context,
        title: String,
        artist: String,
        artUri: String?,
        isPlaying: Boolean,
        bgArgb: Int?,
        nextTitle: String?,
        nextArtist: String?,
    ) {
        try {
            val prefs = context.getSharedPreferences(
                SonataWidgetKeys.HOME_WIDGET_PREFS,
                Context.MODE_PRIVATE,
            )
            val editor = prefs.edit()
            // The plugin stores raw keys plus a per-key double marker;
            // mirror both so getWidgetData sees identical values.
            fun markNotDouble(key: String) =
                editor.putBoolean(SonataWidgetKeys.DOUBLE_FLAG_PREFIX + key, false)
            markNotDouble(SonataWidgetKeys.title.name)
            markNotDouble(SonataWidgetKeys.artist.name)
            markNotDouble(SonataWidgetKeys.artUri.name)
            markNotDouble(SonataWidgetKeys.isPlaying.name)
            markNotDouble(SonataWidgetKeys.nextTitle.name)
            markNotDouble(SonataWidgetKeys.nextArtist.name)
            editor
                .putString(SonataWidgetKeys.title.name, title)
                .putString(SonataWidgetKeys.artist.name, artist)
                .putString(SonataWidgetKeys.artUri.name, artUri.orEmpty())
                .putBoolean(SonataWidgetKeys.isPlaying.name, isPlaying)
                .apply {
                    if (bgArgb != null) {
                        markNotDouble(SonataWidgetKeys.bgArgb.name)
                        putInt(SonataWidgetKeys.bgArgb.name, bgArgb)
                    }
                }
                .putString(SonataWidgetKeys.nextTitle.name, nextTitle.orEmpty())
                .putString(SonataWidgetKeys.nextArtist.name, nextArtist.orEmpty())
                .apply()
        } catch (_: Throwable) {
        }
        try {
            val manager = GlanceAppWidgetManager(context)
            val ids = manager.getGlanceIds(SonataWidget::class.java)
            for (id in ids) {
                updateAppWidgetState(context, PreferencesGlanceStateDefinition, id) { current ->
                    current.toMutablePreferences().apply {
                        this[SonataWidgetKeys.title] = title
                        this[SonataWidgetKeys.artist] = artist
                        this[SonataWidgetKeys.artUri] = artUri.orEmpty()
                        this[SonataWidgetKeys.isPlaying] = isPlaying
                        if (bgArgb != null) this[SonataWidgetKeys.bgArgb] = bgArgb
                        this[SonataWidgetKeys.nextTitle] = nextTitle.orEmpty()
                        this[SonataWidgetKeys.nextArtist] = nextArtist.orEmpty()
                    }
                }
                SonataWidget().update(context, id)
            }
        } catch (_: Throwable) {
        }
    }
}

class SonataWidget : GlanceAppWidget() {
    override val sizeMode: SizeMode = SizeMode.Responsive(
        setOf(
            DpSize(110.dp, 56.dp),
            DpSize(250.dp, 110.dp),
            DpSize(250.dp, 250.dp),
        ),
    )
    override val stateDefinition: GlanceStateDefinition<*> =
        PreferencesGlanceStateDefinition

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val fallbackTitle = context.getString(R.string.sonata_widget_title)
        val fallbackArtist = context.getString(R.string.sonata_widget_artist)
        // No GlanceTheme wrapper: every element below uses explicit
        // ColorProviders, so the glance-material3 artifact is not needed.
        provideContent {
            Content(fallbackTitle, fallbackArtist)
        }
    }

    @Composable
    private fun Content(fallbackTitle: String, fallbackArtist: String) {
        val prefs = currentState<Preferences>()
        val size = LocalSize.current
        val context = LocalContext.current
        val title = prefs[SonataWidgetKeys.title]?.takeIf { it.isNotBlank() }
            ?: fallbackTitle
        val artist = prefs[SonataWidgetKeys.artist]?.takeIf { it.isNotBlank() }
            ?: fallbackArtist
        val isPlaying = prefs[SonataWidgetKeys.isPlaying] ?: false
        val bgArgb = prefs[SonataWidgetKeys.bgArgb]
        val artUri = prefs[SonataWidgetKeys.artUri].orEmpty()
        val nextTitle = prefs[SonataWidgetKeys.nextTitle].orEmpty()
        val nextArtist = prefs[SonataWidgetKeys.nextArtist].orEmpty()
        val bitmap = remember(artUri) { decodeArtwork(context, artUri) }

        val bg = Color(bgArgb ?: 0xFF1B1F24.toInt())
        val dark = isDark(bgArgb ?: 0xFF1B1F24.toInt())
        val colors = WidgetColors(
            bg = ColorProvider(bg),
            fg = ColorProvider(if (dark) Color.White else Color(0xFF14181D)),
            secondary = ColorProvider(
                if (dark) Color(0xFFB8C0C8) else Color(0xFF4A545E),
            ),
            buttonBg = ColorProvider(
                if (dark) Color(0xFF2A3138) else Color(0xFFE3E8EC),
            ),
        )

        Box(
            modifier = GlanceModifier
                .fillMaxSize()
                .background(colors.bg)
                .cornerRadius(24.dp)
                .clickable(actionStartActivity<MainActivity>())
                .padding(12.dp),
        ) {
            when {
                size.height < 80.dp || size.width < 160.dp ->
                    SmallLayout(title, artist, isPlaying, bitmap, colors)
                size.height < 180.dp ->
                    MediumLayout(title, artist, isPlaying, bitmap, colors)
                else ->
                    LargeLayout(title, artist, isPlaying, bitmap, colors, nextTitle, nextArtist)
            }
        }
    }

    @Composable
    private fun SmallLayout(
        title: String,
        artist: String,
        isPlaying: Boolean,
        bitmap: Bitmap?,
        colors: WidgetColors,
    ) {
        Row(
            modifier = GlanceModifier.fillMaxSize(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Artwork(bitmap, colors, GlanceModifier.size(32.dp), 10.dp, 18.dp)
            Spacer(GlanceModifier.width(8.dp))
            Column(modifier = GlanceModifier.defaultWeight()) {
                Text(
                    text = title,
                    style = TextStyle(
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Bold,
                        color = colors.fg,
                    ),
                    maxLines = 1,
                )
                Text(
                    text = artist,
                    style = TextStyle(fontSize = 11.sp, color = colors.secondary),
                    maxLines = 1,
                )
            }
            TransportButton(
                if (isPlaying) R.drawable.ic_sonata_pause else R.drawable.ic_sonata_play,
                if (isPlaying) "Pause" else "Play",
                WidgetActions.PLAY_PAUSE,
                colors,
                36.dp,
                20.dp,
            )
            Spacer(GlanceModifier.width(6.dp))
            TransportButton(
                R.drawable.ic_sonata_skip_next,
                "Next",
                WidgetActions.NEXT,
                colors,
                36.dp,
                20.dp,
            )
        }
    }

    @Composable
    private fun MediumLayout(
        title: String,
        artist: String,
        isPlaying: Boolean,
        bitmap: Bitmap?,
        colors: WidgetColors,
    ) {
        Row(
            modifier = GlanceModifier.fillMaxSize(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Artwork(bitmap, colors, GlanceModifier.size(64.dp), 14.dp, 36.dp)
            Spacer(GlanceModifier.width(12.dp))
            Column(modifier = GlanceModifier.defaultWeight()) {
                Text(
                    text = title,
                    style = TextStyle(
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Bold,
                        color = colors.fg,
                    ),
                    maxLines = 2,
                )
                Text(
                    text = artist,
                    style = TextStyle(fontSize = 12.sp, color = colors.secondary),
                    maxLines = 1,
                )
                Text(
                    text = if (isPlaying) "● Playing" else "Paused",
                    style = TextStyle(fontSize = 11.sp, color = colors.secondary),
                    maxLines = 1,
                )
            }
            TransportButton(
                R.drawable.ic_sonata_skip_previous,
                "Previous",
                WidgetActions.PREVIOUS,
                colors,
                40.dp,
                22.dp,
            )
            Spacer(GlanceModifier.width(6.dp))
            TransportButton(
                if (isPlaying) R.drawable.ic_sonata_pause else R.drawable.ic_sonata_play,
                if (isPlaying) "Pause" else "Play",
                WidgetActions.PLAY_PAUSE,
                colors,
                44.dp,
                24.dp,
            )
            Spacer(GlanceModifier.width(6.dp))
            TransportButton(
                R.drawable.ic_sonata_skip_next,
                "Next",
                WidgetActions.NEXT,
                colors,
                40.dp,
                22.dp,
            )
        }
    }

    @Composable
    private fun LargeLayout(
        title: String,
        artist: String,
        isPlaying: Boolean,
        bitmap: Bitmap?,
        colors: WidgetColors,
        nextTitle: String,
        nextArtist: String,
    ) {
        Column(modifier = GlanceModifier.fillMaxSize()) {
            Row(modifier = GlanceModifier.fillMaxWidth()) {
                Artwork(bitmap, colors, GlanceModifier.size(96.dp), 16.dp, 56.dp)
                Spacer(GlanceModifier.width(12.dp))
                Column(modifier = GlanceModifier.defaultWeight()) {
                    Text(
                        text = title,
                        style = TextStyle(
                            fontSize = 17.sp,
                            fontWeight = FontWeight.Bold,
                            color = colors.fg,
                        ),
                        maxLines = 2,
                    )
                    Text(
                        text = artist,
                        style = TextStyle(fontSize = 13.sp, color = colors.secondary),
                        maxLines = 1,
                    )
                    Spacer(GlanceModifier.height(4.dp))
                    Text(
                        text = if (isPlaying) "● Playing" else "Paused",
                        style = TextStyle(fontSize = 12.sp, color = colors.secondary),
                        maxLines = 1,
                    )
                }
            }
            Spacer(GlanceModifier.height(16.dp))
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                horizontalAlignment = Alignment.Horizontal.CenterHorizontally,
            ) {
                TransportButton(
                    R.drawable.ic_sonata_skip_previous,
                    "Previous",
                    WidgetActions.PREVIOUS,
                    colors,
                    48.dp,
                    26.dp,
                )
                Spacer(GlanceModifier.width(12.dp))
                TransportButton(
                    if (isPlaying) R.drawable.ic_sonata_pause else R.drawable.ic_sonata_play,
                    if (isPlaying) "Pause" else "Play",
                    WidgetActions.PLAY_PAUSE,
                    colors,
                    56.dp,
                    30.dp,
                )
                Spacer(GlanceModifier.width(12.dp))
                TransportButton(
                    R.drawable.ic_sonata_skip_next,
                    "Next",
                    WidgetActions.NEXT,
                    colors,
                    48.dp,
                    26.dp,
                )
            }
            if (nextTitle.isNotBlank()) {
                Spacer(GlanceModifier.height(14.dp))
                val upNext = if (nextArtist.isNotBlank()) {
                    "Up next: $nextTitle — $nextArtist"
                } else {
                    "Up next: $nextTitle"
                }
                Text(
                    text = upNext,
                    style = TextStyle(fontSize = 12.sp, color = colors.secondary),
                    maxLines = 2,
                )
            }
        }
    }

    @Composable
    private fun Artwork(
        bitmap: Bitmap?,
        colors: WidgetColors,
        modifier: GlanceModifier,
        corner: Dp,
        iconSize: Dp,
    ) {
        Box(modifier = modifier.cornerRadius(corner), contentAlignment = Alignment.Center) {
            if (bitmap != null) {
                Image(
                    provider = ImageProvider(bitmap),
                    contentDescription = "Artwork",
                    modifier = GlanceModifier.fillMaxSize().cornerRadius(corner),
                    contentScale = ContentScale.Crop,
                )
            } else {
                Image(
                    provider = ImageProvider(R.drawable.ic_sonata_music_note),
                    contentDescription = "Artwork",
                    modifier = GlanceModifier.size(iconSize),
                    colorFilter = ColorFilter.tint(colors.secondary),
                )
            }
        }
    }

    @Composable
    private fun TransportButton(
        iconRes: Int,
        description: String,
        action: String,
        colors: WidgetColors,
        buttonSize: Dp,
        iconSize: Dp,
    ) {
        val params = actionParametersOf(WidgetActions.key to action)
        Box(
            modifier = GlanceModifier
                .size(buttonSize)
                .cornerRadius(buttonSize / 2)
                .background(colors.buttonBg)
                .clickable(actionRunCallback<TransportActionCallback>(params)),
            contentAlignment = Alignment.Center,
        ) {
            Image(
                provider = ImageProvider(iconRes),
                contentDescription = description,
                modifier = GlanceModifier.size(iconSize),
                colorFilter = ColorFilter.tint(colors.fg),
            )
        }
    }

    private data class WidgetColors(
        val bg: ColorProvider,
        val fg: ColorProvider,
        val secondary: ColorProvider,
        val buttonBg: ColorProvider,
    )

    private fun isDark(argb: Int): Boolean {
        val r = (argb shr 16) and 0xFF
        val g = (argb shr 8) and 0xFF
        val b = argb and 0xFF
        return 0.2126 * r + 0.7152 * g + 0.0722 * b < 128
    }

    private fun decodeArtwork(context: Context, artUri: String): Bitmap? {
        if (artUri.isBlank()) return null
        return try {
            val bytes = if (artUri.startsWith("http://") || artUri.startsWith("https://")) {
                URL(artUri).openStream().use { it.readBytes() }
            } else {
                context.contentResolver.openInputStream(Uri.parse(artUri))
                    ?.use { it.readBytes() } ?: return null
            }
            if (bytes.isEmpty()) return null
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            var sample = 1
            while ((bounds.outWidth / sample) > 512 || (bounds.outHeight / sample) > 512) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        } catch (_: Throwable) {
            null
        }
    }
}

class SonataWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = SonataWidget()
}
