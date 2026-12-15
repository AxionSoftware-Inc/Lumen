package com.example.viewer_flutter.renderer.lighting

import kotlin.math.abs
import kotlin.math.sqrt
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials

/**
 * A low frequency approximation of diffuse interreflection. Accumulate projected
 * areas in world space so non-uniform scale, merged meshes and rotated rooms work.
 * Geometry is sampled once during import. Sky edits only evaluate the coefficients.
 */
internal class RoomReflectance {
  private val area = FloatArray(3)
  private val energy = Array(3) { FloatArray(3) }
  private var budget = 48000

  fun sample(
    layout: VisualizationGlbMaterials,
    primitive: VisualizationGlbMaterials.Primitive,
    material: VisualizationGlbMaterials.Description,
    m: FloatArray,
  ) {
    if (budget <= 0 || material.transparent || material.transmission || material.masked ||
      material.unlit || material.explicitMetallic || material.isArchitecturalLampEmissive) return
    val count = primitive.indices?.count ?: primitive.positions?.count ?: return
    val triangles = if (primitive.mode == 4) count / 3 else count - 2
    val limit = minOf(budget, 128)
    val stride = 1 + (triangles - 1) / limit
    val rgb = floatArrayOf(material.baseColorR, material.baseColorG, material.baseColorB)
    for (i in 0..2) {
      val tex = material.diffuseMean?.get(i) ?: if (material.hasColorMap) 0.35f else 1f
      rgb[i] = (rgb[i] * tex).coerceIn(0.025f, 0.85f)
    }
    fun project(i: Int, x: Float, y: Float, z: Float) = m[i] * x + m[i+4] * y + m[i+8] * z
    layout.forEachShadowTriangle(primitive, limit) { ax, ay, az, bx, by, bz, cx, cy, cz ->
      budget--
      val ux = project(0, bx-ax, by-ay, bz-az)
      val uy = project(1, bx-ax, by-ay, bz-az)
      val uz = project(2, bx-ax, by-ay, bz-az)
      val vx = project(0, cx-ax, cy-ay, cz-az)
      val vy = project(1, cx-ax, cy-ay, cz-az)
      val vz = project(2, cx-ax, cy-ay, cz-az)
      for (axis in 0..2) {
        val cross = when (axis) {
          0 -> uy*vz - uz*vy
          1 -> uz*vx - ux*vz
          else -> ux*vy - uy*vx
        }
        val weight = abs(cross) * stride * 0.5f
        if (!weight.isFinite() || weight <= 0f) continue
        area[axis] += weight
        for (i in 0..2) energy[axis][i] += weight * rgb[i]
      }
    }
  }

  fun gain(channel: Int, sun: FloatArray): Float {
    // Allow diffuse sky from every direction even at grazing sun angles.
    var reflected = 0f
    var total = 0f
    for (axis in 0..2) {
      val incidence = 0.35f + abs(sun[axis])
      reflected += incidence * energy[axis][channel]
      total += incidence * area[axis]
    }
    if (total < 0.01f) return 1f
    val albedo = (reflected / total).coerceIn(0.04f, 0.85f)
    // A fraction of each subsequent bounce escapes through openings.
    return (0.58f + 0.42f * sqrt(albedo / 0.35f) / (1.14f - 0.4f * albedo))
      .coerceIn(0.78f, 1.28f)
  }
}
