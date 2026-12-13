package com.example.viewer_flutter

import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Scene
import com.google.android.filament.VertexBuffer
import com.google.android.filament.filamat.MaterialBuilder
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.tan

/**
 * Dedicated procedural sky and atmosphere module.
 *
 * Renders the dynamic sky dome (Rayleigh/Mie horizon scattering, volumetric-style
 * layered clouds, twilight/blue-hour glow, moon, and stars) without static HDRIs,
 * exposing fine-grained artistic controls (cloud cover, haze, sky warmth).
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

  private var entity: Int = 0
  private var vb: VertexBuffer? = null
  private var ib: IndexBuffer? = null
  private var material: Material? = null
  private var instance: MaterialInstance? = null

  fun load() {
    MaterialBuilder.init()
    val pkg = MaterialBuilder().name("LumenProceduralSky")
      .shading(MaterialBuilder.Shading.UNLIT)
      .vertexDomain(MaterialBuilder.VertexDomain.DEVICE)
      .culling(MaterialBuilder.CullingMode.NONE)
      .depthWrite(false)
      .targetApi(MaterialBuilder.TargetApi.OPENGL)
      .platform(MaterialBuilder.Platform.MOBILE)
      .optimization(MaterialBuilder.Optimization.NONE)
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
      .material(PROCEDURAL_SKY_SHADER)
      .build(engine)
    check(pkg.isValid) { "Could not compile LumenProceduralSky" }
    val payload = pkg.buffer
    val mat = Material.Builder().payload(payload, payload.remaining()).build(engine)
    material = mat
    val inst = mat.createInstance().apply {
      setParameter("skyParams", 0f, cloudCover, haze, skyWarmth)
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

  fun configure(
    cloudCover: Float = this.cloudCover,
    haze: Float = this.haze,
    skyWarmth: Float = this.skyWarmth,
  ) {
    this.cloudCover = cloudCover.coerceIn(0f, 1f)
    this.haze = haze.coerceIn(0f, 1f)
    this.skyWarmth = skyWarmth.coerceIn(0f, 1f)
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
  ): FloatArray {
    configure(cloudCover, haze, skyWarmth)
    val inst = instance
    val daylight = smoothstep(-5.0, 24.0, altitude)
    val twilight = smoothstep(-12.0, 2.0, altitude) * (1f - daylight)
    val night = 1f - smoothstep(-9.0, 2.0, altitude)
    val warmShift = (this.skyWarmth - 0.5f) * 2f // -1 cool .. +1 warm
    val seasonWarm = when (season) {
      "autumn" -> 0.14f
      "winter" -> -0.10f
      else -> 0f
    }
    val w = (warmShift * 0.25f + seasonWarm).coerceIn(-0.35f, 0.45f)
    val horizon = floatArrayOf(
      (0.034f + 0.47f * daylight + 0.29f * twilight + w * 0.18f).coerceIn(0.01f, 1.2f),
      (0.044f + 0.55f * daylight + 0.11f * twilight + w * 0.04f).coerceIn(0.01f, 1.2f),
      (0.091f + 0.63f * daylight + 0.055f * twilight - w * 0.16f).coerceIn(0.01f, 1.2f),
    )
    if (inst != null) {
      inst.setParameter("sun", -direction[0], -direction[1], -direction[2])
      inst.setParameter("horizon", horizon[0], horizon[1], horizon[2])
      inst.setParameter(
        "zenith",
        (0.005f + 0.055f * daylight + w * 0.02f).coerceIn(0.002f, 0.8f),
        (0.013f + 0.20f * daylight).coerceIn(0.005f, 0.9f),
        (0.038f + 0.40f * daylight - w * 0.06f).coerceIn(0.01f, 1.0f),
      )
      inst.setParameter(
        "sunset",
        (1.10f + w * 0.25f).coerceIn(0.7f, 1.4f),
        (0.29f + 0.29f * daylight + w * 0.05f).coerceIn(0.1f, 0.9f),
        (0.065f + 0.29f * daylight - w * 0.12f).coerceIn(0.02f, 0.8f),
      )
      val glow = twilight * (0.72f + 0.45f * this.skyWarmth) + daylight * 0.14f
      // skyParams: x=glow, y=cloudCover, z=haze, w=night
      inst.setParameter("skyParams", glow, this.cloudCover, this.haze, night)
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
  }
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
  float skyNoise(highp float2 p) {
    highp float2 i = floor(p);
    highp float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(skyHash(i), skyHash(i + float2(1.0, 0.0)), f.x),
               mix(skyHash(i + float2(0.0, 1.0)), skyHash(i + float2(1.0, 1.0)), f.x), f.y);
  }
  float skyFbm(highp float2 p) {
    float v = 0.55 * skyNoise(p);
    v += 0.30 * skyNoise(p * 2.13 + float2(17.3, 9.2));
    v += 0.15 * skyNoise(p * 4.41 + float2(5.1, 23.7));
    return v;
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

    float horizonPow = mix(0.62, 0.28, haze);
    float3 sky = mix(materialParams.horizon, materialParams.zenith, pow(elevation, horizonPow));
    float scattering = pow(max(0.0, alignment), 6.0) * exp(-elevation * mix(4.2, 2.2, haze));
    sky += materialParams.sunset * glow * scattering * smoothstep(-0.04, 0.02, ray.y);
    float disk = smoothstep(0.99987, 0.99996, alignment) * smoothstep(0.0, 0.025, ray.y);
    sky += 3.0 * disk * materialParams.sunset;

    // Horizon atmospheric haze band.
    float hazeBand = exp(-elevation * mix(14.0, 4.5, haze)) * haze * 0.38;
    sky = mix(sky, materialParams.horizon * 1.08, hazeBand);

    // Moon and crisp procedural starfield at evening/night.
    if (night > 0.01 && ray.y > 0.0) {
      highp float3 moonDir = normalize(float3(-materialParams.sun.x, max(0.28, -materialParams.sun.y + 0.38), -materialParams.sun.z));
      float moonAlign = dot(ray, moonDir);
      float moonDisk = smoothstep(0.99965, 0.99982, moonAlign);
      float moonHalo = pow(max(0.0, moonAlign), 48.0) * 0.25;
      sky += (float3(0.85, 0.91, 1.0) * (moonDisk * 2.2 + moonHalo)) * night;

      highp float2 starCell = floor((ray.xz / (ray.y + 0.35)) * 220.0);
      float starRand = skyHash(starCell);
      if (starRand > 0.9945) {
        float twinkle = (starRand - 0.9945) / 0.0055;
        sky += float3(0.78, 0.86, 1.0) * twinkle * 1.4 * smoothstep(0.06, 0.32, ray.y) * night;
      }
    }

    // Dynamic procedural clouds lit by sun/horizon/sunset colors.
    if (cloudCover > 0.02 && ray.y > 0.015) {
      highp float2 cloudUv = ray.xz / (ray.y + 0.16);
      float f = skyFbm(cloudUv * 1.45 + float2(3.2, -1.8));
      float threshold = mix(0.76, 0.34, cloudCover);
      float density = smoothstep(threshold, threshold + 0.24, f) * smoothstep(0.015, 0.16, ray.y);
      float sunLit = 0.35 + 0.65 * pow(max(0.0, alignment * 0.5 + 0.5), 2.0);
      float3 dayCloud = mix(materialParams.horizon * 1.15, float3(1.05, 1.05, 1.08), sunLit);
      float3 duskCloud = mix(materialParams.zenith * 1.6, materialParams.sunset * 0.95, sunLit);
      float3 nightCloud = materialParams.zenith * (0.65 + 0.6 * sunLit);
      float3 cloudColor = mix(dayCloud, duskCloud, clamp(glow * 1.4, 0.0, 1.0));
      cloudColor = mix(cloudColor, nightCloud, night * 0.85);
      sky = mix(sky, cloudColor, density * 0.88);
    }
    material.baseColor = float4(sky, 1.0);
  }
"""
