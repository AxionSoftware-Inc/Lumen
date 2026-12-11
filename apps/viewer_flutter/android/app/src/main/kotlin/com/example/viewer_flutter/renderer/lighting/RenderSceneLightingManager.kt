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
  var sunAzimuthDegrees: Double = 215.0
    private set
  var sunAltitudeDegrees: Double = 42.0
    private set
  var shadowIntensity: Double = 0.45
    private set
  var shadowSoftness: String = "sharp"
    private set
  var sectionSunCutThrough: Boolean = true
    private set
  var ambientLightIntensity: Double = 1.0
    private set
  private var lastShadowFar: Float = 140.0f
  private var lastSunSectionMode: Boolean = false

  fun updateSunSettings(
    azimuthDegrees: Double? = null,
    altitudeDegrees: Double? = null,
    intensity: Double? = null,
    softness: String? = null,
    sunCutThrough: Boolean? = null,
    ambientIntensity: Double? = null,
  ): Boolean {
    var changed = false
    var recreateSun = false
    if (azimuthDegrees != null && kotlin.math.abs(sunAzimuthDegrees - azimuthDegrees) > 1e-3) {
      sunAzimuthDegrees = azimuthDegrees.coerceIn(0.0, 360.0)
      changed = true
    }
    if (altitudeDegrees != null && kotlin.math.abs(sunAltitudeDegrees - altitudeDegrees) > 1e-3) {
      sunAltitudeDegrees = altitudeDegrees.coerceIn(15.0, 80.0)
      changed = true
    }
    if (intensity != null && kotlin.math.abs(shadowIntensity - intensity) > 1e-3) {
      shadowIntensity = intensity.coerceIn(0.10, 0.90)
      changed = true
    }
    if (softness != null && shadowSoftness != softness) {
      shadowSoftness = softness
      changed = true
      recreateSun = true
    }
    if (sunCutThrough != null && sectionSunCutThrough != sunCutThrough) {
      sectionSunCutThrough = sunCutThrough
      changed = true
    }
    if (ambientIntensity != null && kotlin.math.abs(ambientLightIntensity - ambientIntensity) > 1e-3) {
      ambientLightIntensity = ambientIntensity.coerceIn(0.5, 1.6)
      changed = true
    }
    if (recreateSun) {
      host.engine?.let { recreateSunLight(it) }
    }
    if (changed) {
      updateSunLightDirection(host.projectionMode)
      applyDisplayLightingPreset()
    }
    return changed
  }

  fun updateShadowRange(bounds: SceneBounds?) {
    val engine = host.engine ?: return
    val targetFar = RenderSceneLightingMath.calculateDynamicShadowFar(bounds)
    if (kotlin.math.abs(targetFar - lastShadowFar) < 24.0f) return
    lastShadowFar = targetFar
    recreateSunLight(engine)
  }

  private fun recreateSunLight(
    engine: Engine,
    mode: String = host.projectionMode,
  ) {
    sunLightEntity?.let { entity ->
      host.scene?.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      sunLightEntity = null
    }
    createSunLight(engine, mode)
  }

  fun createSunLight(
    engine: Engine,
    mode: String = host.projectionMode,
  ) {
    val isSection = mode == "section"
    lastSunSectionMode = isSection
    val entity = EntityManager.get().create()
    val isSharp = shadowSoftness == "sharp"
    val isSoft = shadowSoftness == "soft"
    val shadowOptions = LightManager.ShadowOptions().apply {
      if (isSection) {
        mapSize = 2048
        shadowCascades = 1
        constantBias = 0.0012f
        normalBias = 0.65f
        shadowNearHint = 0.5f
        shadowFarHint = 150.0f
        shadowFar = 0.0f
        stable = false
        lispsm = false
        screenSpaceContactShadows = false
      } else {
        mapSize = when (shadowSoftness) {
          "soft" -> 1024
          "sharp" -> 2048
          else -> 1536
        }
        shadowCascades = 2
        cascadeSplitPositions[0] = 0.28f
        constantBias = if (isSharp) 0.0022f else if (isSoft) 0.0032f else 0.0026f
        normalBias = if (isSharp) 0.90f else if (isSoft) 1.35f else 1.10f
        shadowNearHint = 1.0f
        shadowFarHint = 450.0f
        shadowFar = 650.0f
        stable = true
        lispsm = false
        screenSpaceContactShadows = false
      }
    }
    val angularRadius = when (shadowSoftness) {
      "sharp" -> 0.54f
      "soft" -> 6.0f
      else -> 2.2f
    }
    try {
      LightManager.Builder(LightManager.Type.SUN)
        .color(1.0f, 0.97f, 0.92f)
        .intensity(BIM_SUN_INTENSITY)
        .direction(-0.577f, -0.707f, 0.408f)
        .sunAngularRadius(angularRadius)
        .castShadows(true)
        .shadowOptions(shadowOptions)
        .build(engine, entity)
      host.scene?.addEntity(entity)
      sunLightEntity = entity
      updateSunLightDirection(mode)
      applyDisplayLightingPreset()
      Log.i("RenderSceneHostView", "Fixed sun light enabled with cached CSM shadow map.")
    } catch (error: Throwable) {
      EntityManager.get().destroy(entity)
      Log.e("RenderSceneHostView", "Failed to create fixed sun light", error)
    }
  }

  fun createFillLight(engine: Engine) {
    val entity = EntityManager.get().create()
    try {
      LightManager.Builder(LightManager.Type.DIRECTIONAL)
        .color(0.92f, 0.94f, 0.98f)
        .intensity(26000.0f)
        .direction(0.577f, -0.707f, -0.408f)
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
    val isSection = mode == "section"
    if (sunLightEntity != null && isSection != lastSunSectionMode) {
      recreateSunLight(engine, mode)
      return
    }
    val lm = engine.lightManager
    val sunEntity = this.sunLightEntity
    if (sunEntity != null) {
      val instance = lm.getInstance(sunEntity)
      if (instance != 0) {
        val dir = RenderSceneLightingMath.calculateSunDirection(
          mode,
          host.orbitYawRadians,
          sunAzimuthDegrees,
          sunAltitudeDegrees,
          sectionSunCutThrough,
        )
        lm.setDirection(instance, dir[0], dir[1], dir[2])
      }
    }
    val fillEntity = this.fillLightEntity
    if (fillEntity != null) {
      val fillInstance = lm.getInstance(fillEntity)
      if (fillInstance != 0) {
        val fillDir = RenderSceneLightingMath.calculateFillDirection(
          mode,
          host.orbitYawRadians,
          sunAzimuthDegrees,
          sunAltitudeDegrees,
        )
        lm.setDirection(fillInstance, fillDir[0], fillDir[1], fillDir[2])
      }
    }
  }

  fun realShadowVisible(mode: String = host.projectionMode): Boolean =
    RenderSceneLightingMath.realShadowVisible(
      host.shadowsEnabled,
      sunLightEntity != null,
      mode,
      host.displayStyle,
    )

  fun supportsFilamentShadows(mode: String = host.projectionMode): Boolean =
    RenderSceneLightingMath.supportsFilamentShadows(mode)

  fun applyDisplayLightingPreset() {
    val engine = host.engine
    val lm = engine?.lightManager
    val sun = sunLightEntity
    val fill = fillLightEntity

    val isSection = host.projectionMode == "section"
    val isShadowed = host.shadowsEnabled && supportsFilamentShadows(host.projectionMode)
    val isSolid = host.displayStyle == "solid"
    val hasIbl = indirectLight != null

    // Keep ambient IBL lighting balanced and stable across all modes.
    // When shadows are enabled, scale ambient IBL & fill contrast by shadowIntensity
    // so users can tune crisp Revit shadow depth without crushing shaded facades.
    val ambScale = ambientLightIntensity.toFloat().coerceIn(0.5f, 1.6f)
    if (hasIbl) {
      val targetIbl = when {
        isSection && isShadowed -> (15500.0f - (shadowIntensity.toFloat() * 7500.0f)).coerceIn(8500.0f, 14500.0f)
        isSection -> 16500.0f
        isShadowed && isSolid -> (20000.0f - (shadowIntensity.toFloat() * 12000.0f)).coerceIn(8000.0f, 19000.0f)
        isShadowed -> (17000.0f - (shadowIntensity.toFloat() * 11000.0f)).coerceIn(6500.0f, 16000.0f)
        else -> BIM_IBL_INTENSITY
      }
      indirectLight?.intensity = targetIbl * ambScale
    }

    if (lm != null && sun != null) {
      val sunInst = lm.getInstance(sun)
      if (sunInst != 0) {
        val targetSun = when {
          isSection && isShadowed -> (88000.0f + (shadowIntensity.toFloat() * 48000.0f)).coerceIn(88000.0f, 125000.0f)
          isSection -> 42000.0f
          isShadowed && isSolid -> (85000.0f + (shadowIntensity.toFloat() * 50000.0f)).coerceIn(85000.0f, 135000.0f)
          isShadowed -> (75000.0f + (shadowIntensity.toFloat() * 48000.0f)).coerceIn(75000.0f, 125000.0f)
          else -> BIM_SUN_INTENSITY
        }
        lm.setIntensity(sunInst, targetSun)
        lm.setShadowCaster(sunInst, isShadowed)
      }
    }

    if (lm != null && fill != null) {
      val fillInst = lm.getInstance(fill)
      if (fillInst != 0) {
        val fillIntensity = when {
          isSection && isShadowed -> (7000.0f - (shadowIntensity.toFloat() * 3500.0f)).coerceIn(3800.0f, 6500.0f) * ambScale
          isSection -> 11000.0f * ambScale
          isShadowed -> (9000.0f - (shadowIntensity.toFloat() * 6500.0f)).coerceIn(2500.0f, 8500.0f) * ambScale
          else -> 24000.0f * ambScale
        }
        lm.setIntensity(fillInst, fillIntensity)
        lm.setShadowCaster(fillInst, false)
      }
    }
  }

  fun loadHdriEnvironment(engine: Engine): Boolean {
    return try {
      // The packaged prefiltered environment provides both diffuse lighting and
      // reflection mipmaps. Keep the viewport background independent so existing
      // theme and CAD view controls still work.
      val environment = KTX1Loader.createIndirectLight(
        engine,
        readAssetBuffer("envs/default/default_env_ibl.ktx"),
      )
      indirectLight = environment.indirectLight
      indirectLightTexture = environment.cubemap
      applyDisplayLightingPreset()
      host.scene?.indirectLight = indirectLight
      host.onStatusUpdate("Environment lighting and reflections enabled.")
      true
    } catch (error: Throwable) {
      Log.w("RenderSceneHostView", "Environment IBL init failed; using uniform ambient light", error)
      try {
        indirectLight = IndirectLight.Builder()
          .irradiance(1, floatArrayOf(1.0f, 1.0f, 1.0f))
          .intensity(BIM_IBL_INTENSITY)
          .build(engine)
        applyDisplayLightingPreset()
        host.scene?.indirectLight = indirectLight
        host.onStatusUpdate("Environment unavailable; uniform ambient lighting enabled.")
        true
      } catch (fallbackError: Throwable) {
        host.onStatusUpdate("Ambient lighting unavailable; using directional lighting.")
        Log.w("RenderSceneHostView", "Fallback IBL init failed", fallbackError)
        false
      }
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
