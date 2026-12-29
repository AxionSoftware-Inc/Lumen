package com.example.viewer_flutter.renderer.shadows

import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.lighting.InteriorWindowPortalDetector
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.Material
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Estimates whether the camera in an exterior architectural scene has moved inside
 * an enclosed room (roof/ceiling slab overhead + surrounding walls), extracts local
 * room bounds and nearby window/open-bay portals, and drives unified lighting adaptation.
 */
internal class InteriorEnclosureEstimator {
  data class RoomBox(
    val centerX: Float,
    val centerY: Float,
    val centerZ: Float,
    val halfX: Float,
    val halfY: Float,
    val halfZ: Float,
    val floorY: Float,
    val ceilingY: Float,
    val wallHits: Int,
  ) {
    val footprintArea: Float
      get() = (halfX * 2f * halfZ * 2f).coerceAtLeast(6f)
  }

  data class EnclosureSnapshot(
    val enclosure: Float,
    val roomBox: RoomBox?,
  )

  private var cachedAssetRef: TexturedGltfAsset? = null
  private var solidAabbs: FloatArray = FloatArray(0) // [minX, minY, minZ, maxX, maxY, maxZ] * N
  private var aabbCount: Int = 0
  private var glassAabbs: FloatArray = FloatArray(0) // [minX, minY, minZ, maxX, maxY, maxZ] * G
  private var glassCount: Int = 0
  private var lastCamX = Float.NaN
  private var lastCamY = Float.NaN
  private var lastCamZ = Float.NaN
  private var lastSnapshot = EnclosureSnapshot(0f, null)

  fun reset() {
    cachedAssetRef = null
    solidAabbs = FloatArray(0)
    aabbCount = 0
    glassAabbs = FloatArray(0)
    glassCount = 0
    lastCamX = Float.NaN
    lastSnapshot = EnclosureSnapshot(0f, null)
  }

  fun evaluate(
    engine: Engine,
    asset: TexturedGltfAsset,
    camX: Float,
    camY: Float,
    camZ: Float,
  ): Float = evaluateWithRoom(engine, asset, camX, camY, camZ).enclosure

  fun evaluateWithRoom(
    engine: Engine,
    asset: TexturedGltfAsset,
    camX: Float,
    camY: Float,
    camZ: Float,
  ): EnclosureSnapshot {
    if (cachedAssetRef !== asset) {
      buildCache(engine, asset)
      cachedAssetRef = asset
      lastCamX = Float.NaN
    }
    if (aabbCount == 0) return EnclosureSnapshot(0f, null)

    if (lastCamX.isFinite()) {
      val dx = camX - lastCamX
      val dy = camY - lastCamY
      val dz = camZ - lastCamZ
      if (dx * dx + dy * dy + dz * dz < 0.09f) return lastSnapshot
    }
    lastCamX = camX; lastCamY = camY; lastCamZ = camZ

    var hasOverhead = false
    var bestCeilY = Float.POSITIVE_INFINITY
    var bestFloorY = Float.NEGATIVE_INFINITY
    var hitPosX = false; var nearPosX = Float.POSITIVE_INFINITY
    var hitNegX = false; var nearNegX = Float.NEGATIVE_INFINITY
    var hitPosZ = false; var nearPosZ = Float.POSITIVE_INFINITY
    var hitNegZ = false; var nearNegZ = Float.NEGATIVE_INFINITY

    val wallCheckMinY = camY - 0.6f
    val wallCheckMaxY = camY + 1.1f
    val roofMaxY = camY + 7.5f
    val maxWallDist = 11.0f

    for (i in 0 until aabbCount) {
      val base = i * 6
      val mnX = solidAabbs[base]
      val mnY = solidAabbs[base + 1]
      val mnZ = solidAabbs[base + 2]
      val mxX = solidAabbs[base + 3]
      val mxY = solidAabbs[base + 4]
      val mxZ = solidAabbs[base + 5]

      val insideHorizSlab =
        camX >= mnX + 0.08f && camX <= mxX - 0.08f &&
          camZ >= mnZ + 0.08f && camZ <= mxZ - 0.08f &&
          (mxX - mnX) >= 1.2f && (mxZ - mnZ) >= 1.2f

      // Roof/floor slab overhead
      if (insideHorizSlab && mnY >= camY + 0.12f && mnY <= roofMaxY) {
        hasOverhead = true
        if (mnY < bestCeilY) bestCeilY = mnY
      }
      // Floor slab below
      if (insideHorizSlab && mxY <= camY - 0.10f && mxY >= camY - 4.5f && mxY > bestFloorY) {
        bestFloorY = mxY
      }

      // Vertical wall/partition checks at camera band
      if (mxY >= wallCheckMinY && mnY <= wallCheckMaxY && (mxY - mnY) >= 1.1f) {
        if (camZ >= mnZ - 0.25f && camZ <= mxZ + 0.25f) {
          if (mnX >= camX + 0.05f && mnX <= camX + maxWallDist) {
            hitPosX = true
            if (mnX < nearPosX) nearPosX = mnX
          }
          if (mxX <= camX - 0.05f && mxX >= camX - maxWallDist) {
            hitNegX = true
            if (mxX > nearNegX) nearNegX = mxX
          }
        }
        if (camX >= mnX - 0.25f && camX <= mxX + 0.25f) {
          if (mnZ >= camZ + 0.05f && mnZ <= camZ + maxWallDist) {
            hitPosZ = true
            if (mnZ < nearPosZ) nearPosZ = mnZ
          }
          if (mxZ <= camZ - 0.05f && mxZ >= camZ - maxWallDist) {
            hitNegZ = true
            if (mxZ > nearNegZ) nearNegZ = mxZ
          }
        }
      }
    }

    val wallHits = (if (hitPosX) 1 else 0) + (if (hitNegX) 1 else 0) +
      (if (hitPosZ) 1 else 0) + (if (hitNegZ) 1 else 0)
    val enclosure = if (!hasOverhead || wallHits < 2) {
      0f
    } else {
      ((wallHits - 1) / 3f).coerceIn(0.35f, 1.0f)
    }

    val roomBox = if (enclosure > 0f) {
      val floorY = if (bestFloorY.isFinite()) bestFloorY else camY - 1.65f
      val ceilY = (if (bestCeilY.isFinite()) bestCeilY else camY + 1.85f).coerceAtLeast(floorY + 2.2f)
      val xMin = if (hitNegX) nearNegX else if (hitPosX) camX - min(nearPosX - camX, 5.0f).coerceAtLeast(2.2f) else camX - 3.5f
      val xMax = if (hitPosX) nearPosX else if (hitNegX) camX + min(camX - nearNegX, 5.0f).coerceAtLeast(2.2f) else camX + 3.5f
      val zMin = if (hitNegZ) nearNegZ else if (hitPosZ) camZ - min(nearPosZ - camZ, 5.0f).coerceAtLeast(2.2f) else camZ - 3.5f
      val zMax = if (hitPosZ) nearPosZ else if (hitNegZ) camZ + min(camZ - nearNegZ, 5.0f).coerceAtLeast(2.2f) else camZ + 3.5f
      val hx = ((xMax - xMin) * 0.5f).coerceIn(1.6f, 7.5f)
      val hz = ((zMax - zMin) * 0.5f).coerceIn(1.6f, 7.5f)
      val hy = ((ceilY - floorY) * 0.5f).coerceIn(1.1f, 3.6f)
      RoomBox(
        centerX = (xMin + xMax) * 0.5f,
        centerY = (floorY + ceilY) * 0.5f,
        centerZ = (zMin + zMax) * 0.5f,
        halfX = hx,
        halfY = hy,
        halfZ = hz,
        floorY = floorY,
        ceilingY = ceilY,
        wallHits = wallHits,
      )
    } else {
      null
    }

    val snapshot = EnclosureSnapshot(enclosure, roomBox)
    lastSnapshot = snapshot
    return snapshot
  }

  /**
   * Resolves cached glazing openings and open-wall bays around [room] in sub-millisecond time
   * so any exterior building room receives local diffuse sky portals without per-frame allocations.
   */
  fun resolveLocalPortals(room: RoomBox, fallbackYaw: Double = 0.0): List<WindowPortal> {
    val obsRadiusSq = 22.0f * 22.0f
    val nearbyObstacles = ArrayList<FloatArray>(16)
    for (i in 0 until aabbCount) {
      val b = i * 6
      val cx = (solidAabbs[b] + solidAabbs[b + 3]) * 0.5f
      val cz = (solidAabbs[b + 2] + solidAabbs[b + 5]) * 0.5f
      val dx = cx - room.centerX
      val dz = cz - room.centerZ
      if (dx * dx + dz * dz <= obsRadiusSq) {
        nearbyObstacles.add(
          floatArrayOf(
            solidAabbs[b], solidAabbs[b + 1], solidAabbs[b + 2],
            solidAabbs[b + 3], solidAabbs[b + 4], solidAabbs[b + 5],
          ),
        )
      }
    }

    val portals = mutableListOf<WindowPortal>()
    val minR = min(room.halfX, room.halfZ) * 0.35f
    val maxR = max(room.halfX, room.halfZ) * 1.45f + 1.2f
    for (i in 0 until glassCount) {
      val b = i * 6
      val mnX = glassAabbs[b]; val mnY = glassAabbs[b + 1]; val mnZ = glassAabbs[b + 2]
      val mxX = glassAabbs[b + 3]; val mxY = glassAabbs[b + 4]; val mxZ = glassAabbs[b + 5]
      if (mnY >= room.ceilingY - 0.15f || mxY <= room.floorY + 0.35f) continue
      val cx = (mnX + mxX) * 0.5f
      val cy = ((max(mnY, room.floorY) + min(mxY, room.ceilingY)) * 0.5f)
      val cz = (mnZ + mxZ) * 0.5f
      val dx = cx - room.centerX
      val dz = cz - room.centerZ
      val dist = hypot(dx.toDouble(), dz.toDouble()).toFloat()
      if (dist !in minR..maxR) continue
      val spanX = mxX - mnX
      val spanZ = mxZ - mnZ
      val width = max(spanX, spanZ).coerceAtLeast(0.4f)
      val height = (min(mxY, room.ceilingY) - max(mnY, room.floorY)).coerceIn(0.6f, 4.2f)
      if (width * height < 0.65f) continue
      val nx = if (spanX < spanZ) (if (dx >= 0f) -1f else 1f) else 0f
      val nz = if (spanX >= spanZ) (if (dz >= 0f) -1f else 1f) else 0f
      val tx = -nz
      val tz = nx
      val raw = WindowPortal(
        center = floatArrayOf(cx, cy, cz),
        inwardNormal = floatArrayOf(nx, 0f, nz),
        tangentRight = floatArrayOf(tx, 0f, tz),
        width = width,
        height = height,
        area = width * height,
      )
      val vis = InteriorWindowPortalDetector.computeSkyVisibility(raw, nearbyObstacles)
      portals.add(raw.copy(skyVisibility = vis))
      if (portals.size >= 4) break
    }
    if (portals.isNotEmpty()) {
      return portals.sortedByDescending { it.area * (0.35f + 0.65f * it.skyVisibility) }
    }

    // Fallback: place an indirect daylight portal along the room perimeter so rooms whose windows
    // were merged or omitted still receive soft upper-wall/floor sky bounce when camera enters.
    val nx = -cos(fallbackYaw).toFloat()
    val nz = -sin(fallbackYaw).toFloat()
    val tx = -nz
    val tz = nx
    val w = (max(room.halfX, room.halfZ) * 1.15f).coerceIn(1.6f, 4.5f)
    val h = (room.halfY * 1.35f).coerceIn(1.6f, 3.0f)
    val fallback = WindowPortal(
      center = floatArrayOf(
        room.centerX - nx * room.halfX * 0.85f,
        room.centerY + room.halfY * 0.15f,
        room.centerZ - nz * room.halfZ * 0.85f,
      ),
      inwardNormal = floatArrayOf(nx, 0f, nz),
      tangentRight = floatArrayOf(tx, 0f, tz),
      width = w,
      height = h,
      area = w * h,
      skyVisibility = if (room.wallHits < 4) 0.62f else 0.28f,
    )
    return listOf(fallback)
  }

  private fun buildCache(engine: Engine, asset: TexturedGltfAsset) {
    val entities = asset.filamentAsset.renderableEntities
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xf = FloatArray(16)
    val tmpSolid = FloatArray(entities.size * 6)
    val tmpGlass = FloatArray(entities.size * 6)
    var sCount = 0
    var gCount = 0

    for (entity in entities) {
      val inst = rm.getInstance(entity)
      if (inst == 0 || rm.getPrimitiveCount(inst) == 0) continue
      val eName = asset.nameOf(entity).lowercase()
      if (eName.contains("water") || eName.contains("sky")) continue

      var anyOpaque = false
      var anyGlass = false
      val isExcludedGlass = eName.contains("rail") || eName.contains("balustr") ||
        eName.contains("stair") || eName.contains("lamp") || eName.contains("mirror")
      val nameSuggestsGlass = !isExcludedGlass &&
        (eName.contains("glass") || eName.contains("glaz") || eName.contains("oyna") ||
          eName.contains("window") || eName.contains("vitraj") || eName.contains("curtain"))

      for (p in 0 until rm.getPrimitiveCount(inst)) {
        val mat = rm.getMaterialInstanceAt(inst, p)
        if (mat.material.blendingMode == Material.BlendingMode.OPAQUE && !nameSuggestsGlass) {
          anyOpaque = true
        } else if (!isExcludedGlass) {
          anyGlass = true
        }
      }
      if (!anyOpaque && !anyGlass) continue

      rm.getAxisAlignedBoundingBox(inst, localBox)
      val c = localBox.center
      val h = localBox.halfExtent
      val ti = tm.getInstance(entity)
      var mnX = Float.POSITIVE_INFINITY; var mnY = Float.POSITIVE_INFINITY; var mnZ = Float.POSITIVE_INFINITY
      var mxX = Float.NEGATIVE_INFINITY; var mxY = Float.NEGATIVE_INFINITY; var mxZ = Float.NEGATIVE_INFINITY
      if (ti != 0) {
        tm.getWorldTransform(ti, xf)
        for (sx in -1..1 step 2) {
          for (sy in -1..1 step 2) {
            for (sz in -1..1 step 2) {
              val px = c[0] + h[0] * sx; val py = c[1] + h[1] * sy; val pz = c[2] + h[2] * sz
              val wx = xf[0] * px + xf[4] * py + xf[8] * pz + xf[12]
              val wy = xf[1] * px + xf[5] * py + xf[9] * pz + xf[13]
              val wz = xf[2] * px + xf[6] * py + xf[10] * pz + xf[14]
              mnX = min(mnX, wx); mnY = min(mnY, wy); mnZ = min(mnZ, wz)
              mxX = max(mxX, wx); mxY = max(mxY, wy); mxZ = max(mxZ, wz)
            }
          }
        }
      } else {
        mnX = c[0] - h[0]; mnY = c[1] - h[1]; mnZ = c[2] - h[2]
        mxX = c[0] + h[0]; mxY = c[1] + h[1]; mxZ = c[2] + h[2]
      }
      val sxSpan = mxX - mnX; val sySpan = mxY - mnY; val szSpan = mxZ - mnZ
      if (anyGlass && sySpan >= 0.45f && max(sxSpan, szSpan) >= 0.35f) {
        val off = gCount * 6
        tmpGlass[off] = mnX; tmpGlass[off + 1] = mnY; tmpGlass[off + 2] = mnZ
        tmpGlass[off + 3] = mxX; tmpGlass[off + 4] = mxY; tmpGlass[off + 5] = mxZ
        gCount++
      }
      if (anyOpaque && max(sxSpan, max(sySpan, szSpan)) >= 0.85f) {
        val off = sCount * 6
        tmpSolid[off] = mnX; tmpSolid[off + 1] = mnY; tmpSolid[off + 2] = mnZ
        tmpSolid[off + 3] = mxX; tmpSolid[off + 4] = mxY; tmpSolid[off + 5] = mxZ
        sCount++
      }
    }
    solidAabbs = tmpSolid.copyOf(sCount * 6)
    aabbCount = sCount
    glassAabbs = tmpGlass.copyOf(gCount * 6)
    glassCount = gCount
  }
}
