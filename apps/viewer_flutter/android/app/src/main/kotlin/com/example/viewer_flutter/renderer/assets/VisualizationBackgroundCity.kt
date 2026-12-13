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
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Standalone procedural horizon-city generator.
 *
 * Builds ~2,000+ low-poly background buildings outside the main project bounds
 * into a single 16-bit indexed mesh (1 draw call, no shadow casting) so the
 * scene sits inside a realistic metropolis extending to the horizon with
 * negligible GPU overhead.
 */
internal class VisualizationBackgroundCity(
  private val engine: Engine,
  private val scene: Scene,
  private val bounds: Box,
) {
  private var entity: Int = 0
  private var vb: VertexBuffer? = null
  private var ib: IndexBuffer? = null
  private var material: Material? = null
  private var instance: MaterialInstance? = null
  private var visible: Boolean = true
  private val buildingLight = floatArrayOf(0f, 0.135f, 0.72f, 0f)

  fun load() {
    val startNs = System.nanoTime()
    val c = bounds.center
    val h = bounds.halfExtent
    val siteHalfX = max(h[0], 8f)
    val siteHalfZ = max(h[2], 8f)
    val siteSize = max(siteHalfX, siteHalfZ)
    val groundY = c[1] - h[1] - 0.005f

    // Leave clear space around the active project and default overview camera.
    val clearX = siteHalfX + max(siteHalfX * 0.55f, 36f)
    val clearZ = siteHalfZ + max(siteHalfZ * 0.55f, 36f)
    val outerRadius = max(siteSize * 4.8f, 2000f)

    // Scale block pitch & heights relative to the loaded project scale.
    val blockStep = (outerRadius / 34f).coerceIn(26f, 140f)
    val baseHeight = max(h[1] * 0.62f, blockStep * 0.85f)
    val maxHeight = max(h[1] * 1.35f, baseHeight * 2.8f)
    val floorScale = (baseHeight / 14f).coerceIn(3.2f, 12.0f)

    val maxBuildings = 2600
    // 20 vertices per building (4 walls * 4 verts + 1 roof * 4 verts), 10 triangles (30 indices).
    val verts = FloatArray(maxBuildings * 20 * 11)
    val indices = ShortArray(maxBuildings * 30)
    var vCount = 0
    var iCount = 0
    var bCount = 0

    // Tangent quaternions for +X, -X, +Z, -Z, +Y faces.
    val qPosX = floatArrayOf(0f, 0.70710677f, 0f, 0.70710677f)
    val qNegX = floatArrayOf(0f, -0.70710677f, 0f, 0.70710677f)
    val qPosZ = floatArrayOf(0f, 0f, 0f, 1f)
    val qNegZ = floatArrayOf(0f, 1f, 0f, 0f)
    val qPosY = floatArrayOf(-0.70710677f, 0f, 0f, 0.70710677f)

    fun pushVert(x: Float, y: Float, z: Float, q: FloatArray, r: Float, g: Float, b: Float, a: Float) {
      val off = vCount * 11
      verts[off] = x; verts[off + 1] = y; verts[off + 2] = z
      verts[off + 3] = q[0]; verts[off + 4] = q[1]; verts[off + 5] = q[2]; verts[off + 6] = q[3]
      verts[off + 7] = r; verts[off + 8] = g; verts[off + 9] = b; verts[off + 10] = a
      vCount++
    }

    fun pushQuad(
      x0: Float, y0: Float, z0: Float,
      x1: Float, y1: Float, z1: Float,
      x2: Float, y2: Float, z2: Float,
      x3: Float, y3: Float, z3: Float,
      q: FloatArray, r: Float, g: Float, b: Float, a: Float,
    ) {
      val base = vCount
      pushVert(x0, y0, z0, q, r, g, b, a)
      pushVert(x1, y1, z1, q, r, g, b, a)
      pushVert(x2, y2, z2, q, r, g, b, a)
      pushVert(x3, y3, z3, q, r, g, b, a)
      indices[iCount++] = base.toShort()
      indices[iCount++] = (base + 1).toShort()
      indices[iCount++] = (base + 2).toShort()
      indices[iCount++] = base.toShort()
      indices[iCount++] = (base + 2).toShort()
      indices[iCount++] = (base + 3).toShort()
    }

    fun hash2(ix: Int, iz: Int): Float {
      var n = ix * 374761393 + iz * 668265263
      n = (n xor (n shr 13)) * 1274126177
      return ((n xor (n shr 16)) ushr 1).toFloat() / Int.MAX_VALUE.toFloat()
    }

    val gridHalf = (outerRadius / blockStep).toInt()
    outer@ for (gz in -gridHalf..gridHalf) {
      for (gx in -gridHalf..gridHalf) {
        if (bCount >= maxBuildings) break@outer
        val rx = gx * blockStep
        val rz = gz * blockStep
        if (abs(rx) < clearX + blockStep * 0.45f && abs(rz) < clearZ + blockStep * 0.45f) continue
        val dist = sqrt(rx * rx + rz * rz)
        if (dist > outerRadius) continue

        // Leave occasional avenues & parks for realistic city rhythm.
        if (abs(gx) % 7 == 0 || abs(gz) % 7 == 0) continue
        val h0 = hash2(gx, gz)
        if (h0 < 0.14f) continue

        val h1 = hash2(gx * 3 + 11, gz * 5 - 7)
        val h2 = hash2(gx * 7 - 3, gz * 2 + 19)
        val h3 = hash2(gx * 13 + 5, gz * 11 + 3)

        val jitterX = (h1 - 0.5f) * blockStep * 0.24f
        val jitterZ = (h2 - 0.5f) * blockStep * 0.24f
        val bx = c[0] + rx + jitterX
        val bz = c[2] + rz + jitterZ
        val bw = blockStep * (0.28f + 0.26f * h1) * 0.5f
        val bd = blockStep * (0.28f + 0.26f * h2) * 0.5f

        val radialFade = (1f - (dist / outerRadius)).coerceIn(0.18f, 1f)
        val clusterSpike = if (h3 > 0.88f) 1.55f else 1.0f
        val bh = (baseHeight * (0.35f + 0.95f * h3) * radialFade * clusterSpike).coerceAtMost(maxHeight)

        // Subtle architectural concrete/slate/glass base palette.
        val tone = 0.16f + 0.20f * h0
        val warm = (h1 - 0.5f) * 0.04f
        val cr = (tone + warm).coerceIn(0.08f, 0.45f)
        val cg = tone.coerceIn(0.08f, 0.45f)
        val cb = (tone - warm + 0.02f).coerceIn(0.08f, 0.48f)

        val x0 = bx - bw; val x1 = bx + bw
        val z0 = bz - bd; val z1 = bz + bd
        val y0 = groundY; val y1 = groundY + bh

        // 4 vertical walls + 1 roof (CCW outward).
        pushQuad(x1, y0, z1, x1, y0, z0, x1, y1, z0, x1, y1, z1, qPosX, cr, cg, cb, h3)
        pushQuad(x0, y0, z0, x0, y0, z1, x0, y1, z1, x0, y1, z0, qNegX, cr, cg, cb, h3)
        pushQuad(x0, y0, z1, x1, y0, z1, x1, y1, z1, x0, y1, z1, qPosZ, cr, cg, cb, h3)
        pushQuad(x1, y0, z0, x0, y0, z0, x0, y1, z0, x1, y1, z0, qNegZ, cr, cg, cb, h3)
        pushQuad(x0, y1, z1, x1, y1, z1, x1, y1, z0, x0, y1, z0, qPosY, cr * 0.55f, cg * 0.55f, cb * 0.55f, h3)
        bCount++
      }
    }
    if (bCount == 0) return

    MaterialBuilder.init()
    val pkg = MaterialBuilder().name("LumenBackgroundCity")
      .shading(MaterialBuilder.Shading.LIT)
      .platform(MaterialBuilder.Platform.MOBILE)
      .targetApi(MaterialBuilder.TargetApi.OPENGL)
      .optimization(MaterialBuilder.Optimization.NONE)
      .require(MaterialBuilder.VertexAttribute.TANGENTS)
      .require(MaterialBuilder.VertexAttribute.COLOR)
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "floorScale")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "buildingLight")
      .material(BG_CITY_SHADER)
      .build(engine)
    check(pkg.isValid) { "Could not compile LumenBackgroundCity" }
    val payload = pkg.buffer
    val mat = Material.Builder().payload(payload, payload.remaining()).build(engine)
    material = mat
    val inst = mat.createInstance().apply {
      setParameter("floorScale", floorScale)
      setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
    }
    instance = inst

    val vFloatCount = vCount * 11
    val vBytes = ByteBuffer.allocateDirect(vFloatCount * 4).order(ByteOrder.nativeOrder())
    for (i in 0 until vFloatCount) vBytes.putFloat(verts[i])
    vBytes.flip()
    vb = VertexBuffer.Builder().bufferCount(1).vertexCount(vCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 44)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 44)
      .attribute(VertexBuffer.VertexAttribute.COLOR, 0, VertexBuffer.AttributeType.FLOAT4, 28, 44)
      .build(engine).also { it.setBufferAt(engine, 0, vBytes) }

    val iBytes = ByteBuffer.allocateDirect(iCount * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    iBytes.put(indices, 0, iCount).flip()
    ib = IndexBuffer.Builder().indexCount(iCount).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, iBytes) }

    entity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(c[0], groundY + maxHeight * 0.5f, c[2], outerRadius, maxHeight * 0.55f, outerRadius))
      .culling(true)
      .fog(true)
      .layerMask(0xff, if (visible) 1 else 0)
      .castShadows(false)
      .receiveShadows(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb!!, ib!!)
      .material(0, inst)
      .build(engine, entity)
    scene.addEntity(entity)

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i("LumenSample", "Generated background city: $bCount buildings (${iCount / 3} tris, 1 draw call) in ${elapsedMs}ms")
  }

  fun setBuildingLighting(params: FloatArray) {
    if (params.size < 4) return
    System.arraycopy(params, 0, buildingLight, 0, 4)
    instance?.setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
  }

  fun setVisible(isVisible: Boolean) {
    visible = isVisible
    if (entity != 0) {
      val rm = engine.renderableManager
      val ri = rm.getInstance(entity)
      if (ri != 0) rm.setLayerMask(ri, 0xff, if (isVisible) 1 else 0)
    }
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

private const val BG_CITY_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    float4 col = getColor();
    highp float3 p = getUserWorldPosition();
    highp float3 n = abs(getWorldGeometricNormalVector());
    float3 base = col.rgb;
    float winMask = 0.0;
    highp float2 id = float2(0.0);
    if (n.y < 0.55) {
      highp float u = (n.x > n.z ? p.z : p.x) / materialParams.floorScale;
      highp float v = p.y / materialParams.floorScale;
      highp float2 uv = float2(u, v);
      highp float2 fw = fwidth(uv);
      float gridFade = 1.0 - smoothstep(0.22, 0.65, max(fw.x, fw.y));
      id = floor(uv);
      highp float2 f = fract(uv);
      float wx = smoothstep(0.14, 0.24, f.x) * (1.0 - smoothstep(0.76, 0.86, f.x));
      float wy = smoothstep(0.18, 0.28, f.y) * (1.0 - smoothstep(0.72, 0.82, f.y));
      winMask = wx * wy * gridFade;
      base = mix(col.rgb, float3(0.06, 0.09, 0.13), winMask);
    }
    material.baseColor = float4(base, 1.0);
    material.roughness = n.y > 0.55 ? 0.88 : mix(0.72, 0.16, winMask);
    material.reflectance = n.y > 0.55 ? 0.22 : mix(0.32, 0.72, winMask);

    if (materialParams.buildingLight.x > 0.01 && n.y < 0.55) {
      float occ = fract(sin(id.x * 12.7 + id.y * 29.3 + col.a * 41.0) * 193.7);
      float density = clamp(materialParams.buildingLight.y, 0.0, 0.35);
      float lit = density > 0.003 ? smoothstep(1.0 - density - 0.03, 1.0 - density + 0.03, occ) : 0.0;
      float turnOrder = fract(occ * 17.31);
      float turnOn = smoothstep(turnOrder - 0.12, turnOrder + 0.04, materialParams.buildingLight.w * 1.10);
      float3 coolTint = float3(0.78, 0.90, 1.0);
      float3 warmTint = mix(float3(1.0, 0.55, 0.20), float3(1.0, 0.84, 0.58), fract(occ * 5.3));
      float3 lightColor = mix(coolTint, warmTint, materialParams.buildingLight.z);
      material.emissive = float4(lightColor * (materialParams.buildingLight.x * lit * turnOn * 0.95), 0.0);
    }
  }
"""
