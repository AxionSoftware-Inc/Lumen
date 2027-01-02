package com.example.viewer_flutter.renderer.shadows

import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import android.view.Choreographer
import com.example.viewer_flutter.renderer.contracts.ShadowContracts
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.example.viewer_flutter.renderer.optimizer.LumenMeshOptimizer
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
import java.util.concurrent.Executors
import java.util.concurrent.Future
import kotlin.math.abs
import kotlin.math.sqrt

/** Owns shadow-only renderables and performs CPU simplification off the Filament thread. */
internal class ShadowProxyController(private val engine: Engine, private val scene: Scene) {
  private data class Candidate(
    val entity: Int,
    val slots: List<VisualizationGlbMaterials.Primitive>,
    val scale: Float,
    val triangles: Int,
    val maxErrorMeters: Float,
  )

  private data class Proxy(
    val entity: Int,
    val vertices: VertexBuffer,
    val indices: IndexBuffer,
    val culling: Material.CullingMode,
    var active: Boolean = true,
  )

  private val manager get() = engine.renderableManager
  private val transforms get() = engine.transformManager
  private val handler = Handler(Looper.getMainLooper())
  private val proxies = mutableMapOf<Int, Proxy>()
  private val proxyToSource = mutableMapOf<Int, Int>()
  private val materials = mutableMapOf<Material.CullingMode, MaterialInstance>()

  fun sourceForProxy(proxyEntity: Int): Int? = proxyToSource[proxyEntity]
  private var material: Material? = null
  private var worker: Future<*>? = null
  private var disposed = false

  fun start(
    layout: VisualizationGlbMaterials,
    entities: IntArray,
    importedNames: Map<Int, List<String>>,
    nameOf: (Int) -> String,
    isExterior: Boolean,
    isVisible: (Int) -> Boolean,
    onReady: () -> Unit,
  ) {
    if (!LumenMeshOptimizer.isAvailable || worker != null) return
    val bounds = Box()
    val world = FloatArray(16)
    val candidates = entities.asSequence().mapNotNull { entity ->
      val instance = manager.getInstance(entity)
      if (instance == 0 || !manager.isShadowCaster(instance) || shadowCulling(instance) == null ||
        manager.getMorphTargetCount(instance) != 0 || manager.getInstanceCount(instance) != 1
      ) return@mapNotNull null
      val node = nameOf(entity)
      if (node.startsWith("HLOD_Proxy_")) return@mapNotNull null
      val names = importedNames[entity] ?: return@mapNotNull null
      if (com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isBooleanCutterName(
          node.lowercase(java.util.Locale.ROOT),
          names.map { it.lowercase(java.util.Locale.ROOT) },
        )
      ) {
        return@mapNotNull null
      }
      val slots = layout.shadowProxyPrimitives(node, names) ?: return@mapNotNull null
      if (slots.any { layout.description(it.material)?.let { mat ->
          mat.transparent || mat.masked || mat.transmission || mat.unlit
        } != false }) return@mapNotNull null
      val triangles = slots.sumOf { layout.shadowTriangleCount(it).toLong() }
      if (triangles !in ShadowProxyOptimizer.MIN_TRIANGLES.toLong()..MAX_ENTITY_TRIANGLES.toLong() ||
        slots.any { layout.shadowTriangleCount(it) == 0 }) return@mapNotNull null
      val transform = transforms.getInstance(entity)
      if (transform == 0) return@mapNotNull null
      transforms.getWorldTransform(transform, world)
      manager.getAxisAlignedBoundingBox(instance, bounds)
      val width = FloatArray(3) { axis ->
        val offset = axis * 4
        val scale = sqrt(world[offset] * world[offset] + world[offset + 1] * world[offset + 1] +
          world[offset + 2] * world[offset + 2])
        bounds.halfExtent[axis] * 2f * scale
      }.apply { sort() }
      val structural = STRUCTURE.containsMatchIn(node) || names.any(STRUCTURE::containsMatchIn)
      val bulkyFurniture = !isExterior && !structural &&
        ((width[0] >= 0.14f && width[1] >= 0.36f && width[2] >= 0.62f && triangles >= 1200) ||
          triangles >= 2500)
      val structuralOrExterior = (structural || isExterior) && width[1] >= 0.55f && width[2] >= 1.4f
      if (!bulkyFurniture && !structuralOrExterior) return@mapNotNull null

      // sqrt(||M||1 * ||M||inf) bounds local-to-world distance even under shear.
      val row = (0..2).maxOf { i -> abs(world[i]) + abs(world[i + 4]) + abs(world[i + 8]) }
      val col = (0..2).maxOf { i -> abs(world[4*i]) + abs(world[4*i + 1]) + abs(world[4*i + 2]) }
      val errorBudget = if (isExterior) {
        0.045f
      } else if (structural) {
        0.018f
      } else {
        (width[2] * 0.009f).coerceIn(0.005f, 0.016f)
      }
      Candidate(entity, slots, sqrt(row * col), triangles.toInt(), errorBudget)
    }.sortedByDescending { it.triangles }.toList()
    if (candidates.isEmpty()) {
      Log.i(TAG, "Shadow proxy candidates=0/${entities.size}")
      return
    }

    worker = executor.submit {
      val start = System.nanoTime()
      var budget = MAX_SCENE_TRIANGLES
      val results = ArrayList<Pair<Int, ShadowProxyOptimizer.Result>>()
      for (candidate in candidates) {
        if (Thread.currentThread().isInterrupted) return@submit
        if (candidate.triangles > budget) continue
        budget -= candidate.triangles
        val reduced = ShadowProxyOptimizer.simplify(
          layout = layout,
          slots = candidate.slots,
          worldScale = candidate.scale,
          maxErrorMeters = candidate.maxErrorMeters,
        )
        if (reduced != null) results.add(candidate.entity to reduced)
      }
      if (Thread.currentThread().isInterrupted) return@submit
      val elapsedMs = (System.nanoTime() - start) / 1_000_000
      installBatch(
        results = results,
        cursor = 0,
        beforeTotal = 0,
        afterTotal = 0,
        candidatesCount = candidates.size,
        elapsedMs = elapsedMs,
        isVisible = isVisible,
        onReady = onReady,
      )
    }
  }

  private fun installBatch(
    results: List<Pair<Int, ShadowProxyOptimizer.Result>>,
    cursor: Int,
    beforeTotal: Int,
    afterTotal: Int,
    candidatesCount: Int,
    elapsedMs: Long,
    isVisible: (Int) -> Boolean,
    onReady: () -> Unit,
  ) {
    handler.post {
      if (disposed) return@post
      val end = (cursor + MAX_INSTALLS_PER_FRAME).coerceAtMost(results.size)
      var before = beforeTotal
      var after = afterTotal
      for (i in cursor until end) {
        val (source, result) = results[i]
        val installed = runCatching { install(source, result.mesh, isVisible(source)) }.getOrElse {
          Log.w(TAG, "Could not register shadow proxy for entity $source", it)
          false
        }
        if (installed) {
          before += result.originalTriangles
          after += result.mesh.indices.size / 3
        }
      }
      if (end < results.size) {
        // Handler.post() can drain the next batch immediately in the same main-loop turn.
        // That made the nominal per-frame limit ineffective: a large scene could install
        // every shadow proxy back-to-back and block the viewport for hundreds of ms. Wait
        // for the next real VSync before installing the next small batch instead.
        Choreographer.getInstance().postFrameCallback {
          installBatch(results, end, before, after, candidatesCount, elapsedMs, isVisible, onReady)
        }
      } else {
        Log.i(TAG, "Shadow proxy meshes=${proxies.size}/$candidatesCount, replaced triangles=$before -> $after, CPU=${elapsedMs}ms")
        if (proxies.isNotEmpty()) onReady()
      }
    }
  }

  private fun shadowCulling(instance: Int): Material.CullingMode? {
    var culling: Material.CullingMode? = null
    for (slot in 0 until manager.getPrimitiveCount(instance)) {
      val material = manager.getMaterialInstanceAt(instance, slot)
      if (material.material.blendingMode != Material.BlendingMode.OPAQUE ||
        material.material.refractionMode != Material.RefractionMode.NONE
      ) return null
      val mode = material.shadowCullingMode
      if (mode == Material.CullingMode.FRONT_AND_BACK || (culling != null && mode != culling)) return null
      culling = mode
    }
    return culling
  }

  private fun install(source: Int, mesh: ShadowContracts.Mesh, visible: Boolean): Boolean {
    val instance = manager.getInstance(source)
    val parent = transforms.getInstance(source)
    if (instance == 0 || parent == 0 || !manager.isShadowCaster(instance)) return false
    val culling = shadowCulling(instance) ?: return false
    val materialInstance = materials.getOrPut(culling) {
      val template = material ?: buildMaterial().also { material = it }
      template.createInstance().apply {
        // Filament v1.71.6 independently culls camera (including picking) and shadow draws.
        setCullingMode(Material.CullingMode.FRONT_AND_BACK, culling)
      }
    }
    val entity = EntityManager.get().create()
    var vertices: VertexBuffer? = null
    var indices: IndexBuffer? = null
    try {
      val vCount = mesh.positions.size / 3
      val vbBytes = ByteBuffer.allocateDirect(vCount * 20).order(ByteOrder.nativeOrder())
      for (v in 0 until vCount) {
        val base = v * 3
        vbBytes.putFloat(mesh.positions[base])
        vbBytes.putFloat(mesh.positions[base + 1])
        vbBytes.putFloat(mesh.positions[base + 2])
        // Identity quaternion (0, 0, 0, 1) encoded as normalized SHORT4 for LIT depth/VSM variants.
        vbBytes.putShort(0)
        vbBytes.putShort(0)
        vbBytes.putShort(0)
        vbBytes.putShort(32767)
      }
      vbBytes.flip()
      val indexData = ByteBuffer.allocateDirect(mesh.indices.size * 4).order(ByteOrder.nativeOrder())
      indexData.asIntBuffer().put(mesh.indices)
      val vb = VertexBuffer.Builder().vertexCount(vCount).bufferCount(1)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.SHORT4, 12, 20)
        .normalized(VertexBuffer.VertexAttribute.TANGENTS)
        .build(engine)
      vertices = vb
      vb.setBufferAt(engine, 0, vbBytes)
      val ib = IndexBuffer.Builder().indexCount(mesh.indices.size).bufferType(IndexBuffer.Builder.IndexType.UINT)
        .build(engine)
      indices = ib
      ib.setBuffer(engine, indexData)
      transforms.create(entity, parent, IDENTITY)
      RenderableManager.Builder(1)
        .boundingBox(manager.getAxisAlignedBoundingBox(instance, Box()))
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib)
        .material(0, materialInstance)
        .layerMask(0xff, if (visible) 1 else 0)
        .castShadows(true)
        .receiveShadows(false)
        .screenSpaceContactShadows(false)
        .build(engine, entity)
      scene.addEntity(entity)
      manager.setCastShadows(instance, false)
      proxies[source] = Proxy(entity, vb, ib, culling)
      proxyToSource[entity] = source
      return true
    } catch (error: RuntimeException) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      vertices?.let(engine::destroyVertexBuffer)
      indices?.let(engine::destroyIndexBuffer)
      throw error
    }
  }

  private fun buildMaterial(): Material {
    return checkNotNull(
      LumenMaterialCache.getOrCompile(engine, "LumenOpaqueShadowProxy", "lit|cw0|dw1|opt=NONE|v1") { fl ->
        MaterialBuilder().name("LumenOpaqueShadowProxy")
          .platform(MaterialBuilder.Platform.MOBILE)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .optimization(MaterialBuilder.Optimization.NONE)
          .shading(MaterialBuilder.Shading.LIT)
          .colorWrite(false)
          .depthWrite(true)
          .material("void material(inout MaterialInputs material) { prepareMaterial(material); }")
          .build(fl)
      },
    ) { "Could not compile LumenOpaqueShadowProxy" }
  }

  fun setVisible(source: Int, visible: Boolean) {
    val proxy = proxies[source] ?: return
    manager.setLayerMask(manager.getInstance(proxy.entity), 0xff, if (visible) 1 else 0)
  }

  fun beforeMaterialChange() {
    for ((source, proxy) in proxies) {
      if (proxy.active) manager.setCastShadows(manager.getInstance(source), true)
    }
  }

  fun afterMaterialChange() {
    for ((source, proxy) in proxies) {
      val instance = manager.getInstance(source)
      val active = manager.isShadowCaster(instance) && shadowCulling(instance) == proxy.culling
      if (active != proxy.active) manager.setCastShadows(manager.getInstance(proxy.entity), active)
      if (active) manager.setCastShadows(instance, false)
      proxy.active = active
    }
  }

  fun destroy() {
    disposed = true
    worker?.cancel(true)
    handler.removeCallbacksAndMessages(null)
    for (proxy in proxies.values) {
      scene.removeEntity(proxy.entity)
      engine.destroyEntity(proxy.entity)
      EntityManager.get().destroy(proxy.entity)
      engine.destroyVertexBuffer(proxy.vertices)
      engine.destroyIndexBuffer(proxy.indices)
    }
    proxies.clear()
    proxyToSource.clear()
    materials.values.forEach(engine::destroyMaterialInstance)
    materials.clear()
    material?.let(engine::destroyMaterial)
    material = null
  }

  private companion object {
    const val TAG = "LumenSample"
    const val MAX_ENTITY_TRIANGLES = 600_000
    const val MAX_SCENE_TRIANGLES = 1_600_000
    // One GPU resource batch per VSync keeps scene loading responsive. The original
    // renderables keep their shadows until each proxy is ready, so final image quality
    // and shadow coverage are unchanged; only the transition is spread over frames.
    const val MAX_INSTALLS_PER_FRAME = 1
    val STRUCTURE = Regex("wall|slab|roof|floor|ceiling|facade|devor|qavat|beton|стен|кровл|перекрыт", RegexOption.IGNORE_CASE)
    val IDENTITY = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)
    val executor = Executors.newSingleThreadExecutor { runnable ->
      Thread({
        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
        runnable.run()
      }, "Lumen shadow proxy")
    }
  }
}
