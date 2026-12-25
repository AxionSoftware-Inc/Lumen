package com.example.viewer_flutter.renderer.geometry

import com.example.viewer_flutter.renderer.contracts.WALK_EYE_HEIGHT
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.gltfio.FilamentAsset
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Interior spatial navigator providing:
 * 1. Sliding AABB wall/furniture collision during first-person walk mode.
 * 2. Automatic room/zone waypoint discovery (named GLB rooms or architectural zones).
 */
internal class VisualizationInteriorNavigator(
  engine: Engine,
  asset: FilamentAsset,
  private val sceneCenter: FloatArray,
  private val sceneHalf: FloatArray,
  private val anchorX: Double,
  private val eyeY: Double,
  private val anchorZ: Double,
  private val isExterior: Boolean = false,
  private val sceneFloorY: Double = 0.0,
) {
  data class ColliderBox(
    val minX: Double,
    val maxX: Double,
    val minZ: Double,
    val maxZ: Double,
    val topY: Double,
    val walkableStep: Boolean,
  )

  data class WalkMove(val x: Double, val y: Double, val z: Double)

  data class RoomWaypoint(
    val id: String,
    val name: String,
    val pose: VisualizationCameraPose,
  )

  private val colliders: List<ColliderBox>
  private val walkRadius: Double
  private val boundMinX: Double
  private val boundMaxX: Double
  private val boundMinZ: Double
  private val boundMaxZ: Double
  val rooms: List<RoomWaypoint>

  private val maxStepHeight = (sceneHalf[1] * 0.16).coerceIn(0.22, 0.48)
  private val maxDropHeight = (sceneHalf[1] * 0.55).coerceIn(0.75, 1.45)

  init {
    val span = max(sceneHalf[0], sceneHalf[2]).toDouble().coerceAtLeast(1.0)
    // Scale collision radius proportionally so both meter-scale and cm-scale GLBs behave naturally.
    walkRadius = (span * 0.045).coerceIn(0.22, 1.8)
    val wallInset = if (isExterior) 0.0 else (span * 0.06).coerceIn(0.3, 2.5)
    val walkRange = max(45.0, span * 6.0)
    boundMinX = if (isExterior) sceneCenter[0] - walkRange else sceneCenter[0] - sceneHalf[0] + wallInset
    boundMaxX = if (isExterior) sceneCenter[0] + walkRange else sceneCenter[0] + sceneHalf[0] - wallInset
    boundMinZ = if (isExterior) sceneCenter[2] - walkRange else sceneCenter[2] - sceneHalf[2] + wallInset
    boundMaxZ = if (isExterior) sceneCenter[2] + walkRange else sceneCenter[2] + sceneHalf[2] - wallInset

    val tm = engine.transformManager
    val rm = engine.renderableManager
    val localBox = Box()
    val m = FloatArray(16)
    val builtColliders = mutableListOf<ColliderBox>()

    val heightScale = (sceneHalf[1] / 1.5).coerceIn(0.4, 200.0)
    val bodyMinY = eyeY - 1.25 * heightScale
    val bodyMaxY = eyeY + 0.35 * heightScale

    for (entity in asset.renderableEntities) {
      val ri = rm.getInstance(entity)
      if (ri == 0) continue
      rm.getAxisAlignedBoundingBox(ri, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val ti = tm.getInstance(entity)
      val wx: Float
      val wy: Float
      val wz: Float
      val hx: Float
      val hy: Float
      val hz: Float
      if (ti != 0) {
        tm.getWorldTransform(ti, m)
        wx = m[0] * lc[0] + m[4] * lc[1] + m[8] * lc[2] + m[12]
        wy = m[1] * lc[0] + m[5] * lc[1] + m[9] * lc[2] + m[13]
        wz = m[2] * lc[0] + m[6] * lc[1] + m[10] * lc[2] + m[14]
        hx = abs(m[0]) * lh[0] + abs(m[4]) * lh[1] + abs(m[8]) * lh[2]
        hy = abs(m[1]) * lh[0] + abs(m[5]) * lh[1] + abs(m[9]) * lh[2]
        hz = abs(m[2]) * lh[0] + abs(m[6]) * lh[1] + abs(m[10]) * lh[2]
      } else {
        wx = lc[0]; wy = lc[1]; wz = lc[2]
        hx = lh[0]; hy = lh[1]; hz = lh[2]
      }

      val entityName = asset.getName(entity).orEmpty().lowercase()
      if (!isExterior && (
        entityName.contains("glass") || entityName.contains("glaz") || entityName.contains("oyna") ||
        entityName.contains("window") || entityName.contains("curtain") || entityName.contains("parda") ||
        entityName.contains("drape") || entityName.contains("door") || entityName.contains("eshik") ||
        entityName.contains("ceiling") || entityName.contains("roof") || entityName.contains("floor") ||
        entityName.contains("rug") || entityName.contains("carpet") || entityName.contains("lamp") ||
        entityName.contains("light") || entityName.contains("chandelier") ||
        (entityName.contains("stair") && hy > maxStepHeight)
      )) continue

      // Skip thin floor/ceiling slabs and giant outer shell wrappers or L-shaped room walls
      // whose single axis-aligned box spans across open interior walkways.
      val isFlatSlab = hy < min(hx, hz) * 0.16f && max(hx, hz) > span * 0.25
      val isOuterWrapper = !isExterior && (
        (hx > sceneHalf[0] * 0.55f && hz > sceneHalf[2] * 0.55f) ||
        (min(hx, hz) > 0.70f * heightScale && max(hx, hz) > span * 0.28)
      )
      if (isFlatSlab || isOuterWrapper) continue

      // Keep obstacles that intersect human torso/leg height.
      val boxMinY = (wy - hy).toDouble()
      val boxMaxY = (wy + hy).toDouble()
      if (boxMaxY < bodyMinY || boxMinY > bodyMaxY) continue

      val isWallLike = min(hx, hz) <= 0.45f * heightScale && min(hx, hz) < max(hx, hz) * 0.28f &&
        max(hx, hz) > span * 0.12 && boxMinY <= sceneFloorY + 0.85 * heightScale
      val isFurniture = hx < sceneHalf[0] * 0.35f && hz < sceneHalf[2] * 0.35f &&
        max(hx, hz) > walkRadius * 0.5 && min(hx, hz) < 2.2f * heightScale
      if (isWallLike || isFurniture) {
        val topY = (wy + hy).toDouble()
        val horizontal = hy < max(hx, hz) * 0.26f
        val namedStep = entityName.contains("stair") || entityName.contains("step") ||
          entityName.contains("riser") || entityName.contains("landing") || entityName.contains("ramp")
        val lowStep = topY <= eyeY - WALK_EYE_HEIGHT + maxStepHeight + 0.08 &&
          topY >= sceneFloorY - 0.20 && horizontal
        builtColliders.add(
          ColliderBox(
            minX = (wx - hx).toDouble(),
            maxX = (wx + hx).toDouble(),
            minZ = (wz - hz).toDouble(),
            maxZ = (wz + hz).toDouble(),
            topY = topY,
            walkableStep = namedStep || lowStep,
          ),
        )
      }
    }
    colliders = builtColliders
    rooms = if (isExterior) emptyList() else discoverRooms(engine, asset)
  }

  /** Resolves `(toX, toZ)` from `(fromX, fromZ)` with smooth wall sliding. */
  fun resolveMove(fromX: Double, fromZ: Double, toX: Double, toZ: Double): Pair<Double, Double> {
    var x = clampX(toX)
    if (collides(x, fromZ)) {
      x = clampX(fromX)
    }
    var z = clampZ(toZ)
    if (collides(x, z)) {
      z = clampZ(fromZ)
    }
    return x to z
  }

  /** Resolves first-person movement with wall collision and small step/stair climbing. */
  fun resolveWalkMove(fromX: Double, fromY: Double, fromZ: Double, toX: Double, toZ: Double): WalkMove {
    val currentGround = fromY - WALK_EYE_HEIGHT
    val x = clampX(toX)
    val z = clampZ(toZ)
    val targetGround = walkableGroundAt(x, z, currentGround)
    val canStep = targetGround != null &&
      targetGround - currentGround <= maxStepHeight &&
      targetGround - currentGround >= -maxDropHeight
    val blocked = collides(x, z, currentGround, allowWalkableStep = canStep)
    if (blocked) return WalkMove(fromX, fromY, fromZ)

    val ground = if (canStep) targetGround!! else currentGround
    val rise = ground - currentGround
    if (rise > maxStepHeight || rise < -maxDropHeight) return WalkMove(fromX, fromY, fromZ)
    return WalkMove(x, ground + WALK_EYE_HEIGHT, z)
  }

  private fun clampX(x: Double): Double =
    if (boundMinX < boundMaxX) x.coerceIn(boundMinX, boundMaxX) else x

  private fun clampZ(z: Double): Double =
    if (boundMinZ < boundMaxZ) z.coerceIn(boundMinZ, boundMaxZ) else z

  private fun collides(x: Double, z: Double): Boolean {
    return collides(x, z, Double.NaN, allowWalkableStep = false)
  }

  private fun collides(x: Double, z: Double, currentGround: Double, allowWalkableStep: Boolean): Boolean {
    for (c in colliders) {
      if (x + walkRadius > c.minX && x - walkRadius < c.maxX &&
        z + walkRadius > c.minZ && z - walkRadius < c.maxZ
      ) {
        if (allowWalkableStep && c.walkableStep &&
          c.topY - currentGround in -maxDropHeight..maxStepHeight
        ) continue
        return true
      }
    }
    return false
  }

  private fun walkableGroundAt(x: Double, z: Double, currentGround: Double): Double? {
    var best: Double? = null
    for (c in colliders) {
      if (!c.walkableStep || x + walkRadius > c.maxX || x - walkRadius < c.minX ||
        z + walkRadius > c.maxZ || z - walkRadius < c.minZ
      ) continue
      val delta = c.topY - currentGround
      if (delta < -maxDropHeight || delta > maxStepHeight) continue
      if (best == null || c.topY > best!!) best = c.topY
    }
    return best
  }

  private fun discoverRooms(engine: Engine, asset: FilamentAsset): List<RoomWaypoint> {
    val tm = engine.transformManager
    val rm = engine.renderableManager
    val localBox = Box()
    val m = FloatArray(16)
    val keywords = listOf(
      "living" to "Mehmonxona",
      "mehmon" to "Mehmonxona",
      "kitchen" to "Oshxona",
      "oshxona" to "Oshxona",
      "bed" to "Yotoqxona",
      "yotoq" to "Yotoqxona",
      "bath" to "Vanna",
      "vanna" to "Vanna",
      "balcon" to "Balkon",
      "balkon" to "Balkon",
      "hall" to "Koridor",
      "koridor" to "Koridor",
      "dining" to "Ovqatlanish",
      "office" to "Kabinet",
      "room" to "Xona",
      "xona" to "Xona",
    )
    val found = mutableListOf<RoomWaypoint>()
    val usedLabels = mutableSetOf<String>()

    for (entity in asset.entities) {
      val raw = asset.getName(entity).orEmpty().trim()
      if (raw.isEmpty()) continue
      val lower = raw.lowercase()
      val matched = keywords.firstOrNull { (k, _) -> lower.contains(k) } ?: continue
      val label = matched.second
      if (!usedLabels.add(label)) continue

      val ri = rm.getInstance(entity)
      val ti = tm.getInstance(entity)
      var wx = sceneCenter[0].toDouble()
      var wz = sceneCenter[2].toDouble()
      if (ri != 0) {
        rm.getAxisAlignedBoundingBox(ri, localBox)
        val lc = localBox.center
        if (ti != 0) {
          tm.getWorldTransform(ti, m)
          wx = (m[0] * lc[0] + m[4] * lc[1] + m[8] * lc[2] + m[12]).toDouble()
          wz = (m[2] * lc[0] + m[6] * lc[1] + m[10] * lc[2] + m[14]).toDouble()
        } else {
          wx = lc[0].toDouble()
          wz = lc[2].toDouble()
        }
      } else if (ti != 0) {
        tm.getWorldTransform(ti, m)
        wx = m[12].toDouble()
        wz = m[14].toDouble()
      }
      val (safeX, safeZ) = resolveMove(sceneCenter[0].toDouble(), sceneCenter[2].toDouble(), wx, wz)
      found.add(
        RoomWaypoint(
          id = "room_${found.size}",
          name = label,
          pose = VisualizationCameraPose(
            x = safeX,
            y = eyeY,
            z = safeZ,
            yaw = Math.PI * 0.5,
            pitch = 0.0,
            focusDistance = 1.0,
            walk = true,
          ),
        ),
      )
      if (found.size >= 5) break
    }

    if (found.size >= 2) return found

    val cx = anchorX
    val cz = anchorZ
    val stepX = min(sceneHalf[1] * 0.45f, sceneHalf[0] * 0.18f).toDouble().coerceAtLeast(0.4)
    val stepZ = min(sceneHalf[1] * 0.45f, sceneHalf[2] * 0.18f).toDouble().coerceAtLeast(0.4)
    val presets = listOf(
      Triple("room_entry", "Kirish", Pair(cx, cz) to Math.PI / 2.0),
      Triple("room_center", "Markaz", Pair(cx, clampZ(cz - stepZ * 0.8)) to Math.PI / 2.0),
      Triple("room_left", "Chap zona", Pair(clampX(cx - stepX), cz) to 0.55),
      Triple("room_right", "O‘ng zona", Pair(clampX(cx + stepX), cz) to Math.PI - 0.55),
    )
    return presets.map { (id, label, posAndYaw) ->
      val (px, pz) = resolveMove(cx, cz, posAndYaw.first.first, posAndYaw.first.second)
      RoomWaypoint(
        id = id,
        name = label,
        pose = VisualizationCameraPose(
          x = px,
          y = eyeY,
          z = pz,
          yaw = posAndYaw.second,
          pitch = 0.0,
          focusDistance = 1.0,
          walk = true,
        ),
      )
    }
  }
}
