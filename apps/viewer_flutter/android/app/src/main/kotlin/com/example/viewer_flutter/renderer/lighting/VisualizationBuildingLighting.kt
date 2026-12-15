package com.example.viewer_flutter.renderer.lighting

import kotlin.math.abs

/**
 * Algorithmic building interior/facade lighting controller.
 *
 * Decouples evening/night room lighting from raw material shaders so plain
 * white or architectural GLBs first receive PBR materials and then smoothly
 * illuminate rooms with configurable density, intensity, and color warmth.
 */
internal class VisualizationBuildingLighting {
  var density: Float = 0.45f
    private set
  var intensity: Float = 1.0f
    private set
  var warmth: Float = 0.72f
    private set
  var targetGlow: Float = 0.0f
    private set
  var currentGlow: Float = 0.0f
    private set

  private var lastFrameNanos: Long = 0L
  private val uniformBuffer = FloatArray(4)

  val isAnimating: Boolean
    get() = abs(targetGlow - currentGlow) > 0.002f

  fun configure(
    density: Float = this.density,
    intensity: Float = this.intensity,
    warmth: Float = this.warmth,
  ) {
    this.density = density.coerceIn(0f, 1f)
    this.intensity = intensity.coerceIn(0f, 2f)
    this.warmth = warmth.coerceIn(0f, 1f)
  }

  fun setTargetGlow(glow: Float, immediate: Boolean = false) {
    targetGlow = glow.coerceIn(0f, 4f)
    if (immediate) {
      currentGlow = targetGlow
      lastFrameNanos = 0L
    }
  }

  /** Advances the smooth turn-on/turn-off curve; returns true while still animating. */
  fun update(frameTimeNanos: Long): Boolean {
    if (!isAnimating) {
      currentGlow = targetGlow
      lastFrameNanos = frameTimeNanos
      return false
    }
    val dt = if (lastFrameNanos == 0L) {
      0.016f
    } else {
      ((frameTimeNanos - lastFrameNanos) * 1e-9f).coerceIn(0.001f, 0.05f)
    }
    lastFrameNanos = frameTimeNanos
    // Smooth exponential ease (~1.2s settle) so rooms light up gradually.
    val step = (dt * 2.4f).coerceIn(0f, 1f)
    currentGlow += (targetGlow - currentGlow) * step
    if (abs(targetGlow - currentGlow) <= 0.002f) {
      currentGlow = targetGlow
    }
    return isAnimating
  }

  /**
   * Returns packed `buildingLight` FLOAT4 uniform:
   * - x: effective glow (currentGlow * intensity)
   * - y: room density (0..1)
   * - z: color warmth (0 cool white .. 1 warm tungsten)
   * - w: staggered activation progress (0..1)
   */
  fun uniformValues(): FloatArray {
    val maxRef = targetGlow.coerceAtLeast(1.0f)
    uniformBuffer[0] = currentGlow * intensity
    // Map 0..1 UI slider to 0..30% effective room occupancy so max is clean and min is sparse.
    uniformBuffer[1] = (density * 0.30f).coerceIn(0f, 0.30f)
    uniformBuffer[2] = warmth
    uniformBuffer[3] = (currentGlow / maxRef).coerceIn(0f, 1f)
    return uniformBuffer
  }
}
