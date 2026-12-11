package com.example.viewer_flutter

import android.util.Log
import com.google.android.filament.Colors
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Scene
import com.google.android.filament.View
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.floor
import kotlin.math.round

/**
 * Encapsulates scene geometry loading, GPU renderable & batch allocation,
 * visibility synchronization, and incremental mesh updates.
 */
internal class RenderSceneBatchController(
  private val host: Host,
) {
  interface Host {
    val engine: Engine?
    val scene: Scene?
    val filamentView: View?
    val materials: RenderSceneMaterialBundle?
    val material: Material?
    val planEdgeMaterial: Material?
    val edgeMaterial: Material?
    val groundMaterial: Material?
    val gridMaterial: Material?
    val shadowMaterial: Material?
    val solidWindowGlassMaterial: Material?
    val solidWallGlassMaterial: Material?
    val windowGlassMaterial: Material?
    val wallGlassMaterial: Material?
    val solidWindowMaterial: Material?
    val windowMaterial: Material?
    val materialBuilderReady: Boolean
    var currentScene: SceneState?
    var compatibilityScene: SceneState?
    var currentSceneFingerprint: Long?
    val nativeBimCache: NativeBimCacheBridge.NativeBimCache?
    val selectionOverlay: NativeSelectionOverlay
    val sceneMetrics: FilamentSceneMetrics

    var projectionMode: String
    var displayStyle: String
    var activeDiscipline: String
    val edgeLineStyle: String
    val viewportTheme: String
    val activeLevelId: Long?
    val visibleKinds: MutableSet<String>
    val shadowsEnabled: Boolean
    val isInteracting: Boolean
    val orbitDistance: Double
    val orbitCenter: ScenePoint
    val clipVolume: ClipVolumeState
    val clipPlanes: List<ClipPlane>
    val edgeLineWidth: Float
    val sectionCutFillColor: String
    val sectionCutEdgeWidth: Float
    fun sectionCutCapRgba(): FloatArray
    val isometricCurvedWallEdgeVisible: Boolean
    val renderables: MutableMap<Long, FilamentRenderableEntry>
    val faceBatches: MutableList<FaceBatchEntry>
    val instanceFaceGroups: MutableList<InstanceFaceGroupEntry>
    val edgeBatches: MutableList<EdgeBatchEntry>
    val attachedEntities: MutableSet<Int>
    var gridBatch: GridBatchEntry?
    var groundReceiver: GroundReceiverEntry?
    var staticShadowBatch: StaticShadowBatchEntry?
    val selectedElementId: Long?
    val selectedElementIds: Set<Long>
    val highlightedElementId: Long?
    val edgeGeometryCache: MutableMap<Long, CachedEdgeGeometry>
    val visualObjectCache: MutableMap<Long, CachedVisualObject>
    var importedMeshEdgeBudgetRemaining: Int
    var edgeGeometryPixelsPerMeter: Double
    var edgeGeometryScaleRefreshPending: Boolean
    var instanceGroupingEnabled: Boolean
    var renderDirty: Boolean
    var statusMessage: String

    fun buildRuntimeMaterial(): Boolean
    fun rebuildNativeBimCacheScene(engine: Engine, scene: Scene, cache: NativeBimCacheBridge.NativeBimCache, material: Material)
    fun currentIsometricPixelsPerMeter(): Double?
    fun supportsFilamentShadows(mode: String): Boolean
    fun realShadowVisible(mode: String): Boolean
    fun applySectionBoxState(instance: MaterialInstance)
    fun applyDisplayStyle(instance: MaterialInstance)
    fun applyEdgeParams(instance: MaterialInstance)
    fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject)
    fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject)
    fun viewportEdgeColor(): FloatArray
    fun viewportGridColor(): FloatArray
    fun viewportGroundColor(): FloatArray
    fun displayBaseColor(objectData: SceneObject): FloatArray
    fun toVisualObject(objectData: SceneObject): NativeVisualObject
    fun objectGeometry(objectData: SceneObject): GeometryData?
    fun edgeGeometryFor(objectData: SceneObject, geometry: GeometryData?, wallJunctionElevations: List<Double>): GeometryData?
    fun nativeCacheBatchVisible(mask: Long, levelId: Long?): Boolean
    fun nativeCacheChunkVisible(chunk: NativeBimCacheChunk): Boolean
    fun transformBounds(bounds: SceneBounds): SceneBounds
    fun updateMetrics()
    fun updateStatus(customMessage: String? = null)
    fun requestRender(keepAliveMs: Long = 0L)
    fun invalidate()
  }

  companion object {
    private const val TAG = "RenderSceneFilamentHost"
  }

  fun resetImportedMeshEdgeBudget() {
    host.importedMeshEdgeBudgetRemaining = RenderSceneHostEdgeBuilder.IMPORTED_MESH_EDGE_SEGMENT_BUDGET
  }

  fun staticShadowVisible(): Boolean = false

  fun kindVisible(kind: String): Boolean =
    host.visibleKinds.isEmpty() || host.visibleKinds.contains(normalizeKind(kind))

  fun openingVisibleInPlan(kind: String): Boolean =
    host.projectionMode != "topDown" || (kind != "door" && kind != "window")

  fun levelVisible(levelId: Long?): Boolean =
    host.projectionMode != "topDown" || host.activeLevelId == null ||
      levelId == null || levelId == 0L || levelId == host.activeLevelId

  fun faceVisible(objectData: SceneObject): Boolean {
    if (isDemolished(objectData)) return false
    if (host.displayStyle == "wireframe") return false
    val kind = normalizeKind(objectData.kind)
    if (kind == "sectioncap") return true
    if (!kindVisible(kind) || !levelVisible(objectData.levelId) || !openingVisibleInPlan(kind)) return false
    if (isFamilyPlanObject(objectData)) return false
    if (host.projectionMode == "topDown" && (kind == "wall" || kind == "stair")) return false
    return true
  }

  private val largeSceneInteractionHiddenKinds = setOf(
    "lightingfixture",
    "lightingfixtures",
    "lightingdevice",
    "plumbingfixture",
    "plumbingfixtures",
    "electricalfixture",
    "electricalfixtures",
    "electricalequipment",
    "mechanicalequipment",
    "furniture",
    "furnituresystems",
    "specialityequipment",
    "sprinkler",
    "sprinklers",
    "baluster",
  )

  private val largeSceneInteractionHiddenCategories = setOf(
    "lighting fixtures",
    "lighting devices",
    "plumbing fixtures",
    "electrical fixtures",
    "electrical equipment",
    "mechanical equipment",
    "furniture",
    "furniture systems",
    "specialty equipment",
    "sprinklers",
    "balusters",
  )

  fun edgeVisible(kind: String): Boolean =
    (host.displayStyle == "wireframe" || host.displayStyle == "solid" || host.displayStyle == "shaded") &&
      kindVisible(kind) && openingVisibleInPlan(kind) &&
      !(host.projectionMode == "topDown" && (kind == "wall" || kind == "stair"))

  fun isHeavyScene(): Boolean =
    host.sceneMetrics.indexCount / 3 > 250_000 ||
      host.faceBatches.size > 60 ||
      host.instanceFaceGroups.size > 20 ||
      host.faceBatches.sumOf { it.indexCount.toLong() } / 3L > 250_000L

  fun isDetailBatch(kind: String, materialVariant: String): Boolean =
    materialVariant.startsWith("detail:", ignoreCase = true) ||
      normalizeKind(kind) in largeSceneInteractionHiddenKinds

  fun isDetailEdgeKind(kind: String): Boolean =
    normalizeKind(kind) in largeSceneInteractionHiddenKinds

  fun isWithinDetailLod(
    bounds: SceneBounds,
    kind: String,
    materialVariant: String,
    isEdge: Boolean,
  ): Boolean {
    if (host.projectionMode != "isometric") return true
    if (!isEdge && (host.activeDiscipline == "mep" || host.activeDiscipline == "structure")) return true
    if (isEdge) {
      if (!isDetailEdgeKind(kind)) return true
    } else if (!isDetailBatch(kind, materialVariant)) {
      return true
    }
    val dist = host.orbitDistance
    if (dist <= 45.0) return true
    val dx = bounds.max.x - bounds.min.x
    val dy = bounds.max.y - bounds.min.y
    val dz = bounds.max.z - bounds.min.z
    val diag = kotlin.math.sqrt(dx * dx + dy * dy + dz * dz)
    val cx = (bounds.min.x + bounds.max.x) * 0.5 - host.orbitCenter.x
    val cy = (bounds.min.y + bounds.max.y) * 0.5 - host.orbitCenter.y
    val cz = (bounds.min.z + bounds.max.z) * 0.5 - host.orbitCenter.z
    val effectiveDist = kotlin.math.max(dist + kotlin.math.sqrt(cx * cx + cy * cy + cz * cz) * 0.35, 1.0)
    val ratio = diag / effectiveDist
    return if (isEdge) ratio >= 0.035 else ratio >= 0.025
  }

  fun edgeVisible(key: EdgeBatchKey): Boolean {
    if (key.kind == "sectioncutedge") {
      return host.projectionMode != "topDown" &&
        (host.displayStyle == "wireframe" || (host.edgeLineStyle != "off" &&
          (host.displayStyle == "solid" || host.displayStyle == "shaded")))
    }
    if (host.displayStyle != "wireframe" &&
      !ViewportUnderlayPolicy.isEdgeVisibleInDiscipline(host.activeDiscipline, host.projectionMode, key.kind)
    ) {
      return false
    }
    return (host.projectionMode == "topDown" || host.displayStyle == "wireframe" || host.edgeLineStyle != "off") &&
      (host.displayStyle == "wireframe" || host.displayStyle == "solid" || host.displayStyle == "shaded") &&
      (key.nativeKindMask?.let { mask -> host.nativeCacheBatchVisible(mask, key.levelId) }
        ?: (kindVisible(key.kind) && levelVisible(key.levelId))) &&
      openingVisibleInPlan(key.kind) &&
      !(host.projectionMode == "topDown" && (key.kind == "wall" || key.kind == "stair")) &&
      (host.displayStyle == "wireframe" || host.projectionMode != "isometric" ||
        !key.curvedWall || host.isometricCurvedWallEdgeVisible)
  }

  fun isDemolished(objectData: SceneObject): Boolean {
    val phaseDemolished = objectData.metadata["Phase Demolished"]
      ?: objectData.metadata["property.Phase Demolished"]
      ?: objectData.metadata["phase_demolished"]
    return phaseDemolished != null &&
      phaseDemolished.isNotBlank() &&
      !phaseDemolished.equals("none", ignoreCase = true)
  }

  fun isFamilyPlanObject(objectData: SceneObject): Boolean =
    host.projectionMode == "topDown" &&
      (normalizeKind(objectData.kind) in setOf("column", "proxy", "furniture", "fixture", "casework", "equipment", "generic") ||
        !objectData.metadata["family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["property.family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["family_plan_svg"].isNullOrBlank())

  fun isFamilyPlanObject(elementId: Long?): Boolean =
    elementId != null && host.currentScene?.objects?.any { objectData ->
      objectData.elementId == elementId && isFamilyPlanObject(objectData)
    } == true

  fun currentTileSizeMeters(): Double {
    val count = host.currentScene?.objectCount ?: 0
    return when {
      count >= 1500 -> 96.0
      count >= 500 -> 64.0
      else -> 24.0
    }
  }

  fun edgeBatchKey(objectData: SceneObject, bounds: SceneBounds): EdgeBatchKey {
    val tileSizeMeters = currentTileSizeMeters()
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    return EdgeBatchKey(
      kind = normalizeKind(objectData.kind),
      levelId = if (host.projectionMode == "topDown") objectData.levelId else null,
      tileX = floor(centerX / tileSizeMeters).toInt(),
      tileZ = floor(centerZ / tileSizeMeters).toInt(),
      curvedWall = normalizeKind(objectData.kind) == "wall" &&
        objectData.metadata["curve_kind"] == "arc",
    )
  }

  fun faceBatchKey(objectData: SceneObject, bounds: SceneBounds): FaceBatchKey {
    val kind = normalizeKind(objectData.kind)
    val tileSizeMeters = currentTileSizeMeters()
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    val materialVariant = faceMaterialVariant(objectData)
    return FaceBatchKey(
      kind = kind,
      materialVariant = materialVariant,
      levelId = if (host.projectionMode == "topDown") objectData.levelId else null,
      tileX = floor(centerX / tileSizeMeters).toInt(),
      tileZ = floor(centerZ / tileSizeMeters).toInt(),
    )
  }

  fun faceMaterialVariant(objectData: SceneObject): String {
    val kind = normalizeKind(objectData.kind)
    val customColor = objectData.metadata["material_color"]
      ?: objectData.metadata["materialColor"]
      ?: objectData.metadata["color"]
      ?: ""
    val matClass = RenderSceneStyle.classifyMaterial(objectData).name.lowercase()
    val base = "$kind:$matClass"
    return if (customColor.isNotEmpty()) {
      "$base:$customColor"
    } else {
      base
    }
  }

  fun isInstanceCandidate(objectData: SceneObject): Boolean =
    NativeFamilyInstancingPolicy.isCandidate(
      normalizedKind = normalizeKind(objectData.kind),
      metadata = objectData.metadata,
      groupingEnabled = host.instanceGroupingEnabled,
      clipActive = host.clipVolume.active,
    )

  fun isWorldPrebakedGeometry(objectData: SceneObject): Boolean {
    val meta = objectData.metadata
    return meta.containsKey("revit_id") ||
      meta["external_mesh"] == "true" ||
      meta.containsKey("parent_element_id") ||
      meta.containsKey("ifc_entity") ||
      meta.containsKey("ifc_proxy") ||
      meta["source_format"] != null
  }

  fun hasAutoFamilyInstancingKey(objectData: SceneObject): Boolean {
    val meta = objectData.metadata
    val hasSymbolKey = !meta["family_asset_id"].isNullOrBlank() ||
      !meta["family_asset_key"].isNullOrBlank()
    if (!hasSymbolKey) return false
    return meta["family_origin"] == "imported_auto_family" ||
      meta.containsKey("family_symbol_mesh_id") ||
      meta.containsKey("revit_basis") ||
      meta.containsKey("revit_rotation_rad")
  }

  private fun parseFilamentRotationMatrix(metadata: Map<String, String>): FloatArray? {
    if (metadata["revit_mirrored"] == "true") return null
    val raw = metadata["revit_basis"]?.trim() ?: return null
    if (raw.isEmpty()) return null
    val parts = raw.split(',')
    if (parts.size != 9) return null
    val vals = DoubleArray(9)
    for (i in 0 until 9) {
      val v = parts[i].trim().toDoubleOrNull() ?: return null
      if (!v.isFinite()) return null
      vals[i] = v
    }
    val bx0 = vals[0]; val bx1 = vals[1]; val bx2 = vals[2]
    val by0 = vals[3]; val by1 = vals[4]; val by2 = vals[5]
    val bz0 = vals[6]; val bz1 = vals[7]; val bz2 = vals[8]
    val det = bx0 * (by1 * bz2 - by2 * bz1) -
      bx1 * (by0 * bz2 - by2 * bz0) +
      bx2 * (by0 * bz1 - by1 * bz0)
    if (det <= 0.5) return null
    return floatArrayOf(
      bx0.toFloat(), bz0.toFloat(), (-by0).toFloat(),
      bx2.toFloat(), bz2.toFloat(), (-by2).toFloat(),
      (-bx1).toFloat(), (-bz1).toFloat(), by1.toFloat(),
    )
  }

  private fun shouldBuildEdgeForLargeScene(
    objectData: SceneObject,
    sceneObjectCount: Int,
  ): Boolean {
    if (host.projectionMode == "topDown") return true
    if (sceneObjectCount < 500) return true
    val kind = normalizeKind(objectData.kind)
    val category = objectData.metadata["category"]?.trim()?.lowercase() ?: ""
    if (category.contains("mullion") || category.contains("panel") ||
      category.contains("sweep") || category.contains("fixture") ||
      category.contains("equipment") || category.contains("window") ||
      category.contains("door") || category.contains("generic")
    ) {
      return false
    }
    return kind in primaryEdgeKinds && category !in largeSceneEdgeSkippedCategories
  }

  private val primaryEdgeKinds = setOf("wall", "floor", "slab", "roof")

  private val largeSceneEdgeSkippedKinds = setOf(
    "furniture",
    "furnituresystems",
    "planting",
    "entourage",
    "parking",
    "curtainwallmullion",
    "curtainwallmullions",
    "railing",
    "baluster",
    "electricalfixture",
    "electricalfixtures",
    "lightingfixture",
    "lightingfixtures",
    "plumbingfixture",
    "plumbingfixtures",
    "sprinkler",
    "sprinklers",
    "mechanicalequipment",
    "specialityequipment",
  )

  private val largeSceneEdgeSkippedCategories = setOf(
    "furniture",
    "furniture systems",
    "planting",
    "entourage",
    "parking",
    "curtain wall mullions",
    "railings",
    "balusters",
    "electrical fixtures",
    "lighting fixtures",
    "plumbing fixtures",
    "sprinklers",
    "mechanical equipment",
    "specialty equipment",
  )

  fun normalizedInstanceGeometry(
    objectData: SceneObject,
    geometry: GeometryData,
    allocateLocalBuffers: Boolean = true,
  ): NormalizedInstanceGeometry? {
    if (geometry.vertexCount <= 0 || geometry.indexCount <= 0) return null
    val translation = ScenePoint(
      (geometry.bounds.min.x + geometry.bounds.max.x) * 0.5,
      (geometry.bounds.min.y + geometry.bounds.max.y) * 0.5,
      (geometry.bounds.min.z + geometry.bounds.max.z) * 0.5,
    )
    val rotMat = parseFilamentRotationMatrix(objectData.metadata)
    val rotationRadians = if (rotMat == null) {
      objectData.metadata["revit_rotation_rad"]?.toDoubleOrNull()?.takeIf { it.isFinite() } ?: 0.0
    } else {
      0.0
    }
    val cosRot = if (rotationRadians != 0.0) kotlin.math.cos(rotationRadians) else 1.0
    val sinRot = if (rotationRadians != 0.0) kotlin.math.sin(rotationRadians) else 0.0
    val sourceVertices = geometry.vertexData.duplicate().order(ByteOrder.nativeOrder()).apply { rewind() }.asFloatBuffer()
    val localVertexData = if (allocateLocalBuffers) {
      ByteBuffer.allocateDirect(geometry.vertexCount * 12).order(ByteOrder.nativeOrder())
    } else {
      null
    }
    var minLx = Double.POSITIVE_INFINITY
    var minLy = Double.POSITIVE_INFINITY
    var minLz = Double.POSITIVE_INFINITY
    var maxLx = Double.NEGATIVE_INFINITY
    var maxLy = Double.NEGATIVE_INFINITY
    var maxLz = Double.NEGATIVE_INFINITY
    val familySymbol = objectData.metadata["family_asset_key"]
      ?: objectData.metadata["family_name"]?.let { fn ->
        val tn = objectData.metadata["type_name"] ?: ""
        "$fn:$tn"
      }
    var shapeHash = if (!familySymbol.isNullOrEmpty()) {
      familySymbol.hashCode().toLong()
    } else {
      -0x340d631b7bdddcdbL
    }
    fun mix(value: Long) {
      shapeHash = (shapeHash xor value) * 0x100000001b3L
    }
    repeat(geometry.vertexCount) {
      val dx = sourceVertices.get().toDouble() - translation.x
      val dy = sourceVertices.get().toDouble() - translation.y
      val dz = sourceVertices.get().toDouble() - translation.z
      val x: Double
      val y: Double
      val z: Double
      if (rotMat != null) {
        x = rotMat[0] * dx + rotMat[3] * dy + rotMat[6] * dz
        y = rotMat[1] * dx + rotMat[4] * dy + rotMat[7] * dz
        z = rotMat[2] * dx + rotMat[5] * dy + rotMat[8] * dz
      } else {
        x = if (rotationRadians != 0.0) dx * cosRot - dz * sinRot else dx
        y = dy
        z = if (rotationRadians != 0.0) dx * sinRot + dz * cosRot else dz
      }
      if (x < minLx) minLx = x
      if (y < minLy) minLy = y
      if (z < minLz) minLz = z
      if (x > maxLx) maxLx = x
      if (y > maxLy) maxLy = y
      if (z > maxLz) maxLz = z
      localVertexData?.putFloat(x.toFloat())
      localVertexData?.putFloat(y.toFloat())
      localVertexData?.putFloat(z.toFloat())
      mix(round(x * 1000.0).toLong())
      mix(round(y * 1000.0).toLong())
      mix(round(z * 1000.0).toLong())
    }
    if (!familySymbol.isNullOrEmpty() && minLx.isFinite() && maxLx.isFinite()) {
      mix(round((maxLx - minLx) * 50.0).toLong())
      mix(round((maxLy - minLy) * 50.0).toLong())
      mix(round((maxLz - minLz) * 50.0).toLong())
    }
    localVertexData?.flip()
    val sourceIndices = geometry.indexData.duplicate().apply { rewind() }
    val localIndexData = if (allocateLocalBuffers) {
      ByteBuffer.allocateDirect(geometry.indexCount * Int.SIZE_BYTES)
        .order(ByteOrder.nativeOrder()).asIntBuffer()
    } else {
      null
    }
    while (sourceIndices.hasRemaining()) {
      val index = sourceIndices.get()
      localIndexData?.put(index)
      mix(index.toLong())
    }
    localIndexData?.flip()
    val localBounds = if (minLx.isFinite() && maxLx.isFinite()) {
      SceneBounds(
        min = ScenePoint(minLx, minLy, minLz),
        max = ScenePoint(maxLx, maxLy, maxLz),
      )
    } else {
      SceneBounds(
        min = ScenePoint(
          geometry.bounds.min.x - translation.x,
          geometry.bounds.min.y - translation.y,
          geometry.bounds.min.z - translation.z,
        ),
        max = ScenePoint(
          geometry.bounds.max.x - translation.x,
          geometry.bounds.max.y - translation.y,
          geometry.bounds.max.z - translation.z,
        ),
      )
    }
    val key = InstanceFaceKey(
      kind = normalizeKind(objectData.kind),
      materialVariant = faceMaterialVariant(objectData),
      colorHash = RenderSceneStyle.kindColor(normalizeKind(objectData.kind)).contentHashCode(),
      vertexCount = geometry.vertexCount,
      indexCount = geometry.indexCount,
      shapeHash = shapeHash,
      levelId = if (host.projectionMode == "topDown") objectData.levelId else null,
    )
    val localGeom = if (localVertexData != null && localIndexData != null) {
      GeometryData(
        vertexCount = geometry.vertexCount,
        indexCount = geometry.indexCount,
        vertexData = localVertexData,
        indexData = localIndexData,
        bounds = localBounds,
      )
    } else {
      geometry
    }
    return NormalizedInstanceGeometry(
      key = key,
      geometry = localGeom,
      translation = translation,
      rotationRadians = rotationRadians,
      rotationMatrix3x3 = rotMat,
    )
  }

  fun createInstanceFaceGroup(
    engine: Engine,
    scene: Scene,
    sources: List<Triple<SceneObject, GeometryData, NormalizedInstanceGeometry>>,
  ) {
    val fallback = host.material ?: return
    RenderSceneBatchBuilder.createInstanceFaceGroup(
      engine = engine,
      scene = scene,
      sources = sources,
      fallbackMaterial = fallback,
      shadowsEnabled = host.shadowsEnabled,
      instanceFaceGroups = host.instanceFaceGroups,
      resolveMaterial = { objectData, fb ->
        if (objectData.kind.equals("sectionCap", ignoreCase = true)) {
          host.materials?.sectionCapMaterial ?: fb
        } else {
          RenderSceneMaterialFactory.resolveObjectMaterial(
            materials = host.materials,
            objectData = objectData,
            displayStyle = host.displayStyle,
            viewportTheme = host.viewportTheme,
            fallback = fb,
            activeDiscipline = host.activeDiscipline,
          ).material
        }
      },
      displayBaseColor = { objectData ->
        if (objectData.kind.equals("sectionCap", ignoreCase = true) && host.sectionCutFillColor != "material") {
          host.sectionCutCapRgba()
        } else {
          RenderSceneMaterialFactory.resolveObjectMaterial(
            materials = host.materials,
            objectData = objectData,
            displayStyle = host.displayStyle,
            viewportTheme = host.viewportTheme,
            fallback = fallback,
            activeDiscipline = host.activeDiscipline,
          ).baseColor
        }
      },
      setupMaterialInstance = { instance, representative ->
        val isSectionCap = representative.kind.equals("sectionCap", ignoreCase = true)
        if (isSectionCap) {
          instance.setParameter("sectionBoxEnabled", 0.0f)
        } else {
          host.applySectionBoxState(instance)
        }
        host.applyDisplayStyle(instance)
        host.applyWallSurfaceKind(instance, representative)
        host.applyFloorSurfaceKind(instance, representative)
        if (!isSectionCap) {
          val resolved = RenderSceneMaterialFactory.resolveObjectMaterial(
            materials = host.materials,
            objectData = representative,
            displayStyle = host.displayStyle,
            viewportTheme = host.viewportTheme,
            fallback = fallback,
            activeDiscipline = host.activeDiscipline,
          )
          if (resolved.lit && instance.material.hasParameter("pbrParams")) {
            RenderSceneStyle.applyPbrParams(instance, representative)
          }
        }
      },
      faceVisible = ::faceVisible,
      wallSurfaceVariant = RenderSceneStyle::wallSurfaceVariant,
    )
  }

  fun createFaceBatches(
    engine: Engine,
    scene: Scene,
    chunks: Map<FaceBatchKey, List<Pair<SceneObject, GeometryData>>>,
  ) {
    val fallback = host.material ?: return
    RenderSceneBatchBuilder.createFaceBatches(
      engine = engine,
      scene = scene,
      chunks = chunks,
      fallbackMaterial = fallback,
      shadowsEnabled = host.shadowsEnabled,
      faceBatches = host.faceBatches,
      resolveMaterial = { objectData, fb ->
        if (objectData.kind.equals("sectionCap", ignoreCase = true)) {
          host.materials?.sectionCapMaterial ?: fb
        } else {
          RenderSceneMaterialFactory.resolveObjectMaterial(
            materials = host.materials,
            objectData = objectData,
            displayStyle = host.displayStyle,
            viewportTheme = host.viewportTheme,
            fallback = fb,
            activeDiscipline = host.activeDiscipline,
          ).material
        }
      },
      displayBaseColor = { objectData ->
        if (objectData.kind.equals("sectionCap", ignoreCase = true) && host.sectionCutFillColor != "material") {
          host.sectionCutCapRgba()
        } else {
          RenderSceneMaterialFactory.resolveObjectMaterial(
            materials = host.materials,
            objectData = objectData,
            displayStyle = host.displayStyle,
            viewportTheme = host.viewportTheme,
            fallback = fallback,
            activeDiscipline = host.activeDiscipline,
          ).baseColor
        }
      },
      setupMaterialInstance = { instance, representative ->
        val isSectionCap = representative.kind.equals("sectionCap", ignoreCase = true)
        if (isSectionCap) {
          instance.setParameter("sectionBoxEnabled", 0.0f)
        } else {
          host.applySectionBoxState(instance)
        }
        host.applyDisplayStyle(instance)
        host.applyWallSurfaceKind(instance, representative)
        host.applyFloorSurfaceKind(instance, representative)
        if (!isSectionCap) {
          val resolved = RenderSceneMaterialFactory.resolveObjectMaterial(
            materials = host.materials,
            objectData = representative,
            displayStyle = host.displayStyle,
            viewportTheme = host.viewportTheme,
            fallback = fallback,
            activeDiscipline = host.activeDiscipline,
          )
          if (resolved.lit && instance.material.hasParameter("pbrParams")) {
            RenderSceneStyle.applyPbrParams(instance, representative)
          }
        }
      },
      faceVisible = ::faceVisible,
    )
  }

  fun createEdgeBatches(
    engine: Engine,
    scene: Scene,
    chunks: Map<EdgeBatchKey, List<GeometryData>>,
  ) {
    val activeEdgeMaterial = if (host.projectionMode == "topDown") {
      host.planEdgeMaterial ?: host.edgeMaterial ?: host.material
    } else {
      host.edgeMaterial ?: host.material
    } ?: return
    RenderSceneBatchBuilder.createEdgeBatches(
      engine = engine,
      scene = scene,
      chunks = chunks,
      activeEdgeMaterial = activeEdgeMaterial,
      edgeColor = host.viewportEdgeColor(),
      edgeBatches = host.edgeBatches,
      setupMaterialInstance = { instance ->
        host.applyDisplayStyle(instance)
        host.applySectionBoxState(instance)
        host.applyEdgeParams(instance)
      },
      edgeVisible = ::edgeVisible,
    )
    val cutEdgeHalfWidth = (host.edgeLineWidth * host.sectionCutEdgeWidth).coerceIn(0.6f, 4.5f)
    for (batch in host.edgeBatches) {
      if (batch.key.kind == "sectioncutedge") {
        batch.materialInstance.setParameter("sectionBoxEnabled", 0.0f)
        if (batch.materialInstance.material.hasParameter("edgeParams")) {
          batch.materialInstance.setParameter("edgeParams", cutEdgeHalfWidth, 0.0f, 0.0f, 0.0f)
        }
        val matCat = batch.key.materialCategory
        if (matCat.startsWith("underlay:", ignoreCase = true)) {
          batch.materialInstance.setParameter("baseColor", Colors.RgbaType.LINEAR, 0.42f, 0.48f, 0.56f, 0.72f)
        } else {
          batch.materialInstance.setParameter("baseColor", Colors.RgbaType.LINEAR, 0.015f, 0.018f, 0.024f, 1.0f)
        }
      } else if (host.projectionMode == "topDown") {
        val matCat = batch.key.materialCategory
        if (matCat.startsWith("detail:#", ignoreCase = true)) {
          val rgba = RenderSceneStyle.parseHexRgba(matCat)
          if (rgba != null) {
            batch.materialInstance.setParameter("baseColor", Colors.RgbaType.LINEAR, rgba[0], rgba[1], rgba[2], 1.0f)
          }
        } else if (matCat.startsWith("underlay:", ignoreCase = true)) {
          batch.materialInstance.setParameter("baseColor", Colors.RgbaType.LINEAR, 0.65f, 0.70f, 0.76f, 0.45f)
        }
      }
    }
  }

  fun createGroundReceiver(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) {
    destroyGroundReceiver(engine, scene)
    host.groundReceiver = null
  }

  fun createGridBatch(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) {
    destroyGridBatch(engine, scene)
    host.gridBatch = RenderSceneEnvironmentBatches.createGridBatch(
      engine = engine,
      scene = scene,
      sceneState = sceneState,
      gridMaterial = host.gridMaterial,
      hasNativeBimCache = host.nativeBimCache != null,
      projectionMode = host.projectionMode,
      displayStyle = host.displayStyle,
      applySectionBoxState = host::applySectionBoxState,
      applyDisplayStyle = host::applyDisplayStyle,
      viewportGridColor = host::viewportGridColor,
    )
  }

  fun destroyGridBatch(engine: Engine?, scene: Scene?) {
    RenderSceneEnvironmentBatches.destroyGridBatch(host.gridBatch, engine, scene)
    host.gridBatch = null
  }

  fun createStaticShadowBatch(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) {
    destroyStaticShadowBatch(engine, scene)
    host.staticShadowBatch = RenderSceneEnvironmentBatches.createStaticShadowBatch(
      engine = engine,
      scene = scene,
      sceneState = sceneState,
      shadowMaterial = host.shadowMaterial,
      staticShadowVisible = staticShadowVisible(),
      applySectionBoxState = host::applySectionBoxState,
    )
  }

  fun createRenderable(
    engine: Engine,
    sharedMaterial: Material,
    objectData: SceneObject,
    geometry: GeometryData,
  ): FilamentRenderableEntry? {
    val isGlass = objectData.materialCategory.contains("glass", ignoreCase = true) ||
      (normalizeKind(objectData.kind) == "wall" && RenderSceneStyle.wallSurfaceVariant(objectData) == "glass")
    val baseColor = host.displayBaseColor(objectData)
    return RenderSceneBatchBuilder.createRenderable(
      engine = engine,
      sharedMaterial = sharedMaterial,
      objectData = objectData,
      geometry = geometry,
      shadowsEnabled = host.shadowsEnabled,
      isGlass = isGlass,
      baseColor = baseColor,
      setupMaterialInstance = { instance ->
        host.applySectionBoxState(instance)
        host.applyDisplayStyle(instance)
        host.applyWallSurfaceKind(instance, objectData)
        host.applyFloorSurfaceKind(instance, objectData)
        if (!isGlass) RenderSceneStyle.applyPbrParams(instance, objectData)
      },
    )
  }

  fun createNativeBimCacheChunk(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    index: Int,
  ): Boolean {
    val sceneState = host.currentScene ?: return false
    val chunk = cache.chunks.getOrNull(index) ?: return false
    val representative = RenderSceneStreamingMath.nativeCacheRepresentative(chunk, sceneState.objects)
      ?: RenderSceneStreamingMath.buildFallbackRepresentative(chunk, index)
    val resolved = RenderSceneMaterialFactory.resolveObjectMaterial(
      materials = host.materials,
      objectData = representative,
      displayStyle = host.displayStyle,
      viewportTheme = host.viewportTheme,
      fallback = fallbackMaterial,
      kindOverride = chunk.kind,
      materialCategoryOverride = chunk.materialCategory,
      activeDiscipline = host.activeDiscipline,
    )
    val transformedBounds = host.transformBounds(chunk.sourceBounds)
    var chunkCapResult: RenderSceneGeometryUtils.SectionCutCapResult? = null
    val entry = RenderSceneBatchBuilder.createNativeBimCacheChunk(
      engine = engine,
      scene = scene,
      chunk = chunk,
      index = index,
      representative = representative,
      displayStyle = host.displayStyle,
      shadowsEnabled = host.shadowsEnabled,
      visible = host.nativeCacheChunkVisible(chunk),
      sharedMaterial = resolved.material,
      baseColor = resolved.baseColor,
      isGlass = resolved.isGlass,
      isShadowCaster = RenderSceneLightingMath.isShadowCasterKind(chunk.kind),
      isShadowReceiver = RenderSceneLightingMath.isShadowReceiverKind(chunk.kind),
      transformedBounds = transformedBounds,
      overrideIndices = cache.filteredIndicesForChunk(index),
      clipPlanes = host.clipPlanes,
      onSectionCap = { cap -> chunkCapResult = cap },
      setupMaterialInstance = { instance ->
        RenderSceneMaterialFactory.applyParameters(
          instance = instance,
          resolved = resolved,
          displayStyle = host.displayStyle,
          applySectionBoxState = host::applySectionBoxState,
        )
      },
    )
    chunkCapResult?.let { cap ->
      cap.capGeometry?.let { capGeo ->
        val capObj = representative.copy(elementId = null, kind = "sectionCap")
        val capKey = FaceBatchKey(
          kind = "sectioncap",
          materialVariant = if (host.sectionCutFillColor == "material") {
            faceMaterialVariant(representative)
          } else {
            "poche:${host.sectionCutFillColor}"
          },
          levelId = null,
          tileX = 0,
          tileZ = 0,
        )
        createFaceBatches(engine, scene, mapOf(capKey to listOf(capObj to capGeo)))
      }
      cap.cutEdgeGeometry?.let { cutEdgeGeo ->
        val cutEdgeKey = EdgeBatchKey(
          kind = "sectioncutedge",
          levelId = null,
          tileX = 0,
          tileZ = 0,
          curvedWall = false,
        )
        createEdgeBatches(engine, scene, mapOf(cutEdgeKey to listOf(cutEdgeGeo)))
      }
    }
    if (entry == null) return false
    host.faceBatches.add(entry)
    return true
  }

  fun createMergedNativeBimCacheChunks(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    chunkIndices: List<Int>,
  ): Int {
    val sceneState = host.currentScene ?: return 0
    if (chunkIndices.isEmpty()) return 0

    data class MergeGroupKey(
      val kind: String,
      val materialCategory: String,
      val levelId: Long,
      val kindMask: Long,
      val material: Material,
      val colorKey: Int,
      val isGlass: Boolean,
      val isShadowCaster: Boolean,
      val isShadowReceiver: Boolean,
    )

    data class MergeGroupData(
      val representative: SceneObject,
      val resolved: ResolvedObjectMaterial,
      val visible: Boolean,
      val items: MutableList<Triple<Int, NativeBimCacheChunk, java.nio.IntBuffer?>> = mutableListOf(),
    )

    val groups = linkedMapOf<MergeGroupKey, MergeGroupData>()
    var uploadedChunks = 0

    for (index in chunkIndices) {
      val chunk = cache.chunks.getOrNull(index) ?: continue
      val representative = RenderSceneStreamingMath.nativeCacheRepresentative(chunk, sceneState.objects)
        ?: RenderSceneStreamingMath.buildFallbackRepresentative(chunk, index)
      val resolved = RenderSceneMaterialFactory.resolveObjectMaterial(
        materials = host.materials,
        objectData = representative,
        displayStyle = host.displayStyle,
        viewportTheme = host.viewportTheme,
        fallback = fallbackMaterial,
        kindOverride = chunk.kind,
        materialCategoryOverride = chunk.materialCategory,
        activeDiscipline = host.activeDiscipline,
      )
      val color = resolved.baseColor
      val colorKey =
        ((color.getOrElse(0) { 1f } * 255f).toInt() and 0xFF) shl 24 or
          (((color.getOrElse(1) { 1f } * 255f).toInt() and 0xFF) shl 16) or
          (((color.getOrElse(2) { 1f } * 255f).toInt() and 0xFF) shl 8) or
          ((color.getOrElse(3) { 1f } * 255f).toInt() and 0xFF)
      val isCaster = RenderSceneLightingMath.isShadowCasterKind(chunk.kind)
      val isReceiver = RenderSceneLightingMath.isShadowReceiverKind(chunk.kind)
      val groupKey = MergeGroupKey(
        kind = normalizeKind(chunk.kind),
        materialCategory = chunk.materialCategory,
        levelId = chunk.levelId,
        kindMask = chunk.kindMask,
        material = resolved.material,
        colorKey = colorKey,
        isGlass = resolved.isGlass,
        isShadowCaster = isCaster,
        isShadowReceiver = isReceiver,
      )
      val group = groups.getOrPut(groupKey) {
        MergeGroupData(
          representative = representative,
          resolved = resolved,
          visible = host.nativeCacheChunkVisible(chunk),
        )
      }
      group.items.add(Triple(index, chunk, cache.filteredIndicesForChunk(index)))
      uploadedChunks += 1
    }

    for ((key, group) in groups) {
      val entries = RenderSceneBatchBuilder.createMergedNativeBimCacheBatch(
        engine = engine,
        scene = scene,
        chunkItems = group.items,
        representative = group.representative,
        shadowsEnabled = host.shadowsEnabled,
        visible = group.visible,
        sharedMaterial = group.resolved.material,
        baseColor = group.resolved.baseColor,
        isGlass = group.resolved.isGlass,
        isShadowCaster = key.isShadowCaster,
        isShadowReceiver = key.isShadowReceiver,
        transformedBoundsOf = { chunk -> host.transformBounds(chunk.sourceBounds) },
        setupMaterialInstance = { instance ->
          RenderSceneMaterialFactory.applyParameters(
            instance = instance,
            resolved = group.resolved,
            displayStyle = host.displayStyle,
            applySectionBoxState = host::applySectionBoxState,
          )
        },
      )
      host.faceBatches.addAll(entries)
    }

    return uploadedChunks
  }

  fun syncVisibility() {
    val scene = host.scene ?: return
    val is2dPlan = host.projectionMode == "topDown"
    for (entry in host.renderables.values) {
      val visible = !is2dPlan && faceVisible(entry.objectData)
      if (visible && !entry.attached) {
        scene.addEntity(entry.entity)
        entry.attached = true
      } else if (!visible && entry.attached) {
        scene.removeEntity(entry.entity)
        entry.attached = false
      }
    }
    val hideHeavyDetails = false
    for (batch in host.faceBatches) {
      val visible = !is2dPlan && (batch.nativeKindMask?.let { mask ->
        host.nativeCacheBatchVisible(mask, batch.key.levelId) &&
          openingVisibleInPlan(batch.key.kind) &&
          !(hideHeavyDetails && isDetailBatch(batch.key.kind, batch.key.materialVariant)) &&
          isWithinDetailLod(batch.bounds, batch.key.kind, batch.key.materialVariant, isEdge = false)
      }
        ?: (faceVisible(batch.representative) &&
          isWithinDetailLod(batch.bounds, batch.key.kind, batch.key.materialVariant, isEdge = false)))
      if (visible && !batch.attached) {
        scene.addEntity(batch.entity)
        batch.attached = true
      } else if (!visible && batch.attached) {
        scene.removeEntity(batch.entity)
        batch.attached = false
      }
    }
    for (group in host.instanceFaceGroups) {
      val visible = !is2dPlan && faceVisible(group.representative)
      if (visible && !group.attached) {
        for (entity in group.entities) scene.addEntity(entity)
        group.attached = true
      } else if (!visible && group.attached) {
        for (entity in group.entities) scene.removeEntity(entity)
        group.attached = false
      }
    }
    for (batch in host.edgeBatches) {
      val visible = !is2dPlan && edgeVisible(batch.key) &&
        isWithinDetailLod(batch.bounds, batch.key.kind, "", isEdge = true)
      if (visible && !batch.attached) {
        scene.addEntity(batch.entity)
        batch.attached = true
      } else if (!visible && batch.attached) {
        scene.removeEntity(batch.entity)
        batch.attached = false
      }
    }
    host.gridBatch?.let { batch ->
      val visible = !is2dPlan && host.projectionMode == "isometric" && host.displayStyle != "solid"
      if (visible && !batch.attached) {
        scene.addEntity(batch.entity)
        batch.attached = true
      } else if (!visible && batch.attached) {
        scene.removeEntity(batch.entity)
        batch.attached = false
      }
    }
    host.staticShadowBatch?.let { batch ->
      val visible = !is2dPlan && staticShadowVisible()
      if (visible && !batch.attached) {
        scene.addEntity(batch.entity)
        batch.attached = true
      } else if (!visible && batch.attached) {
        scene.removeEntity(batch.entity)
        batch.attached = false
      }
    }
    host.groundReceiver?.let { receiver ->
      val visible = !is2dPlan && host.realShadowVisible(host.projectionMode)
      if (visible && !receiver.attached) {
        scene.addEntity(receiver.entity)
        receiver.attached = true
      } else if (!visible && receiver.attached) {
        scene.removeEntity(receiver.entity)
        receiver.attached = false
      }
    }
    host.requestRender()
  }

  fun refreshSelectionTintState() {
    for (entry in host.renderables.values) {
      val selected = entry.objectData.elementId != null && host.selectedElementIds.contains(entry.objectData.elementId)
      val active = entry.objectData.elementId != null && entry.objectData.elementId == host.selectedElementId
      val highlighted = entry.objectData.elementId != null && entry.objectData.elementId == host.highlightedElementId
      val solidColor = host.displayBaseColor(entry.objectData)
      val customColor = RenderSceneStyle.parseHexRgba(entry.objectData.metadata["material_color"])
      val color = when {
        active -> customColor ?: floatArrayOf(0.08f, 0.28f, 0.82f, 1f)
        selected -> customColor ?: floatArrayOf(0.18f, 0.45f, 0.95f, 1f)
        highlighted -> floatArrayOf(0.92f, 0.34f, 0.16f, 1f)
        else -> solidColor
      }
      host.applyDisplayStyle(entry.materialInstance)
      entry.materialInstance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        color[0],
        color[1],
        color[2],
        color[3],
      )
    }
    host.requestRender()
  }

  fun refreshTintState() {
    refreshSelectionTintState()
    val fallback = host.material
    for (entry in host.renderables.values) {
      val color = if (fallback != null) {
        RenderSceneMaterialFactory.resolveObjectMaterial(
          materials = host.materials,
          objectData = entry.objectData,
          displayStyle = host.displayStyle,
          viewportTheme = host.viewportTheme,
          fallback = fallback,
          baseColorOverride = entry.baseColor,
          activeDiscipline = host.activeDiscipline,
        ).baseColor
      } else {
        host.displayBaseColor(entry.objectData)
      }
      host.applyDisplayStyle(entry.materialInstance)
      entry.materialInstance.setParameter(
        "baseColor", Colors.RgbaType.LINEAR,
        color[0], color[1], color[2], color[3],
      )
    }
    for (group in host.instanceFaceGroups) {
      val color = if (fallback != null) {
        RenderSceneMaterialFactory.resolveObjectMaterial(
          materials = host.materials,
          objectData = group.representative,
          displayStyle = host.displayStyle,
          viewportTheme = host.viewportTheme,
          fallback = fallback,
          baseColorOverride = group.baseColor,
          activeDiscipline = host.activeDiscipline,
        ).baseColor
      } else {
        host.displayBaseColor(group.representative)
      }
      host.applyDisplayStyle(group.materialInstance)
      group.materialInstance.setParameter(
        "baseColor", Colors.RgbaType.LINEAR,
        color[0], color[1], color[2], color[3],
      )
    }
    for (batch in host.faceBatches) {
      if (batch.key.kind == "sectioncap") {
        batch.materialInstance.setParameter("sectionBoxEnabled", 0.0f)
        if (host.sectionCutFillColor != "material") {
          val rgba = host.sectionCutCapRgba()
          batch.materialInstance.setParameter(
            "baseColor", Colors.RgbaType.LINEAR,
            rgba[0], rgba[1], rgba[2], rgba[3],
          )
        }
        continue
      }
      val color = if (fallback != null) {
        RenderSceneMaterialFactory.resolveObjectMaterial(
          materials = host.materials,
          objectData = batch.representative,
          displayStyle = host.displayStyle,
          viewportTheme = host.viewportTheme,
          fallback = fallback,
          kindOverride = batch.key.kind,
          materialCategoryOverride = batch.key.materialVariant,
          activeDiscipline = host.activeDiscipline,
        ).baseColor
      } else {
        host.displayBaseColor(batch.representative)
      }
      host.applyDisplayStyle(batch.materialInstance)
      batch.materialInstance.setParameter(
        "baseColor", Colors.RgbaType.LINEAR,
        color[0], color[1], color[2], color[3],
      )
    }
    for (batch in host.edgeBatches) {
      if (batch.key.kind == "sectioncutedge") {
        batch.materialInstance.setParameter("sectionBoxEnabled", 0.0f)
        if (batch.materialInstance.material.hasParameter("edgeParams")) {
          val cutHalfWidth = (host.edgeLineWidth * host.sectionCutEdgeWidth).coerceIn(0.6f, 4.5f)
          batch.materialInstance.setParameter("edgeParams", cutHalfWidth, 0.0f, 0.0f, 0.0f)
        }
        batch.materialInstance.setParameter(
          "baseColor",
          Colors.RgbaType.LINEAR,
          0.015f, 0.018f, 0.024f, 1.0f,
        )
        continue
      }
      host.applyDisplayStyle(batch.materialInstance)
      host.applyEdgeParams(batch.materialInstance)
      val edgeColor = host.viewportEdgeColor()
      batch.materialInstance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        edgeColor[0], edgeColor[1], edgeColor[2], edgeColor[3],
      )
    }
    host.gridBatch?.materialInstance?.let { instance ->
      val gridColor = host.viewportGridColor()
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        gridColor[0], gridColor[1], gridColor[2], gridColor[3],
      )
    }
    host.groundReceiver?.materialInstance?.let { instance ->
      val groundColor = host.viewportGroundColor()
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        groundColor[0], groundColor[1], groundColor[2], groundColor[3],
      )
    }
    host.requestRender()
  }

  fun destroyRenderables() {
    val engine = host.engine ?: run {
      host.renderables.clear()
      host.faceBatches.clear()
      host.instanceFaceGroups.clear()
      host.edgeBatches.clear()
      host.gridBatch = null
      host.attachedEntities.clear()
      return
    }
    val scene = host.scene
    destroyFaceBatches(engine, scene)
    destroyInstanceFaceGroups(engine, scene)
    destroyEdgeBatches(engine, scene)
    destroyGridBatch(engine, scene)
    destroyGroundReceiver(engine, scene)
    destroyStaticShadowBatch(engine, scene)
    for (entry in host.renderables.values) {
      if (entry.attached) {
        scene?.removeEntity(entry.entity)
      }
      engine.destroyEntity(entry.entity)
      engine.destroyMaterialInstance(entry.materialInstance)
      engine.destroyVertexBuffer(entry.vertexBuffer)
      engine.destroyIndexBuffer(entry.indexBuffer)
      EntityManager.get().destroy(entry.entity)
    }
    host.renderables.clear()
    host.attachedEntities.clear()
  }

  fun destroyRenderable(elementId: Long) {
    val entry = host.renderables.remove(elementId) ?: return
    val engine = host.engine ?: return
    if (entry.attached) host.scene?.removeEntity(entry.entity)
    engine.destroyEntity(entry.entity)
    engine.destroyMaterialInstance(entry.materialInstance)
    engine.destroyVertexBuffer(entry.vertexBuffer)
    engine.destroyIndexBuffer(entry.indexBuffer)
    EntityManager.get().destroy(entry.entity)
    host.attachedEntities.remove(entry.entity)
  }

  fun destroyFaceBatchEntry(engine: Engine, scene: Scene?, batch: FaceBatchEntry) {
    if (batch.attached) scene?.removeEntity(batch.entity)
    engine.destroyEntity(batch.entity)
    engine.destroyMaterialInstance(batch.materialInstance)
    engine.destroyVertexBuffer(batch.vertexBuffer)
    engine.destroyIndexBuffer(batch.indexBuffer)
    EntityManager.get().destroy(batch.entity)
  }

  fun destroyFaceBatches(engine: Engine, scene: Scene?) {
    for (batch in host.faceBatches) {
      destroyFaceBatchEntry(engine, scene, batch)
    }
    host.faceBatches.clear()
  }

  fun destroyInstanceFaceGroupEntry(engine: Engine, scene: Scene?, group: InstanceFaceGroupEntry) {
    for (entity in group.entities) {
      if (group.attached) scene?.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    engine.destroyMaterialInstance(group.materialInstance)
    engine.destroyVertexBuffer(group.vertexBuffer)
    engine.destroyIndexBuffer(group.indexBuffer)
  }

  fun destroyInstanceFaceGroups(engine: Engine, scene: Scene?) {
    for (group in host.instanceFaceGroups) {
      destroyInstanceFaceGroupEntry(engine, scene, group)
    }
    host.instanceFaceGroups.clear()
  }

  fun destroyEdgeBatchEntry(engine: Engine, scene: Scene?, batch: EdgeBatchEntry) {
    if (batch.attached) scene?.removeEntity(batch.entity)
    engine.destroyEntity(batch.entity)
    engine.destroyMaterialInstance(batch.materialInstance)
    engine.destroyVertexBuffer(batch.vertexBuffer)
    engine.destroyIndexBuffer(batch.indexBuffer)
    EntityManager.get().destroy(batch.entity)
  }

  fun destroyEdgeBatches(engine: Engine, scene: Scene?) {
    for (batch in host.edgeBatches) {
      destroyEdgeBatchEntry(engine, scene, batch)
    }
    host.edgeBatches.clear()
  }

  fun destroyStaticShadowBatch(engine: Engine, scene: Scene?) {
    RenderSceneEnvironmentBatches.destroyStaticShadowBatch(host.staticShadowBatch, engine, scene)
    host.staticShadowBatch = null
  }

  fun destroyGroundReceiver(engine: Engine, scene: Scene?) {
    val receiver = host.groundReceiver ?: return
    Log.i(TAG, "Destroying real shadow receiver entity=${receiver.entity}")
    RenderSceneEnvironmentBatches.destroyGroundReceiver(receiver, engine, scene)
    host.groundReceiver = null
  }

  fun rebuildScene() {
    destroyRenderables()
    val scene = host.scene ?: return
    val sceneState = host.currentScene ?: return
    if (host.materials == null && host.materialBuilderReady) {
      host.buildRuntimeMaterial()
    }
    val engine = host.engine ?: return
    val material = host.material ?: run {
      host.statusMessage = "Filament material unavailable."
      Log.w(TAG, host.statusMessage)
      host.updateStatus()
      return
    }
    host.edgeGeometryPixelsPerMeter = host.currentIsometricPixelsPerMeter() ?: 0.0
    host.nativeBimCache?.let { cache ->
      host.rebuildNativeBimCacheScene(engine, scene, cache, material)
      return
    }
    val objects = sceneState.objects
    val wallJunctionElevations = if (host.projectionMode == "topDown" || host.projectionMode == "isometric") {
      emptyList()
    } else {
      objects
        .filter { normalizeKind(it.kind) == "ceiling" || normalizeKind(it.kind) == "floor" }
        .flatMap { system ->
          system.mesh.positions.map { it.z } + listOf(system.bounds.min.z, system.bounds.max.z)
        }
        .distinct()
    }

    var failedObjects = 0
    val batchFaces = objects.size >= 64
    host.instanceGroupingEnabled = true
    val faceChunks = linkedMapOf<FaceBatchKey, MutableList<Pair<SceneObject, GeometryData>>>()
    val instanceChunks = linkedMapOf<InstanceFaceKey, MutableList<Triple<SceneObject, GeometryData, NormalizedInstanceGeometry>>>()
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    resetImportedMeshEdgeBudget()
    for (objectData in objects) {
      if (isDemolished(objectData)) continue
      if (isFamilyPlanObject(objectData)) continue
      try {
        val geometry = host.objectGeometry(objectData) ?: continue
        val isPrebaked = isWorldPrebakedGeometry(objectData) && !hasAutoFamilyInstancingKey(objectData)
        val normalizedInstance = if (!isPrebaked && isInstanceCandidate(objectData)) {
          normalizedInstanceGeometry(objectData, geometry, allocateLocalBuffers = false)
        } else {
          null
        }
        if (normalizedInstance != null) {
          instanceChunks.getOrPut(normalizedInstance.key) { mutableListOf() }
            .add(Triple(objectData, geometry, normalizedInstance))
        } else if (batchFaces) {
          faceChunks.getOrPut(faceBatchKey(objectData, geometry.bounds)) { mutableListOf() }
            .add(objectData to geometry)
        } else {
          val objectMaterial = RenderSceneMaterialFactory.materialForObject(host.materials, objectData, host.displayStyle, material)
          val entry = createRenderable(
            engine,
            objectMaterial,
            objectData,
            geometry,
          ) ?: continue
          host.renderables[objectData.elementId ?: host.renderables.size.toLong() + 1L] = entry
          scene.addEntity(entry.entity)
          entry.attached = true
          host.attachedEntities.add(entry.entity)
        }
        if (shouldBuildEdgeForLargeScene(objectData, objects.size)) {
          host.edgeGeometryFor(objectData, geometry, wallJunctionElevations)?.let { edge ->
            edgeChunks.getOrPut(edgeBatchKey(objectData, geometry.bounds)) { mutableListOf() }.add(edge)
          }
        }
        if (host.clipPlanes.isNotEmpty()) {
          val capNormKind = normalizeKind(objectData.kind)
          val supportsCap = capNormKind == "wall" || capNormKind == "floor" || capNormKind == "slab" ||
            capNormKind == "roof" || capNormKind == "column" || capNormKind == "beam" ||
            capNormKind == "stair" || capNormKind == "ceiling"
          if (supportsCap) {
            val visual = host.toVisualObject(objectData)
            val capResult = RenderSceneGeometryUtils.extractSectionCutCapGeometry(
              visual.points,
              visual.triangles,
              host.clipPlanes,
            )
            capResult.capGeometry?.let { capGeo ->
              val capObj = objectData.copy(
                elementId = null,
                kind = "sectionCap",
              )
              val capKey = FaceBatchKey(
                kind = "sectioncap",
                materialVariant = if (host.sectionCutFillColor == "material") {
                  faceMaterialVariant(objectData)
                } else {
                  "poche:${host.sectionCutFillColor}"
                },
                levelId = null,
                tileX = 0,
                tileZ = 0,
              )
              faceChunks.getOrPut(capKey) { mutableListOf() }.add(capObj to capGeo)
            }
            capResult.cutEdgeGeometry?.let { cutEdgeGeo ->
              val cutEdgeKey = EdgeBatchKey(
                kind = "sectioncutedge",
                levelId = null,
                tileX = 0,
                tileZ = 0,
                curvedWall = false,
              )
              edgeChunks.getOrPut(cutEdgeKey) { mutableListOf() }.add(cutEdgeGeo)
            }
          }
        }
      } catch (error: Throwable) {
        failedObjects += 1
        Log.e(TAG, "Failed to create Filament renderable for ${objectData.kind}", error)
      }
    }
    var activeInstanceEntities = 0
    val maxInstanceEntities = when {
      objects.size >= 3000 -> 64
      objects.size >= 1000 -> 128
      else -> 256
    }

    for ((_, sources) in instanceChunks) {
      val firstVertCount = sources.first().second.vertexCount
      // Universal Instancing vs Spatial Batching Policy:
      // Mobile GPUs choke when draw calls exceed ~200-300.
      // - Low-poly repetitive objects (< 200 verts, like mullions, panels, balusters, sweeps, simple fixtures)
      //   MUST be folded into faceChunks (spatial combineGeometry) -> 1 draw call per tile, 60 FPS!
      // - High-poly meshes (>= 200 verts) with >= 2 instances qualify for entity instancing,
      //   as long as the global instance entity budget (maxInstanceEntities) is not exceeded.
      // - Everything else folds into faceChunks for massive draw-call reduction.
      val hasWorldMesh = sources.any { (obj, _) ->
        isWorldPrebakedGeometry(obj) && !hasAutoFamilyInstancingKey(obj)
      }
      val isExplicitSymbol = sources.first().first.metadata.containsKey("family_symbol_mesh_id")
      val isHighPoly = firstVertCount >= 200 ||
        (sources.size * firstVertCount >= 50_000) ||
        (isExplicitSymbol && firstVertCount >= 24)
      val withinEntityBudget = (activeInstanceEntities + sources.size) <= maxInstanceEntities
      val useInstancing = sources.size >= 2 && isHighPoly && withinEntityBudget && !hasWorldMesh

      if (useInstancing) {
        val repNormalized = normalizedInstanceGeometry(
          sources.first().first,
          sources.first().second,
          allocateLocalBuffers = true,
        )
        if (repNormalized != null) {
          sources[0] = Triple(sources[0].first, sources[0].second, repNormalized)
          createInstanceFaceGroup(engine, scene, sources)
          activeInstanceEntities += sources.size
          continue
        }
      }
      for ((objectData, geometry, _) in sources) {
        if (batchFaces) {
          faceChunks.getOrPut(faceBatchKey(objectData, geometry.bounds)) { mutableListOf() }
            .add(objectData to geometry)
        } else {
          val objectMaterial = RenderSceneMaterialFactory.materialForObject(host.materials, objectData, host.displayStyle, material)
          val entry = createRenderable(engine, objectMaterial, objectData, geometry) ?: continue
          host.renderables[objectData.elementId ?: host.renderables.size.toLong() + 1L] = entry
          scene.addEntity(entry.entity)
          entry.attached = true
          host.attachedEntities.add(entry.entity)
        }
      }
    }
    if (batchFaces || faceChunks.isNotEmpty()) createFaceBatches(engine, scene, faceChunks)
    createEdgeBatches(engine, scene, edgeChunks)
    if (host.projectionMode == "isometric") {
      createGridBatch(engine, scene, sceneState)
    }
    if (host.supportsFilamentShadows(host.projectionMode) && host.shadowsEnabled) {
      createGroundReceiver(engine, scene, sceneState)
    }
    host.updateMetrics()
    host.renderDirty = true
    Log.i(
      TAG,
      "GPU layout: objects=${host.sceneMetrics.objectCount}, faceDraws=${host.renderables.size + host.faceBatches.size + host.instanceFaceGroups.size}, " +
        "instanceGroups=${host.instanceFaceGroups.size}, instancedObjects=${host.sceneMetrics.instancedObjectCount}, " +
        "edgeBatches=${host.edgeBatches.size}, draws=${host.renderables.size + host.faceBatches.size + host.instanceFaceGroups.size + host.edgeBatches.size}, " +
        "edgeTriangles=${host.sceneMetrics.edgeIndexCount / 3}, cache=${host.edgeGeometryCache.size}",
    )
    if (failedObjects > 0) {
      host.statusMessage = "Filament skipped $failedObjects invalid renderables; loaded ${host.renderables.size}."
      Log.w(TAG, host.statusMessage)
    }
  }

  fun removeSceneElements(elementIds: Set<Long>): Boolean {
    if (elementIds.isEmpty()) return true
    val engine = host.engine ?: return false
    val filamentScene = host.scene ?: return false
    val cache = host.nativeBimCache
    if (cache != null) {
      val removedIds = LinkedHashSet<Long>(elementIds.size * 2)
      removedIds.addAll(elementIds)
      for (prim in cache.semanticPrimitives()) {
        val hostWallId = (prim.metadata["host_wall_id"] ?: prim.metadata["hostWallId"])?.toLongOrNull()
        if (hostWallId != null && hostWallId in elementIds) {
          removedIds.add(prim.elementId)
        }
      }
      cache.hiddenElementIds.addAll(removedIds)
      val affectedChunks = cache.chunkIndicesForElements(removedIds)
      val fallbackMaterial = host.material
      if (affectedChunks.isNotEmpty() && fallbackMaterial != null) {
        val faceIter = host.faceBatches.iterator()
        while (faceIter.hasNext()) {
          val batch = faceIter.next()
          if (batch.nativeChunkIndex != null && batch.nativeChunkIndex in affectedChunks) {
            destroyFaceBatchEntry(engine, filamentScene, batch)
            faceIter.remove()
          }
        }
        val edgeIter = host.edgeBatches.iterator()
        while (edgeIter.hasNext()) {
          val batch = edgeIter.next()
          if (batch.key.nativeChunkIndex != null && batch.key.nativeChunkIndex in affectedChunks) {
            destroyEdgeBatchEntry(engine, filamentScene, batch)
            edgeIter.remove()
          }
        }
        for (chunkIdx in affectedChunks) {
          createNativeBimCacheChunk(engine, filamentScene, cache, fallbackMaterial, chunkIdx)
        }
      }
      host.currentScene?.let { cur ->
        if (cur.objects.isNotEmpty()) {
          val rem = cur.objects.filterNot { it.elementId != null && it.elementId in removedIds }
          if (rem.size != cur.objects.size) {
            host.currentScene = cur.copy(objects = rem, objectCount = rem.size)
          }
        }
      }
      host.compatibilityScene?.let { cur ->
        if (cur.objects.isNotEmpty()) {
          val rem = cur.objects.filterNot { it.elementId != null && it.elementId in removedIds }
          if (rem.size != cur.objects.size) {
            host.compatibilityScene = cur.copy(objects = rem, objectCount = rem.size)
          }
        }
      }
      host.visualObjectCache.keys.removeAll(removedIds)
      host.edgeGeometryCache.keys.removeAll(removedIds)
      host.selectionOverlay.removeElements(removedIds)
      host.updateMetrics()
      syncVisibility()
      host.renderDirty = true
      host.requestRender()
      host.invalidate()
      Log.i(TAG, "GPU native cache incremental remove: removed=${removedIds.size}, rebuiltChunks=${affectedChunks.size}/${cache.chunks.size}")
      return true
    }
    val current = host.currentScene ?: return false

    val removedIds = LinkedHashSet<Long>(elementIds.size * 2)
    removedIds.addAll(elementIds)
    for (obj in current.objects) {
      val hostWallId = (obj.metadata["host_wall_id"] ?: obj.metadata["hostWallId"])?.toLongOrNull()
      if (hostWallId != null && hostWallId in elementIds && obj.elementId != null) {
        removedIds.add(obj.elementId)
      }
    }

    val remainingObjects = current.objects.filterNot { it.elementId != null && it.elementId in removedIds }
    if (remainingObjects.size == current.objects.size) return true

    val updatedScene = current.copy(
      objects = remainingObjects,
      objectCount = remainingObjects.size,
      vertexCount = remainingObjects.sumOf { it.mesh.vertexCount },
      indexCount = remainingObjects.sumOf { it.mesh.indexCount },
    )
    host.currentScene = updatedScene
    host.compatibilityScene = updatedScene
    host.currentSceneFingerprint = null

    for (id in removedIds) {
      if (host.renderables.containsKey(id)) {
        destroyRenderable(id)
      }
    }

    val remainingById = remainingObjects.mapNotNull { o -> o.elementId?.let { it to o } }.toMap()
    val rebuiltChunks = linkedMapOf<FaceBatchKey, MutableList<Pair<SceneObject, GeometryData>>>()

    val affectedFaceBatches = host.faceBatches.filter { batch ->
      batch.elementIds.any { it in removedIds }
    }
    if (affectedFaceBatches.isNotEmpty()) {
      host.faceBatches.removeAll(affectedFaceBatches)
      for (batch in affectedFaceBatches) {
        destroyFaceBatchEntry(engine, filamentScene, batch)
        for (id in batch.elementIds) {
          if (id in removedIds) continue
          val obj = remainingById[id] ?: continue
          if (isDemolished(obj) || isFamilyPlanObject(obj)) continue
          val geom = host.objectGeometry(obj) ?: continue
          rebuiltChunks.getOrPut(batch.key) { mutableListOf() }.add(obj to geom)
        }
      }
    }

    val affectedGroups = host.instanceFaceGroups.filter { group ->
      group.elementIds.any { it in removedIds }
    }
    if (affectedGroups.isNotEmpty()) {
      val fallbackMaterial = host.material
      host.instanceFaceGroups.removeAll(affectedGroups)
      for (group in affectedGroups) {
        destroyInstanceFaceGroupEntry(engine, filamentScene, group)
        for (id in group.elementIds) {
          if (id in removedIds) continue
          val obj = remainingById[id] ?: continue
          if (isDemolished(obj) || isFamilyPlanObject(obj)) continue
          val geom = host.objectGeometry(obj) ?: continue
          if (remainingObjects.size >= 64) {
            rebuiltChunks.getOrPut(faceBatchKey(obj, geom.bounds)) { mutableListOf() }.add(obj to geom)
          } else if (fallbackMaterial != null) {
            val objectMaterial = RenderSceneMaterialFactory.materialForObject(
              host.materials, obj, host.displayStyle, fallbackMaterial,
            )
            val entry = createRenderable(engine, objectMaterial, obj, geom) ?: continue
            host.renderables[id] = entry
            filamentScene.addEntity(entry.entity)
            entry.attached = true
            host.attachedEntities.add(entry.entity)
          }
        }
      }
    }

    if (rebuiltChunks.isNotEmpty()) {
      createFaceBatches(engine, filamentScene, rebuiltChunks)
    }
    if (host.edgeBatches.isNotEmpty()) {
      rebuildEdgeBatchesForProjection()
    }
    host.visualObjectCache.keys.removeAll(removedIds)
    host.edgeGeometryCache.keys.removeAll(removedIds)
    host.selectionOverlay.removeElements(removedIds)
    host.updateMetrics()
    syncVisibility()
    host.renderDirty = true
    host.requestRender()
    host.invalidate()
    Log.i(TAG, "GPU incremental remove: removed=${removedIds.size}, rebuiltTiles=${affectedFaceBatches.size}/${host.faceBatches.size}")
    return true
  }

  fun patchSceneElements(
    removedIds: Set<Long>,
    updatedObjects: List<SceneObject>,
  ): Boolean {
    if (removedIds.isEmpty() && updatedObjects.isEmpty()) return true
    val engine = host.engine ?: return false
    val filamentScene = host.scene ?: return false
    val fallbackMaterial = host.material ?: return false

    val allTouchedIds = LinkedHashSet<Long>(removedIds.size + updatedObjects.size * 2)
    allTouchedIds.addAll(removedIds)
    for (obj in updatedObjects) {
      obj.elementId?.let(allTouchedIds::add)
    }

    val cache = host.nativeBimCache
    if (cache != null) {
      if (removedIds.isNotEmpty()) {
        for (prim in cache.semanticPrimitives()) {
          val hostWallId = (prim.metadata["host_wall_id"] ?: prim.metadata["hostWallId"])?.toLongOrNull()
          if (hostWallId != null && hostWallId in removedIds) {
            allTouchedIds.add(prim.elementId)
          }
        }
      }
      cache.hiddenElementIds.addAll(allTouchedIds)
      val affectedChunks = cache.chunkIndicesForElements(allTouchedIds)
      if (affectedChunks.isNotEmpty()) {
        val faceIter = host.faceBatches.iterator()
        while (faceIter.hasNext()) {
          val batch = faceIter.next()
          if (batch.nativeChunkIndex != null && batch.nativeChunkIndex in affectedChunks) {
            destroyFaceBatchEntry(engine, filamentScene, batch)
            faceIter.remove()
          }
        }
        val edgeIter = host.edgeBatches.iterator()
        while (edgeIter.hasNext()) {
          val batch = edgeIter.next()
          if (batch.key.nativeChunkIndex != null && batch.key.nativeChunkIndex in affectedChunks) {
            destroyEdgeBatchEntry(engine, filamentScene, batch)
            edgeIter.remove()
          }
        }
        for (chunkIdx in affectedChunks) {
          createNativeBimCacheChunk(engine, filamentScene, cache, fallbackMaterial, chunkIdx)
        }
      }
      for (id in allTouchedIds) {
        if (host.renderables.containsKey(id)) {
          destroyRenderable(id)
        }
      }
      for (obj in updatedObjects) {
        val id = obj.elementId ?: continue
        if (isDemolished(obj) || isFamilyPlanObject(obj)) continue
        val geom = host.objectGeometry(obj) ?: continue
        val objectMaterial = RenderSceneMaterialFactory.materialForObject(
          host.materials,
          obj,
          host.displayStyle,
          fallbackMaterial,
        )
        val entry = createRenderable(engine, objectMaterial, obj, geom) ?: continue
        host.renderables[id] = entry
        filamentScene.addEntity(entry.entity)
        entry.attached = true
        host.attachedEntities.add(entry.entity)
      }
      host.currentScene?.let { cur ->
        val rem = cur.objects.filterNot { it.elementId != null && it.elementId in allTouchedIds } + updatedObjects
        host.currentScene = cur.copy(objects = rem, objectCount = rem.size)
      }
      host.compatibilityScene?.let { cur ->
        val rem = cur.objects.filterNot { it.elementId != null && it.elementId in allTouchedIds } + updatedObjects
        host.compatibilityScene = cur.copy(objects = rem, objectCount = rem.size)
      }
      host.visualObjectCache.keys.removeAll(allTouchedIds)
      host.edgeGeometryCache.keys.removeAll(allTouchedIds)
      host.selectionOverlay.patchElements(allTouchedIds, updatedObjects.map(host::toVisualObject))
      host.updateMetrics()
      syncVisibility()
      refreshTintState()
      host.renderDirty = true
      host.requestRender()
      host.invalidate()
      Log.i(
        TAG,
        "GPU native cache incremental patch: removed=${removedIds.size}, updated=${updatedObjects.size}, rebuiltChunks=${affectedChunks.size}/${cache.chunks.size}",
      )
      return true
    }

    if (host.clipVolume.active || host.staticShadowBatch != null || allTouchedIds.size > 64) {
      return false
    }
    if (host.instanceFaceGroups.any { group -> group.elementIds.any { it in allTouchedIds } }) {
      return false
    }
    val current = host.currentScene ?: return false
    if (removedIds.isNotEmpty()) {
      for (obj in current.objects) {
        val hostWallId = (obj.metadata["host_wall_id"] ?: obj.metadata["hostWallId"])?.toLongOrNull()
        if (hostWallId != null && hostWallId in removedIds && obj.elementId != null) {
          allTouchedIds.add(obj.elementId)
        }
      }
    }
    val nextObjects = current.objects.filterNot { it.elementId != null && it.elementId in allTouchedIds } + updatedObjects
    val updatedScene = current.copy(
      objects = nextObjects,
      objectCount = nextObjects.size,
      vertexCount = nextObjects.sumOf { it.mesh.vertexCount },
      indexCount = nextObjects.sumOf { it.mesh.indexCount },
    )
    host.currentScene = updatedScene
    host.compatibilityScene = updatedScene
    host.currentSceneFingerprint = null

    for (id in allTouchedIds) {
      if (host.renderables.containsKey(id)) {
        destroyRenderable(id)
      }
    }

    if (host.faceBatches.isNotEmpty() || nextObjects.size >= 64) {
      val nextById = nextObjects.mapNotNull { o -> o.elementId?.let { it to o } }.toMap()
      val updatedKeys = updatedObjects.mapNotNull { obj ->
        host.objectGeometry(obj)?.let { geom -> faceBatchKey(obj, geom.bounds) }
      }.toSet()
      val affectedFaceBatches = host.faceBatches.filter { batch ->
        batch.elementIds.any { it in allTouchedIds } || batch.key in updatedKeys
      }
      val rebuildIds = LinkedHashSet<Long>()
      for (obj in updatedObjects) {
        obj.elementId?.let(rebuildIds::add)
      }
      if (affectedFaceBatches.isNotEmpty()) {
        host.faceBatches.removeAll(affectedFaceBatches)
        for (batch in affectedFaceBatches) {
          rebuildIds.addAll(batch.elementIds)
          destroyFaceBatchEntry(engine, filamentScene, batch)
        }
      }
      val survivingIds = HashSet<Long>()
      for (batch in host.faceBatches) survivingIds.addAll(batch.elementIds)
      for (group in host.instanceFaceGroups) survivingIds.addAll(group.elementIds)
      val rebuiltChunks = linkedMapOf<FaceBatchKey, MutableList<Pair<SceneObject, GeometryData>>>()
      for (id in rebuildIds) {
        if (id in survivingIds) continue
        val obj = nextById[id] ?: continue
        if (isDemolished(obj) || isFamilyPlanObject(obj)) continue
        val geom = host.objectGeometry(obj) ?: continue
        rebuiltChunks.getOrPut(faceBatchKey(obj, geom.bounds)) { mutableListOf() }.add(obj to geom)
      }
      if (rebuiltChunks.isNotEmpty()) {
        createFaceBatches(engine, filamentScene, rebuiltChunks)
      }
    } else {
      for (obj in updatedObjects) {
        val id = obj.elementId ?: continue
        if (isDemolished(obj) || isFamilyPlanObject(obj)) continue
        val geom = host.objectGeometry(obj) ?: continue
        val objectMaterial = RenderSceneMaterialFactory.materialForObject(
          host.materials,
          obj,
          host.displayStyle,
          fallbackMaterial,
        )
        val entry = createRenderable(engine, objectMaterial, obj, geom) ?: continue
        host.renderables[id] = entry
        filamentScene.addEntity(entry.entity)
        entry.attached = true
        host.attachedEntities.add(entry.entity)
      }
    }

    if (host.edgeBatches.isNotEmpty()) {
      rebuildEdgeBatchesForProjection()
    }
    host.visualObjectCache.keys.removeAll(allTouchedIds)
    host.edgeGeometryCache.keys.removeAll(allTouchedIds)
    host.selectionOverlay.patchElements(allTouchedIds, updatedObjects.map(host::toVisualObject))
    host.updateMetrics()
    syncVisibility()
    refreshTintState()
    host.renderDirty = true
    host.requestRender()
    host.invalidate()
    Log.i(TAG, "GPU batched incremental patch: removed=${removedIds.size}, updated=${updatedObjects.size}")
    return true
  }

  fun applyIncrementalSceneUpdate(
    previousScene: SceneState?,
    newScene: SceneState,
  ): Int? {
    val engine = host.engine ?: return null
    val filamentScene = host.scene ?: return null
    if (previousScene == null || host.nativeBimCache != null || host.clipVolume.active) return null
    if (host.staticShadowBatch != null) return null

    val previousObjects = previousScene.objects.mapNotNull { objectData ->
      objectData.elementId?.let { it to objectData }
    }
    val nextObjects = newScene.objects.mapNotNull { objectData ->
      objectData.elementId?.let { it to objectData }
    }
    if (previousObjects.size != previousScene.objects.size ||
      nextObjects.size != newScene.objects.size
    ) return null
    val previousById = previousObjects.toMap()
    val nextById = nextObjects.toMap()
    if (previousById.size != previousObjects.size || nextById.size != nextObjects.size) return null

    val changedIds = linkedSetOf<Long>()
    changedIds.addAll(previousById.keys)
    changedIds.addAll(nextById.keys)
    changedIds.removeAll { id -> previousById[id] == nextById[id] }
    if (changedIds.isEmpty()) return 0

    if (host.faceBatches.isNotEmpty()) {
      if (changedIds.size > 64) return null
      if (host.instanceFaceGroups.any { group -> group.elementIds.any { it in changedIds } }) {
        return null
      }

      val changedKeys = changedIds.mapNotNull { id ->
        nextById[id]?.let { obj -> faceBatchKey(obj, host.transformBounds(obj.bounds)) }
      }.toSet()
      val affectedFaceBatches = host.faceBatches.filter { batch ->
        batch.elementIds.any { it in changedIds } || batch.key in changedKeys
      }

      val rebuildIds = linkedSetOf<Long>()
      rebuildIds.addAll(changedIds)
      if (affectedFaceBatches.isNotEmpty()) {
        host.faceBatches.removeAll(affectedFaceBatches)
        for (batch in affectedFaceBatches) {
          rebuildIds.addAll(batch.elementIds)
          destroyFaceBatchEntry(engine, filamentScene, batch)
        }
      }
      for (id in changedIds) {
        if (host.renderables.containsKey(id)) {
          destroyRenderable(id)
        }
      }

      val survivingBatchIds = HashSet<Long>()
      for (batch in host.faceBatches) survivingBatchIds.addAll(batch.elementIds)
      for (group in host.instanceFaceGroups) survivingBatchIds.addAll(group.elementIds)

      val rebuiltChunks = linkedMapOf<FaceBatchKey, MutableList<Pair<SceneObject, GeometryData>>>()
      for (id in rebuildIds) {
        if (id in survivingBatchIds) continue
        val obj = nextById[id] ?: continue
        if (isDemolished(obj) || isFamilyPlanObject(obj)) continue
        val geom = host.objectGeometry(obj) ?: continue
        val key = faceBatchKey(obj, geom.bounds)
        rebuiltChunks.getOrPut(key) { mutableListOf() }.add(obj to geom)
      }
      if (rebuiltChunks.isNotEmpty()) {
        createFaceBatches(engine, filamentScene, rebuiltChunks)
      }
      if (host.edgeBatches.isNotEmpty()) {
        rebuildEdgeBatchesForProjection()
      }
      host.updateMetrics()
      host.renderDirty = true
      Log.i(TAG, "GPU batched incremental update: changed=${changedIds.size}, rebuiltTiles=${affectedFaceBatches.size}/${host.faceBatches.size}")
      return changedIds.size
    }

    if (previousScene.objects.size >= 64 || newScene.objects.size >= 64) return null

    val changedInstance = changedIds.any { id ->
      (previousById[id] ?: nextById[id])?.let(::isInstanceCandidate) == true
    }
    if (host.instanceFaceGroups.isNotEmpty() && changedInstance) return null

    val nextInstanceCounts = newScene.objects
      .filter { isInstanceCandidate(it) }
      .groupingBy { normalizeKind(it.kind) }
      .eachCount()
    if (host.instanceFaceGroups.isEmpty() && nextInstanceCounts.values.any { it > 1 }) return null

    val hadGrid = host.gridBatch != null
    val hadGroundReceiver = host.groundReceiver != null
    if (hadGrid) destroyGridBatch(engine, filamentScene)
    if (hadGroundReceiver) destroyGroundReceiver(engine, filamentScene)

    var appliedChanges = 0
    for (elementId in changedIds) {
      if (host.renderables.containsKey(elementId)) {
        destroyRenderable(elementId)
        appliedChanges += 1
      }
      val objectData = nextById[elementId] ?: continue
      val geometry = host.objectGeometry(objectData) ?: continue
      val fallbackMaterial = host.material ?: return null
      val objectMaterial = RenderSceneMaterialFactory.materialForObject(host.materials, objectData, host.displayStyle, fallbackMaterial)
      val entry = createRenderable(engine, objectMaterial, objectData, geometry) ?: continue
      host.renderables[elementId] = entry
      filamentScene.addEntity(entry.entity)
      entry.attached = true
      host.attachedEntities.add(entry.entity)
      appliedChanges += 1
    }

    rebuildEdgeBatchesForProjection()
    if (hadGrid && host.projectionMode == "isometric") {
      createGridBatch(engine, filamentScene, newScene)
    }
    if (hadGroundReceiver && host.supportsFilamentShadows(host.projectionMode) && host.shadowsEnabled) {
      createGroundReceiver(engine, filamentScene, newScene)
    }
    host.updateMetrics()
    host.renderDirty = true
    return appliedChanges
  }

  fun rebuildEdgeBatchesForProjection() {
    val engine = host.engine ?: return
    val scene = host.scene ?: return
    val sceneState = host.currentScene ?: return
    host.edgeGeometryPixelsPerMeter = host.currentIsometricPixelsPerMeter() ?: 0.0
    host.edgeGeometryScaleRefreshPending = false
    destroyEdgeBatches(engine, scene)
    host.edgeGeometryCache.clear()
    resetImportedMeshEdgeBudget()

    val wallJunctionElevations = if (host.projectionMode == "topDown" || host.projectionMode == "isometric") {
      emptyList()
    } else {
      sceneState.objects
        .filter { normalizeKind(it.kind) == "ceiling" || normalizeKind(it.kind) == "floor" }
        .flatMap { system ->
          system.mesh.positions.map { it.z } + listOf(system.bounds.min.z, system.bounds.max.z)
        }
        .distinct()
    }
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    for (objectData in sceneState.objects) {
      if (isDemolished(objectData)) continue
      if (isFamilyPlanObject(objectData)) continue
      try {
        val geometry = if (host.clipVolume.active) host.objectGeometry(objectData) else null
        if (host.clipVolume.active && geometry == null) continue
        val bounds = geometry?.bounds ?: host.toVisualObject(objectData).bounds
        if (shouldBuildEdgeForLargeScene(objectData, sceneState.objects.size)) {
          host.edgeGeometryFor(objectData, geometry, wallJunctionElevations)?.let { edge ->
            edgeChunks.getOrPut(edgeBatchKey(objectData, bounds)) { mutableListOf() }
              .add(edge)
          }
        }
      } catch (error: Throwable) {
        Log.w(TAG, "Failed to refresh edge geometry for ${objectData.kind}", error)
      }
    }
    createEdgeBatches(engine, scene, edgeChunks)
    host.updateMetrics()
    host.renderDirty = true
  }
}
