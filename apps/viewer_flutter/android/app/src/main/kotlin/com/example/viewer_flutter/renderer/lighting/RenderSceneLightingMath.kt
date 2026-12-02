package com.example.viewer_flutter

/**
 * Pure architectural lighting and shadow calculations for Filament renderer.
 */
internal object RenderSceneLightingMath {

  /**
   * Performance optimization: ONLY major architectural/structural elements cast shadows.
   * Small fixtures, furniture, entourage, openings, and planting are excluded from the shadow depth pass.
   */
  fun isShadowCasterKind(kind: String): Boolean {
    val norm = normalizeKind(kind)
    return norm == "wall" || norm == "roof" || norm == "floor" || norm == "slab" ||
      norm == "column" || norm == "beam" || norm == "stair" || norm == "ceiling"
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
    // Section view architectural key light: shine from front-left-top THROUGH
    // the cut plane into the interior so cut spaces get 3-value Revit relief
    // and diagonal cast shadows instead of flat back-lit silhouettes.
    if (mode == "section" && sectionSunCutThrough) {
      val sectionYaw = orbitYawRadians + Math.toRadians(36.0)
      val altRad = Math.toRadians(altitudeDegrees.coerceIn(28.0, 56.0))
      val horiz = kotlin.math.cos(altRad)
      val sunX = -kotlin.math.cos(sectionYaw) * horiz
      val sunY = -kotlin.math.sin(altRad)
      val sunZ = -kotlin.math.sin(sectionYaw) * horiz
      val len = kotlin.math.sqrt(sunX * sunX + sunY * sunY + sunZ * sunZ).coerceAtLeast(1e-6)
      return floatArrayOf((sunX / len).toFloat(), (sunY / len).toFloat(), (sunZ / len).toFloat())
    }
    // Derived from unified Azimuth / Altitude sun settings across 3D and Elevations.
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
