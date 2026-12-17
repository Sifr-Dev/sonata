package app.sifrmusic.sonata

import android.Manifest
import android.content.ComponentName
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.MediaStore.Audio.Media as AudioMedia
import android.provider.MediaStore.Video.Media as VideoMedia
import android.util.Log
import android.util.Size
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Native platform layer for the `sonata/library` and `sonata/tags`
 * channels (see docs/DESIGN.md; keys match `Track.deviceRow`).
 *
 * Executor routing: scans and tag writes on [ioPool] (4 threads),
 * artwork thumbnails on [thumbPool] so slow bitmap work cannot starve
 * scans, waveform decode alone on [waveformWorker] (single thread) so a
 * long MediaCodec decode never blocks either pool. All replies are
 * posted back to the platform thread; a handler failure becomes
 * `result.error("native", …)` (tag-format rejection: `"unsupported"`),
 * never a crash.
 *
 * Legacy aliases kept for the previous Dart bridge: `cover` = `artwork`,
 * `access`/`allFiles` permission helpers, `writeMp3` = `writeTags`.
 *
 * Extends audio_service's [AudioServiceActivity] (≈ FlutterActivity +
 * shared-engine linking) so background playback keeps the same engine
 * the Dart audio handler runs on, as the previous app did.
 */
open class MainActivity : AudioServiceActivity() {

    private val ioPool = Executors.newFixedThreadPool(4)
    private val thumbPool = Executors.newFixedThreadPool(2)
    private val waveformWorker = Executors.newSingleThreadExecutor()
    private val writeBack by lazy { PendingWriteBack(applicationContext) }

    private val audioPermission: String
        get() = if (Build.VERSION.SDK_INT >= 33) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private var pendingPermissionResult: MethodChannel.Result? = null

    // Home-widget actions ("play_pause" / "next") forwarded by
    // SonataWidgetProvider via MainActivity intent extras. Captured in
    // onCreate/onNewIntent; consumed by Dart via the "sonata/widget"
    // channel ("takePendingAction" pull + "widgetAction" push).
    private var pendingWidgetAction: String? = null
    private var widgetChannel: MethodChannel? = null

    // Multicast lock for SSDP/mDNS discovery: Android drops
    // multicast packets unless a WifiManager.MulticastLock is held.
    // Reference-counted here (concurrent DLNA + Chromecast discovery
    // passes each acquire once); released forcibly in onDestroy.
    private var multicastLock: WifiManager.MulticastLock? = null
    private var multicastLockCount = 0

    /** Enables exactly the launcher alias for [name] (standard/wave/disc). */
    private fun setAppIcon(name: String): Boolean {
        val aliases = mapOf(
            "standard" to "app.sifrmusic.sonata.IconDefault",
            "wave" to "app.sifrmusic.sonata.IconWave",
            "disc" to "app.sifrmusic.sonata.IconDisc",
        )
        val chosen = aliases[name] ?: aliases["standard"]!!
        return try {
            val pm = packageManager
            for ((_, className) in aliases) {
                pm.setComponentEnabledSetting(
                    ComponentName(packageName, className),
                    if (className == chosen) {
                        PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                    } else {
                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                    },
                    PackageManager.DONT_KILL_APP,
                )
            }
            Log.i(TAG, "app icon set to $name")
            true
        } catch (t: Throwable) {
            Log.w(TAG, "app icon switch failed", t)
            false
        }
    }

    @Synchronized
    private fun acquireMulticastLock(): Boolean {
        if (multicastLockCount == 0) {
            try {
                val wifi = applicationContext.getSystemService(WIFI_SERVICE) as? WifiManager
                val lock = wifi?.createMulticastLock("sonata-discovery")
                if (lock != null) {
                    lock.setReferenceCounted(false)
                    lock.acquire()
                    multicastLock = lock
                }
            } catch (t: Throwable) {
                Log.w(TAG, "multicast lock acquire failed", t)
                multicastLock = null
            }
        }
        multicastLockCount++
        val held = multicastLock?.isHeld == true
        Log.i(TAG, "multicast lock acquire count=$multicastLockCount held=$held")
        return held
    }

    @Synchronized
    private fun releaseMulticastLock() {
        if (multicastLockCount > 0) multicastLockCount--
        if (multicastLockCount == 0) {
            try {
                if (multicastLock?.isHeld == true) multicastLock?.release()
            } catch (t: Throwable) {
                Log.w(TAG, "multicast lock release failed", t)
            }
            multicastLock = null
        }
        Log.i(TAG, "multicast lock release count=$multicastLockCount")
    }

    // Audio-output routing for per-output sound profiles: pushes
    // "routeChanged" (wired/bluetooth/usb/speaker/other) to Dart on
    // the "sonata/audioRoute" channel whenever the output set changes.
    private var audioRouteChannel: MethodChannel? = null
    private var lastRouteType: String? = null
    private val audioDeviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
            pushAudioRoute()
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
            pushAudioRoute()
        }
    }

    private fun currentOutputType(): String {
        val am = getSystemService(AUDIO_SERVICE) as? AudioManager ?: return "other"
        val devices = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        fun has(type: Int): Boolean = devices.any { it.type == type }
        return when {
            has(AudioDeviceInfo.TYPE_WIRED_HEADPHONES) ||
                has(AudioDeviceInfo.TYPE_WIRED_HEADSET) -> "wired"
            has(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP) -> "bluetooth"
            has(AudioDeviceInfo.TYPE_USB_HEADSET) ||
                has(AudioDeviceInfo.TYPE_USB_DEVICE) -> "usb"
            has(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) -> "speaker"
            else -> "other"
        }
    }

    /** Hi-res output info for the preferred output device. */
    private fun outputInfo(): Map<String, Any?> {
        val type = currentOutputType()
        var sampleRate = 0
        var bits: Int? = null
        var floatPcm = false
        var channels = 0
        var deviceName: String? = null
        try {
            val am = getSystemService(AUDIO_SERVICE) as? AudioManager
            val propRate = am?.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)
            sampleRate = propRate?.toIntOrNull() ?: 0
            if (Build.VERSION.SDK_INT >= 23 && am != null) {
                val devices = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                val device = preferredOutputDevice(devices)
                if (device != null) {
                    deviceName = device.productName?.toString()
                    val rates = device.sampleRates
                    if (rates.isNotEmpty()) {
                        sampleRate = rates.maxOrNull() ?: sampleRate
                    }
                    val encodings = device.encodings ?: intArrayOf()
                    when {
                        AudioFormat.ENCODING_PCM_FLOAT in encodings -> {
                            bits = 32
                            floatPcm = true
                        }
                        AudioFormat.ENCODING_PCM_24BIT_PACKED in encodings -> bits = 24
                        AudioFormat.ENCODING_PCM_16BIT in encodings -> bits = 16
                    }
                    val masks = device.channelMasks ?: intArrayOf()
                    val mask = masks.firstOrNull { it != 0 } ?: 0
                    channels = Integer.bitCount(mask)
                }
            }
        } catch (_: Exception) {
            // Best-effort probe: Dart falls back to partial info.
        }
        return mapOf(
            "type" to type,
            "sampleRate" to sampleRate,
            "bits" to bits,
            "floatPcm" to floatPcm,
            "channels" to channels,
            "deviceName" to deviceName,
        )
    }

    private fun preferredOutputDevice(devices: Array<AudioDeviceInfo>): AudioDeviceInfo? {
        fun firstOf(vararg types: Int): AudioDeviceInfo? =
            devices.firstOrNull { it.type in types }
        return firstOf(
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
        ) ?: firstOf(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP)
            ?: firstOf(AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE)
            ?: firstOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
            ?: devices.firstOrNull()
    }

    private fun pushAudioRoute() {
        val type = currentOutputType()
        if (type == lastRouteType) return
        lastRouteType = type
        try {
            audioRouteChannel?.invokeMethod("routeChanged", type)
        } catch (_: Exception) {
            // Dart side not ready yet; currentRoute pull covers startup.
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureWidgetAction(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureWidgetAction(intent)
    }

    private fun captureWidgetAction(source: Intent?) {
        val action = source?.getStringExtra("widget_action") ?: return
        pendingWidgetAction = action
        // Warm engine: push straight to Dart when the channel exists.
        try {
            widgetChannel?.invokeMethod("widgetAction", action)
            pendingWidgetAction = null
        } catch (_: Exception) {
            // Dart not registered yet; takePendingAction will pull it.
        }
    }

    // MediaStore change tracking for cheap scan skipping. On API 30+
    // MediaStore.getGeneration is authoritative (persists across
    // processes); the observer counter is the pre-30 fallback, seeded
    // per process so a restart never collides with a stored value.
    @Volatile private var mediaObserverGeneration: Long = System.currentTimeMillis()
    private var mediaObserver: ContentObserver? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        ensureMediaObserver()
        // Finish any tag save a killed process left half-written, off
        // the UI thread. Best-effort: never break engine setup.
        try {
            ioPool.execute {
                try {
                    val restored = writeBack.recoverPending()
                    if (restored.isNotEmpty()) {
                        Log.i(TAG, "recovered ${restored.size} tag write(s)")
                    }
                } catch (t: Throwable) {
                    Log.w(TAG, "metadata recovery failed", t)
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "could not schedule metadata recovery", t)
        }

        MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/library")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "access" -> handleAccess(call, result)
                    "allFiles" -> handleAllFiles(result)
                    "mediaGeneration" -> result.success(mediaGeneration())
                    "scan" -> dispatch(ioPool, result) { scanMedia(video = false) }
                    "scanVideos" -> dispatch(ioPool, result) { scanMedia(video = true) }
                    "artwork", "cover" ->
                        dispatch(thumbPool, result) { artworkBytes(call.arguments) }
                    "waveform" ->
                        dispatch(waveformWorker, result) { waveformPeaks(call.arguments) }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/tags")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "writeTags", "writeMp3" -> handleWriteTags(call, result)
                    "readTags" -> handleReadTags(call, result)
                    else -> result.notImplemented()
                }
            }

        // Home-widget actions: Dart pulls any cold-start action via
        // "takePendingAction" and receives warm pushes as
        // "widgetAction" method calls from captureWidgetAction.
        widgetChannel =
            MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/widget")
                .also { channel ->
                    channel.setMethodCallHandler { call, result ->
                        when (call.method) {
                            "takePendingAction" -> {
                                val action = pendingWidgetAction
                                pendingWidgetAction = null
                                result.success(action)
                            }
                            else -> result.notImplemented()
                        }
                    }
                }
        // A cold-start action captured before the engine existed is
        // delivered by Dart's takePendingAction pull — nothing to push.

        // Audio-route channel: Dart pulls "currentRoute" at startup
        // and receives "routeChanged" pushes on output changes.
        audioRouteChannel =
            MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/audioRoute")
                .also { channel ->
                    channel.setMethodCallHandler { call, result ->
                        when (call.method) {
                            "currentRoute" -> result.success(currentOutputType())
                            "outputInfo" -> result.success(outputInfo())
                            else -> result.notImplemented()
                        }
                    }
                }
        if (Build.VERSION.SDK_INT >= 23) {
            try {
                val am = getSystemService(AUDIO_SERVICE) as AudioManager
                am.registerAudioDeviceCallback(audioDeviceCallback, null)
                lastRouteType = currentOutputType()
            } catch (t: Throwable) {
                Log.w(TAG, "audio route callback registration failed", t)
            }
        }

        // App-icon channel: switches the enabled launcher alias
        // (see lib/data/app_icon.dart). MainActivity itself always
        // stays enabled; only the aliases toggle.
        MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/appIcon")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "set" -> result.success(setAppIcon(call.argument<String>("name") ?: "standard"))
                    else -> result.notImplemented()
                }
            }

        // Multicast-lock channel: Dart holds the lock across SSDP /
        // mDNS discovery passes so multicast replies actually reach
        // the socket (see lib/data/cast/multicast_lock.dart).
        MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/multicast")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> result.success(acquireMulticastLock())
                    "release" -> {
                        releaseMulticastLock()
                        result.success(null)
                    }
                    "held" -> result.success(multicastLock?.isHeld == true)
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_PERMISSIONS) {
            val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    override fun onDestroy() {
        try {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        } catch (_: Throwable) {
            // Best-effort teardown.
        }
        multicastLock = null
        multicastLockCount = 0
        unregisterMediaObserver()
        ioPool.shutdownNow()
        thumbPool.shutdownNow()
        waveformWorker.shutdownNow()
        super.onDestroy()
    }

    // --- channel plumbing --------------------------------------------------

    private fun dispatch(executor: Executor, result: MethodChannel.Result, work: () -> Any?) {
        try {
            executor.execute {
                try {
                    val data = work()
                    replySuccess(result, data)
                } catch (t: Throwable) {
                    Log.w(TAG, "native call failed", t)
                    replyError(result, "native", t.message ?: t.javaClass.simpleName)
                }
            }
        } catch (t: Throwable) {
            replyError(result, "native", t.message ?: t.javaClass.simpleName)
        }
    }

    private fun replySuccess(result: MethodChannel.Result, data: Any?) {
        runOnUiThread {
            try {
                result.success(data)
            } catch (_: Throwable) {
                // Engine gone; nothing left to reply to.
            }
        }
    }

    private fun replyError(result: MethodChannel.Result, code: String, message: String?) {
        runOnUiThread {
            try {
                result.error(code, message, null)
            } catch (_: Throwable) {
                // Engine gone; nothing left to reply to.
            }
        }
    }

    /** Legacy: `access(true)` prompts for the audio permission. */
    private fun handleAccess(call: MethodCall, result: MethodChannel.Result) {
        if (checkSelfPermission(audioPermission) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
        } else if (call.arguments == true && pendingPermissionResult == null) {
            pendingPermissionResult = result
            try {
                requestPermissions(arrayOf(audioPermission), REQUEST_PERMISSIONS)
            } catch (t: Throwable) {
                pendingPermissionResult = null
                Log.w(TAG, "permission request failed", t)
                result.success(false)
            }
        } else {
            result.success(false)
        }
    }

    /** Legacy: opens the all-files-access settings screen (API 30+). */
    private fun handleAllFiles(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= 30 && !Environment.isExternalStorageManager()) {
            try {
                try {
                    startActivity(
                        Intent(
                            android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                            Uri.parse("package:$packageName"),
                        ),
                    )
                } catch (_: Exception) {
                    startActivity(Intent(android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                }
            } catch (t: Throwable) {
                Log.w(TAG, "all-files settings unavailable", t)
            }
            result.success(false)
        } else {
            result.success(true)
        }
    }

    // --- media generation --------------------------------------------------

    private fun ensureMediaObserver() {
        if (mediaObserver != null) return
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                mediaObserverGeneration++
            }
        }
        var registered = false
        try {
            contentResolver.registerContentObserver(
                AudioMedia.EXTERNAL_CONTENT_URI, true, observer)
            registered = true
        } catch (t: Throwable) {
            Log.w(TAG, "audio media observer registration failed", t)
        }
        try {
            contentResolver.registerContentObserver(
                VideoMedia.EXTERNAL_CONTENT_URI, true, observer)
        } catch (t: Throwable) {
            Log.w(TAG, "video media observer registration failed", t)
        }
        if (registered) mediaObserver = observer
    }

    private fun unregisterMediaObserver() {
        val observer = mediaObserver ?: return
        mediaObserver = null
        try {
            contentResolver.unregisterContentObserver(observer)
        } catch (_: Exception) {
        }
    }

    private fun mediaGeneration(): Long {
        ensureMediaObserver()
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                return MediaStore.getGeneration(
                    applicationContext, MediaStore.VOLUME_EXTERNAL_PRIMARY)
            } catch (t: Throwable) {
                Log.w(TAG, "MediaStore.getGeneration failed", t)
            }
        }
        return mediaObserverGeneration
    }

    // --- scan --------------------------------------------------------------

    /**
     * Shared audio/video scan. Emits exactly the `Track.deviceRow` keys.
     * A provider that rejects an extended column (older media providers
     * without e.g. `disc_number`) falls back to a core projection; the
     * row builder is column-index based, so missing columns default.
     * Without the media permission the query throws SecurityException:
     * that is an empty library, not a native failure.
     */
    private fun scanMedia(video: Boolean): List<Map<String, Any?>> {
        val root = if (video) VideoMedia.EXTERNAL_CONTENT_URI else AudioMedia.EXTERNAL_CONTENT_URI
        val sort = if (video) VideoMedia.DEFAULT_SORT_ORDER else AudioMedia.DEFAULT_SORT_ORDER
        val core = arrayOf(
            AudioMedia._ID, AudioMedia.TITLE, AudioMedia.DURATION,
            AudioMedia.DATE_MODIFIED, AudioMedia.SIZE, AudioMedia.DATA,
            AudioMedia.DISPLAY_NAME, AudioMedia.RELATIVE_PATH,
        )
        val full = if (video) {
            arrayOf(
                VideoMedia._ID, VideoMedia.TITLE, VideoMedia.DURATION, VideoMedia.YEAR,
                VideoMedia.DATE_MODIFIED, VideoMedia.SIZE, VideoMedia.DATA,
                VideoMedia.DISPLAY_NAME, VideoMedia.RELATIVE_PATH,
            )
        } else {
            arrayOf(
                AudioMedia._ID, AudioMedia.TITLE, AudioMedia.ARTIST, AudioMedia.ALBUM,
                AudioMedia.ALBUM_ARTIST, AudioMedia.COMPOSER, AudioMedia.GENRE,
                AudioMedia.DURATION, AudioMedia.YEAR, AudioMedia.TRACK,
                AudioMedia.DISC_NUMBER, AudioMedia.DATE_MODIFIED, AudioMedia.SIZE,
                AudioMedia.DATA, AudioMedia.DISPLAY_NAME, AudioMedia.RELATIVE_PATH,
                AudioMedia.ALBUM_ID,
            )
        }
        return try {
            queryMedia(root, full, sort, video)
        } catch (e: IllegalArgumentException) {
            Log.w(TAG, "extended MediaStore projection rejected; retrying core", e)
            try {
                queryMedia(root, core, sort, video)
            } catch (se: SecurityException) {
                Log.w(TAG, "media scan denied", se)
                emptyList()
            }
        } catch (e: SecurityException) {
            Log.w(TAG, "media scan denied", e)
            emptyList()
        }
    }

    private fun queryMedia(
        root: Uri,
        projection: Array<String>,
        sort: String,
        video: Boolean,
    ): List<Map<String, Any?>> {
        val rows = mutableListOf<Map<String, Any?>>()
        val cursor = contentResolver.query(
            root, projection, "${AudioMedia.DURATION} > 0", null, sort) ?: return rows
        cursor.use { c ->
            fun idx(column: String) = c.getColumnIndex(column)
            fun str(i: Int): String = if (i < 0 || c.isNull(i)) "" else c.getString(i) ?: ""
            fun lng(i: Int): Long = if (i < 0 || c.isNull(i)) 0L else c.getLong(i)
            fun int(i: Int): Int = if (i < 0 || c.isNull(i)) 0 else c.getInt(i)

            val iId = idx(AudioMedia._ID)
            val iTitle = idx(AudioMedia.TITLE)
            val iArtist = idx(AudioMedia.ARTIST)
            val iAlbum = idx(AudioMedia.ALBUM)
            val iAlbumArtist = idx(AudioMedia.ALBUM_ARTIST)
            val iComposer = idx(AudioMedia.COMPOSER)
            val iGenre = idx(AudioMedia.GENRE)
            val iDuration = idx(AudioMedia.DURATION)
            val iYear = idx(AudioMedia.YEAR)
            val iTrack = idx(AudioMedia.TRACK)
            val iDisc = idx(AudioMedia.DISC_NUMBER)
            val iModified = idx(AudioMedia.DATE_MODIFIED)
            val iSize = idx(AudioMedia.SIZE)
            val iData = idx(AudioMedia.DATA)
            val iDisplay = idx(AudioMedia.DISPLAY_NAME)
            val iRelative = idx(AudioMedia.RELATIVE_PATH)
            val iAlbumId = idx(AudioMedia.ALBUM_ID)

            while (c.moveToNext()) {
                val displayName = str(iDisplay)
                val dataPath = str(iData)
                val rawTitle = str(iTitle)
                val title = rawTitle.ifBlank { displayName.substringBeforeLast('.') }
                val relative = str(iRelative)
                val folder = relative.trimEnd('/').substringAfterLast('/').ifBlank {
                    File(dataPath).parentFile?.name ?: ""
                }
                val albumId = lng(iAlbumId)
                val modifiedSec = lng(iModified)
                rows.add(
                    mapOf<String, Any?>(
                        "id" to lng(iId),
                        "title" to title,
                        "artist" to str(iArtist),
                        "album" to str(iAlbum),
                        "albumArtist" to str(iAlbumArtist),
                        "composer" to str(iComposer),
                        "genre" to str(iGenre),
                        "durationMs" to lng(iDuration),
                        "artUri" to if (!video && albumId > 0) {
                            "content://media/external/audio/albumart/$albumId"
                        } else {
                            null
                        },
                        "folder" to folder,
                        "format" to extensionUpper(displayName).ifEmpty { extensionUpper(dataPath) },
                        "year" to int(iYear),
                        "track" to int(iTrack),
                        "disc" to int(iDisc),
                        "modifiedMs" to if (modifiedSec > 0) modifiedSec * 1000L else 0L,
                        "sizeBytes" to lng(iSize),
                        "dataPath" to dataPath,
                        "displayName" to displayName,
                    ),
                )
            }
        }
        return rows
    }

    private fun extensionUpper(name: String): String {
        val base = name.substringAfterLast('/')
        val dot = base.lastIndexOf('.')
        if (dot <= 0 || dot >= base.length - 1) return ""
        return base.substring(dot + 1).uppercase()
    }

    // --- id / uri resolution ----------------------------------------------

    /**
     * Accepts a content:// uri string as-is, a bare digit MediaStore id
     * (expanded to the audio media uri), a Number id, or an absolute
     * file path. Anything else is unresolvable.
     */
    private fun resolveUri(raw: Any?): Uri? {
        return when (raw) {
            is Number -> ContentUris.withAppendedId(
                AudioMedia.EXTERNAL_CONTENT_URI, raw.toLong())
            is String -> {
                val s = raw.trim()
                when {
                    s.isEmpty() -> null
                    s.contains("://") -> runCatching { Uri.parse(s) }.getOrNull()
                    s.all { it.isDigit() } -> runCatching {
                        Uri.parse("content://media/external/audio/media/$s")
                    }.getOrNull()
                    s.startsWith("/") -> Uri.fromFile(File(s))
                    else -> null
                }
            }
            else -> null
        }
    }

    private fun resolvePath(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(AudioMedia.DATA), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val i = c.getColumnIndex(AudioMedia.DATA)
                    if (i >= 0 && !c.isNull(i)) c.getString(i) else null
                } else {
                    null
                }
            }
        } catch (_: Throwable) {
            null
        }
    }

    // --- artwork -----------------------------------------------------------

    /**
     * JPEG bytes for a track id (String, digit string, Number, content
     * uri, or {id, size} map; size defaults to 720, clamped 16..2048),
     * or null when no artwork can be loaded.
     */
    private fun artworkBytes(args: Any?): ByteArray? {
        val idRaw: Any?
        val sizeRaw: Any?
        if (args is Map<*, *>) {
            idRaw = args["id"]
            sizeRaw = args["size"]
        } else {
            idRaw = args
            sizeRaw = null
        }
        val requested = (sizeRaw as? Number)?.toInt()
            ?: (sizeRaw as? String)?.toIntOrNull()
            ?: 720
        val px = requested.coerceIn(16, 2048)
        val uri = resolveUri(idRaw) ?: return null
        val bmp = loadArtworkBitmap(uri, px) ?: return null
        return try {
            val out = ByteArrayOutputStream()
            if (bmp.compress(Bitmap.CompressFormat.JPEG, 80, out)) {
                out.toByteArray().takeIf { it.isNotEmpty() }
            } else {
                null
            }
        } catch (t: Throwable) {
            Log.w(TAG, "artwork compress failed", t)
            null
        } finally {
            try {
                bmp.recycle()
            } catch (_: Throwable) {
            }
        }
    }

    private fun loadArtworkBitmap(uri: Uri, px: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= 29) {
            try {
                return contentResolver.loadThumbnail(uri, Size(px, px), null)
            } catch (t: Throwable) {
                Log.d(TAG, "loadThumbnail failed, falling back: ${t.javaClass.simpleName}")
            }
        }
        // Pre-API-29 / provider-refusal fallback: embedded picture,
        // downscaled to the requested size.
        return try {
            val retriever = android.media.MediaMetadataRetriever()
            try {
                if (uri.scheme == "file") {
                    retriever.setDataSource(uri.path)
                } else {
                    retriever.setDataSource(this, uri)
                }
                val picture = retriever.embeddedPicture ?: return null
                val decoded = BitmapFactory.decodeByteArray(picture, 0, picture.size)
                    ?: return null
                val longest = max(decoded.width, decoded.height)
                if (longest > px && longest > 0) {
                    val scale = px.toFloat() / longest.toFloat()
                    val scaled = Bitmap.createScaledBitmap(
                        decoded,
                        (decoded.width * scale).toInt().coerceAtLeast(1),
                        (decoded.height * scale).toInt().coerceAtLeast(1),
                        true,
                    )
                    if (scaled !== decoded) decoded.recycle()
                    scaled
                } else {
                    decoded
                }
            } finally {
                try {
                    retriever.release()
                } catch (_: Throwable) {
                }
            }
        } catch (t: Throwable) {
            Log.d(TAG, "embedded artwork fallback failed: ${t.javaClass.simpleName}")
            null
        }
    }

    // --- waveform ----------------------------------------------------------

    /**
     * RMS peaks (0..1, [WAVEFORM_BUCKETS] buckets) decoded with
     * MediaExtractor + MediaCodec (PCM16, downmixed to mono).
     *
     * Deadline is ~20s: on timeout the peaks decoded so far are returned
     * as a partial waveform — buckets are assigned by presentation-time
     * proportion of the track duration, so buckets past the decoded
     * prefix stay 0.0 (pad) rather than being stretched. Only a complete
     * decode (end-of-stream seen) is written to the disk cache.
     *
     * Disk cache: `cacheDir/waveforms/<sanitizedId>_<modifiedMs>.bin`,
     * big-endian Float32 peaks. modifiedMs is the resolved file's
     * lastModified (0 when unresolvable), so an edited file misses and
     * re-decodes. Writes are tmp + rename; the cache is pruned to 50MB
     * oldest-first after each write.
     */
    private fun waveformPeaks(args: Any?): List<Double> {
        val idRaw: Any? = if (args is Map<*, *>) {
            args["id"] ?: args["uri"] ?: args["path"]
        } else {
            args
        }
        val uri = resolveUri(idRaw) ?: return emptyList()
        val modifiedMs = try {
            val path = resolvePath(uri)
                ?: if (uri.scheme == "file") uri.path else null
            path?.let { File(it).takeIf { f -> f.isFile }?.lastModified() } ?: 0L
        } catch (_: Throwable) {
            0L
        }
        val cacheFile = waveformCacheFile(uri.toString(), modifiedMs)
        readWaveformCache(cacheFile)?.let { return it }

        // (presentationTimeUs, sumSq, frames) per decoded output buffer.
        val chunks = mutableListOf<Triple<Long, Double, Int>>()
        var extractor: android.media.MediaExtractor? = null
        var codec: android.media.MediaCodec? = null
        var durationUs = -1L
        var sawOutputEnd = false
        try {
            extractor = android.media.MediaExtractor()
            try {
                extractor.setDataSource(this, uri, null)
            } catch (_: Throwable) {
                val path = resolvePath(uri) ?: throw IllegalArgumentException("unreadable source")
                extractor.setDataSource(path)
            }
            var trackIndex = -1
            var format: android.media.MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                if (f.getString(android.media.MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    trackIndex = i
                    format = f
                    break
                }
            }
            if (trackIndex < 0 || format == null) return emptyList()
            val mime = format.getString(android.media.MediaFormat.KEY_MIME) ?: return emptyList()
            durationUs = try {
                format.getLong(android.media.MediaFormat.KEY_DURATION)
            } catch (_: Exception) {
                -1L
            }
            val channels = try {
                format.getInteger(android.media.MediaFormat.KEY_CHANNEL_COUNT)
            } catch (_: Exception) {
                2
            }.coerceIn(1, 8)
            extractor.selectTrack(trackIndex)
            codec = android.media.MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()
            val info = android.media.MediaCodec.BufferInfo()
            var sawInputEnd = false
            val deadline = System.currentTimeMillis() + WAVEFORM_DEADLINE_MS
            while (!sawOutputEnd && System.currentTimeMillis() < deadline) {
                if (!sawInputEnd) {
                    val inIndex = codec.dequeueInputBuffer(10_000)
                    if (inIndex >= 0) {
                        val inBuf = codec.getInputBuffer(inIndex)
                        if (inBuf != null) {
                            val size = extractor.readSampleData(inBuf, 0)
                            if (size < 0) {
                                codec.queueInputBuffer(
                                    inIndex, 0, 0, 0,
                                    android.media.MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                sawInputEnd = true
                            } else {
                                codec.queueInputBuffer(inIndex, 0, size, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                        }
                    }
                }
                val outIndex = codec.dequeueOutputBuffer(info, 10_000)
                if (outIndex >= 0) {
                    val outBuf = codec.getOutputBuffer(outIndex)
                    if (outBuf != null && info.size > 0) {
                        val bytes = ByteArray(info.size)
                        outBuf.position(info.offset)
                        outBuf.limit(info.offset + info.size)
                        outBuf.get(bytes)
                        val frameBytes = 2 * channels
                        var sumSq = 0.0
                        var frames = 0
                        var i = 0
                        while (i + frameBytes <= bytes.size) {
                            var avg = 0.0
                            for (ch in 0 until channels) {
                                val o = i + ch * 2
                                val sample = (bytes[o].toInt() and 0xFF) or
                                    ((bytes[o + 1].toInt() and 0xFF) shl 8)
                                val signed = sample.toShort().toInt() / 32768.0
                                avg += signed
                            }
                            avg /= channels
                            sumSq += avg * avg
                            frames++
                            i += frameBytes
                        }
                        if (frames > 0) {
                            chunks.add(
                                Triple(max(info.presentationTimeUs, 0L), sumSq, frames))
                        }
                    }
                    codec.releaseOutputBuffer(outIndex, false)
                    if (info.flags and android.media.MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                        sawOutputEnd = true
                    }
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "waveform decode failed", t)
        } finally {
            try {
                codec?.stop()
            } catch (_: Throwable) {
            }
            try {
                codec?.release()
            } catch (_: Throwable) {
            }
            try {
                extractor?.release()
            } catch (_: Throwable) {
            }
        }

        if (chunks.isEmpty()) return emptyList()
        val peaks = peaksFromChunks(chunks, durationUs)
        if (sawOutputEnd) {
            writeWaveformCache(cacheFile, peaks.map { it.toFloat() }.toFloatArray())
        }
        return peaks
    }

    private fun peaksFromChunks(
        chunks: List<Triple<Long, Double, Int>>,
        durationUs: Long,
    ): List<Double> {
        val maxPts = chunks.maxOfOrNull { it.first } ?: 0L
        val effectiveDuration = if (durationUs > 0) durationUs else max(maxPts, 1L)
        val sums = DoubleArray(WAVEFORM_BUCKETS)
        val counts = IntArray(WAVEFORM_BUCKETS)
        for ((pts, sumSq, frames) in chunks) {
            val bucket = ((pts.toDouble() / effectiveDuration.toDouble()) *
                WAVEFORM_BUCKETS).toInt().coerceIn(0, WAVEFORM_BUCKETS - 1)
            sums[bucket] += sumSq
            counts[bucket] += frames
        }
        return List(WAVEFORM_BUCKETS) { b ->
            if (counts[b] == 0) {
                0.0
            } else {
                (sqrt(sums[b] / counts[b].toDouble()) * 2.6).coerceIn(0.0, 1.0)
            }
        }
    }

    private fun waveformCacheFile(id: String, modifiedMs: Long): File {
        val dir = File(cacheDir, "waveforms")
        val safe = id.replace(Regex("[^A-Za-z0-9._-]"), "_").take(180)
        return File(dir, "${safe}_$modifiedMs.bin")
    }

    private fun readWaveformCache(file: File): List<Double>? {
        return try {
            if (!file.isFile) return null
            val bytes = file.readBytes()
            if (bytes.size != WAVEFORM_BUCKETS * 4) return null
            val buf = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
            val peaks = mutableListOf<Double>()
            while (buf.hasRemaining()) peaks.add(buf.float.toDouble())
            peaks
        } catch (_: Throwable) {
            null
        }
    }

    private fun writeWaveformCache(file: File, peaks: FloatArray) {
        try {
            val dir = file.parentFile ?: return
            dir.mkdirs()
            val buf = ByteBuffer.allocate(peaks.size * 4).order(ByteOrder.BIG_ENDIAN)
            for (peak in peaks) buf.putFloat(peak)
            val tmp = File(dir, "${file.name}.tmp")
            tmp.outputStream().use { it.write(buf.array()) }
            if (!tmp.renameTo(file)) {
                file.delete()
                if (!tmp.renameTo(file)) tmp.delete()
            }
            pruneWaveformCache(dir)
        } catch (_: Throwable) {
        }
    }

    private fun pruneWaveformCache(dir: File) {
        try {
            val capBytes = 50L * 1024 * 1024
            val files = dir.listFiles()?.filter { it.isFile && it.name.endsWith(".bin") }
                ?: return
            var total = files.fold(0L) { acc, f -> acc + f.length() }
            if (total <= capBytes) return
            for (f in files.sortedBy { it.lastModified() }) {
                if (total <= capBytes) break
                val len = f.length()
                if (f.delete()) total -= len
            }
        } catch (_: Throwable) {
        }
    }

    // --- tags channel ------------------------------------------------------

    /**
     * Reads embedded tags (and a sibling `.lrc` sidecar when readable)
     * for a track. Best-effort: any failure replies null so callers fall
     * back to cache/network instead of surfacing an error.
     *
     * Returned keys: title, artist, album, composer, genre, year,
     * trackNumber, discNumber, bpm, lyrics (embedded USLT / Vorbis
     * LYRICS), sidecarLyrics (sibling `.lrc` file text). Only MP3
     * (ID3v2.3/2.4) and FLAC (Vorbis comments) are parsed, matching
     * the formats [writeTagsInternal] can rewrite.
     */
    private fun handleReadTags(call: MethodCall, result: MethodChannel.Result) {
        @Suppress("UNCHECKED_CAST")
        val args = call.arguments as? Map<String, Any?>
        if (args == null) {
            replySuccess(result, null)
            return
        }
        try {
            ioPool.execute {
                try {
                    replySuccess(result, readTagsInternal(args))
                } catch (t: Throwable) {
                    Log.w(TAG, "readTags failed", t)
                    replySuccess(result, null)
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "readTags dispatch failed", t)
            replySuccess(result, null)
        }
    }

    private fun readTagsInternal(args: Map<String, Any?>): Map<String, Any?>? {
        var uri = resolveUri(args["uri"] ?: args["id"])
        val pathArg = (args["path"] as? String)?.takeIf { it.isNotBlank() }
        if (uri == null && pathArg != null) uri = Uri.fromFile(File(pathArg))
        val path = pathArg ?: (if (uri != null) resolvePath(uri) else null)
        val out = mutableMapOf<String, Any?>()
        val head = readMediaHead(uri, path, 2 * 1024 * 1024)
        if (head != null) {
            val parsed = when {
                head.size >= 8 && String(head, 0, 4, Charsets.US_ASCII) == "fLaC" ->
                    readFlacTags(head)
                head.size > 10 && head[0] == 'I'.code.toByte() &&
                    head[1] == 'D'.code.toByte() && head[2] == '3'.code.toByte() ->
                    readId3Tags(head)
                else -> null
            }
            if (parsed != null) out.putAll(parsed)
        }
        if (path != null) {
            val sidecar = readSidecarLrc(path)
            if (sidecar != null && sidecar.isNotBlank()) out["sidecarLyrics"] = sidecar
        }
        return if (out.isEmpty()) null else out
    }

    private fun readMediaHead(uri: Uri?, path: String?, maxBytes: Int): ByteArray? {
        if (path != null) {
            try {
                val f = File(path)
                if (f.isFile) {
                    f.inputStream().use { return readUpTo(it, maxBytes) }
                }
            } catch (t: Throwable) {
                Log.d(TAG, "readTags path head failed: ${t.javaClass.simpleName}")
            }
        }
        if (uri == null) return null
        return try {
            contentResolver.openInputStream(uri)?.use { readUpTo(it, maxBytes) }
        } catch (t: Throwable) {
            Log.d(TAG, "readTags uri head failed: ${t.javaClass.simpleName}")
            null
        }
    }

    private fun readUpTo(stream: java.io.InputStream, maxBytes: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(64 * 1024)
        var total = 0
        while (total < maxBytes) {
            val want = minOf(buf.size, maxBytes - total)
            val n = stream.read(buf, 0, want)
            if (n <= 0) break
            out.write(buf, 0, n)
            total += n
        }
        return out.toByteArray()
    }

    private fun readSidecarLrc(path: String): String? {
        val dot = path.lastIndexOf('.')
        val slash = maxOf(path.lastIndexOf('/'), path.lastIndexOf('\\'))
        val base = if (dot > slash) path.substring(0, dot) else path
        for (candidate in listOf("$base.lrc", "$base.LRC", "$path.lrc")) {
            try {
                val f = File(candidate)
                if (f.isFile && f.length() in 1..(2L * 1024 * 1024)) {
                    val bytes = f.readBytes()
                    val text = decodeEncodedText(3, bytes)
                    if (text.isNotBlank()) return text
                }
            } catch (_: Throwable) {
            }
        }
        return null
    }

    private fun decodeEncodedText(enc: Int, data: ByteArray): String {
        if (data.isEmpty()) return ""
        return try {
            when (enc) {
                0 -> String(data, Charsets.ISO_8859_1)
                1 -> {
                    if (data.size >= 2 && data[0] == 0xFE.toByte() && data[1] == 0xFF.toByte()) {
                        String(data, 2, data.size - 2, Charsets.UTF_16BE)
                    } else if (data.size >= 2 && data[0] == 0xFF.toByte() && data[1] == 0xFE.toByte()) {
                        String(data, 2, data.size - 2, Charsets.UTF_16LE)
                    } else {
                        String(data, Charsets.UTF_16LE)
                    }
                }
                2 -> String(data, Charsets.UTF_16BE)
                else -> String(data, Charsets.UTF_8)
            }
        } catch (_: Throwable) {
            ""
        }
    }

    private fun trimId3Text(value: String): String =
        value.trim('\uFEFF', '\u0000', '\r', '\n', ' ')

    private fun decodeId3Text(payload: ByteArray): String {
        if (payload.isEmpty()) return ""
        val enc = payload[0].toInt() and 0xFF
        return trimId3Text(decodeEncodedText(enc, payload.copyOfRange(1, payload.size)))
    }

    /** USLT payload: enc(1) + lang(3) + descriptor (enc-terminated) + text. */
    private fun parseUslt(payload: ByteArray): String {
        if (payload.size < 5) return ""
        val enc = payload[0].toInt() and 0xFF
        var i = 4
        if (enc == 1 || enc == 2) {
            while (i + 1 < payload.size &&
                !(payload[i].toInt() == 0 && payload[i + 1].toInt() == 0)
            ) {
                i += 2
            }
            i += 2
        } else {
            while (i < payload.size && payload[i].toInt() != 0) i++
            i += 1
        }
        if (i >= payload.size) return ""
        return trimId3Text(
            decodeEncodedText(enc, payload.copyOfRange(i, payload.size)),
        )
    }

    private fun readId3Tags(raw: ByteArray): Map<String, Any?>? {
        val out = mutableMapOf<String, Any?>()
        val version = raw[3].toInt() and 0xFF
        val flags = raw[5].toInt() and 0xFF
        val tagSize = ((raw[6].toInt() and 0x7F) shl 21) or
            ((raw[7].toInt() and 0x7F) shl 14) or
            ((raw[8].toInt() and 0x7F) shl 7) or
            (raw[9].toInt() and 0x7F)
        var off = 10
        if (flags and 0x40 != 0) {
            // Extended header: size is syncsafe in v2.4, plain 4 bytes in v2.3.
            if (off + 4 <= raw.size) {
                val extSize = if (version >= 4) {
                    ((raw[off].toInt() and 0x7F) shl 21) or
                        ((raw[off + 1].toInt() and 0x7F) shl 14) or
                        ((raw[off + 2].toInt() and 0x7F) shl 7) or
                        (raw[off + 3].toInt() and 0x7F)
                } else {
                    ((raw[off].toInt() and 0xFF) shl 24) or
                        ((raw[off + 1].toInt() and 0xFF) shl 16) or
                        ((raw[off + 2].toInt() and 0xFF) shl 8) or
                        (raw[off + 3].toInt() and 0xFF)
                }
                off = 10 + maxOf(0, extSize)
            }
        }
        val end = minOf(10 + tagSize, raw.size)
        while (off + 10 <= end) {
            val fid = String(raw, off, 4, Charsets.US_ASCII)
            if (fid.isBlank() || fid[0] == '\u0000') break
            val fsize = if (version >= 4) {
                ((raw[off + 4].toInt() and 0x7F) shl 21) or
                    ((raw[off + 5].toInt() and 0x7F) shl 14) or
                    ((raw[off + 6].toInt() and 0x7F) shl 7) or
                    (raw[off + 7].toInt() and 0x7F)
            } else {
                ((raw[off + 4].toInt() and 0xFF) shl 24) or
                    ((raw[off + 5].toInt() and 0xFF) shl 16) or
                    ((raw[off + 6].toInt() and 0xFF) shl 8) or
                    (raw[off + 7].toInt() and 0xFF)
            }
            if (fsize <= 0 || off + 10 + fsize > end) break
            val payload = raw.copyOfRange(off + 10, off + 10 + fsize)
            when (fid) {
                "TIT2" -> out["title"] = decodeId3Text(payload)
                "TPE1" -> out["artist"] = decodeId3Text(payload)
                "TALB" -> out["album"] = decodeId3Text(payload)
                "TCOM" -> out["composer"] = decodeId3Text(payload)
                "TCON" -> out["genre"] = decodeId3Text(payload)
                "TYER", "TDRC" -> {
                    val y = decodeId3Text(payload).take(4).toIntOrNull()
                    if (y != null) out["year"] = y
                }
                "TRCK" -> {
                    val n = decodeId3Text(payload).substringBefore('/').trim().toIntOrNull()
                    if (n != null) out["trackNumber"] = n
                }
                "TPOS" -> {
                    val n = decodeId3Text(payload).substringBefore('/').trim().toIntOrNull()
                    if (n != null) out["discNumber"] = n
                }
                "TBPM" -> {
                    val n = decodeId3Text(payload).trim().toIntOrNull()
                    if (n != null) out["bpm"] = n
                }
                "USLT" -> {
                    val text = parseUslt(payload)
                    if (text.isNotEmpty()) out["lyrics"] = text
                }
            }
            off += 10 + fsize
        }
        return out
    }

    private fun readFlacTags(raw: ByteArray): Map<String, Any?>? {
        val out = mutableMapOf<String, Any?>()
        var off = 4
        var sawComment = false
        while (off + 4 <= raw.size) {
            val headerByte = raw[off].toInt()
            val last = headerByte and 0x80 != 0
            val type = headerByte and 0x7F
            val len = ((raw[off + 1].toInt() and 0xFF) shl 16) or
                ((raw[off + 2].toInt() and 0xFF) shl 8) or
                (raw[off + 3].toInt() and 0xFF)
            val start = off + 4
            if (len < 0 || start + len > raw.size) break
            if (type == 4) {
                sawComment = true
                val payload = raw.copyOfRange(start, start + len)
                var q = 0
                fun take(): ByteArray? {
                    if (q + 4 > payload.size) return null
                    val l = le32(payload, q)
                    q += 4
                    if (l < 0 || q + l > payload.size) return null
                    val o = payload.copyOfRange(q, q + l)
                    q += l
                    return o
                }
                take() // vendor string
                val count = if (q + 4 <= payload.size) {
                    val c = le32(payload, q)
                    q += 4
                    c
                } else {
                    0
                }
                repeat(count.coerceIn(0, 10000)) {
                    val e = take() ?: return@repeat
                    val text = String(e, Charsets.UTF_8)
                    val key = text.substringBefore('=').trim().lowercase()
                    val value = text.substringAfter('=', "").trim()
                    if (value.isEmpty()) return@repeat
                    when (key) {
                        "title" -> out["title"] = value
                        "artist" -> out["artist"] = value
                        "album" -> out["album"] = value
                        "composer" -> out["composer"] = value
                        "genre" -> out["genre"] = value
                        "date" -> value.take(4).toIntOrNull()?.let { out["year"] = it }
                        "tracknumber" -> value.substringBefore('/').trim().toIntOrNull()
                            ?.let { out["trackNumber"] = it }
                        "discnumber" -> value.substringBefore('/').trim().toIntOrNull()
                            ?.let { out["discNumber"] = it }
                        "bpm" -> value.trim().toIntOrNull()?.let { out["bpm"] = it }
                        "lyrics", "unsyncedlyrics", "unsynced lyrics" -> {
                            if (out["lyrics"] == null) out["lyrics"] = value
                        }
                        "comment", "description" -> {
                            if (out["comment"] == null) out["comment"] = value
                        }
                    }
                }
            }
            off = start + len
            if (last) break
        }
        return if (sawComment) out else null
    }

    private fun handleWriteTags(call: MethodCall, result: MethodChannel.Result) {
        @Suppress("UNCHECKED_CAST")
        val args = call.arguments as? Map<String, Any?>
        if (args == null) {
            replySuccess(result, false)
            return
        }
        try {
            ioPool.execute {
                try {
                    val ok = writeTagsInternal(args)
                    replySuccess(result, ok)
                } catch (_: UnsupportedTagFormat) {
                    replyError(result, "unsupported", "tag writing is not supported for this format")
                } catch (t: Throwable) {
                    Log.w(TAG, "writeTags failed", t)
                    replyError(result, "native", t.message ?: t.javaClass.simpleName)
                }
            }
        } catch (t: Throwable) {
            replyError(result, "native", t.message ?: t.javaClass.simpleName)
        }
    }

    /**
     * Bool result for handled failures (unreadable file, malformed tags,
     * failed crash-safe write); [UnsupportedTagFormat] for video/WebM
     * and any format with no writer here (only MP3 / FLAC are rewritten —
     * guessing would corrupt the file).
     *
     * Field keys (v1): title, artist, album, composer, genre, lyrics,
     * comment, year, track/trackNumber, disc/discNumber, bpm, rating
     * (absent, null or -1 = leave/skip). A present-but-empty/zero field
     * clears the corresponding tag; an absent field preserves it.
     */
    private fun writeTagsInternal(args: Map<String, Any?>): Boolean {
        var uri = resolveUri(args["uri"] ?: args["id"])
        val pathArg = (args["path"] as? String)?.takeIf { it.isNotBlank() }
        if (uri == null && pathArg != null) uri = Uri.fromFile(File(pathArg))
        uri ?: return false
        assertNotVideo(args, uri)
        val path = pathArg ?: resolvePath(uri)
            ?: if (uri.scheme == "file") uri.path else null
        val original = readMediaBytes(uri, path) ?: return false
        val updated = when (decideTagFormat(original, args, uri, path)) {
            TagFormat.MP3 -> buildMp3Tags(original, args)
            TagFormat.FLAC -> buildFlacTags(original, args) ?: return false
        }
        if (!writeBack.write(uri.toString(), path, updated)) return false
        updateMediaStoreRow(uri, args)
        if (path != null) {
            try {
                sendBroadcast(Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE, Uri.fromFile(File(path))))
            } catch (_: Throwable) {
            }
        }
        return true
    }

    private enum class TagFormat { MP3, FLAC }

    private fun assertNotVideo(args: Map<String, Any?>, uri: Uri) {
        val explicit = (args["format"] as? String)?.lowercase()?.trimStart('.') ?: ""
        val ext = extensionLower(args["path"] as? String ?: uri.path ?: uri.toString())
        if (explicit in VIDEO_FORMATS || ext in VIDEO_FORMATS ||
            uri.toString().contains("external/video")
        ) {
            throw UnsupportedTagFormat()
        }
    }

    /** Sniffs the existing format first; explicit/extension hints break ties. */
    private fun decideTagFormat(
        original: ByteArray,
        args: Map<String, Any?>,
        uri: Uri,
        path: String?,
    ): TagFormat {
        if (original.size >= 4 &&
            original[0] == 'f'.code.toByte() && original[1] == 'L'.code.toByte() &&
            original[2] == 'a'.code.toByte() && original[3] == 'C'.code.toByte()
        ) {
            return TagFormat.FLAC
        }
        if (original.size >= 3 &&
            original[0] == 'I'.code.toByte() && original[1] == 'D'.code.toByte() &&
            original[2] == '3'.code.toByte()
        ) {
            return TagFormat.MP3
        }
        if (original.size >= 2 && original[0] == 0xFF.toByte() &&
            (original[1].toInt() and 0xE0) == 0xE0
        ) {
            return TagFormat.MP3 // MPEG audio frame sync, no ID3 header
        }
        val hint = (args["format"] as? String)?.lowercase()
            ?: extensionLower(path ?: uri.path ?: uri.toString())
        return when {
            hint.contains("flac") -> TagFormat.FLAC
            hint.contains("mp3") || hint.contains("mpeg") -> TagFormat.MP3
            else -> throw UnsupportedTagFormat()
        }
    }

    private fun extensionLower(name: String): String {
        val base = name.substringAfterLast('/').substringBefore('?')
        val dot = base.lastIndexOf('.')
        return if (dot < 0) "" else base.substring(dot + 1).lowercase()
    }

    private fun readMediaBytes(uri: Uri, path: String?): ByteArray? {
        if (path != null) {
            try {
                val f = File(path)
                if (f.isFile) return f.readBytes()
            } catch (t: Throwable) {
                Log.d(TAG, "path read failed, trying content uri: ${t.javaClass.simpleName}")
            }
        }
        return try {
            contentResolver.openInputStream(uri)?.readBytes()
        } catch (t: Throwable) {
            Log.w(TAG, "media read failed", t)
            null
        }
    }

    private fun updateMediaStoreRow(uri: Uri, args: Map<String, Any?>) {
        try {
            val values = ContentValues()
            fun putString(key: String, column: String) {
                if (args.containsKey(key)) {
                    values.put(column, (args[key] as? String)?.trim().orEmpty())
                }
            }
            putString("title", AudioMedia.TITLE)
            putString("artist", AudioMedia.ARTIST)
            putString("album", AudioMedia.ALBUM)
            putString("genre", AudioMedia.GENRE)
            putString("composer", AudioMedia.COMPOSER)
            val year = intArg(args, "year") ?: 0
            if (year > 0) values.put(AudioMedia.YEAR, year)
            if (values.size() > 0) contentResolver.update(uri, values, null, null)
        } catch (t: Throwable) {
            Log.d(TAG, "MediaStore row update skipped: ${t.javaClass.simpleName}")
        }
    }

    // --- tag argument access ------------------------------------------------

    /** A key counts as supplied only with a non-null value (Dart sends
     *  null for unknown fields, e.g. rating, which must preserve tags). */
    private fun present(args: Map<String, Any?>, vararg keys: String): Boolean =
        keys.any { args[it] != null }

    private fun stringArg(args: Map<String, Any?>, vararg keys: String): String {
        for (key in keys) {
            (args[key] as? String)?.let { return it.trim() }
        }
        return ""
    }

    private fun intArg(args: Map<String, Any?>, vararg keys: String): Int? {
        for (key in keys) {
            when (val v = args[key]) {
                is Number -> return v.toInt()
                is String -> v.trim().substringBefore('/').toIntOrNull()?.let { return it }
                else -> Unit
            }
        }
        return null
    }

    /** POPM byte: 0..5-star scale uses *51; a 0..100 rating scales to 0..255. */
    private fun popmRatingByte(args: Map<String, Any?>): Int? {
        val raw = intArg(args, "rating") ?: return null
        if (raw < 0) return null
        return if (raw <= 5) raw * 51 else (raw * 255 / 100).coerceIn(0, 255)
    }

    // --- MP3 / ID3v2.3 -------------------------------------------------------

    /** ID3v2.3 text frame: UTF-16LE with BOM (encoding 1). */
    private fun textFrame(id: String, value: String): ByteArray {
        val body = value.toByteArray(Charsets.UTF_16LE)
        val payload = ByteArray(body.size + 3)
        payload[0] = 1
        payload[1] = 0xFF.toByte()
        payload[2] = 0xFE.toByte()
        body.copyInto(payload, 3)
        return id3Frame(id, payload)
    }

    private fun id3Frame(id: String, payload: ByteArray): ByteArray {
        val frame = ByteArray(payload.size + 10)
        id.toByteArray(Charsets.US_ASCII).copyInto(frame, 0)
        frame[4] = (payload.size ushr 24).toByte()
        frame[5] = (payload.size ushr 16).toByte()
        frame[6] = (payload.size ushr 8).toByte()
        frame[7] = payload.size.toByte()
        payload.copyInto(frame, 10)
        return frame
    }

    /** USLT / COMM payload: enc=1, language "eng", empty description, UTF-16LE text. */
    private fun syncedTextPayload(value: String): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(1)
        out.write(byteArrayOf('e'.code.toByte(), 'n'.code.toByte(), 'g'.code.toByte()))
        out.write(0xFF)
        out.write(0xFE)
        out.write(0)
        out.write(0)
        out.write(value.toByteArray(Charsets.UTF_16LE))
        return out.toByteArray()
    }

    /** POPM payload: email NUL ratingByte playCounter(4). */
    private fun popmPayload(ratingByte: Int): ByteArray {
        val email = "sonata@local".toByteArray(Charsets.US_ASCII)
        val payload = ByteArray(email.size + 1 + 1 + 4)
        email.copyInto(payload, 0)
        payload[email.size] = 0
        payload[email.size + 1] = ratingByte.toByte()
        return payload
    }

    /**
     * Rebuilds an ID3v2.3 header: new/changed frames first, then every
     * retained frame (artwork, custom frames, …) verbatim, then the
     * audio bytes after the old tag. v2.3 frame sizes are plain uint32.
     * No TXXX frames are emitted in v1 (no custom-field arguments).
     */
    private fun buildMp3Tags(original: ByteArray, args: Map<String, Any?>): ByteArray {
        val newFrames = mutableListOf<ByteArray>()
        val replaced = mutableSetOf<String>()

        val textFields = listOf(
            "TIT2" to listOf("title"),
            "TPE1" to listOf("artist"),
            "TALB" to listOf("album"),
            "TCOM" to listOf("composer"),
            "TCON" to listOf("genre"),
        )
        for ((frameId, keys) in textFields) {
            if (present(args, *keys.toTypedArray())) {
                replaced.add(frameId)
                val value = stringArg(args, *keys.toTypedArray())
                if (value.isNotEmpty()) newFrames.add(textFrame(frameId, value))
            }
        }
        val intFields = listOf(
            "TYER" to listOf("year"),
            "TRCK" to listOf("trackNumber", "track"),
            "TPOS" to listOf("discNumber", "disc"),
            "TBPM" to listOf("bpm"),
        )
        for ((frameId, keys) in intFields) {
            if (present(args, *keys.toTypedArray())) {
                replaced.add(frameId)
                val value = intArg(args, *keys.toTypedArray()) ?: 0
                if (value > 0) newFrames.add(textFrame(frameId, value.toString()))
            }
        }
        if (present(args, "lyrics")) {
            replaced.add("USLT")
            val value = stringArg(args, "lyrics")
            if (value.isNotEmpty()) newFrames.add(id3Frame("USLT", syncedTextPayload(value)))
        }
        if (present(args, "comment")) {
            replaced.add("COMM")
            val value = stringArg(args, "comment")
            if (value.isNotEmpty()) newFrames.add(id3Frame("COMM", syncedTextPayload(value)))
        }
        popmRatingByte(args)?.let { rating ->
            replaced.add("POPM")
            newFrames.add(id3Frame("POPM", popmPayload(rating)))
        }

        // Retain non-replaced frames from the existing ID3v2 tag.
        val kept = mutableListOf<ByteArray>()
        var audioStart = 0
        if (original.size > 10 &&
            original[0] == 'I'.code.toByte() && original[1] == 'D'.code.toByte() &&
            original[2] == '3'.code.toByte()
        ) {
            val flags = original[5].toInt()
            val tagSize = ((original[6].toInt() and 0x7F) shl 21) or
                ((original[7].toInt() and 0x7F) shl 14) or
                ((original[8].toInt() and 0x7F) shl 7) or
                (original[9].toInt() and 0x7F)
            val headerTotal = 10 + tagSize + if (flags and 0x10 != 0) 10 else 0
            if (headerTotal in 1..original.size) {
                audioStart = headerTotal
                var off = 10
                val end = 10 + tagSize
                while (off + 10 <= end) {
                    val fid = String(original, off, 4, Charsets.US_ASCII)
                    if (fid.isBlank() || fid[0] == '\u0000') break
                    val fsize = ((original[off + 4].toInt() and 0xFF) shl 24) or
                        ((original[off + 5].toInt() and 0xFF) shl 16) or
                        ((original[off + 6].toInt() and 0xFF) shl 8) or
                        (original[off + 7].toInt() and 0xFF)
                    if (fsize < 0 || off + 10 + fsize > end) break
                    if (fid !in replaced) {
                        kept.add(original.copyOfRange(off, off + 10 + fsize))
                    }
                    off += 10 + fsize
                }
            }
        }

        val frames = newFrames + kept
        val bodySize = frames.fold(0) { acc, f -> acc + f.size }
        val body = ByteArrayOutputStream(bodySize)
        for (f in frames) body.write(f)
        val header = ByteArray(10)
        header[0] = 'I'.code.toByte()
        header[1] = 'D'.code.toByte()
        header[2] = '3'.code.toByte()
        header[3] = 3 // v2.3
        header[6] = ((bodySize ushr 21) and 0x7F).toByte()
        header[7] = ((bodySize ushr 14) and 0x7F).toByte()
        header[8] = ((bodySize ushr 7) and 0x7F).toByte()
        header[9] = (bodySize and 0x7F).toByte()
        return header + body.toByteArray() + original.copyOfRange(audioStart, original.size)
    }

    // --- FLAC / Vorbis comments ---------------------------------------------

    private fun le32(b: ByteArray, off: Int): Int =
        (b[off].toInt() and 0xFF) or
            ((b[off + 1].toInt() and 0xFF) shl 8) or
            ((b[off + 2].toInt() and 0xFF) shl 16) or
            ((b[off + 3].toInt() and 0xFF) shl 24)

    private fun leBytes(v: Int): ByteArray = byteArrayOf(
        v.toByte(), (v ushr 8).toByte(), (v ushr 16).toByte(), (v ushr 24).toByte())

    /**
     * Rewrites the Vorbis comment block (type 4): unrelated entries are
     * preserved, fields present in [args] are replaced. All other
     * metadata blocks (STREAMINFO first) keep their order and bytes;
     * the new comment block is appended last and the last-block flag
     * is recomputed over the rebuilt header.
     */
    private fun buildFlacTags(original: ByteArray, args: Map<String, Any?>): ByteArray? {
        if (original.size < 8 ||
            String(original, 0, 4, Charsets.US_ASCII) != "fLaC"
        ) {
            return null
        }
        val blocks = mutableListOf<Pair<Int, ByteArray>>()
        var off = 4
        var audioStart = -1
        while (off + 4 <= original.size) {
            val headerByte = original[off].toInt()
            val last = headerByte and 0x80 != 0
            val type = headerByte and 0x7F
            val len = ((original[off + 1].toInt() and 0xFF) shl 16) or
                ((original[off + 2].toInt() and 0xFF) shl 8) or
                (original[off + 3].toInt() and 0xFF)
            if (len < 0 || off + 4 + len > original.size) return null
            blocks.add(type to original.copyOfRange(off + 4, off + 4 + len))
            off += 4 + len
            if (last) {
                audioStart = off
                break
            }
        }
        if (audioStart < 0) return null

        val replaced = mutableSetOf<String>()
        if (present(args, "title")) replaced.add("title")
        if (present(args, "artist")) replaced.add("artist")
        if (present(args, "album")) replaced.add("album")
        if (present(args, "composer")) replaced.add("composer")
        if (present(args, "genre")) replaced.add("genre")
        if (present(args, "year")) replaced.add("date")
        if (present(args, "trackNumber", "track")) replaced.add("tracknumber")
        if (present(args, "discNumber", "disc")) replaced.add("discnumber")
        if (present(args, "bpm")) replaced.add("bpm")
        if (present(args, "lyrics")) replaced.add("lyrics")
        if (present(args, "comment")) replaced.add("comment")
        val flacRating = intArg(args, "rating")?.takeIf { it >= 0 }
        if (flacRating != null) replaced.add("rating")

        val entries = mutableListOf<String>()
        blocks.firstOrNull { it.first == 4 }?.let { (_, payload) ->
            var q = 0
            fun take(): ByteArray? {
                if (q + 4 > payload.size) return null
                val l = le32(payload, q)
                q += 4
                if (l < 0 || q + l > payload.size) return null
                val out = payload.copyOfRange(q, q + l)
                q += l
                return out
            }
            take() // vendor string
            val count = if (q + 4 <= payload.size) {
                val c = le32(payload, q)
                q += 4
                c
            } else {
                0
            }
            repeat(count.coerceIn(0, 10000)) {
                val raw = take() ?: return@repeat
                val text = String(raw, Charsets.UTF_8)
                val key = text.substringBefore("=").trim().lowercase()
                if (key !in replaced) entries.add(text)
            }
        }

        fun add(key: String, value: String) {
            if (value.isNotEmpty()) entries.add("$key=$value")
        }
        if (present(args, "title")) add("TITLE", stringArg(args, "title"))
        if (present(args, "artist")) add("ARTIST", stringArg(args, "artist"))
        if (present(args, "album")) add("ALBUM", stringArg(args, "album"))
        if (present(args, "composer")) add("COMPOSER", stringArg(args, "composer"))
        if (present(args, "genre")) add("GENRE", stringArg(args, "genre"))
        if (present(args, "lyrics")) add("LYRICS", stringArg(args, "lyrics"))
        if (present(args, "comment")) add("COMMENT", stringArg(args, "comment"))
        if (present(args, "year")) {
            (intArg(args, "year") ?: 0).takeIf { it > 0 }?.let { add("DATE", it.toString()) }
        }
        if (present(args, "trackNumber", "track")) {
            (intArg(args, "trackNumber", "track") ?: 0).takeIf { it > 0 }
                ?.let { add("TRACKNUMBER", it.toString()) }
        }
        if (present(args, "discNumber", "disc")) {
            (intArg(args, "discNumber", "disc") ?: 0).takeIf { it > 0 }
                ?.let { add("DISCNUMBER", it.toString()) }
        }
        if (present(args, "bpm")) {
            (intArg(args, "bpm") ?: 0).takeIf { it > 0 }?.let { add("BPM", it.toString()) }
        }
        flacRating?.let { add("RATING", it.toString()) }

        val vendor = "Sonata".toByteArray(Charsets.UTF_8)
        val comment = ByteArrayOutputStream()
        comment.write(leBytes(vendor.size))
        comment.write(vendor)
        comment.write(leBytes(entries.size))
        for (entry in entries) {
            val bytes = entry.toByteArray(Charsets.UTF_8)
            comment.write(leBytes(bytes.size))
            comment.write(bytes)
        }

        val outBlocks = blocks.filter { it.first != 4 }.toMutableList()
        outBlocks.add(4 to comment.toByteArray())
        val stream = ByteArrayOutputStream()
        stream.write("fLaC".toByteArray(Charsets.US_ASCII))
        outBlocks.forEachIndexed { i, (type, payload) ->
            val isLast = i == outBlocks.lastIndex
            stream.write(((if (isLast) 0x80 else 0) or type) and 0xFF)
            stream.write((payload.size ushr 16) and 0xFF)
            stream.write((payload.size ushr 8) and 0xFF)
            stream.write(payload.size and 0xFF)
            stream.write(payload)
        }
        stream.write(original.copyOfRange(audioStart, original.size))
        return stream.toByteArray()
    }

    private class UnsupportedTagFormat : Exception()

    private companion object {
        const val TAG = "sonata/library"
        const val REQUEST_PERMISSIONS = 711
        const val WAVEFORM_BUCKETS = 120
        const val WAVEFORM_DEADLINE_MS = 20_000L
        val VIDEO_FORMATS = setOf(
            "mp4", "m4v", "mov", "mkv", "webm", "avi", "3gp", "ts", "m2ts", "wmv", "flv",
        )
    }
}
