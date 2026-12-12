package app.sifrmusic.sonata

import android.Manifest
import android.content.ContentUris
import android.content.pm.PackageManager
import android.os.Build
import android.provider.MediaStore.Audio.Media
import android.util.Size
import android.graphics.Bitmap
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    private val worker = Executors.newFixedThreadPool(2)
    private var pending: MethodChannel.Result? = null
    private val permission get() = if (Build.VERSION.SDK_INT >= 33)
        Manifest.permission.READ_MEDIA_AUDIO else Manifest.permission.READ_EXTERNAL_STORAGE

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "sonata/library").setMethodCallHandler { call, result ->
            when (call.method) {
                "access" -> if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
                    result.success(true)
                } else if (pending == null && call.arguments == true) {
                    pending = result
                    requestPermissions(arrayOf(permission), 711)
                } else result.success(false)
                "scan", "cover" -> worker.execute {
                    try {
                        val data: Any? = if (call.method == "scan") scan() else cover(call.arguments as String)
                        runOnUiThread { result.success(data) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("media", e.javaClass.simpleName, null) }
                    }
                }
                else -> result.notImplemented()
            }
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
            Media.RELATIVE_PATH, Media.MIME_TYPE, Media.DATE_MODIFIED, Media.SIZE, Media.TRACK, Media.YEAR)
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
                    "size" to c.getLong(8), "number" to c.getInt(9), "year" to c.getInt(10)))
            }
        }
        return rows
    }

    private fun cover(id: String): ByteArray? {
        if (!id.startsWith("${Media.EXTERNAL_CONTENT_URI}/")) return null
        val bmp = try { contentResolver.loadThumbnail(android.net.Uri.parse(id), Size(720,720), null) }
            catch (_: java.io.IOException) { return null }
        return ByteArrayOutputStream().use {
            bmp.compress(Bitmap.CompressFormat.JPEG, 90, it)
            bmp.recycle()
            it.toByteArray()
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }
}
