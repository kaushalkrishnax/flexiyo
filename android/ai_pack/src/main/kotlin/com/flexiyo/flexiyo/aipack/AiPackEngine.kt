package com.flexiyo.flexiyo.aipack

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import java.io.File
import java.io.FileOutputStream
import java.nio.FloatBuffer
import kotlin.math.max
import kotlin.math.roundToInt

class AiPackEngine {
    companion object {
        private const val ENCODER_ASSET = "edge_sam_3x_encoder.onnx"
        private const val DECODER_ASSET = "edge_sam_3x_decoder.onnx"
        private const val MAX_WORK_EDGE = 1024
        private const val MODEL_INPUT_SIZE = 1024
        private const val PLANE_SIZE = MODEL_INPUT_SIZE * MODEL_INPUT_SIZE

        private const val MEAN_R = 123.675f
        private const val MEAN_G = 116.28f
        private const val MEAN_B = 103.53f
        private const val STD_R = 58.395f
        private const val STD_G = 57.12f
        private const val STD_B = 57.375f
    }

    private var env: OrtEnvironment? = null
    private var encoder: OrtSession? = null
    private var decoder: OrtSession? = null
    private var cachedEmbeddings: Map<String, Any>? = null
    private var lastOrigW = 0
    private var lastOrigH = 0
    private var lastScaledW = 0
    private var lastScaledH = 0
    private var lastScale = 1.0

    private fun ensureEnv(): OrtEnvironment {
        return env ?: OrtEnvironment.getEnvironment().also { env = it }
    }

    private fun ensureSessionOptions(): OrtSession.SessionOptions {
        return OrtSession.SessionOptions().apply {
            setIntraOpNumThreads(2)
            setInterOpNumThreads(1)
            setCPUArenaAllocator(false)
        }
    }

    private fun copyAssetIfNeeded(context: Context, assetName: String): String {
        val dir = File(context.noBackupFilesDir, "ai_pack")
        if (!dir.exists()) dir.mkdirs()
        val outFile = File(dir, assetName)
        if (!outFile.exists() || outFile.length() == 0L) {
            context.assets.open(assetName).use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            }
        }
        return outFile.absolutePath
    }

    private fun ensureEncoder(context: Context): OrtSession {
        encoder?.let { return it }
        val ort = ensureEnv()
        val modelPath = copyAssetIfNeeded(context, ENCODER_ASSET)
        val session = ort.createSession(modelPath, ensureSessionOptions())
        encoder = session
        return session
    }

    private fun ensureDecoder(context: Context): OrtSession {
        decoder?.let { return it }
        val ort = ensureEnv()
        val modelPath = copyAssetIfNeeded(context, DECODER_ASSET)
        val session = ort.createSession(modelPath, ensureSessionOptions())
        decoder = session
        return session
    }

    fun encodeImage(context: Context, rawBytes: ByteArray): Map<String, Any> {
        val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size)
            ?: throw IllegalArgumentException("Could not decode image")

        val working = if (max(decoded.width, decoded.height) > MAX_WORK_EDGE) {
            val ratio = MAX_WORK_EDGE.toFloat() / max(decoded.width, decoded.height).toFloat()
            val nw = (decoded.width * ratio).roundToInt().coerceAtLeast(1)
            val nh = (decoded.height * ratio).roundToInt().coerceAtLeast(1)
            Bitmap.createScaledBitmap(decoded, nw, nh, true)
        } else {
            decoded
        }

        val origW = working.width
        val origH = working.height
        val srcPixels = IntArray(origW * origH)
        working.getPixels(srcPixels, 0, origW, 0, 0, origW, origH)
        val srcRgba = ByteArray(origW * origH * 4)
        var p = 0
        for (argb in srcPixels) {
            srcRgba[p] = ((argb ushr 16) and 0xFF).toByte()
            srcRgba[p + 1] = ((argb ushr 8) and 0xFF).toByte()
            srcRgba[p + 2] = (argb and 0xFF).toByte()
            srcRgba[p + 3] = ((argb ushr 24) and 0xFF).toByte()
            p += 4
        }

        val scale = MODEL_INPUT_SIZE.toDouble() / max(origW, origH).toDouble()
        val scaledW = (origW * scale).roundToInt().coerceAtLeast(1)
        val scaledH = (origH * scale).roundToInt().coerceAtLeast(1)
        val resized = Bitmap.createScaledBitmap(working, scaledW, scaledH, true)
        val resizedPixels = IntArray(scaledW * scaledH)
        resized.getPixels(resizedPixels, 0, scaledW, 0, 0, scaledW, scaledH)

        val nchw = FloatArray(3 * PLANE_SIZE)
        val padR = (0f - MEAN_R) / STD_R
        val padG = (0f - MEAN_G) / STD_G
        val padB = (0f - MEAN_B) / STD_B
        for (i in 0 until PLANE_SIZE) {
            nchw[i] = padR
            nchw[PLANE_SIZE + i] = padG
            nchw[2 * PLANE_SIZE + i] = padB
        }

        for (y in 0 until scaledH) {
            val rowOffset = y * MODEL_INPUT_SIZE
            val srcRow = y * scaledW
            for (x in 0 until scaledW) {
                val argb = resizedPixels[srcRow + x]
                val idx = rowOffset + x
                val r = ((argb ushr 16) and 0xFF).toFloat()
                val g = ((argb ushr 8) and 0xFF).toFloat()
                val b = (argb and 0xFF).toFloat()
                nchw[idx] = (r - MEAN_R) / STD_R
                nchw[PLANE_SIZE + idx] = (g - MEAN_G) / STD_G
                nchw[2 * PLANE_SIZE + idx] = (b - MEAN_B) / STD_B
            }
        }

        if (resized !== working) resized.recycle()
        if (working !== decoded) working.recycle()
        decoded.recycle()

        val ort = ensureEnv()
        val session = ensureEncoder(context)
        val inputName = session.inputNames.first()
        val tensor = OnnxTensor.createTensor(
            ort,
            FloatBuffer.wrap(nchw),
            longArrayOf(1, 3, MODEL_INPUT_SIZE.toLong(), MODEL_INPUT_SIZE.toLong()),
        )
        tensor.use { inputTensor ->
            val result = session.run(mapOf(inputName to inputTensor))
            result.use { res ->
                val saved = mutableMapOf<String, Any>()
                for (entry in res) {
                    val value = entry.value.value
                    if (value != null) {
                        saved[entry.key] = value
                    }
                }
                cachedEmbeddings = saved
            }
        }

        lastOrigW = origW
        lastOrigH = origH
        lastScaledW = scaledW
        lastScaledH = scaledH
        lastScale = scale

        return mapOf(
            "srcRgba" to srcRgba,
            "origW" to origW,
            "origH" to origH,
            "scaledW" to scaledW,
            "scaledH" to scaledH,
            "scale" to scale,
        )
    }

    fun decodePrompts(
        context: Context,
        coords: FloatArray,
        labels: FloatArray,
        numPoints: Int,
        previousLowResLogits: FloatArray?,
    ): Map<String, Any> {
        val embeddings = cachedEmbeddings
            ?: throw IllegalStateException("No encoded image embeddings available")
        val ort = ensureEnv()
        val session = ensureDecoder(context)
        val hasPrevMask = previousLowResLogits != null && previousLowResLogits.size == 256 * 256

        val primaryEmbedKey = embeddings.keys.firstOrNull {
            it.lowercase().contains("embed")
        } ?: embeddings.keys.first()

        val ownedTensors = mutableListOf<OnnxTensor>()
        val feeds = mutableMapOf<String, OnnxTensor>()

        try {
            for (name in session.inputNames) {
                val existing = embeddings[name] ?: if (name.lowercase().contains("embed")) {
                    embeddings[primaryEmbedKey]
                } else null

                if (existing != null) {
                    val t = OnnxTensor.createTensor(ort, existing)
                    feeds[name] = t
                    ownedTensors.add(t)
                } else when (name) {
                    "point_coords" -> {
                        val t = OnnxTensor.createTensor(
                            ort,
                            FloatBuffer.wrap(coords),
                            longArrayOf(1, numPoints.toLong(), 2),
                        )
                        feeds[name] = t
                        ownedTensors.add(t)
                    }
                    "point_labels" -> {
                        val t = OnnxTensor.createTensor(
                            ort,
                            FloatBuffer.wrap(labels),
                            longArrayOf(1, numPoints.toLong()),
                        )
                        feeds[name] = t
                        ownedTensors.add(t)
                    }
                    "mask_input" -> {
                        val arr = if (hasPrevMask) previousLowResLogits!! else FloatArray(256 * 256)
                        val t = OnnxTensor.createTensor(
                            ort,
                            FloatBuffer.wrap(arr),
                            longArrayOf(1, 1, 256, 256),
                        )
                        feeds[name] = t
                        ownedTensors.add(t)
                    }
                    "has_mask_input" -> {
                        val t = OnnxTensor.createTensor(
                            ort,
                            FloatBuffer.wrap(floatArrayOf(if (hasPrevMask) 1f else 0f)),
                            longArrayOf(1),
                        )
                        feeds[name] = t
                        ownedTensors.add(t)
                    }
                    "orig_im_size" -> {
                        val t = OnnxTensor.createTensor(
                            ort,
                            FloatBuffer.wrap(floatArrayOf(1024f, 1024f)),
                            longArrayOf(2),
                        )
                        feeds[name] = t
                        ownedTensors.add(t)
                    }
                }
            }

            session.run(feeds).use { outputs ->
                val maskKey = session.outputNames.firstOrNull {
                    it.lowercase().contains("low_res_masks")
                } ?: session.outputNames.firstOrNull {
                    it.lowercase().contains("mask")
                } ?: session.outputNames.first()

                val maskTensor = outputs.get(maskKey).get() as OnnxTensor
                val shape = maskTensor.info.shape
                val numMasks = if (shape.size == 4) shape[1].toInt() else 1
                val maskH = shape[shape.size - 2].toInt()
                val maskW = shape[shape.size - 1].toInt()
                val stride = maskH * maskW

                val flatMasks = FloatArray(numMasks * stride)
                maskTensor.floatBuffer.get(flatMasks)

                var bestIdx = 0
                val iouKey = session.outputNames.firstOrNull {
                    it.lowercase().contains("iou") || it.lowercase().contains("score")
                }
                if (iouKey != null && numMasks > 1) {
                    val iouTensor = outputs.get(iouKey).get() as OnnxTensor
                    val iouBuf = FloatArray(numMasks)
                    iouTensor.floatBuffer.get(iouBuf)
                    val topScore = iouBuf.maxOrNull() ?: 0f

                    var bestArea = -1
                    var fallbackIdx = 0
                    var fallbackScore = Float.NEGATIVE_INFINITY
                    for (i in 0 until numMasks) {
                        if (iouBuf[i] > fallbackScore) {
                            fallbackScore = iouBuf[i]
                            fallbackIdx = i
                        }
                        if (iouBuf[i] < topScore - 0.08f) continue
                        var area = 0
                        val base = i * stride
                        for (k in 0 until stride) {
                            if (flatMasks[base + k] > 0f) area++
                        }
                        if (area > stride * 0.75f) continue
                        if (area > bestArea) {
                            bestArea = area
                            bestIdx = i
                        }
                    }
                    if (bestArea < 0) bestIdx = fallbackIdx
                }

                val offset = bestIdx * stride
                val logits = flatMasks.copyOfRange(offset, offset + stride)
                return mapOf(
                    "logits" to logits,
                    "maskW" to maskW,
                    "maskH" to maskH,
                )
            }
        } finally {
            for (t in ownedTensors) {
                try {
                    t.close()
                } catch (_: Throwable) {}
            }
        }
    }

    fun dispose() {
        cachedEmbeddings = null
        try {
            encoder?.close()
        } catch (_: Throwable) {}
        try {
            decoder?.close()
        } catch (_: Throwable) {}
        encoder = null
        decoder = null
    }
}
