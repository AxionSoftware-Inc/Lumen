package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import com.example.viewer_flutter.renderer.materials.MaterialFinish
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MaterialGlbBoundsHitAndFinishTest {
  @Test
  fun multiPrimitiveHitUsesLocalBoundsAndSelectsAccurateSlot() {
    val packer = GlbBinaryPacker()
    val norm = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f)
    val uv = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f)
    val uniqueSrc = intArrayOf(0, 1, 2)
    val idx = intArrayOf(0, 1, 2)

    val primA = packer.packMeshPrimitive(
      floatArrayOf(0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f, 0f),
      norm,
      uv,
      uniqueSrc,
      3,
      idx,
      3,
      0,
    )
    val primB = packer.packMeshPrimitive(
      floatArrayOf(10f, 0f, 0f, 11f, 0f, 0f, 10f, 1f, 0f),
      norm,
      uv,
      uniqueSrc,
      3,
      idx,
      3,
      1,
    )

    val meshes = JSONArray().put(
      JSONObject()
        .put("name", "WallMultiMat")
        .put("primitives", JSONArray().put(primA).put(primB)),
    )
    val nodes = JSONArray().put(
      JSONObject().put("name", "WallNode").put("mesh", 0),
    )
    val materials = JSONArray()
      .put(JSONObject().put("name", "Plaster"))
      .put(JSONObject().put("name", "Oak"))
    val root = JSONObject()
      .put("asset", JSONObject().put("version", "2.0"))
      .put("materials", materials)

    val glb = packer.finalizeGlb(root, meshes, nodes, JSONArray().put(0))
    val layout = VisualizationGlbMaterials.read(glb)
    assertNotNull(layout)
    val primitives = layout!!.primitives("WallNode", listOf("Plaster", "Oak"))
    assertNotNull(primitives)
    assertEquals(2, primitives!!.size)

    val hitAOrigin = floatArrayOf(0.25f, 0.25f, 2.0f, 1.0f)
    val hitDir = floatArrayOf(0f, 0f, -1.0f, 0.0f)
    val depthA = layout.hit(primitives[0], hitAOrigin, hitDir, 2.0f)
    assertNotNull(depthA)
    assertEquals(2.0f, depthA!!, 1e-4f)
    assertNull(layout.hit(primitives[1], hitAOrigin, hitDir, 2.0f))

    val hitBOrigin = floatArrayOf(10.25f, 0.25f, 3.0f, 1.0f)
    assertNull(layout.hit(primitives[0], hitBOrigin, hitDir, 3.0f))
    val depthB = layout.hit(primitives[1], hitBOrigin, hitDir, 3.0f)
    assertNotNull(depthB)
    assertEquals(3.0f, depthB!!, 1e-4f)
  }

  @Test
  fun materialFinishSanitizesBoundsAndDetectsEqualityForInPlaceUpdates() {
    val sanitized = MaterialFinish.from(
      scale = 99.0,
      relief = Double.NaN,
      roughness = -1.0,
      wear = 0.35,
      dirt = 2.0,
    )
    assertEquals(4f, sanitized.scale, 1e-6f)
    assertEquals(1f, sanitized.relief, 1e-6f)
    assertEquals(-0.4f, sanitized.roughness, 1e-6f)
    assertEquals(0.35f, sanitized.wear, 1e-6f)
    assertEquals(1f, sanitized.dirt, 1e-6f)
    assertEquals(sanitized, MaterialFinish.from(4.0, 1.0, -0.4, 0.35, 1.0))
  }

  @Test
  fun uvDensityDetectsConformalVsSkewedAndMaxTEarlyOutWorks() {
    val packer = GlbBinaryPacker()
    val norm = floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f)
    val uniqueSrc = intArrayOf(0, 1, 2)
    val idx = intArrayOf(0, 1, 2)

    // 1x1m triangle with conformal 1 UV/m coordinates
    val conformalPrim = packer.packMeshPrimitive(
      floatArrayOf(0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f, 0f),
      norm,
      floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f),
      uniqueSrc,
      3,
      idx,
      3,
      0,
    )
    // 1x1m triangle with heavily skewed UVs (aspect 160:1)
    val skewedPrim = packer.packMeshPrimitive(
      floatArrayOf(5f, 0f, 0f, 6f, 0f, 0f, 5f, 1f, 0f),
      norm,
      floatArrayOf(0f, 0f, 8f, 0f, 0f, 0.05f),
      uniqueSrc,
      3,
      idx,
      3,
      1,
    )

    val meshes = JSONArray().put(
      JSONObject()
        .put("name", "FurnitureMesh")
        .put("primitives", JSONArray().put(conformalPrim).put(skewedPrim)),
    )
    val nodes = JSONArray().put(
      JSONObject().put("name", "ChairNode").put("mesh", 0),
    )
    val materials = JSONArray()
      .put(JSONObject().put("name", "SeatFabric"))
      .put(JSONObject().put("name", "\"StretchWall\""))
    val root = JSONObject()
      .put("asset", JSONObject().put("version", "2.0"))
      .put("materials", materials)

    val glb = packer.finalizeGlb(root, meshes, nodes, JSONArray().put(0))
    val layout = VisualizationGlbMaterials.read(glb)!!
    val primitives = layout.primitives("ChairNode", listOf("SeatFabric", "\"StretchWall\""))!!

    val confDensity = primitives[0].uvDensity
    assertNotNull(confDensity)
    assertTrue(confDensity!!.conformal)
    assertEquals(1.0f, confDensity.uvPerMeterU, 1e-3f)
    assertEquals(1.0f, confDensity.uvPerMeterV, 1e-3f)

    val skewDensity = primitives[1].uvDensity
    assertNotNull(skewDensity)
    assertFalse(skewDensity!!.conformal)

    assertEquals(0, layout.materialId("SeatFabric"))
    assertEquals(1, layout.materialId("StretchWall"))

    val rayOrigin = floatArrayOf(0.25f, 0.25f, 2.0f, 1.0f)
    val rayDir = floatArrayOf(0f, 0f, -1.0f, 0.0f)
    assertNull(layout.hit(primitives[0], rayOrigin, rayDir, Float.POSITIVE_INFINITY, maxT = 1.5f))
    val hit = layout.hit(primitives[0], rayOrigin, rayDir, Float.POSITIVE_INFINITY, maxT = 2.5f)
    assertEquals(2.0f, hit!!, 1e-4f)
  }

  @Test
  fun bvhRayHitSelectsFrontmostTriangleAndPrunesMissesOnDenseMesh() {
    val packer = GlbBinaryPacker()
    val cols = 8
    val rows = 8
    val planeCount = 2 // 8 * 8 * 2 = 128 triangles (> 96 BVH threshold)
    val totalTris = cols * rows * planeCount
    val vertCount = totalTris * 3
    val pos = FloatArray(vertCount * 3)
    val norm = FloatArray(vertCount * 3)
    val uv = FloatArray(vertCount * 2)
    val uniqueSrc = IntArray(vertCount) { it }
    val idx = IntArray(vertCount) { it }

    var tri = 0
    for (plane in 0 until planeCount) {
      val z = if (plane == 0) -1.5f else 0.5f // plane 1 is closer to z = 4.0f
      for (r in 0 until rows) {
        for (c in 0 until cols) {
          val x0 = c.toFloat()
          val y0 = r.toFloat()
          val vBase = tri * 3
          val pBase = vBase * 3
          val uBase = vBase * 2
          pos[pBase] = x0; pos[pBase + 1] = y0; pos[pBase + 2] = z
          pos[pBase + 3] = x0 + 0.9f; pos[pBase + 4] = y0; pos[pBase + 5] = z
          pos[pBase + 6] = x0; pos[pBase + 7] = y0 + 0.9f; pos[pBase + 8] = z
          for (k in 0 until 3) {
            norm[pBase + k * 3 + 2] = 1f
          }
          uv[uBase] = 0f; uv[uBase + 1] = 0f
          uv[uBase + 2] = 1f; uv[uBase + 3] = 0f
          uv[uBase + 4] = 0f; uv[uBase + 5] = 1f
          tri++
        }
      }
    }

    val prim = packer.packMeshPrimitive(pos, norm, uv, uniqueSrc, vertCount, idx, vertCount, 0)
    val meshes = JSONArray().put(
      JSONObject()
        .put("name", "DenseMesh")
        .put("primitives", JSONArray().put(prim)),
    )
    val nodes = JSONArray().put(
      JSONObject().put("name", "DenseNode").put("mesh", 0),
    )
    val root = JSONObject()
      .put("asset", JSONObject().put("version", "2.0"))
      .put("materials", JSONArray().put(JSONObject().put("name", "Oak")))

    val glb = packer.finalizeGlb(root, meshes, nodes, JSONArray().put(0))
    val layout = VisualizationGlbMaterials.read(glb)!!
    val primitive = layout.primitives("DenseNode", listOf("Oak"))!!.single()

    val rayDir = floatArrayOf(0f, 0f, -1f, 0f)
    // Pure CPU raycast (depth = POSITIVE_INFINITY) hits front plane z = 0.5f => depth = 3.5f
    val hitDepth = layout.hit(primitive, floatArrayOf(5.2f, 4.2f, 4.0f, 1f), rayDir, Float.POSITIVE_INFINITY)
    assertNotNull(hitDepth)
    assertEquals(3.5f, hitDepth!!, 1e-4f)

    // Depth-guided match still picks requested back plane (z = -1.5f => depth = 5.5f)
    val depthGuided = layout.hit(primitive, floatArrayOf(5.2f, 4.2f, 4.0f, 1f), rayDir, 5.4f)
    assertNotNull(depthGuided)
    assertEquals(5.5f, depthGuided!!, 1e-4f)

    // Respects maxT early rejection before front plane
    assertNull(layout.hit(primitive, floatArrayOf(5.2f, 4.2f, 4.0f, 1f), rayDir, Float.POSITIVE_INFINITY, maxT = 3.0f))

    // Misses inside grid gap (0.95, 0.95 is outside each 0.9 right triangle)
    assertNull(layout.hit(primitive, floatArrayOf(2.8f, 2.8f, 4.0f, 1f), rayDir, Float.POSITIVE_INFINITY))
  }
}
