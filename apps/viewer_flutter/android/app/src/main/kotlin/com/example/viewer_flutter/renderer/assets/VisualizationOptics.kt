package com.example.viewer_flutter

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.filamat.MaterialBuilder
import java.nio.ByteBuffer
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sqrt

internal enum class OpticalSurface {
  GLASS, TINTED_GLASS, FROSTED_GLASS, WATER;

  companion object {
    private val words = Regex("[\\p{L}]+")
    private val water = setOf("water", "seawater", "poolwater", "oceanwater", "riverwater", "lakewater", "wasser", "suv", "вода")
    private val glass = setOf("glass", "glassreal", "glazing", "glazedglass", "windowglass", "verre", "shisha", "oyna", "стекло")
    private val accessories = setOf("frame", "trim", "seal", "gasket", "decal", "handle", "fiberglass", "fiber", "fibre", "paint")

    fun fromMaterialName(name: String): OpticalSurface? {
      val tokens = words.findAll(name.lowercase(Locale.ROOT)).map { it.value }.toSet()
      if (tokens.any { it in accessories }) return null
      if (tokens.any { it in water }) return WATER
      if (tokens.none { it in glass }) return null
      return when {
        "frosted" in tokens || "etched" in tokens || "matte" in tokens -> FROSTED_GLASS
        "blue" in tokens || "black" in tokens || "tinted" in tokens || "coated" in tokens -> TINTED_GLASS
        else -> GLASS
      }
    }
  }
}

/** Materials shared by matching primitives across one imported scene. */
internal class VisualizationOptics(private val engine: Engine) {
  private val materials = mutableMapOf<Boolean, Material?>()
  private val instances = mutableMapOf<OpticalSurface, MaterialInstance>()
  private var windowGlow = 0f
  private var rippleTexture: Texture? = null

  fun setWindowGlow(strength: Float) {
    windowGlow = strength
    for ((surface, instance) in instances) {
      if (surface != OpticalSurface.WATER) instance.setParameter("windowGlow", windowGlow)
    }
  }

  fun instance(surface: OpticalSurface): MaterialInstance? {
    instances[surface]?.let { return it }
    val water = surface == OpticalSurface.WATER
    if (water !in materials) materials[water] = buildMaterial(water)
    val material = materials[water] ?: return null
    return material.createInstance().apply {
      if (!water) setParameter("windowGlow", windowGlow)
      when (surface) {
        OpticalSurface.GLASS -> {
          setParameter("roughness", 0.065f)
          setParameter("transmission", 0.97f)
          setParameter("absorption", 1.5f, 0.32f, 0.48f)
        }
        OpticalSurface.TINTED_GLASS -> {
          setParameter("roughness", 0.085f)
          setParameter("transmission", 0.89f)
          setParameter("absorption", 40f, 19f, 8f)
        }
        OpticalSurface.FROSTED_GLASS -> {
          setParameter("roughness", 0.32f)
          setParameter("transmission", 0.94f)
          setParameter("absorption", 1.5f, 0.65f, 0.8f)
        }
        OpticalSurface.WATER -> setParameter(
          "rippleMap", rippleTexture ?: buildRippleTexture().also { rippleTexture = it },
          TextureSampler(TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
            TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.REPEAT),
        )
      }
      instances[surface] = this
    }
  }

  private fun buildMaterial(water: Boolean): Material? {
    MaterialBuilder.init()
    val builder = MaterialBuilder()
      .name(if (water) "LumenWater" else "LumenGlazing")
      .shading(MaterialBuilder.Shading.LIT)
      .refractionMode(MaterialBuilder.RefractionMode.SCREEN_SPACE)
      .refractionType(if (water) MaterialBuilder.RefractionType.SOLID else MaterialBuilder.RefractionType.THIN)
      .reflectionMode(MaterialBuilder.ReflectionMode.SCREEN_SPACE)
      .doubleSided(true)
      .depthWrite(false)
      .specularAntiAliasing(true)
      .platform(MaterialBuilder.Platform.MOBILE)
      .targetApi(MaterialBuilder.TargetApi.OPENGL)
      .optimization(MaterialBuilder.Optimization.NONE)
    if (water) {
      builder.samplerParameter(
        MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT,
        MaterialBuilder.ParameterPrecision.DEFAULT, "rippleMap",
      )
    } else {
      builder
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "transmission")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "absorption")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "windowGlow")
    }
    val pkg = builder.material(if (water) WATER_SHADER else GLASS_SHADER).build(engine)
    if (!pkg.isValid) {
      Log.w("LumenSample", "Could not build ${if (water) "water" else "glazing"} material")
      return null
    }
    val data = pkg.buffer
    return Material.Builder().payload(data, data.remaining()).build(engine)
  }

  private fun buildRippleTexture(): Texture {
    val size = 128
    val pixels = ByteBuffer.allocateDirect(size * size * 4)
    for (y in 0 until size) {
      for (x in 0 until size) {
        val u = 2.0 * PI * x / size
        val v = 2.0 * PI * y / size
        val a = cos(3 * u + 5 * v)
        val b = cos(7 * u - 2 * v)
        val c = cos(4 * u + 9 * v)
        val dx = .19 * a + .14 * b + .08 * c
        val dz = .28 * a - .04 * b + .16 * c
        val length = sqrt(1 + dx * dx + dz * dz)
        pixels.put(((1 + dx / length) * 127.5).toInt().toByte())
        pixels.put(((1 + dz / length) * 127.5).toInt().toByte())
        pixels.put(((1 + 1 / length) * 127.5).toInt().toByte())
        pixels.put(255.toByte())
      }
    }
    pixels.flip()
    return Texture.Builder()
      .width(size).height(size).levels(8)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .format(Texture.InternalFormat.RGBA8)
      .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
      .build(engine).also { texture ->
        texture.setImage(engine, 0, Texture.PixelBufferDescriptor(pixels, Texture.Format.RGBA, Texture.Type.UBYTE))
        texture.generateMipmaps(engine)
      }
  }

  fun destroy() {
    instances.values.forEach(engine::destroyMaterialInstance)
    materials.values.filterNotNull().forEach(engine::destroyMaterial)
    rippleTexture?.let(engine::destroyTexture)
  }
}

private const val GLASS_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.baseColor = float4(0.12, 0.15, 0.16, 1.0);
    material.roughness = materialParams.roughness;
    material.ior = 1.52;
    material.transmission = materialParams.transmission;
    material.microThickness = 0.008;
    material.absorption = materialParams.absorption;
    highp float3 p = getUserWorldPosition();
    highp float3 n = abs(getWorldGeometricNormalVector());
    highp float band = floor((n.x > n.z ? p.z : p.x) / 3.1);
    highp float storey = floor(p.y / 2.9);
    float occupancy = fract(sin(band * 13.4 + storey * 27.11) * 214.37);
    float facade = 1.0 - smoothstep(0.5, 0.92, n.y);
    float warmth = materialParams.windowGlow * facade * (0.20 + 0.80 * smoothstep(0.34, 0.66, occupancy));
    material.emissive = float4(float3(1.0, 0.56, 0.24) * warmth, 0.0);
  }
"""

private const val WATER_SHADER = """
  highp float2 wave(highp float2 p, highp float2 direction, highp float frequency,
                   highp float phase, float strength) {
    highp float cycle = dot(p, direction) * frequency + phase;
    float visible = 1.0 - smoothstep(0.15, 0.85, fwidth(cycle));
    return direction * (cos(cycle) * strength * visible);
  }
  void material(inout MaterialInputs material) {
    highp float2 p = getUserWorldPosition().xz;
    highp float cycle = getUserTimeMod(64.0) / 64.0;
    highp float t = cycle * 6.2831853;
    highp float2 slope = wave(p, float2(0.94, 0.34), 1.4, -10.0 * t, 0.032)
                       + wave(p, float2(-0.44, 0.90), 3.1, -18.0 * t, 0.020)
                       + wave(p, float2(0.65, -0.76), 6.2, -26.0 * t, 0.012);
    float2 ripples = texture(materialParams_rippleMap, p * .65 + cycle * float2(3.0, -2.0)).xy - .5;
    ripples += texture(materialParams_rippleMap, p.yx * 1.07 + cycle * float2(-4.0, 3.0)).yx - .5;
    slope += ripples * .25;
    float3 slopeWorld = float3(slope.x, 0.0, slope.y);
    float3x3 basis = getWorldTangentFrame();
    material.normal = normalize(float3(dot(slopeWorld, basis[0]), dot(slopeWorld, basis[1]), 1.0));
    prepareMaterial(material);
    material.baseColor = float4(0.021, 0.16, 0.20, 1.0);
    material.roughness = 0.12;
    material.ior = 1.333;
    material.transmission = 0.93;
    material.thickness = 0.45;
    material.absorption = float3(1.35, 0.30, 0.15);
  }
"""
