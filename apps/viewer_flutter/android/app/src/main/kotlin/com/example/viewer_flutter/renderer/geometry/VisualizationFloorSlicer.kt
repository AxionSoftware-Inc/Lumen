package com.example.viewer_flutter.renderer.geometry

import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Smart geometric floor slicer for unseparated architectural GLB models.
 *
 * Uses exact Sutherland-Hodgman triangle-plane clipping along Y-axis floor
 * planes so continuous walls, columns, and glazing are cleanly split into
 * `Floor_01..Floor_N` nodes with interpolated normals/UVs and preserved materials.
 */
internal object VisualizationFloorSlicer {
  private const val GLB_MAGIC = 0x46546C67
  private const val CHUNK_JSON = 0x4E4F534A
  private const val CHUNK_BIN = 0x004E4942

  fun sliceIntoFloorsIfNeeded(
    source: ByteBuffer,
    targetFloors: Int = 8,
    outFloorAnchors: MutableMap<String, FloatArray>? = null,
  ): ByteBuffer {
    val startNs = System.nanoTime()
    val data = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
    data.rewind()
    if (data.remaining() < 28) return source
    if (data.getInt(0) != GLB_MAGIC || data.getInt(4) != 2) return source
    val jsonLen = data.getInt(12)
    if (jsonLen <= 0 || 20 + jsonLen + 8 > data.limit() || data.getInt(16) != CHUNK_JSON) return source
    val jsonBytes = ByteArray(jsonLen)
    data.position(20)
    data.get(jsonBytes)
    if (data.getInt(20 + jsonLen + 4) != CHUNK_BIN) return source
    val binLen = data.getInt(20 + jsonLen)
    val binStart = 20 + jsonLen + 8
    if (binLen <= 0 || binStart + binLen > data.limit()) return source

    val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    if ((root.optJSONArray("animations")?.length() ?: 0) > 0) return source
    if ((root.optJSONArray("skins")?.length() ?: 0) > 0) return source
    val extUsed = root.optJSONArray("extensionsUsed")
    for (i in 0 until (extUsed?.length() ?: 0)) {
      val ext = extUsed?.optString(i).orEmpty()
      if (ext == "KHR_draco_mesh_compression" || ext == "EXT_meshopt_compression") return source
    }

    val meshes = root.optJSONArray("meshes") ?: return source
    val nodes = root.optJSONArray("nodes") ?: return source
    val accessors = root.optJSONArray("accessors") ?: return source
    val bufferViews = root.optJSONArray("bufferViews") ?: return source

    // Skip if model already has explicit floor/level hierarchy.
    for (i in 0 until nodes.length()) {
      val name = nodes.optJSONObject(i)?.optString("name").orEmpty().lowercase()
      if (name.startsWith("floor_") || name.startsWith("level_") ||
        name.startsWith("qavat_") || name.startsWith("etaj_")
      ) {
        return source
      }
    }

    val sceneIdx = root.optInt("scene", 0)
    val rootNodes = root.optJSONArray("scenes")?.optJSONObject(sceneIdx)?.optJSONArray("nodes") ?: return source

    data class MeshInst(val meshIndex: Int, val world: FloatArray)
    val instances = mutableListOf<MeshInst>()
    fun traverse(nodeIdx: Int, parent: FloatArray) {
      val node = nodes.optJSONObject(nodeIdx) ?: return
      val world = mulMat4(parent, nodeMatrix(node))
      val mIdx = node.optInt("mesh", -1)
      if (mIdx >= 0 && mIdx < meshes.length()) instances.add(MeshInst(mIdx, world))
      val children = node.optJSONArray("children") ?: return
      for (i in 0 until children.length()) traverse(children.optInt(i, -1), world)
    }
    val identity = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
    for (i in 0 until rootNodes.length()) traverse(rootNodes.optInt(i, -1), identity)
    if (instances.isEmpty()) return source

    data class AccInfo(val offset: Int, val stride: Int, val count: Int, val compType: Int)
    fun accInfo(idx: Int, expectedType: String): AccInfo? {
      if (idx < 0 || idx >= accessors.length()) return null
      val acc = accessors.getJSONObject(idx)
      if (acc.has("sparse") || acc.optString("type") != expectedType) return null
      val bvIdx = acc.optInt("bufferView", -1)
      if (bvIdx < 0 || bvIdx >= bufferViews.length()) return null
      val bv = bufferViews.getJSONObject(bvIdx)
      if (bv.optInt("buffer", 0) != 0) return null
      val compType = acc.optInt("componentType")
      val elemCount = when (expectedType) {
        "SCALAR" -> 1; "VEC2" -> 2; "VEC3" -> 3; else -> return null
      }
      val compSize = when (compType) {
        5121 -> 1; 5123 -> 2; 5125, 5126 -> 4; else -> return null
      }
      val packed = elemCount * compSize
      val stride = bv.optInt("byteStride", packed)
      val count = acc.optInt("count", 0)
      if (count <= 0 || stride < packed) return null
      return AccInfo(binStart + bv.optInt("byteOffset", 0) + acc.optInt("byteOffset", 0), stride, count, compType)
    }

    // Quick O(primitives) triangle budget check to avoid JVM heap OOM on 300MB+ single-mesh exports.
    var estimatedTris = 0L
    for (inst in instances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        val idxAccIdx = prim.optInt("indices", -1)
        if (idxAccIdx in 0 until accessors.length()) {
          estimatedTris += accessors.optJSONObject(idxAccIdx)?.optInt("count", 0)?.div(3) ?: 0
        } else {
          val posIdx = prim.optJSONObject("attributes")?.optInt("POSITION", -1) ?: -1
          if (posIdx in 0 until accessors.length()) {
            estimatedTris += accessors.optJSONObject(posIdx)?.optInt("count", 0)?.div(3) ?: 0
          }
        }
      }
    }
    if (estimatedTris > 2_000_000L) {
      Log.i("LumenSample", "Smart floor slicer skipped for ultra-dense model ($estimatedTris tris)")
      return source
    }

    // Universal city-scale guard (replaces hardcoded modelKey checks): skip single-building
    // horizontal floor slicing when the footprint spans > 220m in XZ.
    var sMinX = Float.POSITIVE_INFINITY; var sMaxX = Float.NEGATIVE_INFINITY
    var sMinZ = Float.POSITIVE_INFINITY; var sMaxZ = Float.NEGATIVE_INFINITY
    for (inst in instances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      val m = inst.world
      for (p in 0 until prims.length()) {
        val posIdx = prims.optJSONObject(p)?.optJSONObject("attributes")?.optInt("POSITION", -1) ?: -1
        val acc = if (posIdx in 0 until accessors.length()) accessors.optJSONObject(posIdx) else null
        val mn = acc?.optJSONArray("min")
        val mx = acc?.optJSONArray("max")
        if (mn != null && mx != null && mn.length() >= 3 && mx.length() >= 3) {
          for (cx in 0..1) {
            val x = (if (cx == 0) mn.optDouble(0, 0.0) else mx.optDouble(0, 0.0)).toFloat()
            for (cy in 0..1) {
              val y = (if (cy == 0) mn.optDouble(1, 0.0) else mx.optDouble(1, 0.0)).toFloat()
              for (cz in 0..1) {
                val z = (if (cz == 0) mn.optDouble(2, 0.0) else mx.optDouble(2, 0.0)).toFloat()
                val wx = m[0] * x + m[4] * y + m[8] * z + m[12]
                val wz = m[2] * x + m[6] * y + m[10] * z + m[14]
                if (wx < sMinX) sMinX = wx; if (wx > sMaxX) sMaxX = wx
                if (wz < sMinZ) sMinZ = wz; if (wz > sMaxZ) sMaxZ = wz
              }
            }
          }
        }
      }
    }
    if (sMinX.isFinite() && max(sMaxX - sMinX, sMaxZ - sMinZ) > 220f) {
      Log.i("LumenSample", "Smart floor slicer skipped for wide site span (${max(sMaxX - sMinX, sMaxZ - sMinZ).toInt()}m)")
      return source
    }

    // Extract all triangles in world space grouped by material index, and find global Y bounds.
    data class TriData(
      val matIdx: Int,
      // 3 vertices * 8 floats: px, py, pz, nx, ny, nz, u, v
      val v: FloatArray,
    )
    val allTris = mutableListOf<TriData>()
    var gMinY = Float.POSITIVE_INFINITY
    var gMaxY = Float.NEGATIVE_INFINITY

    for (inst in instances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      val m = inst.world
      val nm = normalMatrix3(m)
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: return source
        if (prim.optInt("mode", 4) != 4) return source
        val attrs = prim.optJSONObject("attributes") ?: return source
        val posAcc = accInfo(attrs.optInt("POSITION", -1), "VEC3") ?: return source
        val normAcc = accInfo(attrs.optInt("NORMAL", -1), "VEC3")
        val uvAcc = accInfo(attrs.optInt("TEXCOORD_0", -1), "VEC2")
        val matIdx = prim.optInt("material", -1)

        val vPos = FloatArray(posAcc.count * 3)
        val vNorm = FloatArray(posAcc.count * 3)
        val vUv = FloatArray(posAcc.count * 2)
        for (i in 0 until posAcc.count) {
          val pOff = posAcc.offset + i * posAcc.stride
          val lx = data.getFloat(pOff); val ly = data.getFloat(pOff + 4); val lz = data.getFloat(pOff + 8)
          val wx = m[0] * lx + m[4] * ly + m[8] * lz + m[12]
          val wy = m[1] * lx + m[5] * ly + m[9] * lz + m[13]
          val wz = m[2] * lx + m[6] * ly + m[10] * lz + m[14]
          vPos[i * 3] = wx; vPos[i * 3 + 1] = wy; vPos[i * 3 + 2] = wz
          if (wy < gMinY) gMinY = wy
          if (wy > gMaxY) gMaxY = wy

          if (normAcc != null) {
            val nOff = normAcc.offset + i * normAcc.stride
            val nx = data.getFloat(nOff); val ny = data.getFloat(nOff + 4); val nz = data.getFloat(nOff + 8)
            var wnx = nm[0] * nx + nm[3] * ny + nm[6] * nz
            var wny = nm[1] * nx + nm[4] * ny + nm[7] * nz
            var wnz = nm[2] * nx + nm[5] * ny + nm[8] * nz
            val len = sqrt(wnx * wnx + wny * wny + wnz * wnz)
            if (len > 1e-6f) { wnx /= len; wny /= len; wnz /= len } else { wnx = 0f; wny = 1f; wnz = 0f }
            vNorm[i * 3] = wnx; vNorm[i * 3 + 1] = wny; vNorm[i * 3 + 2] = wnz
          } else {
            vNorm[i * 3] = 0f; vNorm[i * 3 + 1] = 1f; vNorm[i * 3 + 2] = 0f
          }

          if (uvAcc != null) {
            val uOff = uvAcc.offset + i * uvAcc.stride
            when (uvAcc.compType) {
              5126 -> { vUv[i * 2] = data.getFloat(uOff); vUv[i * 2 + 1] = data.getFloat(uOff + 4) }
              5121 -> { vUv[i * 2] = (data.get(uOff).toInt() and 0xFF) / 255f; vUv[i * 2 + 1] = (data.get(uOff + 1).toInt() and 0xFF) / 255f }
              5123 -> { vUv[i * 2] = (data.getShort(uOff).toInt() and 0xFFFF) / 65535f; vUv[i * 2 + 1] = (data.getShort(uOff + 2).toInt() and 0xFFFF) / 65535f }
            }
          }
        }

        val idxAccIdx = prim.optInt("indices", -1)
        val indices: IntArray
        if (idxAccIdx >= 0) {
          val iAcc = accInfo(idxAccIdx, "SCALAR") ?: return source
          indices = IntArray(iAcc.count) { idx ->
            val off = iAcc.offset + idx * iAcc.stride
            when (iAcc.compType) {
              5121 -> data.get(off).toInt() and 0xFF
              5123 -> data.getShort(off).toInt() and 0xFFFF
              5125 -> data.getInt(off)
              else -> 0
            }
          }
        } else {
          indices = IntArray(posAcc.count) { it }
        }

        var t = 0
        while (t + 2 < indices.size) {
          val i0 = indices[t]; val i1 = indices[t + 1]; val i2 = indices[t + 2]
          t += 3
          if (i0 == i1 || i1 == i2 || i0 == i2) continue
          val tri = FloatArray(24)
          val ids = intArrayOf(i0, i1, i2)
          for (k in 0..2) {
            val vi = ids[k]
            tri[k * 8] = vPos[vi * 3]; tri[k * 8 + 1] = vPos[vi * 3 + 1]; tri[k * 8 + 2] = vPos[vi * 3 + 2]
            tri[k * 8 + 3] = vNorm[vi * 3]; tri[k * 8 + 4] = vNorm[vi * 3 + 1]; tri[k * 8 + 5] = vNorm[vi * 3 + 2]
            tri[k * 8 + 6] = vUv[vi * 2]; tri[k * 8 + 7] = vUv[vi * 2 + 1]
          }
          allTris.add(TriData(matIdx, tri))
        }
      }
    }

    val totalH = gMaxY - gMinY
    if (allTris.isEmpty() || totalH < 2.0f) return source
    val floors = targetFloors.coerceIn(3, 14)
    val floorH = totalH / floors

    // Slice triangles into floor buckets using Sutherland-Hodgman plane clipping.
    // floorBuckets[floorIdx][matIdx] -> list of vertex floats (24 floats per tri)
    val floorBuckets = Array(floors) { linkedMapOf<Int, MutableList<FloatArray>>() }

    fun clipPolyAboveOrBelow(poly: List<FloatArray>, yPlane: Float, keepAbove: Boolean): List<FloatArray> {
      if (poly.isEmpty()) return emptyList()
      val out = ArrayList<FloatArray>(poly.size + 1)
      var prev = poly.last()
      var prevInside = if (keepAbove) prev[1] >= yPlane - 1e-4f else prev[1] <= yPlane + 1e-4f
      for (curr in poly) {
        val currInside = if (keepAbove) curr[1] >= yPlane - 1e-4f else curr[1] <= yPlane + 1e-4f
        if (currInside != prevInside) {
          val denom = curr[1] - prev[1]
          val alpha = if (abs(denom) > 1e-7f) ((yPlane - prev[1]) / denom).coerceIn(0f, 1f) else 0f
          val inter = FloatArray(8) { idx -> prev[idx] + (curr[idx] - prev[idx]) * alpha }
          inter[1] = yPlane
          out.add(inter)
        }
        if (currInside) out.add(curr)
        prev = curr
        prevInside = currInside
      }
      return out
    }

    for (td in allTris) {
      val v0 = td.v.copyOfRange(0, 8)
      val v1 = td.v.copyOfRange(8, 16)
      val v2 = td.v.copyOfRange(16, 24)
      val tMinY = min(v0[1], min(v1[1], v2[1]))
      val tMaxY = max(v0[1], max(v1[1], v2[1]))
      val fStart = ((tMinY - gMinY) / floorH).toInt().coerceIn(0, floors - 1)
      val fEnd = ((tMaxY - gMinY) / floorH).toInt().coerceIn(0, floors - 1)

      if (fStart == fEnd) {
        floorBuckets[fStart].getOrPut(td.matIdx) { mutableListOf() }.add(td.v)
      } else {
        var remaining: List<FloatArray> = listOf(v0, v1, v2)
        for (f in fStart..fEnd) {
          if (remaining.size < 3) break
          val cutTop = gMinY + (f + 1) * floorH
          val piece = if (f < fEnd) clipPolyAboveOrBelow(remaining, cutTop, keepAbove = false) else remaining
          if (piece.size >= 3) {
            val bucket = floorBuckets[f].getOrPut(td.matIdx) { mutableListOf() }
            for (k in 1 until piece.size - 1) {
              val tri = FloatArray(24)
              System.arraycopy(piece[0], 0, tri, 0, 8)
              System.arraycopy(piece[k], 0, tri, 8, 8)
              System.arraycopy(piece[k + 1], 0, tri, 16, 8)
              bucket.add(tri)
            }
          }
          if (f < fEnd) {
            remaining = clipPolyAboveOrBelow(remaining, cutTop, keepAbove = true)
          }
        }
      }
    }

    // Rebuild GLB with Floor_01..Floor_N nodes.
    val outBin = ByteArrayOutputStream(binLen + 65536)
    val newBufferViews = JSONArray()
    val newAccessors = JSONArray()
    fun appendAlignedBin(bytes: ByteArray, target: Int? = null): Int {
      while (outBin.size() % 4 != 0) outBin.write(0)
      val offset = outBin.size()
      outBin.write(bytes)
      val bv = JSONObject().put("buffer", 0).put("byteOffset", offset).put("byteLength", bytes.size)
      if (target != null) bv.put("target", target)
      val idx = newBufferViews.length()
      newBufferViews.put(bv)
      return idx
    }

    val images = root.optJSONArray("images")
    val copiedImageBvs = mutableMapOf<Int, Int>()
    if (images != null) {
      for (i in 0 until images.length()) {
        val img = images.optJSONObject(i) ?: continue
        val origBvIdx = img.optInt("bufferView", -1)
        if (origBvIdx >= 0 && origBvIdx < bufferViews.length()) {
          val newBvIdx = copiedImageBvs.getOrPut(origBvIdx) {
            val origBv = bufferViews.getJSONObject(origBvIdx)
            val imgBytes = ByteArray(origBv.optInt("byteLength", 0))
            data.position(binStart + origBv.optInt("byteOffset", 0))
            data.get(imgBytes)
            appendAlignedBin(imgBytes)
          }
          img.put("bufferView", newBvIdx)
        }
      }
    }

    val newMeshes = JSONArray()
    val newNodes = JSONArray()
    val newSceneNodes = JSONArray()
    var totalRawVerts = 0L
    var totalWeldedVerts = 0L

    for (f in 0 until floors) {
      val byMat = floorBuckets[f]
      if (byMat.isEmpty()) continue
      val floorName = "Floor_${(f + 1).toString().padStart(2, '0')}"
      val primsArr = JSONArray()

      var fMinX = Float.POSITIVE_INFINITY; var fMaxX = Float.NEGATIVE_INFINITY
      var fMinZ = Float.POSITIVE_INFINITY; var fMaxZ = Float.NEGATIVE_INFINITY
      for ((_, tris) in byMat) {
        for (tri in tris) {
          for (k in 0..2) {
            val px = tri[k * 8]
            val pz = tri[k * 8 + 2]
            if (px < fMinX) fMinX = px; if (px > fMaxX) fMaxX = px
            if (pz < fMinZ) fMinZ = pz; if (pz > fMaxZ) fMaxZ = pz
          }
        }
      }
      if (fMaxX > fMinX && fMaxZ > fMinZ) {
        val grid = 24
        val counts = FloatArray(grid * grid)
        val spanX = fMaxX - fMinX
        val spanZ = fMaxZ - fMinZ
        for ((_, tris) in byMat) {
          for (tri in tris) {
            val cx = (tri[0] + tri[8] + tri[16]) / 3f
            val cz = (tri[2] + tri[10] + tri[18]) / 3f
            val gx = (((cx - fMinX) / spanX) * (grid - 1)).toInt().coerceIn(0, grid - 1)
            val gz = (((cz - fMinZ) / spanZ) * (grid - 1)).toInt().coerceIn(0, grid - 1)
            // Prefer horizontal slab triangles slightly so we land on an interior floorplate.
            val weight = if (kotlin.math.abs(tri[4]) > 0.6f) 2.5f else 1.0f
            counts[gz * grid + gx] += weight
          }
        }
        var bestScore = -1f
        var bestGx = grid / 2
        var bestGz = grid / 2
        for (gz in 1 until grid - 1) {
          for (gx in 1 until grid - 1) {
            var sum = 0f
            for (dz in -1..1) {
              for (dx in -1..1) {
                sum += counts[(gz + dz) * grid + (gx + dx)]
              }
            }
            if (sum > bestScore) {
              bestScore = sum
              bestGx = gx
              bestGz = gz
            }
          }
        }
        val anchorX = fMinX + ((bestGx + 0.5f) / grid) * spanX
        val anchorZ = fMinZ + ((bestGz + 0.5f) / grid) * spanZ
        outFloorAnchors?.put(floorName, floatArrayOf(anchorX, anchorZ))
      }

      for ((matIdx, tris) in byMat) {
        if (tris.isEmpty()) continue
        val rawVCount = tris.size * 3
        totalRawVerts += rawVCount

        // Fast open-addressing vertex welding cuts duplicated sliced vertices by 3-5x.
        var tableCap = 64
        while (tableCap < rawVCount * 2) tableCap = tableCap shl 1
        val mask = tableCap - 1
        val buckets = IntArray(tableCap) { -1 }
        val weldedVerts = FloatArray(rawVCount * 8)
        val weldedIndices = IntArray(rawVCount)
        var uniqueCount = 0
        var minX = Float.POSITIVE_INFINITY; var minY = Float.POSITIVE_INFINITY; var minZ = Float.POSITIVE_INFINITY
        var maxX = Float.NEGATIVE_INFINITY; var maxY = Float.NEGATIVE_INFINITY; var maxZ = Float.NEGATIVE_INFINITY

        fun quantHash(x: Float, y: Float, z: Float, nx: Float, ny: Float, nz: Float, u: Float, v: Float): Int {
          var h = (x * 10000f).toInt()
          h = h * 31 + (y * 10000f).toInt()
          h = h * 31 + (z * 10000f).toInt()
          h = h * 31 + (nx * 500f).toInt()
          h = h * 31 + (ny * 500f).toInt()
          h = h * 31 + (nz * 500f).toInt()
          h = h * 31 + (u * 10000f).toInt()
          h = h * 31 + (v * 10000f).toInt()
          return h xor (h ushr 16)
        }

        var idxOut = 0
        for (tri in tris) {
          for (k in 0..2) {
            val o = k * 8
            val x = tri[o]; val y = tri[o + 1]; val z = tri[o + 2]
            val nx = tri[o + 3]; val ny = tri[o + 4]; val nz = tri[o + 5]
            val u = tri[o + 6]; val v = tri[o + 7]
            if (x < minX) minX = x; if (y < minY) minY = y; if (z < minZ) minZ = z
            if (x > maxX) maxX = x; if (y > maxY) maxY = y; if (z > maxZ) maxZ = z

            var slot = quantHash(x, y, z, nx, ny, nz, u, v) and mask
            var found = -1
            while (true) {
              val candidate = buckets[slot]
              if (candidate < 0) break
              val co = candidate * 8
              if (abs(weldedVerts[co] - x) < 1e-4f &&
                abs(weldedVerts[co + 1] - y) < 1e-4f &&
                abs(weldedVerts[co + 2] - z) < 1e-4f &&
                abs(weldedVerts[co + 3] - nx) < 2e-3f &&
                abs(weldedVerts[co + 4] - ny) < 2e-3f &&
                abs(weldedVerts[co + 5] - nz) < 2e-3f &&
                abs(weldedVerts[co + 6] - u) < 1e-4f &&
                abs(weldedVerts[co + 7] - v) < 1e-4f
              ) {
                found = candidate
                break
              }
              slot = (slot + 1) and mask
            }
            if (found >= 0) {
              weldedIndices[idxOut++] = found
            } else {
              val id = uniqueCount++
              val wo = id * 8
              weldedVerts[wo] = x; weldedVerts[wo + 1] = y; weldedVerts[wo + 2] = z
              weldedVerts[wo + 3] = nx; weldedVerts[wo + 4] = ny; weldedVerts[wo + 5] = nz
              weldedVerts[wo + 6] = u; weldedVerts[wo + 7] = v
              buckets[slot] = id
              weldedIndices[idxOut++] = id
            }
          }
        }
        totalWeldedVerts += uniqueCount

        val posBytes = ByteArray(uniqueCount * 12)
        val normBytes = ByteArray(uniqueCount * 12)
        val uvBytes = ByteArray(uniqueCount * 8)
        val use16 = uniqueCount <= 65535
        val idxBytes = ByteArray(idxOut * (if (use16) 2 else 4))
        val pBuf = ByteBuffer.wrap(posBytes).order(ByteOrder.LITTLE_ENDIAN)
        val nBuf = ByteBuffer.wrap(normBytes).order(ByteOrder.LITTLE_ENDIAN)
        val uBuf = ByteBuffer.wrap(uvBytes).order(ByteOrder.LITTLE_ENDIAN)
        val iBuf = ByteBuffer.wrap(idxBytes).order(ByteOrder.LITTLE_ENDIAN)

        for (vId in 0 until uniqueCount) {
          val o = vId * 8
          pBuf.putFloat(weldedVerts[o]); pBuf.putFloat(weldedVerts[o + 1]); pBuf.putFloat(weldedVerts[o + 2])
          nBuf.putFloat(weldedVerts[o + 3]); nBuf.putFloat(weldedVerts[o + 4]); nBuf.putFloat(weldedVerts[o + 5])
          uBuf.putFloat(weldedVerts[o + 6]); uBuf.putFloat(weldedVerts[o + 7])
        }
        for (i in 0 until idxOut) {
          if (use16) iBuf.putShort(weldedIndices[i].toShort()) else iBuf.putInt(weldedIndices[i])
        }

        val posAcc = newAccessors.length()
        newAccessors.put(JSONObject().put("bufferView", appendAlignedBin(posBytes, 34962)).put("componentType", 5126).put("count", uniqueCount).put("type", "VEC3")
          .put("min", JSONArray().put(minX).put(minY).put(minZ)).put("max", JSONArray().put(maxX).put(maxY).put(maxZ)))
        val normAcc = newAccessors.length()
        newAccessors.put(JSONObject().put("bufferView", appendAlignedBin(normBytes, 34962)).put("componentType", 5126).put("count", uniqueCount).put("type", "VEC3"))
        val uvAcc = newAccessors.length()
        newAccessors.put(JSONObject().put("bufferView", appendAlignedBin(uvBytes, 34962)).put("componentType", 5126).put("count", uniqueCount).put("type", "VEC2"))
        val idxAcc = newAccessors.length()
        newAccessors.put(JSONObject().put("bufferView", appendAlignedBin(idxBytes, 34963)).put("componentType", if (use16) 5123 else 5125).put("count", idxOut).put("type", "SCALAR"))

        val primObj = JSONObject()
          .put("attributes", JSONObject().put("POSITION", posAcc).put("NORMAL", normAcc).put("TEXCOORD_0", uvAcc))
          .put("indices", idxAcc)
          .put("mode", 4)
        if (matIdx >= 0) primObj.put("material", matIdx)
        primsArr.put(primObj)
      }

      if (primsArr.length() == 0) continue
      val meshIdx = newMeshes.length()
      newMeshes.put(JSONObject().put("name", floorName).put("primitives", primsArr))
      val nodeIdx = newNodes.length()
      newNodes.put(JSONObject().put("name", floorName).put("mesh", meshIdx))
      newSceneNodes.put(nodeIdx)
    }

    while (outBin.size() % 4 != 0) outBin.write(0)
    val finalBin = outBin.toByteArray()
    root.put("bufferViews", newBufferViews)
    root.put("accessors", newAccessors)
    root.put("meshes", newMeshes)
    root.put("nodes", newNodes)
    root.put("buffers", JSONArray().put(JSONObject().put("byteLength", finalBin.size)))
    root.put("scenes", JSONArray().put(JSONObject().put("nodes", newSceneNodes)))
    root.put("scene", 0)

    val rawJson = root.toString().toByteArray(Charsets.UTF_8)
    val paddedJsonLen = (rawJson.size + 3) and 3.inv()
    val totalSize = 12 + 8 + paddedJsonLen + 8 + finalBin.size
    val out = ByteBuffer.allocateDirect(totalSize).order(ByteOrder.LITTLE_ENDIAN)
    out.putInt(GLB_MAGIC); out.putInt(2); out.putInt(totalSize)
    out.putInt(paddedJsonLen); out.putInt(CHUNK_JSON); out.put(rawJson)
    for (i in rawJson.size until paddedJsonLen) out.put(0x20.toByte())
    out.putInt(finalBin.size); out.putInt(CHUNK_BIN); out.put(finalBin)
    out.flip()

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i("LumenSample", "Smart floor slicer: ${allTris.size} tris ($totalRawVerts -> $totalWeldedVerts verts) -> ${newNodes.length()} floors in ${elapsedMs}ms")
    return out
  }

  private fun nodeMatrix(node: JSONObject): FloatArray {
    val mArr = node.optJSONArray("matrix")
    if (mArr != null && mArr.length() == 16) return FloatArray(16) { mArr.getDouble(it).toFloat() }
    val t = node.optJSONArray("translation")
    val r = node.optJSONArray("rotation")
    val s = node.optJSONArray("scale")
    val tx = t?.optDouble(0, 0.0)?.toFloat() ?: 0f
    val ty = t?.optDouble(1, 0.0)?.toFloat() ?: 0f
    val tz = t?.optDouble(2, 0.0)?.toFloat() ?: 0f
    val qx = r?.optDouble(0, 0.0)?.toFloat() ?: 0f
    val qy = r?.optDouble(1, 0.0)?.toFloat() ?: 0f
    val qz = r?.optDouble(2, 0.0)?.toFloat() ?: 0f
    val qw = r?.optDouble(3, 1.0)?.toFloat() ?: 1f
    val sx = s?.optDouble(0, 1.0)?.toFloat() ?: 1f
    val sy = s?.optDouble(1, 1.0)?.toFloat() ?: 1f
    val sz = s?.optDouble(2, 1.0)?.toFloat() ?: 1f
    val x2 = qx + qx; val y2 = qy + qy; val z2 = qz + qz
    val xx = qx * x2; val xy = qx * y2; val xz = qx * z2
    val yy = qy * y2; val yz = qy * z2; val zz = qz * z2
    val wx = qw * x2; val wy = qw * y2; val wz = qw * z2
    return floatArrayOf(
      (1f - (yy + zz)) * sx, (xy + wz) * sx, (xz - wy) * sx, 0f,
      (xy - wz) * sy, (1f - (xx + zz)) * sy, (yz + wx) * sy, 0f,
      (xz + wy) * sz, (yz - wx) * sz, (1f - (xx + yy)) * sz, 0f,
      tx, ty, tz, 1f,
    )
  }

  private fun mulMat4(a: FloatArray, b: FloatArray): FloatArray {
    val out = FloatArray(16)
    for (col in 0..3) {
      val c4 = col * 4
      for (row in 0..3) {
        out[c4 + row] = a[row] * b[c4] + a[4 + row] * b[c4 + 1] + a[8 + row] * b[c4 + 2] + a[12 + row] * b[c4 + 3]
      }
    }
    return out
  }

  private fun normalMatrix3(m: FloatArray): FloatArray {
    val a00 = m[0]; val a01 = m[4]; val a02 = m[8]
    val a10 = m[1]; val a11 = m[5]; val a12 = m[9]
    val a20 = m[2]; val a21 = m[6]; val a22 = m[10]
    val b01 = a22 * a11 - a12 * a21
    val b11 = -a22 * a10 + a12 * a20
    val b21 = a21 * a10 - a11 * a20
    val det = a00 * b01 + a01 * b11 + a02 * b21
    if (abs(det) < 1e-8f) return floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
    val invDet = 1f / det
    return floatArrayOf(
      b01 * invDet, (-a22 * a01 + a02 * a21) * invDet, (a12 * a01 - a02 * a11) * invDet,
      b11 * invDet, (a22 * a00 - a02 * a20) * invDet, (-a12 * a00 + a02 * a10) * invDet,
      b21 * invDet, (-a21 * a00 + a01 * a20) * invDet, (a11 * a00 - a01 * a10) * invDet,
    )
  }
}
