package com.example.viewer_flutter

import com.example.viewer_flutter.renderer.materials.OpticalSurface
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

  @Test fun protectsWallsAndPaintedSurfacesFromFalseMetal() {
    assertEquals(Category.PLASTER, classify("Gypsum Wall Board on Metal Stud", "Floor_01"))
    assertEquals(Category.CONCRETE, classify("Concrete - Steel Troweled", "Floor_01"))
    assertEquals(Category.PLASTER, classify("Exterior Wall", "sharp_corner_wall"))
    assertEquals(Category.PLASTER, classify("Default", "Wall_01", Description.DEFAULT.copy(roughnessFactor = 0.78f)))
    assertEquals(Category.WOOD, classify("Default", "Floor_01", Description.DEFAULT.copy(roughnessFactor = 0.78f)))
    assertNull(classify("Painted Aluminum", "Trim_01", Description.DEFAULT.copy(roughnessFactor = 0.45f)))
  }

  @Test fun furryRugsAndMatteWallsBeatGlbGlossAndMetalErrors() {
    val shinyGlbMistake = Description.DEFAULT.copy(explicitMetallic = true, roughnessFactor = 0.05f)
    assertEquals(Category.CARPET, classify("Fur_Rug_01", "carpetMesh", shinyGlbMistake))
    assertEquals(Category.CARPET, classify("Shag_Pile", "Floor_01", shinyGlbMistake))
    assertEquals(Category.PLASTER, classify("Gypsum_Wall", "Wall_02", shinyGlbMistake))
    assertEquals(Category.WOOD, classify("Oak_Parquet", "Floor_01", shinyGlbMistake))
  }

  @Test fun opticsSkipsFalseGlassAndWaterSubstrings() {
    assertNull(OpticalSurface.fromMaterialName("Fiberglass Insulation"))
    assertNull(OpticalSurface.fromMaterialName("Glass Wool"))
    assertNull(OpticalSurface.fromMaterialName("Glazed Brick"))
    assertNull(OpticalSurface.fromMaterialName("Window - Exterior Wall"))
    assertNull(OpticalSurface.fromMaterialName("Waterproof Membrane"))
    assertNull(OpticalSurface.fromMaterialName("Water Closet"))
    assertEquals(OpticalSurface.GLASS, OpticalSurface.fromMaterialName("Clear Glass"))
    assertEquals(OpticalSurface.WATER, OpticalSurface.fromMaterialName("Pool Water"))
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
