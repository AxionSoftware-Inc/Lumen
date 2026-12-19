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
  private var installed = false
  private var currentMotionTier = false

  var direction: FloatArray = floatArrayOf(-0.42f, -0.78f, -0.46f)
    private set

  fun install(baseSceneDistance: Double) {
    currentMotionTier = false
    direction = floatArrayOf(-0.42f, -0.78f, -0.46f)

    val settledRes = if (isExterior) 2048 else 768
    val settledCascades = if (isExterior) 3 else 1
    buildSunEntity(sun, buildShadowOptions(baseSceneDistance, motion = false, resolution = settledRes, cascades = settledCascades))

    if (isExterior) {
      buildSunEntity(sunMotion, buildShadowOptions(baseSceneDistance, motion = true, resolution = 256, cascades = 1))
    }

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
    val lm = engine.lightManager
    val direct = if (isExterior) 1f else 1f - 0.94f * cloudCover * cloudCover
    val dynamicAngularRadius = (baseAngularRadius + cloudCover * 3.2f).coerceIn(2.0f, 10.0f)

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
    if (isExterior) syncEntity(sunMotion)
  }

  fun setMotionTier(motion: Boolean) {
    if (!installed || !isExterior || currentMotionTier == motion) return
    currentMotionTier = motion
    if (motion) {
      scene.removeEntity(sun)
      scene.addEntity(sunMotion)
    } else {
      scene.removeEntity(sunMotion)
      scene.addEntity(sun)
    }
  }

  private fun buildShadowOptions(
    baseSceneDistance: Double,
    motion: Boolean,
    resolution: Int,
    cascades: Int,
  ): LightManager.ShadowOptions = LightManager.ShadowOptions().apply {
    mapSize = resolution
    shadowCascades = cascades
    stable = true
    shadowFar = if (isExterior) {
      val maxDist = if (motion) 120.0 else 5000.0
      val factor = if (motion) 1.4 else 2.2
      val minDist = if (motion) 30.0 else 45.0
      (baseSceneDistance * factor).coerceIn(minDist, maxDist).toFloat()
    } else {
      (baseSceneDistance * 3.5).coerceIn(18.0, 28.0).toFloat()
    }
    cascadeSplitPositions = if (cascades >= 3) floatArrayOf(0.28f, 0.62f) else floatArrayOf(0.5f)
    normalBias = if (isExterior) (0.55 + baseSceneDistance * 0.0025).coerceIn(0.55, 1.35).toFloat() else 0.24f
    constantBias = if (isExterior) (baseSceneDistance * 0.000014).coerceIn(0.00045, 0.0032).toFloat() else 0.00022f
    shadowBulbRadius = if (isExterior) 0.038f else 0.065f
    lispsm = false
    screenSpaceContactShadows = false
    elvsm = false
    blurWidth = if (isExterior) (if (motion) 0.0f else 1.5f) else 3.2f
  }

  fun destroy() {
    if (installed) {
      scene.removeEntity(if (currentMotionTier && isExterior) sunMotion else sun)
      installed = false
    }
    engine.destroyEntity(sun)
    EntityManager.get().destroy(sun)
    engine.destroyEntity(sunMotion)
    EntityManager.get().destroy(sunMotion)
  }
}
