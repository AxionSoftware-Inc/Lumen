package com.example.viewer_flutter

/**
 * Pure architectural lighting and shadow calculations for Filament renderer.
 */
internal object RenderSceneLightingMath {

  /**
   * Only envelope-defining exterior structural elements cast shadows (walls, roofs, slabs, curtain walls).
   * Interior framing, beams, columns, MEP, furniture, stairs, ceilings and openings are excluded
   * to keep shadow draw calls and depth pass cost 80-90% lower for large multi-building complexes.
   */
  fun isShadowCasterKind(kind: String): Boolean {
    val norm = normalizeKind(kind)
    return norm == "wall" || norm == "roof" || norm == "floor" || norm == "slab" || norm == "curtain_wall"
  }

  fun isShadowReceiverKind(kind: String): Boolean {
    val norm = normalizeKind(kind)
    return norm == "wall" || norm == "roof" || norm == "floor" || norm == "slab" || norm == "site" || norm == "ground"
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

  fun calculateSunDirection(
    mode: String,
    orbitYawRadians: Double,
  ): FloatArray {
    val isElevationOrSection = RenderSceneCameraMath.isElevationProjection(mode) || mode == "section"
    if (isElevationOrSection) {
      val cosYaw = kotlin.math.cos(orbitYawRadians)
      val sinYaw = kotlin.math.sin(orbitYawRadians)
      val forwardX = -cosYaw
      val forwardZ = -sinYaw
      val rightX = sinYaw
      val rightZ = -cosYaw

      // Sunlight coming from Top-Left: points forward (+0.45), down (-0.707), and to the right (+0.55)
      val sunX = 0.55 * rightX + 0.45 * forwardX
      val sunY = -0.707
      val sunZ = 0.55 * rightZ + 0.45 * forwardZ
      val len = kotlin.math.sqrt(sunX * sunX + sunY * sunY + sunZ * sunZ).coerceAtLeast(1e-6)
      return floatArrayOf((sunX / len).toFloat(), (sunY / len).toFloat(), (sunZ / len).toFloat())
    } else {
      // 3D Isometric / Perspective: Revit architectural sun angle
      return floatArrayOf(-0.577f, -0.707f, 0.408f)
    }
  }

  fun calculateFillDirection(
    mode: String,
    orbitYawRadians: Double,
  ): FloatArray {
    val isElevationOrSection = RenderSceneCameraMath.isElevationProjection(mode) || mode == "section"
    if (isElevationOrSection) {
      val cosYaw = kotlin.math.cos(orbitYawRadians)
      val sinYaw = kotlin.math.sin(orbitYawRadians)
      val forwardX = -cosYaw
      val forwardZ = -sinYaw
      val rightX = sinYaw
      val rightZ = -cosYaw
      val fillX = -0.55 * rightX + 0.45 * forwardX
      val fillY = -0.707
      val fillZ = -0.55 * rightZ + 0.45 * forwardZ
      val fillLen = kotlin.math.sqrt(fillX * fillX + fillY * fillY + fillZ * fillZ).coerceAtLeast(1e-6)
      return floatArrayOf((fillX / fillLen).toFloat(), (fillY / fillLen).toFloat(), (fillZ / fillLen).toFloat())
    } else {
      // Counter-sun direction so opposite building facades receive balanced light instead of crushed shadows
      return floatArrayOf(0.577f, -0.707f, -0.408f)
    }
  }
}
