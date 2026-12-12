package com.example.viewer_flutter

import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Material
import com.google.android.filament.Scene
import android.util.Log
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.Gltfio
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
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
) {
  val bounds get() = asset.boundingBox
  val renderableEntities get() = asset.renderableEntities
  val isLoading get() = resources != null
  val progress get() = resources?.asyncGetLoadProgress() ?: 1f
  private var disposed = false

  /** Advances uploads on the render thread; image decoding runs asynchronously. */
  fun update() {
    val loader = resources ?: return
    loader.asyncUpdateLoad()
    if (loader.asyncGetLoadProgress() >= 1f) {
      loader.destroy()
      resources = null
      asset.releaseSourceData()
      source = null
      // Transparent glazing should transmit daylight instead of behaving like
      // an opaque wall in the sun's shadow map. Keep masked foliage casting.
      val manager = engine.renderableManager
      var transparentCasters = 0
      var screenSpaceMaterials = 0
      asset.renderableEntities.forEach { entity ->
        val instance = manager.getInstance(entity)
        if (instance != 0 && manager.getPrimitiveCount(instance) > 0) {
          var transparentOnly = true
          for (index in 0 until manager.getPrimitiveCount(instance)) {
            val material = manager.getMaterialInstanceAt(instance, index).material
            if (material.reflectionMode == Material.ReflectionMode.SCREEN_SPACE) screenSpaceMaterials++
            if (material.blendingMode != Material.BlendingMode.TRANSPARENT &&
              material.blendingMode != Material.BlendingMode.FADE) {
              transparentOnly = false
            }
          }
          if (transparentOnly && manager.isShadowCaster(instance)) {
            manager.setCastShadows(instance, false)
            transparentCasters++
          }
        }
      }
      Log.i("LumenSample", "Disabled opaque shadows for $transparentCasters transparent renderables; screen-space materials: $screenSpaceMaterials")
      scene.addEntities(asset.entities)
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
    assetLoader.destroy()
    materials.destroyMaterials()
    materials.destroy()
  }

  companion object {
    /** The input must be a direct buffer containing a complete, embedded GLB. */
    fun load(engine: Engine, scene: Scene, bytes: ByteBuffer): TexturedGltfAsset {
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
        return TexturedGltfAsset(engine, scene, materials, loader, asset, resources, bytes)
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
