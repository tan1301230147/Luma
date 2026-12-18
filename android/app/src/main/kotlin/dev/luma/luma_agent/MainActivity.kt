package dev.luma.luma_agent

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var payload: String? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "luma/project")
            .setMethodCallHandler { call, result ->
                if (call.method != "open") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val url = call.arguments as? String
                if (url == null || !url.startsWith("https://github.com/tan1301230147")) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                result.success(runCatching {
                    startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url)))
                }.isSuccess)
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "luma/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "directory" -> result.success(File(noBackupFilesDir, "Luma").absolutePath)
                    "importConfig", "exportConfig" -> {
                        if (pending != null) {
                            result.error("busy", "File picker active", null)
                            return@setMethodCallHandler
                        }
                        val export = call.method == "exportConfig"
                        pending = result
                        payload = call.argument<String>("json")
                        val intent = Intent(if (export) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                        intent.addCategory(Intent.CATEGORY_OPENABLE)
                        intent.type = if (export) "application/json" else "*/*"
                        if (export) intent.putExtra(Intent.EXTRA_TITLE, "config.json")
                        try {
                            startActivityForResult(intent, if (export) 7501 else 7502)
                        } catch (_: Exception) {
                            pending = null
                            payload = null
                            result.error("picker", "No file picker", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Android file picker callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 7501 && requestCode != 7502) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val reply = pending ?: return
        val text = payload
        pending = null
        payload = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            reply.success(null)
            return
        }
        worker.execute {
            try {
                require(uri.scheme == "content")
                val value: Any = if (requestCode == 7501) {
                    contentResolver.openOutputStream(uri, "wt")!!.use { it.write(text!!.toByteArray()) }
                    true
                } else {
                    contentResolver.openInputStream(uri)!!.bufferedReader().use { reader ->
                        val output = StringBuilder()
                        val buffer = CharArray(8192)
                        while (true) {
                            val n = reader.read(buffer)
                            if (n < 0) break
                            require(output.length + n <= 4 * 1024 * 1024)
                            output.append(buffer, 0, n)
                        }
                        output.toString()
                    }
                }
                runOnUiThread { reply.success(value) }
            } catch (_: Exception) {
                runOnUiThread { reply.error("file", "Cannot access file", null) }
            }
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }
}
