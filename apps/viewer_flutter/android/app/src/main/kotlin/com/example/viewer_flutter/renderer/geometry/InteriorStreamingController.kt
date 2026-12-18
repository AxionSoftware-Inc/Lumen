package com.example.viewer_flutter.renderer.geometry

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.example.viewer_flutter.renderer.optimizer.GlbCompressedTexturePipeline
import com.example.viewer_flutter.renderer.viewport.VisualizationCameraPose
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import kotlin.math.abs
import kotlin.math.max

/**
 * Runtime on-demand LOD streaming manager for multi-floor building interiors.
 *
 * When viewing the building from outside, interior furniture chunks stay on disk
 * (0 MB GPU VRAM, 0 draw calls). As soon as the user selects/enters a floor,
 * toggles Walk mode inside, explodes floors, or zooms into a floor envelope,
 * only that floor's `.opt.glb` + compressed `.ltex` mipmaps stream into Filament
 * cleanly and evict via LRU (`MAX_LOADED_FLOORS`) when zooming back out.
 */
internal class InteriorStreamingController(
  private val context: Context,
  private val engine: Engine,
  private val scene: Scene,
  private val chunks: List<FloorChunkMetadata>,
  private val buildingBounds: Box,
  private val onChunkReady: () -> Unit,
) {
  data class FloorChunkMetadata(
    val floorIndex: Int,
    val minY: Float,
    val maxY: Float,
    val centerX: Float,
    val centerY: Float,
    val centerZ: Float,
    val halfX: Float,
    val halfY: Float,
    val halfZ: Float,
    val glbFile: File,
    val texBindings: List<GlbCompressedTexturePipeline.BoundSlot>,
  )

  private class LoadedFloorChunk(
    val meta: FloorChunkMetadata,
    val materials: UbershaderProvider,
    val loader: AssetLoader,
    val asset: FilamentAsset,
    var resources: ResourceLoader?,
    val rootTransforms: Map<Int, FloatArray>,
    var compressedTextures: List<Texture> = emptyList(),
    var attached: Boolean = false,
    var lastYOffset: Float = 0f,
  ) {
    fun updateLoad(context: Context, engine: Engine, scene: Scene, yOffset: Float): Boolean {
      val rl = resources ?: return false
      rl.asyncUpdateLoad()
      if (rl.asyncGetLoadProgress() >= 1f) {
        rl.destroy()
        resources = null
        val layout = runCatching { VisualizationGlbMaterials.readFromAssetOrNull(meta.glbFile) }.getOrNull()
        compressedTextures = GlbCompressedTexturePipeline.bindCompressedTextures(
          context = context,
          engine = engine,
          asset = asset,
          layout = layout,
          bindings = meta.texBindings,
        )
        asset.releaseSourceData()
        applyYOffset(engine, yOffset)
        if (!attached) {
          scene.addEntities(asset.entities)
          attached = true
        }
        Log.i("LumenSample", "Streamed IN floor ${meta.floorIndex + 1} interior chunk (${asset.renderableEntities.size} entities)")
        return true
      }
      return false
    }

    fun applyYOffset(engine: Engine, yOffset: Float) {
      if (abs(yOffset - lastYOffset) < 1e-4f && attached) return
      lastYOffset = yOffset
      val tm = engine.transformManager
      val root = asset.root
      val ti = tm.getInstance(root)
      if (ti != 0) {
        val base = rootTransforms[root] ?: FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
        val xform = base.copyOf()
        xform[13] += yOffset
        tm.setTransform(ti, xform)
      }
    }

    fun destroy(engine: Engine, scene: Scene) {
      resources?.let { it.asyncCancelLoad(); it.destroy() }
      resources = null
      if (attached) {
        scene.removeEntities(asset.entities)
        attached = false
      }
      compressedTextures.forEach(engine::destroyTexture)
      compressedTextures = emptyList()
      loader.destroyAsset(asset)
      loader.destroy()
      materials.destroyMaterials()
      materials.destroy()
      Log.i("LumenSample", "Evicted floor ${meta.floorIndex + 1} interior chunk from VRAM")
    }
  }

  private val mainHandler = Handler(Looper.getMainLooper())
  private val loaded = LinkedHashMap<Int, LoadedFloorChunk>(4, 0.75f, true)
  private val inFlight = mutableSetOf<Int>()
  private var lastDesired: Set<Int> = emptySet()
  private var disposed = false

  val hasChunks: Boolean get() = chunks.isNotEmpty()
  val activeLoadingCount: Int get() = loaded.values.count { it.resources != null } + inFlight.size

  fun update(
    pose: VisualizationCameraPose,
    walkMode: Boolean,
    selectedFloorIndex: Int?,
    explodeAmount: Float,
    floorYOffsetProvider: (Int) -> Float,
  ): Boolean {
    if (disposed || chunks.isEmpty()) return false

    val desired = computeDesiredFloors(pose, walkMode, selectedFloorIndex, explodeAmount)
    if (desired != lastDesired) {
      lastDesired = desired
      for (fIdx in desired) {
        if (fIdx !in loaded && fIdx !in inFlight) {
          chunks.firstOrNull { it.floorIndex == fIdx }?.let(::startAsyncStreamIn)
        } else {
          loaded[fIdx] // touch LRU access order
        }
      }
    }

    // Advance async uploads (at most 1 final GPU attachment per frame) and sync vertical Explode offset
    var animating = false
    var attachedThisFrame = 0
    for ((fIdx, chunk) in loaded) {
      val yOff = floorYOffsetProvider(fIdx)
      if (chunk.resources != null) {
        animating = true
        if (attachedThisFrame == 0 && chunk.updateLoad(context, engine, scene, yOff)) {
          attachedThisFrame++
          onChunkReady()
        }
      } else {
        chunk.applyYOffset(engine, yOff)
      }
    }

    // Evict unseen chunks when back in exterior overview OR above LRU cap
    val maxKeep = if (desired.isEmpty()) 0 else MAX_LOADED_FLOORS
    if (loaded.size > maxKeep) {
      val toEvict = loaded.keys.filter { it !in desired }
      for (evictIdx in toEvict) {
        if (loaded.size <= maxKeep) break
        loaded.remove(evictIdx)?.destroy(engine, scene)
      }
    }

    return animating || inFlight.isNotEmpty()
  }

  private fun computeDesiredFloors(
    pose: VisualizationCameraPose,
    walkMode: Boolean,
    selectedFloorIndex: Int?,
    explodeAmount: Float,
  ): Set<Int> {
    if (selectedFloorIndex != null) {
      return setOf(selectedFloorIndex)
    }
    if (explodeAmount >= 0.08f) {
      // Keep top 2 floors closest to camera height loaded during Exploded View
      return chunks.sortedBy { abs(it.centerY - pose.y) }.take(2).mapTo(mutableSetOf()) { it.floorIndex }
    }

    if (walkMode) {
      val match = chunks.minByOrNull { abs(it.centerY - pose.y) }
      if (match != null && abs(match.centerY - pose.y) <= max(match.halfY * 2.5f, 4.5f).toDouble()) {
        return setOf(match.floorIndex)
      }
      return emptySet()
    }

    // Exterior camera: strictly keep all interior furniture evicted (0 VRAM / 0 draw calls)
    // unless the camera eye physically enters a specific floor chunk's tight interior envelope.
    val inside = chunks.firstOrNull { c ->
      abs(pose.x - c.centerX) <= c.halfX * 0.94 &&
        abs(pose.z - c.centerZ) <= c.halfZ * 0.94 &&
        abs(pose.y - c.centerY) <= max(c.halfY * 1.15f, 2.2f).toDouble()
    }
    return inside?.let { setOf(it.floorIndex) } ?: emptySet()
  }

  private fun startAsyncStreamIn(meta: FloorChunkMetadata) {
    if (!meta.glbFile.isFile) return
    inFlight.add(meta.floorIndex)
    Thread({
      val mapped = runCatching {
        RandomAccessFile(meta.glbFile, "r").use { raf ->
          raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length())
        }
      }.getOrNull()
      mainHandler.post {
        inFlight.remove(meta.floorIndex)
        if (disposed || mapped == null || meta.floorIndex !in lastDesired) return@post
        runCatching {
          val materials = UbershaderProvider(engine)
          val loader = AssetLoader(engine, materials, EntityManager.get())
          val asset = loader.createAsset(mapped)
          if (asset == null) {
            loader.destroy(); materials.destroyMaterials(); materials.destroy()
            return@post
          }
          val res = ResourceLoader(engine)
          res.asyncBeginLoad(asset)
          val tm = engine.transformManager
          val rootBase = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
          val ti = tm.getInstance(asset.root)
          if (ti != 0) tm.getTransform(ti, rootBase)
          loaded[meta.floorIndex] = LoadedFloorChunk(
            meta = meta,
            materials = materials,
            loader = loader,
            asset = asset,
            resources = res,
            rootTransforms = mapOf(asset.root to rootBase),
          )
          onChunkReady()
        }.onFailure { err ->
          Log.w("LumenSample", "Failed to stream floor ${meta.floorIndex + 1} interior chunk", err)
        }
      }
    }, "lumen-stream-${meta.floorIndex}").apply { isDaemon = true }.start()
  }

  fun destroy() {
    disposed = true
    inFlight.clear()
    loaded.values.forEach { it.destroy(engine, scene) }
    loaded.clear()
  }

  companion object {
    private const val MAX_LOADED_FLOORS = 2
  }
}

private fun VisualizationGlbMaterials.Companion.readFromAssetOrNull(file: File): VisualizationGlbMaterials? =
  runCatching {
    RandomAccessFile(file, "r").use { raf ->
      val buf = raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length())
      read(buf)
    }
  }.getOrNull()
