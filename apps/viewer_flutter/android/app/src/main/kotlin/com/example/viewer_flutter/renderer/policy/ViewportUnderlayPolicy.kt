package com.example.viewer_flutter

/**
 * Universal linked/context underlay translucency and edge-clutter policy shared
 * across all BIM disciplines and scene sources.
 */
internal object ViewportUnderlayPolicy {
  fun underlayBaseColor(): FloatArray = floatArrayOf(0.95f, 0.96f, 0.98f, 0.04f)

  fun isEdgeVisibleInDiscipline(
    activeDiscipline: String,
    projectionMode: String,
    kind: String,
  ): Boolean {
    if (projectionMode != "isometric") return true
    return when (activeDiscipline.trim().lowercase()) {
      "mep" -> when (kind) {
        "ceiling", "plant", "entourage" -> false
        else -> true
      }
      "structure" -> when (kind) {
        "ceiling", "furniture", "plant", "entourage" -> false
        else -> true
      }
      else -> true
    }
  }
}
