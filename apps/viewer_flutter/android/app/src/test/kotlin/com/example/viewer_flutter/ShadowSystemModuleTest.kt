package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ShadowSystemModuleTest {
  @Test
  fun softShadowSpecUsesPcfInMotionAndDpcfAtRest() {
    val motionSpec = ShadowSystemModule.resolveSoftShadowSpec(
      contactHardening = true,
      isExterior = false,
      studioQuality = 0,
      motionTier = true,
    )
    assertFalse(motionSpec.useDpcf)

    val settledInterior = ShadowSystemModule.resolveSoftShadowSpec(
      contactHardening = true,
      isExterior = false,
      studioQuality = 0,
      motionTier = false,
    )
    assertTrue(settledInterior.useDpcf)
    assertEquals(0.92f, settledInterior.penumbraScale, 1e-5f)

    val studioInterior = ShadowSystemModule.resolveSoftShadowSpec(
      contactHardening = true,
      isExterior = false,
      studioQuality = 2,
      motionTier = true,
    )
    assertTrue(studioInterior.useDpcf)
    assertEquals(2.65f, studioInterior.penumbraRatioScale, 1e-5f)
  }

  @Test
  fun sunAndWindowSpecsKeepStableTexelsAndAppropriateBiases() {
    val interiorSun = ShadowSystemModule.resolveSunShadowSpec(
      isExterior = false,
      baseSceneDistance = 5.0,
      motion = false,
      resolution = 512,
      cascades = 1,
    )
    assertTrue(interiorSun.stable)
    assertEquals(512, interiorSun.mapSize)
    assertEquals(16.0f, interiorSun.shadowFar, 1e-5f)
    assertEquals(0.16f, interiorSun.normalBias, 1e-5f)

    val exteriorSun = ShadowSystemModule.resolveSunShadowSpec(
      isExterior = true,
      baseSceneDistance = 40.0,
      motion = false,
      resolution = 1024,
      cascades = 2,
    )
    assertTrue(exteriorSun.stable)
    assertEquals(80.0f, exteriorSun.shadowFar, 1e-4f)
    assertEquals(2, exteriorSun.cascades)
    assertTrue(exteriorSun.blurWidth > 4.0f)

    val windowSpec = ShadowSystemModule.resolveWindowPortalShadowSpec(clampedHoriz = 9.0f)
    assertTrue(windowSpec.stable)
    assertEquals(512, windowSpec.mapSize)
    assertEquals(18.0f, windowSpec.shadowFarHint, 1e-5f)
  }

  @Test
  fun ssctSpecIsInteriorOnlyAndHaltsDuringMotion() {
    val exterior = ShadowSystemModule.resolveSsctSpec(
      aoEnabled = true,
      sceneDistance = 25.0,
      isExterior = true,
      motionTier = false,
      studioQuality = 0,
    )
    assertFalse(exterior.enabled)

    val interiorDrag = ShadowSystemModule.resolveSsctSpec(
      aoEnabled = true,
      sceneDistance = 5.0,
      isExterior = false,
      motionTier = true,
      studioQuality = 0,
    )
    assertFalse(interiorDrag.enabled)

    val interiorSettled = ShadowSystemModule.resolveSsctSpec(
      aoEnabled = true,
      sceneDistance = 5.0,
      isExterior = false,
      motionTier = false,
      studioQuality = 0,
    )
    assertTrue(interiorSettled.enabled)
    assertEquals(3, interiorSettled.sampleCount)
  }
}
