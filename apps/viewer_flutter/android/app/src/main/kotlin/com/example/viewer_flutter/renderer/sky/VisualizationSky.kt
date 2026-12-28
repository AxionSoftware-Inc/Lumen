package com.example.viewer_flutter.renderer.sky

import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.filamat.MaterialBuilder
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.tan
import com.example.viewer_flutter.renderer.contracts.PROCEDURAL_SKY_LAYER
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache

/**
 * Dedicated procedural sky and atmosphere module.
 *
 * Draws the atmosphere in one background pass. A small periodic noise texture supplies
 * the cloud layers, with lighting and weather controlled by uniforms.
 */
internal class VisualizationSky(
  private val engine: Engine,
  private val scene: Scene,
) {
  private data class AtmosphereProfile(
    val rayleigh: Float,
    val mie: Float,
    val ozone: Float,
    val warmth: Float,
    val silverLining: Float,
    val cirrus: Float,
  )

  var cloudCover: Float = 0.45f
    private set
  var haze: Float = 0.40f
    private set
  var skyWarmth: Float = 0.50f
    private set
  var skyTintId: String = "natural"
    private set
  private var backdropModeValue: Float = 0f

  private var entity: Int = 0
  private var vb: VertexBuffer? = null
  private var ib: IndexBuffer? = null
  private var material: Material? = null
  private var instance: MaterialInstance? = null
  private var cloudTexture: Texture? = null

  fun load() {
    val mat = checkNotNull(
      LumenMaterialCache.getOrCompile(engine, "LumenProceduralSky", SKY_SIG) { fl ->
        buildSkyPackage(fl)
      },
    ) { "Could not compile LumenProceduralSky" }
    material = mat
    val clouds = buildCloudNoise(engine).also { cloudTexture = it }
    val inst = mat.createInstance().apply {
      setParameter("skyParams", 0f, cloudCover, haze, 0f)
      setParameter("atmosphereParams", 0.30f, 0.16f, 2.4f, 0.70f)
      setParameter("atmosphereDetail", 0.90f, 0.55f, 0.28f, 0f)
      setParameter("solarParams", 0.75f, 0.82f, 0f, 0.50f)
      setParameter("skyTint", 1f, 1f, 1f, 0f)
      setParameter("backdropMode", backdropModeValue)
      setParameter("windCloud", 0f, 0f, 0.67f, 0.74f)
      setParameter("cloudNoise", clouds, TextureSampler(
        TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
        TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.REPEAT,
      ))
    }
    instance = inst

    val quadVerts = floatArrayOf(
      -1f, -1f, 1f, -1f, -1f,
       1f, -1f, 1f,  1f, -1f,
       1f,  1f, 1f,  1f,  1f,
      -1f,  1f, 1f, -1f,  1f,
    )
    val vBytes = ByteBuffer.allocateDirect(quadVerts.size * 4).order(ByteOrder.nativeOrder())
    for (v in quadVerts) vBytes.putFloat(v)
    vBytes.flip()
    vb = VertexBuffer.Builder().bufferCount(1).vertexCount(4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
      .build(engine).also { it.setBufferAt(engine, 0, vBytes) }

    val faces = shortArrayOf(0, 1, 2, 0, 2, 3)
    val iBytes = ByteBuffer.allocateDirect(faces.size * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    iBytes.put(faces).flip()
    ib = IndexBuffer.Builder().indexCount(faces.size).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, iBytes) }

    entity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(0f, 0f, 0f, 1f, 1f, 1f))
      .culling(false)
      .fog(false)
      .priority(7)
      .layerMask(0xff, PROCEDURAL_SKY_LAYER)
      .castShadows(false)
      .receiveShadows(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb!!, ib!!)
      .material(0, inst)
      .build(engine, entity)
    scene.addEntity(entity)
  }

  fun setVisible(visible: Boolean) {
    if (entity == 0) return
    val rm = engine.renderableManager
    val inst = rm.getInstance(entity)
    if (inst != 0) {
      rm.setLayerMask(inst, 0xff, if (visible) PROCEDURAL_SKY_LAYER else 0)
    }
  }

  fun configure(
    cloudCover: Float = this.cloudCover,
    haze: Float = this.haze,
    skyWarmth: Float = this.skyWarmth,
    skyTintId: String = this.skyTintId,
  ) {
    this.cloudCover = cloudCover.coerceIn(0f, 1f)
    this.haze = haze.coerceIn(0f, 1f)
    this.skyWarmth = skyWarmth.coerceIn(0f, 1f)
    this.skyTintId = skyTintId
  }

  fun setWind(cloudOffsetX: Float, cloudOffsetZ: Float, dirX: Float, dirZ: Float) {
    instance?.setParameter("windCloud", cloudOffsetX, cloudOffsetZ, dirX, dirZ)
  }

  fun setBackdropMode(mode: String) {
    backdropModeValue = when (mode) {
      "garden" -> 1f
      "city" -> 2f
      "mountain" -> 3f
      "highrise" -> 4f
      "overcast" -> 5f
      else -> 0f
    }
    instance?.setParameter("backdropMode", backdropModeValue)
  }

  fun updateCamera(yaw: Double, pitch: Double, aspect: Double, yShift: Double = 0.0) {
    val inst = instance ?: return
    val x = cos(yaw).toFloat()
    val z = sin(yaw).toFloat()
    val c = cos(pitch).toFloat()
    val s = sin(pitch).toFloat()
    val vertical = tan(Math.toRadians(22.5)).toFloat()
    val horizontal = vertical * aspect.toFloat()
    val upX = -s * x * vertical
    val upY = c * vertical
    val upZ = -s * z * vertical
    val sh = yShift.toFloat()
    inst.setParameter("forward", -c * x - sh * upX, -s - sh * upY, -c * z - sh * upZ)
    inst.setParameter("right", z * horizontal, 0f, -x * horizontal)
    inst.setParameter("up", upX, upY, upZ)
  }

  /**
   * Updates atmospheric colors and uniforms from sun direction, altitude, and season.
   * Returns the computed horizon RGB so scene fog stays seamlessly matched.
   */
  fun updateLighting(
    direction: FloatArray,
    altitude: Double,
    season: String,
    preset: String = "daylight",
    cloudCover: Float = this.cloudCover,
    haze: Float = this.haze,
    skyWarmth: Float = this.skyWarmth,
    skyTintId: String = this.skyTintId,
  ): FloatArray {
    configure(cloudCover, haze, skyWarmth, skyTintId)
    val inst = instance
    val daylight = smoothstep(-5.0, 24.0, altitude)
    val twilight = smoothstep(-12.0, 2.0, altitude) * (1f - daylight)
    val night = 1f - smoothstep(-15.0, -4.0, altitude)
    val blueHour = smoothstep(-15.0, -5.0, altitude) * (1f - smoothstep(-5.0, 3.0, altitude))
    val lowSun = 1f - smoothstep(0.0, 26.0, altitude)
    val warmShift = (this.skyWarmth - 0.5f) * 2f // -1 cool .. +1 warm
    val atmosphere = when (season) {
      "spring" -> AtmosphereProfile(0.30f, 0.13f, 0.82f, -0.03f, 0.92f, 0.34f)
      "autumn" -> AtmosphereProfile(0.24f, 0.24f, 0.70f, 0.16f, 1.12f, 0.48f)
      "winter" -> AtmosphereProfile(0.36f, 0.17f, 1.04f, -0.13f, 0.78f, 0.20f)
      else -> AtmosphereProfile(0.34f, 0.16f, 0.94f, 0.02f, 1.00f, 0.38f)
    }
    val timeWarm = when (preset) {
      "golden" -> 0.24f
      "evening" -> 0.30f
      "night" -> -0.14f
      "studio" -> -0.03f
      else -> 0.01f
    }
    val w = (warmShift * 0.42f + atmosphere.warmth + timeWarm * (0.45f + 0.55f * lowSun))
      .coerceIn(-0.42f, 0.62f)
    val sunElevation = sin(Math.toRadians(altitude)).toFloat().coerceIn(-1f, 1f)
    val positiveElevation = sunElevation.coerceAtLeast(0.035f)
    val airMass = (1f / (positiveElevation + 0.10f)).coerceIn(0.85f, 9.0f)
    val turbidity = (1.55f + 1.65f * this.haze + 0.75f * this.cloudCover +
      (1f - atmosphere.ozone) * 0.55f).coerceIn(1.5f, 5.8f)
    val solarExtinction = exp(-0.035f * turbidity * airMass).coerceIn(0.20f, 0.98f)
    val rayleighStrength = (atmosphere.rayleigh * (0.82f + 0.18f * (1f - this.haze)))
      .coerceIn(0.14f, 0.48f)
    val mieStrength = (atmosphere.mie * (0.72f + 0.52f * this.haze + 0.20f * this.cloudCover))
      .coerceIn(0.08f, 0.42f)
    val tintVals = when (this.skyTintId) {
      "rose" -> floatArrayOf(1.18f, 0.78f, 0.96f, 0.42f)
      "peach" -> floatArrayOf(1.20f, 0.90f, 0.72f, 0.40f)
      "lavender" -> floatArrayOf(0.88f, 0.80f, 1.22f, 0.40f)
      "cyan" -> floatArrayOf(0.76f, 1.06f, 1.18f, 0.36f)
      else -> floatArrayOf(1.0f, 1.0f, 1.0f, 0.0f)
    }
    val rawHorizon = floatArrayOf(
      (0.011f + 0.48f * daylight + 0.18f * twilight + 0.030f * blueHour + w * 0.14f * (1f - night)).coerceAtLeast(.004f),
      (0.018f + 0.58f * daylight + 0.10f * twilight + 0.048f * blueHour + w * 0.04f * (1f - night)).coerceAtLeast(.006f),
      (0.041f + 0.71f * daylight + 0.09f * twilight + 0.135f * blueHour - w * 0.13f * (1f - night)).coerceAtLeast(.014f),
    )
    val horizon = FloatArray(3) { i ->
      rawHorizon[i] * (1f - tintVals[3] + tintVals[3] * tintVals[i])
    }
    if (inst != null) {
      inst.setParameter("sun", -direction[0], -direction[1], -direction[2])
      inst.setParameter("horizon", rawHorizon[0], rawHorizon[1], rawHorizon[2])
      inst.setParameter(
        "zenith",
        (0.002f + 0.044f * daylight + 0.009f * blueHour + w * 0.018f * daylight).coerceAtLeast(.002f),
        0.005f + 0.178f * daylight + 0.025f * blueHour,
        (0.016f + 0.47f * daylight + 0.083f * blueHour - w * 0.05f * daylight).coerceAtLeast(.01f),
      )
      inst.setParameter(
        "sunset",
        (1.10f + w * 0.25f).coerceIn(0.7f, 1.4f),
        (0.29f + 0.29f * daylight + w * 0.05f).coerceIn(0.1f, 0.9f),
        (0.065f + 0.29f * daylight - w * 0.12f).coerceIn(0.02f, 0.8f),
      )
      val glow = (twilight + .30f * lowSun * daylight) * (0.72f + 0.45f * this.skyWarmth)
      inst.setParameter("skyParams", glow, this.cloudCover, this.haze, night)
      inst.setParameter("lightPhase", daylight, lowSun)
      inst.setParameter(
        "atmosphereParams",
        rayleighStrength,
        mieStrength,
        turbidity,
        atmosphere.silverLining,
      )
      inst.setParameter(
        "atmosphereDetail",
        atmosphere.ozone,
        (0.36f + 0.28f * this.haze + 0.10f * this.cloudCover).coerceIn(0.30f, 0.86f),
        atmosphere.cirrus,
        (1f - solarExtinction).coerceIn(0f, 1f),
      )
      inst.setParameter("solarParams", sunElevation, solarExtinction, w, airMass / 9f)
      inst.setParameter("skyTint", tintVals[0], tintVals[1], tintVals[2], tintVals[3])
    }
    return horizon
  }

  fun destroy() {
    if (entity != 0) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      entity = 0
    }
    vb?.let(engine::destroyVertexBuffer); vb = null
    ib?.let(engine::destroyIndexBuffer); ib = null
    instance?.let(engine::destroyMaterialInstance); instance = null
    material?.let(engine::destroyMaterial); material = null
    cloudTexture?.let(engine::destroyTexture); cloudTexture = null
  }

  companion object {
    private const val SKY_SIG = "sky|volumetric-v2|unlit|device|cull=NONE|dw=0|opt=PERF|$PROCEDURAL_SKY_SHADER"

    private fun buildSkyPackage(featureLevel: Engine.FeatureLevel) =
      MaterialBuilder().name("LumenProceduralSky")
        .shading(MaterialBuilder.Shading.UNLIT)
        .vertexDomain(MaterialBuilder.VertexDomain.DEVICE)
        .culling(MaterialBuilder.CullingMode.NONE)
        .depthWrite(false)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .platform(MaterialBuilder.Platform.MOBILE)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .flipUV(false)
        .require(MaterialBuilder.VertexAttribute.UV0)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "forward")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "right")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "up")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "sun")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "horizon")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "zenith")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "sunset")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "skyParams")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "atmosphereParams")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "atmosphereDetail")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "solarParams")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "skyTint")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT2, "lightPhase")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "backdropMode")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windCloud")
        .samplerParameter(
          MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT,
          MaterialBuilder.ParameterPrecision.DEFAULT, "cloudNoise",
        )
        .material(PROCEDURAL_SKY_SHADER)
        .build(featureLevel)

    fun prewarmShaders(featureLevel: Engine.FeatureLevel) {
      LumenMaterialCache.prewarmBytes("LumenProceduralSky", featureLevel, SKY_SIG) { buildSkyPackage(it) }
    }
  }
}

private fun buildCloudNoise(engine: Engine): Texture {
  val size = 128
  val pixels = ByteBuffer.allocateDirect(size * size * 4)
  for (y in 0 until size) {
    for (x in 0 until size) {
      val u = (x + .5f) / size
      val v = (y + .5f) / size
      val base = tileNoise(u, v, 4, 13) * .46f + tileNoise(u, v, 8, 29) * .29f +
        tileNoise(u, v, 16, 41) * .17f + tileNoise(u, v, 32, 53) * .08f
      val wisps = tileNoise(u, v, 8, 71) * .57f + tileNoise(u, v, 16, 83) * .29f +
        tileNoise(u, v, 32, 103) * .14f
      pixels.put((base * 255f).toInt().toByte())
      pixels.put((wisps * 255f).toInt().toByte())
      pixels.put(0)
      pixels.put(255.toByte())
    }
  }
  pixels.flip()
  return Texture.Builder().width(size).height(size).levels(8)
    .sampler(Texture.Sampler.SAMPLER_2D)
    .format(Texture.InternalFormat.RGBA8)
    .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
    .build(engine).also {
      it.setImage(engine, 0, Texture.PixelBufferDescriptor(pixels, Texture.Format.RGBA, Texture.Type.UBYTE))
      it.generateMipmaps(engine)
    }
}

private fun tileNoise(u: Float, v: Float, cells: Int, seed: Int): Float {
  val x = u * cells
  val y = v * cells
  val i = floor(x).toInt()
  val j = floor(y).toInt()
  val dx = x - i
  val dy = y - j
  val sx = dx * dx * (3f - 2f * dx)
  val sy = dy * dy * (3f - 2f * dy)
  fun corner(a: Int, b: Int): Float {
    var key = (a and (cells - 1)) * 374761393 + (b and (cells - 1)) * 668265263 + seed * 69069
    key = (key xor (key ushr 13)) * 1274126177
    return ((key xor (key ushr 16)) and 0xffff) / 65535f
  }
  val top = corner(i, j) * (1f - sx) + corner(i + 1, j) * sx
  val bottom = corner(i, j + 1) * (1f - sx) + corner(i + 1, j + 1) * sx
  return top * (1f - sy) + bottom * sy
}

private fun smoothstep(a: Double, b: Double, value: Double): Float {
  val t = ((value - a) / (b - a)).coerceIn(0.0, 1.0)
  return (t * t * (3.0 - 2.0 * t)).toFloat()
}

private const val PROCEDURAL_SKY_SHADER = """
  highp float skyHash(highp float2 p) {
    highp float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
  }
  float starLayer(highp float3 ray, float scale, float densityCut) {
    highp float2 gridUv = (ray.xz / (ray.y + 0.42)) * scale;
    highp float2 cell = floor(gridUv);
    highp float2 local = fract(gridUv);
    float rnd = skyHash(cell);
    if (rnd < densityCut) return 0.0;
    highp float2 center = float2(0.25 + 0.5 * skyHash(cell + float2(7.1, 13.7)),
                                 0.25 + 0.5 * skyHash(cell + float2(19.3, 3.9)));
    float d = length(local - center);
    float pinpoint = exp(-d * d * 55.0);
    float mag = pow((rnd - densityCut) / (1.0 - densityCut), 2.2);
    return pinpoint * mag;
  }
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    highp float2 uv = getUV0();
    highp float3 ray = normalize(materialParams.forward + uv.x * materialParams.right + uv.y * materialParams.up);
    highp float alignment = dot(ray, materialParams.sun);
    float elevation = max(0.0, ray.y);

    float glow = materialParams.skyParams.x;
    float cloudCover = materialParams.skyParams.y;
    float haze = materialParams.skyParams.z;
    float night = materialParams.skyParams.w;

    float daylight = materialParams.lightPhase.x;
    float lowSun = materialParams.lightPhase.y;
    float rayleighStrength = materialParams.atmosphereParams.x;
    float mieStrength = materialParams.atmosphereParams.y;
    float turbidity = materialParams.atmosphereParams.z;
    float silverLining = materialParams.atmosphereParams.w;
    float sunElevation = materialParams.solarParams.x;
    float solarExtinction = materialParams.solarParams.y;
    float seasonalWarmth = materialParams.solarParams.z;
    float ozoneStrength = materialParams.atmosphereDetail.x;
    float multipleScatter = materialParams.atmosphereDetail.y;
    float cirrusStrength = materialParams.atmosphereDetail.z;
    float extinctionDepth = materialParams.atmosphereDetail.w;
    highp float sunGap = max(0.0, 1.0 - alignment);
    float skyGradient = 1.0 - exp2(-elevation * mix(7.5, 3.8, haze));
    float phase = 0.84 + 0.16 * alignment * alignment;
    // Preserve the exact horizon color used by Filament's ground fog at ray.y == 0
    // so the infinite ground plain melts seamlessly into the sky with zero seam.
    float3 sky = mix(materialParams.horizon, materialParams.zenith * phase, skyGradient);
    float above = smoothstep(0.0, 0.085, ray.y);
    float sunsetCone = 1.0 / (1.0 + 12.0 * sunGap * sunGap);
    sky += materialParams.sunset * glow * sunsetCone * exp2(-5.5 * elevation) * above;
    float duskBand = smoothstep(0.015, 0.085, elevation) * (1.0 - smoothstep(0.10, 0.32, elevation));
    sky += float3(0.20, 0.085, 0.135) * glow * duskBand * smoothstep(0.1, 0.85, -alignment);

    // Physically-inspired Rayleigh/Mie lift. The base gradient remains deliberately
    // conservative for mobile, while these terms add the missing angular response:
    // blue zenith, bright forward scattering, and a warm circumsolar transition.
    float rayleighPhase = 0.75 * (1.0 + alignment * alignment);
    float mieG = 0.78 - 0.10 * clamp(turbidity / 5.8, 0.0, 1.0);
    float mieDenom = max(1.0 + mieG * mieG - 2.0 * mieG * alignment, 0.035);
    float miePhase = (1.0 - mieG * mieG) / (4.0 * 3.14159265 * pow(mieDenom, 1.5));
    float horizonScatter = exp(-max(ray.y, -0.02) * (2.4 + 0.85 * turbidity));
    float extinction = mix(0.46, 1.0, solarExtinction) * daylight;
    float3 rayleighBlue = float3(0.16, 0.34, 0.92);
    float3 mieWarm = mix(
      float3(0.62, 0.78, 1.0),
      float3(1.0, 0.30, 0.075),
      clamp(0.50 + 0.62 * seasonalWarmth + 0.36 * lowSun, 0.0, 1.0)
    );
    sky += rayleighBlue * rayleighPhase * rayleighStrength * (0.045 + 0.050 * elevation) * extinction;
    sky += mieWarm * miePhase * mieStrength * (0.10 + 0.16 * horizonScatter) * extinction;

    // A restrained ozone/twilight band adds the subtle color temperature shift
    // visible above the horizon during sunrise and sunset.
    float twilightOzone = smoothstep(-0.16, 0.05, sunElevation) *
      (1.0 - smoothstep(0.05, 0.34, sunElevation));
    float ozoneBand = smoothstep(0.02, 0.42, elevation) *
      (1.0 - smoothstep(0.42, 0.95, elevation));
    float ozoneAbsorption = exp(-ozoneStrength * extinctionDepth * 0.16);
    float3 ozoneColor = mix(float3(1.0, 0.52, 0.30), float3(0.48, 0.60, 1.0),
      smoothstep(0.0, 0.72, elevation));
    sky += ozoneColor * twilightOzone * ozoneBand *
      (0.018 + 0.028 * multipleScatter) * ozoneAbsorption;

    // The solar color is intentionally split into a compact white core, a golden
    // aureole, and a broad low-energy warm band. This makes the temperature falloff
    // visible even when the sun is not directly inside the camera frame.
    float sunVisibility = smoothstep(-0.08, 0.04, sunElevation);
    float warmFactor = clamp(0.48 + 0.64 * seasonalWarmth + 0.42 * lowSun, 0.0, 1.0);
    float3 outerSolarColor = mix(float3(0.42, 0.66, 1.0), float3(1.0, 0.50, 0.16), warmFactor);
    float3 innerSolarColor = mix(float3(0.78, 0.90, 1.0), float3(1.0, 0.34, 0.07), warmFactor);
    float broadSolar = exp(-sunGap * (2.05 - 0.28 * haze));
    float circumSolar = exp(-sunGap * (8.5 - 2.0 * haze));
    float solarMask = smoothstep(-0.055, 0.10, ray.y) * sunVisibility;
    sky += outerSolarColor * broadSolar * (0.012 + 0.022 * mieStrength) * solarMask * daylight;
    sky += innerSolarColor * circumSolar * (0.045 + 0.085 * mieStrength) * solarMask * daylight;

    // Mie forward-scattering halo + realistic glowing solar disc and corona.
    float aureole = 1.0 / (1.0 + sunGap * mix(160.0, 55.0, haze));
    float sunVis = smoothstep(-0.024, 0.025, materialParams.sun.y);
    float3 sunColor = mix(float3(1.0, 0.96, 0.86), materialParams.sunset, lowSun);
    sky += sunColor * (0.28 + 0.36 * haze) * aureole * aureole * sunVis * above;
    float sunDiskGlow = 0.0;
    if (sunVis > 0.0 && alignment > 0.92) {
      highp float radius = length(cross(ray, materialParams.sun));
      highp float aa = max(fwidth(radius), 0.00025);
      // The real solar angular radius is about 0.00465 radians.  Keeping the
      // disc physically compact and using the corona for readability avoids a
      // painted-looking white sun on tablet displays.
      float disk = 1.0 - smoothstep(0.0040 - aa, 0.00535 + aa, radius);
      float diskRadius = clamp(radius / 0.00535, 0.0, 1.0);
      // Limb darkening: the solar edge is slightly dimmer and warmer than the white-hot core.
      float centreProfile = sqrt(max(0.0, 1.0 - diskRadius * diskRadius));
      float limb = 0.70 + 0.30 * centreProfile;
      float coreMix = 1.0 - smoothstep(0.08, 0.78, diskRadius);
      float3 coreColor = mix(sunColor, float3(1.0, 0.985, 0.92), 0.58);
      float3 rimColor = mix(sunColor, float3(1.0, 0.48, 0.12), 0.12 + 0.24 * lowSun);
      float3 diskColor = mix(rimColor, coreColor, coreMix);
      // Two corona scales keep the disk from reading as a flat white decal on mobile.
      float tightCorona = exp(-radius * 92.0) * (0.48 + 0.22 * haze);
      float wideCorona = exp(-radius * 18.0) * (0.11 + 0.12 * haze);
      sunDiskGlow = (14.0 * disk * limb + tightCorona + wideCorona) *
        smoothstep(-0.004, 0.012, ray.y) * sunVis;
      sky += diskColor * (14.0 * disk * limb) * smoothstep(-0.004, 0.012, ray.y) * sunVis;
      sky += sunColor * (tightCorona + wideCorona) * smoothstep(-0.004, 0.012, ray.y) * sunVis;
    }
    float3 tint = mix(float3(1.0), materialParams.skyTint.rgb, materialParams.skyTint.a);
    sky *= tint;

    // Two cloud planes drifting organically along the unified WindController vector.
    highp float2 cloudDrift = materialParams.windCloud.xy;
    float cloudOpacity = 0.0;
    if (cloudCover > 0.0 && ray.y > 0.014) {
      float coverage = smoothstep(0.0, 0.16, cloudCover);
      highp float2 highPlane = ray.xz / (ray.y + 0.27);
      highp float2 wind = float2(highPlane.x + 0.44 * highPlane.y, highPlane.y - 0.37 * highPlane.x);
      float wisps = texture(materialParams_cloudNoise, wind * float2(0.14, 0.48) + float2(0.37, 0.61) + cloudDrift * 0.42).g;
      float thin = smoothstep(mix(0.70, 0.46, cloudCover), mix(0.88, 0.70, cloudCover), wisps)
                 * smoothstep(0.014, 0.24, ray.y) * coverage * 0.46;
      float3 ice = mix(materialParams.zenith * 1.2, float3(0.79, 0.84, 0.91), daylight);
      ice += materialParams.sunset * glow * sunsetCone * (0.25 + 0.36 * lowSun);
      sky = mix(sky, ice * tint, thin);

      float threshold = mix(0.73, 0.32, cloudCover);
      float perspective = smoothstep(0.02, mix(0.20, 0.34, haze), ray.y);
      // Four depth slices form a cheap volumetric cloud shell.  Each slice is
      // projected at a different altitude and slightly advected, so cloud
      // edges have depth, self-shadowing and silver lining instead of reading
      // as a single decal.  Fixed loop bounds keep this friendly to mobile
      // GLSL compilers and allow the driver to unroll it.
      float volumeTransmittance = 1.0;
      float volumeLit = 0.0;
      float volumeMass = 0.0;
      float volumeEdge = 0.0;
      for (int layerIndex = 0; layerIndex < 4; layerIndex++) {
        float layer = float(layerIndex) - 1.5;
        float altitude = 0.085 + float(layerIndex) * 0.020;
        highp float2 layerUv = ray.xz * ((0.27 + layer * 0.016) /
          (ray.y + altitude)) + float2(0.19, 0.47) + cloudDrift * (1.0 + layer * 0.05);
        float base = texture(materialParams_cloudNoise, layerUv).r;
        float detail = texture(materialParams_cloudNoise,
          layerUv * 1.72 + cloudDrift * 0.08 + float2(0.13 * layer, -0.09 * layer)).g;
        float sculpted = base * 0.78 + detail * 0.22;
        float body = smoothstep(threshold - 0.025, threshold + 0.15, sculpted);
        float edge = smoothstep(threshold - 0.05, threshold + 0.05, sculpted) *
          (1.0 - smoothstep(threshold + 0.02, threshold + 0.20, sculpted));
        float towardSun = texture(materialParams_cloudNoise,
          layerUv + materialParams.sun.xz * (0.022 + 0.006 * float(layerIndex))).r;
        float localLight = clamp(0.40 + (sculpted - towardSun) * 3.8 +
          max(0.0, alignment) * 0.20, 0.0, 1.0);
        float sliceAlpha = 1.0 - exp(-body * (0.34 + 0.07 * cloudCover));
        volumeLit += volumeTransmittance * sliceAlpha * localLight;
        volumeMass += volumeTransmittance * sliceAlpha;
        volumeEdge += volumeTransmittance * edge * (1.0 - body * 0.35);
        volumeTransmittance *= 1.0 - sliceAlpha;
      }
      float opacity = (1.0 - volumeTransmittance) * perspective * coverage * 1.02;
      if (opacity > 0.002) {
        float lit = clamp(volumeLit / max(volumeMass, 0.001), 0.0, 1.0);
        float thickness = clamp(volumeMass / max(1.0 - volumeTransmittance, 0.001), 0.0, 1.0);
        float3 shade = mix(materialParams.zenith * 1.18, float3(0.30, 0.38, 0.48), daylight);
        float3 light = mix(materialParams.horizon * 1.13, float3(1.15, 1.14, 1.10), daylight);
        light += materialParams.sunset * glow * (0.34 + 0.66 * sunsetCone);
        float sunFacing = pow(max(alignment, 0.0), 8.0);
        float rim = (0.46 * volumeEdge + (1.0 - thickness) * aureole) *
          (0.24 + 0.44 * lit) * sunVis;
        float silver = sunFacing * (1.0 - thickness) * silverLining * (0.10 + 0.34 * solarExtinction);
        light += innerSolarColor * silver;
        float3 cloud = mix(shade, light, (0.18 + 0.82 * lit) * (1.0 - thickness * 0.67))
                     + light * rim;
        sky = mix(sky, cloud * tint, opacity);
      }
      cloudOpacity = clamp(thin + opacity * (1.0 - thin), 0.0, 1.0);
    }

    // A very thin, high-altitude cirrus veil breaks up the perfect procedural
    // gradient without competing with the main cloud layer or sun disc.
    if (cirrusStrength > 0.0 && cloudCover > 0.02 && ray.y > 0.055) {
      highp float2 cirrusUv = ray.xz / (ray.y + 0.62);
      float c1 = texture(materialParams_cloudNoise,
        cirrusUv * float2(0.085, 0.23) + float2(0.21, 0.73) + cloudDrift * 0.16).g;
      float c2 = texture(materialParams_cloudNoise,
        cirrusUv * float2(0.19, 0.47) + float2(0.63, 0.18) - cloudDrift * 0.09).r;
      float cirrusMask = smoothstep(0.54, 0.78, c1 * 0.72 + c2 * 0.28);
      float cirrusFade = smoothstep(0.055, 0.18, ray.y) * (1.0 - 0.62 * cloudCover);
      float cirrusLight = 0.35 + 0.65 * smoothstep(0.18, 0.94, alignment);
      float3 cirrusColor = mix(float3(0.42, 0.50, 0.64),
        float3(1.0, 0.88, 0.72), cirrusLight * (0.48 + 0.52 * lowSun));
      sky = mix(sky, cirrusColor * (0.62 + 0.38 * daylight),
        cirrusMask * cirrusFade * cirrusStrength * 0.18);
    }
    // Let the bright sun core shine softly through thin cloud layers.
    if (sunDiskGlow > 0.01 && cloudOpacity > 0.01) {
      sky += sunColor * (sunDiskGlow * 0.32 * (1.0 - cloudOpacity * 0.72)) * tint;
    }

    // Realistic pinpoint stars (dual-scale Gaussian points + subtle color temp) & moon.
    if (night > 0.01 && ray.y > 0.02) {
      highp float3 moonDir = normalize(float3(-materialParams.sun.x, max(0.28, -materialParams.sun.y + 0.38), -materialParams.sun.z));
      float moonAlign = dot(ray, moonDir);
      float moonDisk = smoothstep(0.99972, 0.99986, moonAlign);
      float moonHalo = pow(max(0.0, moonAlign), 56.0) * 0.22;
      float cloudOcclude = 1.0 - cloudOpacity;
      sky += (float3(0.86, 0.92, 1.0) * (moonDisk * 2.4 + moonHalo)) * night * cloudOcclude;

      float s1 = starLayer(ray, 95.0, 0.965);
      float s2 = starLayer(ray, 195.0, 0.972);
      float starVis = smoothstep(0.03, 0.36, ray.y) * night * cloudOcclude;
      float3 starColor = mix(float3(1.0, 0.88, 0.76), float3(0.78, 0.88, 1.0), skyHash(floor(ray.xz * 80.0)));
      sky += starColor * (s1 * 2.2 + s2 * 1.2) * starVis;
    }

    // Interior panoramic HDRI backdrop modes (exterior keeps backdropMode == 0 unaffected).
    if (materialParams.backdropMode >= 0.5) {
      float mode = materialParams.backdropMode;
      highp float az = atan(ray.z, ray.x);
      highp float2 azCircle = normalize(ray.xz + float2(1e-5, 0.0));
      float2 cCoord = azCircle * 0.28 + float2(0.41, 0.63);
      float n1 = texture(materialParams_cloudNoise, cCoord).r;
      float n2 = texture(materialParams_cloudNoise, azCircle * 0.85 + float2(0.17, 0.29)).g;
      float h = ray.y;

      if (mode < 1.5) {
        // 1: Garden (Bog') — sunlit distant tree-line bokeh + airy sunlit exterior mist (no muddy dark green band)
        float foliageTop = 0.012 + 0.085 * n1 + 0.040 * n2;
        float canopyMask = 1.0 - smoothstep(foliageTop - 0.032, foliageTop + 0.032, h);
        float3 foliageDay = float3(0.34, 0.42, 0.28) * mix(0.24, 1.05, daylight) + materialParams.sunset * lowSun * 0.20;
        float3 canopyTone = mix(float3(0.18, 0.24, 0.16) * mix(0.24, 1.0, daylight), foliageDay, 0.38 + 0.62 * n2);
        // Aerial perspective haze softens foliage so exterior daylight reads 1-2 stops brighter than indoor rooms.
        canopyTone = mix(canopyTone, materialParams.horizon * 1.12, 0.46 + 0.24 * daylight);
        float horizonMist = exp(-abs(h - 0.008) * 10.5) * (0.55 + 0.40 * daylight);
        float3 below = mix(canopyTone * 0.94, materialParams.horizon * 1.22, clamp(-h * 2.8, 0.0, 0.68));
        float3 gardenCol = mix(sky, canopyTone, canopyMask * smoothstep(-0.08, 0.01, h));
        if (h < -0.04) {
          gardenCol = mix(gardenCol, below, smoothstep(-0.04, -0.18, h));
        }
        sky = mix(gardenCol, materialParams.horizon * 1.18, horizonMist * 0.64);
      } else if (mode < 2.5) {
        // 2: City (Shahar) — clean 2-layer architectural skyline with aerial haze & evening glass glow
        highp float cellAz = mod(floor((az / 6.2831853 + 0.5) * 44.0), 44.0);
        highp float farAz = mod(floor((az / 6.2831853 + 0.5) * 68.0 + 0.5), 68.0);
        float hNear = -0.01 + 0.13 * skyHash(float2(cellAz, 1.0)) * step(0.18, skyHash(float2(cellAz, 2.0)));
        float hFar = 0.01 + 0.17 * skyHash(float2(farAz, 5.0)) * step(0.25, skyHash(float2(farAz, 7.0)));
        float farMask = 1.0 - smoothstep(hFar - 0.008, hFar + 0.008, h);
        float nearMask = 1.0 - smoothstep(hNear - 0.006, hNear + 0.006, h);
        float3 farColor = mix(materialParams.horizon * 0.92, float3(0.18, 0.22, 0.28), 0.35 + 0.45 * night);
        float3 nearColor = mix(float3(0.40, 0.44, 0.49), float3(0.08, 0.10, 0.14), night) * (0.45 + 0.55 * daylight);
        float nightLit = smoothstep(0.55, 0.92, skyHash(float2(cellAz * 3.0 + floor(h * 110.0), 11.0))) * (1.0 - daylight);
        nearColor += float3(1.0, 0.78, 0.48) * nightLit * 0.65;
        sky = mix(sky, farColor, farMask * 0.78);
        sky = mix(sky, nearColor, nearMask * 0.92);
        if (h < 0.0) {
          sky = mix(sky, materialParams.horizon * 0.85, clamp(-h * 2.5, 0.0, 0.45));
        }
      } else if (mode < 3.5) {
        // 3: Mountain (Tog') — layered alpine ridges receding into silver-blue mist
        float ridgeFar = 0.04 + 0.14 * n1 + 0.04 * abs(sin(az * 3.0));
        float ridgeMid = -0.01 + 0.09 * n2 + 0.03 * cos(az * 5.0 + 1.2);
        float mFar = 1.0 - smoothstep(ridgeFar - 0.012, ridgeFar + 0.012, h);
        float mMid = 1.0 - smoothstep(ridgeMid - 0.010, ridgeMid + 0.010, h);
        float3 alpineFar = mix(materialParams.horizon * 1.05, float3(0.46, 0.56, 0.68) * mix(0.25, 1.0, daylight), 0.48);
        float3 alpineMid = mix(materialParams.horizon * 0.90, float3(0.24, 0.32, 0.42) * mix(0.25, 1.0, daylight), 0.72);
        sky = mix(sky, alpineFar, mFar * 0.85);
        sky = mix(sky, alpineMid, mMid * 0.92);
      } else if (mode < 4.5) {
        // 4: High-rise (Baland qavat) — expansive sky above bright sunlit cloud/haze deck
        float hazeDeck = smoothstep(0.06, -0.14, h);
        float3 airyDeck = mix(materialParams.horizon * 1.15, float3(0.86, 0.90, 0.94) * mix(0.25, 1.0, daylight), 0.45 + 0.35 * n1);
        sky = mix(sky, airyDeck, hazeDeck);
      } else {
        // 5: Overcast (Bulutli) — soft luminous neutral studio daylight matching Reference #3
        float3 studioWhite = float3(0.92, 0.94, 0.97) * mix(0.18, 1.15, daylight);
        float3 studioHorizon = float3(0.84, 0.87, 0.90) * mix(0.18, 1.12, daylight);
        sky = mix(studioHorizon, studioWhite, smoothstep(-0.12, 0.45, h));
      }

      // Luminous camera-matched daylight headroom for interior windows (+1 to +1.5 stops brighter than room walls)
      sky *= mix(1.0, 2.05, daylight);
    }

    // Spatial dithering reduces gradient bands without scheduling extra frames.
    highp float noise = fract(52.9829189 * fract(dot(gl_FragCoord.xy, float2(0.06711056, 0.00583715))));
    material.baseColor = float4(max(float3(0.0), sky + (noise - 0.5) * mix(0.00034, 0.0018, daylight)), 1.0);
  }
"""
