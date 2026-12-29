package com.example.viewer_flutter.renderer.shadows

import com.google.android.filament.Box
import com.google.android.filament.Engine
import kotlin.math.sqrt

/**
 * Classifies renderables as transparent daylight passthrough, minor interior props
 * (culled from dynamic directional shadow map generation below 14cm), or major
 * shadow casters so furniture/books/vases cast shadows while tiny cutlery uses SSCT.
 */
internal object ShadowCasterLodPolicy {
  data class Decision(
    val transparentSkipped: Boolean,
    val majorCaster: Boolean,
    val minorCaster: Boolean,
  )

  fun isDetachedExteriorBackdrop(
    minX: Float,
    maxX: Float,
    minZ: Float,
    maxZ: Float,
    envelope: Box,
    margin: Float = 12.0f,
  ): Boolean {
    val bx = envelope.halfExtent[0] + margin
    val bz = envelope.halfExtent[2] + margin
    return maxX < envelope.center[0] - bx ||
      minX > envelope.center[0] + bx ||
      maxZ < envelope.center[2] - bz ||
      minZ > envelope.center[2] + bz
  }

  fun applyToRenderable(
    engine: Engine,
    entity: Int,
    instance: Int,
    isExterior: Boolean,
    glazingOnly: Boolean,
    passWindowLight: Boolean,
    minorCutoff: Float = 0.28f,
    exteriorMinorCutoff: Float = 0.35f,
    scratchBox: Box,
    scratchWorld: FloatArray,
    interiorEnvelope: Box? = null,
    backdropMargin: Float = 12.0f,
  ): Decision {
    val manager = engine.renderableManager
    if (glazingOnly || passWindowLight) {
      val skipped = if (manager.isShadowCaster(instance)) {
        manager.setCastShadows(instance, false)
        true
      } else {
        false
      }
      return Decision(transparentSkipped = skipped, majorCaster = false, minorCaster = false)
    }

    manager.setReceiveShadows(instance, true)
    val cutoff = if (isExterior) exteriorMinorCutoff else minorCutoff

    manager.getAxisAlignedBoundingBox(instance, scratchBox)
    val tm = engine.transformManager
    val tInst = tm.getInstance(entity)
    val maxDim = if (tInst != 0) {
      tm.getWorldTransform(tInst, scratchWorld)
      val sx = sqrt(scratchWorld[0] * scratchWorld[0] + scratchWorld[1] * scratchWorld[1] + scratchWorld[2] * scratchWorld[2])
      val sy = sqrt(scratchWorld[4] * scratchWorld[4] + scratchWorld[5] * scratchWorld[5] + scratchWorld[6] * scratchWorld[6])
      val sz = sqrt(scratchWorld[8] * scratchWorld[8] + scratchWorld[9] * scratchWorld[9] + scratchWorld[10] * scratchWorld[10])
      maxOf(scratchBox.halfExtent[0] * sx, scratchBox.halfExtent[1] * sy, scratchBox.halfExtent[2] * sz) * 2f
    } else {
      maxOf(scratchBox.halfExtent[0], scratchBox.halfExtent[1], scratchBox.halfExtent[2]) * 2f
    }
    if (!isExterior && interiorEnvelope != null) {
      val c = scratchBox.center
      val h = scratchBox.halfExtent
      var wMinX = Float.POSITIVE_INFINITY
      var wMaxX = Float.NEGATIVE_INFINITY
      var wMinZ = Float.POSITIVE_INFINITY
      var wMaxZ = Float.NEGATIVE_INFINITY
      if (tInst != 0) {
        for (sx in -1..1 step 2) for (sy in -1..1 step 2) for (sz in -1..1 step 2) {
          val px = c[0] + h[0] * sx
          val py = c[1] + h[1] * sy
          val pz = c[2] + h[2] * sz
          val wx = scratchWorld[0] * px + scratchWorld[4] * py + scratchWorld[8] * pz + scratchWorld[12]
          val wz = scratchWorld[2] * px + scratchWorld[6] * py + scratchWorld[10] * pz + scratchWorld[14]
          if (wx < wMinX) wMinX = wx
          if (wx > wMaxX) wMaxX = wx
          if (wz < wMinZ) wMinZ = wz
          if (wz > wMaxZ) wMaxZ = wz
        }
      } else {
        wMinX = c[0] - h[0]; wMaxX = c[0] + h[0]
        wMinZ = c[2] - h[2]; wMaxZ = c[2] + h[2]
      }
      if (isDetachedExteriorBackdrop(wMinX, wMaxX, wMinZ, wMaxZ, interiorEnvelope, backdropMargin)) {
        manager.setCastShadows(instance, false)
        return Decision(transparentSkipped = true, majorCaster = false, minorCaster = false)
      }
    }
    return if (maxDim > 0f && maxDim < cutoff) {
      manager.setCastShadows(instance, false)
      Decision(transparentSkipped = false, majorCaster = false, minorCaster = true)
    } else {
      manager.setCastShadows(instance, true)
      Decision(transparentSkipped = false, majorCaster = true, minorCaster = false)
    }
  }
}
