package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.materials.detail.VisualizationInteriorDetail.Category
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials.Description
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials.TextureClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import com.example.viewer_flutter.renderer.materials.detail.InteriorSurfaceClassifier

class InteriorSurfaceClassifierTest {
  private fun classify(material: String, node: String = "mesh", source: Description = Description.DEFAULT) =
    InteriorSurfaceClassifier.classify(node, material, source)

  @Test fun explicitSurfaceWinsOverFurniture() {
    assertEquals(Category.LEATHER, classify("Leather03", "fabricSofa"))
    assertEquals(Category.WOOD, classify("OakVeneer", "fabricSofa"))
    assertEquals(Category.STONE_TILE, classify("Marble", "table"))
    assertEquals(Category.BRUSHED_METAL, classify("Steel", "sofa", Description.DEFAULT.copy(roughnessFactor = 0.35f)))
  }

  @Test fun recognizesLocalizedNames() {
    assertEquals(Category.WOOD, classify("Yog‘och_01"))
    assertEquals(Category.CARPET, classify("Ковёр.002"))
    assertEquals(Category.CONCRETE, classify("beton2"))
    assertEquals(Category.FABRIC, classify("Yostiq"))
  }

  @Test fun skipsProtectedSurfaces() {
    assertNull(classify("windowGlass", "oak"))
    assertNull(classify("wall", source = Description.DEFAULT.copy(transparent = true)))
    assertNull(classify("marble", source = Description.DEFAULT.copy(roughnessFactor = 0.08f)))
    assertNull(classify("Material", "table", Description.DEFAULT.copy(
      hasColorMap = true, textureClass = TextureClass.PRINTED_LABEL)))
  }

  @Test fun unnamedTexturesUseImageStatistics() {
    val texture = Description.DEFAULT.copy(hasColorMap = true)
    assertEquals(Category.FABRIC, classify("001", source = texture.copy(textureClass = TextureClass.WOVEN_FABRIC)))
    assertEquals(Category.WOOD, classify("001", source = texture.copy(textureClass = TextureClass.WARM_WOOD)))
  }
}
