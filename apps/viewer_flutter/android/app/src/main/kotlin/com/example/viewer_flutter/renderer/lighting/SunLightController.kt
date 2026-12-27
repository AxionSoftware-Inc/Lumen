package com.example.viewer_flutter.renderer.lighting

import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.LightManager
import com.google.android.filament.Scene

/**
 * Owns directional Filament sunlight entities (`sun` for live viewport and
 * `sunStudio` for photo/video export). Dynamic shadow-caster toggling and
 * interior direct-intensity fading are controlled centrally by [ShadowSystemModule.ShadowPlan].
 */
internal class SunLightController(
  private val engine: Engine,
  private val scene: Scene,
  private val isExterior: Boolean,
) {
  private val sun: Int = EntityManager.get().create()
  private val sunStudio: Int = EntityManager.get().create()
  private var installed = false
  private var attachedToScene = false
  private var studioExportActive = false
  private var shadowsActive = true
  private var enclosedRoomActive = false
  private var installedSceneDistance = 10.0
  private var lastSunR = 1.0f
  private var lastSunG = 0.95f
  private var lastSunB = 0.86f
  private var lastIntensity = 110000f
  private var lastAngularRadius = 3.2f

  private val activeLiveEntity: Int
    get() = if (studioExportActive) sunStudio else sun

  var direction: FloatArray = floatArrayOf(-0.42f, -0.78f, -0.46f)
    private set

  fun install(baseSceneDistance: Double) {
    studioExportActive = false
    shadowsActive = true
    enclosedRoomActive = false
    installedSceneDistance = baseSceneDistance
    lastSunR = 1.0f
    lastSunG = 0.95f
    lastSunB = 0.86f
    lastIntensity = 110000f
    lastAngularRadius = 3.2f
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

    scene.addEntity(sun)
    attachedToScene = true
    installed = true
  }

  private fun buildSunEntity(entity: Int, shadowOptions: LightManager.ShadowOptions) {
    val lm = engine.lightManager
    if (lm.hasComponent(entity)) {
      lm.destroy(entity)
    }
    LightManager.Builder(LightManager.Type.SUN)
      .color(lastSunR, lastSunG, lastSunB)
      .intensity(lastIntensity)
      .direction(direction[0], direction[1], direction[2])
      .sunAngularRadius(lastAngularRadius)
      .sunHaloSize(10.0f)
      .sunHaloFalloff(80.0f)
      .castShadows(shadowsActive)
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
    directIntensityScale: Float = 1.0f,
  ) {
    direction = floatArrayOf(dx, dy, dz)
    val lm = engine.lightManager
    val direct = if (isExterior) 1f else 1f - 0.94f * cloudCover * cloudCover
    val finalIntensity = (sunIntensity * direct * directIntensityScale).coerceAtLeast(0f)
    val dynamicAngularRadius = if (isExterior) {
      (baseAngularRadius + cloudCover * 3.2f).coerceIn(2.0f, 10.0f)
    } else {
      (baseAngularRadius + 3.4f + cloudCover * 3.5f).coerceIn(6.5f, 11.5f)
    }
    lastSunR = sunR
    lastSunG = sunG
    lastSunB = sunB
    lastIntensity = finalIntensity
    lastAngularRadius = dynamicAngularRadius

    fun syncEntity(entity: Int) {
      val inst = lm.getInstance(entity)
      if (inst != 0) {
        lm.setDirection(inst, dx, dy, dz)
        lm.setColor(inst, sunR, sunG, sunB)
        lm.setIntensity(inst, finalIntensity)
        lm.setSunAngularRadius(inst, dynamicAngularRadius)
      }
    }
    syncEntity(sun)
    syncEntity(sunStudio)
    if (installed) {
      val shouldAttach = isExterior || finalIntensity > 0.01f
      if (shouldAttach && !attachedToScene) {
        scene.addEntity(activeLiveEntity)
        attachedToScene = true
      } else if (!shouldAttach && attachedToScene) {
        scene.removeEntity(activeLiveEntity)
        attachedToScene = false
      }
    }
  }

  fun setShadowsEnabled(enabled: Boolean) {
    if (!installed || shadowsActive == enabled) return
    shadowsActive = enabled
    val lm = engine.lightManager
    lm.getInstance(sun).takeIf { it != 0 }?.let { lm.setShadowCaster(it, enabled) }
    lm.getInstance(sunStudio).takeIf { it != 0 }?.let { lm.setShadowCaster(it, enabled) }
  }

  fun setEnclosedRoom(enclosed: Boolean, baseSceneDistance: Double = installedSceneDistance) {
    if (!installed || !isExterior || enclosedRoomActive == enclosed) return
    enclosedRoomActive = enclosed
    installedSceneDistance = baseSceneDistance
    buildSunEntity(sun, buildShadowOptions(baseSceneDistance, motion = false, resolution = 1024, cascades = 2))
    buildSunEntity(sunStudio, buildShadowOptions(baseSceneDistance, motion = false, resolution = 2048, cascades = 3, studioExport = true))
  }

  fun setStudioExport(enabled: Boolean) {
    if (!installed || studioExportActive == enabled) return
    val prev = activeLiveEntity
    studioExportActive = enabled
    val next = activeLiveEntity
    if (attachedToScene) {
      scene.removeEntity(prev)
      scene.addEntity(next)
    }
  }

  private fun buildShadowOptions(
    baseSceneDistance: Double,
    motion: Boolean,
    resolution: Int,
    cascades: Int,
    studioExport: Boolean = false,
  ): LightManager.ShadowOptions = ShadowSystemModule.buildSunShadowOptions(
    isExterior = isExterior,
    baseSceneDistance = baseSceneDistance,
    motion = motion,
    resolution = resolution,
    cascades = cascades,
    studioExport = studioExport,
    enclosedRoom = enclosedRoomActive,
  )

  fun destroy() {
    if (installed) {
      if (attachedToScene) {
        scene.removeEntity(activeLiveEntity)
        attachedToScene = false
      }
      installed = false
    }
    engine.destroyEntity(sun)
    EntityManager.get().destroy(sun)
    engine.destroyEntity(sunStudio)
    EntityManager.get().destroy(sunStudio)
  }
}
