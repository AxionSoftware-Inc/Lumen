package com.example.viewer_flutter.renderer.viewport

import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.environment.WindController
import com.example.viewer_flutter.renderer.export.VisualizationMediaExporter
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.library.VisualizationAssetLibrary
import com.example.viewer_flutter.renderer.lighting.SceneLightingDirector
import com.example.viewer_flutter.renderer.materials.MaterialFinish
import com.google.android.filament.Camera
import com.google.android.filament.Renderer
import com.google.android.filament.View
import com.google.android.filament.Viewport
import io.flutter.plugin.common.BinaryMessenger
import kotlin.math.cos
import kotlin.math.sin

/**
 * Wires the four narrow channel bridge Host adapters for [VisualizationSampleView]
 * so the composition root remains concise and easy to read.
 */
internal fun buildViewportChannelBridge(
  messenger: BinaryMessenger?,
  platformViewId: Int,
  isExterior: Boolean,
  isDisposed: () -> Boolean,
  isExporting: () -> Boolean,
  hasSwapChain: () -> Boolean,
  viewportSize: () -> Pair<Int, Int>,
  sampleProvider: () -> TexturedGltfAsset?,
  environmentCoordinator: SceneEnvironmentCoordinator,
  frameScheduler: ViewportFrameScheduler,
  modelTransformStore: ModelTransformStore,
  lightingDirector: () -> SceneLightingDirector,
  cameraRig: () -> VisualizationCameraRig,
  touchController: () -> VisualizationViewportTouchController,
  assetLibrary: () -> VisualizationAssetLibrary,
  mediaExporter: () -> VisualizationMediaExporter?,
  renderer: Renderer,
  camera: Camera,
  view: View,
  onApplyMaterialChange: (Int, String?, MaterialFinish?) -> Map<String, Any>?,
  onPreviewMaterialChange: (Int, String?) -> Map<String, Any>?,
  onCancelMaterialPreview: () -> Unit,
  onCreateCustomMaterial: (String, Int, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) -> Map<String, Any>?,
  onSetHdri: (String) -> Boolean,
  onApplyModelTransform: (Float, Float, Float, Float) -> Unit,
  onSetModelTransform: (Float, Float, Float, Float, Boolean) -> Map<String, Any>,
  onAfterModelTransformChange: () -> Unit,
  onCaptureStudioPhoto: ((Result<Map<String, Any>>) -> Unit) -> Unit,
  onSetLibraryPlaceMode: (String?, Boolean, Boolean, Boolean) -> Unit,
  onPublishLibraryState: (Map<String, Any?>) -> Unit,
  onSetLightPlaceMode: (String?, Boolean) -> Unit,
): VisualizationChannelBridge {
  val lightingHost = object : LightingChannelBridge.Host {
    override val isDisposed: Boolean get() = isDisposed()
    override val isExporting: Boolean get() = isExporting()
    override val lightingDirector: SceneLightingDirector get() = lightingDirector()
    override val exteriorEnvironment: VisualizationEnvironment? get() = environmentCoordinator.exteriorEnvironment
    override val waterReflection: VisualizationWaterReflection? get() = environmentCoordinator.waterReflection
    override val windController: WindController get() = environmentCoordinator.windController
    override val cameraRig: VisualizationCameraRig get() = cameraRig()
    override val touchController: VisualizationViewportTouchController get() = touchController()
    override fun onClayToggled(enabled: Boolean) = frameScheduler.onClayToggled()
    override fun onSettleAndRender(frames: Int) {
      frameScheduler.setSettleFrames(frames)
      frameScheduler.requestRender()
    }
    override fun onRequestRender() = frameScheduler.requestRender()
    override fun setHdri(id: String): Boolean = onSetHdri(id)
    override fun setBackgroundCityEnabled(enabled: Boolean) {
      environmentCoordinator.setBackgroundCityEnabled(enabled, isDisposed()) {
        lightingDirector().syncBackgroundCity(it)
      }
    }
    override fun configureBackgroundCity(heightScale: Float, roadsEnabled: Boolean, streetLightIntensity: Float) {
      environmentCoordinator.configureBackgroundCity(heightScale, roadsEnabled, streetLightIntensity)
    }
    override fun setLightPlaceMode(category: String?, browseMode: Boolean) = onSetLightPlaceMode(category, browseMode)
    override fun setLandscapeZoneMode(mode: String?, width: Float?, grassDensity: Float?, treeDensity: Float?) {
      // Landscape painting is exterior-only; the touch flag is still reset by
      // the channel so switching tools can never leave a hidden draw mode armed.
      cameraRig().control.landscapePathMode = mode != null
      environmentCoordinator.exteriorEnvironment?.setLandscapeZoneMode(mode, width, grassDensity, treeDensity)
      frameScheduler.requestRender()
    }
    override fun clearLandscapeZone() {
      cameraRig().control.landscapePathMode = false
      environmentCoordinator.exteriorEnvironment?.clearLandscapeZone()
      frameScheduler.requestRender()
    }
    override fun addInteriorLightAtCamera(category: String): Map<String, Any?> {
      val pose = cameraRig().currentPose()
      val ceilingY = lightingDirector().resolvedInteriorCeilingY
      val floorY = lightingDirector().resolvedInteriorFloorY
      val fx = pose.x.toFloat() - cos(pose.yaw).toFloat() * 1.4f
      val fz = pose.z.toFloat() - sin(pose.yaw).toFloat() * 1.4f
      val (py, ny) = when (category) {
        "floor_lamp", "table_lamp" -> floorY to 1f
        "sconce" -> (floorY + (ceilingY - floorY) * 0.62f) to 0f
        else -> (ceilingY - 0.04f) to -1f
      }
      val nx = if (category == "sconce") cos(pose.yaw).toFloat() else 0f
      val nz = if (category == "sconce") sin(pose.yaw).toFloat() else 0f
      return lightingDirector().artificialLights.placeAtSurface(category, fx, py, fz, nx, ny, nz)
    }
  }

  val materialHost = object : MaterialChannelBridge.Host {
    override val isDisposed: Boolean get() = isDisposed()
    override val isExporting: Boolean get() = isExporting()
    override val viewportWidth: Int get() = viewportSize().first
    override val viewportHeight: Int get() = viewportSize().second
    override val touchController: VisualizationViewportTouchController get() = touchController()
    override fun applyMaterialChange(id: Int, preset: String?, finish: MaterialFinish?): Map<String, Any>? =
      onApplyMaterialChange(id, preset, finish)
    override fun previewMaterialChange(id: Int, preset: String?): Map<String, Any>? =
      onPreviewMaterialChange(id, preset)
    override fun cancelMaterialPreview() = onCancelMaterialPreview()
    override fun createCustomMaterial(
      name: String,
      swatch: Int,
      metallic: Float,
      roughness: Float,
      reflectance: Float,
      clearCoat: Float,
      emission: Float,
      pattern: Float,
      profile: Float,
      variation: Float,
      wear: Float,
      dirt: Float,
    ): Map<String, Any>? = onCreateCustomMaterial(
      name, swatch, metallic, roughness, reflectance, clearCoat, emission,
      pattern, profile, variation, wear, dirt,
    )
  }

  val navigationHost = object : NavigationChannelBridge.Host {
    override val isDisposed: Boolean get() = isDisposed()
    override val isExporting: Boolean get() = isExporting()
    override val hasSwapChain: Boolean get() = hasSwapChain()
    override val sample: TexturedGltfAsset? get() = sampleProvider()
    override val exteriorEnvironment: VisualizationEnvironment? get() = environmentCoordinator.exteriorEnvironment
    override val waterReflection: VisualizationWaterReflection? get() = environmentCoordinator.waterReflection
    override val mediaExporter: VisualizationMediaExporter? get() = mediaExporter()
    override val cameraRig: VisualizationCameraRig get() = cameraRig()
    override val touchController: VisualizationViewportTouchController get() = touchController()
    override fun refreshExportReflection(width: Int, height: Int) {
      environmentCoordinator.refreshExportReflection(renderer, camera, sampleProvider(), width, height)
    }
    override fun onJoystickChanged(moving: Boolean) {
      frameScheduler.onJoystickChanged(moving, cameraRig().walking != null)
    }
    override fun onSettleAndRender(frames: Int) {
      frameScheduler.setSettleFrames(frames)
      frameScheduler.requestRender()
    }
    override fun onApplyMotionQuality() = frameScheduler.applyMotionQuality()
    override fun onRestoreViewportAfterExport() {
      val (vw, vh) = viewportSize()
      lightingDirector().setStudioExportMode(false, isPhoto = false)
      assetLibrary().setStudioExportMode(false)
      view.renderQuality = View.RenderQuality().apply { hdrColorBuffer = View.QualityLevel.HIGH }
      view.viewport = Viewport(0, 0, vw, vh)
      frameScheduler.applyMotionQuality()
      environmentCoordinator.invalidateWaterReflection()
      frameScheduler.requestRender()
    }
    override fun onRequestRender() = frameScheduler.requestRender()
    override fun getModelTransform(): Map<String, Any> = modelTransformStore.toMap()
    override fun setModelTransform(x: Float, y: Float, z: Float, rotYDeg: Float, persist: Boolean): Map<String, Any> =
      onSetModelTransform(x, y, z, rotYDeg, persist)
    override fun resetModelTransform(): Map<String, Any> {
      val result = modelTransformStore.reset(onApplyModelTransform)
      onAfterModelTransformChange()
      return result
    }
    override fun snapModelToGround(): Map<String, Any> {
      val result = modelTransformStore.snapToGround(onApplyModelTransform)
      onAfterModelTransformChange()
      return result
    }
    override fun captureStudioPhoto(onComplete: (Result<Map<String, Any>>) -> Unit) =
      onCaptureStudioPhoto(onComplete)
  }

  val libraryHost = object : LibraryChannelBridge.Host {
    override val isDisposed: Boolean get() = isDisposed()
    override val isExporting: Boolean get() = isExporting()
    override val assetLibrary: VisualizationAssetLibrary get() = assetLibrary()
    override fun onSettleAndRender(frames: Int) {
      frameScheduler.setSettleFrames(frames)
      frameScheduler.requestRender()
    }
    override fun onRequestRender() = frameScheduler.requestRender()
    override fun setActiveLibraryPlaceAsset(assetId: String?, multiStamp: Boolean, browseMode: Boolean, moveSelected: Boolean) =
      onSetLibraryPlaceMode(assetId, multiStamp, browseMode, moveSelected)
    override fun placeLibraryAssetAtCameraTarget(assetId: String): Map<String, Any?>? {
      val rig = cameraRig()
      val pose = rig.currentPose()
      val dist = if (!isExterior || rig.walking != null) 2.2f else 3.8f
      val tx = pose.x.toFloat() - cos(pose.yaw).toFloat() * dist
      val tz = pose.z.toFloat() - sin(pose.yaw).toFloat() * dist
      return assetLibrary().placeAt(assetId, tx, rig.sceneFloorY.toFloat(), tz, rotYDeg = Math.toDegrees(pose.yaw).toFloat())
    }
    override fun dropLibraryAssetAt(assetId: String, nx: Float, ny: Float) {
      val (vw, vh) = viewportSize()
      val px = (nx * vw).toInt().coerceIn(0, (vw - 1).coerceAtLeast(0))
      val py = (ny * vh).toInt().coerceIn(0, (vh - 1).coerceAtLeast(0))
      touchController().pickLibrarySurfaceAt(px, py, requirePlaceMode = false) { hx, hy, hz ->
        val yaw = Math.toDegrees(cameraRig().orbit.yaw).toFloat()
        val snap = assetLibrary().placeAt(assetId, hx.toFloat(), hy.toFloat(), hz.toFloat(), rotYDeg = yaw)
        frameScheduler.ensureMinSettleFrames(4)
        frameScheduler.requestRender()
        if (snap != null) onPublishLibraryState(snap)
      }
    }
    override fun placeLibraryBulkTest(assetId: String, count: Int): Map<String, Any?>? {
      val rig = cameraRig()
      val pose = rig.currentPose()
      val cx = pose.x.toFloat() - cos(pose.yaw).toFloat() * 12f
      val cz = pose.z.toFloat() - sin(pose.yaw).toFloat() * 12f
      return assetLibrary().placeBulkTest(assetId, count, cx, rig.sceneFloorY.toFloat(), cz)
    }
    override fun placeLibraryUniqueStressTest(count: Int): Map<String, Any?> {
      val rig = cameraRig()
      val pose = rig.currentPose()
      val cx = pose.x.toFloat() - cos(pose.yaw).toFloat() * 22f
      val cz = pose.z.toFloat() - sin(pose.yaw).toFloat() * 22f
      return assetLibrary().placeUniqueStressTest(count, cx, rig.sceneFloorY.toFloat(), cz)
    }
    override fun placeLibraryDiverseShowcase(): Map<String, Any?> {
      val rig = cameraRig()
      val pose = rig.currentPose()
      val cy = rig.sceneFloorY.toFloat()
      val rawBounds = environmentCoordinator.rawSceneBounds
      val rawHalf = rawBounds?.halfExtent
      val (anchorX, anchorZ) = if (isExterior && rawHalf != null) {
        val rawCenter = rawBounds.center
        (rawCenter[0] - rawHalf[0] - 4.2f) to (rawCenter[2] + 0.5f)
      } else {
        (pose.x.toFloat() - cos(pose.yaw).toFloat() * 2.8f) to (pose.z.toFloat() - sin(pose.yaw).toFloat() * 2.8f)
      }
      return assetLibrary().placeDiverseShowcase(anchorX, cy, anchorZ, isExterior = isExterior)
    }
  }

  return VisualizationChannelBridge(messenger, platformViewId, lightingHost, materialHost, navigationHost, libraryHost)
}
