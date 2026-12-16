package com.example.viewer_flutter.renderer.shadows

import com.google.android.filament.Box
import com.google.android.filament.Engine
import kotlin.math.sqrt

/**
 * Classifies renderables as transparent daylight passthrough, minor interior props
 * (culled from dynamic directional shadow map generation below 6cm), or major
 * shadow casters so small tabletop items cast crisp shadows while micro dust stays fast.
 */
internal object ShadowCasterLodPolicy {
  data class Decision(
    val transparentSkipped: Boolean,
    val majorCaster: Boolean,
    val minorCaster: Boolean,
  )

  fun applyToRenderable(
    engine: Engine,
    entity: Int,
    instance: Int,
    isExterior: Boolean,
    glazingOnly: Boolean,
    passWindowLight: Boolean,
    minorCutoff: Float = 0.06f,
    scratchBox: Box,
    scratchWorld: FloatArray,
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
    if (isExterior) {
      manager.setCastShadows(instance, true)
      return Decision(transparentSkipped = false, majorCaster = true, minorCaster = false)
    }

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
    return if (maxDim > 0f && maxDim < minorCutoff) {
      manager.setCastShadows(instance, false)
      Decision(transparentSkipped = false, majorCaster = false, minorCaster = true)
    } else {
      manager.setCastShadows(instance, true)
      Decision(transparentSkipped = false, majorCaster = true, minorCaster = false)
    }
  }
}
