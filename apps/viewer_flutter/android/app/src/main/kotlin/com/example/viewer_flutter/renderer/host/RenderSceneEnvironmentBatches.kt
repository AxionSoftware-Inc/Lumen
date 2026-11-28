package com.example.viewer_flutter

import android.util.Log
import com.google.android.filament.Colors
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.RenderableManager.PrimitiveType
import com.google.android.filament.Scene
import com.google.android.filament.VertexBuffer
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max

private const val TAG = "RenderSceneFilament"

/**
 * Factory and lifecycle manager for environment entities (ground receiver,
 * 3D navigation grid, and baked shadow silhouettes) in the Filament scene.
 */
internal object RenderSceneEnvironmentBatches {

  private fun Double.format(digits: Int): String = "%.${digits}f".format(this)

  fun createGroundReceiver(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
    groundMaterial: Material?,
    realShadowVisible: Boolean,
    applySectionBoxState: (MaterialInstance) -> Unit,
    viewportGroundColor: () -> FloatArray,
  ): GroundReceiverEntry? {
    val receiverMaterial = groundMaterial ?: return null
    if (sceneState.objects.isEmpty()) return null
    if (sceneState.objects.any {
        val norm = normalizeKind(it.kind)
        norm == "site" || norm == "ground" || norm == "slab" || norm == "floor"
      }) {
      return null
    }
    val allBounds = sceneState.objects
      .map { RenderSceneGeometryUtils.transformBounds(it.bounds) }
      .reduce(RenderSceneGeometryUtils::unionBounds)
    val buildingHeight = allBounds.max.y - allBounds.min.y
    val horizontalMargin = max(35.0, buildingHeight * 2.8 + 20.0)
    val y = allBounds.min.y - 0.08
    val minX = allBounds.min.x - horizontalMargin
    val maxX = allBounds.max.x + horizontalMargin
    val minZ = allBounds.min.z - horizontalMargin
    val maxZ = allBounds.max.z + horizontalMargin
    val positionData = ByteBuffer.allocateDirect(4 * 12).order(ByteOrder.nativeOrder()).apply {
      putFloat(minX.toFloat()); putFloat(y.toFloat()); putFloat(minZ.toFloat())
      putFloat(maxX.toFloat()); putFloat(y.toFloat()); putFloat(minZ.toFloat())
      putFloat(maxX.toFloat()); putFloat(y.toFloat()); putFloat(maxZ.toFloat())
      putFloat(minX.toFloat()); putFloat(y.toFloat()); putFloat(maxZ.toFloat())
      flip()
    }
    val indexData = ByteBuffer.allocateDirect(6 * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer().apply {
        put(0); put(2); put(1); put(0); put(3); put(2)
        flip()
      }
    val geometry = GeometryData(
      vertexCount = 4,
      indexCount = 6,
      vertexData = positionData,
      indexData = indexData,
      bounds = SceneBounds(
        ScenePoint(minX, y, minZ),
        ScenePoint(maxX, y, maxZ),
      ),
    )
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(geometry.vertexCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
      .build(engine)
      .also { it.setBufferAt(engine, 0, RenderSceneGeometryUtils.vertexDataWithTangents(geometry)) }
    val indexBuffer = IndexBuffer.Builder()
      .indexCount(geometry.indexCount)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
      .also { it.setBuffer(engine, geometry.indexData) }
    val materialInstance = receiverMaterial.createInstance().also { instance ->
      applySectionBoxState(instance)
      instance.setParameter("displayShade", 0.0f)
      instance.setParameter("pbrParams", 0.92f, 0.0f, 0.28f, 1.0f)
      val groundColor = viewportGroundColor()
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        groundColor[0], groundColor[1], groundColor[2], groundColor[3],
      )
    }
    val entity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(RenderSceneGeometryUtils.filamentBox(geometry.bounds))
      .culling(false)
      .castShadows(false)
      .receiveShadows(true)
      .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, geometry.indexCount)
      .material(0, materialInstance)
      .build(engine, entity)
    val attached = realShadowVisible
    if (attached) scene.addEntity(entity)
    Log.i(TAG, "Real shadow receiver: ${horizontalMargin.format(2)}m perimeter plane")
    return GroundReceiverEntry(
      entity = entity,
      vertexBuffer = vertexBuffer,
      indexBuffer = indexBuffer,
      materialInstance = materialInstance,
      attached = attached,
    )
  }

  fun destroyGroundReceiver(
    batch: GroundReceiverEntry?,
    engine: Engine?,
    scene: Scene?,
  ) {
    if (batch == null) return
    if (batch.attached) scene?.removeEntity(batch.entity)
    engine?.destroyEntity(batch.entity)
    engine?.destroyMaterialInstance(batch.materialInstance)
    engine?.destroyVertexBuffer(batch.vertexBuffer)
    engine?.destroyIndexBuffer(batch.indexBuffer)
    EntityManager.get().destroy(batch.entity)
  }

  fun createGridBatch(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
    gridMaterial: Material?,
    hasNativeBimCache: Boolean,
    projectionMode: String,
    displayStyle: String,
    applySectionBoxState: (MaterialInstance) -> Unit,
    applyDisplayStyle: (MaterialInstance) -> Unit,
    viewportGridColor: () -> FloatArray,
  ): GridBatchEntry? {
    if (hasNativeBimCache) return null
    val material = gridMaterial ?: return null
    if (sceneState.objects.isEmpty()) return null
    val allBounds = sceneState.objects
      .map { RenderSceneGeometryUtils.transformBounds(it.bounds) }
      .reduce(RenderSceneGeometryUtils::unionBounds)
    val centerX = (allBounds.min.x + allBounds.max.x) * 0.5
    val centerZ = (allBounds.min.z + allBounds.max.z) * 0.5
    val groundY = allBounds.min.y + 0.025
    val radius = 50.0
    val minX = centerX - radius
    val maxX = centerX + radius
    val minZ = centerZ - radius
    val maxZ = centerZ + radius
    val lineVertices = mutableListOf<Float>()
    val lineIndices = mutableListOf<Int>()
    val lineHalfWidth = 0.012

    fun addVerticalLine(x: Double, halfSpan: Double) {
      val base = lineVertices.size / 3
      lineVertices += (x - lineHalfWidth).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (centerZ - halfSpan).toFloat()
      lineVertices += (x + lineHalfWidth).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (centerZ - halfSpan).toFloat()
      lineVertices += (x + lineHalfWidth).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (centerZ + halfSpan).toFloat()
      lineVertices += (x - lineHalfWidth).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (centerZ + halfSpan).toFloat()
      lineIndices += base; lineIndices += base + 2; lineIndices += base + 1
      lineIndices += base; lineIndices += base + 3; lineIndices += base + 2
    }

    fun addHorizontalLine(z: Double, halfSpan: Double) {
      val base = lineVertices.size / 3
      lineVertices += (centerX - halfSpan).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (z - lineHalfWidth).toFloat()
      lineVertices += (centerX + halfSpan).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (z - lineHalfWidth).toFloat()
      lineVertices += (centerX + halfSpan).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (z + lineHalfWidth).toFloat()
      lineVertices += (centerX - halfSpan).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (z + lineHalfWidth).toFloat()
      lineIndices += base; lineIndices += base + 2; lineIndices += base + 1
      lineIndices += base; lineIndices += base + 3; lineIndices += base + 2
    }

    var offset = -radius + 1.0
    while (offset <= radius - 1.0 + 0.001) {
      val halfSpan = kotlin.math.sqrt((radius * radius - offset * offset).coerceAtLeast(0.0))
      if (halfSpan >= 0.25) {
        addVerticalLine(centerX + offset, halfSpan)
        addHorizontalLine(centerZ + offset, halfSpan)
      }
      offset += 1.0
    }
    val vertexData = ByteBuffer.allocateDirect(lineVertices.size * Float.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).apply {
        lineVertices.forEach { putFloat(it) }
        flip()
      }
    val indexData = ByteBuffer.allocateDirect(lineIndices.size * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer().apply {
        lineIndices.forEach { put(it) }
        flip()
      }
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(lineVertices.size / 3)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 12)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vertexData) }
    val indexBuffer = IndexBuffer.Builder()
      .indexCount(lineIndices.size)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
      .also { it.setBuffer(engine, indexData) }
    val materialInstance = material.createInstance().also { instance ->
      applySectionBoxState(instance)
      applyDisplayStyle(instance)
      val gridColor = viewportGridColor()
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        gridColor[0], gridColor[1], gridColor[2], gridColor[3],
      )
      instance.setParameter("gridCenter", centerX.toFloat(), groundY.toFloat(), centerZ.toFloat(), 0.0f)
      instance.setParameter("gridRadius", radius.toFloat())
      instance.setParameter("gridFadeStart", 34.0f)
      instance.setParameter("gridMinorStep", 1.0f)
      instance.setParameter("gridMajorStep", 5.0f)
    }
    val entity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(
        RenderSceneGeometryUtils.filamentBox(
          SceneBounds(
            ScenePoint(minX, groundY, minZ),
            ScenePoint(maxX, groundY, maxZ),
          ),
        ),
      )
      .culling(false)
      .castShadows(false)
      .receiveShadows(false)
      .priority(0)
      .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, lineIndices.size)
      .material(0, materialInstance)
      .build(engine, entity)
    val attached = projectionMode == "isometric" && displayStyle != "solid"
    if (attached) scene.addEntity(entity)
    Log.i(TAG, "3D grid enabled: ${radius.format(0)}m radius, fade=${34.0.format(0)}-${radius.format(0)}m")
    return GridBatchEntry(
      entity = entity,
      vertexBuffer = vertexBuffer,
      indexBuffer = indexBuffer,
      materialInstance = materialInstance,
      attached = attached,
    )
  }

  fun destroyGridBatch(batch: GridBatchEntry?, engine: Engine?, scene: Scene?) {
    if (batch == null) return
    if (batch.attached) scene?.removeEntity(batch.entity)
    engine?.destroyEntity(batch.entity)
    engine?.destroyMaterialInstance(batch.materialInstance)
    engine?.destroyVertexBuffer(batch.vertexBuffer)
    engine?.destroyIndexBuffer(batch.indexBuffer)
    EntityManager.get().destroy(batch.entity)
  }

  fun createStaticShadowBatch(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
    shadowMaterial: Material?,
    staticShadowVisible: Boolean,
    applySectionBoxState: (MaterialInstance) -> Unit,
  ): StaticShadowBatchEntry? {
    val material = shadowMaterial ?: return null
    if (sceneState.objects.isEmpty()) return null

    val allBounds = sceneState.objects
      .map { RenderSceneGeometryUtils.transformBounds(it.bounds) }
      .reduce(RenderSceneGeometryUtils::unionBounds)
    val groundY = allBounds.min.y + 0.018
    val lightX = 0.58
    val lightY = -1.0
    val lightZ = 0.36

    data class ShadowPoint(val x: Double, val z: Double)
    fun cross(origin: ShadowPoint, first: ShadowPoint, second: ShadowPoint): Double =
      (first.x - origin.x) * (second.z - origin.z) -
        (first.z - origin.z) * (second.x - origin.x)

    fun convexHull(points: List<ShadowPoint>): List<ShadowPoint> {
      val sorted = points
        .distinctBy { "${kotlin.math.round(it.x * 10000.0)}:${kotlin.math.round(it.z * 10000.0)}" }
        .sortedWith(compareBy<ShadowPoint> { it.x }.thenBy { it.z })
      if (sorted.size <= 2) return sorted
      val lower = mutableListOf<ShadowPoint>()
      for (point in sorted) {
        while (lower.size >= 2 && cross(lower[lower.size - 2], lower.last(), point) <= 0.0) {
          lower.removeAt(lower.lastIndex)
        }
        lower.add(point)
      }
      val upper = mutableListOf<ShadowPoint>()
      for (point in sorted.asReversed()) {
        while (upper.size >= 2 && cross(upper[upper.size - 2], upper.last(), point) <= 0.0) {
          upper.removeAt(upper.lastIndex)
        }
        upper.add(point)
      }
      return (lower.dropLast(1) + upper.dropLast(1))
    }

    fun projectToGround(point: ScenePoint): ShadowPoint? {
      val distance = (groundY - point.y) / lightY
      if (distance < 0.0) return null
      return ShadowPoint(point.x + lightX * distance, point.z + lightZ * distance)
    }

    val roofs = sceneState.objects.filter { normalizeKind(it.kind) == "roof" }
    val candidates = if (roofs.isNotEmpty()) {
      roofs
    } else {
      val highestY = sceneState.objects.maxOf { RenderSceneGeometryUtils.transformBounds(it.bounds).max.y }
      sceneState.objects.filter { objectData ->
        normalizeKind(objectData.kind) == "wall" &&
          RenderSceneGeometryUtils.transformBounds(objectData.bounds).max.y >= highestY - 0.20
      }
    }
    val polygons = candidates.mapNotNull { objectData ->
      val points = RenderSceneGeometryUtils.boxCorners(objectData.bounds)
        .map(RenderSceneGeometryUtils::toFilamentPoint)
        .mapNotNull(::projectToGround)
      val hull = convexHull(points)
      hull.takeIf { it.size >= 3 }
    }
    if (polygons.isEmpty()) return null

    val vertices = mutableListOf<ScenePoint>()
    val indices = mutableListOf<Int>()
    for (polygon in polygons) {
      val base = vertices.size
      vertices += polygon.map { point -> ScenePoint(point.x, groundY, point.z) }
      for (index in 1 until polygon.size - 1) {
        indices += base
        indices += base + index
        indices += base + index + 1
      }
    }
    if (vertices.isEmpty() || indices.isEmpty()) return null

    val vertexData = ByteBuffer.allocateDirect(vertices.size * 12).order(ByteOrder.nativeOrder())
    for (point in vertices) {
      vertexData.putFloat(point.x.toFloat())
      vertexData.putFloat(point.y.toFloat())
      vertexData.putFloat(point.z.toFloat())
    }
    vertexData.flip()
    val indexData = ByteBuffer
      .allocateDirect(indices.size * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder())
      .asIntBuffer()
    indices.forEach(indexData::put)
    indexData.flip()
    val entity = EntityManager.get().create()
    val materialInstance = material.createInstance().also { instance ->
      applySectionBoxState(instance)
      instance.setParameter("displayShade", 0.0f)
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        0.08f,
        0.10f,
        0.12f,
        0.20f,
      )
    }
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(vertices.size)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 12)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vertexData) }
    val indexBuffer = IndexBuffer.Builder()
      .indexCount(indices.size)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
      .also { it.setBuffer(engine, indexData) }
    RenderableManager.Builder(1)
      .boundingBox(RenderSceneGeometryUtils.filamentBox(RenderSceneGeometryUtils.boundsForPoints(vertices)))
      .culling(true)
      .priority(1)
      .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, indices.size)
      .material(0, materialInstance)
      .build(engine, entity)
    val attached = staticShadowVisible
    if (attached) scene.addEntity(entity)
    Log.i(TAG, "Baked shadow mesh: polygons=${polygons.size}, vertices=${vertices.size}, triangles=${indices.size / 3}")
    return StaticShadowBatchEntry(
      entity = entity,
      vertexBuffer = vertexBuffer,
      indexBuffer = indexBuffer,
      materialInstance = materialInstance,
      vertexCount = vertices.size,
      indexCount = indices.size,
      attached = attached,
    )
  }

  fun destroyStaticShadowBatch(
    batch: StaticShadowBatchEntry?,
    engine: Engine,
    scene: Scene?,
  ) {
    if (batch == null) return
    if (batch.attached) scene?.removeEntity(batch.entity)
    engine.destroyEntity(batch.entity)
    engine.destroyMaterialInstance(batch.materialInstance)
    engine.destroyVertexBuffer(batch.vertexBuffer)
    engine.destroyIndexBuffer(batch.indexBuffer)
    EntityManager.get().destroy(batch.entity)
  }
}
