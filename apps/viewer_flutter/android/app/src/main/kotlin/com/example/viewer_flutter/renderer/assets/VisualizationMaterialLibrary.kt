package com.example.viewer_flutter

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
import java.io.InputStream
import java.util.Locale
import kotlin.math.pow

internal enum class ViewportMaterial(
  val id: String,
  val title: String,
  val swatch: Int,
  val pattern: Float,
  val roughness: Float,
  val metallic: Float = 0f,
  val optical: OpticalSurface? = null,
  val textureMeters: Float? = null,
) {
  OAK("oak", "Eman", 0xa8794c, 1f, 0.43f, textureMeters = 1.2f),
  CONCRETE("concrete", "Beton", 0xacadab, 0f, 0.82f, textureMeters = 1.805f),
  LIMESTONE("limestone", "Tosh plitka", 0xc5b497, 2f, 0.64f, textureMeters = 3.17f),
  CERAMIC("ceramic", "Keramika", 0xdedfd9, 3f, 0.23f, textureMeters = 2f),
  ASPHALT("asphalt", "Asfalt", 0x49484a, 0f, 0.83f, textureMeters = 2.05f),
  BRICK("brick", "G‘isht", 0x9a523a, 2f, 0.80f, textureMeters = 3f),
  STEEL("steel", "Po‘lat", 0xcfd6dc, 4f, 0.34f, 0.72f),
  BRONZE("bronze", "Bronza", 0xba8958, 4f, 0.28f, 1f),
  GLASS("glass", "Shaffof shisha", 0xafceda, 0f, 0f, optical = OpticalSurface.GLASS),
  FROSTED("frosted", "Xira shisha", 0xc2d7d9, 0f, 0f, optical = OpticalSurface.FROSTED_GLASS),
  WATER("water", "Suv", 0x468da2, 0f, 0f, optical = OpticalSurface.WATER);

  fun texturePath(map: String) = "assets/visualization/materials/${id}_$map.jpg"

  val group get() = when {
    optical != null -> "Suv va shisha"
    metallic > 0f -> "Metall"
    this == OAK -> "Yog‘och"
    else -> "Tosh va qoplama"
  }

  companion object {
    fun catalog(): List<Map<String, Any>> = entries.map {
      buildMap {
        put("id", it.id)
        put("title", it.title)
        put("swatch", it.swatch)
        put("group", it.group)
        if (it.textureMeters != null) put("preview", it.texturePath("color"))
      }
    }

    fun find(id: String) = entries.firstOrNull { it.id == id }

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
) {
  private var material: Material? = null
  private var scannedMaterial: Material? = null
  private data class TextureSet(val color: Texture, val normal: Texture, val arm: Texture)
  private val packs = mutableMapOf<ViewportMaterial, TextureSet>()
  private val defaults = mutableMapOf<ViewportMaterial, MaterialInstance>()
  private val sampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 4f }

  fun instance(preset: ViewportMaterial, finish: MaterialFinish): MaterialInstance? {
    preset.optical?.let { return optics.instance(it) }
    if (finish == MaterialFinish()) defaults[preset]?.let { return it }
    return createInstance(preset, finish)?.also {
      if (finish == MaterialFinish()) defaults[preset] = it
    }
  }

  fun release(instance: MaterialInstance, preset: ViewportMaterial, finish: MaterialFinish) {
    if (preset.optical == null && finish != MaterialFinish()) engine.destroyMaterialInstance(instance)
  }

  private fun createInstance(preset: ViewportMaterial, finish: MaterialFinish): MaterialInstance? {
    if (preset.textureMeters != null && openAsset != null) {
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
        loaded.add(loadTexture(preset.texturePath(map), srgb = map == "color"))
      }
    } catch (error: Exception) {
      loaded.forEach(engine::destroyTexture)
      Log.w("LumenSample", "Could not load bundled material ${preset.id}", error)
      return null
    }
    Log.i("LumenSample", "Loaded bundled PBR material: ${preset.id}")
    return TextureSet(loaded[0], loaded[1], loaded[2])
  }

  private fun loadTexture(path: String, srgb: Boolean): Texture {
    val options = BitmapFactory.Options().apply {
      inScaled = false
      inPreferredConfig = Bitmap.Config.ARGB_8888
    }
    val bitmap = checkNotNull(openAsset).invoke(path).use {
      requireNotNull(BitmapFactory.decodeStream(it, null, options)) { "Invalid material texture: $path" }
    }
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
    }
  }

  private fun compile(scanned: Boolean): Material? {
    MaterialBuilder.init()
    val builder = MaterialBuilder().name(if (scanned) "LumenScannedPbr" else "LumenArchitecturalPbr")
      .shading(MaterialBuilder.Shading.LIT)
      .doubleSided(true)
      .reflectionMode(MaterialBuilder.ReflectionMode.SCREEN_SPACE)
      .specularAntiAliasing(true)
      .platform(MaterialBuilder.Platform.MOBILE)
      .targetApi(MaterialBuilder.TargetApi.OPENGL)
      .optimization(MaterialBuilder.Optimization.NONE)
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
    }
    val pkg = builder.material(if (scanned) SCANNED_SHADER else PBR_SHADER).build(engine)
    if (!pkg.isValid) {
      Log.w("LumenSample", "Could not compile ${if (scanned) "bundled texture" else "procedural"} materials")
      return null
    }
    val buffer = pkg.buffer
    return Material.Builder().payload(buffer, buffer.remaining()).build(engine)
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
    // Skip planes with negligible weight. Most walls and floors need one triplet of samples.
    w = max(w - 0.012, float3(0.0));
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
    // Subtle large-scale weathering variation breaks up texture tiling on huge city plazas.
    highp float3 wp = getUserWorldPosition();
    float macro = 0.90 + 0.10 * sin(wp.x * 0.043 + sin(wp.z * 0.031)) * cos(wp.z * 0.037 - cos(wp.x * 0.029));
    material.normal = normalize(float3(dot(slope * 1.35, frame[0]), dot(slope * 1.35, frame[1]), 1.0));
    prepareMaterial(material);
    material.baseColor = float4(color * macro, 1.0);
    material.ambientOcclusion = arm.r;
    material.roughness = clamp(arm.g * (1.12 - 0.12 * macro) + 0.12 + materialParams.finish.z, 0.22, 1.0);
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
  }
"""
