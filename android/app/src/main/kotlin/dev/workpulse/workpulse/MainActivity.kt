package dev.workpulse.workpulse

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Intent
import android.os.Build
import android.os.PersistableBundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

private const val SAVE_REQUEST = 1001

/**
 * Adds "save a text file where the user picks" (the vault recovery key), and
 * the window's secure flag and sensitive copies for the vault. A fragment
 * activity, because the biometric prompt (local_auth) needs one.
 */
class MainActivity : FlutterFragmentActivity() {
    private var pending: MethodChannel.Result? = null
    private var contents = ""

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "workpulse/window")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Keeps the vault out of screenshots and the recent-apps preview.
                    "setSecure" -> {
                        if (call.argument<Boolean>("on") == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    // A copied secret, hidden from the clipboard preview (Android 13+).
                    "copySensitive" -> {
                        val clipboard = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = ClipData.newPlainText("WorkPulse", call.argument<String>("text") ?: "")
                        clip.description.extras = PersistableBundle().apply {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                            } else {
                                putBoolean("android.content.extra.IS_SENSITIVE", true)
                            }
                        }
                        clipboard.setPrimaryClip(clip)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "workpulse/files")
            .setMethodCallHandler { call, result ->
                if (call.method != "saveText") return@setMethodCallHandler result.notImplemented()
                if (pending != null) return@setMethodCallHandler result.success(false)
                pending = result
                contents = call.argument<String>("contents") ?: ""
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("text/plain")
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                try {
                    startActivityForResult(intent, SAVE_REQUEST)
                } catch (e: ActivityNotFoundException) {
                    pending = null
                    result.error("unavailable", e.message, null)
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != SAVE_REQUEST) return super.onActivityResult(requestCode, resultCode, data)
        val result = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) return result.success(false)
        try {
            val stream = contentResolver.openOutputStream(uri) ?: return result.success(false)
            stream.use { it.write(contents.toByteArray()) }
            result.success(true)
        } catch (e: Exception) {
            result.error("write_failed", e.message, null)
        }
    }
}
