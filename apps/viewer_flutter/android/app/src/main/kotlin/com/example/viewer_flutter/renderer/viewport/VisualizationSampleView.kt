package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.BitmapFactory
import android.graphics.drawable.GradientDrawable
import android.util.Log
import android.view.Choreographer
import android.view.Surface
import android.view.SurfaceView
import android.view.View as AndroidView
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import com.example.viewer_flutter.renderer.city.VisualizationBackgroundCity
import com.example.viewer_flutter.renderer.contracts.PROCEDURAL_SKY_LAYER
import com.example.viewer_flutter.renderer.contracts.WATER_LAYER
import com.example.viewer_flutter.renderer.environment.GroundLevelDetector
import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.environment.WindController
import com.example.viewer_flutter.renderer.export.VisualizationMediaExporter
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.library.VisualizationAssetLibrary
import com.example.viewer_flutter.renderer.optimizer.VisualizationAutoOptimizer
import com.example.viewer_flutter.renderer.lighting.SceneLightingDirector
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.MaterialFinish
import com.example.viewer_flutter.renderer.materials.ViewportMaterial
import com.example.viewer_flutter.renderer.materials.VisualizationAutoFacade
import com.example.viewer_flutter.renderer.materials.VisualizationOptics
import com.example.viewer_flutter.renderer.sky.VisualizationSky
import com.google.android.filament.Camera
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Filament
import com.google.android.filament.Renderer
import com.google.android.filament.Scene
import com.google.android.filament.Skybox
import com.google.android.filament.SwapChain
import com.google.android.filament.Texture
import com.google.android.filament.View
import com.google.android.filament.Viewport
import com.google.android.filament.android.UiHelper
import com.google.android.filament.utils.KTX1Loader
import com.google.android.filament.utils.Utils
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel

internal class VisualizationSampleFactory(
  private val messenger: BinaryMessenger? = null,
) : PlatformViewFactory(io.flutter.plugin.common.StandardMessageCodec.INSTANCE) {
  override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
    val map = args as? Map<*, *>
    val requestedSceneId = map?.get("scene") as? String
    val sceneId = requestedSceneId ?: "interyer1"
    val assetPath = (map?.get("assetPath") as? String)
      ?: if (requestedSceneId == null) "assets/visualization/interyer1.lumenpkg" else null
    val filePath = map?.get("filePath") as? String
    val isExterior = map?.get("isExterior") as? Boolean ?: false
    return VisualizationSampleView(
      context = context,
      messenger = messenger,
      platformViewId = viewId,
      sceneId = sceneId,
      assetPath = assetPath,
      filePath = filePath,
      projectKey = map?.get("projectKey") as? String,
      isExterior = isExterior,
      orbitMode = map?.get("orbitMode") as? String,
      orbitSensitivity = (map?.get("orbitSensitivity") as? Number)?.toDouble(),
      invertZoom = map?.get("invertZoom") as? Boolean ?: false,
      invertHorizontalOrbit = map?.get("invertHorizontalOrbit") as? Boolean ?: false,
      cameraFov = (map?.get("cameraFov") as? Number)?.toDouble(),
    )
  }
}

/**
 * Self-contained Filament platform view shell orchestrating scene lifecycle,
 * frame scheduling, and coordination across lighting, camera, touch, and channel modules.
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
) : PlatformView, UiHelper.RendererCallback, Choreographer.FrameCallback, VisualizationChannelBridge.Host {
  private val container = FrameLayout(context)
  override val surface = SurfaceView(context)
  private val loadingPill = LinearLayout(context)
  private val loadingLabel = TextView(context)
  private val loadingProgress = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal)
  private val ui = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)

  private val engine: Engine
  private val renderer: Renderer
  private val scene: Scene
  private val view: View
  private val cameraEntity: Int
  private val camera: Camera

  private var swapChain: SwapChain? = null
  override var sample: TexturedGltfAsset? = null
  private var skybox: Skybox? = null
  private var skyboxTexture: Texture? = null
  override var exteriorEnvironment: VisualizationEnvironment? = null
  override var backgroundCity: VisualizationBackgroundCity? = null
  override val windController = WindController()
  private var rawSceneBounds: com.google.android.filament.Box? = null
  override var waterReflection: VisualizationWaterReflection? = null
  override var mediaExporter: VisualizationMediaExporter? = null
  private val teleportMarker: VisualizationTeleportMarker by lazy {
    VisualizationTeleportMarker(engine, scene)
  }
  private var modelOffsetX = 0f
  private var modelOffsetY = 0f
  private var modelOffsetZ = 0f
  private var modelRotYDeg = 0f
  private var modelMoveRangeXZ = 60f
  private var modelMoveRangeY = 20f
  private val modelTransformKey: String
    get() = projectKey?.let { "lumen-xform:$it" } ?: filePath?.let { "lumen-xform:$it" } ?: "lumen-xform:${assetPath ?: sceneId}"

  private var pendingLibraryPlaceAssetId: String? = null
  private var pendingLibraryMultiStamp: Boolean = false
  override val assetLibrary: VisualizationAssetLibrary by lazy {
    VisualizationAssetLibrary(context, engine, scene, "lumen-lib:${projectKey ?: filePath ?: assetPath ?: sceneId}")
  }

  private val isCity = isExterior && filePath == null &&
    (sceneId == "city" || assetPath?.endsWith("/city.glb", ignoreCase = true) == true)

  override var isDisposed = false
  override var viewportWidth = 1
  override var viewportHeight = 1
  private var frameScheduled = false
  private var animationFrameScheduled = false
  private var ambientFrameScheduled = false
  private var interactionResolution = false
  private var wasCameraAnimating = false
  private var wasAmbientOnly = false
  private var settleFrames = 0
  private var taaResetStage = 0
  private var photoExportInProgress = false
  private var photoWarmupFrames = 0
  private var pendingPhotoCallback: ((Result<Map<String, Any>>) -> Unit)? = null
  private val settleRunnable = Runnable { if (!isDisposed) setInteractionResolution(false) }

  private val perfTracker = ViewportPerfTracker()
  override val lightingDirector: SceneLightingDirector by lazy {
    SceneLightingDirector(
      engine = engine,
      scene = scene,
      view = view,
      camera = camera,
      isExterior = isExterior,
      isCity = isCity,
      requestRender = ::requestRender,
      setSettleFrames = { settleFrames = it },
      sampleProvider = { sample },
      exteriorEnvironmentProvider = { exteriorEnvironment },
      backgroundCityProvider = { backgroundCity },
      waterReflectionProvider = { waterReflection },
      baseSceneDistanceProvider = { cameraRig.baseSceneDistance },
      isInteractingOrPresenting = { interactionResolution || cameraRig.isAnimating },
    )
  }
  override val cameraRig: VisualizationCameraRig by lazy {
    VisualizationCameraRig(
      context = context,
      camera = camera,
      isExterior = isExterior,
      onCameraInvalidated = {
        touchController.bumpPickGeneration()
        requestRender()
      },
      onNavigationStateChanged = { walk, flying ->
        channelBridge.publishNavigation(walk, flying)
      },
      onFlightEndedRestoreSsr = { lightingDirector.setScreenSpaceReflections(true) },
      onCancelInteractionResolution = { setInteractionResolution(false) },
      onTeleportFinished = { teleportMarker.beginFadeOut() },
    )
  }
  override val touchController: VisualizationViewportTouchController by lazy {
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
      onTouchDown = { perfTracker.onTouchDown() },
      onPresentationCancelled = {
        applyMotionQuality()
        channelBridge.publishPresentation(false)
      },
      onInteractionChange = ::setInteractionResolution,
      onScheduleSettle = {
        container.removeCallbacks(settleRunnable)
        container.postDelayed(settleRunnable, 180L)
      },
      onCancelSettle = { container.removeCallbacks(settleRunnable) },
      onApplyCameraNow = ::applyCamera,
      onRequestPickRender = {
        settleFrames = maxOf(settleFrames, 3)
        requestRender()
      },
      onMaterialPicked = { selection -> channelBridge.publishMaterialSelection(selection) },
      onTeleportRequested = { tx, my, tz, radius ->
        teleportMarker.show(tx, my, tz, radius)
        requestRender()
      },
      onModelDragDelta = { dx, dz ->
        val maxStep = modelMoveRangeXZ * 0.35f
        val safeDx = dx.coerceIn(-maxStep, maxStep)
        val safeDz = dz.coerceIn(-maxStep, maxStep)
        setModelTransform(
          modelOffsetX + safeDx,
          modelOffsetY,
          modelOffsetZ + safeDz,
          modelRotYDeg,
          persist = false,
        )
      },
      onModelDragFinished = {
        persistModelTransform()
        channelBridge.publishModelTransform(getModelTransform())
        settleFrames = maxOf(settleFrames, 4)
        requestRender()
      },
      onLibraryPlacePick = { hx, hy, hz ->
        val id = pendingLibraryPlaceAssetId
        if (id != null) {
          val yaw = Math.toDegrees(cameraRig.orbit.yaw).toFloat()
          val snap = assetLibrary.placeAt(id, hx.toFloat(), hy.toFloat(), hz.toFloat(), rotYDeg = yaw)
          if (!pendingLibraryMultiStamp) {
            pendingLibraryPlaceAssetId = null
            touchController.libraryPlaceMode = false
          }
          settleFrames = maxOf(settleFrames, 4)
          requestRender()
          if (snap != null) channelBridge.publishLibraryState(snap)
        }
      },
      onLibrarySelectRenderable = { renderable ->
        val picked = assetLibrary.selectByRenderable(renderable) != null
        requestRender()
        if (picked) channelBridge.publishLibraryState(assetLibrary.getStateSnapshot())
        picked
      },
      onLibraryRingHit = { renderable ->
        // The ring is blended and can lose the depth pick to the floor beneath it.
        // Treat any non-selected scene surface under the selected belt as the
        // rotation handle, while the selected mesh itself remains the move handle.
        assetLibrary.isSelectionRingRenderable(renderable) ||
          !assetLibrary.isSelectedAssetRenderable(renderable)
      },
      onLibraryDragDelta = { dx, dz ->
        assetLibrary.dragSelectedDelta(dx, dz)
        requestRender()
      },
      onLibraryRotateDelta = { degrees ->
        assetLibrary.rotateSelectedDelta(degrees)
        requestRender()
      },
      onLibraryDragFinished = {
        assetLibrary.commitDragTransform()
        channelBridge.publishLibraryState(assetLibrary.getStateSnapshot())
        settleFrames = maxOf(settleFrames, 4)
        requestRender()
      },
    )
  }
  private val channelBridge: VisualizationChannelBridge

  private fun activeDisplayRefreshRate(): Float {
    val active = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
      context.display?.refreshRate
    } else {
      @Suppress("DEPRECATION")
      (context.getSystemService(Context.WINDOW_SERVICE) as? android.view.WindowManager)?.defaultDisplay?.refreshRate
    }
    return (active ?: targetDisplayRefreshRate).coerceIn(60f, 120f)
  }

  private var lastReportedRefreshRate: Float = 0f

  private val targetDisplayRefreshRate: Float = run {
    val rate = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
      context.display?.supportedModes?.maxOfOrNull { it.refreshRate } ?: 120f
    } else {
      @Suppress("DEPRECATION")
      (context.getSystemService(Context.WINDOW_SERVICE) as? android.view.WindowManager)
        ?.defaultDisplay?.supportedModes?.maxOfOrNull { it.refreshRate } ?: 120f
    }
    rate.coerceIn(60f, 120f)
  }

  override val isExporting: Boolean
    get() = mediaExporter?.isExporting == true

  override val hasSwapChain: Boolean
    get() = swapChain != null

  init {
    val density = context.resources.displayMetrics.density
    container.addView(surface, FrameLayout.LayoutParams(-1, -1))
    loadingPill.apply {
      orientation = LinearLayout.VERTICAL
      gravity = android.view.Gravity.CENTER_HORIZONTAL
      val padH = (22f * density).toInt()
      val padV = (14f * density).toInt()
      setPadding(padH, padV, padH, padV)
      background = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        cornerRadius = 18f * density
        setColor(0xCC141820.toInt())
        setStroke((1f * density).toInt().coerceAtLeast(1), 0x33FFFFFF)
      }
    }
    loadingLabel.apply {
      text = "Sahna yuklanmoqda…"
      textSize = 14.5f
      setTextColor(0xFFF4F6FA.toInt())
      gravity = android.view.Gravity.CENTER
    }
    loadingProgress.apply {
      max = 100
      progress = 0
      isIndeterminate = true
      progressTintList = ColorStateList.valueOf(0xFFD4AF7A.toInt())
      progressBackgroundTintList = ColorStateList.valueOf(0x33FFFFFF)
      indeterminateTintList = ColorStateList.valueOf(0xFFD4AF7A.toInt())
    }
    loadingPill.addView(
      loadingLabel,
      LinearLayout.LayoutParams(
        LinearLayout.LayoutParams.WRAP_CONTENT,
        LinearLayout.LayoutParams.WRAP_CONTENT,
      ),
    )
    loadingPill.addView(
      loadingProgress,
      LinearLayout.LayoutParams((210f * density).toInt(), (4f * density).toInt()).apply {
        topMargin = (9f * density).toInt()
      },
    )
    container.addView(
      loadingPill,
      FrameLayout.LayoutParams(
        FrameLayout.LayoutParams.WRAP_CONTENT,
        FrameLayout.LayoutParams.WRAP_CONTENT,
        android.view.Gravity.CENTER,
      ),
    )
    Filament.init()
    Utils.init()
    engine = Engine.create(Engine.Backend.OPENGL)
    engine.setAutomaticInstancingEnabled(true)
    renderer = engine.createRenderer()
    val initRate = activeDisplayRefreshRate()
    lastReportedRefreshRate = initRate
    renderer.displayInfo = Renderer.DisplayInfo().apply {
      refreshRate = initRate
    }
    renderer.frameRateOptions = Renderer.FrameRateOptions().apply {
      interval = 1f
      headRoomRatio = 0.12f
      scaleRate = 0.45f
      history = 4
    }
    renderer.clearOptions = Renderer.ClearOptions().apply {
      clear = true
      clearColor = doubleArrayOf(0.0, 0.0, 0.0, 0.0)
    }
    scene = engine.createScene()
    view = engine.createView()
    cameraEntity = EntityManager.get().create()
    camera = engine.createCamera(cameraEntity)
    // Unified outdoor/architectural exposure (~EV 15) across all scenes.
    camera.setExposure(16f, 1f / 125f, 100f)
    view.scene = scene
    view.camera = camera
    mediaExporter = VisualizationMediaExporter(
      context = context,
      engine = engine,
      renderer = renderer,
      view = view,
      onStudioExportQuality = { active ->
        lightingDirector.setStudioExportMode(active, isPhoto = false)
        assetLibrary.setStudioExportMode(active)
        assetLibrary.updateCamera(cameraRig.currentPose(), moving = false)
        if (active) {
          view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
            enabled = true
            feedback = 0.08f
            filterWidth = 1.0f
            boxClipping = View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE
            preventFlickering = true
            useYCoCg = true
          }
        } else {
          applyMotionQuality()
        }
      },
    )
    view.setVisibleLayers(WATER_LAYER or PROCEDURAL_SKY_LAYER, WATER_LAYER or PROCEDURAL_SKY_LAYER)
    view.setScreenSpaceRefractionEnabled(false)
    view.dithering = View.Dithering.TEMPORAL
    view.renderQuality = View.RenderQuality().apply {
      hdrColorBuffer = View.QualityLevel.LOW
    }
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
      enabled = true
      homogeneousScaling = true
      minScale = if (isExterior) 0.55f else 0.55f
      maxScale = if (isExterior) 1.0f else 0.90f
      sharpness = 0.55f
      quality = View.QualityLevel.MEDIUM
    }
    // Temporal Anti-Aliasing (TAA) eliminates sub-pixel edge and window-line
    // shimmering without paying for a redundant FXAA or 2x MSAA pass.
    view.antiAliasing = View.AntiAliasing.NONE
    view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true
      feedback = 0.34f
      filterWidth = 1.15f
      boxClipping = View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE
      preventFlickering = true
      useYCoCg = true
    }
    view.multiSampleAntiAliasingOptions = View.MultiSampleAntiAliasingOptions().apply {
      enabled = false
    }
    lightingDirector.initializeView()
    cameraRig.updateOrbitPreferences(
      orbitMode = orbitMode,
      sensitivity = orbitSensitivity,
      invertZoom = invertZoom,
      invertHorizontal = invertHorizontalOrbit,
      fov = cameraFov,
    )
    LumenMaterialCache.init(context)
    loadInitialScene()
    touchController.attachTo(surface)
    channelBridge = VisualizationChannelBridge(messenger, platformViewId, this)
    ui.renderCallback = this
    ui.attachTo(surface)
    requestRender()
  }

  private fun updateLoadingBanner(text: String, progressPercent: Int?) {
    loadingPill.visibility = AndroidView.VISIBLE
    loadingLabel.text = text
    if (progressPercent != null) {
      loadingProgress.visibility = AndroidView.VISIBLE
      loadingProgress.isIndeterminate = false
      loadingProgress.progress = progressPercent.coerceIn(0, 100)
    } else {
      loadingProgress.visibility = AndroidView.GONE
    }
  }

  private fun hideLoadingBanner() {
    loadingPill.visibility = AndroidView.GONE
  }

  private fun loadInitialScene() {
    val sourceFile = filePath?.takeIf { it.isNotBlank() }?.let(::File)
      ?: assetPath?.takeIf { it.endsWith(".lumenpkg", ignoreCase = true) }
        ?.let(::materializeBundledPackage)
    val cacheIdentity = sourceFile?.let { file ->
      "${file.absolutePath}|${file.length()}|${file.lastModified()}"
    } ?: buildCacheIdentity()
    val featureLevel = engine.activeFeatureLevel
    Thread({
      try {
        val prewarmThread = Thread({
          if (!isDisposed && !LumenMaterialCache.hasUrgentWaiter()) {
            VisualizationSky.prewarmShaders(featureLevel)
          }
          if (!isDisposed && !LumenMaterialCache.hasUrgentWaiter()) {
            VisualizationOptics.prewarmShaders(featureLevel, includeWater = isExterior)
          }
          if (!isDisposed && !LumenMaterialCache.hasUrgentWaiter()) {
            VisualizationTeleportMarker.prewarmShaders(featureLevel)
          }
          if (isExterior) {
            if (!isDisposed && !LumenMaterialCache.hasUrgentWaiter()) {
              ViewportMaterial.prewarmShaders(featureLevel)
            }
            if (!isDisposed && !LumenMaterialCache.hasUrgentWaiter()) {
              VisualizationAutoFacade.prewarmShaders(featureLevel)
            }
            if (!isDisposed && !LumenMaterialCache.hasUrgentWaiter()) {
              ViewportMaterial.prewarmBundledEtc2(
                openAsset = { path -> context.assets.open("flutter_assets/$path") },
                presets = listOf(ViewportMaterial.ASPHALT, ViewportMaterial.CONCRETE, ViewportMaterial.LIMESTONE),
              )
            }
          }
        }, "lumen-mat-prewarm").apply {
          isDaemon = true
          start()
        }
        val opt = VisualizationAutoOptimizer.optimizeFromFile(
          context = context,
          cacheIdentity = cacheIdentity,
          sourceFile = sourceFile,
          openSourceBytes = ::openSceneBytes,
          isExterior = isExterior,
          enableStreamingSplit = isExterior && !isCity,
        ) { stage, fraction ->
          val pct = (fraction * 100f).toInt().coerceIn(0, 100)
          container.post {
            if (!isDisposed) updateLoadingBanner("$stage ($pct%)", pct)
          }
        }
        runCatching { prewarmThread.join(1_500L) }
        container.post {
          if (!isDisposed) finishSceneInitialization(opt)
        }
      } catch (error: Throwable) {
        Log.e("LumenSample", "Could not prepare visualization sample", error)
        container.post {
          if (!isDisposed) {
            updateLoadingBanner("Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}", null)
          }
        }
      }
    }, "lumen-scene-opt").apply { isDaemon = true }.start()
  }

  private fun finishSceneInitialization(opt: VisualizationAutoOptimizer.OptimizedModel) {
    try {
      val initialIblIntensity = lightingDirector.loadInitialEnvironmentLight(::readAsset)
      val prefs = context.getSharedPreferences("visualization_materials", Context.MODE_PRIVATE)
      val materialScope = projectKey?.let { "lumen-project:$it" } ?: filePath ?: assetPath ?: sceneId
      sample = TexturedGltfAsset.load(
        engine = engine,
        scene = scene,
        bytes = opt.buffer,
        materialPreferences = prefs,
        modelKey = materialScope,
        isExterior = isExterior,
        preOptimized = opt.preOptimized,
        precomputedFloorAnchors = opt.floorAnchors,
        context = context,
        shellTexBindings = opt.shellTexBindings,
        streamingChunks = opt.streamingChunks,
        hlodSectors = opt.hlodSectors,
        onStreamingChunkReady = { requestRender() },
      ) { path -> context.assets.open("flutter_assets/$path") }

      sample?.bounds?.let { rawBounds ->
        val loadedAsset = sample!!
        val bounds = lightingDirector.computeRoomBoundsIfInterior(loadedAsset, rawBounds)
        lightingDirector.configureAoForBounds(bounds.halfExtent)
        val groundPlacement = GroundLevelDetector.detect(
          engine = engine,
          asset = loadedAsset.filamentAsset,
          rawBounds = rawBounds,
          manifestLevels = opt.levels,
          glbBuffer = opt.buffer,
          isExterior = isExterior,
        )
        Log.i(
          "LumenSample",
          "GroundLevelDetector: groundY=${groundPlacement.groundY} hasBasement=${groundPlacement.hasBasement} src=${groundPlacement.source} cutout=${groundPlacement.cutoutRect}",
        )
        initUnifiedEnvironment(rawBounds, groundPlacement)
        val windowAngle = if (!isExterior) {
          lightingDirector.setupInteriorLighting(loadedAsset, bounds.center, bounds.halfExtent, initialIblIntensity)
        } else {
          null
        }
        val bookmarkKey = projectKey?.let { "lumen-project:$it" }
          ?: filePath?.let { path -> File(path).let { "$path:${it.length()}:${it.lastModified()}" } }
          ?: assetPath ?: sceneId
        cameraRig.configureForScene(
          asset = loadedAsset,
          bounds = bounds,
          rawBounds = rawBounds,
          windowAngle = windowAngle,
          groundY = exteriorEnvironment?.groundY,
          bookmarkKey = bookmarkKey,
          roomFloorY = if (!isExterior) lightingDirector.resolvedInteriorFloorY else null,
          roomCeilingY = if (!isExterior) lightingDirector.resolvedInteriorCeilingY else null,
          envelopeBounds = if (!isExterior) lightingDirector.resolvedInteriorEnvelopeBounds else null,
        )
        val rawHalf = rawBounds.halfExtent
        val maxSpan = maxOf(rawHalf[0], rawHalf[2], 1f)
        modelMoveRangeXZ = (maxSpan * 3.5f).coerceIn(30f, 300f)
        modelMoveRangeY = (maxOf(rawHalf[1], 1f) * 2.5f).coerceIn(12f, 120f)
        restoreModelTransform()
        assetLibrary.configureSceneStandardScale(
          isExterior = isExterior,
          roomFloorY = if (!isExterior) lightingDirector.resolvedInteriorFloorY else null,
          roomCeilingY = if (!isExterior) lightingDirector.resolvedInteriorCeilingY else null,
          rawHalfY = rawBounds.halfExtent[1],
        )
        val curPose = cameraRig.currentPose()
        assetLibrary.restoreSavedPlacements(curPose.x.toFloat(), curPose.y.toFloat(), curPose.z.toFloat())
        channelBridge.publishLibraryState(assetLibrary.getStateSnapshot())
        lightingDirector.createSun()
        lightingDirector.setScreenSpaceReflections(true)
        Log.i(
          "LumenSample",
          "Loaded $sceneId (exterior=$isExterior, cached=${opt.fromCache}) center=${bounds.center.contentToString()} half=${bounds.halfExtent.contentToString()} distance=${cameraRig.orbit.distance}",
        )
      }
      if (exteriorEnvironment == null) {
        if (skybox == null) {
          skyboxTexture = KTX1Loader.createTexture(engine, readAsset("envs/daylight/daylight_skybox.ktx"))
          skybox = Skybox.Builder().environment(skyboxTexture!!).build(engine)
          scene.skybox = skybox
        }
      } else {
        exteriorEnvironment?.setProceduralSkyVisible(true)
        lightingDirector.applyInitialLighting()
      }
      cameraRig.markDirty()
      requestRender()
    } catch (error: Throwable) {
      Log.e("LumenSample", "Could not load visualization sample", error)
      updateLoadingBanner("Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}", null)
    }
  }

  private fun buildCacheIdentity(): String = when {
    !filePath.isNullOrBlank() -> File(filePath).let { f -> "$filePath|${f.length()}|${f.lastModified()}" }
    !assetPath.isNullOrBlank() -> "asset:$assetPath"
    else -> "scene:$sceneId"
  }

  /**
   * The package loader streams from a File so that the archive never has to be
   * copied into a large JVM byte array.  Bundled packages start in the APK's
   * asset table, therefore materialize the asset once in app cache and reuse it
   * on subsequent opens.
   */
  private fun materializeBundledPackage(path: String): File {
    val name = path.substringAfterLast('/').ifBlank { "scene.lumenpkg" }
    val directory = File(context.cacheDir, "lumen_builtin_packages").apply { mkdirs() }
    val target = File(directory, name)
    if (target.isFile && target.length() > 0L) return target

    val temporary = File(directory, ".${name}.part")
    context.assets.open("flutter_assets/$path").use { input ->
      FileOutputStream(temporary).use { output ->
        input.copyTo(output, 64 * 1024)
        output.fd.sync()
      }
    }
    if (target.exists()) target.delete()
    check(temporary.renameTo(target)) { "Lumen paketini cache'ga yozib bo'lmadi: $path" }
    return target
  }

  private fun openSceneBytes(): ByteBuffer = when {
    !filePath.isNullOrBlank() -> {
      val file = File(filePath)
      require(file.isFile) { "Model qurilmada topilmadi: $filePath" }
      RandomAccessFile(file, "r").use { it.channel.map(FileChannel.MapMode.READ_ONLY, 0, it.length()) }
    }
    !assetPath.isNullOrBlank() -> readAsset("flutter_assets/$assetPath")
    sceneId == "apartment4k" -> {
      val file = File(context.getExternalFilesDir("models"), "modern-apartment-4k.glb")
      require(file.isFile) { "4K model qurilmada topilmadi" }
      RandomAccessFile(file, "r").use { it.channel.map(FileChannel.MapMode.READ_ONLY, 0, it.length()) }
    }
    else -> error("Model asset ko‘rsatilmagan: $sceneId")
  }

  private fun initUnifiedEnvironment(
    rawBounds: com.google.android.filament.Box,
    groundPlacement: GroundLevelDetector.GroundPlacement? = null,
  ) {
    rawSceneBounds = rawBounds
    // Load the photorealistic sky, sun disc, and ground; procedural background cities remain
    // off by default and are lazy-built only if the user toggles them on.
    val environment = VisualizationEnvironment(
      engine, scene, rawBounds,
      castEntourageShadows = isExterior,
      includeEntourage = isExterior,
      groundPlacement = groundPlacement,
    )
    try {
      environment.load()
      exteriorEnvironment = environment
    } catch (error: Exception) {
      environment.destroy()
      Log.e("LumenSample", "Could not initialize the unified environment", error)
    }
  }

  override fun setBackgroundCityEnabled(enabled: Boolean) {
    if (!isExterior || isDisposed) return
    val existing = backgroundCity
    if (existing != null) {
      existing.setVisible(enabled)
      return
    }
    if (!enabled) return
    val bounds = rawSceneBounds ?: return
    val bgCity = VisualizationBackgroundCity(engine, scene, bounds)
    try {
      bgCity.load()
      bgCity.setVisible(true)
      lightingDirector.syncBackgroundCity(bgCity)
      backgroundCity = bgCity
    } catch (error: Exception) {
      bgCity.destroy()
      Log.w("LumenSample", "Could not initialize background city", error)
    }
  }

  override fun configureBackgroundCity(heightScale: Float, roadsEnabled: Boolean, streetLightIntensity: Float) {
    backgroundCity?.configure(heightScale, roadsEnabled, streetLightIntensity)
  }

  override fun getModelTransform(): Map<String, Any> = mapOf(
    "x" to modelOffsetX.toDouble(),
    "y" to modelOffsetY.toDouble(),
    "z" to modelOffsetZ.toDouble(),
    "rotY" to modelRotYDeg.toDouble(),
    "rangeXZ" to modelMoveRangeXZ.toDouble(),
    "rangeY" to modelMoveRangeY.toDouble(),
  )

  override fun setModelTransform(
    x: Float,
    y: Float,
    z: Float,
    rotYDeg: Float,
    persist: Boolean,
  ): Map<String, Any> {
    modelOffsetX = x.coerceIn(-modelMoveRangeXZ, modelMoveRangeXZ)
    modelOffsetY = y.coerceIn(-modelMoveRangeY, modelMoveRangeY)
    modelOffsetZ = z.coerceIn(-modelMoveRangeXZ, modelMoveRangeXZ)
    var normRot = rotYDeg % 360f
    if (normRot > 180f) normRot -= 360f
    if (normRot < -180f) normRot += 360f
    modelRotYDeg = normRot
    sample?.setUserTransform(modelOffsetX, modelOffsetY, modelOffsetZ, modelRotYDeg)
    exteriorEnvironment?.setCutoutOffset(modelOffsetX, modelOffsetZ)
    cameraRig.updateModelOffset(modelOffsetX.toDouble(), modelOffsetY.toDouble(), modelOffsetZ.toDouble())
    waterReflection?.invalidate()
    if (persist) persistModelTransform()
    settleFrames = maxOf(settleFrames, 2)
    requestRender()
    return getModelTransform()
  }

  override fun resetModelTransform(): Map<String, Any> {
    return setModelTransform(0f, 0f, 0f, 0f, persist = true)
  }

  override fun snapModelToGround(): Map<String, Any> {
    return setModelTransform(modelOffsetX, 0f, modelOffsetZ, modelRotYDeg, persist = true)
  }

  override fun setActiveLibraryPlaceAsset(assetId: String?, multiStamp: Boolean, browseMode: Boolean, moveSelected: Boolean) {
    pendingLibraryPlaceAssetId = assetId
    pendingLibraryMultiStamp = multiStamp
    touchController.libraryPlaceMode = assetId != null
    touchController.libraryBrowseMode = browseMode
    touchController.libraryMoveMode = moveSelected
    touchController.resetPointers()
  }

  override fun placeLibraryAssetAtCameraTarget(assetId: String): Map<String, Any?>? {
    val pose = cameraRig.currentPose()
    val fx = -kotlin.math.cos(pose.yaw).toFloat()
    val fz = -kotlin.math.sin(pose.yaw).toFloat()
    val dist = if (!isExterior || cameraRig.walking != null) 2.2f else 3.8f
    val tx = pose.x.toFloat() + fx * dist
    val tz = pose.z.toFloat() + fz * dist
    val ty = cameraRig.sceneFloorY.toFloat()
    val rot = Math.toDegrees(pose.yaw).toFloat()
    return assetLibrary.placeAt(assetId, tx, ty, tz, rotYDeg = rot)
  }

  override fun placeLibraryBulkTest(assetId: String, count: Int): Map<String, Any?>? {
    val pose = cameraRig.currentPose()
    val fx = -kotlin.math.cos(pose.yaw).toFloat()
    val fz = -kotlin.math.sin(pose.yaw).toFloat()
    val cx = pose.x.toFloat() + fx * 12f
    val cz = pose.z.toFloat() + fz * 12f
    val cy = cameraRig.sceneFloorY.toFloat()
    return assetLibrary.placeBulkTest(assetId, count, cx, cy, cz)
  }

  override fun dropLibraryAssetAt(assetId: String, nx: Float, ny: Float) {
    val px = (nx * viewportWidth).toInt().coerceIn(0, (viewportWidth - 1).coerceAtLeast(0))
    val py = (ny * viewportHeight).toInt().coerceIn(0, (viewportHeight - 1).coerceAtLeast(0))
    touchController.pickLibrarySurfaceAt(px, py, requirePlaceMode = false) { hx, hy, hz ->
      val yaw = Math.toDegrees(cameraRig.orbit.yaw).toFloat()
      val snap = assetLibrary.placeAt(assetId, hx.toFloat(), hy.toFloat(), hz.toFloat(), rotYDeg = yaw)
      settleFrames = maxOf(settleFrames, 4)
      requestRender()
      if (snap != null) channelBridge.publishLibraryState(snap)
    }
  }

  override fun placeLibraryUniqueStressTest(count: Int): Map<String, Any?> {
    val pose = cameraRig.currentPose()
    val fx = -kotlin.math.cos(pose.yaw).toFloat()
    val fz = -kotlin.math.sin(pose.yaw).toFloat()
    val cx = pose.x.toFloat() + fx * 22f
    val cz = pose.z.toFloat() + fz * 22f
    val cy = cameraRig.sceneFloorY.toFloat()
    return assetLibrary.placeUniqueStressTest(count, cx, cy, cz)
  }

  override fun placeLibraryDiverseShowcase(): Map<String, Any?> {
    val pose = cameraRig.currentPose()
    val cy = cameraRig.sceneFloorY.toFloat()
    val rawHalf = rawSceneBounds?.halfExtent
    val anchorX: Float
    val anchorZ: Float
    if (isExterior && rawHalf != null) {
      // Place curated patio furniture cluster just beside the entrance lawn cleanly outside building walls.
      val rawCenter = rawSceneBounds!!.center
      anchorX = rawCenter[0] - rawHalf[0] - 4.2f
      anchorZ = rawCenter[2] + 0.5f
    } else {
      val fx = -kotlin.math.cos(pose.yaw).toFloat()
      val fz = -kotlin.math.sin(pose.yaw).toFloat()
      anchorX = pose.x.toFloat() + fx * 2.8f
      anchorZ = pose.z.toFloat() + fz * 2.8f
    }
    return assetLibrary.placeDiverseShowcase(anchorX, cy, anchorZ, isExterior = isExterior)
  }

  private fun persistModelTransform() {
    val prefs = context.getSharedPreferences("visualization_model_transforms", Context.MODE_PRIVATE)
    prefs.edit()
      .putString(modelTransformKey, "$modelOffsetX,$modelOffsetY,$modelOffsetZ,$modelRotYDeg")
      .apply()
  }

  private fun restoreModelTransform() {
    val prefs = context.getSharedPreferences("visualization_model_transforms", Context.MODE_PRIVATE)
    val raw = prefs.getString(modelTransformKey, null) ?: return
    val parts = raw.split(",")
    if (parts.size != 4) return
    val tx = parts[0].toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
    val ty = parts[1].toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
    val tz = parts[2].toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
    val ry = parts[3].toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
    setModelTransform(tx, ty, tz, ry, persist = false)
  }

  override fun applyMaterialChange(id: Int, preset: String?, finish: MaterialFinish?): Map<String, Any>? {
    val asset = sample ?: return null
    val applied = asset.applyMaterial(id, preset, finish) ?: return null
    if (finish != null) {
      settleFrames = 2
      requestRender()
      return applied
    }
    updateWaterReflection(asset)
    lightingDirector.onMaterialChanged(asset)
    settleFrames = 2
    requestRender()
    return applied
  }

  override fun refreshExportReflection(width: Int, height: Int) {
    val asset = sample ?: return
    asset.waterPlane?.let { plane ->
      runCatching {
        waterReflection?.invalidate()
        waterReflection?.render(renderer, camera, plane, width, height, System.nanoTime(), asset::setPlanarReflection)
      }
    }
  }

  override fun onClayToggled(enabled: Boolean) {
    taaResetStage = 2
    settleFrames = 12
    requestRender()
  }

  override fun onJoystickChanged(moving: Boolean) {
    if (!moving) {
      container.removeCallbacks(settleRunnable)
      container.postDelayed(settleRunnable, 180L)
    } else {
      container.removeCallbacks(settleRunnable)
      setInteractionResolution(true)
    }
    if (cameraRig.walking != null) requestRender()
  }

  override fun onSettleAndRender(frames: Int) {
    settleFrames = frames
    requestRender()
  }

  override fun onApplyMotionQuality() {
    applyMotionQuality()
  }

  override fun captureStudioPhoto(onComplete: (Result<Map<String, Any>>) -> Unit) {
    val exporter = mediaExporter
    if (exporter == null || isDisposed || viewportWidth <= 1 || viewportHeight <= 1 || !surface.holder.surface.isValid) {
      onComplete(Result.failure(IllegalStateException("Exporter yoki viewport tayyor emas")))
      return
    }
    if (photoExportInProgress || isExporting) {
      onComplete(Result.failure(IllegalStateException("Eksport allaqachon ketmoqda")))
      return
    }
    photoExportInProgress = true
    photoWarmupFrames = 2
    pendingPhotoCallback = onComplete

    lightingDirector.setStudioExportMode(true, isPhoto = true)
    assetLibrary.setStudioExportMode(true)
    assetLibrary.updateCamera(cameraRig.currentPose(), moving = false)
    sample?.waterPlane?.let { plane ->
      runCatching {
        waterReflection?.invalidate()
        waterReflection?.render(renderer, camera, plane, viewportWidth, viewportHeight, System.nanoTime(), sample!!::setPlanarReflection)
      }
    }
    view.renderQuality = View.RenderQuality().apply { hdrColorBuffer = View.QualityLevel.MEDIUM }
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply { enabled = false }
    view.dithering = View.Dithering.TEMPORAL
    view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true
      feedback = 0.06f
      filterWidth = 1.0f
      boxClipping = View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE
      preventFlickering = true
      useYCoCg = true
    }
    view.clearFrameHistory(engine)
    requestRender()
  }

  private fun restoreViewportAfterPhotoExport() {
    photoExportInProgress = false
    photoWarmupFrames = 0
    lightingDirector.setStudioExportMode(false, isPhoto = false)
    assetLibrary.setStudioExportMode(false)
    assetLibrary.updateCamera(cameraRig.currentPose(), moving = false)
    view.renderQuality = View.RenderQuality().apply { hdrColorBuffer = View.QualityLevel.LOW }
    applyMotionQuality()
    requestRender()
  }

  override fun onRestoreViewportAfterExport() {
    lightingDirector.setStudioExportMode(false, isPhoto = false)
    assetLibrary.setStudioExportMode(false)
    view.renderQuality = View.RenderQuality().apply { hdrColorBuffer = View.QualityLevel.LOW }
    view.viewport = Viewport(0, 0, viewportWidth, viewportHeight)
    applyMotionQuality()
    waterReflection?.invalidate()
    requestRender()
  }

  override fun onRequestRender() {
    requestRender()
  }

  private fun setInteractionResolution(active: Boolean) {
    if (interactionResolution == active) return
    interactionResolution = active
    if (active) {
      settleFrames = 0
    } else {
      waterReflection?.invalidate()
    }
    applyMotionQuality()
  }

  private fun applyMotionQuality() {
    if (photoExportInProgress || isExporting) return
    val drag = interactionResolution
    val motion = drag || cameraRig.isAnimating
    val ambientLocked = !drag && !motion && wasAmbientOnly
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
      enabled = true
      homogeneousScaling = true
      // Lock scale steady during calm GPU ambient motion (clouds/water/swaying trees)
      // so dynamic resolution never oscillates and causes thin-edge or foliage shimmer.
      minScale = when {
        drag -> if (isExterior) 0.52f else 0.48f
        motion -> if (isExterior) 0.54f else 0.52f
        ambientLocked -> if (isExterior) 0.74f else 0.72f
        else -> if (isExterior) 0.64f else 0.68f
      }
      maxScale = when {
        drag -> if (isExterior) 0.74f else 0.66f
        motion -> if (isExterior) 0.78f else 0.68f
        ambientLocked -> if (isExterior) 0.74f else 0.76f
        else -> if (isExterior) 0.86f else 0.80f
      }
      sharpness = 0.55f
      quality = View.QualityLevel.MEDIUM
    }
    // Pause rotating temporal dithering during calm ambient idle so static concrete/plaster
    // walls stay 100% still; use low-cost CLAMP box-clipping during rapid drag & ACCURATE at rest.
    view.dithering = if (ambientLocked) View.Dithering.NONE else View.Dithering.TEMPORAL
    view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true
      feedback = when {
        drag -> 0.16f
        motion -> 0.24f
        ambientLocked -> 0.08f
        else -> 0.16f
      }
      filterWidth = when {
        drag -> 1.0f
        motion -> 1.05f
        ambientLocked -> 1.0f
        else -> 1.08f
      }
      boxClipping = if (drag || motion) {
        View.TemporalAntiAliasingOptions.BoxClipping.CLAMP
      } else {
        View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE
      }
      preventFlickering = true
      useYCoCg = !(drag || motion)
    }
    val settleTarget = if (isExterior) 5 else 4
    if (!motion && !ambientLocked && settleFrames < settleTarget) settleFrames = settleTarget
    lightingDirector.updateInteractiveEffects()
    requestRender()
  }

  private fun updateWaterReflection(asset: TexturedGltfAsset) {
    if (asset.waterPlane == null) {
      asset.setPlanarReflection(null)
      waterReflection?.destroy()
      waterReflection = null
      return
    }
    val reflection = waterReflection ?: VisualizationWaterReflection(engine, scene).also { waterReflection = it }
    reflection.invalidate()
  }

  private fun applyCamera() {
    cameraRig.applyCamera(viewportWidth, viewportHeight, exteriorEnvironment, waterReflection)
  }

  private fun readAsset(path: String): ByteBuffer {
    val afd = runCatching { context.assets.openFd(path) }.getOrNull()
    if (afd != null) {
      afd.use { fd ->
        val size = fd.length.toInt()
        val buffer = ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder())
        val chunk = ByteArray(64 * 1024)
        fd.createInputStream().use { input ->
          var remaining = size
          while (remaining > 0) {
            val read = input.read(chunk, 0, minOf(chunk.size, remaining))
            if (read <= 0) break
            buffer.put(chunk, 0, read)
            remaining -= read
          }
        }
        buffer.flip()
        return buffer
      }
    }
    val bytes = context.assets.open(path).use { it.readBytes() }
    return ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { flip() }
  }

  private fun requestRender() {
    if (animationFrameScheduled || ambientFrameScheduled) {
      Choreographer.getInstance().removeFrameCallback(this)
      animationFrameScheduled = false
      ambientFrameScheduled = false
      frameScheduled = false
    }
    if (isDisposed || frameScheduled) return
    frameScheduled = true
    Choreographer.getInstance().postFrameCallback(this)
  }

  /** Schedules smooth VSync-paced ambient life (clouds, water, swaying trees/grass). */
  private fun requestAmbientRender() {
    if (isDisposed || frameScheduled || animationFrameScheduled || ambientFrameScheduled) return
    ambientFrameScheduled = true
    Choreographer.getInstance().postFrameCallback(this)
  }

  override fun getView(): AndroidView = container

  override fun onNativeWindowChanged(surface: Surface) {
    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
      runCatching {
        surface.setFrameRate(
          targetDisplayRefreshRate,
          Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE,
          Surface.CHANGE_FRAME_RATE_ALWAYS,
        )
      }
    } else if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
      runCatching {
        surface.setFrameRate(targetDisplayRefreshRate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
      }
    }
    swapChain?.let { engine.destroySwapChain(it) }
    swapChain = engine.createSwapChain(surface)
    requestRender()
  }

  override fun onDetachedFromSurface() {
    mediaExporter?.cancelExport()
    swapChain?.let { engine.destroySwapChain(it); engine.flushAndWait() }
    swapChain = null
    cameraRig.resetWalkInput()
  }

  override fun onResized(width: Int, height: Int) {
    val w = width.coerceAtLeast(1)
    val h = height.coerceAtLeast(1)
    viewportWidth = w
    viewportHeight = h
    if (!isExporting) view.viewport = Viewport(0, 0, w, h)
    cameraRig.markDirty()
  }

  override fun doFrame(frameTimeNanos: Long) {
    frameScheduled = false
    animationFrameScheduled = false
    ambientFrameScheduled = false
    if (isDisposed || isExporting) return
    val chain = swapChain ?: return
    cameraRig.advanceNavigation(frameTimeNanos)
    cameraRig.stepPresentation(frameTimeNanos) { preset, azimuth, altitude ->
      lightingDirector.applyLighting(preset, "summer", azimuth, altitude, 0.0, false, interactive = true)
    }
    val asset = sample
    if (asset != null && asset.isLoading) {
      try {
        asset.update()
        if (asset.isLoading) {
          val pct = (asset.progress * 100).toInt().coerceIn(0, 100)
          updateLoadingBanner("Sahna yuklanmoqda… $pct%", pct)
          requestRender()
        } else {
          hideLoadingBanner()
          if (isCity && asset.waterPlane != null) {
            runCatching {
              context.assets.open("envs/city/shore_distance.png").use { input ->
                BitmapFactory.decodeStream(input)?.let(asset::setCityShoreline)
              }
            }.onFailure { Log.w("LumenSample", "Unable to load the city shoreline", it) }
          }
          updateWaterReflection(asset)
          lightingDirector.onAssetFinishedLoading(asset, interactionResolution)
          settleFrames = if (isExterior) 6 else 10
          Log.i("LumenSample", "Finished loading $sceneId")
        }
      } catch (error: Throwable) {
        Log.e("LumenSample", "Could not finish loading visualization sample", error)
        asset.destroy()
        sample = null
        updateLoadingBanner("Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}", null)
      }
    }
    val animNow = cameraRig.isAnimating
    if (animNow != wasCameraAnimating) {
      wasCameraAnimating = animNow
      applyMotionQuality()
    }
    applyCamera()
    val windSnap = windController.step(frameTimeNanos)
    exteriorEnvironment?.applyWind(windSnap)
    sample?.setWind(windSnap)
    val lightingAnimating = lightingDirector.stepFrameAnimations(frameTimeNanos, asset, backgroundCity)
    val floorsAnimating = asset?.buildingExplorer?.update(frameTimeNanos) == true
    val markerAnimating = teleportMarker.update(frameTimeNanos)
    val pose = cameraRig.currentPose()
    assetLibrary.updateCamera(pose, moving = interactionResolution || cameraRig.isAnimating)
    val walkActive = cameraRig.walking != null
    val interiorBusy = asset?.streamingController?.update(
      pose = pose,
      walkMode = walkActive,
      selectedFloorIndex = asset.buildingExplorer?.selectedStreamFloorIndex,
      explodeAmount = asset.buildingExplorer?.currentExplode ?: 0f,
      deferMutations = interactionResolution,
    ) { floorIdx -> asset.buildingExplorer?.offsetForFloor(floorIdx) ?: 0f } == true
    val insideInterior = asset?.streamingController?.isCameraInsideInterior == true ||
      (walkActive && asset?.buildingExplorer?.selectedFloorIndex != null)
    asset?.buildingExplorer?.setWalkIsolation(insideInterior && walkActive)
    val hlodBusy = asset?.hlodController?.update(pose, insideInterior, deferMutations = interactionResolution) == true
    exteriorEnvironment?.setInteriorOccupancy(insideInterior)
    backgroundCity?.setVisible(!insideInterior)
    val streamingBusy = interiorBusy || hlodBusy
    if (floorsAnimating) waterReflection?.invalidate()

    // Keep water reflections live and synced throughout orbit, zoom, and pan
    // (throttled to ~30 Hz during fast gestures and ~60 Hz at rest so GPU cost stays tiny).
    asset?.waterPlane?.takeUnless { lightingDirector.lightingPreview }?.let { plane ->
      try {
        val reflInterval = if (interactionResolution || cameraRig.isAnimating) 32_000_000L else 16_000_000L
        waterReflection?.render(
          renderer, camera, plane, viewportWidth, viewportHeight, frameTimeNanos, asset::setPlanarReflection,
          minIntervalNs = reflInterval,
        )
      } catch (error: Exception) {
        Log.w("LumenSample", "Unable to render planar water reflections", error)
        asset.setPlanarReflection(null)
        waterReflection?.destroy()
        waterReflection = null
      }
    }
    if (taaResetStage == 2) {
      view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply { enabled = false }
      taaResetStage = 1
    } else if (taaResetStage == 1) {
      taaResetStage = 0
      applyMotionQuality()
    }
    val curRate = activeDisplayRefreshRate()
    if (kotlin.math.abs(curRate - lastReportedRefreshRate) > 1.5f) {
      lastReportedRefreshRate = curRate
      renderer.displayInfo = Renderer.DisplayInfo().apply { refreshRate = curRate }
    }
    val frameCpuStartNs = System.nanoTime()
    if (renderer.beginFrame(chain, frameTimeNanos)) {
      renderer.render(view)
      renderer.endFrame()
      if (photoExportInProgress && pendingPhotoCallback != null) {
        if (photoWarmupFrames > 1) {
          photoWarmupFrames--
          requestRender()
          return
        }
        val cb = pendingPhotoCallback
        pendingPhotoCallback = null
        photoWarmupFrames = 0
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
      val activeMotion = interactionResolution || cameraRig.isAnimating
      val hasAmbient = asset != null && !asset.isLoading && !insideInterior &&
        (windSnap.active || asset.waterPlane != null) &&
        ((isExterior && exteriorEnvironment?.hasAmbientLife == true) || asset.waterPlane != null)
      val busyNow = lightingAnimating || floorsAnimating || markerAnimating || streamingBusy || cameraRig.isAnimating
      val ambientOnly = hasAmbient && !interactionResolution && !busyNow && settleFrames == 0
      if (ambientOnly != wasAmbientOnly) {
        wasAmbientOnly = ambientOnly
        applyMotionQuality()
      }
      if (!ambientOnly) {
        perfTracker.onFrameRendered(frameTimeNanos, System.nanoTime() - frameCpuStartNs, activeMotion, interactionResolution)
      }
      if (settleFrames > 0 && !interactionResolution) {
        settleFrames--
        requestRender()
      } else if (busyNow) {
        requestRender()
      } else if (hasAmbient) {
        // Keep ambient clouds, water waves, and swaying 3D trees running nonstop even while
        // the user holds a finger on screen, drags slowly, orbits, zooms, or pans.
        requestAmbientRender()
      }
    } else {
      requestRender()
    }
  }

  override fun dispose() {
    if (isDisposed) return
    isDisposed = true
    pendingPhotoCallback?.invoke(Result.failure(IllegalStateException("Viewport yopildi")))
    pendingPhotoCallback = null
    photoExportInProgress = false
    mediaExporter?.cancelExport()
    container.removeCallbacks(settleRunnable)
    channelBridge.dispose()
    Choreographer.getInstance().removeFrameCallback(this)
    ui.detach()
    lightingDirector.destroyPreAsset()
    assetLibrary.destroy()
    sample?.setPlanarReflection(null)
    waterReflection?.destroy()
    backgroundCity?.destroy()
    exteriorEnvironment?.destroy()
    teleportMarker.destroy()
    sample?.destroy()
    lightingDirector.destroyPostAsset()
    scene.skybox = null
    skybox?.let { engine.destroySkybox(it) }
    skyboxTexture?.let { engine.destroyTexture(it) }
    lightingDirector.destroyPostProcessing()
    engine.destroyView(view)
    engine.destroyScene(scene)
    engine.destroyRenderer(renderer)
    engine.destroyCameraComponent(cameraEntity)
    EntityManager.get().destroy(cameraEntity)
    engine.destroy()
  }
}
