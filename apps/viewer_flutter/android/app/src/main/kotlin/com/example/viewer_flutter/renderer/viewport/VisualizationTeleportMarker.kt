package com.example.viewer_flutter.renderer.viewport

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

/**
 * VR-style glowing electric-blue teleport marker rendered directly in 3D space
 * on the tapped walkable surface:
 *  - Crisp glowing core ring + soft radial halo
 *  - Two expanding ripple waves radiating outward smoothly
 *  - Subtle rotating segmented compass ring
 *  - Soft fading vertical light pillar rising from the ring
 */
internal class VisualizationTeleportMarker(
  private val engine: Engine,
  private val scene: Scene,
) {
  private var ringEntity = 0
  private var beamEntity = 0
  private var ringVb: VertexBuffer? = null
  private var ringIb: IndexBuffer? = null
  private var beamVb: VertexBuffer? = null
  private var beamIb: IndexBuffer? = null
  private var ringMat: Material? = null
  private var beamMat: Material? = null
  private var ringInst: MaterialInstance? = null
  private var beamInst: MaterialInstance? = null
  private var inScene = false

  private var targetX = 0f
  private var targetY = 0f
  private var targetZ = 0f
  private var radius = 0.72f
  private var startNs = 0L
  private var fadeStartNs = 0L
  private var arriving = false
  private var disposed = false

  val isActive: Boolean
    get() = !disposed && inScene

  fun show(x: Double, y: Double, z: Double, scaleRadius: Double) {
    if (disposed) return
    ensureInitialized()
    targetX = x.toFloat()
    targetY = y.toFloat() + 0.032f
    targetZ = z.toFloat()
    radius = scaleRadius.toFloat().coerceIn(0.48f, 2.2f)
    startNs = 0L
    fadeStartNs = 0L
    arriving = false
    updateTransforms(scale = 0.25f)
    ringInst?.setParameter("params", 0f, 1f, 0f, 0f)
    beamInst?.setParameter("params", 0f, 1f, 0f, 0f)
    if (!inScene) {
      if (ringEntity != 0) scene.addEntity(ringEntity)
      if (beamEntity != 0) scene.addEntity(beamEntity)
      inScene = true
    }
  }

  /** Triggers a graceful fade-out once the camera arrives at the marker. */
  fun beginFadeOut() {
    if (!inScene || arriving) return
    arriving = true
    fadeStartNs = 0L
  }

  fun hide() {
    if (!inScene) return
    if (ringEntity != 0) scene.removeEntity(ringEntity)
    if (beamEntity != 0) scene.removeEntity(beamEntity)
    inScene = false
    arriving = false
  }

  /** Advances animation on the render thread; returns true while still visible/animating. */
  fun update(frameTimeNanos: Long): Boolean {
    if (disposed || !inScene) return false
    if (startNs == 0L) startNs = frameTimeNanos
    val elapsed = ((frameTimeNanos - startNs) * 1e-9).coerceAtLeast(0.0).toFloat()

    // Crisp VR pop-in ease-out over 150ms.
    val popT = (elapsed / 0.15f).coerceIn(0f, 1f)
    val popScale = 0.35f + 0.65f * (1f - (1f - popT) * (1f - popT) * (1f - popT))

    var alpha = popT
    var extraScale = 1f
    if (arriving) {
      if (fadeStartNs == 0L) fadeStartNs = frameTimeNanos
      val fadeElapsed = ((frameTimeNanos - fadeStartNs) * 1e-9).coerceAtLeast(0.0).toFloat()
      val fadeT = (fadeElapsed / FADE_DURATION_SEC).coerceIn(0f, 1f)
      val smooth = 1f - fadeT * fadeT * (3f - 2f * fadeT)
      alpha *= smooth
      extraScale = 1f + fadeT * 0.28f
      if (fadeT >= 1f) {
        hide()
        return false
      }
    } else if (elapsed > MAX_LIFETIME_SEC) {
      beginFadeOut()
    }

    updateTransforms(scale = popScale * extraScale)
    ringInst?.setParameter("params", elapsed, alpha, 0f, 0f)
    beamInst?.setParameter("params", elapsed, alpha, 0f, 0f)
    return true
  }

  private fun updateTransforms(scale: Float) {
    val tm = engine.transformManager
    val r = radius * scale
    if (ringEntity != 0) {
      val ti = tm.getInstance(ringEntity)
      if (ti != 0) {
        tm.setTransform(
          ti,
          floatArrayOf(
            r, 0f, 0f, 0f,
            0f, 1f, 0f, 0f,
            0f, 0f, r, 0f,
            targetX, targetY, targetZ, 1f,
          ),
        )
      }
    }
    if (beamEntity != 0) {
      val ti = tm.getInstance(beamEntity)
      if (ti != 0) {
        val br = r * 0.50f
        val bh = (radius * 1.95f).coerceIn(1.05f, 3.2f)
        tm.setTransform(
          ti,
          floatArrayOf(
            br, 0f, 0f, 0f,
            0f, bh, 0f, 0f,
            0f, 0f, br, 0f,
            targetX, targetY, targetZ, 1f,
          ),
        )
      }
    }
  }

  private fun ensureInitialized() {
    if (ringEntity != 0 && beamEntity != 0) return
    MaterialBuilder.init()

    val rMat = checkNotNull(
      LumenMaterialCache.getOrCompile(engine, "LumenTeleportRing", RING_SIG) { fl ->
        MaterialBuilder().name("LumenTeleportRing")
          .shading(MaterialBuilder.Shading.UNLIT)
          .blending(MaterialBuilder.BlendingMode.ADD)
          .doubleSided(true)
          .depthWrite(false)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .require(MaterialBuilder.VertexAttribute.UV0)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "params")
          .material(RING_SHADER)
          .build(fl)
      },
    ) { "Could not compile LumenTeleportRing" }
    ringMat = rMat
    ringInst = rMat.createInstance().apply {
      setParameter("params", 0f, 0f, 0f, 0f)
    }

    val bMat = checkNotNull(
      LumenMaterialCache.getOrCompile(engine, "LumenTeleportBeam", BEAM_SIG) { fl ->
        MaterialBuilder().name("LumenTeleportBeam")
          .shading(MaterialBuilder.Shading.UNLIT)
          .blending(MaterialBuilder.BlendingMode.ADD)
          .doubleSided(true)
          .depthWrite(false)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .require(MaterialBuilder.VertexAttribute.UV0)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "params")
          .material(BEAM_SHADER)
          .build(fl)
      },
    ) { "Could not compile LumenTeleportBeam" }
    beamMat = bMat
    beamInst = bMat.createInstance().apply {
      setParameter("params", 0f, 0f, 0f, 0f)
    }

    // Horizontal quad on XZ plane with UV in [-1, 1] x [-1, 1].
    val qData = floatArrayOf(
      -1f, 0f, -1f, -1f, -1f,
       1f, 0f, -1f,  1f, -1f,
       1f, 0f,  1f,  1f,  1f,
      -1f, 0f,  1f, -1f,  1f,
    )
    ringVb = buildVertexBuffer(qData, 4)
    ringIb = buildIndexBuffer(shortArrayOf(0, 2, 1, 0, 3, 2))

    ringEntity = EntityManager.get().create()
    engine.transformManager.create(ringEntity)
    RenderableManager.Builder(1)
      .boundingBox(Box(0f, 0f, 0f, 1.1f, 0.1f, 1.1f))
      .culling(false)
      .fog(false)
      .priority(6)
      .layerMask(0xff, 1)
      .castShadows(false)
      .receiveShadows(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, ringVb!!, ringIb!!)
      .material(0, ringInst!!)
      .build(engine, ringEntity)

    // Open-ended vertical cylinder beacon (24 segments, height 0 -> 1).
    val segs = 24
    val bVerts = FloatArray((segs + 1) * 2 * 5)
    var vi = 0
    for (i in 0..segs) {
      val u = i.toFloat() / segs.toFloat()
      val angle = u * (2.0 * PI)
      val cx = cos(angle).toFloat()
      val cz = sin(angle).toFloat()
      // Bottom vertex (v = 0)
      bVerts[vi++] = cx
      bVerts[vi++] = 0f
      bVerts[vi++] = cz
      bVerts[vi++] = u
      bVerts[vi++] = 0f
      // Top vertex (v = 1)
      bVerts[vi++] = cx * 0.86f
      bVerts[vi++] = 1f
      bVerts[vi++] = cz * 0.86f
      bVerts[vi++] = u
      bVerts[vi++] = 1f
    }
    val bIndices = ShortArray(segs * 6)
    var ii = 0
    for (i in 0 until segs) {
      val b0 = (i * 2).toShort()
      val t0 = (b0 + 1).toShort()
      val b1 = (b0 + 2).toShort()
      val t1 = (b0 + 3).toShort()
      bIndices[ii++] = b0
      bIndices[ii++] = b1
      bIndices[ii++] = t0
      bIndices[ii++] = t0
      bIndices[ii++] = b1
      bIndices[ii++] = t1
    }
    beamVb = buildVertexBuffer(bVerts, (segs + 1) * 2)
    beamIb = buildIndexBuffer(bIndices)

    beamEntity = EntityManager.get().create()
    engine.transformManager.create(beamEntity)
    RenderableManager.Builder(1)
      .boundingBox(Box(0f, 0.5f, 0f, 1.1f, 0.6f, 1.1f))
      .culling(false)
      .fog(false)
      .priority(6)
      .layerMask(0xff, 1)
      .castShadows(false)
      .receiveShadows(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, beamVb!!, beamIb!!)
      .material(0, beamInst!!)
      .build(engine, beamEntity)
  }

  private fun buildVertexBuffer(data: FloatArray, vertexCount: Int): VertexBuffer {
    val bytes = ByteBuffer.allocateDirect(data.size * 4).order(ByteOrder.nativeOrder())
    for (v in data) bytes.putFloat(v)
    bytes.flip()
    return VertexBuffer.Builder().bufferCount(1).vertexCount(vertexCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
      .build(engine).also { it.setBufferAt(engine, 0, bytes) }
  }

  private fun buildIndexBuffer(indices: ShortArray): IndexBuffer {
    val bytes = ByteBuffer.allocateDirect(indices.size * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    bytes.put(indices).flip()
    return IndexBuffer.Builder().indexCount(indices.size).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, bytes) }
  }

  fun destroy() {
    if (disposed) return
    disposed = true
    hide()
    if (ringEntity != 0) {
      engine.destroyEntity(ringEntity)
      EntityManager.get().destroy(ringEntity)
      ringEntity = 0
    }
    if (beamEntity != 0) {
      engine.destroyEntity(beamEntity)
      EntityManager.get().destroy(beamEntity)
      beamEntity = 0
    }
    ringVb?.let(engine::destroyVertexBuffer)
    ringIb?.let(engine::destroyIndexBuffer)
    beamVb?.let(engine::destroyVertexBuffer)
    beamIb?.let(engine::destroyIndexBuffer)
    ringInst?.let(engine::destroyMaterialInstance)
    beamInst?.let(engine::destroyMaterialInstance)
    ringMat?.let(engine::destroyMaterial)
    beamMat?.let(engine::destroyMaterial)
    ringVb = null
    ringIb = null
    beamVb = null
    beamIb = null
    ringInst = null
    beamInst = null
    ringMat = null
    beamMat = null
  }

  companion object {
    private const val FADE_DURATION_SEC = 0.28f
    private const val MAX_LIFETIME_SEC = 2.6f

    private val RING_SHADER = """
      void material(inout MaterialInputs material) {
        prepareMaterial(material);
        float2 uv = getUV0();
        float r = length(uv);
        float angle = atan(uv.y, uv.x);
        float t = materialParams.params.x;
        float alpha = materialParams.params.y;

        // Bright crisp primary VR teleport ring (avoid pow on signed floats for GLES)
        float dPrimary = (r - 0.50) / 0.036;
        float primary = exp(-(dPrimary * dPrimary));
        // Soft wide electric-blue glow around primary ring
        float dHalo = (r - 0.50) / 0.145;
        float halo = exp(-(dHalo * dHalo)) * 0.48;
        // Center landing disc dot
        float core = smoothstep(0.15, 0.0, r) * (0.65 + 0.25 * sin(t * 9.0));

        // Rotating segmented compass arc inside the primary ring
        float segMask = smoothstep(-0.15, 0.25, sin(angle * 4.0 + t * 2.6));
        float dInner = (r - 0.34) / 0.022;
        float innerArc = exp(-(dInner * dInner)) * segMask * 0.72;

        // Two expanding ripple waves radiating outward like VR teleport pulse
        float p1 = fract(t * 1.15);
        float p2 = fract(t * 1.15 + 0.5);
        float dR1 = (r - (0.18 + p1 * 0.78)) / 0.042;
        float dR2 = (r - (0.18 + p2 * 0.78)) / 0.042;
        float rip1 = exp(-(dR1 * dR1)) * (1.0 - p1);
        float rip2 = exp(-(dR2 * dR2)) * (1.0 - p2);

        float outerFade = 1.0 - smoothstep(0.84, 1.0, r);
        float intensity = (primary * 1.55 + halo + core + innerArc + (rip1 + rip2) * 0.92) * outerFade * alpha;

        float3 deepBlue = float3(0.05, 0.48, 1.0);
        float3 brightCyan = float3(0.42, 0.88, 1.0);
        float3 color = mix(deepBlue, brightCyan, clamp(primary * 0.75 + core * 0.65 + innerArc * 0.4, 0.0, 1.0));
        material.baseColor = float4(color * intensity * 1.6, clamp(intensity, 0.0, 1.0));
      }
    """.trimIndent()

    private val BEAM_SHADER = """
      void material(inout MaterialInputs material) {
        prepareMaterial(material);
        float2 uv = getUV0();
        float t = materialParams.params.x;
        float alpha = materialParams.params.y;

        // Vertical fade strongest right at the ring, dissolving smoothly upward.
        float vFade = pow(clamp(1.0 - uv.y, 0.0, 1.0), 2.35);
        // Subtle rising shimmer bands in the light pillar
        float wave = 0.72 + 0.28 * sin(uv.y * 12.0 - t * 6.5);
        // Soft vertical energy streaks
        float streak = 0.65 + 0.35 * sin(uv.x * 6.28318 * 6.0 + t * 1.8);
        // Soften right at the bottom edge to blend smoothly into the floor ring
        float baseSoft = smoothstep(0.0, 0.05, uv.y);

        float intensity = vFade * wave * streak * baseSoft * alpha * 0.58;
        float3 color = mix(float3(0.06, 0.52, 1.0), float3(0.38, 0.88, 1.0), (1.0 - uv.y) * 0.65);
        material.baseColor = float4(color * intensity * 1.35, clamp(intensity, 0.0, 1.0));
      }
    """.trimIndent()

    private val RING_SIG = "unlit|add|ds1|dw0|uv0|${RING_SHADER.length}|v1"
    private val BEAM_SIG = "unlit|add|ds1|dw0|uv0|${BEAM_SHADER.length}|v1"

    fun prewarmShaders(featureLevel: Engine.FeatureLevel) {
      MaterialBuilder.init()
      LumenMaterialCache.getOrCompileBytes("LumenTeleportRing", featureLevel, RING_SIG) { fl ->
        MaterialBuilder().name("LumenTeleportRing")
          .shading(MaterialBuilder.Shading.UNLIT)
          .blending(MaterialBuilder.BlendingMode.ADD)
          .doubleSided(true)
          .depthWrite(false)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .require(MaterialBuilder.VertexAttribute.UV0)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "params")
          .material(RING_SHADER)
          .build(fl)
      }
      LumenMaterialCache.getOrCompileBytes("LumenTeleportBeam", featureLevel, BEAM_SIG) { fl ->
        MaterialBuilder().name("LumenTeleportBeam")
          .shading(MaterialBuilder.Shading.UNLIT)
          .blending(MaterialBuilder.BlendingMode.ADD)
          .doubleSided(true)
          .depthWrite(false)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .require(MaterialBuilder.VertexAttribute.UV0)
          .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "params")
          .material(BEAM_SHADER)
          .build(fl)
      }
    }
  }
}
