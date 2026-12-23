package com.example.viewer_flutter.renderer.environment

import android.util.Log
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.viewport.VisualizationCameraPose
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
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.random.Random

/**
 * Pure GPU-instanced 3D site vegetation.
 * Every tree and shrub shares one of 4 high-quality 3D prototypes (tapered trunks/branches +
 * sculpted curved 3D leaves). Zero flat billboard impostor cards or cutout atlases are created.
 */
internal class VisualizationFoliage(
  private val engine: Engine,
  private val scene: Scene,
  private val center: FloatArray,
  private val half: FloatArray,
  private val groundY: Float,
  private val roadEdge: Float,
  private val castTreeShadows: Boolean = true,
) {
  private val entities = mutableListOf<Int>()
  private val vertexBuffers = mutableListOf<VertexBuffer>()
  private val indexBuffers = mutableListOf<IndexBuffer>()
  private val materials = mutableListOf<Material>()
  private val instances = mutableListOf<MaterialInstance>()
  private var barkMaterialInst: MaterialInstance? = null
  private var leafMaterialInst: MaterialInstance? = null

  private data class Geometry(val vb: VertexBuffer, val ib: IndexBuffer)
  private data class Model(val wood: Geometry, val leaves: Geometry, val bounds: Box)

  private lateinit var bark: MaterialInstance
  private lateinit var leaves: MaterialInstance

  private fun prototype(form: PlantForm): Model {
    val mesh = PlantGenerator(form)
    mesh.generate()
    val b = mesh.foliage.bounds()
    val paddedBounds = Box(
      b.center[0], b.center[1], b.center[2],
      b.halfExtent[0] + 0.35f, b.halfExtent[1] + 0.35f, b.halfExtent[2] + 0.35f,
    )
    return Model(upload(mesh.branches), upload(mesh.foliage), paddedBounds)
  }

  private fun spawnInstance(
    model: Model,
    x: Float,
    z: Float,
    scale: Float,
    yaw: Float,
    castShadows: Boolean,
  ) {
    val entity = EntityManager.get().create()
    entities.add(entity)
    RenderableManager.Builder(2)
      .boundingBox(model.bounds)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, model.leaves.vb, model.leaves.ib)
      .geometry(1, RenderableManager.PrimitiveType.TRIANGLES, model.wood.vb, model.wood.ib)
      .material(0, leaves)
      .material(1, bark)
      .castShadows(castShadows)
      .receiveShadows(true)
      .fog(true)
      .culling(true)
      .build(engine, entity)
    val c = cos(yaw) * scale
    val s = sin(yaw) * scale
    val tm = engine.transformManager
    tm.create(entity)
    tm.setTransform(
      tm.getInstance(entity),
      floatArrayOf(
        c, 0f, s, 0f,
        0f, scale, 0f, 0f,
        -s, 0f, c, 0f,
        x, groundY, z, 1f,
      ),
    )
    scene.addEntity(entity)
  }

  @Suppress("UNUSED_PARAMETER")
  fun updateCamera(pose: VisualizationCameraPose) {
    // All trees stay full 3D instanced prototypes at every distance (no billboard swaps).
  }

  fun load(distantGarden: Boolean = false) {
    val startNs = System.nanoTime()
    MaterialBuilder.init()
    engine.setAutomaticInstancingEnabled(true)

    val barkMat = compileMaterial(
      name = "LumenFoliageBark3D",
      doubleSided = false,
      shader = FoliageAtlasAndShaders.BARK_SHADER,
      vertexShader = FoliageAtlasAndShaders.BARK_VERTEX_SHADER,
    ) {
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windParams")
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windExtra")
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "barkSeason")
    }
    val leafMat = compileMaterial(
      name = "LumenFoliageLeaves3D",
      doubleSided = true,
      shader = FoliageAtlasAndShaders.LEAF_SHADER,
      vertexShader = FoliageAtlasAndShaders.LEAF_VERTEX_SHADER,
    ) {
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "seasonTint")
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "seasonState")
      uniformParameter(MaterialBuilder.UniformType.FLOAT, "windScale")
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windParams")
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windExtra")
    }
    val barkInst = barkMat.createInstance().apply {
      setParameter("windParams", 0.67f, 0.74f, 0.38f, 0f)
      setParameter("windExtra", groundY, 0f, 0f, 0f)
      setParameter("barkSeason", 0f, 0f, 0f, 0f)
    }.also {
      instances.add(it)
      barkMaterialInst = it
    }
    val leafInst = leafMat.createInstance().apply {
      setParameter("seasonTint", 1f, 1f, 1f)
      setParameter("seasonState", 0f, 0f, 0f, 0f)
      setParameter("windScale", 1f)
      setParameter("windParams", 0.67f, 0.74f, 0.38f, 0f)
      setParameter("windExtra", groundY, 0f, 0f, 0f)
    }.also {
      instances.add(it)
      leafMaterialInst = it
    }
    bark = barkInst
    leaves = leafInst

    val models = PlantForm.entries.associateWith(::prototype)
    val grassMesh = FoliageMeshAccumulator()
    val rng = Random(202607)

    val siteSize = maxOf(half[0], half[2], 1f)
    val treeUnit = (0.95f + siteSize / 350f).coerceAtMost(1.75f)
    val marginX = half[0] + 1.2f
    val marginZ = half[2] + 1.2f

    fun isInsideExcluded(x: Float, z: Float): Boolean =
      (abs(x) < marginX && abs(z) < marginZ) || z in (roadEdge - 2.25f)..(roadEdge + 7.2f)

    // 1. Inner & second staggered perimeter rows of hero 3D instanced trees.
    // On giant city-scale scenes (siteSize > 250m), keep foliage sparse so GPU stays at 60 FPS.
    val isGiantSite = siteSize > 250f
    val placedTrees = mutableListOf<SitePlacement>()
    val heroSpacing = if (isGiantSite) 120f * treeUnit else 6.2f * treeUnit
    var heroCount = 0
    val maxRow = if (distantGarden || isGiantSite) 0 else 2
    for (row in 0..maxRow) {
      for (edge in 0..3) {
        val alongX = edge < 2
        val length = if (alongX) half[0] else half[2]
        val count = (2 * length / heroSpacing).toInt().coerceIn(3, if (distantGarden || isGiantSite) 6 else 28)
        val sign = if (edge % 2 == 0) -1f else 1f
        for (i in 0 until count) {
          if (row >= 1 && rng.nextFloat() < 0.25f) continue
          val axis = (i - (count - 1) * .5f + row * .45f + (rng.nextFloat() - .5f) * .22f) *
            max(heroSpacing, 2 * length / count)
          val offset = if (distantGarden) 6.5f + rng.nextFloat() * 8f
          else (4.1f + row * 6.8f + rng.nextFloat() * 1.8f) * treeUnit
          val x = if (alongX) axis else sign * (half[0] + offset)
          val z = if (!alongX) axis else if (sign > 0) roadEdge + 6.2f + offset else -half[2] - offset
          if (isInsideExcluded(x, z) || (z > roadEdge && abs(x) < 3.5f)) continue
          val scale = if (distantGarden) .74f + rng.nextFloat() * .55f
          else treeUnit * (.82f + rng.nextFloat() * .44f)
          if (placedTrees.any {
              val dx = it.x - x
              val dz = it.z - z
              val clearance = 2.05f * (it.scale + scale)
              dx * dx + dz * dz < clearance * clearance
            }) continue
          placedTrees.add(SitePlacement(x, z, scale))
          val species = rng.nextFloat()
          val form = when {
            species < .50f -> PlantForm.OAK
            species < .80f -> PlantForm.PINE
            else -> PlantForm.CYPRESS
          }
          // Only closest perimeter row casts dynamic sun shadows to keep shadow maps blazing fast.
          spawnInstance(
            model = models.getValue(form),
            x = center[0] + x,
            z = center[2] + z,
            scale = scale,
            yaw = rng.nextFloat() * (2f * PI.toFloat()),
            castShadows = castTreeShadows && row == 0,
          )
          heroCount++
        }
      }
    }

    // 2. Shrubs & 3D grass clumps anchored around perimeter trees.
    var placedShrubs = 0
    var placedGrass = 0
    for (tree in placedTrees) {
      val phase = rng.nextFloat() * 6.283f
      val shrubs = if (distantGarden) 5 else if (rng.nextFloat() < .68f) 3 else 0
      for (i in 0 until shrubs + 5) {
        val angle = phase + i * 1.18f
        val radius = tree.scale * (if (i < shrubs) 1.55f else 2.55f)
        val x = tree.x + cos(angle) * radius
        val z = tree.z + sin(angle) * radius
        if (isInsideExcluded(x, z)) continue
        if (i < shrubs) {
          spawnInstance(
            model = models.getValue(PlantForm.SHRUB),
            x = center[0] + x,
            z = center[2] + z,
            scale = .50f + rng.nextFloat() * .38f,
            yaw = angle,
            castShadows = false,
          )
          placedShrubs++
        } else {
          addGrassClump(grassMesh, center[0] + x, groundY, center[2] + z,
            .60f + rng.nextFloat() * .60f, angle, rng)
          placedGrass++
        }
      }
    }

    // 3. Outer park/grove ring: 100% real 3D instanced trees sharing the exact same 4 GPU prototypes.
    val outerTarget = if (isGiantSite) 0 else if (distantGarden) 24 else 110
    val outerMinR = if (distantGarden) siteSize * 1.45f + 42f else siteSize + 19f * treeUnit
    val outerMaxR = outerMinR + max(85f, siteSize * 1.8f)
    var outerPlaced = 0
    var attempts = 0
    while (outerPlaced < outerTarget && attempts < outerTarget * 6) {
      attempts++
      val angle = rng.nextFloat() * (2f * PI.toFloat())
      val t = rng.nextFloat()
      val r = outerMinR + (outerMaxR - outerMinR) * (t * 0.48f + t * t * 0.52f)
      val x = cos(angle) * r
      val z = sin(angle) * r
      if (isInsideExcluded(x, z)) continue
      val scale = treeUnit * (0.92f + rng.nextFloat() * 0.72f)
      if (placedTrees.any {
          val dx = it.x - x
          val dz = it.z - z
          val clearance = 2.6f * (it.scale + scale)
          dx * dx + dz * dz < clearance * clearance
        }) continue
      placedTrees.add(SitePlacement(x, z, scale))
      val species = rng.nextFloat()
      val form = when {
        species < .46f -> PlantForm.OAK
        species < .78f -> PlantForm.PINE
        else -> PlantForm.CYPRESS
      }
      spawnInstance(
        model = models.getValue(form),
        x = center[0] + x,
        z = center[2] + z,
        scale = scale,
        yaw = rng.nextFloat() * (2f * PI.toFloat()),
        castShadows = false,
      )
      outerPlaced++
    }

    if (grassMesh.indexCount > 0) {
      uploadBatch(grassMesh, leafInst, castShadows = false, receiveShadows = true)
    }

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "Pure 3D instanced foliage ready: heroTrees=$heroCount outerTrees=$outerPlaced shrubs=$placedShrubs " +
        "grass=$placedGrass (0 impostors, 0 atlas, ${models.size} shared GPU prototypes) in ${elapsedMs}ms",
    )
  }

  fun setWind(wind: WindController.Snapshot) {
    barkMaterialInst?.setParameter("windParams", wind.dirX, wind.dirZ, wind.effectiveStrength, wind.phase)
    leafMaterialInst?.setParameter("windParams", wind.dirX, wind.dirZ, wind.effectiveStrength, wind.phase)
  }

  fun setVisible(visible: Boolean) {
    val rm = engine.renderableManager
    val mask = if (visible) 1 else 0
    for (entity in entities) {
      val inst = rm.getInstance(entity)
      if (inst != 0) rm.setLayerMask(inst, 0xff, mask)
    }
  }

  @Suppress("UNUSED_PARAMETER")
  fun updateLighting(season: String, altitude: Double, clouds: Float) {
    val (r, g, b) = when (season) {
      "spring" -> Triple(0.98f, 1.12f, 0.90f)
      "autumn" -> Triple(1.24f, 0.92f, 0.64f)
      "winter" -> Triple(0.84f, 0.92f, 1.02f)
      else -> Triple(0.98f, 1.06f, 0.94f)
    }
    val (seasonId, frost) = when (season) {
      "spring" -> 1f to 0f
      "autumn" -> 2f to 0f
      "winter" -> 3f to 0.78f
      else -> 0f to 0f
    }
    leafMaterialInst?.setParameter("seasonTint", r, g, b)
    leafMaterialInst?.setParameter("seasonState", seasonId, frost, 0f, 0f)
    barkMaterialInst?.setParameter("barkSeason", frost, 0f, 0f, 0f)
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
  }

  private fun compileMaterial(
    name: String,
    doubleSided: Boolean,
    shader: String,
    vertexShader: String? = null,
    configure: MaterialBuilder.() -> Unit = {},
  ): Material {
    val vsTag = vertexShader?.let { "|vs=${it.length}:${it.hashCode()}" } ?: ""
    val mat = checkNotNull(
      LumenMaterialCache.getOrCompile(engine, name, "foliage3d|ds=$doubleSided|opt=PERF$vsTag|$shader") { fl ->
        val builder = MaterialBuilder().name(name)
          .shading(MaterialBuilder.Shading.LIT)
          .doubleSided(doubleSided)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .require(MaterialBuilder.VertexAttribute.UV0)
          .require(MaterialBuilder.VertexAttribute.COLOR)
        builder.apply(configure)
        if (vertexShader != null) {
          builder.materialVertex(vertexShader)
        }
        builder.material(shader).build(fl)
      },
    ) { "Could not compile $name" }
    return mat.also(materials::add)
  }

  private fun uploadBatch(
    mesh: FoliageMeshAccumulator,
    material: MaterialInstance,
    castShadows: Boolean,
    receiveShadows: Boolean,
  ) {
    val geometry = upload(mesh)
    val entity = EntityManager.get().create()
    entities.add(entity)
    RenderableManager.Builder(1)
      .boundingBox(mesh.bounds())
      .culling(true).fog(true)
      .castShadows(castShadows).receiveShadows(receiveShadows)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, geometry.vb, geometry.ib)
      .material(0, material)
      .build(engine, entity)
    scene.addEntity(entity)
  }

  private fun upload(mesh: FoliageMeshAccumulator): Geometry {
    val stride = 52
    val vCount = mesh.vertexCount
    val vBuf = ByteBuffer.allocateDirect(vCount * stride).order(ByteOrder.nativeOrder())
    for (i in 0 until mesh.floatSize) vBuf.putFloat(mesh.vertexFloats[i])
    vBuf.flip()

    val vb = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(vCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, stride)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, stride)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, stride)
      .attribute(VertexBuffer.VertexAttribute.COLOR, 0, VertexBuffer.AttributeType.FLOAT4, 36, stride)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vBuf); vertexBuffers.add(it) }

    val iCount = mesh.indexCount
    val compact = vCount <= 65535
    val iBuf = ByteBuffer.allocateDirect(iCount * (if (compact) 2 else 4)).order(ByteOrder.nativeOrder())
    if (compact) {
      for (i in 0 until iCount) iBuf.putShort(mesh.indices[i].toShort())
    } else {
      for (i in 0 until iCount) iBuf.putInt(mesh.indices[i])
    }
    iBuf.flip()

    val ib = IndexBuffer.Builder()
      .indexCount(iCount)
      .bufferType(if (compact) IndexBuffer.Builder.IndexType.USHORT else IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
      .also { it.setBuffer(engine, iBuf); indexBuffers.add(it) }

    return Geometry(vb, ib)
  }
}
