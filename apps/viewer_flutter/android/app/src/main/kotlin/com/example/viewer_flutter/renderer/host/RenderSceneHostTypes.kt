package com.example.viewer_flutter

import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.VertexBuffer

internal data class CachedVisualObject(
  val revision: Int,
  val isSection: Boolean,
  val isFamilyPlanSymbol: Boolean,
  val largeIfcProxy: Boolean,
  val positionCount: Int,
  val indexCount: Int,
  val featureEdgeCount: Int,
  val visualObject: NativeVisualObject,
)

// Native face batches keep their material instances separate from edge and
// selection geometry, so display-style changes cannot turn faces into lines.
internal data class FilamentRenderableEntry(
  val objectData: SceneObject,
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  var material: Material,
  var materialInstance: MaterialInstance,
  val baseColor: FloatArray,
  val bounds: SceneBounds,
  var attached: Boolean = false,
)

internal data class EdgeBatchKey(
  val kind: String,
  val levelId: Long?,
  val tileX: Int,
  val tileZ: Int,
  val curvedWall: Boolean = false,
  val nativeKindMask: Long? = null,
  val nativeChunkIndex: Int? = null,
  val materialCategory: String = "",
)

internal data class EdgePointKey(val x: Long, val y: Long, val z: Long)

internal data class EdgeSegmentKey(
  val first: EdgePointKey,
  val second: EdgePointKey,
)

internal data class FaceBatchKey(
  val kind: String,
  val materialVariant: String,
  val tileX: Int,
  val tileZ: Int,
  val levelId: Long? = null,
)

internal data class FaceBatchEntry(
  val key: FaceBatchKey,
  val representative: SceneObject,
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  var material: Material,
  var materialInstance: MaterialInstance,
  val baseColor: FloatArray,
  val bounds: SceneBounds,
  val objectCount: Int,
  val vertexCount: Int,
  val indexCount: Int,
  val nativeKindMask: Long? = null,
  val nativeChunkIndex: Int? = null,
  var attached: Boolean = false,
  val elementIds: Set<Long> = emptySet(),
)

/**
 * One translation-invariant mesh shared by repeated BIM instances.
 *
 * Every entity keeps its own TransformManager component and culling bounds,
 * while Filament's automatic instancing combines entities that reference the
 * same buffers and MaterialInstance into one GPU submission.
 */
internal data class InstanceFaceGroupEntry(
  val kind: String,
  val representative: SceneObject,
  val entities: List<Int>,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  var material: Material,
  var materialInstance: MaterialInstance,
  val baseColor: FloatArray,
  val bounds: SceneBounds,
  val objectCount: Int,
  val vertexCount: Int,
  val indexCount: Int,
  var attached: Boolean = false,
  val elementIds: Set<Long> = emptySet(),
)

internal data class InstanceFaceKey(
  val kind: String,
  val materialVariant: String,
  val colorHash: Int,
  val vertexCount: Int,
  val indexCount: Int,
  val shapeHash: Long,
  val levelId: Long? = null,
)

internal data class NormalizedInstanceGeometry(
  val key: InstanceFaceKey,
  val geometry: GeometryData,
  val translation: ScenePoint,
  val rotationRadians: Double = 0.0,
  val rotationMatrix3x3: FloatArray? = null,
)


internal data class EdgeBatchEntry(
  val key: EdgeBatchKey,
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  val materialInstance: MaterialInstance,
  val vertexCount: Int,
  val indexCount: Int,
  val bounds: SceneBounds = SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0)),
  var attached: Boolean = false,
  val elementIds: Set<Long> = emptySet(),
)

/**
 * A precomputed, low-cost architectural shadow silhouette.
 *
 * This is deliberately a mesh, not a Filament light/shadow-map pass. It is
 * rebuilt only with the authoritative scene geometry and then merely toggled
 * with projection/display visibility while the camera moves.
 */
internal data class StaticShadowBatchEntry(
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  val materialInstance: MaterialInstance,
  val vertexCount: Int,
  val indexCount: Int,
  var attached: Boolean = false,
)

internal data class GroundReceiverEntry(
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  val materialInstance: MaterialInstance,
  var attached: Boolean = false,
)

internal data class GridBatchEntry(
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  val materialInstance: MaterialInstance,
  var attached: Boolean = false,
)

internal data class FilamentSceneMetrics(
  val bounds: SceneBounds,
  val objectCount: Int,
  val vertexCount: Int,
  val indexCount: Int,
  val edgeBatchCount: Int,
  val edgeVertexCount: Int,
  val edgeIndexCount: Int,
  val instanceGroupCount: Int,
  val instancedObjectCount: Int,
  val sharedFaceVertexCount: Int,
)

internal data class NativeVisualObject(
  val elementId: Long?,
  val kind: String,
  val selectable: Boolean,
  val bounds: SceneBounds,
  val metadata: Map<String, String>,
  val points: List<ScenePoint>,
  val triangles: List<IntArray>,
  val featureEdges: List<NativeVisualEdge>,
  val levelId: Long? = null,
)

internal data class NativePlanSymbolCommand(
  val kind: Char,
  val x: Double = 0.0,
  val y: Double = 0.0,
)

internal data class NativeCameraRay(
  val origin: ScenePoint,
  val direction: ScenePoint,
)

/** A convex clipping volume shared by the interactive box and section views. */
internal data class ClipPlane(
  val normal: ScenePoint,
  val offset: Double,
) {
  fun distance(point: ScenePoint): Double =
    normal.x * point.x + normal.y * point.y + normal.z * point.z + offset
}

internal enum class ClipVolumeMode { NONE, SECTION_BOX, SECTION_VIEW }

/** Single authority for every clipping consumer: faces, borders and views. */
internal data class ClipVolumeState(
  val mode: ClipVolumeMode = ClipVolumeMode.NONE,
  val planes: List<ClipPlane> = emptyList(),
  val boxMin: ScenePoint = ScenePoint(-100000.0, -100000.0, -100000.0),
  val boxMax: ScenePoint = ScenePoint(100000.0, 100000.0, 100000.0),
  val sectionDirection: ScenePoint? = null,
  val sectionCenter: ScenePoint = ScenePoint(0.0, 0.0, 0.0),
  val sectionLength: Double = 1.0,
) {
  val active: Boolean get() = mode != ClipVolumeMode.NONE
  val isSectionBox: Boolean get() = mode == ClipVolumeMode.SECTION_BOX

  companion object {
    fun none() = ClipVolumeState()
  }
}

internal data class NativeSurfaceDraft(
  val kind: String,
  val closed: Boolean,
  val boundarySketch: Boolean,
  val committedPointCount: Int?,
  val label: String?,
  val areaSquareMeters: Double?,
  val points: List<ScenePoint>,
)

internal data class CachedEdgeGeometry(
  val revision: Int,
  val junctionSignature: Int,
  val geometry: GeometryData,
)

internal fun Double.format(digits: Int): String = "%.${digits}f".format(this)

