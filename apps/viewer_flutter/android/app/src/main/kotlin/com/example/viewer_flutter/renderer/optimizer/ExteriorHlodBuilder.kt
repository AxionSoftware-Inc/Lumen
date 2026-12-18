package com.example.viewer_flutter.renderer.optimizer

import android.util.Log
import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import com.example.viewer_flutter.renderer.geometry.GlbMatrixMath
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

/**
 * Automatic spatial HLOD (Hierarchical Level of Detail) builder for massive exterior models.
 *
 * When an exterior GLB exceeds [MIN_SHELL_TRIS] or [MIN_SHELL_NODES] across a footprint of at least
 * [MIN_SPAN_XZ] meters:
 * 1. Cross-sector slabs / terrain / sparse background nodes stay in `baseGlobal` (always resident).
 * 2. Remaining exterior geometry is partitioned into an XZ sector grid (`2x2` up to `3x3`).
 * 3. Each populated sector keeps a lightweight `LOD1` proxy (~16% QEM, <= 6 draw calls, named
 *    `HLOD_Proxy_<sectorId>_*`) embedded directly inside `shellBuffer` so initial framing, bounds,
 *    skyline silhouettes, and shadows work immediately with zero holes.
 * 4. Full-detail per-sector `LOD0` sub-GLBs are emitted as [HlodSectorSpec]s to be optimized with
 *    Hybrid Hardware Instancing + ETC2 and streamed on-demand at runtime.
 */
internal object ExteriorHlodBuilder {
  private const val TAG = "LumenSample"

  private const val MIN_SHELL_TRIS = 220_000
  private const val MIN_SHELL_NODES = 350
  private const val MIN_SPAN_XZ = 72.0f
  private const val MIN_FORCE_TRIS = 2_200_000
  private const val MIN_SECTOR_TRIS = 20_000
  private const val MAX_SECTORS = 9

  data class HlodSectorSpec(
    val sectorId: Int,
    val centerX: Float,
    val centerY: Float,
    val centerZ: Float,
    val halfX: Float,
    val halfY: Float,
    val halfZ: Float,
    val switchInDist: Float,
    val glbFileName: String,
    val nodeCount: Int,
    val triCount: Int,
    val rawLod0Buffer: ByteBuffer,
  )

  data class HlodBuildResult(
    val shellBuffer: ByteBuffer,
    val sectors: List<HlodSectorSpec>,
    val modified: Boolean,
  )

  private data class ParsedGlb(
    val buf: ByteBuffer,
    val root: JSONObject,
    val meshes: JSONArray,
    val nodes: JSONArray,
    val accessors: JSONArray,
    val bufferViews: JSONArray,
    val materials: JSONArray?,
    val rootNodes: JSONArray,
    val binStart: Int,
  )

  private data class NodeGeom(
    val nodeIdx: Int,
    val meshIdx: Int,
    val name: String,
    val world: FloatArray,
    val minX: Float,
    val minY: Float,
    val minZ: Float,
    val maxX: Float,
    val maxY: Float,
    val maxZ: Float,
    val triCount: Int,
  ) {
    val cx: Float get() = (minX + maxX) * 0.5f
    val cz: Float get() = (minZ + maxZ) * 0.5f
    val spanX: Float get() = maxX - minX
    val spanZ: Float get() = maxZ - minZ
  }

  private val TINY_1X1_PNG = byteArrayOf(
    0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4.toByte(), 0x89.toByte(), 0x00,
    0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C.toByte(), 0x63, 0x00, 0x01,
    0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4.toByte(), 0x00, 0x00, 0x00,
    0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE.toByte(), 0x42, 0x60, 0x82.toByte(),
  )

  fun buildIfBeneficial(source: ByteBuffer): HlodBuildResult {
    val startNs = System.nanoTime()
    val parsed = parseGlb(source) ?: return HlodBuildResult(source, emptyList(), false)
    if ((parsed.root.optJSONArray("animations")?.length() ?: 0) > 0 ||
      (parsed.root.optJSONArray("skins")?.length() ?: 0) > 0
    ) {
      return HlodBuildResult(source, emptyList(), false)
    }

    val geomNodes = collectGeomNodes(parsed)
    if (geomNodes.isEmpty()) return HlodBuildResult(source, emptyList(), false)

    var totalTris = 0
    var gMinX = Float.POSITIVE_INFINITY
    var gMinZ = Float.POSITIVE_INFINITY
    var gMaxX = Float.NEGATIVE_INFINITY
    var gMaxZ = Float.NEGATIVE_INFINITY
    for (gn in geomNodes) {
      totalTris += gn.triCount
      gMinX = min(gMinX, gn.minX)
      gMinZ = min(gMinZ, gn.minZ)
      gMaxX = max(gMaxX, gn.maxX)
      gMaxZ = max(gMaxZ, gn.maxZ)
    }

    val spanX = max(0.01f, gMaxX - gMinX)
    val spanZ = max(0.01f, gMaxZ - gMinZ)
    val spanXZ = max(spanX, spanZ)
    val largeMultiBuildingSite = spanXZ >= MIN_SPAN_XZ && (totalTris >= MIN_SHELL_TRIS || geomNodes.size >= MIN_SHELL_NODES)
    val massivePolyCount = spanXZ >= 24.0f && totalTris >= MIN_FORCE_TRIS
    if (!largeMultiBuildingSite && !massivePolyCount) {
      return HlodBuildResult(source, emptyList(), false)
    }

    // Choose grid dimensions purely from spatial extent and density
    val cols = when {
      spanX > 110f || (spanX > 65f && totalTris >= 2_500_000) -> 3
      spanX >= 28f -> 2
      else -> 1
    }
    val rows = when {
      spanZ > 110f || (spanZ > 65f && totalTris >= 2_500_000) -> 3
      spanZ >= 28f -> 2
      else -> 1
    }
    if (cols * rows < 2) {
      return HlodBuildResult(source, emptyList(), false)
    }

    val cellW = spanX / cols
    val cellH = spanZ / rows
    val baseGlobalNodes = mutableListOf<NodeGeom>()
    val cellBuckets = Array(cols * rows) { mutableListOf<NodeGeom>() }

    for (gn in geomNodes) {
      // Keep site-wide slabs and cross-sector horizontal ground/paving/water slabs in baseGlobal
      // so Z-fighting resolves overlapping ground planes together instead of across separate sectors.
      val isSiteWide = gn.spanX > spanX * 0.85f && gn.spanZ > spanZ * 0.85f
      val crossesCell = gn.spanX > cellW * 0.72f || gn.spanZ > cellH * 0.72f
      val isLargeGroundSlab = gn.triCount <= 2000 &&
        (crossesCell || (max(gn.spanX, gn.spanZ) > min(cellW, cellH) * 0.35f && (gn.maxY - gn.minY) <= max(gn.spanX, gn.spanZ) * 0.15f))
      if (isSiteWide || isLargeGroundSlab) {
        baseGlobalNodes.add(gn)
      } else {
        val col = ((gn.cx - gMinX) / cellW).toInt().coerceIn(0, cols - 1)
        val row = ((gn.cz - gMinZ) / cellH).toInt().coerceIn(0, rows - 1)
        cellBuckets[row * cols + col].add(gn)
      }
    }

    // Keep only dense sectors; sparse edge fragments fall back to baseGlobal
    val populatedCells = mutableListOf<List<NodeGeom>>()
    for (bucket in cellBuckets) {
      if (bucket.isEmpty()) continue
      var cellTris = 0
      for (n in bucket) cellTris += n.triCount
      if (cellTris >= MIN_SECTOR_TRIS || bucket.size >= 45) {
        populatedCells.add(bucket)
      } else {
        baseGlobalNodes.addAll(bucket)
      }
    }

    if (populatedCells.size < 2) {
      return HlodBuildResult(source, emptyList(), false)
    }
    // Cap sector count deterministically if somehow exceeded
    val activeCells = populatedCells.take(MAX_SECTORS)

    // Extract all subset GLBs sequentially (cheap memcpy, avoids shared JSONObject hazards),
    // then consolidate baseGlobal + every sector LOD1 proxy in parallel across workers.
    val baseSub = if (baseGlobalNodes.isNotEmpty()) {
      extractFlattenedSubGlb(parsed, baseGlobalNodes, namePrefix = null)
    } else null

    data class ExtractedSector(
      val sectorId: Int,
      val sNodes: List<NodeGeom>,
      val sectorSub: ByteBuffer,
    )
    val extractedSectors = ArrayList<ExtractedSector>(activeCells.size)
    for ((sectorId, sNodes) in activeCells.withIndex()) {
      val sectorSub = extractFlattenedSubGlb(parsed, sNodes, namePrefix = null) ?: continue
      extractedSectors.add(ExtractedSector(sectorId, sNodes, sectorSub))
    }

    val taskCount = (if (baseSub != null) 1 else 0) + extractedSectors.size
    val workerCount = minOf(taskCount, (Runtime.getRuntime().availableProcessors() - 1).coerceIn(2, 4))
    val pool = if (workerCount > 1) Executors.newFixedThreadPool(workerCount) else null
    val baseConsolidated: ByteBuffer?
    val proxyBuffers: List<ByteBuffer?>
    try {
      val baseFuture = if (baseSub != null && pool != null) {
        pool.submit(Callable<ByteBuffer> {
          GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(
            source = baseSub.duplicate(),
            maxDrawCalls = 18,
            enableHybridInstancing = true,
          )
        })
      } else null

      val proxyFutures = if (pool != null) {
        extractedSectors.map { sec ->
          pool.submit(Callable<ByteBuffer?> {
            val proxyRes = GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(
              source = sec.sectorSub.duplicate(),
              maxDrawCalls = 16,
              enableHybridInstancing = false,
              overrideRatio = 0.22f,
              overrideMaxErr = 0.010f,
              overrideMinIsland = 0.14f,
              nodeNamePrefix = "HLOD_Proxy_${sec.sectorId}_",
            )
            if (proxyRes !== sec.sectorSub) {
              proxyRes
            } else {
              extractFlattenedSubGlb(parsed, sec.sNodes, namePrefix = "HLOD_Proxy_${sec.sectorId}_")
            }
          })
        }
      } else null

      baseConsolidated = when {
        baseFuture != null -> baseFuture.get()
        baseSub != null -> GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(
          source = baseSub,
          maxDrawCalls = 18,
          enableHybridInstancing = true,
        )
        else -> null
      }

      proxyBuffers = if (proxyFutures != null) {
        proxyFutures.map { it.get() }
      } else {
        extractedSectors.map { sec ->
          val proxyRes = GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(
            source = sec.sectorSub,
            maxDrawCalls = 16,
            enableHybridInstancing = false,
            overrideRatio = 0.22f,
            overrideMaxErr = 0.010f,
            overrideMinIsland = 0.14f,
            nodeNamePrefix = "HLOD_Proxy_${sec.sectorId}_",
          )
          if (proxyRes !== sec.sectorSub) proxyRes else extractFlattenedSubGlb(parsed, sec.sNodes, namePrefix = "HLOD_Proxy_${sec.sectorId}_")
        }
      }
    } finally {
      pool?.shutdownNow()
    }

    val shellParts = mutableListOf<ByteBuffer>()
    if (baseConsolidated != null) shellParts.add(baseConsolidated)

    val sectors = mutableListOf<HlodSectorSpec>()
    for (idx in extractedSectors.indices) {
      val sec = extractedSectors[idx]
      val proxyBuf = proxyBuffers[idx] ?: continue
      shellParts.add(proxyBuf)

      var sMinX = Float.POSITIVE_INFINITY
      var sMinY = Float.POSITIVE_INFINITY
      var sMinZ = Float.POSITIVE_INFINITY
      var sMaxX = Float.NEGATIVE_INFINITY
      var sMaxY = Float.NEGATIVE_INFINITY
      var sMaxZ = Float.NEGATIVE_INFINITY
      var sectorTris = 0
      for (n in sec.sNodes) {
        sectorTris += n.triCount
        sMinX = min(sMinX, n.minX)
        sMinY = min(sMinY, n.minY)
        sMinZ = min(sMinZ, n.minZ)
        sMaxX = max(sMaxX, n.maxX)
        sMaxY = max(sMaxY, n.maxY)
        sMaxZ = max(sMaxZ, n.maxZ)
      }
      val halfX = max(0.5f, (sMaxX - sMinX) * 0.5f)
      val halfY = max(0.5f, (sMaxY - sMinY) * 0.5f)
      val halfZ = max(0.5f, (sMaxZ - sMinZ) * 0.5f)
      val sectorRadius = kotlin.math.sqrt(halfX * halfX + halfY * halfY + halfZ * halfZ)
      val switchInDist = max(50.0f, max(sectorRadius * 4.5f, spanXZ * 1.9f))

      sectors.add(
        HlodSectorSpec(
          sectorId = sec.sectorId,
          centerX = (sMinX + sMaxX) * 0.5f,
          centerY = (sMinY + sMaxY) * 0.5f,
          centerZ = (sMinZ + sMaxZ) * 0.5f,
          halfX = halfX,
          halfY = halfY,
          halfZ = halfZ,
          switchInDist = switchInDist,
          glbFileName = "hlod_${sec.sectorId}_lod0.opt.glb",
          nodeCount = sec.sNodes.size,
          triCount = sectorTris,
          rawLod0Buffer = sec.sectorSub,
        ),
      )
    }

    if (sectors.size < 2 || shellParts.isEmpty()) {
      return HlodBuildResult(source, emptyList(), false)
    }

    val combinedShell = mergeSelfContainedGlbs(shellParts)
      ?: return HlodBuildResult(source, emptyList(), false)
    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i(
      TAG,
      "ExteriorHlod: split ${geomNodes.size} nodes ($totalTris tris, span=${spanXZ.toInt()}m) into " +
        "${sectors.size} sectors (base=${baseGlobalNodes.size} nodes, shell=${combinedShell.remaining() / 1024}KB) in ${ms}ms",
    )
    return HlodBuildResult(
      shellBuffer = combinedShell,
      sectors = sectors,
      modified = true,
    )
  }

  private fun parseGlb(source: ByteBuffer): ParsedGlb? {
    val buf = source.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    if (buf.remaining() < 28 || buf.getInt(0) != GlbBinaryPacker.GLB_MAGIC || buf.getInt(4) != 2) {
      return null
    }
    var jsonBytes: ByteArray? = null
    var binStart = -1
    var binLen = 0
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
        binLen = chunkLen
      }
      pos = dataStart + ((chunkLen + 3) and 3.inv())
    }
    if (jsonBytes == null || binStart < 0 || binLen <= 0) return null
    val root = runCatching {
      JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    }.getOrNull() ?: return null
    val meshes = root.optJSONArray("meshes") ?: return null
    val nodes = root.optJSONArray("nodes") ?: return null
    val accessors = root.optJSONArray("accessors") ?: return null
    val bufferViews = root.optJSONArray("bufferViews") ?: return null
    val materials = root.optJSONArray("materials")
    val scenes = root.optJSONArray("scenes") ?: return null
    val sceneIdx = root.optInt("scene", 0).coerceIn(0, max(0, scenes.length() - 1))
    val rootNodes = scenes.optJSONObject(sceneIdx)?.optJSONArray("nodes") ?: return null
    return ParsedGlb(buf, root, meshes, nodes, accessors, bufferViews, materials, rootNodes, binStart)
  }

  private fun collectGeomNodes(parsed: ParsedGlb): List<NodeGeom> {
    val meshCount = parsed.meshes.length()
    val meshMinX = FloatArray(meshCount) { Float.POSITIVE_INFINITY }
    val meshMinY = FloatArray(meshCount) { Float.POSITIVE_INFINITY }
    val meshMinZ = FloatArray(meshCount) { Float.POSITIVE_INFINITY }
    val meshMaxX = FloatArray(meshCount) { Float.NEGATIVE_INFINITY }
    val meshMaxY = FloatArray(meshCount) { Float.NEGATIVE_INFINITY }
    val meshMaxZ = FloatArray(meshCount) { Float.NEGATIVE_INFINITY }
    val meshTris = IntArray(meshCount)

    for (mIdx in 0 until meshCount) {
      val prims = parsed.meshes.optJSONObject(mIdx)?.optJSONArray("primitives") ?: continue
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        if (prim.optInt("mode", 4) != 4) continue
        val idxAcc = prim.optInt("indices", -1)
        val posAcc = prim.optJSONObject("attributes")?.optInt("POSITION", -1) ?: -1
        if (posAcc !in 0 until parsed.accessors.length()) continue
        val posObj = parsed.accessors.getJSONObject(posAcc)
        val vertCount = posObj.optInt("count", 0)
        meshTris[mIdx] += if (idxAcc in 0 until parsed.accessors.length()) {
          parsed.accessors.getJSONObject(idxAcc).optInt("count", 0) / 3
        } else {
          vertCount / 3
        }
        val minArr = posObj.optJSONArray("min")
        val maxArr = posObj.optJSONArray("max")
        if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          meshMinX[mIdx] = min(meshMinX[mIdx], minArr.getDouble(0).toFloat())
          meshMinY[mIdx] = min(meshMinY[mIdx], minArr.getDouble(1).toFloat())
          meshMinZ[mIdx] = min(meshMinZ[mIdx], minArr.getDouble(2).toFloat())
          meshMaxX[mIdx] = max(meshMaxX[mIdx], maxArr.getDouble(0).toFloat())
          meshMaxY[mIdx] = max(meshMaxY[mIdx], maxArr.getDouble(1).toFloat())
          meshMaxZ[mIdx] = max(meshMaxZ[mIdx], maxArr.getDouble(2).toFloat())
        } else {
          val info = GlbBinaryPacker.readAccInfo(parsed.accessors, parsed.bufferViews, parsed.binStart, posAcc)
            ?: continue
          if (info.compType == 5126 && info.type == "VEC3") {
            for (v in 0 until info.count) {
              val off = info.offset + v * info.stride
              val x = parsed.buf.getFloat(off)
              val y = parsed.buf.getFloat(off + 4)
              val z = parsed.buf.getFloat(off + 8)
              meshMinX[mIdx] = min(meshMinX[mIdx], x)
              meshMinY[mIdx] = min(meshMinY[mIdx], y)
              meshMinZ[mIdx] = min(meshMinZ[mIdx], z)
              meshMaxX[mIdx] = max(meshMaxX[mIdx], x)
              meshMaxY[mIdx] = max(meshMaxY[mIdx], y)
              meshMaxZ[mIdx] = max(meshMaxZ[mIdx], z)
            }
          }
        }
      }
    }

    val out = ArrayList<NodeGeom>(parsed.nodes.length())
    val ident = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)
    fun visit(nodeIdx: Int, parentWorld: FloatArray, inheritedName: String) {
      if (nodeIdx !in 0 until parsed.nodes.length()) return
      val node = parsed.nodes.getJSONObject(nodeIdx)
      val world = GlbMatrixMath.mulMat4(parentWorld, GlbMatrixMath.nodeMatrix(node))
      val name = node.optString("name", "").ifBlank { inheritedName }
      val meshIdx = node.optInt("mesh", -1)
      if (meshIdx in 0 until meshCount && meshMinX[meshIdx].isFinite()) {
        val lx0 = meshMinX[meshIdx]; val ly0 = meshMinY[meshIdx]; val lz0 = meshMinZ[meshIdx]
        val lx1 = meshMaxX[meshIdx]; val ly1 = meshMaxY[meshIdx]; val lz1 = meshMaxZ[meshIdx]
        var wMinX = Float.POSITIVE_INFINITY; var wMinY = Float.POSITIVE_INFINITY; var wMinZ = Float.POSITIVE_INFINITY
        var wMaxX = Float.NEGATIVE_INFINITY; var wMaxY = Float.NEGATIVE_INFINITY; var wMaxZ = Float.NEGATIVE_INFINITY
        for (c in 0 until 8) {
          val cx = if ((c and 1) == 0) lx0 else lx1
          val cy = if ((c and 2) == 0) ly0 else ly1
          val cz = if ((c and 4) == 0) lz0 else lz1
          val wx = world[0] * cx + world[4] * cy + world[8] * cz + world[12]
          val wy = world[1] * cx + world[5] * cy + world[9] * cz + world[13]
          val wz = world[2] * cx + world[6] * cy + world[10] * cz + world[14]
          wMinX = min(wMinX, wx); wMinY = min(wMinY, wy); wMinZ = min(wMinZ, wz)
          wMaxX = max(wMaxX, wx); wMaxY = max(wMaxY, wy); wMaxZ = max(wMaxZ, wz)
        }
        out.add(
          NodeGeom(
            nodeIdx = nodeIdx,
            meshIdx = meshIdx,
            name = name,
            world = world,
            minX = wMinX,
            minY = wMinY,
            minZ = wMinZ,
            maxX = wMaxX,
            maxY = wMaxY,
            maxZ = wMaxZ,
            triCount = meshTris[meshIdx],
          ),
        )
      }
      val children = node.optJSONArray("children") ?: return
      for (i in 0 until children.length()) {
        visit(children.optInt(i, -1), world, name)
      }
    }

    for (i in 0 until parsed.rootNodes.length()) {
      visit(parsed.rootNodes.optInt(i, -1), ident, "")
    }
    return out
  }

  private fun extractFlattenedSubGlb(
    parsed: ParsedGlb,
    subsetNodes: List<NodeGeom>,
    namePrefix: String?,
  ): ByteBuffer? {
    if (subsetNodes.isEmpty()) return null
    val packer = GlbBinaryPacker()
    val newRoot = JSONObject(parsed.root.toString())
    val newMeshes = JSONArray()
    val newNodes = JSONArray()
    val newSceneNodes = JSONArray()
    val meshRemap = mutableMapOf<Int, Int>()
    val usedMaterials = mutableSetOf<Int>()

    fun copyMesh(origMeshIdx: Int): Int? {
      meshRemap[origMeshIdx]?.let { return it }
      val origMesh = parsed.meshes.optJSONObject(origMeshIdx) ?: return null
      val cloned = JSONObject(origMesh.toString())
      val prims = cloned.optJSONArray("primitives") ?: return null
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        val matIdx = prim.optInt("material", -1)
        if (matIdx >= 0) usedMaterials.add(matIdx)
        val idxAcc = prim.optInt("indices", -1)
        if (idxAcc >= 0) {
          val copied = packer.copyAccessor(
            parsed.buf, parsed.accessors, parsed.bufferViews, parsed.binStart, idxAcc, 34963,
          ) ?: return null
          prim.put("indices", copied)
        }
        val attrs = prim.optJSONObject("attributes") ?: continue
        val attrNames = mutableListOf<String>()
        val keys = attrs.keys()
        while (keys.hasNext()) attrNames.add(keys.next())
        for (k in attrNames) {
          val origAcc = attrs.getInt(k)
          val copied = packer.copyAccessor(
            parsed.buf, parsed.accessors, parsed.bufferViews, parsed.binStart, origAcc, 34962,
          ) ?: return null
          attrs.put(k, copied)
        }
      }
      val newIdx = newMeshes.length()
      newMeshes.put(cloned)
      meshRemap[origMeshIdx] = newIdx
      return newIdx
    }

    for ((idx, gn) in subsetNodes.withIndex()) {
      val newMeshIdx = copyMesh(gn.meshIdx) ?: continue
      val matArr = JSONArray().apply { for (v in gn.world) put(v.toDouble()) }
      val baseName = gn.name.ifBlank { "node_$idx" }
      val nodeName = if (namePrefix != null) "$namePrefix$baseName" else baseName
      val nIdx = newNodes.length()
      newNodes.put(
        JSONObject()
          .put("name", nodeName)
          .put("mesh", newMeshIdx)
          .put("matrix", matArr),
      )
      newSceneNodes.put(nIdx)
    }

    if (newMeshes.length() == 0 || newSceneNodes.length() == 0) return null

    // Copy only images referenced by usedMaterials; substitute 1x1 PNG otherwise
    val textures = newRoot.optJSONArray("textures")
    val images = newRoot.optJSONArray("images")
    val usedImages = mutableSetOf<Int>()
    if (parsed.materials != null && textures != null && images != null) {
      val newMats = newRoot.optJSONArray("materials")
      for (mIdx in usedMaterials) {
        val mat = newMats?.optJSONObject(mIdx) ?: continue
        markTextureImages(mat, textures, usedImages)
      }
    }
    if (images != null) {
      val copiedImgBv = mutableMapOf<Int, Int>()
      for (i in 0 until images.length()) {
        val img = images.optJSONObject(i) ?: continue
        val bvIdx = img.optInt("bufferView", -1)
        if (i in usedImages && bvIdx in 0 until parsed.bufferViews.length()) {
          val newBv = copiedImgBv.getOrPut(bvIdx) {
            val bv = parsed.bufferViews.getJSONObject(bvIdx)
            val raw = ByteArray(bv.optInt("byteLength", 0))
            parsed.buf.position(parsed.binStart + bv.optInt("byteOffset", 0))
            parsed.buf.get(raw)
            packer.appendAlignedBin(raw)
          }
          img.put("bufferView", newBv)
        } else {
          img.put("bufferView", packer.appendAlignedBin(TINY_1X1_PNG))
          img.put("mimeType", "image/png")
        }
      }
    }

    newRoot.remove("animations")
    return packer.finalizeGlb(newRoot, newMeshes, newNodes, newSceneNodes)
  }

  private fun markTextureImages(mat: JSONObject, textures: JSONArray, usedImages: MutableSet<Int>) {
    fun markTex(texObj: JSONObject?) {
      val tIdx = texObj?.optInt("index", -1) ?: -1
      if (tIdx !in 0 until textures.length()) return
      val tex = textures.optJSONObject(tIdx) ?: return
      tex.optInt("source", -1).takeIf { it >= 0 }?.let { usedImages.add(it) }
      tex.optJSONObject("extensions")?.optJSONObject("KHR_texture_basisu")
        ?.optInt("source", -1)?.takeIf { it >= 0 }?.let { usedImages.add(it) }
    }
    val pbr = mat.optJSONObject("pbrMetallicRoughness")
    markTex(pbr?.optJSONObject("baseColorTexture"))
    markTex(pbr?.optJSONObject("metallicRoughnessTexture"))
    markTex(mat.optJSONObject("normalTexture"))
    markTex(mat.optJSONObject("occlusionTexture"))
    markTex(mat.optJSONObject("emissiveTexture"))
  }

  /**
   * Merges multiple self-contained sub-GLBs (each produced by consolidator / instancing)
   * into one unified GLB while deduplicating images by SHA-256 content hash and preserving
   * exact node names (such as `HLOD_Proxy_<sectorId>_*`).
   */
  private fun mergeSelfContainedGlbs(parts: List<ByteBuffer>): ByteBuffer? {
    if (parts.isEmpty()) return null
    if (parts.size == 1) return parts[0]

    val packer = GlbBinaryPacker()
    val mergedRoot = JSONObject().put("asset", JSONObject().put("version", "2.0").put("generator", "Lumen-HLOD"))
    val mergedSamplers = JSONArray()
    val mergedImages = JSONArray()
    val mergedTextures = JSONArray()
    val mergedMaterials = JSONArray()
    val mergedMeshes = JSONArray()
    val mergedNodes = JSONArray()
    val mergedSceneNodes = JSONArray()
    val usedExtensions = mutableSetOf<String>()

    val imgHashToNewIdx = mutableMapOf<String, Int>()
    val matKeyToNewIdx = mutableMapOf<String, Int>()
    val md = MessageDigest.getInstance("SHA-256")

    fun hashHex(bytes: ByteArray): String {
      val digest = md.digest(bytes)
      val sb = StringBuilder(digest.size * 2)
      for (b in digest) {
        val v = b.toInt() and 0xFF
        sb.append(Character.forDigit(v ushr 4, 16))
        sb.append(Character.forDigit(v and 0x0F, 16))
      }
      return sb.toString()
    }

    for (partBuf in parts) {
      packer.resetAccessorCopyCache()
      val p = parseGlb(partBuf) ?: continue
      val exts = p.root.optJSONArray("extensionsUsed")
      if (exts != null) {
        for (i in 0 until exts.length()) {
          val ext = exts.optString(i, "")
          if (ext.isNotBlank()) usedExtensions.add(ext)
        }
      }

      val partSamplers = p.root.optJSONArray("samplers")
      val samplerMap = IntArray(partSamplers?.length() ?: 0) { -1 }
      if (partSamplers != null) {
        for (i in 0 until partSamplers.length()) {
          samplerMap[i] = mergedSamplers.length()
          mergedSamplers.put(JSONObject(partSamplers.getJSONObject(i).toString()))
        }
      }

      val partImages = p.root.optJSONArray("images")
      val imageMap = IntArray(partImages?.length() ?: 0) { -1 }
      if (partImages != null) {
        for (i in 0 until partImages.length()) {
          val img = partImages.optJSONObject(i) ?: continue
          val bvIdx = img.optInt("bufferView", -1)
          if (bvIdx !in 0 until p.bufferViews.length()) continue
          val bv = p.bufferViews.getJSONObject(bvIdx)
          val raw = ByteArray(bv.optInt("byteLength", 0))
          p.buf.position(p.binStart + bv.optInt("byteOffset", 0))
          p.buf.get(raw)
          val mime = img.optString("mimeType", "image/png")
          val key = "$mime:${raw.size}:${hashHex(raw)}"
          imageMap[i] = imgHashToNewIdx.getOrPut(key) {
            val newBv = packer.appendAlignedBin(raw)
            val newImg = JSONObject(img.toString()).put("bufferView", newBv)
            val idx = mergedImages.length()
            mergedImages.put(newImg)
            idx
          }
        }
      }

      val partTextures = p.root.optJSONArray("textures")
      val texMap = IntArray(partTextures?.length() ?: 0) { -1 }
      if (partTextures != null) {
        for (i in 0 until partTextures.length()) {
          val tex = partTextures.optJSONObject(i) ?: continue
          val cloned = JSONObject(tex.toString())
          val s = cloned.optInt("sampler", -1)
          if (s in samplerMap.indices && samplerMap[s] >= 0) cloned.put("sampler", samplerMap[s])
          val src = cloned.optInt("source", -1)
          if (src in imageMap.indices && imageMap[src] >= 0) cloned.put("source", imageMap[src])
          texMap[i] = mergedTextures.length()
          mergedTextures.put(cloned)
        }
      }

      val partMaterials = p.root.optJSONArray("materials")
      val matMap = IntArray(partMaterials?.length() ?: 0) { -1 }
      if (partMaterials != null) {
        for (i in 0 until partMaterials.length()) {
          val mat = partMaterials.optJSONObject(i) ?: continue
          val cloned = JSONObject(mat.toString())
          fun remapTexRef(obj: JSONObject?) {
            val ti = obj?.optInt("index", -1) ?: -1
            if (ti in texMap.indices && texMap[ti] >= 0) obj?.put("index", texMap[ti])
          }
          val pbr = cloned.optJSONObject("pbrMetallicRoughness")
          remapTexRef(pbr?.optJSONObject("baseColorTexture"))
          remapTexRef(pbr?.optJSONObject("metallicRoughnessTexture"))
          remapTexRef(cloned.optJSONObject("normalTexture"))
          remapTexRef(cloned.optJSONObject("occlusionTexture"))
          remapTexRef(cloned.optJSONObject("emissiveTexture"))
          val mKey = cloned.toString()
          matMap[i] = matKeyToNewIdx.getOrPut(mKey) {
            val idx = mergedMaterials.length()
            mergedMaterials.put(cloned)
            idx
          }
        }
      }

      val partMeshMap = IntArray(p.meshes.length()) { -1 }
      for (m in 0 until p.meshes.length()) {
        val origMesh = p.meshes.optJSONObject(m) ?: continue
        val cloned = JSONObject(origMesh.toString())
        val prims = cloned.optJSONArray("primitives") ?: continue
        for (pr in 0 until prims.length()) {
          val prim = prims.optJSONObject(pr) ?: continue
          val oldMat = prim.optInt("material", -1)
          if (oldMat in matMap.indices && matMap[oldMat] >= 0) {
            prim.put("material", matMap[oldMat])
          }
          val idxAcc = prim.optInt("indices", -1)
          if (idxAcc >= 0) {
            val copied = packer.copyAccessor(p.buf, p.accessors, p.bufferViews, p.binStart, idxAcc, 34963)
              ?: return null
            prim.put("indices", copied)
          }
          val attrs = prim.optJSONObject("attributes") ?: continue
          val attrNames = mutableListOf<String>()
          val keys = attrs.keys()
          while (keys.hasNext()) attrNames.add(keys.next())
          for (k in attrNames) {
            val origAcc = attrs.getInt(k)
            val copied = packer.copyAccessor(p.buf, p.accessors, p.bufferViews, p.binStart, origAcc, 34962)
              ?: return null
            attrs.put(k, copied)
          }
        }
        partMeshMap[m] = mergedMeshes.length()
        mergedMeshes.put(cloned)
      }

      val partNodeMap = IntArray(p.nodes.length()) { -1 }
      fun copyNode(origIdx: Int): Int? {
        if (origIdx !in 0 until p.nodes.length()) return null
        if (partNodeMap[origIdx] >= 0) return partNodeMap[origIdx]
        val orig = p.nodes.getJSONObject(origIdx)
        val cloned = JSONObject(orig.toString())
        val m = cloned.optInt("mesh", -1)
        if (m in partMeshMap.indices && partMeshMap[m] >= 0) {
          cloned.put("mesh", partMeshMap[m])
        }
        val ch = orig.optJSONArray("children")
        if (ch != null) {
          val newCh = JSONArray()
          for (c in 0 until ch.length()) {
            copyNode(ch.optInt(c, -1))?.let { newCh.put(it) }
          }
          if (newCh.length() > 0) cloned.put("children", newCh) else cloned.remove("children")
        }
        val newIdx = mergedNodes.length()
        mergedNodes.put(cloned)
        partNodeMap[origIdx] = newIdx
        return newIdx
      }
      for (i in 0 until p.rootNodes.length()) {
        copyNode(p.rootNodes.optInt(i, -1))?.let { mergedSceneNodes.put(it) }
      }
    }

    if (mergedMeshes.length() == 0 || mergedSceneNodes.length() == 0) return null
    if (mergedSamplers.length() > 0) mergedRoot.put("samplers", mergedSamplers)
    if (mergedImages.length() > 0) mergedRoot.put("images", mergedImages)
    if (mergedTextures.length() > 0) mergedRoot.put("textures", mergedTextures)
    if (mergedMaterials.length() > 0) mergedRoot.put("materials", mergedMaterials)
    if (usedExtensions.isNotEmpty()) {
      mergedRoot.put("extensionsUsed", JSONArray().apply { usedExtensions.forEach { put(it) } })
    }
    return packer.finalizeGlb(mergedRoot, mergedMeshes, mergedNodes, mergedSceneNodes)
  }
}
