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
    val wMinYs = ArrayList<Float>(entities.size)
    val wMaxYs = ArrayList<Float>(entities.size)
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
      var wMinY = Float.POSITIVE_INFINITY
      var wMaxY = Float.NEGATIVE_INFINITY
      if (tInst != 0) {
        tm.getWorldTransform(tInst, xform)
        wx = xform[0] * lc[0] + xform[4] * lc[1] + xform[8] * lc[2] + xform[12]
        wyCenter = xform[1] * lc[0] + xform[5] * lc[1] + xform[9] * lc[2] + xform[13]
        wz = xform[2] * lc[0] + xform[6] * lc[1] + xform[10] * lc[2] + xform[14]
        for (sx in -1..1 step 2) {
          for (sy in -1..1 step 2) {
            for (sz in -1..1 step 2) {
              val wy = xform[1] * (lc[0] + lh[0] * sx) +
                xform[5] * (lc[1] + lh[1] * sy) +
                xform[9] * (lc[2] + lh[2] * sz) + xform[13]
              if (wy < wMinY) wMinY = wy
              if (wy > wMaxY) wMaxY = wy
            }
          }
        }
      } else {
        wx = lc[0]; wyCenter = lc[1]; wz = lc[2]
        wMinY = lc[1] - lh[1]
        wMaxY = lc[1] + lh[1]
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
      wMinYs.add(wMinY); wMaxYs.add(wMaxY)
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
    val floorY = pct(roomMinYs, 0.05f)
    val ceilingY = pct(roomMaxYs, 0.95f).coerceAtLeast(floorY + 2.2f)
    val cx = roomAnchorX ?: ((x10 + x90) * 0.5f)
    // Keep camera orbit center at furniture/eye height rather than near high ceilings.
    val cy = ((y10 + y90) * 0.5f).coerceIn(floorY + 0.9f, floorY + 2.0f)
    val cz = roomAnchorZ ?: ((z10 + z90) * 0.5f)
    val hx = ((x90 - x10) * 0.62f).coerceAtLeast(1.0f)
    val hy = ((y90 - y10) * 0.62f).coerceAtLeast(1.1f)
    val hz = ((z90 - z10) * 0.62f).coerceAtLeast(1.0f)
    Log.i(
      "LumenSample",
      "Robust interior room bounds: center=[$cx, $cy, $cz] half=[$hx, $hy, $hz] floorY=$floorY ceilingY=$ceilingY",
    )
    return RoomBoundsResult(
      bounds = Box(cx, cy, cz, hx, hy, hz),
      floorY = floorY,
      ceilingY = ceilingY,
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
