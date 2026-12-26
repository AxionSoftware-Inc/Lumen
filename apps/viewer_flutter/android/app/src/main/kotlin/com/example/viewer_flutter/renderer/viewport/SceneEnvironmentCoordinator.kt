package com.example.viewer_flutter.renderer.viewport

import android.util.Log
import com.example.viewer_flutter.renderer.city.VisualizationBackgroundCity
import com.example.viewer_flutter.renderer.environment.GroundLevelDetector
import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.environment.WindController
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.google.android.filament.Box
import com.google.android.filament.Camera
import com.google.android.filament.Engine
import com.google.android.filament.Renderer
import com.google.android.filament.Scene
import com.google.android.filament.Skybox
import com.google.android.filament.Texture
import com.google.android.filament.utils.KTX1Loader
import java.nio.ByteBuffer

/**
 * Coordinates exterior environment, skybox fallback, optional background city,
 * wind simulation, and planar water reflections for the active scene.
 */
internal class SceneEnvironmentCoordinator(
  private val engine: Engine,
  private val scene: Scene,
  private val isExterior: Boolean,
) {
  companion object {
    private const val TAG = "LumenSample"
  }

  var exteriorEnvironment: VisualizationEnvironment? = null
    private set
  var backgroundCity: VisualizationBackgroundCity? = null
    private set
  var waterReflection: VisualizationWaterReflection? = null
    private set
  var rawSceneBounds: Box? = null
    private set
  val windController = WindController()

  private var skybox: Skybox? = null
  private var skyboxTexture: Texture? = null

  fun initUnifiedEnvironment(
    rawBounds: Box,
    groundPlacement: GroundLevelDetector.GroundPlacement? = null,
  ) {
    rawSceneBounds = rawBounds
    // Load the photorealistic sky, sun disc, and ground; procedural background cities remain
    // off by default and are lazy-built only if the user toggles them on.
    val environment = VisualizationEnvironment(
      engine,
      scene,
      rawBounds,
      castEntourageShadows = isExterior,
      includeEntourage = isExterior,
      groundPlacement = groundPlacement,
    )
    try {
      environment.load()
      exteriorEnvironment = environment
    } catch (error: Exception) {
      environment.destroy()
      Log.e(TAG, "Could not initialize the unified environment", error)
    }
  }

  fun ensureSkyReady(
    readAsset: (String) -> ByteBuffer,
    onApplyInitialLighting: () -> Unit,
  ) {
    if (exteriorEnvironment == null) {
      if (skybox == null) {
        skyboxTexture = KTX1Loader.createTexture(engine, readAsset("envs/daylight/daylight_skybox.ktx"))
        skybox = Skybox.Builder().environment(skyboxTexture!!).build(engine)
        scene.skybox = skybox
      }
    } else {
      exteriorEnvironment?.setProceduralSkyVisible(true)
      onApplyInitialLighting()
    }
  }

  fun setBackgroundCityEnabled(
    enabled: Boolean,
    isDisposed: Boolean,
    onSyncLighting: (VisualizationBackgroundCity) -> Unit,
  ) {
    if (!isExterior || isDisposed) return
    val existing = backgroundCity
    if (existing != null) {
      existing.setVisible(enabled)
      return
    }
    if (!enabled) return
    val bounds = rawSceneBounds ?: return
    val bgCity = VisualizationBackgroundCity(engine, scene, bounds)
    try {
      bgCity.load()
      bgCity.setVisible(true)
      onSyncLighting(bgCity)
      backgroundCity = bgCity
    } catch (error: Exception) {
      bgCity.destroy()
      Log.w(TAG, "Could not initialize background city", error)
    }
  }

  fun configureBackgroundCity(heightScale: Float, roadsEnabled: Boolean, streetLightIntensity: Float) {
    backgroundCity?.configure(heightScale, roadsEnabled, streetLightIntensity)
  }

  fun setModelCutoutOffset(x: Float, z: Float) {
    exteriorEnvironment?.setCutoutOffset(x, z)
  }

  fun updateWaterReflection(asset: TexturedGltfAsset) {
    if (asset.waterPlane == null) {
      asset.setPlanarReflection(null)
      waterReflection?.destroy()
      waterReflection = null
      return
    }
    val reflection = waterReflection ?: VisualizationWaterReflection(engine, scene).also { waterReflection = it }
    reflection.invalidate()
  }

  fun invalidateWaterReflection() {
    waterReflection?.invalidate()
  }

  fun refreshExportReflection(
    renderer: Renderer,
    camera: Camera,
    asset: TexturedGltfAsset?,
    width: Int,
    height: Int,
  ) {
    val active = asset ?: return
    active.waterPlane?.let { plane ->
      runCatching {
        waterReflection?.invalidate()
        waterReflection?.render(renderer, camera, plane, width, height, System.nanoTime(), active::setPlanarReflection)
      }
    }
  }

  fun renderFrameReflection(
    renderer: Renderer,
    camera: Camera,
    asset: TexturedGltfAsset?,
    width: Int,
    height: Int,
    frameTimeNanos: Long,
    lightingPreview: Boolean,
    activeMotion: Boolean,
  ) {
    asset?.waterPlane?.takeUnless { lightingPreview }?.let { plane ->
      try {
        val reflInterval = if (activeMotion) 32_000_000L else 16_000_000L
        waterReflection?.render(
          renderer,
          camera,
          plane,
          width,
          height,
          frameTimeNanos,
          asset::setPlanarReflection,
          minIntervalNs = reflInterval,
        )
      } catch (error: Exception) {
        Log.w(TAG, "Unable to render planar water reflections", error)
        asset.setPlanarReflection(null)
        waterReflection?.destroy()
        waterReflection = null
      }
    }
  }

  fun stepWind(frameTimeNanos: Long, asset: TexturedGltfAsset?): WindController.Snapshot {
    val windSnap = windController.step(frameTimeNanos)
    exteriorEnvironment?.applyWind(windSnap)
    asset?.setWind(windSnap)
    return windSnap
  }

  fun setInteriorOccupancy(insideInterior: Boolean) {
    exteriorEnvironment?.setInteriorOccupancy(insideInterior)
    backgroundCity?.setVisible(!insideInterior)
  }

  fun hasAmbientLife(
    asset: TexturedGltfAsset?,
    insideInterior: Boolean,
    windActive: Boolean,
  ): Boolean = asset != null && !asset.isLoading && !insideInterior &&
    (windActive || asset.waterPlane != null) &&
    ((isExterior && exteriorEnvironment?.hasAmbientLife == true) || asset.waterPlane != null)

  fun destroy(asset: TexturedGltfAsset?) {
    asset?.setPlanarReflection(null)
    waterReflection?.destroy()
    waterReflection = null
    backgroundCity?.destroy()
    backgroundCity = null
    exteriorEnvironment?.destroy()
    exteriorEnvironment = null
    scene.skybox = null
    skybox?.let { engine.destroySkybox(it) }
    skybox = null
    skyboxTexture?.let { engine.destroyTexture(it) }
    skyboxTexture = null
  }
}
