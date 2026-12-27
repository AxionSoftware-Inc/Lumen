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
import java.util.Locale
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
  OAK("oak", "Eman", 0xa8794c, 1f, 0.43f, textureMeters = 1.2f),
  WALNUT("walnut", "Yong‘oq yog‘ochi", 0x704127, 1f, 0.34f,
    tuning = MaterialTuning(reflectance = 0.42f, clearCoat = 0.10f)),
  CONCRETE("concrete", "Beton", 0xacadab, 0f, 0.82f, textureMeters = 1.805f),
  LIMESTONE("limestone", "Tosh plitka", 0xc5b497, 2f, 0.64f, textureMeters = 3.17f),
  MARBLE("marble", "Oq marmar", 0xd9d5ca, 2f, 0.22f,
    tuning = MaterialTuning(reflectance = 0.48f, clearCoat = 0.08f)),
  TRAVERTINE("travertine", "Travertin", 0xb89d7b, 2f, 0.58f),
  PLASTER("plaster", "Ohak suvoq", 0xd8d0c2, 0f, 0.92f),
  CERAMIC("ceramic", "Keramika", 0xdedfd9, 3f, 0.23f, textureMeters = 2f),
  ASPHALT("asphalt", "Asfalt", 0x49484a, 0f, 0.83f, textureMeters = 2.05f),
  BRICK("brick", "G‘isht", 0x9a523a, 2f, 0.80f, textureMeters = 3f),
  STEEL("steel", "Po‘lat", 0xcfd6dc, 4f, 0.34f, 0.72f),
  BRUSHED_ALUMINUM("brushed_aluminum", "Cho‘tkalangan alyuminiy", 0xb8c0c5, 4f, 0.24f, 0.92f,
    tuning = MaterialTuning(reflectance = 0.52f)),
  PAINTED_METAL("painted_metal", "Bo‘yalgan metall", 0x344a62, 4f, 0.29f, 0.68f,
    tuning = MaterialTuning(reflectance = 0.44f, clearCoat = 0.28f)),
  BRONZE("bronze", "Bronza", 0xba8958, 4f, 0.28f, 1f),
  BRASS("brass", "Latun", 0xc18b42, 4f, 0.20f, 1f,
    tuning = MaterialTuning(reflectance = 0.50f, clearCoat = 0.12f)),
  FABRIC("fabric", "Mato", 0x8c7770, 0f, 0.98f),
  RUBBER("rubber", "Rezina", 0x242628, 0f, 0.88f),
  GLASS("glass", "Shaffof shisha", 0xafceda, 0f, 0f, optical = OpticalSurface.GLASS),
  FROSTED("frosted", "Xira shisha", 0xc2d7d9, 0f, 0f, optical = OpticalSurface.FROSTED_GLASS),
  WATER("water", "Suv", 0x468da2, 0f, 0f, optical = OpticalSurface.WATER);

  fun texturePath(map: String) = "assets/visualization/materials/${id}_$map.jpg"

  override val group get() = when {
    optical != null -> "Suv va shisha"
    id in setOf("oak", "walnut") -> "Yog‘och"
    id in setOf("fabric") -> "Tekstil"
    metallic > 0f -> "Metall"
    else -> "Tosh va qoplama"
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
      LumenMaterialCache.prewarmBytes(
        name = "LumenScannedPbr",
        featureLevel = featureLevel,
        signature = "scanned|ds=1|aa=0|t04|opt=PERF|$SCANNED_SHADER",
      ) { buildLibraryPackage(scanned = true, featureLevel = it) }
      LumenMaterialCache.prewarmBytes(
        name = "LumenArchitecturalPbr",
        featureLevel = featureLevel,
        signature = "proc|ds=1|aa=0|opt=PERF|$PBR_SHADER",
      ) { buildLibraryPackage(scanned = false, featureLevel = it) }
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

    internal fun buildLibraryPackage(scanned: Boolean, featureLevel: Engine.FeatureLevel): MaterialPackage {
      val builder = MaterialBuilder().name(if (scanned) "LumenScannedPbr" else "LumenArchitecturalPbr")
        .shading(MaterialBuilder.Shading.LIT)
        .doubleSided(true)
        .specularAntiAliasing(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "finish")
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
      }
      return builder.material(if (scanned) SCANNED_SHADER else PBR_SHADER).build(featureLevel)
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
  )

  fun toJson() = JSONObject().apply {
    put("id", id); put("title", title); put("swatch", swatch)
    put("pattern", pattern.toDouble()); put("roughness", roughness.toDouble())
    put("metallic", metallic.toDouble())
    put("reflectance", tuning.reflectance.toDouble())
    put("clearCoat", tuning.clearCoat.toDouble())
    put("emission", tuning.emission.toDouble())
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
        ),
      )
    }
  }
}

internal data class MaterialFinish(
  val scale: Float = 1f,
  val relief: Float = 1f,
  val roughness: Float = 0f,
) {
  companion object {
    fun from(scale: Number?, relief: Number?, roughness: Number?) = MaterialFinish(
      scale.sanitized(1f, .25f, 4f), relief.sanitized(1f, 0f, 2f), roughness.sanitized(0f, -.4f, .4f),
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
  private var material: Material? = null
  private var scannedMaterial: Material? = null
  private data class TextureSet(val color: Texture, val normal: Texture, val arm: Texture)
  private val packs = mutableMapOf<ViewportMaterial, TextureSet>()
  private val defaults = mutableMapOf<MaterialDefinition, MaterialInstance>()
  private val sampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 2f }

  fun instance(preset: MaterialDefinition, finish: MaterialFinish): MaterialInstance? {
    preset.optical?.let { return optics.instance(it) }
    if (finish == MaterialFinish()) defaults[preset]?.let { return it }
    return createInstance(preset, finish)?.also {
      if (finish == MaterialFinish()) defaults[preset] = it
    }
  }

  fun release(instance: MaterialInstance, preset: MaterialDefinition, finish: MaterialFinish) {
    if (preset.optical == null && finish != MaterialFinish()) engine.destroyMaterialInstance(instance)
  }

  private fun createInstance(preset: MaterialDefinition, finish: MaterialFinish): MaterialInstance? {
    if (preset is ViewportMaterial && preset.textureMeters != null && openAsset != null) {
      scannedInstance(preset, finish)?.let { return it }
    }
    val surface = material ?: compile(scanned = false)?.also { material = it } ?: return null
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
      setFinish(finish)
    }
  }

  fun destroy() {
    defaults.values.forEach(engine::destroyMaterialInstance)
    material?.let(engine::destroyMaterial)
    scannedMaterial?.let(engine::destroyMaterial)
    for (pack in packs.values) {
      engine.destroyTexture(pack.color)
      engine.destroyTexture(pack.normal)
      engine.destroyTexture(pack.arm)
    }
  }

  private fun MaterialInstance.setFinish(finish: MaterialFinish) {
    setParameter("finish", finish.scale, finish.relief, finish.roughness)
  }

  private fun scannedInstance(preset: ViewportMaterial, finish: MaterialFinish): MaterialInstance? {
    val surface = scannedMaterial ?: compile(scanned = true)?.also { scannedMaterial = it } ?: return null
    val pack = packs[preset] ?: loadPack(preset)?.also { packs[preset] = it } ?: return null
    return surface.createInstance(preset.id).apply {
      setParameter("colorMap", pack.color, sampler)
      setParameter("normalMap", pack.normal, sampler)
      setParameter("armMap", pack.arm, sampler)
      setParameter("meters", checkNotNull(preset.textureMeters))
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
      if (!ltexFile.isFile || ltexFile.length() < 28L) {
        val bmp = ViewportMaterial.decodeScaledBitmap(checkNotNull(openAsset), path, ViewportMaterial.MAX_BUNDLED_TEX_DIM)
        try {
          LumenTexCompressor.encodeBitmapToLtex(
            bitmap = bmp,
            isSrgb = srgb,
            preserveAlpha = false,
            maxDimension = ViewportMaterial.MAX_BUNDLED_TEX_DIM,
          )?.let { encoded ->
            val tmp = File(dir, "${ltexFile.name}.tmp")
            tmp.writeBytes(encoded)
            if (ltexFile.exists()) ltexFile.delete()
            if (!tmp.renameTo(ltexFile)) tmp.delete()
          }
        } finally {
          bmp.recycle()
        }
      }
      if (ltexFile.isFile && ltexFile.length() >= 28L) {
        LumenTexCompressor.loadTextureFromLtex(engine, ltexFile)?.let { (tex, _) -> return tex }
      }
    }

    val texDim = if (isNormal) ViewportMaterial.MAX_BUNDLED_NORMAL_DIM else ViewportMaterial.MAX_BUNDLED_TEX_DIM
    val bitmap = ViewportMaterial.decodeScaledBitmap(checkNotNull(openAsset), path, texDim)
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

  private fun compile(scanned: Boolean): Material? {
    val name = if (scanned) "LumenScannedPbr" else "LumenArchitecturalPbr"
    val sig = if (scanned) "scanned|ds=1|aa=0|t04|opt=PERF|$SCANNED_SHADER" else "proc|ds=1|aa=0|opt=PERF|$PBR_SHADER"
    return LumenMaterialCache.getOrCompile(engine, name, sig) { fl ->
      ViewportMaterial.buildLibraryPackage(scanned, fl)
    }
  }
}

private const val SCANNED_SHADER = """
  float2 normalSlope(float3 normalSample) {
    float3 n = normalSample * 2.0 - 1.0;
    // Preserve the average slope of distant detail instead of normalizing the mip texel first.
    return n.xy / max(n.z, 0.35) * materialParams.finish.y;
  }
  void samplePlane(highp float2 uv, highp float2 dx, highp float2 dy,
                   out float3 color, out float3 arm, out float2 slope) {
    color = textureGrad(materialParams_colorMap, uv, dx, dy).rgb;
    arm = textureGrad(materialParams_armMap, uv, dx, dy).rgb;
    slope = normalSlope(textureGrad(materialParams_normalMap, uv, dx, dy).rgb);
  }
  void material(inout MaterialInputs material) {
    highp float3 p = getUserWorldPosition() / (materialParams.meters * materialParams.finish.x);
    highp float3 dx = dFdx(p);
    highp float3 dy = dFdy(p);
    float3 n = getWorldGeometricNormalVector();
    float3 w = pow(abs(n), float3(6.0));
    // Skip planes with negligible weight so nearly-orthogonal walls stay on 1 triplet of fetches.
    w = max(w - 0.04, float3(0.0));
    w /= max(w.x + w.y + w.z, 0.0001);
    float3 color = float3(0.0);
    float3 arm = float3(0.0);
    float3 slope = float3(0.0);
    float3 c;
    float3 a;
    float2 s;
    if (w.x > 0.0) {
      float2 flip = float2(n.x > 0.0 ? -1.0 : 1.0, 1.0);
      samplePlane(p.zy * flip, dx.zy * flip, dy.zy * flip, c, a, s);
      color += c * w.x;
      arm += a * w.x;
      slope += float3(0.0, s.y, s.x * flip.x) * w.x;
    }
    if (w.y > 0.0) {
      float2 flip = float2(n.y > 0.0 ? -1.0 : 1.0, 1.0);
      samplePlane(p.xz * flip, dx.xz * flip, dy.xz * flip, c, a, s);
      color += c * w.y;
      arm += a * w.y;
      slope += float3(s.x * flip.x, 0.0, s.y) * w.y;
    }
    if (w.z > 0.0) {
      float2 flip = float2(n.z < 0.0 ? -1.0 : 1.0, 1.0);
      samplePlane(p.xy * flip, dx.xy * flip, dy.xy * flip, c, a, s);
      color += c * w.z;
      arm += a * w.z;
      slope += float3(s.x * flip.x, s.y, 0.0) * w.z;
    }
    float3x3 frame = getWorldTangentFrame();
    // Multi-scale architectural weathering + subtle plaza stone joints so large surfaces
    // never look like smooth uniform plastic from either close-up or aerial views.
    highp float3 wp = getUserWorldPosition();
    float macroA = sin(wp.x * 0.037 + sin(wp.z * 0.029)) * cos(wp.z * 0.033 - cos(wp.x * 0.023));
    float macroB = sin(wp.x * 0.14 - wp.z * 0.11) * cos(wp.z * 0.13 + wp.x * 0.09);
    float macro = 0.88 + 0.09 * macroA + 0.05 * macroB;
    highp float2 slabUv = fract(wp.xz / 14.0);
    highp float2 slabEdge = min(slabUv, 1.0 - slabUv);
    highp float2 slabFw = fwidth(wp.xz / 14.0);
    float slabFade = (1.0 - smoothstep(0.12, 0.45, max(slabFw.x, slabFw.y))) * smoothstep(0.65, 0.90, abs(n.y));
    float slabSeam = (1.0 - smoothstep(0.008, 0.024 + max(slabFw.x, slabFw.y), min(slabEdge.x, slabEdge.y))) * slabFade;

    material.normal = normalize(float3(dot(slope * 1.45, frame[0]), dot(slope * 1.45, frame[1]), 1.0));
    prepareMaterial(material);
    material.baseColor = float4(color * macro * (1.0 - 0.14 * slabSeam), 1.0);
    material.ambientOcclusion = arm.r * (1.0 - 0.25 * slabSeam);
    // Matte architectural stone/concrete/asphalt finish (no glossy plastic sheen).
    float baseRough = max(arm.g, 0.68);
    material.roughness = clamp(baseRough * (1.08 - 0.12 * macro) + 0.10 * slabSeam + materialParams.finish.z, 0.45, 1.0);
    material.reflectance = mix(0.24, 0.12, slabSeam);
    material.metallic = arm.b;
  }
"""

private const val PBR_SHADER = """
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
  float2 surfacePattern(highp float2 p) {
    float kind = materialParams.pattern;
    float fine = grain(p * 105.0);
    if (kind < 0.5) {
      float mottling = grain(p * 4.0) * 0.13 + fine * 0.18;
      return float2(0.84 + mottling, (fine - 0.5) * 0.0016);
    }
    if (kind < 1.5) {
      highp float rings = p.x * 73.0 + grain(p * float2(8.0, 1.7)) * 7.5;
      float ring = cos(rings) * (1.0 - smoothstep(0.7, 2.5, fwidth(rings)));
      float fibers = grain(p * float2(320.0, 5.0));
      return float2(0.92 + 0.14 * ring + 0.13 * (fibers - 0.5), ring * 0.00048);
    }
    if (kind < 2.5) {
      float clasts = grain(p * 22.0);
      return float2(0.8 + 0.23 * grain(p * 2.3) + 0.14 * clasts, (clasts - 0.5) * 0.004);
    }
    if (kind < 3.5) {
      highp float2 tile = p * 2.0;
      highp float2 edge = 0.5 - abs(fract(tile) - 0.5);
      float aa = max(0.004, min(0.25, length(fwidth(tile))));
      float grout = 1.0 - smoothstep(0.004, 0.009 + aa, min(edge.x, edge.y));
      grout *= 1.0 - smoothstep(0.09, 0.45, aa);
      float tileTone = mix(hashCell(floor(tile)), 0.5, smoothstep(0.08, 0.38, aa));
      return float2(0.96 + (tileTone - 0.5) * 0.08 - grout * 0.48, -grout * 0.002);
    }
    float brush = grain(p * float2(320.0, 3.0));
    return float2(0.92 + brush * 0.13, (brush - 0.5) * 0.00024);
  }
  void material(inout MaterialInputs material) {
    highp float3 p = getUserWorldPosition();
    highp float3 uvw = p / materialParams.finish.x;
    highp float3 n = getWorldGeometricNormalVector();
    float3 w = pow(abs(n), float3(6.0));
    w /= max(w.x + w.y + w.z, 0.0001);
    float2 pattern = surfacePattern(uvw.zy) * w.x
                   + surfacePattern(uvw.xz) * w.y
                   + surfacePattern(uvw.xy) * w.z;
    highp float3 dx = dFdx(p);
    highp float3 dy = dFdy(p);
    highp float3 tx = cross(dy, n);
    highp float3 ty = cross(n, dx);
    highp float det = dot(dx, tx);
    highp float3 gradient = (tx * dFdx(pattern.y) + ty * dFdy(pattern.y))
      * (sign(det) / max(abs(det), 0.00000001));
    gradient /= max(1.0, length(gradient) * 2.5);
    gradient *= materialParams.finish.y * materialParams.finish.x;
    float3x3 frame = getWorldTangentFrame();
    material.normal = normalize(float3(-dot(gradient, frame[0]), -dot(gradient, frame[1]), 1.0));
    prepareMaterial(material);
    material.baseColor = float4(materialParams.albedo * pattern.x, 1.0);
    material.roughness = clamp(materialParams.roughness + materialParams.finish.z +
      (1.0 - pattern.x) * 0.13, 0.05, 1.0);
    material.metallic = materialParams.metallic;
    material.reflectance = materialParams.materialTuning.x;
    material.clearCoat = materialParams.materialTuning.y;
    material.clearCoatRoughness = clamp(materialParams.roughness + 0.08, 0.05, 1.0);
    material.emissive = float4(materialParams.albedo * materialParams.materialTuning.z, 0.0);
  }
"""
