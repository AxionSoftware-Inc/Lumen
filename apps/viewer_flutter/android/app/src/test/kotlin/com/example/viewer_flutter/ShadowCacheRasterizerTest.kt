package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.lighting.InteriorWindowPortalDetector
import com.example.viewer_flutter.renderer.shadows.ShadowCacheRasterizer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ShadowCacheRasterizerTest {
  @Test
  fun resolvesSecondaryPortalAndFixtureSourcesWithoutDirectSun() {
    val portals = listOf(
      InteriorWindowPortalDetector.WindowPortal(
        center = floatArrayOf(-5f, 2.5f, 1.5f),
        inwardNormal = floatArrayOf(0.8f, 0f, -0.6f),
        tangentRight = floatArrayOf(0.6f, 0f, 0.8f),
        width = 2.0f,
        height = 2.5f,
        area = 5.0f,
        skyVisibility = 1.0f,
      ),
      InteriorWindowPortalDetector.WindowPortal(
        center = floatArrayOf(0f, 2.5f, -4.0f),
        inwardNormal = floatArrayOf(0f, 0f, 1f),
        tangentRight = floatArrayOf(1f, 0f, 0f),
        width = 3.0f,
        height = 2.5f,
        area = 7.5f,
        skyVisibility = 0.8f,
      ),
    )
    val fixtures = listOf(
      floatArrayOf(0f, 3.2f, 0f),
      floatArrayOf(0.2f, 3.2f, 0.1f),
      floatArrayOf(4.0f, 3.1f, 0f),
    )
    val (dirs, radials) = ShadowCacheRasterizer.resolveSecondarySources(
      dominantLightDir = floatArrayOf(0.7f, -0.5f, -0.5f),
      roomCenter = floatArrayOf(0f, 2.2f, 0f),
      portals = portals,
      fixturePositions = fixtures,
      sunStrength = 0.0f,
      skyStrength = 0.9f,
      preset = "evening",
      floorY = 1.0f,
    )
    assertTrue("Expected secondary portal directional sources", dirs.isNotEmpty())
    assertEquals("Expected 2 clustered ceiling fixtures", 2, radials.size)
    assertTrue(dirs.all { it.weight > 0.15f && it.projX.isFinite() && it.projZ.isFinite() })
  }

  @Test
  fun rasterTriangleBlurAndMaskErosionPreserveCleanEdges() {
    val size = 32
    val mask = FloatArray(size * size)
    val shadow = FloatArray(size * size)
    val scratch = FloatArray(size * size)

    // Stamp an interior disc/triangle away from corners.
    ShadowCacheRasterizer.rasterTriangle(mask, size, 8f, 8f, 24f, 8f, 16f, 24f, 1f)
    ShadowCacheRasterizer.erodeBinaryMask(mask, scratch, size, radius = 1)
    assertEquals(0f, mask[0], 0f)
    assertEquals(0f, mask[size - 1], 0f)
    assertTrue(mask[14 * size + 16] > 0.5f)

    ShadowCacheRasterizer.rasterTriangle(shadow, size, 12f, 12f, 20f, 12f, 16f, 18f, 0.8f)
    ShadowCacheRasterizer.blurSquare(shadow, scratch, size, radius = 2, passes = 2)
    val centerVal = ShadowCacheRasterizer.sampleBilinear(shadow, size, 0.5f, 0.45f)
    assertTrue("Blurred shadow center should be soft and positive, got $centerVal", centerVal in 0.05f..0.8f)
  }
}
