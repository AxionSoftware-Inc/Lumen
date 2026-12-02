package com.example.viewer_flutter

import android.os.SystemClock
import com.google.android.filament.Camera
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.tan

/**
 * Encapsulates live camera orientation, projection matrix configuration,
 * orbit/planar navigation math, LOD edge width scale, visual overlay synchronization,
 * and live camera state reporting.
 */
internal class RenderSceneCameraController(
  private val host: Host,
) {
  interface Host {
    val camera: Camera?
    val projectionMode: String
    val orbitProjectionStyle: String
    val surfaceWidth: Int
    val surfaceHeight: Int
    val aspectRatio: Double
    val sceneBounds: SceneBounds
    val sceneObjectCount: Int
    val clipVolume: ClipVolumeState
    val selectionOverlay: NativeSelectionOverlay
    val isDisposed: Boolean
    val isInteracting: Boolean
    val hasNativeBimCache: Boolean

    fun postDelayed(runnable: Runnable, delayMs: Long): Boolean
    fun onCameraChanged(cameraMap: Map<String, Any?>)
    fun syncVisibility()
    fun scheduleNativeBimCacheReprioritization()
    fun rebuildNativeBimCacheEdgeBatches()
    fun rebuildEdgeBatchesForProjection()
    fun requestRender(durationMs: Long = 0L)
  }

  companion object {
    const val EDGE_WIDTH_REBUILD_RATIO = 1.35
    const val CURVED_WALL_EDGE_HIDE_DISTANCE_RATIO = 0.12
    const val CURVED_WALL_EDGE_MIN_HIDE_DISTANCE = 1.5
    const val CURVED_WALL_EDGE_MAX_HIDE_DISTANCE = 4.0
  }

  var orbitCenter = ScenePoint(0.0, 0.0, 0.0)
  var orbitYawRadians = Math.toRadians(45.0)
  var orbitPitchRadians = Math.toRadians(22.0)
  var orbitDistance = 12.0
  var topDownZoom = 1.0
  var cameraFovDegrees = 45.0

  var edgeGeometryPixelsPerMeter = 0.0
  var isometricCurvedWallEdgeVisible = true
  var nativeOrbitCameraActive = false
  var liveCameraStateDirty = false
  var edgeGeometryScaleRefreshPending = false
  var edgeGeometryRefreshPosted = false
  private var lastLodOrbitDistance = -1.0

  val edgeGeometryRefresh = Runnable {
    edgeGeometryRefreshPosted = false
    if (host.isDisposed || !edgeGeometryScaleRefreshPending) return@Runnable
    if (host.projectionMode != "isometric") {
      edgeGeometryScaleRefreshPending = false
      return@Runnable
    }
    if (host.isInteracting) {
      scheduleEdgeGeometryRefresh()
      return@Runnable
    }
    edgeGeometryScaleRefreshPending = false
    if (host.hasNativeBimCache) {
      // BIM cache mmap streaming bilan ishlaydi; kameraning masshtabi yoki aylanishida
      // qirralarni main UI threadda qayta hisoblash UI ni sekundlab muzlatib qo'yadi.
      return@Runnable
    } else {
      host.rebuildEdgeBatchesForProjection()
    }
    host.requestRender(120L)
  }

  fun minimumOrbitDistance(): Double = 0.12
  fun minimumPlanarOrbitDistance(): Double = 0.25

  fun isPlanarProjection(mode: String = host.projectionMode): Boolean =
    RenderSceneCameraMath.isPlanarProjection(mode)

  fun isElevationProjection(mode: String = host.projectionMode): Boolean =
    RenderSceneCameraMath.isElevationProjection(mode)

  fun resetCameraOrientationForProjection() {
    val (yaw, pitch) = RenderSceneCameraMath.resetCameraOrientationForProjection(
      host.projectionMode,
      host.clipVolume.sectionDirection,
    )
    orbitYawRadians = yaw
    orbitPitchRadians = pitch
  }

  fun panPlanarCamera(dx: Float, dy: Float) {
    orbitCenter = RenderSceneCameraMath.panPlanarCamera(
      dx = dx,
      dy = dy,
      projectionMode = host.projectionMode,
      topDownZoom = topDownZoom,
      orbitDistance = orbitDistance,
      surfaceWidth = host.surfaceWidth,
      surfaceHeight = host.surfaceHeight,
      orbitPitchRadians = orbitPitchRadians,
      orbitYawRadians = orbitYawRadians,
      currentCenter = orbitCenter,
    )
  }

  fun panOrbitCamera(dx: Float, dy: Float) {
    orbitCenter = RenderSceneCameraMath.panOrbitCamera(
      dx = dx,
      dy = dy,
      surfaceWidth = host.surfaceWidth,
      surfaceHeight = host.surfaceHeight,
      orbitPitchRadians = orbitPitchRadians,
      orbitYawRadians = orbitYawRadians,
      orbitProjectionStyle = host.orbitProjectionStyle,
      orbitDistance = orbitDistance,
      currentCenter = orbitCenter,
    )
  }

  fun updateOrbitCamera() {
    val camera = host.camera ?: return
    val center = orbitCenter
    if (host.projectionMode == "topDown") {
      val eyeY = center.y + max(orbitDistance, topDownZoom * 2.5)
      camera.lookAt(
        center.x,
        eyeY,
        center.z,
        center.x,
        center.y,
        center.z,
        0.0,
        0.0,
        -1.0,
      )
      if (updateIsometricEdgeDetailVisibility() ||
      kotlin.math.abs(orbitDistance - lastLodOrbitDistance) > kotlin.math.max(lastLodOrbitDistance * 0.12, 1.5)
    ) {
      lastLodOrbitDistance = orbitDistance
      host.syncVisibility()
    }
      syncVisualOverlay()
      host.scheduleNativeBimCacheReprioritization()
      markLiveCameraStateDirty()
      return
    }
    val isOrtho = host.projectionMode != "isometric" || host.orbitProjectionStyle == "orthographic"
    val bounds = host.sceneBounds
    val sceneSpan = max(
      bounds.max.x - bounds.min.x,
      max(bounds.max.y - bounds.min.y, bounds.max.z - bounds.min.z),
    ).coerceAtLeast(10.0)
    val effectiveEyeDist = if (host.projectionMode == "section") {
      max(orbitDistance, max(sceneSpan * 1.25, 60.0))
    } else if (isOrtho) {
      max(orbitDistance, max(sceneSpan * 2.5, 450.0))
    } else {
      orbitDistance
    }
    val cosPitch = cos(orbitPitchRadians)
    val eyeX = center.x + effectiveEyeDist * cosPitch * cos(orbitYawRadians)
    val eyeZ = center.z + effectiveEyeDist * cosPitch * sin(orbitYawRadians)
    val eyeY = center.y + effectiveEyeDist * sin(orbitPitchRadians)
    camera.lookAt(
      eyeX,
      eyeY,
      eyeZ,
      center.x,
      center.y,
      center.z,
      0.0,
      1.0,
      0.0,
    )
    if (updateIsometricEdgeWidthScale()) {
      scheduleEdgeGeometryRefresh()
    }
    if (updateIsometricEdgeDetailVisibility() ||
      kotlin.math.abs(orbitDistance - lastLodOrbitDistance) > kotlin.math.max(lastLodOrbitDistance * 0.12, 1.5)
    ) {
      lastLodOrbitDistance = orbitDistance
      host.syncVisibility()
    }
    syncVisualOverlay()
    host.scheduleNativeBimCacheReprioritization()
    markLiveCameraStateDirty()
  }

  fun getLiveCameraMap(): Map<String, Any?> {
    val sourceCenter = RenderSceneGeometryUtils.fromFilamentPoint(orbitCenter)
    return mapOf(
      "orbitCenter" to mapOf(
        "x" to sourceCenter.x,
        "y" to sourceCenter.y,
        "z" to sourceCenter.z,
      ),
      "orbitYawRadians" to orbitYawRadians,
      "orbitPitchRadians" to orbitPitchRadians,
      "orbitDistance" to orbitDistance,
      "orbitZoomScale" to 1.0,
      "fovDegrees" to cameraFovDegrees,
    )
  }

  private var lastCameraEmitUptimeMs: Long = 0L

  fun markLiveCameraStateDirty() {
    liveCameraStateDirty = true
  }

  fun emitLiveCameraStateIfNeeded(force: Boolean = false) {
    if (!liveCameraStateDirty) return
    val now = SystemClock.uptimeMillis()
    if (!force && host.isInteracting && now - lastCameraEmitUptimeMs < 75L) {
      return
    }
    lastCameraEmitUptimeMs = now
    liveCameraStateDirty = false
    val sourceCenter = RenderSceneGeometryUtils.fromFilamentPoint(orbitCenter)
    host.onCameraChanged(
      mapOf(
        "orbitCenter" to mapOf(
          "x" to sourceCenter.x,
          "y" to sourceCenter.y,
          "z" to sourceCenter.z,
        ),
        "orbitYawRadians" to orbitYawRadians,
        "orbitPitchRadians" to orbitPitchRadians,
        "orbitDistance" to orbitDistance,
        "orbitZoomScale" to 1.0,
        "fovDegrees" to cameraFovDegrees,
        "topDownZoom" to topDownZoom,
        "surfaceHeight" to host.surfaceHeight,
      ),
    )
  }

  fun scheduleEdgeGeometryRefresh() {
    edgeGeometryScaleRefreshPending = true
    if (edgeGeometryRefreshPosted || host.isDisposed) return
    edgeGeometryRefreshPosted = true
    host.postDelayed(edgeGeometryRefresh, 120L)
  }

  fun updateIsometricEdgeWidthScale(): Boolean {
    // 3D edges now use the GPU screen-space vertex shader, so zoom changes
    // stay razor-sharp at ~1.35 px without CPU edge geometry rebuilds.
    return false
  }

  fun currentIsometricPixelsPerMeter(): Double? {
    if (host.projectionMode != "isometric" || host.surfaceHeight <= 1) return null
    val visibleHalfHeight = if (host.orbitProjectionStyle == "perspective") {
      orbitDistance * tan(Math.toRadians(cameraFovDegrees) * 0.5)
    } else {
      max(orbitDistance * 0.6, 2.0)
    }
    if (!visibleHalfHeight.isFinite() || visibleHalfHeight <= 0.0) return null
    return host.surfaceHeight.toDouble() / (2.0 * visibleHalfHeight)
  }

  fun updateIsometricEdgeDetailVisibility(): Boolean {
    var changed = false
    if (host.projectionMode != "isometric" || host.surfaceHeight <= 1) {
      if (!isometricCurvedWallEdgeVisible) {
        isometricCurvedWallEdgeVisible = true
        changed = true
      }
      return changed
    }

    val sceneBounds = host.sceneBounds
    val sceneSpan = max(
      sceneBounds.max.x - sceneBounds.min.x,
      max(sceneBounds.max.y - sceneBounds.min.y, sceneBounds.max.z - sceneBounds.min.z),
    ).coerceAtLeast(0.1)
    val hideDistance = (
      sceneSpan * CURVED_WALL_EDGE_HIDE_DISTANCE_RATIO
    ).coerceIn(CURVED_WALL_EDGE_MIN_HIDE_DISTANCE, CURVED_WALL_EDGE_MAX_HIDE_DISTANCE)
    val showDistance = hideDistance * 1.18
    val nextCurvedVisible = if (isometricCurvedWallEdgeVisible) {
      orbitDistance >= hideDistance
    } else {
      orbitDistance >= showDistance
    }
    if (nextCurvedVisible != isometricCurvedWallEdgeVisible) {
      isometricCurvedWallEdgeVisible = nextCurvedVisible
      changed = true
    }
    return changed
  }

  fun syncVisualOverlay() {
    host.selectionOverlay.setVisualCamera(
      center = orbitCenter,
      yawRadians = orbitYawRadians,
      pitchRadians = orbitPitchRadians,
      distance = orbitDistance,
      topDownZoom = topDownZoom,
      topDown = host.projectionMode == "topDown",
      perspective = host.orbitProjectionStyle == "perspective",
      showNativeLevels = !isElevationProjection() && host.projectionMode != "section",
      viewProjection = visualViewProjectionMatrix(),
    )
  }

  fun visualViewProjectionMatrix(): FloatArray? =
    RenderSceneCameraMath.visualViewProjectionMatrix(
      camera = host.camera,
      surfaceWidth = host.surfaceWidth,
      surfaceHeight = host.surfaceHeight,
    )

  fun cameraDepthRange(bounds: SceneBounds, sceneSpan: Double): Pair<Double, Double> =
    RenderSceneCameraMath.cameraDepthRange(
      projectionMode = host.projectionMode,
      bounds = bounds,
      sceneSpan = sceneSpan,
      orbitCenter = orbitCenter,
      orbitDistance = orbitDistance,
      orbitPitchRadians = orbitPitchRadians,
      orbitYawRadians = orbitYawRadians,
      topDownZoom = topDownZoom,
    )

  fun configureCameraProjection() {
    val camera = host.camera ?: return
    val aspect = host.aspectRatio.takeIf { it.isFinite() && it > 0.0 } ?: 1.0
    val bounds = host.sceneBounds
    val sceneSpan = max(
      bounds.max.x - bounds.min.x,
      max(bounds.max.y - bounds.min.y, bounds.max.z - bounds.min.z),
    )
    val (near, sceneFar) = cameraDepthRange(bounds, sceneSpan)
    val far = max(sceneFar, near + 1.0)
    if (host.projectionMode != "isometric" || host.orbitProjectionStyle == "orthographic") {
      if (host.projectionMode == "topDown") {
        val halfHeight = max(topDownZoom, 0.1)
        val halfWidth = max(halfHeight * aspect, 0.1)
        camera.setProjection(
          Camera.Projection.ORTHO,
          -halfWidth,
          halfWidth,
          -halfHeight,
          halfHeight,
          near,
          far,
        )
        return
      }
      val halfHeight = max(orbitDistance * 0.6, 0.5)
      val halfWidth = halfHeight * aspect
      val safeSpan = max(sceneSpan, 10.0)
      val orthoEyeDist = if (host.projectionMode == "section") {
        max(orbitDistance, max(safeSpan * 1.25, 60.0))
      } else {
        max(orbitDistance, max(safeSpan * 2.5, 450.0))
      }
      val halfDepth = max(safeSpan * 1.5, 80.0)
      val orthoNear = max(0.5, orthoEyeDist - halfDepth)
      val orthoFar = orthoEyeDist + halfDepth
      camera.setProjection(
        Camera.Projection.ORTHO,
        -halfWidth,
        halfWidth,
        -halfHeight,
        halfHeight,
        orthoNear,
        orthoFar,
      )
      return
    }
    camera.setProjection(cameraFovDegrees, aspect, near, far, Camera.Fov.VERTICAL)
  }

  fun applyFittedCameraParameters(bounds: SceneBounds) {
    nativeOrbitCameraActive = (host.projectionMode == "isometric")
    val width = max(bounds.max.x - bounds.min.x, 0.001)
    val height = max(bounds.max.y - bounds.min.y, 0.001)
    val depth = max(bounds.max.z - bounds.min.z, 0.001)
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerY = (bounds.min.y + bounds.max.y) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    val radius = max(width, max(depth, height)) * 0.75 + 1.0
    orbitCenter = ScenePoint(centerX, centerY, centerZ)
    orbitDistance = if (isElevationProjection()) {
      val horizontalExtent = when (host.projectionMode) {
        "northElevation", "southElevation" -> width
        "eastElevation", "westElevation" -> depth
        else -> width
      }
      val halfHeight = max(
        height * 0.5,
        horizontalExtent / (2.0 * max(host.aspectRatio, 0.1)),
      ) * 1.12
      max(halfHeight / 0.6, 3.0)
    } else {
      max(radius * 2.0, 3.0)
    }
    resetCameraOrientationForProjection()
    topDownZoom = max(radius * 1.2, 2.0)
  }

  fun fitCameraToSectionBox(sectionBoxMin: ScenePoint, sectionBoxMax: ScenePoint) {
    if (!host.clipVolume.isSectionBox || host.projectionMode != "isometric") return
    val width = sectionBoxMax.x - sectionBoxMin.x
    val height = sectionBoxMax.y - sectionBoxMin.y
    val depth = sectionBoxMax.z - sectionBoxMin.z
    val span = max(width, max(height, depth))
    orbitCenter = ScenePoint(
      (sectionBoxMin.x + sectionBoxMax.x) * 0.5,
      (sectionBoxMin.y + sectionBoxMax.y) * 0.5,
      (sectionBoxMin.z + sectionBoxMax.z) * 0.5,
    )
    orbitDistance = max(span * 2.00, 8.0)
    configureCameraProjection()
    updateOrbitCamera()
    syncVisualOverlay()
  }

  fun fitCameraToSectionView() {
    val inward = host.clipVolume.sectionDirection ?: return
    val bounds = host.sceneBounds
    val height = max(bounds.max.y - bounds.min.y, 0.001)
    val halfHeight = max(
      height * 0.5,
      host.clipVolume.sectionLength / (2.0 * max(host.aspectRatio, 0.1)),
    ) * 1.10
    orbitCenter = host.clipVolume.sectionCenter.copy(
      y = (bounds.min.y + bounds.max.y) * 0.5,
    )
    orbitDistance = max(halfHeight / 0.6, 3.0)
    orbitYawRadians = kotlin.math.atan2(-inward.z, -inward.x)
    orbitPitchRadians = 0.0
    configureCameraProjection()
    updateOrbitCamera()
    syncVisualOverlay()
  }
}
