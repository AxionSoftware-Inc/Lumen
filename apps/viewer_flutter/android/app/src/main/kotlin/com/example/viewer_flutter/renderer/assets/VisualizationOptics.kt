package com.example.viewer_flutter

import android.graphics.Bitmap
import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.android.TextureHelper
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
  private var shoreTexture: Texture? = null
  private var planarTexture: Texture? = null
  private var reflectionHeight = 0f
  private val clampSampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE,
  )

  fun setPlanarReflection(texture: Texture?, height: Float) {
    if (texture === planarTexture && height == reflectionHeight) return
    planarTexture = texture
    reflectionHeight = height
    instances[OpticalSurface.WATER]?.let(::bindPlanarReflection)
  }

  private fun bindPlanarReflection(instance: MaterialInstance) {
    instance.setParameter("planarMap", planarTexture ?: checkNotNull(rippleTexture), clampSampler)
    instance.setParameter("planarEnabled", if (planarTexture != null) 1f else 0f)
    instance.setParameter("reflectionHeight", reflectionHeight)
  }

  fun setShoreline(bitmap: Bitmap, plane: VisualizationWaterPlane) {
    val instance = instances[OpticalSurface.WATER] ?: return
    if (shoreTexture != null) return
    val texture = Texture.Builder().width(bitmap.width).height(bitmap.height).levels(1)
      .format(Texture.InternalFormat.RGBA8).build(engine)
    try {
      TextureHelper.setBitmap(engine, texture, 0, bitmap)
    } catch (error: Exception) {
      engine.destroyTexture(texture)
      throw error
    }
    shoreTexture = texture
    instance.setParameter("shoreMap", texture, clampSampler)
    instance.setParameter("shoreOriginScale", plane.minX, plane.minZ,
      1f / (plane.maxX - plane.minX), 1f / (plane.maxZ - plane.minZ))
    instance.setParameter("shoreHeight", plane.height)
    instance.setParameter("shoreEnabled", 1f)
  }

  private var buildingLight = floatArrayOf(0f, 0.38f, 0.72f, 0f)

  fun setBuildingLighting(params: FloatArray) {
    if (params.size < 4) return
    System.arraycopy(params, 0, buildingLight, 0, 4)
    for ((surface, instance) in instances) {
      if (surface != OpticalSurface.WATER) {
        instance.setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
      }
    }
  }

  fun instance(surface: OpticalSurface): MaterialInstance? {
    instances[surface]?.let { return it }
    val water = surface == OpticalSurface.WATER
    if (water !in materials) materials[water] = buildMaterial(water)
    val material = materials[water] ?: return null
    return material.createInstance().apply {
      if (!water) {
        setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
      }
      when (surface) {
        OpticalSurface.GLASS -> {
          setParameter("roughness", 0.065f)
          setParameter("transmission", 0.97f)
          setParameter("absorption", 1.5f, 0.32f, 0.48f)
        }
        OpticalSurface.TINTED_GLASS -> {
          setParameter("roughness", 0.14f)
          setParameter("transmission", 0.89f)
          setParameter("absorption", 40f, 19f, 8f)
        }
        OpticalSurface.FROSTED_GLASS -> {
          setParameter("roughness", 0.32f)
          setParameter("transmission", 0.94f)
          setParameter("absorption", 1.5f, 0.65f, 0.8f)
        }
        OpticalSurface.WATER -> {
          val ripples = rippleTexture ?: buildRippleTexture().also { rippleTexture = it }
          setParameter("rippleMap", ripples, TextureSampler(TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
            TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.REPEAT))
          setParameter("shoreMap", ripples, clampSampler)
          setParameter("shoreOriginScale", 0f, 0f, 0f, 0f)
          setParameter("shoreHeight", 0f)
          setParameter("shoreEnabled", 0f)
          bindPlanarReflection(this)
        }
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
      for (name in listOf("rippleMap", "planarMap", "shoreMap")) {
        builder.samplerParameter(
          MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT,
          MaterialBuilder.ParameterPrecision.DEFAULT, name,
        )
      }
      builder
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "planarEnabled")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "reflectionHeight")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "shoreEnabled")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "shoreHeight")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "shoreOriginScale")
    } else {
      builder
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "transmission")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "absorption")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "buildingLight")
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
    shoreTexture?.let(engine::destroyTexture)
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
    highp float u = (n.x > n.z ? p.z : p.x) / 3.4;
    highp float v = p.y / 3.2;
    highp float2 uv = float2(u, v);
    highp float2 fw = fwidth(uv);
    float gridFade = 1.0 - smoothstep(0.22, 0.65, max(fw.x, fw.y));
    highp float band = floor(u);
    highp float storey = floor(v);
    float frameX = smoothstep(0.12 - fw.x, 0.22 + fw.x, fract(u)) * (1.0 - smoothstep(0.78 - fw.x, 0.88 + fw.x, fract(u)));
    float frameY = smoothstep(0.16 - fw.y, 0.26 + fw.y, fract(v)) * (1.0 - smoothstep(0.74 - fw.y, 0.84 + fw.y, fract(v)));
    float frame = mix(0.55, frameX * frameY, gridFade);
    float occupancy = fract(sin(band * 13.4 + storey * 27.11) * 214.37);
    float density = clamp(materialParams.buildingLight.y, 0.0, 0.96);
    float threshold = 1.0 - density;
    float litWindow = density > 0.003 ? smoothstep(threshold - 0.025, threshold + 0.025, occupancy) * frame : 0.0;
    float turnOrder = fract(occupancy * 17.31);
    float turnOn = smoothstep(turnOrder - 0.12, turnOrder + 0.04, materialParams.buildingLight.w * 1.10);
    float facade = 1.0 - smoothstep(0.5, 0.92, n.y);
    float strength = materialParams.buildingLight.x * facade * litWindow * turnOn;
    float3 coolTint = float3(0.78, 0.90, 1.0);
    float3 warmTint = mix(float3(1.0, 0.55, 0.20), float3(1.0, 0.84, 0.58), fract(occupancy * 5.3));
    float3 lightColor = mix(coolTint, warmTint, materialParams.buildingLight.z);
    material.emissive = float4(lightColor * strength * 1.15, 0.0);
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
    highp float3 world = getUserWorldPosition();
    highp float2 p = world.xz;
    highp float cycle = getUserTimeMod(64.0) / 64.0;
    highp float t = cycle * 6.2831853;
    highp float2 warped = p + .68 * sin(p.yx * float2(.39, .33) + float2(t * 2.0, -t * 3.0));
    highp float2 slope = wave(warped, float2(0.94, 0.34), 1.4, -10.0 * t, 0.023)
                       + wave(warped, float2(-0.44, 0.90), 3.1, -18.0 * t, 0.018)
                       + wave(warped, float2(0.65, -0.76), 6.2, -26.0 * t, 0.012);
    float2 ripples = texture(materialParams_rippleMap, warped * .65 + cycle * float2(3.0, -2.0)).xy - .5;
    ripples += texture(materialParams_rippleMap, warped.yx * 1.07 + cycle * float2(-4.0, 3.0)).yx - .5;
    slope += ripples * .19;
    float3 slopeWorld = float3(slope.x, 0.0, slope.y);
    float3x3 basis = getWorldTangentFrame();
    material.normal = normalize(float3(dot(slopeWorld, basis[0]), dot(slopeWorld, basis[1]), 1.0));
    prepareMaterial(material);
    float shore = 1.0;
    float foam = 0.0;
    if (materialParams.shoreEnabled > 0.5 && abs(world.y - materialParams.shoreHeight) < 0.75) {
      highp float4 transform = materialParams.shoreOriginScale;
      highp float2 uv = (p - transform.xy) * transform.zw;
      if (all(greaterThanEqual(uv, float2(0.0))) && all(lessThanEqual(uv, float2(1.0)))) {
        shore = texture(materialParams_shoreMap, uv).r;
        float band = smoothstep(0.012, 0.06, shore) * (1.0 - smoothstep(0.08, 0.28, shore));
        float breakup = 0.5 + 0.30 * sin(p.x * 0.7 + p.y * 0.55 - 13.0 * t)
                            + 0.20 * sin(p.y * 1.52 - p.x * 0.39 + 8.0 * t);
        foam = band * smoothstep(0.36, 0.82, breakup) * 0.60;
      }
    }
    float contact = mix(0.54, 1.0, smoothstep(0.015, 0.43, shore));
    float3 water = mix(float3(0.035, 0.12, 0.11), float3(0.021, 0.068, 0.084), smoothstep(0.0, 0.92, shore));
    material.baseColor = float4(mix(water * contact, float3(0.48, 0.54, 0.52), foam), 1.0);
    material.roughness = mix(0.085, 0.62, foam);
    material.ior = 1.333;
    material.transmission = mix(0.86 * contact, 0.22, foam);
    material.thickness = 0.45;
    material.absorption = float3(1.35, 0.30, 0.15);
    if (materialParams.planarEnabled > 0.5 && abs(world.y - materialParams.reflectionHeight) < 0.65) {
      highp float2 uv = getNormalizedViewportCoord().xy;
      highp float2 distorted = clamp(uv + slope * 0.021, float2(0.0), float2(1.0));
      float3 reflected = texture(materialParams_planarMap, uvToRenderTargetUV(distorted)).rgb;
      float fresnel = 0.0204 + 0.9796 * pow(1.0 - getNdotV(), 5.0);
      float weight = (0.20 + 0.76 * fresnel) * (1.0 - foam) * contact;
      material.emissive = float4(reflected * weight, 0.0);
    }
  }
"""
