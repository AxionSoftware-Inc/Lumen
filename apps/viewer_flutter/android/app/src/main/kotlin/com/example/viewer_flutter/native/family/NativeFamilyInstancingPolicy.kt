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
    "curtainwallpanel",
    "curtainwallpanels",
    "curtain_wall_panel",
    "curtainwallmullion",
    "curtainwallmullions",
    "curtain_wall_mullion",
    "electricalfixture",
    "electricalfixtures",
    "electrical_fixture",
    "electricalequipment",
    "electrical_equipment",
    "lightingdevice",
    "lightingdevices",
    "lighting_device",
    "firealarmdevice",
    "firealarmdevices",
    "sprinkler",
    "sprinklers",
    "ductfitting",
    "ductaccessory",
    "ductterminal",
    "pipefitting",
    "pipeaccessory",
    "conduitfitting",
    "cabletrayfitting",
    "railing",
    "baluster",
    "mullion",
    "mullions",
    "entourage",
    "parking",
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
    "ramps",
    "toposolid",
    "topography",
    "site",
    "pipes",
    "ducts",
    "conduits",
    "cable trays",
    "flex pipes",
    "flex ducts",
    "wires",
  )

  fun isCandidate(
    normalizedKind: String,
    metadata: Map<String, String>,
    groupingEnabled: Boolean,
    clipActive: Boolean,
  ): Boolean {
    if (!groupingEnabled || clipActive) return false
    val kind = normalizedKind.trim().lowercase()
    val category = metadata["category"]?.trim()?.lowercase() ?: ""
    val familyName = metadata["family_name"]?.trim()?.lowercase() ?: ""
    val isCurtainComponent = category.contains("mullion") || familyName.contains("mullion") ||
      category.contains("panel") || familyName.contains("panel")

    if (kind in legacyInstanceKinds) return true
    if (kind in systemGeometryKinds && !isCurtainComponent) return false

    if (category in systemCategoryNames && !isCurtainComponent) return false

    if (metadata["family_asset_id"]?.isNotBlank() == true ||
      metadata["property.family_asset_id"]?.isNotBlank() == true ||
      metadata["familyAssetId"]?.isNotBlank() == true ||
      metadata["family_asset_key"]?.isNotBlank() == true
    ) {
      return true
    }

    if (isCurtainComponent) return true

    if (kind !in familyInstanceKinds) return false

    // Revit-exported FamilyInstance proxies carry family_name + type_name.
    // Exclude system categories (walls, floors, roofs, etc.) so unique host
    // geometry stays in the batched/streamed path.
    return metadata["family_name"]?.isNotBlank() == true &&
      metadata["type_name"]?.isNotBlank() == true
  }
}
