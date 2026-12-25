package com.example.viewer_flutter.renderer.lighting

import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.LightManager
import com.google.android.filament.Scene

/**
 * Owns directional Filament sunlight entities (high-detail settled 3-cascade
 * and ultra-fast 1-cascade motion tier), plus dynamic angular-radius/cloud updates.
 */
internal class SunLightController(
  private val engine: Engine,
  private val scene: Scene,
  private val isExterior: Boolean,
) {
  private val sun: Int = EntityManager.get().create()
  private val sunMotion: Int = EntityManager.get().create()
  private val sunStudio: Int = EntityManager.get().create()
  private val sunNoShadow: Int = EntityManager.get().create()
  private var installed = false
  private var currentMotionTier = false
  private var studioExportActive = false
  private var shadowsActive = true
  private var sunEntersPortal = true

  private val activeLiveEntity: Int
    get() = when {
      !isExterior && !shadowsActive -> sunNoShadow
      !isExterior && !sunEntersPortal -> sunMotion
      else -> sun
    }

  private var lastSunR = 1.0f
  private var lastSunG = 0.95f
  private var lastSunB = 0.86f
  private var lastSunIntensity = 110000f
  private var lastCloudCover = 0.45f
  private var lastAngularRadius = 3.2f

  var direction: FloatArray = floatArrayOf(-0.42f, -0.78f, -0.46f)
    private set

  fun install(baseSceneDistance: Double) {
    currentMotionTier = false
    studioExportActive = false
    direction = floatArrayOf(-0.42f, -0.78f, -0.46f)

    val settledRes = 1024
    val settledCascades = if (isExterior) 2 else 1
    buildSunEntity(sun, buildShadowOptions(baseSceneDistance, motion = false, resolution = settledRes, cascades = settledCascades))

    val studioRes = if (isExterior) 2048 else 1536
    val studioCascades = if (isExterior) 3 else 1
    buildSunEntity(
      sunStudio,
      buildShadowOptions(
        baseSceneDistance = baseSceneDistance,
        motion = false,
        resolution = studioRes,
        cascades = studioCascades,
        studioExport = true,
      ),
    )

    if (isExterior) {
      buildSunEntity(sunMotion, buildShadowOptions(baseSceneDistance, motion = true, resolution = 256, cascades = 1))
    } else {
      buildSunEntity(sunMotion, buildShadowOptions(baseSceneDistance, motion = false, resolution = 512, cascades = 1))
      LightManager.Builder(LightManager.Type.SUN)
        .color(1.0f, 0.95f, 0.86f)
        .intensity(0f)
        .direction(direction[0], direction[1], direction[2])
        .sunAngularRadius(3.2f)
        .sunHaloSize(10.0f)
        .sunHaloFalloff(80.0f)
        .castShadows(false)
        .build(engine, sunNoShadow)
    }

    shadowsActive = true
    scene.addEntity(sun)
    installed = true
  }

  private fun buildSunEntity(entity: Int, shadowOptions: LightManager.ShadowOptions) {
    LightManager.Builder(LightManager.Type.SUN)
      .color(1.0f, 0.95f, 0.86f)
      .intensity(110000f)
      .direction(direction[0], direction[1], direction[2])
      .sunAngularRadius(3.2f)
      .sunHaloSize(10.0f)
      .sunHaloFalloff(80.0f)
      .castShadows(true)
      .shadowOptions(shadowOptions)
      .build(engine, entity)
  }

  fun update(
    dx: Float,
    dy: Float,
    dz: Float,
    sunR: Float,
    sunG: Float,
    sunB: Float,
    sunIntensity: Float,
    cloudCover: Float,
    baseAngularRadius: Float,
  ) {
    direction = floatArrayOf(dx, dy, dz)
    lastSunR = sunR
    lastSunG = sunG
    lastSunB = sunB
    lastSunIntensity = sunIntensity
    lastCloudCover = cloudCover
    lastAngularRadius = baseAngularRadius
    val lm = engine.lightManager
    val direct = if (isExterior) 1f else 1f - 0.94f * cloudCover * cloudCover
    val dynamicAngularRadius = if (isExterior) {
      (baseAngularRadius + cloudCover * 3.2f).coerceIn(2.0f, 10.0f)
    } else {
      (baseAngularRadius + 3.4f + cloudCover * 3.5f).coerceIn(6.5f, 11.5f)
    }

    fun syncEntity(entity: Int) {
      val inst = lm.getInstance(entity)
      if (inst != 0) {
        lm.setDirection(inst, dx, dy, dz)
        lm.setColor(inst, sunR, sunG, sunB)
        lm.setIntensity(inst, sunIntensity * direct)
        lm.setSunAngularRadius(inst, dynamicAngularRadius)
      }
    }
    syncEntity(sun)
    syncEntity(sunStudio)
    syncEntity(sunMotion)
    if (!isExterior) {
      syncEntity(sunNoShadow)
    }
  }

  fun setShadowsEnabled(enabled: Boolean) {
    if (!installed || isExterior || studioExportActive || shadowsActive == enabled) return
    val prevEntity = activeLiveEntity
    shadowsActive = enabled
    val nextEntity = activeLiveEntity
    if (prevEntity != nextEntity) {
      scene.removeEntity(prevEntity)
      scene.addEntity(nextEntity)
      update(
        direction[0], direction[1], direction[2],
        lastSunR, lastSunG, lastSunB,
        lastSunIntensity, lastCloudCover, lastAngularRadius,
      )
    }
  }

  fun setSunEntersPortal(enters: Boolean) {
    if (!installed || isExterior || sunEntersPortal == enters) return
    val prevEntity = activeLiveEntity
    sunEntersPortal = enters
    val nextEntity = activeLiveEntity
    if (!studioExportActive && prevEntity != nextEntity) {
      scene.removeEntity(prevEntity)
      scene.addEntity(nextEntity)
      update(
        direction[0], direction[1], direction[2],
        lastSunR, lastSunG, lastSunB,
        lastSunIntensity, lastCloudCover, lastAngularRadius,
      )
    }
  }

  fun setStudioExport(enabled: Boolean) {
    if (!installed || studioExportActive == enabled) return
    studioExportActive = enabled
    val liveEntity = activeLiveEntity
    if (enabled) {
      scene.removeEntity(liveEntity)
      scene.addEntity(sunStudio)
      update(
        direction[0], direction[1], direction[2],
        lastSunR, lastSunG, lastSunB,
        lastSunIntensity, lastCloudCover, lastAngularRadius,
      )
    } else {
      scene.removeEntity(sunStudio)
      scene.addEntity(liveEntity)
    }
  }

  fun setMotionTier(motion: Boolean) {
    // Keep the primary directional sun & shadow cascades steady during orbit to prevent
    // jarring shadow-resolution / cascade-distance flicker pops on every drag start/stop.
    currentMotionTier = motion
  }

  private fun buildShadowOptions(
    baseSceneDistance: Double,
    motion: Boolean,
    resolution: Int,
    cascades: Int,
    studioExport: Boolean = false,
  ): LightManager.ShadowOptions = LightManager.ShadowOptions().apply {
    mapSize = resolution
    shadowCascades = cascades
    stable = true
    shadowFar = if (isExterior) {
      val maxDist = when {
        studioExport -> if (baseSceneDistance > 140.0) 1800.0 else 160.0
        motion -> 95.0
        baseSceneDistance > 140.0 -> 1400.0
        else -> 95.0
      }
      val factor = if (studioExport) 2.5 else if (motion) 1.4 else 2.0
      val minDist = if (studioExport) 55.0 else if (motion) 30.0 else 38.0
      (baseSceneDistance * factor).coerceIn(minDist, maxDist).toFloat()
    } else {
      (baseSceneDistance * 3.2).coerceIn(14.0, 22.0).toFloat()
    }
    cascadeSplitPositions = when {
      cascades >= 3 -> floatArrayOf(0.26f, 0.60f)
      cascades == 2 -> floatArrayOf(0.32f)
      else -> floatArrayOf(0.5f)
    }
    normalBias = if (isExterior) {
      (0.95 + baseSceneDistance * 0.003).coerceIn(0.95, 1.85).toFloat()
    } else if (studioExport) {
      0.22f
    } else {
      0.16f
    }
    constantBias = if (isExterior) {
      (baseSceneDistance * 0.000018).coerceIn(0.00065, 0.0036).toFloat()
    } else {
      0.00018f
    }
    shadowBulbRadius = if (studioExport) (if (isExterior) 0.10f else 0.14f) else (if (isExterior) 0.11f else 0.13f)
    lispsm = false
    screenSpaceContactShadows = false
    elvsm = false
    blurWidth = if (studioExport) (if (isExterior) 3.4f else 3.5f) else (if (isExterior) 4.4f else 0.0f)
  }

  fun destroy() {
    if (installed) {
      val liveEntity = if (studioExportActive) sunStudio else activeLiveEntity
      scene.removeEntity(liveEntity)
      installed = false
    }
    engine.destroyEntity(sun)
    EntityManager.get().destroy(sun)
    engine.destroyEntity(sunStudio)
    EntityManager.get().destroy(sunStudio)
    engine.destroyEntity(sunMotion)
    EntityManager.get().destroy(sunMotion)
    engine.destroyEntity(sunNoShadow)
    EntityManager.get().destroy(sunNoShadow)
  }
}
