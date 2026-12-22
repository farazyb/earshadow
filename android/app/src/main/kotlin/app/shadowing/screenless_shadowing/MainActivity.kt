package app.shadowing.screenless_shadowing

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.util.Log
import android.provider.OpenableColumns
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Accepts audio and video shared from other apps. The shared content is
/// copied to the cache folder on a worker thread (a video can be large) and
/// its path goes to Dart.
class MainActivity : AudioServiceActivity() {
    private var channel: MethodChannel? = null
    private var pending: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.shadowing/share")
        channel!!.setMethodCallHandler { call, result ->
            if (call.method == "takeSharedFile") {
                result.success(pending)
                pending = null
            } else {
                result.notImplemented()
            }
        }
        handleShare(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleShare(intent)
    }

    private fun handleShare(intent: Intent?) {
        Log.i("ShareReceiver", "intent action=${intent?.action} type=${intent?.type}")
        if (intent?.action != Intent.ACTION_SEND) return
        val type = intent.type ?: return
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
                    pending = path
                    channel?.invokeMethod("shared", path)
                } else {
                    channel?.invokeMethod("shareFailed", null)
                }
            }
        }.start()
    }

    private fun copyToCache(uri: Uri): String? {
        return try {
            var name = "shared"
            contentResolver.query(uri, null, null, null, null)?.use { c ->
                val col = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (col >= 0 && c.moveToFirst()) name = c.getString(col)
            }
            val dir = File(cacheDir, "shared").apply { mkdirs() }
            val out = File(dir, name.replace(Regex("[^A-Za-z0-9._ -]"), "_"))
            contentResolver.openInputStream(uri)?.use { input ->
                out.outputStream().use { input.copyTo(it) }
            } ?: return null
            out.absolutePath
        } catch (e: Exception) {
            Log.w("ShareReceiver", "Could not copy the shared file", e)
            null
        }
    }
}
