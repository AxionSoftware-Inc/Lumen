package com.example.viewer_flutter.renderer.shadows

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
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Light-state-cached multi-source & multi-surface interior shadow cache.
 *
 * Synthesizes cached soft shadows once per lighting/scene change (0 ms GPU cost
 * during camera orbit/walk):
 * 1. Tight contact occlusion beneath furniture bases, chair legs, and wall seams.
 * 2. Omnidirectional top-down ceiling/sky ambient occlusion beneath furniture
 *    even in zones where no direct sunlight reaches.
 * 3. Multi-source area-light penumbras from the dominant incoming light, secondary
 *    detected window portals, and radial ceiling/pendant fixtures.
 * 4. Elevated horizontal furniture receivers (dining tables, coffee tables,
 *    counters, shelves) packed into a single 512x256 tile atlas with per-surface
 *    triangle coverage masking so oval/L-shaped tabletops never show quad corners.
 */
internal class VisualizationShadowCache(
  private val engine: Engine,
  private val scene: Scene,
) {
  private var entity: Int = 0
  private var vertexBuffer: VertexBuffer? = null
  private var indexBuffer: IndexBuffer? = null
  private var material: Material? = null
  private var materialInstance: MaterialInstance? = null
  private var shadowTexture: Texture? = null

  private var surfaceEntity: Int = 0
  private var surfaceVertexBuffer: VertexBuffer? = null
  private var surfaceIndexBuffer: IndexBuffer? = null
  private var surfaceMaterialInstance: MaterialInstance? = null
  private var surfaceAtlasTexture: Texture? = null

  private var lastBakedKey: String = ""

  val isInstalled: Boolean
    get() = entity != 0

  fun invalidate() {
    lastBakedKey = ""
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
  ) {
    // Exterior scenes already render full-world terrain & plaza shadows via VisualizationEnvironment.
    if (isExterior) {
      if (isInstalled) destroy()
      return
    }
    val dirKey = "$lightKey|${(dominantLightDir[0] * 25).toInt()}_${(dominantLightDir[1] * 25).toInt()}_${(dominantLightDir[2] * 25).toInt()}|" +
      "${(sunStrength * 10).toInt()}_${(skyStrength * 10).toInt()}"
    if (isInstalled && dirKey == lastBakedKey) return

    val t0 = System.nanoTime()
    bake(
      asset = asset,
      materialsLayout = materialsLayout,
      bounds = bounds,
      floorY = floorY,
      dominantLightDir = dominantLightDir,
      portals = portals,
      fixturePositions = fixturePositions,
      sunDirection = sunDirection,
      sunStrength = sunStrength,
      skyStrength = skyStrength,
      preset = preset,
    )
    lastBakedKey = dirKey
    val elapsedMs = (System.nanoTime() - t0) / 1_000_000L
    Log.i("LumenSample", "ShadowCache baked multi-source floor + tabletop shadows in ${elapsedMs}ms (key=$dirKey)")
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

  private fun bake(
    asset: ShadowCacheAssetSource,
    materialsLayout: VisualizationGlbMaterials?,
    bounds: Box,
    floorY: Float,
    dominantLightDir: FloatArray,
    portals: List<WindowPortal>,
    fixturePositions: List<FloatArray>,
    sunDirection: FloatArray,
    sunStrength: Float,
    skyStrength: Float,
    preset: String,
  ) {
    destroyEntitiesOnly()
    val half = bounds.halfExtent
    val maxXZ = max(half[0], half[2]).coerceAtLeast(1.0f)
    val groundY = floorY + 0.006f

    val pad = (maxXZ * 0.08f).coerceIn(0.3f, 1.0f)
    val minX = bounds.center[0] - half[0] - pad
    val maxX = bounds.center[0] + half[0] + pad
    val minZ = bounds.center[2] - half[2] - pad
    val maxZ = bounds.center[2] + half[2] + pad
    val spanX = (maxX - minX).coerceAtLeast(0.1f)
    val spanZ = (maxZ - minZ).coerceAtLeast(0.1f)

    // Primary directional projection shift per meter of height.
    val invY = 1f / max(0.50f, -dominantLightDir[1])
    val projX = (dominantLightDir[0] * invY).coerceIn(-1.55f, 1.55f)
    val projZ = (dominantLightDir[2] * invY).coerceIn(-1.55f, 1.55f)

    val (secondaryDirs, radialFixtures) = ShadowCacheRasterizer.resolveSecondarySources(
      dominantLightDir = dominantLightDir,
      roomCenter = bounds.center,
      portals = portals,
      fixturePositions = fixturePositions,
      sunStrength = sunStrength,
      skyStrength = skyStrength,
      preset = preset,
      floorY = floorY,
    )

    val manager = engine.renderableManager
    val tm = engine.transformManager
    val layout = materialsLayout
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
      val slots = layout?.primitives(filamentAsset.getName(ent).orEmpty(), matNames)
      val hasTransparentMat = matNames.any { m ->
        val ml = m.lowercase()
        val desc = layout?.description(m)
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

      val snap = EntitySnapshot(
        entity = ent,
        nameLower = eName,
        wMinX = wMinX, wMinY = wMinY, wMinZ = wMinZ,
        wMaxX = wMaxX, wMaxY = wMaxY, wMaxZ = wMaxZ,
        xform = xform,
        detSign = detSign,
        slots = slots,
        isGlazing = isGlazing,
        isShadowCaster = manager.isShadowCaster(rInstance),
      )
      snapshots.add(snap)

      if (eName != "floor" && !eName.contains("ceiling") && !eName.contains("main room") && !isGlazing) {
        val rdx = wMaxX - wMinX; val rdy = wMaxY - wMinY; val rdz = wMaxZ - wMinZ
        val isNamedRug = eName.contains("rug") || eName.contains("carpet") || eName.contains("gilam") ||
          eName.contains("fur") || eName.contains("shag") || eName.contains("kover") || eName.contains("palas")
        val maxRugH = if (isNamedRug) 0.16f else 0.085f
        if (wMinY in (floorY - 0.05f)..(floorY + 0.05f) &&
          rdy in 0.001f..maxRugH &&
          rdx >= 0.55f && rdz >= 0.55f &&
          !(rdx > spanX * 0.72f && rdz > spanZ * 0.72f) &&
          wMaxX >= minX && wMinX <= maxX && wMaxZ >= minZ && wMinZ <= maxZ
        ) {
          rugBoxes.add(
            RugBox(
              entity = ent,
              minX = wMinX.coerceIn(minX, maxX),
              maxX = wMaxX.coerceIn(minX, maxX),
              minZ = wMinZ.coerceIn(minZ, maxZ),
              maxZ = wMaxZ.coerceIn(minZ, maxZ),
              quadY = (wMaxY + 0.005f).coerceIn(groundY + 0.003f, groundY + 0.16f),
            ),
          )
        }
      }
    }

    // 1. Floor + Rugs multi-source soft shadow bake (512x512 + 256x256 portal/fixture grid).
    val texSize = 512
    val portalSize = 256
    val contactGrid = FloatArray(texSize * texSize)
    val ambientGrid = FloatArray(texSize * texSize)
    val ambientMidGrid = FloatArray(texSize * texSize)
    val ambientFarGrid = FloatArray(texSize * texSize)
    val midGrid = FloatArray(texSize * texSize)
    val farGrid = FloatArray(texSize * texSize)
    val portalGrid = FloatArray(portalSize * portalSize)
    val portalFarGrid = FloatArray(portalSize * portalSize)

    fun toGridX(wx: Float): Float = ShadowCacheRasterizer.toGridCoord(wx, minX, spanX, texSize)
    fun toGridZ(wz: Float): Float = ShadowCacheRasterizer.toGridCoord(wz, minZ, spanZ, texSize)
    fun toPortalX(wx: Float): Float = ShadowCacheRasterizer.toGridCoord(wx, minX, spanX, portalSize)
    fun toPortalZ(wz: Float): Float = ShadowCacheRasterizer.toGridCoord(wz, minZ, spanZ, portalSize)

    val roomH = (half[1] * 2.0f).coerceAtLeast(2.4f)
    val rugEntitySet = rugBoxes.mapTo(HashSet(rugBoxes.size)) { it.entity }

    for (snap in snapshots) {
      if (!snap.isShadowCaster || snap.isGlazing) continue
      val eName = snap.nameLower
      if (eName == "floor" || eName.contains("ceiling") || eName.contains("main room")) continue
      if (snap.entity in rugEntitySet) continue

      val overlappingRug = rugBoxes.firstOrNull {
        snap.wMaxX >= it.minX && snap.wMinX <= it.maxX && snap.wMaxZ >= it.minZ && snap.wMinZ <= it.maxZ
      }
      val localGroundY = if (overlappingRug != null && snap.wMinY >= overlappingRug.quadY - 0.03f) {
        overlappingRug.quadY - 0.004f
      } else {
        groundY
      }
      if (snap.wMaxY <= localGroundY + 0.02f) continue
      if (snap.wMinY <= localGroundY + 0.05f && (snap.wMaxY - snap.wMinY) < half[1] * 0.08f) continue
      if (snap.wMinY > localGroundY + half[1] * 1.65f) continue

      val isGiantShell = (snap.wMaxX - snap.wMinX) > spanX * 0.72f && (snap.wMaxZ - snap.wMinZ) > spanZ * 0.72f
      val isLongPerimeterWall = (snap.wMaxY - snap.wMinY) > roomH * 0.78f &&
        max(snap.wMaxX - snap.wMinX, snap.wMaxZ - snap.wMinZ) > 3.5f
      val wallBaseOnly = isGiantShell || isLongPerimeterWall

      val xf = snap.xform
      val slots = snap.slots
      var usedTriangles = false

      if (layout != null && slots != null) {
        for (prim in slots) {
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
            if (maxY <= localGroundY + 0.008f) return@forEachShadowTriangle
            val lowY = min(way, min(wby, wcy))

            if (wallBaseOnly) {
              // Ground vertical walls, columns, and dividers at floor seams with both tight contact
              // and a soft 25-40cm ambient floor gradient (without projecting tall walls across the room).
              if (lowY <= localGroundY + 0.35f) {
                val gx0 = toGridX(wax); val gz0 = toGridZ(waz)
                val gx1 = toGridX(wbx); val gz1 = toGridZ(wbz)
                val gx2 = toGridX(wcx); val gz2 = toGridZ(wcz)
                if (way <= localGroundY + 0.25f && wby <= localGroundY + 0.25f) {
                  ShadowCacheRasterizer.rasterEdgeSegment(contactGrid, texSize, gx0, gz0, gx1, gz1, 0.62f)
                  ShadowCacheRasterizer.rasterEdgeSegment(ambientGrid, texSize, gx0, gz0, gx1, gz1, 0.56f)
                }
                if (wby <= localGroundY + 0.25f && wcy <= localGroundY + 0.25f) {
                  ShadowCacheRasterizer.rasterEdgeSegment(contactGrid, texSize, gx1, gz1, gx2, gz2, 0.62f)
                  ShadowCacheRasterizer.rasterEdgeSegment(ambientGrid, texSize, gx1, gz1, gx2, gz2, 0.56f)
                }
                if (wcy <= localGroundY + 0.25f && way <= localGroundY + 0.25f) {
                  ShadowCacheRasterizer.rasterEdgeSegment(contactGrid, texSize, gx2, gz2, gx0, gz0, 0.62f)
                  ShadowCacheRasterizer.rasterEdgeSegment(ambientGrid, texSize, gx2, gz2, gx0, gz0, 0.56f)
                }
              }
              return@forEachShadowTriangle
            }

            if (lowY <= localGroundY + 0.18f) {
              ShadowCacheRasterizer.rasterTriangle(
                contactGrid, texSize,
                toGridX(wax), toGridZ(waz),
                toGridX(wbx), toGridZ(wbz),
                toGridX(wcx), toGridZ(wcz),
                0.86f,
              )
            }

            val avgX = (wax + wbx + wcx) / 3f
            val avgY = (way + wby + wcy) / 3f
            val avgZ = (waz + wbz + wcz) / 3f
            val h = (avgY - localGroundY).coerceAtLeast(0f)

            // Height-stratified ambient occlusion under furniture: tight footing near floor (<=0.42m),
            // medium softness at seat/table level (0.32..0.95m), and wide soft umbra under tall overhangs (0.80..1.90m).
            if (snap.wMinY <= localGroundY + 1.15f) {
              if (h in 0.03f..0.42f) {
                val nearOp = (1f - h / 0.50f).coerceIn(0.28f, 1.0f) * 0.66f
                ShadowCacheRasterizer.rasterTriangle(
                  ambientGrid, texSize,
                  toGridX(wax), toGridZ(waz),
                  toGridX(wbx), toGridZ(wbz),
                  toGridX(wcx), toGridZ(wcz),
                  nearOp,
                )
              }
              if (h in 0.32f..0.95f) {
                val midAmbOp = (1f - (h - 0.32f) / 0.85f).coerceIn(0.32f, 1.0f) * 0.54f
                ShadowCacheRasterizer.rasterTriangle(
                  ambientMidGrid, texSize,
                  toGridX(wax), toGridZ(waz),
                  toGridX(wbx), toGridZ(wbz),
                  toGridX(wcx), toGridZ(wcz),
                  midAmbOp,
                )
              }
              if (h in 0.80f..1.90f) {
                val farAmbOp = (1f - (h - 0.80f) / 1.35f).coerceIn(0.20f, 0.82f) * 0.36f
                ShadowCacheRasterizer.rasterTriangle(
                  ambientFarGrid, texSize,
                  toGridX(wax), toGridZ(waz),
                  toGridX(wbx), toGridZ(wbz),
                  toGridX(wcx), toGridZ(wcz),
                  farAmbOp,
                )
              }
            }

            // Primary directional mid band (0.06..1.05m).
            if (h in 0.06f..1.05f) {
              val offX = projX * h * 0.85f
              val offZ = projZ * h * 0.85f
              val midOpacity = ((1f - h / 1.25f).coerceIn(0.42f, 1.0f)) * 0.60f
              ShadowCacheRasterizer.rasterTriangle(
                midGrid, texSize,
                toGridX(wax + offX), toGridZ(waz + offZ),
                toGridX(wbx + offX), toGridZ(wbz + offZ),
                toGridX(wcx + offX), toGridZ(wcz + offZ),
                midOpacity,
              )
            }

            // Primary directional broad area-light penumbra (0.65..2.50m).
            if (h in 0.65f..2.50f) {
              val offX = projX * h * 1.02f
              val offZ = projZ * h * 1.02f
              val farOpacity = ((1f - (h - 0.65f) / 2.35f).coerceIn(0.36f, 1.0f)) * 0.44f
              ShadowCacheRasterizer.rasterTriangle(
                farGrid, texSize,
                toGridX(wax + offX), toGridZ(waz + offZ),
                toGridX(wbx + offX), toGridZ(wbz + offZ),
                toGridX(wcx + offX), toGridZ(wcz + offZ),
                farOpacity,
              )
            }

            // Secondary window portal & radial ceiling fixture soft shadows split by throw height:
            // crisp near base (0.05..0.75m), broad penumbra further away (0.55..2.00m).
            if (h in 0.05f..2.00f) {
              val isFarPortalBand = h >= 0.55f
              val hFalloff = (1f - h / 2.25f).coerceIn(0.26f, 1.0f)
              val targetGrid = if (isFarPortalBand) portalFarGrid else portalGrid
              for (src in secondaryDirs) {
                val offX = src.projX * h * 0.90f
                val offZ = src.projZ * h * 0.90f
                ShadowCacheRasterizer.rasterTriangle(
                  targetGrid, portalSize,
                  toPortalX(wax + offX), toPortalZ(waz + offZ),
                  toPortalX(wbx + offX), toPortalZ(wbz + offZ),
                  toPortalX(wcx + offX), toPortalZ(wcz + offZ),
                  hFalloff * src.weight * if (isFarPortalBand) 0.56f else 0.72f,
                  maxBoxPixels = 7000,
                )
              }
              for (fix in radialFixtures) {
                val dy = (fix.originY - avgY).coerceAtLeast(0.45f)
                val offX = (((avgX - fix.originX) / dy) * h).coerceIn(-1.4f * h, 1.4f * h)
                val offZ = (((avgZ - fix.originZ) / dy) * h).coerceIn(-1.4f * h, 1.4f * h)
                ShadowCacheRasterizer.rasterTriangle(
                  targetGrid, portalSize,
                  toPortalX(wax + offX), toPortalZ(waz + offZ),
                  toPortalX(wbx + offX), toPortalZ(wbz + offZ),
                  toPortalX(wcx + offX), toPortalZ(wcz + offZ),
                  hFalloff * fix.weight * if (isFarPortalBand) 0.52f else 0.66f,
                  maxBoxPixels = 7000,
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
        if (snap.wMinY <= localGroundY + 0.18f) {
          for (pz in gz0..gz1) {
            val row = pz * texSize
            for (px in gx0..gx1) if (0.58f > contactGrid[row + px]) contactGrid[row + px] = 0.58f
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
            val row = pz * texSize
            for (px in gx0..gx1) if (0.42f > ambTarget[row + px]) ambTarget[row + px] = 0.42f
          }
        }
        if (snap.wMinY <= localGroundY + 1.05f) {
          val ox0 = toGridX(snap.wMinX + projX * boxH * 0.85f).toInt().coerceIn(0, texSize - 1)
          val ox1 = toGridX(snap.wMaxX + projX * boxH * 0.85f).toInt().coerceIn(0, texSize - 1)
          val oz0 = toGridZ(snap.wMinZ + projZ * boxH * 0.85f).toInt().coerceIn(0, texSize - 1)
          val oz1 = toGridZ(snap.wMaxZ + projZ * boxH * 0.85f).toInt().coerceIn(0, texSize - 1)
          for (pz in oz0..oz1) {
            val row = pz * texSize
            for (px in ox0..ox1) if (0.48f > midGrid[row + px]) midGrid[row + px] = 0.48f
          }
        }
        if (snap.wMaxY >= localGroundY + 0.65f && snap.wMinY <= localGroundY + 2.50f) {
          val ox0 = toGridX(snap.wMinX + projX * boxH * 1.02f).toInt().coerceIn(0, texSize - 1)
          val ox1 = toGridX(snap.wMaxX + projX * boxH * 1.02f).toInt().coerceIn(0, texSize - 1)
          val oz0 = toGridZ(snap.wMinZ + projZ * boxH * 1.02f).toInt().coerceIn(0, texSize - 1)
          val oz1 = toGridZ(snap.wMaxZ + projZ * boxH * 1.02f).toInt().coerceIn(0, texSize - 1)
          for (pz in oz0..oz1) {
            val row = pz * texSize
            for (px in ox0..ox1) if (0.34f > farGrid[row + px]) farGrid[row + px] = 0.34f
          }
        }
      }
    }

    val tmp = FloatArray(texSize * texSize)
    ShadowCacheRasterizer.dilateSquare(contactGrid, tmp, texSize, radius = 1)
    ShadowCacheRasterizer.dilateSquare(midGrid, tmp, texSize, radius = 1)
    ShadowCacheRasterizer.dilateSquare(farGrid, tmp, texSize, radius = 1)
    ShadowCacheRasterizer.blurSquare(contactGrid, tmp, texSize, radius = 1, passes = 2)
    ShadowCacheRasterizer.blurSquare(ambientGrid, tmp, texSize, radius = 2, passes = 2)
    ShadowCacheRasterizer.blurSquare(ambientMidGrid, tmp, texSize, radius = 5, passes = 2)
    ShadowCacheRasterizer.blurSquare(ambientFarGrid, tmp, texSize, radius = 9, passes = 2)
    ShadowCacheRasterizer.blurSquare(midGrid, tmp, texSize, radius = 2, passes = 2)
    ShadowCacheRasterizer.blurSquare(farGrid, tmp, texSize, radius = 6, passes = 2)

    val portalTmp = FloatArray(portalSize * portalSize)
    ShadowCacheRasterizer.blurSquare(portalGrid, portalTmp, portalSize, radius = 2, passes = 2)
    ShadowCacheRasterizer.blurSquare(portalFarGrid, portalTmp, portalSize, radius = 6, passes = 2)

    val sunActiveW = ((sunStrength * 0.72f) + 0.28f).coerceIn(0.28f, 1.05f)
    val lowLight = preset == "evening" || preset == "night" || sunStrength < 0.25f
    val ambWeight = if (lowLight) 0.74f else 0.68f
    val dirMidWeight = 0.80f * sunActiveW
    val dirFarWeight = 0.62f * sunActiveW
    val portalWeight = if (lowLight) 0.74f else 0.64f

    val pixelBytes = ByteBuffer.allocateDirect(texSize * texSize * 4).order(ByteOrder.nativeOrder())
    val edgeMargin = (texSize * 0.08f).coerceAtLeast(1f)
    var nonZeroPx = 0
    for (z in 0 until texSize) {
      val vz = min(z.toFloat(), (texSize - 1 - z).toFloat())
      val fz = (vz / edgeMargin).coerceIn(0f, 1f)
      val vNorm = z.toFloat() / (texSize - 1)
      for (x in 0 until texSize) {
        val vx = min(x.toFloat(), (texSize - 1 - x).toFloat())
        val fx = (vx / edgeMargin).coerceIn(0f, 1f)
        val uNorm = x.toFloat() / (texSize - 1)
        val idx = z * texSize + x
        val pNear = ShadowCacheRasterizer.sampleBilinear(portalGrid, portalSize, uNorm, vNorm)
        val pFar = ShadowCacheRasterizer.sampleBilinear(portalFarGrid, portalSize, uNorm, vNorm)
        val pVal = max(pNear, pFar * 0.88f)
        val ambCombined = max(ambientGrid[idx], max(ambientMidGrid[idx] * 0.90f, ambientFarGrid[idx] * 0.76f))
        val directional = max(midGrid[idx] * dirMidWeight + farGrid[idx] * dirFarWeight, pVal * portalWeight)
        val combined = contactGrid[idx] * 0.92f +
          ambCombined * ambWeight +
          directional * 0.86f +
          pVal * portalWeight * 0.38f
        val aNorm = (combined * fz * fx).coerceIn(0f, 0.76f)
        val alpha = (aNorm * 255f).toInt().coerceIn(0, 194)
        if (alpha > 8) nonZeroPx++
        // Pure-black premultiplied alpha multiplies the underlying floor/rug (`dst * (1 - a)`)
        // without injecting grey HDR lift onto dark wood or stone floors.
        pixelBytes.put(0.toByte())
        pixelBytes.put(0.toByte())
        pixelBytes.put(0.toByte())
        pixelBytes.put(alpha.toByte())
      }
    }
    pixelBytes.flip()
    Log.i("LumenSample", "ShadowCache quad groundY=$groundY span=[${"%.1f".format(spanX)}x${"%.1f".format(spanZ)}m] nonZeroPx=$nonZeroPx")

    val tex = buildRgbaTexture(texSize, texSize, pixelBytes)
    shadowTexture = tex

    val mat = ensureMaterial() ?: return
    if (materialInstance == null) materialInstance = mat.createInstance()
    val sampler = TextureSampler(
      TextureSampler.MinFilter.LINEAR,
      TextureSampler.MagFilter.LINEAR,
      TextureSampler.WrapMode.CLAMP_TO_EDGE,
    ).apply { anisotropy = 1f }
    materialInstance?.setParameter("shadowMap", tex, sampler)

    val quadCount = 1 + rugBoxes.size
    val vbData = ByteBuffer.allocateDirect(quadCount * 4 * 20).order(ByteOrder.nativeOrder())
    putQuadVerts(vbData, minX, maxX, minZ, maxZ, groundY, 0f, 0f, 1f, 1f)
    for (rug in rugBoxes) {
      val u0 = ((rug.minX - minX) / spanX).coerceIn(0f, 1f)
      val u1 = ((rug.maxX - minX) / spanX).coerceIn(0f, 1f)
      val v0 = ((rug.minZ - minZ) / spanZ).coerceIn(0f, 1f)
      val v1 = ((rug.maxZ - minZ) / spanZ).coerceIn(0f, 1f)
      putQuadVerts(vbData, rug.minX, rug.maxX, rug.minZ, rug.maxZ, rug.quadY, u0, v0, u1, v1)
    }
    vbData.flip()

    val vb = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(quadCount * 4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vbData) }
    vertexBuffer = vb

    val ib = buildQuadIndexBuffer(quadCount)
    indexBuffer = ib

    val e = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(bounds.center[0], groundY, bounds.center[2], spanX * 0.5f, 0.08f, spanZ * 0.5f))
      .culling(true)
      .castShadows(false)
      .receiveShadows(false)
      .priority(4)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib, 0, quadCount * 6)
      .material(0, materialInstance!!)
      .build(engine, e)
    scene.addEntity(e)
    entity = e

    // 2. Elevated horizontal furniture receivers (tables, counters, shelves with objects on top).
    if (layout != null) {
      bakeElevatedSurfaces(
        layout = layout,
        snapshots = snapshots,
        rugEntitySet = rugEntitySet,
        floorY = floorY,
        spanX = spanX,
        spanZ = spanZ,
        projX = projX,
        projZ = projZ,
        secondaryProj = secondaryDirs.firstOrNull(),
        sunActiveW = sunActiveW,
        mat = mat,
        sampler = sampler,
      )
    }
  }

  private fun bakeElevatedSurfaces(
    layout: VisualizationGlbMaterials,
    snapshots: List<EntitySnapshot>,
    rugEntitySet: Set<Int>,
    floorY: Float,
    spanX: Float,
    spanZ: Float,
    projX: Float,
    projZ: Float,
    secondaryProj: ShadowCacheRasterizer.DirectionalProjection?,
    sunActiveW: Float,
    mat: Material,
    sampler: TextureSampler,
  ) {
    val candidates = detectElevatedSurfaces(layout, snapshots, rugEntitySet, floorY, spanX, spanZ)
    if (candidates.isEmpty()) return

    val tileSize = 128
    val cols = 4
    val rows = 2
    val atlasW = cols * tileSize
    val atlasH = rows * tileSize
    val padPx = 2
    val innerSize = tileSize - padPx * 2

    val coverage = FloatArray(tileSize * tileSize)
    val sContact = FloatArray(tileSize * tileSize)
    val sAmbient = FloatArray(tileSize * tileSize)
    val sDirNear = FloatArray(tileSize * tileSize)
    val sDirFar = FloatArray(tileSize * tileSize)
    val sTmp = FloatArray(tileSize * tileSize)

    val atlasRgba = ByteArray(atlasW * atlasH * 4)
    val activeSurfaces = mutableListOf<Pair<SurfaceCandidate, Int>>()

    for (cand in candidates) {
      if (activeSurfaces.size >= cols * rows) break
      val sSpanX = (cand.maxX - cand.minX).coerceAtLeast(0.2f)
      val sSpanZ = (cand.maxZ - cand.minZ).coerceAtLeast(0.2f)
      val padW = 0.04f
      val qMinX = cand.minX - padW
      val qMaxX = cand.maxX + padW
      val qMinZ = cand.minZ - padW
      val qMaxZ = cand.maxZ + padW
      val qSpanX = qMaxX - qMinX
      val qSpanZ = qMaxZ - qMinZ
      val sy = cand.surfaceY

      fun toTileX(wx: Float): Float = padPx + ShadowCacheRasterizer.toGridCoord(wx, qMinX, qSpanX, innerSize)
      fun toTileZ(wz: Float): Float = padPx + ShadowCacheRasterizer.toGridCoord(wz, qMinZ, qSpanZ, innerSize)

      coverage.fill(0f)
      sContact.fill(0f)
      sAmbient.fill(0f)
      sDirNear.fill(0f)
      sDirFar.fill(0f)

      // Rasterize tabletop's own top triangles to build an exact alpha coverage mask (supports oval/L-shaped tables).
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
          val crx = uy * vz - uz * vy
          val cry = uz * vx - ux * vz
          val crz = ux * vy - uy * vx
          val len = sqrt(crx * crx + cry * cry + crz * crz)
          if (len > 1e-5f && (cry * owner.detSign) / len > 0.72f) {
            ShadowCacheRasterizer.rasterTriangle(
              coverage, tileSize,
              toTileX(wax), toTileZ(waz),
              toTileX(wbx), toTileZ(wbz),
              toTileX(wcx), toTileZ(wcz),
              1.0f,
              maxBoxPixels = tileSize * tileSize,
            )
          }
        }
      }

      ShadowCacheRasterizer.erodeBinaryMask(coverage, sTmp, tileSize, radius = 1)
      var covPx = 0
      for (v in coverage) if (v > 0.5f) covPx++
      if (covPx < 24) continue

      var propHits = 0
      for (other in snapshots) {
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
            propHits++
            val lowY = min(way, min(wby, wcy))
            val h = (avgY - sy).coerceAtLeast(0f)

            if (lowY <= sy + 0.055f) {
              ShadowCacheRasterizer.rasterTriangle(
                sContact, tileSize,
                toTileX(wax), toTileZ(waz),
                toTileX(wbx), toTileZ(wbz),
                toTileX(wcx), toTileZ(wcz),
                0.76f,
              )
            }
            if (h in 0.008f..0.52f) {
              val ambOp = ((1f - h / 0.62f).coerceIn(0.28f, 1.0f)) * 0.52f
              ShadowCacheRasterizer.rasterTriangle(
                sAmbient, tileSize,
                toTileX(wax), toTileZ(waz),
                toTileX(wbx), toTileZ(wbz),
                toTileX(wcx), toTileZ(wcz),
                ambOp,
              )
              val dirTarget = if (h > 0.14f) sDirFar else sDirNear
              val dirGain = if (h > 0.14f) 0.78f else 0.98f
              val offX = projX * h * 0.90f
              val offZ = projZ * h * 0.90f
              ShadowCacheRasterizer.rasterTriangle(
                dirTarget, tileSize,
                toTileX(wax + offX), toTileZ(waz + offZ),
                toTileX(wbx + offX), toTileZ(wbz + offZ),
                toTileX(wcx + offX), toTileZ(wcz + offZ),
                ambOp * dirGain * sunActiveW,
              )
              if (secondaryProj != null) {
                val offX2 = secondaryProj.projX * h * 0.85f
                val offZ2 = secondaryProj.projZ * h * 0.85f
                ShadowCacheRasterizer.rasterTriangle(
                  dirTarget, tileSize,
                  toTileX(wax + offX2), toTileZ(waz + offZ2),
                  toTileX(wbx + offX2), toTileZ(wbz + offZ2),
                  toTileX(wcx + offX2), toTileZ(wcz + offZ2),
                  ambOp * secondaryProj.weight * if (h > 0.14f) 0.60f else 0.76f,
                )
              }
            }
          }
        }
      }
      if (propHits < 4) continue

      ShadowCacheRasterizer.dilateSquare(sContact, sTmp, tileSize, radius = 1)
      ShadowCacheRasterizer.blurSquare(sContact, sTmp, tileSize, radius = 1, passes = 2)
      ShadowCacheRasterizer.blurSquare(sAmbient, sTmp, tileSize, radius = 3, passes = 2)
      ShadowCacheRasterizer.blurSquare(sDirNear, sTmp, tileSize, radius = 1, passes = 2)
      ShadowCacheRasterizer.blurSquare(sDirFar, sTmp, tileSize, radius = 4, passes = 2)

      val tileIdx = activeSurfaces.size
      val col = tileIdx % cols
      val row = tileIdx / cols
      val ox = col * tileSize
      val oy = row * tileSize
      for (tz in 0 until tileSize) {
        val dstRow = (oy + tz) * atlasW
        val srcRow = tz * tileSize
        for (tx in 0 until tileSize) {
          val i = srcRow + tx
          val cov = coverage[i]
          if (cov <= 0f) continue
          val sDir = max(sDirNear[i], sDirFar[i] * 0.85f)
          val combined = (sContact[i] * 0.90f + sAmbient[i] * 0.58f + sDir * 0.82f) * cov
          val aNorm = combined.coerceIn(0f, 0.68f)
          val alpha = (aNorm * 255f).toInt().coerceIn(0, 174)
          val out = (dstRow + ox + tx) * 4
          atlasRgba[out] = 0
          atlasRgba[out + 1] = 0
          atlasRgba[out + 2] = 0
          atlasRgba[out + 3] = alpha.toByte()
        }
      }
      activeSurfaces.add(cand to tileIdx)
    }

    if (activeSurfaces.isEmpty()) return

    val atlasBytes = ByteBuffer.allocateDirect(atlasRgba.size).order(ByteOrder.nativeOrder())
    atlasBytes.put(atlasRgba)
    atlasBytes.flip()
    val atlasTex = buildRgbaTexture(atlasW, atlasH, atlasBytes)
    surfaceAtlasTexture = atlasTex

    if (surfaceMaterialInstance == null) surfaceMaterialInstance = mat.createInstance()
    surfaceMaterialInstance?.setParameter("shadowMap", atlasTex, sampler)

    val qCount = activeSurfaces.size
    val vbData = ByteBuffer.allocateDirect(qCount * 4 * 20).order(ByteOrder.nativeOrder())
    var bMinX = Float.POSITIVE_INFINITY; var bMinY = Float.POSITIVE_INFINITY; var bMinZ = Float.POSITIVE_INFINITY
    var bMaxX = Float.NEGATIVE_INFINITY; var bMaxY = Float.NEGATIVE_INFINITY; var bMaxZ = Float.NEGATIVE_INFINITY
    for ((cand, tileIdx) in activeSurfaces) {
      val col = tileIdx % cols
      val row = tileIdx / cols
      val u0 = (col * tileSize + padPx).toFloat() / atlasW.toFloat()
      val u1 = (col * tileSize + tileSize - padPx).toFloat() / atlasW.toFloat()
      val v0 = (row * tileSize + padPx).toFloat() / atlasH.toFloat()
      val v1 = (row * tileSize + tileSize - padPx).toFloat() / atlasH.toFloat()
      val padW = 0.04f
      val qx0 = cand.minX - padW; val qx1 = cand.maxX + padW
      val qz0 = cand.minZ - padW; val qz1 = cand.maxZ + padW
      val qy = cand.surfaceY + 0.003f
      putQuadVerts(vbData, qx0, qx1, qz0, qz1, qy, u0, v0, u1, v1)
      if (qx0 < bMinX) bMinX = qx0; if (qy < bMinY) bMinY = qy; if (qz0 < bMinZ) bMinZ = qz0
      if (qx1 > bMaxX) bMaxX = qx1; if (qy > bMaxY) bMaxY = qy; if (qz1 > bMaxZ) bMaxZ = qz1
    }
    vbData.flip()

    val vb = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(qCount * 4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vbData) }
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
      .culling(true)
      .castShadows(false)
      .receiveShadows(false)
      .priority(4)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib, 0, qCount * 6)
      .material(0, surfaceMaterialInstance!!)
      .build(engine, e)
    scene.addEntity(e)
    surfaceEntity = e
    Log.i("LumenSample", "ShadowCache baked $qCount elevated tabletop/counter receiver(s)")
  }

  private fun detectElevatedSurfaces(
    layout: VisualizationGlbMaterials,
    snapshots: List<EntitySnapshot>,
    rugEntitySet: Set<Int>,
    floorY: Float,
    spanX: Float,
    spanZ: Float,
  ): List<SurfaceCandidate> {
    val minYAllowed = floorY + 0.34f
    val maxYAllowed = floorY + 1.38f
    val binSize = 0.03f
    val binCount = ((maxYAllowed - minYAllowed) / binSize).toInt() + 1

    data class BinStats(
      var area: Float = 0f,
      var yWeighted: Float = 0f,
      var minX: Float = Float.POSITIVE_INFINITY,
      var maxX: Float = Float.NEGATIVE_INFINITY,
      var minZ: Float = Float.POSITIVE_INFINITY,
      var maxZ: Float = Float.NEGATIVE_INFINITY,
    )

    val found = mutableListOf<SurfaceCandidate>()
    for (snap in snapshots) {
      if (snap.isGlazing || snap.slots == null || snap.entity in rugEntitySet) continue
      val n = snap.nameLower
      if (n == "floor" || n.contains("ceiling") || n.contains("main room") ||
        n.contains("chair") || n.contains("stool") || n.contains("sofa") ||
        n.contains("couch") || n.contains("cushion") || n.contains("pillow") ||
        n.contains("curtain") || n.contains("plant")
      ) continue
      val dx = snap.wMaxX - snap.wMinX
      val dz = snap.wMaxZ - snap.wMinZ
      if (dx < 0.45f || dz < 0.45f) continue
      if (dx > spanX * 0.65f && dz > spanZ * 0.65f) continue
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
          val crx = uy * vz - uz * vy
          val cry = uz * vx - ux * vz
          val crz = ux * vy - uy * vx
          val len = sqrt(crx * crx + cry * cry + crz * crz)
          if (len <= 1e-5f || (cry * snap.detSign) / len <= 0.78f) return@forEachShadowTriangle
          val area = len * 0.5f
          val bIdx = ((avgY - minYAllowed) / binSize).toInt().coerceIn(0, binCount - 1)
          val b = bins[bIdx]
          b.area += area
          b.yWeighted += avgY * area
          val tMinX = min(wax, min(wbx, wcx)); val tMaxX = max(wax, max(wbx, wcx))
          val tMinZ = min(waz, min(wbz, wcz)); val tMaxZ = max(waz, max(wbz, wcz))
          if (tMinX < b.minX) b.minX = tMinX; if (tMaxX > b.maxX) b.maxX = tMaxX
          if (tMinZ < b.minZ) b.minZ = tMinZ; if (tMaxZ > b.maxZ) b.maxZ = tMaxZ
        }
      }

      var bestIdx = -1
      var bestArea = 0.22f
      for (i in bins.indices) {
        val b = bins[i]
        if (b.area >= bestArea && (b.maxX - b.minX) >= 0.44f && (b.maxZ - b.minZ) >= 0.44f) {
          bestArea = b.area
          bestIdx = i
        }
      }
      if (bestIdx >= 0) {
        val b = bins[bestIdx]
        val yMean = b.yWeighted / b.area
        found.add(
          SurfaceCandidate(
            owner = snap,
            surfaceY = yMean,
            minX = b.minX,
            maxX = b.maxX,
            minZ = b.minZ,
            maxZ = b.maxZ,
            area = b.area,
          ),
        )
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

  private fun buildRgbaTexture(width: Int, height: Int, pixelBytes: ByteBuffer): Texture {
    val tex = Texture.Builder()
      .width(width)
      .height(height)
      .levels(1)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .format(Texture.InternalFormat.RGBA8)
      .build(engine)
    tex.setImage(
      engine,
      0,
      Texture.PixelBufferDescriptor(pixelBytes, Texture.Format.RGBA, Texture.Type.UBYTE),
    )
    return tex
  }

  private fun putQuadVerts(
    vbData: ByteBuffer,
    x0: Float,
    x1: Float,
    z0: Float,
    z1: Float,
    y: Float,
    u0: Float,
    v0: Float,
    u1: Float,
    v1: Float,
  ) {
    fun putVert(x: Float, vy: Float, z: Float, u: Float, v: Float) {
      vbData.putFloat(x); vbData.putFloat(vy); vbData.putFloat(z)
      vbData.putFloat(u); vbData.putFloat(v)
    }
    putVert(x0, y, z0, u0, v0)
    putVert(x1, y, z0, u1, v0)
    putVert(x1, y, z1, u1, v1)
    putVert(x0, y, z1, u0, v1)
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

  private fun destroyEntitiesOnly() {
    if (entity != 0) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      entity = 0
    }
    vertexBuffer?.let { engine.destroyVertexBuffer(it) }
    vertexBuffer = null
    indexBuffer?.let { engine.destroyIndexBuffer(it) }
    indexBuffer = null
    shadowTexture?.let { engine.destroyTexture(it) }
    shadowTexture = null

    if (surfaceEntity != 0) {
      scene.removeEntity(surfaceEntity)
      engine.destroyEntity(surfaceEntity)
      EntityManager.get().destroy(surfaceEntity)
      surfaceEntity = 0
    }
    surfaceVertexBuffer?.let { engine.destroyVertexBuffer(it) }
    surfaceVertexBuffer = null
    surfaceIndexBuffer?.let { engine.destroyIndexBuffer(it) }
    surfaceIndexBuffer = null
    surfaceAtlasTexture?.let { engine.destroyTexture(it) }
    surfaceAtlasTexture = null
  }

  fun destroy() {
    destroyEntitiesOnly()
    materialInstance?.let { engine.destroyMaterialInstance(it) }
    materialInstance = null
    surfaceMaterialInstance?.let { engine.destroyMaterialInstance(it) }
    surfaceMaterialInstance = null
    material?.let { engine.destroyMaterial(it) }
    material = null
    lastBakedKey = ""
  }
}
