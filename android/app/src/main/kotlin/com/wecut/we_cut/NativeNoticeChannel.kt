package com.wecut.we_cut

import android.content.res.AssetManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.security.MessageDigest

/** Read-only view of the already packaged, audited native notice assets.
 *  There is deliberately no API for reading a caller-supplied file path.
 */
class NativeNoticeChannel(private val assets: AssetManager, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.wecut/native_notices")
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "read") {
                result.notImplemented()
            } else if (call.arguments != null) {
                result.error("INVALID_ARGUMENTS", "Native notice reader takes no arguments.", null)
            } else {
                Thread {
                    try {
                        val evidence = readNotices()
                        main.post { result.success(evidence) }
                    } catch (_: Exception) {
                        // Do not expose filesystem paths or falsely report a verified bundle.
                        main.post { result.error("NOTICES_UNVERIFIED", "Packaged native notices could not be verified.", null) }
                    }
                }.start()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
    }

    private fun sha256(raw: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(raw).joinToString("") { "%02x".format(it.toInt() and 0xff) }

    private fun readAsset(path: String, limit: Int): ByteArray =
        assets.open(path).use { stream ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val n = stream.read(buffer)
                if (n < 0) break
                require(n <= limit - out.size()) { "Notice exceeds declared size" }
                out.write(buffer, 0, n)
            }
            out.toByteArray()
        }

    private fun readNotices(): Map<String, Any>? {
        val root = "wecut_ffmpeg_notices"
        val contents = assets.list(root) ?: emptyArray()
        // Existing stable AAR does not contain this manifest; report absence.
        if (contents.isEmpty()) return null
        require(contents.contains("manifest.json")) { "Missing native notice manifest" }
        val manifest = JSONObject(readAsset("$root/manifest.json", 256 * 1024).toString(Charsets.UTF_8))
        val coordinate = manifest.getString("coordinate")
        val aarSha = manifest.getString("aar_sha256")
        require(coordinate.matches(Regex("com\\.antonkarpenko:ffmpeg-kit-[a-z0-9-]+:[a-zA-Z0-9._-]+")))
        require(aarSha.matches(Regex("[0-9a-f]{64}")))
        require(manifest.getBoolean("notice_present") && manifest.getBoolean("openh264_named"))
        val entries = manifest.getJSONArray("entries")
        require(entries.length() in 1..512)
        val seen = mutableSetOf<String>()
        val output = mutableListOf<Map<String, Any>>()
        var remaining = 8 * 1024 * 1024
        for (i in 0 until entries.length()) {
            val row = entries.getJSONObject(i)
            val path = row.getString("path")
            require(path.length in 1..512 && !path.contains('\\') &&
                path.split('/').all { it.isNotEmpty() && it != "." && it != ".." } && seen.add(path))
            val size = row.getInt("bytes")
            val sha = row.getString("sha256")
            require(size in 0..remaining && sha.matches(Regex("[0-9a-f]{64}")))
            val raw = readAsset("$root/$path", size)
            require(raw.size == size && sha256(raw) == sha)
            remaining -= size
            output.add(mapOf("path" to path, "bytes" to size, "sha256" to sha, "text" to raw.toString(Charsets.UTF_8)))
        }
        return mapOf("coordinate" to coordinate, "aar_sha256" to aarSha, "entries" to output)
    }
}
