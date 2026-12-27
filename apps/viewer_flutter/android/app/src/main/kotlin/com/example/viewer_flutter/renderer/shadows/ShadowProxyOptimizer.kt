package com.example.viewer_flutter.renderer.shadows

import com.example.viewer_flutter.renderer.contracts.ShadowContracts
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.example.viewer_flutter.renderer.optimizer.LumenMeshOptimizer
import kotlin.math.max
import kotlin.math.min

/**
 * Generates position-only geometry for the shadow pass using native boundary-preserving QEM,
 * falling back to 3D spatial vertex clustering for ultra-dense ribbed/sharp meshes (such as
 * wire-ribbed pendants, sculpted decor, or folded toys) where sharp-angle edge locks stop QEM.
 */
internal object ShadowProxyOptimizer {
  data class Result(val mesh: ShadowContracts.Mesh, val originalTriangles: Int)

  const val MIN_TRIANGLES = 400
  const val MAX_TRIANGLES_PER_PRIMITIVE = ShadowContracts.MAX_TRIANGLES_PER_PRIMITIVE
  private const val CLUSTER_FALLBACK_MIN_TRIANGLES = 2_000
  private const val CLUSTER_FALLBACK_QEM_RETAINED_RATIO = 0.55f
  private const val TARGET_RATIO = 0.125f
  private const val MAX_RETAINED_RATIO = 0.85f
  private const val MAX_ERROR_METERS = 0.06f

  fun simplify(
    layout: VisualizationGlbMaterials,
    slots: List<VisualizationGlbMaterials.Primitive>,
    worldScale: Float,
    maxErrorMeters: Float = MAX_ERROR_METERS,
  ): Result? {
    if (worldScale <= 0f || !worldScale.isFinite()) return null
    val parts = ArrayList<ShadowContracts.Mesh>(slots.size)
    var originalIndices = 0
    var reducedIndices = 0
    var vertices = 0
    for (slot in slots) {
      if (Thread.currentThread().isInterrupted) return null
      val source = layout.readShadowMesh(slot) ?: return null
      val count = source.indices.size
      val reduced = if (count >= MIN_TRIANGLES * 3) {
        // The shadow pass has no material seams. Native QEM still locks geometric
        // boundaries, sharp edges and overlapping sheets using face normals.
        val normals = FloatArray(source.positions.size)
        for (i in 2 until normals.size step 3) normals[i] = 1f
        LumenMeshOptimizer.decimateIfBeneficial(
          positions = source.positions,
          normals = normals,
          uvs = null,
          colors = null,
          indices = source.indices,
          vertexCount = source.positions.size / 3,
          indexCount = count,
          targetRatio = TARGET_RATIO,
          maxErrorMeters = maxErrorMeters / worldScale,
        )
      } else null
      var part = reduced?.let { ShadowContracts.Mesh(it.positions, it.indices) } ?: source
      if (count >= CLUSTER_FALLBACK_MIN_TRIANGLES * 3 &&
        part.indices.size > count * CLUSTER_FALLBACK_QEM_RETAINED_RATIO
      ) {
        val clustered = clusterSimplify(source, worldScale, maxErrorMeters)
        if (clustered != null && clustered.indices.size < part.indices.size) {
          part = clustered
        }
      }
      parts.add(part)
      vertices += part.positions.size / 3
      originalIndices += count
      reducedIndices += part.indices.size
    }
    if (reducedIndices == 0 || reducedIndices > originalIndices * MAX_RETAINED_RATIO) return null
    if (parts.size == 1) return Result(parts.single(), originalIndices / 3)
    val positions = FloatArray(vertices * 3)
    val indices = IntArray(reducedIndices)
    var positionOffset = 0
    var indexOffset = 0
    for (part in parts) {
      part.positions.copyInto(positions, positionOffset)
      for (index in part.indices) indices[indexOffset++] = index + positionOffset / 3
      positionOffset += part.positions.size
    }
    return Result(ShadowContracts.Mesh(positions, indices), originalIndices / 3)
  }

  /**
   * Rossignac-Borrel 3D spatial vertex clustering for shadow-only depth proxies.
   * Preserves the outer silhouette to ~1–3 cm world accuracy while collapsing tens or hundreds of
   * thousands of sub-centimeter wire ribs / bevel triangles into a few thousand shadow triangles.
   */
  internal fun clusterSimplify(
    source: ShadowContracts.Mesh,
    worldScale: Float,
    maxErrorMeters: Float,
  ): ShadowContracts.Mesh? {
    val srcPos = source.positions
    val srcIdx = source.indices
    val vCount = srcPos.size / 3
    if (vCount < 12 || srcIdx.size < 36 || worldScale <= 0f || !worldScale.isFinite()) return null

    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var maxZ = Float.NEGATIVE_INFINITY
    for (v in 0 until vCount) {
      val b = v * 3
      val x = srcPos[b]
      val y = srcPos[b + 1]
      val z = srcPos[b + 2]
      if (x < minX) minX = x
      if (y < minY) minY = y
      if (z < minZ) minZ = z
      if (x > maxX) maxX = x
      if (y > maxY) maxY = y
      if (z > maxZ) maxZ = z
    }
    val maxExtent = maxOf(maxX - minX, maxY - minY, maxZ - minZ)
    if (!maxExtent.isFinite() || maxExtent < 1e-5f) return null

    val errorCell = (maxErrorMeters / worldScale).coerceAtLeast(1e-4f)
    val maxShadowCell = (0.032f / worldScale).coerceAtLeast(errorCell)
    val extentCell = maxExtent / 18f
    val cellSize = max(errorCell, min(extentCell, maxShadowCell))
    val invCell = 1.0f / cellSize

    val cellMap = HashMap<Long, Int>(minOf(vCount, 4096))
    val vertToCell = IntArray(vCount)
    var cap = 1024
    var sumPos = FloatArray(cap * 3)
    var cellCounts = IntArray(cap)
    var uniqueCells = 0

    for (v in 0 until vCount) {
      val b = v * 3
      val x = srcPos[b]
      val y = srcPos[b + 1]
      val z = srcPos[b + 2]
      val ix = ((x - minX) * invCell).toInt().coerceIn(0, 0xFFFFF)
      val iy = ((y - minY) * invCell).toInt().coerceIn(0, 0xFFFFF)
      val iz = ((z - minZ) * invCell).toInt().coerceIn(0, 0xFFFFF)
      val key = (ix.toLong() shl 40) or (iy.toLong() shl 20) or iz.toLong()
      var cid = cellMap[key]
      if (cid == null) {
        cid = uniqueCells++
        cellMap[key] = cid
        if (uniqueCells > cap) {
          cap *= 2
          sumPos = sumPos.copyOf(cap * 3)
          cellCounts = cellCounts.copyOf(cap)
        }
      }
      val cb = cid * 3
      sumPos[cb] += x
      sumPos[cb + 1] += y
      sumPos[cb + 2] += z
      cellCounts[cid]++
      vertToCell[v] = cid
    }

    if (uniqueCells < 4 || uniqueCells > 0x1FFFFF) return null

    val outPos = FloatArray(uniqueCells * 3)
    for (c in 0 until uniqueCells) {
      val invN = 1.0f / cellCounts[c].toFloat()
      val cb = c * 3
      outPos[cb] = sumPos[cb] * invN
      outPos[cb + 1] = sumPos[cb + 1] * invN
      outPos[cb + 2] = sumPos[cb + 2] * invN
    }

    val seenTris = HashSet<Long>(minOf(srcIdx.size / 3, uniqueCells * 4))
    val outIdxBuf = IntArray(srcIdx.size)
    var outIdxCount = 0
    var i = 0
    while (i + 2 < srcIdx.size) {
      val c0 = vertToCell[srcIdx[i]]
      val c1 = vertToCell[srcIdx[i + 1]]
      val c2 = vertToCell[srcIdx[i + 2]]
      i += 3
      if (c0 == c1 || c1 == c2 || c2 == c0) continue
      // Rotate so smallest vertex index comes first (preserves winding while deduplicating).
      val r0: Int
      val r1: Int
      val r2: Int
      if (c0 < c1 && c0 < c2) {
        r0 = c0; r1 = c1; r2 = c2
      } else if (c1 < c2) {
        r0 = c1; r1 = c2; r2 = c0
      } else {
        r0 = c2; r1 = c0; r2 = c1
      }
      val triKey = (r0.toLong() shl 42) or (r1.toLong() shl 21) or r2.toLong()
      if (seenTris.add(triKey)) {
        outIdxBuf[outIdxCount++] = c0
        outIdxBuf[outIdxCount++] = c1
        outIdxBuf[outIdxCount++] = c2
      }
    }

    if (outIdxCount < 36 || outIdxCount > srcIdx.size * 0.75f) return null
    return ShadowContracts.Mesh(outPos, outIdxBuf.copyOf(outIdxCount))
  }
}
