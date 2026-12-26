package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import com.google.android.filament.Box

/**
 * Stores, clamps, and persists the user's root model offset and Y rotation per scene.
 */
internal class ModelTransformStore(
  private val context: Context,
  private val transformKey: String,
) {
  companion object {
    private const val PREFS_NAME = "visualization_model_transforms"
  }

  var offsetX: Float = 0f
    private set
  var offsetY: Float = 0f
    private set
  var offsetZ: Float = 0f
    private set
  var rotYDeg: Float = 0f
    private set
  var moveRangeXZ: Float = 60f
    private set
  var moveRangeY: Float = 20f
    private set

  fun configureRanges(rawBounds: Box) {
    val rawHalf = rawBounds.halfExtent
    val maxSpan = maxOf(rawHalf[0], rawHalf[2], 1f)
    moveRangeXZ = (maxSpan * 3.5f).coerceIn(30f, 300f)
    moveRangeY = (maxOf(rawHalf[1], 1f) * 2.5f).coerceIn(12f, 120f)
  }

  fun toMap(): Map<String, Any> = mapOf(
    "x" to offsetX.toDouble(),
    "y" to offsetY.toDouble(),
    "z" to offsetZ.toDouble(),
    "rotY" to rotYDeg.toDouble(),
    "rangeXZ" to moveRangeXZ.toDouble(),
    "rangeY" to moveRangeY.toDouble(),
  )

  fun setTransform(
    x: Float,
    y: Float,
    z: Float,
    rotYDeg: Float,
    persist: Boolean,
    onApply: (x: Float, y: Float, z: Float, rotYDeg: Float) -> Unit,
  ): Map<String, Any> {
    offsetX = x.coerceIn(-moveRangeXZ, moveRangeXZ)
    offsetY = y.coerceIn(-moveRangeY, moveRangeY)
    offsetZ = z.coerceIn(-moveRangeXZ, moveRangeXZ)
    var normRot = rotYDeg % 360f
    if (normRot > 180f) normRot -= 360f
    if (normRot < -180f) normRot += 360f
    this.rotYDeg = normRot
    onApply(offsetX, offsetY, offsetZ, this.rotYDeg)
    if (persist) persist()
    return toMap()
  }

  fun applyDragDelta(
    dx: Float,
    dz: Float,
    onApply: (x: Float, y: Float, z: Float, rotYDeg: Float) -> Unit,
  ): Map<String, Any> {
    val maxStep = moveRangeXZ * 0.35f
    val safeDx = dx.coerceIn(-maxStep, maxStep)
    val safeDz = dz.coerceIn(-maxStep, maxStep)
    return setTransform(
      offsetX + safeDx,
      offsetY,
      offsetZ + safeDz,
      rotYDeg,
      persist = false,
      onApply = onApply,
    )
  }

  fun reset(onApply: (x: Float, y: Float, z: Float, rotYDeg: Float) -> Unit): Map<String, Any> =
    setTransform(0f, 0f, 0f, 0f, persist = true, onApply = onApply)

  fun snapToGround(onApply: (x: Float, y: Float, z: Float, rotYDeg: Float) -> Unit): Map<String, Any> =
    setTransform(offsetX, 0f, offsetZ, rotYDeg, persist = true, onApply = onApply)

  fun persist() {
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    prefs.edit()
      .putString(transformKey, "$offsetX,$offsetY,$offsetZ,$rotYDeg")
      .apply()
  }

  fun restore(onApply: (x: Float, y: Float, z: Float, rotYDeg: Float) -> Unit) {
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    val raw = prefs.getString(transformKey, null) ?: return
    val parts = raw.split(",")
    if (parts.size != 4) return
    val tx = parts[0].toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
    val ty = parts[1].toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
    val tz = parts[2].toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
    val ry = parts[3].toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
    setTransform(tx, ty, tz, ry, persist = false, onApply = onApply)
  }
}
