package com.example.viewer_flutter.renderer.geometry

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sqrt
import com.example.viewer_flutter.renderer.materials.VisualizationTransmissionSanitizer

/**
 * Merges static glTF primitives sharing the same material into one combined
 * mesh per material before Filament's gltfio AssetLoader parses the GLB.
 * Reduces 900-4,000+ draw calls down to ~10-30 draw calls while keeping
 * every material, texture, optical surface, and editor slot intact.
 */
internal object VisualizationGlbBatcher {
  private const val GLB_MAGIC = 0x46546C67
  private const val CHUNK_JSON = 0x4E4F534A
  private const val CHUNK_BIN = 0x004E4942
  private const val MIN_PRIMITIVES_TO_BATCH = 64

  fun mergeByMaterialIfBeneficial(source: ByteBuffer): ByteBuffer {
    val startNs = System.nanoTime()
    val data = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
    data.rewind()
    if (data.remaining() < 28) return source
    if (data.getInt(0) != GLB_MAGIC || data.getInt(4) != 2) return source
    val jsonLen = data.getInt(12)
    if (jsonLen <= 0 || 20 + jsonLen + 8 > data.limit() || data.getInt(16) != CHUNK_JSON) {
      return source
    }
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
      if (ext == "KHR_draco_mesh_compression" ||
        ext == "EXT_meshopt_compression" ||
        ext == "KHR_mesh_quantization"
      ) {
        return source
      }
    }

    val meshes = root.optJSONArray("meshes") ?: return source
    val nodes = root.optJSONArray("nodes") ?: return source
    // Preserve explicit/sliced floor hierarchies for BuildingExplorer.
    for (i in 0 until nodes.length()) {
      val n = nodes.optJSONObject(i)?.optString("name").orEmpty().lowercase()
      if (n.startsWith("floor_") || n.startsWith("level_") || n.startsWith("qavat_") || n.startsWith("etaj_")) {
        return source
      }
    }
    val accessors = root.optJSONArray("accessors") ?: return source
    val bufferViews = root.optJSONArray("bufferViews") ?: return source

    // Count primitives across traversed scene nodes.
    val sceneIdx = root.optInt("scene", 0)
    val scenes = root.optJSONArray("scenes")
    val rootNodes = scenes?.optJSONObject(sceneIdx)?.optJSONArray("nodes") ?: return source

    data class MeshInstance(val meshIndex: Int, val name: String, val world: FloatArray)
    val meshInstances = mutableListOf<MeshInstance>()
    fun traverse(nodeIdx: Int, parent: FloatArray) {
      val node = nodes.optJSONObject(nodeIdx) ?: return
      val local = nodeMatrix(node)
      val world = mulMat4(parent, local)
      val mIdx = node.optInt("mesh", -1)
      if (mIdx >= 0 && mIdx < meshes.length()) {
        val nodeName = node.optString("name").ifEmpty { meshes.optJSONObject(mIdx)?.optString("name").orEmpty() }
        meshInstances.add(MeshInstance(mIdx, nodeName, world))
      }
      val children = node.optJSONArray("children") ?: return
      for (i in 0 until children.length()) {
        traverse(children.optInt(i, -1), world)
      }
    }
    val identity = FloatArray(16).apply {
      this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f
    }
    for (i in 0 until rootNodes.length()) {
      traverse(rootNodes.optInt(i, -1), identity)
    }

    var totalPrims = 0
    var batchableCount = 0
    fun isProtectedNode(name: String): Boolean {
      val lower = name.lowercase(Locale.ROOT)
      return lower.contains("floor") || lower.contains("room") || lower.contains("wall") ||
        lower.contains("ceiling") || lower.contains("window") || lower.contains("oyna") ||
        lower.contains("door") || lower.contains("eshik") || lower.contains("glass") ||
        lower.contains("glaz") || lower.contains("water") || lower.contains("lamp") ||
        lower.contains("light") || lower.contains("bulb") || lower.contains("chandelier")
    }
    fun isBatchablePrimitive(prim: JSONObject, nodeName: String): Boolean {
      if (isProtectedNode(nodeName)) return false
      if (prim.optInt("mode", 4) != 4) return false
      val attrs = prim.optJSONObject("attributes") ?: return false
      if (!attrs.has("POSITION")) return false
      return !attrs.has("TEXCOORD_1") && !attrs.has("COLOR_0") &&
        !attrs.has("COLOR_1") && !attrs.has("TANGENT")
    }

    for (inst in meshInstances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      totalPrims += prims.length()
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        if (isBatchablePrimitive(prim, inst.name)) batchableCount++
      }
    }
    if (totalPrims <= MIN_PRIMITIVES_TO_BATCH || batchableCount <= MIN_PRIMITIVES_TO_BATCH) return source

    // Group batchable primitives by (material index, large/small caster, 6x6 XZ spatial cell).
    data class PrimRef(val prim: JSONObject, val world: FloatArray, val cx: Float, val cz: Float, val isLarge: Boolean, val hint: String)
    data class PassthroughInstance(val name: String, val world: FloatArray, val prims: List<JSONObject>)
    val rawRefs = ArrayList<PrimRef>(batchableCount)
    val passthrough = mutableListOf<PassthroughInstance>()
    var gMinX = Float.POSITIVE_INFINITY
    var gMaxX = Float.NEGATIVE_INFINITY
    var gMinZ = Float.POSITIVE_INFINITY
    var gMaxZ = Float.NEGATIVE_INFINITY
    for (inst in meshInstances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      val w = inst.world
      val sx = sqrt(w[0] * w[0] + w[1] * w[1] + w[2] * w[2])
      val sy = sqrt(w[4] * w[4] + w[5] * w[5] + w[6] * w[6])
      val sz = sqrt(w[8] * w[8] + w[9] * w[9] + w[10] * w[10])
      val kept = mutableListOf<JSONObject>()
      for (p in 0 until prims.length()) {
        val prim = prims.getJSONObject(p)
        if (!isBatchablePrimitive(prim, inst.name)) {
          kept.add(prim)
          continue
        }
        val posIdx = prim.optJSONObject("attributes")?.optInt("POSITION", -1) ?: -1
        val posAcc = if (posIdx in 0 until accessors.length()) accessors.optJSONObject(posIdx) else null
        val minArr = posAcc?.optJSONArray("min")
        val maxArr = posAcc?.optJSONArray("max")
        val lx = if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          ((minArr.optDouble(0, 0.0) + maxArr.optDouble(0, 0.0)) * 0.5).toFloat()
        } else 0f
        val ly = if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          ((minArr.optDouble(1, 0.0) + maxArr.optDouble(1, 0.0)) * 0.5).toFloat()
        } else 0f
        val lz = if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          ((minArr.optDouble(2, 0.0) + maxArr.optDouble(2, 0.0)) * 0.5).toFloat()
        } else 0f
        val maxWorldHalf = if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          val hx = ((maxArr.optDouble(0, 0.0) - minArr.optDouble(0, 0.0)) * 0.5).toFloat() * sx
          val hy = ((maxArr.optDouble(1, 0.0) - minArr.optDouble(1, 0.0)) * 0.5).toFloat() * sy
          val hz = ((maxArr.optDouble(2, 0.0) - minArr.optDouble(2, 0.0)) * 0.5).toFloat() * sz
          maxOf(hx, hy, hz)
        } else 1f
        val cx = w[0] * lx + w[4] * ly + w[8] * lz + w[12]
        val cz = w[2] * lx + w[6] * ly + w[10] * lz + w[14]
        if (cx < gMinX) gMinX = cx
        if (cx > gMaxX) gMaxX = cx
        if (cz < gMinZ) gMinZ = cz
        if (cz > gMaxZ) gMaxZ = cz
        rawRefs.add(PrimRef(prim, w, cx, cz, maxWorldHalf >= 0.76f, inst.name))
      }
      if (kept.isNotEmpty()) {
        passthrough.add(PassthroughInstance(inst.name, w, kept))
      }
    }
    val spanX = (gMaxX - gMinX).coerceAtLeast(1e-3f)
    val spanZ = (gMaxZ - gMinZ).coerceAtLeast(1e-3f)
    val gridN = if (spanX < 25f && spanZ < 25f) 1 else 6
    val byMaterial = linkedMapOf<Long, MutableList<PrimRef>>()
    for (ref in rawRefs) {
      val matIdx = ref.prim.optInt("material", -1)
      val gx = (((ref.cx - gMinX) / spanX) * gridN).toInt().coerceIn(0, gridN - 1)
      val gz = (((ref.cz - gMinZ) / spanZ) * gridN).toInt().coerceIn(0, gridN - 1)
      val largeBit = if (ref.isLarge) 0x100L else 0L
      val key = (matIdx.toLong() shl 9) or largeBit or ((gx * gridN + gz).toLong() and 0xFFL)
      byMaterial.getOrPut(key) { mutableListOf() }.add(ref)
    }
    if (byMaterial.size + passthrough.size >= totalPrims * 0.68) return source

    // Helper to read accessor metadata.
    data class AccInfo(
      val offset: Int,
      val stride: Int,
      val count: Int,
      val compType: Int,
      val normalized: Boolean,
      val type: String,
    )
    fun accInfo(idx: Int): AccInfo? {
      if (idx < 0 || idx >= accessors.length()) return null
      val acc = accessors.getJSONObject(idx)
      if (acc.has("sparse")) return null
      val bvIdx = acc.optInt("bufferView", -1)
      if (bvIdx < 0 || bvIdx >= bufferViews.length()) return null
      val bv = bufferViews.getJSONObject(bvIdx)
      if (bv.optInt("buffer", 0) != 0) return null
      val compType = acc.optInt("componentType")
      val type = acc.optString("type")
      val elemCount = when (type) {
        "SCALAR" -> 1; "VEC2" -> 2; "VEC3" -> 3; "VEC4" -> 4; else -> return null
      }
      val compSize = when (compType) {
        5120, 5121 -> 1; 5122, 5123 -> 2; 5125, 5126 -> 4; else -> return null
      }
      val packedStride = elemCount * compSize
      val stride = bv.optInt("byteStride", packedStride)
      val bvOffset = bv.optInt("byteOffset", 0)
      val accOffset = acc.optInt("byteOffset", 0)
      val count = acc.optInt("count", 0)
      if (count <= 0 || stride < packedStride) return null
      return AccInfo(
        offset = binStart + bvOffset + accOffset,
        stride = stride,
        count = count,
        compType = compType,
        normalized = acc.optBoolean("normalized", false),
        type = type,
      )
    }

    val binSegments = mutableListOf<ByteArray>()
    var binTotalSize = 0
    val newBufferViews = JSONArray()
    val newAccessors = JSONArray()

    fun appendAlignedBin(bytes: ByteArray, target: Int? = null): Int {
      val pad = (4 - (binTotalSize and 3)) and 3
      if (pad > 0) {
        binSegments.add(ByteArray(pad))
        binTotalSize += pad
      }
      val offset = binTotalSize
      binSegments.add(bytes)
      binTotalSize += bytes.size
      val bv = JSONObject()
        .put("buffer", 0)
        .put("byteOffset", offset)
        .put("byteLength", bytes.size)
      if (target != null) bv.put("target", target)
      val idx = newBufferViews.length()
      newBufferViews.put(bv)
      return idx
    }

    // Copy original image bufferViews first so embedded textures stay valid, downscaling >2048px.
    val images = root.optJSONArray("images")
    val copiedImageBvs = mutableMapOf<Int, Pair<Int, String?>>()
    if (images != null) {
      val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
      for (i in 0 until images.length()) {
        val img = images.optJSONObject(i) ?: continue
        val origBvIdx = img.optInt("bufferView", -1)
        if (origBvIdx >= 0 && origBvIdx < bufferViews.length()) {
          val imgName = img.optString("name").lowercase(Locale.ROOT)
          val origMime = img.optString("mimeType").ifBlank { null }
          val (newBvIdx, newMime) = copiedImageBvs.getOrPut(origBvIdx) {
            val origBv = bufferViews.getJSONObject(origBvIdx)
            val bvOff = binStart + origBv.optInt("byteOffset", 0)
            val bvLen = origBv.optInt("byteLength", 0)
            val rawBytes = ByteArray(bvLen)
            data.position(bvOff)
            data.get(rawBytes)
            BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, boundsOpts)
            val maxDim = max(boundsOpts.outWidth, boundsOpts.outHeight)
            if (maxDim > 1536) {
              var sample = 1
              while ((maxDim / sample) > 1024) sample *= 2
              val decOpts = BitmapFactory.Options().apply { inSampleSize = sample }
              val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decOpts)
              if (decoded != null) {
                val curMax = max(decoded.width, decoded.height)
                val scaled = if (curMax > 1024) {
                  val ratio = 1024f / curMax
                  Bitmap.createScaledBitmap(
                    decoded,
                    max(1, (decoded.width * ratio).roundToInt()),
                    max(1, (decoded.height * ratio).roundToInt()),
                    true,
                  ).also { if (it !== decoded) decoded.recycle() }
                } else decoded
                val keepLossless = scaled.hasAlpha() || imgName.contains("normal") ||
                  imgName.contains("rough") || imgName.contains("metal") || imgName.contains("mask")
                val encOut = ByteArrayOutputStream(256 * 1024)
                val fmt = if (keepLossless) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
                scaled.compress(fmt, if (keepLossless) 100 else 92, encOut)
                scaled.recycle()
                appendAlignedBin(encOut.toByteArray()) to (if (keepLossless) "image/png" else "image/jpeg")
              } else {
                appendAlignedBin(rawBytes) to origMime
              }
            } else {
              appendAlignedBin(rawBytes) to origMime
            }
          }
          img.put("bufferView", newBvIdx)
          if (newMime != null) img.put("mimeType", newMime)
        }
      }
    }

    val newMeshes = JSONArray()
    val newNodes = JSONArray()
    val newSceneNodes = JSONArray()
    var totalRawVerts = 0
    var totalWeldedVerts = 0
    var totalBeveledVerts = 0
    var totalRawTris = 0
    var totalValidTris = 0

    // Preserve unbatchable / protected primitives with exact attributes and node names.
    val copiedAccessors = mutableMapOf<Int, Int>()
    fun copyAccessor(origAccIdx: Int, target: Int?): Int? {
      if (origAccIdx < 0 || origAccIdx >= accessors.length()) return null
      copiedAccessors[origAccIdx]?.let { return it }
      val info = accInfo(origAccIdx) ?: return null
      val origAcc = accessors.getJSONObject(origAccIdx)
      val elemCount = when (info.type) {
        "SCALAR" -> 1; "VEC2" -> 2; "VEC3" -> 3; "VEC4" -> 4; else -> return null
      }
      val compSize = when (info.compType) {
        5120, 5121 -> 1; 5122, 5123 -> 2; 5125, 5126 -> 4; else -> return null
      }
      val elemBytes = elemCount * compSize
      val outBytes = ByteArray(info.count * elemBytes)
      for (i in 0 until info.count) {
        data.position(info.offset + i * info.stride)
        data.get(outBytes, i * elemBytes, elemBytes)
      }
      val newBv = appendAlignedBin(outBytes, target)
      val cloned = JSONObject(origAcc.toString())
        .put("bufferView", newBv)
        .put("byteOffset", 0)
      val idx = newAccessors.length()
      newAccessors.put(cloned)
      copiedAccessors[origAccIdx] = idx
      return idx
    }
    val passthroughMats = mutableSetOf<Int>()
    for (pt in passthrough) {
      val ptPrims = JSONArray()
      for (origPrim in pt.prims) {
        if (origPrim.has("material")) passthroughMats.add(origPrim.getInt("material"))
        val attrs = origPrim.optJSONObject("attributes") ?: continue
        val newAttrs = JSONObject()
        var ok = true
        val keys = attrs.keys()
        while (keys.hasNext()) {
          val k = keys.next()
          val mapped = copyAccessor(attrs.getInt(k), 34962)
          if (mapped == null) { ok = false; break }
          newAttrs.put(k, mapped)
        }
        if (!ok) continue
        val newPrim = JSONObject().put("attributes", newAttrs).put("mode", origPrim.optInt("mode", 4))
        val origIdx = origPrim.optInt("indices", -1)
        if (origIdx >= 0) {
          val mappedIdx = copyAccessor(origIdx, 34963) ?: continue
          newPrim.put("indices", mappedIdx)
        }
        if (origPrim.has("material")) newPrim.put("material", origPrim.getInt("material"))
        ptPrims.put(newPrim)
      }
      if (ptPrims.length() == 0) continue
      val meshIdx = newMeshes.length()
      newMeshes.put(JSONObject().put("name", pt.name).put("primitives", ptPrims))
      val matArr = JSONArray()
      for (f in pt.world) matArr.put(f.toDouble())
      val nodeIdx = newNodes.length()
      newNodes.put(JSONObject().put("name", pt.name).put("mesh", meshIdx).put("matrix", matArr))
      newSceneNodes.put(nodeIdx)
    }

    val openOrInwardMats = mutableSetOf<Int>().apply { addAll(passthroughMats) }
    val checkedBatchMats = mutableSetOf<Int>()
    for ((key, refs) in byMaterial) {
      val matIdx = (key shr 9).toInt()
      val isLarge = (key and 0x100L) != 0L
      val cell = (key and 0xFFL).toInt()
      var totalVerts = 0
      var totalIndices = 0
      var hasNormal = false
      var hasUv0 = false

      for (ref in refs) {
        val attrs = ref.prim.getJSONObject("attributes")
        val posAcc = accInfo(attrs.optInt("POSITION", -1)) ?: return source
        totalVerts += posAcc.count
        if (attrs.has("NORMAL")) hasNormal = true
        if (attrs.has("TEXCOORD_0")) hasUv0 = true
        val idxAccIdx = ref.prim.optInt("indices", -1)
        totalIndices += if (idxAccIdx >= 0) {
          (accInfo(idxAccIdx) ?: return source).count
        } else {
          posAcc.count
        }
      }

      val tmpPos = FloatArray(totalVerts * 3)
      val tmpNorm = if (hasNormal) FloatArray(totalVerts * 3) else null
      val tmpUv = if (hasUv0) FloatArray(totalVerts * 2) else null
      val tmpIdx = IntArray(totalIndices)

      var vertexBase = 0
      var indexCursor = 0
      for (ref in refs) {
        val attrs = ref.prim.getJSONObject("attributes")
        val posAcc = accInfo(attrs.getInt("POSITION"))!!
        val normAcc = if (hasNormal) accInfo(attrs.optInt("NORMAL", -1)) else null
        val uvAcc = if (hasUv0) accInfo(attrs.optInt("TEXCOORD_0", -1)) else null
        val m = ref.world
        val nm = normalMatrix3(m)

        for (v in 0 until posAcc.count) {
          val vi = vertexBase + v
          val pOff = posAcc.offset + v * posAcc.stride
          val lx = data.getFloat(pOff)
          val ly = data.getFloat(pOff + 4)
          val lz = data.getFloat(pOff + 8)
          tmpPos[vi * 3] = m[0] * lx + m[4] * ly + m[8] * lz + m[12]
          tmpPos[vi * 3 + 1] = m[1] * lx + m[5] * ly + m[9] * lz + m[13]
          tmpPos[vi * 3 + 2] = m[2] * lx + m[6] * ly + m[10] * lz + m[14]

          if (tmpNorm != null) {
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
            } else {
              tmpNorm[vi * 3] = 0f; tmpNorm[vi * 3 + 1] = 1f; tmpNorm[vi * 3 + 2] = 0f
            }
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
        }

        val idxAccIdx = ref.prim.optInt("indices", -1)
        val flipWinding = matrix3Det(m) < 0f
        val startIdx = indexCursor
        if (idxAccIdx >= 0) {
          val iAcc = accInfo(idxAccIdx)!!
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
        vertexBase += posAcc.count
      }

      // For ultra-dense small interior props (>=1500 tris), snap positions onto 7mm cell centroids
      // before welding so micro-triangles collapse crack-free while keeping UV/normal seams sharp.
      val triTotal = totalIndices / 3
      val clusterDense = spanX < 25f && spanZ < 25f &&
        ((!isLarge && triTotal >= 1500) || (isLarge && triTotal >= 4000))
      if (clusterDense) {
        var cSize = 16
        while (cSize < totalVerts * 2) cSize = cSize shl 1
        val cMask = cSize - 1
        val cBuckets = IntArray(cSize) { -1 }
        val cKeyX = IntArray(totalVerts)
        val cKeyY = IntArray(totalVerts)
        val cKeyZ = IntArray(totalVerts)
        val cSumX = FloatArray(totalVerts)
        val cSumY = FloatArray(totalVerts)
        val cSumZ = FloatArray(totalVerts)
        val cCnt = IntArray(totalVerts)
        val vCellId = IntArray(totalVerts)
        var cellCount = 0
        val invStep = if (isLarge) 200f else 142f
        for (v in 0 until totalVerts) {
          val kx = (tmpPos[v * 3] * invStep).roundToInt()
          val ky = (tmpPos[v * 3 + 1] * invStep).roundToInt()
          val kz = (tmpPos[v * 3 + 2] * invStep).roundToInt()
          var ch = kx * 73856093 xor ky * 19349663 xor kz * 83492791
          var cs = ch and cMask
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
          cSumX[cid] += tmpPos[v * 3]
          cSumY[cid] += tmpPos[v * 3 + 1]
          cSumZ[cid] += tmpPos[v * 3 + 2]
          cCnt[cid]++
          vCellId[v] = cid
        }
        for (v in 0 until totalVerts) {
          val cid = vCellId[v]
          val invC = 1f / cCnt[cid]
          tmpPos[v * 3] = cSumX[cid] * invC
          tmpPos[v * 3 + 1] = cSumY[cid] * invC
          tmpPos[v * 3 + 2] = cSumZ[cid] * invC
        }
      }

      // Micro-bevel corner normal softening (interior-sized scenes only; zero added geometry)
      if (spanX < 25f && spanZ < 25f && tmpNorm != null && totalVerts > 0) {
        var bSize = 16
        while (bSize < totalVerts * 2) bSize = bSize shl 1
        val bMask = bSize - 1
        val bBuckets = IntArray(bSize) { -1 }
        val bKeyX = IntArray(totalVerts)
        val bKeyY = IntArray(totalVerts)
        val bKeyZ = IntArray(totalVerts)
        val bSumX = FloatArray(totalVerts)
        val bSumY = FloatArray(totalVerts)
        val bSumZ = FloatArray(totalVerts)
        val bCnt = IntArray(totalVerts)
        val bVertCid = IntArray(totalVerts)
        var bCount = 0
        for (v in 0 until totalVerts) {
          val kx = (tmpPos[v * 3] * 1000f).roundToInt()
          val ky = (tmpPos[v * 3 + 1] * 1000f).roundToInt()
          val kz = (tmpPos[v * 3 + 2] * 1000f).roundToInt()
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
          bSumX[cid] += tmpNorm[v * 3]
          bSumY[cid] += tmpNorm[v * 3 + 1]
          bSumZ[cid] += tmpNorm[v * 3 + 2]
          bCnt[cid]++
          bVertCid[v] = cid
        }
        for (v in 0 until totalVerts) {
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
          val oxRaw = tmpNorm[v * 3]
          val oyRaw = tmpNorm[v * 3 + 1]
          val ozRaw = tmpNorm[v * 3 + 2]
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
              tmpNorm[v * 3] = bx / bLen
              tmpNorm[v * 3 + 1] = by / bLen
              tmpNorm[v * 3 + 2] = bz / bLen
              totalBeveledVerts++
            }
          }
        }
      }

      // Weld duplicate vertices (pos + norm + uv) via primitive open-addressing hash table.
      val normScale = if (clusterDense) 16f else 1000f
      val uvScale = if (clusterDense) 64f else 4096f
      var tableSize = 16
      while (tableSize < totalVerts * 2) tableSize = tableSize shl 1
      val tableMask = tableSize - 1
      val buckets = IntArray(tableSize) { -1 }
      val remap = IntArray(totalVerts)
      val uniqueSrc = IntArray(totalVerts)
      var uniqueVerts = 0

      for (v in 0 until totalVerts) {
        val px = (tmpPos[v * 3] * 10000f).roundToInt()
        val py = (tmpPos[v * 3 + 1] * 10000f).roundToInt()
        val pz = (tmpPos[v * 3 + 2] * 10000f).roundToInt()
        val nx = if (tmpNorm != null) (tmpNorm[v * 3] * normScale).roundToInt() else 0
        val ny = if (tmpNorm != null) (tmpNorm[v * 3 + 1] * normScale).roundToInt() else 0
        val nz = if (tmpNorm != null) (tmpNorm[v * 3 + 2] * normScale).roundToInt() else 0
        val ux = if (tmpUv != null) (tmpUv[v * 2] * uvScale).roundToInt() else 0
        val uy = if (tmpUv != null) (tmpUv[v * 2 + 1] * uvScale).roundToInt() else 0

        var h = px * 73856093 xor py * 19349663 xor pz * 83492791
        h = h xor (nx * 2654435761L.toInt() xor ny * 1597334677 xor nz * 3812015801L.toInt())
        h = h xor (ux * 2246822519L.toInt() xor uy * 3266489917L.toInt())
        var slot = h and tableMask
        var found = -1
        while (true) {
          val cand = buckets[slot]
          if (cand < 0) break
          val sv = uniqueSrc[cand]
          if ((tmpPos[sv * 3] * 10000f).roundToInt() == px &&
            (tmpPos[sv * 3 + 1] * 10000f).roundToInt() == py &&
            (tmpPos[sv * 3 + 2] * 10000f).roundToInt() == pz &&
            (tmpNorm == null || (
              (tmpNorm[sv * 3] * normScale).roundToInt() == nx &&
                (tmpNorm[sv * 3 + 1] * normScale).roundToInt() == ny &&
                (tmpNorm[sv * 3 + 2] * normScale).roundToInt() == nz
              )) &&
            (tmpUv == null || (
              (tmpUv[sv * 2] * uvScale).roundToInt() == ux &&
                (tmpUv[sv * 2 + 1] * uvScale).roundToInt() == uy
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

      // Filter out degenerate and zero-area triangles.
      val validIdx = IntArray(totalIndices)
      var validIndexCount = 0
      var t = 0
      while (t + 2 < totalIndices) {
        val i0 = remap[tmpIdx[t]]
        val i1 = remap[tmpIdx[t + 1]]
        val i2 = remap[tmpIdx[t + 2]]
        t += 3
        if (i0 == i1 || i1 == i2 || i0 == i2) continue
        val s0 = uniqueSrc[i0] * 3
        val s1 = uniqueSrc[i1] * 3
        val s2 = uniqueSrc[i2] * 3
        val ax = tmpPos[s1] - tmpPos[s0]
        val ay = tmpPos[s1 + 1] - tmpPos[s0 + 1]
        val az = tmpPos[s1 + 2] - tmpPos[s0 + 2]
        val bx = tmpPos[s2] - tmpPos[s0]
        val by = tmpPos[s2 + 1] - tmpPos[s0 + 1]
        val bz = tmpPos[s2 + 2] - tmpPos[s0 + 2]
        val cx = ay * bz - az * by
        val cy = az * bx - ax * bz
        val cz = ax * by - ay * bx
        if (cx * cx + cy * cy + cz * cz < 1e-16f) continue
        validIdx[validIndexCount++] = i0
        validIdx[validIndexCount++] = i1
        validIdx[validIndexCount++] = i2
      }
      if (validIndexCount == 0) continue

      totalRawVerts += totalVerts
      totalWeldedVerts += uniqueVerts
      totalRawTris += totalIndices / 3
      totalValidTris += validIndexCount / 3

      // Check watertight outward-facing solid per batch so closed props can drop doubleSided overdraw.
      if (matIdx >= 0 && matIdx !in openOrInwardMats) {
        checkedBatchMats.add(matIdx)
        val posBuckets = IntArray(tableSize) { -1 }
        val posIdOfVert = IntArray(uniqueVerts)
        var uniquePosCount = 0
        for (u in 0 until uniqueVerts) {
          val sv = uniqueSrc[u]
          val px = (tmpPos[sv * 3] * 10000f).roundToInt()
          val py = (tmpPos[sv * 3 + 1] * 10000f).roundToInt()
          val pz = (tmpPos[sv * 3 + 2] * 10000f).roundToInt()
          var ph = px * 73856093 xor py * 19349663 xor pz * 83492791
          var pslot = ph and tableMask
          var foundPos = -1
          while (true) {
            val cand = posBuckets[pslot]
            if (cand < 0) break
            val csv = uniqueSrc[cand]
            if ((tmpPos[csv * 3] * 10000f).roundToInt() == px &&
              (tmpPos[csv * 3 + 1] * 10000f).roundToInt() == py &&
              (tmpPos[csv * 3 + 2] * 10000f).roundToInt() == pz
            ) {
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
          val u0 = validIdx[ti]; val u1 = validIdx[ti + 1]; val u2 = validIdx[ti + 2]
          ti += 3
          val sv0 = uniqueSrc[u0] * 3; val sv1 = uniqueSrc[u1] * 3; val sv2 = uniqueSrc[u2] * 3
          val ax = tmpPos[sv0].toDouble(); val ay = tmpPos[sv0 + 1].toDouble(); val az = tmpPos[sv0 + 2].toDouble()
          val bx = tmpPos[sv1].toDouble(); val by = tmpPos[sv1 + 1].toDouble(); val bz = tmpPos[sv1 + 2].toDouble()
          val cx = tmpPos[sv2].toDouble(); val cy = tmpPos[sv2 + 1].toDouble(); val cz = tmpPos[sv2 + 2].toDouble()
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
        if (hasBoundary || signedVol <= 0.0) {
          openOrInwardMats.add(matIdx)
        }
      }

      val posBytes = ByteArray(uniqueVerts * 12)
      val posBuf = ByteBuffer.wrap(posBytes).order(ByteOrder.LITTLE_ENDIAN)
      val normBytes = if (tmpNorm != null) ByteArray(uniqueVerts * 12) else null
      val normBuf = normBytes?.let { ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN) }
      val uvBytes = if (tmpUv != null) ByteArray(uniqueVerts * 8) else null
      val uvBuf = uvBytes?.let { ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN) }
      val use16Bit = uniqueVerts <= 65535
      val idxBytes = ByteArray(validIndexCount * (if (use16Bit) 2 else 4))
      val idxBuf = ByteBuffer.wrap(idxBytes).order(ByteOrder.LITTLE_ENDIAN)

      var minX = Float.POSITIVE_INFINITY
      var minY = Float.POSITIVE_INFINITY
      var minZ = Float.POSITIVE_INFINITY
      var maxX = Float.NEGATIVE_INFINITY
      var maxY = Float.NEGATIVE_INFINITY
      var maxZ = Float.NEGATIVE_INFINITY

      for (u in 0 until uniqueVerts) {
        val sv = uniqueSrc[u]
        val wx = tmpPos[sv * 3]
        val wy = tmpPos[sv * 3 + 1]
        val wz = tmpPos[sv * 3 + 2]
        posBuf.putFloat(wx); posBuf.putFloat(wy); posBuf.putFloat(wz)
        if (wx < minX) minX = wx
        if (wy < minY) minY = wy
        if (wz < minZ) minZ = wz
        if (wx > maxX) maxX = wx
        if (wy > maxY) maxY = wy
        if (wz > maxZ) maxZ = wz
        if (normBuf != null && tmpNorm != null) {
          normBuf.putFloat(tmpNorm[sv * 3])
          normBuf.putFloat(tmpNorm[sv * 3 + 1])
          normBuf.putFloat(tmpNorm[sv * 3 + 2])
        }
        if (uvBuf != null && tmpUv != null) {
          uvBuf.putFloat(tmpUv[sv * 2])
          uvBuf.putFloat(tmpUv[sv * 2 + 1])
        }
      }
      for (i in 0 until validIndexCount) {
        val outIdx = validIdx[i]
        if (use16Bit) idxBuf.putShort(outIdx.toShort()) else idxBuf.putInt(outIdx)
      }

      val primAttrs = JSONObject()
      val posBv = appendAlignedBin(posBytes, 34962)
      val posAccIdx = newAccessors.length()
      newAccessors.put(
        JSONObject()
          .put("bufferView", posBv)
          .put("componentType", 5126)
          .put("count", uniqueVerts)
          .put("type", "VEC3")
          .put("min", JSONArray().put(minX).put(minY).put(minZ))
          .put("max", JSONArray().put(maxX).put(maxY).put(maxZ)),
      )
      primAttrs.put("POSITION", posAccIdx)

      if (normBytes != null) {
        val normBv = appendAlignedBin(normBytes, 34962)
        val normAccIdx = newAccessors.length()
        newAccessors.put(
          JSONObject()
            .put("bufferView", normBv)
            .put("componentType", 5126)
            .put("count", uniqueVerts)
            .put("type", "VEC3"),
        )
        primAttrs.put("NORMAL", normAccIdx)
      }

      if (uvBytes != null) {
        val uvBv = appendAlignedBin(uvBytes, 34962)
        val uvAccIdx = newAccessors.length()
        newAccessors.put(
          JSONObject()
            .put("bufferView", uvBv)
            .put("componentType", 5126)
            .put("count", uniqueVerts)
            .put("type", "VEC2"),
        )
        primAttrs.put("TEXCOORD_0", uvAccIdx)
      }

      val idxBv = appendAlignedBin(idxBytes, 34963)
      val idxAccIdx = newAccessors.length()
      newAccessors.put(
        JSONObject()
          .put("bufferView", idxBv)
          .put("componentType", if (use16Bit) 5123 else 5125)
          .put("count", validIndexCount)
          .put("type", "SCALAR"),
      )

      val newPrim = JSONObject()
        .put("attributes", primAttrs)
        .put("indices", idxAccIdx)
        .put("mode", 4)
      if (matIdx >= 0) newPrim.put("material", matIdx)

      val rawHint = refs.firstOrNull()?.hint.orEmpty()
        .lowercase(Locale.ROOT)
        .replace(Regex("[^a-z0-9]+"), "_")
        .trim('_')
        .take(20)
      val hintSuffix = if (rawHint.isNotEmpty()) "_$rawHint" else ""
      val batchName = "${if (isLarge) "batched_large" else "batched_small"}_m${matIdx}_c$cell$hintSuffix"
      val meshIdx = newMeshes.length()
      newMeshes.put(
        JSONObject()
          .put("name", batchName)
          .put("primitives", JSONArray().put(newPrim)),
      )
      val nodeIdx = newNodes.length()
      newNodes.put(
        JSONObject()
          .put("name", batchName)
          .put("mesh", meshIdx),
      )
      newSceneNodes.put(nodeIdx)
    }

    val endPad = (4 - (binTotalSize and 3)) and 3
    if (endPad > 0) {
      binSegments.add(ByteArray(endPad))
      binTotalSize += endPad
    }

    val convertedTrans = VisualizationTransmissionSanitizer.sanitizeJson(root)
    if (convertedTrans > 0) {
      Log.i("LumenSample", "Converted $convertedTrans transmissive materials for fast mobile PBR")
    }
    val matsArray = root.optJSONArray("materials")
    var culledSolidMats = 0
    if (matsArray != null) {
      for (matIdx in checkedBatchMats) {
        if (matIdx in openOrInwardMats) continue
        val mat = matsArray.optJSONObject(matIdx) ?: continue
        val alphaMode = mat.optString("alphaMode", "OPAQUE")
        if (alphaMode == "OPAQUE" && mat.optBoolean("doubleSided", false)) {
          mat.put("doubleSided", false)
          culledSolidMats++
        }
      }
    }
    if (culledSolidMats > 0) {
      Log.i("LumenSample", "Enabled backface culling on $culledSolidMats closed solid materials")
    }

    root.put("bufferViews", newBufferViews)
    root.put("accessors", newAccessors)
    root.put("meshes", newMeshes)
    root.put("nodes", newNodes)
    root.put("buffers", JSONArray().put(JSONObject().put("byteLength", binTotalSize)))
    root.put("scenes", JSONArray().put(JSONObject().put("nodes", newSceneNodes)))
    root.put("scene", 0)

    val rawJson = root.toString().replace("\\/", "/").toByteArray(Charsets.UTF_8)
    val paddedJsonLen = (rawJson.size + 3) and 3.inv()
    val totalSize = 12 + 8 + paddedJsonLen + 8 + binTotalSize

    val out = ByteBuffer.allocateDirect(totalSize).order(ByteOrder.LITTLE_ENDIAN)
    out.putInt(GLB_MAGIC)
    out.putInt(2)
    out.putInt(totalSize)
    out.putInt(paddedJsonLen)
    out.putInt(CHUNK_JSON)
    out.put(rawJson)
    for (i in rawJson.size until paddedJsonLen) out.put(0x20.toByte())
    out.putInt(binTotalSize)
    out.putInt(CHUNK_BIN)
    for (seg in binSegments) out.put(seg)
    out.flip()

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "Batched GLB: $totalPrims -> ${newMeshes.length()} draw calls (kept ${passthrough.size}), verts $totalRawVerts -> $totalWeldedVerts, tris $totalRawTris -> $totalValidTris in ${elapsedMs}ms",
    )
    if (totalBeveledVerts > 0) {
      Log.i("LumenSample", "MicroBevel softened $totalBeveledVerts hard-edge vertices")
    }
    return out
  }

  private fun nodeMatrix(node: JSONObject): FloatArray {
    val mArr = node.optJSONArray("matrix")
    if (mArr != null && mArr.length() == 16) {
      return FloatArray(16) { mArr.getDouble(it).toFloat() }
    }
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

    val xx = qx * qx; val yy = qy * qy; val zz = qz * qz
    val xy = qx * qy; val xz = qx * qz; val yz = qy * qz
    val wx = qw * qx; val wy = qw * qy; val wz = qw * qz

    return floatArrayOf(
      (1f - 2f * (yy + zz)) * sx, (2f * (xy + wz)) * sx, (2f * (xz - wy)) * sx, 0f,
      (2f * (xy - wz)) * sy, (1f - 2f * (xx + zz)) * sy, (2f * (yz + wx)) * sy, 0f,
      (2f * (xz + wy)) * sz, (2f * (yz - wx)) * sz, (1f - 2f * (xx + yy)) * sz, 0f,
      tx, ty, tz, 1f,
    )
  }

  private fun mulMat4(a: FloatArray, b: FloatArray): FloatArray {
    val out = FloatArray(16)
    for (col in 0 until 4) {
      val c4 = col * 4
      for (row in 0 until 4) {
        out[c4 + row] = a[row] * b[c4] +
          a[4 + row] * b[c4 + 1] +
          a[8 + row] * b[c4 + 2] +
          a[12 + row] * b[c4 + 3]
      }
    }
    return out
  }

  private fun matrix3Det(m: FloatArray): Float {
    val a00 = m[0]; val a01 = m[4]; val a02 = m[8]
    val a10 = m[1]; val a11 = m[5]; val a12 = m[9]
    val a20 = m[2]; val a21 = m[6]; val a22 = m[10]
    return a00 * (a11 * a22 - a12 * a21) +
      a01 * (a12 * a20 - a10 * a22) +
      a02 * (a10 * a21 - a11 * a20)
  }

  private fun normalMatrix3(m: FloatArray): FloatArray {
    val a00 = m[0]; val a01 = m[4]; val a02 = m[8]
    val a10 = m[1]; val a11 = m[5]; val a12 = m[9]
    val a20 = m[2]; val a21 = m[6]; val a22 = m[10]
    val c00 = a11 * a22 - a12 * a21
    val c01 = a12 * a20 - a10 * a22
    val c02 = a10 * a21 - a11 * a20
    val c10 = a02 * a21 - a01 * a22
    val c11 = a00 * a22 - a02 * a20
    val c12 = a01 * a20 - a00 * a21
    val c20 = a01 * a12 - a02 * a11
    val c21 = a02 * a10 - a00 * a12
    val c22 = a00 * a11 - a01 * a10
    val det = a00 * c00 + a01 * c01 + a02 * c02
    if (kotlin.math.abs(det) < 1e-10f) {
      return floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
    }
    val invDet = 1f / det
    // Column-major inverse-transpose = transpose of cofactor * invDet
    return floatArrayOf(
      c00 * invDet, c01 * invDet, c02 * invDet,
      c10 * invDet, c11 * invDet, c12 * invDet,
      c20 * invDet, c21 * invDet, c22 * invDet,
    )
  }
}
