package com.example.viewer_flutter

import android.content.SharedPreferences
import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Material
import com.google.android.filament.Scene
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.Gltfio
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
import java.io.InputStream
import java.nio.ByteBuffer

/** Owns a self-contained GLB and its Filament resources on the render thread. */
internal class TexturedGltfAsset private constructor(
  private val engine: Engine,
  private val scene: Scene,
  private val materials: UbershaderProvider,
  private val assetLoader: AssetLoader,
  private val asset: FilamentAsset,
  private var resources: ResourceLoader?,
  private var source: ByteBuffer?,
  private val materialPreferences: SharedPreferences?,
  private val modelKey: String,
  private val openMaterialAsset: ((String) -> InputStream)?,
) {
  val bounds get() = asset.boundingBox
  val renderableEntities get() = asset.renderableEntities
  val isLoading get() = resources != null
  val progress get() = resources?.asyncGetLoadProgress() ?: 1f
  var hasAnimatedWater = false
    private set
  private val optics = VisualizationOptics(engine)
  private var materialEditor: VisualizationMaterialEditor? = null
  private var disposed = false

  /** Advances uploads on the render thread; image decoding runs asynchronously. */
  fun update() {
    val loader = resources ?: return
    loader.asyncUpdateLoad()
    if (loader.asyncGetLoadProgress() >= 1f) {
      loader.destroy()
      resources = null
      val layout = source?.let { bytes ->
        runCatching { VisualizationGlbMaterials.read(bytes) }.onFailure {
          Log.w("LumenSample", "Could not read GLB material slots", it)
        }.getOrNull()
      }
      asset.releaseSourceData()
      source = null
      // Transparent glazing should transmit daylight instead of behaving like
      // an opaque wall in the sun's shadow map. Keep masked foliage casting.
      val manager = engine.renderableManager
      var transparentCasters = 0
      var screenSpaceMaterials = 0
      var glazingPrimitives = 0
      var waterPrimitives = 0
      val shadowCasters = mutableSetOf<Int>()
      val importedNames = mutableMapOf<Int, List<String>>()
      asset.renderableEntities.forEach { entity ->
        val instance = manager.getInstance(entity)
        if (instance != 0 && manager.getPrimitiveCount(instance) > 0) {
          if (manager.isShadowCaster(instance)) shadowCasters.add(entity)
          if (layout != null) {
            importedNames[entity] = List(manager.getPrimitiveCount(instance)) {
              manager.getMaterialInstanceAt(instance, it).name.orEmpty()
            }
          }
          var transparentOnly = true
          for (index in 0 until manager.getPrimitiveCount(instance)) {
            val imported = manager.getMaterialInstanceAt(instance, index)
            var material = imported.material
            val surface = OpticalSurface.fromMaterialName(imported.name.orEmpty())
            // Keep authored glTF transmission, including its texture maps and volume, for glazing.
            if (surface != null && material.blendingMode != Material.BlendingMode.MASKED &&
              (surface == OpticalSurface.WATER || material.refractionMode == Material.RefractionMode.NONE) &&
              VertexBuffer.VertexAttribute.TANGENTS in manager.getEnabledAttributesAt(instance, index)
            ) {
              optics.instance(surface)?.let { replacement ->
                manager.setMaterialInstanceAt(instance, index, replacement)
                material = replacement.material
                if (surface == OpticalSurface.WATER) waterPrimitives++ else glazingPrimitives++
              }
            }
            if (material.reflectionMode == Material.ReflectionMode.SCREEN_SPACE) screenSpaceMaterials++
            if (material.blendingMode != Material.BlendingMode.TRANSPARENT &&
              material.blendingMode != Material.BlendingMode.FADE &&
              material.refractionMode == Material.RefractionMode.NONE) {
              transparentOnly = false
            }
          }
          if (transparentOnly && manager.isShadowCaster(instance)) {
            manager.setCastShadows(instance, false)
            transparentCasters++
          }
        }
      }
      hasAnimatedWater = waterPrimitives > 0
      if (layout != null) {
        materialEditor = VisualizationMaterialEditor(
          engine, asset, layout, optics, materialPreferences, modelKey, shadowCasters, importedNames, openMaterialAsset,
        )
        refreshAnimatedWater()
      }
      Log.i("LumenSample", "Mapped optical primitives: glass=$glazingPrimitives water=$waterPrimitives")
      Log.i("LumenSample", "Disabled opaque shadows for $transparentCasters transparent renderables; screen-space materials: $screenSpaceMaterials")
      scene.addEntities(asset.entities)
    }
  }

  fun selectMaterial(entity: Int, origin: FloatArray, direction: FloatArray, depth: Float): Map<String, Any>? =
    materialEditor?.select(entity, origin, direction, depth)

  fun setWindowGlow(strength: Float) = optics.setWindowGlow(strength)

  fun applyMaterial(id: Int, preset: String?): Map<String, Any>? =
    materialEditor?.apply(id, preset)?.also { refreshAnimatedWater() }

  private fun refreshAnimatedWater() {
    val manager = engine.renderableManager
    hasAnimatedWater = asset.renderableEntities.any { entity ->
      val instance = manager.getInstance(entity)
      instance != 0 && (0 until manager.getPrimitiveCount(instance)).any {
        manager.getMaterialInstanceAt(instance, it).material.name == "LumenWater"
      }
    }
  }

  fun destroy() {
    if (disposed) return
    disposed = true
    resources?.let { it.asyncCancelLoad(); it.destroy() }
    resources = null
    source = null
    scene.removeEntities(asset.entities)
    assetLoader.destroyAsset(asset)
    materialEditor?.destroy()
    optics.destroy()
    assetLoader.destroy()
    materials.destroyMaterials()
    materials.destroy()
  }

  companion object {
    /** The input must be a direct buffer containing a complete, embedded GLB. */
    fun load(
      engine: Engine,
      scene: Scene,
      bytes: ByteBuffer,
      materialPreferences: SharedPreferences? = null,
      modelKey: String = "",
      openMaterialAsset: ((String) -> InputStream)? = null,
    ): TexturedGltfAsset {
      require(bytes.isDirect) { "GLB input must be a direct ByteBuffer" }
      Gltfio.init()
      val materials = UbershaderProvider(engine)
      val loader = AssetLoader(engine, materials, EntityManager.get())
      var asset: FilamentAsset? = null
      var resources: ResourceLoader? = null
      try {
        asset = loader.createAsset(bytes)
          ?: throw IllegalArgumentException("Could not parse GLB asset")
        require(asset.resourceUris.isEmpty()) { "External glTF resources are not supported" }
        resources = ResourceLoader(engine)
        check(resources.asyncBeginLoad(asset)) { "Could not begin loading GLB resources" }
        return TexturedGltfAsset(engine, scene, materials, loader, asset, resources, bytes, materialPreferences, modelKey, openMaterialAsset)
      } catch (error: Throwable) {
        resources?.destroy()
        asset?.let { loader.destroyAsset(it) }
        loader.destroy()
        materials.destroyMaterials()
        materials.destroy()
        throw error
      }
    }
  }
}
