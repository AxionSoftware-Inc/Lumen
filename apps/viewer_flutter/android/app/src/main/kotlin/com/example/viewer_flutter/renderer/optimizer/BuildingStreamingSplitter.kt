package com.example.viewer_flutter.renderer.optimizer
import com.example.viewer_flutter.renderer.binary.GlbMatrixMath

import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min

/**
 * Splits large multi-floor architectural GLBs into:
 *   1. `shell` GLB (building envelope, slabs, walls, windows, stairs) — loaded immediately
 *   2. Per-floor `interior_floor_<idx>.glb` chunks (furniture, fixtures, interior clutter)
 *      — skipped from GPU VRAM when viewing from outside and streamed on-demand only when
 *      entering/selecting/exploding that floor.
 */
internal object BuildingStreamingSplitter {
  data class FloorChunkSpec(
    val floorIndex: Int,
    val minY: Float,
    val maxY: Float,
    val centerX: Float,
    val centerY: Float,
    val centerZ: Float,
    val halfX: Float,
    val halfY: Float,
    val halfZ: Float,
    val glbFileName: String,
    val nodeCount: Int,
    val buffer: ByteBuffer,
  )

  data class SplitResult(
    val shellBuffer: ByteBuffer,
    val floorChunks: List<FloorChunkSpec>,
    val culledNodeCount: Int,
    val modified: Boolean,
  )

  private val SHELL_PROTECTED_KEYWORDS = arrayOf(
    "wall", "devor", "facade", "fasad", "roof", "tom", "slab", "plita",
    "floor_", "level_", "qavat_", "etaj_", "storey", "ifcwall", "ifcslab",
    "ifcroof", "ifcwindow", "ifccurtainwall", "ifcdoor", "ifccolumn",
    "ifcbeam", "ifcstair", "ifcbuilding", "ifcsite", "curtain", "mullion",
    "window", "oyna", "deraza", "rom", "okno", "glaz", "glaze", "glass", "shisha", "pane",
    "vitraj", "stair", "zina", "ramp", "door", "eshik", "dver", "panel", "parapet", "sweep",
    "skylight", "canopy", "signage", "generic", "frame", "ram", "sash", "casing", "jamb",
    "louver", "louvre", "shutter", "sunshade", "storefront", "shopfront", "balcony", "balkon",
    "terrace", "column", "kolon", "beam", "railing", "baluster", "balustrade", "handle", "hardware",
    "ground", "terrain", "site", "road", "paving", "grass", "water", "batched_large",
    "окно", "дверь", "витраж", "фасад",
  )

  private val INTERIOR_CONTENT_KEYWORDS = arrayOf(
    "chair", "sofa", "couch", "table", "desk", "bed", "cabinet", "wardrobe",
    "shelf", "book", "lamp", "chandelier", "sconce", "pendant", "downlight",
    "spotlight", "ceiling_light", "wall_light", "light_fixture", "lighting",
    "luminaire", "lampa", "lyustra", "svetilnik", "fixture", "toilet", "wc",
    "sink", "basin", "bath", "shower", "kitchen", "fridge", "oven", "stove",
    "washer", "tv", "monitor", "rug", "carpet", "pillow", "cushion",
    "drape", "blinds", "parda", "plant", "vase", "decor", "furnit",
    "ifcfurnishing", "ifcsanitary", "ifcflowterminal", "equipment", "mebel",
    "stul", "divan", "stol", "shkaf", "krovat", "kreslo", "tumba", "vanna",
    "unitaz", "batched_small", "prop", "appliance",
  )

  private val SHORT_TOKEN_KEYWORDS = setOf("tv", "wc", "bed", "rug", "prop", "book", "sink", "lamp")

  private fun containsKeywordToken(text: String, keyword: String): Boolean {
    if (keyword !in SHORT_TOKEN_KEYWORDS) return text.contains(keyword)
    var idx = text.indexOf(keyword)
    while (idx >= 0) {
      val beforeOk = idx == 0 || !text[idx - 1].isLetter()
      val end = idx + keyword.length
      val afterOk = end >= text.length || !text[end].isLetter()
      if (beforeOk && afterOk) return true
      idx = text.indexOf(keyword, idx + 1)
    }
    return false
  }

  fun splitBuildingIfBeneficial(source: ByteBuffer): SplitResult {
    val startNs = System.nanoTime()
    val buf = source.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    if (buf.remaining() < 28 || buf.getInt(0) != GlbBinaryPacker.GLB_MAGIC || buf.getInt(4) != 2) {
      return SplitResult(source, emptyList(), 0, false)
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
    if (jsonBytes == null || binStart < 0 || binLen <= 0) {
      return SplitResult(source, emptyList(), 0, false)
    }
    val root = runCatching {
      JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    }.getOrNull() ?: return SplitResult(source, emptyList(), 0, false)

    if ((root.optJSONArray("animations")?.length() ?: 0) > 0 ||
      (root.optJSONArray("skins")?.length() ?: 0) > 0
    ) {
      return SplitResult(source, emptyList(), 0, false)
    }
    val meshes = root.optJSONArray("meshes") ?: return SplitResult(source, emptyList(), 0, false)
    val nodes = root.optJSONArray("nodes") ?: return SplitResult(source, emptyList(), 0, false)
    val accessors = root.optJSONArray("accessors") ?: return SplitResult(source, emptyList(), 0, false)
    val bufferViews = root.optJSONArray("bufferViews") ?: return SplitResult(source, emptyList(), 0, false)
    val materials = root.optJSONArray("materials")
    val sceneIdx = root.optInt("scene", 0).coerceAtLeast(0)
    val rootNodes = root.optJSONArray("scenes")?.optJSONObject(sceneIdx)?.optJSONArray("nodes")
      ?: return SplitResult(source, emptyList(), 0, false)

    data class NodeGeom(
      val nodeIdx: Int,
      val meshIdx: Int,
      val name: String,
      val matNames: String,
      val world: FloatArray,
      val minX: Float,
      val minY: Float,
      val minZ: Float,
      val maxX: Float,
      val maxY: Float,
      val maxZ: Float,
    ) {
      val cx get() = (minX + maxX) * 0.5f
      val cy get() = (minY + maxY) * 0.5f
      val cz get() = (minZ + maxZ) * 0.5f
      val span get() = max(maxX - minX, max(maxY - minY, maxZ - minZ))
    }

    // Compute local AABB per mesh quickly from accessor min/max or vertices.
    val meshMin = Array(meshes.length()) { floatArrayOf(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY) }
    val meshMax = Array(meshes.length()) { floatArrayOf(Float.NEGATIVE_INFINITY, Float.NEGATIVE_INFINITY, Float.NEGATIVE_INFINITY) }
    val meshMatNames = Array(meshes.length()) { "" }

    for (mIdx in 0 until meshes.length()) {
      val prims = meshes.optJSONObject(mIdx)?.optJSONArray("primitives") ?: continue
      val sbMat = StringBuilder()
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        val matIdx = prim.optInt("material", -1)
        if (matIdx >= 0 && materials != null && matIdx < materials.length()) {
          sbMat.append(materials.optJSONObject(matIdx)?.optString("name").orEmpty().lowercase()).append(' ')
        }
        val posAccIdx = prim.optJSONObject("attributes")?.optInt("POSITION", -1) ?: -1
        val acc = if (posAccIdx in 0 until accessors.length()) accessors.optJSONObject(posAccIdx) else null
        val minArr = acc?.optJSONArray("min")
        val maxArr = acc?.optJSONArray("max")
        if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          for (k in 0..2) {
            meshMin[mIdx][k] = min(meshMin[mIdx][k], minArr.optDouble(k, 0.0).toFloat())
            meshMax[mIdx][k] = max(meshMax[mIdx][k], maxArr.optDouble(k, 0.0).toFloat())
          }
        }
      }
      meshMatNames[mIdx] = sbMat.toString()
    }

    val geomNodes = mutableListOf<NodeGeom>()
    val identity = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
    fun traverse(nodeIdx: Int, parent: FloatArray, inheritedName: String) {
      val node = nodes.optJSONObject(nodeIdx) ?: return
      val world = GlbMatrixMath.mulMat4(parent, GlbMatrixMath.nodeMatrix(node))
      val resolvedName = node.optString("name").ifBlank { inheritedName }.lowercase()
      val mIdx = node.optInt("mesh", -1)
      if (mIdx in 0 until meshes.length() && meshMin[mIdx][0].isFinite()) {
        val lMin = meshMin[mIdx]
        val lMax = meshMax[mIdx]
        var wMinX = Float.POSITIVE_INFINITY; var wMinY = Float.POSITIVE_INFINITY; var wMinZ = Float.POSITIVE_INFINITY
        var wMaxX = Float.NEGATIVE_INFINITY; var wMaxY = Float.NEGATIVE_INFINITY; var wMaxZ = Float.NEGATIVE_INFINITY
        for (cx in 0..1) {
          val x = if (cx == 0) lMin[0] else lMax[0]
          for (cy in 0..1) {
            val y = if (cy == 0) lMin[1] else lMax[1]
            for (cz in 0..1) {
              val z = if (cz == 0) lMin[2] else lMax[2]
              val wx = world[0] * x + world[4] * y + world[8] * z + world[12]
              val wy = world[1] * x + world[5] * y + world[9] * z + world[13]
              val wz = world[2] * x + world[6] * y + world[10] * z + world[14]
              wMinX = min(wMinX, wx); wMinY = min(wMinY, wy); wMinZ = min(wMinZ, wz)
              wMaxX = max(wMaxX, wx); wMaxY = max(wMaxY, wy); wMaxZ = max(wMaxZ, wz)
            }
          }
        }
        geomNodes.add(
          NodeGeom(
            nodeIdx = nodeIdx,
            meshIdx = mIdx,
            name = resolvedName,
            matNames = meshMatNames[mIdx],
            world = world,
            minX = wMinX, minY = wMinY, minZ = wMinZ,
            maxX = wMaxX, maxY = wMaxY, maxZ = wMaxZ,
          ),
        )
      }
      val children = node.optJSONArray("children") ?: return
      for (i in 0 until children.length()) traverse(children.optInt(i, -1), world, resolvedName)
    }
    for (i in 0 until rootNodes.length()) traverse(rootNodes.optInt(i, -1), identity, "")

    if (geomNodes.size < 16) return SplitResult(source, emptyList(), 0, false)

    var gMinX = Float.POSITIVE_INFINITY; var gMinY = Float.POSITIVE_INFINITY; var gMinZ = Float.POSITIVE_INFINITY
    var gMaxX = Float.NEGATIVE_INFINITY; var gMaxY = Float.NEGATIVE_INFINITY; var gMaxZ = Float.NEGATIVE_INFINITY
    for (gn in geomNodes) {
      gMinX = min(gMinX, gn.minX); gMinY = min(gMinY, gn.minY); gMinZ = min(gMinZ, gn.minZ)
      gMaxX = max(gMaxX, gn.maxX); gMaxY = max(gMaxY, gn.maxY); gMaxZ = max(gMaxZ, gn.maxZ)
    }
    val buildingSpan = max(gMaxX - gMinX, gMaxZ - gMinZ)
    val buildingHeight = gMaxY - gMinY
    if (buildingSpan < 6.0f || buildingHeight < 2.5f) {
      return SplitResult(source, emptyList(), 0, false)
    }

    val interiorNodes = mutableListOf<NodeGeom>()
    val shellNodes = mutableListOf<NodeGeom>()

    val isCityScale = buildingSpan > 220f

    for (gn in geomNodes) {
      // Only treat nodes without children (leaf geometry) as streamable interior props
      val nodeChildren = nodes.optJSONObject(gn.nodeIdx)?.optJSONArray("children")
      val hasChildren = (nodeChildren?.length() ?: 0) > 0
      val combined = "${gn.name} ${gn.matNames}"
      val isExplicitInteriorNode = gn.name.contains("interior_") || gn.name.contains("_interior") || gn.name.contains("_int_")
      // ALWAYS protect doors, windows, glass, curtains, railings, and shell elements even if named `Door_Interior`!
      val isNamedShell = SHELL_PROTECTED_KEYWORDS.any { combined.contains(it) }
      val isNamedInterior = isExplicitInteriorNode || INTERIOR_CONTENT_KEYWORDS.any { containsKeywordToken(combined, it) }

      val isPropSize = gn.span < buildingSpan * 0.22f && gn.span < 6.0f
      val isInterior = !hasChildren && !isNamedShell &&
        (isExplicitInteriorNode || (isNamedInterior && isPropSize && (!isCityScale || gn.span < 4.5f)))
      if (isInterior) interiorNodes.add(gn) else shellNodes.add(gn)
    }

    if (interiorNodes.size < 8 || shellNodes.size < 4) {
      return SplitResult(source, emptyList(), 0, false)
    }

    // Determine floor Y bands (from explicit Floor/Level nodes if present, else uniform height bands).
    data class FloorBand(val index: Int, val minY: Float, val maxY: Float)
    val explicitFloorBands = shellNodes
      .filter { gn ->
        val n = gn.name
        (n.startsWith("floor_") || n.startsWith("level_") || n.startsWith("qavat_") || n.startsWith("etaj_")) &&
          !n.contains("lamp")
      }
      .sortedBy { it.cy }
      .mapIndexed { idx, gn -> FloorBand(idx, gn.minY - 0.15f, gn.maxY + 0.15f) }

    val floorBands: List<FloorBand> = if (explicitFloorBands.size >= 2) {
      explicitFloorBands
    } else {
      val count = (buildingHeight / 3.2f).toInt().coerceIn(2, 16)
      val step = buildingHeight / count
      List(count) { i -> FloorBand(i, gMinY + i * step - 0.15f, gMinY + (i + 1) * step + 0.15f) }
    }

    fun floorIndexForY(y: Float): Int {
      for (b in floorBands) {
        if (y in b.minY..b.maxY) return b.index
      }
      return floorBands.minBy { kotlin.math.abs((it.minY + it.maxY) * 0.5f - y) }.index
    }

    val interiorByFloor = interiorNodes.groupBy { floorIndexForY(it.cy) }
    val interiorSet = interiorNodes.mapTo(mutableSetOf()) { it.nodeIdx }

    // Helper to pack a filtered subset of nodes + only their referenced meshes/accessors/images.
    fun buildFilteredGlb(keepNodeIndices: Set<Int>, flattenWorld: Boolean): ByteBuffer? {
      val packer = GlbBinaryPacker()
      val newRoot = JSONObject(root.toString())
      val newMeshes = JSONArray()
      val newNodes = JSONArray()
      val newSceneNodes = JSONArray()

      val meshRemap = mutableMapOf<Int, Int>()
      val usedMaterials = mutableSetOf<Int>()

      fun copyMesh(origMeshIdx: Int): Int? {
        meshRemap[origMeshIdx]?.let { return it }
        val origMesh = meshes.optJSONObject(origMeshIdx) ?: return null
        val cloned = JSONObject(origMesh.toString())
        val prims = cloned.optJSONArray("primitives") ?: return null
        for (p in 0 until prims.length()) {
          val prim = prims.optJSONObject(p) ?: continue
          val matIdx = prim.optInt("material", -1)
          if (matIdx >= 0) usedMaterials.add(matIdx)
          val idxAcc = prim.optInt("indices", -1)
          if (idxAcc >= 0) {
            val copied = packer.copyAccessor(buf, accessors, bufferViews, binStart, idxAcc, 34963) ?: return null
            prim.put("indices", copied)
          }
          val attrs = prim.optJSONObject("attributes") ?: continue
          val keys = attrs.keys()
          val attrNames = mutableListOf<String>()
          while (keys.hasNext()) attrNames.add(keys.next())
          for (k in attrNames) {
            val origAcc = attrs.getInt(k)
            val copied = packer.copyAccessor(buf, accessors, bufferViews, binStart, origAcc, 34962) ?: return null
            attrs.put(k, copied)
          }
        }
        val newIdx = newMeshes.length()
        newMeshes.put(cloned)
        meshRemap[origMeshIdx] = newIdx
        return newIdx
      }

      if (flattenWorld) {
        for (gn in geomNodes) {
          if (gn.nodeIdx !in keepNodeIndices) continue
          val newMeshIdx = copyMesh(gn.meshIdx) ?: return null
          val matArr = JSONArray().apply { for (v in gn.world) put(v.toDouble()) }
          val nIdx = newNodes.length()
          newNodes.put(
            JSONObject()
              .put("name", gn.name.ifBlank { "interior_$nIdx" })
              .put("mesh", newMeshIdx)
              .put("matrix", matArr),
          )
          newSceneNodes.put(nIdx)
        }
      } else {
        val nodeRemap = mutableMapOf<Int, Int>()
        fun shouldKeepSubtree(nIdx: Int): Boolean {
          if (nIdx in interiorSet) return false
          val node = nodes.optJSONObject(nIdx) ?: return false
          if (nIdx in keepNodeIndices) return true
          if (node.optJSONObject("extensions")?.optJSONObject("KHR_lights_punctual") != null) return true
          val ch = node.optJSONArray("children") ?: return false
          for (i in 0 until ch.length()) {
            if (shouldKeepSubtree(ch.optInt(i, -1))) return true
          }
          return false
        }
        fun cloneSubtree(origIdx: Int): Int? {
          nodeRemap[origIdx]?.let { return it }
          if (!shouldKeepSubtree(origIdx)) return null
          val origNode = nodes.optJSONObject(origIdx) ?: return null
          val cloned = JSONObject(origNode.toString())
          val mIdx = cloned.optInt("mesh", -1)
          if (mIdx >= 0) {
            val mappedMesh = copyMesh(mIdx) ?: return null
            cloned.put("mesh", mappedMesh)
          }
          val origChildren = origNode.optJSONArray("children")
          val newChildren = JSONArray()
          if (origChildren != null) {
            for (i in 0 until origChildren.length()) {
              val childNew = cloneSubtree(origChildren.optInt(i, -1))
              if (childNew != null) newChildren.put(childNew)
            }
          }
          if (newChildren.length() > 0) cloned.put("children", newChildren) else cloned.remove("children")
          val newIdx = newNodes.length()
          newNodes.put(cloned)
          nodeRemap[origIdx] = newIdx
          return newIdx
        }
        for (i in 0 until rootNodes.length()) {
          val rn = cloneSubtree(rootNodes.optInt(i, -1))
          if (rn != null) newSceneNodes.put(rn)
        }
      }

      if (newMeshes.length() == 0 || newSceneNodes.length() == 0) return null

      // Copy ONLY images referenced by usedMaterials (avoids carrying unused interior textures inside shell!)
      val textures = newRoot.optJSONArray("textures")
      val images = newRoot.optJSONArray("images")
      val usedImages = mutableSetOf<Int>()
      if (materials != null && textures != null && images != null) {
        val newMats = newRoot.optJSONArray("materials")
        for (mIdx in usedMaterials) {
          val mat = newMats?.optJSONObject(mIdx) ?: continue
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
      }

      if (images != null) {
        val copiedImgBv = mutableMapOf<Int, Int>()
        for (i in 0 until images.length()) {
          val img = images.optJSONObject(i) ?: continue
          val bvIdx = img.optInt("bufferView", -1)
          if (i in usedImages && bvIdx in 0 until bufferViews.length()) {
            val newBv = copiedImgBv.getOrPut(bvIdx) {
              val bv = bufferViews.getJSONObject(bvIdx)
              val raw = ByteArray(bv.optInt("byteLength", 0))
              buf.position(binStart + bv.optInt("byteOffset", 0))
              buf.get(raw)
              packer.appendAlignedBin(raw)
            }
            img.put("bufferView", newBv)
          } else {
            // Tiny 1x1 transparent PNG so image indices stay valid with ~0 bytes payload
            img.put("bufferView", packer.appendAlignedBin(TINY_1X1_PNG))
            img.put("mimeType", "image/png")
          }
        }
      }

      newRoot.remove("animations")
      return packer.finalizeGlb(newRoot, newMeshes, newNodes, newSceneNodes)
    }

    val shellNodeIds = shellNodes.mapTo(mutableSetOf()) { it.nodeIdx }
    val shellGlb = buildFilteredGlb(shellNodeIds, flattenWorld = false)
      ?: return SplitResult(source, emptyList(), 0, false)

    val chunks = mutableListOf<FloorChunkSpec>()
    for ((fIdx, fNodes) in interiorByFloor.entries.sortedBy { it.key }) {
      val ids = fNodes.mapTo(mutableSetOf()) { it.nodeIdx }
      val chunkBuf = buildFilteredGlb(ids, flattenWorld = true) ?: continue
      var fMinX = Float.POSITIVE_INFINITY; var fMinY = Float.POSITIVE_INFINITY; var fMinZ = Float.POSITIVE_INFINITY
      var fMaxX = Float.NEGATIVE_INFINITY; var fMaxY = Float.NEGATIVE_INFINITY; var fMaxZ = Float.NEGATIVE_INFINITY
      for (n in fNodes) {
        fMinX = min(fMinX, n.minX); fMinY = min(fMinY, n.minY); fMinZ = min(fMinZ, n.minZ)
        fMaxX = max(fMaxX, n.maxX); fMaxY = max(fMaxY, n.maxY); fMaxZ = max(fMaxZ, n.maxZ)
      }
      chunks.add(
        FloorChunkSpec(
          floorIndex = fIdx,
          minY = fMinY,
          maxY = fMaxY,
          centerX = (fMinX + fMaxX) * 0.5f,
          centerY = (fMinY + fMaxY) * 0.5f,
          centerZ = (fMinZ + fMaxZ) * 0.5f,
          halfX = max(0.5f, (fMaxX - fMinX) * 0.5f),
          halfY = max(0.5f, (fMaxY - fMinY) * 0.5f),
          halfZ = max(0.5f, (fMaxZ - fMinZ) * 0.5f),
          glbFileName = "floor_${fIdx}_interior.opt.glb",
          nodeCount = fNodes.size,
          buffer = chunkBuf,
        ),
      )
    }

    if (chunks.isEmpty()) return SplitResult(source, emptyList(), 0, false)
    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i(
      "LumenSample",
      "StreamingSplit: ${interiorNodes.size} interior props culled into ${chunks.size} on-demand floor chunks (shell=${shellNodes.size} nodes, ${shellGlb.remaining() / 1024}KB) in ${ms}ms",
    )
    return SplitResult(
      shellBuffer = shellGlb,
      floorChunks = chunks,
      culledNodeCount = interiorNodes.size,
      modified = true,
    )
  }

  private val TINY_1X1_PNG = byteArrayOf(
    0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4.toByte(), 0x89.toByte(), 0x00,
    0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C.toByte(), 0x63, 0x00, 0x01,
    0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4.toByte(), 0x00, 0x00, 0x00,
    0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE.toByte(), 0x42, 0x60, 0x82.toByte(),
  )
}
