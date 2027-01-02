package com.example.viewer_flutter.renderer.geometry

import com.example.viewer_flutter.renderer.contracts.WALK_EYE_HEIGHT
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.gltfio.FilamentAsset
import java.util.Locale
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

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
  gltfAsset: TexturedGltfAsset? = null,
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
  private val wallTriangles: FloatArray
  private val wallTriCount: Int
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
      if (!isExterior && gltfAsset?.isLightPassthroughEntity(entity) == true) continue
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
    if (!isExterior && gltfAsset != null && gltfAsset.materialsLayout != null) {
      val layout = gltfAsset.materialsLayout!!
      val maxWallTris = 16_384
      val tris = FloatArray(maxWallTris * 9)
      var triCount = 0
      val bandMinY = (eyeY - 0.55 * heightScale).toFloat()
      val bandMaxY = (eyeY + 0.65 * heightScale).toFloat()
      val wf = FloatArray(16)
      for (entity in asset.renderableEntities) {
        if (triCount >= maxWallTris) break
        val ri = rm.getInstance(entity)
        if (ri == 0) continue
        if (gltfAsset.isLightPassthroughEntity(entity)) continue
        val eName = gltfAsset.nameOf(entity).lowercase(Locale.ROOT)
        if (eName.contains("curtain") || eName.contains("parda") ||
          eName.contains("drape") || eName.contains("ceiling") || eName.contains("roof") ||
          eName.contains("floor") || eName.contains("rug") || eName.contains("carpet") ||
          eName.contains("lamp") || eName.contains("light") || eName.contains("chandelier") ||
          eName.contains("chair") || eName.contains("table") || eName.contains("sofa")
        ) continue
        val ti = tm.getInstance(entity)
        if (ti != 0) {
          tm.getWorldTransform(ti, wf)
        } else {
          wf.fill(0f); wf[0] = 1f; wf[5] = 1f; wf[10] = 1f; wf[15] = 1f
        }
        val primCount = rm.getPrimitiveCount(ri)
        val matNames = List(primCount) { p -> rm.getMaterialInstanceAt(ri, p).name.orEmpty() }
        val slots = gltfAsset.giPrimitives(entity) ?: layout.primitives(gltfAsset.nameOf(entity), matNames) ?: continue
        for (p in 0 until primCount) {
          if (triCount >= maxWallTris) break
          val prim = slots.getOrNull(p) ?: continue
          val desc = layout.description(prim.material) ?: continue
          if (desc.transparent || desc.transmission || desc.masked || desc.unlit) continue
          val mLower = matNames.getOrElse(p) { "" }.lowercase(Locale.ROOT)
          if (TexturedGltfAsset.isGlazingMaterialName(mLower) ||
            mLower.contains("curtain") || mLower.contains("sheer") || mLower.contains("tulle") || mLower.contains("parda")
          ) continue
          if (prim.positions == null) continue
          layout.forEachShadowTriangle(prim, maxTriangles = 1800) { ax, ay, az, bx, by, bz, cxT, cyT, czT ->
            if (triCount >= maxWallTris) return@forEachShadowTriangle
            val wax = wf[0] * ax + wf[4] * ay + wf[8] * az + wf[12]
            val way = wf[1] * ax + wf[5] * ay + wf[9] * az + wf[13]
            val waz = wf[2] * ax + wf[6] * ay + wf[10] * az + wf[14]
            val wbx = wf[0] * bx + wf[4] * by + wf[8] * bz + wf[12]
            val wby = wf[1] * bx + wf[5] * by + wf[9] * bz + wf[13]
            val wbz = wf[2] * bx + wf[6] * by + wf[10] * bz + wf[14]
            val wcx = wf[0] * cxT + wf[4] * cyT + wf[8] * czT + wf[12]
            val wcy = wf[1] * cxT + wf[5] * cyT + wf[9] * czT + wf[13]
            val wcz = wf[2] * cxT + wf[6] * cyT + wf[10] * czT + wf[14]
            val tMinY = min(way, min(wby, wcy))
            val tMaxY = max(way, max(wby, wcy))
            if (tMaxY < bandMinY || tMinY > bandMaxY) return@forEachShadowTriangle
            // Keep vertical / steeply sloped wall & partition faces (`|ny| <= 0.72`); ignore flat slabs/tops.
            val e1x = wbx - wax; val e1y = wby - way; val e1z = wbz - waz
            val e2x = wcx - wax; val e2y = wcy - way; val e2z = wcz - waz
            val nx = e1y * e2z - e1z * e2y
            val ny = e1z * e2x - e1x * e2z
            val nz = e1x * e2y - e1y * e2x
            val nLen = sqrt((nx * nx + ny * ny + nz * nz).toDouble()).toFloat()
            if (nLen < 1e-6f || abs(ny) / nLen > 0.72f) return@forEachShadowTriangle
            val base = triCount * 9
            tris[base] = wax; tris[base + 1] = way; tris[base + 2] = waz
            tris[base + 3] = wbx; tris[base + 4] = wby; tris[base + 5] = wbz
            tris[base + 6] = wcx; tris[base + 7] = wcy; tris[base + 8] = wcz
            triCount++
          }
        }
      }
      wallTriangles = tris
      wallTriCount = triCount
    } else {
      wallTriangles = FloatArray(0)
      wallTriCount = 0
    }
    rooms = if (isExterior) emptyList() else discoverRooms(engine, asset)
  }

  /**
   * Returns the maximum unobstructed horizontal-to-eye sightline distance from `(fromX, fromY, fromZ)`
   * toward `(toX, toY, toZ)` across actual 3D vertical wall triangles (including lateral frustum offsets
   * so the spawn camera never clips diagonally into a wall or partition edge).
   */
  fun maxClearSightDistance(
    fromX: Double,
    fromY: Double,
    fromZ: Double,
    toX: Double,
    toY: Double,
    toZ: Double,
    lateralRadius: Double = 0.30,
  ): Double {
    val dx = toX - fromX
    val dy = toY - fromY
    val dz = toZ - fromZ
    val totalDist = sqrt(dx * dx + dy * dy + dz * dz)
    if (totalDist < 1e-4 || wallTriCount == 0) return totalDist
    val dirX = (dx / totalDist).toFloat()
    val dirY = (dy / totalDist).toFloat()
    val dirZ = (dz / totalDist).toFloat()
    val horizLen = hypot(dx, dz).coerceAtLeast(1e-4)
    val sideX = (-dz / horizLen * lateralRadius).toFloat()
    val sideZ = (dx / horizLen * lateralRadius).toFloat()
    val origins = arrayOf(
      floatArrayOf(fromX.toFloat(), fromY.toFloat(), fromZ.toFloat()),
      floatArrayOf(fromX.toFloat() + sideX, fromY.toFloat(), fromZ.toFloat() + sideZ),
      floatArrayOf(fromX.toFloat() - sideX, fromY.toFloat(), fromZ.toFloat() - sideZ),
    )
    var minHit = totalDist.toFloat()
    for (orig in origins) {
      val ox = orig[0]; val oy = orig[1]; val oz = orig[2]
      for (ti in 0 until wallTriCount) {
        val base = ti * 9
        val tHit = rayIntersectsTriangle3D(
          ox, oy, oz,
          dirX, dirY, dirZ,
          wallTriangles[base], wallTriangles[base + 1], wallTriangles[base + 2],
          wallTriangles[base + 3], wallTriangles[base + 4], wallTriangles[base + 5],
          wallTriangles[base + 6], wallTriangles[base + 7], wallTriangles[base + 8],
          0.18f, minHit,
        )
        if (tHit != null && tHit < minHit) {
          minHit = tHit
        }
      }
    }
    return minHit.toDouble()
  }

  private fun rayIntersectsTriangle3D(
    ox: Float, oy: Float, oz: Float,
    dx: Float, dy: Float, dz: Float,
    v0x: Float, v0y: Float, v0z: Float,
    v1x: Float, v1y: Float, v1z: Float,
    v2x: Float, v2y: Float, v2z: Float,
    minT: Float,
    maxT: Float,
  ): Float? {
    val e1x = v1x - v0x; val e1y = v1y - v0y; val e1z = v1z - v0z
    val e2x = v2x - v0x; val e2y = v2y - v0y; val e2z = v2z - v0z
    val hx = dy * e2z - dz * e2y
    val hy = dz * e2x - dx * e2z
    val hz = dx * e2y - dy * e2x
    val a = e1x * hx + e1y * hy + e1z * hz
    if (abs(a) < 1e-6f) return null
    val f = 1f / a
    val sx = ox - v0x; val sy = oy - v0y; val sz = oz - v0z
    val u = f * (sx * hx + sy * hy + sz * hz)
    if (u < 0f || u > 1f) return null
    val qx = sy * e1z - sz * e1y
    val qy = sz * e1x - sx * e1z
    val qz = sx * e1y - sy * e1x
    val v = f * (dx * qx + dy * qy + dz * qz)
    if (v < 0f || u + v > 1f) return null
    val t = f * (e2x * qx + e2y * qy + e2z * qz)
    return if (t in minT..maxT) t else null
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
