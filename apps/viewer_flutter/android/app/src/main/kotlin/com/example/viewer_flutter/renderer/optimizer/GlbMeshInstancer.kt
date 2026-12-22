package com.example.viewer_flutter.renderer.optimizer

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * Deduplicates repeated glTF meshes (including meshes whose local geometry was
 * exported with a baked translation offset) onto canonical shared `mesh` indices
 * so Filament's `setAutomaticInstancingEnabled(true)` merges them into single
 * GPU hardware-instanced draw calls while saving vertex/index memory.
 *
 * Pure JVM/JSON/ByteBuffer implementation so it can be unit tested directly.
 */
internal object GlbMeshInstancer {
  data class Result(
    val buffer: ByteBuffer,
    val originalMeshes: Int,
    val uniqueMeshes: Int,
    val totalMeshNodes: Int,
    val modified: Boolean,
  )

  private data class MeshSignature(
    val digest: String,
    val cx: Float,
    val cy: Float,
    val cz: Float,
  )

  private data class RemappedMesh(
    val canonicalOldIdx: Int,
    val newMeshIdx: Int,
    val dx: Float,
    val dy: Float,
    val dz: Float,
  )

  private const val MIN_MESHES_FOR_INSTANCING = 2
  private val UNSUPPORTED_EXTENSIONS = setOf(
    "KHR_draco_mesh_compression",
    "EXT_meshopt_compression",
    "KHR_mesh_quantization",
    "EXT_mesh_gpu_instancing",
  )

  fun instancingIfBeneficial(source: ByteBuffer): Result {
    val buf = source.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    if (buf.remaining() < 28) return Result(source, 0, 0, 0, false)
    if (buf.getInt(0) != GlbBinaryPacker.GLB_MAGIC || buf.getInt(4) != 2) {
      return Result(source, 0, 0, 0, false)
    }

    var jsonBytes: ByteArray? = null
    var binStart = -1
    var binLength = 0
    var pos = 12
    val limit = buf.limit()
    while (pos + 8 <= limit) {
      val chunkLen = buf.getInt(pos)
      val chunkType = buf.getInt(pos + 4)
      val dataStart = pos + 8
      if (chunkLen < 0 || dataStart + chunkLen > limit) break
      if (chunkType == GlbBinaryPacker.CHUNK_JSON) {
        jsonBytes = ByteArray(chunkLen)
        buf.position(dataStart)
        buf.get(jsonBytes)
      } else if (chunkType == GlbBinaryPacker.CHUNK_BIN) {
        binStart = dataStart
        binLength = chunkLen
      }
      pos = dataStart + ((chunkLen + 3) and 3.inv())
    }
    if (jsonBytes == null || binStart < 0 || binLength <= 0) {
      return Result(source, 0, 0, 0, false)
    }

    val root = runCatching {
      JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    }.getOrNull() ?: return Result(source, 0, 0, 0, false)

    val extUsed = root.optJSONArray("extensionsUsed")
    if (extUsed != null) {
      for (i in 0 until extUsed.length()) {
        if (extUsed.optString(i) in UNSUPPORTED_EXTENSIONS) {
          val mCount = root.optJSONArray("meshes")?.length() ?: 0
          return Result(source, mCount, mCount, 0, false)
        }
      }
    }
    if (root.optJSONArray("skins")?.length() ?: 0 > 0) {
      val mCount = root.optJSONArray("meshes")?.length() ?: 0
      return Result(source, mCount, mCount, 0, false)
    }

    val meshes = root.optJSONArray("meshes") ?: return Result(source, 0, 0, 0, false)
    val nodes = root.optJSONArray("nodes") ?: return Result(source, meshes.length(), meshes.length(), 0, false)
    val accessors = root.optJSONArray("accessors") ?: return Result(source, meshes.length(), meshes.length(), 0, false)
    val bufferViews = root.optJSONArray("bufferViews") ?: return Result(source, meshes.length(), meshes.length(), 0, false)
    if (meshes.length() < MIN_MESHES_FOR_INSTANCING) {
      return Result(source, meshes.length(), meshes.length(), 0, false)
    }

    val animatedNodes = collectAnimatedNodes(root)
    val meshSignatures = arrayOfNulls<MeshSignature>(meshes.length())
    val meshRefCounts = IntArray(meshes.length())
    var totalMeshNodes = 0
    for (i in 0 until nodes.length()) {
      val n = nodes.optJSONObject(i) ?: continue
      val mIdx = n.optInt("mesh", -1)
      if (mIdx in 0 until meshes.length()) {
        meshRefCounts[mIdx]++
        totalMeshNodes++
      }
    }

    for (mIdx in 0 until meshes.length()) {
      if (meshRefCounts[mIdx] == 0) continue
      meshSignatures[mIdx] = computeMeshSignature(
        meshes.getJSONObject(mIdx),
        buf,
        accessors,
        bufferViews,
        binStart,
      )
    }

    val canonicalByDigest = mutableMapOf<String, Int>()
    val canonicalMeshes = mutableListOf<Int>()
    val oldToRemap = arrayOfNulls<RemappedMesh>(meshes.length())

    for (mIdx in 0 until meshes.length()) {
      if (meshRefCounts[mIdx] == 0) continue
      val sig = meshSignatures[mIdx]
      if (sig == null) {
        val newIdx = canonicalMeshes.size
        canonicalMeshes.add(mIdx)
        oldToRemap[mIdx] = RemappedMesh(mIdx, newIdx, 0f, 0f, 0f)
        continue
      }
      val existingOld = canonicalByDigest[sig.digest]
      if (existingOld == null) {
        val newIdx = canonicalMeshes.size
        canonicalMeshes.add(mIdx)
        canonicalByDigest[sig.digest] = mIdx
        oldToRemap[mIdx] = RemappedMesh(mIdx, newIdx, 0f, 0f, 0f)
      } else {
        val canonSig = meshSignatures[existingOld]!!
        val canonRemap = oldToRemap[existingOld]!!
        oldToRemap[mIdx] = RemappedMesh(
          canonicalOldIdx = existingOld,
          newMeshIdx = canonRemap.newMeshIdx,
          dx = sig.cx - canonSig.cx,
          dy = sig.cy - canonSig.cy,
          dz = sig.cz - canonSig.cz,
        )
      }
    }

    val savedMeshes = meshes.length() - canonicalMeshes.size
    if (savedMeshes <= 0) {
      return Result(source, meshes.length(), meshes.length(), totalMeshNodes, false)
    }

    // Ensure animated nodes and nodes with children do not receive a baked centroid
    // post-translation offset (shifting a parent node would displace all its children).
    for (i in 0 until nodes.length()) {
      val n = nodes.optJSONObject(i) ?: continue
      val hasChildren = (n.optJSONArray("children")?.length() ?: 0) > 0
      if (i !in animatedNodes && !hasChildren) continue
      val mIdx = n.optInt("mesh", -1)
      val remap = oldToRemap.getOrNull(mIdx) ?: continue
      val offsetMag = max(abs(remap.dx), max(abs(remap.dy), abs(remap.dz)))
      if (offsetMag > 1e-4f && remap.canonicalOldIdx != mIdx) {
        val ownNewIdx = canonicalMeshes.size
        canonicalMeshes.add(mIdx)
        oldToRemap[mIdx] = RemappedMesh(mIdx, ownNewIdx, 0f, 0f, 0f)
      }
    }
    if (meshes.length() - canonicalMeshes.size <= 0) {
      return Result(source, meshes.length(), meshes.length(), totalMeshNodes, false)
    }

    val packer = GlbBinaryPacker()
    val newMeshes = JSONArray()
    for (canonOldIdx in canonicalMeshes) {
      val origMesh = meshes.getJSONObject(canonOldIdx)
      val clonedMesh = JSONObject(origMesh.toString())
      val prims = clonedMesh.optJSONArray("primitives")
      if (prims != null) {
        for (p in 0 until prims.length()) {
          val prim = prims.getJSONObject(p)
          val idxAcc = prim.optInt("indices", -1)
          if (idxAcc >= 0) {
            val copiedIdx = packer.copyAccessor(buf, accessors, bufferViews, binStart, idxAcc, 34963)
              ?: return Result(source, meshes.length(), meshes.length(), totalMeshNodes, false)
            prim.put("indices", copiedIdx)
          }
          val attrs = prim.optJSONObject("attributes")
          if (attrs != null) {
            val keys = attrs.keys()
            val attrNames = mutableListOf<String>()
            while (keys.hasNext()) attrNames.add(keys.next())
            for (k in attrNames) {
              val accIdx = attrs.getInt(k)
              val copiedAcc = packer.copyAccessor(buf, accessors, bufferViews, binStart, accIdx, 34962)
                ?: return Result(source, meshes.length(), meshes.length(), totalMeshNodes, false)
              attrs.put(k, copiedAcc)
            }
          }
        }
      }
      newMeshes.put(clonedMesh)
    }

    // Preserve animation sampler accessors so animated GLBs (e.g. interior fans/curtains) remain valid.
    val animations = root.optJSONArray("animations")
    if (animations != null) {
      for (a in 0 until animations.length()) {
        val samplers = animations.optJSONObject(a)?.optJSONArray("samplers") ?: continue
        for (s in 0 until samplers.length()) {
          val sampler = samplers.optJSONObject(s) ?: continue
          val inIdx = sampler.optInt("input", -1)
          if (inIdx >= 0) {
            val copiedIn = packer.copyAccessor(buf, accessors, bufferViews, binStart, inIdx, null)
              ?: return Result(source, meshes.length(), meshes.length(), totalMeshNodes, false)
            sampler.put("input", copiedIn)
          }
          val outIdx = sampler.optInt("output", -1)
          if (outIdx >= 0) {
            val copiedOut = packer.copyAccessor(buf, accessors, bufferViews, binStart, outIdx, null)
              ?: return Result(source, meshes.length(), meshes.length(), totalMeshNodes, false)
            sampler.put("output", copiedOut)
          }
        }
      }
    }

    // Copy embedded image bufferViews losslessly (pure JVM, no Android Bitmap dependency here).
    val images = root.optJSONArray("images")
    if (images != null) {
      val copiedImgBv = mutableMapOf<Int, Int>()
      for (i in 0 until images.length()) {
        val img = images.optJSONObject(i) ?: continue
        val bvIdx = img.optInt("bufferView", -1)
        if (bvIdx in 0 until bufferViews.length()) {
          val newBv = copiedImgBv.getOrPut(bvIdx) {
            val bv = bufferViews.getJSONObject(bvIdx)
            val off = binStart + bv.optInt("byteOffset", 0)
            val len = bv.optInt("byteLength", 0)
            val bytes = ByteArray(len)
            buf.position(off)
            buf.get(bytes)
            packer.appendAlignedBin(bytes)
          }
          img.put("bufferView", newBv)
        }
      }
    }

    val newNodes = JSONArray()
    for (i in 0 until nodes.length()) {
      val clonedNode = JSONObject(nodes.getJSONObject(i).toString())
      val mIdx = clonedNode.optInt("mesh", -1)
      if (mIdx in oldToRemap.indices) {
        val remap = oldToRemap[mIdx]
        if (remap != null) {
          clonedNode.put("mesh", remap.newMeshIdx)
          val hasChildren = (clonedNode.optJSONArray("children")?.length() ?: 0) > 0
          if (!hasChildren && max(abs(remap.dx), max(abs(remap.dy), abs(remap.dz))) > 1e-4f) {
            applyPostTranslation(clonedNode, remap.dx, remap.dy, remap.dz)
          }
        }
      }
      newNodes.put(clonedNode)
    }

    val activeSceneIdx = root.optInt("scene", 0).coerceAtLeast(0)
    val scenes = root.optJSONArray("scenes")
    val sceneNodes = scenes?.optJSONObject(activeSceneIdx)?.optJSONArray("nodes") ?: JSONArray().apply {
      for (i in 0 until newNodes.length()) put(i)
    }

    val packed = packer.finalizeGlb(root, newMeshes, newNodes, sceneNodes)
    return Result(
      buffer = packed,
      originalMeshes = meshes.length(),
      uniqueMeshes = newMeshes.length(),
      totalMeshNodes = totalMeshNodes,
      modified = true,
    )
  }

  private fun collectAnimatedNodes(root: JSONObject): Set<Int> {
    val anims = root.optJSONArray("animations") ?: return emptySet()
    val set = mutableSetOf<Int>()
    for (a in 0 until anims.length()) {
      val channels = anims.optJSONObject(a)?.optJSONArray("channels") ?: continue
      for (c in 0 until channels.length()) {
        val node = channels.optJSONObject(c)?.optJSONObject("target")?.optInt("node", -1) ?: -1
        if (node >= 0) set.add(node)
      }
    }
    return set
  }

  private fun applyPostTranslation(node: JSONObject, dx: Float, dy: Float, dz: Float) {
    val m = readNodeLocalMatrix(node)
    // Post-multiply M' = M * T(dx, dy, dz): only column 3 (translation) changes:
    // t' = col0 * dx + col1 * dy + col2 * dz + col3
    m[12] += m[0] * dx + m[4] * dy + m[8] * dz
    m[13] += m[1] * dx + m[5] * dy + m[9] * dz
    m[14] += m[2] * dx + m[6] * dy + m[10] * dz
    m[15] += m[3] * dx + m[7] * dy + m[11] * dz
    node.remove("translation")
    node.remove("rotation")
    node.remove("scale")
    val matArr = JSONArray()
    for (v in m) matArr.put(v.toDouble())
    node.put("matrix", matArr)
  }

  private fun readNodeLocalMatrix(node: JSONObject): FloatArray {
    val matrixJson = node.optJSONArray("matrix")
    if (matrixJson != null && matrixJson.length() == 16) {
      return FloatArray(16) { matrixJson.optDouble(it, if (it % 5 == 0) 1.0 else 0.0).toFloat() }
    }
    val tr = node.optJSONArray("translation")
    val rot = node.optJSONArray("rotation")
    val sc = node.optJSONArray("scale")
    val tx = tr?.optDouble(0, 0.0)?.toFloat() ?: 0f
    val ty = tr?.optDouble(1, 0.0)?.toFloat() ?: 0f
    val tz = tr?.optDouble(2, 0.0)?.toFloat() ?: 0f
    val qx = rot?.optDouble(0, 0.0)?.toFloat() ?: 0f
    val qy = rot?.optDouble(1, 0.0)?.toFloat() ?: 0f
    val qz = rot?.optDouble(2, 0.0)?.toFloat() ?: 0f
    val qw = rot?.optDouble(3, 1.0)?.toFloat() ?: 1f
    val sx = sc?.optDouble(0, 1.0)?.toFloat() ?: 1f
    val sy = sc?.optDouble(1, 1.0)?.toFloat() ?: 1f
    val sz = sc?.optDouble(2, 1.0)?.toFloat() ?: 1f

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

  private fun computeMeshSignature(
    mesh: JSONObject,
    buf: ByteBuffer,
    accessors: JSONArray,
    bufferViews: JSONArray,
    binStart: Int,
  ): MeshSignature? {
    val prims = mesh.optJSONArray("primitives") ?: return null
    if (prims.length() == 0) return null

    // First pass: compute unified mesh AABB across all primitives so multi-primitive
    // meshes get one coherent local center.
    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var maxZ = Float.NEGATIVE_INFINITY

    val posInfos = arrayOfNulls<GlbBinaryPacker.AccInfo>(prims.length())
    for (p in 0 until prims.length()) {
      val prim = prims.optJSONObject(p) ?: return null
      if (prim.has("targets")) return null
      val attrs = prim.optJSONObject("attributes") ?: return null
      val posIdx = attrs.optInt("POSITION", -1)
      val posInfo = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, posIdx) ?: return null
      if (posInfo.type != "VEC3" || posInfo.compType != 5126) return null
      posInfos[p] = posInfo
      for (v in 0 until posInfo.count) {
        val off = posInfo.offset + v * posInfo.stride
        val x = buf.getFloat(off)
        val y = buf.getFloat(off + 4)
        val z = buf.getFloat(off + 8)
        if (x < minX) minX = x; if (y < minY) minY = y; if (z < minZ) minZ = z
        if (x > maxX) maxX = x; if (y > maxY) maxY = y; if (z > maxZ) maxZ = z
      }
    }
    if (!minX.isFinite() || !maxX.isFinite()) return null

    val cx = (minX + maxX) * 0.5f
    val cy = (minY + maxY) * 0.5f
    val cz = (minZ + maxZ) * 0.5f

    val md = MessageDigest.getInstance("SHA-256")
    val scratch = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN)
    fun putInt(v: Int) {
      scratch.clear()
      scratch.putInt(v)
      md.update(scratch.array(), 0, 4)
    }
    fun putLong(v: Long) {
      scratch.clear()
      scratch.putLong(v)
      md.update(scratch.array(), 0, 8)
    }

    putInt(prims.length())
    putLong(((maxX - minX) * 1000.0).roundToLong())
    putLong(((maxY - minY) * 1000.0).roundToLong())
    putLong(((maxZ - minZ) * 1000.0).roundToLong())

    for (p in 0 until prims.length()) {
      val prim = prims.getJSONObject(p)
      val matIdx = prim.optInt("material", -1)
      val mode = prim.optInt("mode", 4)
      putInt(matIdx)
      putInt(mode)

      val attrs = prim.getJSONObject("attributes")
      val attrKeys = mutableListOf<String>()
      val it = attrs.keys()
      while (it.hasNext()) attrKeys.add(it.next())
      attrKeys.sort()
      putInt(attrKeys.size)
      for (k in attrKeys) md.update(k.toByteArray(Charsets.UTF_8))

      val posInfo = posInfos[p]!!
      putInt(posInfo.count)
      for (v in 0 until posInfo.count) {
        val off = posInfo.offset + v * posInfo.stride
        putLong(((buf.getFloat(off) - cx) * 1000.0).roundToLong())
        putLong(((buf.getFloat(off + 4) - cy) * 1000.0).roundToLong())
        putLong(((buf.getFloat(off + 8) - cz) * 1000.0).roundToLong())
      }

      val normIdx = attrs.optInt("NORMAL", -1)
      if (normIdx >= 0) {
        val normInfo = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, normIdx)
          ?: return null
        if (normInfo.type != "VEC3" || normInfo.compType != 5126) return null
        putInt(normInfo.count)
        for (v in 0 until normInfo.count) {
          val off = normInfo.offset + v * normInfo.stride
          putInt((buf.getFloat(off) * 500.0f).roundToInt())
          putInt((buf.getFloat(off + 4) * 500.0f).roundToInt())
          putInt((buf.getFloat(off + 8) * 500.0f).roundToInt())
        }
      }

      val uvIdx = attrs.optInt("TEXCOORD_0", -1)
      if (uvIdx >= 0) {
        val uvInfo = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, uvIdx)
          ?: return null
        if (uvInfo.type != "VEC2" || uvInfo.compType != 5126) return null
        putInt(uvInfo.count)
        for (v in 0 until uvInfo.count) {
          val off = uvInfo.offset + v * uvInfo.stride
          putInt((buf.getFloat(off) * 1000.0f).roundToInt())
          putInt((buf.getFloat(off + 4) * 1000.0f).roundToInt())
        }
      }

      val colIdx = attrs.optInt("COLOR_0", -1)
      if (colIdx >= 0) {
        val colInfo = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, colIdx)
          ?: return null
        val comps = when (colInfo.type) {
          "VEC3" -> 3
          "VEC4" -> 4
          else -> return null
        }
        putInt(colInfo.count)
        putInt(comps)
        for (v in 0 until colInfo.count) {
          val off = colInfo.offset + v * colInfo.stride
          for (c in 0 until comps) {
            val qVal = when (colInfo.compType) {
              5126 -> (buf.getFloat(off + c * 4) * 255.0f).roundToInt()
              5121 -> buf.get(off + c).toInt() and 0xFF
              5123 -> (((buf.getShort(off + c * 2).toInt() and 0xFFFF) / 65535.0f) * 255.0f).roundToInt()
              else -> return null
            }
            putInt(qVal)
          }
        }
      }

      val idxAcc = prim.optInt("indices", -1)
      putInt(if (idxAcc >= 0) 1 else 0)
      if (idxAcc >= 0) {
        val idxInfo = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idxAcc) ?: return null
        if (idxInfo.type != "SCALAR") return null
        putInt(idxInfo.count)
        for (i in 0 until idxInfo.count) {
          val off = idxInfo.offset + i * idxInfo.stride
          val indexVal = when (idxInfo.compType) {
            5121 -> buf.get(off).toInt() and 0xFF
            5123 -> buf.getShort(off).toInt() and 0xFFFF
            5125 -> buf.getInt(off)
            else -> return null
          }
          putInt(indexVal)
        }
      }
    }

    val hex = md.digest().joinToString("") { "%02x".format(it) }
    return MeshSignature(digest = hex, cx = cx, cy = cy, cz = cz)
  }
}
