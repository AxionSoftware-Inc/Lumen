package com.example.viewer_flutter

import org.junit.Assert.*
import org.junit.Test
import com.example.viewer_flutter.renderer.lighting.InteriorLightTransfer
import com.example.viewer_flutter.renderer.lighting.InteriorWindowPortalDetector

class InteriorLightTransferTest {
  private val window = InteriorWindowPortalDetector.WindowPortal(
    floatArrayOf(2f,0f,0f), floatArrayOf(-1f,0f,0f), floatArrayOf(0f,0f,1f), 2f,2f,4f,
  )

  private fun room(block: Boolean): InteriorLightTransfer {
    val transfer = InteriorLightTransfer()
    // Parallel diffuse patches at x=0 and x=3 with matching centroids.
    for (x in listOf(0f,3f)) {
      transfer.triangle(x,-0.3f,-0.3f, 0f,0.9f,0f, 0f,0f,0.9f,
        if (x == 0f) 1f else -1f,0f,0f, 0.81f,0.405f,0.8f,0.5f,0.25f)
    }
    if (block) transfer.triangle(1f,-3f,-3f, 0f,9f,0f, 0f,0f,9f,
      1f,0f,0f,81f,40.5f,0f,0f,0f)
    transfer.prepare()
    return transfer
  }

  @Test fun onlySunThroughTheOpeningContributes() {
    val t = room(false)
    val p = t.patches.first { it.x == 0f }
    assertTrue(t.sunVisible(p,1f,0f,0f,window))
    assertFalse(t.sunVisible(p,1f,1f,0f,window))
    assertFalse(t.sunVisible(p,-1f,0f,0f,window))
    assertTrue(t.sky(p,window) > 0f)
  }

  @Test fun opaqueDividerStopsSunSkyAndIndirectExchange() {
    val t = room(true)
    val p = t.patches.first { it.x == 0f }
    assertFalse(t.sunVisible(p,1f,0f,0f,window))
    assertEquals(0f,t.sky(p,window),0f)
    assertTrue(t.secondBounce(FloatArray(6) { 1f }).all { it == 0f })
  }

  @Test fun transferIsColoredAndDoesNotAccumulateAcrossRelighting() {
    val t = room(false)
    val light = floatArrayOf(1f,1f,1f,0f,0f,0f)
    val result = t.secondBounce(light)
    assertTrue(result[3] in 0f..0.8f && result[3] > result[4] && result[4] > result[5] && result[5] > 0f)
    assertTrue(t.secondBounce(FloatArray(6)).all { it == 0f })
    assertArrayEquals(result, t.secondBounce(light), 0f)
  }
}
