package org.christersson.uwmedia

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.opengl.GLES20
import android.opengl.GLUtils
import android.os.Handler
import android.os.Looper
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.ColorLut
import androidx.media3.effect.GlShaderProgram
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Crop
import androidx.media3.effect.MatrixTransformation
import androidx.media3.effect.Presentation
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.effect.TextureOverlay
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import com.google.common.collect.ImmutableList
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * The phone's media engine on Android (spec §2, §9; owner, 2026-11-13:
 * native engines): a video probed and its frames taken by the platform's
 * retriever, and encoded by Media3 Transformer with the app's colour LUTs
 * (each fading into the next up to its time) and its overlay pictures. One encode at a
 * time; the Dart side asks for its progress and may cancel it.
 */
@UnstableApi
class MediaEngine(private val context: Context) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var transformer: Transformer? = null

    // The encode going on: its answer and its file, for a cancel.
    private var pending: Pair<MethodChannel.Result, String>? = null
    private val progress = ProgressHolder()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> background(result) { probe(call.argument<String>("path")!!) }
            "frameAt" -> background(result) {
                frameAt(
                    call.argument<String>("path")!!,
                    call.argument<Double>("seconds") ?: 0.0,
                    call.argument<Int>("maxWidth")!!,
                    call.argument<Int>("maxHeight")!!,
                    call.argument<Boolean>("exact") ?: false,
                    call.argument<Boolean>("quick") ?: false,
                )
            }
            "playOpen" -> played(result) {
                playSession?.close()
                playSession = null
                val session = PlaySession(
                    call.argument<String>("path")!!,
                    call.argument<Double>("start") ?: 0.0,
                    call.argument<Double>("fps") ?: 30.0,
                    call.argument<Int>("width")!!,
                    call.argument<Int>("height")!!,
                )
                playSession = session
                playNumber += 1
                playNumber
            }
            "playNext" -> played(result) {
                // A reading opened after this one is not this one's.
                if (call.argument<Int>("session") == playNumber) playSession?.next() else null
            }
            "playClose" -> played(result) {
                if (call.argument<Int>("session") == playNumber) {
                    playSession?.close()
                    playSession = null
                }
                null
            }
            "track" -> {
                trackStopped = false
                trackFraction = 0.0
                tracking.execute {
                    try {
                        val box = call.argument<Map<String, Double>>("box")!!
                        val start = call.argument<Double>("start") ?: 0.0
                        val end = call.argument<Double>("end")
                        val region = doubleArrayOf(
                            box["x"]!!, box["y"]!!, box["width"]!!, box["height"]!!,
                        )
                        val path = call.argument<String>("path")!!
                        val value = if (call.argument<Boolean>("backward") == true) {
                            trackBackward(path, start, end ?: 0.0, region)
                        } else {
                            track(path, start, end, region)
                        }
                        main.post { result.success(value) }
                    } catch (e: Exception) {
                        main.post {
                            result.error("engine", e.message ?: "The subject could not be followed", null)
                        }
                    }
                }
            }
            "trackProgress" -> result.success(trackFraction)
            "trackStop" -> {
                trackStopped = true
                result.success(null)
            }
            "encode" -> encode(call, result)
            "join" -> join(call, result)
            "progress" -> result.success(currentProgress())
            "cancel" -> {
                // Transformer tells its listener nothing of a cancel.
                transformer?.cancel()
                transformer = null
                pending?.let { (answer, output) ->
                    File(output).delete()
                    answer.error("cancelled", "Stopped", null)
                }
                pending = null
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // A video read straight through for playing (spec §10.214): one
    // reading at a time, on a thread of its own so that a frame asked
    // for elsewhere does not wait for it.
    private val player = Executors.newSingleThreadExecutor()
    private var playSession: PlaySession? = null
    private var playNumber = 0

    private fun played(result: MethodChannel.Result, work: () -> Any?) {
        player.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error(e.javaClass.simpleName, e.message, null) }
            }
        }
    }

    // One decoder going through [path] from [start] seconds on, giving
    // [fps] frames a second of the video as RGB at [outWidth] by
    // [outHeight] (the picture upright): the frames between are decoded
    // and dropped, and a frame is made small as it is read, not after.
    // It throws for a clip it cannot read this way (HDR, no YUV picture):
    // the caller then asks for a frame at a time.
    private inner class PlaySession(
        path: String,
        start: Double,
        fps: Double,
        private val outWidth: Int,
        private val outHeight: Int,
    ) {
        private val extractor = MediaExtractor()
        private var decoder: MediaCodec? = null
        private val info = MediaCodec.BufferInfo()
        private val rotation: Int
        private val frameUs: Double
        private val stepUs: Double
        private var targetUs: Double
        private var inputDone = false
        private var ended = false

        init {
            try {
                extractor.setDataSource(path)
                var track = -1
                for (i in 0 until extractor.trackCount) {
                    if (extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
                            ?.startsWith("video/") == true
                    ) {
                        track = i
                        break
                    }
                }
                if (track < 0) throw IllegalStateException("No video in the file")
                val format = extractor.getTrackFormat(track)
                if (format.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) {
                    val transfer = format.getInteger(MediaFormat.KEY_COLOR_TRANSFER)
                    if (transfer == MediaFormat.COLOR_TRANSFER_ST2084 ||
                        transfer == MediaFormat.COLOR_TRANSFER_HLG
                    ) {
                        throw IllegalStateException("An HDR video is not read this way")
                    }
                }
                rotation = if (format.containsKey(MediaFormat.KEY_ROTATION)) {
                    format.getInteger(MediaFormat.KEY_ROTATION)
                } else {
                    0
                }
                val own = if (format.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                    format.getNumber(MediaFormat.KEY_FRAME_RATE)?.toDouble() ?: 0.0
                } else {
                    0.0
                }
                frameUs = if (own > 0) 1_000_000 / own else 1_000_000 / 30.0
                stepUs = 1_000_000 / maxOf(1.0, fps)
                targetUs = start * 1_000_000
                extractor.selectTrack(track)
                extractor.seekTo(
                    maxOf(0.0, targetUs - frameUs).toLong(),
                    MediaExtractor.SEEK_TO_PREVIOUS_SYNC,
                )
                format.setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible,
                )
                val made = MediaCodec.createDecoderByType(
                    format.getString(MediaFormat.KEY_MIME)!!,
                )
                decoder = made
                made.configure(format, null, null, 0)
                made.start()
            } catch (e: Exception) {
                close()
                throw e
            }
        }

        // The next frame, as a map of its time, size and RGB; `null` at
        // the video's end.
        fun next(): Map<String, Any>? {
            val codec = decoder ?: return null
            if (ended) return null
            // A guard against a decoder that never answers.
            val deadline = System.nanoTime() + 20_000_000_000L
            while (System.nanoTime() < deadline) {
                if (!inputDone) {
                    val input = codec.dequeueInputBuffer(5_000)
                    if (input >= 0) {
                        val size = extractor.readSampleData(codec.getInputBuffer(input)!!, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(
                                input, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(input, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val output = codec.dequeueOutputBuffer(info, 5_000)
                if (output < 0) continue
                val last = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (info.size > 0 && info.presentationTimeUs >= targetUs - frameUs / 2) {
                    val at = info.presentationTimeUs
                    val image = codec.getOutputImage(output)
                    val rgb = image?.let { rgbOf(it) }
                    image?.close()
                    codec.releaseOutputBuffer(output, false)
                    if (last) ended = true
                    if (rgb == null) {
                        throw IllegalStateException("The decoder gives no YUV picture")
                    }
                    // The next one a step on, from the frame shown where
                    // the reading fell behind.
                    targetUs = maxOf(targetUs, at.toDouble()) + stepUs
                    return mapOf(
                        "seconds" to at / 1_000_000.0,
                        "width" to outWidth,
                        "height" to outHeight,
                        "rgb" to rgb,
                    )
                }
                codec.releaseOutputBuffer(output, false)
                if (last) {
                    ended = true
                    return null
                }
            }
            return null
        }

        // [image] (YUV 4:2:0, 8 or 10 bits, video range) as RGB by the
        // BT.601 matrix at the size asked for, each pixel from the
        // source sample at its middle, turned upright; `null` for
        // another layout.
        private fun rgbOf(image: Image): ByteArray? {
            val wide = when (image.format) {
                ImageFormat.YUV_420_888 -> false
                ImageFormat.YCBCR_P010 -> true
                else -> return null
            }
            val crop = image.cropRect
            val width = crop.width()
            val height = crop.height()
            val (yPlane, uPlane, vPlane) = image.planes
            val yBuffer = yPlane.buffer
            val uBuffer = uPlane.buffer
            val vBuffer = vPlane.buffer
            val yRow = yPlane.rowStride
            val yStep = yPlane.pixelStride
            val uRow = uPlane.rowStride
            val uStep = uPlane.pixelStride
            val vRow = vPlane.rowStride
            val vStep = vPlane.pixelStride
            // P010 holds its 10 bits at the top of 16, little-endian:
            // the high byte is the 8-bit value.
            val high = if (wide) 1 else 0
            val turned = rotation == 90 || rotation == 270
            // The upright picture's size in source pixels.
            val upWidth = if (turned) height else width
            val upHeight = if (turned) width else height
            val rgb = ByteArray(outWidth * outHeight * 3)
            var at = 0
            for (oy in 0 until outHeight) {
                val uy = minOf(upHeight - 1, ((oy + 0.5) * upHeight / outHeight).toInt())
                for (ox in 0 until outWidth) {
                    val ux = minOf(upWidth - 1, ((ox + 0.5) * upWidth / outWidth).toInt())
                    // From the upright picture back to the decoder's.
                    val column: Int
                    val row: Int
                    when (rotation) {
                        90 -> {
                            column = uy
                            row = height - 1 - ux
                        }
                        180 -> {
                            column = width - 1 - ux
                            row = height - 1 - uy
                        }
                        270 -> {
                            column = width - 1 - uy
                            row = ux
                        }
                        else -> {
                            column = ux
                            row = uy
                        }
                    }
                    val sx = crop.left + column
                    val sy = crop.top + row
                    val luma = (yBuffer.get(sy * yRow + sx * yStep + high).toInt() and 0xff) - 16
                    val cb = (uBuffer.get((sy / 2) * uRow + (sx / 2) * uStep + high).toInt()
                        and 0xff) - 128
                    val cr = (vBuffer.get((sy / 2) * vRow + (sx / 2) * vStep + high).toInt()
                        and 0xff) - 128
                    // Whole numbers, 16 bits of fraction: this runs for
                    // every pixel of every frame played.
                    val y = 76309 * luma
                    val r = (y + 104597 * cr + 32768) shr 16
                    val g = (y - 25675 * cb - 53279 * cr + 32768) shr 16
                    val b = (y + 132201 * cb + 32768) shr 16
                    rgb[at] = (if (r < 0) 0 else if (r > 255) 255 else r).toByte()
                    rgb[at + 1] = (if (g < 0) 0 else if (g > 255) 255 else g).toByte()
                    rgb[at + 2] = (if (b < 0) 0 else if (b > 255) 255 else b).toByte()
                    at += 3
                }
            }
            return rgb
        }

        fun close() {
            try {
                decoder?.stop()
            } catch (_: Exception) {
            }
            try {
                decoder?.release()
            } catch (_: Exception) {
            }
            decoder = null
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    // Following a subject (spec §10.123, §10.137, §10.267): OpenCV's
    // VitTrack on ONNX Runtime (VitTracker.kt) over the frames of the
    // reader above, 960 on the longer side, every frame. One follow at a
    // time, on a thread of its own.
    private val tracking = Executors.newSingleThreadExecutor()

    @Volatile
    private var trackStopped = false

    @Volatile
    private var trackFraction = 0.0

    // The model, read once from the app's assets (0.7 MB).
    private val trackModel: ByteArray by lazy {
        context.assets.open("vittrack.onnx").use { it.readBytes() }
    }

    // The frame size the tracker reads: the upright picture, 960 on its
    // longer side (never larger than the video), even numbers.
    private fun trackSize(path: String): Triple<Int, Int, Double> {
        val probed = probe(path)
        val width = probed["width"] as Int
        val height = probed["height"] as Int
        if (width <= 0 || height <= 0) throw IllegalStateException("The video cannot be read")
        val scale = minOf(1.0, 960.0 / maxOf(width, height))
        fun even(v: Double) = maxOf(2, (Math.round(v / 2) * 2).toInt())
        return Triple(even(width * scale), even(height * scale), (probed["fps"] as Double?) ?: 30.0)
    }

    private fun pixels(region: DoubleArray, width: Int, height: Int) = intArrayOf(
        Math.round(region[0] * width).toInt(),
        Math.round(region[1] * height).toInt(),
        maxOf(1, Math.round(region[2] * width).toInt()),
        maxOf(1, Math.round(region[3] * height).toInt()),
    )

    private fun boxOf(seconds: Double, box: IntArray, width: Int, height: Int, score: Float) =
        mapOf(
            "seconds" to seconds,
            "x" to box[0].toDouble() / width,
            "y" to box[1].toDouble() / height,
            "width" to box[2].toDouble() / width,
            "height" to box[3].toDouble() / height,
            "confidence" to score.toDouble().coerceIn(0.0, 1.0),
        )

    // The subject in [region] (fractions of the upright picture, from its
    // top left) at [from] seconds, followed to [to] or the video's end: the
    // box at each frame with the tracker's score as its confidence. Under
    // a score of 0.2 the tracker keeps the box where it was; a whole
    // second of that is "lost" (a single dark or hidden frame is not).
    private fun track(path: String, from: Double, to: Double?, region: DoubleArray): Map<String, Any> {
        val (width, height, _) = trackSize(path)
        val duration = (probe(path)["durationMs"] as Long) / 1000.0
        val until = minOf(to ?: duration, duration)
        val boxes = mutableListOf<Map<String, Any>>()
        var lost: Double? = null
        var stopped = false
        val reader = PlaySession(path, from, 100_000.0, width, height)
        val began = System.nanoTime()
        var reading = 0L
        try {
            VitTracker(trackModel).use { tracker ->
                var low: Double? = null
                var first = true
                while (true) {
                    if (trackStopped) {
                        stopped = true
                        break
                    }
                    val asked = System.nanoTime()
                    val frame = reader.next() ?: break
                    reading += System.nanoTime() - asked
                    val seconds = frame["seconds"] as Double
                    if (to != null && seconds > to) break
                    val rgb = frame["rgb"] as ByteArray
                    if (first) {
                        tracker.init(rgb, width, height, pixels(region, width, height))
                        first = false
                    } else if (tracker.update(rgb, width, height)) {
                        low = null
                    } else {
                        if (low == null) low = seconds
                        if (seconds - low >= 1.0) {
                            lost = low
                            break
                        }
                    }
                    boxes.add(boxOf(seconds, tracker.box, width, height, tracker.score))
                    if (until > from) {
                        trackFraction = ((seconds - from) / (until - from)).coerceIn(0.0, 1.0)
                    }
                }
            }
        } finally {
            reader.close()
        }
        logTrack("forward", boxes.size, began, reading, width, height)
        val reply = mutableMapOf<String, Any>("boxes" to boxes, "stopped" to stopped)
        lost?.let { reply["lost"] = it }
        return reply
    }

    // The subject followed back from [from] seconds to [to] (spec
    // §10.137): the video read forward a piece at a time, each piece's
    // frames given to the tracker from its last to its first, the pieces
    // from the latest to the earliest. A piece holds at most 60 frames
    // (some 90 MB at 960 by 540). The boxes come in order of time.
    private fun trackBackward(path: String, from: Double, to: Double, region: DoubleArray): Map<String, Any> {
        val (width, height, fps) = trackSize(path)
        val piece = 60.0 / maxOf(1.0, fps)
        val earliest = maxOf(0.0, minOf(to, from))
        val boxes = mutableListOf<Map<String, Any>>()
        var lost: Double? = null
        var stopped = false
        // The earliest time a box was found for: the next piece ends before it.
        var before = from + 0.0005
        var pieceEnd = from
        val began = System.nanoTime()
        var reading = 0L
        VitTracker(trackModel).use { tracker ->
            var low: Double? = null
            var first = true
            outer@ while (pieceEnd > earliest || first) {
                val pieceStart = maxOf(earliest, pieceEnd - piece)
                val frames = mutableListOf<Pair<Double, ByteArray>>()
                val asked = System.nanoTime()
                val reader = PlaySession(path, pieceStart, 100_000.0, width, height)
                try {
                    while (true) {
                        if (trackStopped) {
                            stopped = true
                            break@outer
                        }
                        val frame = reader.next() ?: break
                        val seconds = frame["seconds"] as Double
                        if (seconds >= before) break
                        if (seconds >= earliest - 0.0005) {
                            frames.add(seconds to (frame["rgb"] as ByteArray))
                        }
                    }
                } finally {
                    reader.close()
                    reading += System.nanoTime() - asked
                }
                for ((seconds, rgb) in frames.asReversed()) {
                    if (trackStopped) {
                        stopped = true
                        break@outer
                    }
                    if (first) {
                        tracker.init(rgb, width, height, pixels(region, width, height))
                        first = false
                    } else if (tracker.update(rgb, width, height)) {
                        low = null
                    } else {
                        if (low == null) low = seconds
                        if (low - seconds >= 1.0) {
                            lost = low
                            break@outer
                        }
                    }
                    before = seconds
                    boxes.add(boxOf(seconds, tracker.box, width, height, tracker.score))
                    if (from > earliest) {
                        trackFraction = ((from - seconds) / (from - earliest)).coerceIn(0.0, 1.0)
                    }
                }
                if (frames.isEmpty() && pieceStart <= earliest) break
                if (first) break // nothing at or before the start
                pieceEnd = pieceStart
            }
        }
        logTrack("backward", boxes.size, began, reading, width, height)
        val reply = mutableMapOf<String, Any>("boxes" to boxes.asReversed(), "stopped" to stopped)
        lost?.let { reply["lost"] = it }
        return reply
    }

    // One line in the system log a follow: how long reading the frames
    // and the tracker took, a frame (roadmap v0.4.0 L6c's measures).
    private fun logTrack(way: String, frames: Int, began: Long, reading: Long, width: Int, height: Int) {
        val all = (System.nanoTime() - began) / 1e6
        val read = reading / 1e6
        val each = if (frames > 0) frames.toDouble() else 1.0
        android.util.Log.i(
            "UWMediaTrack",
            "%s %d frames at %dx%d in %.1f s: reading %.1f ms, tracking %.1f ms a frame".format(
                way, frames, width, height, all / 1000, read / each, (all - read) / each,
            ),
        )
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error(e.javaClass.simpleName, e.message, null) }
            }
        }
    }

    private fun probe(path: String): Map<String, Any?> {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            fun number(key: Int) = retriever.extractMetadata(key)?.toLongOrNull()
            var width = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toInt() ?: 0
            var height = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toInt() ?: 0
            val rotation = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toInt() ?: 0
            if (rotation == 90 || rotation == 270) {
                width = height.also { height = width }
            }
            val durationMs = number(MediaMetadataRetriever.METADATA_KEY_DURATION) ?: 0L
            val frames = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)
            var bitrate = number(MediaMetadataRetriever.METADATA_KEY_BITRATE)
            var fps: Double? = null
            var mime: String? = null
            var hdr = false
            val extractor = MediaExtractor()
            try {
                extractor.setDataSource(path)
                for (i in 0 until extractor.trackCount) {
                    val format = extractor.getTrackFormat(i)
                    val type = format.getString(MediaFormat.KEY_MIME) ?: continue
                    if (!type.startsWith("video/")) continue
                    mime = type
                    if (format.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                        fps = format.getNumber(MediaFormat.KEY_FRAME_RATE)?.toDouble()
                    }
                    if (format.containsKey(MediaFormat.KEY_BIT_RATE)) {
                        // The video stream's own rate first, as Python's probe.
                        bitrate = format.getInteger(MediaFormat.KEY_BIT_RATE).toLong()
                    }
                    if (format.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) {
                        val transfer = format.getInteger(MediaFormat.KEY_COLOR_TRANSFER)
                        hdr = transfer == MediaFormat.COLOR_TRANSFER_ST2084 ||
                            transfer == MediaFormat.COLOR_TRANSFER_HLG
                    }
                    break
                }
            } finally {
                extractor.release()
            }
            if (mime == null) throw IllegalArgumentException("No video in the file")
            return mapOf(
                "width" to width,
                "height" to height,
                "rotation" to rotation,
                "durationMs" to durationMs,
                "frames" to frames,
                "fps" to fps,
                "bitrate" to bitrate,
                "mime" to mime,
                "hdr" to hdr,
            )
        } finally {
            retriever.release()
        }
    }

    // A frame as RGBA bytes, upright, fitted inside the size asked for.
    // An SDR clip's frame is always the one at that time, its colours
    // those the Python app's OpenCV and the desktop's ffmpeg read: YUV
    // turned into RGB by the BT.601 matrix whatever the clip is tagged
    // with, made smaller by averaging (spec §10.30), as on the iPhone. An
    // HDR clip's frame comes from the retriever (turned to SDR by it):
    // [exact] takes the frame at that time (slow on a 4K clip), otherwise
    // the key frame nearest to it. [quick]: any clip's key frame nearest
    // to that time, from the retriever at the size asked for (a fraction
    // of the time; its colours are the system's own): for showing where
    // a dragged mark stands, never for a result.
    private fun frameAt(
        path: String,
        seconds: Double,
        maxWidth: Int,
        maxHeight: Int,
        exact: Boolean,
        quick: Boolean,
    ): Map<String, Any>? {
        if (quick) {
            return retrieverFrame(path, seconds, maxWidth, maxHeight, false)
        }
        // A decoder that will not give its picture as YUV leaves it to the
        // retriever too.
        val frame = try {
            yuvFrame(path, seconds)
        } catch (e: Exception) {
            null
        } ?: return retrieverFrame(path, seconds, maxWidth, maxHeight, exact)
        val (width, height, rgba) = frame
        val scale = minOf(maxWidth.toDouble() / width, maxHeight.toDouble() / height)
        if (scale < 1) {
            val outWidth = maxOf(1, Math.round(width * scale).toInt())
            val outHeight = maxOf(1, Math.round(height * scale).toInt())
            return mapOf(
                "width" to outWidth,
                "height" to outHeight,
                "rgba" to areaScaled(rgba, width, height, outWidth, outHeight),
            )
        }
        return mapOf("width" to width, "height" to height, "rgba" to rgba)
    }

    // The decoded frame shown at [seconds] (the first whose time is not
    // before it, half a frame allowed), read as BT.601 YUV and turned
    // upright, as (width, height, RGBA); `null` for an HDR clip, past the
    // end, or when the decoder gives no YUV picture.
    private fun yuvFrame(path: String, seconds: Double): Triple<Int, Int, ByteArray>? {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            var track = -1
            for (i in 0 until extractor.trackCount) {
                if (extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
                        ?.startsWith("video/") == true
                ) {
                    track = i
                    break
                }
            }
            if (track < 0) return null
            val format = extractor.getTrackFormat(track)
            if (format.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) {
                val transfer = format.getInteger(MediaFormat.KEY_COLOR_TRANSFER)
                if (transfer == MediaFormat.COLOR_TRANSFER_ST2084 ||
                    transfer == MediaFormat.COLOR_TRANSFER_HLG
                ) {
                    return null
                }
            }
            val rotation = if (format.containsKey(MediaFormat.KEY_ROTATION)) {
                format.getInteger(MediaFormat.KEY_ROTATION)
            } else {
                0
            }
            val fps = if (format.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                format.getNumber(MediaFormat.KEY_FRAME_RATE)?.toDouble() ?: 0.0
            } else {
                0.0
            }
            val frameUs = if (fps > 0) 1_000_000 / fps else 1_000_000 / 30.0
            val targetUs = seconds * 1_000_000
            extractor.selectTrack(track)
            extractor.seekTo(
                maxOf(0.0, targetUs - frameUs).toLong(),
                MediaExtractor.SEEK_TO_PREVIOUS_SYNC,
            )
            format.setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible,
            )
            val decoder = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = decoder
            decoder.configure(format, null, null, 0)
            decoder.start()
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            // A guard against a decoder that never answers.
            val deadline = System.nanoTime() + 20_000_000_000L
            while (System.nanoTime() < deadline) {
                if (!inputDone) {
                    val input = decoder.dequeueInputBuffer(10_000)
                    if (input >= 0) {
                        val size = extractor.readSampleData(decoder.getInputBuffer(input)!!, 0)
                        if (size < 0) {
                            decoder.queueInputBuffer(
                                input, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            inputDone = true
                        } else {
                            decoder.queueInputBuffer(input, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val output = decoder.dequeueOutputBuffer(info, 10_000)
                if (output < 0) continue
                val last = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (info.size > 0 && info.presentationTimeUs >= targetUs - frameUs / 2) {
                    val image = decoder.getOutputImage(output)
                    val frame = image?.let { rgbaOf(it, rotation) }
                    image?.close()
                    decoder.releaseOutputBuffer(output, false)
                    return frame
                }
                decoder.releaseOutputBuffer(output, false)
                if (last) return null
            }
            return null
        } finally {
            try {
                codec?.stop()
            } catch (_: Exception) {
            }
            codec?.release()
            extractor.release()
        }
    }

    // [image] (YUV 4:2:0, 8 or 10 bits, video range) as RGBA by the BT.601
    // matrix, each chroma sample used for its 2 x 2 pixels, turned by
    // [rotation] degrees clockwise; `null` for another layout.
    private fun rgbaOf(image: Image, rotation: Int): Triple<Int, Int, ByteArray>? {
        val wide = when (image.format) {
            ImageFormat.YUV_420_888 -> false
            ImageFormat.YCBCR_P010 -> true
            else -> return null
        }
        val crop = image.cropRect
        val width = crop.width()
        val height = crop.height()
        val (yPlane, uPlane, vPlane) = image.planes
        val yBuffer = yPlane.buffer
        val uBuffer = uPlane.buffer
        val vBuffer = vPlane.buffer
        val yRow = yPlane.rowStride
        val yStep = yPlane.pixelStride
        val uRow = uPlane.rowStride
        val uStep = uPlane.pixelStride
        val vRow = vPlane.rowStride
        val vStep = vPlane.pixelStride
        // A sample's value on the 8-bit scale (P010 holds 10 bits at the
        // top of 16, little-endian). Plain numbers all the way: this runs
        // for every pixel of a frame.
        fun sample(buffer: ByteBuffer, at: Int): Float {
            if (!wide) return (buffer.get(at).toInt() and 0xff).toFloat()
            val low = buffer.get(at).toInt() and 0xff
            val high = buffer.get(at + 1).toInt() and 0xff
            return ((high shl 8) or low).toFloat() / 256f
        }
        val turned = rotation == 90 || rotation == 270
        val outWidth = if (turned) height else width
        val outHeight = if (turned) width else height
        val rgba = ByteArray(outWidth * outHeight * 4)
        for (row in 0 until height) {
            val sy = crop.top + row
            val yLine = sy * yRow
            val uLine = (sy / 2) * uRow
            val vLine = (sy / 2) * vRow
            for (column in 0 until width) {
                val sx = crop.left + column
                val luma = (sample(yBuffer, yLine + sx * yStep) - 16f) * (255f / 219f)
                val cb = (sample(uBuffer, uLine + (sx / 2) * uStep) - 128f) * (255f / 224f)
                val cr = (sample(vBuffer, vLine + (sx / 2) * vStep) - 128f) * (255f / 224f)
                val at = when (rotation) {
                    90 -> column * outWidth + (height - 1 - row)
                    180 -> (height - 1 - row) * outWidth + (width - 1 - column)
                    270 -> (width - 1 - column) * outWidth + row
                    else -> row * outWidth + column
                } * 4
                rgba[at] = Math.round((luma + 1.402f * cr).coerceIn(0f, 255f)).toByte()
                rgba[at + 1] = Math.round(
                    (luma - 0.344136f * cb - 0.714136f * cr).coerceIn(0f, 255f),
                ).toByte()
                rgba[at + 2] = Math.round((luma + 1.772f * cb).coerceIn(0f, 255f)).toByte()
                rgba[at + 3] = 255.toByte()
            }
        }
        return Triple(outWidth, outHeight, rgba)
    }

    // [rgba] (width x height) made [outWidth] x [outHeight] by averaging
    // the source pixels each output pixel covers, parts of a pixel by the
    // part covered (ffmpeg's `flags=area`, OpenCV's INTER_AREA).
    private fun areaScaled(
        rgba: ByteArray,
        width: Int,
        height: Int,
        outWidth: Int,
        outHeight: Int,
    ): ByteArray {
        // The source pixels and their weights for each output column or row.
        fun spans(from: Int, to: Int): List<List<Pair<Int, Float>>> {
            val step = from.toDouble() / to
            return (0 until to).map { o ->
                val start = o * step
                val end = minOf(from.toDouble(), start + step)
                val parts = mutableListOf<Pair<Int, Float>>()
                var i = start.toInt()
                while (i < end) {
                    val covered = minOf(end, i + 1.0) - maxOf(start, i.toDouble())
                    if (covered > 0) parts.add(Pair(i, (covered / step).toFloat()))
                    i++
                }
                parts
            }
        }
        val columns = spans(width, outWidth)
        val rows = spans(height, outHeight)
        // Across first (every source row), then down.
        val across = FloatArray(height * outWidth * 3)
        for (y in 0 until height) {
            for ((o, parts) in columns.withIndex()) {
                var r = 0f
                var g = 0f
                var b = 0f
                for ((i, weight) in parts) {
                    val at = (y * width + i) * 4
                    r += (rgba[at].toInt() and 0xff) * weight
                    g += (rgba[at + 1].toInt() and 0xff) * weight
                    b += (rgba[at + 2].toInt() and 0xff) * weight
                }
                val to = (y * outWidth + o) * 3
                across[to] = r
                across[to + 1] = g
                across[to + 2] = b
            }
        }
        val out = ByteArray(outWidth * outHeight * 4)
        for ((o, parts) in rows.withIndex()) {
            for (x in 0 until outWidth) {
                var r = 0f
                var g = 0f
                var b = 0f
                for ((i, weight) in parts) {
                    val at = (i * outWidth + x) * 3
                    r += across[at] * weight
                    g += across[at + 1] * weight
                    b += across[at + 2] * weight
                }
                val to = (o * outWidth + x) * 4
                out[to] = Math.round(r.coerceIn(0f, 255f)).toByte()
                out[to + 1] = Math.round(g.coerceIn(0f, 255f)).toByte()
                out[to + 2] = Math.round(b.coerceIn(0f, 255f)).toByte()
                out[to + 3] = 255.toByte()
            }
        }
        return out
    }

    // A frame from the platform's retriever, scaled by it.
    private fun retrieverFrame(
        path: String,
        seconds: Double,
        maxWidth: Int,
        maxHeight: Int,
        exact: Boolean,
    ): Map<String, Any>? {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            val option = if (exact) {
                MediaMetadataRetriever.OPTION_CLOSEST
            } else {
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC
            }
            val us = (seconds * 1_000_000).toLong()
            // The upright size, fitted inside the box asked for (never made
            // bigger), so the frame keeps its shape.
            fun number(key: Int) = retriever.extractMetadata(key)?.toIntOrNull() ?: 0
            var width = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
            var height = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
            val rotation = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
            if (rotation == 90 || rotation == 270) {
                width = height.also { height = width }
            }
            if (width <= 0 || height <= 0) return null
            val scale = minOf(1.0, maxWidth.toDouble() / width, maxHeight.toDouble() / height)
            val frame = retriever.getScaledFrameAtTime(
                us,
                option,
                maxOf(1, (width * scale).toInt()),
                maxOf(1, (height * scale).toInt()),
            ) ?: return null
            val rgba = if (frame.config == Bitmap.Config.ARGB_8888) {
                frame
            } else {
                frame.copy(Bitmap.Config.ARGB_8888, false).also { frame.recycle() }
            }
            val buffer = ByteBuffer.allocate(rgba.byteCount)
            rgba.copyPixelsToBuffer(buffer)
            val answer = mapOf(
                "width" to rgba.width,
                "height" to rgba.height,
                "rgba" to buffer.array(),
            )
            rgba.recycle()
            return answer
        } finally {
            retriever.release()
        }
    }

    // The app's LUTs as Media3 wants them: N x N² pictures, blue changing
    // fastest along a row, then green, then red down the rows
    // (`SingleColorLut.transformCubeIntoBitmap`). The app's tables have
    // red changing fastest.
    private fun lutBitmap(lut: ByteArray, size: Int): Bitmap {
        val pixels = IntArray(size * size * size)
        for (r in 0 until size) {
            for (g in 0 until size) {
                for (b in 0 until size) {
                    val i = (r + g * size + b * size * size) * 3
                    pixels[b + size * (g + size * r)] = Color.rgb(
                        lut[i].toInt() and 0xFF,
                        lut[i + 1].toInt() and 0xFF,
                        lut[i + 2].toInt() and 0xFF,
                    )
                }
            }
        }
        return Bitmap.createBitmap(pixels, size, size * size, Bitmap.Config.ARGB_8888)
    }

    // The colour LUTs of a clip, each from its start time on (Python's
    // sendcmd list); Media3's own SingleColorLut has only one. Over the
    // last [fadeUs] before a LUT's time the one before turns into it (a
    // mix of the two, in 64 steps, as the iPhone's engine), so that the
    // colour moves from one to the other instead of jumping.
    // A crop window that moves (spec §10.122; owner, 2026-11-30, roadmap
    // D4): its top-left corner [xs], [ys] (pixels of the upright picture)
    // at [timesUs] from the video's (or the part's) start, in a straight
    // line between two, the first's before it and the last's after it, as
    // the Apple engine and ffmpeg move it. The size stays [width] x
    // [height]. As Media3's own Crop, a matrix in the effect's
    // coordinates (-1 to 1, y upwards), now one for each frame's time.
    private class MovingCrop(
        private val timesUs: LongArray,
        private val xs: FloatArray,
        private val ys: FloatArray,
        private val width: Float,
        private val height: Float,
        private val frameWidth: Float,
        private val frameHeight: Float,
    ) : MatrixTransformation {
        override fun configure(inputWidth: Int, inputHeight: Int): Size =
            Size(width.toInt(), height.toInt())

        override fun getMatrix(presentationTimeUs: Long): Matrix {
            val (x, y) = corner(presentationTimeUs)
            val left = 2f * x / frameWidth - 1f
            val right = 2f * (x + width) / frameWidth - 1f
            val bottom = 1f - 2f * (y + height) / frameHeight
            val top = 1f - 2f * y / frameHeight
            return Matrix().apply {
                postTranslate(-(left + right) / 2f, -(bottom + top) / 2f)
                postScale(2f / (right - left), 2f / (top - bottom))
            }
        }

        private fun corner(timeUs: Long): Pair<Float, Float> {
            val last = timesUs.size - 1
            if (timeUs <= timesUs[0]) return Pair(xs[0], ys[0])
            if (timeUs >= timesUs[last]) return Pair(xs[last], ys[last])
            var low = 0
            var high = last
            while (high - low > 1) {
                val middle = (low + high) / 2
                if (timesUs[middle] <= timeUs) low = middle else high = middle
            }
            val span = (timesUs[high] - timesUs[low]).toFloat()
            val k = if (span <= 0f) 1f else (timeUs - timesUs[low]) / span
            return Pair(xs[low] + (xs[high] - xs[low]) * k, ys[low] + (ys[high] - ys[low]) * k)
        }
    }

    private class TimedColorLut(
        private val startsUs: LongArray,
        private val bitmaps: List<Bitmap>,
        private val fadeUs: Long,
    ) : ColorLut {
        private var textures = IntArray(0)

        // The texture of a mix, and what it holds: the LUT it starts from
        // and how many 64ths of the next one.
        private var mixTexture = -1
        private var mixBitmap: Bitmap? = null
        private var mixIndex = -1
        private var mixSteps = 0
        private var fromPixels = IntArray(0)
        private var toPixels = IntArray(0)
        private var mixPixels = IntArray(0)
        private var pixelsOf = -1

        private fun indexAt(timeUs: Long): Int {
            var index = 0
            while (index + 1 < startsUs.size && startsUs[index + 1] <= timeUs) index++
            return index
        }

        // How many 64ths of the next LUT the frame at [timeUs] gets.
        private fun stepsAt(index: Int, timeUs: Long): Int {
            if (fadeUs <= 0 || index + 1 >= startsUs.size) return 0
            val end = startsUs[index + 1]
            val start = maxOf(end - fadeUs, startsUs[index])
            if (timeUs <= start || end <= start) return 0
            return ((timeUs - start) * MIX_STEPS / (end - start)).toInt()
        }

        // The mix as a texture; called on the GL thread, as the frames
        // are drawn.
        private fun mixed(index: Int, steps: Int): Int {
            if (index == mixIndex && steps == mixSteps) return mixTexture
            val width = bitmaps[0].width
            val height = bitmaps[0].height
            val count = width * height
            if (pixelsOf != index) {
                if (fromPixels.size != count) {
                    fromPixels = IntArray(count)
                    toPixels = IntArray(count)
                    mixPixels = IntArray(count)
                }
                bitmaps[index].getPixels(fromPixels, 0, width, 0, 0, width, height)
                bitmaps[index + 1].getPixels(toPixels, 0, width, 0, 0, width, height)
                pixelsOf = index
            }
            // Red with blue, and green, each mixed in one go: a colour
            // times 64 fits in the room between them.
            val keep = MIX_STEPS - steps
            for (i in 0 until count) {
                val a = fromPixels[i]
                val b = toPixels[i]
                val redBlue =
                    ((a and 0xFF00FF) * keep + (b and 0xFF00FF) * steps + 0x200020) ushr 6
                val green = ((a and 0xFF00) * keep + (b and 0xFF00) * steps + 0x2000) ushr 6
                mixPixels[i] = (0xFF shl 24) or (redBlue and 0xFF00FF) or (green and 0xFF00)
            }
            val bitmap = mixBitmap ?: Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                .also { mixBitmap = it }
            bitmap.setPixels(mixPixels, 0, width, 0, 0, width, height)
            // The texture the frame's drawing has bound is left as it was.
            val bound = IntArray(1)
            GLES20.glGetIntegerv(GLES20.GL_TEXTURE_BINDING_2D, bound, 0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, mixTexture)
            GLUtils.texSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, bitmap)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, bound[0])
            mixIndex = index
            mixSteps = steps
            return mixTexture
        }

        override fun getLutTextureId(presentationTimeUs: Long): Int {
            check(textures.isNotEmpty()) { "The LUTs are not textures yet" }
            val index = indexAt(presentationTimeUs)
            val steps = stepsAt(index, presentationTimeUs)
            return if (steps == 0 || mixTexture == -1) textures[index] else mixed(index, steps)
        }

        override fun getLength(presentationTimeUs: Long): Int = bitmaps[0].width

        override fun release() {
            textures.forEach { GlUtil.deleteTexture(it) }
            textures = IntArray(0)
            if (mixTexture != -1) GlUtil.deleteTexture(mixTexture)
            mixTexture = -1
            mixIndex = -1
            mixBitmap?.recycle()
            mixBitmap = null
        }

        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram {
            if (useHdr) {
                throw VideoFrameProcessingException("The colour LUT works on SDR frames only")
            }
            release()
            try {
                textures = IntArray(bitmaps.size) { GlUtil.createTexture(bitmaps[it]) }
                if (fadeUs > 0 && bitmaps.size > 1) {
                    // Written over by each mix.
                    mixTexture = GlUtil.createTexture(bitmaps[0])
                }
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException("Could not store the LUTs as textures", e)
            }
            return super.toGlShaderProgram(context, useHdr)
        }

        private companion object {
            const val MIX_STEPS = 64
        }
    }

    // One overlay layer: its pictures, each shown from its start time on,
    // with its top-left corner at (x, y) pixels of the frame.
    private class LayerOverlay(
        private val paths: List<String>,
        private val startsUs: LongArray,
        x: Int,
        y: Int,
        frameWidth: Int,
        frameHeight: Int,
    ) : BitmapOverlay() {
        private var shown = -1
        private var bitmap: Bitmap? = null
        private val settings = StaticOverlaySettings.Builder()
            // Anchors run from -1 to 1, y upwards: the picture's top-left
            // corner on the frame's point (x, y).
            .setOverlayFrameAnchor(-1f, 1f)
            .setBackgroundFrameAnchor(
                -1f + 2f * x / frameWidth,
                1f - 2f * y / frameHeight,
            )
            .build()

        override fun getBitmap(presentationTimeUs: Long): Bitmap {
            var index = 0
            while (index + 1 < startsUs.size && startsUs[index + 1] <= presentationTimeUs) index++
            if (index != shown || bitmap == null) {
                bitmap?.recycle()
                bitmap = BitmapFactory.decodeFile(paths[index])
                    ?: throw VideoFrameProcessingException("Could not read ${paths[index]}")
                shown = index
            }
            return bitmap!!
        }

        override fun getOverlaySettings(presentationTimeUs: Long) = settings

        override fun release() {
            super.release()
            bitmap?.recycle()
            bitmap = null
        }
    }

    /** The percent of the encode going on; null when there is none. */
    fun currentProgress(): Int? {
        val running = transformer ?: return null
        return if (running.getProgress(progress) == Transformer.PROGRESS_STATE_AVAILABLE) {
            progress.progress
        } else {
            null
        }
    }

    private fun encode(call: MethodCall, result: MethodChannel.Result) {
        if (transformer != null || pending != null) {
            result.error("busy", "Another video is being written", null)
            return
        }
        // Held from here, so that a second encode is refused at once.
        pending = result to call.argument<String>("output")!!
        worker.execute {
            val composition = try {
                composition(call)
            } catch (e: Exception) {
                main.post {
                    pending = null
                    result.error(e.javaClass.simpleName, e.message, null)
                }
                return@execute
            }
            main.post { start(call, result, composition) }
        }
    }

    // The parts of one video, each written by this engine in one size,
    // as one video, one after the other (spec §10.167): the pictures and
    // the sound copied as they are where the muxer takes them so, encoded
    // where it does not. With a cut only: a fade from one part into the
    // next is not built here.
    private fun join(call: MethodCall, result: MethodChannel.Result) {
        if (transformer != null || pending != null) {
            result.error("busy", "Another video is being written", null)
            return
        }
        val inputs = call.argument<List<String>>("inputs") ?: emptyList()
        val output = call.argument<String>("output")
        if (inputs.size < 2 || output == null) {
            result.error("engine", "No parts or no output", null)
            return
        }
        if ((call.argument<Number>("fade")?.toDouble() ?: 0.0) > 0.0) {
            result.error("engine", "This phone joins the parts of a video with a cut only", null)
            return
        }
        pending = result to output
        val composition = Composition.Builder(
            EditedMediaItemSequence.withAudioAndVideoFrom(
                inputs.map { EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(it)))).build() },
            ),
        )
            .setTransmuxVideo(true)
            .setTransmuxAudio(true)
            .build()
        val running = Transformer.Builder(context)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    transformer = null
                    pending = null
                    result.success(null)
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    transformer = null
                    pending = null
                    File(output).delete()
                    result.error(
                        "export",
                        "${exportException.errorCodeName}: ${exportException.message}",
                        null,
                    )
                }
            })
            .build()
        transformer = running
        try {
            running.start(composition, output)
        } catch (e: Exception) {
            transformer = null
            pending = null
            result.error(e.javaClass.simpleName, e.message, null)
        }
    }

    // The source with its effects: the LUT pictures (about a megabyte
    // each) made here, off the main thread.
    private fun composition(call: MethodCall): Composition {
        val input = call.argument<String>("input")!!
        val output = call.argument<String>("output")!!
        val frameWidth = call.argument<Int>("frameWidth") ?: 0
        val frameHeight = call.argument<Int>("frameHeight") ?: 0
        File(output).delete()
        val effects = mutableListOf<Effect>()
        // The frame the layers are placed on: the picture, or what the
        // crop leaves of it.
        var layerWidth = frameWidth
        var layerHeight = frameHeight
        val crop = call.argument<Map<String, Any>>("crop")
        if (crop != null && frameWidth > 0 && frameHeight > 0) {
            // A part of the upright picture (a portrait copy for sharing),
            // in the effect's own coordinates: -1 to 1, y upwards.
            val x = (crop["x"] as Number).toFloat()
            val y = (crop["y"] as Number).toFloat()
            val w = (crop["width"] as Number).toFloat()
            val h = (crop["height"] as Number).toFloat()
            val moves = call.argument<List<Map<String, Any>>>("cropMoves").orEmpty()
            effects.add(
                if (moves.isEmpty()) {
                    Crop(
                        2f * x / frameWidth - 1f,
                        2f * (x + w) / frameWidth - 1f,
                        1f - 2f * (y + h) / frameHeight,
                        1f - 2f * y / frameHeight,
                    )
                } else {
                    // A window that moves through the video (spec
                    // §10.122): its corner at each time, the size kept.
                    MovingCrop(
                        LongArray(moves.size) { ((moves[it]["seconds"] as Number).toDouble() * 1e6).toLong() },
                        FloatArray(moves.size) { (moves[it]["x"] as Number).toFloat() },
                        FloatArray(moves.size) { (moves[it]["y"] as Number).toFloat() },
                        w,
                        h,
                        frameWidth.toFloat(),
                        frameHeight.toFloat(),
                    )
                },
            )
            layerWidth = w.toInt()
            layerHeight = h.toInt()
        }
        val luts = call.argument<List<Map<String, Any>>>("luts").orEmpty()
        if (luts.isNotEmpty()) {
            val size = call.argument<Int>("lutSize")!!
            effects.add(
                TimedColorLut(
                    LongArray(luts.size) { ((luts[it]["seconds"] as Number).toDouble() * 1e6).toLong() },
                    luts.map { lutBitmap(it["lut"] as ByteArray, size) },
                    ((call.argument<Number>("lutFade")?.toDouble() ?: 0.0) * 1e6).toLong(),
                ),
            )
            // Sharpened after the colour, before the layers (spec §10.273).
            val sharpen = call.argument<Number>("sharpen")?.toFloat() ?: 0f
            if (sharpen > 0f) effects.add(UnsharpEffect(sharpen))
        }
        val layers = call.argument<List<Map<String, Any>>>("layers").orEmpty()
        if (layers.isNotEmpty()) {
            val overlays = layers.map { layer ->
                @Suppress("UNCHECKED_CAST")
                val pictures = layer["pictures"] as List<Map<String, Any>>
                LayerOverlay(
                    pictures.map { it["path"] as String },
                    LongArray(pictures.size) { ((pictures[it]["seconds"] as Number).toDouble() * 1e6).toLong() },
                    (layer["x"] as Number).toInt(),
                    (layer["y"] as Number).toInt(),
                    layerWidth,
                    layerHeight,
                ) as TextureOverlay
            }
            effects.add(OverlayEffect(ImmutableList.copyOf(overlays)))
        }
        val width = call.argument<Int>("width")
        val height = call.argument<Int>("height")
        if (width != null && height != null) {
            // Scaled to fit and padded, as ffmpeg's scale and pad; after
            // the layers, so that they lie on the picture.
            effects.add(
                Presentation.createForWidthAndHeight(width, height, Presentation.LAYOUT_SCALE_TO_FIT),
            )
        }
        // A part of the video only ("start" and "end", seconds); the LUTs'
        // and pictures' times count from its start. Not yet tried on a
        // phone.
        val start = call.argument<Double>("start")
        val end = call.argument<Double>("end")
        val media = MediaItem.Builder().setUri(Uri.fromFile(File(input)))
        if (start != null && end != null && end > start) {
            media.setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs((start * 1000).toLong())
                    .setEndPositionMs((end * 1000).toLong())
                    .build(),
            )
        }
        val item = EditedMediaItem.Builder(media.build())
            .setEffects(Effects(ImmutableList.of(), ImmutableList.copyOf(effects)))
            .build()
        return Composition.Builder(EditedMediaItemSequence.withAudioAndVideoFrom(listOf(item)))
            .apply {
                if (luts.isNotEmpty() || layers.isNotEmpty()) {
                    // The LUT and the overlays work on SDR frames: an HDR
                    // source is turned to SDR (an SDR one is left as it
                    // is), whatever the probe made of it.
                    setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
                }
            }
            .build()
    }

    private fun start(call: MethodCall, result: MethodChannel.Result, composition: Composition) {
        if (pending?.first !== result) {
            // Cancelled while the effects were made.
            return
        }
        val output = call.argument<String>("output")!!
        // HEVC, but H.264 for a copy made for sharing.
        val h264 = call.argument<String>("codec") == "h264"
        val builder = Transformer.Builder(context)
            .setVideoMimeType(if (h264) MimeTypes.VIDEO_H264 else MimeTypes.VIDEO_H265)
            // AAC sound: AAC is copied as it is, anything else (a camera's
            // PCM) encoded, since a phone's player plays no PCM in an MP4
            // and the video seemed to have no sound.
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
        call.argument<Number>("bitrate")?.let { bitrate ->
            builder.setEncoderFactory(
                DefaultEncoderFactory.Builder(context)
                    .setRequestedVideoEncoderSettings(
                        VideoEncoderSettings.Builder().setBitrate(bitrate.toInt()).build(),
                    )
                    .build(),
            )
        }
        val started = System.nanoTime()
        val running = builder
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    transformer = null
                    pending = null
                    result.success(
                        mapOf(
                            "ms" to (System.nanoTime() - started) / 1_000_000L,
                            "bytes" to File(output).length(),
                            "mime" to exportResult.videoMimeType,
                            "encoder" to exportResult.videoEncoderName,
                        ),
                    )
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    transformer = null
                    pending = null
                    File(output).delete()
                    result.error(
                        "export",
                        "${exportException.errorCodeName}: ${exportException.message}",
                        null,
                    )
                }
            })
            .build()
        transformer = running
        try {
            running.start(composition, output)
        } catch (e: Exception) {
            transformer = null
            pending = null
            result.error(e.javaClass.simpleName, e.message, null)
        }
    }
}
