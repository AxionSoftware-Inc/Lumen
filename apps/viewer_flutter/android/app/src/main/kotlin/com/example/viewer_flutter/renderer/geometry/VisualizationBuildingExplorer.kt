package com.example.viewer_flutter.renderer.geometry

import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.gltfio.FilamentAsset
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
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
    val number: Int = -1,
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

  /** Per-floor instanced fixtures (`F07_Doors_*`, `F07_Railings_*`) that must travel with their floor. */
  private class Attached(val entity: Int, val base: FloatArray)

  private val attachedByFloor = HashMap<Int, MutableList<Attached>>()

  private val floors: List<FloorNode>
  private val streamIndexByFloor: IntArray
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
    get() = selectedFloorIndex?.let { streamIndexByFloor.getOrNull(it) }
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
          number = FLOOR_NUMBER.find(name)?.groupValues?.get(1)?.toIntOrNull() ?: -1,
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
      val allNumberedUnique = discovered.all { it.number >= 0 } &&
        discovered.map { it.number }.toSet().size == discovered.size
      if (allNumberedUnique) {
        discovered.sortWith(compareBy<FloorNode> { it.number }.thenBy { it.centerY })
      } else {
        discovered.sortBy { it.centerY }
      }
    }
    floors = discovered.mapIndexed { idx, node ->
      if (node.entity != 0) entityToFloorIndex[node.entity] = idx
      node.copy(index = idx, label = "${idx + 1}-qavat")
    }

    // Revit packages: interior chunks are keyed by the real floor NUMBER (1-based, may skip numbers),
    // not by the sorted array position. Map them explicitly so furniture follows the right floor.
    val numbers = floors.map { it.number }.filter { it >= 0 }.toSet()
    val useNumbers = numbers.isNotEmpty() && streamingChunks.isNotEmpty() &&
      streamingChunks.all { it.floorIndex in numbers } && streamingChunks.none { it.floorIndex == 0 }
    streamIndexByFloor = IntArray(floors.size) { i ->
      if (useNumbers && floors[i].number >= 0) floors[i].number else floors[i].streamFloorIndex
    }

    // Attach `F<nn>_*` instanced nodes (doors, windows, railings, fixtures) to their floor.
    val numberToIndex = floors.withIndex().filter { it.value.number >= 0 }.associate { it.value.number to it.index }
    if (numberToIndex.isNotEmpty()) {
      for (entity in asset.entities) {
        if (entity in entityToFloorIndex) continue
        val nm = asset.getName(entity).orEmpty()
        val m = FIXTURE_PREFIX.find(nm) ?: continue
        val floorIdx = numberToIndex[m.groupValues[1].toIntOrNull() ?: continue] ?: continue
        val ri = rm.getInstance(entity)
        val ti = tm.getInstance(entity)
        if (ri == 0 || ti == 0) continue
        val base = FloatArray(16)
        tm.getTransform(ti, base)
        attachedByFloor.getOrPut(floorIdx) { mutableListOf() }.add(Attached(entity, base))
        entityToFloorIndex[entity] = floorIdx
      }
    }
    supportsExplode = floors.any { it.entity != 0 }
    currentOffsets = FloatArray(floors.size)
    targetOffsets = FloatArray(floors.size)

    val avgHeight = if (floors.size >= 2) {
      ((floors.last().centerY - floors.first().centerY) / (floors.size - 1)).coerceAtLeast(2.2f)
    } else {
      3.5f
    }
    floorStep = max(avgHeight * 1.15f, 3.8f)
  }

  fun floorForEntity(entity: Int): Int? = entityToFloorIndex[entity]

  /** [streamFloorIndex] is the interior-chunk floor key; returns the Y offset of the matching floor. */
  fun offsetForFloor(streamFloorIndex: Int): Float {
    val i = streamIndexByFloor.indexOf(streamFloorIndex)
    return if (i >= 0) currentOffsets[i] else 0f
  }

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
    val isExploded = targetExplode > 0.05f
    for (i in floors.indices) {
      val entity = floors[i].entity
      // In Exploded View keep every floor visible and widen the gap around the selected floor;
      // in cutaway mode (explode == 0) hide floors above the selected floor to expose its plan.
      val visible = sel == null || isExploded || i <= sel
      if (entity != 0) {
        val instance = rm.getInstance(entity)
        if (instance != 0) rm.setLayerMask(instance, 0xff, if (visible) 1 else 0)
        onFloorVisibilityChanged(entity, visible)
      }
      attachedByFloor[i]?.forEach { att ->
        val ai = rm.getInstance(att.entity)
        if (ai != 0) rm.setLayerMask(ai, 0xff, if (visible) 1 else 0)
        onFloorVisibilityChanged(att.entity, visible)
      }
      val explodeOffset = i * floorStep * targetExplode
      if (sel == null) {
        targetOffsets[i] = explodeOffset
      } else if (i <= sel) {
        targetOffsets[i] = explodeOffset
      } else if (isExploded) {
        // Extra breathing room above the selected floor in Exploded View.
        targetOffsets[i] = explodeOffset + floorStep * 1.35f
      } else {
        // Lift & hide upper floors above the selected floor in cutaway mode.
        targetOffsets[i] = explodeOffset + floorStep * 4.5f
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
      attachedByFloor[i]?.forEach { att ->
        val ti = tm.getInstance(att.entity)
        if (ti != 0) {
          System.arraycopy(att.base, 0, workingTransform, 0, 16)
          workingTransform[13] += currentOffsets[i]
          tm.setTransform(ti, workingTransform)
        }
      }
    }
    return moving
  }

  /**
   * Returns an exterior 3/4 orbit eye pose framed around the selected floor center
   * (never places the camera eye inside the floor geometry).
   */
  fun focusPoseForFloor(index: Int, currentYaw: Double, currentDistance: Double? = null): VisualizationCameraPose? {
    val node = floors.getOrNull(index) ?: return null
    val span = max(node.halfX, node.halfZ).toDouble().coerceAtLeast(4.0)
    val targetX = node.centerX.toDouble()
    val targetY = (node.centerY + targetOffsets[index]).toDouble()
    val targetZ = node.centerZ.toDouble()
    val pitch = if (targetExplode > 0.05f) 0.36 else 0.48
    val minDist = span * 2.15
    val dist = if (currentDistance != null && currentDistance.isFinite()) {
      currentDistance.coerceIn(minDist, span * 4.5)
    } else {
      minDist.coerceAtLeast(14.0)
    }
    val flat = dist * cos(pitch)
    return VisualizationCameraPose(
      x = targetX + flat * cos(currentYaw),
      y = targetY + dist * sin(pitch),
      z = targetZ + flat * sin(currentYaw),
      yaw = currentYaw,
      pitch = pitch,
      focusDistance = dist,
      walk = false,
    )
  }

  /** Returns an exterior overview eye pose framing the full exploded floor stack. */
  fun explodedOverviewPose(currentYaw: Double): VisualizationCameraPose? {
    if (floors.size < 2) return null
    val lowY = floors.first().centerY - floors.first().halfY + targetOffsets.first()
    val highY = floors.last().centerY + floors.last().halfY + targetOffsets.last()
    val targetX = floors.map { it.centerX }.average()
    val targetZ = floors.map { it.centerZ }.average()
    val targetY = (lowY + highY) * 0.5
    val halfStackY = max((highY - lowY) * 0.5, 4.0)
    val maxHoriz = floors.maxOf { max(it.halfX, it.halfZ) }.toDouble().coerceAtLeast(6.0)
    val dist = max(maxHoriz * 2.35, halfStackY * 2.65)
    val pitch = 0.28
    val flat = dist * cos(pitch)
    return VisualizationCameraPose(
      x = targetX + flat * cos(currentYaw),
      y = targetY + dist * sin(pitch),
      z = targetZ + flat * sin(currentYaw),
      yaw = currentYaw,
      pitch = pitch,
      focusDistance = dist,
      walk = false,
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

  companion object {
    private val FLOOR_NUMBER = Regex("^(?:floor|level|qavat|etaj)[_ ](\\d+)", RegexOption.IGNORE_CASE)
    private val FIXTURE_PREFIX = Regex("^F(\\d{1,3})_", RegexOption.IGNORE_CASE)
  }
}
