package com.example.viewer_flutter.renderer.geometry

import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.gltfio.FilamentAsset
import kotlin.math.abs
import kotlin.math.max
import com.example.viewer_flutter.renderer.viewport.VisualizationCameraPose

/**
 * Interactive floor explorer (Exploded View, Tap-to-Isolate, Enter Floor)
 * for multi-level GLBs or models sliced by [VisualizationFloorSlicer].
 */
internal class VisualizationBuildingExplorer(
  private val engine: Engine,
  asset: FilamentAsset,
  floorAnchors: Map<String, FloatArray> = emptyMap(),
  streamingChunks: List<InteriorStreamingController.FloorChunkMetadata> = emptyList(),
  private val onFloorVisibilityChanged: (Int, Boolean) -> Unit = { _, _ -> },
) {
  data class FloorNode(
    val index: Int,
    val streamFloorIndex: Int = index,
    val name: String,
    val label: String,
    val entity: Int,
    val baseTransform: FloatArray,
    val centerX: Float,
    val centerY: Float,
    val centerZ: Float,
    val halfX: Float,
    val halfY: Float,
    val halfZ: Float,
    val anchorX: Float,
    val anchorZ: Float,
  )

  private val floors: List<FloorNode>
  private val entityToFloorIndex = mutableMapOf<Int, Int>()
  private val floorStep: Float
  private val workingTransform = FloatArray(16)

  val supportsExplode: Boolean
  var targetExplode: Float = 0f
    private set
  var currentExplode: Float = 0f
    private set
  var selectedFloorIndex: Int? = null
    private set
  val selectedStreamFloorIndex: Int?
    get() = selectedFloorIndex?.let { floors.getOrNull(it)?.streamFloorIndex }
  private var lastFrameNanos: Long = 0L

  // Per-floor animated Y offset and visibility.
  private val currentOffsets: FloatArray
  private val targetOffsets: FloatArray

  val floorCount: Int get() = floors.size
  val floorLabels: List<String> get() = floors.map { it.label }
  val isAnimating: Boolean
    get() {
      if (abs(targetExplode - currentExplode) > 0.002f) return true
      for (i in floors.indices) {
        if (abs(targetOffsets[i] - currentOffsets[i]) > 0.01f) return true
      }
      return false
    }

  init {
    val tm = engine.transformManager
    val rm = engine.renderableManager
    val localBox = Box()
    val discovered = mutableListOf<FloorNode>()

    for (entity in asset.entities) {
      val name = asset.getName(entity).orEmpty()
      val lower = name.lowercase()
      val isFloor = (lower.startsWith("floor_") || lower.startsWith("level_") ||
        lower.startsWith("qavat_") || lower.startsWith("etaj_") ||
        lower.startsWith("level ") || lower.contains("ifcbuildingstorey")) &&
        !lower.contains("lamp") && !lower.contains("tile") && !lower.contains("mat")
      if (!isFloor) continue
      val ri = rm.getInstance(entity)
      if (ri == 0) continue

      val ti = tm.getInstance(entity)
      val base = FloatArray(16)
      if (ti != 0) {
        tm.getTransform(ti, base)
      } else {
        base[0] = 1f; base[5] = 1f; base[10] = 1f; base[15] = 1f
      }
      rm.getAxisAlignedBoundingBox(ri, localBox)
      val c = localBox.center
      val h = localBox.halfExtent
      val wx = base[0] * c[0] + base[4] * c[1] + base[8] * c[2] + base[12]
      val wy = base[1] * c[0] + base[5] * c[1] + base[9] * c[2] + base[13]
      val wz = base[2] * c[0] + base[6] * c[1] + base[10] * c[2] + base[14]
      val anchor = floorAnchors[name]
      discovered.add(
        FloorNode(
          index = discovered.size,
          name = name,
          label = "${discovered.size + 1}-qavat",
          entity = entity,
          baseTransform = base,
          centerX = wx,
          centerY = wy,
          centerZ = wz,
          halfX = max(h[0], 0.5f),
          halfY = max(h[1], 0.5f),
          halfZ = max(h[2], 0.5f),
          anchorX = anchor?.getOrNull(0) ?: wx,
          anchorZ = anchor?.getOrNull(1) ?: wz,
        ),
      )
    }

    // Sort bottom-to-top by world Y so Floor 1 is ground floor.
    if (discovered.size < 2 && streamingChunks.size >= 2) {
      discovered.clear()
      val ident = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
      streamingChunks.sortedBy { it.centerY }.forEachIndexed { idx, chunk ->
        discovered.add(
          FloorNode(
            index = idx,
            streamFloorIndex = chunk.floorIndex,
            name = "chunk_${chunk.floorIndex}",
            label = "${idx + 1}-qavat",
            entity = 0,
            baseTransform = ident,
            centerX = chunk.centerX,
            centerY = chunk.centerY,
            centerZ = chunk.centerZ,
            halfX = max(chunk.halfX, 0.5f),
            halfY = max(chunk.halfY, 0.5f),
            halfZ = max(chunk.halfZ, 0.5f),
            anchorX = chunk.centerX,
            anchorZ = chunk.centerZ,
          ),
        )
      }
    } else {
      discovered.sortBy { it.centerY }
    }
    floors = discovered.mapIndexed { idx, node ->
      if (node.entity != 0) entityToFloorIndex[node.entity] = idx
      node.copy(index = idx, label = "${idx + 1}-qavat")
    }
    supportsExplode = floors.any { it.entity != 0 }
    currentOffsets = FloatArray(floors.size)
    targetOffsets = FloatArray(floors.size)

    val avgHeight = if (floors.size >= 2) {
      ((floors.last().centerY - floors.first().centerY) / (floors.size - 1)).coerceAtLeast(2.0f)
    } else {
      3.5f
    }
    floorStep = avgHeight * 0.72f
  }

  fun floorForEntity(entity: Int): Int? = entityToFloorIndex[entity]

  fun offsetForFloor(index: Int): Float = currentOffsets.getOrNull(index) ?: 0f

  fun setExplode(amount: Float) {
    targetExplode = amount.coerceIn(0f, 1f)
    recomputeTargets()
  }

  fun selectFloor(index: Int?) {
    selectedFloorIndex = index?.takeIf { it in floors.indices }
    recomputeTargets()
  }

  private fun recomputeTargets() {
    val sel = selectedFloorIndex
    val rm = engine.renderableManager
    for (i in floors.indices) {
      val entity = floors[i].entity
      val visible = sel == null || i <= sel
      if (entity != 0) {
        val instance = rm.getInstance(entity)
        if (instance != 0) rm.setLayerMask(instance, 0xff, if (visible) 1 else 0)
        onFloorVisibilityChanged(entity, visible)
      }
      val explodeOffset = i * floorStep * targetExplode
      if (sel == null) {
        targetOffsets[i] = explodeOffset
      } else if (i <= sel) {
        targetOffsets[i] = explodeOffset * 0.35f
      } else {
        // Lift & hide upper floors above the selected floor so interior/plan is exposed.
        targetOffsets[i] = explodeOffset + floorStep * 6.0f
      }
    }
  }

  fun update(frameTimeNanos: Long): Boolean {
    if (floors.isEmpty()) return false
    val dt = if (lastFrameNanos == 0L) {
      0.016f
    } else {
      ((frameTimeNanos - lastFrameNanos) * 1e-9f).coerceIn(0.001f, 0.05f)
    }
    lastFrameNanos = frameTimeNanos

    val alpha = (dt * 7.5f).coerceIn(0f, 1f)
    currentExplode += (targetExplode - currentExplode) * alpha

    val tm = engine.transformManager
    var moving = abs(targetExplode - currentExplode) > 0.002f
    for (i in floors.indices) {
      val diff = targetOffsets[i] - currentOffsets[i]
      if (abs(diff) > 0.01f) {
        currentOffsets[i] += diff * alpha
        moving = true
      } else {
        currentOffsets[i] = targetOffsets[i]
      }
      val node = floors[i]
      if (node.entity != 0) {
        val ti = tm.getInstance(node.entity)
        if (ti != 0) {
          System.arraycopy(node.baseTransform, 0, workingTransform, 0, 16)
          workingTransform[13] += currentOffsets[i]
          tm.setTransform(ti, workingTransform)
        }
      }
    }
    return moving
  }

  /** Returns an elevated camera pose framing the selected floor from an archviz 3/4 angle. */
  fun focusPoseForFloor(index: Int, currentYaw: Double): VisualizationCameraPose? {
    val node = floors.getOrNull(index) ?: return null
    val span = max(node.halfX, node.halfZ).toDouble().coerceAtLeast(4.0)
    val y = (node.centerY + targetOffsets[index]).toDouble()
    return VisualizationCameraPose(
      x = node.centerX.toDouble(),
      y = y + node.halfY * 0.4,
      z = node.centerZ.toDouble(),
      yaw = currentYaw,
      pitch = 0.48,
      focusDistance = span * 2.6,
    )
  }

  /** Returns an approach pose just outside the floor's main tower looking inward. */
  fun approachPoseForFloor(index: Int, currentYaw: Double): VisualizationCameraPose? {
    val node = floors.getOrNull(index) ?: return null
    val floorBottomY = (node.centerY - node.halfY + targetOffsets[index]).toDouble()
    val eyeY = floorBottomY + kotlin.math.min(1.65, node.halfY * 1.15)
    val cosY = kotlin.math.cos(currentYaw)
    val sinY = kotlin.math.sin(currentYaw)
    val approachDist = kotlin.math.min(max(node.halfX, node.halfZ).toDouble() * 0.45, 32.0).coerceAtLeast(4.0)
    return VisualizationCameraPose(
      x = node.anchorX.toDouble() + cosY * approachDist,
      y = eyeY + node.halfY * 0.25,
      z = node.anchorZ.toDouble() + sinY * approachDist,
      yaw = currentYaw,
      pitch = 0.06,
      focusDistance = 2.5,
      walk = false,
    )
  }

  /** Returns a first-person walk pose inside the selected floor at human eye height. */
  fun walkPoseForFloor(index: Int, currentYaw: Double): VisualizationCameraPose? {
    val node = floors.getOrNull(index) ?: return null
    val floorBottomY = (node.centerY - node.halfY + targetOffsets[index]).toDouble()
    val eyeY = floorBottomY + kotlin.math.min(1.65, node.halfY * 1.15)
    return VisualizationCameraPose(
      x = node.anchorX.toDouble(),
      y = eyeY,
      z = node.anchorZ.toDouble(),
      yaw = currentYaw,
      pitch = 0.0,
      focusDistance = 1.0,
      walk = true,
    )
  }
}
