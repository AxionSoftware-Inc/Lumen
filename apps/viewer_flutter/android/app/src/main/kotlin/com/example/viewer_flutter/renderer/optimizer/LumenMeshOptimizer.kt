package com.example.viewer_flutter.renderer.optimizer

import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Kotlin JNI bridge to native C++ ARM64 edge/normal/UV-preserving QEM mesh decimator
 * (`liblumen_meshopt.so`). Safe no-op on pure JVM unit tests where native `.so` is absent.
 */
internal object LumenMeshOptimizer {
  data class DecimatedMesh(
    val positions: FloatArray,
    val normals: FloatArray,
    val uvs: FloatArray?,
    val colors: FloatArray?,
    val indices: IntArray,
    val vertexCount: Int,
    val indexCount: Int,
  )

  private val loaded: Boolean = runCatching {
    System.loadLibrary("lumen_meshopt")
    true
  }.onFailure { err ->
    Log.w("LumenSample", "lumen_meshopt native library unavailable; skipping native QEM decimation", err)
  }.getOrDefault(false)

  val isAvailable: Boolean get() = loaded

  @JvmStatic
  private external fun nativeDecimatePrimitive(
    pos: FloatArray,
    norm: FloatArray,
    uv: FloatArray?,
    color: ByteArray?,
    indices: IntArray,
    vertexCount: Int,
    indexCount: Int,
    targetRatio: Float,
    maxErrorMeters: Float,
    minIslandMeters: Float,
  ): ByteArray?

  @JvmStatic
  private external fun nativeOptimizeVertexCache(
    indices: IntArray,
    vertexCount: Int,
    indexCount: Int,
  ): IntArray?

  fun optimizeVertexCache(
    indices: IntArray,
    vertexCount: Int,
    indexCount: Int,
  ): IntArray? {
    if (!loaded || vertexCount <= 0 || indexCount < 36) return null
    return runCatching {
      nativeOptimizeVertexCache(indices, vertexCount, indexCount)
    }.getOrNull()
  }

  fun decimateIfBeneficial(
    positions: FloatArray,
    normals: FloatArray,
    uvs: FloatArray?,
    colors: FloatArray?,
    indices: IntArray,
    vertexCount: Int,
    indexCount: Int,
    targetRatio: Float,
    maxErrorMeters: Float,
    minIslandMeters: Float = 0f,
    minIndices: Int = if (targetRatio < 0.5f) 360 else 2400,
  ): DecimatedMesh? {
    if (!loaded || vertexCount <= 0 || indexCount < minIndices) return null
    val colorBytes = if (colors != null) {
      ByteArray(vertexCount * 4).also { out ->
        for (i in 0 until vertexCount * 4) {
          out[i] = (colors[i].coerceIn(0f, 1f) * 255f + 0.5f).toInt().coerceIn(0, 255).toByte()
        }
      }
    } else null

    val packed = runCatching {
      nativeDecimatePrimitive(
        pos = positions,
        norm = normals,
        uv = uvs,
        color = colorBytes,
        indices = indices,
        vertexCount = vertexCount,
        indexCount = indexCount,
        targetRatio = targetRatio,
        maxErrorMeters = maxErrorMeters,
        minIslandMeters = minIslandMeters,
      )
    }.getOrNull() ?: return null

    if (packed.size < 12) return null
    val bb = ByteBuffer.wrap(packed).order(ByteOrder.LITTLE_ENDIAN)
    val outV = bb.getInt()
    val outI = bb.getInt()
    val flags = bb.getInt()
    if (outV <= 0 || outI < 3) return null

    val hasUv = (flags and 1) != 0
    val hasCol = (flags and 2) != 0
    val expectedSize = 12 + outV * (12 + 12 + (if (hasUv) 8 else 0) + (if (hasCol) 4 else 0)) + outI * 4
    if (packed.size < expectedSize) return null

    val outPos = FloatArray(outV * 3)
    bb.asFloatBuffer().get(outPos)
    bb.position(bb.position() + outV * 12)

    val outNorm = FloatArray(outV * 3)
    bb.asFloatBuffer().get(outNorm)
    bb.position(bb.position() + outV * 12)

    val outUv = if (hasUv) {
      FloatArray(outV * 2).also { arr ->
        bb.asFloatBuffer().get(arr)
        bb.position(bb.position() + outV * 8)
      }
    } else null

    val outCol = if (hasCol) {
      FloatArray(outV * 4).also { arr ->
        for (i in 0 until outV * 4) {
          arr[i] = (bb.get().toInt() and 0xFF) / 255.0f
        }
      }
    } else null

    val outIdx = IntArray(outI)
    bb.asIntBuffer().get(outIdx)

    return DecimatedMesh(
      positions = outPos,
      normals = outNorm,
      uvs = outUv,
      colors = outCol,
      indices = outIdx,
      vertexCount = outV,
      indexCount = outI,
    )
  }
}
