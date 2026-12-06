package com.wecut.we_cut

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.IOException

class MainActivity : FlutterActivity() {
    private var sharedIntent: Intent? = null
    private var shareChannel: MethodChannel? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        sharedIntent = intent
        shareChannel?.invokeMethod("available", null)
    }

    private fun receiveShared(result: MethodChannel.Result) {
        val incoming = sharedIntent ?: intent
        if (incoming.action != Intent.ACTION_SEND) {
            result.success(null)
            return
        }
        sharedIntent = null
        setIntent(Intent(Intent.ACTION_MAIN))
        if (incoming.type == "text/plain") {
            val text = incoming.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
            val link = android.util.Patterns.WEB_URL.matcher(text)
            while (link.find()) {
                val candidate = link.group()
                if (candidate.startsWith("https://", ignoreCase = true)) {
                    result.success(mapOf("url" to candidate))
                    return
                }
            }
            result.error("INVALID_LINK", "No HTTPS link found in shared text", null)
            return
        }
        @Suppress("DEPRECATION")
        val uri = incoming.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        if (uri == null) { result.success(null); return }
        val mime = incoming.type ?: contentResolver.getType(uri) ?: ""
        Thread {
            try {
                val video = mime.startsWith("video/")
                val audio = mime.startsWith("audio/")
                if (!video && !audio) throw IOException("Unsupported media")
                val ext = android.webkit.MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) ?: if (video) "mp4" else "mp3"
                val file = File.createTempFile("shared_", ".$ext", cacheDir)
                try {
                    val stream = contentResolver.openInputStream(uri) ?: throw IOException("Cannot read shared file")
                    stream.use { input -> file.outputStream().use { input.copyTo(it) } }
                    if (file.length() == 0L) throw IOException("Empty shared file")
                } catch (e: Exception) { file.delete(); throw e }
                runOnUiThread { result.success(mapOf("path" to file.path, "video" to video)) }
            } catch (e: Exception) {
                runOnUiThread { result.error("IMPORT_FAILED", e.localizedMessage, null) }
            }
        }.start()
    }

    private val channelName = "com.wecut/export_destination"
    private val folderRequest = 4101
    private val cloudRequest = 4102
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.wecut/share")
        shareChannel?.setMethodCallHandler { call, result ->
            if (call.method == "receive") receiveShared(result) else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "chooseFolder" -> chooseFolder(result)
                        "createCloudFile" -> chooseCloudFile(call.argument<String>("fileName") ?: "export", call.argument<String>("mimeType") ?: "application/octet-stream", result)
                        "writeToFolder" -> writeToFolder(call.argument<String>("treeUri")!!, call.argument<String>("sourcePath")!!, call.argument<String>("fileName")!!, call.argument<String>("mimeType") ?: "application/octet-stream", result)
                        "writeToUri" -> writeToUri(call.argument<String>("uri")!!, call.argument<String>("sourcePath")!!, result)
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("EXPORT_FAILED", error.localizedMessage ?: "تعذر حفظ الملف.", null)
                }
            }
    }

    private fun chooseFolder(result: MethodChannel.Result) {
        if (pendingResult != null) return result.error("PICKER_BUSY", "منتقي الملفات مفتوح بالفعل.", null)
        pendingResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        startActivityForResult(intent, folderRequest)
    }

    private fun chooseCloudFile(name: String, mime: String, result: MethodChannel.Result) {
        if (pendingResult != null) return result.error("PICKER_BUSY", "منتقي الملفات مفتوح بالفعل.", null)
        pendingResult = result
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(Intent.EXTRA_TITLE, name)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        startActivityForResult(intent, cloudRequest)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != folderRequest && requestCode != cloudRequest) return
        val callback = pendingResult ?: return
        pendingResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            callback.success(null)
            return
        }
        val uri = data.data!!
        try {
            val flags = data.flags and (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            if (requestCode == folderRequest) {
                contentResolver.takePersistableUriPermission(uri, flags)
                val name = DocumentsContract.getTreeDocumentId(uri).substringAfterLast(':').ifBlank { "المجلد المحدد" }
                callback.success(mapOf("uri" to uri.toString(), "name" to name))
            } else {
                // The created file is written immediately; providers are not
                // required to grant a persistable URI permission here.
                callback.success(uri.toString())
            }
        } catch (error: Exception) {
            callback.error("EXPORT_PERMISSION", error.localizedMessage ?: "تعذر الوصول إلى الوجهة.", null)
        }
    }

    private fun writeToFolder(tree: String, source: String, name: String, mime: String, result: MethodChannel.Result) {
        Thread {
            try {
                val treeUri = Uri.parse(tree)
                val treeId = DocumentsContract.getTreeDocumentId(treeUri)
                val parent = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeId)
                val outputUri = DocumentsContract.createDocument(contentResolver, parent, mime, name)
                    ?: throw IOException("تعذر إنشاء الملف في المجلد المحدد.")
                copyFileToUri(source, outputUri)
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                runOnUiThread { result.error("EXPORT_FAILED", error.localizedMessage ?: "تعذر حفظ الملف.", null) }
            }
        }.start()
    }

    private fun writeToUri(uriText: String, source: String, result: MethodChannel.Result) {
        Thread {
            try {
                copyFileToUri(source, Uri.parse(uriText))
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                runOnUiThread { result.error("EXPORT_FAILED", error.localizedMessage ?: "تعذر حفظ الملف.", null) }
            }
        }.start()
    }

    private fun copyFileToUri(source: String, uri: Uri) {
        val output = contentResolver.openOutputStream(uri, "w") ?: throw IOException("تعذر فتح وجهة الحفظ. تحقق من الاتصال أو المساحة المتاحة.")
        output.use { outputStream ->
            FileInputStream(File(source)).use { inputStream -> inputStream.copyTo(outputStream) }
        }
    }
}

