package com.example.viewer_flutter.renderer.shadows

import com.example.viewer_flutter.renderer.lighting.InteriorWindowPortalDetector
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * Pure CPU rasterization, projection, and filtering primitives used by
 * [VisualizationShadowCache] to synthesize multi-source soft interior shadows
 * (contact occlusion, omnidirectional ceiling/sky ambient, window portal
 * penumbras, ceiling fixture radial shadows, and elevated tabletop receivers).
 */
internal object ShadowCacheRasterizer {
  data class DirectionalProjection(
    val projX: Float,
    val projZ: Float,
    val weight: Float,
  )

  data class RadialProjection(
    val originX: Float,
    val originY: Float,
    val originZ: Float,
    val weight: Float,
  )

  /**
   * Resolves secondary incoming area-light projections from detected window
   * portals and interior ceiling fixtures so shadowed rooms receive natural
   * directional soft shadows even where direct sunlight does not hit.
   */
  fun resolveSecondarySources(
    dominantLightDir: FloatArray,
    roomCenter: FloatArray,
    portals: List<InteriorWindowPortalDetector.WindowPortal>,
    fixturePositions: List<FloatArray>,
    sunStrength: Float,
    skyStrength: Float,
    preset: String,
    floorY: Float,
  ): Pair<List<DirectionalProjection>, List<RadialProjection>> {
    val dirSources = mutableListOf<DirectionalProjection>()
    val radialSources = mutableListOf<RadialProjection>()
    val isLowLight = preset == "evening" || preset == "night" || sunStrength < 0.25f

    if (portals.isNotEmpty()) {
      val sortedPortals = portals.sortedByDescending { it.area * (0.25f + 0.75f * it.skyVisibility) }
      val domLen = hypot(dominantLightDir[0].toDouble(), dominantLightDir[2].toDouble()).toFloat().coerceAtLeast(1e-4f)
      val domHx = dominantLightDir[0] / domLen
      val domHz = dominantLightDir[2] / domLen

      for (p in sortedPortals) {
        if (dirSources.size >= 2) break
        val dx: Float
        val dy: Float
        val dz: Float
        if (p.isSkylight) {
          dx = (roomCenter[0] - p.center[0]).coerceIn(-0.4f, 0.4f)
          dy = -0.94f
          dz = (roomCenter[2] - p.center[2]).coerceIn(-0.4f, 0.4f)
        } else {
          val toCenterX = roomCenter[0] - p.center[0]
          val toCenterZ = roomCenter[2] - p.center[2]
          val tcLen = hypot(toCenterX.toDouble(), toCenterZ.toDouble()).toFloat().coerceAtLeast(1e-4f)
          val blendedX = p.inwardNormal[0] * 0.65f + (toCenterX / tcLen) * 0.35f
          val blendedZ = p.inwardNormal[2] * 0.65f + (toCenterZ / tcLen) * 0.35f
          val bLen = hypot(blendedX.toDouble(), blendedZ.toDouble()).toFloat().coerceAtLeast(1e-4f)
          dx = (blendedX / bLen) * 0.86f
          dy = -0.51f
          dz = (blendedZ / bLen) * 0.86f
        }
        val pHx = dx / hypot(dx.toDouble(), dz.toDouble()).toFloat().coerceAtLeast(1e-4f)
        val pHz = dz / hypot(dx.toDouble(), dz.toDouble()).toFloat().coerceAtLeast(1e-4f)
        val dot = domHx * pHx + domHz * pHz
        // Prioritize portals whose direction differs from dominantLightDir, or all strong portals when sun is weak.
        if (dot < 0.82f || isLowLight || dirSources.isEmpty()) {
          val invY = 1f / max(0.48f, -dy)
          val projX = (dx * invY).coerceIn(-1.45f, 1.45f)
          val projZ = (dz * invY).coerceIn(-1.45f, 1.45f)
          val baseW = (0.35f + 0.65f * p.skyVisibility) * skyStrength.coerceIn(0.2f, 1.25f)
          val angleBoost = if (dot < 0.6f) 1.0f else 0.72f
          val weight = (baseW * angleBoost * (if (isLowLight) 0.85f else 0.68f)).coerceIn(0.18f, 0.90f)
          dirSources.add(DirectionalProjection(projX, projZ, weight))
        }
      }
    }

    if (fixturePositions.isNotEmpty()) {
      // Cluster ceiling/pendant fixtures into up to 2 dominant radial emitters.
      val clusters = mutableListOf<FloatArray>()
      val counts = mutableListOf<Int>()
      val mergeR2 = 2.2f * 2.2f
      for (pos in fixturePositions) {
        if (pos[1] <= floorY + 1.35f) continue
        var matched = -1
        for (i in clusters.indices) {
          val c = counts[i].toFloat()
          val dx = pos[0] - clusters[i][0] / c
          val dz = pos[2] - clusters[i][2] / c
          if (dx * dx + dz * dz <= mergeR2) {
            matched = i
            break
          }
        }
        if (matched >= 0) {
          clusters[matched][0] += pos[0]
          clusters[matched][1] += pos[1]
          clusters[matched][2] += pos[2]
          counts[matched] += 1
        } else if (clusters.size < 2) {
          clusters.add(floatArrayOf(pos[0], pos[1], pos[2]))
          counts.add(1)
        }
      }
      val fixtureWeight = when (preset) {
        "night" -> 0.78f
        "evening" -> 0.66f
        else -> if (sunStrength < 0.30f) 0.42f else 0.24f
      }
      for (i in clusters.indices) {
        val c = counts[i].toFloat()
        radialSources.add(
          RadialProjection(
            originX = clusters[i][0] / c,
            originY = clusters[i][1] / c,
            originZ = clusters[i][2] / c,
            weight = fixtureWeight,
          ),
        )
      }
    }

    return dirSources to radialSources
  }

  fun toGridCoord(worldVal: Float, minVal: Float, span: Float, gridSize: Int): Float =
    ((worldVal - minVal) / span) * (gridSize - 1)

  fun stampPoint(target: FloatArray, gridSize: Int, gx: Float, gz: Float, value: Float) {
    val ix = gx.toInt()
    val iz = gz.toInt()
    if (ix in 0 until gridSize && iz in 0 until gridSize) {
      val idx = iz * gridSize + ix
      if (value > target[idx]) target[idx] = value
    }
  }

  /**
   * Stamps a world-space edge segment into a grid (used for grounding vertical
   * wall-to-floor seams that otherwise have zero XZ triangle area).
   */
  fun rasterEdgeSegment(
    target: FloatArray,
    gridSize: Int,
    x0: Float,
    z0: Float,
    x1: Float,
    z1: Float,
    value: Float,
  ) {
    val steps = max(1, ceil(hypot((x1 - x0).toDouble(), (z1 - z0).toDouble())).toInt()).coerceAtMost(gridSize)
    val inv = 1f / steps
    for (s in 0..steps) {
      val t = s * inv
      stampPoint(target, gridSize, x0 + (x1 - x0) * t, z0 + (z1 - z0) * t, value)
    }
  }

  fun rasterTriangle(
    target: FloatArray,
    gridSize: Int,
    x0: Float,
    z0: Float,
    x1: Float,
    z1: Float,
    x2: Float,
    z2: Float,
    opacity: Float,
    maxBoxPixels: Int = 25_000,
  ) {
    val minIx = max(0, floor(min(x0, min(x1, x2))).toInt())
    val maxIx = min(gridSize - 1, ceil(max(x0, max(x1, x2))).toInt())
    val minIz = max(0, floor(min(z0, min(z1, z2))).toInt())
    val maxIz = min(gridSize - 1, ceil(max(z0, max(z1, z2))).toInt())
    if (minIx > maxIx || minIz > maxIz) return
    if (maxIx - minIx <= 1 && maxIz - minIz <= 1) {
      stampPoint(target, gridSize, (minIx + maxIx) * 0.5f, (minIz + maxIz) * 0.5f, opacity)
      return
    }
    if ((maxIx - minIx) * (maxIz - minIz) > maxBoxPixels) return

    val e0x = x1 - x0; val e0z = z1 - z0
    val e1x = x2 - x1; val e1z = z2 - z1
    val e2x = x0 - x2; val e2z = z0 - z2
    val area = e0x * (z2 - z0) - e0z * (x2 - x0)
    if (abs(area) < 0.04f) return
    val sign = if (area > 0f) 1f else -1f

    for (iz in minIz..maxIz) {
      val pz = iz + 0.5f
      val row = iz * gridSize
      for (ix in minIx..maxIx) {
        val px = ix + 0.5f
        val w0 = (e0x * (pz - z0) - e0z * (px - x0)) * sign
        val w1 = (e1x * (pz - z1) - e1z * (px - x1)) * sign
        val w2 = (e2x * (pz - z2) - e2z * (px - x2)) * sign
        if (w0 >= -0.25f && w1 >= -0.25f && w2 >= -0.25f) {
          if (opacity > target[row + ix]) target[row + ix] = opacity
        }
      }
    }
  }

  /**
   * Separable multi-pass box blur (approximating smooth Gaussian falloff) on a
   * square float grid of dimension [gridSize] x [gridSize].
   */
  fun blurSquare(target: FloatArray, scratch: FloatArray, gridSize: Int, radius: Int, passes: Int = 2) {
    if (radius <= 0 || passes <= 0) return
    val invWindow = 1f / (radius * 2 + 1)
    for (pass in 0 until passes) {
      for (z in 0 until gridSize) {
        val row = z * gridSize
        for (x in 0 until gridSize) {
          var sum = 0f
          for (dx in -radius..radius) {
            sum += target[row + (x + dx).coerceIn(0, gridSize - 1)]
          }
          scratch[row + x] = sum * invWindow
        }
      }
      for (z in 0 until gridSize) {
        val row = z * gridSize
        for (x in 0 until gridSize) {
          var sum = 0f
          for (dz in -radius..radius) {
            sum += scratch[(z + dz).coerceIn(0, gridSize - 1) * gridSize + x]
          }
          target[row + x] = sum * invWindow
        }
      }
    }
  }

  fun dilateSquare(target: FloatArray, scratch: FloatArray, gridSize: Int, radius: Int = 1) {
    if (radius <= 0) return
    for (z in 0 until gridSize) {
      val row = z * gridSize
      for (x in 0 until gridSize) {
        var peak = target[row + x]
        for (dz in -radius..radius) {
          val sRow = (z + dz).coerceIn(0, gridSize - 1) * gridSize
          for (dx in -radius..radius) {
            val v = target[sRow + (x + dx).coerceIn(0, gridSize - 1)]
            if (v > peak) peak = v
          }
        }
        scratch[row + x] = peak
      }
    }
    System.arraycopy(scratch, 0, target, 0, gridSize * gridSize)
  }

  fun erodeBinaryMask(mask: FloatArray, scratch: FloatArray, gridSize: Int, radius: Int = 1) {
    if (radius <= 0) return
    for (z in 0 until gridSize) {
      val row = z * gridSize
      for (x in 0 until gridSize) {
        var lowest = mask[row + x]
        for (dz in -radius..radius) {
          val sz = z + dz
          if (sz !in 0 until gridSize) {
            lowest = 0f
            break
          }
          val sRow = sz * gridSize
          for (dx in -radius..radius) {
            val sx = x + dx
            if (sx !in 0 until gridSize) {
              lowest = 0f
              break
            }
            val v = mask[sRow + sx]
            if (v < lowest) lowest = v
          }
          if (lowest <= 0f) break
        }
        scratch[row + x] = lowest
      }
    }
    System.arraycopy(scratch, 0, mask, 0, gridSize * gridSize)
  }

  fun sampleBilinear(grid: FloatArray, gridSize: Int, u: Float, v: Float): Float {
    val fx = (u * (gridSize - 1)).coerceIn(0f, (gridSize - 1).toFloat())
    val fz = (v * (gridSize - 1)).coerceIn(0f, (gridSize - 1).toFloat())
    val x0 = fx.toInt().coerceIn(0, gridSize - 1)
    val z0 = fz.toInt().coerceIn(0, gridSize - 1)
    val x1 = (x0 + 1).coerceAtMost(gridSize - 1)
    val z1 = (z0 + 1).coerceAtMost(gridSize - 1)
    val tx = fx - x0
    val tz = fz - z0
    val a = grid[z0 * gridSize + x0]
    val b = grid[z0 * gridSize + x1]
    val c = grid[z1 * gridSize + x0]
    val d = grid[z1 * gridSize + x1]
    val top = a + (b - a) * tx
    val bot = c + (d - c) * tx
    return top + (bot - top) * tz
  }
}
