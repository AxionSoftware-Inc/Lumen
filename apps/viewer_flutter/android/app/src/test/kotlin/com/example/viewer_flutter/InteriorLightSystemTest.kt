package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import com.example.viewer_flutter.renderer.contracts.InteriorLightSpec
import com.example.viewer_flutter.renderer.optimizer.GlbDrawCallConsolidator
import com.example.viewer_flutter.renderer.optimizer.InteriorLightExtractor
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class InteriorLightSystemTest {
  @Test
  fun extractsAndPreservesLightsThroughDrawCallConsolidation() {
    val packer = GlbBinaryPacker()
    val meshes = JSONArray()
    val nodes = JSONArray()
    val sceneNodes = JSONArray()
    val materials = JSONArray()

    val pos = floatArrayOf(0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f, 0f)
    val norm = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f)
    val uv = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f)
    val uniqueSrc = intArrayOf(0, 1, 2)
    val idx = intArrayOf(0, 1, 2)

    for (m in 0 until 40) {
      materials.put(
        JSONObject()
          .put("name", "WallMat_$m")
          .put(
            "pbrMetallicRoughness",
            JSONObject()
              .put("baseColorFactor", JSONArray().put((m % 7) / 6.0).put(0.8).put(0.8).put(1.0))
              .put("roughnessFactor", 0.8),
          ),
      )
      val prim = packer.packMeshPrimitive(pos, norm, uv, uniqueSrc, 3, idx, 3, m)
      val mIdx = meshes.length()
      meshes.put(JSONObject().put("primitives", JSONArray().put(prim)))
      val nIdx = nodes.length()
      nodes.put(
        JSONObject()
          .put("name", "Wall_$m")
          .put("mesh", mIdx)
          .put("translation", JSONArray().put(m * 1.2).put(0.0).put(0.0)),
      )
      sceneNodes.put(nIdx)
    }

    val lightNodeIdx = nodes.length()
    nodes.put(
      JSONObject()
        .put("name", "Ceiling_Downlight_01")
        .put("translation", JSONArray().put(1.5).put(2.75).put(0.8))
        .put("extensions", JSONObject().put("KHR_lights_punctual", JSONObject().put("light", 0))),
    )
    sceneNodes.put(lightNodeIdx)

    val lumenLights = JSONArray().put(
      JSONObject()
        .put("id", "revit_chandelier_1")
        .put("name", "Living_Chandelier")
        .put("source", "revit")
        .put("type", "point")
        .put("category", "chandelier")
        .put("position", JSONArray().put(0.0).put(2.45).put(0.0))
        .put("direction", JSONArray().put(0.0).put(-1.0).put(0.0))
        .put("kelvin", 2850)
        .put("lumens", 2200.0)
        .put("castShadows", true),
    )

    val root = JSONObject()
      .put("asset", JSONObject().put("version", "2.0"))
      .put("materials", materials)
      .put("extensionsUsed", JSONArray().put("KHR_lights_punctual"))
      .put(
        "extensions",
        JSONObject().put(
          "KHR_lights_punctual",
          JSONObject().put(
            "lights",
            JSONArray().put(
              JSONObject()
                .put("name", "RecessedDownlight")
                .put("type", "spot")
                .put("intensity", 1200.0)
                .put("color", JSONArray().put(1.0).put(0.92).put(0.80))
                .put("spot", JSONObject().put("innerConeAngle", 0.25).put("outerConeAngle", 0.72)),
            ),
          ),
        ),
      )
      .put("extras", JSONObject().put("lumenLights", lumenLights))

    val glb = packer.finalizeGlb(root, meshes, nodes, sceneNodes)
    val initialLights = InteriorLightExtractor.extractFromGlb(glb)
    assertEquals(2, initialLights.size)
    assertTrue(initialLights.any { it.category == "chandelier" && it.name == "Living_Chandelier" })
    assertTrue(initialLights.any { it.category == "downlight" && it.type == "spot" })

    val consolidatedGlb = GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(
      source = glb,
      maxDrawCalls = 10,
      enableHybridInstancing = false,
    )
    val afterLights = InteriorLightExtractor.extractFromGlb(consolidatedGlb)
    assertEquals(2, afterLights.size)
    assertEquals(setOf("chandelier", "downlight"), afterLights.map { it.category }.toSet())
  }

  @Test
  fun serializesAndInfersCategoriesAccurately() {
    val specs = listOf(
      InteriorLightSpec(
        id = "l1",
        name = "Kitchen_Pendant_01",
        source = "blender",
        type = "spot",
        category = InteriorLightExtractor.inferCategory("Kitchen_Pendant_01", "spot", 2.1f, 0.9f),
        x = 1.0f, y = 2.1f, z = -0.5f,
        dx = 0f, dy = -1f, dz = 0f,
        r = 1f, g = 0.85f, b = 0.68f,
        kelvin = 3000, lumens = 1200f, range = 6f,
        innerConeRad = 0.22f, outerConeRad = 0.65f,
        castShadows = true,
      ),
    )
    val json = InteriorLightExtractor.serialize(specs)
    val parsed = InteriorLightExtractor.parseLumenLightsJson(json)
    assertEquals(1, parsed.size)
    assertEquals("pendant", parsed[0].category)
    assertEquals("Kitchen_Pendant_01", parsed[0].name)

    val warmRgb = InteriorLightExtractor.kelvinToLinearRgb(2700)
    val coolRgb = InteriorLightExtractor.kelvinToLinearRgb(6500)
    assertTrue(warmRgb[0] > warmRgb[2])
    assertTrue(coolRgb[2] >= coolRgb[0] * 0.9f)

    val opts = ShadowSystemModule.buildInteriorFixtureShadowOptions(6.5f)
    assertEquals(512, opts.mapSize)
    assertTrue(opts.stable)
    assertEquals(1, opts.shadowCascades)

    val heroOpts = ShadowSystemModule.buildInteriorFixtureShadowOptions(6.5f, isHero = true)
    assertEquals(1024, heroOpts.mapSize)
    assertTrue(heroOpts.shadowBulbRadius < opts.shadowBulbRadius)
  }
}
