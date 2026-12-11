package com.example.viewer_flutter

import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Scene
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.Gltfio
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
import java.nio.ByteBuffer

/** Owns a self-contained GLB and its Filament resources on the render thread. */
internal class TexturedGltfAsset private constructor(
  private val scene: Scene,
  private val materials: UbershaderProvider,
  private val assetLoader: AssetLoader,
  private val asset: FilamentAsset,
) {
  val bounds get() = asset.boundingBox
  private var disposed = false

  fun destroy() {
    if (disposed) return
    disposed = true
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
      try {
        asset = loader.createAsset(bytes)
          ?: throw IllegalArgumentException("Could not parse GLB asset")
        require(asset.resourceUris.isEmpty()) { "External glTF resources are not supported" }
        val resources = ResourceLoader(engine)
        try {
          resources.loadResources(asset)
        } finally {
          resources.destroy()
        }
        asset.releaseSourceData()
        scene.addEntities(asset.entities)
        return TexturedGltfAsset(scene, materials, loader, asset)
      } catch (error: Throwable) {
        asset?.let { loader.destroyAsset(it) }
        loader.destroy()
        materials.destroyMaterials()
        materials.destroy()
        throw error
      }
    }
  }
}
