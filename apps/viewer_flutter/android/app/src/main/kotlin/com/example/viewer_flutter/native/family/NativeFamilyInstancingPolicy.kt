package com.example.viewer_flutter

/**
 * Renderer-side admission policy for shared family geometry.
 *
 * Geometry equality remains the final safety boundary in
 * RenderSceneFilamentHostView.normalizedInstanceGeometry(): this policy merely
 * decides which semantic objects are worth attempting to group. It must never
 * turn system geometry such as walls/floors into family instances.
 */
internal object NativeFamilyInstancingPolicy {
  private val legacyInstanceKinds = setOf("door", "window", "column")

  private val familyInstanceKinds = setOf(
    "proxy",
    "furniture",
    "casework",
    "genericmodel",
    "generic_model",
    "mechanicalequipment",
    "mechanical_equipment",
    "plumbingfixture",
    "plumbing_fixture",
    "lightingfixture",
    "lighting_fixture",
    "specialtyequipment",
    "specialty_equipment",
    "planting",
  )

  private val systemGeometryKinds = setOf(
    "wall",
    "floor",
    "slab",
    "ceiling",
    "roof",
    "beam",
    "stair",
    "room",
  )

  private val systemCategoryNames = setOf(
    "walls",
    "floors",
    "slabs",
    "ceilings",
    "roofs",
    "stairs",
    "railings",
    "ramps",
    "toposolid",
    "topography",
  )

  fun isCandidate(
    normalizedKind: String,
    metadata: Map<String, String>,
    groupingEnabled: Boolean,
    clipActive: Boolean,
  ): Boolean {
    if (!groupingEnabled || clipActive) return false
    val kind = normalizedKind.trim().lowercase()
    if (kind in legacyInstanceKinds) return true
    if (kind in systemGeometryKinds) return false
    if (kind !in familyInstanceKinds) return false

    if (metadata["family_asset_id"]?.isNotBlank() == true ||
      metadata["property.family_asset_id"]?.isNotBlank() == true ||
      metadata["familyAssetId"]?.isNotBlank() == true ||
      metadata["family_asset_key"]?.isNotBlank() == true
    ) {
      return true
    }

    // Revit-exported FamilyInstance proxies carry family_name + type_name.
    // Exclude system categories (walls, floors, roofs, etc.) so unique host
    // geometry stays in the batched/streamed path.
    val category = metadata["category"]?.trim()?.lowercase() ?: ""
    if (category in systemCategoryNames) return false
    return metadata["family_name"]?.isNotBlank() == true &&
      metadata["type_name"]?.isNotBlank() == true
  }
}
