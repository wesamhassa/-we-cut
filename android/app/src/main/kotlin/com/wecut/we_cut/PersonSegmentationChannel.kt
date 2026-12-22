package com.wecut.we_cut

import android.content.Context
import android.app.ActivityManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.framework.image.ByteBufferExtractor
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.imagesegmenter.ImageSegmenter
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.DataInputStream
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.floor
import kotlin.math.roundToInt

/** On-device video segmentation; no media leaves the private cache. */
class PersonSegmentationChannel(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val channel = MethodChannel(messenger, "com.wecut/person_segmentation")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var active: Job? = null
    private var closed = false
    private data class Job(val id: String, val cancelled: AtomicBoolean = AtomicBoolean(false))

    companion object {
        const val MODEL = "wecut_selfie_segmenter.tflite"
        const val MAX_FRAMES = 270
    }

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "available" -> result.success(runCatching {
                        app.assets.openFd(MODEL).use { it.length > 0L }
                    }.getOrDefault(false))
                    "deviceStatus" -> {
                        val power = app.getSystemService(Context.POWER_SERVICE) as PowerManager
                        val activity = app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                        val memory = ActivityManager.MemoryInfo().also { activity.getMemoryInfo(it) }
                        result.success(mapOf("availableBytes" to StatFs(app.cacheDir.absolutePath).availableBytes,
                            "availableMemoryBytes" to memory.availMem, "memoryPressure" to memory.lowMemory,
                            "cpuCount" to Runtime.getRuntime().availableProcessors(),
                            "thermalSevere" to (Build.VERSION.SDK_INT >= 29 && power.currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE),
                            "powerSave" to power.isPowerSaveMode, "lowRam" to activity.isLowRamDevice,
                            "thermalCritical" to (Build.VERSION.SDK_INT >= 29 && power.currentThermalStatus >= PowerManager.THERMAL_STATUS_CRITICAL)))
                    }
                    "cancel" -> {
                        if (active?.id == call.argument<String>("id")) active?.cancelled?.set(true)
                        result.success(null)
                    }
                    "segment" -> {
                        if (closed || active != null) {
                            result.error("BUSY", "Another segmentation is active", null)
                            return@setMethodCallHandler
                        }
                        val id = call.argument<String>("id") ?: error("Missing job ID")
                        val input = privateFile(call.argument<String>("input") ?: error("Missing input"))
                        val output = privateFile(call.argument<String>("output") ?: error("Missing output"))
                        val width = call.argument<Int>("width") ?: error("Missing width")
                        val height = call.argument<Int>("height") ?: error("Missing height")
                        val fps = call.argument<Int>("fps") ?: error("Missing sampling rate")
                        require(fps in listOf(10,15,30))
                        val threshold = call.argument<Double>("threshold") ?: error("Missing threshold")
                        val feather = call.argument<Double>("feather") ?: error("Missing feather")
                        require(id.length in 1..80 && input != output && input.isFile && !output.exists())
                        require(width in 32..256 && height in 32..256 && width % 2 == 0 && height % 2 == 0)
                        require(threshold.isFinite() && threshold in 0.25..0.75 && feather.isFinite() && feather in 0.02..0.25)
                        val frameBytes = width * height * 3
                        val length = input.length()
                        require(length % frameBytes == 0L && length / frameBytes in 1L..MAX_FRAMES.toLong())
                        val frames = (length / frameBytes).toInt()
                        val job = Job(id)
                        active = job
                        worker.execute {
                            try {
                                segment(job, input, output, width, height, frames, fps, threshold.toFloat(), feather.toFloat())
                                main.post {
                                    active = null
                                    if (job.cancelled.get()) {
                                        output.delete()
                                        result.error("CANCELLED", "Segmentation cancelled", null)
                                    } else result.success(frames)
                                }
                            } catch (error: Throwable) {
                                output.delete()
                                main.post {
                                    active = null
                                    result.error(if (job.cancelled.get()) "CANCELLED" else "SEGMENT_FAILED",
                                        error.localizedMessage ?: error.javaClass.simpleName, null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("BAD_SEGMENT_REQUEST", error.localizedMessage, null)
            }
        }
    }

    private fun privateFile(path: String): File {
        val file = File(path).canonicalFile
        require(file.path.startsWith(app.cacheDir.canonicalPath + File.separator))
        return file
    }

    private fun segment(job: Job, input: File, output: File, width: Int, height: Int,
                        frames: Int, fps: Int, threshold: Float, feather: Float) {
        val options = ImageSegmenter.ImageSegmenterOptions.builder()
            .setBaseOptions(BaseOptions.builder().setModelAssetPath(MODEL).setDelegate(Delegate.CPU).build())
            .setRunningMode(RunningMode.VIDEO)
            .setOutputCategoryMask(false).setOutputConfidenceMasks(true).build()
        val segmenter = ImageSegmenter.createFromOptions(app, options)
        val rgb = ByteArray(width * height * 3)
        val argb = IntArray(width * height)
        val maskBytes = ByteArray(width * height)
        val previous = FloatArray(width * height)
        val power = app.getSystemService(Context.POWER_SERVICE) as PowerManager
        try {
            DataInputStream(input.inputStream().buffered()).use { source ->
                output.outputStream().buffered().use { sink ->
                    for (frame in 0 until frames) {
                        check(!job.cancelled.get()) { "Segmentation cancelled" }
                        if (frame % fps == 0 && Build.VERSION.SDK_INT >= 29) {
                            check(power.currentThermalStatus < PowerManager.THERMAL_STATUS_CRITICAL) { "Device temperature is critical; let the device cool down" }
                        }
                        source.readFully(rgb)
                        for (pixel in argb.indices) {
                            val i = pixel * 3
                            argb[pixel] = 0xff000000.toInt() or ((rgb[i].toInt() and 255) shl 16) or
                                ((rgb[i+1].toInt() and 255) shl 8) or (rgb[i+2].toInt() and 255)
                        }
                        val bitmap = Bitmap.createBitmap(argb, width, height, Bitmap.Config.ARGB_8888)
                        try {
                            val image = BitmapImageBuilder(bitmap).build()
                            try {
                                val result = segmenter.segmentForVideo(image, frame * 1000L / fps)
                                val masks = result.confidenceMasks().orElseThrow { IllegalStateException("No confidence mask") }
                                try {
                                    // The pinned selfie model supplies one foreground confidence mask.
                                    require(masks.size == 1) { "Unexpected selfie model output" }
                                    val mask = masks[0]
                                    val mw = mask.width
                                    val mh = mask.height
                                    val values = ByteBufferExtractor.extract(mask).asFloatBuffer()
                                    require(mw > 0 && mh > 0 && mw <= 1024 && mh <= 1024 && values.capacity() == mw * mh)
                                    for (y in 0 until height) {
                                        val sy = ((y + .5f) * mh / height - .5f).coerceIn(0f, (mh-1).toFloat())
                                        val y0 = floor(sy).toInt()
                                        val y1 = (y0+1).coerceAtMost(mh-1)
                                        val fy = sy-y0
                                        for (x in 0 until width) {
                                            val sx = ((x+.5f)*mw/width-.5f).coerceIn(0f,(mw-1).toFloat())
                                            val x0 = floor(sx).toInt()
                                            val x1 = (x0+1).coerceAtMost(mw-1)
                                            val fx = sx-x0
                                            val top = values.get(y0*mw+x0)*(1-fx)+values.get(y0*mw+x1)*fx
                                            val bottom = values.get(y1*mw+x0)*(1-fx)+values.get(y1*mw+x1)*fx
                                            val confidence = top*(1-fy)+bottom*fy
                                            require(confidence.isFinite()) { "Invalid segmentation confidence" }
                                            val i = y*width+x
                                            val p = confidence.coerceIn(0f,1f)
                                            // Mild temporal smoothing only near ambiguous edges; avoid trailing silhouettes.
                                            val smooth = if (frame > 0 && kotlin.math.abs(p-previous[i]) < .2f) .8f*p+.2f*previous[i] else p
                                            previous[i] = smooth
                                            val t = ((smooth-threshold+feather)/(2*feather)).coerceIn(0f,1f)
                                            maskBytes[i] = (255*t*t*(3-2*t)).roundToInt().toByte()
                                        }
                                    }
                                } finally { masks.forEach { it.close() } }
                            } finally { image.close() }
                        } finally { if (!bitmap.isRecycled) bitmap.recycle() }
                        sink.write(maskBytes)
                        if (frame % 5 == 0 || frame == frames-1) main.post {
                            if (!closed && !job.cancelled.get()) channel.invokeMethod("progress",
                                mapOf("id" to job.id, "fraction" to (frame+1).toDouble()/frames))
                        }
                    }
                }
            }
            check(!job.cancelled.get()) { "Segmentation cancelled" }
            check(output.length() == frames.toLong()*width*height) { "Incomplete mask file" }
        } finally { segmenter.close() }
    }

    fun close() {
        closed = true
        active?.cancelled?.set(true)
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }
}
