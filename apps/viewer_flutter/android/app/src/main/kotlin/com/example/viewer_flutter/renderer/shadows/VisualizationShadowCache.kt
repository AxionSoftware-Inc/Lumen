package com.example.viewer_flutter.renderer.shadows

import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import com.example.viewer_flutter.renderer.contracts.ShadowCacheAssetSource
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.filamat.MaterialBuilder
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.Future
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Two-stage, background-baked multi-source & multi-surface interior shadow cache.
 *
 * - **Stage A (Static geometry, once per asset/material change):**
 *   Captures renderable transforms on the main thread (< 1 ms), then rasterizes
 *   contact occlusion (512x512), merged 3-band ambient occlusion (512x512),
 *   rug receivers, and elevated tabletop coverage/static masks (128x128) on a
 *   background thread.
 * - **Stage B (Dynamic light composite, on lighting/policy changes):**
 *   Reuses the cached static arrays, rasterizes directional + portal + fixture
 *   penumbras at 256x256, composites using [ShadowSystemModule.ShadowCachePolicy],
 *   and uploads the RGBA8 textures in-place on the main thread (0 ms GPU cost
 *   per frame during camera orbit/walk, zero UI-thread stall).
 */
internal class VisualizationShadowCache(
  private val engine: Engine,
  private val scene: Scene,
  private val onCacheReady: () -> Unit = {},
) {
  companion object {
    private const val TAG = "LumenSample"
    private const val FLOOR_TEX_SIZE = 512
    private const val DIR_GRID_SIZE = 256
    private const val TILE_SIZE = 128
    private const val ATLAS_COLS = 4
    private const val ATLAS_ROWS = 2
    private const val ATLAS_PAD_PX = 2
    private const val MAX_STORED_PROP_TRIS_PER_SURFACE = 6000

    private val executor = Executors.newSingleThreadExecutor { runnable ->
      Thread({
        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
        runnable.run()
      }, "Lumen shadow cache")
    }
  }

  private val handler = Handler(Looper.getMainLooper())
  private var pendingTask: Future<*>? = null
  private var bakeGeneration: Long = 0L
  private var disposed: Boolean = false

  private var entity: Int = 0
  private var vertexBuffer: VertexBuffer? = null
  private var indexBuffer: IndexBuffer? = null
  private var material: Material? = null
  private var materialInstance: MaterialInstance? = null
  private var shadowTexture: Texture? = null
  private var floorLayoutKey: String = ""

  private var surfaceEntity: Int = 0
  private var surfaceVertexBuffer: VertexBuffer? = null
  private var surfaceIndexBuffer: IndexBuffer? = null
  private var surfaceMaterialInstance: MaterialInstance? = null
  private var surfaceAtlasTexture: Texture? = null
  private var surfaceLayoutKey: String = ""

  private var cachedCapture: GeometryCapture? = null
  private var cachedStaticBake: StaticBakeState? = null
  private var lastBakedKey: String = ""
  private var lastBakedTileKey: String = ""
  private val bakedComposites = LinkedHashMap<String, CachedComposite>(6, 0.75f, true)

  private class CachedComposite(
    val captureRef: GeometryCapture,
    val staticRef: StaticBakeState,
    val floorData: ByteArray,
    val nonZeroFloorPx: Int,
    val atlasData: ByteArray?,
  )

  val isInstalled: Boolean
    get() = entity != 0

  /** Invalidates only the dynamic light composite (keeps static contact/ambient/tabletop masks). */
  fun invalidate() {
    lastBakedKey = ""
    bakedComposites.clear()
  }

  /** Invalidates both static geometry masks and dynamic composite (asset/scene change). */
  fun invalidateGeometry() {
    bakeGeneration++
    pendingTask?.cancel(true)
    pendingTask = null
    cachedCapture = null
    cachedStaticBake = null
    lastBakedKey = ""
    lastBakedTileKey = ""
    bakedComposites.clear()
  }

  /** Temporarily removes GPU shadow overlays without permanently disposing the cache. */
  fun deactivate() {
    bakeGeneration++
    pendingTask?.cancel(true)
    pendingTask = null
    handler.removeCallbacksAndMessages(null)
    destroyFloorEntityOnly()
    destroySurfaceEntityOnly()
    lastBakedKey = ""
    lastBakedTileKey = ""
  }

  private fun computeSceneScale(assetBounds: Box?, roomBounds: Box): Float {
    val box = assetBounds ?: roomBounds
    val half = box.halfExtent
    val sx = half[0] * 2.0f
    val sy = half[1] * 2.0f
    val sz = half[2] * 2.0f
    return when {
      sx > 36.0f && sz > 36.0f && sy > 15.0f -> (min(sx, sz) / 14.0f).coerceIn(2.0f, 4.5f)
      sy > 7.5f && min(sx, sz) > 20.0f -> (sy / 5.5f).coerceIn(1.0f, 10.0f)
      else -> 1.0f
    }
  }

  fun updateIfLightsChanged(
    asset: ShadowCacheAssetSource,
    materialsLayout: VisualizationGlbMaterials?,
    bounds: Box,
    floorY: Float,
    dominantLightDir: FloatArray,
    lightKey: String,
    isExterior: Boolean,
    portals: List<WindowPortal> = emptyList(),
    fixturePositions: List<FloatArray> = emptyList(),
    sunDirection: FloatArray = dominantLightDir,
    sunStrength: Float = 1.0f,
    skyStrength: Float = 1.0f,
    preset: String = "daylight",
    cachePolicy: ShadowSystemModule.ShadowCachePolicy,
    giPrimitivesFor: (Int) -> List<VisualizationGlbMaterials.Primitive>? = { null },
    focusCenter: FloatArray? = null,
    clayMode: Boolean = false,
    cameraFocusDistance: Double? = null,
  ) {
    if (disposed) return
    if (isExterior || !cachePolicy.enabled) {
      if (isInstalled || surfaceEntity != 0 || pendingTask != null) deactivate()
      return
    }
    val sceneScale = computeSceneScale(asset.filamentAsset.boundingBox, bounds)
    val tileSpanX = bounds.halfExtent[0] * 2f
    val tileSpanZ = bounds.halfExtent[2] * 2f
    val assetHalf = asset.filamentAsset.boundingBox.halfExtent
    val largeAssetSpan = assetHalf[0] * 2f > 16.5f * sceneScale || assetHalf[2] * 2f > 16.5f * sceneScale
    val useLocalTile = focusCenter != null && (
      tileSpanX > 16.5f * sceneScale ||
        tileSpanZ > 16.5f * sceneScale ||
        largeAssetSpan ||
        (cameraFocusDistance != null && cameraFocusDistance < 6.5 * sceneScale && max(tileSpanX, tileSpanZ) > 10.5f * sceneScale)
      )
    val tileHalf = if (useLocalTile) {
      val baseHalf = ((cameraFocusDistance ?: 7.5) * 1.45).coerceIn(7.5, 11.5).toFloat()
      val snapHalf = (baseHalf / 2.0f).roundToInt().coerceAtLeast(4) * 2.0f
      snapHalf * sceneScale
    } else {
      0f
    }
    val tileKey = if (useLocalTile && focusCenter != null) {
      val step = 2.5f * sceneScale
      val qx = (focusCenter[0] / step).roundToInt()
      val qz = (focusCenter[2] / step).roundToInt()
      "${qx}_${qz}_${tileHalf.roundToInt()}_${(sceneScale * 10).toInt()}"
    } else {
      "full_${(sceneScale * 10).toInt()}"
    }
    if (tileKey != lastBakedTileKey) {
      cachedCapture = null
      cachedStaticBake = null
      bakedComposites.clear()
      lastBakedKey = ""
      lastBakedTileKey = tileKey
    }
    val dirKey = "$tileKey|clay=$clayMode|$lightKey|${cachePolicy.cacheKey()}|" +
      "${(dominantLightDir[0] * 25).toInt()}_${(dominantLightDir[1] * 25).toInt()}_${(dominantLightDir[2] * 25).toInt()}|" +
      "${(sunStrength * 10).toInt()}_${(skyStrength * 10).toInt()}"
    if (dirKey == lastBakedKey && (isInstalled || pendingTask != null)) return

    val cachedComp = bakedComposites[dirKey]
    if (cachedComp != null && cachedComp.captureRef === cachedCapture && cachedComp.staticRef === cachedStaticBake) {
      lastBakedKey = dirKey
      pendingTask?.cancel(true)
      pendingTask = null
      val floorBuf = ByteBuffer.allocateDirect(cachedComp.floorData.size).order(ByteOrder.nativeOrder()).apply {
        put(cachedComp.floorData); flip()
      }
      val atlasBuf = cachedComp.atlasData?.let { arr ->
        ByteBuffer.allocateDirect(arr.size).order(ByteOrder.nativeOrder()).apply {
          put(arr); flip()
        }
      }
      applyUploadOnMainThread(
        cachedComp.captureRef,
        cachedComp.staticRef,
        UploadPayload(floorBuf, cachedComp.nonZeroFloorPx, atlasBuf),
      )
      Log.i(
        TAG,
        "ShadowCache hit (clay=$clayMode, tile=$tileKey, nonZeroPx=${cachedComp.nonZeroFloorPx}, tables=${cachedComp.staticRef.elevatedSurfaces.size})",
      )
      onCacheReady()
      return
    }
    lastBakedKey = dirKey

    val capture = cachedCapture ?: captureGeometry(
      asset = asset,
      materialsLayout = materialsLayout,
      bounds = bounds,
      floorY = floorY,
      giPrimitivesFor = giPrimitivesFor,
      focusCenter = if (useLocalTile) focusCenter else null,
      tileHalfOverride = tileHalf,
      sceneScale = sceneScale,
    ).also {
      cachedCapture = it
    }
    val existingStatic = cachedStaticBake
    val domCopy = dominantLightDir.clone()
    val fixturesCopy = fixturePositions.map { it.clone() }
    val portalsCopy = portals.toList()
    val gen = ++bakeGeneration

    pendingTask?.cancel(true)
    pendingTask = executor.submit {
      val t0 = System.nanoTime()
      val isCancelled = { Thread.currentThread().isInterrupted }
      val staticState = existingStatic ?: buildStaticBake(capture, isCancelled) ?: return@submit
      if (isCancelled()) return@submit
      val staticMs = if (existingStatic == null) (System.nanoTime() - t0) / 1_000_000L else 0L

      val tDyn = System.nanoTime()
      val upload = buildDynamicComposite(
        capture = capture,
        staticState = staticState,
        dominantLightDir = domCopy,
        portals = portalsCopy,
        fixturePositions = fixturesCopy,
        sunStrength = sunStrength,
        skyStrength = skyStrength,
        preset = preset,
        policy = cachePolicy,
        isCancelled = isCancelled,
      ) ?: return@submit
      val floorCopy = ByteArray(upload.floorBytes.remaining()).also {
        val dup = upload.floorBytes.duplicate()
        dup.get(it)
      }
      val atlasCopy = upload.atlasBytes?.let { buf ->
        ByteArray(buf.remaining()).also {
          val dup = buf.duplicate()
          dup.get(it)
        }
      }
      val dynMs = (System.nanoTime() - tDyn) / 1_000_000L
      val totalMs = (System.nanoTime() - t0) / 1_000_000L

      handler.post {
        if (disposed || gen != bakeGeneration) return@post
        cachedStaticBake = staticState
        bakedComposites[dirKey] = CachedComposite(
          captureRef = capture,
          staticRef = staticState,
          floorData = floorCopy,
          nonZeroFloorPx = upload.nonZeroFloorPx,
          atlasData = atlasCopy,
        )
        while (bakedComposites.size > 4) {
          val oldest = bakedComposites.keys.firstOrNull() ?: break
          bakedComposites.remove(oldest)
        }
        applyUploadOnMainThread(capture, staticState, upload)
        Log.i(
          TAG,
          "ShadowCache baked async (clay=$clayMode, tile=$tileKey, ${if (existingStatic == null) "static=${staticMs}ms + " else "static=cached, "}" +
            "dyn=${dynMs}ms, total=${totalMs}ms, nonZeroPx=${upload.nonZeroFloorPx}, tables=${staticState.elevatedSurfaces.size})",
        )
        onCacheReady()
      }
    }
  }

  private data class EntitySnapshot(
    val entity: Int,
    val nameLower: String,
    val wMinX: Float,
    val wMinY: Float,
    val wMinZ: Float,
    val wMaxX: Float,
    val wMaxY: Float,
    val wMaxZ: Float,
    val xform: FloatArray,
    val detSign: Float,
    val slots: List<VisualizationGlbMaterials.Primitive>?,
    val isGlazing: Boolean,
    val isShadowCaster: Boolean,
  )

  private data class RugBox(
    val entity: Int,
    val minX: Float,
    val maxX: Float,
    val minZ: Float,
    val maxZ: Float,
    val quadY: Float,
  )

  private data class SurfaceCandidate(
    val owner: EntitySnapshot,
    val surfaceY: Float,
    val minX: Float,
    val maxX: Float,
    val minZ: Float,
    val maxZ: Float,
    val area: Float,
  )

  private class GeometryCapture(
    val layout: VisualizationGlbMaterials?,
    val snapshots: List<EntitySnapshot>,
    val rugBoxes: List<RugBox>,
    val rugEntitySet: Set<Int>,
    val center: FloatArray,
    val half: FloatArray,
    val floorY: Float,
    val groundY: Float,
    val minX: Float,
    val maxX: Float,
    val minZ: Float,
    val maxZ: Float,
    val spanX: Float,
    val spanZ: Float,
    val sceneScale: Float,
    val floorLayoutKey: String,
  )

  private class StaticElevatedSurface(
    val cand: SurfaceCandidate,
    val tileIdx: Int,
    val qMinX: Float,
    val qMaxX: Float,
    val qMinZ: Float,
    val qMaxZ: Float,
    val qSpanX: Float,
    val qSpanZ: Float,
    val coverage: FloatArray,
    val sContact: FloatArray,
    val sAmbient: FloatArray,
    /** Packed world-space prop triangles above this tabletop (9 floats per triangle: ax,ay,az,bx,by,bz,cx,cy,cz). */
    val propTris: FloatArray,
    val propTriCount: Int,
  )

  private class StaticBakeState(
    val contactGrid: FloatArray, // 512x512
    val ambientCombined: FloatArray, // 512x512 merged from 3 height-stratified bands
    val elevatedSurfaces: List<StaticElevatedSurface>,
    val surfaceLayoutKey: String,
  )

  private class UploadPayload(
    val floorBytes: ByteBuffer,
    val nonZeroFloorPx: Int,
    val atlasBytes: ByteBuffer?,
  )

  private fun captureGeometry(
    asset: ShadowCacheAssetSource,
    materialsLayout: VisualizationGlbMaterials?,
    bounds: Box,
    floorY: Float,
    giPrimitivesFor: (Int) -> List<VisualizationGlbMaterials.Primitive>? = { null },
    focusCenter: FloatArray? = null,
    tileHalfOverride: Float = 0f,
    sceneScale: Float = computeSceneScale(asset.filamentAsset.boundingBox, bounds),
  ): GeometryCapture {
    val fullHalf = bounds.halfExtent
    val fullCenter = bounds.center
    val fullSpanX = fullHalf[0] * 2.0f
    val fullSpanZ = fullHalf[2] * 2.0f
    val useLocalTile = focusCenter != null && (tileHalfOverride > 0f || fullSpanX > 16.5f * sceneScale || fullSpanZ > 16.5f * sceneScale)
    val minX: Float
    val maxX: Float
    val minZ: Float
    val maxZ: Float
    val center: FloatArray
    val half: FloatArray
    if (useLocalTile && focusCenter != null) {
      val step = 2.5f * sceneScale
      val qx = (focusCenter[0] / step).roundToInt() * step
      val qz = (focusCenter[2] / step).roundToInt() * step
      val tileHalf = if (tileHalfOverride > 0f) tileHalfOverride else 9.0f * sceneScale
      minX = qx - tileHalf
      maxX = qx + tileHalf
      minZ = qz - tileHalf
      maxZ = qz + tileHalf
      center = floatArrayOf(qx, fullCenter[1], qz)
      half = floatArrayOf(tileHalf, fullHalf[1], tileHalf)
    } else {
      half = fullHalf.clone()
      center = fullCenter.clone()
      val maxXZ = max(half[0], half[2]).coerceAtLeast(1.0f * sceneScale)
      val pad = (maxXZ * 0.08f).coerceIn(0.3f * sceneScale, 1.0f * sceneScale)
      minX = center[0] - half[0] - pad
      maxX = center[0] + half[0] + pad
      minZ = center[2] - half[2] - pad
      maxZ = center[2] + half[2] + pad
    }
    val groundY = floorY + (0.008f * sceneScale).coerceIn(0.008f, 0.045f)
    val spanX = (maxX - minX).coerceAtLeast(0.1f)
    val spanZ = (maxZ - minZ).coerceAtLeast(0.1f)

    val manager = engine.renderableManager
    val tm = engine.transformManager
    val filamentAsset = asset.filamentAsset
    val localBox = Box()
    val snapshots = ArrayList<EntitySnapshot>(asset.renderableEntities.size)
    val rugBoxes = mutableListOf<RugBox>()

    for (ent in asset.renderableEntities) {
      val rInstance = manager.getInstance(ent)
      if (rInstance == 0) continue
      val eName = asset.nameOf(ent).lowercase()
      val primCount = manager.getPrimitiveCount(rInstance)
      val matNames = List(primCount) { manager.getMaterialInstanceAt(rInstance, it).name.orEmpty() }
      val slots = giPrimitivesFor(ent)
        ?: materialsLayout?.primitives(filamentAsset.getName(ent).orEmpty(), matNames)
      val hasTransparentMat = matNames.any { m ->
        val ml = m.lowercase()
        val desc = materialsLayout?.description(m)
        desc?.transparent == true || desc?.transmission == true ||
          ml.contains("glass") || ml.contains("glazing") || ml.contains("window") || ml.contains("oyna")
      }
      val isGlazing = hasTransparentMat || eName.contains("glass") || eName.contains("glazing") || eName.contains("window")

      manager.getAxisAlignedBoundingBox(rInstance, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val xform = FloatArray(16)
      val tInstance = tm.getInstance(ent)
      if (tInstance != 0) {
        tm.getWorldTransform(tInstance, xform)
      } else {
        xform[0] = 1f; xform[5] = 1f; xform[10] = 1f; xform[15] = 1f
      }
      val det = xform[0] * (xform[5] * xform[10] - xform[6] * xform[9]) -
        xform[4] * (xform[1] * xform[10] - xform[2] * xform[9]) +
        xform[8] * (xform[1] * xform[6] - xform[2] * xform[5])
      val detSign = if (det < 0f) -1f else 1f

      var wMinX = Float.POSITIVE_INFINITY; var wMinY = Float.POSITIVE_INFINITY; var wMinZ = Float.POSITIVE_INFINITY
      var wMaxX = Float.NEGATIVE_INFINITY; var wMaxY = Float.NEGATIVE_INFINITY; var wMaxZ = Float.NEGATIVE_INFINITY
      for (sx in -1..1 step 2) for (sy in -1..1 step 2) for (sz in -1..1 step 2) {
        val lx = lc[0] + lh[0] * sx
        val ly = lc[1] + lh[1] * sy
        val lz = lc[2] + lh[2] * sz
        val wx = xform[0] * lx + xform[4] * ly + xform[8] * lz + xform[12]
        val wy = xform[1] * lx + xform[5] * ly + xform[9] * lz + xform[13]
        val wz = xform[2] * lx + xform[6] * ly + xform[10] * lz + xform[14]
        if (wx < wMinX) wMinX = wx; if (wy < wMinY) wMinY = wy; if (wz < wMinZ) wMinZ = wz
        if (wx > wMaxX) wMaxX = wx; if (wy > wMaxY) wMaxY = wy; if (wz > wMaxZ) wMaxZ = wz
      }

      if (wMaxX < minX - 0.6f || wMinX > maxX + 0.6f || wMaxZ < minZ - 0.6f || wMinZ > maxZ + 0.6f) {
        continue
      }

      snapshots.add(
        EntitySnapshot(
          entity = ent, nameLower = eName,
          wMinX = wMinX, wMinY = wMinY, wMinZ = wMinZ,
          wMaxX = wMaxX, wMaxY = wMaxY, wMaxZ = wMaxZ,
          xform = xform, detSign = detSign, slots = slots,
          isGlazing = isGlazing, isShadowCaster = manager.isShadowCaster(rInstance),
        ),
      )

      val notCeiling = !eName.contains("ceiling") && !eName.contains("main room") && !isGlazing
      val rdx = wMaxX - wMinX; val rdy = wMaxY - wMinY; val rdz = wMaxZ - wMinZ
      if (notCeiling && wMaxX >= minX && wMinX <= maxX && wMaxZ >= minZ && wMinZ <= maxZ) {
        val isBaseFloor = eName == "floor" && kotlin.math.abs(wMaxY - floorY) <= 0.015f
        if (!isBaseFloor) {
          val isNamedRug = eName.contains("rug") || eName.contains("carpet") || eName.contains("gilam") ||
            eName.contains("fur") || eName.contains("shag") || eName.contains("kover") || eName.contains("palas")
          val maxRugH = if (isNamedRug) 0.16f else 0.085f
          val isFloorRug = eName != "floor" &&
            !(rdx > spanX * 0.76f && rdz > spanZ * 0.76f) &&
            wMinY in (floorY - 0.05f)..(floorY + 0.05f) &&
            rdy in 0.001f..maxRugH && rdx >= 0.55f && rdz >= 0.55f
          val notFurnitureMass = !eName.contains("sofa") && !eName.contains("couch") &&
            !eName.contains("bed") && !eName.contains("chair") && !eName.contains("table") &&
            !eName.contains("cabinet") && !eName.contains("island") && !eName.contains("counter") &&
            !eName.contains("wall") && !eName.contains("curtain")
          val isSplitLevelPlatform = notFurnitureMass &&
            rdx >= 1.4f && rdz >= 1.4f && rdy in 0.01f..0.90f &&
            wMinY in (floorY - 0.25f)..(floorY + 0.45f) &&
            wMaxY in (floorY + 0.015f)..(floorY + 0.90f)
          if (isFloorRug || isSplitLevelPlatform) {
            val maxQuadOffset = if (isSplitLevelPlatform) 0.92f else 0.16f
            rugBoxes.add(
              RugBox(
                entity = ent,
                minX = wMinX.coerceIn(minX, maxX), maxX = wMaxX.coerceIn(minX, maxX),
                minZ = wMinZ.coerceIn(minZ, maxZ), maxZ = wMaxZ.coerceIn(minZ, maxZ),
                quadY = (wMaxY + 0.005f).coerceIn(groundY + 0.003f, groundY + maxQuadOffset),
              ),
            )
          }
        }
      }
    }

    val floorKey = buildString {
      append("${minX.toInt()}_${maxX.toInt()}_${minZ.toInt()}_${maxZ.toInt()}_${(groundY * 100).toInt()}|${rugBoxes.size}")
      for (rug in rugBoxes) append("|${rug.entity}:${(rug.quadY * 100).toInt()}")
    }
    return GeometryCapture(
      layout = materialsLayout,
      snapshots = snapshots,
      rugBoxes = rugBoxes,
      rugEntitySet = rugBoxes.mapTo(HashSet(rugBoxes.size)) { it.entity },
      center = center, half = half, floorY = floorY, groundY = groundY,
      minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ, spanX = spanX, spanZ = spanZ,
      sceneScale = sceneScale,
      floorLayoutKey = floorKey,
    )
  }

  private fun buildStaticBake(capture: GeometryCapture, isCancelled: () -> Boolean): StaticBakeState? {
    val texSize = FLOOR_TEX_SIZE
    val contactGrid = FloatArray(texSize * texSize)
    val ambientGrid = FloatArray(texSize * texSize)
    val ambientMidGrid = FloatArray(texSize * texSize)
    val ambientFarGrid = FloatArray(texSize * texSize)

    fun toGridX(wx: Float): Float = ShadowCacheRasterizer.toGridCoord(wx, capture.minX, capture.spanX, texSize)
    fun toGridZ(wz: Float): Float = ShadowCacheRasterizer.toGridCoord(wz, capture.minZ, capture.spanZ, texSize)

    val s = capture.sceneScale
    val roomH = max(capture.half[1] * 2.0f, 3.2f * s)
    val layout = capture.layout

    for (snap in capture.snapshots) {
      if (isCancelled()) return null
      if (!snap.isShadowCaster || snap.isGlazing) continue
      val eName = snap.nameLower
      if (eName == "floor" || eName.contains("ceiling") || eName.contains("main room")) continue
      if (snap.entity in capture.rugEntitySet) continue

      val localGroundY = localGroundYFor(snap, capture)
      if (!shouldCastOntoFloor(snap, localGroundY, capture.half, s)) continue

      val wallBaseOnly = isWallBaseOnly(snap, roomH, capture.spanX, capture.spanZ, s)
      val isConsolidatedBucket = eName.contains("lumen") || eName.contains("unified") ||
        eName.contains("atlas") || eName.contains("merged") || eName.contains("batch")
      val xf = snap.xform
      var usedTriangles = false

      if (layout != null && snap.slots != null) {
        for (prim in snap.slots) {
          if (prim.positions == null) continue
          usedTriangles = true
          layout.forEachShadowTriangle(prim, maxTriangles = 3200) { ax, ay, az, bx, by, bz, cx, cy, cz ->
            val wax = xf[0] * ax + xf[4] * ay + xf[8] * az + xf[12]
            val way = xf[1] * ax + xf[5] * ay + xf[9] * az + xf[13]
            val waz = xf[2] * ax + xf[6] * ay + xf[10] * az + xf[14]
            val wbx = xf[0] * bx + xf[4] * by + xf[8] * bz + xf[12]
            val wby = xf[1] * bx + xf[5] * by + xf[9] * bz + xf[13]
            val wbz = xf[2] * bx + xf[6] * by + xf[10] * bz + xf[14]
            val wcx = xf[0] * cx + xf[4] * cy + xf[8] * cz + xf[12]
            val wcy = xf[1] * cx + xf[5] * cy + xf[9] * cz + xf[13]
            val wcz = xf[2] * cx + xf[6] * cy + xf[10] * cz + xf[14]
            val maxY = max(way, max(wby, wcy))
            if (maxY <= localGroundY + 0.008f * s) return@forEachShadowTriangle
            val lowY = min(way, min(wby, wcy))

            // In consolidated GLB buckets, walls and furniture share one renderable; filter per-triangle
            // rather than dropping all furniture ambient/contact shadows above 0.35m.
            val triWallOnly = if (wallBaseOnly && !isConsolidatedBucket) {
              true
            } else if (wallBaseOnly) {
              val ux = wbx - wax; val uy = wby - way; val uz = wbz - waz
              val vx = wcx - wax; val vy = wcy - way; val vz = wcz - waz
              val crx = uy * vz - uz * vy; val cry = uz * vx - ux * vz; val crz = ux * vy - uy * vx
              val len = sqrt(crx * crx + cry * cry + crz * crz).coerceAtLeast(1e-5f)
              val isFlatFloorPiece = abs(cry) / len >= 0.85f && maxY <= localGroundY + 0.025f * s
              val isCeilingOrUpperWall = lowY > localGroundY + 1.85f * s ||
                (maxY > localGroundY + roomH * 0.68f && abs(cry) / len < 0.35f)
              isFlatFloorPiece || isCeilingOrUpperWall
            } else {
              false
            }

            if (triWallOnly) {
              if (lowY <= localGroundY + 0.35f * s && maxY > localGroundY + 0.025f * s) {
                val gx0 = toGridX(wax); val gz0 = toGridZ(waz)
                val gx1 = toGridX(wbx); val gz1 = toGridZ(wbz)
                val gx2 = toGridX(wcx); val gz2 = toGridZ(wcz)
                if (way <= localGroundY + 0.25f * s && wby <= localGroundY + 0.25f * s) {
                  ShadowCacheRasterizer.rasterEdgeSegment(contactGrid, texSize, gx0, gz0, gx1, gz1, 0.62f)
                  ShadowCacheRasterizer.rasterEdgeSegment(ambientGrid, texSize, gx0, gz0, gx1, gz1, 0.56f)
                }
                if (wby <= localGroundY + 0.25f * s && wcy <= localGroundY + 0.25f * s) {
                  ShadowCacheRasterizer.rasterEdgeSegment(contactGrid, texSize, gx1, gz1, gx2, gz2, 0.62f)
                  ShadowCacheRasterizer.rasterEdgeSegment(ambientGrid, texSize, gx1, gz1, gx2, gz2, 0.56f)
                }
                if (wcy <= localGroundY + 0.25f * s && way <= localGroundY + 0.25f * s) {
                  ShadowCacheRasterizer.rasterEdgeSegment(contactGrid, texSize, gx2, gz2, gx0, gz0, 0.62f)
                  ShadowCacheRasterizer.rasterEdgeSegment(ambientGrid, texSize, gx2, gz2, gx0, gz0, 0.56f)
                }
              }
              return@forEachShadowTriangle
            }

            if (lowY <= localGroundY + 0.18f * s) {
              ShadowCacheRasterizer.rasterTriangle(
                contactGrid, texSize,
                toGridX(wax), toGridZ(waz), toGridX(wbx), toGridZ(wbz), toGridX(wcx), toGridZ(wcz), 0.86f,
              )
            }

            val avgY = (way + wby + wcy) / 3f
            val h = (avgY - localGroundY).coerceAtLeast(0f) / s
            if (isConsolidatedBucket || snap.wMinY <= localGroundY + 1.15f * s) {
              if (h in 0.03f..0.42f) {
                ShadowCacheRasterizer.rasterTriangle(
                  ambientGrid, texSize,
                  toGridX(wax), toGridZ(waz), toGridX(wbx), toGridZ(wbz), toGridX(wcx), toGridZ(wcz),
                  (1f - h / 0.50f).coerceIn(0.28f, 1.0f) * 0.66f,
                )
              }
              if (h in 0.32f..0.95f) {
                ShadowCacheRasterizer.rasterTriangle(
                  ambientMidGrid, texSize,
                  toGridX(wax), toGridZ(waz), toGridX(wbx), toGridZ(wbz), toGridX(wcx), toGridZ(wcz),
                  (1f - (h - 0.32f) / 0.85f).coerceIn(0.32f, 1.0f) * 0.54f,
                )
              }
              if (h in 0.80f..1.90f) {
                ShadowCacheRasterizer.rasterTriangle(
                  ambientFarGrid, texSize,
                  toGridX(wax), toGridZ(waz), toGridX(wbx), toGridZ(wbz), toGridX(wcx), toGridZ(wcz),
                  (1f - (h - 0.80f) / 1.35f).coerceIn(0.20f, 0.82f) * 0.36f,
                )
              }
            }
          }
        }
      }

      if (!usedTriangles && !wallBaseOnly) {
        val gx0 = toGridX(snap.wMinX).toInt().coerceIn(0, texSize - 1)
        val gx1 = toGridX(snap.wMaxX).toInt().coerceIn(0, texSize - 1)
        val gz0 = toGridZ(snap.wMinZ).toInt().coerceIn(0, texSize - 1)
        val gz1 = toGridZ(snap.wMaxZ).toInt().coerceIn(0, texSize - 1)
        val gcx = (gx0 + gx1) * 0.5f
        val gcz = (gz0 + gz1) * 0.5f
        val rxHalf = ((gx1 - gx0) * 0.5f).coerceAtLeast(1.0f)
        val rzHalf = ((gz1 - gz0) * 0.5f).coerceAtLeast(1.0f)
        if (snap.wMinY <= localGroundY + 0.18f * s) {
          for (pz in gz0..gz1) {
            val rz = (pz - gcz) / rzHalf
            val row = pz * texSize
            for (px in gx0..gx1) {
              val rx = (px - gcx) / rxHalf
              val radial = (1f - rx * rx - rz * rz).coerceIn(0f, 1f)
              if (radial > 0f) {
                val v = 0.48f * radial * sqrt(radial)
                if (v > contactGrid[row + px]) contactGrid[row + px] = v
              }
            }
          }
        }
        val boxH = ((snap.wMinY + snap.wMaxY) * 0.5f - localGroundY).coerceIn(0.10f, 2.2f)
        if (snap.wMinY <= localGroundY + 1.15f) {
          val ambTarget = when {
            boxH <= 0.42f -> ambientGrid
            boxH <= 0.95f -> ambientMidGrid
            else -> ambientFarGrid
          }
          for (pz in gz0..gz1) {
            val rz = (pz - gcz) / rzHalf
            val row = pz * texSize
            for (px in gx0..gx1) {
              val rx = (px - gcx) / rxHalf
              val radial = (1f - rx * rx - rz * rz).coerceIn(0f, 1f)
              if (radial > 0f) {
                val v = 0.36f * radial
                if (v > ambTarget[row + px]) ambTarget[row + px] = v
              }
            }
          }
        }
      }
    }

    if (isCancelled()) return null
    val tmp = FloatArray(texSize * texSize)
    val pxPerMeter = (texSize / max(capture.spanX, capture.spanZ)).coerceIn(8f, 96f)
    val rAmbNear = (pxPerMeter * 0.035f).roundToInt().coerceIn(1, 2)
    val rAmbMid = (pxPerMeter * 0.11f).roundToInt().coerceIn(2, 5)
    val rAmbFar = (pxPerMeter * 0.22f).roundToInt().coerceIn(3, 8)
    ShadowCacheRasterizer.dilateSquare(contactGrid, tmp, texSize, radius = 1)
    ShadowCacheRasterizer.blurSquare(contactGrid, tmp, texSize, radius = 1, passes = 2)
    ShadowCacheRasterizer.blurSquare(ambientGrid, tmp, texSize, radius = rAmbNear, passes = 2)
    ShadowCacheRasterizer.blurSquare(ambientMidGrid, tmp, texSize, radius = rAmbMid, passes = 2)
    ShadowCacheRasterizer.blurSquare(ambientFarGrid, tmp, texSize, radius = rAmbFar, passes = 2)

    val ambientCombined = FloatArray(texSize * texSize)
    for (i in ambientCombined.indices) {
      ambientCombined[i] = max(ambientGrid[i], max(ambientMidGrid[i] * 0.92f, ambientFarGrid[i] * 0.78f))
    }

    val elevatedSurfaces = if (layout != null) {
      buildStaticElevatedSurfaces(layout, capture, isCancelled) ?: return null
    } else {
      emptyList()
    }
    val surfKey = buildString {
      append(elevatedSurfaces.size)
      for (s in elevatedSurfaces) append("|${s.cand.owner.entity}:${(s.cand.surfaceY * 100).toInt()}:${s.tileIdx}")
    }
    return StaticBakeState(contactGrid, ambientCombined, elevatedSurfaces, surfKey)
  }

  private fun buildStaticElevatedSurfaces(
    layout: VisualizationGlbMaterials,
    capture: GeometryCapture,
    isCancelled: () -> Boolean,
  ): List<StaticElevatedSurface>? {
    val candidates = detectElevatedSurfaces(layout, capture)
    if (candidates.isEmpty()) return emptyList()
    val innerSize = TILE_SIZE - ATLAS_PAD_PX * 2
    val sTmp = FloatArray(TILE_SIZE * TILE_SIZE)
    val result = mutableListOf<StaticElevatedSurface>()

    for (cand in candidates) {
      if (isCancelled()) return null
      if (result.size >= ATLAS_COLS * ATLAS_ROWS) break
      val padW = 0.04f
      val qMinX = cand.minX - padW; val qMaxX = cand.maxX + padW
      val qMinZ = cand.minZ - padW; val qMaxZ = cand.maxZ + padW
      val qSpanX = (qMaxX - qMinX).coerceAtLeast(0.2f)
      val qSpanZ = (qMaxZ - qMinZ).coerceAtLeast(0.2f)
      val sy = cand.surfaceY

      fun toTileX(wx: Float): Float = ATLAS_PAD_PX + ShadowCacheRasterizer.toGridCoord(wx, qMinX, qSpanX, innerSize)
      fun toTileZ(wz: Float): Float = ATLAS_PAD_PX + ShadowCacheRasterizer.toGridCoord(wz, qMinZ, qSpanZ, innerSize)

      val coverage = FloatArray(TILE_SIZE * TILE_SIZE)
      val owner = cand.owner
      val oxf = owner.xform
      for (prim in owner.slots.orEmpty()) {
        if (prim.positions == null) continue
        layout.forEachShadowTriangle(prim, maxTriangles = 3200) { ax, ay, az, bx, by, bz, cx, cy, cz ->
          val wax = oxf[0] * ax + oxf[4] * ay + oxf[8] * az + oxf[12]
          val way = oxf[1] * ax + oxf[5] * ay + oxf[9] * az + oxf[13]
          val waz = oxf[2] * ax + oxf[6] * ay + oxf[10] * az + oxf[14]
          val wbx = oxf[0] * bx + oxf[4] * by + oxf[8] * bz + oxf[12]
          val wby = oxf[1] * bx + oxf[5] * by + oxf[9] * bz + oxf[13]
          val wbz = oxf[2] * bx + oxf[6] * by + oxf[10] * bz + oxf[14]
          val wcx = oxf[0] * cx + oxf[4] * cy + oxf[8] * cz + oxf[12]
          val wcy = oxf[1] * cx + oxf[5] * cy + oxf[9] * cz + oxf[13]
          val wcz = oxf[2] * cx + oxf[6] * cy + oxf[10] * cz + oxf[14]
          val avgY = (way + wby + wcy) / 3f
          if (avgY !in (sy - 0.045f)..(sy + 0.020f)) return@forEachShadowTriangle
          val ux = wbx - wax; val uy = wby - way; val uz = wbz - waz
          val vx = wcx - wax; val vy = wcy - way; val vz = wcz - waz
          val crx = uy * vz - uz * vy; val cry = uz * vx - ux * vz; val crz = ux * vy - uy * vx
          val len = sqrt(crx * crx + cry * cry + crz * crz)
          if (len > 1e-5f && (cry * owner.detSign) / len > 0.72f) {
            ShadowCacheRasterizer.rasterTriangle(
              coverage, TILE_SIZE,
              toTileX(wax), toTileZ(waz), toTileX(wbx), toTileZ(wbz), toTileX(wcx), toTileZ(wcz),
              1.0f, maxBoxPixels = TILE_SIZE * TILE_SIZE,
            )
          }
        }
      }

      ShadowCacheRasterizer.erodeBinaryMask(coverage, sTmp, TILE_SIZE, radius = 1)
      var covPx = 0
      for (v in coverage) if (v > 0.5f) covPx++
      if (covPx < 24) continue

      val sContact = FloatArray(TILE_SIZE * TILE_SIZE)
      val sAmbient = FloatArray(TILE_SIZE * TILE_SIZE)
      var propBuf = FloatArray(9 * 256)
      var propTriCount = 0

      for (other in capture.snapshots) {
        if (other.isGlazing || other.slots == null) continue
        if (other.wMaxX < qMinX - 0.12f || other.wMinX > qMaxX + 0.12f) continue
        if (other.wMaxZ < qMinZ - 0.12f || other.wMinZ > qMaxZ + 0.12f) continue
        if (other.wMaxY <= sy + 0.012f || other.wMinY >= sy + 0.72f) continue
        val xf = other.xform
        for (prim in other.slots) {
          if (prim.positions == null) continue
          layout.forEachShadowTriangle(prim, maxTriangles = 3600) { ax, ay, az, bx, by, bz, cx, cy, cz ->
            val wax = xf[0] * ax + xf[4] * ay + xf[8] * az + xf[12]
            val way = xf[1] * ax + xf[5] * ay + xf[9] * az + xf[13]
            val waz = xf[2] * ax + xf[6] * ay + xf[10] * az + xf[14]
            val wbx = xf[0] * bx + xf[4] * by + xf[8] * bz + xf[12]
            val wby = xf[1] * bx + xf[5] * by + xf[9] * bz + xf[13]
            val wbz = xf[2] * bx + xf[6] * by + xf[10] * bz + xf[14]
            val wcx = xf[0] * cx + xf[4] * cy + xf[8] * cz + xf[12]
            val wcy = xf[1] * cx + xf[5] * cy + xf[9] * cz + xf[13]
            val wcz = xf[2] * cx + xf[6] * cy + xf[10] * cz + xf[14]
            val avgY = (way + wby + wcy) / 3f
            if (avgY !in (sy + 0.010f)..(sy + 0.65f)) return@forEachShadowTriangle
            val avgX = (wax + wbx + wcx) / 3f
            val avgZ = (waz + wbz + wcz) / 3f
            if (avgX !in (qMinX - 0.10f)..(qMaxX + 0.10f) || avgZ !in (qMinZ - 0.10f)..(qMaxZ + 0.10f)) {
              return@forEachShadowTriangle
            }
            val lowY = min(way, min(wby, wcy))
            val h = (avgY - sy).coerceAtLeast(0f)
            if (lowY <= sy + 0.055f) {
              ShadowCacheRasterizer.rasterTriangle(
                sContact, TILE_SIZE,
                toTileX(wax), toTileZ(waz), toTileX(wbx), toTileZ(wbz), toTileX(wcx), toTileZ(wcz), 0.76f,
              )
            }
            if (h in 0.008f..0.52f) {
              ShadowCacheRasterizer.rasterTriangle(
                sAmbient, TILE_SIZE,
                toTileX(wax), toTileZ(waz), toTileX(wbx), toTileZ(wbz), toTileX(wcx), toTileZ(wcz),
                (1f - h / 0.62f).coerceIn(0.28f, 1.0f) * 0.52f,
              )
              if (propTriCount < MAX_STORED_PROP_TRIS_PER_SURFACE) {
                val base = propTriCount * 9
                if (base + 9 > propBuf.size) propBuf = propBuf.copyOf(propBuf.size * 2)
                propBuf[base] = wax; propBuf[base + 1] = way; propBuf[base + 2] = waz
                propBuf[base + 3] = wbx; propBuf[base + 4] = wby; propBuf[base + 5] = wbz
                propBuf[base + 6] = wcx; propBuf[base + 7] = wcy; propBuf[base + 8] = wcz
                propTriCount++
              }
            }
          }
        }
      }
      if (propTriCount < 4) continue

      ShadowCacheRasterizer.dilateSquare(sContact, sTmp, TILE_SIZE, radius = 1)
      ShadowCacheRasterizer.blurSquare(sContact, sTmp, TILE_SIZE, radius = 1, passes = 2)
      ShadowCacheRasterizer.blurSquare(sAmbient, sTmp, TILE_SIZE, radius = 3, passes = 2)

      result.add(
        StaticElevatedSurface(
          cand = cand, tileIdx = result.size,
          qMinX = qMinX, qMaxX = qMaxX, qMinZ = qMinZ, qMaxZ = qMaxZ, qSpanX = qSpanX, qSpanZ = qSpanZ,
          coverage = coverage, sContact = sContact, sAmbient = sAmbient,
          propTris = propBuf, propTriCount = propTriCount,
        ),
      )
    }
    return result
  }

  private fun buildDynamicComposite(
    capture: GeometryCapture,
    staticState: StaticBakeState,
    dominantLightDir: FloatArray,
    portals: List<WindowPortal>,
    fixturePositions: List<FloatArray>,
    sunStrength: Float,
    skyStrength: Float,
    preset: String,
    policy: ShadowSystemModule.ShadowCachePolicy,
    isCancelled: () -> Boolean,
  ): UploadPayload? {
    val invY = 1f / max(0.50f, -dominantLightDir[1])
    val projX = (dominantLightDir[0] * invY).coerceIn(-1.55f, 1.55f)
    val projZ = (dominantLightDir[2] * invY).coerceIn(-1.55f, 1.55f)

    val (secondaryDirs, radialFixtures) = ShadowCacheRasterizer.resolveSecondarySources(
      dominantLightDir = dominantLightDir,
      roomCenter = capture.center,
      portals = portals,
      fixturePositions = fixturePositions,
      sunStrength = sunStrength,
      skyStrength = skyStrength,
      preset = preset,
      floorY = capture.floorY,
    )

    val dirSize = DIR_GRID_SIZE
    val midGrid = FloatArray(dirSize * dirSize)
    val farGrid = FloatArray(dirSize * dirSize)
    val portalGrid = FloatArray(dirSize * dirSize)
    val portalFarGrid = FloatArray(dirSize * dirSize)

    fun toDirX(wx: Float): Float = ShadowCacheRasterizer.toGridCoord(wx, capture.minX, capture.spanX, dirSize)
    fun toDirZ(wz: Float): Float = ShadowCacheRasterizer.toGridCoord(wz, capture.minZ, capture.spanZ, dirSize)

    val s = capture.sceneScale
    val roomH = max(capture.half[1] * 2.0f, 3.2f * s)
    val layout = capture.layout

    for (snap in capture.snapshots) {
      if (isCancelled()) return null
      if (!snap.isShadowCaster || snap.isGlazing) continue
      val eName = snap.nameLower
      if (eName == "floor" || eName.contains("ceiling") || eName.contains("main room")) continue
      if (snap.entity in capture.rugEntitySet) continue

      val localGroundY = localGroundYFor(snap, capture)
      if (!shouldCastOntoFloor(snap, localGroundY, capture.half, s)) continue
      if (isWallBaseOnly(snap, roomH, capture.spanX, capture.spanZ, s)) continue

      val xf = snap.xform
      var usedTriangles = false
      if (layout != null && snap.slots != null) {
        for (prim in snap.slots) {
          if (prim.positions == null) continue
          usedTriangles = true
          layout.forEachShadowTriangle(prim, maxTriangles = 2400) { ax, ay, az, bx, by, bz, cx, cy, cz ->
            val wax = xf[0] * ax + xf[4] * ay + xf[8] * az + xf[12]
            val way = xf[1] * ax + xf[5] * ay + xf[9] * az + xf[13]
            val waz = xf[2] * ax + xf[6] * ay + xf[10] * az + xf[14]
            val wbx = xf[0] * bx + xf[4] * by + xf[8] * bz + xf[12]
            val wby = xf[1] * bx + xf[5] * by + xf[9] * bz + xf[13]
            val wbz = xf[2] * bx + xf[6] * by + xf[10] * bz + xf[14]
            val wcx = xf[0] * cx + xf[4] * cy + xf[8] * cz + xf[12]
            val wcy = xf[1] * cx + xf[5] * cy + xf[9] * cz + xf[13]
            val wcz = xf[2] * cx + xf[6] * cy + xf[10] * cz + xf[14]
            if (max(way, max(wby, wcy)) <= localGroundY + 0.008f * s) return@forEachShadowTriangle
            val avgX = (wax + wbx + wcx) / 3f
            val avgY = (way + wby + wcy) / 3f
            val avgZ = (waz + wbz + wcz) / 3f
            val rawH = (avgY - localGroundY).coerceAtLeast(0f)
            val hNorm = rawH / s

            if (hNorm in 0.06f..1.05f) {
              val offX = projX * rawH * 0.85f
              val offZ = projZ * rawH * 0.85f
              ShadowCacheRasterizer.rasterTriangle(
                midGrid, dirSize,
                toDirX(wax + offX), toDirZ(waz + offZ),
                toDirX(wbx + offX), toDirZ(wbz + offZ),
                toDirX(wcx + offX), toDirZ(wcz + offZ),
                (1f - hNorm / 1.25f).coerceIn(0.42f, 1.0f) * 0.60f,
                maxBoxPixels = 7000,
              )
            }
            if (hNorm in 0.65f..2.50f) {
              val offX = projX * rawH * 1.02f
              val offZ = projZ * rawH * 1.02f
              ShadowCacheRasterizer.rasterTriangle(
                farGrid, dirSize,
                toDirX(wax + offX), toDirZ(waz + offZ),
                toDirX(wbx + offX), toDirZ(wbz + offZ),
                toDirX(wcx + offX), toDirZ(wcz + offZ),
                (1f - (hNorm - 0.65f) / 2.35f).coerceIn(0.36f, 1.0f) * 0.44f,
                maxBoxPixels = 7000,
              )
            }
            if (hNorm in 0.05f..2.00f) {
              val isFarPortalBand = hNorm >= 0.55f
              val hFalloff = (1f - hNorm / 2.25f).coerceIn(0.26f, 1.0f)
              val targetGrid = if (isFarPortalBand) portalFarGrid else portalGrid
              for (src in secondaryDirs) {
                val offX = src.projX * rawH * 0.90f
                val offZ = src.projZ * rawH * 0.90f
                ShadowCacheRasterizer.rasterTriangle(
                  targetGrid, dirSize,
                  toDirX(wax + offX), toDirZ(waz + offZ),
                  toDirX(wbx + offX), toDirZ(wbz + offZ),
                  toDirX(wcx + offX), toDirZ(wcz + offZ),
                  hFalloff * src.weight * if (isFarPortalBand) 0.56f else 0.72f,
                  maxBoxPixels = 7000,
                )
              }
              for (fix in radialFixtures) {
                val dy = (fix.originY - avgY).coerceAtLeast(0.45f * s)
                val offX = (((avgX - fix.originX) / dy) * rawH).coerceIn(-1.4f * rawH, 1.4f * rawH)
                val offZ = (((avgZ - fix.originZ) / dy) * rawH).coerceIn(-1.4f * rawH, 1.4f * rawH)
                ShadowCacheRasterizer.rasterTriangle(
                  targetGrid, dirSize,
                  toDirX(wax + offX), toDirZ(waz + offZ),
                  toDirX(wbx + offX), toDirZ(wbz + offZ),
                  toDirX(wcx + offX), toDirZ(wcz + offZ),
                  hFalloff * fix.weight * if (isFarPortalBand) 0.52f else 0.66f,
                  maxBoxPixels = 7000,
                )
              }
            }
          }
        }
      }

      if (!usedTriangles) {
        val boxH = ((snap.wMinY + snap.wMaxY) * 0.5f - localGroundY).coerceIn(0.10f * s, 2.2f * s)
        if (snap.wMinY <= localGroundY + 1.05f * s) {
          val ox0 = toDirX(snap.wMinX + projX * boxH * 0.85f).toInt().coerceIn(0, dirSize - 1)
          val ox1 = toDirX(snap.wMaxX + projX * boxH * 0.85f).toInt().coerceIn(0, dirSize - 1)
          val oz0 = toDirZ(snap.wMinZ + projZ * boxH * 0.85f).toInt().coerceIn(0, dirSize - 1)
          val oz1 = toDirZ(snap.wMaxZ + projZ * boxH * 0.85f).toInt().coerceIn(0, dirSize - 1)
          val cx = (ox0 + ox1) * 0.5f; val cz = (oz0 + oz1) * 0.5f
          val rxH = ((ox1 - ox0) * 0.5f).coerceAtLeast(1f); val rzH = ((oz1 - oz0) * 0.5f).coerceAtLeast(1f)
          for (pz in oz0..oz1) {
            val rz = (pz - cz) / rzH
            val row = pz * dirSize
            for (px in ox0..ox1) {
              val rx = (px - cx) / rxH
              val radial = (1f - rx * rx - rz * rz).coerceIn(0f, 1f)
              if (radial > 0f) {
                val v = 0.42f * radial
                if (v > midGrid[row + px]) midGrid[row + px] = v
              }
            }
          }
        }
        if (snap.wMaxY >= localGroundY + 0.65f && snap.wMinY <= localGroundY + 2.50f) {
          val ox0 = toDirX(snap.wMinX + projX * boxH * 1.02f).toInt().coerceIn(0, dirSize - 1)
          val ox1 = toDirX(snap.wMaxX + projX * boxH * 1.02f).toInt().coerceIn(0, dirSize - 1)
          val oz0 = toDirZ(snap.wMinZ + projZ * boxH * 1.02f).toInt().coerceIn(0, dirSize - 1)
          val oz1 = toDirZ(snap.wMaxZ + projZ * boxH * 1.02f).toInt().coerceIn(0, dirSize - 1)
          val cx = (ox0 + ox1) * 0.5f; val cz = (oz0 + oz1) * 0.5f
          val rxH = ((ox1 - ox0) * 0.5f).coerceAtLeast(1f); val rzH = ((oz1 - oz0) * 0.5f).coerceAtLeast(1f)
          for (pz in oz0..oz1) {
            val rz = (pz - cz) / rzH
            val row = pz * dirSize
            for (px in ox0..ox1) {
              val rx = (px - cx) / rxH
              val radial = (1f - rx * rx - rz * rz).coerceIn(0f, 1f)
              if (radial > 0f) {
                val v = 0.30f * radial
                if (v > farGrid[row + px]) farGrid[row + px] = v
              }
            }
          }
        }
      }
    }

    if (isCancelled()) return null
    val dirTmp = FloatArray(dirSize * dirSize)
    ShadowCacheRasterizer.dilateSquare(midGrid, dirTmp, dirSize, radius = 1)
    ShadowCacheRasterizer.dilateSquare(farGrid, dirTmp, dirSize, radius = 1)
    ShadowCacheRasterizer.blurSquare(midGrid, dirTmp, dirSize, radius = 2, passes = 2)
    ShadowCacheRasterizer.blurSquare(farGrid, dirTmp, dirSize, radius = 4, passes = 2)
    ShadowCacheRasterizer.blurSquare(portalGrid, dirTmp, dirSize, radius = 2, passes = 2)
    ShadowCacheRasterizer.blurSquare(portalFarGrid, dirTmp, dirSize, radius = 6, passes = 2)

    val sunActiveW = ((sunStrength * 0.72f) + 0.28f).coerceIn(0.28f, 1.05f)
    val dirMidWeight = policy.directionalMidWeight * sunActiveW
    val dirFarWeight = policy.directionalFarWeight * sunActiveW
    val portalWeight = policy.portalWeight

    val isAmbientOnly = policy.directionalMidWeight <= 0.01f && policy.directionalFarWeight <= 0.01f
    val maxAlpha = if (isAmbientOnly) 0.56f else 0.76f
    // Use pure black (0, 0, 0) under premultiplied BlendingMode.TRANSPARENT so alpha==0 pixels
    // never emit an un-premultiplied pale gray haze across sunlit floors.
    val shadowR = 0.toByte()
    val shadowG = 0.toByte()
    val shadowB = 0.toByte()

    val texSize = FLOOR_TEX_SIZE
    val floorBytes = ByteBuffer.allocateDirect(texSize * texSize * 4).order(ByteOrder.nativeOrder())
    val edgeMargin = (texSize * 0.08f).coerceAtLeast(1f)
    var nonZeroPx = 0
    for (z in 0 until texSize) {
      val fz = (min(z.toFloat(), (texSize - 1 - z).toFloat()) / edgeMargin).coerceIn(0f, 1f)
      val vNorm = z.toFloat() / (texSize - 1)
      for (x in 0 until texSize) {
        val fx = (min(x.toFloat(), (texSize - 1 - x).toFloat()) / edgeMargin).coerceIn(0f, 1f)
        val uNorm = x.toFloat() / (texSize - 1)
        val idx = z * texSize + x
        val dMid = ShadowCacheRasterizer.sampleBilinear(midGrid, dirSize, uNorm, vNorm)
        val dFar = ShadowCacheRasterizer.sampleBilinear(farGrid, dirSize, uNorm, vNorm)
        val pNear = ShadowCacheRasterizer.sampleBilinear(portalGrid, dirSize, uNorm, vNorm)
        val pFar = ShadowCacheRasterizer.sampleBilinear(portalFarGrid, dirSize, uNorm, vNorm)
        val pVal = max(pNear, pFar * 0.88f)
        val directional = max(dMid * dirMidWeight + dFar * dirFarWeight, pVal * portalWeight)
        val combined = staticState.contactGrid[idx] * policy.contactWeight +
          staticState.ambientCombined[idx] * policy.ambientWeight +
          directional * 0.86f +
          pVal * portalWeight * policy.portalSecondaryBlend
        val alpha = ((combined * fz * fx).coerceIn(0f, maxAlpha) * 255f).toInt().coerceIn(0, 200)
        if (alpha > 8) nonZeroPx++
        floorBytes.put(shadowR).put(shadowG).put(shadowB).put(alpha.toByte())
      }
    }
    floorBytes.flip()

    val atlasBytes = if (!isAmbientOnly && staticState.elevatedSurfaces.isNotEmpty()) {
      compositeElevatedAtlas(
        surfaces = staticState.elevatedSurfaces,
        projX = projX,
        projZ = projZ,
        secondaryProj = secondaryDirs.firstOrNull(),
        sunActiveW = sunActiveW,
        policy = policy,
        isCancelled = isCancelled,
      ) ?: return null
    } else {
      null
    }
    return UploadPayload(floorBytes, nonZeroPx, atlasBytes)
  }

  private fun compositeElevatedAtlas(
    surfaces: List<StaticElevatedSurface>,
    projX: Float,
    projZ: Float,
    secondaryProj: ShadowCacheRasterizer.DirectionalProjection?,
    sunActiveW: Float,
    policy: ShadowSystemModule.ShadowCachePolicy,
    isCancelled: () -> Boolean,
  ): ByteBuffer? {
    val atlasW = ATLAS_COLS * TILE_SIZE
    val atlasH = ATLAS_ROWS * TILE_SIZE
    val innerSize = TILE_SIZE - ATLAS_PAD_PX * 2
    val atlasRgba = ByteArray(atlasW * atlasH * 4)
    val sDirNear = FloatArray(TILE_SIZE * TILE_SIZE)
    val sDirFar = FloatArray(TILE_SIZE * TILE_SIZE)
    val sTmp = FloatArray(TILE_SIZE * TILE_SIZE)
    val dirGainScale = (policy.directionalMidWeight / 0.68f).coerceIn(0.28f, 1.0f)

    for (surf in surfaces) {
      if (isCancelled()) return null
      sDirNear.fill(0f)
      sDirFar.fill(0f)
      val sy = surf.cand.surfaceY
      fun toTileX(wx: Float): Float = ATLAS_PAD_PX + ShadowCacheRasterizer.toGridCoord(wx, surf.qMinX, surf.qSpanX, innerSize)
      fun toTileZ(wz: Float): Float = ATLAS_PAD_PX + ShadowCacheRasterizer.toGridCoord(wz, surf.qMinZ, surf.qSpanZ, innerSize)

      val tris = surf.propTris
      for (t in 0 until surf.propTriCount) {
        val base = t * 9
        val wax = tris[base]; val way = tris[base + 1]; val waz = tris[base + 2]
        val wbx = tris[base + 3]; val wby = tris[base + 4]; val wbz = tris[base + 5]
        val wcx = tris[base + 6]; val wcy = tris[base + 7]; val wcz = tris[base + 8]
        val h = (((way + wby + wcy) / 3f) - sy).coerceAtLeast(0f)
        val ambOp = (1f - h / 0.62f).coerceIn(0.28f, 1.0f) * 0.52f
        val dirTarget = if (h > 0.14f) sDirFar else sDirNear
        val dirGain = if (h > 0.14f) 0.78f else 0.98f
        val offX = projX * h * 0.90f; val offZ = projZ * h * 0.90f
        ShadowCacheRasterizer.rasterTriangle(
          dirTarget, TILE_SIZE,
          toTileX(wax + offX), toTileZ(waz + offZ),
          toTileX(wbx + offX), toTileZ(wbz + offZ),
          toTileX(wcx + offX), toTileZ(wcz + offZ),
          ambOp * dirGain * sunActiveW * dirGainScale,
        )
        if (secondaryProj != null) {
          val offX2 = secondaryProj.projX * h * 0.85f
          val offZ2 = secondaryProj.projZ * h * 0.85f
          ShadowCacheRasterizer.rasterTriangle(
            dirTarget, TILE_SIZE,
            toTileX(wax + offX2), toTileZ(waz + offZ2),
            toTileX(wbx + offX2), toTileZ(wbz + offZ2),
            toTileX(wcx + offX2), toTileZ(wcz + offZ2),
            ambOp * secondaryProj.weight * if (h > 0.14f) 0.60f else 0.76f,
          )
        }
      }

      ShadowCacheRasterizer.blurSquare(sDirNear, sTmp, TILE_SIZE, radius = 1, passes = 2)
      ShadowCacheRasterizer.blurSquare(sDirFar, sTmp, TILE_SIZE, radius = 4, passes = 2)

      val ox = (surf.tileIdx % ATLAS_COLS) * TILE_SIZE
      val oy = (surf.tileIdx / ATLAS_COLS) * TILE_SIZE
      for (tz in 0 until TILE_SIZE) {
        val dstRow = (oy + tz) * atlasW
        val srcRow = tz * TILE_SIZE
        for (tx in 0 until TILE_SIZE) {
          val i = srcRow + tx
          val cov = surf.coverage[i]
          if (cov <= 0f) continue
          val sDir = max(sDirNear[i], sDirFar[i] * 0.85f)
          val combined = (surf.sContact[i] * policy.contactWeight + surf.sAmbient[i] * 0.58f + sDir * 0.82f) * cov
          val alpha = (combined.coerceIn(0f, 0.66f) * 255f).toInt().coerceIn(0, 168)
          val out = (dstRow + ox + tx) * 4
          atlasRgba[out + 3] = alpha.toByte()
        }
      }
    }

    return ByteBuffer.allocateDirect(atlasRgba.size).order(ByteOrder.nativeOrder()).apply {
      put(atlasRgba)
      flip()
    }
  }

  private fun applyUploadOnMainThread(
    capture: GeometryCapture,
    staticState: StaticBakeState,
    upload: UploadPayload,
  ) {
    val mat = ensureMaterial() ?: return
    val sampler = TextureSampler(
      TextureSampler.MinFilter.LINEAR,
      TextureSampler.MagFilter.LINEAR,
      TextureSampler.WrapMode.CLAMP_TO_EDGE,
    ).apply { anisotropy = 1f }

    // 1. Floor + rug quads: update GPU texture in-place when layout matches.
    val existingFloorTex = shadowTexture
    if (entity != 0 && existingFloorTex != null && floorLayoutKey == capture.floorLayoutKey) {
      existingFloorTex.setImage(
        engine, 0, Texture.PixelBufferDescriptor(upload.floorBytes, Texture.Format.RGBA, Texture.Type.UBYTE),
      )
    } else {
      destroyFloorEntityOnly()
      val tex = buildRgbaTexture(FLOOR_TEX_SIZE, FLOOR_TEX_SIZE, upload.floorBytes)
      shadowTexture = tex
      if (materialInstance == null) materialInstance = mat.createInstance()
      materialInstance?.setParameter("shadowMap", tex, sampler)

      val quadCount = 1 + capture.rugBoxes.size
      val vbData = ByteBuffer.allocateDirect(quadCount * 4 * 20).order(ByteOrder.nativeOrder())
      putQuadVerts(vbData, capture.minX, capture.maxX, capture.minZ, capture.maxZ, capture.groundY, 0f, 0f, 1f, 1f)
      for (rug in capture.rugBoxes) {
        val u0 = ((rug.minX - capture.minX) / capture.spanX).coerceIn(0f, 1f)
        val u1 = ((rug.maxX - capture.minX) / capture.spanX).coerceIn(0f, 1f)
        val v0 = ((rug.minZ - capture.minZ) / capture.spanZ).coerceIn(0f, 1f)
        val v1 = ((rug.maxZ - capture.minZ) / capture.spanZ).coerceIn(0f, 1f)
        putQuadVerts(vbData, rug.minX, rug.maxX, rug.minZ, rug.maxZ, rug.quadY, u0, v0, u1, v1)
      }
      vbData.flip()

      val vb = VertexBuffer.Builder()
        .bufferCount(1).vertexCount(quadCount * 4)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
        .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
        .build(engine).also { it.setBufferAt(engine, 0, vbData) }
      vertexBuffer = vb
      val ib = buildQuadIndexBuffer(quadCount)
      indexBuffer = ib

      val e = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(Box(capture.center[0], capture.groundY, capture.center[2], capture.spanX * 0.5f, 1.10f, capture.spanZ * 0.5f))
        .culling(true).castShadows(false).receiveShadows(false).priority(4)
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib, 0, quadCount * 6)
        .material(0, materialInstance!!)
        .build(engine, e)
      scene.addEntity(e)
      entity = e
      floorLayoutKey = capture.floorLayoutKey
    }

    // 2. Elevated tabletop atlas: update in-place when active surfaces match.
    val atlasBytes = upload.atlasBytes
    if (atlasBytes == null || staticState.elevatedSurfaces.isEmpty()) {
      destroySurfaceEntityOnly()
      return
    }
    val existingSurfaceTex = surfaceAtlasTexture
    if (surfaceEntity != 0 && existingSurfaceTex != null && surfaceLayoutKey == staticState.surfaceLayoutKey) {
      existingSurfaceTex.setImage(
        engine, 0, Texture.PixelBufferDescriptor(atlasBytes, Texture.Format.RGBA, Texture.Type.UBYTE),
      )
    } else {
      destroySurfaceEntityOnly()
      val atlasW = ATLAS_COLS * TILE_SIZE
      val atlasH = ATLAS_ROWS * TILE_SIZE
      val atlasTex = buildRgbaTexture(atlasW, atlasH, atlasBytes)
      surfaceAtlasTexture = atlasTex
      if (surfaceMaterialInstance == null) surfaceMaterialInstance = mat.createInstance()
      surfaceMaterialInstance?.setParameter("shadowMap", atlasTex, sampler)

      val qCount = staticState.elevatedSurfaces.size
      val vbData = ByteBuffer.allocateDirect(qCount * 4 * 20).order(ByteOrder.nativeOrder())
      var bMinX = Float.POSITIVE_INFINITY; var bMinY = Float.POSITIVE_INFINITY; var bMinZ = Float.POSITIVE_INFINITY
      var bMaxX = Float.NEGATIVE_INFINITY; var bMaxY = Float.NEGATIVE_INFINITY; var bMaxZ = Float.NEGATIVE_INFINITY
      for (surf in staticState.elevatedSurfaces) {
        val col = surf.tileIdx % ATLAS_COLS
        val row = surf.tileIdx / ATLAS_COLS
        val u0 = (col * TILE_SIZE + ATLAS_PAD_PX).toFloat() / atlasW.toFloat()
        val u1 = (col * TILE_SIZE + TILE_SIZE - ATLAS_PAD_PX).toFloat() / atlasW.toFloat()
        val v0 = (row * TILE_SIZE + ATLAS_PAD_PX).toFloat() / atlasH.toFloat()
        val v1 = (row * TILE_SIZE + TILE_SIZE - ATLAS_PAD_PX).toFloat() / atlasH.toFloat()
        val qy = surf.cand.surfaceY + 0.003f
        putQuadVerts(vbData, surf.qMinX, surf.qMaxX, surf.qMinZ, surf.qMaxZ, qy, u0, v0, u1, v1)
        if (surf.qMinX < bMinX) bMinX = surf.qMinX; if (qy < bMinY) bMinY = qy; if (surf.qMinZ < bMinZ) bMinZ = surf.qMinZ
        if (surf.qMaxX > bMaxX) bMaxX = surf.qMaxX; if (qy > bMaxY) bMaxY = qy; if (surf.qMaxZ > bMaxZ) bMaxZ = surf.qMaxZ
      }
      vbData.flip()

      val vb = VertexBuffer.Builder()
        .bufferCount(1).vertexCount(qCount * 4)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
        .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
        .build(engine).also { it.setBufferAt(engine, 0, vbData) }
      surfaceVertexBuffer = vb
      val ib = buildQuadIndexBuffer(qCount)
      surfaceIndexBuffer = ib

      val e = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(
          Box(
            (bMinX + bMaxX) * 0.5f, (bMinY + bMaxY) * 0.5f, (bMinZ + bMaxZ) * 0.5f,
            max(0.2f, (bMaxX - bMinX) * 0.5f), max(0.1f, (bMaxY - bMinY) * 0.5f), max(0.2f, (bMaxZ - bMinZ) * 0.5f),
          ),
        )
        .culling(true).castShadows(false).receiveShadows(false).priority(4)
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib, 0, qCount * 6)
        .material(0, surfaceMaterialInstance!!)
        .build(engine, e)
      scene.addEntity(e)
      surfaceEntity = e
      surfaceLayoutKey = staticState.surfaceLayoutKey
    }
  }

  private fun localGroundYFor(snap: EntitySnapshot, capture: GeometryCapture): Float {
    var bestQuadY: Float? = null
    for (box in capture.rugBoxes) {
      if (snap.wMaxX >= box.minX && snap.wMinX <= box.maxX &&
        snap.wMaxZ >= box.minZ && snap.wMinZ <= box.maxZ &&
        snap.wMinY >= box.quadY - 0.08f
      ) {
        if (bestQuadY == null || box.quadY > bestQuadY) {
          bestQuadY = box.quadY
        }
      }
    }
    return bestQuadY?.let { it - 0.004f } ?: capture.groundY
  }

  private fun shouldCastOntoFloor(
    snap: EntitySnapshot,
    localGroundY: Float,
    half: FloatArray,
    sceneScale: Float = 1.0f,
  ): Boolean {
    val effectiveHalfY = max(half[1], 2.8f * sceneScale)
    if (snap.wMaxY <= localGroundY + 0.02f * sceneScale) return false
    if (snap.wMinY <= localGroundY + 0.05f * sceneScale && (snap.wMaxY - snap.wMinY) < effectiveHalfY * 0.08f) return false
    if (snap.wMinY > localGroundY + effectiveHalfY * 1.65f) return false
    return true
  }

  private fun isWallBaseOnly(
    snap: EntitySnapshot,
    roomH: Float,
    spanX: Float,
    spanZ: Float,
    sceneScale: Float = 1.0f,
  ): Boolean {
    val isGiantShell = (snap.wMaxX - snap.wMinX) > spanX * 0.72f && (snap.wMaxZ - snap.wMinZ) > spanZ * 0.72f
    val wallMinLen = max(3.5f * sceneScale, max(spanX, spanZ) * 0.32f)
    val isLongPerimeterWall = (snap.wMaxY - snap.wMinY) > roomH * 0.78f &&
      max(snap.wMaxX - snap.wMinX, snap.wMaxZ - snap.wMinZ) > wallMinLen
    return isGiantShell || isLongPerimeterWall
  }

  private fun detectElevatedSurfaces(
    layout: VisualizationGlbMaterials,
    capture: GeometryCapture,
  ): List<SurfaceCandidate> {
    val s = capture.sceneScale
    val minYAllowed = capture.floorY + 0.34f * s
    val maxYAllowed = capture.floorY + 1.38f * s
    val binSize = 0.03f * s
    val binCount = ((maxYAllowed - minYAllowed) / binSize).toInt() + 1

    data class BinStats(
      var area: Float = 0f, var yWeighted: Float = 0f,
      var minX: Float = Float.POSITIVE_INFINITY, var maxX: Float = Float.NEGATIVE_INFINITY,
      var minZ: Float = Float.POSITIVE_INFINITY, var maxZ: Float = Float.NEGATIVE_INFINITY,
    )

    val found = mutableListOf<SurfaceCandidate>()
    for (snap in capture.snapshots) {
      if (snap.isGlazing || snap.slots == null || snap.entity in capture.rugEntitySet) continue
      val n = snap.nameLower
      if (n == "floor" || n.contains("ceiling") || n.contains("main room") ||
        n.contains("chair") || n.contains("stool") || n.contains("sofa") ||
        n.contains("couch") || n.contains("cushion") || n.contains("pillow") ||
        n.contains("curtain") || n.contains("plant")
      ) continue
      val dx = snap.wMaxX - snap.wMinX; val dz = snap.wMaxZ - snap.wMinZ
      if (dx < 0.45f || dz < 0.45f) continue
      val isConsolidatedBucket = n.contains("lumen") || n.contains("unified") ||
        n.contains("atlas") || n.contains("merged") || n.contains("batch")
      if (!isConsolidatedBucket && dx > capture.spanX * 0.65f && dz > capture.spanZ * 0.65f) continue
      if (snap.wMaxY < minYAllowed || snap.wMinY > maxYAllowed) continue

      val bins = Array(binCount) { BinStats() }
      val xf = snap.xform
      for (prim in snap.slots) {
        if (prim.positions == null) continue
        layout.forEachShadowTriangle(prim, maxTriangles = 2400) { ax, ay, az, bx, by, bz, cx, cy, cz ->
          val wax = xf[0] * ax + xf[4] * ay + xf[8] * az + xf[12]
          val way = xf[1] * ax + xf[5] * ay + xf[9] * az + xf[13]
          val waz = xf[2] * ax + xf[6] * ay + xf[10] * az + xf[14]
          val wbx = xf[0] * bx + xf[4] * by + xf[8] * bz + xf[12]
          val wby = xf[1] * bx + xf[5] * by + xf[9] * bz + xf[13]
          val wbz = xf[2] * bx + xf[6] * by + xf[10] * bz + xf[14]
          val wcx = xf[0] * cx + xf[4] * cy + xf[8] * cz + xf[12]
          val wcy = xf[1] * cx + xf[5] * cy + xf[9] * cz + xf[13]
          val wcz = xf[2] * cx + xf[6] * cy + xf[10] * cz + xf[14]
          val avgY = (way + wby + wcy) / 3f
          if (avgY !in minYAllowed..maxYAllowed) return@forEachShadowTriangle
          val ux = wbx - wax; val uy = wby - way; val uz = wbz - waz
          val vx = wcx - wax; val vy = wcy - way; val vz = wcz - waz
          val crx = uy * vz - uz * vy; val cry = uz * vx - ux * vz; val crz = ux * vy - uy * vx
          val len = sqrt(crx * crx + cry * cry + crz * crz)
          if (len <= 1e-5f || (cry * snap.detSign) / len <= 0.78f) return@forEachShadowTriangle
          val area = len * 0.5f
          val b = bins[((avgY - minYAllowed) / binSize).toInt().coerceIn(0, binCount - 1)]
          b.area += area; b.yWeighted += avgY * area
          val tMinX = min(wax, min(wbx, wcx)); val tMaxX = max(wax, max(wbx, wcx))
          val tMinZ = min(waz, min(wbz, wcz)); val tMaxZ = max(waz, max(wbz, wcz))
          if (tMinX < b.minX) b.minX = tMinX; if (tMaxX > b.maxX) b.maxX = tMaxX
          if (tMinZ < b.minZ) b.minZ = tMinZ; if (tMaxZ > b.maxZ) b.maxZ = tMaxZ
        }
      }

      var bestIdx = -1; var bestArea = 0.22f
      for (i in bins.indices) {
        val b = bins[i]
        if (b.area >= bestArea && (b.maxX - b.minX) >= 0.44f && (b.maxZ - b.minZ) >= 0.44f) {
          bestArea = b.area; bestIdx = i
        }
      }
      if (bestIdx >= 0) {
        val b = bins[bestIdx]
        found.add(SurfaceCandidate(snap, b.yWeighted / b.area, b.minX, b.maxX, b.minZ, b.maxZ, b.area))
      }
    }
    return found.sortedByDescending { it.area }
  }

  private fun ensureMaterial(): Material? {
    material?.let { return it }
    val shaderSrc = """
      void material(inout MaterialInputs material) {
          prepareMaterial(material);
          material.baseColor = texture(materialParams_shadowMap, getUV0());
      }
    """.trimIndent()
    val mat = LumenMaterialCache.getOrCompile(engine, "LumenCachedShadowQuad", "shadowQuad|unlit|trans|ds=1|dw=0|$shaderSrc") { fl ->
      MaterialBuilder()
        .name("LumenCachedShadowQuad")
        .shading(MaterialBuilder.Shading.UNLIT)
        .blending(MaterialBuilder.BlendingMode.TRANSPARENT)
        .culling(MaterialBuilder.CullingMode.NONE)
        .doubleSided(true)
        .depthWrite(false)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .platform(MaterialBuilder.Platform.MOBILE)
        .optimization(MaterialBuilder.Optimization.NONE)
        .require(MaterialBuilder.VertexAttribute.UV0)
        .samplerParameter(
          MaterialBuilder.SamplerType.SAMPLER_2D,
          MaterialBuilder.SamplerFormat.FLOAT,
          MaterialBuilder.ParameterPrecision.DEFAULT,
          "shadowMap",
        )
        .material(shaderSrc)
        .build(fl)
    } ?: return null
    material = mat
    return mat
  }

  private fun buildRgbaTexture(width: Int, height: Int, pixelBytes: ByteBuffer): Texture =
    Texture.Builder()
      .width(width).height(height).levels(1)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .format(Texture.InternalFormat.RGBA8)
      .build(engine)
      .also { it.setImage(engine, 0, Texture.PixelBufferDescriptor(pixelBytes, Texture.Format.RGBA, Texture.Type.UBYTE)) }

  private fun putQuadVerts(vbData: ByteBuffer, x0: Float, x1: Float, z0: Float, z1: Float, y: Float, u0: Float, v0: Float, u1: Float, v1: Float) {
    fun putVert(x: Float, vy: Float, z: Float, u: Float, v: Float) {
      vbData.putFloat(x); vbData.putFloat(vy); vbData.putFloat(z); vbData.putFloat(u); vbData.putFloat(v)
    }
    putVert(x0, y, z0, u0, v0); putVert(x1, y, z0, u1, v0); putVert(x1, y, z1, u1, v1); putVert(x0, y, z1, u0, v1)
  }

  private fun buildQuadIndexBuffer(quadCount: Int): IndexBuffer {
    val ibData = ByteBuffer.allocateDirect(quadCount * 6 * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    for (q in 0 until quadCount) {
      val base = (q * 4).toShort()
      ibData.put(base); ibData.put((base + 2).toShort()); ibData.put((base + 1).toShort())
      ibData.put(base); ibData.put((base + 3).toShort()); ibData.put((base + 2).toShort())
    }
    ibData.flip()
    return IndexBuffer.Builder()
      .indexCount(quadCount * 6)
      .bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine)
      .also { it.setBuffer(engine, ibData) }
  }

  private fun destroyFloorEntityOnly() {
    if (entity != 0) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      entity = 0
    }
    vertexBuffer?.let(engine::destroyVertexBuffer); vertexBuffer = null
    indexBuffer?.let(engine::destroyIndexBuffer); indexBuffer = null
    shadowTexture?.let(engine::destroyTexture); shadowTexture = null
    floorLayoutKey = ""
  }

  private fun destroySurfaceEntityOnly() {
    if (surfaceEntity != 0) {
      scene.removeEntity(surfaceEntity)
      engine.destroyEntity(surfaceEntity)
      EntityManager.get().destroy(surfaceEntity)
      surfaceEntity = 0
    }
    surfaceVertexBuffer?.let(engine::destroyVertexBuffer); surfaceVertexBuffer = null
    surfaceIndexBuffer?.let(engine::destroyIndexBuffer); surfaceIndexBuffer = null
    surfaceAtlasTexture?.let(engine::destroyTexture); surfaceAtlasTexture = null
    surfaceLayoutKey = ""
  }

  fun destroy() {
    disposed = true
    bakeGeneration++
    pendingTask?.cancel(true)
    pendingTask = null
    handler.removeCallbacksAndMessages(null)
    cachedCapture = null
    cachedStaticBake = null
    bakedComposites.clear()
    destroyFloorEntityOnly()
    destroySurfaceEntityOnly()
    materialInstance?.let(engine::destroyMaterialInstance); materialInstance = null
    surfaceMaterialInstance?.let(engine::destroyMaterialInstance); surfaceMaterialInstance = null
    material?.let(engine::destroyMaterial); material = null
    lastBakedKey = ""
    lastBakedTileKey = ""
  }
}
