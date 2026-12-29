package com.example.viewer_flutter.renderer.materials

import android.graphics.BitmapFactory
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Pure glTF material texture-thumbnail analyzer, UV-density sampler, and
 * CPU ray-triangle intersection helper for multi-material picking.
 */
internal object GlbMaterialAnalyzer {
  fun analyzeTextureThumbnail(
    bytes: ByteArray,
    onMean: (List<Float>, Boolean) -> Unit,
  ): VisualizationGlbMaterials.TextureClass {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val maxDim = max(bounds.outWidth, bounds.outHeight)
    if (maxDim <= 0) return VisualizationGlbMaterials.TextureClass.NONE
    val opts = BitmapFactory.Options().apply {
      inSampleSize = max(1, maxDim / 48)
    }
    val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
      ?: return VisualizationGlbMaterials.TextureClass.NONE
    try {
      val w = bmp.width
      val h = bmp.height
      if (w < 4 || h < 4) return VisualizationGlbMaterials.TextureClass.NONE
      val pixels = IntArray(w * h)
      bmp.getPixels(pixels, 0, w, 0, 0, w, h)
      val luma = FloatArray(w * h)
      var warmCount = 0
      var vividCount = 0
      var satSum = 0f
      // Linear diffuse reflectance, sampled from the already decoded classifier image.
      val linear = FloatArray(256) {
        val x = it / 255.0
        (if (x <= 0.04045) x / 12.92 else Math.pow((x + 0.055) / 1.055, 2.4)).toFloat()
      }
      val sum = FloatArray(3)
      for (i in pixels.indices) {
        val c = pixels[i]
        sum[0] += linear[(c shr 16) and 255]
        sum[1] += linear[(c shr 8) and 255]
        sum[2] += linear[c and 255]
        val r = ((c shr 16) and 0xFF) / 255f
        val g = ((c shr 8) and 0xFF) / 255f
        val b = (c and 0xFF) / 255f
        luma[i] = 0.2126f * r + 0.7152f * g + 0.0722f * b
        val mx = max(r, max(g, b))
        val mn = min(r, min(g, b))
        val sat = if (mx > 0.02f) (mx - mn) / mx else 0f
        satSum += sat
        if (r > g && g >= b && (r - b) > 0.08f && luma[i] in 0.08f..0.78f && sat < 0.78f) warmCount++
        if (sat > 0.62f && mx > 0.45f) vividCount++
      }
      var sumGx = 0f
      var sumGy = 0f
      var sharpEdges = 0
      var gradSamples = 0
      for (y in 0 until h - 1) {
        for (x in 0 until w - 1) {
          val idx = y * w + x
          val gx = abs(luma[idx + 1] - luma[idx])
          val gy = abs(luma[idx + w] - luma[idx])
          sumGx += gx
          sumGy += gy
          if (max(gx, gy) > 0.22f) sharpEdges++
          gradSamples++
        }
      }
      if (gradSamples == 0) return VisualizationGlbMaterials.TextureClass.NONE
      val n = pixels.size.toFloat()
      onMean(sum.map { it / n }, sumGx > sumGy * 1.18f)
      // Micro-thumbnails (16x16 `.ltex` cache placeholders) preserve reliable chroma/warmth
      // even though spatial gradients are softened; still infer wood, mineral stone, or vivid labels.
      val avgSat = satSum / n
      val warmFrac = warmCount / n
      val vividFrac = vividCount / n
      if (maxDim <= 24) {
        return when {
          vividFrac > 0.32f -> VisualizationGlbMaterials.TextureClass.PRINTED_LABEL
          warmFrac >= 0.46f && avgSat in 0.14f..0.78f -> VisualizationGlbMaterials.TextureClass.WARM_WOOD
          avgSat < 0.11f -> VisualizationGlbMaterials.TextureClass.MINERAL_STONE
          else -> VisualizationGlbMaterials.TextureClass.NONE
        }
      }
      val sharpFrac = sharpEdges.toFloat() / gradSamples
      val avgGx = sumGx / gradSamples
      val avgGy = sumGy / gradSamples
      val gradTotal = avgGx + avgGy
      val aniso = abs(avgGx - avgGy) / (gradTotal + 1e-4f)
      return when {
        sharpFrac > 0.14f || vividFrac > 0.30f -> VisualizationGlbMaterials.TextureClass.PRINTED_LABEL
        warmFrac >= 0.44f && (aniso >= 0.16f || gradTotal in 0.012f..0.20f) ->
          VisualizationGlbMaterials.TextureClass.WARM_WOOD
        avgSat < 0.14f && gradTotal in 0.010f..0.14f && aniso < 0.25f ->
          VisualizationGlbMaterials.TextureClass.MINERAL_STONE
        gradTotal >= 0.032f && aniso < 0.30f && sharpFrac <= 0.12f ->
          VisualizationGlbMaterials.TextureClass.WOVEN_FABRIC
        else -> VisualizationGlbMaterials.TextureClass.SMOOTH_PAINT
      }
    } finally {
      bmp.recycle()
    }
  }

  fun sampleUvDensity(
    data: ByteBuffer,
    positions: VisualizationGlbMaterials.Accessor,
    texcoords: VisualizationGlbMaterials.Accessor,
    indices: VisualizationGlbMaterials.Accessor?,
    indexed: Boolean,
    mode: Int,
  ): VisualizationGlbMaterials.UvDensity? {
    if (mode !in 4..6 || (indexed && indices == null)) return null
    val count = indices?.count ?: positions.count
    val triStep = if (mode == 4) 3 else 1
    val totalTris = if (mode == 4) count / 3 else count - 2
    if (totalTris <= 0) return null
    val strideTris = max(1, totalTris / 48)
    val rates = mutableListOf<Float>()
    val aspects = mutableListOf<Float>()

    fun vertexIndex(i: Int): Int {
      val off = indices?.let { it.offset + i * it.stride }
      val v = when (indices?.type) {
        5121 -> data.get(off!!).toInt() and 0xff
        5123 -> data.getShort(off!!).toInt() and 0xffff
        5125 -> data.getInt(off!!)
        else -> i
      }
      return if (v in 0 until positions.count && v in 0 until texcoords.count) v else -1
    }

    for (tri in 0 until totalTris step strideTris) {
      val base = tri * triStep
      val i0 = vertexIndex(if (mode == 6) 0 else base)
      val i1 = vertexIndex(base + 1)
      val i2 = vertexIndex(base + 2)
      if (i0 < 0 || i1 < 0 || i2 < 0) continue

      val p0 = positions.offset + i0 * positions.stride
      val p1 = positions.offset + i1 * positions.stride
      val p2 = positions.offset + i2 * positions.stride
      val ax = data.getFloat(p0); val ay = data.getFloat(p0 + 4); val az = data.getFloat(p0 + 8)
      val e1x = data.getFloat(p1) - ax; val e1y = data.getFloat(p1 + 4) - ay; val e1z = data.getFloat(p1 + 8) - az
      val e2x = data.getFloat(p2) - ax; val e2y = data.getFloat(p2 + 4) - ay; val e2z = data.getFloat(p2 + 8) - az
      val cx = e1y * e2z - e1z * e2y
      val cy = e1z * e2x - e1x * e2z
      val cz = e1x * e2y - e1y * e2x
      val area2 = sqrt(cx * cx + cy * cy + cz * cz)
      if (!area2.isFinite() || area2 < 1e-6f) continue

      val t0 = texcoords.offset + i0 * texcoords.stride
      val t1 = texcoords.offset + i1 * texcoords.stride
      val t2 = texcoords.offset + i2 * texcoords.stride
      val u0 = data.getFloat(t0); val v0 = data.getFloat(t0 + 4)
      val du1 = data.getFloat(t1) - u0; val dv1 = data.getFloat(t1 + 4) - v0
      val du2 = data.getFloat(t2) - u0; val dv2 = data.getFloat(t2 + 4) - v0
      val uvArea2 = abs(du1 * dv2 - du2 * dv1)
      if (!uvArea2.isFinite()) continue
      if (uvArea2 < 1e-10f) {
        rates.add(0f)
        continue
      }
      rates.add(sqrt(uvArea2 / area2))

      val l1 = sqrt(e1x * e1x + e1y * e1y + e1z * e1z).coerceAtLeast(1e-5f)
      val l2 = sqrt(e2x * e2x + e2y * e2y + e2z * e2z).coerceAtLeast(1e-5f)
      val l3 = sqrt((e2x - e1x) * (e2x - e1x) + (e2y - e1y) * (e2y - e1y) + (e2z - e1z) * (e2z - e1z)).coerceAtLeast(1e-5f)
      val rU = max(abs(du1) / l1, max(abs(du2) / l2, abs(du2 - du1) / l3))
      val rV = max(abs(dv1) / l1, max(abs(dv2) / l2, abs(dv2 - dv1) / l3))
      if (rU > 1e-5f && rV > 1e-5f) {
        aspects.add((rU / rV).coerceIn(0.25f, 4.0f))
      }
    }
    if (rates.isEmpty()) return null
    rates.sort()
    val medianRate = rates[rates.size / 2]
    if (medianRate < 0.002f) return VisualizationGlbMaterials.UvDensity(0f, 0f, conformal = false)
    val aspect = if (aspects.isNotEmpty()) {
      aspects.sort()
      aspects[aspects.size / 2]
    } else 1f
    val p25 = rates[rates.size / 4]
    val p75 = rates[(rates.size * 3) / 4]
    val conformal = medianRate in 0.025f..60f &&
      p25 > 1e-4f &&
      (p75 / p25) <= 2.35f &&
      aspect in 0.40f..2.50f
    val rootAspect = sqrt(aspect)
    return VisualizationGlbMaterials.UvDensity(
      uvPerMeterU = medianRate * rootAspect,
      uvPerMeterV = medianRate / rootAspect,
      conformal = conformal,
    )
  }

  fun triangleDepth(a: FloatArray, b: FloatArray, c: FloatArray, o: FloatArray, d: FloatArray): Float? {
    val ex = b[0] - a[0]; val ey = b[1] - a[1]; val ez = b[2] - a[2]
    val fx = c[0] - a[0]; val fy = c[1] - a[1]; val fz = c[2] - a[2]
    val px = d[1] * fz - d[2] * fy; val py = d[2] * fx - d[0] * fz; val pz = d[0] * fy - d[1] * fx
    val determinant = ex * px + ey * py + ez * pz
    if (abs(determinant) < 1e-10f) return null
    val x = o[0] - a[0]; val y = o[1] - a[1]; val z = o[2] - a[2]
    val u = (x * px + y * py + z * pz) / determinant
    if (u < -0.0001f || u > 1.0001f) return null
    val qx = y * ez - z * ey; val qy = z * ex - x * ez; val qz = x * ey - y * ex
    val v = (d[0] * qx + d[1] * qy + d[2] * qz) / determinant
    if (v < -0.0001f || u + v > 1.0001f) return null
    return ((fx * qx + fy * qy + fz * qz) / determinant).takeIf { it.isFinite() && it > 0f }
  }
}
