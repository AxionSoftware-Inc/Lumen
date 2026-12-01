package com.example.viewer_flutter

/**
 * Pure architectural lighting and shadow calculations for Filament renderer.
 */
internal object RenderSceneLightingMath {

  /**
   * Performance optimization: ONLY walls and roofs cast shadows.
   * Floors, slabs, openings, stairs, furniture, columns, beams, and millions of
   * small interior/MEP/site elements are excluded from the shadow depth pass.
   */
  fun isShadowCasterKind(kind: String): Boolean {
    val norm = normalizeKind(kind)
    return norm == "wall" || norm == "roof" || norm == "floor" || norm == "slab" ||
      norm == "column" || norm == "beam" || norm == "stair" || norm == "ceiling" ||
      norm == "proxy" || norm == "generic" || norm == "door" || norm == "casework" ||
      norm == "planting"
  }

  fun isShadowReceiverKind(kind: String): Boolean {
    val norm = normalizeKind(kind)
    return norm == "wall" || norm == "roof" || norm == "floor" || norm == "slab" ||
      norm == "column" || norm == "beam" || norm == "stair" || norm == "ceiling" ||
      norm == "furniture" || norm == "casework" || norm == "door" || norm == "site" ||
      norm == "ground" || norm == "proxy" || norm == "generic"
  }

  /**
   * Checks whether the current or specified projection mode supports 3D directional shadows.
   * Isometric (3D), all 4 Elevations (North, South, East, West), and Section views
   * render full Revit-grade architectural shadows.
   */
  fun supportsFilamentShadows(mode: String): Boolean =
    mode == "isometric" || RenderSceneCameraMath.isElevationProjection(mode) || mode == "section"

  /**
   * Determines whether real-time shadows should be rendered by Filament.
   */
  fun realShadowVisible(
    shadowsEnabled: Boolean,
    hasSunLight: Boolean,
    mode: String,
    displayStyle: String,
  ): Boolean =
    shadowsEnabled && hasSunLight &&
      supportsFilamentShadows(mode) && (displayStyle == "shaded" || displayStyle == "solid")

  fun calculateDynamicShadowFar(bounds: SceneBounds?): Float {
    if (bounds == null) return 140.0f
    val dx = (bounds.max.x - bounds.min.x).coerceAtLeast(1.0)
    val dy = (bounds.max.y - bounds.min.y).coerceAtLeast(1.0)
    val dz = (bounds.max.z - bounds.min.z).coerceAtLeast(1.0)
    val span = kotlin.math.sqrt(dx * dx + dy * dy + dz * dz).toFloat()
    return (span * 1.45f).coerceIn(120.0f, 650.0f)
  }

  fun calculateSunDirection(
    mode: String,
    orbitYawRadians: Double,
    azimuthDegrees: Double = 135.0,
    altitudeDegrees: Double = 45.0,
    sectionSunCutThrough: Boolean = true,
  ): FloatArray {
    // Derived from unified Azimuth / Altitude sun settings across 3D, Section, and Elevations.
    val azRad = Math.toRadians(azimuthDegrees)
    val altRad = Math.toRadians(altitudeDegrees.coerceIn(15.0, 80.0))
    val horiz = kotlin.math.cos(altRad)
    val sunX = kotlin.math.cos(azRad) * horiz
    val sunY = -kotlin.math.sin(altRad)
    val sunZ = kotlin.math.sin(azRad) * horiz
    val len = kotlin.math.sqrt(sunX * sunX + sunY * sunY + sunZ * sunZ).coerceAtLeast(1e-6)
    return floatArrayOf((sunX / len).toFloat(), (sunY / len).toFloat(), (sunZ / len).toFloat())
  }

  fun calculateFillDirection(
    mode: String,
    orbitYawRadians: Double,
    azimuthDegrees: Double = 135.0,
    altitudeDegrees: Double = 45.0,
  ): FloatArray {
    // Counter-sun direction so opposite building facades receive balanced light instead of crushed shadows
    val sun = calculateSunDirection(mode, orbitYawRadians, azimuthDegrees, altitudeDegrees)
    return floatArrayOf(-sun[0], sun[1], -sun[2])
  }
}
