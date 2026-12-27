package com.example.viewer_flutter.renderer.shadows

import com.example.viewer_flutter.renderer.contracts.ShadowContracts
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.example.viewer_flutter.renderer.optimizer.LumenMeshOptimizer

/** Generates position-only geometry for the shadow pass using the native, boundary-preserving QEM. */
internal object ShadowProxyOptimizer {
  data class Result(val mesh: ShadowContracts.Mesh, val originalTriangles: Int)

  const val MIN_TRIANGLES = 400
  const val MAX_TRIANGLES_PER_PRIMITIVE = ShadowContracts.MAX_TRIANGLES_PER_PRIMITIVE
  private const val TARGET_RATIO = 0.125f
  private const val MAX_RETAINED_RATIO = 0.85f
  private const val MAX_ERROR_METERS = 0.06f

  fun simplify(
    layout: VisualizationGlbMaterials,
    slots: List<VisualizationGlbMaterials.Primitive>,
    worldScale: Float,
    maxErrorMeters: Float = MAX_ERROR_METERS,
  ): Result? {
    if (worldScale <= 0f || !worldScale.isFinite()) return null
    val parts = ArrayList<ShadowContracts.Mesh>(slots.size)
    var originalIndices = 0
    var reducedIndices = 0
    var vertices = 0
    for (slot in slots) {
      if (Thread.currentThread().isInterrupted) return null
      val source = layout.readShadowMesh(slot) ?: return null
      val count = source.indices.size
      val reduced = if (count >= MIN_TRIANGLES * 3) {
        // The shadow pass has no material seams. Native QEM still locks geometric
        // boundaries, sharp edges and overlapping sheets using face normals.
        val normals = FloatArray(source.positions.size)
        for (i in 2 until normals.size step 3) normals[i] = 1f
        LumenMeshOptimizer.decimateIfBeneficial(
          positions = source.positions,
          normals = normals,
          uvs = null,
          colors = null,
          indices = source.indices,
          vertexCount = source.positions.size / 3,
          indexCount = count,
          targetRatio = TARGET_RATIO,
          maxErrorMeters = maxErrorMeters / worldScale,
        )
      } else null
      val part = reduced?.let { ShadowContracts.Mesh(it.positions, it.indices) } ?: source
      parts.add(part)
      vertices += part.positions.size / 3
      originalIndices += count
      reducedIndices += part.indices.size
    }
    if (reducedIndices == 0 || reducedIndices > originalIndices * MAX_RETAINED_RATIO) return null
    if (parts.size == 1) return Result(parts.single(), originalIndices / 3)
    val positions = FloatArray(vertices * 3)
    val indices = IntArray(reducedIndices)
    var positionOffset = 0
    var indexOffset = 0
    for (part in parts) {
      part.positions.copyInto(positions, positionOffset)
      for (index in part.indices) indices[indexOffset++] = index + positionOffset / 3
      positionOffset += part.positions.size
    }
    return Result(ShadowContracts.Mesh(positions, indices), originalIndices / 3)
  }
}
