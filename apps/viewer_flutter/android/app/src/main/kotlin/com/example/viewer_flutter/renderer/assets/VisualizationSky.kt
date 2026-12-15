package com.example.viewer_flutter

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
import kotlin.math.floor
import kotlin.math.sin
import kotlin.math.tan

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
  var cloudCover: Float = 0.45f
    private set
  var haze: Float = 0.40f
    private set
  var skyWarmth: Float = 0.50f
    private set
  var skyTintId: String = "natural"
    private set

  private var entity: Int = 0
  private var vb: VertexBuffer? = null
  private var ib: IndexBuffer? = null
  private var material: Material? = null
  private var instance: MaterialInstance? = null
  private var cloudTexture: Texture? = null

  fun load() {
    MaterialBuilder.init()
    val pkg = MaterialBuilder().name("LumenProceduralSky")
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
      .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "skyTint")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT2, "lightPhase")
      .samplerParameter(
        MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT,
        MaterialBuilder.ParameterPrecision.DEFAULT, "cloudNoise",
      )
      .material(PROCEDURAL_SKY_SHADER)
      .build(engine)
    check(pkg.isValid) { "Could not compile LumenProceduralSky" }
    val payload = pkg.buffer
    val mat = Material.Builder().payload(payload, payload.remaining()).build(engine)
    material = mat
    val clouds = buildCloudNoise(engine).also { cloudTexture = it }
    val inst = mat.createInstance().apply {
      setParameter("skyParams", 0f, cloudCover, haze, 0f)
      setParameter("skyTint", 1f, 1f, 1f, 0f)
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

  fun updateCamera(yaw: Double, pitch: Double, aspect: Double) {
    val inst = instance ?: return
    val x = cos(yaw).toFloat()
    val z = sin(yaw).toFloat()
    val c = cos(pitch).toFloat()
    val s = sin(pitch).toFloat()
    val vertical = tan(Math.toRadians(22.5)).toFloat()
    val horizontal = vertical * aspect.toFloat()
    inst.setParameter("forward", -c * x, -s, -c * z)
    inst.setParameter("right", z * horizontal, 0f, -x * horizontal)
    inst.setParameter("up", -s * x * vertical, c * vertical, -s * z * vertical)
  }

  /**
   * Updates atmospheric colors and uniforms from sun direction, altitude, and season.
   * Returns the computed horizon RGB so scene fog stays seamlessly matched.
   */
  fun updateLighting(
    direction: FloatArray,
    altitude: Double,
    season: String,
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
    val seasonWarm = when (season) {
      "autumn" -> 0.14f
      "winter" -> -0.10f
      else -> 0f
    }
    val w = (warmShift * 0.25f + seasonWarm).coerceIn(-0.35f, 0.45f)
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
    highp float sunGap = max(0.0, 1.0 - alignment);
    float skyGradient = 1.0 - exp2(-elevation * mix(7.5, 3.8, haze));
    float phase = 0.84 + 0.16 * alignment * alignment;
    // Preserve the exact horizon color used by the ground fog.
    float3 sky = mix(materialParams.horizon, materialParams.zenith * phase, skyGradient);
    float above = smoothstep(0.0, 0.035, ray.y);
    float sunsetCone = 1.0 / (1.0 + 12.0 * sunGap * sunGap);
    sky += materialParams.sunset * glow * sunsetCone * exp2(-6.0 * elevation) * above;
    float duskBand = smoothstep(0.012, 0.075, elevation) * (1.0 - smoothstep(0.09, 0.29, elevation));
    sky += float3(0.20, 0.085, 0.135) * glow * duskBand * smoothstep(0.1, 0.85, -alignment);

    // Mie forward-scattering halo + realistic glowing solar disc and corona.
    float aureole = 1.0 / (1.0 + sunGap * mix(160.0, 55.0, haze));
    float sunVis = smoothstep(-0.024, 0.025, materialParams.sun.y);
    float3 sunColor = mix(float3(1.0, 0.96, 0.86), materialParams.sunset, lowSun);
    sky += sunColor * (0.28 + 0.36 * haze) * aureole * aureole * sunVis * above;
    float sunDiskGlow = 0.0;
    if (sunVis > 0.0 && alignment > 0.92) {
      highp float radius = length(cross(ray, materialParams.sun));
      highp float aa = max(fwidth(radius), 0.00025);
      float disk = 1.0 - smoothstep(0.0135 - aa, 0.0155 + aa, radius);
      float limb = mix(0.75, 1.0, 1.0 - clamp(radius / 0.0155, 0.0, 1.0));
      float corona = exp(-radius * 26.0) * 1.45 + exp(-radius * 9.0) * 0.28;
      sunDiskGlow = (14.0 * disk * limb + corona) * smoothstep(-0.004, 0.012, ray.y) * sunVis;
      sky += sunColor * sunDiskGlow;
    }
    float3 tint = mix(float3(1.0), materialParams.skyTint.rgb, materialParams.skyTint.a);
    sky *= tint;

    // Two cloud planes at different heights. A displaced low-layer sample provides
    // a directional density gradient for sunlit edges and soft interiors.
    float cloudOpacity = 0.0;
    if (cloudCover > 0.0 && ray.y > 0.014) {
      float coverage = smoothstep(0.0, 0.16, cloudCover);
      highp float2 highPlane = ray.xz / (ray.y + 0.27);
      highp float2 wind = float2(highPlane.x + 0.44 * highPlane.y, highPlane.y - 0.37 * highPlane.x);
      float wisps = texture(materialParams_cloudNoise, wind * float2(0.14, 0.48) + float2(0.37, 0.61)).g;
      float thin = smoothstep(mix(0.70, 0.46, cloudCover), mix(0.88, 0.70, cloudCover), wisps)
                 * smoothstep(0.014, 0.24, ray.y) * coverage * 0.46;
      float3 ice = mix(materialParams.zenith * 1.2, float3(0.79, 0.84, 0.91), daylight);
      ice += materialParams.sunset * glow * sunsetCone * (0.25 + 0.36 * lowSun);
      sky = mix(sky, ice * tint, thin);

      highp float2 lowPlane = ray.xz * (0.27 / (ray.y + 0.085)) + float2(0.19, 0.47);
      float base = texture(materialParams_cloudNoise, lowPlane).r;
      float threshold = mix(0.73, 0.32, cloudCover);
      float body = smoothstep(threshold, threshold + 0.17, base);
      float perspective = smoothstep(0.015, mix(0.14, 0.25, haze), ray.y);
      float opacity = body * perspective * coverage * 0.97;
      if (opacity > 0.002) {
        float towardSun = texture(materialParams_cloudNoise,
          lowPlane + materialParams.sun.xz * 0.032).r;
        float lit = clamp(0.43 + (base - towardSun) * 4.0, 0.0, 1.0);
        float thickness = smoothstep(threshold + 0.02, threshold + 0.26, base);
        float3 shade = mix(materialParams.zenith * 1.18, float3(0.30, 0.38, 0.48), daylight);
        float3 light = mix(materialParams.horizon * 1.13, float3(1.15, 1.14, 1.10), daylight);
        light += materialParams.sunset * glow * (0.34 + 0.66 * sunsetCone);
        float rim = (1.0 - thickness) * aureole * (0.30 + 0.44 * lit) * sunVis;
        float3 cloud = mix(shade, light, (0.18 + 0.82 * lit) * (1.0 - thickness * 0.67))
                     + light * rim;
        sky = mix(sky, cloud * tint, opacity);
      }
      cloudOpacity = thin + opacity * (1.0 - thin);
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
    // Spatial dithering reduces gradient bands without scheduling extra frames.
    highp float noise = fract(52.9829189 * fract(dot(gl_FragCoord.xy, float2(0.06711056, 0.00583715))));
    material.baseColor = float4(max(float3(0.0), sky + (noise - 0.5) * mix(0.00034, 0.0018, daylight)), 1.0);
  }
"""
