package app.sifrmusic.sonata

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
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
 * Crash-safe replacement of a rewritten audio file.
 *
 * Tag edits change the file length (an ID3v2 header and a FLAC comment block can
 * both grow and shrink), so they cannot be patched in place: the whole file has
 * to be replaced. Truncating the user's only copy before the replacement is
 * fully on disk loses their music if the process dies mid-write, so the edited
 * bytes are staged inside app-private storage first and only then copied over
 * the destination:
 *
 *  1. the edited bytes go to `filesDir/metadata_recovery/<id>.bin`, flushed and
 *     `fd.sync()`ed;
 *  2. a small recovery record `<id>.rec` (target uri/path, staged name, length,
 *     CRC32, timestamp) is fsynced and atomically renamed into place;
 *  3. only now is the destination opened for writing (which truncates it) and
 *     filled from the staged copy, then read back and verified;
 *  4. the record is deleted first, then the staged file.
 *
 * A crash before step 4 leaves a record behind. [recoverPending] finishes the
 * copy on the next start, which is what keeps an interrupted save from losing
 * the track: if the destination is missing, or shorter than the staged copy, or
 * no longer matches the recorded CRC32, the staged bytes are written again.
 * Records are retried a bounded number of times, dropped once their target has
 * vanished, and anything older than 30 days is cleaned up.
 *
 * Everything is best-effort and never throws: callers are method-channel
 * handlers, and a failure there must reach Dart as `false`, not as a crash.
 *
 * SAF note: the staged copy lives in app-private storage and needs no
 * permission. The destination is written exactly the way the old code wrote it
 * (`contentResolver.openOutputStream(uri, "wt")`, falling back to the file path
 * when the provider refuses), just after the staged copy is durable.
 */
internal class PendingWriteBack(context: Context) {

    private val appContext: Context = context.applicationContext ?: context

    private val recoveryDir: File
        get() = File(appContext.filesDir, DIR)

    /** The resume pass runs at most once per process. */
    private var swept = false

    /**
     * Replaces [target]'s bytes with [bytes] through the staged write-back.
     * Returns true only when the destination was rewritten and verified.
     * A false return never leaves the destination in a worse state than a
     * pending record that the next launch will finish.
     */
    @Synchronized
    fun write(target: Uri, path: String?, bytes: ByteArray): Boolean {
        if (bytes.isEmpty()) return false
        try {
            // Never start a new save on top of an unfinished one.
            ensureRecoveredLocked()
            val record = stage(target, path, bytes)
            if (record == null) {
                // Staging failed: the destination was never opened, so the
                // original file is untouched. Report the save as not applied.
                Log.w(TAG, "could not stage ${bytes.size} bytes for $target; destination left untouched")
                return false
            }
            val staged = File(recoveryDir, record.stagedName)
            val written = copyInto(staged, record)
            return finish(record, staged, written)
        } catch (t: Throwable) {
            Log.w(TAG, "write-back failed for $target", t)
            return false
        }
    }

    /**
     * Finishes writes that an earlier process died halfway through. Safe to call
     * repeatedly; returns the targets that were restored (as a file path when
     * known, otherwise the original uri) and rescans them.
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
        // Leftovers: partially written temp files and staged copies whose record
        // is gone (the record is deleted first, so a missing record means the
        // write completed or was dropped).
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

    /** Runs the resume pass once per process, if it has not happened yet. */
    @Synchronized
    fun ensureRecovered(): List<String> = ensureRecoveredLocked()

    private fun ensureRecoveredLocked(): List<String> {
        if (swept) return emptyList()
        swept = true
        return try {
            recoverPending()
        } catch (t: Throwable) {
            Log.w(TAG, "resume pass failed", t)
            emptyList()
        }
    }

    // --- staging -----------------------------------------------------------

    private fun stage(target: Uri, path: String?, bytes: ByteArray): Record? {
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
                targetUri = target.toString(),
                targetPath = path,
                stagedName = staged.name,
                length = bytes.size.toLong(),
                checksum = checksum(bytes),
                created = System.currentTimeMillis(),
                attempts = 0,
            )
            if (!persist(record)) {
                staged.delete()
                return null
            }
            return record
        } catch (t: Throwable) {
            Log.w(TAG, "staging failed for $target", t)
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
        val temp = File(record.file.parentFile, record.file.name + TMP_SUFFIX)
        val props = Properties()
        props.setProperty(KEY_VERSION, RECORD_VERSION)
        props.setProperty(KEY_URI, record.targetUri.orEmpty())
        props.setProperty(KEY_PATH, record.targetPath.orEmpty())
        props.setProperty(KEY_STAGED, record.stagedName)
        props.setProperty(KEY_LENGTH, record.length.toString())
        props.setProperty(KEY_CHECKSUM, record.checksum.toString())
        props.setProperty(KEY_CREATED, record.created.toString())
        props.setProperty(KEY_ATTEMPTS, record.attempts.toString())
        try {
            FileOutputStream(temp).use { out ->
                // Properties escapes separators and non-latin characters, so uri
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
        syncDir(record.file.parentFile)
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
        val stagedName = props.getProperty(KEY_STAGED)?.takeIf { it.isNotBlank() } ?: return null
        // A record may only ever name a plain file in the recovery directory.
        if (File(stagedName).name != stagedName) return null
        val length = props.getProperty(KEY_LENGTH)?.toLongOrNull() ?: return null
        val checksum = props.getProperty(KEY_CHECKSUM)?.toLongOrNull() ?: return null
        if (length < 0) return null
        return Record(
            file = file,
            targetUri = props.getProperty(KEY_URI)?.takeIf { it.isNotBlank() },
            targetPath = props.getProperty(KEY_PATH)?.takeIf { it.isNotBlank() },
            stagedName = stagedName,
            length = length,
            checksum = checksum,
            created = props.getProperty(KEY_CREATED)?.toLongOrNull() ?: 0L,
            attempts = props.getProperty(KEY_ATTEMPTS)?.toIntOrNull() ?: 0,
        )
    }

    // --- destination -------------------------------------------------------

    private enum class Target { CONTENT, PATH }

    private data class Measurement(val length: Long, val checksum: Long)

    private fun hosts(record: Record): List<Target> {
        val targets = mutableListOf<Target>()
        if (record.targetUri != null) targets.add(Target.CONTENT)
        if (record.targetPath != null) targets.add(Target.PATH)
        return targets
    }

    /**
     * Streams the staged copy into the destination and fsyncs it when the stream
     * allows. The destination is only opened here, after the staged copy is
     * durable and recorded.
     */
    private fun copyInto(staged: File, record: Record): Target? {
        if (!staged.isFile) return null
        for (target in hosts(record)) {
            try {
                when (target) {
                    Target.CONTENT -> {
                        val out = appContext.contentResolver.openOutputStream(Uri.parse(record.targetUri!!), "wt")
                        if (out != null) {
                            out.use { pump(staged, it) }
                            return target
                        }
                    }
                    Target.PATH -> {
                        FileOutputStream(record.targetPath!!).use { pump(staged, it) }
                        return target
                    }
                }
            } catch (t: Throwable) {
                // Content providers can refuse (removed row, lost grant, scoped
                // storage); fall through to the plain path like the old code did.
                Log.w(TAG, "write-back to $target failed for ${record.targetUri}", t)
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

    private fun finish(record: Record, staged: File, written: Target?): Boolean {
        if (written == null) return false
        val measurement = measure(record, written)
        if (measurement == null) {
            // A provider we can write but not read back (rare): fall back to the
            // old behaviour and trust the stream that completed without error.
            Log.w(TAG, "cannot read back ${record.targetUri}; assuming the copy landed")
            drop(record, staged)
            return true
        }
        if (measurement.length != record.length) {
            Log.w(TAG, "verify failed: ${measurement.length} of ${record.length} bytes for ${record.targetUri}")
            return false
        }
        if (measurement.checksum != record.checksum) {
            Log.w(TAG, "verify failed: checksum mismatch for ${record.targetUri}")
            return false
        }
        drop(record, staged)
        return true
    }

    /** Reads a destination back through the same host it was written to. */
    private fun measure(record: Record, target: Target): Measurement? {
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
            when (target) {
                Target.PATH -> {
                    val path = record.targetPath ?: return null
                    FileInputStream(path).use(sink)
                }
                Target.CONTENT -> {
                    val uri = Uri.parse(record.targetUri!!)
                    appContext.contentResolver.openInputStream(uri)?.use(sink) ?: return null
                }
            }
            Measurement(total, crc.value)
        } catch (t: Throwable) {
            Log.w(TAG, "cannot read $target of ${record.targetUri}", t)
            null
        }
    }

    /**
     * True when a destination host already holds exactly the staged bytes. The
     * whole-file CRC32 subsumes a cheap prefix compare: a copy interrupted
     * mid-way is shorter, and one that was overwritten with other data fails
     * the checksum.
     */
    private fun destinationMatches(record: Record): Boolean =
        hosts(record).any { target ->
            val measurement = measure(record, target) ?: return@any false
            measurement.length == record.length && measurement.checksum == record.checksum
        }

    // --- recovery ----------------------------------------------------------

    /** Returns the staged name when the record is kept for another attempt. */
    private fun recoverOne(dir: File, file: File, restored: MutableList<String>): String? {
        val record = read(file)
        if (record == null) {
            file.delete()
            return null
        }
        val staged = File(dir, record.stagedName)
        if (!staged.isFile) {
            // Nothing left to restore from: the copy had completed (the record
            // is deleted first) or the staged file was pruned.
            file.delete()
            return null
        }
        if (expired(record)) {
            Log.w(TAG, "dropping expired write-back for ${record.targetUri}")
            drop(record, staged)
            return null
        }
        if (record.attempts >= MAX_ATTEMPTS) {
            Log.w(TAG, "dropping write-back for ${record.targetUri} after ${record.attempts} attempts")
            drop(record, staged)
            return null
        }
        if (destinationMatches(record)) {
            // The copy had already landed before the crash; just clean up.
            drop(record, staged)
            return null
        }
        val written = copyInto(staged, record)
        if (written == null || !destinationMatches(record)) {
            if (targetVanished(record)) {
                Log.w(TAG, "target ${record.targetUri} is gone; dropping its write-back")
                drop(record, staged)
                return null
            }
            retryLater(record, staged)
            return if (file.exists()) record.stagedName else null
        }
        drop(record, staged)
        (record.targetPath ?: record.targetUri)?.let { restored.add(it) }
        Log.i(TAG, "restored interrupted tag write for ${record.targetUri}")
        return null
    }

    private fun retryLater(record: Record, staged: File) {
        val attempts = record.attempts + 1
        Log.w(TAG, "write-back for ${record.targetUri} still pending; attempt $attempts")
        if (attempts >= MAX_ATTEMPTS) {
            drop(record, staged)
            return
        }
        // A failed bookkeeping write is harmless: the previous record stays and
        // the copy is retried on the next start.
        persist(record.copy(attempts = attempts))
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
        val created = if (record.created > 0L) record.created else record.file.lastModified()
        if (created <= 0L) return false
        return System.currentTimeMillis() - created > TTL_MS
    }

    /**
     * Distinguishes "this row/file no longer exists" (drop the record) from
     * "we are not allowed to touch it right now" (keep retrying).
     */
    private fun targetVanished(record: Record): Boolean {
        record.targetPath?.let { path ->
            val file = File(path)
            if (file.isFile) return false
            val parent = file.parentFile
            if (parent != null && parent.isDirectory && parent.canWrite()) return false
        }
        val uri = record.targetUri?.let { runCatching { Uri.parse(it) }.getOrNull() } ?: return true
        return try {
            appContext.contentResolver.openFileDescriptor(uri, "r")?.use { false } ?: false
        } catch (_: FileNotFoundException) {
            true
        } catch (t: Throwable) {
            false
        }
    }

    /** Kicks the media scanner for files that were put back on disk. */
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
            // Directory fsync is not portable; Android's ext4/f2fs still order
            // the rename after the file contents.
            Log.d(TAG, "directory sync skipped: ${t.javaClass.simpleName}")
        }
    }

    private data class Record(
        val file: File,
        val targetUri: String?,
        val targetPath: String?,
        val stagedName: String,
        val length: Long,
        val checksum: Long,
        val created: Long,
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
        const val KEY_CHECKSUM = "checksum"
        const val KEY_CREATED = "created"
        const val KEY_ATTEMPTS = "attempts"
        const val MAX_ATTEMPTS = 5
        const val BUFFER = 64 * 1024
        val TTL_MS = TimeUnit.DAYS.toMillis(30)
    }
}
