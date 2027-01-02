package com.example.viewer_flutter.renderer.materials

import org.json.JSONObject
import com.example.viewer_flutter.renderer.contracts.ShadowContracts
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.IdentityHashMap
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.CRC32
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** The original GLB material slots and CPU geometry needed for picking multi-material meshes. */
internal class VisualizationGlbMaterials private constructor(
  private val names: List<String>,
  private val descriptions: List<Description>,
  private val byNodeName: Map<String, List<List<Primitive>>>,
  private val byMaterialNames: Map<List<String>, List<List<Primitive>>>,
  private val binary: ByteBuffer?,
  val fingerprint: String,
) {
  enum class TextureClass {
    NONE,
    PRINTED_LABEL,
    WARM_WOOD,
    WOVEN_FABRIC,
    MINERAL_STONE,
    SMOOTH_PAINT,
  }

  data class Description(
    val transparent: Boolean,
    val transmission: Boolean,
    val mirrorLike: Boolean,
    val masked: Boolean,
    val unlit: Boolean,
    val hasColorMap: Boolean,
    val hasSurfaceMaps: Boolean,
    val authoredFinish: Boolean,
    val explicitMetallic: Boolean,
    val emissiveR: Float = 0f,
    val emissiveG: Float = 0f,
    val emissiveB: Float = 0f,
    val baseColorR: Float = 1f,
    val baseColorG: Float = 1f,
    val baseColorB: Float = 1f,
    val baseColorA: Float = 1f,
    val roughnessFactor: Float = 1f,
    val hasMetallicRoughnessMap: Boolean = false,
    val hasNormalMap: Boolean = false,
    val hasOcclusionMap: Boolean = false,
    val verticalGrain: Boolean = false,
    val diffuseMean: List<Float>? = null,
    val textureClass: TextureClass = TextureClass.NONE,
    val metallicOmitted: Boolean = false,
    val missingPbrBlock: Boolean = false,
  ) {
    val canTuneFinish get() = !transparent && !masked && !unlit && !hasSurfaceMaps && !authoredFinish
    val canReplaceSurface get() = canTuneFinish && !hasColorMap
    /** True for neutral-white or warm emissive architectural lamp bulbs/diffusers (excludes green/blue status LEDs and screens). */
    val isArchitecturalLampEmissive: Boolean
      get() = !hasColorMap && !hasSurfaceMaps &&
        emissiveR >= 0.65f && emissiveG >= 0.35f && emissiveR >= emissiveB * 0.90f

    companion object {
    internal fun normalizeMaterialName(name: String): String =
      name.replace("\\u0022", "")
        .replace("\\u0027", "")
        .replace("\\\"", "")
        .replace("\\", "")
        .replace("\"", "")
        .replace("'", "")
        .trim()
        .lowercase()
      val DEFAULT = Description(false, false, false, false, false, false, false, false, false)
    }
  }

  private val descriptionsByName = names.indices.groupBy { names[it] }.mapValues { (_, indices) ->
    val distinct = indices.map { descriptions[it] }.distinct()
    distinct.singleOrNull() ?: distinct.firstOrNull()
  }
  private val localBoundsCache = ConcurrentHashMap<Primitive, FloatArray>()
  private val bvhCache = ConcurrentHashMap<Primitive, PrimitiveBvh>()

  private class PrimitiveBvh(
    val nodeBounds: FloatArray, // 6 floats per node: minX,minY,minZ,maxX,maxY,maxZ
    val leftOrStart: IntArray, // internal: left child idx; leaf: start idx into triOrder
    val rightOrCount: IntArray, // internal: -1 - rightChildIdx (< 0); leaf: triCount (> 0)
    val triOrder: IntArray,
  )

  private val scratchThreadLocal = ThreadLocal.withInitial { ScratchBuffers() }

  private class ScratchBuffers {
    val verts = FloatArray(9)
    val stack = IntArray(256)
  }
  private val descriptionsByNormName = names.indices.groupBy { normalizeMaterialName(names[it]) }.mapValues { (_, indices) ->
    val distinct = indices.map { descriptions[it] }.distinct()
    distinct.singleOrNull() ?: distinct.firstOrNull()
  }
  private val idByName = names.indices.associateBy { names[it] }
  private val idByNormName = names.indices.associateBy { normalizeMaterialName(names[it]) }
  private val byNormMaterialNames = byMaterialNames.entries
    .groupBy { (key, _) -> key.map(::normalizeMaterialName) }
    .mapValues { (_, entries) -> entries.flatMap { it.value }.distinct() }
  data class Accessor(val offset: Int, val stride: Int, val count: Int, val type: Int)
  data class UvDensity(val uvPerMeterU: Float, val uvPerMeterV: Float, val conformal: Boolean = false)
  data class Primitive(
    val material: Int,
    val positions: Accessor?,
    val indices: Accessor?,
    val indexed: Boolean,
    val mode: Int,
    val uvDensity: UvDensity? = null,
    val deformed: Boolean = false,
  )

  fun name(id: Int): String = names.getOrNull(id)?.takeIf { it.isNotBlank() } ?: "Material ${id + 1}"

  fun description(id: Int): Description? = if (id == -1) Description.DEFAULT else descriptions.getOrNull(id)

  fun description(name: String): Description? =
    descriptionsByName[name] ?: descriptionsByNormName[normalizeMaterialName(name)]

  fun materialId(name: String): Int? =
    idByName[name] ?: idByNormName[normalizeMaterialName(name)]

  fun primitives(nodeName: String, materialNames: List<String>): List<Primitive>? {
    val normInput = materialNames.map(::normalizeMaterialName)
    val named = byNodeName[nodeName].orEmpty().filter { primitives ->
      primitives.size == materialNames.size && primitives.indices.all { index ->
        val expected = names.getOrNull(primitives[index].material).orEmpty()
        expected.isEmpty() || expected == materialNames[index] ||
          normalizeMaterialName(expected) == normInput[index]
      }
    }
    return if (named.isNotEmpty()) named.singleOrNull() ?: named.firstOrNull()
    else (byMaterialNames[materialNames]?.singleOrNull() ?: byMaterialNames[materialNames]?.firstOrNull())
      ?: (byNormMaterialNames[normInput]?.singleOrNull() ?: byNormMaterialNames[normInput]?.firstOrNull())
  }

  fun shadowProxyPrimitives(node: String, materialNames: List<String>): List<Primitive>? {
    // Material signatures alone cannot establish which geometry is attached to a renderable.
    if (node.isBlank()) return null
    val slots = byNodeName[node]?.distinct()?.singleOrNull() ?: return null
    val normInput = materialNames.map(::normalizeMaterialName)
    return slots.takeIf { slots.size == materialNames.size && slots.indices.all { i ->
      val name = names.getOrNull(slots[i].material).orEmpty()
      name.isEmpty() || name == materialNames[i] || normalizeMaterialName(name) == normInput[i]
    } }
  }

  fun shadowTriangleCount(primitive: Primitive): Int {
    if (primitive.deformed || primitive.mode != 4) return 0
    val positions = primitive.positions ?: return 0
    val indices = primitive.indices
    if (primitive.indexed && indices == null) return 0
    val count = indices?.count ?: positions.count
    if (count % 3 != 0 || count / 3 > ShadowContracts.MAX_TRIANGLES_PER_PRIMITIVE ||
      positions.count.toLong() > count.toLong() * 2
    ) return 0
    return count / 3
  }

  fun readShadowMesh(primitive: Primitive): ShadowContracts.Mesh? {
    val triangleCount = shadowTriangleCount(primitive)
    if (triangleCount == 0) return null
    val data = binary ?: return null
    val accessor = primitive.positions ?: return null
    val positions = FloatArray(accessor.count * 3)
    for (i in 0 until accessor.count) {
      val offset = accessor.offset + i * accessor.stride
      for (axis in 0..2) {
        val value = data.getFloat(offset + axis * 4)
        if (!value.isFinite()) return null
        positions[3*i + axis] = value
      }
    }
    val indices = IntArray(triangleCount * 3)
    val indexAccessor = primitive.indices
    for (i in indices.indices) {
      val index = if (indexAccessor == null) i else {
        val offset = indexAccessor.offset + i * indexAccessor.stride
        when (indexAccessor.type) {
          5121 -> data.get(offset).toInt() and 0xff
          5123 -> data.getShort(offset).toInt() and 0xffff
          5125 -> data.getInt(offset)
          else -> return null
        }
      }
      if (index !in 0 until accessor.count) return null
      indices[i] = index
    }
    return ShadowContracts.Mesh(positions, indices)
  }

  private fun localBoundsFor(primitive: Primitive, data: ByteBuffer, positions: Accessor): FloatArray {
    localBoundsCache[primitive]?.let { return it }
    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var maxZ = Float.NEGATIVE_INFINITY
    val indices = primitive.indices
    if (indices != null) {
      val idxOffset = indices.offset
      val idxStride = indices.stride
      val idxType = indices.type
      for (i in 0 until indices.count) {
        val offset = idxOffset + i * idxStride
        val p = when (idxType) {
          5121 -> data.get(offset).toInt() and 0xff
          5123 -> data.getShort(offset).toInt() and 0xffff
          5125 -> data.getInt(offset)
          else -> -1
        }
        if (p in 0 until positions.count) {
          val start = positions.offset + p * positions.stride
          val x = data.getFloat(start)
          val y = data.getFloat(start + 4)
          val z = data.getFloat(start + 8)
          minX = min(minX, x); minY = min(minY, y); minZ = min(minZ, z)
          maxX = max(maxX, x); maxY = max(maxY, y); maxZ = max(maxZ, z)
        }
      }
    } else {
      for (p in 0 until positions.count) {
        val start = positions.offset + p * positions.stride
        val x = data.getFloat(start)
        val y = data.getFloat(start + 4)
        val z = data.getFloat(start + 8)
        minX = min(minX, x); minY = min(minY, y); minZ = min(minZ, z)
        maxX = max(maxX, x); maxY = max(maxY, y); maxZ = max(maxZ, z)
      }
    }
    val pad = 0.01f
    val bounds = if (minX <= maxX) {
      floatArrayOf(minX - pad, minY - pad, minZ - pad, maxX + pad, maxY + pad, maxZ + pad)
    } else {
      floatArrayOf(-1e6f, -1e6f, -1e6f, 1e6f, 1e6f, 1e6f)
    }
    localBoundsCache[primitive] = bounds
    return bounds
  }

  private fun rayIntersectsBounds(
    bounds: FloatArray,
    origin: FloatArray,
    direction: FloatArray,
    maxT: Float = Float.POSITIVE_INFINITY,
  ): Boolean {
    var tMin = 0f
    var tMax = maxT
    for (axis in 0..2) {
      val d = direction[axis]
      val bMin = bounds[axis]
      val bMax = bounds[axis + 3]
      val o = origin[axis]
      if (abs(d) < 1e-8f) {
        if (o < bMin || o > bMax) return false
      } else {
        val inv = 1f / d
        var t1 = (bMin - o) * inv
        var t2 = (bMax - o) * inv
        if (t1 > t2) { val tmp = t1; t1 = t2; t2 = tmp }
        tMin = max(tMin, t1)
        tMax = min(tMax, t2)
        if (tMin > tMax) return false
      }
    }
    return true
  }

  private fun bvhFor(
    primitive: Primitive,
    data: ByteBuffer,
    positions: Accessor,
    indices: Accessor?,
    count: Int,
    step: Int,
  ): PrimitiveBvh? {
    bvhCache[primitive]?.let { return it }
    val totalTris = if (primitive.mode == 4) count / 3 else count - 2
    if (totalTris <= 96) return null

    val roData = data.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
    val idxOffset = indices?.offset ?: 0
    val idxStride = indices?.stride ?: 0
    val idxType = indices?.type ?: 0
    val posOffset = positions.offset
    val posStride = positions.stride
    val posCount = positions.count

    val triBounds = FloatArray(totalTris * 6)
    val triCx = FloatArray(totalTris)
    val triCy = FloatArray(totalTris)
    val triCz = FloatArray(totalTris)
    val triOrder = IntArray(totalTris) { it }

    fun readVert(idxPos: Int, triOff: Int, slot: Int): Boolean {
      val vIdx = when (idxType) {
        5121 -> roData.get(idxOffset + idxPos * idxStride).toInt() and 0xff
        5123 -> roData.getShort(idxOffset + idxPos * idxStride).toInt() and 0xffff
        5125 -> roData.getInt(idxOffset + idxPos * idxStride)
        else -> idxPos
      }
      if (vIdx !in 0 until posCount) return false
      val start = posOffset + vIdx * posStride
      val x = roData.getFloat(start)
      val y = roData.getFloat(start + 4)
      val z = roData.getFloat(start + 8)
      if (slot == 0) {
        triBounds[triOff] = x; triBounds[triOff + 3] = x
        triBounds[triOff + 1] = y; triBounds[triOff + 4] = y
        triBounds[triOff + 2] = z; triBounds[triOff + 5] = z
      } else {
        if (x < triBounds[triOff]) triBounds[triOff] = x else if (x > triBounds[triOff + 3]) triBounds[triOff + 3] = x
        if (y < triBounds[triOff + 1]) triBounds[triOff + 1] = y else if (y > triBounds[triOff + 4]) triBounds[triOff + 4] = y
        if (z < triBounds[triOff + 2]) triBounds[triOff + 2] = z else if (z > triBounds[triOff + 5]) triBounds[triOff + 5] = z
      }
      return true
    }

    for (t in 0 until totalTris) {
      val base = t * step
      val o6 = t * 6
      val ia = if (primitive.mode == 6) 0 else base
      val ok = readVert(ia, o6, 0) && readVert(base + 1, o6, 1) && readVert(base + 2, o6, 2)
      if (ok) {
        triCx[t] = (triBounds[o6] + triBounds[o6 + 3]) * 0.5f
        triCy[t] = (triBounds[o6 + 1] + triBounds[o6 + 4]) * 0.5f
        triCz[t] = (triBounds[o6 + 2] + triBounds[o6 + 5]) * 0.5f
      } else {
        triBounds[o6] = 1e9f; triBounds[o6 + 1] = 1e9f; triBounds[o6 + 2] = 1e9f
        triBounds[o6 + 3] = -1e9f; triBounds[o6 + 4] = -1e9f; triBounds[o6 + 5] = -1e9f
      }
    }

    val maxNodes = totalTris * 2 + 2
    val nodeBounds = FloatArray(maxNodes * 6)
    val leftOrStart = IntArray(maxNodes)
    val rightOrCount = IntArray(maxNodes)
    var nodeCount = 0

    fun buildNode(start: Int, end: Int): Int {
      val nodeIdx = nodeCount++
      var minX = Float.POSITIVE_INFINITY; var minY = Float.POSITIVE_INFINITY; var minZ = Float.POSITIVE_INFINITY
      var maxX = Float.NEGATIVE_INFINITY; var maxY = Float.NEGATIVE_INFINITY; var maxZ = Float.NEGATIVE_INFINITY
      var cMinX = Float.POSITIVE_INFINITY; var cMinY = Float.POSITIVE_INFINITY; var cMinZ = Float.POSITIVE_INFINITY
      var cMaxX = Float.NEGATIVE_INFINITY; var cMaxY = Float.NEGATIVE_INFINITY; var cMaxZ = Float.NEGATIVE_INFINITY
      for (i in start until end) {
        val t = triOrder[i]
        val o6 = t * 6
        if (triBounds[o6] < minX) minX = triBounds[o6]
        if (triBounds[o6 + 1] < minY) minY = triBounds[o6 + 1]
        if (triBounds[o6 + 2] < minZ) minZ = triBounds[o6 + 2]
        if (triBounds[o6 + 3] > maxX) maxX = triBounds[o6 + 3]
        if (triBounds[o6 + 4] > maxY) maxY = triBounds[o6 + 4]
        if (triBounds[o6 + 5] > maxZ) maxZ = triBounds[o6 + 5]
        val cx = triCx[t]; val cy = triCy[t]; val cz = triCz[t]
        if (cx < cMinX) cMinX = cx; if (cy < cMinY) cMinY = cy; if (cz < cMinZ) cMinZ = cz
        if (cx > cMaxX) cMaxX = cx; if (cy > cMaxY) cMaxY = cy; if (cz > cMaxZ) cMaxZ = cz
      }
      val n6 = nodeIdx * 6
      val pad = 0.004f
      nodeBounds[n6] = minX - pad; nodeBounds[n6 + 1] = minY - pad; nodeBounds[n6 + 2] = minZ - pad
      nodeBounds[n6 + 3] = maxX + pad; nodeBounds[n6 + 4] = maxY + pad; nodeBounds[n6 + 5] = maxZ + pad

      val nTris = end - start
      if (nTris <= 12) {
        leftOrStart[nodeIdx] = start
        rightOrCount[nodeIdx] = nTris
        return nodeIdx
      }
      val dx = cMaxX - cMinX; val dy = cMaxY - cMinY; val dz = cMaxZ - cMinZ
      val axis = if (dx >= dy && dx >= dz) 0 else if (dy >= dz) 1 else 2
      val midCoord = when (axis) {
        0 -> (cMinX + cMaxX) * 0.5f
        1 -> (cMinY + cMaxY) * 0.5f
        else -> (cMinZ + cMaxZ) * 0.5f
      }
      var i = start
      var j = end - 1
      while (i <= j) {
        val c = when (axis) {
          0 -> triCx[triOrder[i]]
          1 -> triCy[triOrder[i]]
          else -> triCz[triOrder[i]]
        }
        if (c < midCoord) {
          i++
        } else {
          val tmp = triOrder[i]
          triOrder[i] = triOrder[j]
          triOrder[j] = tmp
          j--
        }
      }
      val split = if (i <= start + 1 || i >= end - 1) start + nTris / 2 else i
      val leftChild = buildNode(start, split)
      val rightChild = buildNode(split, end)
      leftOrStart[nodeIdx] = leftChild
      rightOrCount[nodeIdx] = -1 - rightChild
      return nodeIdx
    }

    buildNode(0, totalTris)
    return PrimitiveBvh(
      nodeBounds = nodeBounds.copyOf(nodeCount * 6),
      leftOrStart = leftOrStart.copyOf(nodeCount),
      rightOrCount = rightOrCount.copyOf(nodeCount),
      triOrder = triOrder,
    ).also { bvhCache.putIfAbsent(primitive, it) }
  }

  private fun rayBoxEntryT(
    bounds: FloatArray,
    bOff: Int,
    origin: FloatArray,
    direction: FloatArray,
    maxT: Float,
  ): Float {
    var tMin = 0f
    var tMax = maxT
    for (axis in 0..2) {
      val d = direction[axis]
      val bMin = bounds[bOff + axis]
      val bMax = bounds[bOff + axis + 3]
      val o = origin[axis]
      if (abs(d) < 1e-8f) {
        if (o < bMin || o > bMax) return Float.POSITIVE_INFINITY
      } else {
        val inv = 1f / d
        var t1 = (bMin - o) * inv
        var t2 = (bMax - o) * inv
        if (t1 > t2) { val tmp = t1; t1 = t2; t2 = tmp }
        tMin = max(tMin, t1)
        tMax = min(tMax, t2)
        if (tMin > tMax) return Float.POSITIVE_INFINITY
      }
    }
    return tMin
  }

  fun hit(
    primitive: Primitive,
    origin: FloatArray,
    direction: FloatArray,
    depth: Float,
    maxT: Float = Float.POSITIVE_INFINITY,
  ): Float? {
    val srcData = binary ?: return null
    val data = srcData.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
    val positions = primitive.positions ?: return null
    val indices = primitive.indices
    if (primitive.indexed && indices == null) return null
    val count = indices?.count ?: positions.count
    val step = if (primitive.mode == 4) 3 else 1
    if (primitive.mode !in 4..6 || count < 3) return null
    if (!rayIntersectsBounds(localBoundsFor(primitive, data, positions), origin, direction, maxT)) return null

    val scratch = scratchThreadLocal.get() ?: ScratchBuffers()
    val v = scratch.verts
    var nearest: Float? = null
    var error = Float.POSITIVE_INFINITY
    val idxOffset = indices?.offset ?: 0
    val idxStride = indices?.stride ?: 0
    val idxType = indices?.type ?: 0
    val posOffset = positions.offset
    val posStride = positions.stride
    val posCount = positions.count

    fun readVertex(index: Int, dstOff: Int): Boolean {
      val position = when (idxType) {
        5121 -> data.get(idxOffset + index * idxStride).toInt() and 0xff
        5123 -> data.getShort(idxOffset + index * idxStride).toInt() and 0xffff
        5125 -> data.getInt(idxOffset + index * idxStride)
        else -> index
      }
      if (position !in 0 until posCount) return false
      val start = posOffset + position * posStride
      v[dstOff] = data.getFloat(start)
      v[dstOff + 1] = data.getFloat(start + 4)
      v[dstOff + 2] = data.getFloat(start + 8)
      return true
    }

    fun testTriBase(base: Int, curLimit: Float) {
      val ia = if (primitive.mode == 6) 0 else base
      if (!readVertex(ia, 0) || !readVertex(base + 1, 3) || !readVertex(base + 2, 6)) return
      val t = triangleDepthFlat(v, origin, direction) ?: return
      if (t >= curLimit) return
      val delta = if (depth.isFinite()) abs(t - depth) else t
      if (delta < error) {
        nearest = t
        error = delta
      }
    }

    val bvh = bvhFor(primitive, data, positions, indices, count, step)
    if (bvh != null) {
      var curMax = maxT
      val stack = scratch.stack
      var sp = 0
      stack[sp++] = 0
      while (sp > 0) {
        val node = stack[--sp]
        val roc = bvh.rightOrCount[node]
        if (roc > 0) {
          val start = bvh.leftOrStart[node]
          val end = start + roc
          for (i in start until end) {
            testTriBase(bvh.triOrder[i] * step, curMax)
            if (!depth.isFinite() && nearest != null) curMax = min(curMax, nearest!!)
          }
        } else {
          val left = bvh.leftOrStart[node]
          val right = -1 - roc
          val tL = rayBoxEntryT(bvh.nodeBounds, left * 6, origin, direction, curMax)
          val tR = rayBoxEntryT(bvh.nodeBounds, right * 6, origin, direction, curMax)
          if (tL < curMax && tR < curMax) {
            if (tL <= tR) {
              if (sp + 2 <= stack.size) { stack[sp++] = right; stack[sp++] = left }
            } else {
              if (sp + 2 <= stack.size) { stack[sp++] = left; stack[sp++] = right }
            }
          } else if (tL < curMax && sp + 1 <= stack.size) {
            stack[sp++] = left
          } else if (tR < curMax && sp + 1 <= stack.size) {
            stack[sp++] = right
          }
        }
      }
      return nearest
    }

    for (i in 0 until count - 2 step step) {
      testTriBase(i, maxT)
    }
    return nearest
  }

  private fun triangleDepthFlat(v: FloatArray, o: FloatArray, d: FloatArray): Float? {
    val ax = v[0]; val ay = v[1]; val az = v[2]
    val ex = v[3] - ax; val ey = v[4] - ay; val ez = v[5] - az
    val fx = v[6] - ax; val fy = v[7] - ay; val fz = v[8] - az
    val px = d[1] * fz - d[2] * fy; val py = d[2] * fx - d[0] * fz; val pz = d[0] * fy - d[1] * fx
    val determinant = ex * px + ey * py + ez * pz
    if (abs(determinant) < 1e-10f) return null
    val x = o[0] - ax; val y = o[1] - ay; val z = o[2] - az
    val u = (x * px + y * py + z * pz) / determinant
    if (u < -0.0001f || u > 1.0001f) return null
    val qx = y * ez - z * ey; val qy = z * ex - x * ez; val qz = x * ey - y * ex
    val vCoord = (d[0] * qx + d[1] * qy + d[2] * qz) / determinant
    if (vCoord < -0.0001f || u + vCoord > 1.0001f) return null
    return ((fx * qx + fy * qy + fz * qz) / determinant).takeIf { it.isFinite() && it > 0f }
  }

  fun forEachShadowTriangle(
    primitive: Primitive,
    maxTriangles: Int = 1800,
    action: (ax: Float, ay: Float, az: Float, bx: Float, by: Float, bz: Float, cx: Float, cy: Float, cz: Float) -> Unit,
  ) {
    val data = binary ?: return
    val positions = primitive.positions ?: return
    val indices = primitive.indices
    if (primitive.indexed && indices == null) return
    if (primitive.mode !in 4..6) return
    val count = indices?.count ?: positions.count
    val triStep = if (primitive.mode == 4) 3 else 1
    val totalTris = if (primitive.mode == 4) count / 3 else count - 2
    if (totalTris <= 0) return
    val strideTris = 1 + (totalTris - 1) / maxTriangles

    fun vertexIndex(i: Int): Int {
      val off = indices?.let { it.offset + i * it.stride }
      val v = when (indices?.type) {
        5121 -> data.get(off!!).toInt() and 0xff
        5123 -> data.getShort(off!!).toInt() and 0xffff
        5125 -> data.getInt(off!!)
        else -> i
      }
      return if (v in 0 until positions.count) v else -1
    }

    for (tri in 0 until totalTris step strideTris) {
      val base = tri * triStep
      val i0 = vertexIndex(if (primitive.mode == 6) 0 else base)
      val i1 = vertexIndex(base + 1)
      val i2 = vertexIndex(base + 2)
      if (i0 < 0 || i1 < 0 || i2 < 0) continue
      val p0 = positions.offset + i0 * positions.stride
      val p1 = positions.offset + i1 * positions.stride
      val p2 = positions.offset + i2 * positions.stride
      action(
        data.getFloat(p0), data.getFloat(p0 + 4), data.getFloat(p0 + 8),
        data.getFloat(p1), data.getFloat(p1 + 4), data.getFloat(p1 + 8),
        data.getFloat(p2), data.getFloat(p2 + 4), data.getFloat(p2 + 8),
      )
    }
  }

  companion object {
    internal fun normalizeMaterialName(name: String): String =
      name.replace("\\u0022", "")
        .replace("\\u0027", "")
        .replace("\\\"", "")
        .replace("\\", "")
        .replace("\"", "")
        .replace("'", "")
        .trim()
        .lowercase()
    fun readFingerprint(source: ByteBuffer): String? {
      val data = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
      data.rewind()
      if (data.remaining() < 20 || data.getInt(0) != 0x46546c67 || data.getInt(4) != 2) return null
      val jsonLength = data.getInt(12)
      if (jsonLength !in 1..data.limit() - 20 || data.getInt(16) != 0x4e4f534a) return null
      val jsonBytes = ByteArray(jsonLength)
      data.position(20)
      data.get(jsonBytes)
      return CRC32().apply { update(jsonBytes) }.value.toString(16)
    }

    fun read(source: ByteBuffer, overrideFingerprint: String? = null): VisualizationGlbMaterials? {
      val data = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
      data.rewind()
      if (data.remaining() < 20 || data.getInt(0) != 0x46546c67 || data.getInt(4) != 2) return null
      val jsonLength = data.getInt(12)
      if (jsonLength !in 1..data.limit() - 20 || data.getInt(16) != 0x4e4f534a) return null
      val jsonBytes = ByteArray(jsonLength)
      data.position(20)
      data.get(jsonBytes)
      val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
      val nodes = root.optJSONArray("nodes")
      val meshes = root.optJSONArray("meshes") ?: return null
      val views = root.optJSONArray("bufferViews")
      val accessors = root.optJSONArray("accessors")
      val textures = root.optJSONArray("textures")
      val images = root.optJSONArray("images")
      val binaryStart = data.position() + 8L
      val binarySize = if (data.remaining() >= 8 && data.getInt(data.position() + 4) == 0x004e4942) {
        data.getInt(data.position()).takeIf { it >= 0 && binaryStart + it <= data.limit() } ?: 0
      } else 0
      val verticalGrain = mutableSetOf<Int>()
      val imageMeans = mutableMapOf<Int, List<Float>>()
      val imageClassCache = mutableMapOf<Int, TextureClass>()

      fun classifyColorTexture(texIndex: Int): TextureClass {
        if (texIndex < 0 || textures == null || images == null || views == null || binarySize <= 0) {
          return TextureClass.NONE
        }
        val sourceIdx = textures.optJSONObject(texIndex)?.optInt("source", -1) ?: -1
        if (sourceIdx < 0) return TextureClass.NONE
        imageClassCache[sourceIdx]?.let { return it }
        val result = runCatching {
          val bvIdx = images.optJSONObject(sourceIdx)?.optInt("bufferView", -1) ?: -1
          val view = views.optJSONObject(bvIdx) ?: return@runCatching TextureClass.NONE
          if (view.optInt("buffer") != 0) return@runCatching TextureClass.NONE
          val bvOffset = view.optInt("byteOffset").toLong()
          val bvLength = view.optInt("byteLength")
          if (bvOffset < 0 || bvLength !in 256..(16 * 1024 * 1024) || bvOffset + bvLength > binarySize) {
            return@runCatching TextureClass.NONE
          }
          val bytes = ByteArray(bvLength)
          val copy = data.asReadOnlyBuffer()
          copy.position((binaryStart + bvOffset).toInt())
          copy.get(bytes)
          GlbMaterialAnalyzer.analyzeTextureThumbnail(bytes) { mean, vertical ->
            imageMeans[sourceIdx] = mean
            if (vertical) verticalGrain.add(sourceIdx)
          }
        }.getOrDefault(TextureClass.NONE)
        imageClassCache[sourceIdx] = result
        return result
      }

      val materialList = root.optJSONArray("materials")
      val names = List(materialList?.length() ?: 0) { materialList?.optJSONObject(it)?.optString("name").orEmpty() }
      val descriptions = names.indices.map { index ->
        val material = materialList?.optJSONObject(index)
        val extensions = material?.optJSONObject("extensions")
        val trans = extensions?.optJSONObject("KHR_materials_transmission")
        val transmission = (trans?.optDouble("transmissionFactor", 0.0) ?: 0.0) > 0.001
        val pbr = material?.optJSONObject("pbrMetallicRoughness")
        val roughness = pbr?.optDouble("roughnessFactor", 1.0) ?: 1.0
        val packed = pbr?.has("metallicRoughnessTexture") == true
        val specular = extensions?.optJSONObject("KHR_materials_specular")
        val explicitMetallic = pbr?.has("metallicFactor") == true &&
          pbr.optDouble("metallicFactor", 0.0) > .5
        val emissive = material?.optJSONArray("emissiveFactor")
        val baseColor = pbr?.optJSONArray("baseColorFactor")
        val transparent = material?.optString("alphaMode") == "BLEND" || transmission
        val masked = material?.optString("alphaMode") == "MASK"
        val unlit = extensions?.has("KHR_materials_unlit") == true
        val hasNormal = material?.has("normalTexture") == true
        val baseColorTex = pbr?.optJSONObject("baseColorTexture")
        val texClass = if (baseColorTex != null && !hasNormal && !transparent && !masked && !unlit) {
          classifyColorTexture(baseColorTex.optInt("index", -1))
        } else TextureClass.NONE
        val image = baseColorTex?.let { textures?.optJSONObject(it.optInt("index", -1))?.optInt("source", -1) }
        Description(
          transparent = transparent,
          transmission = transmission,
          mirrorLike = roughness < .08 && !packed,
          masked = masked,
          unlit = unlit,
          hasColorMap = baseColorTex != null,
          hasSurfaceMaps = packed || hasNormal ||
            material?.has("occlusionTexture") == true || material?.has("emissiveTexture") == true,
          authoredFinish = roughness >= .08 && roughness < .97 ||
            listOf("KHR_materials_clearcoat", "KHR_materials_sheen", "KHR_materials_iridescence",
              "KHR_materials_anisotropy", "KHR_materials_pbrSpecularGlossiness", "KHR_materials_volume")
              .any { extensions?.has(it) == true } ||
            specular?.has("specularTexture") == true || specular?.has("specularColorTexture") == true ||
            emissive?.let { (0 until it.length()).any { i -> it.optDouble(i, 0.0) > .001 } } == true,
          explicitMetallic = explicitMetallic,
          emissiveR = emissive?.optDouble(0, 0.0)?.toFloat() ?: 0f,
          emissiveG = emissive?.optDouble(1, 0.0)?.toFloat() ?: 0f,
          emissiveB = emissive?.optDouble(2, 0.0)?.toFloat() ?: 0f,
          baseColorR = baseColor?.optDouble(0, 1.0)?.toFloat() ?: 1f,
          baseColorG = baseColor?.optDouble(1, 1.0)?.toFloat() ?: 1f,
          baseColorB = baseColor?.optDouble(2, 1.0)?.toFloat() ?: 1f,
          baseColorA = baseColor?.optDouble(3, 1.0)?.toFloat() ?: 1f,
          roughnessFactor = roughness.toFloat(),
          hasMetallicRoughnessMap = packed,
          hasNormalMap = hasNormal,
          hasOcclusionMap = material?.has("occlusionTexture") == true,
          verticalGrain = image != null && image in verticalGrain,
          diffuseMean = image?.let { imageMeans[it] },
          textureClass = texClass,
          metallicOmitted = pbr == null || !pbr.has("metallicFactor"),
          missingPbrBlock = pbr == null,
        )
      }
      fun accessor(index: Int, kind: Int): Accessor? {
        val desc = accessors?.optJSONObject(index) ?: return null
        if (desc.has("sparse")) return null
        val view = views?.optJSONObject(desc.optInt("bufferView", -1)) ?: return null
        if (view.optInt("buffer") != 0 || view.optJSONObject("extensions")?.has("EXT_meshopt_compression") == true) return null
        val type = desc.optInt("componentType")
        val element = when (kind) {
          0 -> {
            if (type != 5126 || desc.optString("type") != "VEC3") return null
            12
          }
          1 -> {
            if (desc.optString("type") != "SCALAR") return null
            when (type) { 5121 -> 1; 5123 -> 2; 5125 -> 4; else -> return null }
          }
          else -> {
            if (type != 5126 || desc.optString("type") != "VEC2") return null
            8
          }
        }
        val viewOffset = view.optInt("byteOffset").toLong()
        val relative = desc.optInt("byteOffset").toLong()
        val stride = view.optInt("byteStride", element)
        val count = desc.optInt("count")
        if (viewOffset < 0 || relative < 0 || stride < element || count <= 0) return null
        val length = relative + (count - 1L) * stride + element
        if (length > view.optInt("byteLength") || viewOffset + length > binarySize) return null
        return Accessor((binaryStart + viewOffset + relative).toInt(), stride, count, type)
      }
      val meshSlots = List(meshes.length()) { meshIndex ->
        val primitives = meshes.getJSONObject(meshIndex).getJSONArray("primitives")
        List(primitives.length()) { index ->
          val primitive = primitives.getJSONObject(index)
          val notDraco = primitive.optJSONObject("extensions")?.has("KHR_draco_mesh_compression") != true
          val matIdx = primitive.optInt("material", -1)
          val attrs = primitive.optJSONObject("attributes")
          val posAcc = if (notDraco) accessor(attrs?.optInt("POSITION", -1) ?: -1, 0) else null
          val idxAcc = if (notDraco) accessor(primitive.optInt("indices", -1), 1) else null
          val uvAcc = if (notDraco) accessor(attrs?.optInt("TEXCOORD_0", -1) ?: -1, 2) else null
          val uvDensity = if (posAcc != null && uvAcc != null) {
            GlbMaterialAnalyzer.sampleUvDensity(data, posAcc, uvAcc, idxAcc, primitive.has("indices"), primitive.optInt("mode", 4))
          } else null
          Primitive(
            matIdx,
            posAcc,
            idxAcc,
            primitive.has("indices"),
            primitive.optInt("mode", 4),
            uvDensity,
            deformed = primitive.has("targets") || attrs?.has("JOINTS_0") == true,
          )
        }
      }
      val byName = mutableMapOf<String, MutableList<List<Primitive>>>()
      for (index in 0 until (nodes?.length() ?: 0)) {
        val node = nodes?.optJSONObject(index) ?: continue
        val slots = meshSlots.getOrNull(node.optInt("mesh", -1)) ?: continue
        val name = node.optString("name").ifEmpty { meshes.getJSONObject(node.getInt("mesh")).optString("name") }
        val group = byName.getOrPut(name) { mutableListOf() }
        if (slots !in group) group.add(slots)
      }
      val signatures = meshSlots.distinct().groupBy { primitives ->
        primitives.map { names.getOrNull(it.material).orEmpty() }
      }
      val fingerprint = overrideFingerprint ?: CRC32().apply { update(jsonBytes) }.value.toString(16)
      return VisualizationGlbMaterials(names, descriptions, byName, signatures,
        data.takeIf { meshSlots.any { slots -> slots.any { it.positions != null } } }, fingerprint)
    }
  }
}
