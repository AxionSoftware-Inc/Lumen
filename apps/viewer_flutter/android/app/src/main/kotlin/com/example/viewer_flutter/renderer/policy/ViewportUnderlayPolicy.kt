package com.example.viewer_flutter

/**
 * Universal linked/context underlay translucency and edge-clutter policy shared
 * across all BIM disciplines and scene sources.
 */
internal object ViewportUnderlayPolicy {
  fun underlayBaseColor(): FloatArray = floatArrayOf(0.90f, 0.93f, 0.97f, 0.055f)

  fun isEdgeVisibleInDiscipline(
    activeDiscipline: String,
    projectionMode: String,
    kind: String,
  ): Boolean {
    if (projectionMode != "isometric") return true
    return when (activeDiscipline.trim().lowercase()) {
      "mep" -> when (kind) {
        "ceiling", "roof", "stair", "furniture", "door", "window", "railing", "site", "plant", "entourage" -> false
        else -> true
      }
      "structure" -> when (kind) {
        "ceiling", "furniture", "door", "window", "railing", "site", "plant", "entourage" -> false
        else -> true
      }
      else -> true
    }
  }
}
