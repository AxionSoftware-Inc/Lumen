package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.contracts.ShadowContracts
import com.example.viewer_flutter.renderer.shadows.ShadowCasterLodPolicy
import com.example.viewer_flutter.renderer.shadows.ShadowProxyOptimizer
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule.RealtimeShadowCaster
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule.ShadowSceneContext
import com.google.android.filament.Box
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ShadowSystemModuleTest {
  @Test
  fun softShadowSpecUsesPcfForExteriorMotionAndContinuousDpcfForInteriors() {
    val exteriorMotion = ShadowSystemModule.resolveSoftShadowSpec(
      contactHardening = true,
      isExterior = true,
      studioQuality = 0,
      motionTier = true,
    )
    assertFalse(exteriorMotion.useDpcf)

    val interiorMotion = ShadowSystemModule.resolveSoftShadowSpec(
      contactHardening = true,
      isExterior = false,
      studioQuality = 0,
      motionTier = true,
    )
    assertTrue(interiorMotion.useDpcf)
    assertEquals(0.92f, interiorMotion.penumbraScale, 1e-5f)

    val settledInterior = ShadowSystemModule.resolveSoftShadowSpec(
      contactHardening = true,
      isExterior = false,
      studioQuality = 0,
      motionTier = false,
    )
    assertTrue(settledInterior.useDpcf)
    assertEquals(0.92f, settledInterior.penumbraScale, 1e-5f)

    val sunlessPortal = ShadowSystemModule.resolveSoftShadowSpec(
      contactHardening = true,
      isExterior = false,
      studioQuality = 0,
      motionTier = false,
      sunlessPortal = true,
    )
    assertTrue(sunlessPortal.useDpcf)
    assertTrue(sunlessPortal.penumbraScale > settledInterior.penumbraScale)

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
      resolution = 1024,
      cascades = 2,
    )
    assertTrue(interiorSun.stable)
    assertEquals(1024, interiorSun.mapSize)
    assertEquals(2, interiorSun.cascades)
    assertEquals(12.5f, interiorSun.shadowFar, 1e-5f)
    assertTrue("Interior sun normalBias must stay tight (${interiorSun.normalBias})", interiorSun.normalBias <= 0.035f)
    assertTrue("Interior sun bulbRadius must cast crisp mullion/furniture shadows (${interiorSun.shadowBulbRadius})", interiorSun.shadowBulbRadius <= 0.04f)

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
    assertEquals(1024, windowSpec.mapSize)
    assertEquals(21.6f, windowSpec.shadowFarHint, 1e-5f)
    assertEquals(0.25f, windowSpec.shadowNearHint, 1e-5f)
    assertTrue(windowSpec.normalBias <= 0.015f)
    assertTrue("Overcast sky portal must cast soft area penumbra (${windowSpec.shadowBulbRadius})", windowSpec.shadowBulbRadius in 0.045f..0.080f)
  }

  @Test
  fun interiorFixtureShadowSpecDifferentiatesSoftnessAndResolutionByCategory() {
    val spot = ShadowSystemModule.resolveInteriorFixtureShadowSpec("spotlight", 6.5f, isHero = false)
    val downlight = ShadowSystemModule.resolveInteriorFixtureShadowSpec("downlight", 6.5f, isHero = false)
    val sconce = ShadowSystemModule.resolveInteriorFixtureShadowSpec("sconce", 6.5f, isHero = false)
    val tableLamp = ShadowSystemModule.resolveInteriorFixtureShadowSpec("table_lamp", 6.5f, isHero = false)
    val floorLamp = ShadowSystemModule.resolveInteriorFixtureShadowSpec("floor_lamp", 6.5f, isHero = false)
    val pendant = ShadowSystemModule.resolveInteriorFixtureShadowSpec("pendant", 6.5f, isHero = false)
    val chandelier = ShadowSystemModule.resolveInteriorFixtureShadowSpec("chandelier", 6.5f, isHero = false)
    val linear = ShadowSystemModule.resolveInteriorFixtureShadowSpec("linear", 6.5f, isHero = false)

    assertTrue(spot.shadowBulbRadius < downlight.shadowBulbRadius)
    assertTrue(downlight.shadowBulbRadius < sconce.shadowBulbRadius)
    assertTrue(sconce.shadowBulbRadius < tableLamp.shadowBulbRadius)
    assertTrue(tableLamp.shadowBulbRadius < floorLamp.shadowBulbRadius)
    assertTrue(floorLamp.shadowBulbRadius < pendant.shadowBulbRadius)
    assertTrue(pendant.shadowBulbRadius < chandelier.shadowBulbRadius)
    assertTrue(chandelier.shadowBulbRadius < linear.shadowBulbRadius)

    assertTrue(tableLamp.shadowNearHint < pendant.shadowNearHint)
    assertEquals(512, pendant.mapSize)
    assertEquals(512, linear.mapSize)

    val heroSpot = ShadowSystemModule.resolveInteriorFixtureShadowSpec("spotlight", 6.5f, isHero = true)
    val heroChandelier = ShadowSystemModule.resolveInteriorFixtureShadowSpec("chandelier", 6.5f, isHero = true)
    val heroLinear = ShadowSystemModule.resolveInteriorFixtureShadowSpec("linear", 6.5f, isHero = true)
    assertEquals(1024, heroSpot.mapSize)
    assertEquals(1024, heroChandelier.mapSize)
    assertEquals(512, heroLinear.mapSize)
    assertTrue(heroSpot.shadowBulbRadius < spot.shadowBulbRadius)
    assertTrue(heroChandelier.shadowBulbRadius < chandelier.shadowBulbRadius)
    assertTrue(heroSpot.shadowBulbRadius < heroChandelier.shadowBulbRadius)
  }

  @Test
  fun ssctSpecIsInteriorOnlyAndContinuousAcrossInteriorMotion() {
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
    assertTrue(interiorDrag.enabled)
    assertEquals(5, interiorDrag.sampleCount)

    val interiorSettled = ShadowSystemModule.resolveSsctSpec(
      aoEnabled = true,
      sceneDistance = 5.0,
      isExterior = false,
      motionTier = false,
      studioQuality = 0,
    )
    assertTrue(interiorSettled.enabled)
    assertEquals(5, interiorSettled.sampleCount)
  }

  @Test
  fun clusterSimplifyReducesDenseRibbedShadowMeshWhilePreservingBounds() {
    // Build a dense 60x60 grid sphere (~7,200 triangles) mimicking a ribbed pendant shade.
    val rings = 60
    val segs = 60
    val verts = FloatArray((rings + 1) * (segs + 1) * 3)
    var vp = 0
    for (r in 0..rings) {
      val phi = Math.PI * r / rings
      val y = (0.10 * Math.cos(phi)).toFloat()
      val rad = (0.22 * Math.sin(phi)).toFloat()
      for (s in 0..segs) {
        val theta = 2.0 * Math.PI * s / segs
        verts[vp++] = (rad * Math.cos(theta)).toFloat()
        verts[vp++] = y
        verts[vp++] = (rad * Math.sin(theta)).toFloat()
      }
    }
    val idxList = IntArray(rings * segs * 6)
    var ip = 0
    for (r in 0 until rings) {
      for (s in 0 until segs) {
        val a = r * (segs + 1) + s
        val b = a + (segs + 1)
        idxList[ip++] = a; idxList[ip++] = b; idxList[ip++] = a + 1
        idxList[ip++] = a + 1; idxList[ip++] = b; idxList[ip++] = b + 1
      }
    }
    val source = ShadowContracts.Mesh(verts, idxList)
    val simplified = ShadowProxyOptimizer.clusterSimplify(source, worldScale = 1.0f, maxErrorMeters = 0.015f)
    assertTrue("Dense mesh should simplify cleanly via 3D voxel clustering", simplified != null)
    val out = simplified!!
    assertTrue("Triangle count should drop sharply (<25%)", out.indices.size < idxList.size / 4)
    val outVerts = out.positions.size / 3
    assertTrue(out.indices.all { it in 0 until outVerts })
  }

  @Test
  fun shadowPlanIsExclusiveAndPreventsDoubleDarkeningOrLightLeaks() {
    // Exterior daylight uses SUN only with cache disabled.
    val extDay = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = true, preset = "daylight", altitudeDegrees = 32.0,
        cloudCover = 0.3f, hasPortals = false, primaryPortalSkyVis = 1.0f, maxPortalSunDot = 0.5f,
      ),
    )
    assertEquals(RealtimeShadowCaster.SUN, extDay.primaryCaster)
    assertTrue(extDay.sunCastShadows)
    assertFalse(extDay.windowSpotCastShadows)
    assertFalse(extDay.cachePolicy.enabled)

    // Exterior below horizon disables sun shadows.
    val extNight = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = true, preset = "night", altitudeDegrees = -5.0,
        cloudCover = 0.2f, hasPortals = false, primaryPortalSkyVis = 1.0f, maxPortalSunDot = 0.5f,
      ),
    )
    assertEquals(RealtimeShadowCaster.NONE, extNight.primaryCaster)
    assertFalse(extNight.sunCastShadows)
    assertFalse(extNight.windowSpotCastShadows)

    val intSunlit = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false, preset = "daylight", altitudeDegrees = 28.0,
        cloudCover = 0.2f, hasPortals = true, primaryPortalSkyVis = 0.9f, maxPortalSunDot = 0.65f,
      ),
    )
    assertEquals(RealtimeShadowCaster.SUN, intSunlit.primaryCaster)
    assertTrue(intSunlit.sunCastShadows)
    assertTrue(intSunlit.windowSpotCastShadows)
    assertEquals(1.0f, intSunlit.sunInteriorDirectScale, 1e-5f)
    assertFalse("Sunlit interior must not paste 2D floor decals over real 3D lighting", intSunlit.cachePolicy.enabled)

    // Shaded interior: WINDOW_PORTAL casts 1024px 3D soft sky shadows + high-res GTAO/SSCT with zero 2D floor stickers.
    val intShaded = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false, preset = "daylight", altitudeDegrees = 28.0,
        cloudCover = 0.2f, hasPortals = true, primaryPortalSkyVis = 0.9f, maxPortalSunDot = -0.35f,
      ),
    )
    assertEquals(RealtimeShadowCaster.WINDOW_PORTAL, intShaded.primaryCaster)
    assertFalse(intShaded.sunCastShadows)
    assertTrue(intShaded.windowSpotCastShadows)
    assertEquals(0.0f, intShaded.sunInteriorDirectScale, 1e-5f)
    assertFalse("Sunless interior relies on real 3D window shadows + GTAO/SSCT without 2D floor stickers", intShaded.cachePolicy.enabled)

    // Evening / Night interior always uses WINDOW_PORTAL with zero direct sun leak.
    for (preset in listOf("evening", "night")) {
      val plan = ShadowSystemModule.resolveShadowPlan(
        ShadowSceneContext(
          isExterior = false, preset = preset, altitudeDegrees = 12.0,
          cloudCover = 0.1f, hasPortals = true, primaryPortalSkyVis = 1.0f, maxPortalSunDot = 0.8f,
        ),
      )
      assertEquals(RealtimeShadowCaster.WINDOW_PORTAL, plan.primaryCaster)
      assertFalse(plan.sunCastShadows)
      assertTrue(plan.windowSpotCastShadows)
      assertEquals(0.0f, plan.sunInteriorDirectScale, 1e-5f)
    }

    // Hysteresis at grazing angle (dot = 0.12) stays on previous caster with smooth fade.
    val staySun = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false, preset = "daylight", altitudeDegrees = 25.0,
        cloudCover = 0.1f, hasPortals = true, primaryPortalSkyVis = 0.9f, maxPortalSunDot = 0.12f,
        previousCaster = RealtimeShadowCaster.SUN,
      ),
    )
    assertEquals(RealtimeShadowCaster.SUN, staySun.primaryCaster)
    assertTrue(staySun.sunInteriorDirectScale in 0.05f..0.5f)

    val stayWindow = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false, preset = "daylight", altitudeDegrees = 25.0,
        cloudCover = 0.1f, hasPortals = true, primaryPortalSkyVis = 0.9f, maxPortalSunDot = 0.12f,
        previousCaster = RealtimeShadowCaster.WINDOW_PORTAL,
      ),
    )
    assertEquals(RealtimeShadowCaster.WINDOW_PORTAL, stayWindow.primaryCaster)

    // Portal-less daylight interior keeps SUN active as safe fallback.
    val noPortalDay = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false, preset = "daylight", altitudeDegrees = 26.0,
        cloudCover = 0.2f, hasPortals = false, primaryPortalSkyVis = 1.0f, maxPortalSunDot = 0.5f,
      ),
    )
    assertEquals(RealtimeShadowCaster.SUN, noPortalDay.primaryCaster)
    assertTrue(noPortalDay.sunCastShadows)
    assertFalse(noPortalDay.windowSpotCastShadows)

    // Invariant sweep: shaded/night/evening interiors keep sunCastShadows=false and direct scale=0
    // so blocked sun beams never leak through opaque walls.
    for (ext in listOf(false, true)) {
      for (preset in listOf("daylight", "golden", "studio", "evening", "night")) {
        for (dot in listOf(-0.8f, 0.0f, 0.12f, 0.20f, 0.9f)) {
          for (prev in RealtimeShadowCaster.entries) {
            val plan = ShadowSystemModule.resolveShadowPlan(
              ShadowSceneContext(
                isExterior = ext, preset = preset, altitudeDegrees = 20.0,
                cloudCover = 0.3f, hasPortals = true, primaryPortalSkyVis = 0.9f,
                maxPortalSunDot = dot, previousCaster = prev,
              ),
            )
            if (ext) {
              assertFalse("Exterior must never enable interior window portal shadow caster", plan.windowSpotCastShadows)
            }
            if (!ext && !plan.sunCastShadows) {
              assertEquals(0.0f, plan.sunInteriorDirectScale, 1e-5f)
            }
          }
        }
      }
    }
  }

  @Test
  fun overhangOrEnclosedDaylightInteriorFallsBackToWindowPortalAndCrispSsct() {
    // High daytime sun blocked by ceiling/overhang must activate WINDOW_PORTAL instead of false SUN.
    val overhangBlockedDay = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 46.0,
        cloudCover = 0.45f,
        hasPortals = true,
        primaryPortalSkyVis = 1.0f,
        maxPortalSunDot = 0.85f,
        sunReachesInterior = false,
      ),
    )
    assertEquals(RealtimeShadowCaster.WINDOW_PORTAL, overhangBlockedDay.primaryCaster)
    assertFalse(overhangBlockedDay.sunCastShadows)
    assertTrue(overhangBlockedDay.windowSpotCastShadows)
    assertEquals(0.0f, overhangBlockedDay.sunInteriorDirectScale, 1e-5f)

    // Enclosed portal-less interior where GI sampled zero openings must use WINDOW_PORTAL + fixtures.
    val enclosedWindowlessDay = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 46.0,
        cloudCover = 0.45f,
        hasPortals = false,
        primaryPortalSkyVis = 0.2f,
        maxPortalSunDot = 0.5f,
        sunReachesInterior = false,
      ),
    )
    assertEquals(RealtimeShadowCaster.WINDOW_PORTAL, enclosedWindowlessDay.primaryCaster)
    assertTrue(enclosedWindowlessDay.windowSpotCastShadows)

    // Covered balcony/terrace glazing with open horizon (~0.34f skyVis) still allows direct SUN
    // when low/mid solar angles physically reach interior surfels, while walled-in 0.20f stays shut.
    val coveredTerraceSunlit = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 20.0,
        cloudCover = 0.2f,
        hasPortals = true,
        primaryPortalSkyVis = 0.34f,
        maxPortalSunDot = 0.85f,
        sunReachesInterior = true,
      ),
    )
    assertEquals(RealtimeShadowCaster.SUN, coveredTerraceSunlit.primaryCaster)
    assertTrue(coveredTerraceSunlit.sunCastShadows)

    val walledInBlocked = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 20.0,
        cloudCover = 0.2f,
        hasPortals = true,
        primaryPortalSkyVis = 0.20f,
        maxPortalSunDot = 0.85f,
        sunReachesInterior = true,
      ),
    )
    assertEquals(RealtimeShadowCaster.WINDOW_PORTAL, walledInBlocked.primaryCaster)
    assertFalse(walledInBlocked.sunCastShadows)

    // Interior SSCT contact shadows must have visible contact range & intensity during viewport daylight.
    val ssct = ShadowSystemModule.resolveSsctSpec(
      aoEnabled = true,
      sceneDistance = 12.0,
      isExterior = false,
      motionTier = false,
      studioQuality = 0,
    )
    assertTrue(ssct.enabled)
    assertTrue("Interior SSCT intensity should clearly ground furniture", ssct.intensity >= 0.35f)
    assertTrue("Interior SSCT contact distance should cover table/floor contact", ssct.contactDistanceMax >= 0.14f)

    // Distant exterior photo-backdrop scenery (>12m beyond room envelope) must not block interior sunbeams,
    // while terrace walls and balcony slabs inside/adjacent to the room envelope remain active casters.
    val env = Box(-0.55f, 2.89f, -0.31f, 8.61f, 1.69f, 3.71f)
    assertTrue(
      ShadowCasterLodPolicy.isDetachedExteriorBackdrop(
        minX = -46.5f, maxX = -44.2f, minZ = -13.6f, maxZ = 9.0f, envelope = env,
      ),
    )
    assertFalse(
      ShadowCasterLodPolicy.isDetachedExteriorBackdrop(
        minX = -9.2f, maxX = 8.1f, minZ = -4.0f, maxZ = 3.4f, envelope = env,
      ),
    )
  }

  @Test
  fun clayModePreserves3dShadowsAndStrengthensSsctContactWithout2dDecals() {
    val claySun = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 28.0,
        cloudCover = 0.2f,
        hasPortals = true,
        primaryPortalSkyVis = 0.9f,
        maxPortalSunDot = 0.65f,
        clayMode = true,
      ),
    )
    val normalSun = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 28.0,
        cloudCover = 0.2f,
        hasPortals = true,
        primaryPortalSkyVis = 0.9f,
        maxPortalSunDot = 0.65f,
        clayMode = false,
      ),
    )
    assertEquals(RealtimeShadowCaster.SUN, claySun.primaryCaster)
    assertTrue(claySun.sunCastShadows)
    assertFalse("Clay mode must use real 3D shadows without flat 2D floor decals", claySun.cachePolicy.enabled)
    assertTrue("Clay SSCT should boost sculptural contact strength", claySun.ssctSpec.intensity > normalSun.ssctSpec.intensity && claySun.ssctSpec.intensity >= 0.56f)

    val clayShade = ShadowSystemModule.resolveShadowPlan(
      ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 28.0,
        cloudCover = 0.2f,
        hasPortals = true,
        primaryPortalSkyVis = 0.9f,
        maxPortalSunDot = -0.3f,
        clayMode = true,
      ),
    )
    assertEquals(RealtimeShadowCaster.WINDOW_PORTAL, clayShade.primaryCaster)
    assertTrue(clayShade.windowSpotCastShadows)
    assertFalse(clayShade.cachePolicy.enabled)

    val atriumSsct = ShadowSystemModule.resolveSsctSpec(
      aoEnabled = true,
      sceneDistance = 32.0,
      isExterior = false,
      motionTier = false,
      studioQuality = 0,
      sceneScale = 4.0f,
      clayMode = true,
    )
    assertTrue("Large hall SSCT must tighten shadowDistance <= 1.2m to avoid multi-meter striping", atriumSsct.shadowDistance <= 1.2f)
    assertTrue("Large hall SSCT must keep contactDistanceMax crisp <= 0.35m", atriumSsct.contactDistanceMax <= 0.35f)
  }

  @Test
  fun cameraBasedSunShadowAdaptsToCloseZoomAndGiantHalls() {
    val closeZoom = ShadowSystemModule.resolveSunShadowSpec(
      isExterior = false,
      baseSceneDistance = 8.0,
      motion = false,
      resolution = 1024,
      cascades = 2,
      cameraFocusDistance = 2.0,
      sceneScale = 1.0f,
    )
    val defaultOverview = ShadowSystemModule.resolveSunShadowSpec(
      isExterior = false,
      baseSceneDistance = 8.0,
      motion = false,
      resolution = 1024,
      cascades = 2,
    )
    assertTrue(
      "Close interior camera zoom should focus shadowFar tighter (${closeZoom.shadowFar} < ${defaultOverview.shadowFar})",
      closeZoom.shadowFar < defaultOverview.shadowFar,
    )
    assertEquals(0.22f, closeZoom.cascadeSplits[0], 1e-5f)

    val giantAtrium = ShadowSystemModule.resolveSunShadowSpec(
      isExterior = false,
      baseSceneDistance = 42.0,
      motion = false,
      resolution = 1024,
      cascades = 2,
      cameraFocusDistance = 38.0,
      sceneScale = 8.0f,
    )
    assertTrue(
      "Oversized 10x atrium hall must expand shadowFar beyond 22m (${giantAtrium.shadowFar})",
      giantAtrium.shadowFar > 50f,
    )

    val singleCascadeInterior = ShadowSystemModule.resolveSunShadowSpec(
      isExterior = false,
      baseSceneDistance = 22.34,
      motion = false,
      resolution = 2048,
      cascades = 1,
      cameraFocusDistance = 4.86,
      sceneScale = 1.0f,
    )
    assertEquals(1, singleCascadeInterior.cascades)
    assertEquals(2048, singleCascadeInterior.mapSize)
    assertTrue(
      "Close furniture view in large hall keeps tight shadowFar (${singleCascadeInterior.shadowFar})",
      singleCascadeInterior.shadowFar in 22f..32f,
    )
  }
}
