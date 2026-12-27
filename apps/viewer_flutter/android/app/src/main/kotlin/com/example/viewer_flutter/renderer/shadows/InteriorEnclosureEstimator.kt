package com.example.viewer_flutter.renderer.shadows

import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.Material
import kotlin.math.max
import kotlin.math.min

/**
 * Estimates whether the camera in an exterior architectural scene has moved inside
 * an enclosed room (roof/ceiling slab overhead + surrounding walls) so sunlight
 * shadow bias tightens and outdoor sky IBL attenuates instead of flooding closed rooms.
 */
internal class InteriorEnclosureEstimator {
  private var cachedAssetRef: TexturedGltfAsset? = null
  private var solidAabbs: FloatArray = FloatArray(0) // [minX, minY, minZ, maxX, maxY, maxZ] * N
  private var aabbCount: Int = 0
  private var lastCamX = Float.NaN
  private var lastCamY = Float.NaN
  private var lastCamZ = Float.NaN
  private var lastEnclosure = 0f

  fun reset() {
    cachedAssetRef = null
    solidAabbs = FloatArray(0)
    aabbCount = 0
    lastCamX = Float.NaN
    lastEnclosure = 0f
  }

  fun evaluate(
    engine: Engine,
    asset: TexturedGltfAsset,
    camX: Float,
    camY: Float,
    camZ: Float,
  ): Float {
    if (cachedAssetRef !== asset) {
      buildCache(engine, asset)
      cachedAssetRef = asset
      lastCamX = Float.NaN
    }
    if (aabbCount == 0) return 0f

    if (lastCamX.isFinite()) {
      val dx = camX - lastCamX
      val dy = camY - lastCamY
      val dz = camZ - lastCamZ
      if (dx * dx + dy * dy + dz * dz < 0.09f) return lastEnclosure
    }
    lastCamX = camX; lastCamY = camY; lastCamZ = camZ

    var hasOverhead = false
    var hitPosX = false
    var hitNegX = false
    var hitPosZ = false
    var hitNegZ = false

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

      // Roof/floor slab overhead
      if (!hasOverhead &&
        mnY >= camY + 0.12f && mnY <= roofMaxY &&
        camX >= mnX + 0.08f && camX <= mxX - 0.08f &&
        camZ >= mnZ + 0.08f && camZ <= mxZ - 0.08f &&
        (mxX - mnX) >= 1.2f && (mxZ - mnZ) >= 1.2f
      ) {
        hasOverhead = true
      }

      // Vertical wall/partition checks at camera band
      if (mxY >= wallCheckMinY && mnY <= wallCheckMaxY && (mxY - mnY) >= 1.1f) {
        if (camZ >= mnZ - 0.25f && camZ <= mxZ + 0.25f) {
          if (!hitPosX && mnX >= camX + 0.05f && mnX <= camX + maxWallDist) hitPosX = true
          if (!hitNegX && mxX <= camX - 0.05f && mxX >= camX - maxWallDist) hitNegX = true
        }
        if (camX >= mnX - 0.25f && camX <= mxX + 0.25f) {
          if (!hitPosZ && mnZ >= camZ + 0.05f && mnZ <= camZ + maxWallDist) hitPosZ = true
          if (!hitNegZ && mxZ <= camZ - 0.05f && mxZ >= camZ - maxWallDist) hitNegZ = true
        }
      }
      if (hasOverhead && hitPosX && hitNegX && hitPosZ && hitNegZ) break
    }

    val wallHits = (if (hitPosX) 1 else 0) + (if (hitNegX) 1 else 0) +
      (if (hitPosZ) 1 else 0) + (if (hitNegZ) 1 else 0)
    val enclosure = if (!hasOverhead || wallHits < 2) {
      0f
    } else {
      ((wallHits - 1) / 3f).coerceIn(0.35f, 1.0f)
    }
    lastEnclosure = enclosure
    return enclosure
  }

  private fun buildCache(engine: Engine, asset: TexturedGltfAsset) {
    val entities = asset.filamentAsset.renderableEntities
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xf = FloatArray(16)
    val tmp = FloatArray(entities.size * 6)
    var count = 0

    for (entity in entities) {
      val inst = rm.getInstance(entity)
      if (inst == 0 || rm.getPrimitiveCount(inst) == 0) continue
      val eName = asset.nameOf(entity).lowercase()
      if (eName.contains("glass") || eName.contains("glaz") || eName.contains("oyna") ||
        eName.contains("water") || eName.contains("sky")
      ) {
        continue
      }
      var anyOpaque = false
      for (p in 0 until rm.getPrimitiveCount(inst)) {
        val mat = rm.getMaterialInstanceAt(inst, p)
        if (mat.material.blendingMode == Material.BlendingMode.OPAQUE) {
          anyOpaque = true
          break
        }
      }
      if (!anyOpaque) continue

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
      if (max(sxSpan, max(sySpan, szSpan)) < 0.85f) continue
      val off = count * 6
      tmp[off] = mnX; tmp[off + 1] = mnY; tmp[off + 2] = mnZ
      tmp[off + 3] = mxX; tmp[off + 4] = mxY; tmp[off + 5] = mxZ
      count++
    }
    solidAabbs = tmp.copyOf(count * 6)
    aabbCount = count
  }
}
