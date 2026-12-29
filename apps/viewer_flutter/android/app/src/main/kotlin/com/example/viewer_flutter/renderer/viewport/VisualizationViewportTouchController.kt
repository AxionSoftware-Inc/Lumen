package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.opengl.Matrix
import android.os.Handler
import android.os.Looper
import android.view.HapticFeedbackConstants
import android.view.SurfaceView
import com.example.viewer_flutter.renderer.contracts.WALK_EYE_HEIGHT
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.google.android.filament.Camera
import com.google.android.filament.View
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.tan

/**
 * Handles multi-touch orbit/pan/pinch/walk gestures and Filament ray/buffer
 * picking for tap-to-teleport and interactive material selection.
 */
internal class VisualizationViewportTouchController(
  context: Context,
  private val view: View,
  private val camera: Camera,
  private val cameraRig: VisualizationCameraRig,
  private val isExterior: Boolean,
  private val isDisposed: () -> Boolean,
  private val isExporting: () -> Boolean,
  private val hasSwapChain: () -> Boolean,
  private val sampleProvider: () -> TexturedGltfAsset?,
  private val viewportSizeProvider: () -> Pair<Int, Int>,
  private val onTouchDown: () -> Unit,
  private val onPresentationCancelled: () -> Unit,
  private val onInteractionChange: (Boolean) -> Unit,
  private val onScheduleSettle: () -> Unit,
  private val onCancelSettle: () -> Unit,
  private val onApplyCameraNow: () -> Unit,
  private val onRequestPickRender: () -> Unit,
  private val onMaterialPicked: (Map<String, Any>?) -> Unit,
  private val onTeleportRequested: (x: Double, y: Double, z: Double, markerRadius: Double) -> Unit = { _, _, _, _ -> },
  private val onModelDragDelta: (dx: Float, dz: Float) -> Unit = { _, _ -> },
  private val onModelDragFinished: () -> Unit = {},
  private val onLibraryPlacePick: (x: Double, y: Double, z: Double) -> Unit = { _, _, _ -> },
  private val onLibrarySelectRenderable: (renderable: Int) -> Boolean = { false },
  private val onLibraryRingHit: (renderable: Int) -> Boolean = { false },
  private val onLibraryDragDelta: (dx: Float, dz: Float) -> Unit = { _, _ -> },
  private val onLibraryRotateDelta: (degrees: Float) -> Unit = {},
  private val onLibraryDragFinished: () -> Unit = {},
  private val onLightPlacePick: (hx: Double, hy: Double, hz: Double, nx: Float, ny: Float, nz: Float) -> Unit = { _, _, _, _, _, _ -> },
  private val onLightSelectRenderable: (renderable: Int) -> Boolean = { false },
  private val onLandscapePathPoint: (x: Double, z: Double) -> Unit = { _, _ -> },
  private val onLandscapePathFinished: () -> Unit = {},
) {
  var panMode: Boolean
    get() = cameraRig.control.panMode
    set(value) { cameraRig.control.panMode = value }
  var moveMode: Boolean
    get() = cameraRig.control.moveMode
    set(value) { cameraRig.control.moveMode = value }
  var libraryPlaceMode: Boolean
    get() = cameraRig.control.libraryPlaceMode
    set(value) { cameraRig.control.libraryPlaceMode = value }
  var libraryMoveMode: Boolean
    get() = cameraRig.control.libraryMoveMode
    set(value) { cameraRig.control.libraryMoveMode = value }
  var libraryBrowseMode: Boolean
    get() = cameraRig.control.libraryBrowseMode
    set(value) { cameraRig.control.libraryBrowseMode = value }
  var lightPlaceMode: Boolean
    get() = cameraRig.control.lightPlaceMode
    set(value) { cameraRig.control.lightPlaceMode = value }
  var lightBrowseMode: Boolean
    get() = cameraRig.control.lightBrowseMode
    set(value) { cameraRig.control.lightBrowseMode = value }
  var landscapePathMode: Boolean
    get() = cameraRig.control.landscapePathMode
    set(value) { cameraRig.control.landscapePathMode = value }
  private var hapticView: android.view.View? = null
  private val pickHandler = Handler(Looper.getMainLooper())
  private var pickGeneration = 0L

  private val controlCallbacks = object : ViewportControlModule.Callbacks {
    override val isExporting: Boolean
      get() = this@VisualizationViewportTouchController.isExporting()
    override val isFlying: Boolean
      get() = cameraRig.isFlying
    override val baseSceneDistance: Double
      get() = cameraRig.baseSceneDistance
    override val fovDegrees: Double
      get() = cameraRig.fovDegrees
    override val viewportSize: Pair<Int, Int>
      get() = viewportSizeProvider()
    override val walkingPose: VisualizationCameraPose?
      get() = cameraRig.walking

    override fun updateWalkingPose(pose: VisualizationCameraPose) {
      cameraRig.updateWalkingPose(pose)
    }

    override fun resolveWalkMove(fromX: Double, fromZ: Double, toX: Double, toZ: Double): Pair<Double, Double> =
      cameraRig.walkNavigator?.resolveMove(fromX, fromZ, toX, toZ) ?: (toX to toZ)

    override fun onTouchDown(x: Float, y: Float) {
      this@VisualizationViewportTouchController.onTouchDown()
      if (libraryMoveMode) requestLibraryRingPick(x.toInt(), y.toInt())
    }
    override fun cancelPresentationIfActive(): Boolean = cameraRig.cancelPresentationIfActive()
    override fun onPresentationCancelled() = this@VisualizationViewportTouchController.onPresentationCancelled()
    override fun onInteractionChange(active: Boolean) = this@VisualizationViewportTouchController.onInteractionChange(active)
    override fun onScheduleSettle() = this@VisualizationViewportTouchController.onScheduleSettle()
    override fun onCancelSettle() = this@VisualizationViewportTouchController.onCancelSettle()
    override fun onCameraMoved() = cameraRig.markDirty()

    override fun onModelDragScreen(prevX: Float, prevY: Float, curX: Float, curY: Float, libraryMode: Boolean): Boolean {
      val (viewportWidth, viewportHeight) = viewportSizeProvider()
      onApplyCameraNow()
      val model = camera.getModelMatrix(FloatArray(16))
      val maxDist = max(250.0, cameraRig.baseSceneDistance * 8.0)
      val planeY = cameraRig.sceneFloorY
      val prevHit = groundRayHit(model, prevX, prevY, viewportWidth, viewportHeight, planeY, maxDist) ?: return false
      val curHit = groundRayHit(model, curX, curY, viewportWidth, viewportHeight, planeY, maxDist) ?: return false
      val dx = (curHit.first - prevHit.first).toFloat()
      val dz = (curHit.second - prevHit.second).toFloat()
      if (!dx.isFinite() || !dz.isFinite()) return false
      if (libraryMode) onLibraryDragDelta(dx, dz) else onModelDragDelta(dx, dz)
      return true
    }

    override fun onLibraryRotateScreen(deltaDegrees: Float): Boolean {
      if (!deltaDegrees.isFinite()) return false
      onLibraryRotateDelta(deltaDegrees)
      return true
    }

    override fun onLibraryRotateScreen(prevX: Float, prevY: Float, curX: Float, curY: Float): Boolean {
      val dx = curX - prevX
      if (!dx.isFinite() || kotlin.math.abs(dx) < 0.01f) return false
      onLibraryRotateDelta((dx * 0.42f).coerceIn(-12f, 12f))
      return true
    }

    override fun onModelDragFinished(libraryMode: Boolean) {
      if (libraryMode) this@VisualizationViewportTouchController.onLibraryDragFinished()
      else this@VisualizationViewportTouchController.onModelDragFinished()
    }

    override fun onLandscapePathPoint(x: Float, y: Float) {
      onApplyCameraNow()
      val (viewportWidth, viewportHeight) = viewportSizeProvider()
      val model = camera.getModelMatrix(FloatArray(16))
      val hit = groundRayHit(
        model, x, y, viewportWidth, viewportHeight,
        cameraRig.sceneFloorY, max(60.0, cameraRig.baseSceneDistance * 3.0),
      ) ?: return
      onLandscapePathPoint(hit.first, hit.second)
    }

    override fun onLandscapePathFinished() = this@VisualizationViewportTouchController.onLandscapePathFinished()

    override fun onTapAction(action: ViewportControlModule.TapAction, x: Int, y: Int) {
      when (action) {
        ViewportControlModule.TapAction.MATERIAL_PICK -> {
          pickMaterial(x, y) { selection ->
            if (!isDisposed() && cameraRig.control.materialMode) onMaterialPicked(selection)
          }
        }
        ViewportControlModule.TapAction.LIBRARY_PLACE -> pickLibrarySurface(x, y)
        ViewportControlModule.TapAction.LIBRARY_BROWSE -> pickPlacedLibraryItem(x, y)
        ViewportControlModule.TapAction.LIGHT_PLACE -> pickLightSurface(x, y)
        ViewportControlModule.TapAction.LIGHT_BROWSE -> pickPlacedLightItem(x, y)
        ViewportControlModule.TapAction.WALK_TELEPORT -> teleportToTap(x, y)
        ViewportControlModule.TapAction.DOUBLE_TAP_FOCUS -> focusOrResetOnDoubleTap(x, y)
        ViewportControlModule.TapAction.NONE -> Unit
      }
    }
  }

  fun attachTo(surface: SurfaceView) {
    hapticView = surface
    surface.setOnTouchListener { _, event ->
      cameraRig.control.onTouchEvent(event, controlCallbacks)
    }
  }

  fun resetPointers() = cameraRig.control.resetPointers()

  fun bumpPickGeneration() {
    pickGeneration++
  }

  fun setMaterialMode(enabled: Boolean) {
    cameraRig.control.materialMode = enabled
    view.isTransparentPickingEnabled = enabled
    pickGeneration++
    sampleProvider()?.setMaterialMode(enabled)
    onRequestPickRender()
  }

  fun canDropMaterialPick(): Boolean = cameraRig.control.materialMode

  private fun computeCameraRay(
    x: Int,
    y: Int,
    viewportWidth: Int,
    viewportHeight: Int,
    model: FloatArray,
    rayOut: FloatArray,
  ) {
    val projDouble = camera.getProjectionMatrix(DoubleArray(16))
    val projFloat = FloatArray(16) { projDouble[it].toFloat() }
    val invProj = FloatArray(16)
    if (Matrix.invertM(invProj, 0, projFloat, 0)) {
      val shift = camera.getShift(DoubleArray(2))
      val scaling = camera.getScaling(DoubleArray(4))
      val sx = scaling[0].toFloat().let { if (abs(it) > 1e-5f) it else 1f }
      val sy = scaling[1].toFloat().let { if (abs(it) > 1e-5f) it else 1f }
      // Filament FCamera stores mShiftCS = shift * 2.0 and omits shift/scaling from getProjectionMatrix().
      val ndcX = (((2f * (x + 0.5f) / viewportWidth.toFloat()) - 1f) - 2f * shift[0].toFloat()) / sx
      val ndcY = ((1f - (2f * (y + 0.5f) / viewportHeight.toFloat())) - 2f * shift[1].toFloat()) / sy
      val camVec = FloatArray(4)
      Matrix.multiplyMV(camVec, 0, invProj, 0, floatArrayOf(ndcX, ndcY, 0.5f, 1f), 0)
      if (abs(camVec[3]) > 1e-6f && abs(camVec[2]) > 1e-6f) {
        val invW = 1f / camVec[3]
        val vx = camVec[0] * invW
        val vy = camVec[1] * invW
        val vz = camVec[2] * invW
        val scale = -1f / vz
        val cx = vx * scale
        val cy = vy * scale
        val cz = -1f
        for (axis in 0..2) {
          rayOut[axis] = model[axis] * cx + model[4 + axis] * cy + model[8 + axis] * cz
        }
        return
      }
    }
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    for (axis in 0..2) rayOut[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
  }

  fun pickMaterial(
    x: Int,
    y: Int,
    updateSelection: Boolean = true,
    cancelled: () -> Unit = {},
    selected: (Map<String, Any>?) -> Unit,
  ) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) {
      selected(null)
      return
    }
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val origin = floatArrayOf(model[12], model[13], model[14], 1f)
    val ray = FloatArray(4)
    computeCameraRay(x, y, viewportWidth, viewportHeight, model, ray)
    val near = camera.near
    val generation = ++pickGeneration

    asset.selectMaterialAtRayAsync(
      origin = origin,
      direction = ray,
      updateSelection = updateSelection,
      handler = pickHandler,
      isStale = { isDisposed() || !cameraRig.control.materialMode || generation != pickGeneration || sampleProvider() !== asset },
    ) { hitSelection ->
      if (isDisposed() || !cameraRig.control.materialMode || generation != pickGeneration || sampleProvider() !== asset) {
        cancelled()
        return@selectMaterialAtRayAsync
      }
      if (hitSelection != null) {
        onRequestPickRender()
        selected(hitSelection)
        return@selectMaterialAtRayAsync
      }
      // GPU fallback only when CPU triangle intersection has no hit (e.g. compressed primitives).
      view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
        if (isDisposed() || !cameraRig.control.materialMode || generation != pickGeneration || sampleProvider() !== asset) {
          cancelled()
          return@pick
        }
        val depth = if (hit.depth > 0f) near / hit.depth else Float.POSITIVE_INFINITY
        selected(asset.selectMaterial(hit.renderable, origin, ray, depth, updateSelection = updateSelection))
      }
      onRequestPickRender()
    }
  }

  fun previewMaterialAtAsync(
    x: Int,
    y: Int,
    applyPreview: (Int) -> Map<String, Any>?,
    completed: (Map<String, Any>?) -> Unit,
  ) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || !canDropMaterialPick() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) {
      completed(null)
      return
    }
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val origin = floatArrayOf(model[12], model[13], model[14], 1f)
    val ray = FloatArray(4)
    computeCameraRay(x, y, viewportWidth, viewportHeight, model, ray)
    val generation = ++pickGeneration
    asset.selectMaterialAtRayAsync(
      origin = origin,
      direction = ray,
      updateSelection = false,
      handler = pickHandler,
      isStale = { isDisposed() || !cameraRig.control.materialMode || generation != pickGeneration || sampleProvider() !== asset },
    ) { selection ->
      if (isDisposed() || !cameraRig.control.materialMode || generation != pickGeneration || sampleProvider() !== asset) {
        completed(null)
        return@selectMaterialAtRayAsync
      }
      val id = selection?.get("id") as? Int
      completed(id?.let(applyPreview))
    }
  }

  fun dropMaterialAt(
    x: Int,
    y: Int,
    applyDrop: (Int) -> Map<String, Any>?,
    completed: (Map<String, Any>?) -> Unit,
  ) {
    pickMaterial(
      x = x,
      y = y,
      updateSelection = false,
      cancelled = { completed(null) },
    ) { selection ->
      val id = selection?.get("id") as? Int
      completed(id?.let(applyDrop))
    }
  }

  private fun pickLibrarySurface(x: Int, y: Int) {
    pickLibrarySurfaceAt(x, y, requirePlaceMode = true) { hx, hy, hz ->
      onLibraryPlacePick(hx, hy, hz)
    }
  }

  fun pickLibrarySurfaceAt(
    x: Int,
    y: Int,
    requirePlaceMode: Boolean = false,
    onHit: (hx: Double, hy: Double, hz: Double) -> Unit,
  ) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) return
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(3)
    for (axis in 0..2) ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    val near = camera.near
    val generation = ++pickGeneration
    val floorY = cameraRig.sceneFloorY
    val maxReach = max(60.0, cameraRig.baseSceneDistance * 2.5)
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || (requirePlaceMode && !libraryPlaceMode) || generation != pickGeneration || sampleProvider() !== asset) return@pick
      // Library objects are floor assets, not wall/ceiling decorations. A raw Filament
      // pick returns the first visible triangle, so accepting its Y would place a sofa
      // on a facade or leave a plant floating on an occluder. Always resolve the tap to
      // the active scene floor plane; the asset library then subtracts localBaseY().
      // This also makes empty-ground taps and mesh-ground taps use exactly one rule.
      val gHit = groundRayHit(model, x.toFloat(), y.toFloat(), viewportWidth, viewportHeight, floorY, maxReach)
        ?: return@pick
      val hx = gHit.first
      val hy = floorY
      val hz = gHit.second
      hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
      onHit(hx, hy, hz)
    }
    onRequestPickRender()
  }

  private fun pickPlacedLibraryItem(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) return
    onApplyCameraNow()
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || !libraryBrowseMode || generation != pickGeneration || sampleProvider() !== asset) return@pick
      if (hit.renderable != 0 && onLibrarySelectRenderable(hit.renderable)) {
        hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
      }
    }
    onRequestPickRender()
  }

  private fun pickLightSurface(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) return
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    fun rayFor(px: Int, py: Int): FloatArray {
      val h = (2f * (px + 0.5f) - viewportWidth) / viewportHeight * fov
      val v = (viewportHeight - 2f * (py + 0.5f)) / viewportHeight * fov
      return floatArrayOf(
        model[0] * h + model[4] * v - model[8],
        model[1] * h + model[5] * v - model[9],
        model[2] * h + model[6] * v - model[10],
      )
    }
    val near = camera.near
    val generation = ++pickGeneration
    val floorY = cameraRig.sceneFloorY
    val maxReach = max(45.0, cameraRig.baseSceneDistance * 2.5)
    val dxPx = if (x + 4 < viewportWidth) 4 else -4
    val dyPx = if (y + 4 < viewportHeight) 4 else -4
    val pts = arrayOfNulls<DoubleArray>(3)
    var doneCount = 0

    fun pointFromHit(px: Int, py: Int, ray: FloatArray, renderable: Int, depthNorm: Float): DoubleArray? {
      if (renderable == 0 || depthNorm <= 0f) return null
      val depth = (near / depthNorm).toDouble()
      if (!depth.isFinite() || depth !in 0.15..maxReach) return null
      return doubleArrayOf(
        model[12] + ray[0] * depth,
        model[13] + ray[1] * depth,
        model[14] + ray[2] * depth,
      )
    }

    fun tryFinalize(centerRay: FloatArray) {
      if (doneCount < 3) return
      val c = pts[0] ?: run {
        val gHit = groundRayHit(model, x.toFloat(), y.toFloat(), viewportWidth, viewportHeight, floorY, maxReach) ?: return
        hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        onLightPlacePick(gHit.first, floorY, gHit.second, 0f, 1f, 0f)
        return
      }
      var nx = 0f
      var ny = if (centerRay[1] > 0.22f) -1f else 1f
      var nz = 0f
      val p1 = pts[1]
      val p2 = pts[2]
      if (p1 != null && p2 != null) {
        val ux = (p1[0] - c[0]).toFloat(); val uy = (p1[1] - c[1]).toFloat(); val uz = (p1[2] - c[2]).toFloat()
        val vx = (p2[0] - c[0]).toFloat(); val vy = (p2[1] - c[1]).toFloat(); val vz = (p2[2] - c[2]).toFloat()
        val uLen2 = ux * ux + uy * uy + uz * uz
        val vLen2 = vx * vx + vy * vy + vz * vz
        if (uLen2 in 1e-6f..0.25f && vLen2 in 1e-6f..0.25f) {
          var cx = uy * vz - uz * vy
          var cy = uz * vx - ux * vz
          var cz = ux * vy - uy * vx
          if (dxPx < 0) { cx = -cx; cy = -cy; cz = -cz }
          if (dyPx < 0) { cx = -cx; cy = -cy; cz = -cz }
          val cLen = kotlin.math.sqrt(cx * cx + cy * cy + cz * cz)
          if (cLen > 1e-5f) {
            cx /= cLen; cy /= cLen; cz /= cLen
            // Orient surface normal toward camera
            val toCamDot = -(cx * centerRay[0] + cy * centerRay[1] + cz * centerRay[2])
            if (toCamDot < 0f) { cx = -cx; cy = -cy; cz = -cz }
            nx = cx; ny = cy; nz = cz
          }
        }
      }
      hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
      onLightPlacePick(c[0], c[1], c[2], nx, ny, nz)
    }

    val rays = arrayOf(rayFor(x, y), rayFor(x + dxPx, y), rayFor(x, y + dyPx))
    val coords = arrayOf(x to y, (x + dxPx) to y, x to (y + dyPx))
    for (idx in 0..2) {
      val (px, py) = coords[idx]
      view.pick(px, viewportHeight - 1 - py, pickHandler) { hit ->
        if (isDisposed() || !lightPlaceMode || generation != pickGeneration || sampleProvider() !== asset) return@pick
        pts[idx] = pointFromHit(px, py, rays[idx], hit.renderable, hit.depth)
        doneCount++
        tryFinalize(rays[0])
      }
    }
    onRequestPickRender()
  }

  private fun pickPlacedLightItem(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) return
    onApplyCameraNow()
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || !lightBrowseMode || generation != pickGeneration || sampleProvider() !== asset) return@pick
      if (hit.renderable != 0 && onLightSelectRenderable(hit.renderable)) {
        hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
      }
    }
    onRequestPickRender()
  }

  /** Arms ring rotation when the gesture begins on the selected Jupiter-style belt. */
  private fun requestLibraryRingPick(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) return
    onApplyCameraNow()
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || !libraryMoveMode || generation != pickGeneration || sampleProvider() !== asset) return@pick
      cameraRig.control.libraryRingRotateMode = hit.renderable != 0 && onLibraryRingHit(hit.renderable)
    }
    onRequestPickRender()
  }

  private fun groundRayHit(
    model: FloatArray,
    screenX: Float,
    screenY: Float,
    viewportWidth: Int,
    viewportHeight: Int,
    planeY: Double,
    maxDist: Double,
  ): Pair<Double, Double>? {
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (screenX + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (screenY + 0.5f)) / viewportHeight * fov
    val rx = model[0] * horizontal + model[4] * vertical - model[8]
    val ry = model[1] * horizontal + model[5] * vertical - model[9]
    val rz = model[2] * horizontal + model[6] * vertical - model[10]
    if (ry >= -0.02f) return null
    val t = (planeY - model[13].toDouble()) / ry.toDouble()
    if (!t.isFinite() || t < 0.2 || t > maxDist) return null
    return (model[12] + rx * t) to (model[14] + rz * t)
  }

  private fun teleportToTap(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val cur = cameraRig.walking ?: return
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() ||
      x !in 0 until viewportWidth || y !in 0 until viewportHeight
    ) {
      return
    }
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(3)
    for (axis in 0..2) {
      ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    }
    val near = camera.near
    val generation = ++pickGeneration
    val floorY = cameraRig.sceneFloorY
    val baseDist = cameraRig.baseSceneDistance
    val maxReach = max(35.0, baseDist * 1.65)
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || cameraRig.walking == null || cameraRig.control.materialMode ||
        generation != pickGeneration || sampleProvider() !== asset
      ) {
        return@pick
      }
      var hx: Double
      var hy: Double
      var hz: Double
      val validMeshHit = hit.renderable != 0 && hit.depth > 0f
      if (validMeshHit) {
        val depth = (near / hit.depth).toDouble()
        if (!depth.isFinite() || depth < 0.35 || depth > maxReach) return@pick
        hx = model[12] + ray[0] * depth
        hy = model[13] + ray[1] * depth
        hz = model[14] + ray[2] * depth
        // Ignore taps high on walls/ceilings/roofs.
        if (hy > cur.y + 0.55) return@pick
        // If user tapped a vertical exterior wall near eye height, step back slightly toward camera
        // so they land cleanly in front of the facade instead of clipping inside the wall.
        if (isExterior && cameraRig.walkNavigator == null && hy > floorY + 0.40) {
          val dx = model[12] - hx
          val dz = model[14] - hz
          val dLen = hypot(dx, dz)
          if (dLen > 0.8) {
            val pull = min(1.35, dLen * 0.35)
            hx += (dx / dLen) * pull
            hz += (dz / dLen) * pull
          }
          hy = floorY
        }
      } else {
        // Fallback: intersect mathematical ground plane so tapping empty ground always works.
        val groundHit = groundRayHit(model, x.toFloat(), y.toFloat(), viewportWidth, viewportHeight, floorY, maxReach)
          ?: return@pick
        hx = groundHit.first
        hy = floorY
        hz = groundHit.second
      }

      val nav = if (cameraRig.walking != null) cameraRig.walkNavigator else null
      val bc = cameraRig.movedBuildingCenter()
      val (tx, tz) = if (nav != null) {
        nav.resolveMove(cur.x, cur.z, hx, hz)
      } else {
        val range = max(45.0, baseDist * 1.6)
        hx.coerceIn(bc[0] - range, bc[0] + range) to
          hz.coerceIn(bc[2] - range, bc[2] + range)
      }
      val ty = if (isExterior && nav == null) {
        max(floorY + WALK_EYE_HEIGHT, hy + WALK_EYE_HEIGHT)
      } else {
        cur.y
      }
      val markerY = if (isExterior && nav == null) {
        max(floorY, hy)
      } else {
        floorY
      }
      val stepDist = hypot(tx - cur.x, tz - cur.z)
      if (stepDist < 0.25) return@pick
      val markerRadius = if (isExterior) {
        (baseDist * 0.042).coerceIn(0.62, 1.55)
      } else {
        (baseDist * 0.16).coerceIn(0.42, 0.82)
      }
      hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
      onTeleportRequested(tx, markerY, tz, markerRadius)
      val glideNs = ((stepDist / max(3.6, baseDist * 0.14)) * 780_000_000.0)
        .coerceIn(480_000_000.0, 1_120_000_000.0)
      cameraRig.beginFlight(
        listOf(cur.copy(x = tx, y = ty, z = tz, walk = cameraRig.walking != null)),
        glideNs,
        isTeleport = true,
      )
    }
    onRequestPickRender()
  }

  private fun focusOrResetOnDoubleTap(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) {
      return
    }
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(3)
    for (axis in 0..2) {
      ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    }
    val near = camera.near
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || cameraRig.control.materialMode || cameraRig.walking != null ||
        generation != pickGeneration || sampleProvider() !== asset
      ) {
        return@pick
      }
      val maxReach = max(120.0, cameraRig.baseSceneDistance * 4.0)
      val depth = if (hit.renderable != 0 && hit.depth > 0f) (near / hit.depth).toDouble() else Double.NaN
      if (depth.isFinite() && depth in 0.2..maxReach) {
        val hx = model[12] + ray[0] * depth
        val hy = model[13] + ray[1] * depth
        val hz = model[14] + ray[2] * depth
        cameraRig.focusOnWorldPoint(hx, hy, hz)
      } else {
        cameraRig.flyToOverview()
      }
    }
    onRequestPickRender()
  }
}
