package com.example.viewer_flutter.renderer.geometry

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.example.viewer_flutter.renderer.materials.ClayMaterialOverride
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.example.viewer_flutter.renderer.optimizer.GlbCompressedTexturePipeline
import com.example.viewer_flutter.renderer.shadows.ShadowCasterLodPolicy
import com.example.viewer_flutter.renderer.viewport.VisualizationCameraPose
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Material
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
import java.io.File
import java.io.RandomAccessFile
import java.nio.channels.FileChannel
import kotlin.math.abs
import kotlin.math.max

/**
 * Runtime on-demand LOD streaming manager for multi-floor building interiors.
 *
 * When viewing the building from outside, interior furniture chunks stay on disk
 * (0 MB GPU VRAM, 0 draw calls). As soon as the user selects/enters a floor,
 * toggles Walk mode inside that floor's footprint, explodes floors, or enters a
 * floor envelope, only that floor's `.opt.glb` + compressed `.ltex` mipmaps stream
 * into Filament cleanly and evict via LRU (`MAX_LOADED_FLOORS`) when exiting.
 */
internal class InteriorStreamingController(
  private val context: Context,
  private val engine: Engine,
  private val scene: Scene,
  private val chunks: List<FloorChunkMetadata>,
  private val buildingBounds: Box,
  private val sharedMaterials: UbershaderProvider? = null,
  private val sharedTexPool: GlbCompressedTexturePipeline.SharedTexturePool? = null,
  private val onApplyChunkMaterials: ((FilamentAsset, VisualizationGlbMaterials?) -> Unit)? = null,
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

  private inner class LoadedFloorChunk(
    val meta: FloorChunkMetadata,
    val materials: UbershaderProvider,
    val ownsMaterials: Boolean,
    val loader: AssetLoader,
    val asset: FilamentAsset,
    var resources: ResourceLoader?,
    val layout: VisualizationGlbMaterials?,
    val rootTransforms: Map<Int, FloatArray>,
    val clayOverride: ClayMaterialOverride = ClayMaterialOverride(engine),
    var boundTextures: GlbCompressedTexturePipeline.BoundTextures? = null,
    var attached: Boolean = false,
    var lastYOffset: Float = 0f,
  ) {
    fun updateLoad(yOffset: Float, allowAttach: Boolean = true): Boolean {
      val rl = resources ?: return false
      rl.asyncUpdateLoad()
      if (allowAttach && rl.asyncGetLoadProgress() >= 1f) {
        rl.destroy()
        resources = null
        boundTextures = GlbCompressedTexturePipeline.bindCompressedTexturesPooled(
          context = context,
          engine = engine,
          asset = asset,
          layout = layout,
          bindings = meta.texBindings,
          sharedPool = sharedTexPool,
        )
        onApplyChunkMaterials?.invoke(asset, layout)
        applyShadowAndClayState()
        asset.releaseSourceData()
        applyYOffset(yOffset)
        applyModelTransform(modelMatrix)
        if (!attached) {
          scene.addEntities(asset.entities)
          attached = true
        }
        Log.i("LumenSample", "Streamed IN floor ${meta.floorIndex} interior chunk (${asset.renderableEntities.size} entities)")
        return true
      }
      return false
    }

    private fun applyShadowAndClayState() {
      val rm = engine.renderableManager
      val scratchBox = Box()
      val scratchWorld = FloatArray(16)
      for (entity in asset.renderableEntities) {
        val inst = rm.getInstance(entity)
        if (inst == 0) continue
        var isTransparent = false
        val primCount = rm.getPrimitiveCount(inst)
        for (p in 0 until primCount) {
          val mode = rm.getMaterialInstanceAt(inst, p).material.blendingMode
          if (mode == Material.BlendingMode.TRANSPARENT || mode == Material.BlendingMode.FADE) {
            isTransparent = true
            break
          }
        }
        ShadowCasterLodPolicy.applyToRenderable(
          engine = engine,
          entity = entity,
          instance = inst,
          isExterior = false,
          glazingOnly = isTransparent,
          passWindowLight = false,
          scratchBox = scratchBox,
          scratchWorld = scratchWorld,
        )
      }
      if (clayModeEnabled) {
        clayOverride.setEnabled(true, asset, layout)
      }
    }

    fun setClayMode(enabled: Boolean) {
      if (resources == null && attached) {
        clayOverride.setEnabled(enabled, asset, layout)
      }
    }

    fun applyYOffset(yOffset: Float) {
      if (abs(yOffset - lastYOffset) < 1e-4f && attached) return
      lastYOffset = yOffset
      applyModelTransform(modelMatrix)
    }

    fun applyModelTransform(parent: FloatArray?) {
      val tm = engine.transformManager
      val root = asset.root
      val ti = tm.getInstance(root)
      if (ti != 0) {
        val base = rootTransforms[root] ?: FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
        val local = base.copyOf()
        local[13] += lastYOffset
        val out = if (parent != null) multiplyMat4ColMajor(parent, local) else local
        tm.setTransform(ti, out)
      }
    }

    fun destroy() {
      resources?.let { it.asyncCancelLoad(); it.destroy() }
      resources = null
      if (attached) {
        scene.removeEntities(asset.entities)
        attached = false
      }
      clayOverride.destroy()
      boundTextures?.destroy(engine)
      boundTextures = null
      loader.destroyAsset(asset)
      loader.destroy()
      if (ownsMaterials) {
        materials.destroyMaterials()
        materials.destroy()
      }
      Log.i("LumenSample", "Evicted floor ${meta.floorIndex + 1} interior chunk from VRAM")
    }
  }

  private val mainHandler = Handler(Looper.getMainLooper())
  private val loaded = LinkedHashMap<Int, LoadedFloorChunk>(4, 0.75f, true)
  private val inFlight = mutableSetOf<Int>()
  private var lastDesired: Set<Int> = emptySet()
  private var clayModeEnabled = false
  private var disposed = false
  private var modelMatrix: FloatArray? = null
  private var modelOffsetX = 0f
  private var modelOffsetY = 0f
  private var modelOffsetZ = 0f

  fun setModelTransform(matrix: FloatArray?, ox: Float, oy: Float, oz: Float) {
    modelMatrix = matrix?.copyOf()
    modelOffsetX = ox
    modelOffsetY = oy
    modelOffsetZ = oz
    for (chunk in loaded.values) {
      if (chunk.resources == null) {
        chunk.applyModelTransform(modelMatrix)
      }
    }
  }

  val hasChunks: Boolean get() = chunks.isNotEmpty()
  val activeLoadingCount: Int get() = loaded.values.count { it.resources != null } + inFlight.size
  var isCameraInsideInterior: Boolean = false
    private set

  fun setClayMode(enabled: Boolean) {
    clayModeEnabled = enabled
    for (chunk in loaded.values) {
      chunk.setClayMode(enabled)
    }
  }

  fun update(
    pose: VisualizationCameraPose,
    walkMode: Boolean,
    selectedFloorIndex: Int?,
    explodeAmount: Float,
    deferMutations: Boolean = false,
    floorYOffsetProvider: (Int) -> Float,
  ): Boolean {
    if (disposed || chunks.isEmpty()) {
      isCameraInsideInterior = false
      return false
    }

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

    // Advance async uploads (at most 1 final GPU attachment per frame once drag settles) and sync Explode offset
    var animating = false
    var attachedThisFrame = 0
    for ((fIdx, chunk) in loaded) {
      val yOff = floorYOffsetProvider(fIdx)
      if (chunk.resources != null) {
        animating = true
        if (chunk.updateLoad(yOff, allowAttach = !deferMutations && attachedThisFrame == 0)) {
          attachedThisFrame++
          onChunkReady()
        }
      } else {
        chunk.applyYOffset(yOff)
      }
    }

    // Evict unseen chunks when back in exterior overview OR above LRU cap (deferred during active drag)
    val maxKeep = if (desired.isEmpty()) 0 else MAX_LOADED_FLOORS
    if (!deferMutations && loaded.size > maxKeep) {
      val toEvict = loaded.keys.filter { it !in desired }
      for (evictIdx in toEvict) {
        if (loaded.size <= maxKeep) break
        loaded.remove(evictIdx)?.destroy()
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
      val selChunk = chunks.firstOrNull { it.floorIndex == selectedFloorIndex }
      val insideSelected = if (selChunk != null) {
        val hScale = if (walkMode) 1.25 else 1.05
        val yTol = max(selChunk.halfY * 2.2f, 4.0f).toDouble()
        abs(pose.x - (selChunk.centerX + modelOffsetX)) <= selChunk.halfX * hScale &&
          abs(pose.z - (selChunk.centerZ + modelOffsetZ)) <= selChunk.halfZ * hScale &&
          abs(pose.y - (selChunk.centerY + modelOffsetY)) <= yTol
      } else {
        walkMode
      }
      isCameraInsideInterior = walkMode || insideSelected
      return setOf(selectedFloorIndex)
    }
    if (explodeAmount >= 0.08f) {
      isCameraInsideInterior = false
      // Keep top 2 floors closest to camera height loaded during Exploded View
      return chunks.sortedBy { abs((it.centerY + modelOffsetY) - pose.y) }.take(2).mapTo(mutableSetOf()) { it.floorIndex }
    }

    if (walkMode) {
      val matching = chunks.filter { c ->
        val hScale = if (c.floorIndex in lastDesired) 1.20 else 1.06
        abs(pose.x - (c.centerX + modelOffsetX)) <= c.halfX * hScale &&
          abs(pose.z - (c.centerZ + modelOffsetZ)) <= c.halfZ * hScale &&
          abs(pose.y - (c.centerY + modelOffsetY)) <= max(c.halfY * 2.2f, 4.0f).toDouble()
      }
      val match = matching.minByOrNull { abs((it.centerY + modelOffsetY) - pose.y) }
      if (match != null) {
        isCameraInsideInterior = true
        return setOf(match.floorIndex)
      }
      isCameraInsideInterior = false
      return emptySet()
    }

    // Exterior camera: strictly keep all interior furniture evicted (0 VRAM / 0 draw calls)
    // unless the camera eye physically enters a specific floor chunk's tight interior envelope.
    val inside = chunks.filter { c ->
      val hScale = if (c.floorIndex in lastDesired) 1.06 else 0.92
      val yTol = if (c.floorIndex in lastDesired) max(c.halfY * 1.30f, 2.6f) else max(c.halfY * 1.10f, 2.0f)
      abs(pose.x - (c.centerX + modelOffsetX)) <= c.halfX * hScale &&
        abs(pose.z - (c.centerZ + modelOffsetZ)) <= c.halfZ * hScale &&
        abs(pose.y - (c.centerY + modelOffsetY)) <= yTol.toDouble()
    }.minByOrNull { abs((it.centerY + modelOffsetY) - pose.y) }
    isCameraInsideInterior = inside != null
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
      val layout = if (mapped != null) {
        runCatching { VisualizationGlbMaterials.read(mapped.duplicate()) }.getOrNull()
      } else {
        null
      }
      mainHandler.post {
        inFlight.remove(meta.floorIndex)
        if (disposed || mapped == null || meta.floorIndex !in lastDesired) return@post
        runCatching {
          val ownsMaterials = sharedMaterials == null
          val materials = sharedMaterials ?: UbershaderProvider(engine)
          val loader = AssetLoader(engine, materials, EntityManager.get())
          val asset = loader.createAsset(mapped)
          if (asset == null) {
            loader.destroy()
            if (ownsMaterials) {
              materials.destroyMaterials()
              materials.destroy()
            }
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
            ownsMaterials = ownsMaterials,
            loader = loader,
            asset = asset,
            resources = res,
            layout = layout,
            rootTransforms = mapOf(asset.root to rootBase),
          )
          onChunkReady()
        }.onFailure { err ->
          Log.w("LumenSample", "Failed to stream floor ${meta.floorIndex} interior chunk", err)
        }
      }
    }, "lumen-stream-${meta.floorIndex}").apply { isDaemon = true }.start()
  }

  fun destroy() {
    disposed = true
    inFlight.clear()
    loaded.values.forEach { it.destroy() }
    loaded.clear()
  }

  companion object {
    private const val MAX_LOADED_FLOORS = 2

    private fun multiplyMat4ColMajor(a: FloatArray, b: FloatArray): FloatArray {
      val out = FloatArray(16)
      for (col in 0..3) {
        val c4 = col * 4
        val b0 = b[c4]; val b1 = b[c4 + 1]; val b2 = b[c4 + 2]; val b3 = b[c4 + 3]
        out[c4] = a[0] * b0 + a[4] * b1 + a[8] * b2 + a[12] * b3
        out[c4 + 1] = a[1] * b0 + a[5] * b1 + a[9] * b2 + a[13] * b3
        out[c4 + 2] = a[2] * b0 + a[6] * b1 + a[10] * b2 + a[14] * b3
        out[c4 + 3] = a[3] * b0 + a[7] * b1 + a[11] * b2 + a[15] * b3
      }
      return out
    }
  }
}
