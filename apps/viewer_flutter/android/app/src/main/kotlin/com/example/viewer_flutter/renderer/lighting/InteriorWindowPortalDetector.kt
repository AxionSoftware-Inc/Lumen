package com.example.viewer_flutter.renderer.lighting

import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import java.util.Locale
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.PI
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.shadows.ShadowCasterLodPolicy

/**
 * Detects interior window/glazing openings and ceiling skylights in 3D world space
 * using material optical properties, structural gap probing, and optional name hints,
 * so Window Area Portals and spatial GI solvers inject diffuse sky energy across the
 * true physical openings of ANY imported 3D project.
 */
internal object InteriorWindowPortalDetector {
  private data class Candidate(
    val minX: Float,
    val maxX: Float,
    val minY: Float,
    val maxY: Float,
    val minZ: Float,
    val maxZ: Float,
    val cx: Float,
    val cy: Float,
    val cz: Float,
    val nx: Float,
    val nz: Float,
    val score: Float,
  )

  private val primaryKeywords = arrayOf(
    "window", "oyna", "glaz", "curtain", "parda", "tulle", "vitraj", "okno", "fenetre",
  )
  private val secondaryKeywords = arrayOf("glass", "shisha", "steklo")
  private val excludeKeywords = arrayOf(
    "rail", "balustr", "stair", "banister", "partition", "shower",
    "table", "shelf", "cabinet", "vase", "lamp", "mirror", "door_int", "railing",
    "rug", "carpet", "tapestry", "painting", "artwork", "poster", "canvas", "tv", "monitor", "screen",
  )

  fun detect(
    engine: Engine,
    asset: TexturedGltfAsset,
    roomCenter: FloatArray,
    roomHalf: FloatArray,
    fallbackWindowYaw: Double,
    floorY: Float = roomCenter[1] - roomHalf[1],
    ceilingY: Float = roomCenter[1] + roomHalf[1],
    includeWidePerimeter: Boolean = false,
    maxResults: Int = 8,
  ): List<WindowPortal> {
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val layout = asset.materialsLayout
    val localBox = Box()
    val xform = FloatArray(16)
    val candidates = mutableListOf<Candidate>()
    val opaqueObstacles = mutableListOf<FloatArray>()
    val maxStructTris = 16_384
    val structTriangles = FloatArray(maxStructTris * 9)
    var structTriCount = 0

    val sectorCount = 36
    val wallOccupied = BooleanArray(sectorCount)
    val probeY = floorY + (ceilingY - floorY) * 0.48f
    val probeTriangles = FloatArray(32_768 * 9)
    var probeTriCount = 0
    val ceilGrid = 4
    val ceilOccupied = BooleanArray(ceilGrid * ceilGrid)
    val ceilHalfX = (roomHalf[0] * 0.85f).coerceAtLeast(0.5f)
    val ceilHalfZ = (roomHalf[2] * 0.85f).coerceAtLeast(0.5f)
    val minRoomRadius = min(roomHalf[0], roomHalf[2]).coerceAtLeast(0.5f)
    val ceilBandY = ceilingY - 0.38f

    fun roomRadiusAt(angle: Double): Float {
      val ca = abs(cos(angle)).toFloat()
      val sa = abs(sin(angle)).toFloat()
      val rx = if (ca > 1e-3f) roomHalf[0] / ca else Float.POSITIVE_INFINITY
      val rz = if (sa > 1e-3f) roomHalf[2] / sa else Float.POSITIVE_INFINITY
      return min(rx, rz).coerceAtLeast(0.5f)
    }

    fun markCeilingSpan(minX: Float, maxX: Float, minZ: Float, maxZ: Float) {
      val x0 = (((minX - (roomCenter[0] - ceilHalfX)) / (ceilHalfX * 2f)) * ceilGrid).let { floor(it).toInt() }.coerceIn(0, ceilGrid - 1)
      val x1 = (((maxX - (roomCenter[0] - ceilHalfX)) / (ceilHalfX * 2f)) * ceilGrid).let { floor(it).toInt() }.coerceIn(0, ceilGrid - 1)
      val z0 = (((minZ - (roomCenter[2] - ceilHalfZ)) / (ceilHalfZ * 2f)) * ceilGrid).let { floor(it).toInt() }.coerceIn(0, ceilGrid - 1)
      val z1 = (((maxZ - (roomCenter[2] - ceilHalfZ)) / (ceilHalfZ * 2f)) * ceilGrid).let { floor(it).toInt() }.coerceIn(0, ceilGrid - 1)
      for (cz in z0..z1) {
        val row = cz * ceilGrid
        for (cx in x0..x1) {
          ceilOccupied[row + cx] = true
        }
      }
    }

    for (entity in asset.renderableEntities) {
      val rInst = rm.getInstance(entity)
      if (rInst == 0) continue
      val nodeName = asset.nameOf(entity).lowercase(Locale.ROOT)
      var isExcluded = excludeKeywords.any { nodeName.contains(it) }
      var score = 0f
      if (!isExcluded) {
        if (primaryKeywords.any { nodeName.contains(it) }) {
          score = 2.0f
        } else if (secondaryKeywords.any { nodeName.contains(it) }) {
          score = 0.8f
        }
      }
      val primCount = rm.getPrimitiveCount(rInst)
      val matNames = ArrayList<String>(primCount)
      for (p in 0 until primCount) {
        val matName = rm.getMaterialInstanceAt(rInst, p).name.orEmpty()
        matNames.add(matName)
        val lower = matName.lowercase(Locale.ROOT)
        if (excludeKeywords.any { lower.contains(it) }) {
          isExcluded = true
          score = 0f
        } else if (!isExcluded) {
          if (primaryKeywords.any { lower.contains(it) }) {
            score = max(score, 2.5f)
          } else if (secondaryKeywords.any { lower.contains(it) }) {
            score = max(score, 0.9f)
          }
        }
      }

      rm.getAxisAlignedBoundingBox(rInst, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val tInst = tm.getInstance(entity)
      if (tInst != 0) {
        tm.getWorldTransform(tInst, xform)
      } else {
        xform.fill(0f)
        xform[0] = 1f; xform[5] = 1f; xform[10] = 1f; xform[15] = 1f
      }

      var wMinX = Float.POSITIVE_INFINITY
      var wMinY = Float.POSITIVE_INFINITY
      var wMinZ = Float.POSITIVE_INFINITY
      var wMaxX = Float.NEGATIVE_INFINITY
      var wMaxY = Float.NEGATIVE_INFINITY
      var wMaxZ = Float.NEGATIVE_INFINITY
      for (sx in -1..1 step 2) {
        for (sy in -1..1 step 2) {
          for (sz in -1..1 step 2) {
            val lx = lc[0] + lh[0] * sx
            val ly = lc[1] + lh[1] * sy
            val lz = lc[2] + lh[2] * sz
            val wx = xform[0] * lx + xform[4] * ly + xform[8] * lz + xform[12]
            val wy = xform[1] * lx + xform[5] * ly + xform[9] * lz + xform[13]
            val wz = xform[2] * lx + xform[6] * ly + xform[10] * lz + xform[14]
            if (wx < wMinX) wMinX = wx
            if (wy < wMinY) wMinY = wy
            if (wz < wMinZ) wMinZ = wz
            if (wx > wMaxX) wMaxX = wx
            if (wy > wMaxY) wMaxY = wy
            if (wz > wMaxZ) wMaxZ = wz
          }
        }
      }

      val height = wMaxY - wMinY
      val spanX = wMaxX - wMinX
      val spanZ = wMaxZ - wMinZ
      val cx = (wMinX + wMaxX) * 0.5f
      val cy = (wMinY + wMaxY) * 0.5f
      val cz = (wMinZ + wMaxZ) * 0.5f
      val dx = cx - roomCenter[0]
      val dz = cz - roomCenter[2]
      val dist = hypot(dx.toDouble(), dz.toDouble()).toFloat()

      val slots = if (layout != null) {
        asset.giPrimitives(entity) ?: layout.primitives(asset.nameOf(entity), matNames)
      } else {
        null
      }
      val entityTriCount = slots?.sumOf {
        (it.indices?.count ?: it.positions?.count ?: 0) / if (it.mode == 4) 3 else 1
      } ?: Int.MAX_VALUE
      val roomEnvelopeBox = asset.interiorStructuralBounds
        ?: Box(roomCenter[0], (floorY + ceilingY) * 0.5f, roomCenter[2], roomHalf[0], ((ceilingY - floorY) * 0.5f).coerceAtLeast(1.0f), roomHalf[2])
      val isOuterWrapperShell = asset.isExteriorShellEntity(entity) ||
        ShadowCasterLodPolicy.isExteriorEnclosingShell(
          wMinX, wMaxX, wMinY, wMaxY, wMinZ, wMaxZ, roomEnvelopeBox, entityTriCount,
        )

      // Collect large opaque structural obstacles (walls, adjacent wings, and horizontal roof/overhang slabs) for 3D sky-visibility checks.
      val horizontalSlab = max(spanX, spanZ) >= 2.2f && height >= 0.08f && wMinY >= floorY + 1.8f
      if (!isExcluded && !isOuterWrapperShell && score <= 0f && ((height >= 1.5f && max(spanX, max(height, spanZ)) >= 2.0f) || horizontalSlab)) {
        opaqueObstacles.add(floatArrayOf(wMinX, wMinY, wMinZ, wMaxX, wMaxY, wMaxZ))
      }

      val entityAngle = atan2(dz.toDouble(), dx.toDouble())
      val radAtAngle = roomRadiusAt(entityAngle)
      val minPerim = min(0.35f * radAtAngle, 2.8f)
      val inRoomPerimeter = if (includeWidePerimeter && score >= 1.5f) {
        dist >= 0.25f
      } else {
        dist in minPerim..(1.30f * radAtAngle)
      }
      // Allow tall multi-level glass curtain walls to register as openings on the active floor
      // instead of rejecting them when their upper glazing extends above ceilingY.
      val inRoomVertical = if (includeWidePerimeter && score >= 1.5f) {
        wMinY < ceilingY + 2.0f && wMaxY > floorY - 0.5f
      } else {
        wMinY < ceilingY - 0.35f && wMaxY > floorY + 0.45f &&
          (score > 0f || (cy in (floorY + 0.25f)..(ceilingY - 0.15f) && height <= (ceilingY - floorY) + 0.85f))
      }

      // Pass A (transparent/transmissive perimeter glazing) + Pass B (opaque structural occupancy probe).
      val isLargeStructure = !isExcluded && !isOuterWrapperShell && score <= 0f &&
        ((height >= 1.2f && max(spanX, max(height, spanZ)) >= 1.8f) || horizontalSlab)
      if (!isOuterWrapperShell && layout != null && slots != null) {
        val verticalArea = height * max(spanX, spanZ)
        for (p in 0 until primCount) {
          val prim = slots.getOrNull(p) ?: continue
          val desc = layout.description(prim.material) ?: continue
          val isGlazing = desc.transparent || desc.transmission
          if (isGlazing) {
            val glazingRangeOk = includeWidePerimeter || inRoomPerimeter
            if (!isExcluded && glazingRangeOk && inRoomVertical && height >= 0.45f && max(spanX, spanZ) >= 0.35f && verticalArea >= 0.65f) {
              score = max(score, 2.4f)
            }
            continue
          }
          if (desc.masked || desc.unlit) continue
          val mLower = matNames.getOrElse(p) { "" }.lowercase(Locale.ROOT)
          val skipForWallRay = asset.isLightPassthroughEntity(entity) ||
            TexturedGltfAsset.isGlazingMaterialName(mLower) ||
            mLower.contains("curtain") || mLower.contains("tulle") || mLower.contains("sheer") || mLower.contains("parda")
          if (prim.positions == null) continue
          layout.forEachShadowTriangle(prim, maxTriangles = 2400) { ax, ay, az, bx, by, bz, cxT, cyT, czT ->
            val wax = xform[0] * ax + xform[4] * ay + xform[8] * az + xform[12]
            val way = xform[1] * ax + xform[5] * ay + xform[9] * az + xform[13]
            val waz = xform[2] * ax + xform[6] * ay + xform[10] * az + xform[14]
            val wbx = xform[0] * bx + xform[4] * by + xform[8] * bz + xform[12]
            val wby = xform[1] * bx + xform[5] * by + xform[9] * bz + xform[13]
            val wbz = xform[2] * bx + xform[6] * by + xform[10] * bz + xform[14]
            val wcx = xform[0] * cxT + xform[4] * cyT + xform[8] * czT + xform[12]
            val wcy = xform[1] * cxT + xform[5] * cyT + xform[9] * czT + xform[13]
            val wcz = xform[2] * cxT + xform[6] * cyT + xform[10] * czT + xform[14]

            if (!skipForWallRay && isLargeStructure && structTriCount < maxStructTris) {
              val sBase = structTriCount * 9
              structTriangles[sBase] = wax; structTriangles[sBase + 1] = way; structTriangles[sBase + 2] = waz
              structTriangles[sBase + 3] = wbx; structTriangles[sBase + 4] = wby; structTriangles[sBase + 5] = wbz
              structTriangles[sBase + 6] = wcx; structTriangles[sBase + 7] = wcy; structTriangles[sBase + 8] = wcz
              structTriCount++
            }

            val tMinY = min(way, min(wby, wcy))
            val tMaxY = max(way, max(wby, wcy))
            if (!skipForWallRay && tMinY <= probeY && tMaxY >= probeY && probeTriCount < 32_768) {
              val base = probeTriCount * 9
              probeTriangles[base] = wax
              probeTriangles[base + 1] = way
              probeTriangles[base + 2] = waz
              probeTriangles[base + 3] = wbx
              probeTriangles[base + 4] = wby
              probeTriangles[base + 5] = wbz
              probeTriangles[base + 6] = wcx
              probeTriangles[base + 7] = wcy
              probeTriangles[base + 8] = wcz
              probeTriCount++
            }
            if (tMaxY >= ceilBandY && tMinY <= ceilingY + 0.50f) {
              val tMinX = min(wax, min(wbx, wcx))
              val tMaxX = max(wax, max(wbx, wcx))
              val tMinZ = min(waz, min(wbz, wcz))
              val tMaxZ = max(waz, max(wbz, wcz))
              if (tMaxX >= roomCenter[0] - ceilHalfX && tMinX <= roomCenter[0] + ceilHalfX &&
                tMaxZ >= roomCenter[2] - ceilHalfZ && tMinZ <= roomCenter[2] + ceilHalfZ
              ) {
                markCeilingSpan(tMinX, tMaxX, tMinZ, tMaxZ)
              }
            }
          }
        }
      }

      if (isExcluded || score <= 0f) continue
      if (height < 0.45f || max(spanX, spanZ) < 0.35f) continue
      val candPerimOk = includeWidePerimeter || inRoomPerimeter
      if (dist < 0.25f || !candPerimOk || !inRoomVertical) continue

      // Inward normal points from window center back into the room.
      val nx = -dx / dist
      val nz = -dz / dist
      candidates.add(
        Candidate(
          minX = wMinX, maxX = wMaxX,
          minY = wMinY, maxY = wMaxY,
          minZ = wMinZ, maxZ = wMaxZ,
          cx = cx, cy = cy, cz = cz,
          nx = nx, nz = nz,
          score = score,
        ),
      )
    }

    val merged = mutableListOf<Candidate>()
    for (cand in candidates.sortedByDescending { (it.maxY - it.minY) * max(it.maxX - it.minX, it.maxZ - it.minZ) }) {
      val idx = merged.indexOfFirst { existing ->
        val dot = existing.nx * cand.nx + existing.nz * cand.nz
        val normalOffset = abs((cand.cx - existing.cx) * existing.nx + (cand.cz - existing.cz) * existing.nz)
        dot > 0.82f && normalOffset < 1.35f
      }
      if (idx >= 0) {
        val prev = merged[idx]
        val minX = min(prev.minX, cand.minX)
        val maxX = max(prev.maxX, cand.maxX)
        val minY = min(prev.minY, cand.minY)
        val maxY = max(prev.maxY, cand.maxY)
        val minZ = min(prev.minZ, cand.minZ)
        val maxZ = max(prev.maxZ, cand.maxZ)
        val avgNx = prev.nx + cand.nx
        val avgNz = prev.nz + cand.nz
        val nLen = hypot(avgNx.toDouble(), avgNz.toDouble()).toFloat().coerceAtLeast(1e-4f)
        merged[idx] = Candidate(
          minX = minX, maxX = maxX,
          minY = minY, maxY = maxY,
          minZ = minZ, maxZ = maxZ,
          cx = (minX + maxX) * 0.5f,
          cy = (minY + maxY) * 0.5f,
          cz = (minZ + maxZ) * 0.5f,
          nx = avgNx / nLen,
          nz = avgNz / nLen,
          score = max(prev.score, cand.score),
        )
      } else {
        merged.add(cand)
      }
    }

    val fallbackDirX = cos(fallbackWindowYaw).toFloat()
    val fallbackDirZ = sin(fallbackWindowYaw).toFloat()
    val wallPortals = merged.mapNotNull { c ->
      val spanX = c.maxX - c.minX
      val spanZ = c.maxZ - c.minZ
      val clampedMinY = max(c.minY, floorY)
      val clampedMaxY = min(c.maxY, ceilingY)
      val height = (clampedMaxY - clampedMinY).coerceIn(0.6f, (ceilingY - floorY).coerceAtLeast(1.8f))
      val cyClamped = (clampedMinY + clampedMaxY) * 0.5f
      // Tangent right in XZ plane perpendicular to horizontal inwardNormal.
      val tx = -c.nz
      val tz = c.nx
      // Project bounding box span onto tangentRight axis to get true portal width.
      val width = (abs(tx) * spanX + abs(tz) * spanZ).coerceIn(0.5f, max(roomHalf[0], roomHalf[2]) * 2.2f)
      val area = width * height
      if (area < 0.35f) return@mapNotNull null
      WindowPortal(
        center = floatArrayOf(c.cx, cyClamped, c.cz),
        inwardNormal = floatArrayOf(c.nx, 0f, c.nz),
        tangentRight = floatArrayOf(tx, 0f, tz),
        width = width,
        height = height,
        area = area,
        isSkylight = false,
        isGlazedWindow = true,
      )
    }.toMutableList()

    // Pass B structural perimeter gap scan via exact 36-ray horizontal raycast at probeY.
    val largeHall = max(roomHalf[0], roomHalf[2]) > 14.0f
    val innerOccupied = if (largeHall) BooleanArray(sectorCount) else null
    if (probeTriCount > 0) {
      val sectorStep = (2.0 * PI) / sectorCount
      for (s in 0 until sectorCount) {
        val ang = s * sectorStep
        val rdx = cos(ang).toFloat()
        val rdz = sin(ang).toFloat()
        val outerMaxT = roomRadiusAt(ang) * 1.15f
        val innerMaxT = if (largeHall) min(roomRadiusAt(ang), 15.6f) * 1.12f else outerMaxT
        var closestT = Float.POSITIVE_INFINITY
        for (ti in 0 until probeTriCount) {
          val base = ti * 9
          val tHit = rayIntersectsTriangleHorizT(
            roomCenter[0], probeY, roomCenter[2],
            rdx, rdz,
            probeTriangles[base], probeTriangles[base + 1], probeTriangles[base + 2],
            probeTriangles[base + 3], probeTriangles[base + 4], probeTriangles[base + 5],
            probeTriangles[base + 6], probeTriangles[base + 7], probeTriangles[base + 8],
            0.4f, outerMaxT,
          )
          if (tHit != null && tHit < closestT) {
            closestT = tHit
          }
        }
        wallOccupied[s] = closestT <= outerMaxT
        if (innerOccupied != null) {
          innerOccupied[s] = closestT <= innerMaxT
        }
      }
    }

    fun collectOpenRuns(occupied: BooleanArray, placeRadiusCap: Float, minDistinctDist: Float) {
      if (!occupied.any { it }) return
      val runs = mutableListOf<Pair<Int, Int>>() // (startSector, length)
      val visited = BooleanArray(sectorCount)
      for (start in 0 until sectorCount) {
        if (occupied[start] || visited[start]) continue
        val prev = (start - 1 + sectorCount) % sectorCount
        if (!occupied[prev]) continue
        var len = 0
        while (len < sectorCount && !occupied[(start + len) % sectorCount]) {
          visited[(start + len) % sectorCount] = true
          len++
        }
        if (len in 1..18) {
          runs.add(start to len)
        }
      }
      val sectorStep = (2.0 * PI) / sectorCount
      for ((start, len) in runs.sortedByDescending { it.second }.take(3)) {
        val midAngle = (start + len * 0.5) * sectorStep
        val wx = cos(midAngle).toFloat()
        val wz = sin(midAngle).toFloat()
        val inX = -wx
        val inZ = -wz
        val rad = min(roomRadiusAt(midAngle), placeRadiusCap) * 0.94f
        val px = roomCenter[0] + wx * rad
        val pz = roomCenter[2] + wz * rad
        val duplicatesExisting = wallPortals.any { existing ->
          val dot = existing.inwardNormal[0] * inX + existing.inwardNormal[2] * inZ
          val sep = hypot((existing.center[0] - px).toDouble(), (existing.center[2] - pz).toDouble()).toFloat()
          dot > 0.72f && sep < minDistinctDist
        }
        if (duplicatesExisting) continue
        val py = floorY + (ceilingY - floorY) * 0.54f
        val arcWidth = (len * sectorStep * rad).toFloat().coerceIn(1.8f, max(roomHalf[0], roomHalf[2]) * 1.9f)
        val openHeight = ((ceilingY - floorY) * 0.78f).coerceIn(1.5f, 3.6f)
        wallPortals.add(
          WindowPortal(
            center = floatArrayOf(px, py, pz),
            inwardNormal = floatArrayOf(inX, 0f, inZ),
            tangentRight = floatArrayOf(wz, 0f, -wx),
            width = arcWidth,
            height = openHeight,
            area = arcWidth * openHeight,
            isSkylight = false,
          ),
        )
      }
    }

    // ALWAYS runs alongside Pass A so wide-open sky facades are discovered even alongside glazing.
    collectOpenRuns(wallOccupied, placeRadiusCap = Float.POSITIVE_INFINITY, minDistinctDist = Float.POSITIVE_INFINITY)
    if (innerOccupied != null) {
      collectOpenRuns(innerOccupied, placeRadiusCap = 15.0f, minDistinctDist = 7.5f)
    }

    // Score each wall portal by exact 3D sky visibility (preferring actual wall/roof triangles
    // over coarse exterior AABBs so open windows inside recessed facades never false-clamp to 0.20).
    val scoredWallPortals = wallPortals.map { p ->
      val skyVis = if (structTriCount > 0) {
        computeSkyVisibilityWithTriangles(p, structTriangles, structTriCount)
      } else {
        computeSkyVisibility(p, opaqueObstacles)
      }
      p.copy(skyVisibility = skyVis)
    }.sortedByDescending { portalRankScore(it) }

    // Pass B ceiling skylight detection: localized open cells surrounded by ceiling geometry.
    val skylightPortals = mutableListOf<WindowPortal>()
    val ceilClosedCount = ceilOccupied.count { it }
    val ceilOpenCount = ceilOccupied.size - ceilClosedCount
    if (ceilClosedCount >= 8 && ceilOpenCount in 1..6) {
      val cellW = (ceilHalfX * 2f) / ceilGrid
      val cellD = (ceilHalfZ * 2f) / ceilGrid
      var minCx = ceilGrid; var maxCx = -1
      var minCz = ceilGrid; var maxCz = -1
      var sumX = 0f; var sumZ = 0f
      for (cz in 0 until ceilGrid) {
        for (cx in 0 until ceilGrid) {
          if (!ceilOccupied[cz * ceilGrid + cx]) {
            if (cx < minCx) minCx = cx
            if (cx > maxCx) maxCx = cx
            if (cz < minCz) minCz = cz
            if (cz > maxCz) maxCz = cz
            sumX += (roomCenter[0] - ceilHalfX) + (cx + 0.5f) * cellW
            sumZ += (roomCenter[2] - ceilHalfZ) + (cz + 0.5f) * cellD
          }
        }
      }
      val sx = sumX / ceilOpenCount
      val sz = sumZ / ceilOpenCount
      val sw = ((maxCx - minCx + 1) * cellW).coerceAtLeast(0.6f)
      val sh = ((maxCz - minCz + 1) * cellD).coerceAtLeast(0.6f)
      skylightPortals.add(
        WindowPortal(
          center = floatArrayOf(sx, ceilingY - 0.12f, sz),
          inwardNormal = floatArrayOf(0f, -1f, 0f),
          tangentRight = floatArrayOf(1f, 0f, 0f),
          width = sw,
          height = sh,
          area = sw * sh,
          isSkylight = true,
        ),
      )
    }

    val combined = (scoredWallPortals + skylightPortals).take(maxResults)
    val result = if (combined.isNotEmpty()) {
      combined
    } else {
      val winDirX = cos(fallbackWindowYaw).toFloat()
      val winDirZ = sin(fallbackWindowYaw).toFloat()
      val nx = -winDirX
      val nz = -winDirZ
      val tx = -nz
      val tz = nx
      val width = minOf(max(roomHalf[0], roomHalf[2]) * 0.9f, 4.0f).coerceAtLeast(1.4f)
      val height = (roomHalf[1] * 1.4f).coerceIn(1.6f, 3.2f)
      val fallbackPortal = WindowPortal(
        center = floatArrayOf(
          roomCenter[0] + winDirX * roomHalf[0] * 0.88f,
          roomCenter[1] + roomHalf[1] * 0.22f,
          roomCenter[2] + winDirZ * roomHalf[2] * 0.88f,
        ),
        inwardNormal = floatArrayOf(nx, 0f, nz),
        tangentRight = floatArrayOf(tx, 0f, tz),
        width = width,
        height = height,
        area = width * height,
        isSkylight = false,
      )
      // An enclosed fallback room with zero detected openings cannot safely assume unobstructed outdoor sun.
      listOf(fallbackPortal.copy(skyVisibility = computeSkyVisibility(fallbackPortal, opaqueObstacles).coerceAtMost(0.20f)))
    }

    val skyCount = result.count { it.isSkylight }
    val summary = result.take(2).joinToString(" | ") { pt ->
      val yaw = Math.toDegrees(atan2(-pt.inwardNormal[2].toDouble(), -pt.inwardNormal[0].toDouble())).toInt()
      val tag = if (pt.isSkylight) "sky" else "wall"
      "$tag c=[${"%.1f".format(Locale.US, pt.center[0])},${"%.1f".format(Locale.US, pt.center[1])},${"%.1f".format(Locale.US, pt.center[2])}] " +
        "${"%.1f".format(Locale.US, pt.width)}x${"%.1f".format(Locale.US, pt.height)}m " +
        "yaw=${yaw}° in=[${"%.2f".format(Locale.US, pt.inwardNormal[0])},${"%.2f".format(Locale.US, pt.inwardNormal[2])}] " +
        "skyVis=${"%.2f".format(Locale.US, pt.skyVisibility)}"
    }
    Log.i(
      "LumenSample",
      "WindowPortals detected ${result.size} opening(s) (skylights=$skyCount, obs=${opaqueObstacles.size}): $summary",
    )
    return result
  }

  internal fun portalRankScore(p: WindowPortal): Float {
    val glazingPriority = if (p.isGlazedWindow && p.skyVisibility >= 0.12f) 3.0f else 1.0f
    return p.area * (0.28f + 0.72f * p.skyVisibility) * (0.80f + 0.40f * p.skyVisibility) * glazingPriority
  }

  /**
   * Selects the primary wall portal for directional shadow casting and sun-entry coupling,
   * prioritizing true glazed windows/doors in the occupied floor band over unglazed Pass-B gaps.
   */
  internal fun selectPrimaryWallPortal(
    portals: List<WindowPortal>,
    roomMidY: Float? = null,
    roomHeight: Float? = null,
  ): WindowPortal? {
    val wallPortals = portals.filter { !it.isSkylight }
    if (wallPortals.isEmpty()) return null
    val floorBand = if (roomMidY != null && roomHeight != null) {
      wallPortals.filter {
        it.skyVisibility >= 0.20f && abs(it.center[1] - roomMidY) <= max(roomHeight * 0.85f, 4.5f)
      }
    } else {
      emptyList()
    }
    val pool = floorBand
      .ifEmpty { wallPortals.filter { it.skyVisibility >= 0.20f } }
      .ifEmpty { wallPortals }
    return pool.maxByOrNull { portalRankScore(it) }
  }

  /**
   * Selects a distinct secondary wall portal (different wall orientation or distant room wing)
   * so multi-room or dual-aspect apartments receive directional sky shadows in secondary wings.
   */
  internal fun selectSecondaryWallPortal(
    portals: List<WindowPortal>,
    primary: WindowPortal?,
    roomMidY: Float? = null,
    roomHeight: Float? = null,
  ): WindowPortal? {
    if (primary == null) return null
    val pnx = primary.inwardNormal[0]
    val pnz = primary.inwardNormal[2]
    val candidates = portals.filter { p ->
      if (p === primary || p.isSkylight || p.area < 1.5f || p.skyVisibility < 0.20f) return@filter false
      val floorOk = roomMidY == null || roomHeight == null ||
        abs(p.center[1] - roomMidY) <= max(roomHeight * 0.85f, 4.5f)
      if (!floorOk) return@filter false
      val dot = pnx * p.inwardNormal[0] + pnz * p.inwardNormal[2]
      val dist = hypot(
        (p.center[0] - primary.center[0]).toDouble(),
        (p.center[2] - primary.center[2]).toDouble(),
      ).toFloat()
      dot < 0.45f || dist >= 4.2f
    }
    return candidates.maxByOrNull { portalRankScore(it) }
  }

  internal fun computeSkyVisibilityWithTriangles(
    portal: WindowPortal,
    tris: FloatArray,
    triCount: Int,
  ): Float {
    if (portal.isSkylight) return 1.0f
    val ox = -portal.inwardNormal[0]
    val oz = -portal.inwardNormal[2]
    val tx = portal.tangentRight[0]
    val tz = portal.tangentRight[2]
    val startX = portal.center[0] + ox * 0.28f
    val startY = portal.center[1] + 0.12f
    val startZ = portal.center[2] + oz * 0.28f

    fun firstBlockDistance(yawOffsetDeg: Float, elevDeg: Float): Float {
      val elevRad = Math.toRadians(elevDeg.toDouble())
      val yawRad = Math.toRadians(yawOffsetDeg.toDouble())
      val cosE = cos(elevRad).toFloat()
      val sinE = sin(elevRad).toFloat()
      val cosY = cos(yawRad).toFloat()
      val sinY = sin(yawRad).toFloat()
      val horizX = ox * cosY + tx * sinY
      val horizZ = oz * cosY + tz * sinY
      val dx = horizX * cosE
      val dy = sinE
      val dz = horizZ * cosE
      var closest = Float.POSITIVE_INFINITY
      for (ti in 0 until triCount) {
        val base = ti * 9
        val tHit = rayIntersectsTriangle3D(
          startX, startY, startZ,
          dx, dy, dz,
          tris[base], tris[base + 1], tris[base + 2],
          tris[base + 3], tris[base + 4], tris[base + 5],
          tris[base + 6], tris[base + 7], tris[base + 8],
          0.35f, 90.0f,
        )
        if (tHit != null && tHit < closest) closest = tHit
      }
      return closest
    }

    val zenithElevations = floatArrayOf(20f, 38f, 56f)
    var zenithSum = 0f
    for (deg in zenithElevations) {
      if (!firstBlockDistance(0f, deg).isFinite()) zenithSum += 1f
    }
    val zenithVis = zenithSum / zenithElevations.size

    val horizonRays = arrayOf(
      0f to 4f,
      0f to 12f,
      -30f to 8f,
      30f to 8f,
    )
    var horizonSum = 0f
    for ((yawOff, elev) in horizonRays) {
      val hitDist = firstBlockDistance(yawOff, elev)
      horizonSum += when {
        !hitDist.isFinite() -> 1.0f
        hitDist >= 12.0f -> 0.80f
        hitDist >= 4.5f -> 0.55f
        else -> 0f
      }
    }
    val horizonVis = horizonSum / horizonRays.size
    return (horizonVis * 0.58f + zenithVis * 0.42f).coerceIn(0.20f, 1.0f)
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

  internal fun computeSkyVisibility(
    portal: WindowPortal,
    obstacles: List<FloatArray>,
  ): Float {
    if (portal.isSkylight) return 1.0f
    val ox = -portal.inwardNormal[0]
    val oz = -portal.inwardNormal[2]
    val tx = portal.tangentRight[0]
    val tz = portal.tangentRight[2]
    val startX = portal.center[0] + ox * 0.55f
    val startY = portal.center[1] + 0.15f
    val startZ = portal.center[2] + oz * 0.55f

    fun firstBlockDistance(yawOffsetDeg: Float, elevDeg: Float): Float {
      val elevRad = Math.toRadians(elevDeg.toDouble())
      val yawRad = Math.toRadians(yawOffsetDeg.toDouble())
      val cosE = cos(elevRad).toFloat()
      val sinE = sin(elevRad).toFloat()
      val cosY = cos(yawRad).toFloat()
      val sinY = sin(yawRad).toFloat()
      val horizX = ox * cosY + tx * sinY
      val horizZ = oz * cosY + tz * sinY
      val dx = horizX * cosE
      val dy = sinE
      val dz = horizZ * cosE
      var closest = Float.POSITIVE_INFINITY
      for (box in obstacles) {
        val containsStart = startX in box[0]..box[3] && startY in box[1]..box[4] && startZ in box[2]..box[5]
        // Only skip a self-wall box at the portal opening itself; keep overhead roof/overhang slabs active.
        val isOwnWallSlice = containsStart && box[4] <= portal.center[1] + portal.height * 0.65f
        if (isOwnWallSlice) continue
        val tHit = rayAabbHitT(startX, startY, startZ, dx, dy, dz, box, 0.35f, 90.0f)
        if (tHit != null && tHit < closest) closest = tHit
      }
      return closest
    }

    // 1. Direct zenith/overhead sky visibility (blocked by balconies, soffits, and roof overhangs).
    val zenithElevations = floatArrayOf(20f, 38f, 56f)
    var zenithSum = 0f
    for (deg in zenithElevations) {
      if (!firstBlockDistance(0f, deg).isFinite()) zenithSum += 1f
    }
    val zenithVis = zenithSum / zenithElevations.size

    // 2. Diffuse terrace/courtyard horizon visibility: even under a covered porch/overhang,
    // unobstructed horizon & lateral daylight past >= 4.5m still floods the glass aperture.
    val horizonRays = arrayOf(
      0f to 4f,
      0f to 12f,
      -30f to 8f,
      30f to 8f,
    )
    var horizonSum = 0f
    for ((yawOff, elev) in horizonRays) {
      val hitDist = firstBlockDistance(yawOff, elev)
      horizonSum += when {
        !hitDist.isFinite() -> 1.0f
        hitDist >= 12.0f -> 0.80f
        hitDist >= 4.5f -> 0.55f
        else -> 0f
      }
    }
    val horizonVis = horizonSum / horizonRays.size
    return (horizonVis * 0.58f + zenithVis * 0.42f).coerceIn(0.20f, 1.0f)
  }

  private fun rayAabbHitT(
    ox: Float, oy: Float, oz: Float,
    dx: Float, dy: Float, dz: Float,
    box: FloatArray,
    tMinLimit: Float,
    tMaxLimit: Float,
  ): Float? {
    var tMin = tMinLimit
    var tMax = tMaxLimit
    val origins = floatArrayOf(ox, oy, oz)
    val dirs = floatArrayOf(dx, dy, dz)
    for (axis in 0..2) {
      val d = dirs[axis]
      val o = origins[axis]
      val lo = box[axis]
      val hi = box[axis + 3]
      if (abs(d) < 1e-6f) {
        if (o < lo || o > hi) return null
      } else {
        val inv = 1f / d
        var t1 = (lo - o) * inv
        var t2 = (hi - o) * inv
        if (t1 > t2) { val tmp = t1; t1 = t2; t2 = tmp }
        tMin = max(tMin, t1)
        tMax = min(tMax, t2)
        if (tMin > tMax) return null
      }
    }
    return tMin
  }

  private fun rayIntersectsTriangleHorizT(
    rox: Float, roy: Float, roz: Float,
    rdx: Float, rdz: Float,
    v0x: Float, v0y: Float, v0z: Float,
    v1x: Float, v1y: Float, v1z: Float,
    v2x: Float, v2y: Float, v2z: Float,
    minT: Float,
    maxT: Float,
  ): Float? {
    val e1x = v1x - v0x; val e1y = v1y - v0y; val e1z = v1z - v0z
    val e2x = v2x - v0x; val e2y = v2y - v0y; val e2z = v2z - v0z
    // rd = (rdx, 0, rdz), h = rd x e2
    val hx = -rdz * e2y
    val hy = rdz * e2x - rdx * e2z
    val hz = rdx * e2y
    val a = e1x * hx + e1y * hy + e1z * hz
    if (abs(a) < 1e-6f) return null
    val f = 1f / a
    val sx = rox - v0x; val sy = roy - v0y; val sz = roz - v0z
    val u = f * (sx * hx + sy * hy + sz * hz)
    if (u < 0f || u > 1f) return null
    val qx = sy * e1z - sz * e1y
    val qy = sz * e1x - sx * e1z
    val qz = sx * e1y - sy * e1x
    val v = f * (rdx * qx + rdz * qz)
    if (v < 0f || u + v > 1f) return null
    val t = f * (e2x * qx + e2y * qy + e2z * qz)
    return if (t in minT..maxT) t else null
  }
}
