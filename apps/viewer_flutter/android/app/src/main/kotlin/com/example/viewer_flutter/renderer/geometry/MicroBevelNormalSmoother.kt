package com.example.viewer_flutter.renderer.geometry

import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Corner normal micro-bevel softening algorithm (1mm quantized spatial cells,
 * zero added geometry). Gives hard 90-degree edges subtle specular light catch
 * matching machined furniture & architectural joints.
 */
internal object MicroBevelNormalSmoother {
  fun softenHardEdges(positions: FloatArray, normals: FloatArray, vertexCount: Int): Int {
    if (vertexCount <= 0) return 0
    var bSize = 16
    while (bSize < vertexCount * 2) bSize = bSize shl 1
    val bMask = bSize - 1
    val bBuckets = IntArray(bSize) { -1 }
    val bKeyX = IntArray(vertexCount)
    val bKeyY = IntArray(vertexCount)
    val bKeyZ = IntArray(vertexCount)
    val bSumX = FloatArray(vertexCount)
    val bSumY = FloatArray(vertexCount)
    val bSumZ = FloatArray(vertexCount)
    val bCnt = IntArray(vertexCount)
    val bVertCid = IntArray(vertexCount)
    var bCount = 0
    for (v in 0 until vertexCount) {
      val kx = (positions[v * 3] * 1000f).roundToInt()
      val ky = (positions[v * 3 + 1] * 1000f).roundToInt()
      val kz = (positions[v * 3 + 2] * 1000f).roundToInt()
      val bh = kx * 73856093 xor ky * 19349663 xor kz * 83492791
      var bs = bh and bMask
      var foundB = -1
      while (true) {
        val cand = bBuckets[bs]
        if (cand < 0) break
        if (bKeyX[cand] == kx && bKeyY[cand] == ky && bKeyZ[cand] == kz) {
          foundB = cand
          break
        }
        bs = (bs + 1) and bMask
      }
      val cid = if (foundB >= 0) foundB else {
        val id = bCount++
        bKeyX[id] = kx; bKeyY[id] = ky; bKeyZ[id] = kz
        bBuckets[bs] = id
        id
      }
      bSumX[cid] += normals[v * 3]
      bSumY[cid] += normals[v * 3 + 1]
      bSumZ[cid] += normals[v * 3 + 2]
      bCnt[cid]++
      bVertCid[v] = cid
    }
    var beveledVerts = 0
    for (v in 0 until vertexCount) {
      val cid = bVertCid[v]
      if (bCnt[cid] <= 1) continue
      val axRaw = bSumX[cid]
      val ayRaw = bSumY[cid]
      val azRaw = bSumZ[cid]
      val aLen = sqrt(axRaw * axRaw + ayRaw * ayRaw + azRaw * azRaw)
      if (aLen <= 1e-4f) continue
      val ax = axRaw / aLen
      val ay = ayRaw / aLen
      val az = azRaw / aLen
      val oxRaw = normals[v * 3]
      val oyRaw = normals[v * 3 + 1]
      val ozRaw = normals[v * 3 + 2]
      val oLen = sqrt(oxRaw * oxRaw + oyRaw * oyRaw + ozRaw * ozRaw)
      if (oLen <= 1e-4f) continue
      val ox = oxRaw / oLen
      val oy = oyRaw / oLen
      val oz = ozRaw / oLen
      val dot = ox * ax + oy * ay + oz * az
      if (dot in 0.25f..0.92f) {
        val bx = ox * 0.82f + ax * 0.18f
        val by = oy * 0.82f + ay * 0.18f
        val bz = oz * 0.82f + az * 0.18f
        val bLen = sqrt(bx * bx + by * by + bz * bz)
        if (bLen > 1e-4f) {
          normals[v * 3] = bx / bLen
          normals[v * 3 + 1] = by / bLen
          normals[v * 3 + 2] = bz / bLen
          beveledVerts++
        }
      }
    }
    return beveledVerts
  }
}
