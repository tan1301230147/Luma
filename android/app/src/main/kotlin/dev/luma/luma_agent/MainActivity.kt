package dev.luma.luma_agent

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import java.util.UUID
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var payload: String? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        worker.execute {
            val cutoff = System.currentTimeMillis() - 86_400_000L
            File(cacheDir, "shared-markdown").listFiles()?.forEach {
                if (it.lastModified() < cutoff) it.deleteRecursively()
            }
        }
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
                    "shareMarkdown" -> {
                        val name = call.argument<String>("name")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (name == null || bytes == null || File(name).name != name || !name.endsWith(".md")) {
                            result.error("invalid", "Invalid document", null)
                            return@setMethodCallHandler
                        }
                        worker.execute {
                            val prepared = runCatching {
                                val dir = File(cacheDir, "shared-markdown/${UUID.randomUUID()}")
                                check(dir.mkdirs())
                                val file = File(dir, name)
                                file.writeBytes(bytes)
                                FileProvider.getUriForFile(this, "$packageName.documents", file)
                            }
                            runOnUiThread {
                                try {
                                    val uri = prepared.getOrThrow()
                                    val send = Intent(Intent.ACTION_SEND).apply {
                                        type = "application/octet-stream"
                                        putExtra(Intent.EXTRA_STREAM, uri)
                                        clipData = ClipData.newRawUri(name, uri)
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    }
                                    startActivity(Intent.createChooser(send, "分享文档"))
                                    result.success(true)
                                } catch (_: Exception) {
                                    result.error("share", "Cannot share document", null)
                                }
                            }
                        }
                    }
                    "directory" -> result.success(File(noBackupFilesDir, "Luma").absolutePath)
                    "importConfig", "exportConfig", "selectSkillFolder" -> {
                        if (pending != null) {
                            result.error("busy", "File picker active", null)
                            return@setMethodCallHandler
                        }
                        val export = call.method == "exportConfig"
                        val folder = call.method == "selectSkillFolder"
                        pending = result
                        payload = call.argument<String>("json")
                        val intent = if (folder) Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                        else Intent(if (export) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = if (export) "application/json" else "*/*"
                            if (export) putExtra(Intent.EXTRA_TITLE, "config.json")
                        }
                        try {
                            startActivityForResult(intent, if (folder) 7503 else if (export) 7501 else 7502)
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
        if (requestCode !in 7501..7503) {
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
                } else if (requestCode == 7503) {
                    readSkillFolder(uri)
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

    // Read only the user-selected SAF tree. No persistent grant or filesystem path is needed.
    private fun readSkillFolder(tree: Uri): Map<String, ByteArray> {
        val files = mutableMapOf<String, ByteArray>()
        val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)
        val textTypes = setOf("md", "txt", "csv", "json", "yaml", "yml")
        val buffer = ByteArray(8192)
        var visited = 0
        var size = 0
        fun visit(id: String, prefix: String, depth: Int) {
            require(depth <= 12)
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
            requireNotNull(contentResolver.query(children, columns, null, null, null)).use { cursor ->
                while (cursor.moveToNext()) {
                    require(++visited <= 4096)
                    val child = cursor.getString(0)
                    val name = cursor.getString(1)
                    require(name.isNotEmpty() && name != ".." && '/' !in name && '\\' !in name)
                    if (name.startsWith('.')) continue
                    val path = prefix + name
                    require(path.length <= 512)
                    if (cursor.getString(2) == Document.MIME_TYPE_DIR) {
                        if (name != "assets") visit(child, "$path/", depth + 1)
                        continue
                    }
                    val script = "/scripts/" in "/$path"
                    val reference = "/references/" in "/$path"
                    val wanted = when {
                        script -> !reference && name.endsWith(".py")
                        reference -> name != "SKILL.md" && name.substringAfterLast('.', "").lowercase() in textTypes
                        else -> name == "SKILL.md"
                    }
                    if (!wanted) continue
                    require(files.size < 128 && path !in files)
                    val uri = DocumentsContract.buildDocumentUriUsingTree(tree, child)
                    requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                        val out = ByteArrayOutputStream()
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            size += n
                            require(n > 0 && out.size() + n <= 128 * 1024 && size <= 2 * 1024 * 1024)
                            out.write(buffer, 0, n)
                        }
                        files[path] = out.toByteArray()
                    }
                }
            }
        }
        visit(DocumentsContract.getTreeDocumentId(tree), "", 0)
        return files
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }
}
