package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.optimizer.BuildingStreamingSplitter
import com.example.viewer_flutter.renderer.optimizer.ExteriorHlodBuilder
import com.example.viewer_flutter.renderer.optimizer.GlbDrawCallConsolidator
import com.example.viewer_flutter.renderer.optimizer.GlbHybridInstancingOptimizer
import com.example.viewer_flutter.renderer.optimizer.GlbMaterialTierPlanner
import com.example.viewer_flutter.renderer.optimizer.GlbMeshInstancer
import com.example.viewer_flutter.renderer.optimizer.GlbZFightingResolver
import com.example.viewer_flutter.renderer.optimizer.MeshVertexOptimizer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class GlbMinimalDrawCallConsolidatorTest {
  @Test
  fun mergesHundredsOfRevitAnd3dsMaxNodesAndMaterialsBelow30DrawCalls() {
    val packer = GlbBinaryPacker()
    val meshes = JSONArray()
    val nodes = JSONArray()
    val sceneNodes = JSONArray()
    val materials = JSONArray()

    // Create 60 distinct untextured materials across walls, windows, doors, floors, metals, glass.
    for (m in 0 until 60) {
      val isGlass = m % 12 == 0
      val isMetal = !isGlass && m % 5 == 0
      materials.put(
        JSONObject()
          .put("name", if (isGlass) "Glass_$m" else "RevitMat_$m")
          .put(
            "pbrMetallicRoughness",
            JSONObject()
              .put("baseColorFactor", JSONArray().put((m % 7) / 6.0).put(((m / 7) % 7) / 6.0).put(0.7).put(if (isGlass) 0.35 else 1.0))
              .put("metallicFactor", if (isMetal) 0.9 else 0.0)
              .put("roughnessFactor", if (isMetal) 0.25 else if (isGlass) 0.08 else 0.85),
          )
          .put("alphaMode", if (isGlass) "BLEND" else "OPAQUE")
          .put("doubleSided", isGlass),
      )
    }

    // Create 180 fragmented nodes across 4 floors (walls, mullions, doors, furniture) with Floor_ prefixes.
    val pos = floatArrayOf(0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f, 0f)
    val norm = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f)
    val uv = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f)
    val uniqueSrc = intArrayOf(0, 1, 2)
    val idx = intArrayOf(0, 1, 2)

    for (i in 0 until 180) {
      val matIdx = i % 60
      val prim = packer.packMeshPrimitive(pos, norm, uv, uniqueSrc, 3, idx, 3, matIdx)
      val mIdx = meshes.length()
      meshes.put(JSONObject().put("name", "Mesh_$i").put("primitives", JSONArray().put(prim)))
      val nIdx = nodes.length()
      val prefix = "Floor_0${(i % 4) + 1}_Wall_$i"
      nodes.put(
        JSONObject()
          .put("name", prefix)
          .put("mesh", mIdx)
          .put("translation", JSONArray().put(i * 1.5).put((i % 4) * 3.0).put(0.0)),
      )
      sceneNodes.put(nIdx)
    }

    val root = JSONObject()
      .put("asset", JSONObject().put("version", "2.0"))
      .put("materials", materials)
    val srcGlb = packer.finalizeGlb(root, meshes, nodes, sceneNodes)

    val outGlb = GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(srcGlb, maxDrawCalls = 30)
    val outLe = outGlb.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val jsonLen = outLe.getInt(12)
    val jsonBytes = ByteArray(jsonLen)
    outLe.position(20)
    outLe.get(jsonBytes)
    val outRoot = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))

    val outMeshes = outRoot.getJSONArray("meshes").length()
    val outNodes = outRoot.getJSONArray("nodes").length()
    assertTrue("Expected <= 30 consolidated meshes, got $outMeshes", outMeshes in 1..30)
    assertTrue("Expected <= 30 consolidated nodes, got $outNodes", outNodes in 1..30)

    // Verify COLOR_0 vertex color attribute was baked on the consolidated meshes.
    val firstPrimAttrs = outRoot.getJSONArray("meshes").getJSONObject(0)
      .getJSONArray("primitives").getJSONObject(0)
      .getJSONObject("attributes")
    assertTrue("Expected COLOR_0 baked for multi-material merge", firstPrimAttrs.has("COLOR_0"))
  }

  @Test
  fun optimizesDenseSingleMeshWithDuplicateVerticesWithoutSkipping() {
    val packer = GlbBinaryPacker()
    val tris = 2600
    val pos = FloatArray(tris * 9)
    val norm = FloatArray(tris * 9)
    val uniqueSrc = IntArray(tris * 3) { it }
    val idx = IntArray(tris * 3) { it }
    for (t in 0 until tris) {
      val x = (t % 50).toFloat()
      val y = (t / 50).toFloat()
      val b = t * 9
      pos[b] = x; pos[b + 1] = y; pos[b + 2] = 0f
      pos[b + 3] = x + 1f; pos[b + 4] = y; pos[b + 5] = 0f
      pos[b + 6] = x; pos[b + 7] = y + 1f; pos[b + 8] = 0f
      norm[b + 2] = 1f; norm[b + 5] = 1f; norm[b + 8] = 1f
    }
    val prim = packer.packMeshPrimitive(pos, norm, null, uniqueSrc, tris * 3, idx, tris * 3, 0)
    val meshes = JSONArray().put(JSONObject().put("name", "SingleDenseMesh").put("primitives", JSONArray().put(prim)))
    val nodes = JSONArray().put(JSONObject().put("name", "RootDense").put("mesh", 0))
    val sceneNodes = JSONArray().put(0)
    val mats = JSONArray().put(
      JSONObject().put("name", "Mat").put(
        "pbrMetallicRoughness",
        JSONObject().put("baseColorFactor", JSONArray().put(0.8).put(0.8).put(0.8).put(1.0)),
      ),
    )
    val srcGlb = packer.finalizeGlb(JSONObject().put("asset", JSONObject().put("version", "2.0")).put("materials", mats), meshes, nodes, sceneNodes)

    val outGlb = GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(srcGlb, maxDrawCalls = 30)
    assertTrue("Expected single-mesh dense model to be optimized/repacked", outGlb !== srcGlb)
    val outLe = outGlb.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val jsonLen = outLe.getInt(12)
    val jsonBytes = ByteArray(jsonLen)
    outLe.position(20)
    outLe.get(jsonBytes)
    val outRoot = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    val outPosAccIdx = outRoot.getJSONArray("meshes").getJSONObject(0)
      .getJSONArray("primitives").getJSONObject(0)
      .getJSONObject("attributes").getInt("POSITION")
    val outVerts = outRoot.getJSONArray("accessors").getJSONObject(outPosAccIdx).getInt("count")
    assertTrue("Expected vertex welding to shrink ${tris * 3} verts, got $outVerts", outVerts < tris * 3)
  }

  @Test
  fun resolvesCoplanarZFightingDuplicatesAndOverlays() {
    val packer = GlbBinaryPacker()
    // Base wall: 10m x 4m at z = 0 (2 triangles, matte)
    val wallPos = floatArrayOf(0f, 0f, 0f, 10f, 0f, 0f, 10f, 4f, 0f, 0f, 4f, 0f)
    val wallNorm = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f)
    val wallIdx = intArrayOf(0, 1, 2, 0, 2, 3)

    // Duplicate + partial overlapping flush panel (2m x 2m at z = 0.0002m, satin/metal priority 1)
    val panelPos = floatArrayOf(
      2f, 1f, 0.0002f, 4f, 1f, 0.0002f, 4f, 3f, 0.0002f, 2f, 3f, 0.0002f,
      // Exact duplicate of the first triangle on the panel
      2f, 1f, 0.0002f, 4f, 1f, 0.0002f, 4f, 3f, 0.0002f,
    )
    val panelNorm = FloatArray(7 * 3) { i -> if (i % 3 == 2) 1f else 0f }
    val panelIdx = intArrayOf(0, 1, 2, 0, 2, 3, 4, 5, 6)

    val buckets = listOf(
      com.example.viewer_flutter.renderer.optimizer.GlbZFightingResolver.ResolvableBucket(
        name = "BaseWall", priority = 0, doubleSided = false,
        positions = wallPos, normals = wallNorm, uvs = null, colors = null,
        vertexCount = 4, indices = wallIdx, indexCount = 6,
        rawVerts = 4, weldedVerts = 4, rawTris = 2, validTris = 2, outMatIdx = 0,
      ),
      com.example.viewer_flutter.renderer.optimizer.GlbZFightingResolver.ResolvableBucket(
        name = "OverlayPanel", priority = 1, doubleSided = false,
        positions = panelPos, normals = panelNorm, uvs = null, colors = null,
        vertexCount = 7, indices = panelIdx, indexCount = 9,
        rawVerts = 7, weldedVerts = 4, rawTris = 3, validTris = 3, outMatIdx = 1,
      ),
    )

    val stats = com.example.viewer_flutter.renderer.optimizer.GlbZFightingResolver.resolveIfNeeded(buckets)
    assertTrue("Expected 1 exact duplicate removed, got ${stats.removedDuplicates}", stats.removedDuplicates == 1)
    assertTrue("Expected overlay panel shifted along normal, got ${stats.shiftedVertices}", stats.shiftedVertices >= 4)
    val shiftedZ = buckets[1].positions[2]
    assertTrue("Expected overlay panel pushed >= 1.5mm away from z=0 wall, got z=$shiftedZ", shiftedZ > 0.0015f)
  }

  @Test
  fun hybridInstancingDeduplicatesRepeatedSymbolsAcrossNodes() {
    val packer = GlbBinaryPacker()
    val meshes = JSONArray()
    val nodes = JSONArray()
    val sceneNodes = JSONArray()
    val materials = JSONArray().put(
      JSONObject()
        .put("name", "FrameMetal")
        .put(
          "pbrMetallicRoughness",
          JSONObject()
            .put("baseColorFactor", JSONArray().put(0.75).put(0.76).put(0.8).put(1.0))
            .put("metallicFactor", 0.85)
            .put("roughnessFactor", 0.3),
        ),
    )

    // Create 20 repeated heavyweight window assemblies (256 tris each = 5120 tris total, saved = 4864 >= 4500)
    // placed at distinct world translations as separate un-instanced mesh definitions.
    val vertsPerMesh = 256
    val trisPerMesh = 256
    val pos = FloatArray(vertsPerMesh * 3)
    val norm = FloatArray(vertsPerMesh * 3)
    val idx = IntArray(trisPerMesh * 3)
    val uniqueSrc = IntArray(vertsPerMesh) { it }
    for (t in 0 until trisPerMesh) {
      val offY = (t % 16) * 0.2f
      val offX = (t / 16) * 0.12f
      val v0 = (t * 3) % vertsPerMesh
      val v1 = (t * 3 + 1) % vertsPerMesh
      val v2 = (t * 3 + 2) % vertsPerMesh
      pos[v0 * 3] = offX; pos[v0 * 3 + 1] = offY; pos[v0 * 3 + 2] = 0f
      pos[v1 * 3] = offX + 0.1f; pos[v1 * 3 + 1] = offY; pos[v1 * 3 + 2] = 0.05f
      pos[v2 * 3] = offX; pos[v2 * 3 + 1] = offY + 0.18f; pos[v2 * 3 + 2] = 0f
      norm[v0 * 3 + 2] = 1f; norm[v1 * 3 + 2] = 1f; norm[v2 * 3 + 2] = 1f
      idx[t * 3] = v0; idx[t * 3 + 1] = v1; idx[t * 3 + 2] = v2
    }

    for (i in 0 until 20) {
      val prim = packer.packMeshPrimitive(pos, norm, null, uniqueSrc, vertsPerMesh, idx, idx.size, 0)
      meshes.put(JSONObject().put("name", "WindowAssembly_$i").put("primitives", JSONArray().put(prim)))
      val nIdx = nodes.length()
      nodes.put(
        JSONObject()
          .put("name", "WindowNode_$i")
          .put("mesh", i)
          .put("translation", JSONArray().put(i * 2.5).put(1.0).put((i % 4) * 3.0)),
      )
      sceneNodes.put(nIdx)
    }

    val root = JSONObject()
      .put("asset", JSONObject().put("version", "2.0"))
      .put("materials", materials)
    val glb = packer.finalizeGlb(root, meshes, nodes, sceneNodes)

    val out = GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(
      source = glb,
      maxDrawCalls = 16,
      enableHybridInstancing = true,
    )
    assertTrue("Expected hybrid instancing consolidation to modify GLB", out !== glb)

    val outLe = out.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val jsonLen = outLe.getInt(12)
    val jsonBytes = ByteArray(jsonLen)
    outLe.position(20)
    outLe.get(jsonBytes)
    val outRoot = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    val outMeshes = outRoot.getJSONArray("meshes")
    val outAccessors = outRoot.getJSONArray("accessors")
    for (m in 0 until outMeshes.length()) {
      val prims = outMeshes.getJSONObject(m).getJSONArray("primitives")
      for (p in 0 until prims.length()) {
        val prim = prims.getJSONObject(p)
        val idxAcc = outAccessors.getJSONObject(prim.getInt("indices"))
        val ct = idxAcc.getInt("componentType")
        assertTrue("Expected unsigned short/int SCALAR indices, got ct=$ct type=${idxAcc.getString("type")}",
          (ct == 5123 || ct == 5125) && idxAcc.getString("type") == "SCALAR")
        val posAcc = outAccessors.getJSONObject(prim.getJSONObject("attributes").getInt("POSITION"))
        assertTrue("Expected VEC3 FLOAT POSITION",
          posAcc.getInt("componentType") == 5126 && posAcc.getString("type") == "VEC3")
      }
    }
    val outNodes = outRoot.getJSONArray("nodes")
    assertTrue("Expected 20 repeated mullions deduplicated into 1 canonical mesh, got ${outMeshes.length()}", outMeshes.length() == 1)
    assertTrue("Expected 20 instanced transform nodes referencing canonical mesh, got ${outNodes.length()}", outNodes.length() == 20)
  }

  @Test
  fun exteriorHlodSplitsLargeComplexIntoQuadrantsWithProxies() {
    val packer = GlbBinaryPacker()
    val meshes = JSONArray()
    val nodes = JSONArray()
    val sceneNodes = JSONArray()
    val materials = JSONArray().put(
      JSONObject()
        .put("name", "ConcreteFacade")
        .put("pbrMetallicRoughness", JSONObject().put("baseColorFactor", JSONArray().put(0.8).put(0.8).put(0.8).put(1.0))),
    )

    val pos = floatArrayOf(0f, 0f, 0f, 1.2f, 0f, 0f, 0f, 2.4f, 0f)
    val norm = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f)
    val uniqueSrc = intArrayOf(0, 1, 2)
    val idx = intArrayOf(0, 1, 2)
    val prim = packer.packMeshPrimitive(pos, norm, null, uniqueSrc, 3, idx, 3, 0)
    meshes.put(JSONObject().put("name", "PanelMesh").put("primitives", JSONArray().put(prim)))

    // 400 nodes (> MIN_SHELL_NODES = 350) spread across 4 quadrants spanning 85m x 85m (100 nodes per quadrant)
    val centers = arrayOf(-40.0 to -40.0, 40.0 to -40.0, -40.0 to 40.0, 40.0 to 40.0)
    for ((qIdx, qCenter) in centers.withIndex()) {
      for (i in 0 until 100) {
        val nIdx = nodes.length()
        nodes.put(
          JSONObject()
            .put("name", "Wall_Q${qIdx}_$i")
            .put("mesh", 0)
            .put("translation", JSONArray().put(qCenter.first + (i % 10) * 0.5).put(0.0).put(qCenter.second + (i / 10) * 0.5)),
        )
        sceneNodes.put(nIdx)
      }
    }

    val root = JSONObject()
      .put("asset", JSONObject().put("version", "2.0"))
      .put("materials", materials)
    val glb = packer.finalizeGlb(root, meshes, nodes, sceneNodes)

    val result = ExteriorHlodBuilder.buildIfBeneficial(glb)
    assertTrue("Expected ExteriorHlodBuilder to split 400-node 50m+ complex", result.modified)
    assertTrue("Expected 4 HLOD quadrants, got ${result.sectors.size}", result.sectors.size == 4)

    val outLe = result.shellBuffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val jsonLen = outLe.getInt(12)
    val jsonBytes = ByteArray(jsonLen)
    outLe.position(20)
    outLe.get(jsonBytes)
    val outRoot = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    val outMeshes = outRoot.getJSONArray("meshes")
    val outAccessors = outRoot.getJSONArray("accessors")
    for (m in 0 until outMeshes.length()) {
      val prims = outMeshes.getJSONObject(m).getJSONArray("primitives")
      for (p in 0 until prims.length()) {
        val prim = prims.getJSONObject(p)
        val idxAcc = outAccessors.getJSONObject(prim.getInt("indices"))
        val ct = idxAcc.getInt("componentType")
        assertTrue("Expected unsigned short/int SCALAR indices, got ct=$ct type=${idxAcc.getString("type")}",
          (ct == 5123 || ct == 5125) && idxAcc.getString("type") == "SCALAR")
        val posAcc = outAccessors.getJSONObject(prim.getJSONObject("attributes").getInt("POSITION"))
        assertTrue("Expected VEC3 FLOAT POSITION",
          posAcc.getInt("componentType") == 5126 && posAcc.getString("type") == "VEC3")
      }
    }
    val outNodes = outRoot.getJSONArray("nodes")
    val proxyPrefixes = (0 until outNodes.length())
      .map { outNodes.getJSONObject(it).optString("name", "") }
      .filter { it.startsWith("HLOD_Proxy_") }
      .map { it.substringBeforeLast('_') }
      .toSet()
    assertTrue("Expected HLOD_Proxy_0..3 embedded in shell, found $proxyPrefixes", proxyPrefixes.size >= 4)
  }

  @Test
  fun resolvesThreeLayerEqualAreaGroundAndOppositeNormalDoubleSidedOverlaps() {
    // 3 equal-area overlapping horizontal ground quads + 1 opposite-normal overlapping slab at city scale (1500m)
    val pos = floatArrayOf(
      // Quad A [0..800] x [0..400] at y=0, +Y normal
      0f, 0f, 0f, 0f, 0f, 400f, 800f, 0f, 400f, 800f, 0f, 0f,
      // Quad B [200..1000] x [0..400] at y=0, +Y normal
      200f, 0f, 0f, 200f, 0f, 400f, 1000f, 0f, 400f, 1000f, 0f, 0f,
      // Quad C [400..1200] x [0..400] at y=0, +Y normal
      400f, 0f, 0f, 400f, 0f, 400f, 1200f, 0f, 400f, 1200f, 0f, 0f,
      // Quad D [500..1500] x [0..400] at y=0.002, -Y normal (doubleSided)
      500f, 0.002f, 0f, 1500f, 0.002f, 0f, 1500f, 0.002f, 400f, 500f, 0.002f, 400f,
    )
    val norm = FloatArray(16 * 3) { i -> if (i % 3 == 1) (if (i < 12 * 3) 1f else -1f) else 0f }
    val idx = intArrayOf(
      0, 1, 2, 0, 2, 3,
      4, 5, 6, 4, 6, 7,
      8, 9, 10, 8, 10, 11,
      12, 13, 14, 12, 14, 15,
    )
    val bucket = GlbZFightingResolver.ResolvableBucket(
      name = "CityPaving", priority = 0, doubleSided = true,
      positions = pos, normals = norm, uvs = null, colors = null,
      vertexCount = 16, indices = idx, indexCount = idx.size,
      rawVerts = 16, weldedVerts = 16, rawTris = 8, validTris = 8, outMatIdx = 0,
    )

    val stats = GlbZFightingResolver.resolveIfNeeded(listOf(bucket))
    assertTrue("Expected multi-layer ground vertices shifted, got ${stats.shiftedVertices}", stats.shiftedVertices >= 8)

    val quadYs = DoubleArray(4)
    for (q in 0..3) {
      val base = q * 4
      val y0 = bucket.positions[base * 3 + 1]
      for (v in 1..3) {
        val yv = bucket.positions[(base + v) * 3 + 1]
        assertTrue("Quad $q tilted/warped: y0=$y0 vs y$v=$yv", kotlin.math.abs(y0 - yv) < 1e-5f)
      }
      quadYs[q] = y0.toDouble()
    }
    for (i in 0..3) {
      for (j in i + 1..3) {
        val sep = kotlin.math.abs(quadYs[i] - quadYs[j])
        assertTrue("Expected quads $i and $j separated >= 15mm at 1500m city scale, got ${sep * 1000.0}mm", sep >= 0.015)
      }
    }
  }

  @Test
  fun buildingStreamingSplitterProtectsLightGreyExteriorSlabsAndSplitsFurniture() {
    val packer = GlbBinaryPacker()
    val meshes = JSONArray()
    val nodes = JSONArray()
    val sceneNodes = JSONArray()
    val materials = JSONArray()
      .put(JSONObject().put("name", "Light Grey ").put("pbrMetallicRoughness", JSONObject().put("baseColorFactor", JSONArray().put(0.5).put(0.5).put(0.5).put(1.0))))
      .put(JSONObject().put("name", "OakWood").put("pbrMetallicRoughness", JSONObject().put("baseColorFactor", JSONArray().put(0.6).put(0.4).put(0.2).put(1.0))))

    fun addBoxMesh(name: String, sx: Float, sy: Float, sz: Float, matIdx: Int): Int {
      val pos = floatArrayOf(0f, 0f, 0f, sx, 0f, 0f, sx, sy, sz)
      val norm = floatArrayOf(0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f, 0f)
      val prim = packer.packMeshPrimitive(pos, norm, null, intArrayOf(0, 1, 2), 3, intArrayOf(0, 1, 2), 3, matIdx)
      val mIdx = meshes.length()
      meshes.put(JSONObject().put("name", name).put("primitives", JSONArray().put(prim)))
      return mIdx
    }

    val slabMesh = addBoxMesh("ExteriorSlabMesh", 60f, 4f, 60f, 0)
    val propMesh = addBoxMesh("FurnitureMesh", 1.2f, 0.9f, 1.2f, 1)

    // 10 large "Light Grey " slabs spanning 240m x 12m x 60m (must NOT be misclassified by "light")
    for (i in 0 until 10) {
      val nIdx = nodes.length()
      nodes.put(
        JSONObject()
          .put("name", "Box_$i")
          .put("mesh", slabMesh)
          .put("translation", JSONArray().put(i * 20.0).put((i % 2) * 4.0).put(0.0)),
      )
      sceneNodes.put(nIdx)
    }

    // 5 named furniture leaves + 5 parent-grouped furniture leaves across 2 floors
    for (i in 0 until 5) {
      val nIdx = nodes.length()
      nodes.put(
        JSONObject()
          .put("name", "Sofa_$i")
          .put("mesh", propMesh)
          .put("translation", JSONArray().put(5.0 + i * 3.0).put(0.5).put(5.0)),
      )
      sceneNodes.put(nIdx)
    }
    for (i in 0 until 5) {
      val childIdx = nodes.length()
      nodes.put(JSONObject().put("mesh", propMesh))
      val parentIdx = nodes.length()
      nodes.put(
        JSONObject()
          .put("name", "Chair_Group_$i")
          .put("translation", JSONArray().put(5.0 + i * 3.0).put(4.5).put(5.0))
          .put("children", JSONArray().put(childIdx)),
      )
      sceneNodes.put(parentIdx)
    }

    val glb = packer.finalizeGlb(JSONObject().put("asset", JSONObject().put("version", "2.0")).put("materials", materials), meshes, nodes, sceneNodes)
    val split = BuildingStreamingSplitter.splitBuildingIfBeneficial(glb)
    assertTrue("Expected BuildingStreamingSplitter to split furniture", split.modified)
    assertTrue("Expected 10 interior furniture nodes culled, got ${split.culledNodeCount}", split.culledNodeCount == 10)
    assertTrue("Expected >= 2 floor chunks, got ${split.floorChunks.size}", split.floorChunks.size >= 2)

    val outLe = split.shellBuffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val jsonLen = outLe.getInt(12)
    val jsonBytes = ByteArray(jsonLen)
    outLe.position(20)
    outLe.get(jsonBytes)
    val shellRoot = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    val shellNodes = shellRoot.getJSONArray("nodes")
    val shellNames = (0 until shellNodes.length()).map { shellNodes.getJSONObject(it).optString("name", "") }
    assertTrue("Expected all 10 Light Grey exterior slabs preserved in shell, found $shellNames",
      shellNames.count { it.startsWith("Box_") } == 10)
  }

  @Test
  fun materialTierPlannerPreservesSemanticCitySurfacesAndRespectsDrawCallCap() {
    val packer = GlbBinaryPacker()
    val ident = floatArrayOf(
      1f, 0f, 0f, 0f,
      0f, 1f, 0f, 0f,
      0f, 0f, 1f, 0f,
      0f, 0f, 0f, 1f,
    )
    val dummyPrim = JSONObject().put("attributes", JSONObject().put("POSITION", 0)).put("mode", 4)

    // Case 1: Identical PBR floats on city surfaces (PAVING, STREET, BLACK PAVE, SAND, GRASSS)
    // must NOT collapse into one "PAVING" bucket.
    val cityNames = listOf("PAVING", "STREET", "BLACK PAVE", "SAND", "GRASSS")
    val cityMats = JSONArray()
    val cityRefs = mutableListOf<GlbMaterialTierPlanner.PrimRef>()
    for ((i, name) in cityNames.withIndex()) {
      cityMats.put(
        JSONObject()
          .put("name", name)
          .put("doubleSided", true)
          .put(
            "pbrMetallicRoughness",
            JSONObject()
              .put("baseColorFactor", JSONArray().put(0.5).put(0.5).put(0.5).put(1.0))
              .put("roughnessFactor", 0.0)
              .put("metallicFactor", 0.0),
          ),
      )
      cityRefs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, ident, name, i, 200))
    }
    val cityBuckets = GlbMaterialTierPlanner.planBuckets(
      allRefs = cityRefs,
      origMaterials = cityMats,
      imagesArr = null,
      texturesArr = null,
      bufferViews = JSONArray(),
      data = ByteBuffer.allocate(0),
      binStart = 0,
      maxDrawCalls = 30,
    )
    assertTrue(
      "Expected >= 4 distinct semantic surface buckets (limestone/asphalt/sand/grass), got ${cityBuckets.size}",
      cityBuckets.size >= 4,
    )

    // Case 2: 45 distinct textured materials + 10 untextured materials under maxDrawCalls = 16
    val capMats = JSONArray()
    val capTextures = JSONArray()
    val capRefs = mutableListOf<GlbMaterialTierPlanner.PrimRef>()
    for (t in 0 until 45) {
      capTextures.put(JSONObject().put("source", t))
      capMats.put(
        JSONObject()
          .put("name", "TexMat_$t")
          .put(
            "pbrMetallicRoughness",
            JSONObject()
              .put("baseColorTexture", JSONObject().put("index", t))
              .put("roughnessFactor", 0.6)
              .put("metallicFactor", 0.0),
          ),
      )
      capRefs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, ident, "Tex_$t", t, 1000 - t * 10))
    }
    for (u in 0 until 10) {
      val idx = capMats.length()
      capMats.put(
        JSONObject()
          .put("name", "Untex_$u")
          .put(
            "pbrMetallicRoughness",
            JSONObject()
              .put("baseColorFactor", JSONArray().put((u + 1) / 11.0).put(0.4).put(0.3).put(1.0))
              .put("roughnessFactor", if (u % 2 == 0) 0.9 else 0.3)
              .put("metallicFactor", if (u % 3 == 0) 0.9 else 0.0),
          ),
      )
      capRefs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, ident, "Untex_$u", idx, 50))
    }
    val cappedBuckets = GlbMaterialTierPlanner.planBuckets(
      allRefs = capRefs,
      origMaterials = capMats,
      imagesArr = null,
      texturesArr = capTextures,
      bufferViews = JSONArray(),
      data = ByteBuffer.allocate(0),
      binStart = 0,
      maxDrawCalls = 16,
    )
    assertTrue(
      "Expected strict draw-call cap <= 16, got ${cappedBuckets.size}",
      cappedBuckets.size in 1..16,
    )
  }

  @Test
  fun meshInstancerDeduplicatesIdenticalMeshesWithDifferentAccessorsAndProtectsParentChildren() {
    val packer = GlbBinaryPacker()
    val meshes = JSONArray()
    val nodes = JSONArray()
    val sceneNodes = JSONArray()
    val mats = JSONArray().put(
      JSONObject().put("name", "Concrete").put(
        "pbrMetallicRoughness",
        JSONObject().put("baseColorFactor", JSONArray().put(0.7).put(0.7).put(0.7).put(1.0)),
      ),
    )

    val norm = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f)
    val uniqueSrc = intArrayOf(0, 1, 2)
    val idx = intArrayOf(0, 1, 2)

    // 4 leaf nodes with identical shape packed into distinct accessors (2 with baked +10 X offset)
    for (i in 0 until 4) {
      val off = if (i >= 2) 10f else 0f
      val pos = floatArrayOf(off, 0f, 0f, off + 1f, 0f, 0f, off, 1f, 0f)
      val prim = packer.packMeshPrimitive(pos, norm, null, uniqueSrc, 3, idx, 3, 0)
      meshes.put(JSONObject().put("name", "LeafMesh_$i").put("primitives", JSONArray().put(prim)))
      val nIdx = nodes.length()
      nodes.put(
        JSONObject()
          .put("name", "LeafNode_$i")
          .put("mesh", i)
          .put("translation", JSONArray().put(i * 3.0).put(0.0).put(0.0)),
      )
      sceneNodes.put(nIdx)
    }

    // Parent node carrying its own baked-offset mesh AND a child node whose world X must remain at 5.0
    val childPos = floatArrayOf(0f, 0f, 0f, 0.5f, 0f, 0f, 0f, 0.5f, 0f)
    val childPrim = packer.packMeshPrimitive(childPos, norm, null, uniqueSrc, 3, idx, 3, 0)
    val childMeshIdx = meshes.length()
    meshes.put(JSONObject().put("name", "ChildMesh").put("primitives", JSONArray().put(childPrim)))
    val childNodeIdx = nodes.length()
    nodes.put(
      JSONObject()
        .put("name", "ProtectedChild")
        .put("mesh", childMeshIdx)
        .put("translation", JSONArray().put(2.0).put(0.0).put(0.0)),
    )

    val parentPos = floatArrayOf(25f, 0f, 0f, 26f, 0f, 0f, 25f, 1f, 0f)
    val parentPrim = packer.packMeshPrimitive(parentPos, norm, null, uniqueSrc, 3, idx, 3, 0)
    val parentMeshIdx = meshes.length()
    meshes.put(JSONObject().put("name", "ParentMesh").put("primitives", JSONArray().put(parentPrim)))
    val parentNodeIdx = nodes.length()
    nodes.put(
      JSONObject()
        .put("name", "ParentWithOffset")
        .put("mesh", parentMeshIdx)
        .put("translation", JSONArray().put(3.0).put(0.0).put(0.0))
        .put("children", JSONArray().put(childNodeIdx)),
    )
    sceneNodes.put(parentNodeIdx)

    val glb = packer.finalizeGlb(JSONObject().put("asset", JSONObject().put("version", "2.0")).put("materials", mats), meshes, nodes, sceneNodes)
    val res = GlbMeshInstancer.instancingIfBeneficial(glb)
    assertTrue("Expected GlbMeshInstancer to deduplicate identical meshes across accessors", res.modified)
    assertTrue("Expected uniqueMeshes < ${res.originalMeshes}, got ${res.uniqueMeshes}", res.uniqueMeshes < res.originalMeshes)

    // Verify ParentWithOffset translation was not displaced by a centroid compensation shift (would have become +28.0!)
    val outLe = res.buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val jsonLen = outLe.getInt(12)
    val jsonBytes = ByteArray(jsonLen)
    outLe.position(20)
    outLe.get(jsonBytes)
    val outRoot = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    val outParent = outRoot.getJSONArray("nodes").getJSONObject(parentNodeIdx)
    val tx = outParent.optJSONArray("translation")?.optDouble(0, -999.0) ?: -999.0
    assertTrue("Expected parent node with children to keep translation X=3.0 (not shifted), got $tx", kotlin.math.abs(tx - 3.0) < 1e-4)
  }

  @Test
  fun meshVertexOptimizerHandlesLargeUtmCoordinatesAndMalformedIndices() {
    // 2 separated triangles at UTM coordinates (> 214,748m where Int32 * 10000 overflows)
    val pos = floatArrayOf(
      500_000f, 4_500_000f, 0f,
      500_001f, 4_500_000f, 0f,
      500_000f, 4_500_001f, 0f,
      500_000f, 4_500_000f, 0f, // exact duplicate of v0
      500_002f, 4_500_000f, 0f,
      500_002f, 4_500_001f, 0f,
    )
    // Include one malformed out-of-bounds triangle index alongside 2 valid triangles
    val idx = intArrayOf(0, 1, 2, 3, 4, 5, 0, 1, 999)
    val res = MeshVertexOptimizer.weldAndFilterTriangles(
      positions = pos,
      normals = null,
      uvs = null,
      indices = idx,
      vertexCount = 6,
      indexCount = idx.size,
      clusterDense = false,
    )
    assertTrue("Expected 5 unique verts after welding duplicate at UTM coords, got ${res.uniqueVerts}", res.uniqueVerts == 5)
    assertTrue("Expected 6 valid indices (2 valid tris, malformed tri skipped), got ${res.validIndexCount}", res.validIndexCount == 6)
  }

  @Test
  fun materialCacheKeyIsDeterministicAndIsolated() {
    val k1 = LumenMaterialCache.makeCacheKey("LumenAutoFacade", 1, "shader_v1")
    val k2 = LumenMaterialCache.makeCacheKey("LumenAutoFacade", 1, "shader_v1")
    val kDiffFl = LumenMaterialCache.makeCacheKey("LumenAutoFacade", 2, "shader_v1")
    val kDiffSig = LumenMaterialCache.makeCacheKey("LumenAutoFacade", 1, "shader_v2")
    val kDiffName = LumenMaterialCache.makeCacheKey("LumenAutoPlaza", 1, "shader_v1")
    assertTrue("Expected deterministic cache key", k1 == k2 && k1.startsWith("LumenAutoFacade_fl1_"))
    assertTrue("Expected feature level isolation", k1 != kDiffFl)
    assertTrue("Expected signature invalidation", k1 != kDiffSig)
    assertTrue("Expected shader name isolation", k1 != kDiffName)
  }

  @Test
  fun vertexCacheAndFetchOptimizationReducesAcmrAndPreservesTriangles() {
    val n = 22
    val vCount = n * n
    val tris = ArrayList<IntArray>((n - 1) * (n - 1) * 2)
    for (r in 0 until n - 1) {
      for (c in 0 until n - 1) {
        val a = r * n + c
        val b = a + 1
        val d = a + n
        val e = d + 1
        tris.add(intArrayOf(a, d, b))
        tris.add(intArrayOf(b, d, e))
      }
    }
    // Shuffle triangles deterministically to simulate fragmented CAD/Revit index order
    val shuffled = tris.toMutableList().apply { shuffle(java.util.Random(42L)) }
    val rawIdx = IntArray(shuffled.size * 3)
    for (i in shuffled.indices) {
      rawIdx[i * 3] = shuffled[i][0]
      rawIdx[i * 3 + 1] = shuffled[i][1]
      rawIdx[i * 3 + 2] = shuffled[i][2]
    }
    val acmrBefore = MeshVertexOptimizer.computeAcmr(rawIdx, rawIdx.size)
    val opt = MeshVertexOptimizer.optimizeVertexCacheAndFetch(rawIdx, vCount, rawIdx.size)
    val acmrAfter = MeshVertexOptimizer.computeAcmr(opt.indices, opt.indexCount)

    assertTrue("Expected all indices preserved, got ${opt.indexCount} vs ${rawIdx.size}", opt.indexCount == rawIdx.size)
    assertTrue("Expected all $vCount vertices preserved, got ${opt.uniqueVerts}", opt.uniqueVerts == vCount)
    assertTrue("Expected ACMR drop (< 1.15, before=$acmrBefore, after=$acmrAfter)", acmrAfter < acmrBefore && acmrAfter < 1.15f)

    // Verify monotonic vertex fetch order (first sighting of each vertex == next sequential id)
    var maxSeen = -1
    for (i in 0 until opt.indexCount) {
      val v = opt.indices[i]
      assertTrue("Vertex fetch out of monotonic order at index $i: v=$v maxSeen=$maxSeen", v <= maxSeen + 1)
      if (v > maxSeen) maxSeen = v
    }

    // Verify exact triangle multiset match mapped back through uniqueSrc
    val beforeTris = shuffled.map { "${it[0]},${it[1]},${it[2]}" }.sorted()
    val afterTris = (0 until opt.indexCount / 3).map { t ->
      val a = opt.uniqueSrc[opt.indices[t * 3]]
      val b = opt.uniqueSrc[opt.indices[t * 3 + 1]]
      val c = opt.uniqueSrc[opt.indices[t * 3 + 2]]
      "$a,$b,$c"
    }.sorted()
    assertTrue("Expected exact triangle set preserved after Forsyth reorder", beforeTris == afterTris)
  }

  @Test
  fun spatialSubMeshSplitEnforces16BitIndexCapAndSpatialSeparation() {
    // 260x260 vertex grid = 67,600 unique vertices (> 65534 16-bit limit), 100m x 100m span
    val n = 260
    val vCount = n * n
    val pos = FloatArray(vCount * 3)
    val step = 100.0f / (n - 1)
    for (r in 0 until n) {
      for (c in 0 until n) {
        val v = r * n + c
        pos[v * 3] = c * step
        pos[v * 3 + 1] = 0f
        pos[v * 3 + 2] = r * step
      }
    }
    val triCount = (n - 1) * (n - 1) * 2
    val indices = IntArray(triCount * 3)
    var cursor = 0
    for (r in 0 until n - 1) {
      for (c in 0 until n - 1) {
        val a = r * n + c
        val b = a + 1
        val d = a + n
        val e = d + 1
        indices[cursor++] = a; indices[cursor++] = d; indices[cursor++] = b
        indices[cursor++] = b; indices[cursor++] = d; indices[cursor++] = e
      }
    }

    val slices = MeshVertexOptimizer.splitIntoSpatialSubMeshes(
      positions = pos,
      vertexCount = vCount,
      indices = indices,
      indexCount = indices.size,
      maxVertsPerChunk = MeshVertexOptimizer.MAX_16BIT_SUBMESH_VERTS,
      maxSpatialChunks = 4,
    )
    assertTrue("Expected spatial split into >= 2 chunks, got ${slices.size}", slices.size >= 2)
    var totalOutTris = 0
    for (slice in slices) {
      val opt = MeshVertexOptimizer.optimizeVertexCacheAndFetch(slice.indices, vCount, slice.indexCount)
      assertTrue(
        "Each sub-mesh must fit 16-bit indices (<= 65534 verts), got ${opt.uniqueVerts}",
        opt.uniqueVerts <= 65534,
      )
      totalOutTris += opt.indexCount / 3
    }
    assertTrue("Expected all $triCount triangles preserved across slices, got $totalOutTris", totalOutTris == triCount)
  }

  @Test
  fun hybridInstancingCapturesMidSizedRepeatedAssemblies() {
    val packer = GlbBinaryPacker()
    val mats = JSONArray().put(
      JSONObject().put("name", "Mullion").put(
        "pbrMetallicRoughness",
        JSONObject().put("baseColorFactor", JSONArray().put(0.3).put(0.35).put(0.4).put(1.0)),
      ),
    )
    // Single mid-sized mesh with 120 triangles (60 quads in a strip), 30 repeated instances
    val vertCount = 122
    val pos = FloatArray(vertCount * 3)
    val norm = FloatArray(vertCount * 3)
    for (i in 0 until vertCount) {
      pos[i * 3] = (i / 2) * 0.1f
      pos[i * 3 + 1] = (i % 2) * 1.5f
      pos[i * 3 + 2] = 0f
      norm[i * 3 + 2] = 1f
    }
    val idx = IntArray(120 * 3)
    for (q in 0 until 60) {
      val v0 = q * 2
      idx[q * 6 + 0] = v0; idx[q * 6 + 1] = v0 + 1; idx[q * 6 + 2] = v0 + 2
      idx[q * 6 + 3] = v0 + 2; idx[q * 6 + 4] = v0 + 1; idx[q * 6 + 5] = v0 + 3
    }
    val prim = packer.packMeshPrimitive(pos, norm, null, IntArray(vertCount) { it }, vertCount, idx, idx.size, 0)
    val meshes = JSONArray().put(JSONObject().put("name", "WindowMullion").put("primitives", JSONArray().put(prim)))
    val nodes = JSONArray()
    val sceneNodes = JSONArray()
    val ident = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)
    val refs = ArrayList<GlbHybridInstancingOptimizer.NodeRef>(30)
    for (i in 0 until 30) {
      val w = ident.copyOf().apply { this[12] = i * 2.5f }
      refs.add(GlbHybridInstancingOptimizer.NodeRef(0, "Mullion_$i", w))
      nodes.put(JSONObject().put("name", "Mullion_$i").put("mesh", 0).put("translation", JSONArray().put(i * 2.5).put(0.0).put(0.0)))
      sceneNodes.put(i)
    }
    val glb = packer.finalizeGlb(JSONObject().put("asset", JSONObject().put("version", "2.0")).put("materials", mats), meshes, nodes, sceneNodes)
    val le = glb.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val jsonLen = le.getInt(12)
    val jsonBytes = ByteArray(jsonLen)
    le.position(20); le.get(jsonBytes)
    val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    val binStart = 20 + jsonLen + 8

    val part = GlbHybridInstancingOptimizer.partitionInstancedVsStatic(
      meshInstances = refs,
      meshes = root.getJSONArray("meshes"),
      accessors = root.getJSONArray("accessors"),
      bufferViews = root.getJSONArray("bufferViews"),
      data = le,
      binStart = binStart,
    )
    assertTrue("Expected mid-sized 120-tri repeated assembly to be instanced, got ${part.instancedGroups.size} groups",
      part.instancedGroups.size == 1)
    assertTrue("Expected all 30 nodes promoted to instancing (0 static), got ${part.staticNodes.size}",
      part.staticNodes.isEmpty())
    assertTrue("Expected 29*120 saved tris, got ${part.instancedGroups[0].savedTris}",
      part.instancedGroups[0].savedTris == 29 * 120)
  }

  @Test
  fun materialCachePrewarmWaiterFlagDefaultsFalse() {
    assertTrue("Expected no urgent shader waiters when idle", !LumenMaterialCache.hasUrgentWaiter())
  }

  @Test
  fun materialTierPlannerProtectsAlphaMaskTexturedBlendEmissiveAndHeroWalls() {
    val materials = JSONArray()
    val refs = mutableListOf<GlbMaterialTierPlanner.PrimRef>()
    val identity = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)
    val dummyPrim = JSONObject().put("attributes", JSONObject().put("POSITION", 0))

    // 14 high-poly minor textured bolts/knobs (should lose slots first when over cap)
    for (i in 0 until 14) {
      val idx = materials.length()
      materials.put(
        JSONObject()
          .put("name", "MinorBolt_$i")
          .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", i))),
      )
      refs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, identity, "MinorBolt_$i", idx, 1200))
    }

    // 4 low-triangle hero materials that MUST keep their textures
    val maskIdx = materials.length()
    materials.put(
      JSONObject()
        .put("name", "TreeLeafCutout")
        .put("alphaMode", "MASK")
        .put("alphaCutoff", 0.45)
        .put("doubleSided", true)
        .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", 100))),
    )
    refs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, identity, "TreeLeaf", maskIdx, 2))

    val blendIdx = materials.length()
    materials.put(
      JSONObject()
        .put("name", "WallDecalLogo")
        .put("alphaMode", "BLEND")
        .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", 101))),
    )
    refs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, identity, "Decal", blendIdx, 2))

    val emissiveIdx = materials.length()
    materials.put(
      JSONObject()
        .put("name", "LobbyScreen")
        .put("emissiveTexture", JSONObject().put("index", 102))
        .put("emissiveFactor", JSONArray().put(1.0).put(1.0).put(1.0))
        .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", 103))),
    )
    refs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, identity, "Screen", emissiveIdx, 2))

    val wallIdx = materials.length()
    materials.put(
      JSONObject()
        .put("name", "Hero_Brick_Wall")
        .put("normalTexture", JSONObject().put("index", 104))
        .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", 105))),
    )
    refs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, identity, "HeroWall", wallIdx, 2))

    val emptyBuf = ByteBuffer.allocate(0)
    val buckets = GlbMaterialTierPlanner.planBuckets(
      allRefs = refs,
      origMaterials = materials,
      imagesArr = null,
      texturesArr = null,
      bufferViews = JSONArray(),
      data = emptyBuf,
      binStart = 0,
      maxDrawCalls = 10,
    )
    assertTrue("Expected total buckets <= 10, got ${buckets.size}", buckets.size <= 10)
    val keptNames = buckets.values.filter { !it.bakeVertexColor }.map { it.name }.toSet()
    assertTrue("MASK foliage cutout must keep its texture, kept=$keptNames", "TreeLeafCutout" in keptNames)
    assertTrue("Textured BLEND decal must keep its texture, kept=$keptNames", "WallDecalLogo" in keptNames)
    assertTrue("Emissive screen must keep its texture, kept=$keptNames", "LobbyScreen" in keptNames)
    assertTrue("Hero brick wall must keep its texture, kept=$keptNames", "Hero_Brick_Wall" in keptNames)
  }

  @Test
  fun materialTierPlannerSeparatesOcclusionMapsUvTransformsAndAlphaCutoffs() {
    val materials = JSONArray()
    val refs = mutableListOf<GlbMaterialTierPlanner.PrimRef>()
    val identity = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)
    val dummyPrim = JSONObject().put("attributes", JSONObject().put("POSITION", 0))

    // Same baseColorTexture, different occlusionTexture -> must NOT merge
    materials.put(
      JSONObject().put("name", "Wall_AO_0")
        .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", 1)))
        .put("occlusionTexture", JSONObject().put("index", 10)),
    )
    materials.put(
      JSONObject().put("name", "Wall_AO_1")
        .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", 1)))
        .put("occlusionTexture", JSONObject().put("index", 11)),
    )
    // Same baseColorTexture, different KHR_texture_transform tiling -> must NOT merge
    materials.put(
      JSONObject().put("name", "Tile_1x")
        .put(
          "pbrMetallicRoughness",
          JSONObject().put(
            "baseColorTexture",
            JSONObject().put("index", 2).put(
              "extensions",
              JSONObject().put("KHR_texture_transform", JSONObject().put("scale", JSONArray().put(1.0).put(1.0))),
            ),
          ),
        ),
    )
    materials.put(
      JSONObject().put("name", "Tile_4x")
        .put(
          "pbrMetallicRoughness",
          JSONObject().put(
            "baseColorTexture",
            JSONObject().put("index", 2).put(
              "extensions",
              JSONObject().put("KHR_texture_transform", JSONObject().put("scale", JSONArray().put(4.0).put(4.0))),
            ),
          ),
        ),
    )
    // Same baseColorTexture, different alphaCutoff -> must NOT merge
    materials.put(
      JSONObject().put("name", "Mask_Low").put("alphaMode", "MASK").put("alphaCutoff", 0.2)
        .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", 3))),
    )
    materials.put(
      JSONObject().put("name", "Mask_High").put("alphaMode", "MASK").put("alphaCutoff", 0.8)
        .put("pbrMetallicRoughness", JSONObject().put("baseColorTexture", JSONObject().put("index", 3))),
    )
    for (i in 0 until materials.length()) {
      refs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, identity, "Prim_$i", i, 100))
    }

    val buckets = GlbMaterialTierPlanner.planBuckets(
      allRefs = refs,
      origMaterials = materials,
      imagesArr = null,
      texturesArr = null,
      bufferViews = JSONArray(),
      data = ByteBuffer.allocate(0),
      binStart = 0,
      maxDrawCalls = 16,
    )
    assertTrue("Expected all 6 distinct AO/UV-transform/cutoff materials kept separate, got ${buckets.size}", buckets.size == 6)

    // Verify canonical material key determinism across differently ordered JSON keys
    val a = JSONObject().put("name", "M").put("doubleSided", true).put("alphaMode", "OPAQUE")
    val b = JSONObject().put("alphaMode", "OPAQUE").put("name", "M").put("doubleSided", true)
    assertTrue(
      "Expected deterministic canonicalMaterialKey",
      GlbDrawCallConsolidator.canonicalMaterialKey("K", a) == GlbDrawCallConsolidator.canonicalMaterialKey("K", b),
    )
  }

  @Test
  fun drawCallConsolidatorBatchesStaticSceneEvenWithMorphTargetMesh() {
    val packer = GlbBinaryPacker()
    val mats = JSONArray().put(
      JSONObject().put("name", "MatA").put(
        "pbrMetallicRoughness",
        JSONObject().put("baseColorFactor", JSONArray().put(0.8).put(0.8).put(0.8).put(1.0)),
      ),
    )
    val meshes = JSONArray()
    val nodes = JSONArray()
    val sceneNodes = JSONArray()
    val norm = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f)
    val idx = intArrayOf(0, 1, 2)
    val src = intArrayOf(0, 1, 2)

    // 40 static triangles as separate nodes
    for (i in 0 until 40) {
      val pos = floatArrayOf(0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f, 0f)
      val prim = packer.packMeshPrimitive(pos, norm, null, src, 3, idx, 3, 0)
      meshes.put(JSONObject().put("name", "Static_$i").put("primitives", JSONArray().put(prim)))
      nodes.put(JSONObject().put("name", "Static_$i").put("mesh", i).put("translation", JSONArray().put(i * 2.0).put(0.0).put(0.0)))
      sceneNodes.put(i)
    }

    // 1 morph-target mesh that must pass through untouched instead of aborting the batcher
    val mPos = floatArrayOf(0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f, 0f)
    val morphPrim = packer.packMeshPrimitive(mPos, norm, null, src, 3, idx, 3, 0)
    val deltaPos = floatArrayOf(0f, 0.2f, 0f, 0f, 0.2f, 0f, 0f, 0.2f, 0f)
    val deltaBv = packer.appendAlignedBin(
      ByteBuffer.allocate(deltaPos.size * 4).order(ByteOrder.LITTLE_ENDIAN).apply { deltaPos.forEach(::putFloat) }.array(),
      34962,
    )
    val accessorsCount = 0
    val morphRoot = JSONObject().put("asset", JSONObject().put("version", "2.0")).put("materials", mats)
    val tmpGlb = packer.finalizeGlb(morphRoot, meshes, nodes, sceneNodes)
    val le = tmpGlb.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val jsonLen = le.getInt(12)
    val jsonBytes = ByteArray(jsonLen)
    le.position(20); le.get(jsonBytes)
    val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    val accArr = root.getJSONArray("accessors")
    val deltaAccIdx = accArr.length()
    accArr.put(JSONObject().put("bufferView", deltaBv).put("componentType", 5126).put("count", 3).put("type", "VEC3"))
    morphPrim.put("targets", JSONArray().put(JSONObject().put("POSITION", deltaAccIdx)))
    val morphMeshIdx = root.getJSONArray("meshes").length()
    root.getJSONArray("meshes").put(JSONObject().put("name", "MorphCurtain").put("primitives", JSONArray().put(morphPrim)))
    val morphNodeIdx = root.getJSONArray("nodes").length()
    root.getJSONArray("nodes").put(JSONObject().put("name", "MorphCurtain").put("mesh", morphMeshIdx))
    root.getJSONArray("scenes").getJSONObject(0).getJSONArray("nodes").put(morphNodeIdx)

    // Repack with added morph target JSON cleanly
    val rawJson = root.toString().toByteArray(Charsets.UTF_8)
    val padJson = (rawJson.size + 3) and 3.inv()
    val binLen = le.getInt(20 + jsonLen)
    val binStart = 20 + jsonLen + 8
    val outSize = 12 + 8 + padJson + 8 + binLen
    val built = ByteBuffer.allocateDirect(outSize).order(ByteOrder.LITTLE_ENDIAN)
    built.putInt(GlbBinaryPacker.GLB_MAGIC).putInt(2).putInt(outSize)
    built.putInt(padJson).putInt(GlbBinaryPacker.CHUNK_JSON).put(rawJson)
    for (k in rawJson.size until padJson) built.put(0x20.toByte())
    built.putInt(binLen).putInt(GlbBinaryPacker.CHUNK_BIN)
    val binSlice = le.duplicate().apply { position(binStart); limit(binStart + binLen) }
    built.put(binSlice).flip()

    val consolidated = GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(built, maxDrawCalls = 16)
    assertTrue("Expected consolidator to merge 40 static meshes despite 1 morph-target mesh", consolidated !== built)
    val cLe = consolidated.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    val cJsonLen = cLe.getInt(12)
    val cJsonBytes = ByteArray(cJsonLen)
    cLe.position(20); cLe.get(cJsonBytes)
    val cRoot = JSONObject(String(cJsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    val outMeshes = cRoot.getJSONArray("meshes")
    assertTrue("Expected <= 4 output meshes (1 batched + 1 morph passthrough), got ${outMeshes.length()}", outMeshes.length() <= 4)
    var sawMorph = false
    for (m in 0 until outMeshes.length()) {
      val prims = outMeshes.getJSONObject(m).getJSONArray("primitives")
      for (p in 0 until prims.length()) {
        if (prims.getJSONObject(p).has("targets")) sawMorph = true
      }
    }
    assertTrue("Expected morph-target primitive preserved intact in passthrough", sawMorph)
    assertTrue("Unused local var sanity", accessorsCount == 0)
  }

  @Test
  fun tierPlannerDefaultsOmittedMetallicToZeroAndAvoidsFalseGlassWater() {
    val mats = JSONArray()
    val names = listOf(
      "OmittedMetalWall",
      "Fiberglass Insulation",
      "Waterproof Membrane",
      "Glazed Brick",
      "SatinWall",
      "Clear Glass",
      "Pool Water",
      "Bare Steel",
    )
    for (i in 0 until 12) {
      val name = names.getOrElse(i) { "Wall_$i" }
      val c = (0.2 + (i % 6) * 0.12).coerceIn(0.0, 1.0)
      val pbr = JSONObject()
        .put("baseColorFactor", JSONArray().put(c).put(0.7 - (i / 6) * 0.25).put(0.7).put(if (name == "Clear Glass") 0.35 else 1.0))
        .put("roughnessFactor", when (name) { "SatinWall" -> 0.42; "Bare Steel" -> 0.25; "Clear Glass" -> 0.08; else -> 0.85 })
      if (name == "Bare Steel") pbr.put("metallicFactor", 0.9)
      else if (name != "OmittedMetalWall") pbr.put("metallicFactor", 0.0)
      mats.put(
        JSONObject()
          .put("name", name)
          .put("pbrMetallicRoughness", pbr)
          .put("alphaMode", if (name == "Clear Glass") "BLEND" else "OPAQUE"),
      )
    }
    val refs = (0 until mats.length()).map { idx ->
      GlbMaterialTierPlanner.PrimRef(
        prim = JSONObject().put("material", idx),
        world = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f },
        hint = "Floor_01",
        srcMatIdx = idx,
        triCount = 100,
      )
    }
    val buckets = GlbMaterialTierPlanner.planBuckets(
      allRefs = refs,
      origMaterials = mats,
      imagesArr = null,
      texturesArr = null,
      bufferViews = JSONArray(),
      data = ByteBuffer.allocateDirect(4),
      binStart = 0,
      maxDrawCalls = 6,
    )
    fun bucketFor(matIdx: Int) = buckets.entries.first { it.value.refs.any { r -> r.srcMatIdx == matIdx } }
    assertTrue("Omitted metallicFactor must not go to TIER_METAL", !bucketFor(0).key.startsWith("TIER_METAL"))
    assertTrue("Fiberglass must not go to TIER_GLASS", !bucketFor(1).key.startsWith("TIER_GLASS"))
    assertTrue("Waterproof must not go to TIER_WATER", !bucketFor(2).key.startsWith("TIER_WATER"))
    assertTrue("Glazed Brick must not go to TIER_GLASS", !bucketFor(3).key.startsWith("TIER_GLASS"))
    val satinBucket = bucketFor(4)
    val satinMetal = satinBucket.value.matJson.getJSONObject("pbrMetallicRoughness").getDouble("metallicFactor")
    assertTrue("TIER_SATIN must keep metallicFactor == 0.0, got $satinMetal", satinMetal == 0.0)
    assertTrue("Clear Glass must go to TIER_GLASS", bucketFor(5).key.startsWith("TIER_GLASS"))
    assertTrue("Pool Water must go to TIER_WATER", bucketFor(6).key.startsWith("TIER_WATER"))
    assertTrue("Bare Steel must go to TIER_METAL", bucketFor(7).key.startsWith("TIER_METAL"))
  }

  @Test
  fun tierPlannerKeepsOmittedMetallicMrTexturedArchitectureOutOfMetalAndOutOfAtlas() {
    val mats = JSONArray()
    val textures = JSONArray()
    val refs = mutableListOf<GlbMaterialTierPlanner.PrimRef>()
    val identity = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)
    val dummyPrim = JSONObject().put("attributes", JSONObject().put("POSITION", 0))

    val names = listOf("Main room", "Floor", "Window.001", "Table wood", "ChromeFixture") +
      List(30) { i -> "PropItem_$i" }
    for ((idx, name) in names.withIndex()) {
      textures.put(JSONObject().put("source", idx))
      val pbr = JSONObject()
        .put("baseColorTexture", JSONObject().put("index", idx))
        .put("metallicRoughnessTexture", JSONObject().put("index", idx))
      // Omit metallicFactor intentionally, matching Blender glTF exports.
      mats.put(
        JSONObject()
          .put("name", name)
          .put("pbrMetallicRoughness", pbr)
          .put("alphaMode", "OPAQUE")
          .put("doubleSided", true),
      )
      val triCount = when (name) {
        "Main room" -> 6
        "ChromeFixture" -> 20
        else -> 400
      }
      refs.add(GlbMaterialTierPlanner.PrimRef(dummyPrim, identity, name, idx, triCount))
    }

    val buckets = GlbMaterialTierPlanner.planBuckets(
      allRefs = refs,
      origMaterials = mats,
      imagesArr = null,
      texturesArr = textures,
      bufferViews = JSONArray(),
      data = ByteBuffer.allocate(0),
      binStart = 0,
      maxDrawCalls = 16,
    )
    fun bucketFor(matIdx: Int) = buckets.entries.first { it.value.refs.any { r -> r.srcMatIdx == matIdx } }
    assertTrue("Main room with mrTex + omitted metallicFactor must NOT turn into TIER_METAL", !bucketFor(0).key.startsWith("TIER_METAL"))
    assertTrue("Floor with mrTex + omitted metallicFactor must NOT turn into TIER_METAL", !bucketFor(1).key.startsWith("TIER_METAL"))
    assertTrue("Window.001 with mrTex + omitted metallicFactor must NOT turn into TIER_METAL", !bucketFor(2).key.startsWith("TIER_METAL"))
    assertTrue("Table wood with mrTex + omitted metallicFactor must NOT turn into TIER_METAL", !bucketFor(3).key.startsWith("TIER_METAL"))
    assertTrue("ChromeFixture with mrTex + omitted metallicFactor should keep TIER_METAL", bucketFor(4).key.startsWith("TIER_METAL"))

    // Hero architectural slots (Main room, Floor, Window.001) should keep distinct non-folded texture buckets.
    assertTrue("Window.001 should preserve its texture slot", !bucketFor(2).value.bakeVertexColor)
    assertTrue("Floor should preserve its texture slot", !bucketFor(1).value.bakeVertexColor)
    assertTrue("Main room should preserve its texture slot", !bucketFor(0).value.bakeVertexColor)

    // Verify GlbTextureAtlas protects Floor / Window / Main room / Curtain while allowing generic props.
    val atlas = com.example.viewer_flutter.renderer.optimizer.GlbTextureAtlas
    assertTrue("Window.001 must be protected from atlas baking", atlas.isProtectedOpeningOrSlab("Window.001"))
    assertTrue("Floor must be protected from atlas baking", atlas.isProtectedOpeningOrSlab("Floor"))
    assertTrue("Main room must be protected from atlas baking", atlas.isProtectedOpeningOrSlab("Main room"))
    assertTrue("Ceiling must be protected from atlas baking", atlas.isProtectedOpeningOrSlab("Ceiling"))
    assertTrue("Curtain must be protected from atlas baking", atlas.isProtectedOpeningOrSlab("Curtains fabric.001"))
    assertTrue("Generic prop material should allow atlas packing", !atlas.isProtectedOpeningOrSlab("PropA"))
    assertTrue("Wood table material should allow atlas packing", !atlas.isProtectedOpeningOrSlab("Table wood"))
    assertTrue("Glazed Brick must not be misclassified as protected glass", !atlas.isProtectedOpeningOrSlab("Glazed Brick"))
  }
}
