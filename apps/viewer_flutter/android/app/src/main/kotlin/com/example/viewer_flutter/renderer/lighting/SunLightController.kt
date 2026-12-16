package com.example.viewer_flutter.renderer.lighting

import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.LightManager
import com.google.android.filament.Scene

/**
 * Owns the directional Filament sunlight entity, shadow cascade configuration,
 * and dynamic angular-radius/cloud attenuation updates across interior and
 * exterior scenes.
 */
internal class SunLightController(
  private val engine: Engine,
  private val scene: Scene,
  private val isExterior: Boolean,
) {
  private val sun: Int = EntityManager.get().create()
  private var installed = false

  var direction: FloatArray = floatArrayOf(-0.42f, -0.78f, -0.46f)
    private set

  fun install(baseSceneDistance: Double) {
    val resolution = if (isExterior) 2048 else 768
    val cascades = if (isExterior) 3 else 1
    val shadowOptions = LightManager.ShadowOptions().apply {
      mapSize = resolution
      shadowCascades = cascades
      stable = true
      shadowFar = if (isExterior) {
        (baseSceneDistance * 2.2).coerceIn(45.0, 5000.0).toFloat()
      } else {
        (baseSceneDistance * 3.5).coerceIn(18.0, 28.0).toFloat()
      }
      cascadeSplitPositions = if (isExterior) floatArrayOf(0.28f, 0.62f) else floatArrayOf(0.5f)
      normalBias = if (isExterior) (0.55 + baseSceneDistance * 0.0025).coerceIn(0.55, 1.35).toFloat() else 0.24f
      constantBias = if (isExterior) (baseSceneDistance * 0.000014).coerceIn(0.00045, 0.0032).toFloat() else 0.00022f
      shadowBulbRadius = if (isExterior) 0.038f else 0.065f
      // Keep LiSPSM disabled so shadow edges stay rock-steady during orbit; half-res SSCT
      // handles tight contact grounding while FP16 VSM delivers dot-free Gaussian penumbras.
      lispsm = false
      screenSpaceContactShadows = false
      elvsm = false
      blurWidth = if (isExterior) 1.5f else 3.2f
    }
    direction = floatArrayOf(-0.42f, -0.78f, -0.46f)
    LightManager.Builder(LightManager.Type.SUN)
      .color(1.0f, 0.95f, 0.86f)
      .intensity(110000f)
      .direction(direction[0], direction[1], direction[2])
      .sunAngularRadius(3.2f)
      .sunHaloSize(10.0f)
      .sunHaloFalloff(80.0f)
      .castShadows(true)
      .shadowOptions(shadowOptions)
      .build(engine, sun)
    scene.addEntity(sun)
    installed = true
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
    val sunInstance = lm.getInstance(sun)
    if (sunInstance != 0) {
      lm.setDirection(sunInstance, dx, dy, dz)
      lm.setColor(sunInstance, sunR, sunG, sunB)
      val direct = if (isExterior) 1f else 1f - 0.94f * cloudCover * cloudCover
      lm.setIntensity(sunInstance, sunIntensity * direct)
      val dynamicAngularRadius = (baseAngularRadius + cloudCover * 3.2f).coerceIn(2.0f, 10.0f)
      lm.setSunAngularRadius(sunInstance, dynamicAngularRadius)
    }
  }

  fun destroy() {
    if (installed) {
      scene.removeEntity(sun)
      installed = false
    }
    engine.destroyEntity(sun)
    EntityManager.get().destroy(sun)
  }
}
