package app.sifrmusic.sonata

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption
import java.util.Properties
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.zip.CRC32

/**
 * Crash-safe replacement of a rewritten media file (tag edits).
 *
 * Tag edits change the file length, so the whole file must be replaced.
 * Truncating the only copy before the replacement is durable loses the
 * track if the process dies mid-write, hence:
 *
 * 1. edited bytes are staged in `filesDir/metadata_recovery/<uuid>.bin`,
 *    flushed and fsynced, then renamed into place;
 * 2. a recovery record `<uuid>.rec` (Properties: uri, path, staged,
 *    length, crc32, createdMs, attempts) is fsynced and renamed;
 * 3. only then is the destination opened (`"wt"` truncates), filled from
 *    the staged copy and fsynced where the stream allows;
 * 4. the destination is read back and verified (length + CRC32); only a
 *    verified copy deletes the record and the staged file.
 *
 * A crash before step 4 leaves a record behind; [recoverPending] finishes
 * the copy on the next start. Records expire after 30 days, are dropped
 * when their staged copy is gone, and are retried at most 5 attempts
 * (each failed attempt increments and persists `attempts`).
 *
 * Every entry point is @Synchronized and never throws: failures reach
 * Dart as `false`, never as a crash. SAF/scoped-storage note: staging
 * needs no permission (app-private); the destination is written through
 * the content URI first and the plain path as fallback, exactly the two
 * hosts a MediaStore row / all-files access can offer on API 35.
 */
internal class PendingWriteBack(context: Context) {

    private val appContext: Context = context.applicationContext ?: context

    private val recoveryDir: File
        get() = File(appContext.filesDir, DIR)

    /**
     * Replaces the destination's bytes with [bytes] through the staged
     * write-back. True only when the destination was rewritten and the
     * read-back verification matched. On failure the record is kept so
     * the next launch can resume; the destination is never opened before
     * the staged copy and its record are durable.
     */
    @Synchronized
    fun write(uri: String?, path: String?, bytes: ByteArray): Boolean {
        if (bytes.isEmpty()) return false
        if (uri.isNullOrBlank() && path.isNullOrBlank()) return false
        return try {
            val record = stage(uri, path, bytes) ?: return false
            val staged = File(recoveryDir, record.staged)
            val written = copyInto(staged, record) ?: return false
            if (!verify(record, written)) return false
            drop(record, staged)
            true
        } catch (t: Throwable) {
            Log.w(TAG, "write-back failed for $uri", t)
            false
        }
    }

    /**
     * Finishes writes an earlier process died halfway through. Returns
     * the restored targets (path when known, else uri) and rescans them.
     */
    @Synchronized
    fun recoverPending(): List<String> {
        val restored = mutableListOf<String>()
        val dir = try {
            recoveryDir
        } catch (t: Throwable) {
            Log.w(TAG, "recovery directory unavailable", t)
            return restored
        }
        if (!dir.isDirectory) return restored
        val files = try {
            dir.listFiles()?.toList()
        } catch (t: Throwable) {
            Log.w(TAG, "cannot list recovery directory", t)
            null
        } ?: return restored

        val kept = mutableSetOf<String>()
        for (file in files) {
            if (!file.isFile || !file.name.endsWith(RECORD_SUFFIX)) continue
            val stagedName = try {
                recoverOne(dir, file, restored)
            } catch (t: Throwable) {
                Log.w(TAG, "recovery failed for ${file.name}", t)
                null
            }
            if (stagedName != null) kept.add(stagedName)
        }
        // Orphans: *.tmp leftovers and staged copies whose record is gone
        // (record is deleted first, so that means done or dropped).
        for (file in files) {
            if (!file.isFile) continue
            try {
                when {
                    file.name.endsWith(TMP_SUFFIX) -> file.delete()
                    file.name.endsWith(STAGED_SUFFIX) && file.name !in kept -> file.delete()
                }
            } catch (t: Throwable) {
                Log.w(TAG, "cannot clean ${file.name}", t)
            }
        }
        if (restored.isNotEmpty()) {
            Log.i(TAG, "finished ${restored.size} interrupted tag write(s)")
            rescan(restored)
        }
        return restored
    }

    // --- staging -----------------------------------------------------------

    private fun stage(uri: String?, path: String?, bytes: ByteArray): Record? {
        val dir = recoveryDir
        if (!dir.isDirectory && !dir.mkdirs()) {
            Log.w(TAG, "cannot create ${dir.absolutePath}")
            return null
        }
        val id = UUID.randomUUID().toString()
        val staged = File(dir, id + STAGED_SUFFIX)
        val temp = File(dir, id + STAGED_SUFFIX + TMP_SUFFIX)
        try {
            writeSynced(temp, bytes)
            if (!temp.renameTo(staged)) {
                temp.delete()
                return null
            }
            syncDir(dir)
            val record = Record(
                file = File(dir, id + RECORD_SUFFIX),
                uri = uri?.takeIf { it.isNotBlank() },
                path = path?.takeIf { it.isNotBlank() },
                staged = staged.name,
                length = bytes.size.toLong(),
                crc32 = checksum(bytes),
                createdMs = System.currentTimeMillis(),
                attempts = 0,
            )
            if (!persist(record)) {
                staged.delete()
                return null
            }
            return record
        } catch (t: Throwable) {
            Log.w(TAG, "staging failed for $uri", t)
            temp.delete()
            staged.delete()
            return null
        }
    }

    private fun writeSynced(file: File, bytes: ByteArray) {
        FileOutputStream(file).use { out ->
            out.write(bytes)
            out.flush()
            out.fd.sync()
        }
    }

    private fun persist(record: Record): Boolean {
        val dir = record.file.parentFile ?: return false
        val temp = File(dir, record.file.name + TMP_SUFFIX)
        val props = Properties()
        props.setProperty(KEY_VERSION, RECORD_VERSION)
        props.setProperty(KEY_URI, record.uri.orEmpty())
        props.setProperty(KEY_PATH, record.path.orEmpty())
        props.setProperty(KEY_STAGED, record.staged)
        props.setProperty(KEY_LENGTH, record.length.toString())
        props.setProperty(KEY_CRC32, record.crc32.toString())
        props.setProperty(KEY_CREATED, record.createdMs.toString())
        props.setProperty(KEY_ATTEMPTS, record.attempts.toString())
        try {
            FileOutputStream(temp).use { out ->
                // Properties escapes separators/non-latin chars, so uri
                // and path values survive the round trip untouched.
                props.store(out, "sonata metadata write-back")
                out.flush()
                out.fd.sync()
            }
            if (!temp.renameTo(record.file)) {
                temp.delete()
                return false
            }
        } catch (t: Throwable) {
            Log.w(TAG, "cannot persist ${record.file.name}", t)
            temp.delete()
            return false
        }
        syncDir(dir)
        return true
    }

    private fun read(file: File): Record? {
        val props = Properties()
        try {
            FileInputStream(file).use { props.load(it) }
        } catch (t: Throwable) {
            Log.w(TAG, "cannot read ${file.name}", t)
            return null
        }
        if (props.getProperty(KEY_VERSION) != RECORD_VERSION) return null
        val staged = props.getProperty(KEY_STAGED)?.takeIf { it.isNotBlank() } ?: return null
        // A record may only ever name a plain file inside the recovery dir.
        if (File(staged).name != staged) return null
        val length = props.getProperty(KEY_LENGTH)?.toLongOrNull() ?: return null
        val crc32 = props.getProperty(KEY_CRC32)?.toLongOrNull() ?: return null
        if (length < 0) return null
        val uri = props.getProperty(KEY_URI)?.takeIf { it.isNotBlank() }
        val path = props.getProperty(KEY_PATH)?.takeIf { it.isNotBlank() }
        if (uri == null && path == null) return null
        return Record(
            file = file,
            uri = uri,
            path = path,
            staged = staged,
            length = length,
            crc32 = crc32,
            createdMs = props.getProperty(KEY_CREATED)?.toLongOrNull() ?: 0L,
            attempts = props.getProperty(KEY_ATTEMPTS)?.toIntOrNull() ?: 0,
        )
    }

    // --- destination -------------------------------------------------------

    private enum class Host { CONTENT, PATH }

    private data class Measurement(val length: Long, val crc32: Long)

    private fun hosts(record: Record): List<Host> {
        val out = mutableListOf<Host>()
        if (record.uri != null) out.add(Host.CONTENT)
        if (record.path != null) out.add(Host.PATH)
        return out
    }

    /** Streams the staged copy into the destination; content URI first. */
    private fun copyInto(staged: File, record: Record): Host? {
        if (!staged.isFile) return null
        for (host in hosts(record)) {
            try {
                when (host) {
                    Host.CONTENT -> {
                        val out = appContext.contentResolver.openOutputStream(
                            Uri.parse(record.uri!!), "wt")
                        if (out != null) {
                            out.use { pump(staged, it) }
                            return host
                        }
                    }
                    Host.PATH -> {
                        FileOutputStream(record.path!!).use { pump(staged, it) }
                        return host
                    }
                }
            } catch (t: Throwable) {
                // Provider refused (lost grant, scoped storage, row gone):
                // fall through to the plain path host.
                Log.w(TAG, "write-back via $host failed for ${record.uri}", t)
            }
        }
        return null
    }

    private fun pump(staged: File, out: OutputStream) {
        FileInputStream(staged).use { input ->
            val buffer = ByteArray(BUFFER)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (read > 0) out.write(buffer, 0, read)
            }
        }
        out.flush()
        (out as? FileOutputStream)?.let {
            try {
                it.fd.sync()
            } catch (t: Throwable) {
                Log.w(TAG, "destination fsync failed", t)
            }
        }
    }

    private fun verify(record: Record, host: Host): Boolean {
        val m = measure(record, host) ?: return false
        if (m.length != record.length || m.crc32 != record.crc32) {
            Log.w(TAG, "verify failed for ${record.uri}: ${m.length}/${record.length} bytes")
            return false
        }
        return true
    }

    /** Reads a destination back through the host it was written to. */
    private fun measure(record: Record, host: Host): Measurement? {
        val crc = CRC32()
        var total = 0L
        val sink: (InputStream) -> Unit = { input ->
            val buffer = ByteArray(BUFFER)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (read > 0) {
                    crc.update(buffer, 0, read)
                    total += read
                }
            }
        }
        return try {
            when (host) {
                Host.PATH -> FileInputStream(record.path ?: return null).use(sink)
                Host.CONTENT -> appContext.contentResolver.openInputStream(
                    Uri.parse(record.uri ?: return null))?.use(sink) ?: return null
            }
            Measurement(total, crc.value)
        } catch (t: Throwable) {
            Log.w(TAG, "cannot read back via $host for ${record.uri}", t)
            null
        }
    }

    private fun destinationMatches(record: Record): Boolean =
        hosts(record).any { verify(record, it) }

    // --- recovery ----------------------------------------------------------

    /** Returns the staged name when the record is kept for another attempt. */
    private fun recoverOne(dir: File, file: File, restored: MutableList<String>): String? {
        val record = read(file)
        if (record == null) {
            file.delete()
            return null
        }
        val staged = File(dir, record.staged)
        if (!staged.isFile) {
            // Nothing to restore from: copy had completed or was pruned.
            file.delete()
            return null
        }
        if (expired(record)) {
            Log.w(TAG, "dropping expired write-back for ${record.uri}")
            drop(record, staged)
            return null
        }
        if (record.attempts >= MAX_ATTEMPTS) {
            Log.w(TAG, "dropping write-back for ${record.uri} after ${record.attempts} attempts")
            drop(record, staged)
            return null
        }
        if (destinationMatches(record)) {
            // Copy had already landed before the crash; just clean up.
            drop(record, staged)
            return null
        }
        val written = copyInto(staged, record)
        if (written != null && verify(record, written)) {
            drop(record, staged)
            (record.path ?: record.uri)?.let { restored.add(it) }
            Log.i(TAG, "restored interrupted tag write for ${record.uri}")
            return null
        }
        val attempts = record.attempts + 1
        Log.w(TAG, "write-back for ${record.uri} still pending; attempt $attempts")
        if (attempts >= MAX_ATTEMPTS) {
            drop(record, staged)
            return null
        }
        // Persist the incremented attempt count; a failed bookkeeping write
        // is harmless (old record stays, retry happens next launch).
        persist(record.copy(attempts = attempts))
        return if (file.exists()) record.staged else null
    }

    private fun drop(record: Record, staged: File) {
        try {
            record.file.delete()
        } catch (t: Throwable) {
            Log.w(TAG, "cannot delete ${record.file.name}", t)
        }
        try {
            staged.delete()
        } catch (t: Throwable) {
            Log.w(TAG, "cannot delete ${staged.name}", t)
        }
        syncDir(record.file.parentFile)
    }

    private fun expired(record: Record): Boolean {
        val created = if (record.createdMs > 0L) record.createdMs else record.file.lastModified()
        if (created <= 0L) return false
        return System.currentTimeMillis() - created > TTL_MS
    }

    private fun rescan(targets: List<String>) {
        for (target in targets) {
            try {
                val uri = if (target.startsWith("/")) Uri.fromFile(File(target)) else Uri.parse(target)
                appContext.sendBroadcast(Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE, uri))
            } catch (t: Throwable) {
                Log.w(TAG, "cannot rescan $target", t)
            }
        }
    }

    // --- helpers -----------------------------------------------------------

    private fun checksum(bytes: ByteArray): Long = CRC32().apply { update(bytes) }.value

    private fun syncDir(dir: File?) {
        if (dir == null) return
        try {
            FileChannel.open(dir.toPath(), StandardOpenOption.READ).use { it.force(true) }
        } catch (t: Throwable) {
            // Directory fsync is not portable (java.nio.file is API 26+);
            // ext4/f2fs still order the rename after the file contents.
            Log.d(TAG, "directory sync skipped: ${t.javaClass.simpleName}")
        }
    }

    private data class Record(
        val file: File,
        val uri: String?,
        val path: String?,
        val staged: String,
        val length: Long,
        val crc32: Long,
        val createdMs: Long,
        val attempts: Int,
    )

    private companion object {
        const val TAG = "SonataWriteBack"
        const val DIR = "metadata_recovery"
        const val RECORD_SUFFIX = ".rec"
        const val STAGED_SUFFIX = ".bin"
        const val TMP_SUFFIX = ".tmp"
        const val RECORD_VERSION = "1"
        const val KEY_VERSION = "version"
        const val KEY_URI = "uri"
        const val KEY_PATH = "path"
        const val KEY_STAGED = "staged"
        const val KEY_LENGTH = "length"
        const val KEY_CRC32 = "crc32"
        const val KEY_CREATED = "createdMs"
        const val KEY_ATTEMPTS = "attempts"
        const val MAX_ATTEMPTS = 5
        const val BUFFER = 64 * 1024
        val TTL_MS: Long = TimeUnit.DAYS.toMillis(30)
    }
}
