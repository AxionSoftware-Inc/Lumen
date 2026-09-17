package com.example.viewer_flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RenderSceneEdgeGeometryTest {
  @Test
  fun adaptiveWidthOnlyGrowsSubPixelSemanticEdges() {
    val wallAtModelScale = RenderSceneEdgeGeometry.adaptiveRadiusScale(
      edgeKind = "wall",
      radiusScale = 1.0,
      pixelsPerMeter = 200.0,
    )
    val wallAtFarScale = RenderSceneEdgeGeometry.adaptiveRadiusScale(
      edgeKind = "wall",
      radiusScale = 1.0,
      pixelsPerMeter = 2.0,
    )

    assertEquals(1.0, wallAtModelScale, 1.0e-9)
    assertTrue(wallAtFarScale > wallAtModelScale)
    assertTrue(wallAtFarScale <= 64.0)
  }

  @Test
  fun invalidCameraScaleLeavesAuthoredWidthUnchanged() {
    assertEquals(
      2.0,
      RenderSceneEdgeGeometry.adaptiveRadiusScale("floor", 2.0, 0.0),
      1.0e-9,
    )
    assertEquals(
      2.0,
      RenderSceneEdgeGeometry.adaptiveRadiusScale("floor", 2.0, Double.NaN),
      1.0e-9,
    )
  }
}
