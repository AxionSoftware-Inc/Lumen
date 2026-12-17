package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import com.example.viewer_flutter.renderer.geometry.VisualizationGlbBatcher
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

    val outGlb = VisualizationGlbBatcher.mergeByMaterialIfBeneficial(srcGlb, maxDrawCalls = 30)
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
}
