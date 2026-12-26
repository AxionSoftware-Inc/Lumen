package com.example.viewer_flutter.renderer.library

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
import kotlin.math.max

/**
 * Renders the ground selection belt beneath the currently selected library asset.
 */
internal class SelectionOverlay(
  private val engine: Engine,
  private val scene: Scene,
) {
  companion object {
    private const val SELECTION_RING_SHADER = """
      void material(inout MaterialInputs material) {
        prepareMaterial(material);
        highp float2 p = getUV0();
        float r = length(p);
        float innerBelt = smoothstep(0.54, 0.64, r) * (1.0 - smoothstep(0.82, 0.90, r));
        float outerBelt = smoothstep(0.86, 0.91, r) * (1.0 - smoothstep(0.96, 1.0, r));
        float softGlow = (1.0 - smoothstep(0.62, 1.0, r)) * 0.16;
        float a = clamp(innerBelt * 0.92 + outerBelt * 0.72 + softGlow, 0.0, 1.0);
        float3 beltColor = mix(float3(0.18, 0.78, 1.0), float3(0.62, 0.35, 1.0), smoothstep(0.48, 0.98, r));
        material.baseColor = float4(beltColor * a, a);
        material.emissive = float4(beltColor * 0.92, a);
      }
    """
  }

  private var ringEntity: Int = 0
  private var ringVb: VertexBuffer? = null
  private var ringIb: IndexBuffer? = null
  private var ringMat: Material? = null
  private var ringInst: MaterialInstance? = null

  fun isRingEntity(entity: Int): Boolean = entity != 0 && entity == ringEntity

  fun sync(selected: PlacedInstance?, proto: AssetPrototype?) {
    if (selected == null) {
      if (ringEntity != 0) {
        val rm = engine.renderableManager
        val rInst = rm.getInstance(ringEntity)
        if (rInst != 0) rm.setLayerMask(rInst, 0xff, 0)
      }
      return
    }
    ensureSelectionRing()
    val radius = (max(proto?.entry?.dimW ?: 1f, proto?.entry?.dimD ?: 1f) * 0.80f * selected.scale).coerceIn(0.45f, 7.0f)
    val rm = engine.renderableManager
    val rInst = rm.getInstance(ringEntity)
    if (rInst != 0) rm.setLayerMask(rInst, 0xff, 1)
    val tm = engine.transformManager
    val tInst = tm.getInstance(ringEntity)
    if (tInst != 0) {
      tm.setTransform(
        tInst,
        floatArrayOf(
          radius, 0f, 0f, 0f,
          0f, 1f, 0f, 0f,
          0f, 0f, radius, 0f,
          selected.x, selected.y + 0.025f, selected.z, 1f,
        ),
      )
    }
  }

  private fun ensureSelectionRing() {
    if (ringEntity != 0) return
    val mat = LumenMaterialCache.getOrCompile(
      engine,
      "LumenAssetSelectionRing",
      "asset_ring|fade|ds1|dw0|$SELECTION_RING_SHADER",
    ) { fl ->
      MaterialBuilder().name("LumenAssetSelectionRing")
        .shading(MaterialBuilder.Shading.UNLIT)
        .blending(MaterialBuilder.BlendingMode.FADE)
        .doubleSided(true)
        .depthWrite(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .require(MaterialBuilder.VertexAttribute.UV0)
        .material(SELECTION_RING_SHADER)
        .build(fl)
    } ?: return
    ringMat = mat
    val inst = mat.createInstance()
    ringInst = inst

    val vBuf = ByteBuffer.allocateDirect(4 * 20).order(ByteOrder.nativeOrder())
    val coords = floatArrayOf(
      -1f, 0f, -1f, -1f, -1f,
       1f, 0f, -1f,  1f, -1f,
       1f, 0f,  1f,  1f,  1f,
      -1f, 0f,  1f, -1f,  1f,
    )
    for (v in coords) vBuf.putFloat(v)
    vBuf.flip()
    val vb = VertexBuffer.Builder().bufferCount(1).vertexCount(4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
      .build(engine).also { it.setBufferAt(engine, 0, vBuf) }
    ringVb = vb

    val iBuf = ByteBuffer.allocateDirect(6 * 2).order(ByteOrder.nativeOrder())
    for (idx in shortArrayOf(0, 1, 2, 0, 2, 3)) iBuf.putShort(idx)
    iBuf.flip()
    val ib = IndexBuffer.Builder().indexCount(6).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, iBuf) }
    ringIb = ib

    ringEntity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(0f, 0f, 0f, 1.1f, 0.2f, 1.1f))
      .castShadows(false).receiveShadows(false).culling(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib)
      .material(0, inst)
      .build(engine, ringEntity)
    engine.transformManager.create(ringEntity)
    scene.addEntity(ringEntity)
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
    ringInst?.let(engine::destroyMaterialInstance); ringInst = null
    ringMat?.let(engine::destroyMaterial); ringMat = null
  }
}
