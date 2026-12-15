package com.example.viewer_flutter.renderer.city

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Procedural mesh builder for the surrounding metropolitan skyline and arterial
 * road network around a site bounding box.
 */
internal object CityMeshBuilder {
  data class CityBuildingMesh(
    val verts: FloatArray,
    val vertexCount: Int,
    val indices: IntArray,
    val indexCount: Int,
    val buildingCount: Int,
    val floorScale: Float,
    val maxHeight: Float,
  )

  data class CityRoadMesh(
    val verts: FloatArray,
    val vertexCount: Int,
    val indices: IntArray,
    val indexCount: Int,
    val lampSpacing: Float,
  )

  fun buildSkyline(
    center: FloatArray,
    half: FloatArray,
    groundY: Float,
    clearX: Float,
    clearZ: Float,
    outerRadius: Float,
    blockStep: Float,
    avenuePeriod: Int,
    heightScale: Float,
  ): CityBuildingMesh {
    val baseHeight = max(half[1] * 0.65f, blockStep * 0.90f) * heightScale
    val maxHeight = max(half[1] * 1.95f, baseHeight * 3.4f)
    val floorScale = (max(half[1] * 0.65f, blockStep * 0.90f) / 14f).coerceIn(3.2f, 12.0f)

    var verts = FloatArray(16384 * 11)
    var indices = IntArray(24576)
    var vCount = 0
    var iCount = 0
    var bCount = 0

    val qPosX = floatArrayOf(0f, 0.70710677f, 0f, 0.70710677f)
    val qNegX = floatArrayOf(0f, -0.70710677f, 0f, 0.70710677f)
    val qPosZ = floatArrayOf(0f, 0f, 0f, 1f)
    val qNegZ = floatArrayOf(0f, 1f, 0f, 0f)
    val qPosY = floatArrayOf(-0.70710677f, 0f, 0f, 0.70710677f)

    fun pushVert(x: Float, y: Float, z: Float, q: FloatArray, r: Float, g: Float, b: Float, a: Float) {
      val off = vCount * 11
      if (off + 11 > verts.size) verts = verts.copyOf(verts.size * 2)
      verts[off] = x; verts[off + 1] = y; verts[off + 2] = z
      verts[off + 3] = q[0]; verts[off + 4] = q[1]; verts[off + 5] = q[2]; verts[off + 6] = q[3]
      verts[off + 7] = r; verts[off + 8] = g; verts[off + 9] = b; verts[off + 10] = a
      vCount++
    }

    fun pushQuad(
      x0: Float, y0: Float, z0: Float,
      x1: Float, y1: Float, z1: Float,
      x2: Float, y2: Float, z2: Float,
      x3: Float, y3: Float, z3: Float,
      q: FloatArray, r: Float, g: Float, b: Float, a: Float,
    ) {
      val base = vCount
      pushVert(x0, y0, z0, q, r, g, b, a)
      pushVert(x1, y1, z1, q, r, g, b, a)
      pushVert(x2, y2, z2, q, r, g, b, a)
      pushVert(x3, y3, z3, q, r, g, b, a)
      if (iCount + 6 > indices.size) indices = indices.copyOf(indices.size * 2)
      indices[iCount++] = base; indices[iCount++] = base + 1; indices[iCount++] = base + 2
      indices[iCount++] = base; indices[iCount++] = base + 2; indices[iCount++] = base + 3
    }

    fun pushBox(
      cx: Float, y0: Float, cz: Float, hw: Float, hBox: Float, hd: Float,
      cr: Float, cg: Float, cb: Float, seedAlpha: Float,
    ) {
      val x0 = cx - hw; val x1 = cx + hw
      val z0 = cz - hd; val z1 = cz + hd
      val y1 = y0 + hBox
      pushQuad(x1, y0, z1, x1, y0, z0, x1, y1, z0, x1, y1, z1, qPosX, cr, cg, cb, seedAlpha)
      pushQuad(x0, y0, z0, x0, y0, z1, x0, y1, z1, x0, y1, z0, qNegX, cr, cg, cb, seedAlpha)
      pushQuad(x0, y0, z1, x1, y0, z1, x1, y1, z1, x0, y1, z1, qPosZ, cr, cg, cb, seedAlpha)
      pushQuad(x1, y0, z0, x0, y0, z0, x0, y1, z0, x1, y1, z0, qNegZ, cr, cg, cb, seedAlpha)
      pushQuad(x0, y1, z1, x1, y1, z1, x1, y1, z0, x0, y1, z0, qPosY, cr * 0.52f, cg * 0.52f, cb * 0.52f, seedAlpha)
    }

    fun hash2(ix: Int, iz: Int): Float {
      var n = ix * 374761393 + iz * 668265263
      n = (n xor (n ushr 13)) * 1274126177
      return ((n xor (n ushr 16)) ushr 1).toFloat() / Int.MAX_VALUE.toFloat()
    }

    val gridHalf = (outerRadius / blockStep).toInt()
    val maxBuildings = 2200

    outer@ for (gz in -gridHalf..gridHalf) {
      for (gx in -gridHalf..gridHalf) {
        if (bCount >= maxBuildings) break@outer
        val rx = gx * blockStep
        val rz = gz * blockStep
        if (abs(rx) < clearX + blockStep * 0.45f && abs(rz) < clearZ + blockStep * 0.45f) continue
        val dist = sqrt(rx * rx + rz * rz)
        if (dist > outerRadius) continue

        // Reserve arterial magistral avenues (roads run along gx % 6 == 0 and gz % 6 == 0).
        if (abs(gx) % avenuePeriod == 0 || abs(gz) % avenuePeriod == 0) continue

        val h0 = hash2(gx, gz)
        val district = hash2(Math.floorDiv(gx, 4), Math.floorDiv(gz, 4))
        // Occasional dark park / low-density pockets for natural urban rhythm.
        if (h0 < (if (district < 0.25f) 0.34f else 0.12f)) continue

        val h1 = hash2(gx * 3 + 11, gz * 5 - 7)
        val h2 = hash2(gx * 7 - 3, gz * 2 + 19)
        val h3 = hash2(gx * 13 + 5, gz * 11 + 3)

        val jitterX = (h1 - 0.5f) * blockStep * 0.34f
        val jitterZ = (h2 - 0.5f) * blockStep * 0.34f
        val bx = center[0] + rx + jitterX
        val bz = center[2] + rz + jitterZ
        val bw = blockStep * (0.27f + 0.24f * h1) * 0.5f
        val bd = blockStep * (0.27f + 0.24f * h2) * 0.5f

        val radialFade = (1f - dist / outerRadius).coerceAtLeast(0f)
        // Downtown clusters (district > 0.65) spawn dramatic skyscrapers; outer zones stay mid/low-rise.
        val districtHeightBoost = if (district > 0.68f) 1.55f else if (district > 0.42f) 1.0f else 0.52f
        val landmarkSpike = if (district > 0.62f && h3 > 0.89f) 1.85f else if (h3 > 0.78f) 1.28f else 1.0f
        val bh = (baseHeight * (0.28f + 0.85f * h3) * (0.28f + 0.72f * radialFade) * districtHeightBoost * landmarkSpike)
          .coerceIn(blockStep * 0.22f * heightScale, maxHeight)

        val tone = 0.14f + 0.22f * h0
        val warm = (h1 - 0.5f) * 0.04f
        val cr = (tone + warm).coerceIn(0.07f, 0.44f)
        val cg = tone.coerceIn(0.07f, 0.44f)
        val cb = (tone - warm + 0.025f).coerceIn(0.08f, 0.48f)

        // Encode seed in [0.0..0.90]; reserve [0.95..1.0] for glowing red aviation beacons / spires.
        val seedAlpha = h3 * 0.88f

        // Base tower
        pushBox(bx, groundY, bz, bw, bh, bd, cr, cg, cb, seedAlpha)

        // Stepped architectural crown on taller skyscrapers (Manhattan / Asian metropolis silhouette).
        if (bh > baseHeight * 1.15f) {
          val tierH = bh * (0.16f + 0.14f * h2)
          pushBox(bx, groundY + bh, bz, bw * 0.72f, tierH, bd * 0.72f, cr * 1.08f, cg * 1.08f, cb * 1.12f, seedAlpha)
          // Landmark glowing spire + red aviation beacon on the tallest towers.
          if (bh > baseHeight * 1.85f && h3 > 0.86f) {
            val spireH = bh * 0.26f
            val sw = max(bw * 0.07f, 1.0f)
            pushBox(bx, groundY + bh + tierH, bz, sw, spireH, sw, 0.90f, 0.92f, 0.96f, 0.98f)
          }
        }
        bCount++
      }
    }

    return CityBuildingMesh(
      verts = verts,
      vertexCount = vCount,
      indices = indices,
      indexCount = iCount,
      buildingCount = bCount,
      floorScale = floorScale,
      maxHeight = maxHeight,
    )
  }

  fun buildArterialRoads(
    cx: Float,
    roadY: Float,
    cz: Float,
    clearX: Float,
    clearZ: Float,
    outerRadius: Float,
    blockStep: Float,
    avenuePeriod: Int,
  ): CityRoadMesh {
    val roadHalfW = (blockStep * 0.34f).coerceIn(7f, 28f)
    val lampSpacing = (blockStep * 0.65f).coerceIn(18f, 65f)

    var rVerts = FloatArray(1024 * 9) // pos(3) + tangents(4) + uv(2)
    var rIdx = IntArray(1536)
    var rvCount = 0
    var riCount = 0
    val qUp = floatArrayOf(-0.70710677f, 0f, 0f, 0.70710677f)

    fun pushRoadQuad(
      x0: Float, z0: Float, x1: Float, z1: Float,
      uLen: Float, isHorizontal: Boolean,
    ) {
      val base = rvCount
      if ((rvCount + 4) * 9 > rVerts.size) rVerts = rVerts.copyOf(rVerts.size * 2)
      if (riCount + 6 > rIdx.size) rIdx = rIdx.copyOf(rIdx.size * 2)

      fun v(x: Float, z: Float, u: Float, w: Float) {
        val o = rvCount * 9
        rVerts[o] = x; rVerts[o + 1] = roadY; rVerts[o + 2] = z
        rVerts[o + 3] = qUp[0]; rVerts[o + 4] = qUp[1]; rVerts[o + 5] = qUp[2]; rVerts[o + 6] = qUp[3]
        rVerts[o + 7] = u; rVerts[o + 8] = w
        rvCount++
      }

      if (isHorizontal) {
        // Road runs along X (u = distance along road, v = across road 0..1)
        v(x0, z1, 0f, 0f)
        v(x1, z1, uLen, 0f)
        v(x1, z0, uLen, 1f)
        v(x0, z0, 0f, 1f)
      } else {
        // Road runs along Z (u = distance along road, v = across road 0..1)
        v(x0, z1, uLen, 0f)
        v(x1, z1, uLen, 1f)
        v(x1, z0, 0f, 1f)
        v(x0, z0, 0f, 0f)
      }
      rIdx[riCount++] = base; rIdx[riCount++] = base + 1; rIdx[riCount++] = base + 2
      rIdx[riCount++] = base; rIdx[riCount++] = base + 2; rIdx[riCount++] = base + 3
    }

    val gridHalf = (outerRadius / blockStep).toInt()
    // East-West magistral avenues
    for (gz in -gridHalf..gridHalf step avenuePeriod) {
      val rz = gz * blockStep
      if (abs(rz) > outerRadius * 0.96f) continue
      val span = sqrt((outerRadius * outerRadius - rz * rz).coerceAtLeast(0f))
      val z0 = cz + rz - roadHalfW
      val z1 = cz + rz + roadHalfW
      if (abs(rz) < clearZ + roadHalfW) {
        val leftLen = span - clearX
        if (leftLen > 10f) {
          pushRoadQuad(cx - span, z0, cx - clearX, z1, leftLen, isHorizontal = true)
          pushRoadQuad(cx + clearX, z0, cx + span, z1, leftLen, isHorizontal = true)
        }
      } else {
        pushRoadQuad(cx - span, z0, cx + span, z1, span * 2f, isHorizontal = true)
      }
    }
    // North-South magistral avenues
    for (gx in -gridHalf..gridHalf step avenuePeriod) {
      val rx = gx * blockStep
      if (abs(rx) > outerRadius * 0.96f) continue
      val span = sqrt((outerRadius * outerRadius - rx * rx).coerceAtLeast(0f))
      val x0 = cx + rx - roadHalfW
      val x1 = cx + rx + roadHalfW
      if (abs(rx) < clearX + roadHalfW) {
        val segLen = span - clearZ
        if (segLen > 10f) {
          pushRoadQuad(x0, cz - span, x1, cz - clearZ, segLen, isHorizontal = false)
          pushRoadQuad(x0, cz + clearZ, x1, cz + span, segLen, isHorizontal = false)
        }
      } else {
        pushRoadQuad(x0, cz - span, x1, cz + span, span * 2f, isHorizontal = false)
      }
    }

    return CityRoadMesh(
      verts = rVerts,
      vertexCount = rvCount,
      indices = rIdx,
      indexCount = riCount,
      lampSpacing = lampSpacing,
    )
  }
}
