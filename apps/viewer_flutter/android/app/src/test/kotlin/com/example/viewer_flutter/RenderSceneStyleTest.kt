package com.example.viewer_flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RenderSceneStyleTest {

  private fun makeSceneObject(
    kind: String,
    materialCategory: String = "generic",
    metadata: Map<String, String> = emptyMap(),
  ): SceneObject = SceneObject(
    elementId = 1L,
    kind = kind,
    levelId = 1L,
    selectable = true,
    visibleByDefault = true,
    revision = 0,
    bounds = SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(1.0, 1.0, 1.0)),
    mesh = SceneMesh(emptyList(), emptyList()),
    featureEdges = emptyList(),
    materialCategory = materialCategory,
    metadata = metadata,
  )

  @Test
  fun `trees, shrubs, and plantings are classified as FOLIAGE`() {
    val tree = makeSceneObject(
      kind = "proxy",
      metadata = mapOf(
        "category" to "Planting",
        "family_name" to "RPC Tree - Deciduous",
        "type_name" to "Beech - 6m",
      ),
    )
    val shrub = makeSceneObject(
      kind = "proxy",
      metadata = mapOf(
        "element_name" to "Shrub - Boxwood Round",
      ),
    )
    val entourage = makeSceneObject(
      kind = "proxy",
      metadata = mapOf(
        "category" to "Entourage",
        "family_name" to "Tree",
      ),
    )

    assertEquals(BimMaterialClass.FOLIAGE, RenderSceneStyle.classifyMaterial(tree))
    assertEquals(BimMaterialClass.FOLIAGE, RenderSceneStyle.classifyMaterial(shrub))
    assertEquals(BimMaterialClass.FOLIAGE, RenderSceneStyle.classifyMaterial(entourage))
  }

  @Test
  fun `foliage gets natural botanical green even when Revit exports placeholder gray`() {
    val treeWithGrayPlaceholder = makeSceneObject(
      kind = "proxy",
      metadata = mapOf(
        "category" to "Planting",
        "family_name" to "RPC Tree - Deciduous",
        "material_color" to "#808080",
      ),
    )
    val color = RenderSceneStyle.displayBaseColor(
      objectData = treeWithGrayPlaceholder,
      displayStyle = "shaded",
      viewportTheme = "light",
    )

    // Must be rich green (G component clearly dominates over R and B)
    assertTrue("Green channel must be dominant", color[1] > color[0] && color[1] > color[2])
    assertTrue("Green channel must be vibrant (> 0.4)", color[1] >= 0.45f)
  }

  @Test
  fun `interior furniture does not get classified as plaster wall`() {
    val interiorTable = makeSceneObject(
      kind = "proxy",
      metadata = mapOf(
        "category" to "Furniture",
        "family_name" to "Dining Table Round",
        "Function" to "Interior",
      ),
    )
    val interiorRailing = makeSceneObject(
      kind = "proxy",
      metadata = mapOf(
        "category" to "Railing",
        "material_name" to "Stainless Steel",
        "Function" to "Interior",
      ),
    )

    assertEquals(BimMaterialClass.WOOD, RenderSceneStyle.classifyMaterial(interiorTable))
    assertEquals(BimMaterialClass.METAL, RenderSceneStyle.classifyMaterial(interiorRailing))
  }

  @Test
  fun `interior walls are classified as plaster`() {
    val interiorWall = makeSceneObject(
      kind = "wall",
      metadata = mapOf(
        "wall_type_name" to "Interior - Partition (100mm Gyp)",
        "wall_type_category" to "Interior",
      ),
    )
    assertEquals(BimMaterialClass.PLASTER, RenderSceneStyle.classifyMaterial(interiorWall))
  }
}
