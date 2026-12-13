package com.example.viewer_flutter

import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.LightManager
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

/** Site context for exterior GLB previews. Coordinates follow the imported GLB's Y-up world. */
internal class VisualizationEnvironment(
  private val engine: Engine,
  private val scene: Scene,
  bounds: Box,
) {
  private val center = bounds.center
  private val half = bounds.halfExtent
  private val siteSize = maxOf(half[0], half[2], 1f)
  val groundY = center[1] - half[1] - 0.003f
  private val extent = maxOf(siteSize * 140f, 3000f)
  private val roadEdge = half[2] + 3.6f
  private val renderables = mutableListOf<Int>()
  private val vertices = mutableListOf<VertexBuffer>()
  private val indices = mutableListOf<IndexBuffer>()
  private val materials = mutableListOf<Material>()
  private val instances = mutableListOf<MaterialInstance>()
  private val vegetation = mutableListOf<Int>()
  private val cars = mutableListOf<Int>()
  private val lampMeshes = mutableListOf<Int>()
  private val lampLights = mutableListOf<Int>()
  private var lampsMaterial: MaterialInstance? = null
  private var streetVisible = true
  private var lampsInScene = false
  private var lightStrength = 0f
  private lateinit var sky: MaterialInstance
  private lateinit var ground: MaterialInstance

  fun load() {
    MaterialBuilder.init()
    engine.setAutomaticInstancingEnabled(true)
    sky = material("LumenProceduralSky", MaterialBuilder.Shading.UNLIT) {
      vertexDomain(MaterialBuilder.VertexDomain.DEVICE)
      culling(MaterialBuilder.CullingMode.NONE)
      depthWrite(false)
      require(MaterialBuilder.VertexAttribute.UV0)
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "forward")
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "right")
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "up")
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "sun")
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "horizon")
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "zenith")
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "sunset")
      uniformParameter(MaterialBuilder.UniformType.FLOAT, "glow")
      material(SKY_SHADER)
    }
    quad(floatArrayOf(
      -1f, -1f, 1f, -1f, -1f,
       1f, -1f, 1f,  1f, -1f,
       1f,  1f, 1f,  1f,  1f,
      -1f,  1f, 1f, -1f,  1f,
    ), Box(0f, 0f, 0f, 1f, 1f, 1f), sky, groundPlane = false)

    ground = material("LumenSiteGround", MaterialBuilder.Shading.LIT) {
      require(MaterialBuilder.VertexAttribute.UV0)
      uniformParameter(MaterialBuilder.UniformType.FLOAT2, "footprint")
      uniformParameter(MaterialBuilder.UniformType.FLOAT, "roadEdge")
      uniformParameter(MaterialBuilder.UniformType.FLOAT, "surface")
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "grassTint")
      material(GROUND_SHADER)
    }.apply {
      setParameter("footprint", half[0], half[2])
      setParameter("roadEdge", roadEdge)
    }
    quad(floatArrayOf(
      center[0] - extent, groundY, center[2] - extent, -extent, -extent,
      center[0] + extent, groundY, center[2] - extent,  extent, -extent,
      center[0] + extent, groundY, center[2] + extent,  extent,  extent,
      center[0] - extent, groundY, center[2] + extent, -extent,  extent,
    ), Box(center[0], groundY, center[2], extent, 0.05f, extent), ground, groundPlane = true)
    addEntourage()
    setSurface("site")
  }

  fun setSurface(surface: String) {
    ground.setParameter("surface", when (surface) {
      "grass" -> 1f
      "sand" -> 2f
      else -> 0f
    })
    val manager = engine.renderableManager
    for (entity in vegetation) {
      manager.setLayerMask(manager.getInstance(entity), 0xff, if (surface == "sand") 0 else 1)
    }
    streetVisible = surface == "site"
    for (entity in cars + lampMeshes) {
      manager.setLayerMask(manager.getInstance(entity), 0xff, if (streetVisible) 1 else 0)
    }
    updateStreetLights(lightStrength)
  }

  fun updateStreetLights(strength: Float) {
    lightStrength = strength
    lampsMaterial?.setParameter("emission", strength * 3.4f)
    val visible = streetVisible && strength > .01f
    for (light in lampLights) {
      if (visible != lampsInScene) {
        if (visible) scene.addEntity(light) else scene.removeEntity(light)
      }
      if (visible) engine.lightManager.setIntensity(engine.lightManager.getInstance(light), strength * 1550f)
    }
    lampsInScene = visible
  }

  /** The shader reconstructs a world-space ray for each sky pixel. */
  fun updateCamera(yaw: Double, pitch: Double, aspect: Double) {
    val x = cos(yaw).toFloat()
    val z = sin(yaw).toFloat()
    val c = cos(pitch).toFloat()
    val s = sin(pitch).toFloat()
    val vertical = tan(Math.toRadians(22.5)).toFloat()
    val horizontal = vertical * aspect.toFloat()
    sky.setParameter("forward", -c * x, -s, -c * z)
    sky.setParameter("right", z * horizontal, 0f, -x * horizontal)
    sky.setParameter("up", -s * x * vertical, c * vertical, -s * z * vertical)
  }

  fun updateLighting(direction: FloatArray, altitude: Double, season: String): FloatArray {
    val daylight = smoothstep(-5.0, 24.0, altitude)
    val twilight = smoothstep(-12.0, 2.0, altitude) * (1f - daylight)
    val horizon = floatArrayOf(
      0.034f + 0.47f * daylight + 0.29f * twilight,
      0.044f + 0.55f * daylight + 0.11f * twilight,
      0.091f + 0.63f * daylight + 0.055f * twilight,
    )
    sky.setParameter("sun", -direction[0], -direction[1], -direction[2])
    sky.setParameter("horizon", horizon[0], horizon[1], horizon[2])
    sky.setParameter("zenith", 0.005f + 0.055f * daylight, 0.013f + 0.20f * daylight, 0.038f + 0.40f * daylight)
    sky.setParameter("sunset", 1.10f, 0.29f + 0.29f * daylight, 0.065f + 0.29f * daylight)
    sky.setParameter("glow", twilight * 0.86f + daylight * 0.14f)
    when (season) {
      "spring" -> ground.setParameter("grassTint", 0.96f, 1.06f, 0.98f)
      "autumn" -> ground.setParameter("grassTint", 1.23f, 0.90f, 0.82f)
      "winter" -> ground.setParameter("grassTint", 1.08f, 0.93f, 0.91f)
      else -> ground.setParameter("grassTint", 1f, 1f, 1f)
    }
    return horizon
  }

  fun destroy() {
    for (light in lampLights) {
      if (lampsInScene) scene.removeEntity(light)
      engine.destroyEntity(light)
      EntityManager.get().destroy(light)
    }
    for (entity in renderables) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    vertices.forEach(engine::destroyVertexBuffer)
    indices.forEach(engine::destroyIndexBuffer)
    instances.forEach(engine::destroyMaterialInstance)
    materials.forEach(engine::destroyMaterial)
  }

  private fun material(
    name: String,
    shading: MaterialBuilder.Shading,
    configure: MaterialBuilder.() -> Unit,
  ): MaterialInstance {
    val pkg = MaterialBuilder().name(name)
      .shading(shading)
      .targetApi(MaterialBuilder.TargetApi.OPENGL)
      .platform(MaterialBuilder.Platform.MOBILE)
      .optimization(MaterialBuilder.Optimization.NONE)
      .flipUV(false)
      .apply(configure)
      .build(engine)
    check(pkg.isValid) { "Could not compile $name" }
    val payload = pkg.buffer
    val material = Material.Builder().payload(payload, payload.remaining()).build(engine)
    materials.add(material)
    return material.createInstance().also(instances::add)
  }

  private fun quad(data: FloatArray, box: Box, material: MaterialInstance, groundPlane: Boolean) {
    val stride = if (groundPlane) 36 else 20
    val bytes = ByteBuffer.allocateDirect(4 * stride).order(ByteOrder.nativeOrder())
    for (offset in data.indices step 5) {
      for (i in offset until offset + 5) bytes.putFloat(data[i])
      if (groundPlane) {
        // Quaternion rotating the tangent frame's +Z normal onto +Y.
        bytes.putFloat(-0.70710677f).putFloat(0f).putFloat(0f).putFloat(0.70710677f)
      }
    }
    bytes.flip()
    val builder = VertexBuffer.Builder().bufferCount(1).vertexCount(4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, stride)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, stride)
    if (groundPlane) {
      builder.attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 20, stride)
    }
    val vb = builder.build(engine).also { it.setBufferAt(engine, 0, bytes); vertices.add(it) }
    val faces = if (groundPlane) shortArrayOf(0, 2, 1, 0, 3, 2) else shortArrayOf(0, 1, 2, 0, 2, 3)
    val ib = indexBuffer(faces)
    addRenderable(vb, ib, material, box, isSky = !groundPlane)
  }

  private fun indexBuffer(faces: ShortArray): IndexBuffer {
    val bytes = ByteBuffer.allocateDirect(faces.size * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    bytes.put(faces).flip()
    return IndexBuffer.Builder().indexCount(faces.size).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, bytes); indices.add(it) }
  }

  private fun addRenderable(
    vb: VertexBuffer,
    ib: IndexBuffer,
    material: MaterialInstance,
    bounds: Box,
    isSky: Boolean = false,
    castsShadows: Boolean = false,
    receivesShadows: Boolean = true,
  ): Int {
    val entity = EntityManager.get().create()
    renderables.add(entity)
    RenderableManager.Builder(1)
      .boundingBox(bounds)
      .culling(!isSky)
      .fog(!isSky)
      .priority(if (isSky) 7 else 4)
      .layerMask(0xff, if (isSky) PROCEDURAL_SKY_LAYER else 1)
      .castShadows(castsShadows)
      .receiveShadows(!isSky && receivesShadows)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib)
      .material(0, material)
      .build(engine, entity)
    scene.addEntity(entity)
    return entity
  }

  private fun addEntourage() {
    val batches = visualizationEntourage(half[0], half[2], roadEdge)
    for (batch in batches) {
      val grass = batch.name == "Grass"
      val lamps = batch.name == "StreetLamp"
      val material = material("Lumen${batch.name}", MaterialBuilder.Shading.LIT) {
        if (grass) doubleSided(true)
        require(MaterialBuilder.VertexAttribute.COLOR)
        uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
        uniformParameter(MaterialBuilder.UniformType.FLOAT, "emission")
        material("""
          void material(inout MaterialInputs material) {
            prepareMaterial(material);
            float4 color = getColor();
            material.baseColor = float4(color.rgb, 1.0);
            material.roughness = materialParams.roughness;
            material.reflectance = 0.35;
            material.emissive = float4(float3(1.0, 0.57, 0.22) * color.a * materialParams.emission, 0.0);
          }
        """.trimIndent())
      }
      material.setParameter("roughness", batch.roughness)
      material.setParameter("emission", 0f)
      if (lamps) {
        lampsMaterial = material
        for (placement in batch.placements.sortedBy { kotlin.math.abs(it.x) }.take(6)) {
          val lamp = EntityManager.get().create()
          LightManager.Builder(LightManager.Type.POINT)
            .color(1f, .64f, .31f)
            .intensity(1550f)
            .position(center[0] + placement.x, groundY + 4.52f, center[2] + placement.z + .66f)
            .falloff(10.5f)
            .castShadows(false)
            .build(engine, lamp)
          lampLights.add(lamp)
        }
      }
      val stride = 44
      val data = batch.mesh.vertices
      val buffer = ByteBuffer.allocateDirect(data.size * 4).order(ByteOrder.nativeOrder())
      for (value in data) buffer.putFloat(value)
      buffer.flip()
      val vb = VertexBuffer.Builder().bufferCount(1).vertexCount(data.size / 11)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, stride)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, stride)
        .attribute(VertexBuffer.VertexAttribute.COLOR, 0, VertexBuffer.AttributeType.FLOAT4, 28, stride)
        .build(engine).also { it.setBufferAt(engine, 0, buffer); vertices.add(it) }
      val ib = indexBuffer(batch.mesh.indices.toShortArray())
      val box = batch.mesh.bounds()
      val entities = when {
        lamps -> lampMeshes
        batch.name == "Car" -> cars
        else -> vegetation
      }
      val transforms = engine.transformManager
      // Filament instances renderables with the same geometry and material after culling.
      for (placement in batch.placements) {
        val entity = addRenderable(vb, ib, material, box, castsShadows = !grass, receivesShadows = !grass)
        entities.add(entity)
        val scale = placement.scale
        transforms.create(entity)
        transforms.setTransform(transforms.getInstance(entity), floatArrayOf(
          scale, 0f, 0f, 0f,
          0f, scale, 0f, 0f,
          0f, 0f, scale, 0f,
          center[0] + placement.x, groundY, center[2] + placement.z, 1f,
        ))
      }
    }
    android.util.Log.i("LumenSample", "Installed ${batches.sumOf { it.placements.size }} site detail instances")
  }
}

private fun smoothstep(a: Double, b: Double, value: Double): Float {
  val t = ((value - a) / (b - a)).coerceIn(0.0, 1.0)
  return (t * t * (3.0 - 2.0 * t)).toFloat()
}

private const val SKY_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    highp float2 uv = getUV0();
    highp float3 ray = normalize(materialParams.forward + uv.x * materialParams.right + uv.y * materialParams.up);
    highp float alignment = dot(ray, materialParams.sun);
    float elevation = max(0.0, ray.y);
    float3 sky = mix(materialParams.horizon, materialParams.zenith, pow(elevation, 0.46));
    float scattering = pow(max(0.0, alignment), 6.0) * exp(-elevation * 3.5);
    sky += materialParams.sunset * materialParams.glow * scattering * smoothstep(-0.04, 0.02, ray.y);
    float disk = smoothstep(0.99987, 0.99996, alignment) * smoothstep(0.0, 0.025, ray.y);
    sky += 3.0 * disk * materialParams.sunset;
    material.baseColor = float4(sky, 1.0);
  }
"""

private const val GROUND_SHADER = """
  highp float grain(highp float2 p) {
    highp float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
  }
  highp float noiseAt(highp float2 p) {
    highp float2 i = floor(p);
    highp float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(grain(i), grain(i + float2(1, 0)), f.x),
               mix(grain(i + float2(0, 1)), grain(i + float2(1, 1)), f.x), f.y);
  }
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    highp float2 p = getUV0();
    highp float pixel = max(length(dFdx(p)), length(dFdy(p)));
    float broad = noiseAt(p * 0.16);
    float micro = mix(noiseAt(p * 15.0), 0.5, smoothstep(0.015, 0.10, pixel));
    float3 grass = mix(float3(0.035, 0.048, 0.019), float3(0.063, 0.075, 0.035), broad);
    float dry = smoothstep(0.43, 0.78, noiseAt(p * 0.43));
    grass = mix(grass, float3(0.071, 0.059, 0.039), dry * 0.56);
    float3 color = grass * materialParams.grassTint * (0.84 + 0.31 * micro);
    float roughness = 0.92;
    highp float road = p.y - materialParams.roadEdge;
    if (materialParams.surface > 1.5) {
      color = mix(float3(0.31, 0.215, 0.12), float3(0.52, 0.39, 0.24), broad) * (0.84 + 0.3 * micro);
    } else if (materialParams.surface < 0.5) {
      highp float aa = max(0.015, pixel);
      float asphalt = smoothstep(0.0, aa, road) * (1.0 - smoothstep(6.2, 6.2 + aa, road));
      float walkway = smoothstep(-1.85 - aa, -1.85, road) * (1.0 - smoothstep(0.0, aa, road));
      highp float2 local = abs(p) - materialParams.footprint;
      float buildingApron = 1.0 - smoothstep(0.88, 0.88 + aa, max(local.x, local.y));
      float entry = (1.0 - smoothstep(1.0, 1.0 + aa, abs(p.x)))
        * smoothstep(-aa, 0.0, p.y) * (1.0 - smoothstep(0.0, aa, road));
      highp float seamDistance = min(abs(fract(p.x * 1.25 + 0.5) - 0.5),
                                    abs(fract(p.y * 1.25 + 0.5) - 0.5));
      float seam = (1.0 - smoothstep(0.009, 0.033 + aa, seamDistance)) * (1.0 - smoothstep(0.03, 0.20, pixel));
      float3 paving = float3(0.29, 0.275, 0.244) * (0.9 + 0.15 * micro - 0.31 * seam);
      float3 tar = float3(0.056, 0.060, 0.064) * (0.72 + 0.58 * micro + 0.23 * broad);
      float lane = (1.0 - smoothstep(0.045, 0.045 + aa, abs(road - 3.10)))
        * (1.0 - smoothstep(0.28, 0.28 + aa, abs(fract(p.x / 6.0) - 0.5)));
      tar = mix(tar, float3(0.47, 0.43, 0.32), lane * (1.0 - smoothstep(0.11, 0.55, pixel)));
      color = mix(color, paving, max(walkway, max(buildingApron, entry)));
      color = mix(color, tar, asphalt);
      roughness = mix(roughness, 0.82, asphalt);
    }
    material.baseColor = float4(color, 1.0);
    material.roughness = roughness;
    material.reflectance = 0.32;
  }
"""
