package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import com.example.viewer_flutter.renderer.contracts.InteriorLightSpec
import com.example.viewer_flutter.renderer.contracts.InteriorLightingRegime
import com.example.viewer_flutter.renderer.contracts.InteriorProfileRequest
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.lighting.AtmosphereFogController
import com.example.viewer_flutter.renderer.lighting.InteriorArtificialLightSystem
import com.example.viewer_flutter.renderer.lighting.InteriorGiSolver
import com.example.viewer_flutter.renderer.lighting.InteriorLightShadowPlanner
import com.example.viewer_flutter.renderer.lighting.InteriorLightingProfiles
import com.example.viewer_flutter.renderer.lighting.InteriorWindowPortalDetector
import com.example.viewer_flutter.renderer.lighting.SceneLightingDirector
import com.example.viewer_flutter.renderer.lighting.UniversalLightingBlend
import com.example.viewer_flutter.renderer.lighting.VisualizationGlobalIllumination
import com.example.viewer_flutter.renderer.optimizer.GlbDrawCallConsolidator
import com.example.viewer_flutter.renderer.optimizer.InteriorLightExtractor
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    val spotOpts = ShadowSystemModule.buildInteriorFixtureShadowOptions(6.5f, isHero = true, category = "spotlight")
    val chandOpts = ShadowSystemModule.buildInteriorFixtureShadowOptions(6.5f, isHero = true, category = "chandelier")
    assertTrue(spotOpts.shadowBulbRadius < heroOpts.shadowBulbRadius)
    assertTrue(heroOpts.shadowBulbRadius < chandOpts.shadowBulbRadius)
  }

  @Test
  fun dynamicCameraShadowPlannerFollowsViewerAcrossLargeMultiRoomScene() {
    val lights = mutableListOf<InteriorLightShadowPlanner.LightCandidate>()
    // Room A (west, x = -14..-10): 6 ceiling pendants
    for (i in 0 until 6) {
      lights += InteriorLightShadowPlanner.LightCandidate(
        id = "roomA_$i",
        source = "detected",
        category = "pendant",
        x = -14f + (i % 3) * 2.0f,
        y = 3.0f,
        z = -2.0f + (i / 3) * 3.5f,
        dx = 0f, dy = -1f, dz = 0f,
        range = 6.5f, lumens = 1500f, intensityScale = 1.0f,
        wantsSpot = true, castShadows = true,
      )
    }
    // Room B (east, x = +10..+14): 6 recessed downlights
    for (i in 0 until 6) {
      lights += InteriorLightShadowPlanner.LightCandidate(
        id = "roomB_$i",
        source = "detected",
        category = "downlight",
        x = 10f + (i % 3) * 2.0f,
        y = 3.0f,
        z = -2.0f + (i / 3) * 3.5f,
        dx = 0f, dy = -1f, dz = 0f,
        range = 6.5f, lumens = 1500f, intensityScale = 1.0f,
        wantsSpot = true, castShadows = true,
      )
    }
    // Room C (north, z = +18): 4 chandeliers
    for (i in 0 until 4) {
      lights += InteriorLightShadowPlanner.LightCandidate(
        id = "roomC_$i",
        source = "imported",
        category = "chandelier",
        x = -3f + i * 2.0f,
        y = 3.2f,
        z = 18.0f,
        dx = 0f, dy = -1f, dz = 0f,
        range = 7.5f, lumens = 1800f, intensityScale = 1.0f,
        wantsSpot = true, castShadows = true,
      )
    }

    val roomCenter = floatArrayOf(0f, 1.5f, 0f)

    // Viewer standing in Room A looking west (-X, yaw = 0 -> fwd = [-1, 0, 0])
    val planA = InteriorLightShadowPlanner.plan(
      candidates = lights,
      roomCenter = roomCenter,
      roomFloorY = 0f,
      camera = InteriorLightShadowPlanner.CameraView(-11.0f, 1.65f, 0f, yawRad = 0.0, pitchRad = 0.0),
      selectedLightId = null,
      previousShadowIds = emptySet(),
      previousHeroIds = emptySet(),
      maxActiveLights = 12,
      maxShadowCasters = 6,
      heroShadowCount = 2,
    )
    assertEquals(12, planA.activeIds.size)
    assertEquals(6, planA.shadowIds.size)
    assertEquals(2, planA.heroShadowIds.size)
    assertTrue("Room A camera should assign all shadow slots to Room A", planA.shadowIds.all { it.startsWith("roomA_") })
    assertTrue("Hero casters should sit in Room A", planA.heroShadowIds.all { it.startsWith("roomA_") })

    // Viewer walks into Room B looking east (+X, yaw = PI -> fwd = [+1, 0, 0])
    val planB = InteriorLightShadowPlanner.plan(
      candidates = lights,
      roomCenter = roomCenter,
      roomFloorY = 0f,
      camera = InteriorLightShadowPlanner.CameraView(11.0f, 1.65f, 0f, yawRad = Math.PI, pitchRad = 0.0),
      selectedLightId = null,
      previousShadowIds = planA.shadowIds.toSet(),
      previousHeroIds = planA.heroShadowIds,
      maxActiveLights = 12,
      maxShadowCasters = 6,
      heroShadowCount = 2,
    )
    assertTrue("Room B camera should dynamically shift shadow slots to Room B", planB.shadowIds.all { it.startsWith("roomB_") })
    assertTrue("Hero casters should shift to Room B", planB.heroShadowIds.all { it.startsWith("roomB_") })
    assertFalse(planB.heroShadowIds.any { it.startsWith("roomA_") })

    // Selected light stays guaranteed hero caster even while viewing another room
    val planSelected = InteriorLightShadowPlanner.plan(
      candidates = lights,
      roomCenter = roomCenter,
      roomFloorY = 0f,
      camera = InteriorLightShadowPlanner.CameraView(11.0f, 1.65f, 0f, yawRad = Math.PI, pitchRad = 0.0),
      selectedLightId = "roomC_2",
      previousShadowIds = planB.shadowIds.toSet(),
      previousHeroIds = planB.heroShadowIds,
      maxActiveLights = 12,
      maxShadowCasters = 6,
      heroShadowCount = 2,
    )
    assertTrue("Selected light must keep hero shadow quality", "roomC_2" in planSelected.heroShadowIds)
  }

  @Test
  fun dynamicCameraShadowPlannerUsesFrustumAlignmentAndHysteresis() {
    val westLight = InteriorLightShadowPlanner.LightCandidate(
      id = "west",
      source = "detected",
      category = "pendant",
      x = -4.0f, y = 3.0f, z = 0f,
      dx = 0f, dy = -1f, dz = 0f,
      range = 6.5f, lumens = 1500f, intensityScale = 1.0f,
      wantsSpot = true, castShadows = true,
    )
    val eastLight = westLight.copy(id = "east", x = 4.0f)
    val center = floatArrayOf(0f, 1.5f, 0f)

    // Standing at origin facing east (yaw = PI -> fwd = [+1, 0, 0]): east wins single shadow slot.
    val lookingEast = InteriorLightShadowPlanner.plan(
      candidates = listOf(westLight, eastLight),
      roomCenter = center,
      roomFloorY = 0f,
      camera = InteriorLightShadowPlanner.CameraView(0f, 1.65f, 0f, yawRad = Math.PI, pitchRad = 0.0),
      selectedLightId = null,
      previousShadowIds = emptySet(),
      previousHeroIds = emptySet(),
      maxActiveLights = 12,
      maxShadowCasters = 1,
      heroShadowCount = 1,
    )
    assertEquals(listOf("east"), lookingEast.shadowIds)

    // Small wobble slightly toward west while looking sideways (yaw = PI/2 -> equidistant dot) preserves "east" via hysteresis.
    val slightWobble = InteriorLightShadowPlanner.plan(
      candidates = listOf(westLight, eastLight),
      roomCenter = center,
      roomFloorY = 0f,
      camera = InteriorLightShadowPlanner.CameraView(-0.15f, 1.65f, 0f, yawRad = Math.PI / 2.0, pitchRad = 0.0),
      selectedLightId = null,
      previousShadowIds = setOf("east"),
      previousHeroIds = setOf("east"),
      maxActiveLights = 12,
      maxShadowCasters = 1,
      heroShadowCount = 1,
    )
    assertEquals(listOf("east"), slightWobble.shadowIds)
  }

  @Test
  fun shadowColorMixProducesTimeOfDayDualTemperatureAndMaterialBounce() {
    val warmWoodBleed = floatArrayOf(1.0f, 0.72f, 0.45f)
    val coolStoneBleed = floatArrayOf(0.68f, 0.80f, 1.0f)

    // Evening (Blue Hour): cool twilight sky opposing warm interior fixture floor/wall bounce.
    val evening = VisualizationGlobalIllumination.resolveShadowColorMix(
      preset = "evening",
      altitudeDegrees = 4.0,
      season = "summer",
      skyWarmth = 0.5f,
      skyTint = "natural",
      isExterior = false,
      giFloorBleedRgb = warmWoodBleed,
      giWallBleedRgb = floatArrayOf(0.95f, 0.84f, 0.72f),
      giDeepFillRgb = floatArrayOf(0.96f, 0.82f, 0.66f),
      fixtureBounceStrength = 0.95f,
    )
    assertTrue("Evening sky should stay cool blue", evening.skyRgb[2] > evening.skyRgb[0] * 1.8f)
    assertTrue("Evening ground bounce should carry warm floor bleed", evening.groundBounceRgb[0] > evening.groundBounceRgb[2])
    assertTrue("Evening interior wall bounce should be warmer than window sky", evening.oppositeBounceRgb[0] > evening.oppositeBounceRgb[2])

    // Night with warm wood floor vs cool blue-stone floor shifts indirect shadow bounce authentically.
    val nightWood = VisualizationGlobalIllumination.resolveShadowColorMix(
      preset = "night",
      altitudeDegrees = -10.0,
      season = "summer",
      skyWarmth = 0.5f,
      skyTint = "natural",
      isExterior = false,
      giFloorBleedRgb = warmWoodBleed,
      giWallBleedRgb = warmWoodBleed,
      giDeepFillRgb = warmWoodBleed,
      fixtureBounceStrength = 1.2f,
    )
    val nightStone = VisualizationGlobalIllumination.resolveShadowColorMix(
      preset = "night",
      altitudeDegrees = -10.0,
      season = "summer",
      skyWarmth = 0.5f,
      skyTint = "natural",
      isExterior = false,
      giFloorBleedRgb = coolStoneBleed,
      giWallBleedRgb = coolStoneBleed,
      giDeepFillRgb = coolStoneBleed,
      fixtureBounceStrength = 1.2f,
    )
    assertTrue("Night moonlight sky should stay cool blue", nightWood.skyRgb[2] > nightWood.skyRgb[0] * 2.0f)
    assertTrue("Warm wood floor bounces warmer shadows than cool stone", nightWood.groundBounceRgb[0] / nightWood.groundBounceRgb[2] > nightStone.groundBounceRgb[0] / nightStone.groundBounceRgb[2])

    // Golden hour: cool opposite sky vs warm amber ground bounce inside shadows.
    val golden = VisualizationGlobalIllumination.resolveShadowColorMix(
      preset = "golden",
      altitudeDegrees = 10.0,
      season = "summer",
      skyWarmth = 0.5f,
      skyTint = "natural",
      isExterior = false,
      giFloorBleedRgb = warmWoodBleed,
      fixtureBounceStrength = 0.35f,
    )
    assertTrue("Golden shadow sky stays cool lavender-blue", golden.skyRgb[2] > golden.skyRgb[0])
    assertTrue("Golden floor bounce stays rich warm amber", golden.groundBounceRgb[0] > golden.groundBounceRgb[2])
  }

  @Test
  fun compactSingleRoomLocksLightTopologyWhileLargeMultiRoomStreamsDynamically() {
    // Interyer 1: 8 enabled lights (7 spot casters) in a compact ~6.6x4.6m room -> locked across orbit.
    assertFalse(
      InteriorArtificialLightSystem.requiresDynamicCameraStreaming(
        enabledCount = 8,
        shadowEligibleCount = 7,
        roomHalfX = 3.3f,
        roomHalfZ = 2.3f,
      ),
    )
    // Large multi-room house with 6 or fewer shadow casters still needs no slot churn.
    assertFalse(
      InteriorArtificialLightSystem.requiresDynamicCameraStreaming(
        enabledCount = 10,
        shadowEligibleCount = 6,
        roomHalfX = 12.0f,
        roomHalfZ = 9.0f,
      ),
    )
    // Large multi-room house with >6 shadow casters streams slots as camera crosses rooms.
    assertTrue(
      InteriorArtificialLightSystem.requiresDynamicCameraStreaming(
        enabledCount = 10,
        shadowEligibleCount = 8,
        roomHalfX = 10.0f,
        roomHalfZ = 7.0f,
      ),
    )
    // Any interior exceeding the 12 active Filament light budget streams dynamically.
    assertTrue(
      InteriorArtificialLightSystem.requiresDynamicCameraStreaming(
        enabledCount = 16,
        shadowEligibleCount = 12,
        roomHalfX = 4.0f,
        roomHalfZ = 4.0f,
      ),
    )
  }

  @Test
  fun windowPortalSkyVisibilityPreservesOverhangHorizonWhileClampingWalledBoxes() {
    val portal = WindowPortal(
      center = floatArrayOf(-3.2f, 2.2f, 0f),
      inwardNormal = floatArrayOf(1f, 0f, 0f),
      tangentRight = floatArrayOf(0f, 0f, 1f),
      width = 4.0f,
      height = 3.0f,
      area = 12.0f,
      isSkylight = false,
    )
    // Porch/balcony overhang slab above the glass door blocking overhead zenith rays (20..56 deg)
    // while keeping the horizon daylight view unobstructed past the terrace edge.
    val overhangOnly = listOf(
      floatArrayOf(-9.5f, 3.6f, -6.0f, -3.4f, 4.1f, 6.0f),
    )
    val overhangSkyVis = InteriorWindowPortalDetector.computeSkyVisibility(portal, overhangOnly)
    assertTrue(
      "Overhang with open horizon must keep strong diffuse sky visibility (was $overhangSkyVis)",
      overhangSkyVis >= 0.45f && overhangSkyVis < 0.80f,
    )

    // Tight exterior blank wall 2.0m outside the glass door blocks both zenith and horizon (<4.5m).
    val walledIn = overhangOnly + listOf(
      floatArrayOf(-5.6f, 0.0f, -6.0f, -5.0f, 10.0f, 6.0f),
    )
    val walledSkyVis = InteriorWindowPortalDetector.computeSkyVisibility(portal, walledIn)
    assertEquals(0.20f, walledSkyVis, 0.01f)
  }

  @Test
  fun interiorGiSunThresholdIgnoresSmallEdgeGrazeAndTracksCoverage() {
    val portal = WindowPortal(
      center = floatArrayOf(0f, 1.5f, 0f),
      inwardNormal = floatArrayOf(1f, 0f, 0f),
      tangentRight = floatArrayOf(0f, 0f, 1f),
      width = 2.0f,
      height = 2.4f,
      area = 4.8f,
      skyVisibility = 0.72f,
    )
    val solver = InteriorGiSolver()
    // 64 floor patches facing upward (+Y); sun shines in +X / -Y diagonal through x=0 window.
    // 4 patches near window + 60 deeper patches blocked by an interior half-wall for the small-graze test.
    for (i in 0 until 64) {
      val x = if (i < 4) 0.8f else 3.2f + (i - 4) * 0.05f
      solver.transport.triangle(
        x, 0f, -0.2f + (i % 4) * 0.12f,
        0.1f, 0f, 0f,
        0f, 0f, 0.1f,
        0f, 1f, 0f,
        0.01f, 0.005f, 0.7f, 0.7f, 0.7f,
      )
    }
    // Blocker at x=2.0 intercepts rays to deep patches (x>=3.2) but not x=0.8 (u x v aligns with +X).
    solver.transport.triangle(
      2.0f, -1f, -6f,
      0f, 12f, 0f,
      0f, 0f, 12f,
      1f, 0f, 0f,
      144f, 72f, 0f, 0f, 0f,
    )
    solver.transport.prepare()
    val sunDir = floatArrayOf(0.8f, -0.6f, 0f)
    assertFalse(
      "Tiny 6% windowsill graze should not suppress diffuse window portal shadows",
      solver.sunReachesInterior(sunDir, listOf(portal)),
    )
    val lowCov = solver.sunCoverageFraction(sunDir, listOf(portal))
    assertTrue("Expected low coverage fraction around 4/65, got $lowCov", lowCov in 0.04f..0.10f)

    // Now simulate an unobstructed room where 16 of 32 surfels see direct sun (50%).
    val openSolver = InteriorGiSolver()
    for (i in 0 until 32) {
      val x = 0.6f + (i % 16) * 0.05f
      val z = if (i < 16) (-0.5f + (i % 4) * 0.3f) else (2.5f + (i % 4) * 0.3f)
      openSolver.transport.triangle(
        x, 0f, z,
        0.1f, 0f, 0f,
        0f, 0f, 0.1f,
        0f, 1f, 0f,
        0.01f, 0.005f, 0.7f, 0.7f, 0.7f,
      )
    }
    openSolver.transport.prepare()
    assertTrue(
      "Half-lit room must trigger real sun shadow mode",
      openSolver.sunReachesInterior(sunDir, listOf(portal)),
    )
    val highCov = openSolver.sunCoverageFraction(sunDir, listOf(portal))
    assertTrue("Expected significant sun coverage fraction, got $highCov", highCov >= 0.40f)

    // Large commercial hall (256 surfels across rooms): 4 unoccluded window-zone floor patches (>= 2m2)
    // must still enable real sunlight even when back wings are shaded.
    val largeHall = InteriorGiSolver()
    for (i in 0 until 256) {
      val inSunZone = i < 4
      val x = if (inSunZone) 0.8f else 4.0f + (i % 10) * 0.1f
      val z = -0.3f + (i % 4) * 0.2f
      val area = if (inSunZone) 0.65f else 0.60f
      largeHall.transport.triangle(
        x, 0f, z,
        1.0f, 0f, 0f,
        0f, 0f, 1.0f,
        0f, 1f, 0f,
        area * 2f, area, 0.7f, 0.7f, 0.7f,
      )
    }
    largeHall.transport.triangle(
      2.0f, -1f, -6f,
      0f, 12f, 0f,
      0f, 0f, 12f,
      1f, 0f, 0f,
      144f, 72f, 0f, 0f, 0f,
    )
    largeHall.transport.prepare()
    assertTrue(
      "Large hall with >=2m2 direct sunlit floor must open SUNLIT mode",
      largeHall.sunReachesInterior(sunDir, listOf(portal)),
    )
  }

  @Test
  fun interiorEnvironmentScaleAndExposureRespondToApertureAndTimeOfDay() {
    val openDualGlazing = listOf(
      WindowPortal(
        center = floatArrayOf(-3f, 2f, 0f),
        inwardNormal = floatArrayOf(1f, 0f, 0f),
        tangentRight = floatArrayOf(0f, 0f, 1f),
        width = 4.0f,
        height = 3.0f,
        area = 12.0f,
        skyVisibility = 0.65f,
      ),
      WindowPortal(
        center = floatArrayOf(0f, 2f, 2.5f),
        inwardNormal = floatArrayOf(0f, 0f, -1f),
        tangentRight = floatArrayOf(1f, 0f, 0f),
        width = 2.3f,
        height = 3.0f,
        area = 6.9f,
        skyVisibility = 0.62f,
      ),
    )
    val smallWindow = listOf(
      WindowPortal(
        center = floatArrayOf(-3f, 2f, 0f),
        inwardNormal = floatArrayOf(1f, 0f, 0f),
        tangentRight = floatArrayOf(0f, 0f, 1f),
        width = 1.2f,
        height = 1.4f,
        area = 1.68f,
        skyVisibility = 0.45f,
      ),
    )

    val dayOpenScale = SceneLightingDirector.resolveInteriorEnvironmentScale("daylight", openDualGlazing, 30f)
    val daySmallScale = SceneLightingDirector.resolveInteriorEnvironmentScale("daylight", smallWindow, 30f)
    val nightOpenScale = SceneLightingDirector.resolveInteriorEnvironmentScale("night", openDualGlazing, 30f)
    assertTrue("Large dual glazing daylight IBL should scale well above 0.045 ($dayOpenScale)", dayOpenScale >= 0.110f)
    assertTrue("Open glazing must receive more daylight IBL than small slit", dayOpenScale > daySmallScale + 0.025f)
    assertTrue("Night preset must stay much dimmer than daylight", nightOpenScale < 0.075f)

    val dayExp = AtmosphereFogController.interiorExposureScale("daylight", 32.0)
    val goldenExp = AtmosphereFogController.interiorExposureScale("golden", 12.0)
    val eveningExp = AtmosphereFogController.interiorExposureScale("evening", 2.0)
    val nightExp = AtmosphereFogController.interiorExposureScale("night", -10.0)
    assertTrue("Daylight exposure ($dayExp) > golden ($goldenExp) > evening ($eveningExp) > night ($nightExp)", dayExp > goldenExp && goldenExp > eveningExp && eveningExp > nightExp)
  }

  @Test
  fun universalLightingBlendAdaptsSmoothlyFromExteriorToInteriorRoom() {
    assertEquals(1.0f, UniversalLightingBlend.resolveTargetBlend(isExterior = false, enclosure = 0f, insideStreamInterior = false), 0.001f)
    assertEquals(0.0f, UniversalLightingBlend.resolveTargetBlend(isExterior = true, enclosure = 0f, insideStreamInterior = false), 0.001f)
    assertEquals(0.90f, UniversalLightingBlend.resolveTargetBlend(isExterior = true, enclosure = 0.2f, insideStreamInterior = true), 0.001f)

    // Smooth eye adaptation steps gradually without popping
    var cur = 0.0f
    repeat(10) {
      cur = UniversalLightingBlend.stepSmoothBlend(cur, 1.0f, 0.016f)
    }
    assertTrue("Blend should advance smoothly mid-walk ($cur)", cur in 0.25f..0.70f)

    val out = UniversalLightingBlend.resolveParams(
      preset = "daylight",
      altitudeDegrees = 32.0,
      isExterior = true,
      blend = 0.0f,
      previousInteriorGrading = false,
      exteriorAoRadius = 1.6f,
    )
    assertEquals(1.0f, out.exposureScale, 0.01f)
    assertEquals(1.0f, out.environmentScale, 0.01f)
    assertEquals(0.0f, out.bounceStrength, 0.01f)
    assertEquals(1.0f, out.fogDensityScale, 0.01f)
    assertFalse(out.useInteriorColorGrading)
    assertFalse(out.useInteriorSh)

    val mid = UniversalLightingBlend.resolveParams(
      preset = "daylight",
      altitudeDegrees = 32.0,
      isExterior = true,
      blend = 0.50f,
      previousInteriorGrading = false,
      exteriorAoRadius = 1.6f,
    )
    assertTrue("Midway exposure opens above 2.5x (${mid.exposureScale})", mid.exposureScale > 2.5f && mid.exposureScale < 4.8f)
    assertTrue("Midway fog attenuates smoothly (${mid.fogDensityScale})", mid.fogDensityScale in 0.45f..0.55f)

    // Hysteresis prevents rapid AgX grading flicker around the 0.45 threshold
    val stayInteriorGrading = UniversalLightingBlend.resolveParams(
      preset = "daylight",
      altitudeDegrees = 32.0,
      isExterior = true,
      blend = 0.44f,
      previousInteriorGrading = true,
      exteriorAoRadius = 1.6f,
    )
    assertTrue("Grading keeps interior hysteresis above 0.35 (blend=0.44 -> smoothstep=0.41)", stayInteriorGrading.useInteriorColorGrading)

    val inside = UniversalLightingBlend.resolveParams(
      preset = "daylight",
      altitudeDegrees = 32.0,
      isExterior = true,
      blend = 1.0f,
      previousInteriorGrading = true,
      exteriorAoRadius = 1.6f,
      interiorEnvScale = 0.15f,
    )
    assertTrue("Full room entry reaches interior exposure (${inside.exposureScale})", inside.exposureScale >= 5.3f)
    assertEquals(0.15f, inside.environmentScale, 0.01f)
    assertEquals(1.0f, inside.bounceStrength, 0.01f)
    assertEquals(0.34f, inside.aoRadius, 0.01f)
    assertEquals(0.0f, inside.fogDensityScale, 0.01f)
    assertTrue(inside.useInteriorColorGrading)
    assertTrue(inside.useInteriorSh)
  }

  @Test
  fun selectPrimaryWallPortalPrefersGlazedFacadeOverRemotePassBGap() {
    val glazedTerraceDoor = WindowPortal(
      center = floatArrayOf(-5.4f, 2.7f, -1.5f),
      inwardNormal = floatArrayOf(0.89f, 0f, 0.47f),
      tangentRight = floatArrayOf(-0.47f, 0f, 0.89f),
      width = 4.0f,
      height = 3.0f,
      area = 12.0f,
      isSkylight = false,
      skyVisibility = 0.35f,
      isGlazedWindow = true,
    )
    val secondTerraceDoor = WindowPortal(
      center = floatArrayOf(-5.4f, 2.7f, 1.9f),
      inwardNormal = floatArrayOf(0.91f, 0f, -0.42f),
      tangentRight = floatArrayOf(0.42f, 0f, 0.91f),
      width = 2.3f,
      height = 3.0f,
      area = 6.9f,
      isSkylight = false,
      skyVisibility = 0.49f,
      isGlazedWindow = true,
    )
    val unglazedPassBGap = WindowPortal(
      center = floatArrayOf(7.1f, 2.7f, 1.7f),
      inwardNormal = floatArrayOf(-0.92f, 0f, -0.39f),
      tangentRight = floatArrayOf(0.39f, 0f, -0.92f),
      width = 3.6f,
      height = 3.0f,
      area = 10.8f,
      isSkylight = false,
      skyVisibility = 1.0f,
      isGlazedWindow = false,
    )

    val picked = InteriorWindowPortalDetector.selectPrimaryWallPortal(
      portals = listOf(unglazedPassBGap, secondTerraceDoor, glazedTerraceDoor),
      roomMidY = 2.89f,
      roomHeight = 3.38f,
    )
    assertTrue("Primary portal must select real glazed terrace door instead of back unglazed gap", picked === glazedTerraceDoor)
  }

  @Test
  fun isolatedLightingProfilesPreventCrossRegimeRegressions() {
    val portals = listOf(
      WindowPortal(
        center = floatArrayOf(-5.4f, 2.7f, -1.5f),
        inwardNormal = floatArrayOf(0.89f, 0f, 0.47f),
        tangentRight = floatArrayOf(-0.47f, 0f, 0.89f),
        width = 4.0f,
        height = 3.0f,
        area = 12.0f,
        skyVisibility = 0.35f,
        isGlazedWindow = true,
      ),
    )
    val sunPlan = ShadowSystemModule.resolveShadowPlan(
      ShadowSystemModule.ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 14.0,
        cloudCover = 0.1f,
        hasPortals = true,
        primaryPortalSkyVis = 0.35f,
        maxPortalSunDot = 0.90f,
        sunReachesInterior = true,
      ),
    )
    val sunlessPlan = ShadowSystemModule.resolveShadowPlan(
      ShadowSystemModule.ShadowSceneContext(
        isExterior = false,
        preset = "daylight",
        altitudeDegrees = 46.0,
        cloudCover = 0.3f,
        hasPortals = true,
        primaryPortalSkyVis = 0.35f,
        maxPortalSunDot = 0.90f,
        sunReachesInterior = false,
      ),
    )
    val nightPlan = ShadowSystemModule.resolveShadowPlan(
      ShadowSystemModule.ShadowSceneContext(
        isExterior = false,
        preset = "night",
        altitudeDegrees = -8.0,
        cloudCover = 0.1f,
        hasPortals = true,
        primaryPortalSkyVis = 0.35f,
        maxPortalSunDot = 0.50f,
        sunReachesInterior = false,
      ),
    )

    val sunlit = InteriorLightingProfiles.resolve(
      InteriorProfileRequest(
        preset = "daylight",
        altitudeDegrees = 14.0,
        cloudCover = 0.1f,
        outdoorLight = 0.92f,
        rawIbl = 35000f,
        hdriExposure = 1.0f,
        sunIntensity = 110000f,
        sunRgb = floatArrayOf(1.0f, 0.96f, 0.90f),
        sunDir = floatArrayOf(0.95f, -0.24f, 0.18f),
        portals = portals,
        roomFootprintArea = 30f,
        shadowPlan = sunPlan,
        sunCoverage = 0.45f,
        hasDedicatedFixtureRig = false,
        lampIntensity = 1.0f,
        lampWarmth = 0.72f,
      ),
    )
    val sunless = InteriorLightingProfiles.resolve(
      InteriorProfileRequest(
        preset = "daylight",
        altitudeDegrees = 46.0,
        cloudCover = 0.3f,
        outdoorLight = 1.0f,
        rawIbl = 35000f,
        hdriExposure = 1.0f,
        sunIntensity = 110000f,
        sunRgb = floatArrayOf(1.0f, 0.96f, 0.90f),
        sunDir = floatArrayOf(0.56f, -0.71f, 0.39f),
        portals = portals,
        roomFootprintArea = 30f,
        shadowPlan = sunlessPlan,
        sunCoverage = 0.0f,
        hasDedicatedFixtureRig = false,
        lampIntensity = 1.0f,
        lampWarmth = 0.72f,
      ),
    )
    val night = InteriorLightingProfiles.resolve(
      InteriorProfileRequest(
        preset = "night",
        altitudeDegrees = -8.0,
        cloudCover = 0.1f,
        outdoorLight = 0.05f,
        rawIbl = 14000f,
        hdriExposure = 1.0f,
        sunIntensity = 0f,
        sunRgb = floatArrayOf(0.5f, 0.6f, 1.0f),
        sunDir = floatArrayOf(0.0f, 0.14f, 0.98f),
        portals = portals,
        roomFootprintArea = 30f,
        shadowPlan = nightPlan,
        sunCoverage = 0.0f,
        hasDedicatedFixtureRig = true,
        lampIntensity = 1.0f,
        lampWarmth = 0.72f,
      ),
    )

    assertEquals(InteriorLightingRegime.SUNLIT, sunlit.regime)
    assertTrue(sunlit.sunDirectScale > 1.5f)
    assertTrue(sunlit.windowPortalCommand.sunEntersPortal)
    assertTrue(sunlit.sunlightAdaptation < 1.0f)

    assertEquals(InteriorLightingRegime.SUNLESS_DAYLIGHT, sunless.regime)
    assertEquals(0.0f, sunless.sunDirectScale, 1e-5f)
    assertFalse(sunless.windowPortalCommand.sunEntersPortal)
    assertTrue(sunless.effectiveIblIntensity > sunlit.effectiveIblIntensity)
    assertTrue(sunless.aoIntensity > sunlit.aoIntensity)

    assertEquals(InteriorLightingRegime.NIGHT_FIXTURES, night.regime)
    assertEquals(0.0f, night.sunDirectScale, 1e-5f)
    assertEquals(0.0f, night.bounceCommand.fixturePoolIntensity, 1e-5f)
    assertTrue(night.effectiveIblIntensity < sunless.effectiveIblIntensity * 0.25f)
  }

  @Test
  fun secondaryWallPortalSelectsDistinctAspectWhileSkippingSameFacade() {
    val eastDoor = WindowPortal(
      center = floatArrayOf(2.5f, 1.3f, 3.2f),
      inwardNormal = floatArrayOf(-1.0f, 0f, 0.08f),
      tangentRight = floatArrayOf(-0.08f, 0f, -1.0f),
      width = 6.4f,
      height = 1.8f,
      area = 11.52f,
      skyVisibility = 0.20f,
      isGlazedWindow = true,
    )
    val sameFacadeDoor = WindowPortal(
      center = floatArrayOf(2.6f, 1.3f, 1.0f),
      inwardNormal = floatArrayOf(-0.98f, 0f, 0.20f),
      tangentRight = floatArrayOf(-0.20f, 0f, -0.98f),
      width = 2.0f,
      height = 1.8f,
      area = 3.6f,
      skyVisibility = 0.45f,
      isGlazedWindow = true,
    )
    val southWingWindow = WindowPortal(
      center = floatArrayOf(-4.8f, 1.3f, 11.4f),
      inwardNormal = floatArrayOf(0.26f, 0f, -0.97f),
      tangentRight = floatArrayOf(0.97f, 0f, 0.26f),
      width = 4.2f,
      height = 1.8f,
      area = 7.56f,
      skyVisibility = 0.20f,
      isGlazedWindow = true,
    )

    assertEquals(
      null,
      InteriorWindowPortalDetector.selectSecondaryWallPortal(
        portals = listOf(eastDoor, sameFacadeDoor),
        primary = eastDoor,
      ),
    )
    assertTrue(
      InteriorWindowPortalDetector.selectSecondaryWallPortal(
        portals = listOf(eastDoor, sameFacadeDoor, southWingWindow),
        primary = eastDoor,
      ) === southWingWindow,
    )
  }

  @Test
  fun triangleSkyVisibilityIgnoresHostWallOpeningsWhileBlockingOutsideWalls() {
    val portal = WindowPortal(
      center = floatArrayOf(0f, 1.5f, 0f),
      inwardNormal = floatArrayOf(0f, 0f, -1f),
      tangentRight = floatArrayOf(1f, 0f, 0f),
      width = 2.4f,
      height = 2.2f,
      area = 5.28f,
      isGlazedWindow = true,
    )
    // A facade pier wall sitting at z=0 to the RIGHT of the window (x=2.0..5.0) —
    // coarse AABBs spanning the full wall would false-block the window hole, whereas exact
    // structural triangles outside x in [-1.5..1.5] leave the window opening clear.
    val sidePierTris = floatArrayOf(
      2.0f, 0f, 0.2f, 5.0f, 0f, 0.2f, 5.0f, 3.2f, 0.2f,
      2.0f, 0f, 0.2f, 5.0f, 3.2f, 0.2f, 2.0f, 3.2f, 0.2f,
    )
    val openVis = InteriorWindowPortalDetector.computeSkyVisibilityWithTriangles(portal, sidePierTris, 2)
    assertTrue("Open window pier should keep full sky visibility (was $openVis)", openVis >= 0.85f)

    // Now place a solid exterior blank wall 2.0m outside the glass (z=+2.0).
    val blockedTris = floatArrayOf(
      -5f, 0f, 2.0f, 5f, 0f, 2.0f, 5f, 8f, 2.0f,
      -5f, 0f, 2.0f, 5f, 8f, 2.0f, -5f, 8f, 2.0f,
    )
    val blockedVis = InteriorWindowPortalDetector.computeSkyVisibilityWithTriangles(portal, blockedTris, 2)
    assertEquals(0.20f, blockedVis, 0.01f)
  }

  @Test
  fun glazingRulesOuterShellExclusionAndLargerRoomSunRangeWorkAcrossProjects() {
    val assertTrue = { msg: String, cond: Boolean -> org.junit.Assert.assertTrue(msg, cond) }
    val assertFalse = { msg: String, cond: Boolean -> org.junit.Assert.assertFalse(msg, cond) }

    // Consistent opaque & translucent glazing recognition without false positives
    assertTrue(
      "Window.001 must count as glazing",
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isGlazingMaterialName("window.001"),
    )
    assertTrue(
      "Clear Glass must count as glazing",
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isGlazingMaterialName("clear glass"),
    )
    assertFalse(
      "Fiberglass insulation must NOT count as glazing",
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isGlazingMaterialName("fiberglass insulation"),
    )
    assertFalse(
      "Window - Exterior Wall must NOT count as glazing",
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isGlazingMaterialName("window - exterior wall"),
    )
    assertTrue(
      "Wall-mounted rug with Window material must be rejected as non-opening furniture",
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isNonOpeningFurnitureEntity("sono salmon rug.001"),
    )
    assertFalse(
      "Window frame entity must remain eligible opening",
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isNonOpeningFurnitureEntity("window"),
    )

    // Exterior enclosing outer wrapper cube (like interior2.glb Cube.005) vs real room meshes
    val roomEnv = com.google.android.filament.Box(0f, 1.35f, 0f, 2.0f, 1.35f, 3.0f)
    assertTrue(
      "12-tri closed outer box enclosing the room from outside must be detected as outer wrapper shell",
      com.example.viewer_flutter.renderer.shadows.ShadowCasterLodPolicy.isExteriorEnclosingShell(
        minX = -3.79f, maxX = 3.77f, minY = -0.20f, maxY = 3.12f, minZ = -3.32f, maxZ = 4.24f,
        envelope = roomEnv, triCount = 12,
      ),
    )
    assertFalse(
      "Actual room wall mesh touching the room envelope must NOT be hidden",
      com.example.viewer_flutter.renderer.shadows.ShadowCasterLodPolicy.isExteriorEnclosingShell(
        minX = -2.0f, maxX = 2.0f, minY = 0f, maxY = 2.7f, minZ = -3.0f, maxZ = 3.0f,
        envelope = roomEnv, triCount = 12,
      ),
    )
    assertFalse(
      "High-tri detailed interior architecture mesh must NOT be hidden as outer cube",
      com.example.viewer_flutter.renderer.shadows.ShadowCasterLodPolicy.isExteriorEnclosingShell(
        minX = -3.79f, maxX = 3.77f, minY = -0.20f, maxY = 3.12f, minZ = -3.32f, maxZ = 4.24f,
        envelope = roomEnv, triCount = 240,
      ),
    )

    // Medium/large loft interiors need > 16.5m sun shadow range so back-wall furniture casts shadows
    val sunSpec = com.example.viewer_flutter.renderer.shadows.ShadowSystemModule.resolveSunShadowSpec(
      isExterior = false,
      baseSceneDistance = 9.0,
      motion = false,
      resolution = 1024,
      cascades = 2,
    )
    assertTrue("Expected interior sun shadowFar >= 20m for 9m room distance, got ${sunSpec.shadowFar}", sunSpec.shadowFar >= 20f)

    // Blender/CAD boolean cutters (`CTRL_Hole`, `hidden_material`) must never plug windows
    assertTrue(
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isBooleanCutterName(
        "ctrl_hole",
        listOf("hidden_material"),
      ),
    )
    assertFalse(
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isBooleanCutterName(
        "plane.004",
        listOf("curtains fabric.001"),
      ),
    )
    assertFalse(
      com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isBooleanCutterName(
        "old painted wall",
        listOf("material.004"),
      ),
    )
  }
}
