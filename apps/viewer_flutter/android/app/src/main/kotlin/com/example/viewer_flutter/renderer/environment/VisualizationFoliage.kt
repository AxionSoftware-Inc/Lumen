package com.example.viewer_flutter.renderer.environment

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
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.random.Random
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.viewport.VisualizationCameraPose

/** Site vegetation shares species geometry and a cutout atlas across detail levels. */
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
  private var foliageAtlas: Texture? = null
  private var leafMaterialInst: MaterialInstance? = null
  private var impostorMaterialInst: MaterialInstance? = null

  private data class Geometry(val vb: VertexBuffer, val ib: IndexBuffer)
  private data class Model(val wood: Geometry, val leaves: Geometry, val sprays: Geometry, val distant: Geometry)
  private data class Plant(
    val entity: Int, val model: Model, val x: Float, val z: Float, val scale: Float,
    val shrub: Boolean, var level: Int = 2,
  )
  private val plants = mutableListOf<Plant>()
  private lateinit var bark: MaterialInstance
  private lateinit var leaves: MaterialInstance
  private lateinit var distant: MaterialInstance

  private fun prototype(form: PlantForm): Model {
    val mesh = PlantGenerator(form)
    mesh.generate()
    val silhouette = FoliageMeshAccumulator()
    val height = when (form) {
      PlantForm.OAK -> 6.1f
      PlantForm.PINE -> 6.8f
      PlantForm.CYPRESS -> 5.7f
      PlantForm.SHRUB -> 1.05f
    }
    val width = when (form) {
      PlantForm.OAK -> 5.4f
      PlantForm.PINE -> 4.4f
      PlantForm.CYPRESS -> 1.9f
      PlantForm.SHRUB -> 1.9f
    }
    if (form == PlantForm.SHRUB) {
      addCrossedLeafCluster(silhouette, 0f, .52f, 0f, .96f, height, 0f,
        .02f, .02f, .48f, .48f, .105f, .21f, .05f, .35f)
    } else {
      addTreeImpostor(silhouette, 0f, 0f, 0f, width, height, 0f, form != PlantForm.OAK, 1f)
      addCrossedLeafCluster(silhouette, 0f, height * .64f, 0f, width * .44f, height * .5f,
        .65f, .02f, .02f, .48f, .48f, .08f, .17f, .042f, .4f)
    }
    return Model(upload(mesh.branches), upload(mesh.foliage), upload(mesh.sprays), upload(silhouette))
  }

  private fun plant(model: Model, x: Float, z: Float, scale: Float, yaw: Float, shrub: Boolean) {
    val entity = EntityManager.get().create()
    entities.add(entity)
    val radius = if (shrub) 1.4f else 3.8f
    val full = model.distant
    RenderableManager.Builder(2)
      .boundingBox(Box(0f, radius, 0f, radius, radius + .1f, radius))
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, full.vb, full.ib)
      .geometry(1, RenderableManager.PrimitiveType.TRIANGLES, model.wood.vb, model.wood.ib, 0, 0)
      .material(0, distant).material(1, bark)
      .castShadows(false).receiveShadows(true).fog(true).culling(true)
      .build(engine, entity)
    val c = cos(yaw) * scale
    val s = sin(yaw) * scale
    val tm = engine.transformManager
    tm.create(entity)
    tm.setTransform(tm.getInstance(entity), floatArrayOf(
      c, 0f, s, 0f, 0f, scale, 0f, 0f, -s, 0f, c, 0f, x, groundY, z, 1f,
    ))
    plants.add(Plant(entity, model, x, z, scale, shrub))
    scene.addEntity(entity)
  }

  fun updateCamera(pose: VisualizationCameraPose) {
    val manager = engine.renderableManager
    for (plant in plants) {
      val dx = pose.x - plant.x
      val dz = pose.z - plant.z
      val dy = pose.y - groundY - plant.scale * (if (plant.shrub) .5 else 3.0)
      val size = plant.scale * (if (plant.shrub) .36 else 1.0)
      val distance2 = (dx * dx + dy * dy + dz * dz) / (size * size)
      // Hysteresis prevents repeated geometry swaps while orbiting at a boundary.
      // Keep foreground/street trees in full 3D longer so low-angle views stay lush and crisp.
      val near = if (plant.level == 0) 24.0 else 20.0
      val middle = if (plant.level == 2) 62.0 else 74.0
      val level = when {
        distance2 < near * near -> 0
        distance2 < middle * middle -> 1
        else -> 2
      }
      if (level == plant.level) continue
      val model = plant.model
      val crown = when (level) {
        0 -> model.leaves
        1 -> model.sprays
        else -> model.distant
      }
      val instance = manager.getInstance(plant.entity)
      val triangles = RenderableManager.PrimitiveType.TRIANGLES
      manager.setGeometryAt(instance, 0, triangles, crown.vb, crown.ib)
      manager.setMaterialInstanceAt(instance, 0, if (level == 2) distant else leaves)
      manager.setGeometryAt(instance, 1, triangles, model.wood.vb, model.wood.ib, 0,
        if (level == 2) 0 else model.wood.ib.indexCount)
      manager.setCastShadows(instance, castTreeShadows && level < 2)
      plant.level = level
    }
  }

  fun load(distantGarden: Boolean = false) {
    val startNs = System.nanoTime()
    MaterialBuilder.init()

    val atlas = FoliageAtlasAndShaders.buildFoliageAtlas(engine).also { foliageAtlas = it }
    val sampler = TextureSampler(
      TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
      TextureSampler.MagFilter.LINEAR,
      TextureSampler.WrapMode.CLAMP_TO_EDGE,
    )

    val barkMat = compileMaterial("LumenFoliageBark", masked = false, doubleSided = false, shader = FoliageAtlasAndShaders.BARK_SHADER)
    val leafMat = compileMaterial(
      name = "LumenFoliageLeaves",
      masked = true,
      doubleSided = true,
      shader = FoliageAtlasAndShaders.LEAF_SHADER,
      vertexShader = FoliageAtlasAndShaders.LEAF_VERTEX_SHADER,
    ) {
      samplerParameter(
        MaterialBuilder.SamplerType.SAMPLER_2D,
        MaterialBuilder.SamplerFormat.FLOAT,
        MaterialBuilder.ParameterPrecision.DEFAULT,
        "atlas",
      )
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "seasonTint")
      uniformParameter(MaterialBuilder.UniformType.FLOAT, "windScale")
      uniformParameter(MaterialBuilder.UniformType.FLOAT, "canopyLight")
    }
    val barkInst = barkMat.createInstance().also(instances::add)
    val leafInst = leafMat.createInstance().apply {
      setParameter("atlas", atlas, sampler)
      setParameter("seasonTint", 1f, 1f, 1f)
      setParameter("windScale", 1f)
      setParameter("canopyLight", -1f)
    }.also {
      instances.add(it)
      leafMaterialInst = it
    }
    val impostorInst = leafMat.createInstance().apply {
      setParameter("atlas", atlas, sampler)
      setParameter("seasonTint", 1f, 1f, 1f)
      setParameter("windScale", 0.35f)
      setParameter("canopyLight", .55f)
    }.also {
      instances.add(it)
      impostorMaterialInst = it
    }

    val siteSize = maxOf(half[0], half[2], 1f)
    // GLB world units are metres. Keep mature trees in scale with the 6.2 m road.
    val treeUnit = (0.95f + siteSize / 350f).coerceAtMost(1.75f)
    val marginX = half[0] + 1.2f
    val marginZ = half[2] + 1.2f
    bark = barkInst
    leaves = leafInst
    distant = impostorInst
    val models = PlantForm.entries.associateWith(::prototype)
    val leafMesh = FoliageMeshAccumulator()
    val impostorMesh = FoliageMeshAccumulator()
    val rng = Random(202607)

    fun isInsideExcluded(x: Float, z: Float): Boolean =
      (abs(x) < marginX && abs(z) < marginZ) || z in (roadEdge - 2.25f)..(roadEdge + 7.2f)

    // Staggered planting beds follow all four boundaries, including long narrow sites.
    // Reserve the first row for street trees; a second broken row softens the skyline.
    val trees = mutableListOf<SitePlacement>()
    val spacing = 6.6f * treeUnit
    // Keep the near field clear when looking out through a window. The garden
    // lives beyond the imported bounds and never enters interior shadow maps.
    for (row in 0..(if (distantGarden) 0 else 1)) {
      for (edge in 0..3) {
        val alongX = edge < 2
        val length = if (alongX) half[0] else half[2]
        val count = (2 * length / spacing).toInt().coerceIn(3, if (distantGarden) 8 else 28)
        val sign = if (edge % 2 == 0) -1f else 1f
        for (i in 0 until count) {
          if (row == 1 && rng.nextFloat() < .28f) continue
          val axis = (i - (count - 1) * .5f + row * .45f + (rng.nextFloat() - .5f) * .18f) *
            max(spacing, 2 * length / count)
          val offset = if (distantGarden) 6.5f + rng.nextFloat() * 8f
            else (4.1f + row * 6f + rng.nextFloat() * 1.4f) * treeUnit
          val x = if (alongX) axis else sign * (half[0] + offset)
          val z = if (!alongX) axis else if (sign > 0) roadEdge + 6.2f + offset else -half[2] - offset
          if (isInsideExcluded(x, z) || (z > roadEdge && abs(x) < 3.5f)) continue
          val scale = if (distantGarden) .72f + rng.nextFloat() * .55f
            else treeUnit * (.79f + rng.nextFloat() * .39f)
          if (trees.any {
              val dx = it.x - x
              val dz = it.z - z
              val clearance = 2.25f * (it.scale + scale)
              dx * dx + dz * dz < clearance * clearance
            }) continue
          trees.add(SitePlacement(x, z, scale))
        }
      }
    }
    for ((x, z, scale) in trees) {
      val yaw = rng.nextFloat() * (2f * PI.toFloat())
      val species = rng.nextFloat()
      val form = when {
        species < .52f -> PlantForm.OAK
        species < .82f -> PlantForm.PINE
        else -> PlantForm.CYPRESS
      }
      plant(models.getValue(form), center[0] + x, center[2] + z, scale, yaw, false)
    }

    var placedShrubs = 0
    var placedGrass = 0
    for (tree in trees) {
      val phase = rng.nextFloat() * 6.283f
      val shrubs = if (distantGarden) 5 else if (rng.nextFloat() < .65f) 3 else 0
      for (i in 0 until shrubs + 4) {
        val angle = phase + i * 1.18f
        val radius = tree.scale * (if (i < shrubs) 1.55f else 2.5f)
        val x = tree.x + cos(angle) * radius
        val z = tree.z + sin(angle) * radius
        if (isInsideExcluded(x, z)) continue
        if (i < shrubs) {
          plant(models.getValue(PlantForm.SHRUB), center[0] + x, center[2] + z,
            .48f + rng.nextFloat() * .35f, angle, true)
          placedShrubs++
        } else {
          addGrassClump(leafMesh, center[0] + x, groundY, center[2] + z,
            .55f + rng.nextFloat() * .55f, angle, rng)
          placedGrass++
        }
      }
    }

    // Distant groves use two crossed silhouettes each and never enter the shadow pass.
    val horizonCount = if (distantGarden) 80 else (siteSize * 3).toInt().coerceIn(320, 1100)
    val horizonMinR = if (distantGarden) siteSize * 1.42f + 48f else siteSize + 16f * treeUnit
    val horizonMaxR = horizonMinR + max(80f, siteSize * 1.5f)
    var placedHorizon = 0
    var attempts = 0
    while (placedHorizon < horizonCount && attempts < horizonCount * 4) {
      attempts++
      val angle = rng.nextFloat() * (2f * PI.toFloat())
      val t = rng.nextFloat()
      val r = horizonMinR + (horizonMaxR - horizonMinR) * (t * 0.45f + t * t * 0.55f)
      val x = cos(angle) * r
      val z = sin(angle) * r
      if (isInsideExcluded(x, z)) continue
      val h = treeUnit * (4.8f + rng.nextFloat() * 4.4f)
      val isPine = rng.nextFloat() < 0.32f
      val w = h * (if (isPine) .38f else .74f + rng.nextFloat() * .24f)
      val shade = 0.72f + rng.nextFloat() * 0.36f
      addTreeImpostor(impostorMesh, center[0] + x, groundY, center[2] + z, w, h, rng.nextFloat() * 6.28f, isPine, shade)
      placedHorizon++
    }

    if (leafMesh.indexCount > 0) {
      uploadBatch(leafMesh, leafInst, castShadows = castTreeShadows, receiveShadows = true)
    }
    if (impostorMesh.indexCount > 0) {
      uploadBatch(impostorMesh, impostorInst, castShadows = false, receiveShadows = false)
    }

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    val totalTris = (leafMesh.indexCount + impostorMesh.indexCount) / 3
    Log.i(
      "LumenSample",
      "Procedural foliage ready: 3dTrees=${trees.size} shrubs=$placedShrubs grass=$placedGrass " +
        "horizonForest=$placedHorizon ($totalTris grass and horizon triangles, ${models.size} shared models) in ${elapsedMs}ms",
    )
  }

  fun setVisible(visible: Boolean) {
    val rm = engine.renderableManager
    val mask = if (visible) 1 else 0
    for (entity in entities) {
      val inst = rm.getInstance(entity)
      if (inst != 0) rm.setLayerMask(inst, 0xff, mask)
    }
  }

  fun updateLighting(season: String, altitude: Double, clouds: Float) {
    val daylight = ((altitude + 5.0) / 40.0).coerceIn(0.0, 1.0).toFloat()
    impostorMaterialInst?.setParameter("canopyLight", .015f + daylight * (.72f - .24f * clouds))
    val (r, g, b) = when (season) {
      "spring" -> Triple(1.04f, 1.12f, 0.95f)
      "autumn" -> Triple(1.38f, 0.86f, 0.54f)
      "winter" -> Triple(0.86f, 0.90f, 0.95f)
      else -> Triple(1.0f, 1.0f, 1.0f)
    }
    leafMaterialInst?.setParameter("seasonTint", r, g, b)
    impostorMaterialInst?.setParameter("seasonTint", r, g, b)
  }

  fun destroy() {
    for (entity in entities) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    plants.clear()
    entities.clear()
    vertexBuffers.forEach(engine::destroyVertexBuffer)
    vertexBuffers.clear()
    indexBuffers.forEach(engine::destroyIndexBuffer)
    indexBuffers.clear()
    instances.forEach(engine::destroyMaterialInstance)
    instances.clear()
    materials.forEach(engine::destroyMaterial)
    materials.clear()
    foliageAtlas?.let(engine::destroyTexture)
    foliageAtlas = null
  }

  private fun compileMaterial(
    name: String,
    masked: Boolean,
    doubleSided: Boolean,
    shader: String,
    vertexShader: String? = null,
    configure: MaterialBuilder.() -> Unit = {},
  ): Material {
    val vsTag = vertexShader?.let { "|vs=${it.length}:${it.hashCode()}" } ?: ""
    val mat = checkNotNull(
      LumenMaterialCache.getOrCompile(engine, name, "foliage|m=$masked|ds=$doubleSided|opt=PERF$vsTag|$shader") { fl ->
        val builder = MaterialBuilder().name(name)
          .shading(MaterialBuilder.Shading.LIT)
          .doubleSided(doubleSided)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .require(MaterialBuilder.VertexAttribute.UV0)
          .require(MaterialBuilder.VertexAttribute.COLOR)
        if (masked) {
          builder.blending(MaterialBuilder.BlendingMode.MASKED).maskThreshold(0.32f)
        }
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
