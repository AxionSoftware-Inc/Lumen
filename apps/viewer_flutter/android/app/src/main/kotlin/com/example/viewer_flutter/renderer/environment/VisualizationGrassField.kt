package com.example.viewer_flutter.renderer.environment

import android.util.Log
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
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * Camera-following GPU-wrapped 3D grass meadow (1 single draw call, zero CPU updates per blade).
 *
 * Tuft centers wrap seamlessly around the camera in fixed world space inside `materialVertex`,
 * matching `GROUND_SHADER` footprints/roads/basement cutouts pixel-for-pixel and swaying with
 * the unified `WindController` gust waves.
 */
internal class VisualizationGrassField(
  private val engine: Engine,
  private val scene: Scene,
  private val center: FloatArray,
  private val half: FloatArray,
  private val groundY: Float,
  private val roadEdge: Float,
  private val hasBasement: Boolean,
  private val baseCutoutRect: GroundLevelDetector.CutoutRect?,
) {
  private var entity: Int = 0
  private var vb: VertexBuffer? = null
  private var ib: IndexBuffer? = null
  private var material: Material? = null
  private var instance: MaterialInstance? = null

  private var grassEnabled = true
  private var density = 0.72f
  private var heightScale = 1.0f
  private var dryness = 0.20f
  private var surfaceMode = 0f // 0 = site, 1 = grass, 2 = sand
  private var visibleByOccupancy = true

  fun load() {
    val startNs = System.nanoTime()
    MaterialBuilder.init()

    val mat = checkNotNull(
      LumenMaterialCache.getOrCompile(engine, "LumenGrassField3D", GRASS_SIG) { fl ->
        MaterialBuilder().name("LumenGrassField3D")
          .shading(MaterialBuilder.Shading.LIT)
          .doubleSided(true)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .require(MaterialBuilder.VertexAttribute.UV0)
          .require(MaterialBuilder.VertexAttribute.COLOR)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassField")     // (R, camX, camZ, groundY)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassOrigin")    // (centerX, centerZ, roadEdge, surface)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassFootprint") // (halfX+apron, halfZ+apron, cutoutEnabled, 0)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassCutout")    // (minX, minZ, maxX, maxZ)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassParams")    // (density, heightScale, dryness, 0)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windParams")     // (dirX, dirZ, strength, phase)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "seasonRoot")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "seasonTip")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT, "seasonFrost")
          .materialVertex(GRASS_VERTEX_SHADER)
          .material(GRASS_FRAGMENT_SHADER)
          .build(fl)
      },
    ) { "Could not compile LumenGrassField3D" }
    material = mat

    val inst = mat.createInstance().apply {
      setParameter("grassField", FIELD_RADIUS, center[0], center[2], groundY)
      setParameter("grassOrigin", center[0], center[2], roadEdge, surfaceMode)
      setParameter("grassFootprint", half[0] + 0.96f, half[2] + 0.96f, if (hasBasement && baseCutoutRect != null) 1f else 0f, 0f)
      val r = baseCutoutRect
      if (hasBasement && r != null) {
        setParameter("grassCutout", r.minX - center[0], r.minZ - center[2], r.maxX - center[0], r.maxZ - center[2])
      } else {
        setParameter("grassCutout", 0f, 0f, 0f, 0f)
      }
      setParameter("grassParams", density, heightScale, dryness, 0f)
      setParameter("windParams", 0.67f, 0.74f, 0.38f, 0f)
      setParameter("seasonRoot", 0.018f, 0.036f, 0.012f)
      setParameter("seasonTip", 0.095f, 0.195f, 0.044f)
      setParameter("seasonFrost", 0f)
    }
    instance = inst

    // Plush velvet-dense meadow carpet: ~35,280 slender curved 3D blades in 1 single draw call.
    val grid = 84
    val step = (FIELD_RADIUS * 2f) / grid
    val bladesPerTuft = 5
    val vertsPerBlade = 5 // baseL, baseR, midL, midR, tip
    val trisPerBlade = 3
    val tuftCount = grid * grid
    val totalVerts = tuftCount * bladesPerTuft * vertsPerBlade
    val totalIndices = tuftCount * bladesPerTuft * trisPerBlade * 3

    // Layout: POSITION(3) + TANGENTS(4) + UV0(2 tuftCenterXZ) + COLOR(4 hFrac,seed,shade,dryMix) = 13 floats = 52 bytes
    val stride = 52
    val vBuf = ByteBuffer.allocateDirect(totalVerts * stride).order(ByteOrder.nativeOrder())
    val iBuf = ByteBuffer.allocateDirect(totalIndices * 4).order(ByteOrder.nativeOrder())
    val rng = Random(20261222)

    var vIdx = 0
    fun putVertex(
      ox: Float, oy: Float, oz: Float,
      nx: Float, ny: Float, nz: Float,
      tuftX: Float, tuftZ: Float,
      hFrac: Float, seed: Float, shade: Float, dryMix: Float,
    ) {
      val len = sqrt(nx * nx + ny * ny + nz * nz).coerceAtLeast(1e-5f)
      val nnx = nx / len; val nny = ny / len; val nnz = nz / len
      val w = sqrt(((1f + nnz) * 0.5f).coerceAtLeast(0f))
      val tx = if (w < 1e-4f) 1f else -nny / (2f * w)
      val ty = if (w < 1e-4f) 0f else nnx / (2f * w)
      vBuf.putFloat(ox); vBuf.putFloat(oy); vBuf.putFloat(oz)
      vBuf.putFloat(tx); vBuf.putFloat(ty); vBuf.putFloat(0f); vBuf.putFloat(w)
      vBuf.putFloat(tuftX); vBuf.putFloat(tuftZ)
      vBuf.putFloat(hFrac); vBuf.putFloat(seed); vBuf.putFloat(shade); vBuf.putFloat(dryMix)
    }

    for (gz in 0 until grid) {
      for (gx in 0 until grid) {
        val tuftX = -FIELD_RADIUS + (gx + rng.nextFloat()) * step
        val tuftZ = -FIELD_RADIUS + (gz + rng.nextFloat()) * step
        val tuftSeed = rng.nextFloat()
        val tuftHeight = 0.16f + rng.nextFloat() * 0.19f
        val tuftDry = rng.nextFloat()
        val baseYaw = rng.nextFloat() * (2f * PI.toFloat())

        for (b in 0 until bladesPerTuft) {
          val yaw = baseYaw + b * (2f * PI.toFloat() / bladesPerTuft) + (rng.nextFloat() - 0.5f) * 0.65f
          val sx = cos(yaw)
          val sz = sin(yaw)
          val fx = -sz
          val fz = sx
          val fanDist = 0.035f + rng.nextFloat() * 0.095f
          val cx = fx * fanDist
          val cz = fz * fanDist

          val h = tuftHeight * (0.76f + rng.nextFloat() * 0.44f)
          val halfW = 0.017f + rng.nextFloat() * 0.011f
          val lean = (0.045f + rng.nextFloat() * 0.095f) * (h / 0.24f)
          val shade = 0.78f + rng.nextFloat() * 0.38f
          val nx = fx * 0.42f
          val nz = fz * 0.42f

          val baseIdx = vIdx
          putVertex(cx - sx * halfW, 0f, cz - sz * halfW, nx, 0.90f, nz, tuftX, tuftZ, 0f, tuftSeed, shade, tuftDry)
          putVertex(cx + sx * halfW, 0f, cz + sz * halfW, nx, 0.90f, nz, tuftX, tuftZ, 0f, tuftSeed, shade, tuftDry)
          val midW = halfW * 0.62f
          val midLean = lean * 0.34f
          putVertex(cx + fx * midLean - sx * midW, h * 0.54f, cz + fz * midLean - sz * midW, nx, 0.92f, nz, tuftX, tuftZ, 0.54f, tuftSeed, shade, tuftDry)
          putVertex(cx + fx * midLean + sx * midW, h * 0.54f, cz + fz * midLean + sz * midW, nx, 0.92f, nz, tuftX, tuftZ, 0.54f, tuftSeed, shade, tuftDry)
          putVertex(cx + fx * lean, h, cz + fz * lean, nx, 0.95f, nz, tuftX, tuftZ, 1.0f, tuftSeed, shade, tuftDry)
          vIdx += 5

          // 3 triangles forming a smooth tapered curved blade ribbon.
          iBuf.putInt(baseIdx); iBuf.putInt(baseIdx + 1); iBuf.putInt(baseIdx + 3)
          iBuf.putInt(baseIdx); iBuf.putInt(baseIdx + 3); iBuf.putInt(baseIdx + 2)
          iBuf.putInt(baseIdx + 2); iBuf.putInt(baseIdx + 3); iBuf.putInt(baseIdx + 4)
        }
      }
    }
    vBuf.flip()
    iBuf.flip()

    vb = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(totalVerts)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, stride)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, stride)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, stride)
      .attribute(VertexBuffer.VertexAttribute.COLOR, 0, VertexBuffer.AttributeType.FLOAT4, 36, stride)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vBuf) }

    ib = IndexBuffer.Builder()
      .indexCount(totalIndices)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
      .also { it.setBuffer(engine, iBuf) }

    entity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(center[0], groundY, center[2], 5000f, 10f, 5000f))
      .culling(false) // Wrapped around camera in vertex shader; never frustum-cull.
      .castShadows(false)
      .receiveShadows(true)
      .fog(true)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb!!, ib!!)
      .material(0, inst)
      .build(engine, entity)
    scene.addEntity(entity)
    syncVisibility()

    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i("LumenSample", "GPU wrapped 3D grass ready: ${tuftCount * bladesPerTuft} curved blades (${totalIndices / 3} tris, 1 draw call) in ${ms}ms")
  }

  fun updateCamera(camX: Double, camZ: Double) {
    instance?.setParameter("grassField", FIELD_RADIUS, camX.toFloat(), camZ.toFloat(), groundY)
  }

  fun setWind(wind: WindController.Snapshot) {
    instance?.setParameter("windParams", wind.dirX, wind.dirZ, wind.effectiveStrength, wind.phase)
  }

  fun setSurface(surface: String) {
    surfaceMode = when (surface) {
      "grass" -> 1f
      "sand" -> 2f
      "plaza" -> 3f
      else -> 0f
    }
    instance?.setParameter("grassOrigin", center[0], center[2], roadEdge, surfaceMode)
    syncVisibility()
  }

  fun setCutoutOffset(offsetX: Float, offsetZ: Float) {
    val r = baseCutoutRect ?: return
    if (!hasBasement) return
    instance?.setParameter(
      "grassCutout",
      r.minX - center[0] + offsetX,
      r.minZ - center[2] + offsetZ,
      r.maxX - center[0] + offsetX,
      r.maxZ - center[2] + offsetZ,
    )
  }

  fun configure(enabled: Boolean?, density: Float?, heightScale: Float?, dryness: Float?) {
    if (enabled != null) grassEnabled = enabled
    if (density != null && density.isFinite()) this.density = density.coerceIn(0f, 1f)
    if (heightScale != null && heightScale.isFinite()) this.heightScale = heightScale.coerceIn(0.35f, 2.4f)
    if (dryness != null && dryness.isFinite()) this.dryness = dryness.coerceIn(0f, 1f)
    instance?.setParameter("grassParams", this.density, this.heightScale, this.dryness, 0f)
    syncVisibility()
  }

  fun setSeason(season: String) {
    when (season) {
      "spring" -> {
        instance?.setParameter("seasonRoot", 0.022f, 0.046f, 0.014f)
        instance?.setParameter("seasonTip", 0.125f, 0.268f, 0.048f)
        instance?.setParameter("seasonFrost", 0f)
      }
      "autumn" -> {
        instance?.setParameter("seasonRoot", 0.050f, 0.038f, 0.015f)
        instance?.setParameter("seasonTip", 0.265f, 0.168f, 0.042f)
        instance?.setParameter("seasonFrost", 0f)
      }
      "winter" -> {
        instance?.setParameter("seasonRoot", 0.042f, 0.048f, 0.048f)
        instance?.setParameter("seasonTip", 0.168f, 0.184f, 0.182f)
        instance?.setParameter("seasonFrost", 0.65f)
      }
      else -> {
        instance?.setParameter("seasonRoot", 0.018f, 0.036f, 0.012f)
        instance?.setParameter("seasonTip", 0.095f, 0.195f, 0.044f)
        instance?.setParameter("seasonFrost", 0f)
      }
    }
  }

  fun setVisible(visible: Boolean) {
    visibleByOccupancy = visible
    syncVisibility()
  }

  private fun syncVisibility() {
    if (entity == 0) return
    val show = visibleByOccupancy && grassEnabled && density > 0.01f && (surfaceMode < 0.5f || surfaceMode in 0.5f..1.5f)
    val rm = engine.renderableManager
    val inst = rm.getInstance(entity)
    if (inst != 0) rm.setLayerMask(inst, 0xff, if (show) 1 else 0)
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

  companion object {
    private const val FIELD_RADIUS = 14.5f

    private const val GRASS_VERTEX_SHADER = """
      void materialVertex(inout MaterialVertexInputs material) {
        highp float R = materialParams.grassField.x;
        highp float span = R * 2.0;
        highp float2 cam = materialParams.grassField.yz;
        highp float groundY = materialParams.grassField.w;

        // Filament's material.worldPosition is camera-relative; compute exact world origin offset.
        highp float3 worldOrigin = (getWorldFromModelMatrix() * float4(0.0, 0.0, 0.0, 1.0)).xyz;
        highp float3 localPos = getPosition().xyz;

        highp float2 tuft = material.uv0;
        // Seamless world-space wrapping around the camera (never slides, zero torn blades).
        highp float2 wrapped = cam + (mod(tuft - cam + R, span) - R);
        highp float2 p = wrapped - materialParams.grassOrigin.xy;

        float hFrac = material.color.r;
        float seed = material.color.g;
        float density = materialParams.grassParams.x;
        float heightScale = materialParams.grassParams.y;
        float surface = materialParams.grassOrigin.w;

        float visible = seed <= density ? 1.0 : 0.0;
        // Exclude building footprint + paved apron.
        highp float2 fp = materialParams.grassFootprint.xy;
        if (abs(p.x) < fp.x && abs(p.y) < fp.y) visible = 0.0;
        // Exclude basement cutout hole.
        if (materialParams.grassFootprint.z > 0.5 &&
            p.x > materialParams.grassCutout.x && p.x < materialParams.grassCutout.z &&
            p.y > materialParams.grassCutout.y && p.y < materialParams.grassCutout.w) {
          visible = 0.0;
        }
        // In 'site' mode, exclude sidewalk, asphalt road, and entry walkway so grass grows ONLY on lawns.
        if (surface < 0.5) {
          highp float road = p.y - materialParams.grassOrigin.z;
          if (road > -1.95 && road < 6.35) visible = 0.0;
          if (abs(p.x) < 1.15 && p.y >= 0.0 && road < 0.0) visible = 0.0;
        }

        // Smooth radial fade near the edge of the camera ring (zero pop-in).
        float dist = length(wrapped - cam);
        float radial = 1.0 - smoothstep(R * 0.55, R * 0.96, dist);
        float hMul = visible * radial * heightScale;

        if (hMul <= 0.005) {
          material.worldPosition = float4(worldOrigin + float3(wrapped.x, groundY - 0.15, wrapped.y), 1.0);
          return;
        }

        highp float2 windDir = materialParams.windParams.xy;
        highp float2 windPerp = float2(-windDir.y, windDir.x);
        float windStr = materialParams.windParams.z;
        highp float phase = materialParams.windParams.w;

        // Rolling wind gust wave matching trees & water.
        float gust = sin(dot(wrapped, windDir) * 0.19 - phase * 1.45) * 0.58
                   + sin(dot(wrapped, windPerp) * 0.13 - phase * 0.87) * 0.28
                   + sin(wrapped.x * 0.85 + wrapped.y * 0.72 + phase * 2.9) * 0.14;
        float bendAmt = hFrac * hFrac;
        float sway = (0.30 + 0.70 * gust) * windStr * 0.20 * bendAmt * hMul;
        float flutter = sin(wrapped.x * 4.2 + wrapped.y * 3.7 + phase * 4.1) * windStr * 0.025 * bendAmt * hMul;

        float bladeY = localPos.y * hMul;
        highp float3 absWorld = float3(
          wrapped.x + localPos.x + windDir.x * sway + windPerp.x * flutter,
          groundY + bladeY - abs(sway) * 0.16,
          wrapped.y + localPos.z + windDir.y * sway + windPerp.y * flutter
        );
        material.worldPosition = float4(worldOrigin + absWorld, 1.0);
      }
    """

    private const val GRASS_FRAGMENT_SHADER = """
      void material(inout MaterialInputs material) {
        prepareMaterial(material);
        float4 vCol = getColor();
        float hFrac = vCol.r;
        float shade = vCol.b;
        float dryMix = vCol.a * materialParams.grassParams.z;
        float frost = materialParams.seasonFrost;

        float3 rootCol = materialParams.seasonRoot;
        float3 lushTip = materialParams.seasonTip;
        float3 dryTip = float3(0.285, 0.195, 0.062);
        float3 tipCol = mix(lushTip, dryTip, clamp(dryMix * 1.25, 0.0, 1.0));
        float3 color = mix(rootCol, tipCol, smoothstep(0.0, 0.90, hFrac)) * shade;
        if (frost > 0.01) {
          color = mix(color, float3(0.76, 0.82, 0.90), smoothstep(0.45, 1.0, hFrac) * frost);
        }

        material.baseColor = float4(color, 1.0);
        material.roughness = mix(0.92, 0.56, hFrac);
        material.metallic = 0.0;
        material.reflectance = mix(0.10, 0.28, hFrac);
      }
    """

    private const val GRASS_SIG = "grass3d|ds=1|opt=PERF|$GRASS_VERTEX_SHADER|$GRASS_FRAGMENT_SHADER"
  }
}
