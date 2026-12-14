package app.sifrmusic.sonata

import android.Manifest
import android.content.ContentUris
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore.Audio.Media
import android.util.Log
import android.util.Size
import android.graphics.Bitmap
import app.sifrmusic.sonata.widget.SonataWidgetUpdater
import com.ryanheise.audioservice.AudioServiceActivity
import kotlinx.coroutines.runBlocking
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    private val worker = Executors.newFixedThreadPool(4)
    // Waveform decode (full-file MediaCodec, up to a 60s deadline) runs
    // alone so a slow decode can never starve thumbnail/scan work.
    private val waveformWorker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private val writeBack by lazy { PendingWriteBack(applicationContext) }
    private val permission get() = if (Build.VERSION.SDK_INT >= 33)
        Manifest.permission.READ_MEDIA_AUDIO else Manifest.permission.READ_EXTERNAL_STORAGE

    // MediaStore change tracking for cheap scan skipping. On API 30+
    // MediaStore.getGeneration is authoritative (it persists across
    // processes); the observer counter is the pre-30 fallback, seeded
    // per-process so a restart never collides with a value stored by a
    // previous process.
    @Volatile private var mediaObserverGeneration: Long = System.currentTimeMillis()
    private var mediaObserver: ContentObserver? = null

    /** Registers (once) observers on the audio and video collections. */
    private fun ensureMediaObserver() {
        if (mediaObserver != null) return
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                mediaObserverGeneration++
            }
        }
        var registered = false
        try {
            contentResolver.registerContentObserver(Media.EXTERNAL_CONTENT_URI, true, observer)
            registered = true
        } catch (t: Throwable) {
            Log.w("sonata/library", "audio media observer registration failed", t)
        }
        try {
            contentResolver.registerContentObserver(
                android.provider.MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true, observer)
        } catch (t: Throwable) {
            Log.w("sonata/library", "video media observer registration failed", t)
        }
        if (registered) mediaObserver = observer
    }

    private fun unregisterMediaObserver() {
        val observer = mediaObserver ?: return
        mediaObserver = null
        try {
            contentResolver.unregisterContentObserver(observer)
        } catch (_: Exception) {}
    }

    /**
     * Current MediaStore generation for the primary external volume
     * (the volume the audio scan reads): the persistent MediaStore
     * generation on API 30+, else the in-process observer counter.
     */
    private fun mediaGeneration(): Long {
        ensureMediaObserver()
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                return android.provider.MediaStore.getGeneration(
                    applicationContext, android.provider.MediaStore.VOLUME_EXTERNAL_PRIMARY)
            } catch (t: Throwable) {
                Log.w("sonata/library", "MediaStore.getGeneration failed", t)
            }
        }
        return mediaObserverGeneration
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        ensureMediaObserver()
        // Finish any tag save a killed process left half-written, off the UI
        // thread. Best-effort: a failure here must never break the engine.
        worker.execute {
            try {
                val restored = writeBack.ensureRecovered()
                if (restored.isNotEmpty()) Log.i("sonata/tags", "recovered ${restored.size} tag write(s)")
            } catch (t: Throwable) {
                Log.w("sonata/tags", "metadata recovery failed", t)
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/library").setMethodCallHandler { call, result ->
            when (call.method) {
                "access" -> if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
                    result.success(true)
                } else if (pending == null && call.arguments == true) {
                    pending = result
                    requestPermissions(arrayOf(permission), 711)
                } else result.success(false)
                "allFiles" -> {
                    if (Build.VERSION.SDK_INT >= 30 && !android.os.Environment.isExternalStorageManager()) {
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
                        result.success(false)
                    } else result.success(true)
                }
                "mediaGeneration" -> result.success(mediaGeneration())
                "waveform" -> waveformWorker.execute {
                    try {
                        val data: Any? = waveform(call.arguments as String)
                        runOnUiThread { result.success(data) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("media", e.javaClass.simpleName, null) }
                    }
                }
                "scan", "scanVideos", "cover" -> worker.execute {
                    try {
                        val data: Any? = when (call.method) { "scan" -> scan(); "scanVideos" -> scanVideos(); else -> cover(call.arguments) }
                        runOnUiThread { result.success(data) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("media", e.javaClass.simpleName, null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/tags").setMethodCallHandler { call, result ->
            if (call.method == "writeMp3" || call.method == "writeTags") {
                @Suppress("UNCHECKED_CAST")
                val args = call.arguments as Map<String, Any?>
                worker.execute {
                    try {
                        val fmt = (args["format"] as? String ?: "").lowercase()
                        val ok = if (fmt.contains("flac")) writeFlacTags(args) else writeMp3Tags(args)
                        runOnUiThread { result.success(ok) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("tags", e.javaClass.simpleName, null) }
                    }
                }
            } else result.notImplemented()
        }
        // Home-screen widget state: the Dart bridge pushes the current
        // track here; SonataWidgetUpdater mirrors it into the home_widget
        // SharedPreferences and every widget instance's Glance state.
        MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/widget").setMethodCallHandler { call, result ->
            if (call.method == "saveWidgetState") {
                @Suppress("UNCHECKED_CAST")
                val args = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                val title = args["title"] as? String ?: ""
                val artist = args["artist"] as? String ?: ""
                val artUri = args["artUri"] as? String
                val isPlaying = args["isPlaying"] as? Boolean ?: false
                val bgArgb = (args["bgArgb"] as? Number)?.toInt()
                val nextTitle = args["nextTitle"] as? String
                val nextArtist = args["nextArtist"] as? String
                worker.execute {
                    try {
                        runBlocking {
                            SonataWidgetUpdater.push(
                                applicationContext, title, artist, artUri,
                                isPlaying, bgArgb, nextTitle, nextArtist,
                            )
                        }
                    } catch (_: Throwable) {}
                }
                result.success(null)
            } else result.notImplemented()
        }
    }

    override fun onRequestPermissionsResult(code: Int, names: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, names, grants)
        if (code == 711) {
            pending?.success(grants.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            pending = null
        }
    }

    private fun scan(): List<Map<String,Any>> {
        val columns = arrayOf(Media._ID, Media.TITLE, Media.ARTIST, Media.ALBUM, Media.DURATION,
            Media.RELATIVE_PATH, Media.MIME_TYPE, Media.DATE_MODIFIED, Media.SIZE, Media.TRACK, Media.YEAR, Media.GENRE, Media.DISPLAY_NAME, Media.DATA)
        val rows = mutableListOf<Map<String,Any>>()
        val root = Media.EXTERNAL_CONTENT_URI
        val query = contentResolver.query(root, columns, "${Media.IS_MUSIC} != 0 AND ${Media.DURATION} > 0", null, "${Media.DATE_ADDED} DESC, ${Media._ID} DESC") ?: error("No cursor")
        query.use { c ->
            while (c.moveToNext()) {
                val uri = ContentUris.withAppendedId(root, c.getLong(0)).toString()
                rows.add(mapOf("id" to uri, "title" to (c.getString(1) ?: "—"),
                    "artist" to (c.getString(2) ?: "—"), "album" to (c.getString(3) ?: "—"),
                    "ms" to c.getLong(4), "folder" to (c.getString(5) ?: ""),
                    "format" to (c.getString(6) ?: ""), "modified" to c.getLong(7),
                    "size" to c.getLong(8), "number" to c.getInt(9), "year" to c.getInt(10), "genre" to (c.getString(11) ?: ""), "file" to (c.getString(12) ?: ""), "path" to (c.getString(13) ?: "")))
            }
        }
        return rows
    }

    private fun cover(args: Any?): ByteArray? {
        // Legacy callers pass a bare String id; current Dart passes
        // {id, size}. Both keep the historical 720 default when no
        // usable size is given.
        val id: String = when (args) {
            is String -> args
            is Map<*, *> -> args["id"] as? String ?: return null
            else -> return null
        }
        val requested = ((args as? Map<*, *>)?.get("size") as? Number)?.toInt() ?: 720
        val px = requested.coerceIn(16, 2048)
        if (!id.startsWith("${Media.EXTERNAL_CONTENT_URI}/")) return null
        val bmp = try { contentResolver.loadThumbnail(android.net.Uri.parse(id), Size(px, px), null) }
            catch (_: java.io.IOException) { return null }
        return ByteArrayOutputStream().use {
            bmp.compress(Bitmap.CompressFormat.JPEG, 90, it)
            bmp.recycle()
            it.toByteArray()
        }
    }


    private fun waveform(id: String): List<Double> {
        // Disk cache first: resolving the path gives the file's mtime,
        // which keys the entry so an edited file misses and re-decodes.
        // Unresolvable ids fall back to 0 (a stable, shared key).
        val modifiedMs = try {
            val path = resolvePath(Uri.parse(id))
            if (path != null) File(path).lastModified() else 0L
        } catch (_: Exception) {
            0L
        }
        val cacheFile = waveformCacheFile(id, modifiedMs)
        readWaveformCache(cacheFile)?.let { return it }
        val buckets = 80
        val sums = DoubleArray(buckets)
        val counts = IntArray(buckets)
        var extractor: android.media.MediaExtractor? = null
        var codec: android.media.MediaCodec? = null
        try {
            val uri = Uri.parse(id)
            extractor = android.media.MediaExtractor()
            extractor.setDataSource(this, uri, null)
            var trackIndex = -1
            var format: android.media.MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                if (f.getString(android.media.MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    trackIndex = i; format = f; break
                }
            }
            if (trackIndex < 0 || format == null) return emptyList()
            val mime = format.getString(android.media.MediaFormat.KEY_MIME) ?: return emptyList()
            val durationUs = try { format.getLong(android.media.MediaFormat.KEY_DURATION) } catch (_: Exception) { -1L }
            val channels = try { format.getInteger(android.media.MediaFormat.KEY_CHANNEL_COUNT) } catch (_: Exception) { 2 }
            extractor.selectTrack(trackIndex)
            codec = android.media.MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()
            val info = android.media.MediaCodec.BufferInfo()
            var sawInputEnd = false
            var sawOutputEnd = false
            val deadline = System.currentTimeMillis() + 60_000
            while (!sawOutputEnd && System.currentTimeMillis() < deadline) {
                if (!sawInputEnd) {
                    val inIndex = codec.dequeueInputBuffer(10000)
                    if (inIndex >= 0) {
                        val inBuf = codec.getInputBuffer(inIndex)!!
                        val size = extractor.readSampleData(inBuf, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(inIndex, 0, 0, 0, android.media.MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            sawInputEnd = true
                        } else {
                            codec.queueInputBuffer(inIndex, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val outIndex = codec.dequeueOutputBuffer(info, 10000)
                if (outIndex >= 0) {
                    val outBuf = codec.getOutputBuffer(outIndex)!!
                    val bytes = ByteArray(info.size)
                    outBuf.position(info.offset); outBuf.limit(info.offset + info.size)
                    outBuf.get(bytes)
                    val frameBytes = 2 * channels.coerceIn(1, 8)
                    val bucket = if (durationUs > 0) {
                        ((info.presentationTimeUs.toDouble() / durationUs) * buckets).toInt().coerceIn(0, buckets - 1)
                    } else 0
                    var sumSq = 0.0; var frames = 0
                    var i = 0
                    while (i + frameBytes <= bytes.size) {
                        var avg = 0.0
                        for (ch in 0 until channels.coerceIn(1, 8)) {
                            val o = i + ch * 2
                            val sample = (bytes[o].toInt() and 0xFF) or (bytes[o + 1].toInt() shl 8)
                            val signed = if (sample >= 32768) sample - 65536 else sample
                            avg += signed / 32768.0
                        }
                        avg /= channels.coerceIn(1, 8)
                        sumSq += avg * avg; frames++; i += frameBytes
                    }
                    if (frames > 0) {
                        sums[bucket] += sumSq; counts[bucket] += frames
                    }
                    codec.releaseOutputBuffer(outIndex, false)
                    if (info.flags and android.media.MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) sawOutputEnd = true
                }
            }
            val peaks = List(buckets) { b ->
                if (counts[b] == 0) 0.0 else (kotlin.math.sqrt(sums[b] / counts[b]) * 2.6).coerceIn(0.0, 1.0)
            }
            // Only a complete decode is cached: a deadline-truncated
            // result would otherwise poison later player opens.
            if (sawOutputEnd) {
                writeWaveformCache(cacheFile, peaks.map { it.toFloat() }.toFloatArray())
            }
            return peaks
        } catch (_: Exception) {
            return emptyList()
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            codec?.release(); extractor?.release()
        }
    }

    private fun waveformCacheFile(id: String, modifiedMs: Long): File {
        val dir = File(cacheDir, "waveforms")
        val safe = id.replace(Regex("[^A-Za-z0-9._-]"), "_")
        return File(dir, "${safe}_$modifiedMs.bin")
    }

    private fun readWaveformCache(file: File): List<Double>? {
        try {
            if (!file.isFile) return null
            val bytes = file.readBytes()
            if (bytes.isEmpty() || bytes.size % 4 != 0) return null
            val buf = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
            val peaks = mutableListOf<Double>()
            while (buf.hasRemaining()) peaks.add(buf.float.toDouble())
            return peaks
        } catch (_: Exception) {
            return null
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
        } catch (_: Exception) {}
    }

    private fun pruneWaveformCache(dir: File) {
        try {
            val capBytes = 50L * 1024 * 1024
            val files = dir.listFiles()?.filter { it.isFile && it.name.endsWith(".bin") } ?: return
            var total = files.fold(0L) { acc, f -> acc + f.length() }
            if (total <= capBytes) return
            for (f in files.sortedBy { it.lastModified() }) {
                if (total <= capBytes) break
                val len = f.length()
                if (f.delete()) total -= len
            }
        } catch (_: Exception) {}
    }

    private fun resolvePath(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(Media.DATA), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0)
        }
        return null
    }

    private fun textFrame(id: String, value: String): ByteArray {
        val body = value.toByteArray(Charsets.UTF_16LE)
        val payload = ByteArray(body.size + 3)
        payload[0] = 1 // UTF-16 with BOM
        payload[1] = 0xFF.toByte()
        payload[2] = 0xFE.toByte()
        body.copyInto(payload, 3)
        val frame = ByteArray(payload.size + 10)
        id.toByteArray(Charsets.US_ASCII).copyInto(frame, 0)
        frame[4] = (payload.size ushr 24).toByte()
        frame[5] = (payload.size ushr 16).toByte()
        frame[6] = (payload.size ushr 8).toByte()
        frame[7] = payload.size.toByte()
        payload.copyInto(frame, 10)
        return frame
    }

    /** Rewrites ID3v2.3 text frames in place (keeps audio + other frames). */
    private fun writeMp3Tags(args: Map<String, Any?>): Boolean {
        val uri = Uri.parse(args["uri"] as String)
        val path = resolvePath(uri)
        val original = readMediaBytes(uri, path) ?: return false

        var headerTotal = 0
        val kept = mutableListOf<ByteArray>()
        val replaced = setOf("TIT2", "TPE1", "TALB", "TCON", "TYER", "TCOM", "TBPM", "TPOS", "TRCK")
        if (original.size > 10 && original[0] == 'I'.code.toByte() &&
            original[1] == 'D'.code.toByte() && original[2] == '3'.code.toByte()) {
            val flags = original[5].toInt()
            val size = ((original[6].toInt() and 0x7F) shl 21) or
                ((original[7].toInt() and 0x7F) shl 14) or
                ((original[8].toInt() and 0x7F) shl 7) or (original[9].toInt() and 0x7F)
            headerTotal = 10 + size + if (flags and 0x10 != 0) 10 else 0
            if (original.size >= headerTotal) {
                var off = 10
                val end = 10 + size
                while (off + 10 <= end) {
                    val fid = String(original, off, 4, Charsets.US_ASCII)
                    if (fid.isBlank() || fid[0] == '\u0000') break
                    val fsize = ((original[off + 4].toInt() and 0xFF) shl 24) or
                        ((original[off + 5].toInt() and 0xFF) shl 16) or
                        ((original[off + 6].toInt() and 0xFF) shl 8) or
                        (original[off + 7].toInt() and 0xFF)
                    if (fsize < 0 || off + 10 + fsize > end) break
                    if (fid !in replaced) kept.add(original.copyOfRange(off, off + 10 + fsize))
                    off += 10 + fsize
                }
            } else headerTotal = 0
        }

        val frames = mutableListOf<ByteArray>()
        fun add(id: String, key: String) {
            val v = (args[key] as? String)?.trim().orEmpty()
            if (v.isNotEmpty()) frames.add(textFrame(id, v))
        }
        add("TIT2", "title"); add("TPE1", "artist"); add("TALB", "album"); add("TCON", "genre")
        add("TCOM", "composer")
        val bpm = (args["bpm"] as? Number)?.toInt() ?: 0
        if (bpm > 0) frames.add(textFrame("TBPM", bpm.toString()))
        val disc = (args["disc"] as? Number)?.toInt() ?: 0
        if (disc > 0) frames.add(textFrame("TPOS", disc.toString()))
        val trackNo = (args["track"] as? Number)?.toInt() ?: 0
        if (trackNo > 0) frames.add(textFrame("TRCK", trackNo.toString()))
        val year = (args["year"] as? Number)?.toInt() ?: 0
        if (year > 0) frames.add(textFrame("TYER", year.toString()))
        frames.addAll(kept)

        val body = frames.fold(ByteArray(0)) { acc, f -> acc + f }
        val header = ByteArray(10)
        header[0] = 'I'.code.toByte(); header[1] = 'D'.code.toByte(); header[2] = '3'.code.toByte()
        header[3] = 3
        header[6] = ((body.size ushr 21) and 0x7F).toByte()
        header[7] = ((body.size ushr 14) and 0x7F).toByte()
        header[8] = ((body.size ushr 7) and 0x7F).toByte()
        header[9] = (body.size and 0x7F).toByte()
        val updated = header + body + original.copyOfRange(headerTotal, original.size)

        return persistTags(uri, path, updated, args)
    }


    private fun readMediaBytes(uri: Uri, path: String?): ByteArray? {
        try {
            if (path != null) return File(path).readBytes()
        } catch (_: Exception) {}
        return try { contentResolver.openInputStream(uri)?.readBytes() } catch (_: Exception) { null }
    }

    /**
     * Replaces the file's bytes with [updated] through the crash-safe
     * [PendingWriteBack] path: the edited copy is staged and fsynced in
     * app-private storage before the destination is truncated, so an
     * interrupted save leaves the track recoverable instead of lost. The
     * channel contract is unchanged: false means the file was not rewritten.
     */
    private fun persistTags(uri: Uri, path: String?, updated: ByteArray, args: Map<String, Any?>): Boolean {
        if (!writeBack.write(uri, path, updated)) return false
        try {
            val values = ContentValues()
            (args["title"] as? String)?.let { values.put(Media.TITLE, it) }
            (args["artist"] as? String)?.let { values.put(Media.ARTIST, it) }
            (args["album"] as? String)?.let { values.put(Media.ALBUM, it) }
            (args["genre"] as? String)?.let { values.put(Media.GENRE, it) }
            val year = (args["year"] as? Number)?.toInt() ?: 0
            if (year > 0) values.put(Media.YEAR, year)
            contentResolver.update(uri, values, null, null)
        } catch (_: Exception) {}
        if (path != null) {
            try { sendBroadcast(Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE, Uri.fromFile(File(path)))) } catch (_: Exception) {}
        }
        return true
    }

    private fun scanVideos(): List<Map<String, Any>> {
        val root = android.provider.MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        val columns = arrayOf(Media._ID, Media.TITLE, Media.DURATION, Media.RELATIVE_PATH,
            Media.MIME_TYPE, Media.DATE_MODIFIED, Media.SIZE)
        val rows = mutableListOf<Map<String, Any>>()
        val query = contentResolver.query(root, columns, "${Media.DURATION} > 0", null,
            "${Media.DATE_ADDED} DESC, ${Media._ID} DESC") ?: error("No cursor")
        query.use { c ->
            while (c.moveToNext()) {
                val uri = ContentUris.withAppendedId(root, c.getLong(0)).toString()
                rows.add(mapOf("id" to uri, "title" to (c.getString(1) ?: "—"),
                    "artist" to "Video", "album" to "",
                    "ms" to c.getLong(2), "folder" to (c.getString(3) ?: ""),
                    "format" to (c.getString(4) ?: ""), "modified" to c.getLong(5),
                    "size" to c.getLong(6), "number" to 0, "year" to 0))
            }
        }
        return rows
    }

    private fun le32(b: ByteArray, off: Int): Int =
        (b[off].toInt() and 0xFF) or ((b[off + 1].toInt() and 0xFF) shl 8) or
            ((b[off + 2].toInt() and 0xFF) shl 16) or ((b[off + 3].toInt() and 0xFF) shl 24)

    private fun leBytes(v: Int): ByteArray =
        byteArrayOf(v.toByte(), (v ushr 8).toByte(), (v ushr 16).toByte(), (v ushr 24).toByte())

    /** Rewrites the Vorbis comment block of a FLAC file. */
    private fun writeFlacTags(args: Map<String, Any?>): Boolean {
        val uri = Uri.parse(args["uri"] as String)
        val path = resolvePath(uri)
        val original = readMediaBytes(uri, path) ?: return false
        if (original.size < 8 || String(original, 0, 4, Charsets.US_ASCII) != "fLaC") return false

        val blocks = mutableListOf<Pair<Int, ByteArray>>()
        var off = 4
        var audioStart = -1
        while (off + 4 <= original.size) {
            val header = original[off].toInt()
            val last = header and 0x80 != 0
            val type = header and 0x7F
            val len = ((original[off + 1].toInt() and 0xFF) shl 16) or
                ((original[off + 2].toInt() and 0xFF) shl 8) or (original[off + 3].toInt() and 0xFF)
            if (off + 4 + len > original.size) return false
            blocks.add(type to original.copyOfRange(off + 4, off + 4 + len))
            off += 4 + len
            if (last) { audioStart = off; break }
        }
        if (audioStart < 0) return false

        // Preserve unrelated Vorbis entries, replace the edited fields.
        val replaced = setOf("title", "artist", "album", "genre", "date", "composer", "bpm", "tracknumber", "discnumber")
        val entries = mutableListOf<String>()
        blocks.firstOrNull { it.first == 4 }?.let { (_, payload) ->
            var q = 0
            fun take(): ByteArray? {
                if (q + 4 > payload.size) return null
                val l = le32(payload, q); q += 4
                if (l < 0 || q + l > payload.size) return null
                val out = payload.copyOfRange(q, q + l); q += l; return out
            }
            take() // vendor string
            val n = if (q + 4 <= payload.size) { val c = le32(payload, q); q += 4; c } else 0
            repeat(n.coerceIn(0, 10000)) {
                val raw = take() ?: return@repeat
                val text = String(raw, Charsets.UTF_8)
                val key = text.substringBefore("=").lowercase()
                if (key !in replaced) entries.add(text)
            }
        }
        fun add(key: String, value: String) { if (value.isNotEmpty()) entries.add("$key=$value") }
        add("TITLE", (args["title"] as? String ?: "").trim())
        add("COMPOSER", (args["composer"] as? String ?: "").trim())
        val flacBpm = (args["bpm"] as? Number)?.toInt() ?: 0
        if (flacBpm > 0) add("BPM", flacBpm.toString())
        val flacTrack = (args["track"] as? Number)?.toInt() ?: 0
        if (flacTrack > 0) add("TRACKNUMBER", flacTrack.toString())
        val flacDisc = (args["disc"] as? Number)?.toInt() ?: 0
        if (flacDisc > 0) add("DISCNUMBER", flacDisc.toString())
        add("ARTIST", (args["artist"] as? String ?: "").trim())
        add("ALBUM", (args["album"] as? String ?: "").trim())
        add("GENRE", (args["genre"] as? String ?: "").trim())
        val year = (args["year"] as? Number)?.toInt() ?: 0
        if (year > 0) add("DATE", year.toString())

        val vendor = "Sonata".toByteArray(Charsets.UTF_8)
        var comment = leBytes(vendor.size) + vendor + leBytes(entries.size)
        for (e in entries) {
            val bytes = e.toByteArray(Charsets.UTF_8)
            comment += leBytes(bytes.size) + bytes
        }

        val outBlocks = blocks.filter { it.first != 4 }.toMutableList()
        outBlocks.add(4 to comment)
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
        return persistTags(uri, path, stream.toByteArray(), args)
    }

    override fun onDestroy() {
        unregisterMediaObserver()
        worker.shutdown()
        waveformWorker.shutdown()
        super.onDestroy()
    }
}
