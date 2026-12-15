package com.example.viewer_flutter

import android.util.Log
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
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * Lightweight, tablet-optimized interior volumetric atmosphere:
 * 1. Soft sunlit Window God Rays (volumetric shafts streaming diagonally across the room
 *    with animated window-mullion striations and grazing-angle fade — 1 draw call).
 * 2. Animated Floating Dust Motes drifting and sparkling inside the sunlit volume
 *    (180 soft bokeh particles in 1 draw call, GPU-animated via time uniform).
 */
internal class VisualizationInteriorAtmosphere(
  private val engine: Engine,
  private val scene: Scene,
  private val center: FloatArray,
  private val half: FloatArray,
) {
  private val entities = mutableListOf<Int>()
  private val vertexBuffers = mutableListOf<VertexBuffer>()
  private val indexBuffers = mutableListOf<IndexBuffer>()
  private val materials = mutableListOf<Material>()
  private val instances = mutableListOf<MaterialInstance>()

  private var rayEntity: Int = 0
  private var rayInst: MaterialInstance? = null
  private var dustEntity: Int = 0
  private var dustInst: MaterialInstance? = null

  var isActive: Boolean = false
    private set

  fun load() {
    MaterialBuilder.init()

    val rayMat = compileAdditive("LumenInteriorGodRays", INTERIOR_GODRAY_SHADER) {
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "rayColor")
    }
    val dustMat = compileAdditive("LumenInteriorDustMotes", INTERIOR_DUST_SHADER) {
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "dustColor")
    }

    rayInst = rayMat.createInstance().apply {
      setParameter("rayColor", 1.0f, 0.94f, 0.80f, 0.42f)
    }.also(instances::add)

    dustInst = dustMat.createInstance().apply {
      setParameter("dustColor", 1.0f, 0.95f, 0.84f, 0.55f)
    }.also(instances::add)

    buildSunbeamShafts()
    buildDustMotes()
    isActive = true
    Log.i("LumenSample", "Interior volumetric god rays and floating dust motes ready (2 draw calls)")
  }

  fun updateLighting(preset: String, sunDirection: FloatArray, altitudeDegrees: Double) {
    val daylight = ((altitudeDegrees - 4.0) / 30.0).coerceIn(0.0, 1.0).toFloat()
    val (r, g, b, rayStrength, dustStrength) = when (preset) {
      "golden" -> floatArrayOf(1.0f, 0.74f, 0.38f, 0.62f, 0.78f)
      "studio" -> floatArrayOf(0.96f, 0.97f, 1.0f, 0.24f, 0.30f)
      "evening" -> floatArrayOf(0.55f, 0.65f, 0.95f, 0.08f, 0.10f)
      "night" -> floatArrayOf(0.35f, 0.48f, 0.85f, 0.0f, 0.0f)
      else -> floatArrayOf(1.0f, 0.95f, 0.84f, 0.38f * (0.4f + 0.6f * daylight), 0.52f * (0.4f + 0.6f * daylight))
    }

    isActive = rayStrength > 0.01f
    rayInst?.setParameter("rayColor", r, g, b, rayStrength)
    dustInst?.setParameter("dustColor", r, g, b, dustStrength)

    val rm = engine.renderableManager
    val mask = if (isActive) 1 else 0
    if (rayEntity != 0) rm.setLayerMask(rm.getInstance(rayEntity), 0xff, mask)
    if (dustEntity != 0) rm.setLayerMask(rm.getInstance(dustEntity), 0xff, mask)

    // Gently tilt the volumetric shafts to follow the user's sun azimuth/altitude.
    if (rayEntity != 0 && isActive) {
      val sx = (-sunDirection[0]).coerceIn(-0.85f, 0.85f)
      val sz = (-sunDirection[2]).coerceIn(-0.85f, 0.85f)
      val yaw = kotlin.math.atan2(sz.toDouble(), sx.toDouble()).toFloat() * 0.28f
      val c = cos(yaw)
      val s = sin(yaw)
      val tm = engine.transformManager
      val ti = tm.getInstance(rayEntity)
      if (ti != 0) {
        tm.setTransform(ti, floatArrayOf(
          c, 0f, s, 0f,
          0f, 1f, 0f, 0f,
          -s, 0f, c, 0f,
          center[0], center[1], center[2], 1f,
        ))
      }
    }
  }

  private fun buildSunbeamShafts() {
    // 6 soft overlapping volumetric sheets angled diagonally from upper-left window into the room.
    val hx = half[0].coerceAtLeast(1.2f)
    val hy = half[1].coerceAtLeast(1.0f)
    val hz = half[2].coerceAtLeast(1.2f)
    val beamLen = max(hx, hz) * 1.15f
    val beamW = max(hx, hz) * 0.42f

    // 6 shafts * 4 verts = 24 verts; stride = 36 bytes: pos(3) + tangents(4) + uv0(2)
    val verts = mutableListOf<Float>()
    val indices = mutableListOf<Short>()

    fun addVert(x: Float, y: Float, z: Float, nx: Float, ny: Float, nz: Float, u: Float, v: Float) {
      val len = sqrt(nx * nx + ny * ny + nz * nz).coerceAtLeast(1e-5f)
      val nnx = nx / len; val nny = ny / len; val nnz = nz / len
      val w = sqrt(((1f + nnz) * 0.5f).coerceAtLeast(0f))
      val tx = if (w < 1e-4f) 1f else -nny / (2f * w)
      val ty = if (w < 1e-4f) 0f else nnx / (2f * w)
      verts.addAll(listOf(x, y, z, tx, ty, 0f, w, u, v))
    }

    val shaftCount = 6
    for (i in 0 until shaftCount) {
      val frac = (i.toFloat() / (shaftCount - 1)) - 0.5f // -0.5..+0.5
      val zOff = frac * hz * 0.55f
      val xTop = -hx * 0.38f + frac * hx * 0.14f
      val yTop = hy * 0.65f
      val xBot = xTop + beamLen * 0.72f
      val yBot = -hy * 0.75f
      val spread = beamW * (0.65f + 0.30f * (i % 2))

      // Crossed orientation for each shaft so it has volume from any camera orbit angle.
      val angle = (i % 2) * 0.52f - 0.26f
      val dx = sin(angle) * spread * 0.5f
      val dz = cos(angle) * spread * 0.5f

      // Approximate plane normal for view-angle grazing fade.
      val ex = xBot - xTop; val ey = yBot - yTop; val ez = 0f
      val nx = ey * dz
      val ny = -ex * dz
      val nz = ex * 0f - ey * dx

      val base = (verts.size / 9).toShort()
      addVert(xTop - dx, yTop, zOff - dz, nx, ny, nz, 0f, 0f)
      addVert(xTop + dx, yTop, zOff + dz, nx, ny, nz, 1f, 0f)
      addVert(xBot + dx * 1.45f, yBot, zOff + dz * 1.45f, nx, ny, nz, 1f, 1f)
      addVert(xBot - dx * 1.45f, yBot, zOff - dz * 1.45f, nx, ny, nz, 0f, 1f)

      indices.addAll(listOf(base, (base + 1).toShort(), (base + 2).toShort(), base, (base + 2).toShort(), (base + 3).toShort()))
    }

    rayEntity = uploadMesh(verts, indices, rayInst!!, Box(0f, 0f, 0f, hx * 1.5f, hy * 1.2f, hz * 1.5f))
    val tm = engine.transformManager
    tm.create(rayEntity)
    tm.setTransform(tm.getInstance(rayEntity), floatArrayOf(
      1f, 0f, 0f, 0f,
      0f, 1f, 0f, 0f,
      0f, 0f, 1f, 0f,
      center[0], center[1], center[2], 1f,
    ))
  }

  private fun buildDustMotes() {
    val hx = half[0].coerceAtLeast(1.2f)
    val hy = half[1].coerceAtLeast(1.0f)
    val hz = half[2].coerceAtLeast(1.2f)
    // Scale proportionally to room height so both meter-scale and millimeter-scale GLBs look delicate.
    val moteSize = (hy * 0.0042f).coerceAtLeast(0.003f)
    val rng = Random(918273)

    val verts = mutableListOf<Float>()
    val indices = mutableListOf<Short>()

    fun addVert(x: Float, y: Float, z: Float, seed: Float, u: Float, v: Float) {
      // Pack particle random seed into tangent.x, keep unit quaternion valid.
      verts.addAll(listOf(x, y, z, 0f, 0f, 0f, 1f, u + seed * 10f, v))
    }

    val moteCount = 180
    for (i in 0 until moteCount) {
      // Concentrate dust motes inside the sunlit interior volume.
      val mx = center[0] + (rng.nextFloat() - 0.55f) * hx * 1.35f
      val my = center[1] + (rng.nextFloat() - 0.5f) * hy * 1.25f
      val mz = center[2] + (rng.nextFloat() - 0.5f) * hz * 1.35f
      val s = moteSize * (0.55f + rng.nextFloat() * 0.95f)
      val seed = (i % 37).toFloat() // integer offset in u for per-particle phase

      // 2 crossed micro-cards per dust mote so it's visible from every viewing direction.
      for (plane in 0..1) {
        val a = plane * (PI.toFloat() * 0.5f) + rng.nextFloat() * 0.8f
        val dx = cos(a) * s
        val dz = sin(a) * s
        val base = (verts.size / 9).toShort()
        addVert(mx - dx, my - s, mz - dz, seed, 0f, 0f)
        addVert(mx + dx, my - s, mz + dz, seed, 1f, 0f)
        addVert(mx + dx, my + s, mz + dz, seed, 1f, 1f)
        addVert(mx - dx, my + s, mz - dz, seed, 0f, 1f)
        indices.addAll(listOf(base, (base + 1).toShort(), (base + 2).toShort(), base, (base + 2).toShort(), (base + 3).toShort()))
      }
    }

    dustEntity = uploadMesh(verts, indices, dustInst!!, Box(center[0], center[1], center[2], hx, hy, hz))
  }

  private fun compileAdditive(
    name: String,
    shader: String,
    configure: MaterialBuilder.() -> Unit,
  ): Material {
    val pkg = MaterialBuilder().name(name)
      .shading(MaterialBuilder.Shading.UNLIT)
      .blending(MaterialBuilder.BlendingMode.ADD)
      .doubleSided(true)
      .depthWrite(false)
      .targetApi(MaterialBuilder.TargetApi.OPENGL)
      .platform(MaterialBuilder.Platform.MOBILE)
      .optimization(MaterialBuilder.Optimization.NONE)
      .flipUV(false)
      .require(MaterialBuilder.VertexAttribute.TANGENTS)
      .require(MaterialBuilder.VertexAttribute.UV0)
      .apply(configure)
      .material(shader)
      .build(engine)
    check(pkg.isValid) { "Could not compile $name" }
    val payload = pkg.buffer
    return Material.Builder().payload(payload, payload.remaining()).build(engine).also(materials::add)
  }

  private fun uploadMesh(
    verts: List<Float>,
    indices: List<Short>,
    material: MaterialInstance,
    bounds: Box,
  ): Int {
    val stride = 36
    val vCount = verts.size / 9
    val vBuf = ByteBuffer.allocateDirect(verts.size * 4).order(ByteOrder.nativeOrder())
    for (v in verts) vBuf.putFloat(v)
    vBuf.flip()
    val vb = VertexBuffer.Builder().bufferCount(1).vertexCount(vCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, stride)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, stride)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, stride)
      .build(engine).also { it.setBufferAt(engine, 0, vBuf); vertexBuffers.add(it) }

    val iBuf = ByteBuffer.allocateDirect(indices.size * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    for (idx in indices) iBuf.put(idx)
    iBuf.flip()
    val ib = IndexBuffer.Builder().indexCount(indices.size).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, iBuf); indexBuffers.add(it) }

    val entity = EntityManager.get().create()
    entities.add(entity)
    RenderableManager.Builder(1)
      .boundingBox(bounds)
      .culling(false)
      .fog(false)
      .priority(6)
      .castShadows(false)
      .receiveShadows(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib)
      .material(0, material)
      .build(engine, entity)
    scene.addEntity(entity)
    return entity
  }

  fun destroy() {
    for (entity in entities) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    entities.clear()
    vertexBuffers.forEach(engine::destroyVertexBuffer)
    vertexBuffers.clear()
    indexBuffers.forEach(engine::destroyIndexBuffer)
    indexBuffers.clear()
    instances.forEach(engine::destroyMaterialInstance)
    instances.clear()
    materials.forEach(engine::destroyMaterial)
    materials.clear()
    rayEntity = 0
    dustEntity = 0
    rayInst = null
    dustInst = null
  }
}

private const val INTERIOR_GODRAY_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    highp float2 uv = getUV0();
    highp float t = getUserTimeMod(64.0) * 0.55;

    // Soft radial edge fade across beam width (uv.x) and smooth attenuation along length (uv.y).
    float edgeFade = sin(clamp(uv.x, 0.0, 1.0) * 3.14159265);
    edgeFade = edgeFade * edgeFade;
    float lengthFade = smoothstep(0.0, 0.14, uv.y) * pow(1.0 - clamp(uv.y, 0.0, 1.0), 1.45);

    // Subtle window-mullion light shafts & drifting atmospheric haze.
    float shafts = 0.62 + 0.24 * sin(uv.x * 18.85 + 0.4) + 0.14 * sin(uv.x * 31.4 - t * 0.4);
    float drift = 0.82 + 0.18 * sin(uv.y * 9.0 - t * 1.1 + uv.x * 5.0);

    // Smoothly fade when looking edge-on at the volumetric sheet.
    float ndv = abs(dot(normalize(getWorldGeometricNormalVector()), getWorldViewVector()));
    float angleFade = smoothstep(0.05, 0.45, ndv);

    float alpha = edgeFade * lengthFade * shafts * drift * angleFade * materialParams.rayColor.a * 0.46;
    material.baseColor = float4(materialParams.rayColor.rgb * (alpha * 1.45), alpha);
  }
"""

private const val INTERIOR_DUST_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    highp float2 rawUv = getUV0();
    float seed = floor(rawUv.x / 10.0);
    float2 uv = float2(rawUv.x - seed * 10.0, rawUv.y);
    highp float t = getUserTimeMod(64.0);

    // Gentle thermal drift inside the quad + soft bokeh circular glow.
    float2 drift = float2(
      sin(t * 0.85 + seed * 2.13) * 0.18,
      cos(t * 0.62 + seed * 1.71) * 0.18
    );
    float d = length((uv - 0.5) - drift);
    float dotGlow = exp(-d * d * 24.0) * (1.0 - smoothstep(0.30, 0.48, d));

    // Subtle sparkling catch-light as dust motes rotate in the sunbeam.
    float twinkle = 0.40 + 0.60 * pow(0.5 + 0.5 * sin(t * (1.2 + fract(seed * 0.37)) + seed * 4.3), 2.0);
    float alpha = dotGlow * twinkle * materialParams.dustColor.a;
    material.baseColor = float4(materialParams.dustColor.rgb * (alpha * 2.2), alpha);
  }
"""
