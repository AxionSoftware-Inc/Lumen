package com.example.viewer_flutter.renderer.materials.detail

import com.example.viewer_flutter.renderer.materials.detail.VisualizationInteriorDetail.Category
import java.util.Locale
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials

/** Interpret imported material names before the broader mesh name or image statistics. */
internal object InteriorSurfaceClassifier {
  private val camelBoundary = Regex("([a-zа-я])([A-ZА-Я])")
  private val apostrophes = Regex("['‘’ʻʼ`]")
  private val numberSuffix = Regex("[0-9]+")
  private val wordRegex = Regex("[\\p{L}0-9]+")
  private val skipWords = setOf(
    "стекло", "зеркало", "экран", "glass", "glazing", "mirror", "window", "shisha", "oyna", "water", "suv",
    "bulb", "led", "sconce", "chandelier", "emissive", "glow", "chiroq", "pendant", "lamp", "bra",
    "screen", "display", "monitor", "tv", "sign", "poster", "menu", "label", "logo",
    "chips", "lays", "walkers", "starbucks", "nescafe", "bottle", "drink", "juice", "soju",
    "milk", "bread", "food", "baguette", "croissant", "leaf", "ivy", "fern", "flower",
    "plant", "grass", "driedflower", "adora",
  )
  private val carpetWords = setOf(
    "rug", "carpet", "gilam", "ковер", "ковёр", "ковролин",
    "fur", "furry", "shag", "shaggy", "fleece", "plush", "pile", "tuft", "tufted",
    "runner", "doormat", "bathmat", "floormat", "moquette", "kover", "kovrolin",
    "palas", "vors", "мех", "пушистый", "ворс", "ворсовый", "палас",
  )
  private val concreteWords = setOf("concrete", "cement", "beton", "бетон", "цемент", "microcement")
  private val fabricWords = setOf(
    "ткань", "диван", "шторы", "подушка", "бархат", "лён", "обивка", "yostiq", "baxmal",
    "fabric", "cloth", "linen", "velvet", "cotton", "wool", "curtain", "drape",
    "sofa", "couch", "cushion", "pillow", "textile", "upholstery",
    "tulle", "sheer", "towel", "napkin", "tissue", "blanket", "boucle", "tweed",
    "seat", "bench", "mattress", "headboard", "lounge", "ottoman", "pouf",
    "mato", "parda", "divan", "kreslo", "voile",
  )
  private val leatherWords = setOf("teri", "кожа", "замша", "leather", "hide", "suede", "charm", "koja", "deri", "saddle")
  private val metalWords = setOf(
    "сталь", "металл", "хром", "алюминий", "metal", "metallic", "steel", "stainless",
    "aluminum", "aluminium", "chrome", "chromium", "brass", "bronze", "copper",
    "iron", "nickel", "titanium", "zinc", "galvanized", "po‘lat", "polat", "temir", "xrom", "metall",
  )
  private val dielectricPaintWords = setOf(
    "paint", "painted", "coat", "coated", "coating", "powder", "enamel", "primer",
    "matte", "flat", "eggshell", "satin", "stud", "lath", "backing", "sheathing",
    "boyoq", "краска", "покраска",
  )
  private val metalFixtureHintWords = setOf(
    "kettle", "teapot", "espresso", "faucet", "tap", "handle",
  )
  private val strictWoodWords = setOf(
    "дуб", "орех", "дерево", "паркет", "шпон", "ламинат", "ash", "teak", "wood", "wooden", "oak", "walnut", "pine", "timber", "plank", "parquet",
    "laminate", "veneer", "slat", "slats", "barrel", "yog‘och", "yogoch",
  )
  private val furnitureWoodCandidateWords = setOf(
    "counter", "table", "shelf", "cabinet", "desk", "stool", "chair",
    "door", "frame", "basket", "mebel", "stul", "stol", "eshik", "tokcha",
  )
  private val floorCandidateWords = setOf("floor", "flooring", "pol", "пол", "hardwood", "deck")
  private val glossyPreserveWords = setOf(
    "porcelain", "ceramic", "keramika", "lacquer", "gloss", "glossy", "acrylic",
    "piano", "enamel", "glaze", "marble", "granite", "marmar", "tile", "porcelain",
  )
  private val stoneWords = setOf(
    "камень", "плитка", "мрамор", "гранит", "tile", "ceramic", "marble", "stone", "granite", "porcelain",
    "terrazzo", "slate", "travertine", "limestone", "kafel", "marmar", "tosh", "keramika",
  )
  private val plasterWords = setOf(
    "стена", "штукатурка", "потолок", "wall", "plaster", "stucco", "gypsum", "drywall", "ceiling",
    "devor", "shift", "suvoq", "render", "screed", "brick", "masonry", "gisht", "кирпич",
  )

  fun classify(
    entityName: String,
    materialName: String,
    source: VisualizationGlbMaterials.Description,
  ): Category? {
    if (source.masked || source.transparent || source.transmission || source.unlit || source.isArchitecturalLampEmissive) return null
    if (materialName.startsWith("Lumen_TextureAtlas", ignoreCase = true)) return null
    val cleanEntity = entityName
      .removePrefix("batched_small_")
      .removePrefix("batched_large_")
    fun tokens(name: String) = wordRegex.findAll(
      name.replace(camelBoundary, "$1 $2").lowercase(Locale.ROOT)
        .replace(apostrophes, "").replace(numberSuffix, ""),
    ).map { it.value }.toSet()
    val material = tokens(materialName)
    val tokens = material + tokens(cleanEntity)
    if (tokens.any { it in skipWords }) return null
    if (source.textureClass == VisualizationGlbMaterials.TextureClass.PRINTED_LABEL &&
      material.none { it in strictWoodWords || it in fabricWords || it in carpetWords || it in stoneWords }) return null

    // Only preserve genuine glossy porcelain/lacquer/stone finishes at low roughness; never skip
    // mis-exported glossy carpets, fur rugs, fabrics, plaster walls, or raw wood.
    val isDielectricGloss = !source.explicitMetallic && source.roughnessFactor <= 0.16f &&
      tokens.any { it in glossyPreserveWords } &&
      tokens.none { it in carpetWords || it in fabricWords || it in plasterWords || it in concreteWords }
    if (isDielectricGloss) return null

    val rgb = source.diffuseMean
    val red = source.baseColorR * (rgb?.get(0) ?: 1f)
    val green = source.baseColorG * (rgb?.get(1) ?: 1f)
    val blue = source.baseColorB * (rgb?.get(2) ?: 1f)
    val isWarmWoodHue = red > 0.06f && red > blue * 1.20f && green >= blue * 1.06f
    val maxC = maxOf(red, green, blue)
    val minC = minOf(red, green, blue)
    val saturation = if (maxC > 1e-3f) (maxC - minC) / maxC else 0f

    // A metal sofa frame and its fabric upholstery can share the same node, and poorly exported
    // GLBs frequently leave metallicFactor=1.0 on rugs, sofas, walls, or wood. Classify semantic
    // dielectric materials first whenever the material name has no explicit metal token.
    val isMaterialMetal = material.any { it in metalWords || it in metalFixtureHintWords } &&
      material.none { it in dielectricPaintWords || it in plasterWords || it in concreteWords }
    if (!isMaterialMetal) {
      if (material.any { it in leatherWords }) return Category.LEATHER
      if (material.any { it in carpetWords }) return Category.CARPET
      if (material.any { it in fabricWords }) return Category.FABRIC
      if (material.any { it in strictWoodWords }) return Category.WOOD
      if (material.any { it in concreteWords }) return Category.CONCRETE
      if (material.any { it in stoneWords }) return Category.STONE_TILE
      if (material.any { it in plasterWords }) return Category.PLASTER
      if (tokens.any { it in carpetWords }) return Category.CARPET
      if (tokens.any { it in leatherWords }) return Category.LEATHER
      if (tokens.any { it in fabricWords }) return Category.FABRIC
      if (tokens.any { it in concreteWords }) return Category.CONCRETE
      if (tokens.any { it in plasterWords }) return Category.PLASTER
      if (tokens.any { it in strictWoodWords }) return Category.WOOD
      if (tokens.any { it in floorCandidateWords }) {
        return when {
          source.textureClass == VisualizationGlbMaterials.TextureClass.MINERAL_STONE -> Category.STONE_TILE
          else -> Category.WOOD
        }
      }
    }

    if (source.explicitMetallic || isMaterialMetal) {
      return when {
        source.roughnessFactor <= 0.16f -> Category.POLISHED_METAL
        source.roughnessFactor <= 0.56f -> Category.BRUSHED_METAL
        else -> Category.POWDER_COAT
      }
    }

    if (tokens.any { it in strictWoodWords }) return Category.WOOD
    if (source.textureClass == VisualizationGlbMaterials.TextureClass.WARM_WOOD &&
      (source.verticalGrain || tokens.any { it in furnitureWoodCandidateWords })) return Category.WOOD
    if (tokens.any { it in furnitureWoodCandidateWords }) {
      return if (source.textureClass == VisualizationGlbMaterials.TextureClass.WARM_WOOD || isWarmWoodHue) {
        Category.WOOD
      } else {
        Category.POWDER_COAT
      }
    }
    if (tokens.any { it in stoneWords }) return Category.STONE_TILE
    if (tokens.any { it in floorCandidateWords }) {
      return when {
        source.textureClass == VisualizationGlbMaterials.TextureClass.MINERAL_STONE -> Category.STONE_TILE
        source.textureClass == VisualizationGlbMaterials.TextureClass.WARM_WOOD || isWarmWoodHue -> Category.WOOD
        else -> Category.WOOD
      }
    }
    if (tokens.any { it in plasterWords }) return Category.PLASTER

    // Image-content classification for compressed/authored textures.
    if (source.hasColorMap) {
      return when (source.textureClass) {
        VisualizationGlbMaterials.TextureClass.PRINTED_LABEL -> null
        VisualizationGlbMaterials.TextureClass.WARM_WOOD -> Category.WOOD
        VisualizationGlbMaterials.TextureClass.WOVEN_FABRIC -> Category.FABRIC
        VisualizationGlbMaterials.TextureClass.MINERAL_STONE ->
          if (source.roughnessFactor < 0.56f) Category.STONE_TILE else Category.PLASTER
        VisualizationGlbMaterials.TextureClass.SMOOTH_PAINT ->
          if (source.roughnessFactor >= 0.58f) Category.PLASTER else null
        VisualizationGlbMaterials.TextureClass.NONE ->
          if (source.roughnessFactor >= 0.72f && saturation >= 0.18f && !isWarmWoodHue) Category.FABRIC else null
      }
    }

    // Untextured unnamed GLB materials (`Material.0xx`): keep matte surfaces genuinely matte
    // instead of applying glossy clearcoat `POWDER_COAT` or `STONE_TILE`.
    if (!source.hasColorMap && !source.hasNormalMap) {
      return when {
        source.roughnessFactor >= 0.72f && saturation >= 0.18f && !isWarmWoodHue -> Category.FABRIC
        source.roughnessFactor >= 0.58f -> Category.PLASTER
        else -> null
      }
    }
    return null
  }
}
