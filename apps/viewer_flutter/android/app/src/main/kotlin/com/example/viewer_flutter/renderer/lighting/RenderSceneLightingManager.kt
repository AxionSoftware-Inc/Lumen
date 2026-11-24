package com.example.viewer_flutter

import android.content.Context
import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndirectLight
import com.google.android.filament.LightManager
import com.google.android.filament.Scene
import com.google.android.filament.Skybox
import com.google.android.filament.Texture
import com.google.android.filament.utils.KTX1Loader
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Manages Filament architectural sun, fill lights, HDRI environment / IBL,
 * and lighting presets for the BIM viewport.
 */
internal class RenderSceneLightingManager(
  private val host: Host,
) {
  interface Host {
    val context: Context
    val engine: Engine?
    val scene: Scene?
    val projectionMode: String
    val orbitYawRadians: Double
    val shadowsEnabled: Boolean
    val displayStyle: String

    fun onStatusUpdate(message: String)
  }

  var indirectLight: IndirectLight? = null
    private set
  var indirectLightTexture: Texture? = null
    private set
  var hdriSkybox: Skybox? = null
    private set
  var hdriSkyboxTexture: Texture? = null
    private set
  var sunLightEntity: Int? = null
    private set
  var fillLightEntity: Int? = null
    private set

  fun createSunLight(engine: Engine) {
    val entity = EntityManager.get().create()
    val shadowOptions = LightManager.ShadowOptions().apply {
      mapSize = 1024
      shadowCascades = 1
      constantBias = 0.002f
      normalBias = 1.0f
      shadowNearHint = 0.1f
      shadowFarHint = 80.0f
      shadowFar = 100.0f
      stable = true
      lispsm = false
      screenSpaceContactShadows = false
    }
    try {
      LightManager.Builder(LightManager.Type.SUN)
        .color(1.0f, 0.97f, 0.92f)
        .intensity(BIM_SUN_INTENSITY)
        .direction(-0.577f, -0.707f, 0.408f)
        .sunAngularRadius(BIM_SUN_ANGULAR_RADIUS)
        .castShadows(host.shadowsEnabled)
        .shadowOptions(shadowOptions)
        .build(engine, entity)
      host.scene?.addEntity(entity)
      sunLightEntity = entity
      updateSunLightDirection(host.projectionMode)
      Log.i("RenderSceneHostView", "Fixed sun light enabled with cached CSM shadow map.")
    } catch (error: Throwable) {
      EntityManager.get().destroy(entity)
      Log.e("RenderSceneHostView", "Failed to create fixed sun light", error)
    }
  }

  fun createFillLight(engine: Engine) {
    val entity = EntityManager.get().create()
    try {
      LightManager.Builder(LightManager.Type.SUN)
        .color(0.92f, 0.94f, 0.98f)
        .intensity(26000.0f)
        .direction(0.577f, -0.707f, -0.408f)
        .sunAngularRadius(0.045f)
        .castLight(true)
        .castShadows(false)
        .build(engine, entity)
      host.scene?.addEntity(entity)
      fillLightEntity = entity
    } catch (error: Throwable) {
      EntityManager.get().destroy(entity)
      Log.e("RenderSceneHostView", "Failed to create fill light", error)
    }
  }

  fun updateSunLightDirection(mode: String = host.projectionMode) {
    val engine = host.engine ?: return
    val lm = engine.lightManager
    val sunEntity = this.sunLightEntity
    if (sunEntity != null) {
      val instance = lm.getInstance(sunEntity)
      if (instance != 0) {
        val dir = RenderSceneLightingMath.calculateSunDirection(mode, host.orbitYawRadians)
        lm.setDirection(instance, dir[0], dir[1], dir[2])
      }
    }
    val fillEntity = this.fillLightEntity
    if (fillEntity != null) {
      val fillInstance = lm.getInstance(fillEntity)
      if (fillInstance != 0) {
        val fillDir = RenderSceneLightingMath.calculateFillDirection(mode, host.orbitYawRadians)
        lm.setDirection(fillInstance, fillDir[0], fillDir[1], fillDir[2])
      }
    }
  }

  fun realShadowVisible(mode: String = host.projectionMode): Boolean =
    RenderSceneLightingMath.realShadowVisible(host.shadowsEnabled, sunLightEntity != null, mode, host.displayStyle)

  fun supportsFilamentShadows(mode: String = host.projectionMode): Boolean =
    RenderSceneLightingMath.supportsFilamentShadows(mode)

  fun applyDisplayLightingPreset() {
    val engine = host.engine
    val lm = engine?.lightManager
    val sun = sunLightEntity
    val fill = fillLightEntity

    val isShadowed = host.shadowsEnabled && supportsFilamentShadows(host.projectionMode)
    val hasIbl = indirectLight != null

    // Keep ambient IBL lighting balanced and stable across all modes.
    // Overdriving IBL to 30,000 lx without directional light causes specular
    // scintillation, dithering noise, and quantization grain during camera orbit.
    if (hasIbl) {
      indirectLight?.intensity = BIM_IBL_INTENSITY
    }

    // Directional architectural sun light:
    // Direct light (Lambertian diffuse N.L) provides clean, static facet shading
    // in world space that is completely stable during camera orbit.
    // Shadows are toggled via setShadowCaster and filamentView.setShadowingEnabled.
    if (lm != null && sun != null) {
      val sunInst = lm.getInstance(sun)
      if (sunInst != 0) {
        lm.setIntensity(sunInst, BIM_SUN_INTENSITY)
        lm.setShadowCaster(sunInst, isShadowed)
      }
    }

    // Balanced fill light (counter-directional):
    // In shadowed mode, fill is reduced to preserve crisp architectural shadow contrast.
    // In unshadowed mode, provide gentle fill (12,000 lx) so reverse facades stay readable.
    if (lm != null && fill != null) {
      val fillInst = lm.getInstance(fill)
      if (fillInst != 0) {
        val fillIntensity = if (isShadowed) (if (hasIbl) 0.0f else 8000.0f) else 12000.0f
        lm.setIntensity(fillInst, fillIntensity)
        lm.setShadowCaster(fillInst, false)
      }
    }
  }

  fun loadHdriEnvironment(engine: Engine): Boolean {
    return try {
      val iblBundle = KTX1Loader.createIndirectLight(
        engine,
        readAssetBuffer("envs/default/default_env_ibl.ktx"),
        KTX1Loader.Options(),
      )
      val skyboxBundle = KTX1Loader.createSkybox(
        engine,
        readAssetBuffer("envs/default/default_env_skybox.ktx"),
        KTX1Loader.Options(),
      )
      indirectLight = iblBundle.indirectLight
      indirectLightTexture = iblBundle.cubemap
      applyDisplayLightingPreset()
      hdriSkybox = skyboxBundle.skybox
      hdriSkyboxTexture = skyboxBundle.cubemap
      host.scene?.indirectLight = indirectLight
      host.onStatusUpdate("HDRI environment loaded; stable IBL lighting enabled.")
      true
    } catch (error: Throwable) {
      host.onStatusUpdate("HDRI environment unavailable; using neutral skybox.")
      Log.w("RenderSceneHostView", "HDRI load failed: ${error.message ?: error::class.java.simpleName}", error)
      false
    }
  }

  private fun readAssetBuffer(path: String): ByteBuffer {
    val bytes = host.context.assets.open(path).use { input -> input.readBytes() }
    return ByteBuffer.allocateDirect(bytes.size)
      .order(ByteOrder.nativeOrder())
      .apply {
        put(bytes)
        flip()
      }
  }

  fun destroyLights(engine: Engine, scene: Scene?) {
    sunLightEntity?.let { entity ->
      scene?.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    sunLightEntity = null
    fillLightEntity?.let { entity ->
      scene?.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    fillLightEntity = null
    indirectLight?.let { light ->
      engine.destroyIndirectLight(light)
    }
    indirectLight = null
    indirectLightTexture?.let { texture ->
      engine.destroyTexture(texture)
    }
    indirectLightTexture = null
    hdriSkybox?.let { box ->
      engine.destroySkybox(box)
    }
    hdriSkybox = null
    hdriSkyboxTexture?.let { texture ->
      engine.destroyTexture(texture)
    }
    hdriSkyboxTexture = null
  }
}
