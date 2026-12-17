package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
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
}
