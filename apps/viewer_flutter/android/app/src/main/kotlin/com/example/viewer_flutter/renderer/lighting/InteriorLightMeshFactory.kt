package com.example.viewer_flutter.renderer.lighting

import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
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

/**
 * Creates lightweight procedural 3D architectural fixture meshes + emissive bulbs
 * + selection ring for user-placed interior lights so every placed light has a clean
 * physical presence, blooms realistically, and can be tapped/selected in 3D space.
 */
internal class InteriorLightMeshFactory(
  private val engine: Engine,
  private val scene: Scene,
) {
  data class FixtureVisual(
    val entity: Int,
    val vb: VertexBuffer,
    val ib: IndexBuffer,
    val bodyMat: MaterialInstance,
    val bulbMat: MaterialInstance,
  )

  private var bodyMaterial: Material? = null
  private var bulbMaterial: Material? = null
  private var ringMaterial: Material? = null

  private var ringEntity: Int = 0
  private var ringVb: VertexBuffer? = null
  private var ringIb: IndexBuffer? = null
  private var ringMatInst: MaterialInstance? = null

  fun createFixtureVisual(category: String): FixtureVisual? {
    val bodyMat = ensureBodyMaterial()?.createInstance() ?: return null
    val bulbMat = ensureBulbMaterial()?.createInstance() ?: return null
    bodyMat.setParameter("baseColor", 0.14f, 0.14f, 0.16f)
    bodyMat.setParameter("metallic", if (category == "chandelier" || category == "pendant") 0.86f else 0.35f)
    bodyMat.setParameter("roughness", 0.34f)
    bulbMat.setParameter("emissiveRgb", 1.0f, 0.82f, 0.56f)
    bulbMat.setParameter("emissivePower", 2.8f)

    val bodyAcc = MeshAcc()
    val bulbAcc = MeshAcc()
    when (category) {
      "downlight" -> {
        addCylinder(bodyAcc, 0f, 0.015f, 0f, 0.072f, 0.028f, segs = 14)
        addCylinder(bulbAcc, 0f, -0.002f, 0f, 0.052f, 0.014f, segs = 14)
      }
      "chandelier" -> {
        addCylinder(bodyAcc, 0f, 0.18f, 0f, 0.012f, 0.36f, segs = 10)
        addCylinder(bodyAcc, 0f, 0.03f, 0f, 0.24f, 0.024f, segs = 18)
        for (i in 0 until 4) {
          val a = (i * PI / 2.0).toFloat()
          addOctSphere(bulbAcc, cos(a) * 0.19f, 0.00f, sin(a) * 0.19f, 0.044f)
        }
        addOctSphere(bulbAcc, 0f, -0.02f, 0f, 0.052f)
      }
      "pendant" -> {
        addCylinder(bodyAcc, 0f, 0.24f, 0f, 0.008f, 0.48f, segs = 8)
        addCylinder(bodyAcc, 0f, 0.04f, 0f, 0.135f, 0.10f, segs = 16, topScale = 0.45f)
        addOctSphere(bulbAcc, 0f, -0.015f, 0f, 0.045f)
      }
      "sconce" -> {
        addBox(bodyAcc, 0f, 0f, -0.02f, 0.08f, 0.16f, 0.04f)
        addCylinder(bulbAcc, 0f, 0.01f, 0.035f, 0.055f, 0.095f, segs = 12)
      }
      "floor_lamp" -> {
        // Light node origin sits at the upper shade center; pole goes down toward floor.
        addCylinder(bodyAcc, 0f, -0.78f, 0f, 0.015f, 1.54f, segs = 10)
        addCylinder(bodyAcc, 0f, -1.53f, 0f, 0.14f, 0.03f, segs = 16)
        addCylinder(bodyAcc, 0f, 0.02f, 0f, 0.16f, 0.18f, segs = 16, topScale = 0.72f)
        addOctSphere(bulbAcc, 0f, -0.02f, 0f, 0.055f)
      }
      "table_lamp" -> {
        addCylinder(bodyAcc, 0f, -0.21f, 0f, 0.07f, 0.03f, segs = 14)
        addCylinder(bodyAcc, 0f, -0.11f, 0f, 0.014f, 0.20f, segs = 10)
        addCylinder(bulbAcc, 0f, 0.01f, 0f, 0.11f, 0.14f, segs = 16, topScale = 0.75f)
      }
      "linear" -> {
        addBox(bodyAcc, 0f, 0.02f, 0f, 1.15f, 0.028f, 0.048f)
        addBox(bulbAcc, 0f, 0.0f, 0f, 1.12f, 0.018f, 0.038f)
      }
      else -> {
        // spotlight
        addCylinder(bodyAcc, 0f, 0.05f, 0f, 0.042f, 0.10f, segs = 12)
        addOctSphere(bulbAcc, 0f, -0.008f, 0f, 0.038f)
      }
    }

    val bodyCount = bodyAcc.indices.size
    val bulbOffsetVerts = bodyAcc.vertexCount
    val combinedPos = bodyAcc.pos + bulbAcc.pos
    val combinedNorm = bodyAcc.norm + bulbAcc.norm
    val combinedIdx = ArrayList<Int>(bodyCount + bulbAcc.indices.size)
    combinedIdx.addAll(bodyAcc.indices)
    for (idx in bulbAcc.indices) combinedIdx.add(idx + bulbOffsetVerts)

    val vCount = combinedPos.size / 3
    val vbBytes = ByteBuffer.allocateDirect(vCount * 20).order(ByteOrder.nativeOrder())
    var mnX = Float.POSITIVE_INFINITY; var mnY = Float.POSITIVE_INFINITY; var mnZ = Float.POSITIVE_INFINITY
    var mxX = Float.NEGATIVE_INFINITY; var mxY = Float.NEGATIVE_INFINITY; var mxZ = Float.NEGATIVE_INFINITY
    for (v in 0 until vCount) {
      val x = combinedPos[v * 3]; val y = combinedPos[v * 3 + 1]; val z = combinedPos[v * 3 + 2]
      if (x < mnX) mnX = x; if (y < mnY) mnY = y; if (z < mnZ) mnZ = z
      if (x > mxX) mxX = x; if (y > mxY) mxY = y; if (z > mxZ) mxZ = z
      vbBytes.putFloat(x); vbBytes.putFloat(y); vbBytes.putFloat(z)
      val nx = combinedNorm[v * 3]; val ny = combinedNorm[v * 3 + 1]; val nz = combinedNorm[v * 3 + 2]
      packTangentQuat(vbBytes, nx, ny, nz)
    }
    vbBytes.flip()

    val finalVb = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(vCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.SHORT4, 12, 20)
      .normalized(VertexBuffer.VertexAttribute.TANGENTS)
      .build(engine).also { it.setBufferAt(engine, 0, vbBytes) }

    val ibBytes = ByteBuffer.allocateDirect(combinedIdx.size * 2).order(ByteOrder.nativeOrder())
    for (idx in combinedIdx) ibBytes.putShort(idx.toShort())
    ibBytes.flip()
    val ib = IndexBuffer.Builder()
      .indexCount(combinedIdx.size)
      .bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, ibBytes) }

    val box = Box(
      (mnX + mxX) * 0.5f, (mnY + mxY) * 0.5f, (mnZ + mxZ) * 0.5f,
      max(0.08f, (mxX - mnX) * 0.5f), max(0.08f, (mxY - mnY) * 0.5f), max(0.08f, (mxZ - mnZ) * 0.5f),
    )
    val entity = EntityManager.get().create()
    RenderableManager.Builder(2)
      .boundingBox(box)
      .culling(true)
      .castShadows(false)
      .receiveShadows(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, finalVb, ib, 0, bodyCount)
      .material(0, bodyMat)
      .geometry(1, RenderableManager.PrimitiveType.TRIANGLES, finalVb, ib, bodyCount, bulbAcc.indices.size)
      .material(1, bulbMat)
      .build(engine, entity)
    engine.transformManager.create(entity)
    scene.addEntity(entity)
    return FixtureVisual(entity, finalVb, ib, bodyMat, bulbMat)
  }

  fun updateVisualTransform(visual: FixtureVisual, x: Float, y: Float, z: Float, dx: Float, dy: Float, dz: Float, category: String) {
    val tm = engine.transformManager
    val inst = tm.getInstance(visual.entity)
    if (inst == 0) return
    val m = if (category == "spotlight" || category == "sconce") {
      buildAimMatrix(x, y, z, dx, dy, dz)
    } else {
      floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, x, y, z, 1f)
    }
    tm.setTransform(inst, m)
  }

  fun updateBulbGlow(visual: FixtureVisual, r: Float, g: Float, b: Float, power: Float) {
    visual.bulbMat.setParameter("emissiveRgb", r, g, b)
    visual.bulbMat.setParameter("emissivePower", power)
  }

  fun syncSelectionRing(selected: Boolean, x: Float, y: Float, z: Float) {
    if (!selected) {
      if (ringEntity != 0) {
        val rm = engine.renderableManager.getInstance(ringEntity)
        if (rm != 0) engine.renderableManager.setLayerMask(rm, 0xff, 0)
      }
      return
    }
    ensureRing()
    if (ringEntity == 0) return
    val rm = engine.renderableManager.getInstance(ringEntity)
    if (rm != 0) engine.renderableManager.setLayerMask(rm, 0xff, 1)
    val tm = engine.transformManager.getInstance(ringEntity)
    if (tm != 0) {
      engine.transformManager.setTransform(
        tm,
        floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, x, y, z, 1f),
      )
    }
  }

  fun destroyVisual(visual: FixtureVisual) {
    scene.removeEntity(visual.entity)
    engine.destroyEntity(visual.entity)
    EntityManager.get().destroy(visual.entity)
    engine.destroyVertexBuffer(visual.vb)
    engine.destroyIndexBuffer(visual.ib)
    engine.destroyMaterialInstance(visual.bodyMat)
    engine.destroyMaterialInstance(visual.bulbMat)
  }

  fun destroy() {
    if (ringEntity != 0) {
      scene.removeEntity(ringEntity)
      engine.destroyEntity(ringEntity)
      EntityManager.get().destroy(ringEntity)
      ringEntity = 0
    }
    ringVb?.let(engine::destroyVertexBuffer); ringVb = null
    ringIb?.let(engine::destroyIndexBuffer); ringIb = null
    ringMatInst?.let(engine::destroyMaterialInstance); ringMatInst = null
    bodyMaterial = null
    bulbMaterial = null
    ringMaterial = null
  }

  private fun ensureRing() {
    if (ringEntity != 0) return
    val mat = ensureRingMaterial() ?: return
    val inst = mat.createInstance()
    inst.setParameter("ringColor", 0.35f, 0.78f, 1.0f, 0.85f)
    ringMatInst = inst
    val segs = 28
    val rIn = 0.16f
    val rOut = 0.21f
    val vbBuf = ByteBuffer.allocateDirect(segs * 2 * 12).order(ByteOrder.nativeOrder())
    val ibBuf = ByteBuffer.allocateDirect(segs * 6 * 2).order(ByteOrder.nativeOrder())
    for (i in 0 until segs) {
      val a = (2.0 * PI * i / segs).toFloat()
      val ca = cos(a); val sa = sin(a)
      vbBuf.putFloat(ca * rIn); vbBuf.putFloat(0f); vbBuf.putFloat(sa * rIn)
      vbBuf.putFloat(ca * rOut); vbBuf.putFloat(0f); vbBuf.putFloat(sa * rOut)
      val next = (i + 1) % segs
      val a0 = (i * 2).toShort(); val a1 = (i * 2 + 1).toShort()
      val b0 = (next * 2).toShort(); val b1 = (next * 2 + 1).toShort()
      ibBuf.putShort(a0); ibBuf.putShort(a1); ibBuf.putShort(b1)
      ibBuf.putShort(a0); ibBuf.putShort(b1); ibBuf.putShort(b0)
    }
    vbBuf.flip(); ibBuf.flip()
    val vb = VertexBuffer.Builder().bufferCount(1).vertexCount(segs * 2)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 12)
      .build(engine).also { it.setBufferAt(engine, 0, vbBuf) }
    val ib = IndexBuffer.Builder().indexCount(segs * 6).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, ibBuf) }
    ringVb = vb; ringIb = ib
    val e = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(0f, 0f, 0f, 0.25f, 0.05f, 0.25f))
      .culling(false).castShadows(false).receiveShadows(false).priority(5)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib, 0, segs * 6)
      .material(0, inst)
      .build(engine, e)
    engine.transformManager.create(e)
    scene.addEntity(e)
    ringEntity = e
  }

  private fun buildAimMatrix(x: Float, y: Float, z: Float, dx: Float, dy: Float, dz: Float): FloatArray {
    // Orient local -Y along aim direction (dx, dy, dz) so fixture head points toward target.
    val len = sqrt(dx * dx + dy * dy + dz * dz).coerceAtLeast(1e-4f)
    val nyx = -dx / len; val nyy = -dy / len; val nyz = -dz / len
    val upX = if (kotlin.math.abs(nyy) > 0.94f) 1f else 0f
    val upY = if (kotlin.math.abs(nyy) > 0.94f) 0f else 1f
    val upZ = 0f
    var rx = upY * nyz - upZ * nyy
    var ry = upZ * nyx - upX * nyz
    var rz = upX * nyy - upY * nyx
    val rlen = sqrt(rx * rx + ry * ry + rz * rz).coerceAtLeast(1e-4f)
    rx /= rlen; ry /= rlen; rz /= rlen
    val fx = nyy * rz - nyz * ry
    val fy = nyz * rx - nyx * rz
    val fz = nyx * ry - nyy * rx
    return floatArrayOf(
      rx, ry, rz, 0f,
      nyx, nyy, nyz, 0f,
      fx, fy, fz, 0f,
      x, y, z, 1f,
    )
  }

  private fun ensureBodyMaterial(): Material? {
    bodyMaterial?.let { return it }
    val src = """
      void material(inout MaterialInputs material) {
          prepareMaterial(material);
          material.baseColor = float4(materialParams.baseColor, 1.0);
          material.metallic = materialParams.metallic;
          material.roughness = materialParams.roughness;
      }
    """.trimIndent()
    return LumenMaterialCache.getOrCompile(engine, "LumenFixtureBody", "fixBody_m|$src") { fl ->
      MaterialBuilder().name("LumenFixtureBody").shading(MaterialBuilder.Shading.LIT)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "baseColor")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "metallic")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
        .material(src).build(fl)
    }?.also { bodyMaterial = it }
  }

  private fun ensureBulbMaterial(): Material? {
    bulbMaterial?.let { return it }
    val src = """
      void material(inout MaterialInputs material) {
          prepareMaterial(material);
          float p = materialParams.emissivePower;
          material.baseColor = float4(mix(float3(0.42, 0.42, 0.42), materialParams.emissiveRgb, clamp(p, 0.0, 1.0)), 1.0);
          material.roughness = 0.28;
          material.emissive = float4(materialParams.emissiveRgb * p, 1.0);
      }
    """.trimIndent()
    return LumenMaterialCache.getOrCompile(engine, "LumenFixtureBulb", "fixBulb_m|$src") { fl ->
      MaterialBuilder().name("LumenFixtureBulb").shading(MaterialBuilder.Shading.LIT)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "emissiveRgb")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "emissivePower")
        .material(src).build(fl)
    }?.also { bulbMaterial = it }
  }

  private fun ensureRingMaterial(): Material? {
    ringMaterial?.let { return it }
    val src = """
      void material(inout MaterialInputs material) {
          prepareMaterial(material);
          material.baseColor = materialParams.ringColor;
      }
    """.trimIndent()
    return LumenMaterialCache.getOrCompile(engine, "LumenLightSelRing", "fixRing_m|$src") { fl ->
      MaterialBuilder().name("LumenLightSelRing").shading(MaterialBuilder.Shading.UNLIT)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .blending(MaterialBuilder.BlendingMode.TRANSPARENT).doubleSided(true).depthWrite(false)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "ringColor")
        .material(src).build(fl)
    }?.also { ringMaterial = it }
  }

  private class MeshAcc {
    val pos = ArrayList<Float>()
    val norm = ArrayList<Float>()
    val indices = ArrayList<Int>()
    val vertexCount get() = pos.size / 3
    fun addVert(x: Float, y: Float, z: Float, nx: Float, ny: Float, nz: Float): Int {
      val idx = vertexCount
      pos.add(x); pos.add(y); pos.add(z)
      val len = sqrt(nx * nx + ny * ny + nz * nz).coerceAtLeast(1e-4f)
      norm.add(nx / len); norm.add(ny / len); norm.add(nz / len)
      return idx
    }
  }

  private fun addCylinder(acc: MeshAcc, cx: Float, cy: Float, cz: Float, r: Float, h: Float, segs: Int, topScale: Float = 1f) {
    val hy = h * 0.5f
    val rTop = r * topScale
    val startBot = acc.vertexCount
    for (i in 0 until segs) {
      val a = (2.0 * PI * i / segs).toFloat()
      val ca = cos(a); val sa = sin(a)
      acc.addVert(cx + ca * r, cy - hy, cz + sa * r, ca, 0f, sa)
      acc.addVert(cx + ca * rTop, cy + hy, cz + sa * rTop, ca, 0f, sa)
    }
    for (i in 0 until segs) {
      val n = (i + 1) % segs
      val b0 = startBot + i * 2; val t0 = b0 + 1
      val b1 = startBot + n * 2; val t1 = b1 + 1
      acc.indices.add(b0); acc.indices.add(b1); acc.indices.add(t1)
      acc.indices.add(b0); acc.indices.add(t1); acc.indices.add(t0)
    }
    val topCenter = acc.addVert(cx, cy + hy, cz, 0f, 1f, 0f)
    val botCenter = acc.addVert(cx, cy - hy, cz, 0f, -1f, 0f)
    for (i in 0 until segs) {
      val n = (i + 1) % segs
      acc.indices.add(topCenter); acc.indices.add(startBot + i * 2 + 1); acc.indices.add(startBot + n * 2 + 1)
      acc.indices.add(botCenter); acc.indices.add(startBot + n * 2); acc.indices.add(startBot + i * 2)
    }
  }

  private fun addBox(acc: MeshAcc, cx: Float, cy: Float, cz: Float, sx: Float, sy: Float, sz: Float) {
    val hx = sx * 0.5f; val hy = sy * 0.5f; val hz = sz * 0.5f
    fun face(nx: Float, ny: Float, nz: Float, p0: FloatArray, p1: FloatArray, p2: FloatArray, p3: FloatArray) {
      val b = acc.vertexCount
      acc.addVert(cx + p0[0], cy + p0[1], cz + p0[2], nx, ny, nz)
      acc.addVert(cx + p1[0], cy + p1[1], cz + p1[2], nx, ny, nz)
      acc.addVert(cx + p2[0], cy + p2[1], cz + p2[2], nx, ny, nz)
      acc.addVert(cx + p3[0], cy + p3[1], cz + p3[2], nx, ny, nz)
      acc.indices.add(b); acc.indices.add(b + 1); acc.indices.add(b + 2)
      acc.indices.add(b); acc.indices.add(b + 2); acc.indices.add(b + 3)
    }
    face(0f, 1f, 0f, floatArrayOf(-hx, hy, -hz), floatArrayOf(-hx, hy, hz), floatArrayOf(hx, hy, hz), floatArrayOf(hx, hy, -hz))
    face(0f, -1f, 0f, floatArrayOf(-hx, -hy, hz), floatArrayOf(-hx, -hy, -hz), floatArrayOf(hx, -hy, -hz), floatArrayOf(hx, -hy, hz))
    face(0f, 0f, 1f, floatArrayOf(-hx, -hy, hz), floatArrayOf(hx, -hy, hz), floatArrayOf(hx, hy, hz), floatArrayOf(-hx, hy, hz))
    face(0f, 0f, -1f, floatArrayOf(hx, -hy, -hz), floatArrayOf(-hx, -hy, -hz), floatArrayOf(-hx, hy, -hz), floatArrayOf(hx, hy, -hz))
    face(1f, 0f, 0f, floatArrayOf(hx, -hy, hz), floatArrayOf(hx, -hy, -hz), floatArrayOf(hx, hy, -hz), floatArrayOf(hx, hy, hz))
    face(-1f, 0f, 0f, floatArrayOf(-hx, -hy, -hz), floatArrayOf(-hx, -hy, hz), floatArrayOf(-hx, hy, hz), floatArrayOf(-hx, hy, -hz))
  }

  private fun addOctSphere(acc: MeshAcc, cx: Float, cy: Float, cz: Float, r: Float) {
    val pts = arrayOf(
      floatArrayOf(0f, r, 0f), floatArrayOf(r, 0f, 0f), floatArrayOf(0f, 0f, r),
      floatArrayOf(-r, 0f, 0f), floatArrayOf(0f, 0f, -r), floatArrayOf(0f, -r, 0f),
    )
    val base = acc.vertexCount
    for (p in pts) acc.addVert(cx + p[0], cy + p[1], cz + p[2], p[0], p[1], p[2])
    val tris = intArrayOf(
      0, 1, 2, 0, 2, 3, 0, 3, 4, 0, 4, 1,
      5, 2, 1, 5, 3, 2, 5, 4, 3, 5, 1, 4,
    )
    for (t in tris) acc.indices.add(base + t)
  }

  private fun packTangentQuat(out: ByteBuffer, nx: Float, ny: Float, nz: Float) {
    // Build orthonormal frame with +Z aligned to normal and encode as SNORM16 quaternion.
    val upX = if (kotlin.math.abs(ny) > 0.9f) 1f else 0f
    val upY = if (kotlin.math.abs(ny) > 0.9f) 0f else 1f
    var tx = upY * nz
    var ty = -upX * nz
    var tz = upX * ny - upY * nx
    val tl = sqrt(tx * tx + ty * ty + tz * tz).coerceAtLeast(1e-4f)
    tx /= tl; ty /= tl; tz /= tl
    val bx = ny * tz - nz * ty
    val by = nz * tx - nx * tz
    val bz = nx * ty - ny * tx
    val trace = tx + by + nz
    var qw: Float; var qx: Float; var qy: Float; var qz: Float
    if (trace > 0f) {
      val s = 0.5f / sqrt(trace + 1f)
      qw = 0.25f / s; qx = (bz - ny) * s; qy = (nx - tz) * s; qz = (ty - bx) * s
    } else if (tx > by && tx > nz) {
      val s = 2f * sqrt(1f + tx - by - nz)
      qw = (bz - ny) / s; qx = 0.25f * s; qy = (bx + ty) / s; qz = (nx + tz) / s
    } else if (by > nz) {
      val s = 2f * sqrt(1f + by - tx - nz)
      qw = (nx - tz) / s; qx = (bx + ty) / s; qy = 0.25f * s; qz = (ny + bz) / s
    } else {
      val s = 2f * sqrt(1f + nz - tx - by)
      qw = (ty - bx) / s; qx = (nx + tz) / s; qy = (ny + bz) / s; qz = 0.25f * s
    }
    fun sn16(v: Float): Short = (v.coerceIn(-1f, 1f) * 32767f).toInt().coerceIn(-32767, 32767).toShort()
    out.putShort(sn16(qx)); out.putShort(sn16(qy)); out.putShort(sn16(qz)); out.putShort(sn16(qw))
  }
}
