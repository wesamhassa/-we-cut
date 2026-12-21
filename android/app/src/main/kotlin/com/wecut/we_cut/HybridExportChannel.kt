package com.wecut.we_cut

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.transformer.Effects
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.abs
import kotlin.math.max

/**
 * Conservative hardware fast path for whole, optionally downscaled SDR MP4 exports.
 * Each request owns its output and exactly one Transformer. Unsupported
 * devices, media, or changed output properties go back to the original engine.
 */
@androidx.annotation.OptIn(UnstableApi::class)
class HybridExportChannel(private val context: Context, messenger: BinaryMessenger) {
    private val handler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "com.wecut/hybrid_export")
    private var active: Job? = null

    private data class Metadata(val width: Int, val height: Int, val durationMs: Long,
                                val audio: Boolean, val videoMime: String,
                                val audioMime: String?, val fps: Int?)
    private data class Job(val id: String, val input: File, val output: File,
                           val durationMs: Long, val audio: Boolean,
                           val videoKbps: Int, val audioKbps: Int, val maxEdge: Int, val watermark: File?,
                           val reply: MethodChannel.Result,
                           var transformer: Transformer? = null, var startedMs: Long = 0L)

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> start(call, result)
                    "progress" -> {
                        val job = active
                        val transformer = job?.transformer
                        val holder = ProgressHolder()
                        result.success(if (job?.id == call.argument<String>("id") && transformer != null &&
                            transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) holder.progress else null)
                    }
                    "cancel" -> {
                        val job = active
                        if (job != null && job.id == call.argument<String>("id")) {
                            runCatching { job.transformer?.cancel() }
                            finish(job, "cancelled")
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) { result.success(mapOf("status" to "fallback")) }
        }
    }

    private fun workspace(): File = File(context.applicationInfo.dataDir, "app_flutter/WE_CUT").canonicalFile

    private fun inputFile(raw: String): File {
        val f = File(raw).canonicalFile
        val cache = context.cacheDir.canonicalFile
        require(f.isFile && f.length() > 0 && (f.path.startsWith(workspace().path + File.separator) ||
            f.path.startsWith(cache.path + File.separator)))
        return f
    }

    private fun outputFile(raw: String): File {
        val f = File(raw).canonicalFile
        val exports = File(workspace(), "exports").canonicalFile
        require(f.parentFile == exports && f.name.matches(Regex("WE_CUT_[0-9]+\\.mp4")) && !f.exists())
        return f
    }

    private fun readMetadata(file: File): Metadata {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.path)
            var video: MediaFormat? = null
            var audio: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/")) { require(video == null); video = format }
                if (mime.startsWith("audio/")) { require(audio == null); audio = format }
            }
            val v = requireNotNull(video)
            val w = v.getInteger(MediaFormat.KEY_WIDTH)
            val h = v.getInteger(MediaFormat.KEY_HEIGHT)
            require(w > 0 && h > 0 && w % 2 == 0 && h % 2 == 0)
            require(!v.containsKey(MediaFormat.KEY_ROTATION) || v.getInteger(MediaFormat.KEY_ROTATION) == 0)
            // Refuse HDR rather than silently tone-map it in an acceleration path.
            if (v.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) {
                val transfer = v.getInteger(MediaFormat.KEY_COLOR_TRANSFER)
                require(transfer != MediaFormat.COLOR_TRANSFER_ST2084 && transfer != MediaFormat.COLOR_TRANSFER_HLG)
            }
            val duration = v.getLong(MediaFormat.KEY_DURATION) / 1000L
            require(duration > 0)
            return Metadata(w, h, duration, audio != null, requireNotNull(v.getString(MediaFormat.KEY_MIME)),
                audio?.getString(MediaFormat.KEY_MIME), if (v.containsKey(MediaFormat.KEY_FRAME_RATE)) v.getInteger(MediaFormat.KEY_FRAME_RATE) else null)
        } finally { extractor.release() }
    }

    private fun hardwareSuitable(meta: Metadata, bitrate: Int): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false // require reliable hardware classification
        return MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { codec ->
            codec.isEncoder && codec.isHardwareAccelerated &&
                codec.supportedTypes.any { it.equals(MimeTypes.VIDEO_H264, ignoreCase = true) } &&
                runCatching {
                    val caps = codec.getCapabilitiesForType(MimeTypes.VIDEO_H264).videoCapabilities
                    caps.isSizeSupported(meta.width, meta.height) && caps.bitrateRange.contains(bitrate) &&
                        (meta.fps == null || meta.fps <= 0 || caps.areSizeAndRateSupported(meta.width, meta.height, meta.fps.toDouble()))
                }.getOrDefault(false)
        }
    }

    private fun actualHardware(name: String?): Boolean {
        if (Build.VERSION.SDK_INT < 29 || name == null) return false
        return MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { it.name == name && it.isEncoder && it.isHardwareAccelerated }
    }

    // Bound the long edge without upscaling, with even encoder dimensions.
    private fun targetSize(meta: Metadata, edge: Int): Metadata {
        if (edge == 0 || max(meta.width, meta.height) <= edge) return meta
        fun even(value: Int): Int = value / 2 * 2
        val width = even((meta.width.toLong() * edge / max(meta.width, meta.height)).toInt())
        val height = even((meta.height.toLong() * edge / max(meta.width, meta.height)).toInt())
        require(width >= 2 && height >= 2)
        return meta.copy(width = width, height = height)
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        if (active != null || Build.VERSION.SDK_INT < 29) {
            result.success(mapOf("status" to "fallback")); return
        }
        val id = requireNotNull(call.argument<String>("id"))
        require(id.matches(Regex("[a-zA-Z0-9_-]{1,64}")))
        val input = inputFile(requireNotNull(call.argument<String>("input")))
        val output = outputFile(requireNotNull(call.argument<String>("output")))
        val videoKbps = requireNotNull(call.argument<Int>("videoKbps"))
        val audioKbps = requireNotNull(call.argument<Int>("audioKbps"))
        val duration = requireNotNull(call.argument<Number>("durationMs")).toLong()
        val audio = requireNotNull(call.argument<Boolean>("hasAudio"))
        val edge = requireNotNull(call.argument<Int>("maxEdge"))
        val watermark = call.argument<String>("watermark")?.let { inputFile(it) }
        if (watermark != null) require(watermark.name == "wecut.png" && watermark.length() <= 512 * 1024)
        require(edge in listOf(0,854,1280,1920,3840))
        require(input != output && videoKbps in 150..30000 && audioKbps in listOf(96,128,192,256,320) && duration >= 1000)
        val job = Job(id, input, output, duration, audio, videoKbps, audioKbps, edge, watermark, result)
        active = job
        Thread {
            val inspected = runCatching {
                val meta = readMetadata(input)
                require(meta.videoMime == MimeTypes.VIDEO_H264 && meta.audio == audio &&
                    abs(meta.durationMs - duration) <= max(350L, duration / 100) &&
                    hardwareSuitable(targetSize(meta, edge), videoKbps * 1000))
                meta
            }.getOrNull()
            handler.post {
                if (active !== job) return@post
                if (inspected == null) finish(job, "fallback") else begin(job, inspected)
            }
        }.start()
    }

    private fun begin(job: Job, meta: Metadata) {
        if (active !== job) return
        try {
            // No format fallback: unexpected settings are retried in FFmpeg.
            val factory = DefaultEncoderFactory.Builder(context)
                .setEnableFallback(false)
                .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(job.videoKbps * 1000).build())
                .setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(job.audioKbps * 1000).build())
                .build()
            val target = targetSize(meta, job.maxEdge)
            val itemBuilder = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(job.input)))
            val effects = mutableListOf<Effect>()
            if (target.width != meta.width || target.height != meta.height) {
                effects.add(Presentation.createForWidthAndHeight(target.width, target.height, Presentation.LAYOUT_SCALE_TO_FIT))
            }
            // Same rendered PNG and proportional placement as the software path.
            job.watermark?.let { logo ->
                val original = requireNotNull(BitmapFactory.decodeFile(logo.path))
                require(original.width == 384 && original.height == 120)
                val width = max(2, (minOf(target.width * 0.18, target.height * 0.5).toInt() / 2) * 2)
                val height = max(2, (width * 120 / 384 / 2) * 2)
                val scaled = Bitmap.createScaledBitmap(original, width, height, true)
                if (scaled !== original) original.recycle()
                val settings = StaticOverlaySettings.Builder()
                    .setBackgroundFrameAnchor(0.93f, -0.93f)
                    .setOverlayFrameAnchor(1f, -1f).build()
                effects.add(OverlayEffect(listOf(BitmapOverlay.createStaticBitmapOverlay(scaled, settings))))
            }
            if (effects.isNotEmpty()) itemBuilder.setEffects(Effects(emptyList(), effects))
            val item = itemBuilder.build()
            val transformer = Transformer.Builder(context)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(factory)
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        if (active !== job) return
                        job.transformer = null
                        Thread {
                            val accepted = runCatching {
                                val actual = readMetadata(job.output)
                                val elapsed = android.os.SystemClock.elapsedRealtime() - job.startedMs
                                require(actualHardware(exportResult.videoEncoderName))
                                require(actual.width == target.width && actual.height == target.height &&
                                    actual.videoMime == MimeTypes.VIDEO_H264 && actual.audio == job.audio)
                                require(!actual.audio || actual.audioMime == MimeTypes.AUDIO_AAC)
                                require(abs(actual.durationMs - meta.durationMs) <= max(350L, meta.durationMs / 100))
                                if (actual.fps != null && meta.fps != null) require(abs(actual.fps - meta.fps) <= 1)
                                // Reject excessive actual file size; do not promise a strict CBR size.
                                val budget = (job.videoKbps + if (job.audio) job.audioKbps else 0).toDouble() * job.durationMs / 8.0
                                require(job.output.length() > 0 && job.output.length() <= budget * 1.35 + 65536)
                                mapOf("status" to "success", "elapsedMs" to elapsed, "encoder" to exportResult.videoEncoderName, "watermark" to (job.watermark != null))
                            }.getOrNull()
                            handler.post {
                                if (active === job) {
                                    if (accepted == null) finish(job, "fallback")
                                    else finish(job, "success", accepted)
                                }
                            }
                        }.start()
                    }
                    override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                        finish(job, "fallback")
                    }
                }).build()
            job.transformer = transformer
            job.startedMs = android.os.SystemClock.elapsedRealtime()
            transformer.start(item, job.output.path)
        } catch (_: Exception) {
            runCatching { job.transformer?.cancel() }
            finish(job, "fallback")
        }
    }

    private fun finish(job: Job, status: String, response: Map<String, Any?> = mapOf("status" to status)) {
        if (active !== job) return
        active = null
        job.transformer = null
        if (status != "success") runCatching { job.output.delete() }
        job.reply.success(response)
    }

    fun close() {
        val job = active
        if (job != null) {
            runCatching { job.transformer?.cancel() }
            finish(job, "cancelled")
        }
        channel.setMethodCallHandler(null)
    }
}
