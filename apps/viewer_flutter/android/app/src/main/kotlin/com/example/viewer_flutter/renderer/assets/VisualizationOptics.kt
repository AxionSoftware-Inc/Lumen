package com.example.viewer_flutter

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.filamat.MaterialBuilder
import java.util.Locale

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

  fun instance(surface: OpticalSurface): MaterialInstance? {
    instances[surface]?.let { return it }
    val water = surface == OpticalSurface.WATER
    if (water !in materials) materials[water] = buildMaterial(water)
    val material = materials[water] ?: return null
    return material.createInstance().apply {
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
        OpticalSurface.WATER -> Unit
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
    if (!water) {
      builder
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "transmission")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "absorption")
    }
    val pkg = builder.material(if (water) WATER_SHADER else GLASS_SHADER).build(engine)
    if (!pkg.isValid) {
      Log.w("LumenSample", "Could not build ${if (water) "water" else "glazing"} material")
      return null
    }
    val data = pkg.buffer
    return Material.Builder().payload(data, data.remaining()).build(engine)
  }

  fun destroy() {
    instances.values.forEach(engine::destroyMaterialInstance)
    materials.values.filterNotNull().forEach(engine::destroyMaterial)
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
  }
"""

private const val WATER_SHADER = """
  highp float2 wave(highp float2 p, highp float2 direction, highp float frequency,
                   highp float phase, float strength) {
    highp float cycle = dot(p, direction) * frequency + phase;
    float visible = 1.0 - smoothstep(0.45, 2.5, fwidth(cycle));
    return direction * (cos(cycle) * strength * visible);
  }
  void material(inout MaterialInputs material) {
    highp float2 p = getUserWorldPosition().xz;
    highp float t = getUserTimeMod(64.0) * 0.09817477;
    highp float2 slope = wave(p, float2(0.94, 0.34), 2.1, -13.0 * t, 0.055)
                       + wave(p, float2(-0.44, 0.90), 5.0, -24.0 * t, 0.035)
                       + wave(p, float2(0.65, -0.76), 12.0, -39.0 * t, 0.023);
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
