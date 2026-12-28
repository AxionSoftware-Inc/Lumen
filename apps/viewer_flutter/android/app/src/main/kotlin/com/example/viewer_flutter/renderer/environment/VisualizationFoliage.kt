package com.example.viewer_flutter.renderer.environment

import android.util.Log
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.seasons.SeasonProfiles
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
 * Every tree and shrub shares lightweight 3D species variants (3 distinct structural variants per
 * tree family + 2 shrub variants) with per-instance anisotropic proportions & natural trunk lean,
 * so groves look organic and non-repetitive at minimal GPU cost. Zero billboard cards or atlases.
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
  private val treeEntities = mutableListOf<Int>()
  private val paintedZoneEntities = mutableListOf<Int>()
  private data class RankedEntity(val entity: Int, val rank: Float)
  private val rankedTrees = mutableListOf<RankedEntity>()
  private val rankedShrubs = mutableListOf<RankedEntity>()
  private val groundBatches = mutableListOf<Int>()
  private var treeDensity = 0.68f
  private var treeHeightScale = 1.0f
  private var activeFamily = TreeFamily.MIXED
  private var treesVisible = true
  private var camX = center[0]
  private var camZ = center[2]
  private val vertexBuffers = mutableListOf<VertexBuffer>()
  private val indexBuffers = mutableListOf<IndexBuffer>()
  private val materials = mutableListOf<Material>()
  private val instances = mutableListOf<MaterialInstance>()
  private var barkMaterialInst: MaterialInstance? = null
  private var leafMaterialInst: MaterialInstance? = null
  private var lowLeafMaterialInst: MaterialInstance? = null

  private data class Geometry(val vb: VertexBuffer, val ib: IndexBuffer)
  private data class Model(val wood: Geometry, val leaves: Geometry, val bounds: Box)
  private data class ModelKey(val form: PlantForm, val variant: Int, val lowDetail: Boolean)

  private data class TreeSlot(
    val x: Float,
    val z: Float,
    val scaleX: Float,
    val scaleY: Float,
    val scaleZ: Float,
    val yaw: Float,
    val leanX: Float,
    val leanZ: Float,
    val castShadows: Boolean,
    val densityRank: Float,
    val mixedForm: PlantForm,
    val variant: Int,
    val lowDetail: Boolean,
  )

  private val models = mutableMapOf<ModelKey, Model>()
  private val treeSlots = mutableListOf<TreeSlot>()

  private lateinit var bark: MaterialInstance
  private lateinit var leaves: MaterialInstance
  private lateinit var lowLeaves: MaterialInstance

  private fun prototype(form: PlantForm, variant: Int, lowDetail: Boolean): Model {
    val mesh = PlantGenerator(form, variant, lowDetail = lowDetail)
    mesh.generate()
    val b = mesh.foliage.bounds()
    val paddedBounds = Box(
      b.center[0], b.center[1], b.center[2],
      b.halfExtent[0] + 0.45f, b.halfExtent[1] + 0.45f, b.halfExtent[2] + 0.45f,
    )
    return Model(upload(mesh.branches), upload(mesh.foliage), paddedBounds)
  }

  /**
   * Builds an affine 3D transform with yaw rotation, anisotropic `(scaleX, scaleY, scaleZ)`
   * crown proportioning, and subtle natural trunk lean `(leanX, leanZ)`.
   * Column-major 4x4 matrix for Filament TransformManager: M = T * Lean * Ry(yaw) * S(sx, sy, sz).
   */
  private fun spawnInstance(
    model: Model,
    x: Float,
    z: Float,
    scaleX: Float,
    scaleY: Float,
    scaleZ: Float,
    yaw: Float,
    leanX: Float,
    leanZ: Float,
    castShadows: Boolean,
    densityRank: Float,
    isTree: Boolean,
    lowDetail: Boolean = false,
  ) {
    val entity = EntityManager.get().create()
    entities.add(entity)
    if (isTree) {
      treeEntities.add(entity)
      rankedTrees.add(RankedEntity(entity, densityRank))
    } else {
      rankedShrubs.add(RankedEntity(entity, densityRank))
    }
    RenderableManager.Builder(2)
      .boundingBox(model.bounds)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, model.leaves.vb, model.leaves.ib)
      .geometry(1, RenderableManager.PrimitiveType.TRIANGLES, model.wood.vb, model.wood.ib)
      .material(0, if (lowDetail) lowLeaves else leaves)
      .material(1, bark)
      .castShadows(castShadows)
      .receiveShadows(true)
      .fog(true)
      .culling(true)
      .build(engine, entity)

    val cy = cos(yaw)
    val sy = sin(yaw)
    // Lean basis: up axis slightly tilted along (leanX, 1, leanZ).
    val m00 = cy * scaleX
    val m10 = 0f
    val m20 = -sy * scaleX

    val finalScaleY = if (isTree) scaleY * treeHeightScale else scaleY
    val m01 = leanX * finalScaleY
    val m11 = finalScaleY
    val m21 = leanZ * finalScaleY

    val m02 = sy * scaleZ
    val m12 = 0f
    val m22 = cy * scaleZ

    val tm = engine.transformManager
    tm.create(entity)
    tm.setTransform(
      tm.getInstance(entity),
      floatArrayOf(
        m00, m10, m20, 0f,
        m01, m11, m21, 0f,
        m02, m12, m22, 0f,
        x, groundY, z, 1f,
      ),
    )
    scene.addEntity(entity)
  }

  private fun populateTreeEntities() {
    val familyForm = when (activeFamily) {
      TreeFamily.OAK -> PlantForm.OAK
      TreeFamily.PINE -> PlantForm.PINE
      TreeFamily.CYPRESS -> PlantForm.CYPRESS
      TreeFamily.BIRCH -> PlantForm.BIRCH
      TreeFamily.MAPLE -> PlantForm.MAPLE
      TreeFamily.SPRUCE -> PlantForm.SPRUCE
      TreeFamily.CEDAR -> PlantForm.CEDAR
      TreeFamily.WILLOW -> PlantForm.WILLOW
      TreeFamily.ACACIA -> PlantForm.ACACIA
      TreeFamily.PALM -> PlantForm.PALM
      TreeFamily.MIXED -> null
    }
    for (slot in treeSlots) {
      val form = familyForm ?: slot.mixedForm
      val model = models.getValue(ModelKey(form, slot.variant, slot.lowDetail))
      spawnInstance(
        model = model,
        x = slot.x,
        z = slot.z,
        scaleX = slot.scaleX,
        scaleY = slot.scaleY,
        scaleZ = slot.scaleZ,
        yaw = slot.yaw,
        leanX = if (form == PlantForm.CYPRESS) slot.leanX * 0.25f else slot.leanX,
        leanZ = if (form == PlantForm.CYPRESS) slot.leanZ * 0.25f else slot.leanZ,
        castShadows = slot.castShadows,
        densityRank = slot.densityRank,
        isTree = true,
        lowDetail = slot.lowDetail,
      )
    }
  }

  fun updateCamera(pose: VisualizationCameraPose) {
    camX = pose.x.toFloat()
    camZ = pose.z.toFloat()
    barkMaterialInst?.setParameter("windExtra", groundY, 0f, 0f, 0f)
    leafMaterialInst?.setParameter("windExtra", groundY, 0f, 0f, 0f)
    lowLeafMaterialInst?.setParameter("windExtra", groundY, 0f, 0f, 0f)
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
    val lowLeafMat = compileMaterial(
      name = "LumenFoliageLeaves3D_LOD",
      doubleSided = true,
      shader = FoliageAtlasAndShaders.LEAF_LOD_SHADER,
      vertexShader = FoliageAtlasAndShaders.LEAF_VERTEX_SHADER,
    ) {
      uniformParameter(MaterialBuilder.UniformType.FLOAT3, "seasonTint")
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "seasonState")
      uniformParameter(MaterialBuilder.UniformType.FLOAT, "windScale")
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windParams")
      uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windExtra")
    }
    val lowLeafInst = lowLeafMat.createInstance().apply {
      setParameter("seasonTint", 1f, 1f, 1f)
      setParameter("seasonState", 0f, 0f, 0f, 0f)
      setParameter("windScale", 1f)
      setParameter("windParams", 0.67f, 0.74f, 0.38f, 0f)
      setParameter("windExtra", groundY, 0f, 0f, 0f)
    }.also {
      instances.add(it)
      lowLeafMaterialInst = it
    }
    bark = barkInst
    leaves = leafInst
    lowLeaves = lowLeafInst

    models.clear()
    for (form in PlantForm.entries) {
      val vCount = if (form == PlantForm.SHRUB) PlantGenerator.VARIANTS_PER_SHRUB else PlantGenerator.VARIANTS_PER_TREE
      for (v in 0 until vCount) {
        models[ModelKey(form, v, lowDetail = false)] = prototype(form, v, lowDetail = false)
        if (form != PlantForm.SHRUB) {
          models[ModelKey(form, v, lowDetail = true)] = prototype(form, v, lowDetail = true)
        }
      }
    }

    val grassMesh = FoliageMeshAccumulator()
    val rng = Random(202607)

    val siteSize = maxOf(half[0], half[2], 1f)
    val treeUnit = (0.95f + siteSize / 350f).coerceAtMost(1.75f)
    val marginX = half[0] + 1.2f
    val marginZ = half[2] + 1.2f

    fun isInsideExcluded(x: Float, z: Float): Boolean =
      (abs(x) < marginX && abs(z) < marginZ) || z in (roadEdge - 2.25f)..(roadEdge + 7.2f)

    fun pickMixedForm(): PlantForm {
      val roll = rng.nextFloat()
      return when {
        roll < .18f -> PlantForm.OAK
        roll < .32f -> PlantForm.PINE
        roll < .43f -> PlantForm.BIRCH
        roll < .54f -> PlantForm.MAPLE
        roll < .64f -> PlantForm.CYPRESS
        roll < .74f -> PlantForm.SPRUCE
        roll < .83f -> PlantForm.CEDAR
        roll < .90f -> PlantForm.WILLOW
        roll < .96f -> PlantForm.ACACIA
        else -> PlantForm.PALM
      }
    }

    fun recordTreeSlot(x: Float, z: Float, scale: Float, castShadows: Boolean, rank: Float, lowDetail: Boolean) {
      val form = pickMixedForm()
      val variant = rng.nextInt(PlantGenerator.VARIANTS_PER_TREE)
      val aspectX = 0.82f + rng.nextFloat() * 0.38f
      val aspectY = 0.84f + rng.nextFloat() * 0.38f
      val aspectZ = 0.82f + rng.nextFloat() * 0.38f
      val leanAngle = rng.nextFloat() * (2f * PI.toFloat())
      val leanMag = if (form == PlantForm.BIRCH) 0.025f + rng.nextFloat() * 0.055f else rng.nextFloat() * 0.036f
      treeSlots.add(
        TreeSlot(
          x = center[0] + x,
          z = center[2] + z,
          scaleX = scale * aspectX,
          scaleY = scale * aspectY,
          scaleZ = scale * aspectZ,
          yaw = rng.nextFloat() * (2f * PI.toFloat()),
          leanX = cos(leanAngle) * leanMag,
          leanZ = sin(leanAngle) * leanMag,
          castShadows = castShadows,
          densityRank = rank.coerceIn(0f, 1f),
          mixedForm = form,
          variant = variant,
          lowDetail = lowDetail,
        ),
      )
    }

    // 1. Inner & second staggered perimeter rows of lush 3D instanced trees (denser hero ring).
    val isGiantSite = siteSize > 250f
    val placedTrees = mutableListOf<SitePlacement>()
    treeSlots.clear()
    val heroSpacing = if (isGiantSite) 60f * treeUnit else 4.25f * treeUnit
    var heroCount = 0
    var treeShadowCasters = 0
    val maxRow = if (distantGarden || isGiantSite) 0 else 2
    for (row in 0..maxRow) {
      for (edge in 0..3) {
        val alongX = edge < 2
        val length = if (alongX) half[0] else half[2]
        val count = (2 * length / heroSpacing).toInt().coerceIn(4, if (distantGarden || isGiantSite) 10 else 36)
        val sign = if (edge % 2 == 0) -1f else 1f
        for (i in 0 until count) {
          if (row >= 2 && rng.nextFloat() < 0.08f) continue
          val axis = (i - (count - 1) * .5f + row * .45f + (rng.nextFloat() - .5f) * .28f) *
            max(heroSpacing, 2 * length / count)
          val offset = if (distantGarden) 6.5f + rng.nextFloat() * 8f
          else (3.6f + row * 5.4f + rng.nextFloat() * 2.0f) * treeUnit
          val x = if (alongX) axis else sign * (half[0] + offset)
          val z = if (!alongX) axis else if (sign > 0) roadEdge + 6.0f + offset else -half[2] - offset
          if (isInsideExcluded(x, z) || (z > roadEdge && abs(x) < 3.5f)) continue
          val scale = if (distantGarden) .74f + rng.nextFloat() * .55f
          else treeUnit * (.80f + rng.nextFloat() * .48f)
          if (placedTrees.any {
              val dx = it.x - x
              val dz = it.z - z
              val clearance = 1.65f * (it.scale + scale)
              dx * dx + dz * dz < clearance * clearance
            }) continue
          placedTrees.add(SitePlacement(x, z, scale))
          val rank = ((heroCount * 0.6180339f) % 1f) * 0.52f + (if (row == 0) 0f else 0.14f)
          val castShadowNow = castTreeShadows && row == 0 && (heroCount % 2 == 0) && treeShadowCasters < 14
          if (castShadowNow) treeShadowCasters++
          recordTreeSlot(x, z, scale, castShadows = castShadowNow, rank = rank, lowDetail = row >= 2)
          heroCount++
        }
      }
    }

    // 2. Shrubs & 3D grass clumps anchored around perimeter trees.
    var placedShrubs = 0
    var placedGrass = 0
    for ((tIdx, tree) in placedTrees.withIndex()) {
      val phase = rng.nextFloat() * 6.283f
      val shrubs = if (distantGarden) 6 else if (rng.nextFloat() < .75f) 3 else 1
      for (i in 0 until shrubs + 5) {
        val angle = phase + i * 1.18f
        val radius = tree.scale * (if (i < shrubs) 1.55f else 2.55f)
        val x = tree.x + cos(angle) * radius
        val z = tree.z + sin(angle) * radius
        if (isInsideExcluded(x, z)) continue
        if (i < shrubs) {
          val s = .50f + rng.nextFloat() * .38f
          val sVar = rng.nextInt(PlantGenerator.VARIANTS_PER_SHRUB)
          spawnInstance(
            model = models.getValue(ModelKey(PlantForm.SHRUB, sVar, lowDetail = false)),
            x = center[0] + x,
            z = center[2] + z,
            scaleX = s * (.88f + rng.nextFloat() * .28f),
            scaleY = s * (.85f + rng.nextFloat() * .30f),
            scaleZ = s * (.88f + rng.nextFloat() * .28f),
            yaw = angle,
            leanX = 0f,
            leanZ = 0f,
            castShadows = false,
            densityRank = ((tIdx * 0.6180339f) % 1f) * 0.78f,
            isTree = false,
          )
          placedShrubs++
        } else {
          addGrassClump(grassMesh, center[0] + x, groundY, center[2] + z,
            .60f + rng.nextFloat() * .60f, angle, rng)
          placedGrass++
        }
      }
    }

    // 3. Dense outer park/grove forest: up to 520 instanced low-detail 3D trees (~430 tris each, zero shadow cost).
    val outerTarget = if (isGiantSite) 24 else if (distantGarden) 64 else 520
    val outerMinR = if (distantGarden) siteSize * 1.45f + 42f else siteSize + 15f * treeUnit
    val outerMaxR = outerMinR + max(125f, siteSize * 2.5f)
    var outerPlaced = 0
    var attempts = 0
    while (outerPlaced < outerTarget && attempts < outerTarget * 6) {
      attempts++
      val angle = rng.nextFloat() * (2f * PI.toFloat())
      val t = rng.nextFloat()
      val r = outerMinR + (outerMaxR - outerMinR) * (t * 0.45f + t * t * 0.55f)
      val x = cos(angle) * r
      val z = sin(angle) * r
      if (isInsideExcluded(x, z)) continue
      val scale = treeUnit * (0.88f + rng.nextFloat() * 0.80f)
      if (placedTrees.any {
          val dx = it.x - x
          val dz = it.z - z
          val clearance = 1.75f * (it.scale + scale)
          dx * dx + dz * dz < clearance * clearance
        }) continue
      placedTrees.add(SitePlacement(x, z, scale))
      val outerRank = 0.14f + ((outerPlaced * 0.6180339f) % 1f) * 0.86f
      recordTreeSlot(x, z, scale, castShadows = false, rank = outerRank, lowDetail = true)
      outerPlaced++
    }

    populateTreeEntities()

    if (grassMesh.indexCount > 0) {
      uploadBatch(grassMesh, leafInst, castShadows = false, receiveShadows = true)
    }
    syncVisibility()

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "Pure 3D instanced foliage ready: heroTrees=$heroCount outerTrees=$outerPlaced shrubs=$placedShrubs " +
        "grass=$placedGrass (${models.size} shared species/variant GPU prototypes) in ${elapsedMs}ms",
    )
  }

  fun setWind(wind: WindController.Snapshot) {
    barkMaterialInst?.setParameter("windParams", wind.dirX, wind.dirZ, wind.effectiveStrength, wind.phase)
    leafMaterialInst?.setParameter("windParams", wind.dirX, wind.dirZ, wind.effectiveStrength, wind.phase)
    lowLeafMaterialInst?.setParameter("windParams", wind.dirX, wind.dirZ, wind.effectiveStrength, wind.phase)
  }

  fun setTreeDensity(density: Float) {
    treeDensity = density.coerceIn(0f, 1f)
    syncVisibility()
  }

  fun setTreeHeight(heightScale: Float) {
    val next = heightScale.coerceIn(0.45f, 2.40f)
    if (kotlin.math.abs(next - treeHeightScale) < 0.01f) return
    treeHeightScale = next
    if (models.isEmpty() || treeSlots.isEmpty()) return
    for (entity in treeEntities) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      entities.remove(entity)
    }
    treeEntities.clear()
    rankedTrees.clear()
    populateTreeEntities()
    syncVisibility()
  }

  /**
   * Switches the active tree family ("mixed", "oak", "pine", "cypress", "birch", "maple",
   * "spruce", "cedar", "willow", "acacia", "palm")
   * instantaneously (~2-4ms) using already-compiled shared GPU species prototypes.
   */
  fun setTreeFamily(familyId: String?) {
    val next = TreeFamily.fromId(familyId)
    if (next == activeFamily || models.isEmpty()) return
    activeFamily = next
    for (entity in treeEntities) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      entities.remove(entity)
    }
    treeEntities.clear()
    rankedTrees.clear()
    populateTreeEntities()
    syncVisibility()
  }

  /** Stamps a small, deterministic tree line along the user-painted meadow path. */
  fun paintZoneTrees(points: List<Pair<Float, Float>>, width: Float, density: Float) {
    clearPaintedZoneTrees()
    if (points.isEmpty() || density <= 0.01f || models.isEmpty()) return
    val rng = Random(9137 + points.size * 31)
    val familyForm = when (activeFamily) {
      TreeFamily.OAK -> PlantForm.OAK
      TreeFamily.PINE -> PlantForm.PINE
      TreeFamily.CYPRESS -> PlantForm.CYPRESS
      TreeFamily.BIRCH -> PlantForm.BIRCH
      TreeFamily.MAPLE -> PlantForm.MAPLE
      TreeFamily.SPRUCE -> PlantForm.SPRUCE
      TreeFamily.CEDAR -> PlantForm.CEDAR
      TreeFamily.WILLOW -> PlantForm.WILLOW
      TreeFamily.ACACIA -> PlantForm.ACACIA
      TreeFamily.PALM -> PlantForm.PALM
      TreeFamily.MIXED -> null
    }
    var emitted = 0
    for ((index, point) in points.withIndex()) {
      val candidates = (1 + (density * 3f).toInt()).coerceIn(1, 4)
      repeat(candidates) {
        if (emitted >= 96) return@repeat
        val form = familyForm ?: when (rng.nextInt(10)) {
          0 -> PlantForm.OAK
          1 -> PlantForm.PINE
          2 -> PlantForm.BIRCH
          3 -> PlantForm.MAPLE
          4 -> PlantForm.CYPRESS
          5 -> PlantForm.SPRUCE
          6 -> PlantForm.CEDAR
          7 -> PlantForm.WILLOW
          8 -> PlantForm.ACACIA
          else -> PlantForm.PALM
        }
        val variant = rng.nextInt(PlantGenerator.VARIANTS_PER_TREE)
        val angle = rng.nextFloat() * 2f * PI.toFloat()
        val offset = (rng.nextFloat() - 0.5f) * width * 1.45f
        val px = point.first + cos(angle) * offset
        val pz = point.second + sin(angle) * offset
        val scale = 0.72f + rng.nextFloat() * 0.48f
        val model = models[ModelKey(form, variant, lowDetail = false)] ?: return@repeat
        val before = entities.size
        spawnInstance(
          model = model, x = px, z = pz,
          scaleX = scale * (0.86f + rng.nextFloat() * 0.28f),
          scaleY = scale * (0.88f + rng.nextFloat() * 0.30f),
          scaleZ = scale * (0.86f + rng.nextFloat() * 0.28f),
          yaw = rng.nextFloat() * 2f * PI.toFloat(),
          leanX = (rng.nextFloat() - 0.5f) * 0.045f,
          leanZ = (rng.nextFloat() - 0.5f) * 0.045f,
          castShadows = false,
          densityRank = ((index + emitted) * 0.6180339f % 1f).coerceIn(0f, 1f),
          isTree = true,
        )
        entities.getOrNull(before)?.let(paintedZoneEntities::add)
        emitted++
      }
    }
    syncVisibility()
    Log.i("LumenSample", "Painted landscape tree zone: points=${points.size} trees=$emitted width=${"%.2f".format(width)}")
  }

  fun clearPaintedZoneTrees() {
    if (paintedZoneEntities.isEmpty()) return
    for (entity in paintedZoneEntities.toList()) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
      entities.remove(entity)
      treeEntities.remove(entity)
      rankedTrees.removeAll { it.entity == entity }
    }
    paintedZoneEntities.clear()
  }

  fun setVisible(visible: Boolean) {
    treesVisible = visible
    syncVisibility()
  }

  private fun syncVisibility() {
    val rm = engine.renderableManager
    val grassMask = if (treesVisible) 1 else 0
    for (entity in groundBatches) {
      val inst = rm.getInstance(entity)
      if (inst != 0) rm.setLayerMask(inst, 0xff, grassMask)
    }
    for (item in rankedTrees) {
      val show = treesVisible && treeDensity > 0.01f && item.rank <= treeDensity
      val inst = rm.getInstance(item.entity)
      if (inst != 0) rm.setLayerMask(inst, 0xff, if (show) 1 else 0)
    }
    for (item in rankedShrubs) {
      val show = treesVisible && treeDensity > 0.01f && item.rank <= treeDensity
      val inst = rm.getInstance(item.entity)
      if (inst != 0) rm.setLayerMask(inst, 0xff, if (show) 1 else 0)
    }
  }

  /** Applies the shared seasonal botanical profile to every instanced tree variant. */
  fun updateLighting(season: String, altitude: Double, clouds: Float) {
    val profile = SeasonProfiles.resolve(season)
    leafMaterialInst?.setParameter("seasonTint", profile.leafTintR, profile.leafTintG, profile.leafTintB)
    leafMaterialInst?.setParameter(
      "seasonState",
      profile.numericId,
      profile.frost,
      profile.leafDrop,
      0f,
    )
    lowLeafMaterialInst?.setParameter("seasonTint", profile.leafTintR, profile.leafTintG, profile.leafTintB)
    lowLeafMaterialInst?.setParameter(
      "seasonState",
      profile.numericId,
      profile.frost,
      profile.leafDrop,
      0f,
    )
    barkMaterialInst?.setParameter("barkSeason", profile.frost, profile.leafDrop, 0f, 0f)
  }

  fun destroy() {
    for (entity in entities) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    entities.clear()
    treeEntities.clear()
    rankedTrees.clear()
    rankedShrubs.clear()
    treeSlots.clear()
    models.clear()
    groundBatches.clear()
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
    groundBatches.add(entity)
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
