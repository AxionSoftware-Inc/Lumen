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
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random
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
      val near = if (plant.level == 0) 15.0 else 12.0
      val middle = if (plant.level == 2) 38.0 else 45.0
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

    val atlas = buildFoliageAtlas(engine).also { foliageAtlas = it }
    val sampler = TextureSampler(
      TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
      TextureSampler.MagFilter.LINEAR,
      TextureSampler.WrapMode.CLAMP_TO_EDGE,
    )

    val barkMat = compileMaterial("LumenFoliageBark", masked = false, doubleSided = false, shader = BARK_SHADER)
    val leafMat = compileMaterial("LumenFoliageLeaves", masked = true, doubleSided = true, shader = LEAF_SHADER) {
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
    configure: MaterialBuilder.() -> Unit = {},
  ): Material {
    val builder = MaterialBuilder().name(name)
      .shading(MaterialBuilder.Shading.LIT)
      .doubleSided(doubleSided)
      .targetApi(MaterialBuilder.TargetApi.OPENGL)
      .platform(MaterialBuilder.Platform.MOBILE)
      .optimization(MaterialBuilder.Optimization.NONE)
      .flipUV(false)
      .require(MaterialBuilder.VertexAttribute.UV0)
      .require(MaterialBuilder.VertexAttribute.COLOR)
    if (masked) {
      builder.blending(MaterialBuilder.BlendingMode.MASKED).maskThreshold(0.32f)
    }
    val pkg = builder.apply(configure).material(shader).build(engine)
    check(pkg.isValid) { "Could not compile $name" }
    val payload = pkg.buffer
    return Material.Builder().payload(payload, payload.remaining()).build(engine).also(materials::add)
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

/** Fast flat-array mesh builder for merged foliage batches (avoids GC churn). */
internal class FoliageMeshAccumulator {
  var vertexFloats = FloatArray(4096 * 13)
  var floatSize = 0
  var indices = IntArray(6144)
  var indexCount = 0

  private var minX = Float.POSITIVE_INFINITY
  private var minY = Float.POSITIVE_INFINITY
  private var minZ = Float.POSITIVE_INFINITY
  private var maxX = Float.NEGATIVE_INFINITY
  private var maxY = Float.NEGATIVE_INFINITY
  private var maxZ = Float.NEGATIVE_INFINITY

  val vertexCount: Int get() = floatSize / 13

  fun addVertex(
    x: Float, y: Float, z: Float,
    nx: Float, ny: Float, nz: Float,
    u: Float, v: Float,
    r: Float, g: Float, b: Float, windWeight: Float,
  ): Int {
    if (floatSize + 13 > vertexFloats.size) {
      vertexFloats = vertexFloats.copyOf(vertexFloats.size * 2)
    }
    if (x < minX) minX = x; if (x > maxX) maxX = x
    if (y < minY) minY = y; if (y > maxY) maxY = y
    if (z < minZ) minZ = z; if (z > maxZ) maxZ = z

    // Pack normal into tangent-frame quaternion (Filament convention).
    val len = sqrt(nx * nx + ny * ny + nz * nz).coerceAtLeast(1e-5f)
    val nnx = nx / len; val nny = ny / len; val nnz = nz / len
    val w = sqrt(((1f + nnz) * 0.5f).coerceAtLeast(0f))
    val tx = if (w < 1e-4f) 1f else -nny / (2f * w)
    val ty = if (w < 1e-4f) 0f else nnx / (2f * w)

    val idx = vertexCount
    val o = floatSize
    vertexFloats[o] = x; vertexFloats[o + 1] = y; vertexFloats[o + 2] = z
    vertexFloats[o + 3] = tx; vertexFloats[o + 4] = ty; vertexFloats[o + 5] = 0f; vertexFloats[o + 6] = w
    vertexFloats[o + 7] = u; vertexFloats[o + 8] = v
    vertexFloats[o + 9] = r; vertexFloats[o + 10] = g; vertexFloats[o + 11] = b; vertexFloats[o + 12] = windWeight
    floatSize += 13
    return idx
  }

  fun addTri(a: Int, b: Int, c: Int) {
    if (indexCount + 3 > indices.size) {
      indices = indices.copyOf(indices.size * 2)
    }
    indices[indexCount++] = a
    indices[indexCount++] = b
    indices[indexCount++] = c
  }

  fun addQuad(a: Int, b: Int, c: Int, d: Int) {
    addTri(a, b, c)
    addTri(a, c, d)
  }

  fun bounds(): Box {
    if (vertexCount == 0) return Box(0f, 0f, 0f, 1f, 1f, 1f)
    return Box(
      (minX + maxX) * 0.5f, (minY + maxY) * 0.5f, (minZ + maxZ) * 0.5f,
      ((maxX - minX) * 0.5f).coerceAtLeast(0.5f),
      ((maxY - minY) * 0.5f).coerceAtLeast(0.5f),
      ((maxZ - minZ) * 0.5f).coerceAtLeast(0.5f),
    )
  }
}

internal fun addTaperedStem(
  mesh: FoliageMeshAccumulator,
  x0: Float, y0: Float, z0: Float,
  x1: Float, y1: Float, z1: Float,
  r0: Float, r1: Float,
  segments: Int,
  cr: Float, cg: Float, cb: Float,
) {
  val dx = x1 - x0; val dy = y1 - y0; val dz = z1 - z0
  val len = sqrt(dx * dx + dy * dy + dz * dz).coerceAtLeast(1e-4f)
  val ax = dx / len; val ay = dy / len; val az = dz / len
  // Pick orthogonal basis (u, v) around axis.
  val rx = if (abs(az) < 0.9f) 0f else 1f
  val ry = 0f
  val rz = if (abs(az) < 0.9f) 1f else 0f
  var ux = ay * rz - az * ry
  var uy = az * rx - ax * rz
  var uz = ax * ry - ay * rx
  val uLen = sqrt(ux * ux + uy * uy + uz * uz).coerceAtLeast(1e-4f)
  ux /= uLen; uy /= uLen; uz /= uLen
  val vx = ay * uz - az * uy
  val vy = az * ux - ax * uz
  val vz = ax * uy - ay * ux

  val bottom = IntArray(segments + 1)
  val top = IntArray(segments + 1)
  for (i in 0..segments) {
    val a = (i.toFloat() / segments) * (2f * PI.toFloat())
    val ca = cos(a); val sa = sin(a)
    val nx = ux * ca + vx * sa
    val ny = uy * ca + vy * sa
    val nz = uz * ca + vz * sa
    val u = i.toFloat() / segments
    bottom[i] = mesh.addVertex(x0 + nx * r0, y0 + ny * r0, z0 + nz * r0, nx, ny, nz, u, 0f, cr * 0.85f, cg * 0.85f, cb * 0.85f, 0f)
    top[i] = mesh.addVertex(x1 + nx * r1, y1 + ny * r1, z1 + nz * r1, nx, ny, nz, u, 1f, cr, cg, cb, 0f)
  }
  for (i in 0 until segments) {
    mesh.addQuad(bottom[i], bottom[i + 1], top[i + 1], top[i])
  }
}

internal fun addCrossedLeafCluster(
  mesh: FoliageMeshAccumulator,
  cx: Float, cy: Float, cz: Float,
  radius: Float, height: Float,
  yaw: Float,
  u0: Float, v0: Float, u1: Float, v1: Float,
  cr: Float, cg: Float, cb: Float,
  windWeight: Float,
) {
  // 2 crossed vertical cards + 1 horizontal crown cap card for lush volumetric fullness from all angles.
  for (plane in 0..1) {
    val a = yaw + plane * (PI.toFloat() * 0.5f)
    val dx = cos(a) * radius
    val dz = sin(a) * radius
    val nx = -sin(a) * 0.45f
    val nz = cos(a) * 0.45f
    val halfH = height * 0.5f
    val vA = mesh.addVertex(cx - dx, cy - halfH, cz - dz, nx, 0.55f, nz, u0, v1, cr * 0.76f, cg * 0.78f, cb * 0.76f, windWeight * 0.6f)
    val vB = mesh.addVertex(cx + dx, cy - halfH, cz + dz, nx, 0.55f, nz, u1, v1, cr * 0.76f, cg * 0.78f, cb * 0.76f, windWeight * 0.6f)
    val vC = mesh.addVertex(cx + dx, cy + halfH, cz + dz, nx, 0.92f, nz, u1, v0, cr * 1.12f, cg * 1.12f, cb * 1.05f, windWeight)
    val vD = mesh.addVertex(cx - dx, cy + halfH, cz - dz, nx, 0.92f, nz, u0, v0, cr * 1.12f, cg * 1.12f, cb * 1.05f, windWeight)
    mesh.addQuad(vA, vB, vC, vD)
  }
  // Slightly tilted top-canopy card so aerial views look rich and leafy instead of thin X-crosses.
  val ca = cos(yaw + 0.4f) * radius * 0.92f
  val sa = sin(yaw + 0.4f) * radius * 0.92f
  val capY = cy + height * 0.16f
  val c0 = mesh.addVertex(cx - ca, capY, cz - sa, 0f, 1f, 0f, u0, v0, cr * 1.08f, cg * 1.08f, cb * 1.02f, windWeight)
  val c1 = mesh.addVertex(cx + sa, capY + height * 0.08f, cz - ca, 0f, 1f, 0f, u1, v0, cr * 1.14f, cg * 1.14f, cb * 1.06f, windWeight)
  val c2 = mesh.addVertex(cx + ca, capY, cz + sa, 0f, 1f, 0f, u1, v1, cr * 1.06f, cg * 1.06f, cb * 1.00f, windWeight)
  val c3 = mesh.addVertex(cx - sa, capY - height * 0.06f, cz + ca, 0f, 1f, 0f, u0, v1, cr * 0.98f, cg * 0.98f, cb * 0.95f, windWeight)
  mesh.addQuad(c0, c1, c2, c3)
}

private fun addGrassClump(
  leaves: FoliageMeshAccumulator,
  x: Float, y: Float, z: Float,
  s: Float, yaw: Float, rng: Random,
) {
  val cr = 0.09f + rng.nextFloat() * 0.04f
  val cg = 0.21f + rng.nextFloat() * 0.07f
  val cb = 0.045f + rng.nextFloat() * 0.02f
  // Independent tapered blades sample the opaque centre of the atlas trunk.
  for (blade in 0 until 11) {
    val angle = yaw + blade * 2.4f
    val dx = cos(angle)
    val dz = sin(angle)
    val spread = rng.nextFloat() * .20f * s
    val bx = x + spread * dx
    val bz = z + spread * dz
    val width = .022f * s
    val height = (.12f + .21f * rng.nextFloat()) * s
    val left = leaves.addVertex(bx - dz * width, y, bz + dx * width, dx, 1f, dz,
      .25f, .96f, cr, cg, cb, 0f)
    val right = leaves.addVertex(bx + dz * width, y, bz - dx * width, dx, 1f, dz,
      .25f, .96f, cr, cg, cb, 0f)
    val tip = leaves.addVertex(bx + dx * height * .52f, y + height, bz + dz * height * .52f,
      dx, 1f, dz, .25f, .96f, cr * 2f, cg * 2f, cb * 2f, .4f)
    leaves.addTri(left, right, tip)
  }
}

/** Ultra-lightweight 4-triangle crossed-card tree impostor for horizon forest (atlas quadrant 1,1 or 0,1). */
private fun addTreeImpostor(
  mesh: FoliageMeshAccumulator,
  x: Float, y: Float, z: Float,
  width: Float, height: Float,
  yaw: Float, isPine: Boolean, shade: Float,
) {
  val u0 = if (isPine) 0.02f else 0.52f
  val u1 = if (isPine) 0.48f else 0.98f
  val v0 = 0.52f
  val v1 = 0.98f
  val cr = (if (isPine) 0.075f else 0.115f) * shade
  val cg = (if (isPine) 0.185f else 0.235f) * shade
  val cb = (if (isPine) 0.068f else 0.060f) * shade
  val hw = width * 0.5f
  for (plane in 0..1) {
    val a = yaw + plane * (PI.toFloat() * 0.5f)
    val dx = cos(a) * hw
    val dz = sin(a) * hw
    // Outward-tilted spherical crown normals so sunlight shades one side and shadows the other!
    val nx = -sin(yaw) * 0.22f
    val nz = cos(yaw) * 0.22f
    val vA = mesh.addVertex(x - dx, y, z - dz, nx, 0.35f, nz, u0, v1, cr * 0.72f, cg * 0.75f, cb * 0.72f, 0f)
    val vB = mesh.addVertex(x + dx, y, z + dz, nx, 0.35f, nz, u1, v1, cr * 0.72f, cg * 0.75f, cb * 0.72f, 0f)
    val vC = mesh.addVertex(x + dx, y + height, z + dz, nx, 0.90f, nz, u1, v0, cr * 1.15f, cg * 1.15f, cb * 1.08f, 0.6f)
    val vD = mesh.addVertex(x - dx, y + height, z - dz, nx, 0.90f, nz, u0, v0, cr * 1.15f, cg * 1.15f, cb * 1.08f, 0.6f)
    mesh.addQuad(vA, vB, vC, vD)
  }
}

/**
 * Generates a 512x512 RGBA8 botanical foliage atlas:
 * - (0,0) Top-Left: Broadleaf oak/maple leaf-cluster spray (crisp individual leaves + dappled gaps)
 * - (1,0) Top-Right: Pine/spruce needle bough & grass blades
 * - (0,1) Bottom-Left: Full columnar Cypress / Pine tree silhouette (with trunk)
 * - (1,1) Bottom-Right: Full Broadleaf Oak tree impostor silhouette (with trunk + rounded crown)
 */
private fun buildFoliageAtlas(engine: Engine): Texture {
  val size = 512
  val half = size / 2
  val pixels = ByteBuffer.allocateDirect(size * size * 4)

  fun hash(x: Int, y: Int, seed: Int): Float {
    var k = x * 374761393 + y * 668265263 + seed * 69069
    k = (k xor (k ushr 13)) * 1274126177
    return ((k xor (k ushr 16)) and 0xffff) / 65535f
  }

  // Rasterize each pointed leaf only inside its own small bounding box.
  val canopy = FloatArray(half * half)
  val leafRng = Random(4041)
  repeat(440) {
    val angle = leafRng.nextFloat() * 6.283f
    val radius = sqrt(leafRng.nextFloat()) * half * (.36f + .045f * sin(angle * 7f))
    val cx = half * .5f + cos(angle) * radius
    val cy = half * .5f + sin(angle) * radius
    val turn = angle + (leafRng.nextFloat() - .5f) * 2.6f
    val dx = cos(turn)
    val dy = sin(turn)
    val length = half * (.029f + .029f * leafRng.nextFloat())
    val shade = .52f + .42f * leafRng.nextFloat()
    val y0 = (cy - length).toInt().coerceIn(0, half - 1)
    val y1 = (cy + length).toInt().coerceIn(0, half - 1)
    val x0 = (cx - length).toInt().coerceIn(0, half - 1)
    val x1 = (cx + length).toInt().coerceIn(0, half - 1)
    for (y in y0..y1) {
      for (x in x0..x1) {
        val along = ((x - cx) * dx + (y - cy) * dy) / length
        val across = ((y - cy) * dx - (x - cx) * dy) / length
        if (abs(across) < .49f * (1f - along * along)) {
          val vein = if (abs(across) < .045f) .13f else 0f
          canopy[y * half + x] = shade + across * .32f + vein
        }
      }
    }
  }

  for (py in 0 until size) {
    val qy = if (py < half) 0 else 1
    val lv = (py % half + 0.5f) / half // 0 = top, 1 = bottom
    for (px in 0 until size) {
      val qx = if (px < half) 0 else 1
      val lu = (px % half + 0.5f) / half

      var alpha = 0f
      var lum = 1f
      var barkMix = 0f

      when {
        // Quadrant (0,0): Broadleaf Oak leaf-cluster
        qx == 0 && qy == 0 -> {
          val value = canopy[py * half + px]
          alpha = if (value > 0f) 1f else 0f
          lum = if (value > 0f) value else .68f
        }
        // Quadrant (1,0): Pine bough / grass blades
        qx == 1 && qy == 0 -> {
          val cx = abs(lu - 0.5f)
          val coneWidth = 0.06f + lv * 0.42f
          val edgeNoise = (hash(px / 2, py / 2, 17) - 0.5f) * 0.14f
          val needle = sin((lu * 24f + lv * 14f) * PI.toFloat()) * 0.5f + 0.5f
          val inCone = cx < (coneWidth + edgeNoise) && lv > 0.06f && lv < 0.96f
          alpha = if (inCone && (cx < coneWidth * 0.65f || needle > 0.32f)) 1f else 0f
          lum = (0.72f + 0.35f * (1f - lv * 0.5f)) * (0.85f + 0.25f * needle)
        }
        // Quadrant (0,1): Full Cypress / Conifer Tree Impostor (with trunk)
        qx == 0 && qy == 1 -> {
          val cx = abs(lu - 0.5f)
          if (lv > 0.82f && cx < 0.055f) {
            alpha = 1f; lum = 0.55f; barkMix = 1f
          } else if (lv in 0.06f..0.86f) {
            val t = (lv - 0.06f) / 0.80f
            val profile = sin(t * PI.toFloat()).coerceAtLeast(0f) * (0.28f + 0.16f * t)
            val jag = (hash(px / 3, py / 2, 31) - 0.5f) * 0.08f
            alpha = if (cx < profile + jag) 1f else 0f
            lum = (0.70f + 0.38f * (1f - t * 0.6f)) * (0.88f + 0.22f * hash(px / 2, py / 2, 41))
          }
        }
        // Quadrant (1,1): Full Broadleaf Oak Tree Impostor (with trunk + rounded leafy crown)
        else -> {
          val cx = abs(lu - 0.5f)
          if (lv > 0.66f && cx < 0.048f) {
            alpha = 1f; lum = 0.52f; barkMix = 1f
          } else {
            val dx = (lu - 0.5f) / 0.42f
            val dy = (lv - 0.39f) / 0.34f
            val dist = sqrt(dx * dx + dy * dy)
            val lobe = 0.14f * sin(atan2Approx(dy, dx) * 5f + 0.6f) + (hash(px / 3, py / 3, 53) - 0.5f) * 0.14f
            if (dist < 0.92f + lobe) {
              alpha = 1f
              lum = (0.68f + 0.42f * (1f - lv * 0.7f)) * (0.84f + 0.26f * hash(px / 2, py / 2, 67))
            }
          }
        }
      }

      // Break up the distant crown outline and bake pockets of shade into the foliage.
      if (qy == 1 && barkMix == 0f && alpha > 0f) {
        val pocket = hash(px / 9, py / 8, 85)
        val spray = hash(px / 3, py / 3, 88)
        if (pocket * .45f + spray * .55f < .21f) alpha = 0f
        lum *= (.51f + .31f * pocket + .25f * spray) * (1.14f - .45f * lv)
      }
      val r = ((if (barkMix > 0.5f) 0.46f else 1.0f) * lum).coerceIn(0f, 1f)
      val g = ((if (barkMix > 0.5f) 0.30f else 1.0f) * lum).coerceIn(0f, 1f)
      val b = ((if (barkMix > 0.5f) 0.18f else 1.0f) * lum).coerceIn(0f, 1f)
      pixels.put((r * 255f).toInt().toByte())
      pixels.put((g * 255f).toInt().toByte())
      pixels.put((b * 255f).toInt().toByte())
      pixels.put((alpha * 255f).toInt().toByte())
    }
  }
  pixels.flip()

  return Texture.Builder()
    .width(size).height(size)
    .levels(10)
    .sampler(Texture.Sampler.SAMPLER_2D)
    .format(Texture.InternalFormat.RGBA8)
    .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
    .build(engine)
    .also {
      it.setImage(engine, 0, Texture.PixelBufferDescriptor(pixels, Texture.Format.RGBA, Texture.Type.UBYTE))
      it.generateMipmaps(engine)
    }
}

private fun atan2Approx(y: Float, x: Float): Float = kotlin.math.atan2(y.toDouble(), x.toDouble()).toFloat()

private const val BARK_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    float4 c = getColor();
    highp float2 uv = getUV0();
    float furrow = 0.84 + 0.16 * sin(uv.x * 44.0 + sin(uv.y * 12.0));
    material.baseColor = float4(c.rgb * furrow, 1.0);
    material.roughness = 0.92;
    material.metallic = 0.0;
    material.reflectance = 0.18;
  }
"""

private const val LEAF_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    highp float2 uv = getUV0();
    float4 c = getColor();
    if (uv.x == 0.0 && uv.y == 0.0) {
      material.baseColor = float4(c.rgb * materialParams.seasonTint, 1.0);
      material.roughness = 0.68;
      material.reflectance = 0.23;
      return;
    }
    // Subtle real-time foliage shimmer/sway UV offset driven by windWeight (c.a).
    highp float3 wp = getUserWorldPosition();
    highp float t = getUserTimeMod(64.0) * 1.76714587;
    float sway = sin(wp.x * 0.18 + wp.z * 0.14 + t) * 0.003 * c.a * materialParams.windScale;
    float4 tex = texture(materialParams_atlas, uv + float2(sway, 0.0));
    // Soft translucent sunlit foliage warmth + seasonal palette tint.
    float3 tinted = tex.rgb * c.rgb * materialParams.seasonTint * float3(0.91, 0.73, 0.88);
    // Distant cards share baked canopy shading across both faces, including at grazing angles.
    float light = materialParams.canopyLight;
    material.baseColor = float4(tinted * (light >= 0.0 ? 0.035 : 0.82), tex.a);
    material.emissive = float4(tinted * max(light, 0.0), 0.0);
    material.roughness = 0.92;
    material.metallic = 0.0;
    material.reflectance = 0.0;
  }
"""
