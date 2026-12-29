package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.view.Surface
import android.view.SurfaceView
import android.view.View as AndroidView
import android.widget.FrameLayout
import com.example.viewer_flutter.renderer.contracts.PROCEDURAL_SKY_LAYER
import com.example.viewer_flutter.renderer.contracts.WATER_LAYER
import com.example.viewer_flutter.renderer.export.VisualizationMediaExporter
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.library.VisualizationAssetLibrary
import com.example.viewer_flutter.renderer.lighting.SceneLightingDirector
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.MaterialFinish
import com.example.viewer_flutter.renderer.shadows.InteriorEnclosureEstimator
import com.google.android.filament.Camera
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Filament
import com.google.android.filament.Renderer
import com.google.android.filament.Scene
import com.google.android.filament.SwapChain
import com.google.android.filament.View
import com.google.android.filament.Viewport
import com.google.android.filament.android.UiHelper
import com.google.android.filament.utils.Utils
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

internal class VisualizationSampleFactory(
  private val messenger: BinaryMessenger? = null,
) : PlatformViewFactory(io.flutter.plugin.common.StandardMessageCodec.INSTANCE) {
  override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
    val map = args as? Map<*, *>
    val requestedSceneId = map?.get("scene") as? String
    val sceneId = requestedSceneId ?: "interyer1"
    val assetPath = (map?.get("assetPath") as? String)
      ?: if (requestedSceneId == null) "assets/visualization/interyer1.lumenpkg" else null
    return VisualizationSampleView(
      context = context,
      messenger = messenger,
      platformViewId = viewId,
      sceneId = sceneId,
      assetPath = assetPath,
      filePath = map?.get("filePath") as? String,
      projectKey = map?.get("projectKey") as? String,
      isExterior = map?.get("isExterior") as? Boolean ?: false,
      orbitMode = map?.get("orbitMode") as? String,
      orbitSensitivity = (map?.get("orbitSensitivity") as? Number)?.toDouble(),
      invertZoom = map?.get("invertZoom") as? Boolean ?: false,
      invertHorizontalOrbit = map?.get("invertHorizontalOrbit") as? Boolean ?: false,
      cameraFov = (map?.get("cameraFov") as? Number)?.toDouble(),
    )
  }
}

/**
 * Filament platform view composition root wiring [SceneLifecycle],
 * [ViewportFrameScheduler], [SceneEnvironmentCoordinator], [ModelTransformStore],
 * [VisualizationLoadingOverlay], lighting, camera, touch, library, and channel bridges.
 */
internal class VisualizationSampleView(
  private val context: Context,
  messenger: BinaryMessenger? = null,
  platformViewId: Int = 0,
  private val sceneId: String,
  private val assetPath: String? = null,
  private val filePath: String? = null,
  private val projectKey: String? = null,
  private val isExterior: Boolean = false,
  private val orbitMode: String? = null,
  private val orbitSensitivity: Double? = null,
  private val invertZoom: Boolean = false,
  private val invertHorizontalOrbit: Boolean = false,
  private val cameraFov: Double? = null,
) : PlatformView, UiHelper.RendererCallback {
  private val container = FrameLayout(context)
  private val surface = SurfaceView(context)
  private val loadingOverlay: VisualizationLoadingOverlay
  private val ui = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)

  private val engine: Engine
  private val renderer: Renderer
  private val scene: Scene
  private val view: View
  private val cameraEntity: Int
  private val camera: Camera

  private var swapChain: SwapChain? = null
  private var sample: TexturedGltfAsset? = null
  private var mediaExporter: VisualizationMediaExporter? = null
  private val teleportMarker by lazy { VisualizationTeleportMarker(engine, scene) }
  private val modelTransformStore = ModelTransformStore(
    context = context,
    transformKey = projectKey?.let { "lumen-xform:$it" } ?: filePath?.let { "lumen-xform:$it" } ?: "lumen-xform:${assetPath ?: sceneId}",
  )
  private val environmentCoordinator: SceneEnvironmentCoordinator
  private val frameScheduler: ViewportFrameScheduler
  private val sceneLifecycle: SceneLifecycle

  private var pendingLibraryPlaceAssetId: String? = null
  private var pendingLibraryMultiStamp: Boolean = false
  private var pendingLightPlaceCategory: String? = null
  private val enclosureEstimator = InteriorEnclosureEstimator()
  private val assetLibrary by lazy {
    VisualizationAssetLibrary(context, engine, scene, "lumen-lib:${projectKey ?: filePath ?: assetPath ?: sceneId}").apply {
      onLightingPlacementsChanged = { lamps ->
        if (!isExterior) lightingDirector.artificialLights.syncLibraryLamps(lamps)
      }
    }
  }

  private val isCity = isExterior && filePath == null &&
    (sceneId == "city" || assetPath?.endsWith("/city.glb", ignoreCase = true) == true)

  private var isDisposed = false
  private var viewportWidth = 1
  private var viewportHeight = 1
  private var photoExportInProgress = false
  private var photoWarmupFrames = 0
  private var pendingPhotoCallback: ((Result<Map<String, Any>>) -> Unit)? = null

  private val isExporting: Boolean get() = mediaExporter?.isExporting == true
  private val hasSwapChain: Boolean get() = swapChain != null

  private val lightingDirector: SceneLightingDirector by lazy {
    SceneLightingDirector(
      context = context,
      engine = engine,
      scene = scene,
      view = view,
      camera = camera,
      sceneKey = projectKey ?: filePath ?: assetPath ?: sceneId,
      isExterior = isExterior,
      isCity = isCity,
      requestRender = { frameScheduler.requestRender() },
      setSettleFrames = { frameScheduler.setSettleFrames(it) },
      sampleProvider = { sample },
      exteriorEnvironmentProvider = { environmentCoordinator.exteriorEnvironment },
      backgroundCityProvider = { environmentCoordinator.backgroundCity },
      waterReflectionProvider = { environmentCoordinator.waterReflection },
      baseSceneDistanceProvider = { cameraRig.baseSceneDistance },
      isInteractingOrPresenting = { frameScheduler.interactionResolution || cameraRig.isAnimating },
      onInteriorLightsChanged = { state -> if (!isDisposed) channelBridge.publishInteriorLightsState(state) },
    )
  }

  private val cameraRig: VisualizationCameraRig by lazy {
    VisualizationCameraRig(
      context = context,
      camera = camera,
      isExterior = isExterior,
      onCameraInvalidated = { touchController.bumpPickGeneration(); frameScheduler.requestRender() },
      onNavigationStateChanged = { walk, flying -> channelBridge.publishNavigation(walk, flying) },
      onFlightEndedRestoreSsr = { lightingDirector.setScreenSpaceReflections(true) },
      onCancelInteractionResolution = { frameScheduler.setInteractionResolution(false) },
      onTeleportFinished = { teleportMarker.beginFadeOut() },
    )
  }

  private val touchController: VisualizationViewportTouchController by lazy {
    VisualizationViewportTouchController(
      context = context,
      view = view,
      camera = camera,
      cameraRig = cameraRig,
      isExterior = isExterior,
      isDisposed = { isDisposed },
      isExporting = { isExporting },
      hasSwapChain = { hasSwapChain },
      sampleProvider = { sample },
      viewportSizeProvider = { viewportWidth to viewportHeight },
      onTouchDown = { frameScheduler.onTouchDown() },
      onPresentationCancelled = { frameScheduler.applyMotionQuality(); channelBridge.publishPresentation(false) },
      onInteractionChange = { frameScheduler.setInteractionResolution(it) },
      onScheduleSettle = { frameScheduler.scheduleSettle() },
      onCancelSettle = { frameScheduler.cancelSettle() },
      onApplyCameraNow = ::applyCamera,
      onRequestPickRender = { frameScheduler.ensureMinSettleFrames(3); frameScheduler.requestRender() },
      onMaterialPicked = { selection -> frameScheduler.ensureMinSettleFrames(3); frameScheduler.requestRender(); channelBridge.publishMaterialSelection(selection) },
      onTeleportRequested = { tx, my, tz, radius -> teleportMarker.show(tx, my, tz, radius); frameScheduler.requestRender() },
      onModelDragDelta = { dx, dz ->
        modelTransformStore.applyDragDelta(dx, dz, ::applyModelTransform)
        afterModelTransformChange()
      },
      onModelDragFinished = {
        modelTransformStore.persist()
        channelBridge.publishModelTransform(modelTransformStore.toMap())
        frameScheduler.ensureMinSettleFrames(4)
        frameScheduler.requestRender()
      },
      onLibraryPlacePick = { hx, hy, hz ->
        val id = pendingLibraryPlaceAssetId ?: return@VisualizationViewportTouchController
        val snap = assetLibrary.placeAt(id, hx.toFloat(), hy.toFloat(), hz.toFloat(), rotYDeg = Math.toDegrees(cameraRig.orbit.yaw).toFloat())
        if (!pendingLibraryMultiStamp) {
          pendingLibraryPlaceAssetId = null
          touchController.libraryPlaceMode = false
        }
        frameScheduler.ensureMinSettleFrames(4)
        frameScheduler.requestRender()
        if (snap != null) channelBridge.publishLibraryState(snap)
      },
      onLibrarySelectRenderable = { renderable ->
        val picked = assetLibrary.selectByRenderable(renderable) != null
        frameScheduler.requestRender()
        if (picked) channelBridge.publishLibraryState(assetLibrary.getStateSnapshot())
        picked
      },
      onLibraryRingHit = { renderable ->
        assetLibrary.isSelectionRingRenderable(renderable) || !assetLibrary.isSelectedAssetRenderable(renderable)
      },
      onLibraryDragDelta = { dx, dz -> assetLibrary.dragSelectedDelta(dx, dz); frameScheduler.requestRender() },
      onLibraryRotateDelta = { degrees -> assetLibrary.rotateSelectedDelta(degrees); frameScheduler.requestRender() },
      onLibraryDragFinished = {
        assetLibrary.commitDragTransform()
        channelBridge.publishLibraryState(assetLibrary.getStateSnapshot())
        frameScheduler.ensureMinSettleFrames(4)
        frameScheduler.requestRender()
      },
      onLightPlacePick = { hx, hy, hz, nx, ny, nz ->
        val cat = pendingLightPlaceCategory ?: return@VisualizationViewportTouchController
        val snap = lightingDirector.artificialLights.placeAtSurface(cat, hx.toFloat(), hy.toFloat(), hz.toFloat(), nx, ny, nz)
        frameScheduler.ensureMinSettleFrames(4)
        frameScheduler.requestRender()
        channelBridge.publishInteriorLightsState(snap)
      },
      onLightSelectRenderable = { renderable ->
        val picked = lightingDirector.artificialLights.selectByRenderable(renderable)
        frameScheduler.requestRender()
        if (picked) channelBridge.publishInteriorLightsState(lightingDirector.artificialLights.getSnapshot())
        picked
      },
      onLandscapePathPoint = { x, z ->
        environmentCoordinator.exteriorEnvironment?.appendLandscapeZonePoint(x, z)
        frameScheduler.ensureMinSettleFrames(2)
        frameScheduler.requestRender()
      },
      onLandscapePathFinished = {
        frameScheduler.ensureMinSettleFrames(4)
        frameScheduler.requestRender()
      },
    )
  }

  private val channelBridge: VisualizationChannelBridge

  init {
    container.addView(surface, FrameLayout.LayoutParams(-1, -1))
    loadingOverlay = VisualizationLoadingOverlay(context, container)
    Filament.init()
    Utils.init()
    engine = Engine.create(Engine.Backend.OPENGL)
    engine.setAutomaticInstancingEnabled(true)
    renderer = engine.createRenderer()
    scene = engine.createScene()
    view = engine.createView()
    cameraEntity = EntityManager.get().create()
    camera = engine.createCamera(cameraEntity)
    camera.setExposure(16f, 1f / 125f, 100f)
    view.scene = scene
    view.camera = camera

    environmentCoordinator = SceneEnvironmentCoordinator(engine, scene, isExterior)
    frameScheduler = ViewportFrameScheduler(
      context = context,
      hostView = container,
      filamentView = view,
      isExterior = isExterior,
      isDisposed = { isDisposed },
      isExportBlocked = { photoExportInProgress || isExporting },
      isCameraAnimating = { cameraRig.isAnimating },
      onInvalidateWaterReflection = { environmentCoordinator.invalidateWaterReflection() },
      onUpdateInteractiveEffects = { lightingDirector.updateInteractiveEffects() },
      onFrame = ::renderFrame,
    )
    frameScheduler.initDisplayInfo(renderer)
    renderer.frameRateOptions = Renderer.FrameRateOptions().apply { interval = 1f; headRoomRatio = 0.12f; scaleRate = 0.45f; history = 4 }
    renderer.clearOptions = Renderer.ClearOptions().apply { clear = true; clearColor = doubleArrayOf(0.0, 0.0, 0.0, 0.0) }

    configureInitialView()
    mediaExporter = VisualizationMediaExporter(context, engine, renderer, view) { active ->
      lightingDirector.setStudioExportMode(active, isPhoto = false)
      assetLibrary.setStudioExportMode(active)
      assetLibrary.updateCamera(cameraRig.currentPose(), moving = false)
      if (active) {
        view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
          enabled = true; feedback = 0.08f; filterWidth = 1.0f
          boxClipping = View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE; preventFlickering = true; useYCoCg = true
        }
      } else {
        frameScheduler.applyMotionQuality()
      }
    }

    lightingDirector.initializeView()
    cameraRig.updateOrbitPreferences(orbitMode, orbitSensitivity, invertZoom, invertHorizontalOrbit, cameraFov)
    LumenMaterialCache.init(context)

    sceneLifecycle = SceneLifecycle(
      context = context, engine = engine, scene = scene, sceneId = sceneId,
      assetPath = assetPath, filePath = filePath, projectKey = projectKey,
      isExterior = isExterior, isCity = isCity, postToUi = { container.post(it) },
      isDisposed = { isDisposed }, onBannerUpdate = loadingOverlay::update, onBannerHide = loadingOverlay::hide,
      onSampleChanged = { sample = it }, lightingDirector = { lightingDirector }, cameraRig = { cameraRig },
      environmentCoordinator = environmentCoordinator, modelTransformStore = modelTransformStore,
      assetLibrary = { assetLibrary }, frameScheduler = { frameScheduler },
      applyModelTransform = ::setModelTransform, onLibraryStateReady = { channelBridge.publishLibraryState(it) },
    )
    channelBridge = buildViewportChannelBridge(
      messenger = messenger, platformViewId = platformViewId, isExterior = isExterior,
      isDisposed = { isDisposed }, isExporting = { isExporting }, hasSwapChain = { hasSwapChain },
      viewportSize = { viewportWidth to viewportHeight }, sampleProvider = { sample },
      environmentCoordinator = environmentCoordinator, frameScheduler = frameScheduler,
      modelTransformStore = modelTransformStore, lightingDirector = { lightingDirector },
      cameraRig = { cameraRig }, touchController = { touchController },
      assetLibrary = { assetLibrary }, mediaExporter = { mediaExporter },
      renderer = renderer, camera = camera, view = view,
      onApplyMaterialChange = ::applyMaterialChange,
      onPreviewMaterialChange = ::previewMaterialChange,
      onCancelMaterialPreview = ::cancelMaterialPreview,
      onCreateCustomMaterial = ::createCustomMaterial,
      onSetHdri = ::setHdri,
      onApplyModelTransform = ::applyModelTransform,
      onSetModelTransform = ::setModelTransform, onAfterModelTransformChange = ::afterModelTransformChange,
      onCaptureStudioPhoto = ::captureStudioPhoto,
      onSetLibraryPlaceMode = { assetId, multiStamp, browseMode, moveSelected ->
        pendingLibraryPlaceAssetId = assetId
        pendingLibraryMultiStamp = multiStamp
        touchController.libraryPlaceMode = assetId != null
        touchController.libraryBrowseMode = browseMode
        touchController.libraryMoveMode = moveSelected
        touchController.resetPointers()
      },
      onPublishLibraryState = { channelBridge.publishLibraryState(it) },
      onSetLightPlaceMode = { category, browseMode ->
        pendingLightPlaceCategory = category
        touchController.lightPlaceMode = category != null
        touchController.lightBrowseMode = browseMode
        touchController.resetPointers()
        lightingDirector.artificialLights.setPlaceCategory(category)
      },
    )
    sceneLifecycle.startInitialLoad()
    touchController.attachTo(surface)
    ui.renderCallback = this
    ui.attachTo(surface)
    frameScheduler.requestRender()
  }

  private fun configureInitialView() {
    view.setVisibleLayers(WATER_LAYER or PROCEDURAL_SKY_LAYER, WATER_LAYER or PROCEDURAL_SKY_LAYER)
    view.setScreenSpaceRefractionEnabled(false)
    view.dithering = View.Dithering.TEMPORAL
    view.renderQuality = View.RenderQuality().apply { hdrColorBuffer = View.QualityLevel.HIGH }
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
      enabled = true; homogeneousScaling = true
      minScale = if (isExterior) 0.55f else 0.60f
      maxScale = if (isExterior) 1.0f else 0.60f
      sharpness = if (isExterior) 0.55f else 0.65f; quality = View.QualityLevel.MEDIUM
    }
    view.antiAliasing = View.AntiAliasing.NONE
    view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true; feedback = 0.34f; filterWidth = 1.15f
      boxClipping = View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE; preventFlickering = true; useYCoCg = true
    }
    view.multiSampleAntiAliasingOptions = View.MultiSampleAntiAliasingOptions().apply { enabled = false }
  }

  private fun applyModelTransform(x: Float, y: Float, z: Float, rotYDeg: Float) {
    sample?.setUserTransform(x, y, z, rotYDeg)
    environmentCoordinator.setModelCutoutOffset(x, z)
    cameraRig.updateModelOffset(x.toDouble(), y.toDouble(), z.toDouble())
  }

  private fun afterModelTransformChange() {
    environmentCoordinator.invalidateWaterReflection()
    frameScheduler.ensureMinSettleFrames(2)
    frameScheduler.requestRender()
  }

  private fun setModelTransform(x: Float, y: Float, z: Float, rotYDeg: Float, persist: Boolean): Map<String, Any> =
    modelTransformStore.setTransform(x, y, z, rotYDeg, persist, ::applyModelTransform).also { afterModelTransformChange() }

  private fun applyMaterialChange(id: Int, preset: String?, finish: MaterialFinish?): Map<String, Any>? {
    val asset = sample ?: return null
    val applied = asset.applyMaterial(id, preset, finish) ?: return null
    if (finish == null) {
      environmentCoordinator.updateWaterReflection(asset)
      lightingDirector.onMaterialChanged(asset)
    }
    frameScheduler.setSettleFrames(2)
    frameScheduler.requestRender()
    return applied
  }

  private fun previewMaterialChange(id: Int, preset: String?): Map<String, Any>? {
    val asset = sample ?: return null
    val preview = preset?.let { asset.previewMaterial(id, it) } ?: return null
    frameScheduler.ensureMinSettleFrames(2)
    frameScheduler.requestRender()
    return preview
  }

  private fun cancelMaterialPreview() {
    sample?.cancelMaterialPreview()
    frameScheduler.ensureMinSettleFrames(2)
    frameScheduler.requestRender()
  }

  private fun createCustomMaterial(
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
  ): Map<String, Any>? = sample?.createCustomMaterial(
    name, swatch, metallic, roughness, reflectance, clearCoat, emission,
    pattern, profile, variation, wear, dirt,
  )

  private fun setHdri(id: String): Boolean {
    val environmentChanged = environmentCoordinator.setHdri(id)
    val lightingChanged = lightingDirector.setHdri(id)
    if (environmentChanged || lightingChanged) {
      frameScheduler.setSettleFrames(5)
      frameScheduler.requestRender()
    }
    return environmentChanged && lightingChanged
  }

  private fun captureStudioPhoto(onComplete: (Result<Map<String, Any>>) -> Unit) {
    val exporter = mediaExporter
    if (exporter == null || isDisposed || viewportWidth <= 1 || viewportHeight <= 1 || !surface.holder.surface.isValid) {
      onComplete(Result.failure(IllegalStateException("Exporter yoki viewport tayyor emas"))); return
    }
    if (photoExportInProgress || isExporting) {
      onComplete(Result.failure(IllegalStateException("Eksport allaqachon ketmoqda"))); return
    }
    photoExportInProgress = true; photoWarmupFrames = 2; pendingPhotoCallback = onComplete
    lightingDirector.setStudioExportMode(true, isPhoto = true)
    assetLibrary.setStudioExportMode(true)
    assetLibrary.updateCamera(cameraRig.currentPose(), moving = false)
    environmentCoordinator.refreshExportReflection(renderer, camera, sample, viewportWidth, viewportHeight)
    view.renderQuality = View.RenderQuality().apply { hdrColorBuffer = View.QualityLevel.HIGH }
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply { enabled = false }
    view.dithering = View.Dithering.TEMPORAL
    view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true; feedback = 0.06f; filterWidth = 1.0f
      boxClipping = View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE; preventFlickering = true; useYCoCg = true
    }
    view.clearFrameHistory(engine)
    frameScheduler.requestRender()
  }

  private fun restoreViewportAfterPhotoExport() {
    photoExportInProgress = false; photoWarmupFrames = 0
    lightingDirector.setStudioExportMode(false, isPhoto = false)
    assetLibrary.setStudioExportMode(false)
    assetLibrary.updateCamera(cameraRig.currentPose(), moving = false)
    view.renderQuality = View.RenderQuality().apply { hdrColorBuffer = View.QualityLevel.HIGH }
    frameScheduler.applyMotionQuality()
    frameScheduler.requestRender()
  }

  private fun applyCamera() =
    cameraRig.applyCamera(viewportWidth, viewportHeight, environmentCoordinator.exteriorEnvironment, environmentCoordinator.waterReflection)

  private fun renderFrame(frameTimeNanos: Long) {
    if (isDisposed || isExporting) return
    val chain = swapChain ?: return
    cameraRig.advanceNavigation(frameTimeNanos)
    cameraRig.stepPresentation(frameTimeNanos) { preset, azimuth, altitude ->
      lightingDirector.applyLighting(preset, "summer", azimuth, altitude, 0.0, false, interactive = true)
    }
    sample?.let(sceneLifecycle::stepAssetLoading)
    frameScheduler.syncCameraAnimationState()
    applyCamera()
    val asset = sample
    val windSnap = environmentCoordinator.stepWind(frameTimeNanos, asset)
    val lightingAnimating = lightingDirector.stepFrameAnimations(frameTimeNanos, asset, environmentCoordinator.backgroundCity)
    val materialPreviewAnimating = asset?.stepMaterialPreview(frameTimeNanos) == true
    val floorsAnimating = asset?.buildingExplorer?.update(frameTimeNanos) == true
    val markerAnimating = teleportMarker.update(frameTimeNanos)
    val pose = cameraRig.currentPose()
    val activeMotion = frameScheduler.interactionResolution || cameraRig.isAnimating
    assetLibrary.updateCamera(pose, moving = activeMotion)
    lightingDirector.updateCamera(pose, moving = activeMotion)
    val walkActive = cameraRig.walking != null
    val interiorBusy = asset?.streamingController?.update(
      pose = pose, walkMode = walkActive,
      selectedFloorIndex = asset.buildingExplorer?.selectedStreamFloorIndex,
      explodeAmount = asset.buildingExplorer?.currentExplode ?: 0f,
      deferMutations = frameScheduler.interactionResolution,
    ) { floorIdx -> asset.buildingExplorer?.offsetForFloor(floorIdx) ?: 0f } == true
    val insideInterior = asset?.streamingController?.isCameraInsideInterior == true ||
      (walkActive && asset?.buildingExplorer?.selectedFloorIndex != null)
    asset?.buildingExplorer?.setWalkIsolation(insideInterior && walkActive)
    if (isExterior && asset != null && !asset.isLoading) {
      val encSnap = enclosureEstimator.evaluateWithRoom(engine, asset, pose.x.toFloat(), pose.y.toFloat(), pose.z.toFloat())
      val effSnap = if (insideInterior && encSnap.enclosure < 0.90f) encSnap.copy(enclosure = 0.90f) else encSnap
      lightingDirector.updateUniversalOccupancy(effSnap, insideInterior) { room ->
        enclosureEstimator.resolveLocalPortals(room, lightingDirector.interiorWindowAngle)
      }
    }
    val hlodBusy = asset?.hlodController?.update(pose, insideInterior, deferMutations = frameScheduler.interactionResolution) == true
    environmentCoordinator.setInteriorOccupancy(insideInterior)
    if (floorsAnimating) environmentCoordinator.invalidateWaterReflection()
    environmentCoordinator.renderFrameReflection(renderer, camera, asset, viewportWidth, viewportHeight, frameTimeNanos, lightingDirector.lightingPreview, activeMotion)
    frameScheduler.stepTaaReset()
    frameScheduler.syncDisplayRefreshRate(renderer)

    val frameCpuStartNs = System.nanoTime()
    if (renderer.beginFrame(chain, frameTimeNanos)) {
      renderer.render(view)
      renderer.endFrame()
      if (photoExportInProgress && pendingPhotoCallback != null) {
        if (photoWarmupFrames > 1) { photoWarmupFrames--; frameScheduler.requestRender(); return }
        val cb = pendingPhotoCallback; pendingPhotoCallback = null; photoWarmupFrames = 0
        runCatching { engine.flushAndWait() }
        val exporter = mediaExporter
        if (cb != null && exporter != null && !isDisposed) {
          exporter.capturePhoto(surface, viewportWidth, viewportHeight) { outcome ->
            if (!isDisposed) restoreViewportAfterPhotoExport()
            cb(outcome)
          }
        } else {
          restoreViewportAfterPhotoExport()
          cb?.invoke(Result.failure(IllegalStateException("Viewport yopildi")))
        }
        return
      }
      val hasAmbient = environmentCoordinator.hasAmbientLife(asset, insideInterior, windSnap.active)
      val busyNow = lightingAnimating || floorsAnimating || markerAnimating || interiorBusy || hlodBusy ||
        materialPreviewAnimating || cameraRig.isAnimating
      frameScheduler.onFrameRenderedAndScheduleNext(frameTimeNanos, System.nanoTime() - frameCpuStartNs, hasAmbient, busyNow)
    } else {
      frameScheduler.requestRender()
    }
  }

  override fun getView(): AndroidView = container

  override fun onNativeWindowChanged(surface: Surface) {
    frameScheduler.configureSurfaceFrameRate(surface)
    swapChain?.let { engine.destroySwapChain(it) }
    swapChain = engine.createSwapChain(surface)
    frameScheduler.requestRender()
  }

  override fun onDetachedFromSurface() {
    mediaExporter?.cancelExport()
    swapChain?.let { engine.destroySwapChain(it); engine.flushAndWait() }
    swapChain = null
    cameraRig.resetWalkInput()
  }

  override fun onResized(width: Int, height: Int) {
    val w = width.coerceAtLeast(1); val h = height.coerceAtLeast(1)
    viewportWidth = w; viewportHeight = h
    if (!isExporting) view.viewport = Viewport(0, 0, w, h)
    cameraRig.markDirty()
  }

  override fun dispose() {
    if (isDisposed) return
    isDisposed = true
    pendingPhotoCallback?.invoke(Result.failure(IllegalStateException("Viewport yopildi")))
    pendingPhotoCallback = null
    photoExportInProgress = false
    mediaExporter?.cancelExport()
    channelBridge.dispose()
    frameScheduler.dispose()
    ui.detach()
    lightingDirector.destroyPreAsset()
    assetLibrary.destroy()
    environmentCoordinator.destroy(sample)
    teleportMarker.destroy()
    sample?.destroy()
    lightingDirector.destroyPostAsset()
    lightingDirector.destroyPostProcessing()
    engine.destroyView(view)
    engine.destroyScene(scene)
    engine.destroyRenderer(renderer)
    engine.destroyCameraComponent(cameraEntity)
    EntityManager.get().destroy(cameraEntity)
    engine.destroy()
  }
}
