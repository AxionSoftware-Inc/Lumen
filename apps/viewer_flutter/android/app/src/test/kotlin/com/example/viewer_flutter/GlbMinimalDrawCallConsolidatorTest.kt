package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import com.example.viewer_flutter.renderer.optimizer.ExteriorHlodBuilder
import com.example.viewer_flutter.renderer.optimizer.GlbDrawCallConsolidator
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
              .put("baseColorFactor", JSONArray().put((m % 7) / 6.0).put(((m * 3) % 7) / 6.0).put(0.7).put(if (isGlass) 0.35 else 1.0))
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
}
