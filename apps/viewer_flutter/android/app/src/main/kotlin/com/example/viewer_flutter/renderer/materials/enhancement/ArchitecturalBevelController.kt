package com.example.viewer_flutter.renderer.materials.enhancement

import android.opengl.Matrix
import android.util.Log
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.example.viewer_flutter.renderer.materials.detail.InteriorSurfaceClassifier
import com.example.viewer_flutter.renderer.materials.detail.VisualizationInteriorDetail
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
import com.google.android.filament.gltfio.FilamentAsset
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round
import kotlin.math.sqrt

/**
 * Adds a tiny architectural chamfer only where the material system and room geometry agree that
 * two large structural wall planes meet. It never edits imported meshes and never runs on furniture
 * just because furniture happens to share a plaster material.
 */
internal class ArchitecturalBevelController(
  private val engine: Engine,
  private val scene: Scene,
) {
  private data class WallPlane(
    val axis: Int, // 0 = x constant, 2 = z constant
    val coordinate: Float,
    val alongMin: Float,
    val alongMax: Float,
    val minY: Float,
    val maxY: Float,
    val color: FloatArray,
  )

  private data class Corner(
    val x: Float,
    val z: Float,
    val y0: Float,
    val y1: Float,
    val sx: Float,
    val sz: Float,
    val color: FloatArray,
  )

  private data class Vertex(val x: Float, val y: Float, val z: Float, val nx: Float, val ny: Float, val nz: Float)

  private data class PlaneAccumulator(
    val axis: Int,
    val bin: Int,
    var coordinateSum: Float = 0f,
    var weight: Float = 0f,
    var alongMin: Float = Float.POSITIVE_INFINITY,
    var alongMax: Float = Float.NEGATIVE_INFINITY,
    var minY: Float = Float.POSITIVE_INFINITY,
    var maxY: Float = Float.NEGATIVE_INFINITY,
    var colorR: Float = 0f,
    var colorG: Float = 0f,
    var colorB: Float = 0f,
  )

  private val renderables get() = engine.renderableManager
  private val transforms get() = engine.transformManager
  private var bevelEntity: Int = 0
  private var bevelVertices: VertexBuffer? = null
  private var bevelIndices: IndexBuffer? = null
  private var bevelInstance: MaterialInstance? = null
  private var bevelMaterial: Material? = null

  fun apply(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials,
    structuralBounds: Box,
  ): Int {
    if (bevelEntity != 0 || asset.renderableEntities.isEmpty()) return 0

    val planes = collectWallPlanes(asset, layout, structuralBounds)
    val corners = detectCorners(planes, structuralBounds)
    if (corners.isEmpty()) {
      val detail = planes.joinToString(" | ") {
        "a=${it.axis} c=${"%.2f".format(it.coordinate)} span=${"%.2f".format(it.alongMin)}..${"%.2f".format(it.alongMax)} y=${"%.2f".format(it.minY)}..${"%.2f".format(it.maxY)}"
      }
      Log.i(
        TAG,
        "ArchitecturalBevel candidates=0 planes=${planes.size} " +
          "bounds=${structuralBounds.center.contentToString()} half=${structuralBounds.halfExtent.contentToString()} detail=$detail",
      )
      return 0
    }

    val roomScale = (structuralBounds.halfExtent[1] / 1.30f).coerceIn(0.35f, 8.0f)
    val radius = (0.004f * roomScale).coerceIn(0.002f, 0.010f)
    val vertices = ArrayList<Vertex>(corners.size * 4)
    val indices = ArrayList<Short>(corners.size * 6)
    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var maxZ = Float.NEGATIVE_INFINITY

    for (corner in corners) {
      val normalLength = sqrt(corner.sx * corner.sx + corner.sz * corner.sz).coerceAtLeast(0.001f)
      val nx = corner.sx / normalLength
      val nz = corner.sz / normalLength
      val base = vertices.size
      vertices += Vertex(corner.x + corner.sx * radius, corner.y0, corner.z, nx, 0f, nz)
      vertices += Vertex(corner.x, corner.y0, corner.z + corner.sz * radius, nx, 0f, nz)
      vertices += Vertex(corner.x + corner.sx * radius, corner.y1, corner.z, nx, 0f, nz)
      vertices += Vertex(corner.x, corner.y1, corner.z + corner.sz * radius, nx, 0f, nz)
      indices += base.toShort(); indices += (base + 1).toShort(); indices += (base + 3).toShort()
      indices += base.toShort(); indices += (base + 3).toShort(); indices += (base + 2).toShort()
      for (v in vertices.takeLast(4)) {
        minX = min(minX, v.x); minY = min(minY, v.y); minZ = min(minZ, v.z)
        maxX = max(maxX, v.x); maxY = max(maxY, v.y); maxZ = max(maxZ, v.z)
      }
    }

    val material = ensureMaterial() ?: return 0
    val averageColor = corners.fold(floatArrayOf(0f, 0f, 0f)) { acc, c ->
      acc[0] += c.color[0]; acc[1] += c.color[1]; acc[2] += c.color[2]; acc
    }.let { sum ->
      floatArrayOf(
        (sum[0] / corners.size).coerceIn(0.08f, 0.92f),
        (sum[1] / corners.size).coerceIn(0.08f, 0.92f),
        (sum[2] / corners.size).coerceIn(0.08f, 0.92f),
      )
    }
    val instance = material.createInstance().apply {
      setParameter("baseColor", averageColor[0], averageColor[1], averageColor[2])
      setParameter("roughness", 0.91f)
    }

    val rootLocalVertices = toRootLocal(asset, vertices)
    val vertexBytes = ByteBuffer.allocateDirect(rootLocalVertices.size * 20).order(ByteOrder.nativeOrder())
    for (v in rootLocalVertices) {
      vertexBytes.putFloat(v.x); vertexBytes.putFloat(v.y); vertexBytes.putFloat(v.z)
      packTangentQuat(vertexBytes, v.nx, v.ny, v.nz)
    }
    vertexBytes.flip()
    val indexBytes = ByteBuffer.allocateDirect(indices.size * 2).order(ByteOrder.nativeOrder())
    indices.forEach(indexBytes::putShort)
    indexBytes.flip()

    val vb = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(rootLocalVertices.size)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.SHORT4, 12, 20)
      .normalized(VertexBuffer.VertexAttribute.TANGENTS)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vertexBytes) }
    val ib = IndexBuffer.Builder()
      .indexCount(indices.size)
      .bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine)
      .also { it.setBuffer(engine, indexBytes) }

    val root = asset.root
    val entity = EntityManager.get().create()
    val rootTransform = transforms.getInstance(root)
    if (rootTransform != 0) transforms.create(entity, root, IDENTITY) else transforms.create(entity)
    val box = Box(
      (minX + maxX) * 0.5f, (minY + maxY) * 0.5f, (minZ + maxZ) * 0.5f,
      max(0.02f, (maxX - minX) * 0.5f), max(0.02f, (maxY - minY) * 0.5f), max(0.02f, (maxZ - minZ) * 0.5f),
    )
    RenderableManager.Builder(1)
      .boundingBox(box)
      .culling(true)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib)
      .material(0, instance)
      .castShadows(false)
      .receiveShadows(true)
      .screenSpaceContactShadows(false)
      .build(engine, entity)
    scene.addEntity(entity)

    bevelEntity = entity
    bevelVertices = vb
    bevelIndices = ib
    bevelInstance = instance
    Log.i(TAG, "ArchitecturalBevel corners=${corners.size} planes=${planes.size} radius=${"%.4f".format(radius)}m")
    return corners.size
  }

  private fun collectWallPlanes(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials,
    bounds: Box,
  ): List<WallPlane> {
    val result = ArrayList<WallPlane>()
    val groups = LinkedHashMap<String, PlaneAccumulator>()
    val roomScale = (bounds.halfExtent[1] / 1.30f).coerceIn(0.35f, 8.0f)
    val planeBin = (0.06f * roomScale).coerceIn(0.035f, 0.16f)
    val scratch = FloatArray(16)

    for (entity in asset.renderableEntities) {
      val instance = renderables.getInstance(entity)
      if (instance == 0) continue
      val entityName = asset.getName(entity).orEmpty()
      val lowerEntity = entityName.lowercase()
      if (FORBIDDEN_ENTITY_WORDS.any(lowerEntity::contains)) continue
      val primCount = renderables.getPrimitiveCount(instance)
      val names = List(primCount) { renderables.getMaterialInstanceAt(instance, it).name.orEmpty() }
      val slots = layout.primitives(entityName, names) ?: continue
      val transform = transforms.getInstance(entity)
      if (transform == 0) continue
      transforms.getWorldTransform(transform, scratch)

      for (index in 0 until primCount) {
        val primitive = slots.getOrNull(index) ?: continue
        val source = layout.description(primitive.material) ?: continue
        val category = InteriorSurfaceClassifier.classify(entityName, names[index], source)
        val luminance = 0.2126f * source.baseColorR + 0.7152f * source.baseColorG + 0.0722f * source.baseColorB
        val maxColor = maxOf(source.baseColorR, source.baseColorG, source.baseColorB)
        val minColor = minOf(source.baseColorR, source.baseColorG, source.baseColorB)
        val saturation = if (maxColor > 1e-3f) (maxColor - minColor) / maxColor else 0f
        val wallHint = WALL_HINT_WORDS.any { word ->
          lowerEntity.contains(word) || names[index].lowercase().contains(word)
        }
        val isWallFinish = category == VisualizationInteriorDetail.Category.PLASTER ||
          category == VisualizationInteriorDetail.Category.CONCRETE ||
          (category == null && wallHint && source.textureClass == VisualizationGlbMaterials.TextureClass.SMOOTH_PAINT) ||
          (category == null && wallHint && source.textureClass == VisualizationGlbMaterials.TextureClass.MINERAL_STONE) ||
          (category == null && !wallHint && !source.hasColorMap && !source.hasSurfaceMaps &&
            !source.transparent && !source.masked && !source.transmission && !source.unlit &&
            !source.explicitMetallic && source.roughnessFactor >= 0.72f &&
            luminance >= 0.42f && saturation <= 0.12f)
        if (!isWallFinish) continue
        val mesh = layout.readShadowMesh(primitive) ?: continue
        val triangleCount = mesh.indices.size / 3
        if (triangleCount == 0) continue
        val sampleStep = max(1, triangleCount / 12000)
        for (triangle in 0 until triangleCount step sampleStep) {
          val ia = mesh.indices[triangle * 3] * 3
          val ib = mesh.indices[triangle * 3 + 1] * 3
          val ic = mesh.indices[triangle * 3 + 2] * 3
          if (ia < 0 || ib < 0 || ic < 0 ||
            ia + 2 >= mesh.positions.size || ib + 2 >= mesh.positions.size || ic + 2 >= mesh.positions.size
          ) continue
          val ax = scratch[0] * mesh.positions[ia] + scratch[4] * mesh.positions[ia + 1] + scratch[8] * mesh.positions[ia + 2] + scratch[12]
          val ay = scratch[1] * mesh.positions[ia] + scratch[5] * mesh.positions[ia + 1] + scratch[9] * mesh.positions[ia + 2] + scratch[13]
          val az = scratch[2] * mesh.positions[ia] + scratch[6] * mesh.positions[ia + 1] + scratch[10] * mesh.positions[ia + 2] + scratch[14]
          val bx = scratch[0] * mesh.positions[ib] + scratch[4] * mesh.positions[ib + 1] + scratch[8] * mesh.positions[ib + 2] + scratch[12]
          val by = scratch[1] * mesh.positions[ib] + scratch[5] * mesh.positions[ib + 1] + scratch[9] * mesh.positions[ib + 2] + scratch[13]
          val bz = scratch[2] * mesh.positions[ib] + scratch[6] * mesh.positions[ib + 1] + scratch[10] * mesh.positions[ib + 2] + scratch[14]
          val cx = scratch[0] * mesh.positions[ic] + scratch[4] * mesh.positions[ic + 1] + scratch[8] * mesh.positions[ic + 2] + scratch[12]
          val cy = scratch[1] * mesh.positions[ic] + scratch[5] * mesh.positions[ic + 1] + scratch[9] * mesh.positions[ic + 2] + scratch[13]
          val cz = scratch[2] * mesh.positions[ic] + scratch[6] * mesh.positions[ic + 1] + scratch[10] * mesh.positions[ic + 2] + scratch[14]
          val ux = bx - ax; val uy = by - ay; val uz = bz - az
          val vx = cx - ax; val vy = cy - ay; val vz = cz - az
          val nx = uy * vz - uz * vy
          val ny = uz * vx - ux * vz
          val nz = ux * vy - uy * vx
          val areaTwice = sqrt(nx * nx + ny * ny + nz * nz)
          if (areaTwice < 0.004f) continue
          val inv = 1f / areaTwice
          val normalX = nx * inv; val normalY = ny * inv; val normalZ = nz * inv
          if (abs(normalY) > 0.20f) continue
          val axis = if (abs(normalX) >= abs(normalZ)) 0 else 2
          val coordinate = if (axis == 0) (ax + bx + cx) / 3f else (az + bz + cz) / 3f
          val alongA = if (axis == 0) az else ax
          val alongB = if (axis == 0) bz else bx
          val alongC = if (axis == 0) cz else cx
          val weight = areaTwice * 0.5f
          val bin = round(coordinate / planeBin).toInt()
          val key = "$axis:$bin"
          val acc = groups.getOrPut(key) { PlaneAccumulator(axis, bin) }
          acc.coordinateSum += coordinate * weight
          acc.weight += weight
          acc.alongMin = min(acc.alongMin, min(alongA, min(alongB, alongC)))
          acc.alongMax = max(acc.alongMax, max(alongA, max(alongB, alongC)))
          acc.minY = min(acc.minY, min(ay, min(by, cy)))
          acc.maxY = max(acc.maxY, max(ay, max(by, cy)))
          acc.colorR += source.baseColorR * weight
          acc.colorG += source.baseColorG * weight
          acc.colorB += source.baseColorB * weight
        }
      }
    }
    val maxWallThickness = (0.48f * roomScale).coerceIn(0.24f, 0.95f)
    val minWallSpan = (1.25f * roomScale).coerceIn(0.75f, 6.5f)
    val minWallHeight = (1.65f * roomScale).coerceIn(1.35f, 4.8f)
    for (acc in groups.values) {
      if (acc.weight < 0.06f) continue
      val span = acc.alongMax - acc.alongMin
      val height = acc.maxY - acc.minY
      if (span < minWallSpan || height < minWallHeight) continue
      val coordinate = acc.coordinateSum / acc.weight
      result += WallPlane(
        axis = acc.axis,
        coordinate = coordinate,
        alongMin = acc.alongMin,
        alongMax = acc.alongMax,
        minY = acc.minY,
        maxY = acc.maxY,
        color = floatArrayOf(acc.colorR / acc.weight, acc.colorG / acc.weight, acc.colorB / acc.weight),
      )
    }
    return result
  }

  private fun detectCorners(planes: List<WallPlane>, bounds: Box): List<Corner> {
    val xPlanes = planes.filter { it.axis == 0 }
    val zPlanes = planes.filter { it.axis == 2 }
    val roomScale = (bounds.halfExtent[1] / 1.30f).coerceIn(0.35f, 8.0f)
    val edgeTolerance = (0.72f * roomScale).coerceIn(0.35f, 1.20f)
    val minX = bounds.center[0] - bounds.halfExtent[0]
    val maxX = bounds.center[0] + bounds.halfExtent[0]
    val minZ = bounds.center[2] - bounds.halfExtent[2]
    val maxZ = bounds.center[2] + bounds.halfExtent[2]
    val minY = bounds.center[1] - bounds.halfExtent[1] + 0.02f * roomScale
    val maxY = bounds.center[1] + bounds.halfExtent[1] - 0.02f * roomScale
    val seen = HashSet<String>()
    val result = ArrayList<Corner>()

    for (xWall in xPlanes) {
      for (zWall in zPlanes) {
        val x = xWall.coordinate
        val z = zWall.coordinate
        if (z !in (xWall.alongMin - 0.18f * roomScale)..(xWall.alongMax + 0.18f * roomScale)) continue
        if (x !in (zWall.alongMin - 0.18f * roomScale)..(zWall.alongMax + 0.18f * roomScale)) continue
        if (min(abs(x - minX), abs(x - maxX)) > edgeTolerance) continue
        if (min(abs(z - minZ), abs(z - maxZ)) > edgeTolerance) continue
        val y0 = max(minY, max(xWall.minY, zWall.minY))
        val y1 = min(maxY, min(xWall.maxY, zWall.maxY))
        if (y1 - y0 < min(1.45f * roomScale, 2.15f)) continue

        val sx = if (bounds.center[0] >= x) 1f else -1f
        val sz = if (bounds.center[2] >= z) 1f else -1f
        val key = "${round(x * 20f).toInt()}:${round(z * 20f).toInt()}"
        if (!seen.add(key)) continue
        result += Corner(
          x = x,
          z = z,
          y0 = y0,
          y1 = y1,
          sx = sx,
          sz = sz,
          color = floatArrayOf(
            (xWall.color[0] + zWall.color[0]) * 0.5f,
            (xWall.color[1] + zWall.color[1]) * 0.5f,
            (xWall.color[2] + zWall.color[2]) * 0.5f,
          ),
        )
        if (result.size >= MAX_CORNERS) return result
      }
    }
    return result
  }

  private fun transformedBounds(local: FloatArray, matrix: FloatArray): FloatArray {
    var minX = Float.POSITIVE_INFINITY; var minY = Float.POSITIVE_INFINITY; var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY; var maxY = Float.NEGATIVE_INFINITY; var maxZ = Float.NEGATIVE_INFINITY
    for (sx in 0..1) for (sy in 0..1) for (sz in 0..1) {
      val x = if (sx == 0) local[0] else local[3]
      val y = if (sy == 0) local[1] else local[4]
      val z = if (sz == 0) local[2] else local[5]
      val wx = matrix[0] * x + matrix[4] * y + matrix[8] * z + matrix[12]
      val wy = matrix[1] * x + matrix[5] * y + matrix[9] * z + matrix[13]
      val wz = matrix[2] * x + matrix[6] * y + matrix[10] * z + matrix[14]
      minX = min(minX, wx); minY = min(minY, wy); minZ = min(minZ, wz)
      maxX = max(maxX, wx); maxY = max(maxY, wy); maxZ = max(maxZ, wz)
    }
    return floatArrayOf(minX, minY, minZ, maxX, maxY, maxZ)
  }

  private fun toRootLocal(asset: FilamentAsset, vertices: List<Vertex>): List<Vertex> {
    val rootTransform = transforms.getInstance(asset.root)
    if (rootTransform == 0) return vertices
    val root = FloatArray(16)
    transforms.getWorldTransform(rootTransform, root)
    val inverse = FloatArray(16)
    if (!Matrix.invertM(inverse, 0, root, 0)) return vertices
    return vertices.map { v ->
      Vertex(
        x = inverse[0] * v.x + inverse[4] * v.y + inverse[8] * v.z + inverse[12],
        y = inverse[1] * v.x + inverse[5] * v.y + inverse[9] * v.z + inverse[13],
        z = inverse[2] * v.x + inverse[6] * v.y + inverse[10] * v.z + inverse[14],
        nx = v.nx,
        ny = v.ny,
        nz = v.nz,
      )
    }
  }

  private fun ensureMaterial(): Material? {
    bevelMaterial?.let { return it }
    val source = """
      void material(inout MaterialInputs material) {
        prepareMaterial(material);
        material.baseColor = float4(materialParams.baseColor, 1.0);
        material.roughness = materialParams.roughness;
        material.reflectance = 0.18;
      }
    """.trimIndent()
    return LumenMaterialCache.getOrCompile(engine, "LumenArchitecturalBevel", "archBevel|$source") { fl ->
      MaterialBuilder().name("LumenArchitecturalBevel")
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .shading(MaterialBuilder.Shading.LIT)
        .doubleSided(true)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT3, "baseColor")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
        .material(source)
        .build(fl)
    }?.also { bevelMaterial = it }
  }

  private fun packTangentQuat(out: ByteBuffer, nx: Float, ny: Float, nz: Float) {
    val upX = if (abs(ny) > 0.9f) 1f else 0f
    val upY = if (abs(ny) > 0.9f) 0f else 1f
    var tx = upY * nz
    var ty = -upX * nz
    var tz = upX * ny - upY * nx
    val tl = sqrt(tx * tx + ty * ty + tz * tz).coerceAtLeast(1e-4f)
    tx /= tl; ty /= tl; tz /= tl
    val bx = ny * tz - nz * ty
    val by = nz * tx - nx * tz
    val bz = nx * ty - ny * tx
    val trace = tx + by + nz
    var qw: Float; var qx: Float; var qy: Float; var qz: Float
    if (trace > 0f) {
      val s = 0.5f / sqrt(trace + 1f)
      qw = 0.25f / s; qx = (bz - ny) * s; qy = (nx - tz) * s; qz = (ty - bx) * s
    } else if (tx > by && tx > nz) {
      val s = 2f * sqrt(1f + tx - by - nz)
      qw = (bz - ny) / s; qx = 0.25f * s; qy = (bx + ty) / s; qz = (nx + tz) / s
    } else if (by > nz) {
      val s = 2f * sqrt(1f + by - tx - nz)
      qw = (nx - tz) / s; qx = (bx + ty) / s; qy = 0.25f * s; qz = (ny + bz) / s
    } else {
      val s = 2f * sqrt(1f + nz - tx - by)
      qw = (ty - bx) / s; qx = (nx + tz) / s; qy = (ny + bz) / s; qz = 0.25f * s
    }
    fun sn16(v: Float): Short = (v.coerceIn(-1f, 1f) * 32767f).toInt().coerceIn(-32767, 32767).toShort()
    out.putShort(sn16(qx)); out.putShort(sn16(qy)); out.putShort(sn16(qz)); out.putShort(sn16(qw))
  }

  fun destroy() {
    if (bevelEntity != 0) {
      scene.removeEntity(bevelEntity)
      engine.destroyEntity(bevelEntity)
      EntityManager.get().destroy(bevelEntity)
      bevelEntity = 0
    }
    bevelInstance?.let(engine::destroyMaterialInstance)
    bevelInstance = null
    bevelVertices?.let(engine::destroyVertexBuffer)
    bevelIndices?.let(engine::destroyIndexBuffer)
    bevelVertices = null
    bevelIndices = null
  }

  companion object {
    private const val TAG = "LumenSample"
    private const val MAX_CORNERS = 8
    private val IDENTITY = floatArrayOf(
      1f, 0f, 0f, 0f,
      0f, 1f, 0f, 0f,
      0f, 0f, 1f, 0f,
      0f, 0f, 0f, 1f,
    )
    private val FORBIDDEN_ENTITY_WORDS = setOf(
      "table", "chair", "sofa", "couch", "cabinet", "shelf", "desk", "stool", "bed", "lamp",
      "plant", "curtain", "painting", "artwork", "poster", "door", "window", "frame", "trim",
      "stair", "rail", "counter", "kitchen", "mebel", "stul", "stol", "divan", "eshik",
      "ctrl", "hidden", "hole", "void", "opening",
    )
    private val WALL_HINT_WORDS = setOf(
      "wall", "plaster", "stucco", "gypsum", "drywall", "concrete", "brick", "masonry",
      "ceiling", "paint", "devor", "suvoq", "screed", "gisht", "штукатурка", "стена",
    )
  }
}
