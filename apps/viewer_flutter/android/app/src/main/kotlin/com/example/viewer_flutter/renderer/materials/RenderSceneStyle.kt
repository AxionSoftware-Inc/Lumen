package com.example.viewer_flutter

import com.google.android.filament.MaterialInstance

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

  fun wallSurfaceVariant(objectData: SceneObject): String {
    val isGlassMeta = objectData.metadata["is_glass"]?.trim()?.lowercase() == "true"
    val typeName = objectData.metadata["wall_type_name"]?.trim()?.lowercase().orEmpty()
    val category = objectData.metadata["wall_type_category"]?.trim()?.lowercase().orEmpty()
    val layerProfile = objectData.metadata["layer_profile"]?.trim()?.lowercase().orEmpty()
    val materialName = objectData.metadata["material_name"]?.trim()?.lowercase().orEmpty()
    val patternType = objectData.metadata["pattern_type"]?.trim()?.lowercase().orEmpty()
    val cacheSurface = objectData.materialCategory.trim().lowercase()
    val name = objectData.metadata["name"]?.trim()?.lowercase().orEmpty()
    val elemName = objectData.metadata["element_name"]?.trim()?.lowercase().orEmpty()
    val combined = "$typeName $name $elemName $category $layerProfile $materialName $cacheSurface"

    return when {
      isGlassMeta -> "glass"
      category == "glass" || category.contains("curtain") -> "glass"
      combined.contains("glass") || combined.contains("shisha") || combined.contains("oyna") ||
        combined.contains("curtain") || combined.contains("vitraj") || combined.contains("glazed") -> "glass"
      patternType == "woodplank" || combined.contains("wood") || combined.contains("timber") ||
        combined.contains("yog'och") -> "wood"
      patternType == "tilegrid" || patternType == "herringbone" || combined.contains("tile") ||
        combined.contains("kafel") || combined.contains("plitka") -> "tile"
      combined.contains("concrete") || combined.contains("beton") || patternType == "concretestipple" -> "concrete"
      combined.contains("interior") || category == "interior" || combined.contains("partition") ||
        combined.contains("gips") -> "plaster"
      combined.contains("brick") || combined.contains("g'isht") || combined.contains("gisht") ||
        patternType == "brick" || patternType == "roofribbed" ||
        combined.contains("exterior") || category == "exterior" || combined.contains("rainscreen") -> "brick"
      else -> "brick"
    }
  }

  fun wallSurfaceKind(objectData: SceneObject): Float = when (wallSurfaceVariant(objectData)) {
    "brick" -> 0.0f
    "plaster" -> 1.0f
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

    val value = (
      objectData.metadata["material_name"]
        ?: objectData.metadata["floor_type"]
        ?: objectData.metadata["floor_type_name"]
        ?: objectData.materialCategory
      ).trim().lowercase()
    return when {
      value.contains("brick") || value.contains("g'isht") || value.contains("gisht") -> 5.0f
      value.contains("asphalt") || value.contains("bitumen") -> 0.0f
      value.contains("wood") || value.contains("timber") ||
        value.contains("laminate") || value.contains("parquet") ||
        value.contains("eman") || value.contains("yog'och") -> 2.0f
      value.contains("grass") || value.contains("lawn") ||
        value.contains("landscape") || value.contains("maysazor") -> 3.0f
      value.contains("paving") || value.contains("walkway") ||
        value.contains("sidewalk") || value.contains("paver") ||
        value.contains("bruschatka") || value.contains("yo'lka") -> 4.0f
      else -> 1.0f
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
      kind == "wall" && wallVariant == "concrete" -> floatArrayOf(0.72f, 0.74f, 0.76f, 1.0f)
      kind == "wall" && wallVariant == "glass" -> floatArrayOf(0.68f, 0.84f, 0.95f, 0.35f)
      kind == "wall" -> floatArrayOf(0.88f, 0.87f, 0.85f, 1.0f)
      kind == "door" -> floatArrayOf(0.72f, 0.48f, 0.28f, 1.0f)
      kind == "window" -> floatArrayOf(0.24f, 0.26f, 0.28f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 0.0f -> floatArrayOf(0.31f, 0.33f, 0.35f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 2.0f -> floatArrayOf(0.72f, 0.54f, 0.34f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 3.0f -> floatArrayOf(0.42f, 0.68f, 0.36f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 4.0f -> floatArrayOf(0.68f, 0.65f, 0.60f, 1.0f)
      kind == "slab" || kind == "floor" -> floatArrayOf(0.74f, 0.76f, 0.78f, 1.0f)
      kind == "ceiling" -> floatArrayOf(0.92f, 0.92f, 0.92f, 1.0f)
      kind == "roof" -> floatArrayOf(0.52f, 0.38f, 0.34f, 1.0f)
      kind == "column" -> floatArrayOf(0.58f, 0.62f, 0.66f, 1.0f)
      kind == "beam" -> floatArrayOf(0.56f, 0.60f, 0.64f, 1.0f)
      kind == "stair" && stairVariant == "assembled" -> floatArrayOf(0.74f, 0.52f, 0.32f, 1.0f)
      kind == "stair" -> floatArrayOf(0.72f, 0.74f, 0.76f, 1.0f)
      kind == "site" || kind == "ground" -> floatArrayOf(0.86f, 0.88f, 0.89f, 1.0f)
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
    if (matCat == "wood") return "door"
    if (matCat == "roof") return "roof"
    if (matCat == "floor") return "floor"
    if (matCat == "stair") return "stair"
    if (matCat == "glass") return "window"
    if (matCat == "grass" || matCat == "earth" || matCat == "soil" || matCat == "water") return "site"
    val metaCat = (objectData.metadata["category"] ?: objectData.metadata["Category"] ?: objectData.metadata["element_name"] ?: objectData.metadata["name"] ?: "").lowercase()
    return when {
      metaCat.contains("glass") || metaCat.contains("glazed") || metaCat.contains("curtain") || metaCat.contains("window") -> "window"
      metaCat.contains("door") || metaCat.contains("furniture") || metaCat.contains("table") || metaCat.contains("chair") || metaCat.contains("desk") -> "door"
      metaCat.contains("roof") -> "roof"
      metaCat.contains("floor") || metaCat.contains("slab") -> "floor"
      metaCat.contains("wall") || metaCat.contains("partition") || metaCat.contains("rainscreen") -> "wall"
      metaCat.contains("stair") -> "stair"
      metaCat.contains("site") || metaCat.contains("topo") || metaCat.contains("grass") || metaCat.contains("water") -> "site"
      else -> "proxy"
    }
  }

  fun displayBaseColor(
    objectData: SceneObject,
    displayStyle: String,
    viewportTheme: String?,
  ): FloatArray {
    val kind = effectiveKind(objectData)
    val isGlass = objectData.materialCategory.contains("glass", ignoreCase = true) ||
      (kind == "window") ||
      (kind == "wall" && wallSurfaceVariant(objectData) == "glass")

    // 1-Variant: Klassik BIM / Revit "Solid" (Hidden Line) standarti.
    // Solid rejimida butun model toza monoxrom me'moriy palitrada chiziladi:
    // devorlar, deraza ramkalari, pollar, plitalar va yer neytral me'moriy fonda,
    // faqat oyna yengil shaffoflikda va qirralar qora chiziqda ko'rinadi.
    if (displayStyle == "solid") {
      if (kind == "wall") {
        return when (wallSurfaceVariant(objectData)) {
          "glass" -> floatArrayOf(0.70f, 0.85f, 0.95f, 0.30f)
          else -> floatArrayOf(0.78f, 0.79f, 0.80f, 1.0f)
        }
      } else if (kind == "window") {
        return if (isGlass) {
          floatArrayOf(0.70f, 0.85f, 0.95f, 0.30f)
        } else {
          floatArrayOf(0.40f, 0.42f, 0.45f, 1.0f)
        }
      } else if (kind == "door") {
        return floatArrayOf(0.86f, 0.82f, 0.76f, 1.0f)
      } else if (kind == "roof") {
        return floatArrayOf(0.76f, 0.72f, 0.70f, 1.0f)
      }
      val surface = when (viewportTheme) {
        "standardDark" -> 0.34f
        "amoledBlack" -> 0.24f
        else -> 0.82f
      }
      return floatArrayOf(surface, surface, surface, 1.0f)
    }

    // Shaded / Realistic rejimlari uchun to'liq tabiiy material ranglari:
    val customColor = parseHexRgba(objectData.metadata["material_color"])
      ?: parseHexRgba(objectData.metadata["materialColor"])
      ?: parseHexRgba(objectData.materialCategory)

    if (customColor != null) {
      return customColor
    }

    val matCat = objectData.materialCategory.trim().lowercase()
    val metaName = (objectData.metadata["material_name"] ?: objectData.metadata["name"] ?: objectData.metadata["element_name"] ?: "").lowercase()
    val floorType = (objectData.metadata["floor_type"] ?: objectData.metadata["floor_type_name"] ?: "").lowercase()
    val wallType = (objectData.metadata["wall_type_name"] ?: "").lowercase()
    val combinedName = "$matCat $metaName $floorType $wallType"

    // Material toifalari va nomlari bo'yicha tabiiy ranglar:
    if (combinedName.contains("grass") || combinedName.contains("maysazor") || combinedName.contains("lawn") || combinedName.contains("landscape")) {
      return floatArrayOf(0.41f, 0.54f, 0.26f, 1.0f) // Yashil maysazor (#688942)
    }
    if (combinedName.contains("water") || combinedName.contains("suv") || combinedName.contains("pool") || combinedName.contains("lake") || combinedName.contains("pond")) {
      return floatArrayOf(0.42f, 0.76f, 0.85f, 0.50f) // Moviy suv (#6CC3D9)
    }
    if (combinedName.contains("earth") || combinedName.contains("soil") || combinedName.contains("yer") || combinedName.contains("tuproq")) {
      return floatArrayOf(0.31f, 0.23f, 0.15f, 1.0f) // Tabiiy tuproq/yer (#503A26)
    }
    if (combinedName.contains("asphalt") || combinedName.contains("bitumen")) {
      return floatArrayOf(0.25f, 0.25f, 0.25f, 1.0f) // To'q kulrang asfalt
    }
    if (combinedName.contains("paving") || combinedName.contains("walkway") || combinedName.contains("paver")) {
      return floatArrayOf(0.72f, 0.70f, 0.65f, 1.0f) // Paved walkway
    }
    if (combinedName.contains("brick") || combinedName.contains("g'isht") || combinedName.contains("gisht")) {
      return floatArrayOf(0.78f, 0.44f, 0.34f, 1.0f) // G'isht
    }
    if (combinedName.contains("wood") || combinedName.contains("timber") || combinedName.contains("yog'och")) {
      return floatArrayOf(0.72f, 0.48f, 0.28f, 1.0f) // Yog'och
    }
    if (combinedName.contains("concrete") || combinedName.contains("beton")) {
      return floatArrayOf(0.68f, 0.70f, 0.72f, 1.0f) // Beton
    }

    return revitShadedColor(
      kind,
      if (kind == "wall") wallSurfaceVariant(objectData) else null,
      if (kind == "floor" || kind == "slab") floorSurfaceKind(objectData) else null,
      if (kind == "stair") stairSurfaceVariant(objectData) else null,
      isGlass = isGlass,
      viewportTheme = viewportTheme,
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

  fun viewportEdgeColor(theme: String): FloatArray =
    if (theme == "light") {
      floatArrayOf(0.22f, 0.25f, 0.29f, 0.85f)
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
