package com.example.viewer_flutter.renderer.optimizer

import kotlin.math.pow
import kotlin.math.round
import kotlin.math.roundToInt

/**
 * Pure vertex clustering, open-addressing vertex welding, degenerate triangle
 * filtering, closed-manifold orientation analysis, spatial 16-bit sub-mesh splitting,
 * and post-transform vertex cache + vertex fetch reordering for batched static meshes.
 */
internal object MeshVertexOptimizer {
  const val MAX_16BIT_SUBMESH_VERTS = 60_000
  const val SPATIAL_SPLIT_MIN_TRIS = 12_000
  const val SPATIAL_SPLIT_MIN_SPAN_METERS = 48.0f

  data class CacheOptimizedMesh(
    val uniqueSrc: IntArray,
    val uniqueVerts: Int,
    val indices: IntArray,
    val indexCount: Int,
  )

  data class SubMeshSlice(
    val indices: IntArray,
    val indexCount: Int,
  )

  private const val FORSYTH_CACHE_SIZE = 32
  private val forsythCacheScore = FloatArray(FORSYTH_CACHE_SIZE + 1) { pos ->
    when {
      pos >= FORSYTH_CACHE_SIZE -> 0f
      pos < 3 -> 0.75f
      else -> (1f - (pos - 3).toFloat() / (FORSYTH_CACHE_SIZE - 3).toFloat()).pow(1.5f)
    }
  }
  private val forsythValenceScore = FloatArray(64) { valCount ->
    if (valCount <= 0) -1f else 2.0f * valCount.toFloat().pow(-0.5f)
  }

  private fun getValenceScore(valence: Int): Float =
    if (valence <= 0) -1f
    else if (valence < forsythValenceScore.size) forsythValenceScore[valence]
    else 2.0f * valence.toFloat().pow(-0.5f)

  /**
   * Simulates a FIFO/LRU post-transform vertex cache of size [cacheSize] and returns
   * Average Cache Miss Ratio (cache misses divided by triangle count).
   */
  fun computeAcmr(indices: IntArray, indexCount: Int = indices.size, cacheSize: Int = FORSYTH_CACHE_SIZE): Float {
    val usable = minOf(indexCount, indices.size)
    val triCount = usable / 3
    if (triCount <= 0 || cacheSize <= 0) return 0f
    val fifo = IntArray(cacheSize) { -1 }
    var cursor = 0
    var misses = 0
    val triEnd = triCount * 3
    for (i in 0 until triEnd) {
      val v = indices[i]
      var hit = false
      for (c in 0 until cacheSize) {
        if (fifo[c] == v) {
          hit = true
          break
        }
      }
      if (!hit) {
        misses++
        fifo[cursor] = v
        cursor = (cursor + 1) % cacheSize
      }
    }
    return misses.toFloat() / triCount.toFloat()
  }

  /**
   * Reorders triangle indices using Forsyth's post-transform vertex cache algorithm
   * (native C++ when loaded, pure-JVM fallback in unit tests), then compacts vertices
   * in sequential first-use fetch order (`0, 1, 2, ...`).
   */
  fun optimizeVertexCacheAndFetch(
    indices: IntArray,
    vertexCount: Int,
    indexCount: Int = indices.size,
  ): CacheOptimizedMesh {
    val usable = (minOf(indexCount, indices.size) / 3) * 3
    if (vertexCount <= 0 || usable < 3) {
      return CacheOptimizedMesh(IntArray(0), 0, IntArray(0), 0)
    }
    val ordered = if (usable >= 36) {
      LumenMeshOptimizer.optimizeVertexCache(indices, vertexCount, usable)
        ?: optimizeVertexCacheJvm(indices, vertexCount, usable)
    } else {
      indices
    }

    val remap = IntArray(vertexCount) { -1 }
    val uniqueSrc = IntArray(vertexCount)
    val outIdx = IntArray(usable)
    var nextVert = 0
    for (i in 0 until usable) {
      val src = ordered[i]
      if (src !in 0 until vertexCount) continue
      var dst = remap[src]
      if (dst < 0) {
        dst = nextVert++
        remap[src] = dst
        uniqueSrc[dst] = src
      }
      outIdx[i] = dst
    }
    return CacheOptimizedMesh(
      uniqueSrc = uniqueSrc,
      uniqueVerts = nextVert,
      indices = outIdx,
      indexCount = usable,
    )
  }

  private fun optimizeVertexCacheJvm(
    indices: IntArray,
    vertexCount: Int,
    indexCount: Int,
  ): IntArray {
    val triCount = indexCount / 3
    if (vertexCount <= 0 || triCount < 12) return indices

    val liveTris = IntArray(vertexCount)
    for (t in 0 until triCount) {
      val v0 = indices[t * 3]
      val v1 = indices[t * 3 + 1]
      val v2 = indices[t * 3 + 2]
      if (v0 !in 0 until vertexCount || v1 !in 0 until vertexCount || v2 !in 0 until vertexCount) {
        return indices
      }
      liveTris[v0]++
      liveTris[v1]++
      liveTris[v2]++
    }

    val offsets = IntArray(vertexCount + 1)
    for (v in 0 until vertexCount) offsets[v + 1] = offsets[v] + liveTris[v]
    val vertTris = IntArray(offsets[vertexCount])
    val cursor = offsets.copyOf()
    for (t in 0 until triCount) {
      vertTris[cursor[indices[t * 3]]++] = t
      vertTris[cursor[indices[t * 3 + 1]]++] = t
      vertTris[cursor[indices[t * 3 + 2]]++] = t
    }

    val vertScore = FloatArray(vertexCount) { v -> getValenceScore(liveTris[v]) }
    val cachePos = IntArray(vertexCount) { -1 }
    val triScore = FloatArray(triCount)
    val triEmitted = BooleanArray(triCount)
    var bestTri = -1
    var bestScore = -1f
    for (t in 0 until triCount) {
      val s = vertScore[indices[t * 3]] + vertScore[indices[t * 3 + 1]] + vertScore[indices[t * 3 + 2]]
      triScore[t] = s
      if (s > bestScore) {
        bestScore = s
        bestTri = t
      }
    }

    val outIndices = IntArray(triCount * 3)
    var outCursor = 0
    var scanCursor = 0
    val cache = IntArray(FORSYTH_CACHE_SIZE + 3)
    var cacheLen = 0
    val nextCache = IntArray(FORSYTH_CACHE_SIZE + 3)
    val dirty = IntArray(FORSYTH_CACHE_SIZE + 3)

    for (emitted in 0 until triCount) {
      if (bestTri < 0) {
        while (scanCursor < triCount && triEmitted[scanCursor]) scanCursor++
        if (scanCursor >= triCount) break
        bestTri = scanCursor
      }

      triEmitted[bestTri] = true
      val v0 = indices[bestTri * 3]
      val v1 = indices[bestTri * 3 + 1]
      val v2 = indices[bestTri * 3 + 2]
      outIndices[outCursor++] = v0
      outIndices[outCursor++] = v1
      outIndices[outCursor++] = v2

      var dirtyCount = 0
      for (i in 0 until cacheLen) {
        val cv = cache[i]
        cachePos[cv] = -1
        dirty[dirtyCount++] = cv
      }

      var nextLen = 0
      fun pushCache(v: Int) {
        for (j in 0 until nextLen) {
          if (nextCache[j] == v) return
        }
        nextCache[nextLen++] = v
      }
      liveTris[v0]--; liveTris[v1]--; liveTris[v2]--
      pushCache(v0); pushCache(v1); pushCache(v2)
      for (i in 0 until cacheLen) {
        if (nextLen >= FORSYTH_CACHE_SIZE) break
        val cv = cache[i]
        if (cv != v0 && cv != v1 && cv != v2) nextCache[nextLen++] = cv
      }

      fun markDirty(v: Int) {
        for (d in 0 until dirtyCount) {
          if (dirty[d] == v) return
        }
        dirty[dirtyCount++] = v
      }
      markDirty(v0); markDirty(v1); markDirty(v2)

      cacheLen = nextLen
      for (i in 0 until nextLen) {
        val cv = nextCache[i]
        cache[i] = cv
        cachePos[cv] = i
      }

      var nextBest = -1
      var nextBestScore = -1f
      for (d in 0 until dirtyCount) {
        val v = dirty[d]
        val cScore = if (cachePos[v] >= 0) forsythCacheScore[cachePos[v]] else 0f
        val newVScore = if (liveTris[v] > 0) cScore + getValenceScore(liveTris[v]) else -1f
        val delta = newVScore - vertScore[v]
        vertScore[v] = newVScore
        val start = offsets[v]
        val end = offsets[v + 1]
        for (idx in start until end) {
          val t = vertTris[idx]
          if (triEmitted[t]) continue
          triScore[t] += delta
          if (triScore[t] > nextBestScore) {
            nextBestScore = triScore[t]
            nextBest = t
          }
        }
      }

      if (nextBest < 0) {
        for (i in 0 until cacheLen) {
          val v = cache[i]
          val start = offsets[v]
          val end = offsets[v + 1]
          for (idx in start until end) {
            val t = vertTris[idx]
            if (triEmitted[t]) continue
            if (triScore[t] > nextBestScore) {
              nextBestScore = triScore[t]
              nextBest = t
            }
          }
        }
      }
      bestTri = nextBest
    }

    return if (outCursor == triCount * 3) outIndices else indices
  }

  /**
   * Splits large or spatially wide triangle buckets into localized chunks so every output
   * sub-mesh keeps `uniqueVerts <= maxVertsPerChunk` (guaranteeing 16-bit indices) AND large
   * spans (`>= 48m`, `>= 12k tris`) gain tighter hardware frustum culling.
   */
  fun splitIntoSpatialSubMeshes(
    positions: FloatArray,
    vertexCount: Int,
    indices: IntArray,
    indexCount: Int = indices.size,
    maxVertsPerChunk: Int = MAX_16BIT_SUBMESH_VERTS,
    maxSpatialChunks: Int = 4,
  ): List<SubMeshSlice> {
    val usable = (minOf(indexCount, indices.size) / 3) * 3
    if (usable < 3 || vertexCount <= 0) return emptyList()
    val triCount = usable / 3
    if (vertexCount <= maxVertsPerChunk && (maxSpatialChunks <= 1 || triCount < SPATIAL_SPLIT_MIN_TRIS)) {
      val trimmed = if (usable == indices.size) indices else indices.copyOfRange(0, usable)
      return listOf(SubMeshSlice(trimmed, usable))
    }

    val triIds = IntArray(triCount) { it }
    val cx = FloatArray(triCount)
    val cy = FloatArray(triCount)
    val cz = FloatArray(triCount)
    val third = 1f / 3f
    for (t in 0 until triCount) {
      val i0 = indices[t * 3]
      val i1 = indices[t * 3 + 1]
      val i2 = indices[t * 3 + 2]
      if (i0 in 0 until vertexCount && i1 in 0 until vertexCount && i2 in 0 until vertexCount) {
        cx[t] = (positions[i0 * 3] + positions[i1 * 3] + positions[i2 * 3]) * third
        cy[t] = (positions[i0 * 3 + 1] + positions[i1 * 3 + 1] + positions[i2 * 3 + 1]) * third
        cz[t] = (positions[i0 * 3 + 2] + positions[i1 * 3 + 2] + positions[i2 * 3 + 2]) * third
      }
    }

    var maxSpatialDepth = 0
    while ((1 shl (maxSpatialDepth + 1)) <= maxSpatialChunks) maxSpatialDepth++

    val vertStamp = IntArray(vertexCount)
    var currentStamp = 1
    fun countUniqueVerts(start: Int, end: Int): Int {
      val stamp = currentStamp++
      if (currentStamp == Int.MAX_VALUE) {
        vertStamp.fill(0)
        currentStamp = 1
      }
      var count = 0
      for (k in start until end) {
        val t = triIds[k] * 3
        for (c in 0 until 3) {
          val v = indices[t + c]
          if (v in 0 until vertexCount && vertStamp[v] != stamp) {
            vertStamp[v] = stamp
            count++
          }
        }
      }
      return count
    }

    val slices = ArrayList<SubMeshSlice>(maxOf(1, maxSpatialChunks))
    fun recurse(start: Int, end: Int, depth: Int) {
      val count = end - start
      if (count <= 0) return
      val uniqueVerts = countUniqueVerts(start, end)
      val mustSplitFor16Bit = uniqueVerts > maxVertsPerChunk && count >= 6 && depth < 12

      var minX = Float.POSITIVE_INFINITY; var minY = Float.POSITIVE_INFINITY; var minZ = Float.POSITIVE_INFINITY
      var maxX = Float.NEGATIVE_INFINITY; var maxY = Float.NEGATIVE_INFINITY; var maxZ = Float.NEGATIVE_INFINITY
      if (mustSplitFor16Bit || (depth < maxSpatialDepth && count >= SPATIAL_SPLIT_MIN_TRIS)) {
        for (k in start until end) {
          val t = triIds[k]
          val x = cx[t]; val y = cy[t]; val z = cz[t]
          if (x < minX) minX = x; if (x > maxX) maxX = x
          if (y < minY) minY = y; if (y > maxY) maxY = y
          if (z < minZ) minZ = z; if (z > maxZ) maxZ = z
        }
      }
      val spanX = maxX - minX
      val spanY = maxY - minY
      val spanZ = maxZ - minZ
      val maxHoriz = maxOf(spanX, spanZ)
      val shouldSpatialSplit = depth < maxSpatialDepth &&
        count >= SPATIAL_SPLIT_MIN_TRIS &&
        maxHoriz >= SPATIAL_SPLIT_MIN_SPAN_METERS

      if (!mustSplitFor16Bit && !shouldSpatialSplit) {
        val out = IntArray(count * 3)
        var cursorOut = 0
        for (k in start until end) {
          val base = triIds[k] * 3
          out[cursorOut++] = indices[base]
          out[cursorOut++] = indices[base + 1]
          out[cursorOut++] = indices[base + 2]
        }
        slices.add(SubMeshSlice(out, out.size))
        return
      }

      val maxSpan = maxOf(spanX, spanY, spanZ)
      val coords = when {
        spanX >= spanZ && (spanX >= spanY || maxHoriz >= 0.75f * maxSpan) -> cx
        spanZ >= spanY || maxHoriz >= 0.75f * maxSpan -> cz
        else -> cy
      }
      val pivot = when {
        coords === cx -> (minX + maxX) * 0.5f
        coords === cz -> (minZ + maxZ) * 0.5f
        else -> (minY + maxY) * 0.5f
      }

      var lo = start
      var hi = end - 1
      while (lo <= hi) {
        while (lo <= hi && coords[triIds[lo]] <= pivot) lo++
        while (lo <= hi && coords[triIds[hi]] > pivot) hi--
        if (lo < hi) {
          val tmp = triIds[lo]
          triIds[lo] = triIds[hi]
          triIds[hi] = tmp
          lo++
          hi--
        }
      }

      var mid = lo
      val minSide = maxOf(1, count / 10)
      if (mid - start < minSide || end - mid < minSide) {
        mid = if (mustSplitFor16Bit) (start + end) ushr 1 else start
      }
      if (mid <= start || mid >= end) {
        val out = IntArray(count * 3)
        var cursorOut = 0
        for (k in start until end) {
          val base = triIds[k] * 3
          out[cursorOut++] = indices[base]
          out[cursorOut++] = indices[base + 1]
          out[cursorOut++] = indices[base + 2]
        }
        slices.add(SubMeshSlice(out, out.size))
        return
      }

      recurse(start, mid, depth + 1)
      recurse(mid, end, depth + 1)
    }

    recurse(0, triCount, 0)
    return slices
  }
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
