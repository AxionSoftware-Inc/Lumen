package com.example.viewer_flutter

import com.google.android.filament.MaterialInstance

internal enum class BimMaterialClass {
  GLASS,
  GRASS,
  FOLIAGE,
  WATER,
  ASPHALT,
  PAVING,
  EARTH,
  BRICK,
  WOOD,
  ROOF,
  CONCRETE,
  METAL,
  PLASTER;
}

/**
 * Architectural styling, material mapping, and color derivation for the native viewport.
 */
internal object RenderSceneStyle {

  val EXTERNAL_MESH_KIND_ALIASES = setOf(
    "fbx",
    "fbxmesh",
    "fbxmodel",
    "fbximport",
    "fbx_import",
    "mesh",
    "meshmodel",
    "imported",
    "importedmesh",
    "importedmodel",
    "model3d",
    "external",
    "externalmesh",
    "foreignmesh",
  )

  val IMPORT_FORMAT_METADATA_KEYS = setOf(
    "format",
    "file_format",
    "fileformat",
    "source_format",
    "sourceformat",
    "import_format",
    "importformat",
    "source_type",
    "sourcetype",
  )

  val IMPORT_FORMAT_METADATA_VALUES = setOf(
    "obj",
    "gltf",
    "glb",
    "mesh",
    "external",
  )

  val STATIC_SURFACE_TRIANGLES = listOf(
    intArrayOf(0, 1, 2), intArrayOf(0, 2, 3),
    intArrayOf(4, 6, 5), intArrayOf(4, 7, 6),
    intArrayOf(0, 4, 5), intArrayOf(0, 5, 1),
    intArrayOf(1, 5, 6), intArrayOf(1, 6, 2),
    intArrayOf(2, 6, 7), intArrayOf(2, 7, 4),
    intArrayOf(3, 7, 4), intArrayOf(3, 4, 0),
  )

  val STATIC_SELECTION_BOUNDS_EDGES = listOf(
    0 to 1, 1 to 2, 2 to 3, 3 to 0,
    4 to 5, 5 to 6, 6 to 7, 7 to 4,
    0 to 4, 1 to 5, 2 to 6, 3 to 7,
  ).map { (first, second) ->
    NativeVisualEdge(
      first = first,
      second = second,
      triangleIndices = intArrayOf(),
      sharp = true,
    )
  }

  fun isImportedMeshObject(objectData: SceneObject): Boolean {
    val rawKind = objectData.kind.trim().lowercase()
    if (rawKind in EXTERNAL_MESH_KIND_ALIASES ||
      rawKind.contains("fbx") ||
      rawKind.contains("external") ||
      rawKind.contains("mesh")
    ) return true
    if (objectData.metadata.isEmpty()) return false
    for ((key, value) in objectData.metadata) {
      if (key in IMPORT_FORMAT_METADATA_KEYS || key.trim().lowercase() in IMPORT_FORMAT_METADATA_KEYS) {
        val normalizedValue = value.trim().lowercase()
        if (normalizedValue.contains("fbx") || normalizedValue in IMPORT_FORMAT_METADATA_VALUES) {
          return true
        }
      }
      if (value.contains(".fbx", ignoreCase = true) ||
        value.contains("/fbx/", ignoreCase = true) ||
        value.contains("\\fbx\\", ignoreCase = true)
      ) {
        return true
      }
    }
    return false
  }

  fun importedMeshTriangleBudget(objectData: SceneObject): Int? {
    val sourceTriangleCount = objectData.mesh.indices.size / 3
    if (!isImportedMeshObject(objectData) || sourceTriangleCount <= 0) {
      return null
    }
    return when {
      sourceTriangleCount <= 4_096 -> null
      sourceTriangleCount > 200_000 -> 256
      sourceTriangleCount > 50_000 -> 512
      else -> 1_024
    }
  }

  fun materialTokens(objectData: SceneObject): String {
    val b = StringBuilder()
    b.append(objectData.kind).append(' ')
    b.append(objectData.materialCategory).append(' ')
    for ((key, value) in objectData.metadata) {
      b.append(key).append(' ').append(value).append(' ')
    }
    return b.toString().lowercase()
  }

  private fun isGenericWall(objectData: SceneObject): Boolean {
    if (normalizeKind(objectData.kind) != "wall") return false
    val pattern = objectData.metadata["pattern_type"]?.trim()?.lowercase().orEmpty()
    if (pattern.isNotEmpty() && pattern != "none") return false
    if (objectData.metadata["is_glass"]?.trim()?.lowercase() == "true") return false
    val matName = objectData.metadata["material_name"]?.trim()?.lowercase().orEmpty()
    if (matName.contains("brick") || matName.contains("g'isht") || matName.contains("gisht") ||
      matName.contains("wood") || matName.contains("timber") ||
      matName.contains("tile") || matName.contains("glass") || matName.contains("shisha")
    ) {
      return false
    }
    val wallTypeName = objectData.metadata["wall_type_name"]?.trim()?.lowercase().orEmpty()
    val wallTypeCategory = objectData.metadata["wall_type_category"]?.trim()?.lowercase().orEmpty()
    return wallTypeName == "basic wall" ||
      wallTypeName == "generic wall" ||
      wallTypeName.contains("generic") ||
      (wallTypeCategory == "generic" && (matName.isEmpty() || matName == "generic"))
  }

  fun classifyMaterial(objectData: SceneObject): BimMaterialClass {
    if (objectData.metadata["is_glass"]?.trim()?.lowercase() == "true") {
      return BimMaterialClass.GLASS
    }
    if (isGenericWall(objectData)) {
      return BimMaterialClass.PLASTER
    }
    val rawKind = normalizeKind(objectData.kind)

    val glassTokens = buildString {
      append(objectData.kind).append(' ')
      append(objectData.materialCategory).append(' ')
      append(objectData.metadata["wall_type_name"] ?: "").append(' ')
      append(objectData.metadata["wall_type_category"] ?: "").append(' ')
      append(objectData.metadata["material_name"] ?: "").append(' ')
      append(objectData.metadata["category"] ?: "").append(' ')
      append(objectData.metadata["element_name"] ?: "")
    }.lowercase()
    if (glassTokens.contains("glass") || glassTokens.contains("shisha") ||
      glassTokens.contains("vitraj") || glassTokens.contains("curtain") || glassTokens.contains("glazed")
    ) {
      return BimMaterialClass.GLASS
    }

    val tokens = materialTokens(objectData)
    if (tokens.contains("water") || tokens.contains("suv") || tokens.contains("pool") ||
      tokens.contains("lake") || tokens.contains("pond")
    ) {
      return BimMaterialClass.WATER
    }
    if (tokens.contains("plant") || tokens.contains("planting") ||
      tokens.contains("tree") || tokens.contains("shrub") ||
      tokens.contains("bush") || tokens.contains("buta") ||
      tokens.contains("daraxt") || tokens.contains("foliage") ||
      tokens.contains("leaf") || tokens.contains("leaves") ||
      tokens.contains("flower") || tokens.contains("gul") ||
      tokens.contains("vegetation") || tokens.contains("flora") ||
      tokens.contains("entourage") || tokens.contains("deciduous") ||
      tokens.contains("conifer") || tokens.contains("hedgerow") ||
      tokens.contains("ko'kalamzor") || rawKind == "planting"
    ) {
      return BimMaterialClass.FOLIAGE
    }
    if (tokens.contains("grass") || tokens.contains("lawn") || tokens.contains("maysazor") ||
      tokens.contains("turf") || tokens.contains("landscape") ||
      rawKind == "site" || rawKind == "ground"
    ) {
      return BimMaterialClass.GRASS
    }
    if (tokens.contains("asphalt") || tokens.contains("bitumen")) {
      return BimMaterialClass.ASPHALT
    }
    if (tokens.contains("paving") || tokens.contains("walkway") || tokens.contains("sidewalk") ||
      tokens.contains("paver") || tokens.contains("bruschatka") || tokens.contains("yo'lka") ||
      tokens.contains("tile") || tokens.contains("kafel") || tokens.contains("plitka") ||
      tokens.contains("sink") || tokens.contains("toilet") || tokens.contains("bath") ||
      tokens.contains("sanitary") || tokens.contains("porcelain") || tokens.contains("ceramic")
    ) {
      return BimMaterialClass.PAVING
    }
    if (tokens.contains("earth") || tokens.contains("soil") || tokens.contains("tuproq") ||
      tokens.contains("yer")
    ) {
      return BimMaterialClass.EARTH
    }
    if (tokens.contains("roof") || tokens.contains("tom") || rawKind == "roof") {
      return BimMaterialClass.ROOF
    }
    if (tokens.contains("wood") || tokens.contains("timber") || tokens.contains("laminate") ||
      tokens.contains("parquet") || tokens.contains("yog'och") || tokens.contains("furniture") ||
      tokens.contains("casework") || tokens.contains("chair") || tokens.contains("table") ||
      tokens.contains("desk") || tokens.contains("sofa") || tokens.contains("cabinet") ||
      tokens.contains("shelf") || rawKind == "door" ||
      (rawKind == "window" && !tokens.contains("metal") && !tokens.contains("aluminum"))
    ) {
      return BimMaterialClass.WOOD
    }
    if (tokens.contains("metal") || tokens.contains("steel") || tokens.contains("aluminum") ||
      tokens.contains("iron") || tokens.contains("copper") || tokens.contains("brass") ||
      tokens.contains("bronze") || tokens.contains("chrome") || tokens.contains("mullion") ||
      tokens.contains("railing") || tokens.contains("baluster") || tokens.contains("pipe") ||
      tokens.contains("duct") || tokens.contains("conduit") || tokens.contains("po'lat") ||
      tokens.contains("temir") || tokens.contains("metall")
    ) {
      return BimMaterialClass.METAL
    }
    if (tokens.contains("plaster") || tokens.contains("gypsum") || tokens.contains("gips") ||
      tokens.contains("suvoq") || tokens.contains("drywall") ||
      ((rawKind == "wall" || rawKind == "ceiling") && (tokens.contains("paint") || tokens.contains("bo'yoq") || tokens.contains("interior") || tokens.contains("partition")))
    ) {
      return BimMaterialClass.PLASTER
    }
    if (rawKind == "window") {
      return BimMaterialClass.WOOD
    }
    if (tokens.contains("brick") || tokens.contains("g'isht") || tokens.contains("gisht")) {
      return BimMaterialClass.BRICK
    }
    if (tokens.contains("concrete") || tokens.contains("beton") || tokens.contains("cement") ||
      rawKind == "column" || rawKind == "beam"
    ) {
      return BimMaterialClass.CONCRETE
    }
    if (rawKind == "wall") {
      return BimMaterialClass.PLASTER
    }
    return BimMaterialClass.CONCRETE
  }

  fun wallSurfaceVariant(objectData: SceneObject): String {
    if (isGenericWall(objectData)) return "generic"
    return when (classifyMaterial(objectData)) {
      BimMaterialClass.GLASS -> "glass"
      BimMaterialClass.WOOD -> "wood"
      BimMaterialClass.PAVING -> "tile"
      BimMaterialClass.CONCRETE -> "concrete"
      BimMaterialClass.BRICK -> "brick"
      BimMaterialClass.METAL -> "concrete"
      BimMaterialClass.PLASTER -> "plaster"
      BimMaterialClass.FOLIAGE, BimMaterialClass.GRASS -> "concrete"
      else -> {
        val patternType = objectData.metadata["pattern_type"]?.trim()?.lowercase().orEmpty()
        val category = objectData.metadata["wall_type_category"]?.trim()?.lowercase().orEmpty()
        val combined = materialTokens(objectData)
        when {
          combined.contains("interior") || category == "interior" || combined.contains("partition") ||
            combined.contains("gips") || combined.contains("plaster") -> "plaster"
          patternType == "tilegrid" || patternType == "herringbone" || combined.contains("tile") ||
            combined.contains("kafel") || combined.contains("plitka") -> "tile"
          else -> "plaster"
        }
      }
    }
  }

  fun wallSurfaceKind(objectData: SceneObject): Float = when (wallSurfaceVariant(objectData)) {
    "brick" -> 0.0f
    "plaster", "generic" -> 1.0f
    "concrete" -> 2.0f
    "glass" -> 3.0f
    "wood" -> 4.0f
    "tile" -> 5.0f
    else -> 1.0f
  }

  fun floorSurfaceKind(objectData: SceneObject): Float {
    val patternType = objectData.metadata["pattern_type"]?.trim()?.lowercase().orEmpty()
    if (patternType == "woodplank") return 2.0f
    if (patternType == "tilegrid" || patternType == "herringbone") return 4.0f
    if (patternType == "concretestipple") return 1.0f
    if (patternType == "brick" || patternType == "roofribbed") return 5.0f

    return when (classifyMaterial(objectData)) {
      BimMaterialClass.ASPHALT -> 0.0f
      BimMaterialClass.WOOD -> 2.0f
      BimMaterialClass.GRASS, BimMaterialClass.FOLIAGE, BimMaterialClass.EARTH, BimMaterialClass.WATER -> 3.0f
      BimMaterialClass.PAVING -> 4.0f
      BimMaterialClass.BRICK, BimMaterialClass.ROOF -> 5.0f
      BimMaterialClass.CONCRETE, BimMaterialClass.GLASS, BimMaterialClass.METAL, BimMaterialClass.PLASTER -> 1.0f
    }
  }

  fun stairSurfaceVariant(objectData: SceneObject): String? {
    val typeName = objectData.metadata["stair_type_name"]?.trim()?.lowercase().orEmpty()
    return if (typeName.contains("assembled") || typeName.contains("timber") || typeName.contains("yig'ma")) {
      "assembled"
    } else {
      null
    }
  }

  fun parseHexRgba(hex: String?): FloatArray? {
    if (hex.isNullOrBlank()) return null
    val clean = hex.trim().removePrefix("#")
    return try {
      when (clean.length) {
        6 -> {
          val r = clean.substring(0, 2).toInt(16) / 255.0f
          val g = clean.substring(2, 4).toInt(16) / 255.0f
          val b = clean.substring(4, 6).toInt(16) / 255.0f
          floatArrayOf(r, g, b, 1.0f)
        }
        8 -> {
          val a = clean.substring(0, 2).toInt(16) / 255.0f
          val r = clean.substring(2, 4).toInt(16) / 255.0f
          val g = clean.substring(4, 6).toInt(16) / 255.0f
          val b = clean.substring(6, 8).toInt(16) / 255.0f
          floatArrayOf(r, g, b, a)
        }
        else -> null
      }
    } catch (_: Throwable) {
      null
    }
  }

  fun kindColor(kind: String): FloatArray {
    return when (kind) {
      "wall" -> floatArrayOf(0.50f, 0.53f, 0.57f, 1f)
      "door" -> floatArrayOf(0.30f, 0.18f, 0.10f, 1f)
      "window" -> floatArrayOf(0.16f, 0.40f, 0.54f, 0.38f)
      "slab" -> floatArrayOf(0.44f, 0.48f, 0.53f, 1f)
      "floor" -> floatArrayOf(0.46f, 0.32f, 0.20f, 1f)
      "ceiling" -> floatArrayOf(0.68f, 0.68f, 0.64f, 1f)
      "roof" -> floatArrayOf(0.28f, 0.14f, 0.11f, 1f)
      "column" -> floatArrayOf(0.40f, 0.44f, 0.49f, 1f)
      "beam" -> floatArrayOf(0.32f, 0.37f, 0.42f, 1f)
      "stair" -> floatArrayOf(0.46f, 0.48f, 0.53f, 1f)
      "room" -> floatArrayOf(0.26f, 0.43f, 0.35f, 0.18f)
      "proxy" -> floatArrayOf(0.42f, 0.32f, 0.20f, 1f)
      else -> floatArrayOf(0.40f, 0.45f, 0.50f, 1f)
    }
  }

  fun revitShadedColor(
    kind: String,
    wallVariant: String?,
    floorKind: Float?,
    stairVariant: String? = null,
    isGlass: Boolean = false,
    viewportTheme: String? = null,
  ): FloatArray {
    val base = when {
      isGlass -> floatArrayOf(0.68f, 0.84f, 0.95f, 0.35f)
      kind == "wall" && wallVariant == "brick" -> floatArrayOf(0.78f, 0.44f, 0.34f, 1.0f)
      kind == "wall" && wallVariant == "generic" -> floatArrayOf(0.86f, 0.87f, 0.89f, 1.0f)
      kind == "wall" && wallVariant == "concrete" -> floatArrayOf(0.72f, 0.74f, 0.76f, 1.0f)
      kind == "wall" && wallVariant == "glass" -> floatArrayOf(0.68f, 0.84f, 0.95f, 0.35f)
      kind == "wall" -> floatArrayOf(0.88f, 0.87f, 0.85f, 1.0f)
      kind == "door" -> floatArrayOf(0.72f, 0.48f, 0.28f, 1.0f)
      kind == "window" -> floatArrayOf(0.24f, 0.26f, 0.28f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 0.0f -> floatArrayOf(0.24f, 0.25f, 0.26f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 2.0f -> floatArrayOf(0.72f, 0.54f, 0.34f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 3.0f -> floatArrayOf(0.38f, 0.62f, 0.28f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 4.0f -> floatArrayOf(0.72f, 0.70f, 0.66f, 1.0f)
      kind == "slab" || kind == "floor" -> floatArrayOf(0.74f, 0.76f, 0.78f, 1.0f)
      kind == "ceiling" -> floatArrayOf(0.92f, 0.92f, 0.92f, 1.0f)
      kind == "roof" -> floatArrayOf(0.52f, 0.38f, 0.34f, 1.0f)
      kind == "column" -> floatArrayOf(0.58f, 0.62f, 0.66f, 1.0f)
      kind == "beam" -> floatArrayOf(0.56f, 0.60f, 0.64f, 1.0f)
      kind == "stair" && stairVariant == "assembled" -> floatArrayOf(0.74f, 0.52f, 0.32f, 1.0f)
      kind == "stair" -> floatArrayOf(0.72f, 0.74f, 0.76f, 1.0f)
      kind == "site" || kind == "ground" -> floatArrayOf(0.38f, 0.62f, 0.28f, 1.0f)
      kind == "proxy" -> floatArrayOf(0.64f, 0.60f, 0.55f, 1.0f)
      else -> floatArrayOf(0.75f, 0.76f, 0.78f, 1.0f)
    }
    val themeScale = when (viewportTheme) {
      "amoledBlack" -> 0.90f
      else -> 1.0f
    }
    return floatArrayOf(
      base[0] * themeScale,
      base[1] * themeScale,
      base[2] * themeScale,
      base[3],
    )
  }

  fun effectiveKind(objectData: SceneObject): String {
    val rawKind = normalizeKind(objectData.kind)
    if (rawKind != "proxy") return rawKind
    val matCat = objectData.materialCategory.trim().lowercase()
    if (matCat.startsWith("wall:")) return "wall"
    if (matCat == "wood" || matCat == "detail:wood") return "door"
    if (matCat == "roof") return "roof"
    if (matCat == "floor") return "floor"
    if (matCat == "stair") return "stair"
    if (matCat == "glass" || matCat == "detail:glass") return "window"
    if (matCat == "grass" || matCat == "earth" || matCat == "soil" || matCat == "water" ||
      matCat == "foliage" || matCat == "detail:foliage" || matCat == "planting"
    ) return "site"
    val metaCat = (objectData.metadata["category"] ?: objectData.metadata["Category"] ?: objectData.metadata["element_name"] ?: objectData.metadata["name"] ?: "").lowercase()
    return when {
      metaCat.contains("glass") || metaCat.contains("glazed") || metaCat.contains("curtain") || metaCat.contains("window") -> "window"
      metaCat.contains("door") || metaCat.contains("furniture") || metaCat.contains("table") || metaCat.contains("chair") || metaCat.contains("desk") -> "door"
      metaCat.contains("roof") -> "roof"
      metaCat.contains("floor") || metaCat.contains("slab") -> "floor"
      metaCat.contains("wall") || metaCat.contains("partition") || metaCat.contains("rainscreen") -> "wall"
      metaCat.contains("stair") -> "stair"
      metaCat.contains("site") || metaCat.contains("topo") || metaCat.contains("grass") || metaCat.contains("water") ||
        metaCat.contains("tree") || metaCat.contains("plant") || metaCat.contains("shrub") || metaCat.contains("bush") ||
        metaCat.contains("foliage") || metaCat.contains("entourage") -> "site"
      else -> "proxy"
    }
  }

  fun displayBaseColor(
    objectData: SceneObject,
    displayStyle: String,
    viewportTheme: String?,
  ): FloatArray {
    val materialClass = classifyMaterial(objectData)
    val kind = effectiveKind(objectData)

    // 1. Solid (Hidden Line) rejimi:
    // Toza, me'moriy Revit Hidden Line ko'rinishi:
    // Oq/och yuzalar, yumshoq kulrang landshaft va daraxtlar, shaffof havorang oyna.
    if (displayStyle == "solid") {
      if (materialClass == BimMaterialClass.GLASS) {
        return floatArrayOf(0.76f, 0.87f, 0.96f, 0.28f)
      }
      val isDarkTheme = viewportTheme == "standardDark" || viewportTheme == "amoledBlack"
      if (materialClass == BimMaterialClass.GRASS || materialClass == BimMaterialClass.FOLIAGE) {
        return if (isDarkTheme) floatArrayOf(0.24f, 0.27f, 0.25f, 1.0f)
        else floatArrayOf(0.84f, 0.86f, 0.88f, 1.0f)
      }
      if (kind == "site" || kind == "ground" || materialClass == BimMaterialClass.EARTH) {
        return when (viewportTheme) {
          "standardDark" -> floatArrayOf(0.22f, 0.24f, 0.27f, 1.0f)
          "amoledBlack" -> floatArrayOf(0.16f, 0.17f, 0.20f, 1.0f)
          else -> floatArrayOf(0.91f, 0.92f, 0.93f, 1.0f)
        }
      }
      return when (viewportTheme) {
        "standardDark" -> floatArrayOf(0.32f, 0.34f, 0.37f, 1.0f)
        "amoledBlack" -> floatArrayOf(0.24f, 0.26f, 0.29f, 1.0f)
        else -> floatArrayOf(0.985f, 0.988f, 0.992f, 1.0f)
      }
    }

    // 2. Shaded / Realistic rejimi:
    // Explicit material_color mavjud bo'lsa:
    val rawCustomColor = parseHexRgba(objectData.metadata["material_color"])
      ?: parseHexRgba(objectData.metadata["materialColor"])
      ?: parseHexRgba(objectData.metadata["color"])
      ?: parseHexRgba(objectData.materialCategory)

    // Revidan kelgan daraxt va o'simliklar uchun: agar rang kulrang (#808080 va h.k.) yoki yashil bo'lmasa,
    // uni tabiiy botanik yam-yashil rang bilan almashtiramiz:
    val isCustomGreen = rawCustomColor != null &&
      rawCustomColor[1] > 0.15f &&
      rawCustomColor[1] > rawCustomColor[0] * 1.05f &&
      rawCustomColor[1] > rawCustomColor[2] * 1.05f

    val isDullGray = rawCustomColor != null &&
      Math.abs(rawCustomColor[0] - rawCustomColor[1]) < 0.05f &&
      Math.abs(rawCustomColor[1] - rawCustomColor[2]) < 0.05f

    val customColor = when {
      rawCustomColor == null -> null
      materialClass == BimMaterialClass.FOLIAGE -> if (isCustomGreen) rawCustomColor else null
      materialClass == BimMaterialClass.GRASS -> if (isCustomGreen) rawCustomColor else null
      materialClass == BimMaterialClass.WOOD -> if (!isDullGray) rawCustomColor else null
      else -> rawCustomColor
    }

    if (customColor != null) {
      return customColor
    }

    // Material toifalari bo'yicha tabiiy, yorqin me'moriy ranglar:
    val color = when (materialClass) {
      BimMaterialClass.GLASS -> floatArrayOf(0.68f, 0.84f, 0.95f, 0.35f)
      BimMaterialClass.FOLIAGE -> floatArrayOf(0.18f, 0.48f, 0.16f, 1.0f) // Yam-yashil daraxtlar va butalar
      BimMaterialClass.GRASS -> floatArrayOf(0.34f, 0.60f, 0.24f, 1.0f)   // Tabiiy yashil maysazor
      BimMaterialClass.WATER -> floatArrayOf(0.40f, 0.72f, 0.86f, 0.60f)   // Moviy shaffof suv
      BimMaterialClass.ASPHALT -> floatArrayOf(0.24f, 0.25f, 0.26f, 1.0f) // Asfalt / avtoturargoh
      BimMaterialClass.PAVING -> floatArrayOf(0.72f, 0.70f, 0.66f, 1.0f)  // Yo'lak / bruschatka / kafel
      BimMaterialClass.EARTH -> floatArrayOf(0.46f, 0.36f, 0.28f, 1.0f)   // Tuproq / yer
      BimMaterialClass.BRICK -> floatArrayOf(0.78f, 0.44f, 0.34f, 1.0f)   // Me'moriy qizil g'isht
      BimMaterialClass.WOOD -> floatArrayOf(0.70f, 0.48f, 0.28f, 1.0f)    // Issiq me'moriy yog'och
      BimMaterialClass.ROOF -> floatArrayOf(0.52f, 0.38f, 0.34f, 1.0f)    // Tom qoplamasi
      BimMaterialClass.CONCRETE -> floatArrayOf(0.74f, 0.76f, 0.78f, 1.0f) // Beton konstruksiya
      BimMaterialClass.METAL -> floatArrayOf(0.42f, 0.45f, 0.49f, 1.0f)   // Me'moriy po'lat / alyuminiy / metall
      BimMaterialClass.PLASTER -> floatArrayOf(0.88f, 0.87f, 0.85f, 1.0f) // Me'moriy oqish suvoq / devor
    }

    val themeScale = when (viewportTheme) {
      "amoledBlack" -> 0.90f
      else -> 1.0f
    }
    return floatArrayOf(
      color[0] * themeScale,
      color[1] * themeScale,
      color[2] * themeScale,
      color[3],
    )
  }

  fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject) {
    instance.setParameter("surfaceKind", wallSurfaceKind(objectData))
  }

  fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject) {
    if (normalizeKind(objectData.kind) == "floor" || normalizeKind(objectData.kind) == "slab") {
      instance.setParameter("floorKind", floorSurfaceKind(objectData))
    }
  }

  fun applyDisplayStyle(instance: MaterialInstance, displayStyle: String) {
    instance.setParameter("displayShade", if (displayStyle == "shaded") 1.0f else 0.0f)
  }

  fun applyPbrParams(
    instance: MaterialInstance,
    objectData: SceneObject,
    kindOverride: String? = null,
    materialCategoryOverride: String? = null,
  ) {
    val pbr = ViewportArchitecturalMaterialPolicy.pbrForObject(
      objectData = objectData,
      kindOverride = kindOverride,
      materialCategoryOverride = materialCategoryOverride,
    )
    instance.setParameter(
      "pbrParams",
      pbr.roughness,
      pbr.metallic,
      pbr.reflectance,
      pbr.textureScaleMeters,
    )
  }

  fun viewportEdgeColor(theme: String): FloatArray =
    if (theme == "light") {
      floatArrayOf(0.16f, 0.19f, 0.23f, 0.78f)
    } else {
      floatArrayOf(0.72f, 0.77f, 0.80f, 0.88f)
    }

  fun viewportGridColor(theme: String): FloatArray =
    if (theme == "light") {
      floatArrayOf(0.30f, 0.36f, 0.37f, 0.08f)
    } else {
      floatArrayOf(0.78f, 0.82f, 0.84f, 0.045f)
    }

  fun viewportGroundColor(theme: String): FloatArray =
    if (theme == "light") {
      floatArrayOf(0.95f, 0.955f, 0.95f, 1.0f)
    } else if (theme == "amoledBlack") {
      floatArrayOf(0.0f, 0.0f, 0.0f, 1.0f)
    } else {
      floatArrayOf(0.125f, 0.141f, 0.153f, 1.0f)
    }
}
