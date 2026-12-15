package com.example.viewer_flutter

import android.os.PowerManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import com.example.viewer_flutter.renderer.export.VisualizationVideoExportPolicy

class VisualizationVideoExportPolicyTest {
  @Test
  fun `presentation timestamps stay on a 30 FPS timeline`() {
    assertEquals(0L, VisualizationVideoExportPolicy.timestampNs(0))
    assertEquals(1_000_000_000L, VisualizationVideoExportPolicy.timestampNs(30))
    assertEquals(30_000_000_000L, VisualizationVideoExportPolicy.timestampNs(900))
  }

  @Test
  fun `larger or warmer exports spend more time between submissions`() {
    val policy = VisualizationVideoExportPolicy
    val cool = policy.cadenceMs(1920, true, PowerManager.THERMAL_STATUS_NONE)
    assertTrue(policy.cadenceMs(3840, true, PowerManager.THERMAL_STATUS_NONE) > cool)
    assertTrue(policy.cadenceMs(1920, false, PowerManager.THERMAL_STATUS_NONE) > cool)
    assertTrue(policy.cadenceMs(1920, true, PowerManager.THERMAL_STATUS_MODERATE) > cool)
    assertFalse(policy.shouldPause(PowerManager.THERMAL_STATUS_MODERATE))
    assertTrue(policy.shouldPause(PowerManager.THERMAL_STATUS_SEVERE))
    assertFalse(policy.shouldAbort(PowerManager.THERMAL_STATUS_SEVERE))
    assertTrue(policy.shouldAbort(PowerManager.THERMAL_STATUS_CRITICAL))
  }
}
