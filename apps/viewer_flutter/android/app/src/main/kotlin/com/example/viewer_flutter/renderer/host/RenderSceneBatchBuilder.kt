package com.example.viewer_flutter

import android.opengl.Matrix
import android.util.Log
import com.google.android.filament.Colors
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Scene
import com.google.android.filament.VertexBuffer
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.IntBuffer
import java.util.ArrayList

/**
 * Filament renderable and batch construction for faces, edges, instances, and direct renderables.
 */
internal object RenderSceneBatchBuilder {

  private const val MAX_MERGED_VERTICES = 60_000

  private val STRUCTURAL_EARLY_Z_KINDS = setOf(
    "wall",
    "floor",
    "slab",
    "roof",
    "site",
    "ground",
    "column",
    "beam",
    "stair",
    "ceiling",
    "foundation",
    "structuralfoundation",
    "structuralframing",
    "structuralcolumn",
    "pad",
    "ramp",
  )

  fun renderPriorityForKind(kind: String, isGlass: Boolean): Int {
    if (isGlass) return 2
    return if (normalizeKind(kind) in STRUCTURAL_EARLY_Z_KINDS) 0 else 1
  }

  private fun buildIndexBuffer(
    engine: Engine,
    vertexCount: Int,
    indexCount: Int,
    sourceIndices: IntBuffer,
  ): IndexBuffer {
    val indices = sourceIndices.duplicate().apply { rewind() }
    return if (vertexCount <= 65535) {
      val shortBuf = ByteBuffer.allocateDirect(indexCount * 2)
        .order(ByteOrder.nativeOrder())
        .asShortBuffer()
      while (indices.hasRemaining()) {
        shortBuf.put(indices.get().toShort())
      }
      shortBuf.flip()
      IndexBuffer.Builder()
        .indexCount(indexCount)
        .bufferType(IndexBuffer.Builder.IndexType.USHORT)
        .build(engine)
        .also { it.setBuffer(engine, shortBuf) }
    } else {
      val directIndices = ByteBuffer.allocateDirect(indexCount * 4)
        .order(ByteOrder.nativeOrder())
        .asIntBuffer()
        .apply {
          put(indices)
          flip()
        }
      IndexBuffer.Builder()
        .indexCount(indexCount)
        .bufferType(IndexBuffer.Builder.IndexType.UINT)
        .build(engine)
        .also { it.setBuffer(engine, directIndices) }
    }
  }

  fun createRenderable(
    engine: Engine,
    sharedMaterial: Material,
    objectData: SceneObject,
    geometry: GeometryData,
    shadowsEnabled: Boolean,
    isGlass: Boolean,
    baseColor: FloatArray,
    setupMaterialInstance: (MaterialInstance) -> Unit,
  ): FilamentRenderableEntry {
    val vertexData = RenderSceneGeometryUtils.vertexDataWithTangents(geometry)
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(geometry.vertexCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
      .build(engine)
    vertexBuffer.setBufferAt(engine, 0, vertexData)

    val indexBuffer = IndexBuffer.Builder()
      .indexCount(geometry.indexCount)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
    indexBuffer.setBuffer(engine, geometry.indexData)

    val entity = EntityManager.get().create()
    val materialInstance = sharedMaterial.createInstance()
    setupMaterialInstance(materialInstance)
    materialInstance.setParameter(
      "baseColor",
      Colors.RgbaType.LINEAR,
      baseColor[0],
      baseColor[1],
      baseColor[2],
      baseColor[3],
    )
    val bounds = geometry.bounds
    RenderableManager.Builder(1)
      .boundingBox(RenderSceneGeometryUtils.filamentBox(bounds))
      .culling(true)
      .priority(renderPriorityForKind(objectData.kind, isGlass))
      .castShadows(shadowsEnabled && !isGlass && RenderSceneLightingMath.isShadowCasterKind(objectData.kind))
      .receiveShadows(shadowsEnabled && RenderSceneLightingMath.isShadowReceiverKind(objectData.kind))
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, geometry.indexCount)
      .material(0, materialInstance)
      .build(engine, entity)

    return FilamentRenderableEntry(
      objectData = objectData,
      entity = entity,
      vertexBuffer = vertexBuffer,
      indexBuffer = indexBuffer,
      material = sharedMaterial,
      materialInstance = materialInstance,
      baseColor = baseColor,
      bounds = bounds,
    )
  }

  fun createFaceBatches(
    engine: Engine,
    scene: Scene,
    chunks: Map<FaceBatchKey, List<Pair<SceneObject, GeometryData>>>,
    fallbackMaterial: Material,
    shadowsEnabled: Boolean,
    faceBatches: MutableList<FaceBatchEntry>,
    resolveMaterial: (SceneObject, Material) -> Material,
    displayBaseColor: (SceneObject) -> FloatArray,
    setupMaterialInstance: (MaterialInstance, SceneObject) -> Unit,
    faceVisible: (SceneObject) -> Boolean,
  ) {
    for ((key, sources) in chunks) {
      val representative = sources.firstOrNull()?.first ?: continue
      val geometry = RenderSceneGeometryUtils.combineGeometry(sources.map { it.second }) ?: continue
      val sharedMaterial = resolveMaterial(representative, fallbackMaterial)
      val baseColor = displayBaseColor(representative)
      val vertexData = RenderSceneGeometryUtils.vertexDataWithTangents(geometry)
      val vertexBuffer = VertexBuffer.Builder()
        .bufferCount(1)
        .vertexCount(geometry.vertexCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
        .build(engine).also { it.setBufferAt(engine, 0, vertexData) }
      val indexBuffer = buildIndexBuffer(engine, geometry.vertexCount, geometry.indexCount, geometry.indexData)
      val entity = EntityManager.get().create()
      val materialInstance = sharedMaterial.createInstance().also { instance ->
        setupMaterialInstance(instance, representative)
        instance.setParameter(
          "baseColor", Colors.RgbaType.LINEAR,
          baseColor[0], baseColor[1], baseColor[2], baseColor[3],
        )
      }
      val isGlass = key.materialVariant.contains("glass", ignoreCase = true) ||
        (normalizeKind(key.kind) == "wall" && key.materialVariant == "glass")
      RenderableManager.Builder(1)
        .boundingBox(RenderSceneGeometryUtils.filamentBox(geometry.bounds))
        .culling(true)
        .priority(renderPriorityForKind(key.kind, isGlass))
        .castShadows(shadowsEnabled && !isGlass && RenderSceneLightingMath.isShadowCasterKind(key.kind))
        .receiveShadows(shadowsEnabled && RenderSceneLightingMath.isShadowReceiverKind(key.kind))
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, geometry.indexCount)
        .material(0, materialInstance)
        .build(engine, entity)
      val visible = faceVisible(representative)
      if (visible) scene.addEntity(entity)
      faceBatches.add(
        FaceBatchEntry(
          key = key,
          representative = representative,
          entity = entity,
          vertexBuffer = vertexBuffer,
          indexBuffer = indexBuffer,
          material = sharedMaterial,
          materialInstance = materialInstance,
          baseColor = baseColor,
          bounds = geometry.bounds,
          objectCount = sources.size,
          vertexCount = geometry.vertexCount,
          indexCount = geometry.indexCount,
          attached = visible,
          elementIds = sources.mapNotNull { it.first.elementId }.toSet(),
        )
      )
    }
  }

  fun createEdgeBatches(
    engine: Engine,
    scene: Scene,
    chunks: Map<EdgeBatchKey, List<GeometryData>>,
    activeEdgeMaterial: Material,
    edgeColor: FloatArray,
    edgeBatches: MutableList<EdgeBatchEntry>,
    setupMaterialInstance: (MaterialInstance) -> Unit,
    edgeVisible: (EdgeBatchKey) -> Boolean,
  ) {
    val emittedSegmentsByKind = linkedMapOf<String, MutableSet<EdgeSegmentKey>>()
    for ((key, geometries) in chunks) {
      val emittedSegments = emittedSegmentsByKind.getOrPut(key.kind) { linkedSetOf() }
      val geometry = RenderSceneGeometryUtils.combineEdgeGeometry(geometries, emittedSegments) ?: continue
      val vertexBuffer = VertexBuffer.Builder()
        .bufferCount(1)
        .vertexCount(geometry.vertexCount)
        .attribute(
          VertexBuffer.VertexAttribute.POSITION,
          0,
          VertexBuffer.AttributeType.FLOAT3,
          0,
          geometry.vertexStrideBytes,
        )
        .apply {
          if (geometry.vertexStrideBytes == 28) {
            attribute(
              VertexBuffer.VertexAttribute.CUSTOM0,
              0,
              VertexBuffer.AttributeType.FLOAT4,
              12,
              28,
            )
          }
        }
        .build(engine).also { it.setBufferAt(engine, 0, geometry.vertexData) }
      val indexBuffer = buildIndexBuffer(engine, geometry.vertexCount, geometry.indexCount, geometry.indexData)
      val entity = EntityManager.get().create()
      val materialInstance = activeEdgeMaterial.createInstance().also { instance ->
        setupMaterialInstance(instance)
        instance.setParameter(
          "baseColor",
          Colors.RgbaType.LINEAR,
          edgeColor[0], edgeColor[1], edgeColor[2], edgeColor[3],
        )
      }
      RenderableManager.Builder(1)
        .boundingBox(RenderSceneGeometryUtils.filamentBox(geometry.bounds))
        .culling(true)
        .priority(7)
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, geometry.indexCount)
        .material(0, materialInstance)
        .build(engine, entity)
      val visible = edgeVisible(key)
      if (visible) scene.addEntity(entity)
      edgeBatches.add(
        EdgeBatchEntry(
          key = key,
          entity = entity,
          vertexBuffer = vertexBuffer,
          indexBuffer = indexBuffer,
          materialInstance = materialInstance,
          vertexCount = geometry.vertexCount,
          indexCount = geometry.indexCount,
          bounds = geometry.bounds,
          attached = visible,
        )
      )
    }
  }

  fun createInstanceFaceGroup(
    engine: Engine,
    scene: Scene,
    sources: List<Triple<SceneObject, GeometryData, NormalizedInstanceGeometry>>,
    fallbackMaterial: Material,
    shadowsEnabled: Boolean,
    instanceFaceGroups: MutableList<InstanceFaceGroupEntry>,
    resolveMaterial: (SceneObject, Material) -> Material,
    displayBaseColor: (SceneObject) -> FloatArray,
    setupMaterialInstance: (MaterialInstance, SceneObject) -> Unit,
    faceVisible: (SceneObject) -> Boolean,
    wallSurfaceVariant: (SceneObject) -> String,
  ) {
    val first = sources.firstOrNull() ?: return
    val representative = first.first
    val local = first.third.geometry
    val sharedMaterial = resolveMaterial(representative, fallbackMaterial)
    val baseColor = displayBaseColor(representative)
    val vertexData = RenderSceneGeometryUtils.vertexDataWithTangents(local)
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(local.vertexCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
      .build(engine).also { it.setBufferAt(engine, 0, vertexData) }
    val indexBuffer = buildIndexBuffer(engine, local.vertexCount, local.indexCount, local.indexData)
    val materialInstance = sharedMaterial.createInstance().also { instance ->
      setupMaterialInstance(instance, representative)
      instance.setParameter(
        "baseColor", Colors.RgbaType.LINEAR,
        baseColor[0], baseColor[1], baseColor[2], baseColor[3],
      )
    }
    val visible = faceVisible(representative)
    val isGlass = representative.materialCategory.contains("glass", ignoreCase = true) ||
      (normalizeKind(representative.kind) == "wall" && wallSurfaceVariant(representative) == "glass")
    val transformManager = engine.transformManager
    val entities = ArrayList<Int>(sources.size)
    for ((_, _, normalized) in sources) {
      val entity = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(RenderSceneGeometryUtils.filamentBox(local.bounds))
        .culling(true)
        .priority(if (isGlass) 2 else 0)
        .castShadows(shadowsEnabled && !isGlass && RenderSceneLightingMath.isShadowCasterKind(representative.kind))
        .receiveShadows(shadowsEnabled && RenderSceneLightingMath.isShadowReceiverKind(representative.kind))
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, local.indexCount)
        .material(0, materialInstance)
        .build(engine, entity)
      var transformInstance = transformManager.getInstance(entity)
      if (transformInstance == 0) transformInstance = transformManager.create(entity)
      val transform = FloatArray(16)
      val rotMat = normalized.rotationMatrix3x3
      if (rotMat != null && rotMat.size == 9) {
        transform[0] = rotMat[0]
        transform[1] = rotMat[3]
        transform[2] = rotMat[6]
        transform[3] = 0f

        transform[4] = rotMat[1]
        transform[5] = rotMat[4]
        transform[6] = rotMat[7]
        transform[7] = 0f

        transform[8] = rotMat[2]
        transform[9] = rotMat[5]
        transform[10] = rotMat[8]
        transform[11] = 0f

        transform[12] = normalized.translation.x.toFloat()
        transform[13] = normalized.translation.y.toFloat()
        transform[14] = normalized.translation.z.toFloat()
        transform[15] = 1f
      } else {
        Matrix.setIdentityM(transform, 0)
        Matrix.translateM(
          transform,
          0,
          normalized.translation.x.toFloat(),
          normalized.translation.y.toFloat(),
          normalized.translation.z.toFloat(),
        )
        if (normalized.rotationRadians != 0.0) {
          Matrix.rotateM(
            transform,
            0,
            Math.toDegrees(normalized.rotationRadians).toFloat(),
            0f,
            1f,
            0f,
          )
        }
      }
      transformManager.setTransform(transformInstance, transform)
      if (visible) scene.addEntity(entity)
      entities.add(entity)
    }
    val worldBounds = sources.map { it.second.bounds }.reduce(RenderSceneGeometryUtils::unionBounds)
    instanceFaceGroups.add(
      InstanceFaceGroupEntry(
        kind = normalizeKind(representative.kind),
        representative = representative,
        entities = entities,
        vertexBuffer = vertexBuffer,
        indexBuffer = indexBuffer,
        material = sharedMaterial,
        materialInstance = materialInstance,
        baseColor = baseColor,
        bounds = worldBounds,
        objectCount = sources.size,
        vertexCount = local.vertexCount,
        indexCount = local.indexCount,
        attached = visible,
        elementIds = sources.mapNotNull { it.first.elementId }.toSet(),
      )
    )
  }

  fun createNativeBimCacheChunk(
    engine: Engine,
    scene: Scene,
    chunk: NativeBimCacheChunk,
    index: Int,
    representative: SceneObject,
    displayStyle: String,
    shadowsEnabled: Boolean,
    visible: Boolean,
    sharedMaterial: Material,
    baseColor: FloatArray,
    isGlass: Boolean,
    isShadowCaster: Boolean,
    isShadowReceiver: Boolean,
    transformedBounds: SceneBounds,
    overrideIndices: IntBuffer? = null,
    clipPlanes: List<ClipPlane> = emptyList(),
    onSectionCap: ((RenderSceneGeometryUtils.SectionCutCapResult) -> Unit)? = null,
    setupMaterialInstance: (MaterialInstance) -> Unit,
  ): FaceBatchEntry? {
    val activeIndices = overrideIndices ?: chunk.indices
    val filamentPositions = RenderSceneGeometryUtils.nativeCacheFilamentPositions(chunk)
    val normKind = normalizeKind(chunk.kind)
    val supportsCap = normKind == "wall" || normKind == "floor" || normKind == "slab" ||
      normKind == "roof" || normKind == "column" || normKind == "beam" ||
      normKind == "stair" || normKind == "ceiling" || normKind == "generic" || normKind == "proxy" ||
      normKind == "foundation" || normKind == "structuralfoundation" || normKind == "structuralframing" ||
      normKind == "structuralcolumn" || normKind == "ramp" || normKind == "pad" || normKind == "casework"
    val clipped = if (clipPlanes.isNotEmpty()) {
      RenderSceneGeometryUtils.clipNativeCacheChunk(
        filamentPositions = filamentPositions,
        indices = activeIndices,
        bounds = transformedBounds,
        clipPlanes = clipPlanes,
        generateCap = supportsCap,
      )
    } else null
    if (clipped?.capResult != null) {
      onSectionCap?.invoke(clipped.capResult)
    }
    if (clipped?.empty == true) return null

    val vertexCount = clipped?.vertexCount ?: (filamentPositions.capacity() / 12)
    val indexCount = clipped?.indexCount ?: activeIndices.capacity()
    if (vertexCount <= 0 || indexCount < 3) return null

    return try {
      val vertexData = clipped?.vertexData
        ?: RenderSceneGeometryUtils.nativeCacheFilamentVertexDataWithTangents(chunk, filamentPositions)
      val effectiveIndices = clipped?.indexBuffer ?: activeIndices
      val vertexBuffer = VertexBuffer.Builder()
        .bufferCount(1)
        .vertexCount(vertexCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
        .build(engine)
        .also { buffer ->
          buffer.setBufferAt(engine, 0, vertexData)
        }
      val indexBuffer = buildIndexBuffer(engine, vertexCount, indexCount, effectiveIndices)
      val materialInstance = sharedMaterial.createInstance().also { instance ->
        setupMaterialInstance(instance)
        instance.setParameter(
          "baseColor",
          Colors.RgbaType.LINEAR,
          baseColor[0], baseColor[1], baseColor[2], baseColor[3],
        )
      }
      val entity = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(RenderSceneGeometryUtils.filamentBox(transformedBounds))
        .culling(true)
        .priority(renderPriorityForKind(chunk.kind, isGlass))
        .castShadows(shadowsEnabled && !isGlass && isShadowCaster)
        .receiveShadows(shadowsEnabled && isShadowReceiver)
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, indexCount)
        .material(0, materialInstance)
        .build(engine, entity)
      if (visible) scene.addEntity(entity)
      FaceBatchEntry(
        key = FaceBatchKey(
          kind = normalizeKind(chunk.kind),
          materialVariant = chunk.materialCategory,
          tileX = 0,
          tileZ = 0,
          levelId = chunk.levelId,
        ),
        representative = representative,
        entity = entity,
        vertexBuffer = vertexBuffer,
        indexBuffer = indexBuffer,
        material = sharedMaterial,
        materialInstance = materialInstance,
        baseColor = baseColor,
        bounds = transformedBounds,
        objectCount = 1,
        vertexCount = vertexCount,
        indexCount = indexCount,
        nativeKindMask = chunk.kindMask,
        nativeChunkIndex = index,
        attached = visible,
      )
    } catch (error: Throwable) {
      Log.e("RenderSceneBatchBuilder", "Failed to create native BIM cache chunk $index", error)
      null
    }
  }

  fun createMergedNativeBimCacheBatch(
    engine: Engine,
    scene: Scene,
    chunkItems: List<Triple<Int, NativeBimCacheChunk, IntBuffer?>>,
    representative: SceneObject,
    shadowsEnabled: Boolean,
    visible: Boolean,
    sharedMaterial: Material,
    baseColor: FloatArray,
    isGlass: Boolean,
    isShadowCaster: Boolean,
    isShadowReceiver: Boolean,
    transformedBoundsOf: (NativeBimCacheChunk) -> SceneBounds,
    setupMaterialInstance: (MaterialInstance) -> Unit,
  ): List<FaceBatchEntry> {
    if (chunkItems.isEmpty()) return emptyList()

    data class PreparedChunk(
      val index: Int,
      val chunk: NativeBimCacheChunk,
      val vertexCount: Int,
      val indexCount: Int,
      val vertexData: ByteBuffer,
      val indices: IntBuffer,
      val bounds: SceneBounds,
    )

    val prepared = ArrayList<PreparedChunk>(chunkItems.size)
    for ((index, chunk, overrideIndices) in chunkItems) {
      val activeIndices = overrideIndices ?: chunk.indices
      val filamentPositions = RenderSceneGeometryUtils.nativeCacheFilamentPositions(chunk)
      val vertexCount = filamentPositions.capacity() / 12
      val indexCount = activeIndices.capacity()
      if (vertexCount <= 0 || indexCount < 3) continue
      val vertexData = RenderSceneGeometryUtils.nativeCacheFilamentVertexDataWithTangents(
        chunk,
        filamentPositions,
      )
      prepared.add(
        PreparedChunk(
          index = index,
          chunk = chunk,
          vertexCount = vertexCount,
          indexCount = indexCount,
          vertexData = vertexData,
          indices = activeIndices,
          bounds = transformedBoundsOf(chunk),
        ),
      )
    }
    if (prepared.isEmpty()) return emptyList()

    val subGroups = mutableListOf<MutableList<PreparedChunk>>()
    var currentGroup = mutableListOf<PreparedChunk>()
    var currentVertices = 0
    for (item in prepared) {
      if (currentGroup.isNotEmpty() && currentVertices + item.vertexCount > MAX_MERGED_VERTICES) {
        subGroups.add(currentGroup)
        currentGroup = mutableListOf()
        currentVertices = 0
      }
      currentGroup.add(item)
      currentVertices += item.vertexCount
    }
    if (currentGroup.isNotEmpty()) {
      subGroups.add(currentGroup)
    }

    val created = ArrayList<FaceBatchEntry>(subGroups.size)
    val firstChunk = prepared[0].chunk
    val normalizedKind = normalizeKind(firstChunk.kind)
    val priority = renderPriorityForKind(firstChunk.kind, isGlass)

    for (group in subGroups) {
      val totalVertices = group.sumOf { it.vertexCount }
      val totalIndices = group.sumOf { it.indexCount }
      if (totalVertices <= 0 || totalIndices < 3) continue

      try {
        val combinedVertexData = ByteBuffer.allocateDirect(totalVertices * 28)
          .order(ByteOrder.nativeOrder())
        val useUShort = totalVertices <= 65535
        val combinedShortBuf = if (useUShort) {
          ByteBuffer.allocateDirect(totalIndices * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
        } else null
        val combinedIntBuf = if (!useUShort) {
          ByteBuffer.allocateDirect(totalIndices * 4).order(ByteOrder.nativeOrder()).asIntBuffer()
        } else null

        var vertexOffset = 0
        var combinedBounds = group[0].bounds
        for (itemIndex in group.indices) {
          val item = group[itemIndex]
          if (itemIndex > 0) {
            combinedBounds = RenderSceneGeometryUtils.unionBounds(combinedBounds, item.bounds)
          }
          val vDup = item.vertexData.duplicate().apply {
            position(0)
            limit(item.vertexCount * 28)
          }
          combinedVertexData.put(vDup)
          val iDup = item.indices.duplicate().apply { rewind() }
          if (combinedShortBuf != null) {
            while (iDup.hasRemaining()) {
              combinedShortBuf.put((iDup.get() + vertexOffset).toShort())
            }
          } else if (combinedIntBuf != null) {
            while (iDup.hasRemaining()) {
              combinedIntBuf.put(iDup.get() + vertexOffset)
            }
          }
          vertexOffset += item.vertexCount
        }
        combinedVertexData.flip()

        val vertexBuffer = VertexBuffer.Builder()
          .bufferCount(1)
          .vertexCount(totalVertices)
          .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
          .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
          .build(engine)
          .also { buffer -> buffer.setBufferAt(engine, 0, combinedVertexData) }

        val indexBuffer = if (combinedShortBuf != null) {
          combinedShortBuf.flip()
          IndexBuffer.Builder()
            .indexCount(totalIndices)
            .bufferType(IndexBuffer.Builder.IndexType.USHORT)
            .build(engine)
            .also { it.setBuffer(engine, combinedShortBuf) }
        } else {
          combinedIntBuf!!.flip()
          IndexBuffer.Builder()
            .indexCount(totalIndices)
            .bufferType(IndexBuffer.Builder.IndexType.UINT)
            .build(engine)
            .also { it.setBuffer(engine, combinedIntBuf) }
        }

        val materialInstance = sharedMaterial.createInstance().also { instance ->
          setupMaterialInstance(instance)
          instance.setParameter(
            "baseColor",
            Colors.RgbaType.LINEAR,
            baseColor[0], baseColor[1], baseColor[2], baseColor[3],
          )
        }
        val entity = EntityManager.get().create()
        RenderableManager.Builder(1)
          .boundingBox(RenderSceneGeometryUtils.filamentBox(combinedBounds))
          .culling(true)
          .priority(priority)
          .castShadows(shadowsEnabled && !isGlass && isShadowCaster)
          .receiveShadows(shadowsEnabled && isShadowReceiver)
          .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, totalIndices)
          .material(0, materialInstance)
          .build(engine, entity)
        if (visible) scene.addEntity(entity)
        created.add(
          FaceBatchEntry(
            key = FaceBatchKey(
              kind = normalizedKind,
              materialVariant = firstChunk.materialCategory,
              tileX = 0,
              tileZ = 0,
              levelId = firstChunk.levelId,
            ),
            representative = representative,
            entity = entity,
            vertexBuffer = vertexBuffer,
            indexBuffer = indexBuffer,
            material = sharedMaterial,
            materialInstance = materialInstance,
            baseColor = baseColor,
            bounds = combinedBounds,
            objectCount = group.size,
            vertexCount = totalVertices,
            indexCount = totalIndices,
            nativeKindMask = firstChunk.kindMask,
            nativeChunkIndex = if (group.size == 1) group[0].index else null,
            attached = visible,
          ),
        )
      } catch (error: Throwable) {
        Log.e("RenderSceneBatchBuilder", "Failed to create merged native BIM cache batch", error)
      }
    }
    return created
  }
}
