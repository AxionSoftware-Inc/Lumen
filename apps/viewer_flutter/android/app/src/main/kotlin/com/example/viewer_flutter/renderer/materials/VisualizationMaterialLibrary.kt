package com.example.viewer_flutter.renderer.materials

import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.android.TextureHelper
import com.google.android.filament.filamat.MaterialBuilder
import com.google.android.filament.filamat.MaterialPackage
import java.io.File
import java.io.InputStream
import java.util.Collections
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.roundToInt
import org.json.JSONArray
import org.json.JSONObject

internal data class MaterialTuning(
  val reflectance: Float = 0.5f,
  val clearCoat: Float = 0f,
  val emission: Float = 0f,
  val opacity: Float = 1f,
  /** Procedural shader profile: wood, stone, metal, textile, leather, tile, plaster, paint, rubber or lawn. */
  val profile: Float = 0f,
  val variation: Float = 0.5f,
  val wear: Float = 0.12f,
  val dirt: Float = 0.08f,
)

internal interface MaterialDefinition {
  val id: String
  val title: String
  val swatch: Int
  val pattern: Float
  val roughness: Float
  val metallic: Float
  val optical: OpticalSurface?
  val textureMeters: Float?
  val group: String
  val tuning: MaterialTuning
}

internal enum class ViewportMaterial(
  override val id: String,
  override val title: String,
  override val swatch: Int,
  override val pattern: Float,
  override val roughness: Float,
  override val metallic: Float = 0f,
  override val optical: OpticalSurface? = null,
  override val textureMeters: Float? = null,
  override val tuning: MaterialTuning = MaterialTuning(),
) : MaterialDefinition {
  OAK("oak", "Eman", 0xa8794c, 1f, 0.43f, textureMeters = 0.68f,
    tuning = MaterialTuning(profile = 1f, variation = .72f, wear = .18f, dirt = .12f)),
  WALNUT("walnut", "Yong‘oq yog‘ochi", 0x704127, 1f, 0.34f,
    tuning = MaterialTuning(reflectance = 0.42f, clearCoat = 0.10f, profile = 1f,
      variation = .86f, wear = .22f, dirt = .16f)),
  CONCRETE("concrete", "Beton", 0xacadab, 0f, 0.82f, textureMeters = 1.10f,
    tuning = MaterialTuning(profile = 7f, variation = .42f, wear = .30f, dirt = .24f)),
  LIMESTONE("limestone", "Tosh plitka", 0xc5b497, 2f, 0.64f, textureMeters = 0.85f,
    tuning = MaterialTuning(profile = 2f, variation = .56f, wear = .18f, dirt = .12f)),
  MARBLE("marble", "Oq marmar", 0xd9d5ca, 2f, 0.22f,
    tuning = MaterialTuning(reflectance = 0.48f, clearCoat = 0.08f, profile = 2f,
      variation = .48f, wear = .14f, dirt = .08f)),
  TRAVERTINE("travertine", "Travertin", 0xb89d7b, 2f, 0.58f,
    tuning = MaterialTuning(profile = 2f, variation = .62f, wear = .22f, dirt = .18f)),
  PLASTER("plaster", "Ohak suvoq", 0xd8d0c2, 0f, 0.92f,
    tuning = MaterialTuning(profile = 7f, variation = .36f, wear = .34f, dirt = .22f)),
  CERAMIC("ceramic", "Keramika", 0xdedfd9, 3f, 0.23f, textureMeters = 0.72f,
    tuning = MaterialTuning(profile = 6f, variation = .5f, wear = .12f, dirt = .08f)),
  ASPHALT("asphalt", "Asfalt", 0x49484a, 0f, 0.83f, textureMeters = 1.20f,
    tuning = MaterialTuning(profile = 7f, variation = .28f, wear = .42f, dirt = .30f)),
  BRICK("brick", "G‘isht", 0x9a523a, 2f, 0.80f, textureMeters = 1.15f,
    tuning = MaterialTuning(profile = 2f, variation = .72f, wear = .28f, dirt = .20f)),
  STEEL("steel", "Po‘lat", 0xcfd6dc, 4f, 0.34f, 0.72f,
    tuning = MaterialTuning(profile = 3f, variation = .62f, wear = .16f, dirt = .12f)),
  BRUSHED_ALUMINUM("brushed_aluminum", "Cho‘tkalangan alyuminiy", 0xb8c0c5, 4f, 0.24f, 0.92f,
    tuning = MaterialTuning(reflectance = 0.52f, profile = 3f, variation = .80f, wear = .10f, dirt = .06f)),
  PLASTIC("plastic", "Plastik", 0x77818a, 0f, 0.34f,
    tuning = MaterialTuning(reflectance = .44f, clearCoat = .12f, profile = 8f,
      variation = .60f, wear = .14f, dirt = .12f)),
  PAINTED_METAL("painted_metal", "Bo‘yalgan metall", 0x344a62, 4f, 0.29f, 0.68f,
    tuning = MaterialTuning(reflectance = 0.44f, clearCoat = 0.28f, profile = 8f,
      variation = .58f, wear = .24f, dirt = .16f)),
  BRONZE("bronze", "Bronza", 0xba8958, 4f, 0.28f, 1f,
    tuning = MaterialTuning(profile = 3f, variation = .54f, wear = .22f, dirt = .18f)),
  BRASS("brass", "Latun", 0xc18b42, 4f, 0.20f, 1f,
    tuning = MaterialTuning(reflectance = 0.50f, clearCoat = 0.12f, profile = 3f,
      variation = .48f, wear = .18f, dirt = .14f)),
  FABRIC("fabric", "Mato", 0x8c7770, 0f, 0.98f,
    tuning = MaterialTuning(profile = 4f, variation = .72f, wear = .16f, dirt = .12f)),
  RUBBER("rubber", "Rezina", 0x242628, 0f, 0.88f,
    tuning = MaterialTuning(profile = 9f, variation = .48f, wear = .24f, dirt = .22f)),
  DARK_OAK("dark_oak", "To‘q eman", 0x4c2b1d, 1f, 0.38f,
    tuning = MaterialTuning(reflectance = .42f, clearCoat = .08f, profile = 1f,
      variation = .92f, wear = .28f, dirt = .20f)),
  GRANITE("granite", "Granit", 0x777b7b, 2f, 0.52f,
    tuning = MaterialTuning(profile = 2f, variation = .88f, wear = .20f, dirt = .14f)),
  TERRAZZO("terrazzo", "Terrazzo", 0xc2b9a7, 2f, 0.42f,
    tuning = MaterialTuning(profile = 2f, variation = .98f, wear = .18f, dirt = .12f)),
  MICROCEMENT("microcement", "Mikrobeton", 0xaaa9a4, 0f, 0.72f,
    tuning = MaterialTuning(profile = 7f, variation = .56f, wear = .28f, dirt = .22f)),
  PORCELAIN("porcelain", "Yaltiroq porcelan", 0xe1e3df, 6f, 0.16f,
    tuning = MaterialTuning(reflectance = .48f, clearCoat = .20f, profile = 6f,
      variation = .42f, wear = .10f, dirt = .06f)),
  CORTEN("corten", "Corten po‘lat", 0x874a32, 4f, 0.62f, .92f,
    tuning = MaterialTuning(profile = 3f, variation = .74f, wear = .34f, dirt = .30f)),
  LEATHER("leather", "Charm", 0x5e3425, 0f, 0.55f,
    tuning = MaterialTuning(reflectance = .38f, clearCoat = .04f, profile = 5f,
      variation = .64f, wear = .26f, dirt = .20f)),
  VELVET("velvet", "Baxmal", 0x4a1f3e, 0f, 0.94f,
    tuning = MaterialTuning(reflectance = .32f, profile = 4f, variation = .86f, wear = .16f, dirt = .12f)),
  PAINTED_WOOD("painted_wood", "Bo‘yalgan yog‘och", 0x536b75, 1f, 0.46f,
    tuning = MaterialTuning(reflectance = .42f, clearCoat = .18f, profile = 8f,
      variation = .76f, wear = .30f, dirt = .18f)),
  ASH("ash", "Qayin yog‘ochi", 0xc2a27e, 1f, 0.48f,
    tuning = MaterialTuning(profile = 1f, variation = .58f, wear = .20f, dirt = .12f)),
  BEECH("beech", "Buk yog‘ochi", 0xb9875c, 1f, 0.45f,
    tuning = MaterialTuning(reflectance = .43f, clearCoat = .06f, profile = 1f,
      variation = .68f, wear = .18f, dirt = .10f)),
  TEAK("teak", "Tik yog‘ochi", 0x8c4f2b, 1f, 0.40f,
    tuning = MaterialTuning(reflectance = .46f, clearCoat = .10f, profile = 1f,
      variation = .84f, wear = .26f, dirt = .16f)),
  MAHOGANY("mahogany", "Mahagoni yog‘ochi", 0x612c22, 1f, 0.36f,
    tuning = MaterialTuning(reflectance = .44f, clearCoat = .12f, profile = 1f,
      variation = .94f, wear = .30f, dirt = .18f)),
  BAMBOO("bamboo", "Bambuk", 0xc79a45, 1f, 0.52f,
    tuning = MaterialTuning(profile = 1f, variation = .46f, wear = .16f, dirt = .10f)),
  RECLAIMED_WOOD("reclaimed_wood", "Qayta ishlangan yog‘och", 0x6e604b, 1f, 0.72f,
    tuning = MaterialTuning(reflectance = .38f, profile = 1f, variation = .98f,
      wear = .52f, dirt = .36f)),
  ONYX("onyx", "Oniks", 0x2f343c, 2f, 0.20f,
    tuning = MaterialTuning(reflectance = .52f, clearCoat = .10f, profile = 2f,
      variation = .70f, wear = .12f, dirt = .08f)),
  SLATE("slate", "Slanets", 0x4b5056, 2f, 0.68f,
    tuning = MaterialTuning(profile = 2f, variation = .80f, wear = .28f, dirt = .20f)),
  SANDSTONE("sandstone", "Qumtosh", 0xb89062, 2f, 0.72f,
    tuning = MaterialTuning(profile = 2f, variation = .62f, wear = .26f, dirt = .18f)),
  BASALT("basalt", "Bazalt", 0x33363b, 2f, 0.55f,
    tuning = MaterialTuning(profile = 2f, variation = .92f, wear = .30f, dirt = .18f)),
  COPPER("copper", "Mis", 0xb66d3c, 4f, 0.26f, 0.96f,
    tuning = MaterialTuning(reflectance = .50f, profile = 3f, variation = .68f,
      wear = .28f, dirt = .22f)),
  IRON("iron", "Cho‘yan", 0x555960, 4f, 0.54f, 0.92f,
    tuning = MaterialTuning(reflectance = .42f, profile = 3f, variation = .58f,
      wear = .34f, dirt = .28f)),
  CHROME("chrome", "Xrom", 0xc4cbd0, 4f, 0.08f, 0.98f,
    tuning = MaterialTuning(reflectance = .60f, clearCoat = .20f, profile = 3f,
      variation = .34f, wear = .08f, dirt = .06f)),
  TITANIUM("titanium", "Titan", 0x8c9298, 4f, 0.30f, 0.86f,
    tuning = MaterialTuning(reflectance = .52f, profile = 3f, variation = .74f,
      wear = .14f, dirt = .10f)),
  GOLD("gold", "Oltin", 0xc99b42, 4f, 0.16f, 1f,
    tuning = MaterialTuning(reflectance = .54f, clearCoat = .14f, profile = 3f,
      variation = .46f, wear = .12f, dirt = .10f)),
  ABS_PLASTIC("abs_plastic", "ABS plastik", 0x3e4650, 0f, 0.42f,
    tuning = MaterialTuning(reflectance = .42f, clearCoat = .10f, profile = 8f,
      variation = .42f, wear = .16f, dirt = .12f)),
  PVC("pvc", "PVC plastik", 0xe3e1d8, 0f, 0.50f,
    tuning = MaterialTuning(reflectance = .40f, clearCoat = .08f, profile = 8f,
      variation = .32f, wear = .18f, dirt = .14f)),
  ACRYLIC("acrylic", "Akril plastik", 0x9cb8bd, 0f, 0.24f,
    tuning = MaterialTuning(reflectance = .48f, clearCoat = .22f, profile = 8f,
      variation = .24f, wear = .10f, dirt = .08f)),
  POLYCARBONATE("polycarbonate", "Polikarbonat", 0xb6c8c6, 0f, 0.30f,
    tuning = MaterialTuning(reflectance = .46f, clearCoat = .18f, profile = 8f,
      variation = .38f, wear = .14f, dirt = .10f)),
  NYLON("nylon", "Neylon plastik", 0x8f8c83, 0f, 0.54f,
    tuning = MaterialTuning(reflectance = .38f, clearCoat = .06f, profile = 8f,
      variation = .72f, wear = .22f, dirt = .16f)),
  MELAMINE("melamine", "Melamin qoplama", 0xd7c8ae, 0f, 0.44f,
    tuning = MaterialTuning(reflectance = .44f, clearCoat = .16f, profile = 8f,
      variation = .52f, wear = .24f, dirt = .14f)),
  RUBBERIZED_PLASTIC("rubberized_plastic", "Rezina qoplamali plastik", 0x303336, 0f, 0.64f,
    tuning = MaterialTuning(reflectance = .34f, clearCoat = .04f, profile = 8f,
      variation = .86f, wear = .30f, dirt = .24f)),
  LACQUERED_PLASTIC("lacquered_plastic", "Laklangan plastik", 0x9b2f37, 0f, 0.18f,
    tuning = MaterialTuning(reflectance = .50f, clearCoat = .28f, profile = 8f,
      variation = .28f, wear = .12f, dirt = .08f)),
  LINEN("linen", "Zig‘ir mato", 0xb8aa93, 0f, 0.96f,
    tuning = MaterialTuning(profile = 4f, variation = .46f, wear = .18f, dirt = .14f)),
  BOUCLE("boucle", "Bukle mato", 0x968b7f, 0f, 0.98f,
    tuning = MaterialTuning(profile = 4f, variation = .94f, wear = .20f, dirt = .18f)),
  DENIM("denim", "Denim", 0x345371, 0f, 0.86f,
    tuning = MaterialTuning(profile = 4f, variation = .78f, wear = .34f, dirt = .20f)),
  SUEDE("suede", "Zamsha", 0x936447, 0f, 0.88f,
    tuning = MaterialTuning(profile = 5f, variation = .68f, wear = .28f, dirt = .22f)),
  CANVAS("canvas", "Kanvas", 0xb69f7d, 0f, 0.94f,
    tuning = MaterialTuning(profile = 4f, variation = .58f, wear = .26f, dirt = .18f)),
  WOOL("wool", "Jun mato", 0xaaa69b, 0f, 0.99f,
    tuning = MaterialTuning(profile = 4f, variation = .88f, wear = .22f, dirt = .20f)),
  SILK("silk", "Ipak", 0xc78e9c, 0f, 0.42f,
    tuning = MaterialTuning(reflectance = .42f, clearCoat = .08f, profile = 4f,
      variation = .38f, wear = .10f, dirt = .08f)),
  TERRACOTTA("terracotta", "Terrakota", 0xb7654c, 3f, 0.72f,
    tuning = MaterialTuning(profile = 6f, variation = .68f, wear = .28f, dirt = .22f)),
  SUBWAY_TILE("subway_tile", "Metro kafel", 0xe6e3d8, 3f, 0.20f,
    tuning = MaterialTuning(reflectance = .48f, clearCoat = .18f, profile = 6f,
      variation = .34f, wear = .12f, dirt = .08f)),
  ZELLIGE("zellige", "Zellij kafel", 0x4c9b98, 3f, 0.28f,
    tuning = MaterialTuning(reflectance = .46f, clearCoat = .16f, profile = 6f,
      variation = .86f, wear = .22f, dirt = .16f)),
  MOSAIC_TILE("mosaic_tile", "Mozaika kafel", 0x6c8290, 3f, 0.24f,
    tuning = MaterialTuning(reflectance = .48f, clearCoat = .14f, profile = 6f,
      variation = .98f, wear = .16f, dirt = .12f)),
  ENCAUSTIC_TILE("encaustic_tile", "Enkaustik kafel", 0xb79e7a, 3f, 0.60f,
    tuning = MaterialTuning(profile = 6f, variation = .74f, wear = .32f, dirt = .24f)),
  COBALT_GLAZE("cobalt_glaze", "Kobalt glazur", 0x274c8c, 3f, 0.18f,
    tuning = MaterialTuning(reflectance = .50f, clearCoat = .22f, profile = 6f,
      variation = .54f, wear = .14f, dirt = .08f)),
  STONEWARE("stoneware", "Toshkeramika", 0x9d9587, 3f, 0.48f,
    tuning = MaterialTuning(profile = 6f, variation = .62f, wear = .22f, dirt = .18f)),
  MATTE_PORCELAIN("matte_porcelain", "Mat porcelan", 0xd8d4cb, 3f, 0.34f,
    tuning = MaterialTuning(reflectance = .46f, profile = 6f, variation = .42f,
      wear = .12f, dirt = .10f)),
  ROUGHCAST("roughcast", "Dag‘al suvoq", 0xa99e8e, 0f, 0.94f,
    tuning = MaterialTuning(profile = 7f, variation = .88f, wear = .38f, dirt = .30f)),
  EXPOSED_AGGREGATE("exposed_aggregate", "Ochiq shag‘alli beton", 0x8e8a7e, 0f, 0.78f,
    tuning = MaterialTuning(profile = 7f, variation = .98f, wear = .32f, dirt = .28f)),
  STUCCO("stucco", "Stukko", 0xd1c3ad, 0f, 0.86f,
    tuning = MaterialTuning(profile = 7f, variation = .54f, wear = .30f, dirt = .24f)),
  SCREED("screed", "Qora pol qorishmasi", 0x817d78, 0f, 0.80f,
    tuning = MaterialTuning(profile = 7f, variation = .46f, wear = .36f, dirt = .30f)),
  LIME_PLASTER("lime_plaster", "Ohakli suvoq", 0xd6cfbf, 0f, 0.90f,
    tuning = MaterialTuning(profile = 7f, variation = .30f, wear = .42f, dirt = .28f)),
  POLISHED_CONCRETE("polished_concrete", "Silliqlangan beton", 0x9c9b96, 0f, 0.34f,
    tuning = MaterialTuning(reflectance = .46f, clearCoat = .06f, profile = 7f,
      variation = .64f, wear = .20f, dirt = .16f)),
  EPDM("epdm", "EPDM rezina", 0x242a2c, 0f, 0.82f,
    tuning = MaterialTuning(profile = 9f, variation = .54f, wear = .22f, dirt = .20f)),
  NEOPRENE("neoprene", "Neopren", 0x1f2529, 0f, 0.76f,
    tuning = MaterialTuning(profile = 9f, variation = .72f, wear = .26f, dirt = .22f)),
  SILICONE("silicone", "Silikon", 0xb8b9b2, 0f, 0.54f,
    tuning = MaterialTuning(reflectance = .42f, clearCoat = .08f, profile = 9f,
      variation = .32f, wear = .16f, dirt = .12f)),
  LATEX("latex", "Lateks", 0xd4b5a4, 0f, 0.40f,
    tuning = MaterialTuning(reflectance = .44f, clearCoat = .12f, profile = 9f,
      variation = .26f, wear = .18f, dirt = .14f)),
  TIRE_RUBBER("tire_rubber", "Shina rezinasi", 0x1b1d1e, 0f, 0.92f,
    tuning = MaterialTuning(profile = 9f, variation = .98f, wear = .42f, dirt = .34f)),
  CORK_RUBBER("cork_rubber", "Probka-rezina", 0x665044, 0f, 0.88f,
    tuning = MaterialTuning(profile = 9f, variation = .82f, wear = .34f, dirt = .28f)),
  TPR("tpr", "Termoplastik rezina", 0x4c5559, 0f, 0.70f,
    tuning = MaterialTuning(profile = 9f, variation = .66f, wear = .24f, dirt = .18f)),
  FOAM_RUBBER("foam_rubber", "Ko‘pik rezina", 0x9f9184, 0f, 0.98f,
    tuning = MaterialTuning(profile = 9f, variation = .90f, wear = .38f, dirt = .30f)),
  SOFT_TOUCH("soft_touch", "Soft-touch qoplama", 0x34383a, 0f, 0.62f,
    tuning = MaterialTuning(reflectance = .34f, clearCoat = .03f, profile = 9f,
      variation = .48f, wear = .30f, dirt = .24f)),
  GLASS("glass", "Shaffof shisha", 0xafceda, 0f, 0f, optical = OpticalSurface.GLASS),
  TINTED_GLASS("tinted_glass", "Rangli shisha", 0x718795, 0f, 0f, optical = OpticalSurface.TINTED_GLASS),
  LOW_E_GLASS("low_e_glass", "Low-E energiya tejamkor shisha", 0x9eb7b3, 0f, 0f,
    optical = OpticalSurface.LOW_E_GLASS),
  BRONZE_GLASS("bronze_glass", "Bronza rangli shisha", 0x9b7358, 0f, 0f,
    optical = OpticalSurface.BRONZE_GLASS),
  BLUE_GLASS("blue_glass", "Moviy shisha", 0x5f9eb4, 0f, 0f, optical = OpticalSurface.BLUE_GLASS),
  SMOKE_GLASS("smoke_glass", "Tutunrang shisha", 0x545b61, 0f, 0f,
    optical = OpticalSurface.SMOKE_GLASS),
  LAMINATED_GLASS("laminated_glass", "Laminatsiyalangan shisha", 0xb7d1d0, 0f, 0f,
    optical = OpticalSurface.LAMINATED_GLASS),
  WIRED_GLASS("wired_glass", "Armaturalangan shisha", 0x9ba5a4, 0f, 0f,
    optical = OpticalSurface.WIRED_GLASS),
  FROSTED("frosted", "Xira shisha", 0xc2d7d9, 0f, 0f, optical = OpticalSurface.FROSTED_GLASS),
  GRASS("grass", "Maysazor", 0x4f8a3a, 0f, 0.96f,
    tuning = MaterialTuning(profile = 10f, variation = .74f, wear = .10f, dirt = .18f)),
  WATER("water", "Suv", 0x468da2, 0f, 0f, optical = OpticalSurface.WATER);


  fun texturePath(map: String) = "assets/visualization/materials/${id}_$map.jpg"

  override val group get() = when {
    optical != null -> "Suv va shisha"
    id == "grass" -> "Tashqi muhit"
    tuning.profile == 1f || id in setOf("oak", "walnut", "dark_oak", "painted_wood") -> "Yog‘och"
    tuning.profile in setOf(4f, 5f) || id in setOf("fabric", "leather", "velvet") -> "Tekstil va teri"
    tuning.profile == 6f || id in setOf("ceramic", "porcelain") -> "Keramika"
    tuning.profile == 7f -> "Beton va suvoq"
    tuning.profile == 8f -> "Plastik va bo‘yoq"
    tuning.profile == 9f -> "Rezina"
    metallic > 0f -> "Metall"
    else -> "Tosh"
  }

  companion object {
    private const val CUSTOM_PREFS_KEY = "lumen_custom_materials_v1"
    private val custom = linkedMapOf<String, CustomMaterialDefinition>()
    private var customPreferences: SharedPreferences? = null
    private var customLoaded = false

    fun loadCustomMaterials(preferences: SharedPreferences?) {
      if (preferences == null || customLoaded && customPreferences === preferences) return
      customPreferences = preferences
      custom.clear()
      runCatching {
        val json = preferences.getString(CUSTOM_PREFS_KEY, null) ?: return@runCatching
        val array = JSONArray(json)
        for (index in 0 until array.length()) {
          val item = array.optJSONObject(index) ?: continue
          CustomMaterialDefinition.fromJson(item)?.let { custom[it.id] = it }
        }
      }
      customLoaded = true
    }

    fun catalog(): List<Map<String, Any>> = (entries.map {
      buildMap {
        put("id", it.id)
        put("title", it.title)
        put("swatch", it.swatch)
        put("group", it.group)
        put("procedural", it.textureMeters == null && it.optical == null)
        put("profile", it.tuning.profile.toInt())
        if (it.textureMeters != null) put("preview", it.texturePath("color"))
      }
    } + custom.values.map { it.toCatalogMap() })

    fun find(id: String): MaterialDefinition? = entries.firstOrNull { it.id == id } ?: custom[id]

    fun createCustom(
      name: String,
      swatch: Int,
      metallic: Float,
      roughness: Float,
      reflectance: Float,
      clearCoat: Float,
      emission: Float,
      pattern: Float = 0f,
      profile: Float = 0f,
      variation: Float = 0.5f,
      wear: Float = 0.18f,
      dirt: Float = 0.12f,
    ): CustomMaterialDefinition {
      val cleanName = name.trim().ifEmpty { "Yangi material" }.take(48)
      val id = "custom_${System.currentTimeMillis()}_${cleanName.lowercase(Locale.ROOT)
        .replace(Regex("[^a-z0-9]+"), "_").trim('_').take(18)}"
      val value = CustomMaterialDefinition(
        id = id,
        title = cleanName,
        swatch = swatch and 0xffffff,
        pattern = pattern.coerceIn(0f, 4f),
        roughness = roughness.coerceIn(0.02f, 1f),
        metallic = metallic.coerceIn(0f, 1f),
        tuning = MaterialTuning(
          reflectance = reflectance.coerceIn(0f, 1f),
          clearCoat = clearCoat.coerceIn(0f, 1f),
          emission = emission.coerceIn(0f, 2f),
          profile = profile.coerceIn(0f, 10f),
          variation = variation.coerceIn(0.05f, 1f),
          wear = wear.coerceIn(0f, 1f),
          dirt = dirt.coerceIn(0f, 1f),
        ),
      )
      custom[id] = value
      persistCustomMaterials()
      return value
    }

    private fun persistCustomMaterials() {
      val preferences = customPreferences ?: return
      val array = JSONArray()
      custom.values.forEach { array.put(it.toJson()) }
      preferences.edit().putString(CUSTOM_PREFS_KEY, array.toString()).apply()
    }

    private val materialWords = Regex("[\\p{L}]+")
    private val concreteNames = setOf("concrete", "beton")
    private val asphaltNames = setOf("asphalt", "asfalt", "tarmac", "street")
    private val pavingNames = setOf("paving", "paver", "pavers", "pavement", "sidewalk", "trotuar", "pave")
    private val detailNames = setOf("paint", "decal", "marking", "stripes", "sign", "stripe")

    fun forUntexturedSurface(name: String): ViewportMaterial? {
      val words = materialWords.findAll(name.lowercase(Locale.ROOT)).map { it.value }.toSet()
      if (words.any { it in detailNames }) return null
      return when {
        words.any { it in asphaltNames } || ("black" in words && "pave" in words) -> ASPHALT
        words.any { it in concreteNames } -> CONCRETE
        words.any { it in pavingNames } -> LIMESTONE
        else -> null
      }
    }

    internal const val MAX_BUNDLED_TEX_DIM = 1024
    internal const val MAX_BUNDLED_NORMAL_DIM = 512

    fun prewarmShaders(featureLevel: Engine.FeatureLevel) {
      for (useUv0 in listOf(false, true)) {
        for (scanned in listOf(true, false)) {
          LumenMaterialCache.prewarmBytes(
            name = shaderName(scanned, useUv0, noTangents = false),
            featureLevel = featureLevel,
            signature = shaderSignature(scanned, useUv0, noTangents = false),
          ) { buildLibraryPackage(scanned = scanned, useUv0 = useUv0, noTangents = false, featureLevel = it) }
        }
      }
    }

    fun prewarmBundledEtc2(openAsset: (String) -> InputStream, presets: List<ViewportMaterial>) {
      if (!LumenTexCompressor.isAvailable) return
      val dir = LumenMaterialCache.bundledTexCacheDir() ?: return
      for (preset in presets) {
        if (preset.textureMeters == null) continue
        for (map in listOf("color", "arm")) {
          val srgb = map == "color"
          val path = preset.texturePath(map)
          val target = bundledLtexFile(dir, path, srgb)
          if (target.isFile && target.length() >= 28L) continue
          runCatching {
            val bmp = decodeScaledBitmap(openAsset, path, MAX_BUNDLED_TEX_DIM)
            try {
              val encoded = LumenTexCompressor.encodeBitmapToLtex(
                bitmap = bmp,
                isSrgb = srgb,
                preserveAlpha = false,
                maxDimension = MAX_BUNDLED_TEX_DIM,
              ) ?: return@runCatching
              val tmp = File(dir, "${target.name}.tmp")
              tmp.writeBytes(encoded)
              if (target.exists()) target.delete()
              if (!tmp.renameTo(target)) tmp.delete()
            } finally {
              bmp.recycle()
            }
          }
        }
      }
    }

    internal fun bundledLtexFile(dir: File, path: String, srgb: Boolean): File {
      val safePath = path.replace(Regex("[^A-Za-z0-9_]+"), "_").trim('_')
      return File(dir, "bundled_${safePath}_${if (srgb) "srgb" else "lin"}_${MAX_BUNDLED_TEX_DIM}.ltex")
    }

    internal fun decodeScaledBitmap(openAsset: (String) -> InputStream, path: String, maxDim: Int): Bitmap {
      val raw = openAsset(path).use { it.readBytes() }
      val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
      BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
      val srcMax = max(bounds.outWidth, bounds.outHeight)
      var sample = 1
      if (srcMax > maxDim) {
        while ((srcMax / (sample * 2)) >= maxDim) sample *= 2
      }
      val opts = BitmapFactory.Options().apply {
        inScaled = false
        inPreferredConfig = Bitmap.Config.ARGB_8888
        inSampleSize = sample
      }
      val decoded = requireNotNull(BitmapFactory.decodeByteArray(raw, 0, raw.size, opts)) {
        "Invalid material texture: $path"
      }
      val curMax = max(decoded.width, decoded.height)
      if (curMax <= maxDim) return decoded
      val ratio = maxDim.toFloat() / curMax.toFloat()
      val nw = max(1, (decoded.width * ratio).roundToInt())
      val nh = max(1, (decoded.height * ratio).roundToInt())
      return Bitmap.createScaledBitmap(decoded, nw, nh, true).also {
        if (it !== decoded) decoded.recycle()
      }
    }

    internal fun shaderName(scanned: Boolean, useUv0: Boolean, noTangents: Boolean): String = buildString {
      append(if (scanned) "LumenScanned" else "LumenArchitectural")
      if (useUv0) append("Uv")
      if (noTangents) append("Untangented")
      append("Pbr")
    }

    internal fun shaderSignature(scanned: Boolean, useUv0: Boolean, noTangents: Boolean): String =
      "${if (scanned) "scanned" else "proc"}|uv=$useUv0|nt=$noTangents|ds=1|aa=0|v09|opt=PERF|${buildLibraryShader(scanned, useUv0, noTangents)}"

    internal fun buildLibraryPackage(
      scanned: Boolean,
      useUv0: Boolean = false,
      noTangents: Boolean = false,
      featureLevel: Engine.FeatureLevel,
    ): MaterialPackage {
      val builder = MaterialBuilder().name(shaderName(scanned, useUv0, noTangents))
        .shading(if (noTangents) MaterialBuilder.Shading.UNLIT else MaterialBuilder.Shading.LIT)
        .doubleSided(true)
        .specularAntiAliasing(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "finish")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "preview")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "waveOrigin")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT2, "highlight")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "uvScale")
      if (useUv0) {
        builder.require(MaterialBuilder.VertexAttribute.UV0)
      }
      if (scanned) {
        for (map in listOf("colorMap", "normalMap", "armMap")) {
          builder.samplerParameter(
            MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT,
            MaterialBuilder.ParameterPrecision.DEFAULT, map,
          )
        }
        builder.uniformParameter(MaterialBuilder.UniformType.FLOAT, "meters")
      } else {
        builder
          .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "albedo")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "metallic")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "pattern")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "materialTuning")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "procedural")
      }
      return builder.material(buildLibraryShader(scanned, useUv0, noTangents)).build(featureLevel)
    }
  }
}

internal data class CustomMaterialDefinition(
  override val id: String,
  override val title: String,
  override val swatch: Int,
  override val pattern: Float,
  override val roughness: Float,
  override val metallic: Float,
  override val tuning: MaterialTuning,
) : MaterialDefinition {
  override val optical: OpticalSurface? = null
  override val textureMeters: Float? = null
  override val group: String = "Mening materiallarim"

  fun toCatalogMap(): Map<String, Any> = mapOf(
    "id" to id,
    "title" to title,
    "swatch" to swatch,
    "group" to group,
    "custom" to true,
    "procedural" to true,
    "profile" to tuning.profile.toInt(),
  )

  fun toJson() = JSONObject().apply {
    put("id", id); put("title", title); put("swatch", swatch)
    put("pattern", pattern.toDouble()); put("roughness", roughness.toDouble())
    put("metallic", metallic.toDouble())
    put("reflectance", tuning.reflectance.toDouble())
    put("clearCoat", tuning.clearCoat.toDouble())
    put("emission", tuning.emission.toDouble())
    put("profile", tuning.profile.toDouble())
    put("variation", tuning.variation.toDouble())
    put("wear", tuning.wear.toDouble())
    put("dirt", tuning.dirt.toDouble())
  }

  companion object {
    fun fromJson(json: JSONObject): CustomMaterialDefinition? {
      val id = json.optString("id").takeIf { it.startsWith("custom_") } ?: return null
      val title = json.optString("title", "Yangi material")
      return CustomMaterialDefinition(
        id = id,
        title = title,
        swatch = json.optInt("swatch", 0xb8a58a) and 0xffffff,
        pattern = json.optDouble("pattern", 0.0).toFloat().coerceIn(0f, 4f),
        roughness = json.optDouble("roughness", 0.6).toFloat().coerceIn(0.02f, 1f),
        metallic = json.optDouble("metallic", 0.0).toFloat().coerceIn(0f, 1f),
        tuning = MaterialTuning(
          reflectance = json.optDouble("reflectance", 0.5).toFloat().coerceIn(0f, 1f),
          clearCoat = json.optDouble("clearCoat", 0.0).toFloat().coerceIn(0f, 1f),
          emission = json.optDouble("emission", 0.0).toFloat().coerceIn(0f, 2f),
          profile = json.optDouble("profile", 0.0).toFloat().coerceIn(0f, 10f),
          variation = json.optDouble("variation", 0.5).toFloat().coerceIn(0.05f, 1f),
          wear = json.optDouble("wear", 0.18).toFloat().coerceIn(0f, 1f),
          dirt = json.optDouble("dirt", 0.12).toFloat().coerceIn(0f, 1f),
        ),
      )
    }
  }
}

internal data class MaterialFinish(
  val scale: Float = 1f,
  val relief: Float = 1f,
  val roughness: Float = 0f,
  val wear: Float = 0f,
  val dirt: Float = 0f,
) {
  companion object {
    fun from(scale: Number?, relief: Number?, roughness: Number?, wear: Number? = null, dirt: Number? = null) = MaterialFinish(
      scale.sanitized(1f, .25f, 4f), relief.sanitized(1f, 0f, 2f), roughness.sanitized(0f, -.4f, .4f),
      wear.sanitized(0f, 0f, 1f), dirt.sanitized(0f, 0f, 1f),
    )

    private fun Number?.sanitized(default: Float, min: Float, max: Float): Float =
      this?.toFloat()?.takeIf { it.isFinite() }?.coerceIn(min, max) ?: default
  }
}

internal class VisualizationMaterialLibrary(
  private val engine: Engine,
  private val optics: VisualizationOptics,
  private val openAsset: ((String) -> InputStream)?,
  private val preferences: SharedPreferences? = null,
) {
  init { ViewportMaterial.loadCustomMaterials(preferences) }
  private data class ShaderKey(val scanned: Boolean, val useUv0: Boolean, val noTangents: Boolean)
  private val compiledMaterials = mutableMapOf<ShaderKey, Material>()
  private data class TextureSet(val color: Texture, val normal: Texture, val arm: Texture)
  private val packs = mutableMapOf<ViewportMaterial, TextureSet>()
  private val defaults = mutableMapOf<MaterialDefinition, MaterialInstance>()
  private val ltexEncodingPending = Collections.synchronizedSet(HashSet<String>())
  private val predecodedBitmaps = ConcurrentHashMap<String, Bitmap>()
  private val prewarmStarted = AtomicBoolean(false)
  @Volatile private var destroyed = false
  private val sampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 2f }

  fun instance(
    preset: MaterialDefinition,
    finish: MaterialFinish,
    uvScale: Pair<Float, Float>? = null,
    useUv0: Boolean = false,
    noTangents: Boolean = false,
  ): MaterialInstance? {
    preset.optical?.let { return optics.instance(it) }
    val canShareDefault = finish == MaterialFinish() && !useUv0 && !noTangents && uvScale == null
    if (canShareDefault) defaults[preset]?.let { return it }
    return createInstance(preset, finish, uvScale, useUv0, noTangents)?.also {
      if (canShareDefault) defaults[preset] = it
    }
  }

  fun release(instance: MaterialInstance, preset: MaterialDefinition, finish: MaterialFinish) {
    if (preset.optical == null && defaults[preset] !== instance) engine.destroyMaterialInstance(instance)
  }

  fun previewInstance(
    preset: MaterialDefinition,
    finish: MaterialFinish,
    uvScale: Pair<Float, Float>? = null,
    useUv0: Boolean = false,
    noTangents: Boolean = false,
  ): MaterialInstance? {
    // Preview instances must never be shared with an already-rendered surface:
    // hover highlight or reveal animation changes uniforms independently.
    if (preset.optical != null) return instance(preset, finish)
    return createInstance(preset, finish, uvScale, useUv0, noTangents)
  }

  fun cloneOwned(
    preset: MaterialDefinition,
    finish: MaterialFinish,
    uvScale: Pair<Float, Float>? = null,
    useUv0: Boolean = false,
    noTangents: Boolean = false,
  ): MaterialInstance? {
    preset.optical?.let { return optics.instance(it) }
    return createInstance(preset, finish, uvScale, useUv0, noTangents)
  }

  fun releasePreview(instance: MaterialInstance, preset: MaterialDefinition) {
    if (preset.optical == null) engine.destroyMaterialInstance(instance)
  }

  fun isSharedDefault(instance: MaterialInstance, preset: MaterialDefinition): Boolean =
    defaults[preset] === instance

  fun isSharedAnyDefault(instance: MaterialInstance): Boolean =
    defaults.values.any { it === instance }

  fun updateFinish(instance: MaterialInstance, preset: MaterialDefinition, finish: MaterialFinish) {
    if (preset.optical != null) return
    if (instance.material.hasParameter("procedural")) {
      instance.setParameter(
        "procedural",
        preset.tuning.profile,
        preset.tuning.variation,
        (preset.tuning.wear + finish.wear).coerceIn(0f, 1f),
        (preset.tuning.dirt + finish.dirt).coerceIn(0f, 1f),
      )
    }
    instance.setFinish(finish)
  }

  fun setWave(
    instance: MaterialInstance,
    progress: Float,
    focusRadius: Float,
    maxRadius: Float,
    origin: FloatArray?,
    active: Boolean,
  ) {
    val mat = instance.material
    if (mat.hasParameter("preview")) {
      instance.setParameter(
        "preview",
        progress.coerceIn(0f, 1f),
        0.16f,
        if (active) 1f else 0f,
        maxRadius.coerceAtLeast(0.4f),
      )
    }
    if (active && origin != null && mat.hasParameter("waveOrigin")) {
      instance.setParameter("waveOrigin", origin[0], origin[1], origin[2], focusRadius.coerceAtLeast(0.45f))
    }
  }

  fun setHighlight(
    instance: MaterialInstance,
    strength: Float,
    pulse: Float,
    baseDesc: VisualizationGlbMaterials.Description?,
  ) {
    val s = strength.coerceIn(0f, 1f)
    val p = pulse.coerceIn(0f, 1f)
    val mat = instance.material
    if (mat.hasParameter("highlight")) {
      instance.setParameter("highlight", s, p)
      return
    }
    if (mat.hasParameter("emissiveFactor")) {
      val er = baseDesc?.emissiveR ?: 0f
      val eg = baseDesc?.emissiveG ?: 0f
      val eb = baseDesc?.emissiveB ?: 0f
      if (s > 0.001f) {
        val factor = (0.012f + 0.055f * p) * s
        instance.setParameter(
          "emissiveFactor",
          er + 0.18f * factor,
          eg + 0.92f * factor,
          eb + 0.78f * factor,
        )
      } else {
        instance.setParameter("emissiveFactor", er, eg, eb)
      }
      return
    }
    if (mat.hasParameter("baseColorFactor") && baseDesc != null && !baseDesc.hasColorMap) {
      if (s > 0.001f) {
        val blend = (0.08f + 0.16f * p) * s
        instance.setParameter(
          "baseColorFactor",
          baseDesc.baseColorR + (0.22f - baseDesc.baseColorR) * blend,
          baseDesc.baseColorG + (0.92f - baseDesc.baseColorG) * blend,
          baseDesc.baseColorB + (0.78f - baseDesc.baseColorB) * blend,
          baseDesc.baseColorA,
        )
      } else {
        instance.setParameter(
          "baseColorFactor",
          baseDesc.baseColorR,
          baseDesc.baseColorG,
          baseDesc.baseColorB,
          baseDesc.baseColorA,
        )
      }
    }
  }

  private fun createInstance(
    preset: MaterialDefinition,
    finish: MaterialFinish,
    uvScale: Pair<Float, Float>? = null,
    useUv0: Boolean = false,
    noTangents: Boolean = false,
  ): MaterialInstance? {
    if (preset is ViewportMaterial && preset.textureMeters != null && openAsset != null) {
      scannedInstance(preset, finish, uvScale, useUv0, noTangents)?.let { return it }
    }
    val surface = compile(scanned = false, useUv0 = useUv0, noTangents = noTangents) ?: return null
    fun linear(shift: Int): Float {
      val value = ((preset.swatch shr shift) and 0xff) / 255f
      return if (value <= 0.04045f) value / 12.92f else ((value + 0.055f) / 1.055f).pow(2.4f)
    }
    return surface.createInstance(preset.id).apply {
      setParameter("albedo", linear(16), linear(8), linear(0))
      setParameter("roughness", preset.roughness)
      setParameter("metallic", preset.metallic)
      setParameter("pattern", preset.pattern)
      setParameter(
        "materialTuning",
        preset.tuning.reflectance,
        preset.tuning.clearCoat,
        preset.tuning.emission,
        preset.tuning.opacity,
      )
      setParameter(
        "procedural",
        preset.tuning.profile,
        preset.tuning.variation,
        (preset.tuning.wear + finish.wear).coerceIn(0f, 1f),
        (preset.tuning.dirt + finish.dirt).coerceIn(0f, 1f),
      )
      setParameter("preview", 1f, 0f, 0f, 1f)
      setParameter("waveOrigin", 0f, 0f, 0f, 0f)
      setParameter("highlight", 0f, 0f)
      setParameter("uvScale", uvScale?.first ?: 1f, uvScale?.second ?: 1f, 1f, 0f)
      setFinish(finish)
    }
  }

  fun destroy() {
    destroyed = true
    defaults.values.forEach(engine::destroyMaterialInstance)
    compiledMaterials.values.forEach(engine::destroyMaterial)
    compiledMaterials.clear()
    for (pack in packs.values) {
      engine.destroyTexture(pack.color)
      engine.destroyTexture(pack.normal)
      engine.destroyTexture(pack.arm)
    }
    predecodedBitmaps.values.forEach { bmp ->
      if (!bmp.isRecycled) bmp.recycle()
    }
    predecodedBitmaps.clear()
  }

  /** Pre-decodes bundled PBR maps on a background thread so hover preview never stalls UI. */
  fun prewarmBundledBitmapsAsync() {
    val assetOpener = openAsset ?: return
    if (!prewarmStarted.compareAndSet(false, true)) return
    Thread({
      try {
        val dir = LumenMaterialCache.bundledTexCacheDir()
        val useEtc2 = dir != null && LumenTexCompressor.isAvailable && LumenTexCompressor.supportsEtc2(engine)
        for (preset in ViewportMaterial.entries) {
          if (destroyed) break
          if (preset.textureMeters == null || preset in packs) continue
          for (map in listOf("color", "normal", "arm")) {
            if (destroyed) break
            val srgb = map == "color"
            val isNormal = map == "normal"
            val path = preset.texturePath(map)
            if (!isNormal && useEtc2 && dir != null) {
              val ltexFile = ViewportMaterial.bundledLtexFile(dir, path, srgb)
              if (ltexFile.isFile && ltexFile.length() >= 28L) continue
            }
            if (predecodedBitmaps.containsKey(path)) continue
            val dim = if (isNormal) ViewportMaterial.MAX_BUNDLED_NORMAL_DIM else ViewportMaterial.MAX_BUNDLED_TEX_DIM
            runCatching {
              val bmp = ViewportMaterial.decodeScaledBitmap(assetOpener, path, dim)
              if (destroyed) {
                bmp.recycle()
              } else {
                val prev = predecodedBitmaps.putIfAbsent(path, bmp)
                if (prev != null) bmp.recycle()
              }
            }
          }
        }
      } catch (_: Throwable) {
        // Best-effort prewarm.
      }
    }, "lumen-mat-bmp-prewarm").apply {
      isDaemon = true
      priority = Thread.MIN_PRIORITY
      start()
    }
  }

  private fun MaterialInstance.setFinish(finish: MaterialFinish) {
    setParameter("finish", finish.scale, finish.relief, finish.roughness)
  }

  private fun scannedInstance(
    preset: ViewportMaterial,
    finish: MaterialFinish,
    uvScale: Pair<Float, Float>? = null,
    useUv0: Boolean = false,
    noTangents: Boolean = false,
  ): MaterialInstance? {
    val surface = compile(scanned = true, useUv0 = useUv0, noTangents = noTangents) ?: return null
    val pack = packs[preset] ?: loadPack(preset)?.also { packs[preset] = it } ?: return null
    return surface.createInstance(preset.id).apply {
      setParameter("colorMap", pack.color, sampler)
      setParameter("normalMap", pack.normal, sampler)
      setParameter("armMap", pack.arm, sampler)
      setParameter("meters", checkNotNull(preset.textureMeters))
      setParameter("preview", 1f, 0f, 0f, 1f)
      setParameter("waveOrigin", 0f, 0f, 0f, 0f)
      setParameter("highlight", 0f, 0f)
      setParameter("uvScale", uvScale?.first ?: 1f, uvScale?.second ?: 1f, 1f, 0f)
      setFinish(finish)
    }
  }

  private fun loadPack(preset: ViewportMaterial): TextureSet? {
    val loaded = mutableListOf<Texture>()
    try {
      for (map in listOf("color", "normal", "arm")) {
        loaded.add(loadTexture(preset.texturePath(map), srgb = map == "color", isNormal = map == "normal"))
      }
    } catch (error: Exception) {
      loaded.forEach(engine::destroyTexture)
      Log.w("LumenSample", "Could not load bundled material ${preset.id}", error)
      return null
    }
    Log.i("LumenSample", "Loaded bundled PBR material: ${preset.id}")
    return TextureSet(loaded[0], loaded[1], loaded[2])
  }

  private fun loadTexture(path: String, srgb: Boolean, isNormal: Boolean): Texture {
    val dir = LumenMaterialCache.bundledTexCacheDir()
    if (!isNormal && dir != null && LumenTexCompressor.isAvailable && LumenTexCompressor.supportsEtc2(engine)) {
      val ltexFile = ViewportMaterial.bundledLtexFile(dir, path, srgb)
      if (ltexFile.isFile && ltexFile.length() >= 28L) {
        LumenTexCompressor.loadTextureFromLtex(engine, ltexFile)?.let { (tex, _) -> return tex }
      } else {
        // Never compress ETC2 on the UI thread; upload decoded bitmap immediately
        // and persist compressed .ltex asynchronously for subsequent sessions.
        enqueueBackgroundLtexEncode(dir, ltexFile, path, srgb)
      }
    }

    val texDim = if (isNormal) ViewportMaterial.MAX_BUNDLED_NORMAL_DIM else ViewportMaterial.MAX_BUNDLED_TEX_DIM
    val predecoded = predecodedBitmaps.remove(path)?.takeUnless { it.isRecycled }
    val bitmap = predecoded ?: ViewportMaterial.decodeScaledBitmap(checkNotNull(openAsset), path, texDim)
    val texture = Texture.Builder()
      .width(bitmap.width).height(bitmap.height)
      .levels(32 - Integer.numberOfLeadingZeros(maxOf(bitmap.width, bitmap.height)))
      .sampler(Texture.Sampler.SAMPLER_2D)
      .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
      .format(if (srgb) Texture.InternalFormat.SRGB8_A8 else Texture.InternalFormat.RGBA8)
      .build(engine)
    try {
      TextureHelper.setBitmap(engine, texture, 0, bitmap)
      texture.generateMipmaps(engine)
      return texture
    } catch (error: Exception) {
      engine.destroyTexture(texture)
      throw error
    } finally {
      bitmap.recycle()
    }
  }

  private fun enqueueBackgroundLtexEncode(dir: File, ltexFile: File, path: String, srgb: Boolean) {
    val assetOpener = openAsset ?: return
    val cacheKey = ltexFile.name
    if (!ltexEncodingPending.add(cacheKey)) return
    Thread({
      try {
        if (ltexFile.isFile && ltexFile.length() >= 28L) return@Thread
        val bmp = ViewportMaterial.decodeScaledBitmap(assetOpener, path, ViewportMaterial.MAX_BUNDLED_TEX_DIM)
        try {
          val encoded = LumenTexCompressor.encodeBitmapToLtex(
            bitmap = bmp,
            isSrgb = srgb,
            preserveAlpha = false,
            maxDimension = ViewportMaterial.MAX_BUNDLED_TEX_DIM,
          ) ?: return@Thread
          val tmp = File(dir, "${ltexFile.name}.${System.nanoTime()}.tmp")
          tmp.writeBytes(encoded)
          if (ltexFile.exists()) ltexFile.delete()
          if (!tmp.renameTo(ltexFile)) tmp.delete()
        } finally {
          bmp.recycle()
        }
      } catch (_: Exception) {
        // Best-effort background cache warmup.
      } finally {
        ltexEncodingPending.remove(cacheKey)
      }
    }, "lumen-ltex-$cacheKey").apply {
      isDaemon = true
      priority = Thread.MIN_PRIORITY
      start()
    }
  }

  private fun compile(scanned: Boolean, useUv0: Boolean, noTangents: Boolean): Material? {
    val key = ShaderKey(scanned, useUv0, noTangents)
    compiledMaterials[key]?.let { return it }
    val name = ViewportMaterial.shaderName(scanned, useUv0, noTangents)
    val sig = ViewportMaterial.shaderSignature(scanned, useUv0, noTangents)
    return LumenMaterialCache.getOrCompile(engine, name, sig) { fl ->
      ViewportMaterial.buildLibraryPackage(scanned, useUv0, noTangents, fl)
    }?.also { compiledMaterials[key] = it }
  }
}

private const val WAVE_SHADER_FN = """
  float surfaceWaveReveal(out float waveCrest, out float echoCrest) {
    float mode = materialParams.preview.z;
    float p = materialParams.preview.x;
    if (mode < 0.5 || p >= 0.999) {
      waveCrest = 0.0;
      echoCrest = 0.0;
      return 1.0;
    }
    highp float3 wp = getUserWorldPosition();
    highp float focusR = max(materialParams.waveOrigin.w, 0.35);
    highp float maxR = max(materialParams.preview.w, focusR);
    float smoothP = p * p * (3.0 - 2.0 * p);
    float earlySweep = smoothstep(0.0, 0.72, p);
    float lateSweep = smoothstep(0.48, 1.0, p);
    highp float front = focusR * 0.95 * earlySweep
      + max(0.0, maxR * 1.08 - focusR * 0.95) * (lateSweep * lateSweep)
      + 0.02 * smoothP;
    highp float rawDist = length(wp - materialParams.waveOrigin.xyz);
    float rippleAmp = min(front * 0.06, focusR * 0.022);
    float organic = sin(wp.x * 6.5 + wp.y * 5.1 + wp.z * 6.9) * rippleAmp;
    highp float dist = max(0.0, rawDist + organic);
    float band = clamp(max(focusR * 0.16, 0.055), 0.055, 0.32);
    float signedDist = dist - front;
    float reveal = 1.0 - smoothstep(-band * 0.35, band * 0.38, signedDist);
    float nFront = signedDist / band;
    waveCrest = exp(-nFront * nFront * 5.2);
    float nEcho = (signedDist + band * 1.15) / (band * 0.85);
    echoCrest = exp(-nEcho * nEcho * 4.5) * 0.55;
    float tailFade = 1.0 - smoothstep(0.86, 1.0, p);
    waveCrest *= tailFade;
    echoCrest *= tailFade;
    return reveal;
  }
"""

private const val PROCEDURAL_NOISE_FNS = """
  highp float hashCell(highp float2 p) {
    highp float3 q = fract(p.xyx * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
  }
  float grain(highp float2 p) {
    highp float2 i = floor(p);
    highp float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float value = mix(mix(hashCell(i), hashCell(i + float2(1, 0)), f.x),
                      mix(hashCell(i + float2(0, 1)), hashCell(i + float2(1, 1)), f.x), f.y);
    return mix(value, 0.5, smoothstep(0.25, 0.85, length(fwidth(p))));
  }
  float fbm(highp float2 p) {
    float value = 0.0;
    value += grain(p) * 0.50;
    p = p * 2.03 + float2(17.1, 9.2);
    value += grain(p) * 0.25;
    p = p * 2.01 + float2(4.7, 23.4);
    value += grain(p) * 0.125;
    p = p * 2.07 + float2(31.8, 6.4);
    value += grain(p) * 0.0625;
    return value / 0.9375;
  }
  float4 surfacePattern(highp float2 p, float profile, float variation) {
    p += float2(variation * 13.7, variation * 29.1);
    float macro = fbm(p * (2.0 + variation * 2.5));
    float tone = 0.88;
    float height = 0.0;
    float roughDelta = 0.0;
    float metalDelta = 0.0;

    // 1: directional wood with rings, fibers and subtle knots.
    if (profile < 1.5) {
      highp float rings = p.x * (15.0 + variation * 10.0) + fbm(p * float2(2.4, 0.7)) * 7.0;
      float ring = cos(rings) * (1.0 - smoothstep(0.8, 2.2, fwidth(rings)));
      float fibers = grain(p * float2(190.0, 3.2));
      float knot = smoothstep(0.56, 0.82, grain(p * float2(3.0, 10.0)));
      tone = 0.90 + 0.12 * ring + 0.09 * (fibers - 0.5) - knot * 0.10;
      height = ring * 0.0022 + (fibers - 0.5) * 0.0007;
      roughDelta = 0.02 + knot * 0.06;
    // 2: marble, granite and terrazzo families.
    } else if (profile < 2.5) {
      float veins = abs(sin(p.x * (4.0 + variation * 3.0) + p.y * 2.1 + macro * 4.0));
      veins = 1.0 - smoothstep(0.76, 0.97, veins);
      float clasts = grain(p * (18.0 + variation * 18.0));
      tone = 0.79 + 0.17 * macro + 0.08 * clasts - 0.12 * veins;
      height = (clasts - 0.5) * 0.003 + veins * 0.0012;
      roughDelta = veins * 0.08;
    // 3: anisotropic metal, scratches and oxidation/dust.
    } else if (profile < 3.5) {
      float brush = grain(p * float2(260.0 + variation * 180.0, 2.4));
      float scratches = smoothstep(0.50, 0.72, grain(p * float2(22.0, 180.0)));
      float oxidation = smoothstep(0.62, 0.88, fbm(p * 1.6));
      tone = 0.93 + 0.10 * (brush - 0.5) - oxidation * 0.16 + scratches * 0.025;
      height = (brush - 0.5) * 0.00055 + scratches * 0.0008;
      roughDelta = 0.04 + oxidation * 0.22;
      metalDelta = -oxidation * 0.16;
    // 4: woven textile, including velvet-like dense fibers.
    } else if (profile < 4.5) {
      float warp = grain(p * float2(210.0 + variation * 120.0, 4.0));
      float weft = grain(p.yx * float2(190.0 + variation * 100.0, 4.0));
      float weave = 0.55 * warp + 0.45 * weft;
      tone = 0.91 + (weave - 0.5) * 0.18 + (macro - 0.5) * 0.08;
      height = (weave - 0.5) * 0.0024;
      roughDelta = 0.04;
    // 5: porous leather grain with broad tonal variation.
    } else if (profile < 5.5) {
      float pebble = fbm(p * (20.0 + variation * 18.0));
      float pores = grain(p * 260.0);
      tone = 0.84 + 0.16 * pebble + 0.05 * (pores - 0.5);
      height = (pebble - 0.5) * 0.004 + (pores - 0.5) * 0.0008;
      roughDelta = 0.06 + pores * 0.03;
    // 6: glazed ceramic/tile with real grout recesses and glaze variation.
    } else if (profile < 6.5) {
      highp float2 tile = p * (2.0 + variation * 2.0);
      highp float2 edge = 0.5 - abs(fract(tile) - 0.5);
      float aa = max(0.004, min(0.25, length(fwidth(tile))));
      float grout = 1.0 - smoothstep(0.004, 0.009 + aa, min(edge.x, edge.y));
      grout *= 1.0 - smoothstep(0.09, 0.45, aa);
      float tileTone = mix(hashCell(floor(tile)), 0.5, smoothstep(0.08, 0.38, aa));
      tone = 0.97 + (tileTone - 0.5) * 0.08 - grout * 0.48;
      height = -grout * 0.006 + (tileTone - 0.5) * 0.0005;
      roughDelta = grout * 0.16;
    // 7: concrete, plaster and asphalt macro pores.
    } else if (profile < 7.5) {
      float pores = grain(p * (65.0 + variation * 80.0));
      float cracks = smoothstep(0.68, 0.86, abs(sin(p.x * 6.0 + fbm(p * 2.5) * 4.0) *
        cos(p.y * 5.0 + fbm(p.yx * 2.2) * 3.0)));
      tone = 0.78 + 0.20 * macro + 0.06 * (pores - 0.5) - cracks * 0.08;
      height = (pores - 0.5) * 0.0025 - cracks * 0.0012;
      roughDelta = 0.05 + cracks * 0.12;
    // 8: painted/coated surfaces with chips and a softly worn clear layer.
    } else if (profile < 8.5) {
      float chips = smoothstep(0.58, 0.80, fbm(p * (3.0 + variation * 3.0)));
      float orangePeel = grain(p * 120.0);
      tone = 0.95 + (macro - 0.5) * 0.10 - chips * 0.18 + (orangePeel - 0.5) * 0.025;
      height = (orangePeel - 0.5) * 0.0012 - chips * 0.0018;
      roughDelta = 0.02 + chips * 0.18;
    // 10: living lawn surface — fine blade streaks, soft soil variation and matte look.
    } else if (profile < 10.5) {
      float bladeBands = sin(p.x * (48.0 + variation * 34.0) + fbm(p * 2.3) * 4.0);
      float blades = smoothstep(0.12, 0.88, bladeBands * 0.5 + 0.5);
      float soil = fbm(p * (6.0 + variation * 4.0));
      tone = 0.74 + 0.20 * blades + 0.10 * soil;
      height = (blades - 0.5) * 0.0022 + (soil - 0.5) * 0.0012;
      roughDelta = 0.04 + (1.0 - blades) * 0.04;
    // 9: fine matte rubber micrograin.
    } else {
      float micro = grain(p * (240.0 + variation * 120.0));
      tone = 0.88 + 0.10 * macro + 0.05 * (micro - 0.5);
      height = (micro - 0.5) * 0.0015;
      roughDelta = 0.06;
    }
    return float4(tone, height, roughDelta, metalDelta);
  }
"""

private fun buildLibraryShader(scanned: Boolean, useUv0: Boolean, noTangents: Boolean): String {
  val sb = StringBuilder()
  sb.append(WAVE_SHADER_FN)
  if (scanned) {
    sb.append(
      """
      float2 normalSlope(float3 normalSample) {
        float3 n = normalSample * 2.0 - 1.0;
        return n.xy / max(n.z, 0.35) * materialParams.finish.y;
      }
      void samplePlane(highp float2 uv, highp float2 dx, highp float2 dy,
                       out float3 color, out float3 arm, out float2 slope) {
        color = textureGrad(materialParams_colorMap, uv, dx, dy).rgb;
        arm = textureGrad(materialParams_armMap, uv, dx, dy).rgb;
        slope = normalSlope(textureGrad(materialParams_normalMap, uv, dx, dy).rgb);
      }
      void material(inout MaterialInputs material) {
        highp float3 wp = getUserWorldPosition();
        float3 color = float3(0.0);
        float3 arm = float3(0.0);
        float2 uvSlope = float2(0.0);
        float3 worldSlope = float3(0.0);
      """.trimIndent(),
    )
    if (noTangents) {
      sb.append(
        """
        highp float3 crossN = cross(dFdx(wp), dFdy(wp));
        highp float crossLen = length(crossN);
        float3 n = crossLen > 0.00001 ? crossN / crossLen : float3(0.0, 1.0, 0.0);
        """.trimIndent(),
      )
    } else {
      sb.append("    float3 n = getWorldGeometricNormalVector();\n")
    }
    if (useUv0) {
      sb.append(
        """
        highp float2 uv = getUV0() * materialParams.uvScale.xy / (materialParams.meters * materialParams.finish.x);
        samplePlane(uv, dFdx(uv), dFdy(uv), color, arm, uvSlope);
        """.trimIndent(),
      )
    } else {
      sb.append(
        """
        highp float3 p = wp / (materialParams.meters * materialParams.finish.x);
        highp float3 dx = dFdx(p);
        highp float3 dy = dFdy(p);
        float3 w = pow(max(abs(n) - 0.18, float3(0.0)), float3(4.0));
        w /= max(w.x + w.y + w.z, 0.0001);
        float3 c;
        float3 a;
        float2 s;
        if (w.x > 0.001) {
          float2 flip = float2(n.x > 0.0 ? -1.0 : 1.0, 1.0);
          samplePlane(p.zy * flip, dx.zy * flip, dy.zy * flip, c, a, s);
          color += c * w.x;
          arm += a * w.x;
          worldSlope += float3(0.0, s.y, s.x * flip.x) * w.x;
        }
        if (w.y > 0.001) {
          float2 flip = float2(n.y > 0.0 ? -1.0 : 1.0, 1.0);
          samplePlane(p.xz * flip, dx.xz * flip, dy.xz * flip, c, a, s);
          color += c * w.y;
          arm += a * w.y;
          worldSlope += float3(s.x * flip.x, 0.0, s.y) * w.y;
        }
        if (w.z > 0.001) {
          float2 flip = float2(n.z < 0.0 ? -1.0 : 1.0, 1.0);
          samplePlane(p.xy * flip, dx.xy * flip, dy.xy * flip, c, a, s);
          color += c * w.z;
          arm += a * w.z;
          worldSlope += float3(s.x * flip.x, s.y, 0.0) * w.z;
        }
        """.trimIndent(),
      )
    }
    sb.append(
      """
        float macroA = sin(wp.x * 0.037 + sin(wp.z * 0.029)) * cos(wp.z * 0.033 - cos(wp.x * 0.023));
        float macroB = sin(wp.x * 0.14 - wp.z * 0.11) * cos(wp.z * 0.13 + wp.x * 0.09);
        float macro = 0.88 + 0.09 * macroA + 0.05 * macroB;
      """.trimIndent(),
    )
    if (useUv0) {
      sb.append("    float slabSeam = 0.0;\n")
    } else {
      sb.append(
        """
        highp float2 slabUv = fract(wp.xz / 14.0);
        highp float2 slabEdge = min(slabUv, 1.0 - slabUv);
        highp float2 slabFw = fwidth(wp.xz / 14.0);
        float slabFade = (1.0 - smoothstep(0.12, 0.45, max(slabFw.x, slabFw.y))) * smoothstep(0.65, 0.90, abs(n.y));
        float slabSeam = (1.0 - smoothstep(0.008, 0.024 + max(slabFw.x, slabFw.y), min(slabEdge.x, slabEdge.y))) * slabFade;
        """.trimIndent(),
      )
    }
    sb.append(
      """
        float waveCrest;
        float echoCrest;
        float preview = surfaceWaveReveal(waveCrest, echoCrest);
        float luma = dot(color, float3(0.299, 0.587, 0.114));
        float3 preSlate = float3(luma * 0.28) + float3(0.04, 0.08, 0.10);
        color = mix(preSlate, color, preview);
      """.trimIndent(),
    )
    if (noTangents) {
      sb.append(
        """
        prepareMaterial(material);
        float key = max(dot(n, normalize(float3(0.45, 0.80, 0.35))), 0.0);
        float hemi = clamp(n.y * 0.32 + 0.68, 0.35, 1.0);
        float shade = 0.42 * hemi + 0.58 * key;
        float3 crestGlow = mix(float3(0.10, 0.88, 0.92), float3(1.0, 1.0, 1.0), waveCrest);
        float3 waveEmissive = crestGlow * (waveCrest * 1.45 + echoCrest * 0.60);
        float hi = materialParams.highlight.x;
        float3 glowColor = float3(0.18, 0.92, 0.78);
        float3 hiEmissive = glowColor * (0.045 + 0.045 * materialParams.highlight.y) * hi;
        material.baseColor = float4(color * macro * (1.0 - 0.14 * slabSeam) * shade, 1.0);
        material.emissive = float4(waveEmissive + hiEmissive, 0.0);
      }
        """.trimIndent(),
      )
    } else {
      if (useUv0) {
        sb.append("    material.normal = normalize(float3(uvSlope * 1.35, 1.0));\n")
      } else {
        sb.append(
          """
          float3x3 frame = getWorldTangentFrame();
          material.normal = normalize(float3(dot(worldSlope * 1.45, frame[0]), dot(worldSlope * 1.45, frame[1]), 1.0));
          """.trimIndent(),
        )
      }
      sb.append(
        """
        prepareMaterial(material);
        material.baseColor = float4(color * macro * (1.0 - 0.14 * slabSeam), 1.0);
        material.ambientOcclusion = arm.r * (1.0 - 0.25 * slabSeam);
        float baseRough = max(arm.g, 0.68);
        float finalRough = clamp(baseRough * (1.08 - 0.12 * macro) + 0.10 * slabSeam + materialParams.finish.z, 0.45, 1.0);
        material.roughness = clamp(mix(mix(0.82, finalRough, preview), 0.05, waveCrest * 0.85), 0.05, 1.0);
        material.reflectance = mix(0.24, 0.12, slabSeam);
        material.clearCoat = waveCrest * 0.85;
        material.metallic = arm.b * preview;
        float3 crestGlow = mix(float3(0.10, 0.88, 0.92), float3(1.0, 1.0, 1.0), waveCrest);
        float3 waveEmissive = crestGlow * (waveCrest * 1.55 + echoCrest * 0.62);
        float hi = materialParams.highlight.x;
        float3 hiEmissive = float3(0.0);
        if (hi > 0.001) {
          float rim = pow(clamp(1.0 - clamp(getNdotV(), 0.0, 1.0), 0.0, 1.0), 3.0);
          float breath = 0.022 * materialParams.highlight.y;
          float3 glowColor = float3(0.18, 0.92, 0.78);
          hiEmissive = glowColor * (rim * 0.14 + breath) * hi;
          material.baseColor.rgb = mix(material.baseColor.rgb, glowColor * 0.35 + material.baseColor.rgb, (0.04 + 0.04 * materialParams.highlight.y) * hi);
        }
        material.emissive = float4(waveEmissive + hiEmissive, 0.0);
      }
        """.trimIndent(),
      )
    }
  } else {
    sb.append(PROCEDURAL_NOISE_FNS)
    sb.append(
      """
      void material(inout MaterialInputs material) {
        highp float3 p = getUserWorldPosition();
        float profile = materialParams.procedural.x;
        if (profile < 0.5) {
          profile = materialParams.pattern < 0.5 ? 7.0 :
            (materialParams.pattern < 1.5 ? 1.0 :
            (materialParams.pattern < 2.5 ? 2.0 :
            (materialParams.pattern < 3.5 ? 6.0 : 3.0)));
        }
        float variation = clamp(materialParams.procedural.y, 0.05, 1.0);
      """.trimIndent(),
    )
    if (noTangents) {
      sb.append(
        """
        highp float3 crossN = cross(dFdx(p), dFdy(p));
        highp float crossLen = length(crossN);
        highp float3 n = crossLen > 0.00001 ? crossN / crossLen : float3(0.0, 1.0, 0.0);
        """.trimIndent(),
      )
    } else {
      sb.append("    highp float3 n = getWorldGeometricNormalVector();\n")
    }
    if (useUv0) {
      sb.append(
        """
        highp float2 uv = getUV0() * materialParams.uvScale.xy * (2.15 / materialParams.finish.x);
        float4 pattern = surfacePattern(uv, profile, variation);
        float weather = fbm(uv * 0.45 + variation * 5.0);
        """.trimIndent(),
      )
    } else {
      sb.append(
        """
        highp float3 uvw = p * (2.15 / materialParams.finish.x);
        float3 w = pow(max(abs(n) - 0.18, float3(0.0)), float3(4.0));
        w /= max(w.x + w.y + w.z, 0.0001);
        float4 pattern = surfacePattern(uvw.zy, profile, variation) * w.x
                       + surfacePattern(uvw.xz, profile, variation) * w.y
                       + surfacePattern(uvw.xy, profile, variation) * w.z;
        float weather = fbm(uvw.xz * 0.55 + uvw.xy * 0.21 + variation * 5.0);
        """.trimIndent(),
      )
    }
    if (!noTangents) {
      sb.append(
        """
        highp float3 dx = dFdx(p);
        highp float3 dy = dFdy(p);
        highp float3 tx = cross(dy, n);
        highp float3 ty = cross(n, dx);
        highp float det = dot(dx, tx);
        highp float3 gradient = (tx * dFdx(pattern.y) + ty * dFdy(pattern.y))
          * (sign(det) / max(abs(det), 0.00000001));
        gradient /= max(1.0, length(gradient) * 2.5);
        gradient *= materialParams.finish.y * (materialParams.finish.x / 2.15);
        float3x3 frame = getWorldTangentFrame();
        material.normal = normalize(float3(-dot(gradient, frame[0]), -dot(gradient, frame[1]), 1.0));
        """.trimIndent(),
      )
    }
    sb.append(
      """
        prepareMaterial(material);
        float cavity = 1.0 - smoothstep(0.38, 0.62, pattern.y * 35.0 + 0.5);
        float wearMask = smoothstep(0.54, 0.82, weather) * materialParams.procedural.z;
        float dirtMask = clamp((1.0 - weather) * materialParams.procedural.w +
          cavity * materialParams.procedural.w * 0.35, 0.0, 1.0);
        float tone = clamp(pattern.x * (1.0 - dirtMask * 0.22) + wearMask * 0.08, 0.16, 1.35);
        float3 baseRgb = materialParams.albedo * tone;
        float waveCrest;
        float echoCrest;
        float preview = surfaceWaveReveal(waveCrest, echoCrest);
        float luma = dot(baseRgb, float3(0.299, 0.587, 0.114));
        float3 preSlate = float3(luma * 0.28) + float3(0.04, 0.08, 0.10);
        float3 crestGlow = mix(float3(0.10, 0.88, 0.92), float3(1.0, 1.0, 1.0), waveCrest);
        float3 waveEmissive = crestGlow * (waveCrest * 1.55 + echoCrest * 0.62);
        float hi = materialParams.highlight.x;
        float3 glowColor = float3(0.18, 0.92, 0.78);
      """.trimIndent(),
    )
    if (noTangents) {
      sb.append(
        """
        float key = max(dot(n, normalize(float3(0.45, 0.80, 0.35))), 0.0);
        float hemi = clamp(n.y * 0.32 + 0.68, 0.35, 1.0);
        float shade = 0.42 * hemi + 0.58 * key;
        float3 hiEmissive = glowColor * (0.045 + 0.045 * materialParams.highlight.y) * hi;
        material.baseColor = float4(mix(preSlate, baseRgb, preview) * shade, materialParams.materialTuning.w);
        material.emissive = float4(materialParams.albedo * materialParams.materialTuning.z + waveEmissive + hiEmissive, 0.0);
      }
        """.trimIndent(),
      )
    } else {
      sb.append(
        """
        material.baseColor = float4(mix(preSlate, baseRgb, preview), materialParams.materialTuning.w);
        material.ambientOcclusion = clamp(1.0 - dirtMask * 0.22 - cavity * 0.06, 0.52, 1.0);
        float finalRough = clamp(materialParams.roughness + materialParams.finish.z + pattern.z +
          (1.0 - pattern.x) * 0.13 + dirtMask * 0.16 - wearMask * 0.04, 0.05, 1.0);
        material.roughness = clamp(mix(mix(0.82, finalRough, preview), 0.05, waveCrest * 0.85), 0.05, 1.0);
        material.metallic = clamp((materialParams.metallic + pattern.w + wearMask * 0.04) * preview, 0.0, 1.0);
        material.reflectance = materialParams.materialTuning.x;
        material.clearCoat = max(materialParams.materialTuning.y, waveCrest * 0.85);
        material.clearCoatRoughness = clamp(materialParams.roughness + pattern.z + 0.08, 0.05, 1.0);
        float3 hiEmissive = float3(0.0);
        if (hi > 0.001) {
          float rim = pow(clamp(1.0 - clamp(getNdotV(), 0.0, 1.0), 0.0, 1.0), 3.0);
          float breath = 0.022 * materialParams.highlight.y;
          hiEmissive = glowColor * (rim * 0.14 + breath) * hi;
          material.baseColor.rgb = mix(material.baseColor.rgb, glowColor * 0.35 + material.baseColor.rgb, (0.04 + 0.04 * materialParams.highlight.y) * hi);
        }
        material.emissive = float4(materialParams.albedo * materialParams.materialTuning.z + waveEmissive + hiEmissive, 0.0);
      }
        """.trimIndent(),
      )
    }
  }
  return sb.toString()
}
