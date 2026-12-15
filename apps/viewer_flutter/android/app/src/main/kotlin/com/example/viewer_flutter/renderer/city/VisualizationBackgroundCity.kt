package com.example.viewer_flutter.renderer.city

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
import com.example.viewer_flutter.renderer.materials.OFFICE_LIGHT_SHADER

internal data class CityGeneratorConfig(
  val heightScale: Float = 1.0f,
  val roadsEnabled: Boolean = true,
  val streetLightIntensity: Float = 1.0f,
)

/**
 * Procedural horizon-city & arterial-road generator.
 *
 * Builds:
 * 1. Varied architectural skyline (stepped setback skyscrapers, landmark towers with
 *    lit crowns & red aviation spires, mid-rise blocks, and darker residential zones)
 *    in 1 draw call with clustered whole-floor & district-modulated night lighting.
 * 2. Major arterial avenues (magistral roads) with asphalt, dashed lanes, and rhythmic
 *    warm golden-amber (2700K) streetlamp light pools in 1 draw call (no cars, 0 dynamic lights).
 */
internal class VisualizationBackgroundCity(
  private val engine: Engine,
  private val scene: Scene,
  private val bounds: Box,
) {
  private var cityEntity: Int = 0
  private var cityVb: VertexBuffer? = null
  private var cityIb: IndexBuffer? = null
  private var cityMaterial: Material? = null
  private var cityInstance: MaterialInstance? = null

  private var roadEntity: Int = 0
  private var roadVb: VertexBuffer? = null
  private var roadIb: IndexBuffer? = null
  private var roadMaterial: Material? = null
  private var roadInstance: MaterialInstance? = null

  private var visible: Boolean = true
  private var config = CityGeneratorConfig()
  private val buildingLight = floatArrayOf(0f, 0.35f, 0.72f, 0f)
  private var streetGlow: Float = 0f

  fun load() {
    ensureMaterials()
    rebuildGeometry()
  }

  fun configure(
    heightScale: Float = config.heightScale,
    roadsEnabled: Boolean = config.roadsEnabled,
    streetLightIntensity: Float = config.streetLightIntensity,
  ) {
    val next = CityGeneratorConfig(
      heightScale = heightScale.coerceIn(0.4f, 2.2f),
      roadsEnabled = roadsEnabled,
      streetLightIntensity = streetLightIntensity.coerceIn(0.0f, 2.0f),
    )
    val needsRebuild = abs(next.heightScale - config.heightScale) > 0.01f
    val roadsChanged = next.roadsEnabled != config.roadsEnabled
    config = next
    if (needsRebuild) {
      rebuildGeometry()
    } else if (roadsChanged) {
      updateVisibility()
    }
    updateRoadUniforms()
  }

  fun setBuildingLighting(params: FloatArray) {
    if (params.size < 4) return
    System.arraycopy(params, 0, buildingLight, 0, 4)
    cityInstance?.setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
  }

  fun setStreetLightGlow(glow: Float) {
    streetGlow = glow.coerceAtLeast(0f)
    updateRoadUniforms()
  }

  fun setVisible(isVisible: Boolean) {
    visible = isVisible
    updateVisibility()
  }

  private fun updateVisibility() {
    val rm = engine.renderableManager
    if (cityEntity != 0) {
      val ri = rm.getInstance(cityEntity)
      if (ri != 0) rm.setLayerMask(ri, 0xff, if (visible) 1 else 0)
    }
    if (roadEntity != 0) {
      val ri = rm.getInstance(roadEntity)
      if (ri != 0) rm.setLayerMask(ri, 0xff, if (visible && config.roadsEnabled) 1 else 0)
    }
  }

  private fun updateRoadUniforms() {
    roadInstance?.setParameter("streetGlow", streetGlow * config.streetLightIntensity)
  }

  private fun ensureMaterials() {
    if (cityMaterial != null && roadMaterial != null) return
    MaterialBuilder.init()
    if (cityMaterial == null) {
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
      cityMaterial = mat
      cityInstance = mat.createInstance().apply {
        setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
      }
    }
    if (roadMaterial == null) {
      val pkg = MaterialBuilder().name("LumenCityRoads")
        .shading(MaterialBuilder.Shading.LIT)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.NONE)
        .require(MaterialBuilder.VertexAttribute.TANGENTS)
        .require(MaterialBuilder.VertexAttribute.UV0)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "streetGlow")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "lampSpacing")
        .material(CITY_ROAD_SHADER)
        .build(engine)
      check(pkg.isValid) { "Could not compile LumenCityRoads" }
      val payload = pkg.buffer
      val mat = Material.Builder().payload(payload, payload.remaining()).build(engine)
      roadMaterial = mat
      roadInstance = mat.createInstance().apply {
        setParameter("streetGlow", streetGlow * config.streetLightIntensity)
      }
    }
  }

  private fun destroyGeometryOnly() {
    if (cityEntity != 0) {
      scene.removeEntity(cityEntity)
      engine.destroyEntity(cityEntity)
      EntityManager.get().destroy(cityEntity)
      cityEntity = 0
    }
    cityVb?.let(engine::destroyVertexBuffer); cityVb = null
    cityIb?.let(engine::destroyIndexBuffer); cityIb = null

    if (roadEntity != 0) {
      scene.removeEntity(roadEntity)
      engine.destroyEntity(roadEntity)
      EntityManager.get().destroy(roadEntity)
      roadEntity = 0
    }
    roadVb?.let(engine::destroyVertexBuffer); roadVb = null
    roadIb?.let(engine::destroyIndexBuffer); roadIb = null
  }

  private fun rebuildGeometry() {
    destroyGeometryOnly()
    val startNs = System.nanoTime()
    val c = bounds.center
    val h = bounds.halfExtent
    val siteHalfX = max(h[0], 8f)
    val siteHalfZ = max(h[2], 8f)
    val siteSize = max(siteHalfX, siteHalfZ)
    val groundY = c[1] - h[1] - 0.005f

    val clearX = siteHalfX + max(siteHalfX * 0.55f, 36f)
    val clearZ = siteHalfZ + max(siteHalfZ * 0.55f, 36f)
    val outerRadius = max(siteSize * 5.0f, 2200f)

    val blockStep = (outerRadius / 34f).coerceIn(28f, 140f)
    val baseHeight = max(h[1] * 0.65f, blockStep * 0.90f) * config.heightScale
    val maxHeight = max(h[1] * 1.95f, baseHeight * 3.4f)
    val floorScale = (max(h[1] * 0.65f, blockStep * 0.90f) / 14f).coerceIn(3.2f, 12.0f)
    cityInstance?.setParameter("floorScale", floorScale)

    // Dynamic float/int accumulators so stepped skyscrapers & spires never overflow.
    var verts = FloatArray(16384 * 11)
    var indices = IntArray(24576)
    var vCount = 0
    var iCount = 0
    var bCount = 0

    val qPosX = floatArrayOf(0f, 0.70710677f, 0f, 0.70710677f)
    val qNegX = floatArrayOf(0f, -0.70710677f, 0f, 0.70710677f)
    val qPosZ = floatArrayOf(0f, 0f, 0f, 1f)
    val qNegZ = floatArrayOf(0f, 1f, 0f, 0f)
    val qPosY = floatArrayOf(-0.70710677f, 0f, 0f, 0.70710677f)

    fun pushVert(x: Float, y: Float, z: Float, q: FloatArray, r: Float, g: Float, b: Float, a: Float) {
      val off = vCount * 11
      if (off + 11 > verts.size) verts = verts.copyOf(verts.size * 2)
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
      if (iCount + 6 > indices.size) indices = indices.copyOf(indices.size * 2)
      indices[iCount++] = base; indices[iCount++] = base + 1; indices[iCount++] = base + 2
      indices[iCount++] = base; indices[iCount++] = base + 2; indices[iCount++] = base + 3
    }

    fun pushBox(
      cx: Float, y0: Float, cz: Float, hw: Float, hBox: Float, hd: Float,
      cr: Float, cg: Float, cb: Float, seedAlpha: Float,
    ) {
      val x0 = cx - hw; val x1 = cx + hw
      val z0 = cz - hd; val z1 = cz + hd
      val y1 = y0 + hBox
      pushQuad(x1, y0, z1, x1, y0, z0, x1, y1, z0, x1, y1, z1, qPosX, cr, cg, cb, seedAlpha)
      pushQuad(x0, y0, z0, x0, y0, z1, x0, y1, z1, x0, y1, z0, qNegX, cr, cg, cb, seedAlpha)
      pushQuad(x0, y0, z1, x1, y0, z1, x1, y1, z1, x0, y1, z1, qPosZ, cr, cg, cb, seedAlpha)
      pushQuad(x1, y0, z0, x0, y0, z0, x0, y1, z0, x1, y1, z0, qNegZ, cr, cg, cb, seedAlpha)
      pushQuad(x0, y1, z1, x1, y1, z1, x1, y1, z0, x0, y1, z0, qPosY, cr * 0.52f, cg * 0.52f, cb * 0.52f, seedAlpha)
    }

    fun hash2(ix: Int, iz: Int): Float {
      var n = ix * 374761393 + iz * 668265263
      n = (n xor (n ushr 13)) * 1274126177
      return ((n xor (n ushr 16)) ushr 1).toFloat() / Int.MAX_VALUE.toFloat()
    }

    val avenuePeriod = 6
    val gridHalf = (outerRadius / blockStep).toInt()
    val maxBuildings = 2200

    outer@ for (gz in -gridHalf..gridHalf) {
      for (gx in -gridHalf..gridHalf) {
        if (bCount >= maxBuildings) break@outer
        val rx = gx * blockStep
        val rz = gz * blockStep
        if (abs(rx) < clearX + blockStep * 0.45f && abs(rz) < clearZ + blockStep * 0.45f) continue
        val dist = sqrt(rx * rx + rz * rz)
        if (dist > outerRadius) continue

        // Reserve arterial magistral avenues (roads run along gx % 6 == 0 and gz % 6 == 0).
        if (abs(gx) % avenuePeriod == 0 || abs(gz) % avenuePeriod == 0) continue

        val h0 = hash2(gx, gz)
        val district = hash2(Math.floorDiv(gx, 4), Math.floorDiv(gz, 4))
        // Occasional dark park / low-density pockets for natural urban rhythm.
        if (h0 < (if (district < 0.25f) 0.34f else 0.12f)) continue

        val h1 = hash2(gx * 3 + 11, gz * 5 - 7)
        val h2 = hash2(gx * 7 - 3, gz * 2 + 19)
        val h3 = hash2(gx * 13 + 5, gz * 11 + 3)

        val jitterX = (h1 - 0.5f) * blockStep * 0.34f
        val jitterZ = (h2 - 0.5f) * blockStep * 0.34f
        val bx = c[0] + rx + jitterX
        val bz = c[2] + rz + jitterZ
        val bw = blockStep * (0.27f + 0.24f * h1) * 0.5f
        val bd = blockStep * (0.27f + 0.24f * h2) * 0.5f

        val radialFade = (1f - dist / outerRadius).coerceAtLeast(0f)
        // Downtown clusters (district > 0.65) spawn dramatic skyscrapers; outer zones stay mid/low-rise.
        val districtHeightBoost = if (district > 0.68f) 1.55f else if (district > 0.42f) 1.0f else 0.52f
        val landmarkSpike = if (district > 0.62f && h3 > 0.89f) 1.85f else if (h3 > 0.78f) 1.28f else 1.0f
        val bh = (baseHeight * (0.28f + 0.85f * h3) * (0.28f + 0.72f * radialFade) * districtHeightBoost * landmarkSpike)
          .coerceIn(blockStep * 0.22f * config.heightScale, maxHeight)

        val tone = 0.14f + 0.22f * h0
        val warm = (h1 - 0.5f) * 0.04f
        val cr = (tone + warm).coerceIn(0.07f, 0.44f)
        val cg = tone.coerceIn(0.07f, 0.44f)
        val cb = (tone - warm + 0.025f).coerceIn(0.08f, 0.48f)

        // Encode seed in [0.0..0.90]; reserve [0.95..1.0] for glowing red aviation beacons / spires.
        val seedAlpha = h3 * 0.88f

        // Base tower
        pushBox(bx, groundY, bz, bw, bh, bd, cr, cg, cb, seedAlpha)

        // Stepped architectural crown on taller skyscrapers (Manhattan / Asian metropolis silhouette).
        if (bh > baseHeight * 1.15f) {
          val tierH = bh * (0.16f + 0.14f * h2)
          pushBox(bx, groundY + bh, bz, bw * 0.72f, tierH, bd * 0.72f, cr * 1.08f, cg * 1.08f, cb * 1.12f, seedAlpha)
          // Landmark glowing spire + red aviation beacon on the tallest towers.
          if (bh > baseHeight * 1.85f && h3 > 0.86f) {
            val spireH = bh * 0.26f
            val sw = max(bw * 0.07f, 1.0f)
            pushBox(bx, groundY + bh + tierH, bz, sw, spireH, sw, 0.90f, 0.92f, 0.96f, 0.98f)
          }
        }
        bCount++
      }
    }

    if (bCount > 0) {
      val vFloatCount = vCount * 11
      val vBytes = ByteBuffer.allocateDirect(vFloatCount * 4).order(ByteOrder.nativeOrder())
      for (i in 0 until vFloatCount) vBytes.putFloat(verts[i])
      vBytes.flip()
      cityVb = VertexBuffer.Builder().bufferCount(1).vertexCount(vCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 44)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 44)
        .attribute(VertexBuffer.VertexAttribute.COLOR, 0, VertexBuffer.AttributeType.FLOAT4, 28, 44)
        .build(engine).also { it.setBufferAt(engine, 0, vBytes) }

      val iBytes = ByteBuffer.allocateDirect(iCount * 4).order(ByteOrder.nativeOrder())
      for (i in 0 until iCount) iBytes.putInt(indices[i])
      iBytes.flip()
      cityIb = IndexBuffer.Builder().indexCount(iCount).bufferType(IndexBuffer.Builder.IndexType.UINT)
        .build(engine).also { it.setBuffer(engine, iBytes) }

      cityEntity = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(Box(c[0], groundY + maxHeight * 0.6f, c[2], outerRadius, maxHeight * 0.7f, outerRadius))
        .culling(true)
        .fog(true)
        .priority(6)
        .layerMask(0xff, if (visible) 1 else 0)
        .castShadows(false)
        .receiveShadows(false)
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, cityVb!!, cityIb!!)
        .material(0, cityInstance!!)
        .build(engine, cityEntity)
      scene.addEntity(cityEntity)
    }

    // Build arterial magistral road network (1 draw call, zero cars, warm 2700K streetlamp pools).
    buildArterialRoads(c[0], groundY + 0.08f, c[2], clearX, clearZ, outerRadius, blockStep, avenuePeriod)

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "Generated metropolis: $bCount buildings (${iCount / 3} tris) + arterial roads in ${elapsedMs}ms",
    )
  }

  private fun buildArterialRoads(
    cx: Float,
    roadY: Float,
    cz: Float,
    clearX: Float,
    clearZ: Float,
    outerRadius: Float,
    blockStep: Float,
    avenuePeriod: Int,
  ) {
    val roadHalfW = (blockStep * 0.34f).coerceIn(7f, 28f)
    val lampSpacing = (blockStep * 0.65f).coerceIn(18f, 65f)
    roadInstance?.setParameter("lampSpacing", lampSpacing)

    var rVerts = FloatArray(1024 * 9) // pos(3) + tangents(4) + uv(2)
    var rIdx = IntArray(1536)
    var rvCount = 0
    var riCount = 0
    val qUp = floatArrayOf(-0.70710677f, 0f, 0f, 0.70710677f)

    fun pushRoadQuad(
      x0: Float, z0: Float, x1: Float, z1: Float,
      uLen: Float, isHorizontal: Boolean,
    ) {
      val base = rvCount
      if ((rvCount + 4) * 9 > rVerts.size) rVerts = rVerts.copyOf(rVerts.size * 2)
      if (riCount + 6 > rIdx.size) rIdx = rIdx.copyOf(rIdx.size * 2)

      fun v(x: Float, z: Float, u: Float, w: Float) {
        val o = rvCount * 9
        rVerts[o] = x; rVerts[o + 1] = roadY; rVerts[o + 2] = z
        rVerts[o + 3] = qUp[0]; rVerts[o + 4] = qUp[1]; rVerts[o + 5] = qUp[2]; rVerts[o + 6] = qUp[3]
        rVerts[o + 7] = u; rVerts[o + 8] = w
        rvCount++
      }

      if (isHorizontal) {
        // Road runs along X (u = distance along road, v = across road 0..1)
        v(x0, z1, 0f, 0f)
        v(x1, z1, uLen, 0f)
        v(x1, z0, uLen, 1f)
        v(x0, z0, 0f, 1f)
      } else {
        // Road runs along Z (u = distance along road, v = across road 0..1)
        v(x0, z1, uLen, 0f)
        v(x1, z1, uLen, 1f)
        v(x1, z0, 0f, 1f)
        v(x0, z0, 0f, 0f)
      }
      rIdx[riCount++] = base; rIdx[riCount++] = base + 1; rIdx[riCount++] = base + 2
      rIdx[riCount++] = base; rIdx[riCount++] = base + 2; rIdx[riCount++] = base + 3
    }

    val gridHalf = (outerRadius / blockStep).toInt()
    // East-West magistral avenues
    for (gz in -gridHalf..gridHalf step avenuePeriod) {
      val rz = gz * blockStep
      if (abs(rz) > outerRadius * 0.96f) continue
      val span = sqrt((outerRadius * outerRadius - rz * rz).coerceAtLeast(0f))
      val z0 = cz + rz - roadHalfW
      val z1 = cz + rz + roadHalfW
      if (abs(rz) < clearZ + roadHalfW) {
        // Split around active site footprint
        val leftLen = span - clearX
        if (leftLen > 10f) {
          pushRoadQuad(cx - span, z0, cx - clearX, z1, leftLen, isHorizontal = true)
          pushRoadQuad(cx + clearX, z0, cx + span, z1, leftLen, isHorizontal = true)
        }
      } else {
        pushRoadQuad(cx - span, z0, cx + span, z1, span * 2f, isHorizontal = true)
      }
    }
    // North-South magistral avenues
    for (gx in -gridHalf..gridHalf step avenuePeriod) {
      val rx = gx * blockStep
      if (abs(rx) > outerRadius * 0.96f) continue
      val span = sqrt((outerRadius * outerRadius - rx * rx).coerceAtLeast(0f))
      val x0 = cx + rx - roadHalfW
      val x1 = cx + rx + roadHalfW
      if (abs(rx) < clearX + roadHalfW) {
        val segLen = span - clearZ
        if (segLen > 10f) {
          pushRoadQuad(x0, cz - span, x1, cz - clearZ, segLen, isHorizontal = false)
          pushRoadQuad(x0, cz + clearZ, x1, cz + span, segLen, isHorizontal = false)
        }
      } else {
        pushRoadQuad(x0, cz - span, x1, cz + span, span * 2f, isHorizontal = false)
      }
    }
    if (rvCount == 0) return

    val vFloatCount = rvCount * 9
    val vBytes = ByteBuffer.allocateDirect(vFloatCount * 4).order(ByteOrder.nativeOrder())
    for (i in 0 until vFloatCount) vBytes.putFloat(rVerts[i])
    vBytes.flip()
    roadVb = VertexBuffer.Builder().bufferCount(1).vertexCount(rvCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 36)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 36)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, 36)
      .build(engine).also { it.setBufferAt(engine, 0, vBytes) }

    val iBytes = ByteBuffer.allocateDirect(riCount * 4).order(ByteOrder.nativeOrder())
    for (i in 0 until riCount) iBytes.putInt(rIdx[i])
    iBytes.flip()
    roadIb = IndexBuffer.Builder().indexCount(riCount).bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine).also { it.setBuffer(engine, iBytes) }

    roadEntity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(cx, roadY, cz, outerRadius, 1.0f, outerRadius))
      .culling(true)
      .fog(true)
      .layerMask(0xff, if (visible && config.roadsEnabled) 1 else 0)
      .castShadows(false)
      .receiveShadows(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, roadVb!!, roadIb!!)
      .material(0, roadInstance!!)
      .build(engine, roadEntity)
    scene.addEntity(roadEntity)
  }

  fun destroy() {
    destroyGeometryOnly()
    cityInstance?.let(engine::destroyMaterialInstance); cityInstance = null
    cityMaterial?.let(engine::destroyMaterial); cityMaterial = null
    roadInstance?.let(engine::destroyMaterialInstance); roadInstance = null
    roadMaterial?.let(engine::destroyMaterial); roadMaterial = null
  }
}

private const val BG_CITY_SHADER = OFFICE_LIGHT_SHADER + """
  float cityHash(highp float2 p) {
    highp float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
  }

  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    float4 col = getColor();
    highp float3 p = getUserWorldPosition();
    highp float3 n = abs(getWorldGeometricNormalVector());
    float3 base = col.rgb;

    // Landmark spire & red aviation beacon (encoded via col.a > 0.94).
    if (col.a > 0.94) {
      material.baseColor = float4(0.85, 0.88, 0.92, 1.0);
      material.roughness = 0.35;
      material.reflectance = 0.65;
      float nightGlow = materialParams.buildingLight.x;
      if (nightGlow > 0.01) {
        float stripe = fract(p.y / max(materialParams.floorScale * 1.4, 2.0));
        float3 beacon = stripe > 0.65 ? float3(1.0, 0.14, 0.08) : float3(0.95, 0.97, 1.0);
        material.emissive = float4(beacon * (nightGlow * 3.8), 0.0);
      }
      return;
    }

    float winMask = 0.0;
    highp float2 id = float2(0.0);
    if (n.y < 0.55) {
      highp float u = (n.x > n.z ? p.z : p.x) / materialParams.floorScale;
      highp float v = p.y / materialParams.floorScale;
      highp float2 uv = float2(u, v);
      highp float2 fw = fwidth(uv);
      float gridFade = 1.0 - smoothstep(0.22, 0.68, max(fw.x, fw.y));
      id = floor(uv);
      highp float2 f = fract(uv);
      float wx = smoothstep(0.12, 0.22, f.x) * (1.0 - smoothstep(0.78, 0.88, f.x));
      float wy = smoothstep(0.16, 0.26, f.y) * (1.0 - smoothstep(0.74, 0.84, f.y));
      winMask = wx * wy * gridFade;
      base = mix(col.rgb, float3(0.04, 0.07, 0.11), winMask);
    }
    material.baseColor = float4(base, 1.0);
    material.roughness = n.y > 0.55 ? 0.88 : mix(0.74, 0.14, winMask);
    material.reflectance = n.y > 0.55 ? 0.20 : mix(0.30, 0.78, winMask);

    if (materialParams.buildingLight.x > 0.01 && n.y < 0.55) {
      float4 lighting = materialParams.buildingLight;
      // 1. District activity map: bright downtown cores vs quieter dark neighborhoods.
      float district = 0.5 + 0.5 * sin(p.x * 0.0024 + sin(p.z * 0.0019)) * cos(p.z * 0.0021 - cos(p.x * 0.0017));
      float districtDensity = mix(0.10, 0.62, district * district);

      // 2. Continuous lit office floors (late-night corporate floors like Manhattan).
      float floorSeed = cityHash(float2(id.y, col.a * 137.0));
      float wholeFloor = step(1.0 - districtDensity * 0.34, floorSeed);

      // 3. Clustered multi-window office/apartment runs (3-5 windows lit in a row).
      float clusterSeed = cityHash(float2(floor(id.x * 0.25), id.y + col.a * 91.0));
      float clusterLit = step(1.0 - districtDensity * 0.55, clusterSeed);

      // 4. Individual room windows for organic variation.
      float roomSeed = cityHash(id + float2(col.a * 53.0, col.a * 29.0));
      float singleLit = step(1.0 - districtDensity * 0.45, roomSeed);

      float lit = max(wholeFloor, max(clusterLit * 0.85, singleLit * 0.72));
      float switchOn = smoothstep(roomSeed * 0.85, roomSeed * 0.85 + 0.12, lighting.w * 1.15);
      // Corporate floors lean cooler 4500K-5000K; residential clusters lean warmer 2700K-3200K.
      float colorSeed = wholeFloor > 0.5 ? fract(floorSeed * 7.3) * 0.35 + 0.65 : fract(clusterSeed * 13.7);
      float3 lightColor = officeLightColor(colorSeed, lighting.z * (wholeFloor > 0.5 ? 0.45 : 1.1));
      float intensity = (1.35 + 1.45 * wholeFloor + 0.55 * roomSeed) * lighting.x * switchOn;
      material.emissive = float4(lightColor * (lit * intensity * winMask), 0.0);
    }
  }
"""

private const val CITY_ROAD_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    highp float2 uv = getUV0(); // uv.x = meters along road, uv.y = 0..1 across road width
    float across = uv.y;
    float centerDist = abs(across - 0.5);

    // Dark matte asphalt + subtle dashed center lane markings.
    float3 asphalt = float3(0.038, 0.041, 0.046);
    float dash = step(0.45, fract(uv.x / 16.0));
    float centerLine = (1.0 - smoothstep(0.012, 0.024, centerDist)) * dash;
    float edgeLine = 1.0 - smoothstep(0.015, 0.030, min(across, 1.0 - across));
    float3 roadColor = mix(asphalt, float3(0.32, 0.30, 0.25), max(centerLine * 0.65, edgeLine * 0.35));

    material.baseColor = float4(roadColor, 1.0);
    material.roughness = 0.84;
    material.reflectance = 0.20;

    // Rhythmic warm 2700K sodium/LED streetlamp pools along both sides of magistral avenues.
    float glow = materialParams.streetGlow;
    if (glow > 0.01) {
      float spacing = max(materialParams.lampSpacing, 12.0);
      float alongCell = fract(uv.x / spacing) - 0.5;
      // Soft elliptical light pools spilling from both curbs onto the asphalt.
      float curbDist = min(abs(across - 0.14), abs(across - 0.86));
      float pool = exp(-(alongCell * alongCell * 11.5 + curbDist * curbDist * 16.0));
      float lampCore = exp(-(alongCell * alongCell * 95.0 + curbDist * curbDist * 140.0));
      // Continuous soft ambient glow along the arterial corridor so highways read from afar.
      float corridor = exp(-centerDist * centerDist * 4.5) * 0.22;
      float3 warmAmber = float3(1.0, 0.62, 0.22);
      float3 brightCore = float3(1.0, 0.88, 0.62);
      float3 emissive = warmAmber * (pool * 1.65 + corridor) + brightCore * (lampCore * 4.5);
      material.emissive = float4(emissive * glow, 0.0);
    }
  }
"""
