package com.example.viewer_flutter.renderer.optimizer

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import com.example.viewer_flutter.renderer.geometry.GlbMatrixMath
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import kotlin.math.sqrt

/**
 * Extracts world-space primitive buffers for an [GlbMaterialTierPlanner.OutputBucket],
 * computes smooth normals when missing, runs spatial vertex welding, and dispatches
 * native C++ QEM triangle decimation for dense geometry before packing into the output GLB.
 */
internal object GlbPrimitiveDecimator {
  fun prepareBucketGeometry(
    bucket: GlbMaterialTierPlanner.OutputBucket,
    totalModelTris: Int,
    data: ByteBuffer,
    accessors: JSONArray,
    bufferViews: JSONArray,
    binStart: Int,
    outMatIdx: Int,
    priority: Int,
    overrideRatio: Float? = null,
    overrideMaxErr: Float? = null,
    overrideMinIsland: Float? = null,
  ): GlbZFightingResolver.ResolvableBucket? {
    if (bucket.refs.isEmpty()) return null

    var totalVerts = 0
    var totalIndices = 0
    var anyHasUv = false
    var anyHasColor = bucket.bakeVertexColor
    val uvAttrName = if (bucket.texCoordIndex == 1) "TEXCOORD_1" else "TEXCOORD_0"

    for (ref in bucket.refs) {
      val attrs = ref.prim.getJSONObject("attributes")
      val posAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("POSITION", -1)) ?: return null
      if (posAcc.type != "VEC3" || posAcc.compType != 5126) return null
      totalVerts += posAcc.count
      if (attrs.has(uvAttrName) || attrs.has("TEXCOORD_0")) anyHasUv = true
      if (attrs.has("COLOR_0")) anyHasColor = true
      val idxAccIdx = ref.prim.optInt("indices", -1)
      totalIndices += if (idxAccIdx >= 0) {
        (GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idxAccIdx) ?: return null).count
      } else {
        posAcc.count
      }
    }
    if (totalVerts == 0 || totalIndices < 3) return null

    val tmpPos = FloatArray(totalVerts * 3)
    val tmpNorm = FloatArray(totalVerts * 3)
    val tmpUv = if (anyHasUv) FloatArray(totalVerts * 2) else null
    val tmpColor = if (anyHasColor) FloatArray(totalVerts * 4) else null
    val tmpIdx = IntArray(totalIndices)

    var vertexBase = 0
    var indexCursor = 0

    for (ref in bucket.refs) {
      val attrs = ref.prim.getJSONObject("attributes")
      val posAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.getInt("POSITION"))!!
      val normAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("NORMAL", -1))
        ?.takeIf { it.type == "VEC3" && it.compType == 5126 }
      val uvAcc = if (tmpUv != null) {
        GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt(uvAttrName, -1))
          ?: GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("TEXCOORD_0", -1))
      } else null
      val colAcc = if (tmpColor != null) {
        GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("COLOR_0", -1))
      } else null

      val atlasRegion = bucket.atlasRegions[ref.srcMatIdx]
      val m = ref.world
      val nm = GlbMatrixMath.normalMatrix3(m)
      val tintRgba = bucket.overrideColorPerRef[ref] ?: floatArrayOf(1f, 1f, 1f, 1f)

      for (v in 0 until posAcc.count) {
        val vi = vertexBase + v
        val pOff = posAcc.offset + v * posAcc.stride
        val lx = data.getFloat(pOff)
        val ly = data.getFloat(pOff + 4)
        val lz = data.getFloat(pOff + 8)
        tmpPos[vi * 3] = m[0] * lx + m[4] * ly + m[8] * lz + m[12]
        tmpPos[vi * 3 + 1] = m[1] * lx + m[5] * ly + m[9] * lz + m[13]
        tmpPos[vi * 3 + 2] = m[2] * lx + m[6] * ly + m[10] * lz + m[14]

        if (normAcc != null) {
          val nOff = normAcc.offset + v * normAcc.stride
          val nx = data.getFloat(nOff)
          val ny = data.getFloat(nOff + 4)
          val nz = data.getFloat(nOff + 8)
          var wnx = nm[0] * nx + nm[3] * ny + nm[6] * nz
          var wny = nm[1] * nx + nm[4] * ny + nm[7] * nz
          var wnz = nm[2] * nx + nm[5] * ny + nm[8] * nz
          val len = sqrt(wnx * wnx + wny * wny + wnz * wnz)
          if (len > 1e-6f) {
            wnx /= len; wny /= len; wnz /= len
          } else {
            wnx = 0f; wny = 1f; wnz = 0f
          }
          tmpNorm[vi * 3] = wnx
          tmpNorm[vi * 3 + 1] = wny
          tmpNorm[vi * 3 + 2] = wnz
        }

        if (tmpUv != null) {
          if (uvAcc != null) {
            val uOff = uvAcc.offset + v * uvAcc.stride
            when (uvAcc.compType) {
              5126 -> {
                tmpUv[vi * 2] = data.getFloat(uOff)
                tmpUv[vi * 2 + 1] = data.getFloat(uOff + 4)
              }
              5121 -> {
                tmpUv[vi * 2] = (data.get(uOff).toInt() and 0xFF) / 255.0f
                tmpUv[vi * 2 + 1] = (data.get(uOff + 1).toInt() and 0xFF) / 255.0f
              }
              5123 -> {
                tmpUv[vi * 2] = (data.getShort(uOff).toInt() and 0xFFFF) / 65535.0f
                tmpUv[vi * 2 + 1] = (data.getShort(uOff + 2).toInt() and 0xFFFF) / 65535.0f
              }
              else -> {
                tmpUv[vi * 2] = 0f; tmpUv[vi * 2 + 1] = 0f
              }
            }
          } else {
            tmpUv[vi * 2] = 0f; tmpUv[vi * 2 + 1] = 0f
          }
        }

        if (atlasRegion != null && tmpUv != null) {
          tmpUv[vi * 2] = atlasRegion.u(tmpUv[vi * 2])
          tmpUv[vi * 2 + 1] = atlasRegion.v(tmpUv[vi * 2 + 1])
        }

        if (tmpColor != null) {
          if (colAcc != null) {
            val cOff = colAcc.offset + v * colAcc.stride
            val has4 = colAcc.type == "VEC4"
            var cr = 1f; var cg = 1f; var cb = 1f; var ca = 1f
            when (colAcc.compType) {
              5126 -> {
                cr = data.getFloat(cOff); cg = data.getFloat(cOff + 4); cb = data.getFloat(cOff + 8)
                if (has4) ca = data.getFloat(cOff + 12)
              }
              5121 -> {
                cr = (data.get(cOff).toInt() and 0xFF) / 255f
                cg = (data.get(cOff + 1).toInt() and 0xFF) / 255f
                cb = (data.get(cOff + 2).toInt() and 0xFF) / 255f
                if (has4) ca = (data.get(cOff + 3).toInt() and 0xFF) / 255f
              }
              5123 -> {
                cr = (data.getShort(cOff).toInt() and 0xFFFF) / 65535f
                cg = (data.getShort(cOff + 2).toInt() and 0xFFFF) / 65535f
                cb = (data.getShort(cOff + 4).toInt() and 0xFFFF) / 65535f
                if (has4) ca = (data.getShort(cOff + 6).toInt() and 0xFFFF) / 65535f
              }
            }
            tmpColor[vi * 4] = (cr * tintRgba[0]).coerceIn(0f, 1f)
            tmpColor[vi * 4 + 1] = (cg * tintRgba[1]).coerceIn(0f, 1f)
            tmpColor[vi * 4 + 2] = (cb * tintRgba[2]).coerceIn(0f, 1f)
            tmpColor[vi * 4 + 3] = (ca * tintRgba[3]).coerceIn(0f, 1f)
          } else {
            tmpColor[vi * 4] = tintRgba[0]
            tmpColor[vi * 4 + 1] = tintRgba[1]
            tmpColor[vi * 4 + 2] = tintRgba[2]
            tmpColor[vi * 4 + 3] = tintRgba[3]
          }
        }
      }

      val idxAccIdx = ref.prim.optInt("indices", -1)
      val flipWinding = GlbMatrixMath.matrix3Det(m) < 0f
      val startIdx = indexCursor
      if (idxAccIdx >= 0) {
        val iAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idxAccIdx)!!
        for (i in 0 until iAcc.count) {
          val off = iAcc.offset + i * iAcc.stride
          val localIdx = when (iAcc.compType) {
            5121 -> data.get(off).toInt() and 0xFF
            5123 -> data.getShort(off).toInt() and 0xFFFF
            5125 -> data.getInt(off)
            else -> 0
          }
          tmpIdx[indexCursor++] = vertexBase + localIdx
        }
      } else {
        for (i in 0 until posAcc.count) {
          tmpIdx[indexCursor++] = vertexBase + i
        }
      }
      if (flipWinding) {
        var t = startIdx
        while (t + 2 < indexCursor) {
          val swap = tmpIdx[t + 1]
          tmpIdx[t + 1] = tmpIdx[t + 2]
          tmpIdx[t + 2] = swap
          t += 3
        }
      }

      if (normAcc == null) {
        computeMissingNormals(tmpPos, tmpNorm, tmpIdx, startIdx, indexCursor, vertexBase, posAcc.count)
      }

      vertexBase += posAcc.count
    }

    val welded = MeshVertexOptimizer.weldAndFilterTriangles(
      positions = tmpPos,
      normals = tmpNorm,
      uvs = tmpUv,
      indices = tmpIdx,
      vertexCount = totalVerts,
      indexCount = totalIndices,
      clusterDense = false,
      colors = tmpColor,
    )
    val validIndexCount = welded.validIndexCount
    if (validIndexCount == 0) return null

    val preQemTris = validIndexCount / 3
    val uvCount = welded.uniqueVerts
    val compactPos = FloatArray(uvCount * 3)
    val compactNorm = FloatArray(uvCount * 3)
    val compactUv = if (tmpUv != null) FloatArray(uvCount * 2) else null
    val compactCol = if (tmpColor != null) FloatArray(uvCount * 4) else null
    for (u in 0 until uvCount) {
      val sv = welded.uniqueSrc[u]
      compactPos[u * 3] = tmpPos[sv * 3]
      compactPos[u * 3 + 1] = tmpPos[sv * 3 + 1]
      compactPos[u * 3 + 2] = tmpPos[sv * 3 + 2]
      compactNorm[u * 3] = tmpNorm[sv * 3]
      compactNorm[u * 3 + 1] = tmpNorm[sv * 3 + 1]
      compactNorm[u * 3 + 2] = tmpNorm[sv * 3 + 2]
      if (compactUv != null && tmpUv != null) {
        compactUv[u * 2] = tmpUv[sv * 2]
        compactUv[u * 2 + 1] = tmpUv[sv * 2 + 1]
      }
      if (compactCol != null && tmpColor != null) {
        compactCol[u * 4] = tmpColor[sv * 4]
        compactCol[u * 4 + 1] = tmpColor[sv * 4 + 1]
        compactCol[u * 4 + 2] = tmpColor[sv * 4 + 2]
        compactCol[u * 4 + 3] = tmpColor[sv * 4 + 3]
      }
    }

    var finalPos = compactPos
    var finalNorm = compactNorm
    var finalUv = compactUv
    var finalColor = compactCol
    var finalUniqueVerts = uvCount
    var finalIndices = welded.validIndices
    var finalIndexCount = validIndexCount

    if (LumenMeshOptimizer.isAvailable && (preQemTris >= 2500 || (overrideRatio != null && preQemTris >= 120))) {
      val (targetRatio, maxErr, minIsland) = if (overrideRatio != null) {
        Triple(overrideRatio, overrideMaxErr ?: 0.045f, overrideMinIsland ?: 0.12f)
      } else {
        when {
          totalModelTris >= 2_500_000 -> Triple(0.32f, 0.004f, 0.035f)
          totalModelTris >= 700_000 -> Triple(0.42f, 0.002f, 0.015f)
          totalModelTris >= 180_000 -> Triple(0.65f, 0.0012f, 0.0f)
          else -> Triple(0.82f, 0.0008f, 0.0f)
        }
      }
      val dec = LumenMeshOptimizer.decimateIfBeneficial(
        positions = compactPos,
        normals = compactNorm,
        uvs = compactUv,
        colors = compactCol,
        indices = welded.validIndices,
        vertexCount = uvCount,
        indexCount = validIndexCount,
        targetRatio = targetRatio,
        maxErrorMeters = maxErr,
        minIslandMeters = minIsland,
      )
      if (dec != null) {
        finalPos = dec.positions
        finalNorm = dec.normals
        finalUv = dec.uvs
        finalColor = dec.colors
        finalUniqueVerts = dec.vertexCount
        finalIndices = dec.indices
        finalIndexCount = dec.indexCount
      }
    }

    return GlbZFightingResolver.ResolvableBucket(
      name = bucket.name,
      priority = priority,
      doubleSided = bucket.anyDoubleSided,
      positions = finalPos,
      normals = finalNorm,
      uvs = finalUv,
      colors = finalColor,
      vertexCount = finalUniqueVerts,
      indices = finalIndices,
      indexCount = finalIndexCount,
      rawVerts = totalVerts,
      weldedVerts = welded.uniqueVerts,
      rawTris = totalIndices / 3,
      validTris = preQemTris,
      outMatIdx = outMatIdx,
    )
  }

  private fun computeMissingNormals(
    tmpPos: FloatArray,
    tmpNorm: FloatArray,
    tmpIdx: IntArray,
    startIdx: Int,
    endIdx: Int,
    vertexBase: Int,
    vertCount: Int,
  ) {
    var t = startIdx
    while (t + 2 < endIdx) {
      val raw0 = tmpIdx[t] - vertexBase
      val raw1 = tmpIdx[t + 1] - vertexBase
      val raw2 = tmpIdx[t + 2] - vertexBase
      t += 3
      if (raw0 !in 0 until vertCount || raw1 !in 0 until vertCount || raw2 !in 0 until vertCount) continue
      val i0 = (vertexBase + raw0) * 3
      val i1 = (vertexBase + raw1) * 3
      val i2 = (vertexBase + raw2) * 3
      val ax = tmpPos[i1] - tmpPos[i0]
      val ay = tmpPos[i1 + 1] - tmpPos[i0 + 1]
      val az = tmpPos[i1 + 2] - tmpPos[i0 + 2]
      val bx = tmpPos[i2] - tmpPos[i0]
      val by = tmpPos[i2 + 1] - tmpPos[i0 + 1]
      val bz = tmpPos[i2 + 2] - tmpPos[i0 + 2]
      val nx = ay * bz - az * by
      val ny = az * bx - ax * bz
      val nz = ax * by - ay * bx
      tmpNorm[i0] += nx; tmpNorm[i0 + 1] += ny; tmpNorm[i0 + 2] += nz
      tmpNorm[i1] += nx; tmpNorm[i1 + 1] += ny; tmpNorm[i1 + 2] += nz
      tmpNorm[i2] += nx; tmpNorm[i2 + 1] += ny; tmpNorm[i2 + 2] += nz
    }
    for (v in 0 until vertCount) {
      val off = (vertexBase + v) * 3
      val nx = tmpNorm[off]; val ny = tmpNorm[off + 1]; val nz = tmpNorm[off + 2]
      val len = sqrt(nx * nx + ny * ny + nz * nz)
      if (len > 1e-6f) {
        tmpNorm[off] = nx / len; tmpNorm[off + 1] = ny / len; tmpNorm[off + 2] = nz / len
      } else {
        tmpNorm[off] = 0f; tmpNorm[off + 1] = 1f; tmpNorm[off + 2] = 0f
      }
    }
  }
}
