package dev.twinko.twinko

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val files = Executors.newSingleThreadExecutor()
    private var asked: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "twinko/android").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    askForNotificationsOnce()
                    ScanService.start(applicationContext, call.argument<String>("text") ?: "")
                    result.success(null)
                }
                "update" -> {
                    ScanService.update(
                        applicationContext,
                        call.argument<String>("text") ?: "",
                        call.argument<Int>("done") ?: 0,
                        call.argument<Int>("total") ?: 0,
                    )
                    result.success(null)
                }
                "stop" -> {
                    ScanService.stop(applicationContext, call.argument<String>("doneText"))
                    result.success(null)
                }
                "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                "askToEdit" -> askToEdit(call.argument<List<String>>("ids") ?: emptyList(), result)
                "readHead" -> inBackground(result) {
                    readHead(photo(call.argument<String>("id")!!), call.argument<Int>("length")!!)
                }
                "edit" -> inBackground(result) {
                    edit(
                        photo(call.argument<String>("id")!!),
                        call.argument<Int>("offset")!!,
                        call.argument<Int>("remove")!!,
                        call.argument<ByteArray>("insert")!!,
                    )
                    null
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun photo(id: String): Uri =
        ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id.toLong())

    private fun inBackground(result: MethodChannel.Result, work: () -> Any?) {
        files.execute {
            try {
                val value = work()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("file", e.message, null) }
            }
        }
    }

    /**
     * Asks to change photos other apps saved: one system dialog for all of
     * them, skipped by Android when TwinKO may manage media.  Android 10 and
     * older have no such request.
     */
    private fun askToEdit(ids: List<String>, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || ids.isEmpty() || asked != null) return result.success(false)
        try {
            val request = MediaStore.createWriteRequest(contentResolver, ids.map(::photo))
            asked = result
            startIntentSenderForResult(request.intentSender, EDIT_REQUEST, null, 0, 0, 0)
        } catch (e: Exception) {
            asked = null
            result.success(false)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != EDIT_REQUEST) return super.onActivityResult(requestCode, resultCode, data)
        asked?.success(resultCode == Activity.RESULT_OK)
        asked = null
    }

    /** The file as it is on disk: the usual view has its place blanked out. */
    private fun original(uri: Uri): InputStream =
        contentResolver.openInputStream(MediaStore.setRequireOriginal(uri))!!

    private fun readHead(uri: Uri, length: Int): ByteArray {
        // Without the location permission only the blanked view opens, which is
        // enough to find the tag; [edit] never writes that view back.
        val input = try {
            original(uri)
        } catch (e: Exception) {
            contentResolver.openInputStream(uri)!!
        }
        return input.use {
            val out = ByteArray(length)
            var n = 0
            while (n < length) {
                val read = it.read(out, n, length - n)
                if (read < 0) break
                n += read
            }
            out.copyOf(n)
        }
    }

    /** Replaces [remove] bytes at [offset].  Same length: only those are written. */
    private fun edit(uri: Uri, offset: Int, remove: Int, insert: ByteArray) {
        val same = insert.size == remove
        val whole = if (same) null else original(uri).use { it.readBytes() }
        contentResolver.openFileDescriptor(uri, "rw")!!.use { fd ->
            FileOutputStream(fd.fileDescriptor).use { out ->
                val file = out.channel
                fun put(at: Int, vararg parts: ByteBuffer) {
                    file.position(at.toLong())
                    for (part in parts) while (part.hasRemaining()) file.write(part)
                }
                if (whole == null) {
                    put(offset, ByteBuffer.wrap(insert))
                } else {
                    val rest = offset + remove
                    try {
                        put(offset, ByteBuffer.wrap(insert), ByteBuffer.wrap(whole, rest, whole.size - rest))
                        file.truncate(whole.size.toLong() - remove + insert.size)
                    } catch (e: Exception) {
                        // Out of space, say: put the photo back as it was.
                        put(0, ByteBuffer.wrap(whole))
                        file.truncate(whole.size.toLong())
                        throw e
                    }
                }
                file.force(true)
            }
        }
    }

    /** Android 13+: the progress notification needs permission.  Asked once. */
    private fun askForNotificationsOnce() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        val prefs = getSharedPreferences("twinko", Context.MODE_PRIVATE)
        if (prefs.getBoolean("askedNotifications", false)) return
        prefs.edit().putBoolean("askedNotifications", true).apply()
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
    }

    private companion object {
        const val EDIT_REQUEST = 7301
    }
}
