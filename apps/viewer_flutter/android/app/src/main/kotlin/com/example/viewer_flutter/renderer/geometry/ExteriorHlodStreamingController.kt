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
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Runtime spatial HLOD switcher for large exterior models.
 *
 * The base shell asset embeds ultra-lightweight `LOD1` proxy nodes (`HLOD_Proxy_<sectorId>_*`)
 * per spatial XZ sector so the full skyline renders on frame 1 with accurate global bounds and
 * zero missing geometry. As the camera moves or orbits around the site, [update] streams the
 * nearest visible sectors' optimized `LOD0` chunks asynchronously (`MAX_ACTIVE_LOD0` concurrent
 * sectors) and atomically swaps each `HLOD_Proxy_<sectorId>_*` off the scene when `LOD0` lands.
 */
internal class ExteriorHlodStreamingController(
  private val context: Context,
  private val engine: Engine,
  private val scene: Scene,
  private val shellAsset: FilamentAsset,
  private val sectors: List<HlodSectorMetadata>,
  private val buildingBounds: Box,
  private val sharedMaterials: UbershaderProvider? = null,
  private val sharedTexPool: GlbCompressedTexturePipeline.SharedTexturePool? = null,
  private val onApplySectorMaterials: ((FilamentAsset, VisualizationGlbMaterials?) -> Unit)? = null,
  private val onSectorReady: () -> Unit,
) {
  data class HlodSectorMetadata(
    val sectorId: Int,
    val centerX: Float,
    val centerY: Float,
    val centerZ: Float,
    val halfX: Float,
    val halfY: Float,
    val halfZ: Float,
    val switchInDist: Float,
    val glbFile: File,
    val texBindings: List<GlbCompressedTexturePipeline.BoundSlot>,
  )

  private data class ScoredSector(
    val sectorId: Int,
    val score: Float,
  )

  private inner class LoadedHlodSector(
    val meta: HlodSectorMetadata,
    val materials: UbershaderProvider,
    val ownsMaterials: Boolean,
    val loader: AssetLoader,
    val asset: FilamentAsset,
    var resources: ResourceLoader?,
    val layout: VisualizationGlbMaterials?,
    val rootBaseTransform: FloatArray,
    val clayOverride: ClayMaterialOverride = ClayMaterialOverride(engine),
    var boundTextures: GlbCompressedTexturePipeline.BoundTextures? = null,
    var attached: Boolean = false,
  ) {
    fun applyModelTransform(parent: FloatArray?) {
      val tm = engine.transformManager
      val root = asset.root
      val ti = tm.getInstance(root)
      if (ti != 0) {
        val out = if (parent != null) multiplyMat4ColMajor(parent, rootBaseTransform) else rootBaseTransform
        tm.setTransform(ti, out)
      }
    }

    fun updateLoad(allowAttach: Boolean): Boolean {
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
        onApplySectorMaterials?.invoke(asset, layout)
        applyShadowAndClayState()
        asset.releaseSourceData()
        applyModelTransform(modelMatrix)
        if (!attached) {
          scene.addEntities(asset.entities)
          attached = true
          hideProxy(meta.sectorId)
        }
        Log.i(
          TAG,
          "ExteriorHlod: streamed IN LOD0 sector ${meta.sectorId} (${asset.renderableEntities.size} entities)",
        )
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
          isExterior = true,
          glazingOnly = isTransparent,
          passWindowLight = isTransparent,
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

    fun destroy() {
      resources?.let { it.asyncCancelLoad(); it.destroy() }
      resources = null
      if (attached) {
        scene.removeEntities(asset.entities)
        attached = false
      }
      restoreProxy(meta.sectorId)
      clayOverride.destroy()
      boundTextures?.destroy(engine)
      boundTextures = null
      loader.destroyAsset(asset)
      loader.destroy()
      if (ownsMaterials) {
        materials.destroyMaterials()
        materials.destroy()
      }
      Log.i(TAG, "ExteriorHlod: evicted LOD0 sector ${meta.sectorId} -> LOD1 proxy active")
    }
  }

  private val mainHandler = Handler(Looper.getMainLooper())
  private val proxyEntitiesBySector: Map<Int, IntArray>
  private val hiddenProxies = mutableSetOf<Int>()
  private val loaded = LinkedHashMap<Int, LoadedHlodSector>(4, 0.75f, true)
  private val inFlight = mutableSetOf<Int>()
  private var lastDesired: Set<Int> = emptySet()
  private var clayModeEnabled = false
  private var disposed = false
  private var modelMatrix: FloatArray? = null

  fun setModelTransform(matrix: FloatArray?) {
    modelMatrix = matrix?.copyOf()
    for (sector in loaded.values) {
      if (sector.resources == null) {
        sector.applyModelTransform(modelMatrix)
      }
    }
  }

  val maxActiveLod0: Int = if (sectors.size <= 4) 2 else 3
  val activeLod0Count: Int get() = loaded.values.count { it.attached }

  init {
    val buckets = HashMap<Int, MutableList<Int>>()
    val prefix = "HLOD_Proxy_"
    for (entity in shellAsset.entities) {
      val name = shellAsset.getName(entity) ?: continue
      if (!name.startsWith(prefix)) continue
      val rest = name.substring(prefix.length)
      val sep = rest.indexOf('_')
      if (sep <= 0) continue
      val sectorId = rest.substring(0, sep).toIntOrNull() ?: continue
      buckets.getOrPut(sectorId) { mutableListOf() }.add(entity)
    }
    proxyEntitiesBySector = buckets.mapValues { it.value.toIntArray() }
    val mappedCount = proxyEntitiesBySector.values.sumOf { it.size }
    Log.i(
      TAG,
      "ExteriorHlod: runtime ready — ${sectors.size} sectors, maxActiveLOD0=$maxActiveLod0, proxyEntities=$mappedCount",
    )
  }

  fun setClayMode(enabled: Boolean) {
    clayModeEnabled = enabled
    for (sector in loaded.values) {
      sector.setClayMode(enabled)
    }
  }

  fun update(
    pose: VisualizationCameraPose,
    cameraInsideInterior: Boolean = false,
    deferMutations: Boolean = false,
  ): Boolean {
    if (disposed || sectors.isEmpty()) return false

    val desired = computeDesiredSectors(pose, cameraInsideInterior)
    if (desired != lastDesired) {
      lastDesired = desired
      for (sId in desired) {
        if (sId !in loaded && sId !in inFlight) {
          sectors.firstOrNull { it.sectorId == sId }?.let(::startAsyncStreamIn)
        } else {
          loaded[sId] // touch LRU order
        }
      }
    }

    var animating = false
    var attachedThisFrame = 0
    for (sector in loaded.values) {
      if (sector.resources != null) {
        animating = true
        if (sector.updateLoad(allowAttach = !deferMutations && attachedThisFrame == 0)) {
          attachedThisFrame++
          onSectorReady()
        }
      }
    }

    // Evict out-of-focus sectors back to ultra-lightweight LOD1 proxy once drag settles.
    if (!deferMutations && (loaded.size > desired.size || desired.isEmpty())) {
      val toEvict = loaded.keys.filter { it !in desired }
      for (evictId in toEvict) {
        loaded.remove(evictId)?.destroy()
      }
    }

    return animating || inFlight.isNotEmpty()
  }

  private fun computeDesiredSectors(
    pose: VisualizationCameraPose,
    cameraInsideInterior: Boolean,
  ): Set<Int> {
    val camX = pose.x.toFloat()
    val camY = pose.y.toFloat()
    val camZ = pose.z.toFloat()
    if (cameraInsideInterior) {
      // Evict all exterior LOD0 chunks back to lightweight proxies when inside an interior.
      return emptySet()
    }
    val fwdX = (-cos(pose.yaw)).toFloat()
    val fwdZ = (-sin(pose.yaw)).toFloat()

    val candidates = ArrayList<ScoredSector>(sectors.size)
    for (s in sectors) {
      val dx = max(0f, abs(camX - s.centerX) - s.halfX)
      val dy = max(0f, abs(camY - s.centerY) - s.halfY)
      val dz = max(0f, abs(camZ - s.centerZ) - s.halfZ)
      val dist = sqrt(dx * dx + dy * dy + dz * dz)
      if (dist > s.switchInDist) continue

      val vx = s.centerX - camX
      val vz = s.centerZ - camZ
      val vLen = sqrt(vx * vx + vz * vz)
      val viewDot = if (vLen > 0.5f) (vx * fwdX + vz * fwdZ) / vLen else 1.0f

      val viewWeight = if (dist < 4.0f) {
        0.05f
      } else when {
        viewDot > 0.35f -> 0.65f
        viewDot > -0.10f -> 0.90f
        else -> 1.35f
      }
      val hysteresis = if (s.sectorId in lastDesired) 0.82f else 1.0f
      val score = dist * viewWeight * hysteresis
      candidates.add(ScoredSector(s.sectorId, score))
    }

    if (candidates.isEmpty()) {
      // Fallback: if camera is very far away from a huge site, still keep the single closest sector as LOD0
      val bc = buildingBounds.center
      val bh = buildingBounds.halfExtent
      val siteSpan = max(bh[0], bh[2]) * 2f
      val dx = abs(camX - bc[0])
      val dz = abs(camZ - bc[2])
      if (max(dx, dz) < siteSpan * 3.0f) {
        val closest = sectors.minByOrNull { s ->
          val sx = s.centerX - camX
          val sz = s.centerZ - camZ
          sx * sx + sz * sz
        }
        if (closest != null) return setOf(closest.sectorId)
      }
      return emptySet()
    }

    candidates.sortBy { it.score }
    val out = HashSet<Int>(maxActiveLod0)
    for (i in 0 until minOf(maxActiveLod0, candidates.size)) {
      out.add(candidates[i].sectorId)
    }
    return out
  }

  private fun hideProxy(sectorId: Int) {
    if (sectorId in hiddenProxies) return
    val entities = proxyEntitiesBySector[sectorId] ?: return
    if (entities.isNotEmpty()) {
      scene.removeEntities(entities)
      hiddenProxies.add(sectorId)
    }
  }

  private fun restoreProxy(sectorId: Int) {
    if (!hiddenProxies.remove(sectorId)) return
    val entities = proxyEntitiesBySector[sectorId] ?: return
    if (entities.isNotEmpty() && !disposed) {
      scene.addEntities(entities)
    }
  }

  private fun startAsyncStreamIn(meta: HlodSectorMetadata) {
    if (!meta.glbFile.isFile) return
    inFlight.add(meta.sectorId)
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
        inFlight.remove(meta.sectorId)
        if (disposed || mapped == null || meta.sectorId !in lastDesired) return@post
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
          loaded[meta.sectorId] = LoadedHlodSector(
            meta = meta,
            materials = materials,
            ownsMaterials = ownsMaterials,
            loader = loader,
            asset = asset,
            resources = res,
            layout = layout,
            rootBaseTransform = rootBase,
          )
          onSectorReady()
        }.onFailure { err ->
          Log.w(TAG, "ExteriorHlod: failed to load LOD0 sector ${meta.sectorId}", err)
        }
      }
    }, "lumen-hlod-${meta.sectorId}").apply { isDaemon = true }.start()
  }

  fun destroy() {
    disposed = true
    inFlight.clear()
    loaded.values.forEach { it.destroy() }
    loaded.clear()
    hiddenProxies.clear()
  }

  companion object {
    private const val TAG = "LumenSample"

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
