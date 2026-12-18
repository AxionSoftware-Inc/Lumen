package com.example.viewer_flutter.renderer.optimizer

import kotlin.math.round
import kotlin.math.roundToInt

/**
 * Pure vertex clustering, open-addressing vertex welding, degenerate triangle
 * filtering, and closed-manifold orientation analysis for batched static meshes.
 */
internal object MeshVertexOptimizer {
  data class WeldResult(
    val uniqueVerts: Int,
    val uniqueSrc: IntArray,
    val validIndices: IntArray,
    val validIndexCount: Int,
    val tableSize: Int,
  )

  private inline fun quantLong(value: Float, scale: Double): Long {
    val scaled = value.toDouble() * scale
    return if (scaled.isFinite()) round(scaled).toLong() else 0L
  }

  private inline fun hashLong3(x: Long, y: Long, z: Long): Int {
    val h = (x * 73856093L) xor (y * 19349663L) xor (z * 83492791L)
    return (h xor (h ushr 32)).toInt()
  }

  fun clusterDensePositions(positions: FloatArray, vertexCount: Int, invStep: Float) {
    if (vertexCount <= 0) return
    val scale = invStep.toDouble()
    var cSize = 16
    while (cSize < vertexCount * 2) cSize = cSize shl 1
    val cMask = cSize - 1
    val cBuckets = IntArray(cSize) { -1 }
    val cKeyX = LongArray(vertexCount)
    val cKeyY = LongArray(vertexCount)
    val cKeyZ = LongArray(vertexCount)
    val cSumX = FloatArray(vertexCount)
    val cSumY = FloatArray(vertexCount)
    val cSumZ = FloatArray(vertexCount)
    val cCnt = IntArray(vertexCount)
    val vCellId = IntArray(vertexCount)
    var cellCount = 0
    for (v in 0 until vertexCount) {
      val kx = quantLong(positions[v * 3], scale)
      val ky = quantLong(positions[v * 3 + 1], scale)
      val kz = quantLong(positions[v * 3 + 2], scale)
      var cs = hashLong3(kx, ky, kz) and cMask
      var foundC = -1
      while (true) {
        val cand = cBuckets[cs]
        if (cand < 0) break
        if (cKeyX[cand] == kx && cKeyY[cand] == ky && cKeyZ[cand] == kz) {
          foundC = cand
          break
        }
        cs = (cs + 1) and cMask
      }
      val cid = if (foundC >= 0) foundC else {
        val id = cellCount++
        cKeyX[id] = kx; cKeyY[id] = ky; cKeyZ[id] = kz
        cBuckets[cs] = id
        id
      }
      cSumX[cid] += positions[v * 3]
      cSumY[cid] += positions[v * 3 + 1]
      cSumZ[cid] += positions[v * 3 + 2]
      cCnt[cid]++
      vCellId[v] = cid
    }
    for (v in 0 until vertexCount) {
      val cid = vCellId[v]
      val invC = 1f / cCnt[cid]
      positions[v * 3] = cSumX[cid] * invC
      positions[v * 3 + 1] = cSumY[cid] * invC
      positions[v * 3 + 2] = cSumZ[cid] * invC
    }
  }

  fun weldAndFilterTriangles(
    positions: FloatArray,
    normals: FloatArray?,
    uvs: FloatArray?,
    indices: IntArray,
    vertexCount: Int,
    indexCount: Int,
    clusterDense: Boolean,
    colors: FloatArray? = null,
  ): WeldResult {
    val normScale = if (clusterDense) 16f else 1000f
    val uvScale = if (clusterDense) 64f else 4096f
    var tableSize = 16
    while (tableSize < vertexCount * 2) tableSize = tableSize shl 1
    val tableMask = tableSize - 1
    val buckets = IntArray(tableSize) { -1 }
    val remap = IntArray(vertexCount)
    val uniqueSrc = IntArray(vertexCount)
    val qPosX = LongArray(vertexCount)
    val qPosY = LongArray(vertexCount)
    val qPosZ = LongArray(vertexCount)
    var uniqueVerts = 0

    for (v in 0 until vertexCount) {
      val px = quantLong(positions[v * 3], 10000.0)
      val py = quantLong(positions[v * 3 + 1], 10000.0)
      val pz = quantLong(positions[v * 3 + 2], 10000.0)
      qPosX[v] = px
      qPosY[v] = py
      qPosZ[v] = pz
      val nx = if (normals != null) (normals[v * 3] * normScale).roundToInt() else 0
      val ny = if (normals != null) (normals[v * 3 + 1] * normScale).roundToInt() else 0
      val nz = if (normals != null) (normals[v * 3 + 2] * normScale).roundToInt() else 0
      val ux = if (uvs != null) (uvs[v * 2] * uvScale).roundToInt() else 0
      val uy = if (uvs != null) (uvs[v * 2 + 1] * uvScale).roundToInt() else 0
      val colPack = if (colors != null) {
        val r = (colors[v * 4].coerceIn(0f, 1f) * 255f).roundToInt()
        val g = (colors[v * 4 + 1].coerceIn(0f, 1f) * 255f).roundToInt()
        val b = (colors[v * 4 + 2].coerceIn(0f, 1f) * 255f).roundToInt()
        val a = (colors[v * 4 + 3].coerceIn(0f, 1f) * 255f).roundToInt()
        (r shl 24) or (g shl 16) or (b shl 8) or a
      } else {
        0
      }

      var h = hashLong3(px, py, pz)
      h = h xor (nx * 2654435761L.toInt() xor ny * 1597334677 xor nz * 3812015801L.toInt())
      h = h xor (ux * 2246822519L.toInt() xor uy * 3266489917L.toInt() xor colPack)
      var slot = h and tableMask
      var found = -1
      while (true) {
        val cand = buckets[slot]
        if (cand < 0) break
        val sv = uniqueSrc[cand]
        val svColPack = if (colors != null) {
          val r = (colors[sv * 4].coerceIn(0f, 1f) * 255f).roundToInt()
          val g = (colors[sv * 4 + 1].coerceIn(0f, 1f) * 255f).roundToInt()
          val b = (colors[sv * 4 + 2].coerceIn(0f, 1f) * 255f).roundToInt()
          val a = (colors[sv * 4 + 3].coerceIn(0f, 1f) * 255f).roundToInt()
          (r shl 24) or (g shl 16) or (b shl 8) or a
        } else {
          0
        }
        if (svColPack == colPack &&
          qPosX[sv] == px &&
          qPosY[sv] == py &&
          qPosZ[sv] == pz &&
          (normals == null || (
            (normals[sv * 3] * normScale).roundToInt() == nx &&
              (normals[sv * 3 + 1] * normScale).roundToInt() == ny &&
              (normals[sv * 3 + 2] * normScale).roundToInt() == nz
            )) &&
          (uvs == null || (
            (uvs[sv * 2] * uvScale).roundToInt() == ux &&
              (uvs[sv * 2 + 1] * uvScale).roundToInt() == uy
            ))
        ) {
          found = cand
          break
        }
        slot = (slot + 1) and tableMask
      }
      if (found >= 0) {
        remap[v] = found
      } else {
        val id = uniqueVerts++
        uniqueSrc[id] = v
        buckets[slot] = id
        remap[v] = id
      }
    }

    val safeIndexCount = minOf(indexCount, indices.size)
    val validIdx = IntArray(safeIndexCount)
    var validIndexCount = 0
    var t = 0
    while (t + 2 < safeIndexCount) {
      val raw0 = indices[t]
      val raw1 = indices[t + 1]
      val raw2 = indices[t + 2]
      t += 3
      if (raw0 !in 0 until vertexCount || raw1 !in 0 until vertexCount || raw2 !in 0 until vertexCount) {
        continue
      }
      val i0 = remap[raw0]
      val i1 = remap[raw1]
      val i2 = remap[raw2]
      if (i0 == i1 || i1 == i2 || i0 == i2) continue
      val s0 = uniqueSrc[i0] * 3
      val s1 = uniqueSrc[i1] * 3
      val s2 = uniqueSrc[i2] * 3
      val ax = positions[s1] - positions[s0]
      val ay = positions[s1 + 1] - positions[s0 + 1]
      val az = positions[s1 + 2] - positions[s0 + 2]
      val bx = positions[s2] - positions[s0]
      val by = positions[s2 + 1] - positions[s0 + 1]
      val bz = positions[s2 + 2] - positions[s0 + 2]
      val cx = ay * bz - az * by
      val cy = az * bx - ax * bz
      val cz = ax * by - ay * bx
      if (cx * cx + cy * cy + cz * cz < 1e-16f) continue
      validIdx[validIndexCount++] = i0
      validIdx[validIndexCount++] = i1
      validIdx[validIndexCount++] = i2
    }

    return WeldResult(
      uniqueVerts = uniqueVerts,
      uniqueSrc = uniqueSrc,
      validIndices = validIdx,
      validIndexCount = validIndexCount,
      tableSize = tableSize,
    )
  }

  fun isWatertightOutwardSolid(
    positions: FloatArray,
    uniqueSrc: IntArray,
    uniqueVerts: Int,
    validIndices: IntArray,
    validIndexCount: Int,
    tableSize: Int,
  ): Boolean {
    val tableMask = tableSize - 1
    val posBuckets = IntArray(tableSize) { -1 }
    val posIdOfVert = IntArray(uniqueVerts)
    val qPosX = LongArray(uniqueVerts)
    val qPosY = LongArray(uniqueVerts)
    val qPosZ = LongArray(uniqueVerts)
    var uniquePosCount = 0
    for (u in 0 until uniqueVerts) {
      val sv = uniqueSrc[u]
      val px = quantLong(positions[sv * 3], 10000.0)
      val py = quantLong(positions[sv * 3 + 1], 10000.0)
      val pz = quantLong(positions[sv * 3 + 2], 10000.0)
      qPosX[u] = px; qPosY[u] = py; qPosZ[u] = pz
      var pslot = hashLong3(px, py, pz) and tableMask
      var foundPos = -1
      while (true) {
        val cand = posBuckets[pslot]
        if (cand < 0) break
        if (qPosX[cand] == px && qPosY[cand] == py && qPosZ[cand] == pz) {
          foundPos = posIdOfVert[cand]
          break
        }
        pslot = (pslot + 1) and tableMask
      }
      if (foundPos >= 0) {
        posIdOfVert[u] = foundPos
      } else {
        val pid = uniquePosCount++
        posIdOfVert[u] = pid
        posBuckets[pslot] = u
      }
    }
    val edgeKeys = LongArray(validIndexCount)
    var signedVol = 0.0
    var eCount = 0
    var ti = 0
    while (ti + 2 < validIndexCount) {
      val u0 = validIndices[ti]; val u1 = validIndices[ti + 1]; val u2 = validIndices[ti + 2]
      ti += 3
      val sv0 = uniqueSrc[u0] * 3; val sv1 = uniqueSrc[u1] * 3; val sv2 = uniqueSrc[u2] * 3
      val ax = positions[sv0].toDouble(); val ay = positions[sv0 + 1].toDouble(); val az = positions[sv0 + 2].toDouble()
      val bx = positions[sv1].toDouble(); val by = positions[sv1 + 1].toDouble(); val bz = positions[sv1 + 2].toDouble()
      val cx = positions[sv2].toDouble(); val cy = positions[sv2 + 1].toDouble(); val cz = positions[sv2 + 2].toDouble()
      signedVol += (ax * (by * cz - bz * cy) - ay * (bx * cz - bz * cx) + az * (bx * cy - by * cx)) / 6.0
      val p0 = posIdOfVert[u0]; val p1 = posIdOfVert[u1]; val p2 = posIdOfVert[u2]
      edgeKeys[eCount++] = (minOf(p0, p1).toLong() shl 32) or (maxOf(p0, p1).toLong() and 0xFFFFFFFFL)
      edgeKeys[eCount++] = (minOf(p1, p2).toLong() shl 32) or (maxOf(p1, p2).toLong() and 0xFFFFFFFFL)
      edgeKeys[eCount++] = (minOf(p2, p0).toLong() shl 32) or (maxOf(p2, p0).toLong() and 0xFFFFFFFFL)
    }
    java.util.Arrays.sort(edgeKeys, 0, eCount)
    var hasBoundary = false
    var ei = 0
    while (ei < eCount) {
      var run = 1
      while (ei + run < eCount && edgeKeys[ei + run] == edgeKeys[ei]) run++
      if (run == 1) { hasBoundary = true; break }
      ei += run
    }
    return !hasBoundary && signedVol > 0.0
  }
}
