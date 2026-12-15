package com.example.viewer_flutter.renderer.shadows

import android.util.Log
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
import kotlin.math.max
import kotlin.math.min
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment

/**
 * Light-state-cached static shadow baker & floor contact shadow overlay.
 *
 * Rasterizes actual shadow-caster mesh triangles (falling back to world bounds
 * only if uncompressed buffers are unavailable) into a cached 512x512 soft
 * penumbra texture glued onto the room floor plane. Once baked for a given
 * [lightKey], camera pans/orbits/presentations reuse the cached shadow map at
 * 0 ms cost and only rebake when lighting changes or new lights are added.
 */
internal class VisualizationShadowCache(
  private val engine: Engine,
  private val scene: Scene,
) {
  private var entity: Int = 0
  private var vertexBuffer: VertexBuffer? = null
  private var indexBuffer: IndexBuffer? = null
  private var material: Material? = null
  private var materialInstance: MaterialInstance? = null
  private var shadowTexture: Texture? = null
  private var lastBakedKey: String = ""

  val isInstalled: Boolean
    get() = entity != 0

  fun invalidate() {
    lastBakedKey = ""
  }

  fun updateIfLightsChanged(
    asset: TexturedGltfAsset,
    bounds: Box,
    floorY: Float,
    sunDirection: FloatArray,
    lightKey: String,
    isExterior: Boolean,
  ) {
    // Exterior scenes already render full-world terrain & plaza shadows via VisualizationEnvironment.
    if (isExterior) {
      if (isInstalled) destroy()
      return
    }
    if (isInstalled && lightKey == lastBakedKey) return

    val t0 = System.nanoTime()
    bake(asset, bounds, floorY, sunDirection)
    lastBakedKey = lightKey
    val elapsedMs = (System.nanoTime() - t0) / 1_000_000L
    Log.i("LumenSample", "ShadowCache baked 512x512 static triangle shadows in ${elapsedMs}ms (key=$lightKey)")
  }

  private fun bake(
    asset: TexturedGltfAsset,
    bounds: Box,
    floorY: Float,
    sunDirection: FloatArray,
  ) {
    destroyEntitiesOnly()
    val half = bounds.halfExtent
    val maxXZ = max(half[0], half[2]).coerceAtLeast(1.0f)
    val groundY = floorY + 0.004f

    val pad = (maxXZ * 0.28f).coerceIn(0.6f, 3.0f)
    val minX = bounds.center[0] - half[0] - pad
    val maxX = bounds.center[0] + half[0] + pad
    val minZ = bounds.center[2] - half[2] - pad
    val maxZ = bounds.center[2] + half[2] + pad
    val spanX = (maxX - minX).coerceAtLeast(0.1f)
    val spanZ = (maxZ - minZ).coerceAtLeast(0.1f)

    val sunY = (-sunDirection[1]).coerceAtLeast(0.24f)
    val slopeX = sunDirection[0] / sunY
    val slopeZ = sunDirection[2] / sunY

    val texSize = 512
    val grid = FloatArray(texSize * texSize)
    val indirectGrid = FloatArray(texSize * texSize)
    val manager = engine.renderableManager
    val tm = engine.transformManager
    val layout = asset.materialsLayout
    val filamentAsset = asset.filamentAsset
    val localBox = Box()
    val xform = FloatArray(16)

    fun toGridX(wx: Float): Float = ((wx - minX) / spanX) * (texSize - 1)
    fun toGridZ(wz: Float): Float = ((wz - minZ) / spanZ) * (texSize - 1)

    fun stampPoint(target: FloatArray, gx: Float, gz: Float, value: Float) {
      val ix = gx.toInt()
      val iz = gz.toInt()
      if (ix in 0 until texSize && iz in 0 until texSize) {
        val idx = iz * texSize + ix
        if (value > target[idx]) target[idx] = value
      }
    }

    fun projectPoint(px: Float, py: Float, pz: Float): Pair<Float, Float> {
      val dz = (py - groundY).coerceAtLeast(0f)
      return toGridX(px + dz * slopeX) to toGridZ(pz + dz * slopeZ)
    }

    fun rasterTriangle(
      target: FloatArray,
      x0: Float, z0: Float,
      x1: Float, z1: Float,
      x2: Float, z2: Float,
      opacity: Float,
    ) {
      val minIx = max(0, floorInt(min(x0, min(x1, x2))))
      val maxIx = min(texSize - 1, ceilInt(max(x0, max(x1, x2))))
      val minIz = max(0, floorInt(min(z0, min(z1, z2))))
      val maxIz = min(texSize - 1, ceilInt(max(z0, max(z1, z2))))
      if (minIx > maxIx || minIz > maxIz) return
      // Tiny sub-pixel triangle fast path
      if (maxIx - minIx <= 1 && maxIz - minIz <= 1) {
        stampPoint(target, (minIx + maxIx) * 0.5f, (minIz + maxIz) * 0.5f, opacity)
        return
      }
      // Large mesh bounding area clamp so single ceilings/walls can't stall CPU
      if ((maxIx - minIx) * (maxIz - minIz) > 25_000) return

      val e0x = x1 - x0; val e0z = z1 - z0
      val e1x = x2 - x1; val e1z = z2 - z1
      val e2x = x0 - x2; val e2z = z0 - z2
      val area = e0x * (z2 - z0) - e0z * (x2 - x0)
      if (kotlin.math.abs(area) < 0.05f) return
      val sign = if (area > 0f) 1f else -1f

      for (iz in minIz..maxIz) {
        val pz = iz + 0.5f
        val row = iz * texSize
        for (ix in minIx..maxIx) {
          val px = ix + 0.5f
          val w0 = (e0x * (pz - z0) - e0z * (px - x0)) * sign
          val w1 = (e1x * (pz - z1) - e1z * (px - x1)) * sign
          val w2 = (e2x * (pz - z2) - e2z * (px - x2)) * sign
          if (w0 >= -0.25f && w1 >= -0.25f && w2 >= -0.25f) {
            if (opacity > target[row + ix]) target[row + ix] = opacity
          }
        }
      }
    }

    for (ent in asset.renderableEntities) {
      val rInstance = manager.getInstance(ent)
      if (rInstance == 0 || !manager.isShadowCaster(rInstance)) continue
      val eName = asset.nameOf(ent).lowercase()
      if (eName == "floor" || eName.contains("ceiling") || eName.contains("main room")) continue

      manager.getAxisAlignedBoundingBox(rInstance, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent

      val tInstance = tm.getInstance(ent)
      if (tInstance != 0) {
        tm.getWorldTransform(tInstance, xform)
      } else {
        xform.fill(0f)
        xform[0] = 1f; xform[5] = 1f; xform[10] = 1f; xform[15] = 1f
      }

      var wMinX = Float.POSITIVE_INFINITY
      var wMinY = Float.POSITIVE_INFINITY
      var wMinZ = Float.POSITIVE_INFINITY
      var wMaxX = Float.NEGATIVE_INFINITY
      var wMaxY = Float.NEGATIVE_INFINITY
      var wMaxZ = Float.NEGATIVE_INFINITY
      for (sx in -1..1 step 2) {
        for (sy in -1..1 step 2) {
          for (sz in -1..1 step 2) {
            val lx = lc[0] + lh[0] * sx
            val ly = lc[1] + lh[1] * sy
            val lz = lc[2] + lh[2] * sz
            val wx = xform[0] * lx + xform[4] * ly + xform[8] * lz + xform[12]
            val wy = xform[1] * lx + xform[5] * ly + xform[9] * lz + xform[13]
            val wz = xform[2] * lx + xform[6] * ly + xform[10] * lz + xform[14]
            if (wx < wMinX) wMinX = wx
            if (wy < wMinY) wMinY = wy
            if (wz < wMinZ) wMinZ = wz
            if (wx > wMaxX) wMaxX = wx
            if (wy > wMaxY) wMaxY = wy
            if (wz > wMaxZ) wMaxZ = wz
          }
        }
      }

      if (wMaxY <= groundY + 0.02f) continue
      if (wMinY <= groundY + 0.05f && (wMaxY - wMinY) < half[1] * 0.08f) continue
      // Skip overhead ceiling fixtures far above eye level that aren't structural columns
      if (wMinY > groundY + half[1] * 1.65f) continue

      val primCount = manager.getPrimitiveCount(rInstance)
      val matNames = List(primCount) { manager.getMaterialInstanceAt(rInstance, it).name.orEmpty() }
      val slots = layout?.primitives(filamentAsset.getName(ent).orEmpty(), matNames)
      var usedTriangles = false

      if (layout != null && slots != null) {
        for (pIndex in 0 until primCount) {
          val prim = slots.getOrNull(pIndex) ?: continue
          if (prim.positions == null) continue
          usedTriangles = true
          layout.forEachShadowTriangle(prim, maxTriangles = 1800) { ax, ay, az, bx, by, bz, cx, cy, cz ->
            val wax = xform[0] * ax + xform[4] * ay + xform[8] * az + xform[12]
            val way = xform[1] * ax + xform[5] * ay + xform[9] * az + xform[13]
            val waz = xform[2] * ax + xform[6] * ay + xform[10] * az + xform[14]
            val wbx = xform[0] * bx + xform[4] * by + xform[8] * bz + xform[12]
            val wby = xform[1] * bx + xform[5] * by + xform[9] * bz + xform[13]
            val wbz = xform[2] * bx + xform[6] * by + xform[10] * bz + xform[14]
            val wcx = xform[0] * cx + xform[4] * cy + xform[8] * cz + xform[12]
            val wcy = xform[1] * cx + xform[5] * cy + xform[9] * cz + xform[13]
            val wcz = xform[2] * cx + xform[6] * cy + xform[10] * cz + xform[14]
            if (max(way, max(wby, wcy)) <= groundY + 0.015f) return@forEachShadowTriangle
            val (px0, pz0) = projectPoint(wax, way, waz)
            val (px1, pz1) = projectPoint(wbx, wby, wbz)
            val (px2, pz2) = projectPoint(wcx, wcy, wcz)
            rasterTriangle(grid, px0, pz0, px1, pz1, px2, pz2, 0.24f)
            // Subtle close-to-floor contact AO footprint directly beneath low base geometry
            if (min(way, min(wby, wcy)) <= groundY + 0.22f) {
              rasterTriangle(
                grid,
                toGridX(wax), toGridZ(waz),
                toGridX(wbx), toGridZ(wbz),
                toGridX(wcx), toGridZ(wcz),
                0.20f,
              )
            }
            // Indirect canopy shadow occlusion straight beneath furniture (0..1.15m above floor)
            val avgY = (way + wby + wcy) / 3f
            if (avgY in groundY..(groundY + 1.15f)) {
              val canopyWeight = ((1f - (avgY - groundY) / 1.15f).coerceIn(0.15f, 1.0f)) * 0.36f
              rasterTriangle(
                indirectGrid,
                toGridX(wax), toGridZ(waz),
                toGridX(wbx), toGridZ(wbz),
                toGridX(wcx), toGridZ(wcz),
                canopyWeight,
              )
            }
          }
        }
      }

      if (!usedTriangles) {
        val dzTop = (wMaxY - groundY).coerceAtLeast(0f)
        val dzBot = (wMinY - groundY).coerceAtLeast(0f)
        val sMinX = min(wMinX + dzBot * slopeX, wMinX + dzTop * slopeX)
        val sMaxX = max(wMaxX + dzBot * slopeX, wMaxX + dzTop * slopeX)
        val sMinZ = min(wMinZ + dzBot * slopeZ, wMinZ + dzTop * slopeZ)
        val sMaxZ = max(wMaxZ + dzBot * slopeZ, wMaxZ + dzTop * slopeZ)
        val ix0 = toGridX(sMinX).toInt().coerceIn(0, texSize - 1)
        val ix1 = toGridX(sMaxX).toInt().coerceIn(0, texSize - 1)
        val iz0 = toGridZ(sMinZ).toInt().coerceIn(0, texSize - 1)
        val iz1 = toGridZ(sMaxZ).toInt().coerceIn(0, texSize - 1)
        for (pz in iz0..iz1) {
          val row = pz * texSize
          for (px in ix0..ix1) {
            if (0.22f > grid[row + px]) grid[row + px] = 0.22f
          }
        }
        if (wMinY <= groundY + 1.15f) {
          val gx0 = toGridX(wMinX).toInt().coerceIn(0, texSize - 1)
          val gx1 = toGridX(wMaxX).toInt().coerceIn(0, texSize - 1)
          val gz0 = toGridZ(wMinZ).toInt().coerceIn(0, texSize - 1)
          val gz1 = toGridZ(wMaxZ).toInt().coerceIn(0, texSize - 1)
          for (pz in gz0..gz1) {
            val row = pz * texSize
            for (px in gx0..gx1) {
              if (0.28f > indirectGrid[row + px]) indirectGrid[row + px] = 0.28f
            }
          }
        }
      }
    }

    val tmp = FloatArray(texSize * texSize)
    fun blur(target: FloatArray, radius: Int) {
      val invWindow = 1f / (radius * 2 + 1)
      for (pass in 0 until 2) {
        for (z in 0 until texSize) {
          val row = z * texSize
          for (x in 0 until texSize) {
            var sum = 0f
            for (dx in -radius..radius) {
              val sx = (x + dx).coerceIn(0, texSize - 1)
              sum += target[row + sx]
            }
            tmp[row + x] = sum * invWindow
          }
        }
        for (z in 0 until texSize) {
          val row = z * texSize
          for (x in 0 until texSize) {
            var sum = 0f
            for (dz in -radius..radius) {
              val sz = (z + dz).coerceIn(0, texSize - 1)
              sum += tmp[sz * texSize + x]
            }
            target[row + x] = sum * invWindow
          }
        }
      }
    }
    blur(grid, radius = 2)
    blur(indirectGrid, radius = 6)

    val pixelBytes = ByteBuffer.allocateDirect(texSize * texSize * 4).order(ByteOrder.nativeOrder())
    val edgeMargin = (texSize * 0.08f).coerceAtLeast(1f)
    for (z in 0 until texSize) {
      val vz = min(z.toFloat(), (texSize - 1 - z).toFloat())
      val fz = (vz / edgeMargin).coerceIn(0f, 1f)
      for (x in 0 until texSize) {
        val vx = min(x.toFloat(), (texSize - 1 - x).toFloat())
        val fx = (vx / edgeMargin).coerceIn(0f, 1f)
        val idx = z * texSize + x
        val combined = grid[idx] * 0.65f + indirectGrid[idx] * 0.78f
        val aNorm = (combined * fz * fx).coerceIn(0f, 0.56f)
        val alpha = (aNorm * 255f).toInt().coerceIn(0, 145)
        // Premultiplied subtle cool-neutral indirect shadow tint
        val r = (12f * aNorm).toInt().coerceIn(0, 255)
        val g = (14f * aNorm).toInt().coerceIn(0, 255)
        val b = (18f * aNorm).toInt().coerceIn(0, 255)
        pixelBytes.put(r.toByte())
        pixelBytes.put(g.toByte())
        pixelBytes.put(b.toByte())
        pixelBytes.put(alpha.toByte())
      }
    }
    pixelBytes.flip()

    val tex = Texture.Builder()
      .width(texSize)
      .height(texSize)
      .levels(1)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .format(Texture.InternalFormat.RGBA8)
      .build(engine)
    tex.setImage(
      engine,
      0,
      Texture.PixelBufferDescriptor(pixelBytes, Texture.Format.RGBA, Texture.Type.UBYTE),
    )
    shadowTexture = tex

    if (material == null) {
      MaterialBuilder.init()
      val pkg = MaterialBuilder()
        .name("LumenCachedShadowQuad")
        .shading(MaterialBuilder.Shading.UNLIT)
        .blending(MaterialBuilder.BlendingMode.TRANSPARENT)
        .culling(MaterialBuilder.CullingMode.NONE)
        .doubleSided(true)
        .depthWrite(false)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .platform(MaterialBuilder.Platform.MOBILE)
        .optimization(MaterialBuilder.Optimization.NONE)
        .require(MaterialBuilder.VertexAttribute.UV0)
        .samplerParameter(
          MaterialBuilder.SamplerType.SAMPLER_2D,
          MaterialBuilder.SamplerFormat.FLOAT,
          MaterialBuilder.ParameterPrecision.DEFAULT,
          "shadowMap",
        )
        .material(
          """
          void material(inout MaterialInputs material) {
              prepareMaterial(material);
              material.baseColor = texture(materialParams_shadowMap, getUV0());
          }
          """.trimIndent(),
        )
        .build(engine.activeFeatureLevel)
      pkg.buffer.rewind()
      val mat = Material.Builder().payload(pkg.buffer, pkg.buffer.remaining()).build(engine)
      material = mat
      materialInstance = mat.createInstance()
    }
    val sampler = TextureSampler(
      TextureSampler.MinFilter.LINEAR,
      TextureSampler.MagFilter.LINEAR,
      TextureSampler.WrapMode.CLAMP_TO_EDGE,
    ).apply { anisotropy = 1f }
    materialInstance?.setParameter("shadowMap", tex, sampler)

    val vbData = ByteBuffer.allocateDirect(4 * 20).order(ByteOrder.nativeOrder())
    fun putVert(x: Float, y: Float, z: Float, u: Float, v: Float) {
      vbData.putFloat(x); vbData.putFloat(y); vbData.putFloat(z)
      vbData.putFloat(u); vbData.putFloat(v)
    }
    putVert(minX, groundY, minZ, 0f, 0f)
    putVert(maxX, groundY, minZ, 1f, 0f)
    putVert(maxX, groundY, maxZ, 1f, 1f)
    putVert(minX, groundY, maxZ, 0f, 1f)
    vbData.flip()

    val vb = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vbData) }
    vertexBuffer = vb

    val ibData = ByteBuffer.allocateDirect(6 * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    ibData.put(0); ibData.put(2); ibData.put(1)
    ibData.put(0); ibData.put(3); ibData.put(2)
    ibData.flip()

    val ib = IndexBuffer.Builder()
      .indexCount(6)
      .bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine)
      .also { it.setBuffer(engine, ibData) }
    indexBuffer = ib

    val e = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(bounds.center[0], groundY, bounds.center[2], spanX * 0.5f, 0.05f, spanZ * 0.5f))
      .culling(true)
      .castShadows(false)
      .receiveShadows(false)
      .priority(2)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib, 0, 6)
      .material(0, materialInstance!!)
      .build(engine, e)
    scene.addEntity(e)
    entity = e
  }

  private fun floorInt(v: Float): Int = kotlin.math.floor(v).toInt()
  private fun ceilInt(v: Float): Int = kotlin.math.ceil(v).toInt()

  private fun destroyEntitiesOnly() {
    if (entity != 0) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      entity = 0
    }
    vertexBuffer?.let { engine.destroyVertexBuffer(it) }
    vertexBuffer = null
    indexBuffer?.let { engine.destroyIndexBuffer(it) }
    indexBuffer = null
    shadowTexture?.let { engine.destroyTexture(it) }
    shadowTexture = null
  }

  fun destroy() {
    destroyEntitiesOnly()
    materialInstance?.let { engine.destroyMaterialInstance(it) }
    materialInstance = null
    material?.let { engine.destroyMaterial(it) }
    material = null
    lastBakedKey = ""
  }
}
