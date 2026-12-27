package app.shadowing.screenless_shadowing

import android.content.Context
import android.content.Intent
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.util.Log
import android.provider.OpenableColumns
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.SessionServiceEnd
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Accepts audio, video and text shared from other apps. A shared file is
/// copied to the cache folder on a worker thread (a video can be large) and
/// its path goes to Dart; shared text goes to Dart as it is, because Dart
/// decides whether it is a YouTube link or sentences to practise.
class MainActivity : AudioServiceActivity() {
    private var channel: MethodChannel? = null
    private var pending: String? = null
    private var pendingText: Map<String, String>? = null
    // Android replays the launching intent when it recreates the activity
    // after the process was killed, or reopens it from recents; neither is a
    // new share.
    private var replayed = false

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        replayed = savedInstanceState != null ||
            (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        // quick_actions reads the shortcut's extra on every start, so a reopen
        // from recents would start a session by itself.
        if (replayed) intent.removeExtra("some unique action key")
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shadowing/share")
        channel!!.setMethodCallHandler { call, result ->
            if (call.method == "takeSharedFile") {
                result.success(pending)
                pending = null
            } else if (call.method == "takeSharedText") {
                result.success(pendingText)
                pendingText = null
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shadowing/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "earbudsConnected" -> result.success(earbudsConnected())
                    "endService" -> {
                        SessionServiceEnd.end(applicationContext)
                        result.success(null)
                    }
                    "moveToBack" -> result.success(moveTaskToBack(true))
                    else -> result.notImplemented()
                }
            }
        if (!replayed) handleShare(intent)
    }

    private fun earbudsConnected(): Boolean {
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in earbudTypes() }
    }

    private fun earbudTypes(): List<Int> {
        val types = mutableListOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_USB_HEADSET,
        )
        if (Build.VERSION.SDK_INT >= 28) types.add(AudioDeviceInfo.TYPE_HEARING_AID)
        if (Build.VERSION.SDK_INT >= 31) types.add(AudioDeviceInfo.TYPE_BLE_HEADSET)
        return types
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleShare(intent)
    }

    private fun handleShare(intent: Intent?) {
        Log.i("ShareReceiver", "intent action=${intent?.action} type=${intent?.type}")
        if (intent?.action != Intent.ACTION_SEND) return
        val type = intent.type ?: return
        if (type == "text/plain") {
            val text = intent.getStringExtra(Intent.EXTRA_TEXT)
            if (text == null) {
                channel?.invokeMethod("shareFailed", null)
                return
            }
            // Each share has its own id so Dart can tell a replayed push from
            // the same link shared twice.
            val share = mapOf("id" to java.util.UUID.randomUUID().toString(), "text" to text)
            pendingText = share
            channel?.invokeMethod("sharedText", share, object : MethodChannel.Result {
                override fun success(result: Any?) { if (pendingText == share) pendingText = null }
                override fun error(code: String, message: String?, details: Any?) {}
                override fun notImplemented() {}
            })
            return
        }
        if (!type.startsWith("audio/") && !type.startsWith("video/")) return
        val uri = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION") intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        }
        if (uri == null) {
            Log.w("ShareReceiver", "shared intent carries no stream")
            return
        }
        Thread {
            val path = copyToCache(uri)
            runOnUiThread {
                if (path != null) {
                    // The Flutter engine outlives this activity, so Dart may already
                    // be listening. The copy stays in `pending` until Dart
                    // acknowledges the push; if it is not listening yet, it
                    // asks for `pending` when it starts.
                    pending = path
                    channel?.invokeMethod("shared", path, object : MethodChannel.Result {
                        override fun success(result: Any?) { if (pending == path) pending = null }
                        override fun error(code: String, message: String?, details: Any?) {}
                        override fun notImplemented() {}
                    })
                } else {
                    channel?.invokeMethod("shareFailed", null)
                }
            }
        }.start()
    }

    private fun copyToCache(uri: Uri): String? {
        // One folder per share keeps the display name for the title while two
        // shares with the same name can never overwrite each other.
        val dir = File(File(cacheDir, "shared"), java.util.UUID.randomUUID().toString())
        return try {
            var name = "shared"
            contentResolver.query(uri, null, null, null, null)?.use { c ->
                val col = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (col >= 0 && c.moveToFirst()) name = c.getString(col)
            }
            dir.mkdirs()
            val out = File(dir, name.replace(Regex("[^A-Za-z0-9._ -]"), "_"))
            contentResolver.openInputStream(uri)?.use { input ->
                out.outputStream().use { input.copyTo(it) }
            } ?: run { dir.deleteRecursively(); return null }
            out.absolutePath
        } catch (e: Exception) {
            Log.w("ShareReceiver", "Could not copy the shared file", e)
            dir.deleteRecursively()
            null
        }
    }
}
