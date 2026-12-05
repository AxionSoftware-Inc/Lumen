package com.example.viewer_flutter

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeFamilyInstancingPolicyTest {
  @Test
  fun preservesExistingOpeningAndColumnInstancing() {
    for (kind in listOf("door", "window", "column")) {
      assertTrue(
        NativeFamilyInstancingPolicy.isCandidate(
          normalizedKind = kind,
          metadata = emptyMap(),
          groupingEnabled = true,
          clipActive = false,
        ),
      )
    }
  }

  @Test
  fun acceptsExplicitFamilyBackedProxyAndFurniture() {
    for (kind in listOf("proxy", "furniture", "casework", "genericmodel")) {
      assertTrue(
        NativeFamilyInstancingPolicy.isCandidate(
          normalizedKind = kind,
          metadata = mapOf("family_asset_id" to "builtin:chair"),
          groupingEnabled = true,
          clipActive = false,
        ),
      )
    }
  }

  @Test
  fun acceptsRevitFamilyBackedProxyWithFamilyAndTypeName() {
    assertTrue(
      NativeFamilyInstancingPolicy.isCandidate(
        normalizedKind = "proxy",
        metadata = mapOf(
          "category" to "Furniture",
          "family_name" to "Chair-Breuer",
          "type_name" to "Standard",
        ),
        groupingEnabled = true,
        clipActive = false,
      ),
    )
  }

  @Test
  fun rejectsRevitSystemCategoryProxyEvenWithFamilyAndTypeName() {
    for (category in listOf("Walls", "Floors", "Roofs", "Ceilings", "Stairs")) {
      assertFalse(
        NativeFamilyInstancingPolicy.isCandidate(
          normalizedKind = "proxy",
          metadata = mapOf(
            "category" to category,
            "family_name" to "Basic Wall",
            "type_name" to "Generic - 200mm",
          ),
          groupingEnabled = true,
          clipActive = false,
        ),
      )
    }
  }

  @Test
  fun rejectsGenericImportedProxyWithoutFamilyIdentity() {
    assertFalse(
      NativeFamilyInstancingPolicy.isCandidate(
        normalizedKind = "proxy",
        metadata = mapOf("source_format" to "ifc"),
        groupingEnabled = true,
        clipActive = false,
      ),
    )
  }

  @Test
  fun neverAdmitsSystemGeometryEvenWithFamilyMetadata() {
    for (kind in listOf("wall", "floor", "slab", "ceiling", "roof", "beam", "stair", "room")) {
      assertFalse(
        NativeFamilyInstancingPolicy.isCandidate(
          normalizedKind = kind,
          metadata = mapOf("family_asset_id" to "unexpected:$kind"),
          groupingEnabled = true,
          clipActive = false,
        ),
      )
    }
  }

  @Test
  fun rejectsContinuousMepSystemRunsEvenWithFamilyMetadata() {
    for (category in listOf("Pipes", "Ducts", "Conduits", "Cable Trays", "Flex Pipes", "Flex Ducts", "Wires")) {
      assertFalse(
        "Expected continuous MEP run category=$category to be rejected",
        NativeFamilyInstancingPolicy.isCandidate(
          normalizedKind = "proxy",
          metadata = mapOf(
            "category" to category,
            "family_name" to "System Type",
            "type_name" to "Standard",
            "family_asset_id" to "unexpected:$category",
          ),
          groupingEnabled = true,
          clipActive = false,
        ),
      )
    }
  }

  @Test
  fun admitsRevitMepFamilyInstancesFor3dInstancing() {
    val mepFamilies = listOf(
      "pipefitting" to mapOf(
        "category" to "Pipe Fittings",
        "family_name" to "Elbow - Generic",
        "type_name" to "Standard",
        "family_asset_id" to "revit_symbol:101",
        "family_asset_key" to "revit_symbol:101",
      ),
      "ductfitting" to mapOf(
        "category" to "Duct Fittings",
        "family_name" to "Rectangular Elbow",
        "type_name" to "Radius",
        "family_asset_id" to "revit_symbol:102",
      ),
      "mechanicalequipment" to mapOf(
        "category" to "Mechanical Equipment",
        "family_name" to "AHU-01",
        "type_name" to "Type A",
        "family_asset_id" to "revit_symbol:103",
      ),
      "plumbingfixture" to mapOf(
        "category" to "Plumbing Fixtures",
        "family_name" to "WC",
        "type_name" to "Wall Mounted",
        "family_asset_id" to "revit_symbol:104",
      ),
      "electricalequipment" to mapOf(
        "category" to "Electrical Equipment",
        "family_name" to "Panelboard",
        "type_name" to "400A",
        "family_asset_id" to "revit_symbol:105",
      ),
    )
    for ((kind, metadata) in mepFamilies) {
      assertTrue(
        "Expected Revit MEP FamilyInstance kind=$kind to be admitted for 3D instancing",
        NativeFamilyInstancingPolicy.isCandidate(
          normalizedKind = kind,
          metadata = metadata,
          groupingEnabled = true,
          clipActive = false,
        ),
      )
    }
  }

  @Test
  fun clippingAndSmallSceneModesDisableGrouping() {
    val metadata = mapOf("family_asset_id" to "builtin:chair")
    assertFalse(
      NativeFamilyInstancingPolicy.isCandidate(
        normalizedKind = "furniture",
        metadata = metadata,
        groupingEnabled = false,
        clipActive = false,
      ),
    )
    assertFalse(
      NativeFamilyInstancingPolicy.isCandidate(
        normalizedKind = "furniture",
        metadata = metadata,
        groupingEnabled = true,
        clipActive = true,
      ),
    )
  }
}
