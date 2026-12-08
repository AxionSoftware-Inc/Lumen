package com.example.viewer_flutter

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Universal 3D orbit, zoom-to-pivot, and picking policy shared across all
 * disciplines (architecture, structure, MEP, analysis) and scene backends
 * (compatibility scenes, native BIM cache, and authored models).
 */
internal object ViewportOrbitPolicy {
  const val MIN_PITCH_RADIANS: Double = -1.53588974175501 // -88 deg
  const val MAX_PITCH_RADIANS: Double = 1.53588974175501  // +88 deg

  fun clampPitchRadians(pitchRadians: Double): Double =
    pitchRadians.coerceIn(MIN_PITCH_RADIANS, MAX_PITCH_RADIANS)

  fun pickableKinds(activeDiscipline: String, visibleKinds: Set<String>): Set<String> {
    return when (activeDiscipline.trim().lowercase()) {
      "mep" -> visibleKinds
        .filter { it == "proxy" || it == "pipe" || it == "duct" || it == "cable_tray" || it == "mep_equipment" }
        .toSet()
        .ifEmpty { visibleKinds }
      "structure" -> visibleKinds
        .filter {
          it == "column" || it == "beam" || it == "slab" || it == "wall" ||
            it == "foundation" || it == "structuralcolumn" || it == "structuralframing" ||
            it == "structuralfoundation" || it == "proxy"
        }
        .toSet()
        .ifEmpty { visibleKinds }
      else -> visibleKinds
    }
  }

  fun shouldPushCenterDuringZoom(
    scale: Double,
    selectedIds: Set<Long>,
    nextDistance: Double,
    currentDistance: Double,
  ): Boolean {
    // Keep orbitCenter pinned to the selected/target object when zooming in
    // instead of pushing the pivot past the object into empty space.
    return false
  }

  fun resolveTargetCenterFilament(
    selectedIds: Set<Long>,
    selectionOverlay: NativeSelectionOverlay,
    nativeBimCache: NativeBimCacheBridge.NativeBimCache?,
    screenX: Float,
    screenY: Float,
    surfaceWidth: Int,
    surfaceHeight: Int,
    displayDensity: Float,
    findElementIdAt: (Float, Float) -> Long?,
    toFilamentPoint: (ScenePoint) -> ScenePoint,
  ): ScenePoint? {
    fun centerOf(bounds: SceneBounds): ScenePoint = ScenePoint(
      (bounds.min.x + bounds.max.x) * 0.5,
      (bounds.min.y + bounds.max.y) * 0.5,
      (bounds.min.z + bounds.max.z) * 0.5,
    )

    if (selectedIds.isNotEmpty()) {
      // NativeSelectionOverlay stores bounds already converted to Filament (Y-up) space.
      selectionOverlay.boundsForSelection(selectedIds)?.let { return centerOf(it) }
      // NativeBimCache stores sourceBounds in Z-up scene space.
      return nativeBimCache?.boundsForSelection(selectedIds)?.let { toFilamentPoint(centerOf(it)) }
    }
    val cx = surfaceWidth * 0.5f
    val cy = surfaceHeight * 0.5f
    val step = 36f * displayDensity
    val hitId = findElementIdAt(screenX, screenY)
      ?: if (surfaceWidth > 0 && surfaceHeight > 0) {
        findElementIdAt(cx, cy)
          ?: findElementIdAt(cx - step, cy)
          ?: findElementIdAt(cx + step, cy)
          ?: findElementIdAt(cx, cy - step)
          ?: findElementIdAt(cx, cy + step)
      } else {
        null
      }
    val hitSet = hitId?.let(::setOf) ?: return null
    selectionOverlay.boundsForSelection(hitSet)?.let { return centerOf(it) }
    return nativeBimCache?.boundsForSelection(hitSet)?.let { toFilamentPoint(centerOf(it)) }
  }

  data class ReanchoredOrbit(
    val orbitCenter: ScenePoint,
    val orbitDistance: Double,
    val orbitYawRadians: Double,
    val orbitPitchRadians: Double,
  )

  fun computeReanchoredOrbit(
    targetCenter: ScenePoint,
    hasExplicitSelection: Boolean,
    orbitProjectionStyle: String,
    currentCenter: ScenePoint,
    currentDistance: Double,
    currentYawRadians: Double,
    currentPitchRadians: Double,
    minimumOrbitDistance: Double,
  ): ReanchoredOrbit? {

    if (orbitProjectionStyle == "orthographic") {
      return ReanchoredOrbit(
        orbitCenter = targetCenter,
        orbitDistance = currentDistance,
        orbitYawRadians = currentYawRadians,
        orbitPitchRadians = currentPitchRadians,
      )
    }

    val cosPitch = cos(currentPitchRadians)
    val fwdX = -cosPitch * cos(currentYawRadians)
    val fwdZ = -cosPitch * sin(currentYawRadians)
    val fwdY = -sin(currentPitchRadians)
    val eyeX = currentCenter.x - fwdX * currentDistance
    val eyeY = currentCenter.y - fwdY * currentDistance
    val eyeZ = currentCenter.z - fwdZ * currentDistance

    val toTargetX = targetCenter.x - eyeX
    val toTargetY = targetCenter.y - eyeY
    val toTargetZ = targetCenter.z - eyeZ
    val forwardDot = toTargetX * fwdX + toTargetY * fwdY + toTargetZ * fwdZ
    if (forwardDot <= 0.05) {
      return null
    }

    val dx = eyeX - targetCenter.x
    val dy = eyeY - targetCenter.y
    val dz = eyeZ - targetCenter.z
    val newDist = sqrt(dx * dx + dy * dy + dz * dz)
    if (!newDist.isFinite() || newDist < minimumOrbitDistance) return null
    if (!hasExplicitSelection && (forwardDot / newDist) < 0.35) return null

    val horiz = hypot(dx, dz)
    val newPitch = clampPitchRadians(atan2(dy, horiz))
    val newYaw = atan2(dz, dx)
    return ReanchoredOrbit(
      orbitCenter = targetCenter,
      orbitDistance = newDist,
      orbitYawRadians = newYaw,
      orbitPitchRadians = newPitch,
    )
  }
}
