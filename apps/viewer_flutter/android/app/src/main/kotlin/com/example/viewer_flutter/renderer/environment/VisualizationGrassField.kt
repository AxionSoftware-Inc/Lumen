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
import com.example.viewer_flutter.renderer.seasons.SeasonProfiles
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
  private var density = 0.86f
  private var heightScale = 1.0f
  private var dryness = 0.20f
  private var surfaceMode = 0f // 0 = site, 1 = grass, 2 = sand, 3 = plaza, 4 = rock, 5 = clay, 6 = soil
  private var visibleByOccupancy = true
  private var paintPathEnabled = false

  fun load() {
    val startNs = System.nanoTime()
    MaterialBuilder.init()

    val mat = checkNotNull(
      LumenMaterialCache.getOrCompile(engine, "LumenGrassField3D", GRASS_SIG) { fl ->
        MaterialBuilder().name("LumenGrassField3D")
          .shading(MaterialBuilder.Shading.UNLIT)
          .doubleSided(false)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .require(MaterialBuilder.VertexAttribute.UV0)
          .require(MaterialBuilder.VertexAttribute.COLOR)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassField")     // (R_outer, camX, camZ, groundY)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassOrigin")    // (centerX, centerZ, roadEdge, surface)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassFootprint") // (halfX+apron, halfZ+apron, cutoutEnabled, halfY)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassCutout")    // (minX, minZ, maxX, maxZ)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassParams")    // (density, heightScale, dryness, R_inner)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windParams")     // (dirX, dirZ, strength, phase)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassLighting")  // (sunGainR, sunGainG, sunGainB, daylight)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassSunDir")    // (dx, dy, dz, skyAmbient)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZoneParams") // (enabled, width, density, reserved)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZone0")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZone1")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZone2")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZone3")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZone4")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZone5")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZone6")
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "paintZone7")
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
      setParameter("grassField", OUTER_RADIUS, center[0], center[2], groundY)
      setParameter("grassOrigin", center[0], center[2], roadEdge, surfaceMode)
      // The empty-project bounds mesh is only a transparent camera envelope;
      // do not carve a building-sized hole in the meadow around it.
      val sandbox = half[0] < 2f && half[1] < 2f && half[2] < 2f
      setParameter(
        "grassFootprint",
        if (sandbox) 0f else half[0] + 0.96f,
        if (sandbox) 0f else half[2] + 0.96f,
        if (hasBasement && baseCutoutRect != null) 1f else 0f,
        half[1],
      )
      val r = baseCutoutRect
      if (hasBasement && r != null) {
        setParameter("grassCutout", r.minX - center[0], r.minZ - center[2], r.maxX - center[0], r.maxZ - center[2])
      } else {
        setParameter("grassCutout", 0f, 0f, 0f, 0f)
      }
      setParameter("grassParams", density, heightScale, dryness, INNER_RADIUS)
      setParameter("windParams", 0.67f, 0.74f, 0.38f, 0f)
      setParameter("grassLighting", 1.75f, 1.75f, 1.68f, 1.0f)
      setParameter("grassSunDir", -0.42f, -0.78f, -0.46f, 0.55f)
      setParameter("paintZoneParams", 0f, 1.4f, 1f, 0f)
      for (index in 0..7) setParameter("paintZone$index", 0f, 0f, 0f, 0f)
      setParameter("seasonRoot", 0.024f, 0.048f, 0.014f)
      setParameter("seasonTip", 0.112f, 0.215f, 0.048f)
      setParameter("seasonFrost", 0f)
    }
    instance = inst

    // 3-tier plush 3D meadow carpet (1 draw call, single-sided 2-tri blades).
    // LOD0 is dense and detailed near the camera, while LOD1/LOD2 keep a continuous
    // low-cost carpet into the distance instead of leaving isolated 1-2 blade tufts.
    // Coverage is carried by blade count, not blade width.  This keeps a 100%
    // meadow visually continuous while height can grow independently without
    // turning each blade into a thick ribbon.
    // Coverage is intentionally carried by the procedural ground shader as well as the blades.
    // The previous 144/104/76 layout pushed 237k blades (~475k triangles) through a mobile GPU
    // every frame.  These tiers keep the near meadow readable while cutting vertex work by ~7x;
    // slightly wider staggered blades prevent visible holes at the reduced sample density.
    val innerGrid = 72
    val innerBlades = 5
    val midGrid = 48
    val midBlades = 3
    val outerGrid = 32
    val outerBlades = 2
    val totalBlades =
      innerGrid * innerGrid * innerBlades + midGrid * midGrid * midBlades + outerGrid * outerGrid * outerBlades
    val totalVerts = totalBlades * 4
    val totalIndices = totalBlades * 6

    // Layout: POSITION(3) + TANGENTS(4) + UV0(2 tuftCenterXZ) + COLOR(4 hFrac,seed_or_ring,shade,dryMix) = 52 bytes
    val stride = 52
    val vBuf = ByteBuffer.allocateDirect(totalVerts * stride).order(ByteOrder.nativeOrder())
    val iBuf = ByteBuffer.allocateDirect(totalIndices * 4).order(ByteOrder.nativeOrder())
    val rng = Random(20261222)

    var vIdx = 0
    fun putVertex(
      ox: Float, oy: Float, oz: Float,
      nx: Float, ny: Float, nz: Float,
      tuftX: Float, tuftZ: Float,
      hFrac: Float, packedRingSeed: Float, shade: Float, dryMix: Float,
    ) {
      val len = sqrt(nx * nx + ny * ny + nz * nz).coerceAtLeast(1e-5f)
      val nnx = nx / len; val nny = ny / len; val nnz = nz / len
      val w = sqrt(((1f + nnz) * 0.5f).coerceAtLeast(0f))
      val tx = if (w < 1e-4f) 1f else -nny / (2f * w)
      val ty = if (w < 1e-4f) 0f else nnx / (2f * w)
      vBuf.putFloat(ox); vBuf.putFloat(oy); vBuf.putFloat(oz)
      vBuf.putFloat(tx); vBuf.putFloat(ty); vBuf.putFloat(0f); vBuf.putFloat(w)
      vBuf.putFloat(tuftX); vBuf.putFloat(tuftZ)
      vBuf.putFloat(hFrac); vBuf.putFloat(packedRingSeed); vBuf.putFloat(shade); vBuf.putFloat(dryMix)
    }

    fun emitRing(grid: Int, radius: Float, bladesPerTuft: Int, widthMul: Float, tier: Int) {
      val step = (radius * 2f) / grid
      for (gz in 0 until grid) {
        for (gx in 0 until grid) {
          val tuftX = -radius + (gx + rng.nextFloat()) * step
          val tuftZ = -radius + (gz + rng.nextFloat()) * step
          // Pack LOD tier (0/1/2) with tuftSeed [0..0.99] in COLOR.g.
          val packedSeed = (rng.nextFloat() * 0.99f) + tier.toFloat()
          val tuftHeight = when (tier) {
            0 -> 0.30f + rng.nextFloat() * 0.18f
            1 -> 0.25f + rng.nextFloat() * 0.16f
            else -> 0.20f + rng.nextFloat() * 0.14f
          }
          val tuftDry = rng.nextFloat()
          val baseYaw = rng.nextFloat() * (2f * PI.toFloat())

          for (b in 0 until bladesPerTuft) {
            val yaw = baseYaw + b * (2f * PI.toFloat() / bladesPerTuft) + (rng.nextFloat() - 0.5f) * 0.65f
            val sx = cos(yaw)
            val sz = sin(yaw)
            val fx = -sz
            val fz = sx
            val fanDist = (0.022f + rng.nextFloat() * 0.075f) * widthMul
            val cx = fx * fanDist
            val cz = fz * fanDist

            val h = tuftHeight * (0.82f + rng.nextFloat() * 0.34f)
            // Narrower blades are compensated by more blades per tuft/grid.
            // Width is deliberately independent from heightScale.
            val halfW = (0.014f + rng.nextFloat() * 0.010f) * widthMul
            val tipW = halfW * 0.12f
            val lean = (0.045f + rng.nextFloat() * 0.075f) * (h / 0.32f)
            val shade = 0.78f + rng.nextFloat() * 0.38f
            val nx = fx * 0.42f
            val nz = fz * 0.42f

            val baseIdx = vIdx
            putVertex(cx - sx * halfW, 0f, cz - sz * halfW, nx, 0.90f, nz, tuftX, tuftZ, 0f, packedSeed, shade, tuftDry)
            putVertex(cx + sx * halfW, 0f, cz + sz * halfW, nx, 0.90f, nz, tuftX, tuftZ, 0f, packedSeed, shade, tuftDry)
            putVertex(cx + fx * lean - sx * tipW, h, cz + fz * lean - sz * tipW, nx, 0.95f, nz, tuftX, tuftZ, 1f, packedSeed, shade, tuftDry)
            putVertex(cx + fx * lean + sx * tipW, h, cz + fz * lean + sz * tipW, nx, 0.95f, nz, tuftX, tuftZ, 1f, packedSeed, shade, tuftDry)
            vIdx += 4

            iBuf.putInt(baseIdx); iBuf.putInt(baseIdx + 1); iBuf.putInt(baseIdx + 3)
            iBuf.putInt(baseIdx); iBuf.putInt(baseIdx + 3); iBuf.putInt(baseIdx + 2)
          }
        }
      }
    }

    emitRing(innerGrid, INNER_RADIUS, innerBlades, widthMul = 1.28f, tier = 0)
    emitRing(midGrid, MID_RADIUS, midBlades, widthMul = 1.82f, tier = 1)
    emitRing(outerGrid, OUTER_RADIUS, outerBlades, widthMul = 2.45f, tier = 2)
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
      .receiveShadows(false)
      .fog(true)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb!!, ib!!)
      .material(0, inst)
      .build(engine, entity)
    scene.addEntity(entity)
    syncVisibility()

    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i("LumenSample", "GPU 3-tier 3D grass ready: $totalBlades blades (${totalIndices / 3} tris, 1 draw call, LOD0/LOD1/LOD2) in ${ms}ms")
  }

  fun updateCamera(camX: Double, camZ: Double) {
    instance?.setParameter("grassField", OUTER_RADIUS, camX.toFloat(), camZ.toFloat(), groundY)
  }

  fun updateLighting(sunDirection: FloatArray, altitude: Double, season: String, skyHorizon: FloatArray) {
    setSeason(season)
    val daylight = ((altitude + 4.0) / 26.0).coerceIn(0.0, 1.0).toFloat()
    val twilight = ((1.0 - kotlin.math.abs(altitude - 2.0) / 10.0).coerceIn(0.0, 1.0)).toFloat()
    val gainR = 0.22f + 1.48f * daylight + 0.34f * twilight
    val gainG = 0.24f + 1.46f * daylight + 0.14f * twilight
    val gainB = 0.28f + 1.36f * daylight + 0.08f * twilight
    val skyAmbient = 0.42f + 0.18f * daylight + 0.08f * skyHorizon.getOrElse(1) { 0.4f }
    instance?.setParameter("grassLighting", gainR, gainG, gainB, daylight)
    instance?.setParameter("grassSunDir", sunDirection[0], sunDirection[1], sunDirection[2], skyAmbient)
  }

  fun setWind(wind: WindController.Snapshot) {
    instance?.setParameter("windParams", wind.dirX, wind.dirZ, wind.effectiveStrength, wind.phase)
  }

  fun setSurface(surface: String) {
    surfaceMode = when (surface) {
      "grass" -> 1f
      "sand" -> 2f
      "plaza" -> 3f
      "rock" -> 4f
      "clay" -> 5f
      "soil" -> 6f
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

  /** Applies a user-drawn landscape path without allocating another grass mesh. */
  fun setPaintPath(points: List<Pair<Float, Float>>, width: Float, density: Float) {
    val safeWidth = width.coerceIn(0.35f, 12f)
    val safeDensity = density.coerceIn(0f, 1f)
    val sampled = points.take(16)
    paintPathEnabled = sampled.isNotEmpty() && safeDensity > 0.01f
    instance?.setParameter("paintZoneParams", if (sampled.isEmpty()) 0f else 1f, safeWidth, safeDensity, 0f)
    for (slot in 0..7) {
      val a = sampled.getOrNull(slot * 2)
      val b = sampled.getOrNull(slot * 2 + 1)
      instance?.setParameter(
        "paintZone$slot",
        (a?.first ?: 0f) - center[0], (a?.second ?: 0f) - center[2],
        (b?.first ?: a?.first ?: 0f) - center[0], (b?.second ?: a?.second ?: 0f) - center[2],
      )
    }
    syncVisibility()
  }

  fun clearPaintPath() = setPaintPath(emptyList(), 1.4f, 0f)

  fun setSeason(season: String) {
    val profile = SeasonProfiles.resolve(season)
    instance?.setParameter("seasonRoot", profile.grassRootR, profile.grassRootG, profile.grassRootB)
    instance?.setParameter("seasonTip", profile.grassTipR, profile.grassTipG, profile.grassTipB)
    instance?.setParameter("seasonFrost", profile.frost)
  }

  fun setVisible(visible: Boolean) {
    visibleByOccupancy = visible
    syncVisibility()
  }

  private fun syncVisibility() {
    if (entity == 0) return
    val show = visibleByOccupancy && grassEnabled && density > 0.01f &&
      (surfaceMode < 0.5f || surfaceMode in 0.5f..1.5f || surfaceMode in 4.5f..6.5f ||
        paintPathEnabled)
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
    private const val INNER_RADIUS = 9.5f
    private const val MID_RADIUS = 22.0f
    private const val OUTER_RADIUS = 42.0f

    private const val GRASS_VERTEX_SHADER = """
      void materialVertex(inout MaterialVertexInputs material) {
        highp float R_outer = materialParams.grassField.x;
        highp float R_inner = materialParams.grassParams.w;
        highp float2 cam = materialParams.grassField.yz;
        highp float groundY = materialParams.grassField.w;

        float ringId = floor(material.color.g);
        float seed = fract(material.color.g);
        highp float R_mid = mix(R_inner, R_outer, 0.40);
        highp float R = ringId < 0.5 ? R_inner : (ringId < 1.5 ? R_mid : R_outer);
        highp float span = R * 2.0;

        // Filament's material.worldPosition is camera-relative; compute exact world origin offset.
        highp float3 worldOrigin = (getWorldFromModelMatrix() * float4(0.0, 0.0, 0.0, 1.0)).xyz;
        highp float3 localPos = getPosition().xyz;

        highp float2 tuft = material.uv0;
        // Seamless world-space wrapping around the camera (never slides, zero torn blades).
        highp float2 wrapped = cam + (mod(tuft - cam + R, span) - R);
        highp float2 p = wrapped - materialParams.grassOrigin.xy;

        float dist = length(wrapped - cam);
        // Three non-overlapping distance bands: dense LOD0, medium LOD1, broad LOD2.
        float innerMask = 1.0 - smoothstep(R_inner * 0.72, R_inner * 0.99, dist);
        float midMask = smoothstep(R_inner * 0.78, R_inner * 1.02, dist) *
          (1.0 - smoothstep(R_mid * 0.70, R_mid * 0.98, dist));
        float outerMask = smoothstep(R_mid * 0.78, R_mid * 1.02, dist) *
          (1.0 - smoothstep(R_outer * 0.70, R_outer * 0.98, dist));
        float ringMask = ringId < 0.5 ? innerMask : (ringId < 1.5 ? midMask : outerMask);

        float hFrac = material.color.r;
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

        // User-painted meadow path. Each float4 stores two consecutive world
        // points; overlapping soft discs make a continuous ribbon while keeping
        // the shader to a fixed, mobile-friendly cost.
        float paintMask = 0.0;
        if (materialParams.paintZoneParams.x > 0.5) {
          float radius = materialParams.paintZoneParams.y;
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone0.xy)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone0.zw)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone1.xy)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone1.zw)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone2.xy)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone2.zw)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone3.xy)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone3.zw)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone4.xy)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone4.zw)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone5.xy)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone5.zw)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone6.xy)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone6.zw)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone7.xy)));
          paintMask = max(paintMask, 1.0 - smoothstep(radius * 0.62, radius, distance(p, materialParams.paintZone7.zw)));
          visible = max(visible, paintMask * step(seed, materialParams.paintZoneParams.z));
        }

        float lodHeight = ringId < 0.5 ? 1.0 : (ringId < 1.5 ? 0.78 : 0.55);
        float hMul = visible * ringMask * heightScale * lodHeight;
        if (hMul <= 0.005) {
          material.worldPosition = float4(worldOrigin + float3(wrapped.x, groundY - 0.20, wrapped.y), 1.0);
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
        // Break up the perfectly synchronized sheets with a small, deterministic
        // per-blade phase. The low-frequency wave remains shared with the trees,
        // while nearby blades now have a softer staggered response.
        float bladePhase = seed * 6.2831853 + dot(wrapped, float2(1.7, -1.1));
        gust += sin(bladePhase + phase * 2.35) * 0.10;
        gust = clamp(gust, -1.0, 1.0);
        float bendAmt = hFrac * hFrac;
        float windWave = clamp(0.58 + 0.42 * gust, 0.18, 1.0);
        float sway = windWave * windStr * 0.22 * bendAmt * hMul;
        float flutter = sin(bladePhase * 1.7 + phase * 4.1) * windStr * 0.025 * bendAmt * hMul;

        // Fast analytical soft building shadow + sunlight gust sheen encoded cleanly into COLOR.g.
        highp float2 sunXZ = materialParams.grassSunDir.xy;
        float sunNegY = max(-materialParams.grassSunDir.y, 0.25);
        float bldgH = max(materialParams.grassFootprint.w * 2.0, 2.5);
        highp float2 pAtRoof = p + sunXZ * (bldgH * 0.45 / sunNegY);
        float inBldgShadow = (1.0 - smoothstep(-0.6, 1.4, max(abs(pAtRoof.x) - fp.x, abs(pAtRoof.y) - fp.y))) * materialParams.grassLighting.w;
        float sunShadeFactor = mix(1.0, materialParams.grassSunDir.w, inBldgShadow * 0.65);
        float lightMod = sunShadeFactor * (0.86 + 0.26 * gust);
        material.color.g = clamp(lightMod, 0.28, 1.35);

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
        float lightMod = vCol.g;
        float shade = vCol.b;
        float dryMix = vCol.a * materialParams.grassParams.z;
        float frost = materialParams.seasonFrost;

        float3 rootCol = materialParams.seasonRoot;
        float3 lushTip = materialParams.seasonTip;
        float3 dryTip = float3(0.285, 0.195, 0.062);
        float3 tipCol = mix(lushTip, dryTip, clamp(dryMix * 1.25, 0.0, 1.0));
        float ao = mix(0.42, 1.0, smoothstep(0.0, 0.72, hFrac));
        float3 albedo = mix(rootCol, tipCol, smoothstep(0.0, 0.88, hFrac)) * shade * ao;
        if (frost > 0.01) {
          albedo = mix(albedo, float3(0.68, 0.74, 0.84), smoothstep(0.45, 1.0, hFrac) * frost);
        }
        float3 color = albedo * materialParams.grassLighting.rgb * lightMod;
        material.baseColor = float4(color, 1.0);
      }
    """

    private const val GRASS_SIG = "grass3d|v8|3tier-density-independent-width|paint-path|staggered-wind|unlit|ds=0|opt=PERF|$GRASS_VERTEX_SHADER|$GRASS_FRAGMENT_SHADER"
  }
}
