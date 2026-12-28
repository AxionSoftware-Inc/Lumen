package com.example.viewer_flutter.renderer.materials

import android.graphics.Bitmap
import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.android.TextureHelper
import com.google.android.filament.filamat.MaterialBuilder
import com.google.android.filament.filamat.MaterialPackage
import java.nio.ByteBuffer
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sqrt
import com.example.viewer_flutter.renderer.contracts.VisualizationWaterPlane

internal enum class OpticalSurface {
  GLASS, TINTED_GLASS, FROSTED_GLASS, WATER,
  LOW_E_GLASS, BRONZE_GLASS, BLUE_GLASS, SMOKE_GLASS, LAMINATED_GLASS, WIRED_GLASS;

  companion object {
    private val words = Regex("[\\p{L}]+")
    private val water = setOf("water", "seawater", "poolwater", "oceanwater", "riverwater", "lakewater", "wasser", "suv", "вода")
    private val glass = setOf("glass", "glassreal", "glazing", "glazedglass", "windowglass", "verre", "shisha", "oyna", "стекло")
    private val accessories = setOf(
      "frame", "trim", "seal", "gasket", "decal", "handle", "fiberglass", "fiber", "fibre", "paint", "painted",
      "sill", "mullion", "casing", "shutter", "blind", "curtain", "curtains", "wood", "wooden",
      "aluminum", "aluminium", "steel", "metal", "plastic", "pvc", "wall", "brick", "wool",
      "concrete", "gfrc", "tile", "ceramic", "porcelain", "stone", "block", "panel", "board",
      "plaster", "stucco", "gypsum", "insulation", "membrane", "roof", "door", "floor", "rail",
      "balustrade", "bar", "pipe", "waterproof", "waterproofing", "heater", "closet", "drain",
      "tank", "supply", "waste", "vent", "sprinkler", "plumbing", "back", "box", "stud", "lath",
      "glazed", "exterior", "interior", "jamb", "head", "devor", "beton", "gisht", "tosh",
    )

    fun fromMaterialName(name: String): OpticalSurface? {
      val tokens = words.findAll(name.lowercase(Locale.ROOT)).map { it.value }.toSet()
      if (tokens.any { it in accessories }) return null
      if (tokens.any { it in water }) return WATER
      // Match bare "window" only when it has no solid/substrate word and no non-glass qualifier.
      val isGlassToken = tokens.any { it in glass } || (tokens.size == 1 && "window" in tokens)
      if (!isGlassToken) return null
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
  private val officeInstances = mutableMapOf<OpticalSurface, MaterialInstance>()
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

  fun setExportTime(seconds: Float?) {
    instances[OpticalSurface.WATER]?.setParameter("exportTime", seconds ?: -1f)
  }

  fun setWind(
    dirX: Float,
    dirZ: Float,
    strength: Float,
    phase: Float,
    offsetX: Float,
    offsetZ: Float,
    gust: Float,
  ) {
    instances[OpticalSurface.WATER]?.apply {
      setParameter("windParams", dirX, dirZ, strength, phase)
      setParameter("windOffsets", offsetX, offsetZ, gust, 0f)
    }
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
  private var fastMotion = false

  fun setBuildingLighting(params: FloatArray) {
    if (params.size < 4) return
    System.arraycopy(params, 0, buildingLight, 0, 4)
    for ((surface, instance) in instances) {
      if (surface != OpticalSurface.WATER) {
        instance.setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
      }
    }
    officeInstances.values.forEach {
      it.setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
    }
  }

  fun setMotionTier(motion: Boolean) {
    if (fastMotion == motion) return
    fastMotion = motion
    val flag = if (motion) 1f else 0f
    officeInstances.values.forEach { it.setParameter("fastMotion", flag) }
    // Keep water on the full multi-wave/swell/foam shader at all times so waves
    // never freeze, flatten, or snap when starting/stopping orbit, zoom, or pan.
    instances[OpticalSurface.WATER]?.setParameter("fastMotion", 0f)
  }

  fun instance(surface: OpticalSurface, officeInterior: Boolean = false): MaterialInstance? {
    val office = officeInterior && (surface == OpticalSurface.GLASS || surface == OpticalSurface.TINTED_GLASS)
    val cache = if (office) officeInstances else instances
    cache[surface]?.let { return it }
    val water = surface == OpticalSurface.WATER
    if (water !in materials) materials[water] = buildMaterial(water)
    val material = materials[water] ?: return null
    return material.createInstance().apply {
      if (!water) {
        setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
        setParameter("officeInterior", if (office) 1f else 0f)
        setParameter("fastMotion", if (fastMotion) 1f else 0f)
      }
      when (surface) {
        OpticalSurface.GLASS -> {
          setParameter("roughness", 0.022f)
          setParameter("transmission", 0.96f)
          setParameter("absorption", 1.5f, 0.32f, 0.48f)
        }
        OpticalSurface.LOW_E_GLASS -> {
          setParameter("roughness", 0.08f)
          setParameter("transmission", 0.91f)
          setParameter("absorption", 7f, 3f, 2f)
        }
        OpticalSurface.LAMINATED_GLASS -> {
          setParameter("roughness", 0.06f)
          setParameter("transmission", 0.92f)
          setParameter("absorption", 3f, 4f, 5f)
        }
        OpticalSurface.TINTED_GLASS -> {
          setParameter("roughness", 0.14f)
          setParameter("transmission", 0.89f)
          setParameter("absorption", 40f, 19f, 8f)
        }
        OpticalSurface.BRONZE_GLASS -> {
          setParameter("roughness", 0.12f)
          setParameter("transmission", 0.86f)
          setParameter("absorption", 32f, 15f, 6f)
        }
        OpticalSurface.BLUE_GLASS -> {
          setParameter("roughness", 0.08f)
          setParameter("transmission", 0.90f)
          setParameter("absorption", 5f, 18f, 35f)
        }
        OpticalSurface.SMOKE_GLASS -> {
          setParameter("roughness", 0.18f)
          setParameter("transmission", 0.82f)
          setParameter("absorption", 46f, 46f, 46f)
        }
        OpticalSurface.WIRED_GLASS -> {
          setParameter("roughness", 0.30f)
          setParameter("transmission", 0.76f)
          setParameter("absorption", 12f, 12f, 12f)
        }
        OpticalSurface.FROSTED_GLASS -> {
          setParameter("roughness", 0.32f)
          setParameter("transmission", 0.94f)
          setParameter("absorption", 1.5f, 0.65f, 0.8f)
        }
        OpticalSurface.WATER -> {
          setParameter("exportTime", -1f)
          setParameter("fastMotion", 0f)
          setParameter("windParams", 0.67f, 0.74f, 0.38f, 0f)
          setParameter("windOffsets", 0f, 0f, 1f, 0f)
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
      cache[surface] = this
    }
  }

  private fun buildMaterial(water: Boolean): Material? {
    val name = if (water) "LumenWater" else "LumenGlazing"
    val sig = shaderSignature(water)
    return LumenMaterialCache.getOrCompile(engine, name, sig) { fl ->
      buildPackage(water, fl)
    }
  }

  companion object {
    private fun shaderSignature(water: Boolean): String =
      if (water) "water|ds=0|dw=1|aa=0|fm=1|opt=PERF|$WATER_SHADER" else "glass|ds=1|dw=0|blend=T|opt=PERF|$GLASS_SHADER"

    private fun buildPackage(water: Boolean, featureLevel: Engine.FeatureLevel): MaterialPackage {
      val builder = MaterialBuilder()
        .name(if (water) "LumenWater" else "LumenGlazing")
        .shading(MaterialBuilder.Shading.LIT)
        .refractionMode(MaterialBuilder.RefractionMode.NONE)
        .reflectionMode(MaterialBuilder.ReflectionMode.DEFAULT)
        .blending(if (water) MaterialBuilder.BlendingMode.OPAQUE else MaterialBuilder.BlendingMode.TRANSPARENT)
        .doubleSided(!water)
        .depthWrite(water)
        .specularAntiAliasing(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
      if (water) {
        for (name in listOf("rippleMap", "planarMap", "shoreMap")) {
          builder.samplerParameter(
            MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT,
            MaterialBuilder.ParameterPrecision.DEFAULT, name,
          )
        }
        builder
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "planarEnabled")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "exportTime")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "reflectionHeight")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "shoreEnabled")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "shoreHeight")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "shoreOriginScale")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "fastMotion")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windParams")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windOffsets")
      } else {
        builder
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "transmission")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "absorption")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "buildingLight")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "officeInterior")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "fastMotion")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windParams")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windOffsets")
      }
      return builder.material(if (water) WATER_SHADER else GLASS_SHADER).build(featureLevel)
    }

    fun prewarmShaders(featureLevel: Engine.FeatureLevel, includeWater: Boolean) {
      LumenMaterialCache.prewarmBytes("LumenGlazing", featureLevel, shaderSignature(false)) {
        buildPackage(water = false, featureLevel = it)
      }
      if (includeWater) {
        LumenMaterialCache.prewarmBytes("LumenWater", featureLevel, shaderSignature(true)) {
          buildPackage(water = true, featureLevel = it)
        }
      }
    }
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
        val capillary = cos(13 * u + 8 * v) * cos(5 * u - 11 * v)
        val roughness = (.31 + .20 * capillary + .48 * (dx * dx + dz * dz)).coerceIn(0.0, 1.0)
        pixels.put(((1 + dx / length) * 127.5).toInt().toByte())
        pixels.put(((1 + dz / length) * 127.5).toInt().toByte())
        pixels.put(((1 + 1 / length) * 127.5).toInt().toByte())
        pixels.put((roughness * 255).toInt().toByte())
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
    officeInstances.values.forEach(engine::destroyMaterialInstance)
    materials.values.filterNotNull().forEach(engine::destroyMaterial)
    rippleTexture?.let(engine::destroyTexture)
    shoreTexture?.let(engine::destroyTexture)
  }
}

private const val GLASS_SHADER = OFFICE_INTERIOR_SHADER + """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    float ndv = clamp(getNdotV(), 0.0, 1.0);
    float fresnel = 0.055 + 0.945 * pow(1.0 - ndv, 3.8);
    bool mapped = materialParams.officeInterior > 0.5;
    float baseAlpha = mapped
      ? clamp(1.0 - materialParams.transmission * 0.78 + fresnel * 0.44, 0.14, 0.92)
      : clamp((1.0 - materialParams.transmission) * 0.34 + 0.04 + fresnel * 0.58, 0.05, 0.64);
    float3 glassTint = mix(float3(0.88, 0.95, 0.99), float3(0.32, 0.44, 0.52),
      clamp(materialParams.absorption.x * 0.04, 0.0, 1.0));
    material.baseColor = float4(glassTint * ((mapped ? 0.16 : 0.48) * baseAlpha), baseAlpha);
    material.roughness = materialParams.roughness;
    material.reflectance = mapped ? 0.65 : 0.92;
    if (!mapped || materialParams.fastMotion > 0.5) {
      if (materialParams.buildingLight.x <= 0.01) return;
    }

    highp float3 p = getUserWorldPosition();
    float3 n = getWorldGeometricNormalVector();
    highp float2 uv = float2((abs(n.x) > abs(n.z) ? p.z : p.x) / 3.4, p.y / 3.2);
    highp float2 fw = fwidth(uv);
    float detail = 1.0 - smoothstep(0.035, 0.20, max(fw.x, fw.y));
    float grid = 1.0 - smoothstep(0.16, 0.42, max(fw.x, fw.y));
    float facade = 1.0 - smoothstep(0.35, 0.66, abs(n.y));
    if (facade <= 0.0) return;

    highp float2 cell = floor(uv);
    float seed = fract(sin(dot(cell, float2(13.4, 27.11))) * 214.37);
    float2 pane = fract(uv);
    float2 edge = min(pane, 1.0 - pane);
    float2 frame = smoothstep(float2(0.027) - fw, float2(0.047) + fw, edge);
    float coverage = mix(0.85, frame.x * frame.y, grid);
    float night = officeLightLevel(seed, materialParams.buildingLight);
    float3 light = officeLightColor(seed, materialParams.buildingLight.z);
    if (!mapped || materialParams.fastMotion > 0.5) {
      material.emissive = float4(light * (night * coverage * grid * facade * 0.52), 0.0);
      return;
    }

    float4 room = float4(0.14, 0.14, 0.13, 0.0);
    if (detail > 0.0) {
      room = mix(room, officeInterior((pane - 0.04) / 0.92, n, 3.13, 2.94, seed), detail);
    }
    float facing = smoothstep(0.06, 0.52, getNdotV()) * facade;
    float alpha = mix(baseAlpha, mix(0.95, 0.72, coverage), facade);
    material.baseColor = float4(mix(float3(0.05, 0.07, 0.08),
      room.rgb * float3(0.86, 0.94, 1.04), coverage * facing) * alpha, alpha);
    // Boost HDR emissive intensity so night 2700K/5000K rooms trigger soft optical Bloom.
    float3 litRoom = light * (room.rgb * (1.65 + 0.45 * seed) + 4.2 * room.a + 0.28 * (1.0 - detail));
    material.emissive = float4(litRoom * (night * coverage * grid * facing), 0.0);
  }
"""

private const val WATER_SHADER = """
  void material(inout MaterialInputs material) {
    highp float3 world = getUserWorldPosition();
    highp float2 p = world.xz;
    highp float2 windDir = normalize(materialParams.windParams.xy + float2(1e-5, 0.0));
    highp float2 windPerp = float2(-windDir.y, windDir.x);
    float windStrength = clamp(materialParams.windParams.z, 0.0, 1.65);
    float isExport = step(0.0, materialParams.exportTime);
    highp float cycle = (isExport > 0.5 ? materialParams.exportTime : getUserTimeMod(64.0)) / 64.0;
    highp float t = isExport > 0.5 ? (cycle * 6.2831853) : materialParams.windParams.w;
    highp float2 drift = isExport > 0.5
      ? (cycle * float2(14.0, -9.0))
      : materialParams.windOffsets.xy;
    // Calm wind (0%) turns water into a near-mirror reflecting pool; strong gusts chop waves up.
    float waveAmp = mix(0.08, 1.42, clamp(windStrength, 0.0, 1.35));

    float2 rA;
    float2 rB = float2(0.0);
    float2 rC = float2(0.0);
    float4 rippleA;
    float4 rippleB = float4(0.5);
    float windPatch;
    float2 macroSlope;
    if (materialParams.fastMotion > 0.5) {
      highp float2 uvFast = p * 0.14 - drift * 0.55;
      rippleA = texture(materialParams_rippleMap, uvFast);
      rA = (rippleA.xy - 0.5) * 0.85;
      windPatch = 0.5;
      macroSlope = float2(0.0);
    } else {
      highp float2 rotP = float2(p.x * windDir.x + p.y * windDir.y,
                                 p.x * windPerp.x + p.y * windPerp.y);
      highp float2 warp = 0.45 * sin(p.yx * float2(0.083, 0.071) + float2(t * 0.55, -t * 0.82));
      highp float2 uvA = (p + warp) * 0.36 - drift * 0.85;
      highp float2 uvB = (rotP - warp) * 0.143 - float2(drift.x * 0.42 + drift.y * 0.31, drift.y * 0.42 - drift.x * 0.25);
      highp float2 uvC = (rotP + warp * 2.4) * 0.036 - drift * 0.22;

      float fadeA = 1.0 - smoothstep(0.18, 0.72, max(fwidth(uvA.x), fwidth(uvA.y)));
      float fadeB = 1.0 - smoothstep(0.18, 0.72, max(fwidth(uvB.x), fwidth(uvB.y)));
      float fadeC = 1.0 - smoothstep(0.32, 0.95, max(fwidth(uvC.x), fwidth(uvC.y)));
      rippleA = texture(materialParams_rippleMap, uvA);
      rippleB = texture(materialParams_rippleMap, uvB);
      float4 rippleC = texture(materialParams_rippleMap, uvC);
      rA = (rippleA.xy - 0.5) * fadeA;
      rB = (rippleB.yx - 0.5) * fadeB;
      rC = (rippleC.xy - 0.5) * fadeC;

      windPatch = 0.5 + 0.5 * sin(dot(p, windDir) * 0.024 - t * 0.52)
                            * cos(dot(p, windPerp) * 0.019 + t * 0.31);
      highp float2 swellDirB = normalize(windDir * 0.80 + windPerp * 0.60);
      float swellA = cos(dot(p, windDir) * 0.18 + sin(dot(p, windPerp) * 0.05) - 1.35 * t);
      float swellB = cos(dot(p, swellDirB) * 0.095 + cos(dot(p, windDir) * 0.04) - 0.92 * t);
      macroSlope = (windDir * swellA * 0.072 + swellDirB * swellB * 0.052)
                 * (0.45 + 0.55 * windPatch);
    }
    float2 slope = ((rA * 0.28 + rB * 0.22 + rC * 0.20) * (0.65 + 0.35 * windPatch) + macroSlope) * waveAmp;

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
        // Animated lapping shoreline & bridge-pier foam scaled by live wind strength.
        float foamScale = mix(0.28, 1.25, clamp(windStrength, 0.0, 1.2));
        float primaryBand = (1.0 - smoothstep(0.0, 0.13, shore));
        float waveRing = smoothstep(0.02, 0.06, shore) * (1.0 - smoothstep(0.09, 0.28, shore))
                       * (0.5 + 0.5 * sin(shore * 34.0 - 1.6 * t));
        float breakup = 0.5 + 0.30 * sin(dot(p, windDir) * 0.65 - 1.4 * t)
                            + 0.20 * sin(dot(p, windPerp) * 1.48 + 1.1 * t);
        foam = clamp((primaryBand * 0.90 + waveRing * 0.55) * smoothstep(0.30, 0.76, breakup) * foamScale, 0.0, 0.92);
      }
    }

    // Schlick Fresnel: top-down views reveal shallow/deep absorption; grazing angles reflect sky.
    float ndv = clamp(getNdotV(), 0.0, 1.0);
    float fresnel = 0.0204 + 0.9796 * pow(1.0 - ndv, 5.0);
    float depthFactor = smoothstep(0.0, 0.78, shore);
    float3 shallowTint = float3(0.022, 0.125, 0.148);
    float3 deepTint = float3(0.004, 0.018, 0.046);
    float waveCrest = clamp(macroSlope.x * 8.0 + macroSlope.y * 5.5, -0.35, 0.55);
    // Subtle sunlit seabed shimmer visible in shallow water when looking downward.
    float caustic = (1.0 - depthFactor) * ndv * (0.5 + 0.5 * sin(p.x * 0.55 + t * 6.0) * cos(p.y * 0.52 - t * 5.0));
    float3 water = mix(shallowTint, deepTint, depthFactor) * (0.82 + 0.52 * max(waveCrest, 0.0))
                 + float3(0.018, 0.055, 0.075) * max(waveCrest, 0.0)
                 + float3(0.04, 0.08, 0.07) * caustic;
    water *= (1.0 - fresnel * 0.85);

    float3 foamColor = float3(0.86, 0.90, 0.92);
    material.baseColor = float4(mix(water, foamColor, foam), 1.0);
    float rippleRoughness = clamp(0.024 + 0.050 * windPatch - waveCrest * 0.022 +
      0.10 * mix(rippleA.a, rippleB.a, 0.45) * (0.38 + 0.62 * windPatch), 0.015, 0.25);
    material.roughness = mix(rippleRoughness, 0.68, foam);
    // Avoid doubling sky radiance when planar reflection already captures the sky and buildings.
    material.reflectance = materialParams.planarEnabled > 0.5 ? 0.03 : 0.36;
    material.metallic = 0.0;

    if (materialParams.planarEnabled > 0.5 && abs(world.y - materialParams.reflectionHeight) < 0.65) {
      highp float2 uv = getNormalizedViewportCoord().xy;
      highp float2 distorted = clamp(uv + slope * (0.11 + 0.25 * rippleRoughness), float2(0.0), float2(1.0));
      float3 reflected = texture(materialParams_planarMap, uvToRenderTargetUV(distorted)).rgb;
      float refLuma = dot(reflected, float3(0.2126, 0.7152, 0.0722));
      float skyMask = smoothstep(0.32, 1.15, refLuma);
      float3 richReflected = mix(reflected, float3(0.015, 0.062, 0.135), skyMask * 0.76);
      richReflected = (richReflected / (1.0 + richReflected * 1.1)) * 0.62;
      float weight = (0.12 + 0.78 * fresnel) * (1.0 - foam * 0.85) * mix(0.68, 1.0, depthFactor);
      material.emissive = float4(richReflected * weight, 0.0);
    }
  }
"""
