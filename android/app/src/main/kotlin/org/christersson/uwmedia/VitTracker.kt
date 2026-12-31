package org.christersson.uwmedia

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.nio.FloatBuffer
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * OpenCV's VitTrack tracker on ONNX Runtime (roadmap v0.4.0 L6, spec
 * §10.267): the model from OpenCV's model zoo (Apache 2.0), the steps
 * around it those of OpenCV's `tracker_vit.cpp`, line for line, as
 * `spike/android-follow/vittrack_ort.py` has them and checked against
 * OpenCV's own tracker on the owner's clips. Frames are RGB, upright,
 * [width] by [height]; boxes are whole pixels of that frame.
 */
class VitTracker(model: ByteArray) : AutoCloseable {
    private val env = OrtEnvironment.getEnvironment()
    private val session: OrtSession = env.createSession(
        model,
        OrtSession.SessionOptions().apply {
            setIntraOpNumThreads(2)
            setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
        },
    )
    private var template: OnnxTensor? = null

    /** The box followed: x, y, width, height in pixels. */
    var box = IntArray(4)
        private set

    /** The last frame's score (OpenCV's getTrackingScore). */
    var score = 1f
        private set

    fun init(rgb: ByteArray, width: Int, height: Int, start: IntArray) {
        template?.close()
        val (crop, size) = crop(rgb, width, height, start, 2)
        template = tensor(blob(crop, size, TEMPLATE), TEMPLATE)
        box = start.copyOf()
        score = 1f
    }

    /**
     * Follows the box into the next frame; false when the score is under
     * OpenCV's 0.2 (the box is then kept where it was, as OpenCV keeps it).
     */
    fun update(rgb: ByteArray, width: Int, height: Int): Boolean {
        val (crop, size) = crop(rgb, width, height, box, 4)
        tensor(blob(crop, size, SEARCH), SEARCH).use { search ->
            session.run(mapOf("template" to template!!, "search" to search)).use { out ->
                val conf = (out[0] as OnnxTensor).floatBuffer
                val sizes = (out[1] as OnnxTensor).floatBuffer
                val offsets = (out[2] as OnnxTensor).floatBuffer
                var best = 0
                var bestValue = -Float.MAX_VALUE
                for (i in 0 until MAP * MAP) {
                    val v = conf.get(i) * HANN[i]
                    if (v > bestValue) {
                        bestValue = v
                        best = i
                    }
                }
                score = bestValue
                if (score < LOST) return false
                val x = best % MAP
                val y = best / MAP
                val cx = (x + offsets.get(best)) / MAP
                val cy = (y + offsets.get(MAP * MAP + best)) / MAP
                val w = sizes.get(best)
                val h = sizes.get(MAP * MAP + best)
                val x0 = box[0] + (box[2] - size) / 2
                val y0 = box[1] + (box[3] - size) / 2
                box = clip(
                    intArrayOf(
                        floor((cx - w / 2) * size + x0).toInt(),
                        floor((cy - h / 2) * size + y0).toInt(),
                        floor(w * size).toInt(),
                        floor(h * size).toInt(),
                    ),
                    width,
                    height,
                )
                return true
            }
        }
    }

    override fun close() {
        template?.close()
        session.close()
    }

    private fun tensor(data: FloatArray, side: Int): OnnxTensor =
        OnnxTensor.createTensor(
            env,
            FloatBuffer.wrap(data),
            longArrayOf(1, 3, side.toLong(), side.toLong()),
        )

    companion object {
        const val TEMPLATE = 128
        const val SEARCH = 256
        private const val MAP = 16
        const val LOST = 0.2f

        // The planes as OpenCV makes them from its blue-first frames, each
        // less the mean over the spread (of 255). OpenCV swaps nothing, so
        // its first mean (0.485, ImageNet's red) goes to blue: kept, as the
        // tracker was made and checked so.
        private val MEAN = floatArrayOf(0.485f * 255, 0.456f * 255, 0.406f * 255)
        private val STD = floatArrayOf(0.229f * 255, 0.224f * 255, 0.225f * 255)

        // The 16 x 16 Hann window over the score map (centred).
        private val HANN = FloatArray(MAP * MAP).also { window ->
            val one = FloatArray(MAP) { i ->
                0.5f * (1f - cos((2 * Math.PI / (MAP + 1)).toFloat() * (i + 1)))
            }
            for (y in 0 until MAP) for (x in 0 until MAP) window[y * MAP + x] = one[y] * one[x]
        }

        /**
         * The square cut-out around [box], sqrt(w * h) * [factor] on a
         * side, RGB, black outside the picture; OpenCV leaves the last
         * column and row black where the cut-out runs past them.
         */
        fun crop(
            rgb: ByteArray,
            width: Int,
            height: Int,
            box: IntArray,
            factor: Int,
        ): Pair<ByteArray, Int> {
            val (x, y, w, h) = box
            val size = ceil(sqrt((w * h).toDouble()) * factor).toInt()
            val x1 = x + (w - size) / 2
            val y1 = y + (h - size) / 2
            val out = ByteArray(size * size * 3)
            val sx0 = max(0, x1)
            val sy0 = max(0, y1)
            val sx1 = if (x1 + size > width - 1) min(x1 + size, width - 1) else x1 + size
            val sy1 = if (y1 + size > height - 1) min(y1 + size, height - 1) else y1 + size
            if (sx1 > sx0) {
                for (sy in sy0 until sy1) {
                    System.arraycopy(
                        rgb, (sy * width + sx0) * 3,
                        out, ((sy - y1) * size + (sx0 - x1)) * 3,
                        (sx1 - sx0) * 3,
                    )
                }
            }
            return out to size
        }

        /**
         * [image] ([size] square, RGB) resized to [side] by bilinear with
         * OpenCV's pixel centres, as the network's planes: blue, green,
         * red, each less its mean over its spread.
         */
        fun blob(image: ByteArray, size: Int, side: Int): FloatArray {
            val out = FloatArray(3 * side * side)
            val scale = size.toFloat() / side
            val i0 = IntArray(side)
            val i1 = IntArray(side)
            val f = FloatArray(side)
            for (o in 0 until side) {
                val s = min(max((o + 0.5f) * scale - 0.5f, 0f), (size - 1).toFloat())
                i0[o] = s.toInt()
                i1[o] = min(i0[o] + 1, size - 1)
                f[o] = s - i0[o]
            }
            val plane = side * side
            for (oy in 0 until side) {
                val r0 = i0[oy] * size
                val r1 = i1[oy] * size
                val fy = f[oy]
                for (ox in 0 until side) {
                    val c0 = i0[ox]
                    val c1 = i1[ox]
                    val fx = f[ox]
                    val at = oy * side + ox
                    for (c in 0 until 3) {
                        // Plane c is blue, green, red: RGB's 2, 1, 0.
                        val k = 2 - c
                        val a = (image[(r0 + c0) * 3 + k].toInt() and 0xff).toFloat()
                        val b = (image[(r0 + c1) * 3 + k].toInt() and 0xff).toFloat()
                        val d = (image[(r1 + c0) * 3 + k].toInt() and 0xff).toFloat()
                        val e = (image[(r1 + c1) * 3 + k].toInt() and 0xff).toFloat()
                        val top = a + (b - a) * fx
                        val bottom = d + (e - d) * fx
                        out[c * plane + at] = (top + (bottom - top) * fy - MEAN[c]) / STD[c]
                    }
                }
            }
            return out
        }

        /** The box kept inside the picture, at least [margin] pixels. */
        fun clip(box: IntArray, width: Int, height: Int, margin: Int = 10): IntArray {
            val (x, y, w, h) = box
            val mx = min(margin, width)
            val my = min(margin, height)
            val x1 = min(max(0, x), width - mx)
            val y1 = min(max(0, y), height - my)
            val x2 = min(max(mx, x + w), width)
            val y2 = min(max(my, y + h), height)
            return intArrayOf(x1, y1, max(mx, x2 - x1), max(my, y2 - y1))
        }
    }
}
