package org.fadm.fadm

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.provider.Settings
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : FlutterActivity() {
    private val reqFolder = 4101
    private val reqPlaylist = 4102
    private var pending: MethodChannel.Result? = null
    private val reqMic = 4103
    private var pendingMic: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fadm/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "nativeLibDir" -> result.success(applicationInfo.nativeLibraryDir)
                    "saveToMusic" -> {
                        try {
                            val src = call.argument<String>("src")!!
                            val folder = call.argument<String>("folder")!!
                            val name = call.argument<String>("name")!!
                            result.success(saveToMusic(File(src), folder, name))
                        } catch (e: Exception) {
                            result.error("SAVE_FAILED", e.message, null)
                        }
                    }
                    // "From the files": Storage Access Framework, persisted permissions.
                    "pickFolder" -> startPicker(result, reqFolder,
                        Intent(Intent.ACTION_OPEN_DOCUMENT_TREE))
                    "pickPlaylist" -> startPicker(result, reqPlaylist,
                        Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf(
                                "audio/x-mpegurl", "audio/mpegurl", "application/x-mpegurl",
                                "application/vnd.apple.mpegurl", "audio/mpequrl",
                                "text/plain", "application/octet-stream"))
                        })
                    "listTree" -> background(result) {
                        listTree(Uri.parse(call.argument<String>("uri")!!))
                    }
                    "readText" -> background(result) {
                        contentResolver.openInputStream(Uri.parse(call.argument<String>("uri")!!))
                            .use { it!!.readBytes().toString(Charsets.UTF_8) }
                    }
                    "copyToCache" -> background(result) {
                        val dest = File(call.argument<String>("dest")!!)
                        dest.parentFile?.mkdirs()
                        contentResolver.openInputStream(Uri.parse(call.argument<String>("uri")!!))
                            .use { inp -> dest.outputStream().use { inp!!.copyTo(it) } }
                        dest.absolutePath
                    }
                    // "From the mic"
                    "micPermission" -> micPermission(result)
                    "openAppSettings" -> {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:$packageName")))
                        result.success(null)
                    }
                    "listInputDevices" -> result.success(inputDevices())
                    "recordMic" -> {
                        val dest = File(call.argument<String>("dest")!!)
                        val secs = call.argument<Double>("seconds") ?: 60.0
                        val id = call.argument<Int>("deviceId")
                        micStop = false
                        background(result) { recordMic(dest, secs, id) }
                    }
                    // Ends the running recording early (the WAV written so far is kept).
                    "stopMic" -> {
                        micStop = true
                        result.success(null)
                    }
                    "openUrl" -> {
                        try {
                            val url = call.argument<String>("url")!!
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            })
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("OPEN_URL_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Android 10+: public Music/FADM/<folder> via MediaStore (no permission needed).
     *  Android 7-9: app's own Music folder (Android/data/org.fadm.fadm/files/Music/FADM). */
    private fun saveToMusic(src: File, folder: String, name: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val rel = Environment.DIRECTORY_MUSIC + "/FADM/" + folder
            val values = ContentValues().apply {
                put(MediaStore.Audio.Media.DISPLAY_NAME, name)
                put(MediaStore.Audio.Media.MIME_TYPE, "audio/wav")
                put(MediaStore.Audio.Media.RELATIVE_PATH, rel)
                put(MediaStore.Audio.Media.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(
                MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values
            ) ?: throw IllegalStateException("MediaStore insert failed")
            resolver.openOutputStream(uri).use { out ->
                FileInputStream(src).use { it.copyTo(out!!) }
            }
            values.clear()
            values.put(MediaStore.Audio.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return "$rel/$name"
        } else {
            val base = getExternalFilesDir(Environment.DIRECTORY_MUSIC)
                ?: throw IllegalStateException("No external storage")
            val dir = File(base, "FADM/$folder")
            dir.mkdirs()
            val dst = File(dir, name)
            src.copyTo(dst, overwrite = true)
            return dst.absolutePath
        }
    }

    private fun startPicker(result: MethodChannel.Result, code: Int, intent: Intent) {
        pending?.success(null)
        pending = result
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or
            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        try {
            startActivityForResult(intent, code)
        } catch (e: Exception) {
            pending = null
            result.error("NO_PICKER", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != reqFolder && requestCode != reqPlaylist) return
        val res = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            res.success(null)
            return
        }
        try {
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: Exception) {}
        val name = if (requestCode == reqFolder) {
            DocumentsContract.getTreeDocumentId(uri).substringAfterLast(':').substringAfterLast('/')
                .ifEmpty { "Folder" }
        } else {
            displayName(uri) ?: "Playlist"
        }
        res.success(mapOf("uri" to uri.toString(), "name" to name))
    }

    private fun displayName(uri: Uri): String? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
    } catch (_: Exception) { null }

    /** Recursive listing of a SAF tree: [{uri, name, rel}] for every file. */
    private fun listTree(tree: Uri): List<Map<String, String>> {
        val out = ArrayList<Map<String, String>>()
        val stack = ArrayDeque<Pair<String, String>>() // docId, relative dir
        stack.add(DocumentsContract.getTreeDocumentId(tree) to "")
        val cols = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE)
        while (stack.isNotEmpty() && out.size < 50000) {
            val (docId, rel) = stack.removeLast()
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
            contentResolver.query(children, cols, null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0)
                    val name = c.getString(1) ?: continue
                    val mime = c.getString(2) ?: ""
                    val path = if (rel.isEmpty()) name else "$rel/$name"
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        stack.add(id to path)
                    } else {
                        out.add(mapOf(
                            "uri" to DocumentsContract.buildDocumentUriUsingTree(tree, id).toString(),
                            "name" to name, "rel" to path))
                    }
                }
            }
        }
        return out
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        Thread {
            try {
                val v = work()
                runOnUiThread { result.success(v) }
            } catch (e: Exception) {
                runOnUiThread { result.error("IO", e.message, null) }
            }
        }.start()
    }

    // ---- microphone ---------------------------------------------------

    private fun micPermission(result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED) {
            result.success("granted")
            return
        }
        pendingMic?.success("denied")
        pendingMic = result
        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), reqMic)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != reqMic) return
        val res = pendingMic ?: return
        pendingMic = null
        val ok = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        res.success(when {
            ok -> "granted"
            // "Don't ask again" (or policy): the system dialog will not show any more.
            !shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO) -> "blocked"
            else -> "denied"
        })
    }

    private fun kindOf(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_MIC -> "builtin"
        AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_ACCESSORY,
        AudioDeviceInfo.TYPE_USB_HEADSET -> "USB"
        AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "headset"
        AudioDeviceInfo.TYPE_LINE_ANALOG, AudioDeviceInfo.TYPE_LINE_DIGITAL -> "line in"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET -> "Bluetooth"
        AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC -> "HDMI"
        AudioDeviceInfo.TYPE_DOCK -> "dock"
        else -> "other"
    }

    /** Input devices a user would pick (no telephony / tuner / submix). */
    private fun inputDevices(): List<Map<String, Any>> {
        val am = getSystemService(AUDIO_SERVICE) as AudioManager
        val skip = setOf(AudioDeviceInfo.TYPE_TELEPHONY, AudioDeviceInfo.TYPE_FM_TUNER,
            AudioDeviceInfo.TYPE_TV_TUNER, AudioDeviceInfo.TYPE_REMOTE_SUBMIX,
            AudioDeviceInfo.TYPE_BUS, AudioDeviceInfo.TYPE_IP)
        return am.getDevices(AudioManager.GET_DEVICES_INPUTS)
            .filter { it.type !in skip }
            .map { d ->
                val kind = kindOf(d.type)
                val name = if (kind == "builtin") "Built-in microphone"
                    else (d.productName?.toString()?.ifBlank { null } ?: kind)
                mapOf("id" to d.id, "type" to d.type, "name" to name, "kind" to kind)
            }
    }

    @Volatile private var micStop = false

    /** Records up to [seconds] of 44.1 kHz 16-bit mono PCM to a WAV (streamed to disk, so
     *  a 5 minute take does not sit in memory), preferring [deviceId]. Stops early when
     *  [micStop] is set (the "stopMic" call); the file is then just shorter. */
    private fun recordMic(dest: File, seconds: Double, deviceId: Int?): Map<String, Any?> {
        val rate = 44100
        val fmt = AudioFormat.CHANNEL_IN_MONO
        val enc = AudioFormat.ENCODING_PCM_16BIT
        val minBuf = AudioRecord.getMinBufferSize(rate, fmt, enc)
        val bufBytes = maxOf(minBuf, rate)
        // UNPROCESSED (no AGC / noise suppression) suits instruments and line in;
        // fall back to MIC when the device does not support it.
        var rec: AudioRecord? = null
        for (src in intArrayOf(MediaRecorder.AudioSource.UNPROCESSED, MediaRecorder.AudioSource.MIC)) {
            val r = try { AudioRecord(src, rate, fmt, enc, bufBytes) } catch (e: Exception) { null }
            if (r != null && r.state == AudioRecord.STATE_INITIALIZED) { rec = r; break }
            r?.release()
        }
        if (rec == null) throw IllegalStateException("Could not open the microphone")
        var preferred = false
        if (deviceId != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val am = getSystemService(AUDIO_SERVICE) as AudioManager
            val dev = am.getDevices(AudioManager.GET_DEVICES_INPUTS).firstOrNull { it.id == deviceId }
            if (dev != null) preferred = rec.setPreferredDevice(dev)
        }
        val totalBytes = (seconds * rate).toLong() * 2
        dest.parentFile?.mkdirs()
        var got = 0L
        java.io.RandomAccessFile(dest, "rw").use { f ->
            f.setLength(0)
            f.write(ByteArray(44)) // header, patched below
            try {
                rec.startRecording()
                val buf = ByteArray(8192)
                while (got < totalBytes && !micStop) {
                    val n = rec.read(buf, 0, minOf(buf.size.toLong(), totalBytes - got).toInt())
                    if (n < 0) throw IllegalStateException("Microphone read error $n")
                    f.write(buf, 0, n)
                    got += n
                }
                rec.stop()
            } finally {
                rec.release()
            }
            fun le32(v: Int) = byteArrayOf(v.toByte(), (v shr 8).toByte(), (v shr 16).toByte(), (v shr 24).toByte())
            fun le16(v: Int) = byteArrayOf(v.toByte(), (v shr 8).toByte())
            f.seek(0)
            f.write("RIFF".toByteArray()); f.write(le32((36 + got).toInt()))
            f.write("WAVEfmt ".toByteArray()); f.write(le32(16)); f.write(le16(1)); f.write(le16(1))
            f.write(le32(rate)); f.write(le32(rate * 2)); f.write(le16(2)); f.write(le16(16))
            f.write("data".toByteArray()); f.write(le32(got.toInt()))
        }
        micStop = false
        return mapOf("path" to dest.absolutePath, "preferred" to preferred,
            "seconds" to got / 2.0 / rate)
    }
}
