package com.example.viewer_flutter.renderer.lighting

import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import java.util.Locale
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset

/**
 * Detects interior window/glazing openings in 3D world space (center, inward normal,
 * tangent width vector, width, height, and surface area) so Window Area Portals and
 * spatial GI solvers inject diffuse sky energy across the true physical window plane.
 */
internal object InteriorWindowPortalDetector {
  data class WindowPortal(
    val center: FloatArray,
    val inwardNormal: FloatArray,
    val tangentRight: FloatArray,
    val width: Float,
    val height: Float,
    val area: Float,
  )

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

  fun detect(
    engine: Engine,
    asset: TexturedGltfAsset,
    roomCenter: FloatArray,
    roomHalf: FloatArray,
    fallbackWindowYaw: Double,
  ): List<WindowPortal> {
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xform = FloatArray(16)
    val candidates = mutableListOf<Candidate>()

    for (entity in asset.renderableEntities) {
      val rInst = rm.getInstance(entity)
      if (rInst == 0) continue
      val nodeName = asset.nameOf(entity).lowercase(Locale.ROOT)
      var score = 0f
      if (primaryKeywords.any { nodeName.contains(it) }) {
        score = 2.0f
      } else if (secondaryKeywords.any { nodeName.contains(it) }) {
        score = 0.8f
      }
      val primCount = rm.getPrimitiveCount(rInst)
      for (p in 0 until primCount) {
        val matName = rm.getMaterialInstanceAt(rInst, p).name.orEmpty().lowercase(Locale.ROOT)
        if (primaryKeywords.any { matName.contains(it) }) {
          score = max(score, 2.5f)
        } else if (secondaryKeywords.any { matName.contains(it) }) {
          score = max(score, 0.9f)
        }
      }
      if (score <= 0f) continue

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
      if (height < 0.45f || max(spanX, spanZ) < 0.35f) continue

      val cx = (wMinX + wMaxX) * 0.5f
      val cy = (wMinY + wMaxY) * 0.5f
      val cz = (wMinZ + wMaxZ) * 0.5f
      val dx = cx - roomCenter[0]
      val dz = cz - roomCenter[2]
      val dist = hypot(dx.toDouble(), dz.toDouble()).toFloat()
      if (dist < 0.25f) continue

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
        dot > 0.85f && normalOffset < 0.75f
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

    val portals = merged.mapNotNull { c ->
      val spanX = c.maxX - c.minX
      val spanZ = c.maxZ - c.minZ
      val height = (c.maxY - c.minY).coerceIn(0.6f, roomHalf[1] * 2.2f)
      // Tangent right in XZ plane perpendicular to horizontal inwardNormal.
      val tx = -c.nz
      val tz = c.nx
      // Project bounding box span onto tangentRight axis to get true portal width.
      val width = (abs(tx) * spanX + abs(tz) * spanZ).coerceIn(0.5f, max(roomHalf[0], roomHalf[2]) * 2.2f)
      val area = width * height
      if (area < 0.35f) return@mapNotNull null
      WindowPortal(
        center = floatArrayOf(c.cx, c.cy, c.cz),
        inwardNormal = floatArrayOf(c.nx, 0f, c.nz),
        tangentRight = floatArrayOf(tx, 0f, tz),
        width = width,
        height = height,
        area = area,
      )
    }.sortedByDescending { it.area }.take(2)

    val result = if (portals.isNotEmpty()) {
      portals
    } else {
      val winDirX = cos(fallbackWindowYaw).toFloat()
      val winDirZ = sin(fallbackWindowYaw).toFloat()
      val nx = -winDirX
      val nz = -winDirZ
      val tx = -nz
      val tz = nx
      val width = minOf(max(roomHalf[0], roomHalf[2]) * 0.9f, 4.0f).coerceAtLeast(1.4f)
      val height = (roomHalf[1] * 1.4f).coerceIn(1.6f, 3.2f)
      listOf(
        WindowPortal(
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
        ),
      )
    }

    val p = result.first()
    val angleDeg = Math.toDegrees(atan2(-p.inwardNormal[2].toDouble(), -p.inwardNormal[0].toDouble())).toInt()
    Log.i(
      "LumenSample",
      "WindowPortals detected ${result.size} opening(s) " +
        "(primary ${"%.1f".format(Locale.US, p.width)}x${"%.1f".format(Locale.US, p.height)}m, " +
        "yaw=${angleDeg}°, inward=[${"%.2f".format(Locale.US, p.inwardNormal[0])}, " +
        "${"%.2f".format(Locale.US, p.inwardNormal[2])}])",
    )
    return result
  }
}
