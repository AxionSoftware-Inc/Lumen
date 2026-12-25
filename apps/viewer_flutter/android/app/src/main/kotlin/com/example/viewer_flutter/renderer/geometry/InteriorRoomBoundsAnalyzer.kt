package com.example.viewer_flutter.renderer.geometry

import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max

/**
 * Analyzes interior GLB geometry to compute outlier-resistant room bounds
 * (10th-90th percentile of renderable world centers) and the primary window wall
 * orientation so cameras, portals, and lights anchor cleanly inside the room.
 */
internal object InteriorRoomBoundsAnalyzer {
  data class RoomBoundsResult(
    val bounds: Box,
    val floorY: Float,
    val ceilingY: Float,
    val envelopeBounds: Box = bounds,
  )

  fun computeRoomBounds(engine: Engine, asset: TexturedGltfAsset, fallback: Box): RoomBoundsResult {
    val entities = asset.renderableEntities
    if (entities.size < 8) {
      return RoomBoundsResult(
        bounds = fallback,
        floorY = fallback.center[1] - fallback.halfExtent[1],
        ceilingY = fallback.center[1] + fallback.halfExtent[1],
      )
    }
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xform = FloatArray(16)
    val xs = ArrayList<Float>(entities.size)
    val ys = ArrayList<Float>(entities.size)
    val zs = ArrayList<Float>(entities.size)
    val wCentersX = ArrayList<Float>(entities.size)
    val wCentersZ = ArrayList<Float>(entities.size)
    val wMinXs = ArrayList<Float>(entities.size)
    val wMaxXs = ArrayList<Float>(entities.size)
    val wMinYs = ArrayList<Float>(entities.size)
    val wMaxYs = ArrayList<Float>(entities.size)
    val wMinZs = ArrayList<Float>(entities.size)
    val wMaxZs = ArrayList<Float>(entities.size)
    var roomAnchorX: Float? = null
    var roomAnchorZ: Float? = null
    var roomAnchorArea = 4.0f
    for (entity in entities) {
      val rInst = rm.getInstance(entity)
      if (rInst == 0) continue
      rm.getAxisAlignedBoundingBox(rInst, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val tInst = tm.getInstance(entity)
      val wx: Float
      val wyCenter: Float
      val wz: Float
      var wMinX = Float.POSITIVE_INFINITY
      var wMaxX = Float.NEGATIVE_INFINITY
      var wMinY = Float.POSITIVE_INFINITY
      var wMaxY = Float.NEGATIVE_INFINITY
      var wMinZ = Float.POSITIVE_INFINITY
      var wMaxZ = Float.NEGATIVE_INFINITY
      if (tInst != 0) {
        tm.getWorldTransform(tInst, xform)
        wx = xform[0] * lc[0] + xform[4] * lc[1] + xform[8] * lc[2] + xform[12]
        wyCenter = xform[1] * lc[0] + xform[5] * lc[1] + xform[9] * lc[2] + xform[13]
        wz = xform[2] * lc[0] + xform[6] * lc[1] + xform[10] * lc[2] + xform[14]
        for (sx in -1..1 step 2) {
          for (sy in -1..1 step 2) {
            for (sz in -1..1 step 2) {
              val px = lc[0] + lh[0] * sx
              val py = lc[1] + lh[1] * sy
              val pz = lc[2] + lh[2] * sz
              val vx = xform[0] * px + xform[4] * py + xform[8] * pz + xform[12]
              val vy = xform[1] * px + xform[5] * py + xform[9] * pz + xform[13]
              val vz = xform[2] * px + xform[6] * py + xform[10] * pz + xform[14]
              if (vx < wMinX) wMinX = vx
              if (vx > wMaxX) wMaxX = vx
              if (vy < wMinY) wMinY = vy
              if (vy > wMaxY) wMaxY = vy
              if (vz < wMinZ) wMinZ = vz
              if (vz > wMaxZ) wMaxZ = vz
            }
          }
        }
      } else {
        wx = lc[0]; wyCenter = lc[1]; wz = lc[2]
        wMinX = lc[0] - lh[0]
        wMaxX = lc[0] + lh[0]
        wMinY = lc[1] - lh[1]
        wMaxY = lc[1] + lh[1]
        wMinZ = lc[2] - lh[2]
        wMaxZ = lc[2] + lh[2]
      }
      val eName = asset.nameOf(entity).lowercase()
      if (eName == "floor" || eName.contains("main room")) {
        val area = lh[0] * lh[2] * 4f
        if (area >= roomAnchorArea) {
          roomAnchorArea = area
          roomAnchorX = wx
          roomAnchorZ = wz
        }
      }
      xs.add(wx); ys.add(wyCenter); zs.add(wz)
      wCentersX.add(wx); wCentersZ.add(wz)
      wMinXs.add(wMinX); wMaxXs.add(wMaxX)
      wMinYs.add(wMinY); wMaxYs.add(wMaxY)
      wMinZs.add(wMinZ); wMaxZs.add(wMaxZ)
    }
    if (xs.size < 8) {
      return RoomBoundsResult(
        bounds = fallback,
        floorY = fallback.center[1] - fallback.halfExtent[1],
        ceilingY = fallback.center[1] + fallback.halfExtent[1],
      )
    }
    xs.sort(); ys.sort(); zs.sort()
    fun pct(list: List<Float>, p: Float): Float {
      val idx = (list.size * p).toInt().coerceIn(0, list.lastIndex)
      return list[idx]
    }
    val x10 = pct(xs, 0.10f); val x90 = pct(xs, 0.90f)
    val y10 = pct(ys, 0.10f); val y90 = pct(ys, 0.90f)
    val z10 = pct(zs, 0.10f); val z90 = pct(zs, 0.90f)
    val padX = ((x90 - x10) * 0.28f).coerceAtLeast(1.0f)
    val padZ = ((z90 - z10) * 0.28f).coerceAtLeast(1.0f)
    val roomMinYs = ArrayList<Float>(wMinYs.size)
    val roomMaxYs = ArrayList<Float>(wMaxYs.size)
    for (i in wCentersX.indices) {
      if (wCentersX[i] in (x10 - padX)..(x90 + padX) &&
        wCentersZ[i] in (z10 - padZ)..(z90 + padZ)
      ) {
        roomMinYs.add(wMinYs[i])
        roomMaxYs.add(wMaxYs[i])
      }
    }
    if (roomMinYs.isEmpty()) {
      roomMinYs.addAll(wMinYs)
      roomMaxYs.addAll(wMaxYs)
    }
    roomMinYs.sort(); roomMaxYs.sort()
    val rawFloor = pct(roomMinYs, 0.05f)
    val ceilingY = pct(roomMaxYs, 0.95f).coerceAtLeast(rawFloor + 2.2f)
    // Restrict floor histogram to within 28cm of rawFloor so kitchen countertops (+0.78m)
    // can never outvote the true occupied floor surface (e.g. 1.196m vs slab underside 1.156m).
    val maxFloorBand = rawFloor + 0.28f
    val binSize = 0.04f
    val bins = HashMap<Int, MutableList<Float>>()
    for (v in roomMinYs) {
      if (v in (rawFloor - 0.02f)..maxFloorBand) {
        val bin = ((v - rawFloor) / binSize).toInt()
        bins.getOrPut(bin) { mutableListOf() }.add(v)
      }
    }
    var bestBin = Int.MIN_VALUE
    var bestCount = 0
    for ((b, list) in bins) {
      if (list.size > bestCount) {
        bestCount = list.size
        bestBin = b
      }
    }
    val fallbackFloorY = if (bestCount >= 4) {
      // Break ties toward the lower bucket if within 80% of max count so tabletops never beat floor bases.
      val chosenBin = bins.entries
        .filter { it.value.size >= (bestCount * 0.8f).toInt() }
        .minByOrNull { it.key }?.key ?: bestBin
      val values = bins[chosenBin]!!.sorted()
      values[((values.size - 1) * 0.88f).toInt().coerceIn(0, values.lastIndex)]
    } else {
      rawFloor + 0.03f
    }

    // Detect the largest qualifying horizontal interior floor slab so floorY lands on the exact
    // top surface (never buried beneath a thick floor slab) and envelopeBounds spans the full room.
    var bestSlabIdx = -1
    var bestSlabArea = 0f
    for (i in wMinXs.indices) {
      val sMinX = wMinXs[i]; val sMaxX = wMaxXs[i]
      val sMinY = wMinYs[i]; val sMaxY = wMaxYs[i]
      val sMinZ = wMinZs[i]; val sMaxZ = wMaxZs[i]
      val spanX = sMaxX - sMinX
      val spanZ = sMaxZ - sMinZ
      val spanY = sMaxY - sMinY
      if (spanX < 2.0f || spanZ < 2.0f || spanY > 0.70f) continue
      val area = spanX * spanZ
      if (area !in 4.0f..350.0f) continue
      if (sMaxY !in (rawFloor - 0.05f)..(rawFloor + 0.55f)) continue
      val overlapsXZ = sMaxX >= x10 && sMinX <= x90 && sMaxZ >= z10 && sMinZ <= z90
      if (!overlapsXZ) continue
      if (area > bestSlabArea) {
        bestSlabArea = area
        bestSlabIdx = i
      }
    }

    val floorY = if (bestSlabIdx >= 0) wMaxYs[bestSlabIdx] else fallbackFloorY
    val cx = roomAnchorX ?: ((x10 + x90) * 0.5f)
    // Keep camera orbit center at furniture/eye height rather than near high ceilings.
    val cy = ((y10 + y90) * 0.5f).coerceIn(floorY + 0.9f, floorY + 2.0f)
    val cz = roomAnchorZ ?: ((z10 + z90) * 0.5f)
    val hx = ((x90 - x10) * 0.62f).coerceAtLeast(1.0f)
    val hy = ((y90 - y10) * 0.62f).coerceAtLeast(1.1f)
    val hz = ((z90 - z10) * 0.62f).coerceAtLeast(1.0f)
    val bounds = Box(cx, cy, cz, hx, hy, hz)
    val envelopeBounds = if (bestSlabIdx >= 0) {
      val envMinX = kotlin.math.min(cx - hx, wMinXs[bestSlabIdx])
      val envMaxX = kotlin.math.max(cx + hx, wMaxXs[bestSlabIdx])
      val envMinZ = kotlin.math.min(cz - hz, wMinZs[bestSlabIdx])
      val envMaxZ = kotlin.math.max(cz + hz, wMaxZs[bestSlabIdx])
      val envCx = (envMinX + envMaxX) * 0.5f
      val envCz = (envMinZ + envMaxZ) * 0.5f
      val envHx = ((envMaxX - envMinX) * 0.5f).coerceIn(1.0f, 12.0f)
      val envHz = ((envMaxZ - envMinZ) * 0.5f).coerceIn(1.0f, 12.0f)
      val envCy = (floorY + ceilingY) * 0.5f
      val envHy = ((ceilingY - floorY) * 0.5f).coerceAtLeast(1.2f)
      Box(envCx, envCy, envCz, envHx, envHy, envHz)
    } else {
      bounds
    }
    Log.i(
      "LumenSample",
      "Robust interior room bounds: center=[$cx, $cy, $cz] half=[$hx, $hy, $hz] " +
        "floorY=$floorY (slab=$bestSlabIdx) ceilingY=$ceilingY " +
        "envelope=[${envelopeBounds.center[0]}, ${envelopeBounds.center[1]}, ${envelopeBounds.center[2]}] " +
        "envHalf=[${envelopeBounds.halfExtent[0]}, ${envelopeBounds.halfExtent[1]}, ${envelopeBounds.halfExtent[2]}]",
    )
    return RoomBoundsResult(
      bounds = bounds,
      floorY = floorY,
      ceilingY = ceilingY,
      envelopeBounds = envelopeBounds,
    )
  }

  /**
   * Detects the room's primary window wall direction (angle in radians from [roomCenter]
   * toward the window) by checking BOTH node names and primitive material names
   * (surviving static GLB batching where nodes are renamed to `batched_mat_*`).
   */
  fun computeWindowAngle(engine: Engine, asset: TexturedGltfAsset, roomCenter: FloatArray): Double {
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xform = FloatArray(16)
    var sumDx = 0.0
    var sumDz = 0.0
    var totalWeight = 0.0
    var strongestWeight = 0.0
    var strongestAngle = 0.0
    val winKeywords = arrayOf("window", "oyna", "glaz", "curtain", "parda", "tulle", "vitraj")
    val glassKeywords = arrayOf("glass", "shisha")
    for (entity in asset.renderableEntities) {
      val rInst = rm.getInstance(entity)
      if (rInst == 0) continue
      val nodeName = asset.nameOf(entity).lowercase()
      var score = 0.0
      if (winKeywords.any { nodeName.contains(it) }) score = 2.0
      else if (glassKeywords.any { nodeName.contains(it) }) score = 0.8
      val primCount = rm.getPrimitiveCount(rInst)
      for (p in 0 until primCount) {
        val matName = rm.getMaterialInstanceAt(rInst, p).name.orEmpty().lowercase()
        if (winKeywords.any { matName.contains(it) }) {
          score = max(score, 2.5)
        } else if (glassKeywords.any { matName.contains(it) }) {
          score = max(score, 0.9)
        }
      }
      if (score <= 0.0) continue
      rm.getAxisAlignedBoundingBox(rInst, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val tInst = tm.getInstance(entity)
      val wx: Float
      val wz: Float
      if (tInst != 0) {
        tm.getWorldTransform(tInst, xform)
        wx = xform[0] * lc[0] + xform[4] * lc[1] + xform[8] * lc[2] + xform[12]
        wz = xform[2] * lc[0] + xform[6] * lc[1] + xform[10] * lc[2] + xform[14]
      } else {
        wx = lc[0]; wz = lc[2]
      }
      val dx = (wx - roomCenter[0]).toDouble()
      val dz = (wz - roomCenter[2]).toDouble()
      val dist = hypot(dx, dz)
      if (dist < 0.25) continue
      // Weight perimeter windows/curtains by facade surface area so spatial batch splitting doesn't skew direction.
      val areaWeight = (lh[1] * max(lh[0], lh[2])).coerceIn(0.1f, 36.0f).toDouble()
      val w = score * areaWeight
      if (w > strongestWeight) {
        strongestWeight = w
        strongestAngle = atan2(dz, dx)
      }
      sumDx += (dx / dist) * w
      sumDz += (dz / dist) * w
      totalWeight += w
    }
    return if (totalWeight > 0.05) {
      // Opposite facades can cancel. Prefer a real opening over a random residual.
      val angle = if (hypot(sumDx, sumDz) < 0.25 * totalWeight) strongestAngle else atan2(sumDz, sumDx)
      Log.i("LumenSample", "Detected interior window direction: ${Math.toDegrees(angle).toInt()}°")
      angle
    } else {
      0.65
    }
  }
}
