package com.example.viewer_flutter.renderer.optimizer

import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Automatic Z-fighting detector and resolver for imported architectural & 3D scenes.
 *
 * Eliminates shimmering/flickering surfaces caused by:
 *   1. Exact duplicate triangles exported flush on top of each other.
 *   2. Coplanar overlapping geometry within `<= 2.8 mm` (such as signage, metal cladding,
 *      floor carpets/tiles, decals, or double wall skins) across or within material buckets.
 *
 * Runs in native C++ (`liblumen_meshopt.so`) on Android devices for multi-million-triangle
 * speed, with a pure-JVM solver fallback for unit tests and small meshes.
 */
internal object GlbZFightingResolver {
  data class ResolvableBucket(
    val name: String,
    val priority: Int,
    val doubleSided: Boolean,
    var positions: FloatArray,
    val normals: FloatArray,
    val uvs: FloatArray?,
    val colors: FloatArray?,
    val vertexCount: Int,
    var indices: IntArray,
    var indexCount: Int,
    val rawVerts: Int,
    val weldedVerts: Int,
    val rawTris: Int,
    val validTris: Int,
    val outMatIdx: Int,
  )

  data class ResolutionStats(
    val removedDuplicates: Int,
    val shiftedVertices: Int,
  )

  private val nativeReady: Boolean
    get() = LumenMeshOptimizer.isAvailable

  @JvmStatic
  private external fun nativeResolve(packet: ByteArray): ByteArray?

  fun computeBucketPriority(matName: String, matJson: org.json.JSONObject, hasTexture: Boolean): Int {
    val alphaMode = matJson.optString("alphaMode", "OPAQUE")
    val pbr = matJson.optJSONObject("pbrMetallicRoughness")
    val cf = pbr?.optJSONArray("baseColorFactor")
    val alpha = cf?.optDouble(3, 1.0)?.toFloat() ?: 1f
    val lower = matName.lowercase()
    return when {
      alphaMode == "BLEND" || alpha < 0.97f || lower.contains("glass") || lower.contains("oyna") -> 3
      hasTexture -> 2
      (pbr?.optDouble("metallicFactor", 0.0) ?: 0.0) >= 0.45 || (pbr?.optDouble("roughnessFactor", 1.0) ?: 1.0) <= 0.50 -> 1
      else -> 0
    }
  }

  fun resolveIfNeeded(buckets: List<ResolvableBucket>): ResolutionStats {
    if (buckets.isEmpty()) return ResolutionStats(0, 0)
    val totalTris = buckets.sumOf { it.indexCount / 3 }
    if (totalTris < 2) return ResolutionStats(0, 0)

    if (nativeReady) {
      val nativeRes = runCatching { resolveNative(buckets) }.getOrNull()
      if (nativeRes != null) return nativeRes
    }

    // Pure-JVM fallback for unit tests (native .so unavailable) or modest scenes.
    if (totalTris <= 25_000) {
      return resolveJvmFallback(buckets)
    }
    return ResolutionStats(0, 0)
  }

  private fun resolveNative(buckets: List<ResolvableBucket>): ResolutionStats? {
    var payloadBytes = 4
    for (b in buckets) {
      payloadBytes += 16 + b.vertexCount * 12 + b.indexCount * 4
    }
    val inBuf = ByteBuffer.allocate(payloadBytes).order(ByteOrder.LITTLE_ENDIAN)
    inBuf.putInt(buckets.size)
    for (b in buckets) {
      inBuf.putInt(b.vertexCount)
      inBuf.putInt(b.indexCount)
      inBuf.putInt(b.priority)
      inBuf.putInt(if (b.doubleSided) 1 else 0)
      for (i in 0 until b.vertexCount * 3) inBuf.putFloat(b.positions[i])
      for (i in 0 until b.indexCount) inBuf.putInt(b.indices[i])
    }

    val outBytes = nativeResolve(inBuf.array()) ?: return ResolutionStats(0, 0)
    val outBuf = ByteBuffer.wrap(outBytes).order(ByteOrder.LITTLE_ENDIAN)
    if (outBuf.remaining() < 8) return ResolutionStats(0, 0)
    val removedDupes = outBuf.getInt()
    val shiftedVerts = outBuf.getInt()

    for (b in buckets) {
      if (outBuf.remaining() < 8) break
      val outV = outBuf.getInt()
      val outI = outBuf.getInt()
      if (outV == b.vertexCount && outBuf.remaining() >= outV * 12 + outI * 4) {
        val newPos = FloatArray(outV * 3)
        for (i in 0 until outV * 3) newPos[i] = outBuf.getFloat()
        val newIdx = IntArray(outI)
        for (i in 0 until outI) newIdx[i] = outBuf.getInt()
        b.positions = newPos
        b.indices = newIdx
        b.indexCount = outI
      }
    }
    if (removedDupes > 0 || shiftedVerts > 0) {
      Log.i("LumenSample", "ZFightResolver(native): removedDupes=$removedDupes, shiftedVerts=$shiftedVerts across ${buckets.size} buckets")
    }
    return ResolutionStats(removedDupes, shiftedVerts)
  }

  private data class QPt(val x: Int, val y: Int, val z: Int) : Comparable<QPt> {
    override fun compareTo(other: QPt): Int {
      if (x != other.x) return x.compareTo(other.x)
      if (y != other.y) return y.compareTo(other.y)
      return z.compareTo(other.z)
    }
  }

  private data class DupKey(val b: Int, val a: QPt, val c: QPt, val d: QPt)

  private data class TriInfo(
    val bi: Int,
    val ti: Int,
    val p0: QPt,
    val p1: QPt,
    val p2: QPt,
    val ax: Float, val ay: Float, val az: Float,
    val bx: Float, val by: Float, val bz: Float,
    val cx: Float, val cy: Float, val cz: Float,
    val nx: Float, val ny: Float, val nz: Float,
    val midX: Float, val midY: Float, val midZ: Float,
    val area: Float,
  )

  private fun qPt(x: Float, y: Float, z: Float, scale: Float = 2000f): QPt =
    QPt((x * scale).roundToInt(), (y * scale).roundToInt(), (z * scale).roundToInt())

  private fun pointInTri3D(px: Float, py: Float, pz: Float, tr: TriInfo): Boolean {
    val v0x = tr.cx - tr.ax; val v0y = tr.cy - tr.ay; val v0z = tr.cz - tr.az
    val v1x = tr.bx - tr.ax; val v1y = tr.by - tr.ay; val v1z = tr.bz - tr.az
    val v2x = px - tr.ax; val v2y = py - tr.ay; val v2z = pz - tr.az
    val d00 = v0x * v0x + v0y * v0y + v0z * v0z
    val d01 = v0x * v1x + v0y * v1y + v0z * v1z
    val d02 = v0x * v2x + v0y * v2y + v0z * v2z
    val d11 = v1x * v1x + v1y * v1y + v1z * v1z
    val d12 = v1x * v2x + v1y * v2y + v1z * v2z
    val denom = d00 * d11 - d01 * d01
    if (abs(denom) < 1e-12f) return false
    val inv = 1f / denom
    val u = (d11 * d02 - d01 * d12) * inv
    val v = (d00 * d12 - d01 * d02) * inv
    return u > 0.005f && v > 0.005f && (u + v) < 0.995f
  }

  private fun resolveJvmFallback(buckets: List<ResolvableBucket>): ResolutionStats {
    val dupSeen = HashMap<DupKey, MutableList<FloatArray>>()

    val allTris = mutableListOf<TriInfo>()
    val keepFlags = Array(buckets.size) { b -> BooleanArray(buckets[b].indexCount / 3) { true } }
    val bucketAreas = FloatArray(buckets.size)
    var removedDupes = 0

    for (bi in buckets.indices) {
      val b = buckets[bi]
      val T = b.indexCount / 3
      val P = b.positions
      val Id = b.indices
      for (t in 0 until T) {
        val i0 = Id[t * 3]; val i1 = Id[t * 3 + 1]; val i2 = Id[t * 3 + 2]
        val ax = P[i0 * 3]; val ay = P[i0 * 3 + 1]; val az = P[i0 * 3 + 2]
        val bx = P[i1 * 3]; val by = P[i1 * 3 + 1]; val bz = P[i1 * 3 + 2]
        val cx = P[i2 * 3]; val cy = P[i2 * 3 + 1]; val cz = P[i2 * 3 + 2]
        val ux = bx - ax; val uy = by - ay; val uz = bz - az
        val vx = cx - ax; val vy = cy - ay; val vz = cz - az
        val crx = uy * vz - uz * vy; val cry = uz * vx - ux * vz; val crz = ux * vy - uy * vx
        val ls = crx * crx + cry * cry + crz * crz
        if (ls < 1e-12f) { keepFlags[bi][t] = false; continue }
        val area = 0.5f * sqrt(ls)
        val invL = 0.5f / area
        val nx = crx * invL; val ny = cry * invL; val nz = crz * invL

        val qa = qPt(ax, ay, az); val qb = qPt(bx, by, bz); val qc = qPt(cx, cy, cz)
        val sorted = arrayOf(qa, qb, qc).also { it.sort() }
        val dk = DupKey(bi, sorted[0], sorted[1], sorted[2])
        val list = dupSeen.getOrPut(dk) { mutableListOf() }
        val isDup = list.any { pn ->
          val nd = nx * pn[0] + ny * pn[1] + nz * pn[2]
          nd > 0.96f || (b.doubleSided && nd < -0.96f)
        }
        if (isDup) {
          keepFlags[bi][t] = false
          removedDupes++
          continue
        }
        list.add(floatArrayOf(nx, ny, nz))
        bucketAreas[bi] += area
        allTris.add(
          TriInfo(
            bi, t, qPt(ax, ay, az, 2500f), qPt(bx, by, bz, 2500f), qPt(cx, cy, cz, 2500f),
            ax, ay, az, bx, by, bz, cx, cy, cz, nx, ny, nz,
            (ax + bx + cx) / 3f, (ay + by + cy) / 3f, (az + bz + cz) / 3f, area,
          ),
        )
      }
    }

    // Coplanar pair check for smaller/test meshes.
    val shiftByKey = Array(buckets.size) { HashMap<QPt, FloatArray>() }

    for (i in allTris.indices) {
      val a = allTris[i]
      for (j in i + 1 until allTris.size) {
        val b = allTris[j]
        if (a.nx * b.nx + a.ny * b.ny + a.nz * b.nz < 0.985f) continue
        val gap = abs(a.nx * (b.midX - a.midX) + a.ny * (b.midY - a.midY) + a.nz * (b.midZ - a.midZ))
        if (gap > 0.0028f) continue
        if (max(a.ax, max(a.bx, a.cx)) + 0.003f < min(b.ax, min(b.bx, b.cx)) ||
          max(b.ax, max(b.bx, b.cx)) + 0.003f < min(a.ax, min(a.bx, a.cx))) continue
        if (max(a.ay, max(a.by, a.cy)) + 0.003f < min(b.ay, min(b.by, b.cy)) ||
          max(b.ay, max(b.by, b.cy)) + 0.003f < min(a.ay, min(a.by, a.cy))) continue
        if (max(a.az, max(a.bz, a.cz)) + 0.003f < min(b.az, min(b.bz, b.cz)) ||
          max(b.az, max(b.bz, b.cz)) + 0.003f < min(a.az, min(a.bz, a.cz))) continue
        if (a.bi == b.bi && (a.p0 == b.p0 || a.p0 == b.p1 || a.p0 == b.p2 || a.p1 == b.p0 || a.p1 == b.p1 || a.p1 == b.p2 || a.p2 == b.p0 || a.p2 == b.p1 || a.p2 == b.p2)) {
          continue
        }
        val overlap = pointInTri3D(a.midX, a.midY, a.midZ, b) || pointInTri3D(b.midX, b.midY, b.midZ, a)
        if (!overlap) continue

        val pushA = if (a.bi != b.bi) {
          val pa = buckets[a.bi].priority; val pb = buckets[b.bi].priority
          if (pa != pb) pa > pb else bucketAreas[a.bi] < bucketAreas[b.bi]
        } else {
          a.area < b.area
        }
        val front = if (pushA) a else b
        val back = if (pushA) b else a
        val tuckBack = front.area > back.area * 1.5f && a.bi != b.bi
        val w = if (tuckBack) back else front
        val dirSign = if (tuckBack) -1f else 1f
        val off = if (buckets[w.bi].priority >= 3) 0.0055f else 0.0038f
        for (qp in arrayOf(w.p0, w.p1, w.p2)) {
          shiftByKey[w.bi][qp] = floatArrayOf(w.nx * off * dirSign, w.ny * off * dirSign, w.nz * off * dirSign)
        }
      }
    }

    var shiftedVerts = 0
    for (bi in buckets.indices) {
      val b = buckets[bi]
      val map = shiftByKey[bi]
      if (map.isNotEmpty()) {
        val P = b.positions
        for (v in 0 until b.vertexCount) {
          val qp = qPt(P[v * 3], P[v * 3 + 1], P[v * 3 + 2], 2500f)
          val delta = map[qp] ?: continue
          P[v * 3] += delta[0]; P[v * 3 + 1] += delta[1]; P[v * 3 + 2] += delta[2]
          shiftedVerts++
        }
      }
      if (removedDupes > 0) {
        val T = b.indexCount / 3
        val kept = IntArray(b.indexCount)
        var ki = 0
        for (t in 0 until T) {
          if (!keepFlags[bi][t]) continue
          kept[ki++] = b.indices[t * 3]; kept[ki++] = b.indices[t * 3 + 1]; kept[ki++] = b.indices[t * 3 + 2]
        }
        b.indices = kept
        b.indexCount = ki
      }
    }
    return ResolutionStats(removedDupes, shiftedVerts)
  }
}
