package dev.workpulse.workpulse

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

private const val SAVE_REQUEST = 1001

/** Adds "save a text file where the user picks", used for the vault recovery key. */
class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var contents = ""

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
