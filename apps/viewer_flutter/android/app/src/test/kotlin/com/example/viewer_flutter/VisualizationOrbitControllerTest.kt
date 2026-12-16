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
  fun `exterior and interior drag-right keep direct manipulation polarity`() {
    // Exterior: building center at origin, eye 10m in front -> front face at z=+4 (D=6 < d=10).
    // Dragging finger right (deltaX > 0) must move the front face RIGHT (+screenX).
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
    assertTrue("Exterior front facade should shift RIGHT on rightward drag", xAfterExt > xBeforeExt)

    // Interior: camera inside room looking across pivot (d=2) at wall z=-4 (D=6 > d=2).
    // Dragging finger right (deltaX > 0) must ALSO shift the wall RIGHT (+screenX).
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
    val intBefore = interior.pose()
    val xBeforeInt = projectXFromPose(intBefore.x, intBefore.z, intBefore.yaw, 0.0, -4.0)
    interior.orbitBy(deltaX = 80f, deltaY = 0f)
    val intAfter = interior.pose()
    val xAfterInt = projectXFromPose(intAfter.x, intAfter.z, intAfter.yaw, 0.0, -4.0)
    assertTrue("Interior wall should shift RIGHT on rightward drag", xAfterInt > xBeforeInt)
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
}
