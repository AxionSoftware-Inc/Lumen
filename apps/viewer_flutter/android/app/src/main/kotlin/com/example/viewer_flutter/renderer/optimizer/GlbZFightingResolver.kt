package com.example.viewer_flutter.renderer.optimizer

import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import kotlin.math.sqrt

/**
 * Automatic Z-fighting detector and resolver for imported architectural & 3D scenes.
 *
 * Eliminates shimmering/flickering surfaces caused by:
 *   1. Exact duplicate triangles exported flush on top of each other.
 *   2. Coplanar overlapping geometry within a scene-scale-adaptive tolerance (`4 mm .. 18 mm`,
 *      such as signage, metal cladding, floor carpets/tiles, overlapping ground slabs, decals,
 *      or double-sided wall skins) across or within material buckets.
 *
 * Runs in native C++ (`liblumen_meshopt.so`) on Android devices for multi-million-triangle
 * speed, with a matching pure-JVM connected-patch DAG solver fallback for unit tests and small meshes.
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

  private class TriInfo(
    val bi: Int,
    val ti: Int,
    val p0: QPt,
    val p1: QPt,
    val p2: QPt,
    val ax: Double, val ay: Double, val az: Double,
    val bx: Double, val by: Double, val bz: Double,
    val cx: Double, val cy: Double, val cz: Double,
    val nx: Double, val ny: Double, val nz: Double,
    val cnx: Double, val cny: Double, val cnz: Double,
    val midX: Double, val midY: Double, val midZ: Double,
    val area: Double,
  ) {
    var patchId: Int = -1
    val minX = min(ax, min(bx, cx))
    val minY = min(ay, min(by, cy))
    val minZ = min(az, min(bz, cz))
    val maxX = max(ax, max(bx, cx))
    val maxY = max(ay, max(by, cy))
    val maxZ = max(az, max(bz, cz))
  }

  private class PatchInfo(
    val bi: Int,
    var cnx: Double,
    var cny: Double,
    var cnz: Double,
    var anx: Double,
    var any: Double,
    var anz: Double,
    var cx: Double,
    var cy: Double,
    var cz: Double,
    var totalArea: Double,
    val tris: MutableList<TriInfo> = mutableListOf(),
  )

  private fun qPt(x: Float, y: Float, z: Float, scale: Float = 2000f): QPt =
    QPt((x * scale).roundToInt(), (y * scale).roundToInt(), (z * scale).roundToInt())

  private fun canonicalizeNormal(nx: Double, ny: Double, nz: Double): Triple<Double, Double, Double> {
    val flip = ny < -1e-4 ||
      (abs(ny) <= 1e-4 && nx < -1e-4) ||
      (abs(ny) <= 1e-4 && abs(nx) <= 1e-4 && nz < 0.0)
    return if (flip) Triple(-nx, -ny, -nz) else Triple(nx, ny, nz)
  }

  private fun buildPlaneBasis(
    nx: Double,
    ny: Double,
    nz: Double,
  ): Pair<DoubleArray, DoubleArray> {
    val ux = if (abs(ny) < 0.9) 0.0 else 1.0
    val uy = if (abs(ny) < 0.9) 1.0 else 0.0
    val uz = 0.0
    var e1x = uy * nz - uz * ny
    var e1y = uz * nx - ux * nz
    var e1z = ux * ny - uy * nx
    val l1 = sqrt(e1x * e1x + e1y * e1y + e1z * e1z)
    if (l1 > 1e-12) {
      e1x /= l1; e1y /= l1; e1z /= l1
    }
    val e2x = ny * e1z - nz * e1y
    val e2y = nz * e1x - nx * e1z
    val e2z = nx * e1y - ny * e1x
    return doubleArrayOf(e1x, e1y, e1z) to doubleArrayOf(e2x, e2y, e2z)
  }

  private fun clippedTriangleOverlapArea(
    ax: DoubleArray, ay: DoubleArray,
    bx: DoubleArray, by: DoubleArray,
  ): Double {
    val areaA2 = (ax[1] - ax[0]) * (ay[2] - ay[0]) - (ay[1] - ay[0]) * (ax[2] - ax[0])
    val cx = doubleArrayOf(ax[0], ax[1], ax[2])
    val cy = doubleArrayOf(ay[0], ay[1], ay[2])
    if (areaA2 < 0.0) {
      val tx = cx[1]; cx[1] = cx[2]; cx[2] = tx
      val ty = cy[1]; cy[1] = cy[2]; cy[2] = ty
    }

    val polyX = DoubleArray(12)
    val polyY = DoubleArray(12)
    val nextX = DoubleArray(12)
    val nextY = DoubleArray(12)
    for (i in 0..2) {
      polyX[i] = bx[i]; polyY[i] = by[i]
    }
    var polyN = 3

    for (e in 0..2) {
      if (polyN < 3) return 0.0
      val p0x = cx[e]; val p0y = cy[e]
      val p1x = cx[(e + 1) % 3]; val p1y = cy[(e + 1) % 3]
      val ex = p1x - p0x; val ey = p1y - p0y

      fun inside(qx: Double, qy: Double) = ex * (qy - p0y) - ey * (qx - p0x) >= -1e-9
      fun intersect(sx: Double, sy: Double, dx: Double, dy: Double): Pair<Double, Double> {
        val ds = ex * (sy - p0y) - ey * (sx - p0x)
        val dd = ex * (dy - p0y) - ey * (dx - p0x)
        val denom = ds - dd
        if (abs(denom) < 1e-12) return sx to sy
        val t = ds / denom
        return (sx + t * (dx - sx)) to (sy + t * (dy - sy))
      }

      var outN = 0
      var prevX = polyX[polyN - 1]; var prevY = polyY[polyN - 1]
      var prevIn = inside(prevX, prevY)
      for (i in 0 until polyN) {
        val curX = polyX[i]; val curY = polyY[i]
        val curIn = inside(curX, curY)
        if (curIn) {
          if (!prevIn && outN < 12) {
            val (ix, iy) = intersect(prevX, prevY, curX, curY)
            nextX[outN] = ix; nextY[outN] = iy; outN++
          }
          if (outN < 12) {
            nextX[outN] = curX; nextY[outN] = curY; outN++
          }
        } else if (prevIn && outN < 12) {
          val (ix, iy) = intersect(prevX, prevY, curX, curY)
          nextX[outN] = ix; nextY[outN] = iy; outN++
        }
        prevX = curX; prevY = curY; prevIn = curIn
      }
      polyN = outN
      for (i in 0 until polyN) {
        polyX[i] = nextX[i]; polyY[i] = nextY[i]
      }
    }

    if (polyN < 3) return 0.0
    var s = 0.0
    for (i in 0 until polyN) {
      val j = (i + 1) % polyN
      s += polyX[i] * polyY[j] - polyX[j] * polyY[i]
    }
    return abs(s) * 0.5
  }

  private fun resolveJvmFallback(buckets: List<ResolvableBucket>): ResolutionStats {
    var gMinX = Double.POSITIVE_INFINITY; var gMinY = Double.POSITIVE_INFINITY; var gMinZ = Double.POSITIVE_INFINITY
    var gMaxX = Double.NEGATIVE_INFINITY; var gMaxY = Double.NEGATIVE_INFINITY; var gMaxZ = Double.NEGATIVE_INFINITY
    for (b in buckets) {
      val P = b.positions
      for (v in 0 until b.vertexCount) {
        val x = P[v * 3].toDouble(); val y = P[v * 3 + 1].toDouble(); val z = P[v * 3 + 2].toDouble()
        if (x.isFinite() && y.isFinite() && z.isFinite()) {
          if (x < gMinX) gMinX = x; if (x > gMaxX) gMaxX = x
          if (y < gMinY) gMinY = y; if (y > gMaxY) gMaxY = y
          if (z < gMinZ) gMinZ = z; if (z > gMaxZ) gMaxZ = z
        }
      }
    }
    val sceneSpan = if (gMaxX > gMinX || gMaxY > gMinY || gMaxZ > gMinZ) {
      max(1.0, max(gMaxX - gMinX, max(gMaxY - gMinY, gMaxZ - gMinZ)))
    } else 1.0
    val maxPlaneGap = (sceneSpan * 0.000012).coerceIn(0.004, 0.018)
    val aabbPad = max(0.004, maxPlaneGap * 1.2)
    fun requiredStep(minPatchArea: Double, frontPrio: Int): Double {
      var base = if (sceneSpan > 200.0 && minPatchArea < 12.0) {
        (sceneSpan * 0.0000095).coerceIn(0.005, 0.014)
      } else {
        (sceneSpan * 0.0000105).coerceIn(0.0042, 0.016)
      }
      if (frontPrio >= 3 && base < 0.0055) base = 0.0055
      return base
    }

    val dupSeen = HashMap<DupKey, MutableList<DoubleArray>>()
    val allTris = mutableListOf<TriInfo>()
    val keepFlags = Array(buckets.size) { b -> BooleanArray(buckets[b].indexCount / 3) { true } }
    val bucketAreas = DoubleArray(buckets.size)
    var removedDupes = 0

    for (bi in buckets.indices) {
      val b = buckets[bi]
      val T = b.indexCount / 3
      val P = b.positions
      val Id = b.indices
      for (t in 0 until T) {
        val i0 = Id[t * 3]; val i1 = Id[t * 3 + 1]; val i2 = Id[t * 3 + 2]
        if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= b.vertexCount || i1 >= b.vertexCount || i2 >= b.vertexCount) {
          keepFlags[bi][t] = false
          continue
        }
        val ax = P[i0 * 3].toDouble(); val ay = P[i0 * 3 + 1].toDouble(); val az = P[i0 * 3 + 2].toDouble()
        val bx = P[i1 * 3].toDouble(); val by = P[i1 * 3 + 1].toDouble(); val bz = P[i1 * 3 + 2].toDouble()
        val cx = P[i2 * 3].toDouble(); val cy = P[i2 * 3 + 1].toDouble(); val cz = P[i2 * 3 + 2].toDouble()
        val ux = bx - ax; val uy = by - ay; val uz = bz - az
        val vx = cx - ax; val vy = cy - ay; val vz = cz - az
        val crx = uy * vz - uz * vy; val cry = uz * vx - ux * vz; val crz = ux * vy - uy * vx
        val ls = crx * crx + cry * cry + crz * crz
        if (ls < 1e-14) { keepFlags[bi][t] = false; continue }
        val area = 0.5 * sqrt(ls)
        val invL = 0.5 / area
        val nx = crx * invL; val ny = cry * invL; val nz = crz * invL

        val qa = qPt(ax.toFloat(), ay.toFloat(), az.toFloat())
        val qb = qPt(bx.toFloat(), by.toFloat(), bz.toFloat())
        val qc = qPt(cx.toFloat(), cy.toFloat(), cz.toFloat())
        val sorted = arrayOf(qa, qb, qc).also { it.sort() }
        val dk = DupKey(bi, sorted[0], sorted[1], sorted[2])
        val list = dupSeen.getOrPut(dk) { mutableListOf() }
        val isDup = list.any { pn ->
          val nd = nx * pn[0] + ny * pn[1] + nz * pn[2]
          nd > 0.96 || (b.doubleSided && nd < -0.96)
        }
        if (isDup) {
          keepFlags[bi][t] = false
          removedDupes++
          continue
        }
        list.add(doubleArrayOf(nx, ny, nz))
        bucketAreas[bi] += area
        val (cnx, cny, cnz) = canonicalizeNormal(nx, ny, nz)
        allTris.add(
          TriInfo(
            bi, t,
            qPt(ax.toFloat(), ay.toFloat(), az.toFloat(), 2500f),
            qPt(bx.toFloat(), by.toFloat(), bz.toFloat(), 2500f),
            qPt(cx.toFloat(), cy.toFloat(), cz.toFloat(), 2500f),
            ax, ay, az, bx, by, bz, cx, cy, cz,
            nx, ny, nz, cnx, cny, cnz,
            (ax + bx + cx) / 3.0, (ay + by + cy) / 3.0, (az + bz + cz) / 3.0,
            area,
          ),
        )
      }
    }

    val numTris = allTris.size
    val parent = IntArray(numTris) { it }
    fun find(x0: Int): Int {
      var x = x0
      while (parent[x] != x) {
        parent[x] = parent[parent[x]]
        x = parent[x]
      }
      return x
    }
    fun union(a: Int, b: Int) {
      val ra = find(a); val rb = find(b)
      if (ra != rb) {
        if (ra < rb) parent[rb] = ra else parent[ra] = rb
      }
    }

    // Group connected coplanar triangles into rigid patches per bucket.
    val posToTrisByBucket = Array(buckets.size) { HashMap<QPt, MutableList<Int>>() }
    for (gi in 0 until numTris) {
      val tr = allTris[gi]
      val map = posToTrisByBucket[tr.bi]
      map.getOrPut(tr.p0) { mutableListOf() }.add(gi)
      map.getOrPut(tr.p1) { mutableListOf() }.add(gi)
      map.getOrPut(tr.p2) { mutableListOf() }.add(gi)
    }
    for (map in posToTrisByBucket) {
      for (incident in map.values) {
        if (incident.size <= 1) continue
        val reps = IntArray(8)
        var repCount = 0
        for (gi in incident) {
          val tr = allTris[gi]
          var matched = false
          for (r in 0 until repCount) {
            val rep = allTris[reps[r]]
            val nd = tr.nx * rep.nx + tr.ny * rep.ny + tr.nz * rep.nz
            val gap = abs(tr.nx * (tr.midX - rep.midX) + tr.ny * (tr.midY - rep.midY) + tr.nz * (tr.midZ - rep.midZ))
            if (nd >= 0.995 && gap <= 0.002) {
              union(reps[r], gi)
              matched = true
              break
            }
          }
          if (!matched && repCount < 8) {
            reps[repCount++] = gi
          }
        }
      }
    }

    val rootToPatch = HashMap<Int, Int>()
    val patches = mutableListOf<PatchInfo>()
    val patchNormSum = mutableListOf<DoubleArray>()
    val patchTrueNormSum = mutableListOf<DoubleArray>()
    val patchCenSum = mutableListOf<DoubleArray>()
    for (gi in 0 until numTris) {
      val tr = allTris[gi]
      val root = find(gi)
      val pid = rootToPatch.getOrPut(root) {
        val id = patches.size
        patches.add(PatchInfo(tr.bi, tr.cnx, tr.cny, tr.cnz, tr.nx, tr.ny, tr.nz, 0.0, 0.0, 0.0, 0.0))
        patchNormSum.add(DoubleArray(3))
        patchTrueNormSum.add(DoubleArray(3))
        patchCenSum.add(DoubleArray(3))
        id
      }
      tr.patchId = pid
      val p = patches[pid]
      val w = max(tr.area, 1e-8)
      p.totalArea += tr.area
      p.tris.add(tr)
      val sign = if (tr.cnx * p.cnx + tr.cny * p.cny + tr.cnz * p.cnz >= 0.0) 1.0 else -1.0
      patchNormSum[pid][0] += tr.cnx * sign * w
      patchNormSum[pid][1] += tr.cny * sign * w
      patchNormSum[pid][2] += tr.cnz * sign * w
      patchTrueNormSum[pid][0] += tr.nx * w
      patchTrueNormSum[pid][1] += tr.ny * w
      patchTrueNormSum[pid][2] += tr.nz * w
      patchCenSum[pid][0] += tr.midX * w
      patchCenSum[pid][1] += tr.midY * w
      patchCenSum[pid][2] += tr.midZ * w
    }
    for (pid in patches.indices) {
      val p = patches[pid]
      val ns = patchNormSum[pid]
      val nl = sqrt(ns[0] * ns[0] + ns[1] * ns[1] + ns[2] * ns[2])
      if (nl > 1e-12) {
        val (cnx, cny, cnz) = canonicalizeNormal(ns[0] / nl, ns[1] / nl, ns[2] / nl)
        p.cnx = cnx; p.cny = cny; p.cnz = cnz
      }
      val tns = patchTrueNormSum[pid]
      val tnl = sqrt(tns[0] * tns[0] + tns[1] * tns[1] + tns[2] * tns[2])
      if (tnl > 1e-12) {
        p.anx = tns[0] / tnl; p.any = tns[1] / tnl; p.anz = tns[2] / tnl
      } else {
        p.anx = p.cnx; p.any = p.cny; p.anz = p.cnz
      }
      val invW = 1.0 / max(p.totalArea, 1e-8)
      p.cx = patchCenSum[pid][0] * invW
      p.cy = patchCenSum[pid][1] * invW
      p.cz = patchCenSum[pid][2] * invW
    }

    // Detect conflicting patch pairs via 2D overlap clipping.
    val seenEdges = HashSet<Long>()
    val adj = Array(patches.size) { mutableListOf<Int>() }
    val a2dx = DoubleArray(3); val a2dy = DoubleArray(3)
    val b2dx = DoubleArray(3); val b2dy = DoubleArray(3)

    for (i in 0 until numTris) {
      val a = allTris[i]
      for (j in i + 1 until numTris) {
        val b = allTris[j]
        if (a.patchId == b.patchId) continue
        if (a.maxX + aabbPad < b.minX || b.maxX + aabbPad < a.minX) continue
        if (a.maxY + aabbPad < b.minY || b.maxY + aabbPad < a.minY) continue
        if (a.maxZ + aabbPad < b.minZ || b.maxZ + aabbPad < a.minZ) continue

        val nd = a.nx * b.nx + a.ny * b.ny + a.nz * b.nz
        val sameNormal = nd >= 0.985
        val oppDoubleSided = nd <= -0.985 && (buckets[a.bi].doubleSided || buckets[b.bi].doubleSided)
        if (!sameNormal && !oppDoubleSided) continue

        val gap = abs(a.cnx * (b.midX - a.midX) + a.cny * (b.midY - a.midY) + a.cnz * (b.midZ - a.midZ))
        if (gap > maxPlaneGap) continue

        if (a.bi == b.bi && (a.p0 == b.p0 || a.p0 == b.p1 || a.p0 == b.p2 ||
            a.p1 == b.p0 || a.p1 == b.p1 || a.p1 == b.p2 ||
            a.p2 == b.p0 || a.p2 == b.p1 || a.p2 == b.p2)
        ) {
          continue
        }

        val (e1, e2) = buildPlaneBasis(a.cnx, a.cny, a.cnz)
        a2dx[0] = (a.ax - a.midX) * e1[0] + (a.ay - a.midY) * e1[1] + (a.az - a.midZ) * e1[2]
        a2dy[0] = (a.ax - a.midX) * e2[0] + (a.ay - a.midY) * e2[1] + (a.az - a.midZ) * e2[2]
        a2dx[1] = (a.bx - a.midX) * e1[0] + (a.by - a.midY) * e1[1] + (a.bz - a.midZ) * e1[2]
        a2dy[1] = (a.bx - a.midX) * e2[0] + (a.by - a.midY) * e2[1] + (a.bz - a.midZ) * e2[2]
        a2dx[2] = (a.cx - a.midX) * e1[0] + (a.cy - a.midY) * e1[1] + (a.cz - a.midZ) * e1[2]
        a2dy[2] = (a.cx - a.midX) * e2[0] + (a.cy - a.midY) * e2[1] + (a.cz - a.midZ) * e2[2]

        b2dx[0] = (b.ax - a.midX) * e1[0] + (b.ay - a.midY) * e1[1] + (b.az - a.midZ) * e1[2]
        b2dy[0] = (b.ax - a.midX) * e2[0] + (b.ay - a.midY) * e2[1] + (b.az - a.midZ) * e2[2]
        b2dx[1] = (b.bx - a.midX) * e1[0] + (b.by - a.midY) * e1[1] + (b.bz - a.midZ) * e1[2]
        b2dy[1] = (b.bx - a.midX) * e2[0] + (b.by - a.midY) * e2[1] + (b.bz - a.midZ) * e2[2]
        b2dx[2] = (b.cx - a.midX) * e1[0] + (b.cy - a.midY) * e1[1] + (b.cz - a.midZ) * e1[2]
        b2dy[2] = (b.cx - a.midX) * e2[0] + (b.cy - a.midY) * e2[1] + (b.cz - a.midZ) * e2[2]

        val ovArea = clippedTriangleOverlapArea(a2dx, a2dy, b2dx, b2dy)
        val minA = min(a.area, b.area)
        if (ovArea < 1e-4 || (ovArea < 0.05 && ovArea < minA * 0.03)) continue

        val u = min(a.patchId, b.patchId)
        val v = max(a.patchId, b.patchId)
        val key = (u.toLong() shl 32) or (v.toLong() and 0xFFFFFFFFL)
        if (seenEdges.add(key)) {
          adj[u].add(v)
          adj[v].add(u)
        }
      }
    }

    // Connected-component DAG topological layering & rigid patch shifts.
    val shiftByKey = Array(buckets.size) { HashMap<QPt, DoubleArray>() }
    val visited = BooleanArray(patches.size)
    val posInComp = IntArray(patches.size) { -1 }

    for (startP in patches.indices) {
      if (adj[startP].isEmpty() || visited[startP]) continue
      val comp = mutableListOf<Int>()
      val queue = ArrayDeque<Int>()
      visited[startP] = true
      queue.add(startP)
      while (queue.isNotEmpty()) {
        val u = queue.removeFirst()
        comp.add(u)
        for (v in adj[u]) {
          if (!visited[v]) {
            visited[v] = true
            queue.add(v)
          }
        }
      }
      if (comp.size < 2) continue

      var largestP = comp[0]
      for (p in comp) {
        if (patches[p].totalArea > patches[largestP].totalArea) largestP = p
      }
      val useCanon = abs(patches[largestP].cny) > 0.9
      val cnx = if (useCanon) patches[largestP].cnx else patches[largestP].anx
      val cny = if (useCanon) patches[largestP].cny else patches[largestP].any
      val cnz = if (useCanon) patches[largestP].cnz else patches[largestP].anz

      var minD = Double.POSITIVE_INFINITY
      var maxD = Double.NEGATIVE_INFINITY
      for (p in comp) {
        val d = cnx * patches[p].cx + cny * patches[p].cy + cnz * patches[p].cz
        if (d < minD) minD = d
        if (d > maxD) maxD = d
      }
      val preserveOrder = (maxD - minD) > 0.0025

      val sortedComp = comp.sortedWith { pa, pb ->
        val a = patches[pa]; val b = patches[pb]
        if (preserveOrder) {
          val da = ((cnx * a.cx + cny * a.cy + cnz * a.cz) / 0.002).roundToLong()
          val db = ((cnx * b.cx + cny * b.cy + cnz * b.cz) / 0.002).roundToLong()
          if (da != db) return@sortedWith da.compareTo(db)
        }
        val prioCmp = buckets[a.bi].priority.compareTo(buckets[b.bi].priority)
        if (prioCmp != 0) return@sortedWith prioCmp
        val bAreaA = -(bucketAreas[a.bi] * 1000.0).roundToLong()
        val bAreaB = -(bucketAreas[b.bi] * 1000.0).roundToLong()
        if (bAreaA != bAreaB) return@sortedWith bAreaA.compareTo(bAreaB)
        if (a.bi != b.bi) return@sortedWith a.bi.compareTo(b.bi)
        val pAreaA = -(a.totalArea * 10000.0).roundToLong()
        val pAreaB = -(b.totalArea * 10000.0).roundToLong()
        if (pAreaA != pAreaB) return@sortedWith pAreaA.compareTo(pAreaB)
        val cxa = (a.cx * 100.0).roundToLong(); val cxb = (b.cx * 100.0).roundToLong()
        if (cxa != cxb) return@sortedWith cxa.compareTo(cxb)
        val cya = (a.cy * 100.0).roundToLong(); val cyb = (b.cy * 100.0).roundToLong()
        if (cya != cyb) return@sortedWith cya.compareTo(cyb)
        val cza = (a.cz * 100.0).roundToLong(); val czb = (b.cz * 100.0).roundToLong()
        if (cza != czb) return@sortedWith cza.compareTo(czb)
        pa.compareTo(pb)
      }

      val M = sortedComp.size
      val patchLayer = IntArray(M)
      var compStep = 0.0042
      for (idx in 0 until M) {
        posInComp[sortedComp[idx]] = idx
      }

      val forbidden = HashSet<Int>()
      for (uIdx in 0 until M) {
        val u = sortedComp[uIdx]
        var minLayer = 0
        forbidden.clear()
        for (v in adj[u]) {
          val vIdx = posInComp[v]
          if (vIdx < 0 || vIdx >= uIdx) continue
          val minA = min(patches[u].totalArea, patches[v].totalArea)
          val frontPrio = max(buckets[patches[u].bi].priority, buckets[patches[v].bi].priority)
          compStep = max(compStep, requiredStep(minA, frontPrio))

          val origU = cnx * patches[u].cx + cny * patches[u].cy + cnz * patches[u].cz
          val origV = cnx * patches[v].cx + cny * patches[v].cy + cnz * patches[v].cz
          val mustBeAbove = (preserveOrder && origV + 0.0025 < origU) ||
            (buckets[patches[v].bi].priority < buckets[patches[u].bi].priority)
          if (mustBeAbove) {
            minLayer = max(minLayer, patchLayer[vIdx] + 1)
          } else {
            forbidden.add(patchLayer[vIdx])
          }
        }
        var chosen = minLayer
        while (chosen in forbidden) chosen++
        patchLayer[uIdx] = chosen
      }

      var anchorIdx = 0
      for (idx in 1 until M) {
        val candL0 = patchLayer[idx] == 0
        val bestL0 = patchLayer[anchorIdx] == 0
        if (candL0 != bestL0) {
          if (candL0) anchorIdx = idx
        } else if (patches[sortedComp[idx]].totalArea > patches[sortedComp[anchorIdx]].totalArea) {
          anchorIdx = idx
        }
      }
      val anchorOrigD = cnx * patches[sortedComp[anchorIdx]].cx +
        cny * patches[sortedComp[anchorIdx]].cy +
        cnz * patches[sortedComp[anchorIdx]].cz
      val baseD = anchorOrigD - patchLayer[anchorIdx].toDouble() * compStep

      for (idx in 0 until M) {
        val p = sortedComp[idx]
        posInComp[p] = -1
        val origD = cnx * patches[p].cx + cny * patches[p].cy + cnz * patches[p].cz
        val targetD = baseD + patchLayer[idx].toDouble() * compStep
        val shift = (targetD - origD).coerceIn(-0.09, 0.09)
        if (abs(shift) <= 1e-6) continue
        val patch = patches[p]
        val map = shiftByKey[patch.bi]
        val seenPids = HashSet<QPt>()
        for (tr in patch.tris) {
          for (qp in arrayOf(tr.p0, tr.p1, tr.p2)) {
            if (!seenPids.add(qp)) continue
            val delta = map.getOrPut(qp) { DoubleArray(3) }
            val curProj = delta[0] * cnx + delta[1] * cny + delta[2] * cnz
            if (abs(shift) > abs(curProj)) {
              val addS = shift - curProj
              delta[0] += cnx * addS
              delta[1] += cny * addS
              delta[2] += cnz * addS
            }
          }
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
          P[v * 3] += delta[0].toFloat()
          P[v * 3 + 1] += delta[1].toFloat()
          P[v * 3 + 2] += delta[2].toFloat()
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
