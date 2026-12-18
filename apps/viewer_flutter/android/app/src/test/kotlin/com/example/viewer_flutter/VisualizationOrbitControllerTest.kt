package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.viewport.VisualizationOrbitController
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

class VisualizationOrbitControllerTest {

  private fun projectXFromPose(
    eyeX: Double,
    eyeZ: Double,
    yaw: Double,
    pointX: Double,
    pointZ: Double,
  ): Double {
    // Camera right vector R = (sin(yaw), 0, -cos(yaw))
    val rx = sin(yaw)
    val rz = -cos(yaw)
    return (pointX - eyeX) * rx + (pointZ - eyeZ) * rz
  }

  @Test
  fun `exterior and interior share identical universal yaw orbit sign`() {
    // Both exterior and interior must apply the exact same positive yaw delta
    // when dragging horizontally right (deltaX > 0).
    val ext = VisualizationOrbitController().apply {
      configure(
        roomCenter = floatArrayOf(0f, 0f, 0f),
        initialYaw = PI / 2.0,
        initialPitch = 0.2,
        initialDistance = 10.0,
        minDist = 0.2,
        maxDist = 100.0,
        isExterior = true,
      )
    }
    val extBefore = ext.pose()
    val xBeforeExt = projectXFromPose(extBefore.x, extBefore.z, extBefore.yaw, 0.0, 4.0)
    ext.orbitBy(deltaX = 80f, deltaY = 0f)
    val extAfter = ext.pose()
    val xAfterExt = projectXFromPose(extAfter.x, extAfter.z, extAfter.yaw, 0.0, 4.0)
    assertTrue("Exterior front facade shifts RIGHT on rightward drag", xAfterExt > xBeforeExt)

    val interior = VisualizationOrbitController().apply {
      configure(
        roomCenter = floatArrayOf(0f, 0f, 0f),
        initialYaw = PI / 2.0,
        initialPitch = 0.0,
        initialDistance = 2.0,
        minDist = 0.15,
        maxDist = 100.0,
        isExterior = false,
      )
    }
    interior.orbitBy(deltaX = 80f, deltaY = 0f)
    assertEquals(ext.yaw, interior.yaw, 1e-6)
  }

  @Test
  fun `invertHorizontal and sensitivityMultiplier apply consistently`() {
    val controller = VisualizationOrbitController().apply {
      configure(floatArrayOf(0f, 0f, 0f), 0.0, 0.2, 5.0, 0.2, 50.0, isExterior = true)
    }
    controller.sensitivityMultiplier = 2.0
    controller.orbitBy(deltaX = 100f, deltaY = 0f)
    val normalDelta = controller.yaw

    controller.yaw = 0.0
    controller.invertHorizontal = true
    controller.orbitBy(deltaX = 100f, deltaY = 0f)
    assertEquals(-normalDelta, controller.yaw, 1e-6)
  }

  @Test
  fun `invertZoom flips pinch distance change and freeOrbit expands pitch`() {
    val c = VisualizationOrbitController().apply {
      configure(floatArrayOf(0f, 2f, 0f), 0.0, 0.0, 10.0, 0.2, 100.0, floorY = 0f, isExterior = true)
    }
    c.invertZoom = false
    c.panAndZoom(100f, 100f, 100f, 100f, 1000, 1000, zoomRatio = 0.8f)
    assertEquals(8.0, c.distance, 1e-4)

    c.invertZoom = true
    c.panAndZoom(100f, 100f, 100f, 100f, 1000, 1000, zoomRatio = 0.8f)
    assertEquals(10.0, c.distance, 1e-4)

    c.freeOrbit = true
    c.orbitBy(0f, -1000f)
    assertTrue("freeOrbit should allow steep upward pitch beyond -0.75", c.pitch < -1.0)
  }

  @Test
  fun `orbitInertiaCoastsSmoothlyAndStopsCleanly`() {
    val c = VisualizationOrbitController().apply {
      configure(floatArrayOf(0f, 0f, 0f), 0.0, 0.25, 10.0, 0.2, 100.0, isExterior = true)
    }
    c.recordOrbitVelocity(deltaX = 48f, deltaY = 0f, dtSeconds = 0.016)
    c.recordOrbitVelocity(deltaX = 48f, deltaY = 0f, dtSeconds = 0.016)
    assertTrue("Controller should enter coasting state after active drag velocity", c.isCoasting)

    val yawAfterDrag = c.yaw
    assertTrue("stepInertia should advance yaw", c.stepInertia(0.016))
    val yawStep1 = c.yaw
    assertTrue("Yaw should advance in drag direction during coasting", yawStep1 > yawAfterDrag)

    for (i in 0 until 80) {
      c.stepInertia(0.03)
    }
    assertTrue("Inertia should naturally damp to stop", !c.isCoasting)

    c.recordOrbitVelocity(deltaX = 40f, deltaY = 0f, dtSeconds = 0.016)
    c.stopInertia()
    assertTrue("stopInertia must clear coasting immediately", !c.isCoasting)
  }

  @Test
  fun `panAndZoomScalesAccuratelyWithCustomFov`() {
    val narrow = VisualizationOrbitController().apply {
      configure(floatArrayOf(0f, 0f, 0f), 0.0, 0.0, 10.0, 0.2, 100.0, isExterior = true)
    }
    val wide = VisualizationOrbitController().apply {
      configure(floatArrayOf(0f, 0f, 0f), 0.0, 0.0, 10.0, 0.2, 100.0, isExterior = true)
    }
    narrow.panAndZoom(100f, 500f, 200f, 500f, 1000, 1000, zoomRatio = 1f, fovDegrees = 35.0)
    wide.panAndZoom(100f, 500f, 200f, 500f, 1000, 1000, zoomRatio = 1f, fovDegrees = 75.0)
    assertTrue(
      "Wider FOV should pan farther in world units for same screen drag (wide=${kotlin.math.abs(wide.panZ)} narrow=${kotlin.math.abs(narrow.panZ)})",
      kotlin.math.abs(wide.panZ) > kotlin.math.abs(narrow.panZ) * 2.0,
    )
  }
}
