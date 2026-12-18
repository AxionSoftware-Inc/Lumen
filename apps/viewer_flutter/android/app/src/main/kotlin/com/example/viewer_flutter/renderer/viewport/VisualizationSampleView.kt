package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.graphics.BitmapFactory
import android.util.Log
import android.view.Choreographer
import android.view.Surface
import android.view.SurfaceView
import android.view.View as AndroidView
import android.widget.FrameLayout
import android.widget.TextView
import com.example.viewer_flutter.renderer.city.VisualizationBackgroundCity
import com.example.viewer_flutter.renderer.environment.PROCEDURAL_SKY_LAYER
import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.environment.WATER_LAYER
import com.example.viewer_flutter.renderer.export.VisualizationMediaExporter
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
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
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel

internal class VisualizationSampleFactory(
  private val messenger: BinaryMessenger? = null,
) : PlatformViewFactory(io.flutter.plugin.common.StandardMessageCodec.INSTANCE) {
  override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
    val map = args as? Map<*, *>
    val sceneId = map?.get("scene") as? String ?: "interior"
    val assetPath = map?.get("assetPath") as? String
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
  private val loadingLabel = TextView(context)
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
  private var rawSceneBounds: com.google.android.filament.Box? = null
  override var waterReflection: VisualizationWaterReflection? = null
  override var mediaExporter: VisualizationMediaExporter? = null

  private val isCity = isExterior && filePath == null &&
    (sceneId == "city" || assetPath?.endsWith("/city.glb", ignoreCase = true) == true)

  override var isDisposed = false
  override var viewportWidth = 1
  override var viewportHeight = 1
  private var frameScheduled = false
  private var animationFrameScheduled = false
  private var interactionResolution = false
  private var wasCameraAnimating = false
  private var settleFrames = 0
  private var taaResetStage = 0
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
    )
  }
  private val channelBridge: VisualizationChannelBridge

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
    container.addView(surface, FrameLayout.LayoutParams(-1, -1))
    loadingLabel.apply {
      text = "Sahna yuklanmoqda…"
      textSize = 15f
      setTextColor(0xFFF4F6FA.toInt())
      setBackgroundColor(0xB8141820.toInt())
      setPadding(36, 20, 36, 20)
    }
    container.addView(
      loadingLabel,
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
    renderer.displayInfo = Renderer.DisplayInfo().apply {
      refreshRate = targetDisplayRefreshRate
    }
    renderer.frameRateOptions = Renderer.FrameRateOptions().apply {
      interval = 1f
      headRoomRatio = 0.08f
      scaleRate = 0.40f
      history = 3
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
    mediaExporter = VisualizationMediaExporter(context, engine, renderer, view)
    view.setVisibleLayers(WATER_LAYER or PROCEDURAL_SKY_LAYER, WATER_LAYER or PROCEDURAL_SKY_LAYER)
    view.dithering = View.Dithering.TEMPORAL
    view.renderQuality = View.RenderQuality().apply {
      hdrColorBuffer = if (isExterior) View.QualityLevel.MEDIUM else View.QualityLevel.LOW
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

  private fun loadInitialScene() {
    val cacheIdentity = buildCacheIdentity()
    val sourceFile = filePath?.takeIf { it.isNotBlank() }?.let(::File)
    val featureLevel = engine.activeFeatureLevel
    Thread({
      try {
        val prewarmThread = Thread({
          VisualizationSky.prewarmShaders(featureLevel)
          VisualizationOptics.prewarmShaders(featureLevel, includeWater = isExterior)
          if (isExterior) {
            ViewportMaterial.prewarmShaders(featureLevel)
            VisualizationAutoFacade.prewarmShaders(featureLevel)
            ViewportMaterial.prewarmBundledEtc2(
              openAsset = { path -> context.assets.open("flutter_assets/$path") },
              presets = listOf(ViewportMaterial.ASPHALT, ViewportMaterial.CONCRETE, ViewportMaterial.LIMESTONE),
            )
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
            if (!isDisposed) loadingLabel.text = "$stage ($pct%)"
          }
        }
        runCatching { prewarmThread.join(12_000L) }
        container.post {
          if (!isDisposed) finishSceneInitialization(opt)
        }
      } catch (error: Throwable) {
        Log.e("LumenSample", "Could not prepare visualization sample", error)
        container.post {
          if (!isDisposed) {
            loadingLabel.text = "Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}"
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
        initUnifiedEnvironment(rawBounds)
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
        )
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
      loadingLabel.text = "Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}"
    }
  }

  private fun buildCacheIdentity(): String = when {
    !filePath.isNullOrBlank() -> File(filePath).let { f -> "$filePath|${f.length()}|${f.lastModified()}" }
    !assetPath.isNullOrBlank() -> "asset:$assetPath"
    else -> "scene:$sceneId"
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
    else -> readAsset("flutter_assets/assets/visualization/interior.glb")
  }

  private fun initUnifiedEnvironment(rawBounds: com.google.android.filament.Box) {
    rawSceneBounds = rawBounds
    // Load the photorealistic sky, sun disc, and ground; procedural background cities remain
    // off by default and are lazy-built only if the user toggles them on.
    val environment = VisualizationEnvironment(
      engine, scene, rawBounds,
      castEntourageShadows = isExterior,
      includeEntourage = isExterior,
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

  override fun onRestoreViewportAfterExport() {
    view.viewport = Viewport(0, 0, viewportWidth, viewportHeight)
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
    val drag = interactionResolution
    val motion = drag || cameraRig.isAnimating
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
      enabled = true
      homogeneousScaling = true
      minScale = when {
        drag -> if (isExterior) 0.35f else 0.38f
        motion -> if (isExterior) 0.46f else 0.44f
        else -> if (isExterior) 0.55f else 0.78f
      }
      maxScale = when {
        drag -> if (isExterior) 0.45f else 0.48f
        motion -> if (isExterior) 0.62f else 0.58f
        else -> if (isExterior) 1.0f else 0.90f
      }
      sharpness = 0.50f
      quality = if (drag) View.QualityLevel.LOW else View.QualityLevel.MEDIUM
    }
    view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true
      feedback = when {
        drag -> 0.12f
        motion -> 0.22f
        else -> 0.34f
      }
      filterWidth = when {
        drag -> 0.90f
        motion -> 1.05f
        else -> 1.15f
      }
      boxClipping = if (drag) {
        View.TemporalAntiAliasingOptions.BoxClipping.NONE
      } else {
        View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE
      }
      preventFlickering = true
      useYCoCg = !drag
    }
    val settleTarget = if (isExterior) 6 else 10
    if (!motion && settleFrames < settleTarget) settleFrames = settleTarget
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
    if (animationFrameScheduled) {
      Choreographer.getInstance().removeFrameCallback(this)
      animationFrameScheduled = false
      frameScheduled = false
    }
    if (isDisposed || frameScheduled) return
    frameScheduled = true
    Choreographer.getInstance().postFrameCallback(this)
  }

  override fun getView(): AndroidView = container

  override fun onNativeWindowChanged(surface: Surface) {
    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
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
          loadingLabel.text = "Sahna yuklanmoqda… ${(asset.progress * 100).toInt().coerceIn(0, 100)}%"
          requestRender()
        } else {
          loadingLabel.visibility = AndroidView.GONE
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
        loadingLabel.text = "Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}"
      }
    }
    val animNow = cameraRig.isAnimating
    if (animNow != wasCameraAnimating) {
      wasCameraAnimating = animNow
      applyMotionQuality()
    }
    applyCamera()
    val lightingAnimating = lightingDirector.stepFrameAnimations(frameTimeNanos, asset, backgroundCity)
    val floorsAnimating = asset?.buildingExplorer?.update(frameTimeNanos) == true
    val pose = cameraRig.currentPose()
    val interiorBusy = asset?.streamingController?.update(
      pose = pose,
      walkMode = cameraRig.walking != null,
      selectedFloorIndex = asset.buildingExplorer?.selectedFloorIndex,
      explodeAmount = asset.buildingExplorer?.currentExplode ?: 0f,
    ) { floorIdx -> asset.buildingExplorer?.offsetForFloor(floorIdx) ?: 0f } == true
    val insideInterior = asset?.streamingController?.isCameraInsideInterior == true
    val hlodBusy = asset?.hlodController?.update(pose, insideInterior) == true
    exteriorEnvironment?.setInteriorOccupancy(insideInterior)
    val streamingBusy = interiorBusy || hlodBusy
    if (floorsAnimating) waterReflection?.invalidate()

    if (!interactionResolution && !cameraRig.isAnimating) {
      asset?.waterPlane?.takeUnless { lightingDirector.lightingPreview }?.let { plane ->
        try {
          waterReflection?.render(renderer, camera, plane, viewportWidth, viewportHeight, frameTimeNanos, asset::setPlanarReflection)
        } catch (error: Exception) {
          Log.w("LumenSample", "Unable to render planar water reflections", error)
          asset.setPlanarReflection(null)
          waterReflection?.destroy()
          waterReflection = null
        }
      }
    }
    if (taaResetStage == 2) {
      view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply { enabled = false }
      taaResetStage = 1
    } else if (taaResetStage == 1) {
      taaResetStage = 0
      applyMotionQuality()
    }
    val frameCpuStartNs = System.nanoTime()
    if (renderer.beginFrame(chain, frameTimeNanos)) {
      renderer.render(view)
      renderer.endFrame()
      val activeMotion = interactionResolution || cameraRig.isAnimating
      perfTracker.onFrameRendered(frameTimeNanos, System.nanoTime() - frameCpuStartNs, activeMotion, interactionResolution)
      if (settleFrames > 0 && !interactionResolution) {
        settleFrames--
        requestRender()
      }
      if (lightingAnimating || floorsAnimating || streamingBusy || cameraRig.isAnimating) {
        requestRender()
      }
    } else {
      requestRender()
    }
  }

  override fun dispose() {
    if (isDisposed) return
    isDisposed = true
    mediaExporter?.cancelExport()
    container.removeCallbacks(settleRunnable)
    channelBridge.dispose()
    Choreographer.getInstance().removeFrameCallback(this)
    ui.detach()
    lightingDirector.destroyPreAsset()
    sample?.setPlanarReflection(null)
    waterReflection?.destroy()
    backgroundCity?.destroy()
    exteriorEnvironment?.destroy()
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
