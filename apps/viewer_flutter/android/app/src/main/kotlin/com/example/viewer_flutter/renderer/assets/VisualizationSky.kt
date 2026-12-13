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
  var skyTintId: String = "natural"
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
      .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "skyTint")
      .material(PROCEDURAL_SKY_SHADER)
      .build(engine)
    check(pkg.isValid) { "Could not compile LumenProceduralSky" }
    val payload = pkg.buffer
    val mat = Material.Builder().payload(payload, payload.remaining()).build(engine)
    material = mat
    val inst = mat.createInstance().apply {
      setParameter("skyParams", 0f, cloudCover, haze, skyWarmth)
      setParameter("skyTint", 1f, 1f, 1f, 0f)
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
    val night = 1f - smoothstep(-9.0, 2.0, altitude)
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
      (0.034f + 0.47f * daylight + 0.29f * twilight + w * 0.18f).coerceIn(0.01f, 1.2f),
      (0.044f + 0.55f * daylight + 0.11f * twilight + w * 0.04f).coerceIn(0.01f, 1.2f),
      (0.091f + 0.63f * daylight + 0.055f * twilight - w * 0.16f).coerceIn(0.01f, 1.2f),
    )
    val horizon = FloatArray(3) { i ->
      rawHorizon[i] * (1f - tintVals[3] + tintVals[3] * tintVals[i])
    }
    if (inst != null) {
      inst.setParameter("sun", -direction[0], -direction[1], -direction[2])
      inst.setParameter("horizon", rawHorizon[0], rawHorizon[1], rawHorizon[2])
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
      inst.setParameter("skyParams", glow, this.cloudCover, this.haze, night)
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

    // Multi-stop Rayleigh sky gradient + Mie horizon glow.
    float horizonPow = mix(0.58, 0.26, haze);
    float3 midSky = mix(materialParams.horizon, materialParams.zenith, 0.42);
    float t1 = smoothstep(0.0, 0.26, elevation);
    float t2 = pow(elevation, horizonPow);
    float3 sky = mix(materialParams.horizon, midSky, t1);
    sky = mix(sky, materialParams.zenith, t2);

    float scattering = pow(max(0.0, alignment), 5.0) * exp(-elevation * mix(4.0, 2.0, haze));
    sky += materialParams.sunset * glow * scattering * smoothstep(-0.04, 0.02, ray.y);

    // Realistic solar aureole + crisp sun disc.
    float above = smoothstep(0.0, 0.025, ray.y);
    float aureole = (pow(max(0.0, alignment), 96.0) * 0.45 + pow(max(0.0, alignment), 14.0) * 0.12) * above;
    float disk = smoothstep(0.99991, 0.99997, alignment) * above;
    sky += (3.2 * disk + aureole) * materialParams.sunset;

    // Atmospheric horizon haze band blending smoothly into scene fog.
    float hazeBand = exp(-elevation * mix(13.0, 4.2, haze)) * haze * 0.42;
    sky = mix(sky, materialParams.horizon * 1.06, hazeBand);

    // Apply archviz artistic sky tint (rose, peach, lavender, cyan) before clouds/stars.
    float tintStrength = materialParams.skyTint.a;
    if (tintStrength > 0.005) {
      sky = mix(sky, sky * materialParams.skyTint.rgb, tintStrength);
    }

    // Dynamic procedural clouds with sunlit rim & horizon perspective fade.
    float cloudDensity = 0.0;
    if (cloudCover > 0.02 && ray.y > 0.01) {
      highp float2 cloudUv = ray.xz / (ray.y + 0.14);
      float f = skyFbm(cloudUv * 1.45 + float2(3.2, -1.8));
      float threshold = mix(0.76, 0.34, cloudCover);
      cloudDensity = smoothstep(threshold, threshold + 0.24, f) * smoothstep(0.01, 0.20, ray.y);
      float sunLit = 0.30 + 0.70 * pow(max(0.0, alignment * 0.5 + 0.5), 2.0);
      float silverLining = pow(max(0.0, alignment), 10.0) * (1.0 - cloudDensity * 0.5) * 0.45;
      float3 dayCloud = mix(materialParams.horizon * 1.10, float3(1.06, 1.06, 1.10), sunLit);
      float3 duskCloud = mix(materialParams.zenith * 1.5, materialParams.sunset * 0.95, sunLit);
      float3 nightCloud = materialParams.zenith * (0.65 + 0.6 * sunLit);
      float3 cloudColor = mix(dayCloud, duskCloud, clamp(glow * 1.4, 0.0, 1.0));
      cloudColor = mix(cloudColor, nightCloud, night * 0.85);
      cloudColor += materialParams.sunset * silverLining * (1.0 - night * 0.8);
      if (tintStrength > 0.005) {
        cloudColor = mix(cloudColor, cloudColor * materialParams.skyTint.rgb, tintStrength * 0.65);
      }
      sky = mix(sky, cloudColor, cloudDensity * 0.88);
    }

    // Realistic pinpoint stars (dual-scale Gaussian points + subtle color temp) & moon.
    if (night > 0.01 && ray.y > 0.02) {
      highp float3 moonDir = normalize(float3(-materialParams.sun.x, max(0.28, -materialParams.sun.y + 0.38), -materialParams.sun.z));
      float moonAlign = dot(ray, moonDir);
      float moonDisk = smoothstep(0.99972, 0.99986, moonAlign);
      float moonHalo = pow(max(0.0, moonAlign), 56.0) * 0.22;
      float cloudOcclude = 1.0 - cloudDensity * 0.88;
      sky += (float3(0.86, 0.92, 1.0) * (moonDisk * 2.4 + moonHalo)) * night * cloudOcclude;

      float s1 = starLayer(ray, 95.0, 0.965);
      float s2 = starLayer(ray, 195.0, 0.972);
      float starVis = smoothstep(0.03, 0.36, ray.y) * night * (1.0 - cloudDensity * 0.92);
      float3 starColor = mix(float3(1.0, 0.88, 0.76), float3(0.78, 0.88, 1.0), skyHash(floor(ray.xz * 80.0)));
      sky += starColor * (s1 * 2.2 + s2 * 1.2) * starVis;
    }
    material.baseColor = float4(sky, 1.0);
  }
"""
