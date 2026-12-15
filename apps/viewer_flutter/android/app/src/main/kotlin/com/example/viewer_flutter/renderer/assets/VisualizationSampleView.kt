package com.example.viewer_flutter

import android.content.Context
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Choreographer
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceView
import android.view.ViewConfiguration
import android.view.View as AndroidView
import android.widget.FrameLayout
import android.widget.TextView
import com.google.android.filament.Box
import com.google.android.filament.Camera
import com.google.android.filament.ColorGrading
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Filament
import com.google.android.filament.IndexBuffer
import com.google.android.filament.LightManager
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Renderer
import com.google.android.filament.SwapChain
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.View
import com.google.android.filament.Viewport
import com.google.android.filament.android.UiHelper
import com.google.android.filament.filamat.MaterialBuilder
import com.google.android.filament.utils.KTX1Loader
import com.google.android.filament.utils.Utils
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.io.File
import java.io.RandomAccessFile
import kotlin.math.cos
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

internal class VisualizationSampleFactory(
  private val messenger: BinaryMessenger? = null,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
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
    )
  }
}

/** A self-contained PBR preview. All Filament calls run on the UI/render thread. */
internal class VisualizationSampleView(
  private val context: Context,
  private val messenger: BinaryMessenger? = null,
  platformViewId: Int = 0,
  private val sceneId: String,
  private val assetPath: String? = null,
  private val filePath: String? = null,
  private val projectKey: String? = null,
  private val isExterior: Boolean = false,
) : PlatformView, UiHelper.RendererCallback, Choreographer.FrameCallback {
  private val container = FrameLayout(context)
  private val surface = SurfaceView(context)
  private val loadingLabel = TextView(context)
  private val ui = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)
  private val engine: Engine
  private val renderer: com.google.android.filament.Renderer
  private val scene: com.google.android.filament.Scene
  private val view: View
  private val camera: Camera
  private var lowSun = false
  private val cameraEntity: Int
  private val sun: Int
  private var aoRadius = 0.25f
  private var aoIntensity = 0.95f
  private var baseSceneDistance = 10.0
  private val interiorLights = mutableListOf<Int>()
  private var interiorWindowSpot: Int = 0
  private var interiorKeySpot: Int = 0
  private var interiorCeilingLight: Int = 0
  private var interiorRefD2: Float = 1f
  private var interiorFloorY: Float = 0f
  private var interiorCeilingY: Float = 3.0f
  private var interiorWindowAngle: Double = 0.65
  private var interiorWindowDirX: Float = 0.796f
  private var interiorWindowDirZ: Float = 0.605f
  private var interiorPrimaryShadowDir = floatArrayOf(-0.62f, -0.64f, -0.45f)
  private var swapChain: SwapChain? = null
  private var sample: TexturedGltfAsset? = null
  private var ibl: com.google.android.filament.IndirectLight? = null
  private var iblTexture: com.google.android.filament.Texture? = null
  private var usesUrbanLight = false
  private var skybox: com.google.android.filament.Skybox? = null
  private var skyboxTexture: com.google.android.filament.Texture? = null
  private var exteriorEnvironment: VisualizationEnvironment? = null
  private var interiorAtmosphere: VisualizationInteriorAtmosphere? = null
  private var backgroundCity: VisualizationBackgroundCity? = null
  private val isCity = isExterior && listOfNotNull(filePath, assetPath, sceneId).any {
    File(it).nameWithoutExtension.equals("city", ignoreCase = true)
  }
  private var waterReflection: VisualizationWaterReflection? = null
  private val buildingLighting = VisualizationBuildingLighting()
  private val lightingAnimator = VisualizationLightingAnimator()
  private val globalIllumination by lazy { VisualizationGlobalIllumination(engine, scene) }
  private val bounceRig by lazy { VisualizationBounceRig(engine, scene) }
  private val postProcessing by lazy { VisualizationPostProcessing(engine, view) }
  private val settleRunnable = Runnable { if (!disposed) setInteractionResolution(false) }
  private var bakedShadowEntity: Int = 0
  private var bakedShadowVertexBuffer: VertexBuffer? = null
  private var bakedShadowIndexBuffer: IndexBuffer? = null
  private var bakedShadowMaterial: Material? = null
  private var bakedShadowMaterialInstance: MaterialInstance? = null
  private var bakedShadowTexture: Texture? = null
  private var sunDirection = floatArrayOf(-0.42f, -0.78f, -0.46f)
  private val lightingChannel: MethodChannel? = messenger?.let {
    MethodChannel(it, "lumen/visualization_lighting")
  }
  private val materialChannel = messenger?.let { MethodChannel(it, "lumen/visualization_materials/$platformViewId") }
  private val navigationChannel = messenger?.let { MethodChannel(it, "lumen/visualization_navigation/$platformViewId") }
  private data class Flight(
    val from: VisualizationCameraPose,
    val to: VisualizationCameraPose,
    var start: Long = 0L,
    val durationNs: Double = 1_850_000_000.0,
  )
  private var flight: Flight? = null
  private var flightPose: VisualizationCameraPose? = null
  private val flightQueue = ArrayDeque<VisualizationCameraPose>()
  private var walking: VisualizationCameraPose? = null
  private var orbitBeforeWalk: VisualizationCameraPose? = null
  private var bookmarks: VisualizationCameraBookmarks? = null
  private var interiorNavigator: VisualizationInteriorNavigator? = null
  private var entrance: VisualizationCameraPose? = null
  private var walkRight = 0.0
  private var walkForward = 0.0
  private var lastNavigationFrame = 0L
  private val pickHandler = Handler(Looper.getMainLooper())
  private var pickGeneration = 0L
  private var materialMode = false
  private var tapX = 0f
  private var tapY = 0f
  private var touchMoved = false
  private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
  private var disposed = false
  private var frameScheduled = false
  private var animationFrameScheduled = false
  private var cameraDirty = true
  private val orbit = VisualizationOrbitController()
  private var center = floatArrayOf(0f, 0f, 0f)
  private var panMode = false
  private var viewportWidth = 1
  private var viewportHeight = 1
  private var projectionAspect = 0.0
  private var projectionDistance = 0.0
  private var lastX = 0f
  private var lastY = 0f
  private var lastSpan = 0f
  private var lastPointerCount = 0
  private val minimumPinchSpan = 24f * context.resources.displayMetrics.density
  private var interactionResolution = false
  private var lightingPreview = false
  private var settleFrames = 0
  private var fixtureGlow = 0f
  private var mediaExporter: VisualizationMediaExporter? = null
  private var presentationMode = false
  private var presentationLastNanos = 0L
  private var presentationElapsed = 0.0
  private var presentationStartYaw = 0.0
  private var lastPresentationLightAlt = Double.NaN
  private var perfWindowStartNs = 0L
  private var perfFrameCount = 0
  private var perfCpuRenderNs = 0L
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

  init {
    container.addView(surface, FrameLayout.LayoutParams(-1, -1))
    loadingLabel.apply {
      text = "Sahna yuklanmoqda…"
      textSize = 18f
      setTextColor(android.graphics.Color.DKGRAY)
      setPadding(32, 100, 32, 32)
    }
    container.addView(loadingLabel)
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
      headRoomRatio = 0.05f
      scaleRate = 0.35f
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
    postProcessing.installInitial(isExterior)
    view.renderQuality = View.RenderQuality().apply {
      hdrColorBuffer = if (isExterior) View.QualityLevel.MEDIUM else View.QualityLevel.LOW
    }
    updateBloom()
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
      enabled = true
      homogeneousScaling = true
      minScale = if (isExterior) 0.55f else 0.78f
      maxScale = 1.0f
      sharpness = 0.55f
      quality = View.QualityLevel.MEDIUM
    }
    // Temporal Anti-Aliasing (TAA) eliminates sub-pixel edge and window-line
    // shimmering without paying for a redundant FXAA or 2x MSAA pass.
    view.antiAliasing = View.AntiAliasing.NONE
    view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true
      feedback = 0.12f
      filterWidth = 1.0f
      preventFlickering = true
      useYCoCg = true
    }
    view.multiSampleAntiAliasingOptions = View.MultiSampleAntiAliasingOptions().apply {
      enabled = false
    }
    globalIllumination.applySoftShadows(view, contactHardening = !isExterior)
    globalIllumination.applyGtao(view, true, aoRadius, aoIntensity, sunDirection, baseSceneDistance, isExterior = isExterior)
    view.setShadowingEnabled(true)
    setScreenSpaceReflections(true)
    sun = EntityManager.get().create()
    try {
      loadEnvironmentLight()
      val initialIblIntensity = if (isExterior) 55000f else 10800f
      val giLight = globalIllumination.updateIndirectLight(
        reflectionCubemap = iblTexture,
        intensity = initialIblIntensity,
        sunDirection = sunDirection,
        altitudeDegrees = 38.0,
        preset = "day",
        season = "summer",
        skyWarmth = 0.50f,
        skyTint = "natural",
        isExterior = isExterior,
        forceRebuild = true,
      )
      if (giLight != null) {
        ibl?.let { engine.destroyIndirectLight(it) }
        ibl = null
      } else {
        ibl?.intensity = initialIblIntensity
        scene.indirectLight = ibl
      }
      val bytes = when {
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
      sample = TexturedGltfAsset.load(
        engine, scene, bytes, context.getSharedPreferences("visualization_materials", Context.MODE_PRIVATE),
        projectKey?.let { "lumen-project:$it" } ?: filePath ?: assetPath ?: sceneId, isExterior,
      ) { path -> context.assets.open("flutter_assets/$path") }
      sample?.bounds?.let { rawBounds ->
        val bounds = if (!isExterior) computeInteriorRoomBounds(sample!!, rawBounds) else rawBounds
        center = bounds.center
        val half = bounds.halfExtent
        // Strong contact AO proportional to room/model height so objects feel grounded on the floor.
        aoRadius = if (isExterior) {
          (half[1] * 0.085f).coerceIn(0.18f, 2.5f)
        } else {
          (half[1] * 0.28f).coerceIn(0.32f, 0.78f)
        }
        aoIntensity = if (isExterior) 1.65f else 1.95f
        globalIllumination.applyGtao(
          view = view,
          enabled = true,
          radius = aoRadius,
          intensity = aoIntensity,
          sunDirection = sunDirection,
          sceneDistance = baseSceneDistance,
          isExterior = isExterior,
        )
        // Always load the unified photorealistic sky, sun disc, ground, and background city
        // so interior windows look out onto the exact same world as exterior scenes.
        val environment = VisualizationEnvironment(
          engine, scene, rawBounds,
          castEntourageShadows = isExterior,
          includeEntourageAndFoliage = isExterior,
        )
        try {
          environment.load()
          exteriorEnvironment = environment
          val bgCity = VisualizationBackgroundCity(engine, scene, rawBounds)
          try {
            bgCity.load()
            backgroundCity = bgCity
          } catch (error: Exception) {
            bgCity.destroy()
            Log.w("LumenSample", "Could not initialize background city", error)
          }
        } catch (error: Exception) {
          environment.destroy()
          Log.e("LumenSample", "Could not initialize the unified environment", error)
        }
        val rawHalf = rawBounds.halfExtent
        val rawMaxExtent = max(rawHalf[0], max(rawHalf[1], rawHalf[2])).toDouble().coerceAtLeast(1.0)
        val unifiedMaxDist = max(350.0, rawMaxExtent * 8.0)
        if (!isExterior) {
          val windowAngle = computeInteriorWindowAngle(sample!!, center)
          interiorWindowAngle = windowAngle
          // Use a room-oriented prefiltered interior cubemap so kettles, appliances, and floors
          // reflect warm room walls and daylight windows rather than an outdoor sky dome.
          runCatching {
            VisualizationInteriorIbl.build(engine, windowAngle)
          }.onSuccess { interiorCubemap ->
            iblTexture?.let(engine::destroyTexture)
            iblTexture = interiorCubemap
            globalIllumination.updateIndirectLight(
              reflectionCubemap = interiorCubemap,
              intensity = initialIblIntensity,
              sunDirection = sunDirection,
              altitudeDegrees = 38.0,
              preset = "day",
              season = "summer",
              skyWarmth = 0.50f,
              skyTint = "natural",
              isExterior = false,
              forceRebuild = true,
            )
          }.onFailure {
            Log.w("LumenSample", "Could not build interior reflection cubemap", it)
          }
          addInteriorLights(half, windowAngle)
          bounceRig.install(
            center = center,
            half = half,
            windowYaw = windowAngle,
            fixturePositions = sample?.interiorFixturePositions ?: emptyList(),
          )
          // Cross-lit camera angle (~62 deg from window normal) so directional window shadows
          // stretch visibly across the floor instead of hiding directly behind furniture.
          val initialYaw = windowAngle + 1.08
          val roomMinSpan = kotlin.math.min(half[0], half[2]).toDouble().coerceAtLeast(1.0)
          val initialDist = (roomMinSpan * 0.58).coerceIn(1.0, 2.6)
          orbit.configure(
            roomCenter = center,
            initialYaw = initialYaw,
            initialPitch = 0.16,
            initialDistance = initialDist,
            minDist = 0.15,
            maxDist = unifiedMaxDist,
            floorY = exteriorEnvironment?.groundY,
          )
        } else {
          val maxExtent = max(half[0], max(half[1], half[2])).toDouble().coerceAtLeast(1.0)
          orbit.configure(
            roomCenter = center,
            initialYaw = 0.72,
            initialPitch = 0.28,
            initialDistance = maxExtent * 2.2,
            minDist = (maxExtent * 0.02).coerceIn(0.15, 25.0),
            maxDist = unifiedMaxDist,
            floorY = exteriorEnvironment?.groundY,
          )
        }
        baseSceneDistance = orbit.distance
        createSun()
        val floor = exteriorEnvironment?.groundY?.toDouble() ?: (center[1] - half[1]).toDouble()
        val overview = orbitPose()
        val entry = if (isExterior) {
          entranceCamera(center[0].toDouble(), floor, center[2].toDouble(), half[2], false)
        } else {
          overview.copy(focusDistance = 1.6, walk = false)
        }
        entrance = entry
        if (!isExterior) {
          interiorNavigator = sample?.createInteriorNavigator(overview.x, overview.y, overview.z)
        }
        val side = if (isExterior) entry.copy(
          x = center[0] + half[0] + 3.0, z = entry.z + 2.0, yaw = 0.75,
        ) else entry.copy(yaw = -Math.PI / 2.0)
        val key = projectKey?.let { "lumen-project:$it" }
          ?: filePath?.let { path -> File(path).let { "$path:${it.length()}:${it.lastModified()}" } }
          ?: assetPath ?: sceneId
        bookmarks = VisualizationCameraBookmarks(
          context.getSharedPreferences("visualization_cameras", Context.MODE_PRIVATE), key,
          listOf(
            VisualizationCameraBookmark("overview", "Umumiy", overview),
            VisualizationCameraBookmark("entry", if (isExterior) "Kirish" else "Interyer", entry),
            VisualizationCameraBookmark("side", if (isExterior) "Hovli" else "Qarama-qarshi", side),
          ),
        )
        setScreenSpaceReflections(true)
        Log.i("LumenSample", "Loaded $sceneId (exterior=$isExterior) center=${center.contentToString()} half=${half.contentToString()} distance=${orbit.distance}")
      }
      if (exteriorEnvironment == null) {
        if (skybox == null) {
          skyboxTexture = KTX1Loader.createTexture(engine, readAsset("envs/daylight/daylight_skybox.ktx"))
          skybox = com.google.android.filament.Skybox.Builder()
            .environment(skyboxTexture!!).build(engine)
          scene.skybox = skybox
        }
      } else {
        // Keep the procedural atmospheric sky (blue sky, sun disk, clouds) visible
        // while using the 360° HDRI cubemap for crisp glass/metal reflections.
        exteriorEnvironment?.setProceduralSkyVisible(true)
        // For interiors, align initial sun azimuth with the detected window (+14° diagonal slant)
        // at 26° altitude so sunlight streams directly through the window into the room.
        val initAzimuth = if (isExterior) 248.0 else (Math.toDegrees(interiorWindowAngle) + 14.0)
        val initAltitude = if (isExterior) 16.0 else 26.0
        applyLighting("daylight", "summer", initAzimuth, initAltitude, 0.0, false)
      }
      updateCamera()
    } catch (error: Throwable) {
      Log.e("LumenSample", "Could not load visualization sample", error)
      loadingLabel.text = "Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}"
    }
    surface.setOnTouchListener { _, event ->
      if (flight != null || mediaExporter?.isExporting == true) return@setOnTouchListener true
      when (event.actionMasked) {
        MotionEvent.ACTION_DOWN -> {
          if (presentationMode) {
            presentationMode = false
            presentationLastNanos = 0L
            applyMotionQuality()
            navigationChannel?.invokeMethod("presentation", false)
          }
          container.removeCallbacks(settleRunnable)
          tapX = event.x
          tapY = event.y
          touchMoved = false
          updateGesture(event, applyMovement = false)
          setInteractionResolution(true)
        }
        MotionEvent.ACTION_POINTER_DOWN -> {
          touchMoved = true
          updateGesture(event, applyMovement = false)
        }
        MotionEvent.ACTION_POINTER_UP -> updateGesture(event, applyMovement = false, skip = event.actionIndex)
        MotionEvent.ACTION_MOVE -> {
          if (!materialMode || touchMoved) {
            updateGesture(event, applyMovement = true)
          } else if (hypot(event.x - tapX, event.y - tapY) > touchSlop) {
            touchMoved = true
            updateGesture(event, applyMovement = false)
          }
        }
        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
          lastPointerCount = 0
          container.removeCallbacks(settleRunnable)
          container.postDelayed(settleRunnable, 240L)
          if (event.actionMasked == MotionEvent.ACTION_UP && !touchMoved) {
            if (materialMode) {
              pickMaterial(event.x.toInt(), event.y.toInt()) { selection ->
                if (!disposed && materialMode) materialChannel?.invokeMethod("selection", selection)
              }
            } else if (walking != null) {
              teleportToTap(event.x.toInt(), event.y.toInt())
            }
          }
        }
      }
      true
    }
    lightingChannel?.setMethodCallHandler { call, result ->
      if (disposed || mediaExporter?.isExporting == true) {
        result.success(null)
        return@setMethodCallHandler
      }
      when (call.method) {
        "setLighting" -> {
          val args = call.arguments as? Map<*, *>
          val preset = args?.get("preset") as? String ?: "daylight"
          val season = args?.get("season") as? String ?: "summer"
          val azimuth = (args?.get("azimuthDegrees") as? Number)?.toDouble() ?: 215.0
          val altitude = (args?.get("altitudeDegrees") as? Number)?.toDouble() ?: 46.0
          val exposureBias = (args?.get("exposureBias") as? Number)?.toDouble() ?: 0.0
          val cloudCover = (args?.get("cloudCover") as? Number)?.toFloat() ?: 0.45f
          val skyHaze = (args?.get("skyHaze") as? Number)?.toFloat() ?: 0.40f
          val skyWarmth = (args?.get("skyWarmth") as? Number)?.toFloat() ?: 0.50f
          val skyTint = args?.get("skyTint") as? String ?: "natural"
          val lightDensity = (args?.get("buildingLightDensity") as? Number)?.toFloat()
          val lightIntensity = (args?.get("buildingLightIntensity") as? Number)?.toFloat()
          val lightWarmth = (args?.get("buildingLightWarmth") as? Number)?.toFloat()
          if (lightDensity != null || lightIntensity != null || lightWarmth != null) {
            buildingLighting.configure(
              density = lightDensity ?: buildingLighting.density,
              intensity = lightIntensity ?: buildingLighting.intensity,
              warmth = lightWarmth ?: buildingLighting.warmth,
            )
          }
          val reBakeShadows = args?.get("reBakeShadows") as? Boolean ?: false
          val interactive = args?.get("interactive") as? Boolean ?: false
          val animate = args?.get("animate") as? Boolean ?: !interactive
          applyLighting(
            preset = preset,
            season = season,
            azimuthDegrees = azimuth,
            altitudeDegrees = altitude,
            exposureBias = exposureBias,
            reBakeShadows = reBakeShadows,
            cloudCover = cloudCover,
            skyHaze = skyHaze,
            skyWarmth = skyWarmth,
            skyTint = skyTint,
            interactive = interactive,
            animate = animate,
          )
          result.success(null)
        }
        "setGround" -> {
          exteriorEnvironment?.setSurface(call.arguments as? String ?: "site")
          requestRender()
          result.success(null)
        }
        "setBackgroundCity" -> {
          val enabled = call.arguments as? Boolean ?: true
          backgroundCity?.setVisible(enabled)
          waterReflection?.invalidate()
          settleFrames = 2
          requestRender()
          result.success(null)
        }
        "setCityConfig" -> {
          val args = call.arguments as? Map<*, *>
          val heightScale = (args?.get("heightScale") as? Number)?.toFloat() ?: 1.0f
          val roadsEnabled = args?.get("roadsEnabled") as? Boolean ?: true
          val streetLightIntensity = (args?.get("streetLightIntensity") as? Number)?.toFloat() ?: 1.0f
          backgroundCity?.configure(heightScale, roadsEnabled, streetLightIntensity)
          waterReflection?.invalidate()
          settleFrames = 2
          requestRender()
          result.success(null)
        }
        "setPanMode" -> {
          panMode = call.arguments == true
          lastPointerCount = 0
          result.success(null)
        }
        else -> result.notImplemented()
      }
    }
    materialChannel?.setMethodCallHandler { call, result ->
      if (disposed || mediaExporter?.isExporting == true) {
        result.success(null)
        return@setMethodCallHandler
      }
      when (call.method) {
        "catalog" -> result.success(ViewportMaterial.catalog())
        "setMode" -> {
          materialMode = call.arguments == true
          view.isTransparentPickingEnabled = materialMode
          pickGeneration++
          result.success(null)
        }
        "apply" -> {
          val id = call.argument<Int>("material")
          val settings = call.argument<Map<String, Number>>("finish")?.let {
            MaterialFinish.from(it["scale"], it["relief"], it["roughness"])
          }
          result.success(id?.let { applyMaterialChange(it, call.argument<String>("preset"), settings) })
        }
        "drop" -> {
          val preset = call.argument<String>("preset")
          val x = call.argument<Double>("x")
          val y = call.argument<Double>("y")
          if (preset == null || x == null || y == null || !materialMode ||
            x < 0 || x >= 1 || y < 0 || y >= 1 || !x.isFinite() || !y.isFinite()
          ) {
            result.success(null)
          } else {
            pickMaterial(
              (x * viewportWidth).toInt(),
              (y * viewportHeight).toInt(),
              cancelled = { result.success(null) },
            ) { selection ->
              val id = selection?.get("id") as? Int
              result.success(id?.let { applyMaterialChange(it, preset) })
            }
          }
        }
        else -> result.notImplemented()
      }
    }
    navigationChannel?.setMethodCallHandler { call, result ->
      if (disposed) {
        result.success(null)
        return@setMethodCallHandler
      }
      if (mediaExporter?.isExporting == true && call.method != "cancelExport") {
        result.error("busy", "Video eksport ketmoqda", null)
        return@setMethodCallHandler
      }
      when (call.method) {
        "setWalk" -> {
          stopFlight()
          val spawn = entrance
          if (call.arguments == true && spawn != null && walking == null) {
            orbitBeforeWalk = orbitPose()
            walking = spawn
          } else if (call.arguments != true && walking != null) {
            walking = null
            orbitBeforeWalk?.let(::setPose)
            orbitBeforeWalk = null
          }
          resetWalkInput()
          lastPointerCount = 0
          setScreenSpaceReflections(true)
          publishNavigation(false)
          updateCamera()
          result.success(walking != null)
        }
        "joystick" -> {
          val right = call.argument<Double>("right")?.takeIf { it.isFinite() } ?: 0.0
          val forward = call.argument<Double>("forward")?.takeIf { it.isFinite() } ?: 0.0
          val scale = max(1.0, hypot(right, forward))
          walkRight = right / scale
          walkForward = forward / scale
          val moving = walkRight != 0.0 || walkForward != 0.0
          if (!moving) {
            lastNavigationFrame = 0L
            container.removeCallbacks(settleRunnable)
            container.postDelayed(settleRunnable, 180L)
          } else {
            container.removeCallbacks(settleRunnable)
            setInteractionResolution(true)
          }
          if (walking != null) requestRender()
          result.success(null)
        }
        "getRooms" -> {
          val list = interiorNavigator?.rooms?.map {
            mapOf("id" to it.id, "name" to it.name)
          } ?: emptyList()
          result.success(list)
        }
        "goToRoom" -> {
          val roomId = call.arguments as? String
          val room = interiorNavigator?.rooms?.firstOrNull { it.id == roomId }
          if (room != null) {
            beginFlight(listOf(room.pose))
          }
          result.success(room != null)
        }
        "getFloors" -> {
          val explorer = sample?.buildingExplorer
          result.success(
            mapOf(
              "count" to (explorer?.floorCount ?: 0),
              "labels" to (explorer?.floorLabels ?: emptyList<String>()),
              "selected" to explorer?.selectedFloorIndex,
              "explode" to (explorer?.targetExplode ?: 0f).toDouble(),
            ),
          )
        }
        "setExplode" -> {
          val amount = (call.arguments as? Number)?.toFloat() ?: 0f
          sample?.buildingExplorer?.setExplode(amount)
          waterReflection?.invalidate()
          settleFrames = 4
          requestRender()
          result.success(null)
        }
        "selectFloor" -> {
          val index = (call.arguments as? Number)?.toInt()
          val explorer = sample?.buildingExplorer
          explorer?.selectFloor(index)
          if (index != null) {
            explorer?.focusPoseForFloor(index, orbit.yaw)?.let { beginFlight(listOf(it)) }
          } else {
            beginFlight(listOf(orbitPose()))
          }
          waterReflection?.invalidate()
          settleFrames = 4
          requestRender()
          result.success(null)
        }
        "enterFloor" -> {
          val index = (call.arguments as? Number)?.toInt()
          val explorer = sample?.buildingExplorer
          val targetIndex = index ?: explorer?.selectedFloorIndex ?: 0
          explorer?.setExplode(0f)
          explorer?.selectFloor(targetIndex)
          val approachPose = explorer?.approachPoseForFloor(targetIndex, orbit.yaw)
          val walkPose = explorer?.walkPoseForFloor(targetIndex, orbit.yaw)
          if (walkPose != null) {
            beginFlight(listOfNotNull(approachPose, walkPose))
          }
          waterReflection?.invalidate()
          settleFrames = 4
          requestRender()
          result.success(walkPose != null)
        }
        "list", "save", "remove" -> {
          val library = bookmarks
          when (call.method) {
            "save" -> library?.save(call.arguments as? String, currentPose())
            "remove" -> (call.arguments as? String)?.let { library?.remove(it) }
          }
          result.success(library?.all()?.map { it.message() } ?: emptyList<Map<String, Any>>())
        }
        "travel" -> {
          val to = bookmarks?.all()?.firstOrNull { it.id == call.arguments }?.pose
          if (to != null) beginFlight(listOf(to))
          result.success(to != null)
        }
        "play" -> {
          val route = bookmarks?.tour().orEmpty()
          if (route.isNotEmpty()) beginFlight(route)
          result.success(route.isNotEmpty())
        }
        "stop" -> {
          stopFlight()
          result.success(null)
        }
        "capturePhoto" -> {
          val exporter = mediaExporter
          if (exporter == null) {
            result.error("unavailable", "Exporter tayyor emas", null)
          } else {
            exporter.capturePhoto(surface, viewportWidth, viewportHeight) { outcome ->
              outcome.onSuccess { result.success(it) }
                .onFailure { result.error("capture_failed", it.message, null) }
            }
          }
        }
        "exportVideo" -> {
          val exporter = mediaExporter
          if (exporter == null || exporter.isExporting) {
            result.error("busy", "Eksport band yoki tayyor emas", null)
            return@setMethodCallHandler
          }
          val args = call.arguments as? Map<*, *>
          if (swapChain == null || sample?.isLoading != false) {
            result.error("unavailable", "Sahna hali tayyor emas", null)
            return@setMethodCallHandler
          }
          val res = (args?.get("resolution") as? String) ?: "1080p"
          val duration = ((args?.get("duration") as? Number)?.toInt() ?: 8).coerceIn(3, 30)
          val (reqW, reqH) = when (res) {
            "4k" -> 3840 to 2160
            "2k" -> 2560 to 1440
            else -> 1920 to 1080
          }
          presentationMode = false
          applyMotionQuality()
          stopFlight()
          val savedYaw = orbit.yaw
          val savedPitch = orbit.pitch
          val savedDistance = orbit.distance
          val savedPanX = orbit.panX
          val savedPanY = orbit.panY
          val savedPanZ = orbit.panZ
          val savedWalk = walking
          val tour = bookmarks?.tour().orEmpty()

          exporter.exportVideo(
            targetWidth = reqW,
            targetHeight = reqH,
            durationSeconds = duration,
            stepFrame = { frameIdx, totalFrames, encW, encH ->
              sample?.setExportTime(VisualizationVideoExportPolicy.timestampNs(frameIdx) / 1e9f)
              val progress = frameIdx.toDouble() / (totalFrames - 1).coerceAtLeast(1)
              val pose = if (tour.size >= 2) {
                val segCount = tour.size - 1
                val scaled = progress * segCount
                val segIdx = scaled.toInt().coerceIn(0, segCount - 1)
                val localT = scaled - segIdx
                tour[segIdx].interpolate(tour[segIdx + 1], localT)
              } else {
                val targetYaw = savedYaw + progress * Math.PI * 2.0
                orbit.yaw = targetYaw
                orbitPose()
              }
              val aspect = encW.toDouble() / encH.toDouble()
              val nearPlane = max(0.05, pose.focusDistance / 500.0)
              val farPlane = max(max(500.0, pose.focusDistance * 12.0), baseSceneDistance * 4.0)
              camera.setProjection(45.0, aspect, nearPlane, farPlane, Camera.Fov.VERTICAL)
              val flat = pose.focusDistance * cos(pose.pitch)
              camera.lookAt(
                pose.x, pose.y, pose.z,
                pose.x - flat * cos(pose.yaw), pose.y - pose.focusDistance * sin(pose.pitch),
                pose.z - flat * sin(pose.yaw), 0.0, 1.0, 0.0,
              )
              exteriorEnvironment?.updateCamera(pose, aspect)
              refreshExportReflection(encW, encH)
            },
            onProgress = { p ->
              if (!disposed) navigationChannel?.invokeMethod("exportProgress", p)
            },
            onCooling = { cooling ->
              if (!disposed) navigationChannel?.invokeMethod("exportCooling", cooling)
            },
            onComplete = { outcome ->
              if (!disposed) {
                orbit.yaw = savedYaw
                orbit.pitch = savedPitch
                orbit.distance = savedDistance
                orbit.panX = savedPanX
                orbit.panY = savedPanY
                orbit.panZ = savedPanZ
                walking = savedWalk
                sample?.setExportTime(null)
                projectionAspect = 0.0
                cameraDirty = true
                view.viewport = Viewport(0, 0, viewportWidth, viewportHeight)
                waterReflection?.invalidate()
                requestRender()
              }
              outcome.onSuccess { result.success(it) }
                .onFailure { result.error("export_failed", it.message, null) }
            },
          )
        }
        "cancelExport" -> {
          mediaExporter?.cancelExport()
          result.success(null)
        }
        "setPresentation" -> {
          val enabled = call.arguments == true
          presentationMode = enabled
          presentationLastNanos = 0L
          presentationElapsed = 0.0
          presentationStartYaw = orbit.yaw
          if (enabled) {
            stopFlight()
            walking = null
            publishNavigation(false)
          }
          applyMotionQuality()
          if (enabled) requestRender()
          navigationChannel?.invokeMethod("presentation", presentationMode)
          result.success(presentationMode)
        }
        else -> result.notImplemented()
      }
    }
    ui.renderCallback = this
    ui.attachTo(surface)
    requestRender()
  }

  private fun applyMaterialChange(id: Int, preset: String?, finish: MaterialFinish? = null): Map<String, Any>? {
    val asset = sample ?: return null
    val applied = asset.applyMaterial(id, preset, finish) ?: return null
    if (finish != null) {
      settleFrames = 2
      requestRender()
      return applied
    }
    updateWaterReflection(asset)
    setScreenSpaceReflections(true)
    if (exteriorEnvironment == null && bakedShadowEntity != 0) {
      runCatching { bakeStaticShadowBatch(asset) }.onFailure {
        Log.w("LumenSample", "Could not refresh baked shadows after a material change", it)
      }
    }
    settleFrames = 2
    requestRender()
    return applied
  }

  private fun teleportToTap(x: Int, y: Int) {
    val asset = sample?.takeUnless { it.isLoading }
    val walk = walking
    if (asset == null || walk == null || swapChain == null ||
      x !in 0 until viewportWidth || y !in 0 until viewportHeight
    ) {
      return
    }
    applyCamera()
    val model = camera.getModelMatrix(FloatArray(16))
    val fov = tan(Math.PI / 8.0).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(3)
    for (axis in 0..2) {
      ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    }
    val near = camera.near
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (disposed || walking == null || materialMode || generation != pickGeneration || sample !== asset) {
        return@pick
      }
      if (hit.renderable == 0 || hit.depth <= 0f) return@pick
      val depth = (near / hit.depth).toDouble()
      val maxReach = max(25.0, baseSceneDistance * 1.4)
      if (!depth.isFinite() || depth < 0.35 || depth > maxReach) return@pick
      val hx = model[12] + ray[0] * depth
      val hy = model[13] + ray[1] * depth
      val hz = model[14] + ray[2] * depth
      // Allow tapping floors, patios, and low steps (ignore high ceilings/sky).
      if (hy > walk.y + 0.35) return@pick
      val nav = interiorNavigator
      val (tx, tz) = if (nav != null) {
        nav.resolveMove(walk.x, walk.z, hx, hz)
      } else {
        val range = max(25.0, baseSceneDistance * 1.3)
        hx.coerceIn(center[0] - range, center[0] + range) to
          hz.coerceIn(center[2] - range, center[2] + range)
      }
      val ty = if (isExterior && nav == null) {
        max(walk.y - 1.2, hy + WALK_EYE_HEIGHT)
      } else {
        walk.y
      }
      val stepDist = hypot(tx - walk.x, tz - walk.z)
      val glideNs = ((stepDist / max(4.5, baseSceneDistance * 0.16)) * 650_000_000.0)
        .coerceIn(300_000_000.0, 920_000_000.0)
      beginFlight(listOf(walk.copy(x = tx, y = ty, z = tz, walk = true)), glideNs)
    }
    settleFrames = maxOf(settleFrames, 3)
    requestRender()
  }

  private fun refreshExportReflection(width: Int, height: Int) {
    val asset = sample ?: return
    asset.waterPlane?.let { plane ->
      runCatching {
        waterReflection?.invalidate()
        waterReflection?.render(renderer, camera, plane, width, height,
          System.nanoTime(), asset::setPlanarReflection)
      }
    }
  }

  private fun pickMaterial(
    x: Int,
    y: Int,
    cancelled: () -> Unit = {},
    selected: (Map<String, Any>?) -> Unit,
  ) {
    val asset = sample?.takeUnless { it.isLoading }
    if (asset == null || swapChain == null || x !in 0 until viewportWidth || y !in 0 until viewportHeight) {
      selected(null)
      return
    }
    applyCamera()
    val model = camera.getModelMatrix(FloatArray(16))
    val origin = floatArrayOf(model[12], model[13], model[14], 1f)
    val fov = tan(Math.PI / 8.0).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(4)
    for (axis in 0..2) ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    val near = camera.near
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (disposed || !materialMode || generation != pickGeneration || sample !== asset) {
        cancelled()
        return@pick
      }
      val depth = if (hit.depth > 0f) near / hit.depth else Float.POSITIVE_INFINITY
      selected(asset.selectMaterial(hit.renderable, origin, ray, depth))
    }
    settleFrames = maxOf(settleFrames, 3)
    requestRender()
  }

  private fun updateGesture(event: MotionEvent, applyMovement: Boolean, skip: Int = -1) {
    val count = event.pointerCount - if (skip >= 0) 1 else 0
    if (count !in 1..2) {
      lastPointerCount = 0
      return
    }
    val first = if (skip == 0) 1 else 0
    var x = event.getX(first)
    var y = event.getY(first)
    var span = 0f
    if (count == 2) {
      val second = if (skip == 0 || skip == 1) 2 else 1
      val otherX = event.getX(second)
      val otherY = event.getY(second)
      span = hypot(x - otherX, y - otherY).coerceAtLeast(minimumPinchSpan)
      x = (x + otherX) * 0.5f
      y = (y + otherY) * 0.5f
    }
    if (applyMovement && count == lastPointerCount && (x != lastX || y != lastY || span != lastSpan)) {
      val walk = walking
      if (walk != null) {
        if (count == 1) {
          walking = walk.copy(
            yaw = walk.yaw - (x - lastX) * 0.0032,
            pitch = (walk.pitch + (y - lastY) * 0.0032).coerceIn(-1.28, 1.28),
          )
        } else if (count == 2 && span > 0f && lastSpan > 0f) {
          // Pinch-zoom in walk mode smoothly moves forward/backward along view direction.
          val step = (span - lastSpan) * 0.012
          val fwdX = -cos(walk.yaw)
          val fwdZ = -sin(walk.yaw)
          walking = walk.copy(
            x = walk.x + fwdX * step,
            z = walk.z + fwdZ * step,
          )
        }
      } else if (count == 2 || panMode) {
        val zoomRatio = if (count == 2 && span > 0f) lastSpan / span else 1f
        orbit.panAndZoom(lastX, lastY, x, y, viewportWidth, viewportHeight, zoomRatio)
      } else {
        orbit.orbitBy(x - lastX, y - lastY)
      }
      updateCamera()
    }
    lastX = x
    lastY = y
    lastSpan = span
    lastPointerCount = count
  }

  private var lightLodActive = false
  private var windowLightRemoved = false

  private fun setInteractionResolution(active: Boolean) {
    if (interactionResolution == active) return
    interactionResolution = active
    applyMotionQuality()
  }

  private fun applyMotionQuality() {
    val drag = interactionResolution
    val motion = drag || presentationMode
    // Keep full quality when settled; use fast dynamic resolution & light LOD during drag/presentation.
    view.dithering = if (motion) View.Dithering.NONE else View.Dithering.TEMPORAL
    view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = !motion
      feedback = 0.12f
      filterWidth = 1.0f
      preventFlickering = true
      useYCoCg = true
    }
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
      enabled = true
      homogeneousScaling = true
      minScale = when {
        drag -> if (isExterior) 0.45f else 0.34f
        motion -> if (isExterior) 0.60f else 0.52f
        else -> if (isExterior) 0.55f else 0.78f
      }
      maxScale = when {
        drag -> if (isExterior) 0.65f else 0.42f
        motion -> if (isExterior) 0.80f else 0.68f
        else -> 1.0f
      }
      sharpness = if (motion) 0.35f else 0.55f
      quality = if (motion) View.QualityLevel.LOW else View.QualityLevel.MEDIUM
    }
    sample?.setDetailedShadows(!motion)
    bounceRig.setDragLod(motion)
    if (!isExterior && lightLodActive != motion) {
      lightLodActive = motion
      if (interiorKeySpot != 0) {
        if (motion) scene.removeEntity(interiorKeySpot) else scene.addEntity(interiorKeySpot)
      }
      if (interiorCeilingLight != 0) {
        if (motion) scene.removeEntity(interiorCeilingLight) else scene.addEntity(interiorCeilingLight)
      }
    }
    if (!isExterior && windowLightRemoved != drag) {
      windowLightRemoved = drag
      if (interiorWindowSpot != 0) {
        if (drag) scene.removeEntity(interiorWindowSpot) else scene.addEntity(interiorWindowSpot)
      }
    }
    globalIllumination.applySoftShadows(view, contactHardening = !motion && !isExterior)
    updateInteractiveEffects()
    updateBloom()
    if (!motion) settleFrames = 4
    requestRender()
  }

  private fun updateInteractiveEffects() {
    val ssrEnabled = !lightingPreview && !interactionResolution && !presentationMode
    val aoEnabled = !lightingPreview && !interactionResolution
    setScreenSpaceReflections(ssrEnabled)
    if (!isExterior && interiorWindowSpot != 0) {
      val lm = engine.lightManager
      val winInst = lm.getInstance(interiorWindowSpot)
      if (winInst != 0) lm.setShadowCaster(winInst, !interactionResolution && !presentationMode)
    }
    globalIllumination.applyGtao(
      view = view,
      enabled = aoEnabled,
      radius = aoRadius,
      intensity = aoIntensity,
      sunDirection = if (isExterior) sunDirection else interiorPrimaryShadowDir,
      sceneDistance = baseSceneDistance,
      isExterior = isExterior,
      motionTier = presentationMode,
    )
  }

  private fun setScreenSpaceReflections(enabled: Boolean) {
    val water = sample?.hasAnimatedWater == true
    val allowSsr = enabled && !lightingPreview && (isCity || water || baseSceneDistance <= 150.0)
    view.screenSpaceReflectionsOptions = View.ScreenSpaceReflectionsOptions().apply {
      this.enabled = allowSsr
      bias = 0.04f
      maxDistance = when {
        isCity -> (baseSceneDistance * .12).coerceIn(70.0, 260.0).toFloat()
        water -> 12f
        isExterior -> 5.5f
        else -> 3.5f
      }
      stride = 2.0f
      thickness = if (isCity) 1.2f else 0.12f
    }
  }

  private fun loadEnvironmentLight() {
    // Use the clean outdoor daylight sky/horizon IBL so water and glass skyscrapers
    // reflect natural sky and clouds instead of a closed courtyard facade.
    val daylight = KTX1Loader.createIndirectLight(engine, readAsset("envs/daylight/daylight_ibl.ktx"))
    ibl = daylight.indirectLight
    iblTexture = daylight.cubemap
    usesUrbanLight = false
  }

  private fun createSun() {
    val shadowOptions = LightManager.ShadowOptions().apply {
      mapSize = if (isExterior) 2048 else 768
      shadowCascades = if (isExterior) 3 else 1
      stable = true
      shadowFar = if (isExterior) {
        (baseSceneDistance * 2.2).coerceIn(45.0, 5000.0).toFloat()
      } else {
        (baseSceneDistance * 5.0).coerceIn(14.0, 45.0).toFloat()
      }
      cascadeSplitPositions = if (isExterior) floatArrayOf(0.28f, 0.62f) else floatArrayOf(0.5f)
      normalBias = if (isExterior) 0.90f else 1.90f
      constantBias = if (isExterior) 0.0008f else 0.0024f
      shadowBulbRadius = if (isExterior) 0.03f else 0.055f
      // Disable per-light SSCS depth raymarching (half-res GTAO+SSCT handles contact shadows far faster).
      screenSpaceContactShadows = false
      elvsm = false
      blurWidth = 1.6f
    }
    val intensity = 110000f
    sunDirection = floatArrayOf(-0.42f, -0.78f, -0.46f)
    LightManager.Builder(LightManager.Type.SUN)
      .color(1.0f, 0.95f, 0.86f)
      .intensity(intensity)
      .direction(sunDirection[0], sunDirection[1], sunDirection[2])
      .sunAngularRadius(3.2f)
      .sunHaloSize(10.0f)
      .sunHaloFalloff(80.0f)
      .castShadows(true)
      .shadowOptions(shadowOptions)
      .build(engine, sun)
    scene.addEntity(sun)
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

  private fun updateBloom() {
    postProcessing.applyBloom(
      enabled = !lightingPreview && !interactionResolution,
      fixtureGlow = fixtureGlow,
      lowSun = lowSun,
      hasFixtures = bounceRig.isInstalled || (sample?.interiorFixturePositions?.isNotEmpty() == true),
      isExterior = isExterior,
    )
  }

  private fun addInteriorLights(half: FloatArray, windowAngle: Double) {
    // Use the actual structural floor-to-ceiling height so spotlights sit cleanly
    // near the ceiling (not at furniture/eye height) and inverse-square lux scales properly.
    val roomHeight = (interiorCeilingY - interiorFloorY).coerceAtLeast(half[1] * 2.0f).coerceAtLeast(2.2f)
    val refDist = kotlin.math.min(roomHeight * 0.5f, 1.85f).coerceAtLeast(1.0f)
    val d2 = refDist * refDist
    interiorRefD2 = d2
    val maxHoriz = max(half[0], half[2]).coerceAtLeast(1.0f)
    val minHoriz = kotlin.math.min(half[0], half[2]).coerceAtLeast(0.6f)
    // Keep spotlights cleanly below ceiling soffits, AC ducts, and hanging lamp canopies (~2.8–3.05m).
    val ceilingY = interiorFloorY + kotlin.math.min(roomHeight * (if (sceneId == "apartment4k") 0.68f else 0.66f), 3.05f)
    val windowLightY = interiorFloorY + kotlin.math.min(roomHeight * 0.62f, 2.85f)

    val winDirX = cos(windowAngle).toFloat()
    val winDirZ = sin(windowAngle).toFloat()
    interiorWindowDirX = winDirX
    interiorWindowDirZ = winDirZ
    val sideX = -winDirZ
    val sideZ = winDirX

    fun normalize3(x: Float, y: Float, z: Float): FloatArray {
      val len = sqrt(x * x + y * y + z * z).coerceAtLeast(1e-4f)
      return floatArrayOf(x / len, y / len, z / len)
    }

    // 1. Shadow-casting Window Daylight Portal (FOCUSED_SPOT with 1024x1024 shadow map for high FPS):
    // Enters from high on the window side diagonally across the room floor with smooth feathered edges.
    val windowShadow = LightManager.ShadowOptions().apply {
      mapSize = 1024
      shadowCascades = 1
      stable = false
      shadowNearHint = (minHoriz * 0.10f).coerceIn(0.12f, 0.45f)
      shadowFarHint = max(maxHoriz, roomHeight) * 5.5f
      normalBias = 0.95f
      constantBias = 0.0007f
      shadowBulbRadius = 0.04f
      screenSpaceContactShadows = false
    }
    val winAim = normalize3(
      -winDirX * 0.80f - sideX * 0.16f,
      -0.58f,
      -winDirZ * 0.80f - sideZ * 0.16f,
    )
    interiorPrimaryShadowDir = winAim
    val windowSpot = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(0.95f, 0.97f, 1.0f)
      .intensity(440000f * d2)
      .position(
        center[0] + winDirX * half[0] * 0.78f + sideX * half[0] * 0.10f,
        windowLightY,
        center[2] + winDirZ * half[2] * 0.78f + sideZ * half[2] * 0.10f,
      )
      .direction(winAim[0], winAim[1], winAim[2])
      .spotLightCone(0.78f, 1.32f)
      .falloff(maxHoriz * 7.5f)
      .castShadows(true)
      .shadowOptions(windowShadow)
      .build(engine, windowSpot)
    scene.addEntity(windowSpot)
    interiorLights.add(windowSpot)
    interiorWindowSpot = windowSpot

    // 2. Overhead Architectural Key Light (shadowless fill; SUN + WindowSpot supply all directional shadows at 120 FPS).
    val keyAim = normalize3(
      -winDirX * 0.44f - sideX * 0.24f,
      -0.84f,
      -winDirZ * 0.44f - sideZ * 0.24f,
    )
    val keySpot = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(1.0f, 0.95f, 0.88f)
      .intensity(240000f * d2)
      .position(
        center[0] + (winDirX * 0.34f + sideX * 0.22f) * half[0],
        ceilingY,
        center[2] + (winDirZ * 0.34f + sideZ * 0.22f) * half[2],
      )
      .direction(keyAim[0], keyAim[1], keyAim[2])
      .spotLightCone(0.66f, 1.16f)
      .falloff(maxHoriz * 6.5f)
      .castShadows(false)
      .build(engine, keySpot)
    scene.addEntity(keySpot)
    interiorLights.add(keySpot)
    interiorKeySpot = keySpot

    // 3. Soft airy sky-bounce point light (keeps upper walls & corners naturally lit).
    val ceilingFill = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.POINT)
      .color(0.95f, 0.96f, 1.0f)
      .intensity(3400f * d2)
      .position(
        center[0] - winDirX * half[0] * 0.32f,
        ceilingY,
        center[2] - winDirZ * half[2] * 0.32f,
      )
      .falloff(maxHoriz * 5.0f)
      .castShadows(false)
      .build(engine, ceilingFill)
    scene.addEntity(ceilingFill)
    interiorLights.add(ceilingFill)
    interiorCeilingLight = ceilingFill
  }

  private fun updateInteriorMoodLights(preset: String, dx: Float, dy: Float, dz: Float) {
    if (isExterior || interiorLights.isEmpty()) return
    val lm = engine.lightManager
    val d2 = interiorRefD2
    val lampScale = buildingLighting.intensity.coerceIn(0.2f, 2.5f)
    val warmth = buildingLighting.warmth.coerceIn(0f, 1f)
    val lampR = 0.90f + 0.10f * warmth
    val lampG = 0.94f - 0.22f * warmth
    val lampB = 1.00f - 0.58f * warmth

    val winSpotInst = if (interiorWindowSpot != 0) lm.getInstance(interiorWindowSpot) else 0
    val keyInst = if (interiorKeySpot != 0) lm.getInstance(interiorKeySpot) else 0
    val ceilInst = if (interiorCeilingLight != 0) lm.getInstance(interiorCeilingLight) else 0

    val winDirX = interiorWindowDirX
    val winDirZ = interiorWindowDirZ
    val sideX = -winDirZ
    val sideZ = winDirX

    fun norm(x: Float, y: Float, z: Float): FloatArray {
      val len = sqrt(x * x + y * y + z * z).coerceAtLeast(1e-4f)
      return floatArrayOf(x / len, y / len, z / len)
    }

    // Blend user sun azimuth nudge gently while ALWAYS aiming inward from the window across the room floor.
    val lateralNudge = (dx * sideX + dz * sideZ).coerceIn(-0.45f, 0.45f)
    val winAim = norm(
      -winDirX * 0.80f + sideX * (0.28f * lateralNudge - 0.12f),
      dy.coerceIn(-0.74f, -0.46f),
      -winDirZ * 0.80f + sideZ * (0.28f * lateralNudge - 0.12f),
    )
    val keyAim = norm(
      -winDirX * 0.40f + sideX * (0.24f * lateralNudge - 0.18f),
      -0.87f,
      -winDirZ * 0.40f + sideZ * (0.24f * lateralNudge - 0.18f),
    )
    interiorPrimaryShadowDir = if (preset == "night" || preset == "evening") keyAim else winAim

    when (preset) {
      "golden" -> {
        if (winSpotInst != 0) {
          lm.setDirection(winSpotInst, winAim[0], winAim[1], winAim[2])
          lm.setColor(winSpotInst, 1.0f, 0.76f, 0.46f)
          lm.setIntensity(winSpotInst, 360000f * d2)
        }
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, 1.0f, 0.82f, 0.56f)
          lm.setIntensity(keyInst, 220000f * d2)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          lm.setIntensity(ceilInst, 2400f * d2 * lampScale)
        }
      }
      "evening" -> {
        if (winSpotInst != 0) {
          lm.setDirection(winSpotInst, winAim[0], winAim[1], winAim[2])
          lm.setColor(winSpotInst, 0.52f, 0.66f, 1.0f)
          lm.setIntensity(winSpotInst, 75000f * d2)
        }
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, lampR, lampG, lampB)
          lm.setIntensity(keyInst, 270000f * d2 * lampScale)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          lm.setIntensity(ceilInst, 3400f * d2 * lampScale)
        }
      }
      "night" -> {
        if (winSpotInst != 0) {
          lm.setDirection(winSpotInst, winAim[0], winAim[1], winAim[2])
          lm.setColor(winSpotInst, 0.34f, 0.48f, 0.92f)
          lm.setIntensity(winSpotInst, 26000f * d2)
        }
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, lampR, lampG, lampB)
          lm.setIntensity(keyInst, 290000f * d2 * lampScale)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          lm.setIntensity(ceilInst, 3800f * d2 * lampScale)
        }
      }
      "studio" -> {
        if (winSpotInst != 0) {
          lm.setDirection(winSpotInst, winAim[0], winAim[1], winAim[2])
          lm.setColor(winSpotInst, 0.96f, 0.98f, 1.0f)
          lm.setIntensity(winSpotInst, 310000f * d2)
        }
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, 0.99f, 0.98f, 0.96f)
          lm.setIntensity(keyInst, 260000f * d2)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, 0.98f, 0.97f, 0.95f)
          lm.setIntensity(ceilInst, 2600f * d2 * lampScale)
        }
      }
      else -> {
        if (winSpotInst != 0) {
          lm.setDirection(winSpotInst, winAim[0], winAim[1], winAim[2])
          lm.setColor(winSpotInst, 0.94f, 0.97f, 1.0f)
          lm.setIntensity(winSpotInst, 440000f * d2)
        }
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, 1.0f, 0.96f, 0.89f)
          lm.setIntensity(keyInst, 240000f * d2)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          lm.setIntensity(ceilInst, 2200f * d2 * lampScale)
        }
      }
    }
  }

  /**
   * Computes a robust interior room bounding box using the 10th-90th percentile
   * of renderable world centers so distant exterior backdrop buildings or stray
   * floor/light outliers never pull the camera, spotlights, or god rays outside
   * the actual furnished room.
   */
  private fun computeInteriorRoomBounds(asset: TexturedGltfAsset, fallback: Box): Box {
    val entities = asset.renderableEntities
    if (entities.size < 8) {
      interiorFloorY = fallback.center[1] - fallback.halfExtent[1]
      interiorCeilingY = fallback.center[1] + fallback.halfExtent[1]
      return fallback
    }
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xform = FloatArray(16)
    val xs = ArrayList<Float>(entities.size)
    val ys = ArrayList<Float>(entities.size)
    val zs = ArrayList<Float>(entities.size)
    val wCentersX = ArrayList<Float>(entities.size)
    val wCentersZ = ArrayList<Float>(entities.size)
    val wMinYs = ArrayList<Float>(entities.size)
    val wMaxYs = ArrayList<Float>(entities.size)
    var roomAnchorX: Float? = null
    var roomAnchorZ: Float? = null
    var roomAnchorArea = 4.0f
    for (entity in entities) {
      val rInst = rm.getInstance(entity)
      if (rInst == 0) continue
      rm.getAxisAlignedBoundingBox(rInst, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val tInst = tm.getInstance(entity)
      val wx: Float
      val wyCenter: Float
      val wz: Float
      var wMinY = Float.POSITIVE_INFINITY
      var wMaxY = Float.NEGATIVE_INFINITY
      if (tInst != 0) {
        tm.getWorldTransform(tInst, xform)
        wx = xform[0] * lc[0] + xform[4] * lc[1] + xform[8] * lc[2] + xform[12]
        wyCenter = xform[1] * lc[0] + xform[5] * lc[1] + xform[9] * lc[2] + xform[13]
        wz = xform[2] * lc[0] + xform[6] * lc[1] + xform[10] * lc[2] + xform[14]
        for (sx in -1..1 step 2) {
          for (sy in -1..1 step 2) {
            for (sz in -1..1 step 2) {
              val wy = xform[1] * (lc[0] + lh[0] * sx) +
                xform[5] * (lc[1] + lh[1] * sy) +
                xform[9] * (lc[2] + lh[2] * sz) + xform[13]
              if (wy < wMinY) wMinY = wy
              if (wy > wMaxY) wMaxY = wy
            }
          }
        }
      } else {
        wx = lc[0]; wyCenter = lc[1]; wz = lc[2]
        wMinY = lc[1] - lh[1]
        wMaxY = lc[1] + lh[1]
      }
      val eName = asset.nameOf(entity).lowercase()
      if (eName == "floor" || eName.contains("main room")) {
        val area = lh[0] * lh[2] * 4f
        if (area >= roomAnchorArea) {
          roomAnchorArea = area
          roomAnchorX = wx
          roomAnchorZ = wz
        }
      }
      xs.add(wx); ys.add(wyCenter); zs.add(wz)
      wCentersX.add(wx); wCentersZ.add(wz)
      wMinYs.add(wMinY); wMaxYs.add(wMaxY)
    }
    if (xs.size < 8) {
      interiorFloorY = fallback.center[1] - fallback.halfExtent[1]
      interiorCeilingY = fallback.center[1] + fallback.halfExtent[1]
      return fallback
    }
    xs.sort(); ys.sort(); zs.sort()
    fun pct(list: List<Float>, p: Float): Float {
      val idx = (list.size * p).toInt().coerceIn(0, list.lastIndex)
      return list[idx]
    }
    val x10 = pct(xs, 0.10f); val x90 = pct(xs, 0.90f)
    val y10 = pct(ys, 0.10f); val y90 = pct(ys, 0.90f)
    val z10 = pct(zs, 0.10f); val z90 = pct(zs, 0.90f)
    val padX = ((x90 - x10) * 0.28f).coerceAtLeast(1.0f)
    val padZ = ((z90 - z10) * 0.28f).coerceAtLeast(1.0f)
    val roomMinYs = ArrayList<Float>(wMinYs.size)
    val roomMaxYs = ArrayList<Float>(wMaxYs.size)
    for (i in wCentersX.indices) {
      if (wCentersX[i] in (x10 - padX)..(x90 + padX) &&
        wCentersZ[i] in (z10 - padZ)..(z90 + padZ)
      ) {
        roomMinYs.add(wMinYs[i])
        roomMaxYs.add(wMaxYs[i])
      }
    }
    if (roomMinYs.isEmpty()) {
      roomMinYs.addAll(wMinYs)
      roomMaxYs.addAll(wMaxYs)
    }
    roomMinYs.sort(); roomMaxYs.sort()
    val floorY = pct(roomMinYs, 0.05f)
    val ceilingY = pct(roomMaxYs, 0.95f).coerceAtLeast(floorY + 2.2f)
    interiorFloorY = floorY
    interiorCeilingY = ceilingY
    val cx = roomAnchorX ?: ((x10 + x90) * 0.5f)
    // Keep camera orbit center at furniture/eye height rather than near high ceilings.
    val cy = ((y10 + y90) * 0.5f).coerceIn(floorY + 0.9f, floorY + 2.0f)
    val cz = roomAnchorZ ?: ((z10 + z90) * 0.5f)
    val hx = ((x90 - x10) * 0.62f).coerceAtLeast(1.0f)
    val hy = ((y90 - y10) * 0.62f).coerceAtLeast(1.1f)
    val hz = ((z90 - z10) * 0.62f).coerceAtLeast(1.0f)
    Log.i(
      "LumenSample",
      "Robust interior room bounds: center=[$cx, $cy, $cz] half=[$hx, $hy, $hz] floorY=$floorY ceilingY=$ceilingY",
    )
    return Box(cx, cy, cz, hx, hy, hz)
  }

  /**
   * Detects the room's primary window wall direction (angle in radians from [roomCenter]
   * toward the window) by checking BOTH node names and primitive material names
   * (surviving static GLB batching where nodes are renamed to `batched_mat_*`).
   */
  private fun computeInteriorWindowAngle(asset: TexturedGltfAsset, roomCenter: FloatArray): Double {
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xform = FloatArray(16)
    var sumDx = 0.0
    var sumDz = 0.0
    var totalWeight = 0.0
    val winKeywords = arrayOf("window", "oyna", "glaz", "curtain", "parda", "tulle", "vitraj")
    val glassKeywords = arrayOf("glass", "shisha")
    for (entity in asset.renderableEntities) {
      val rInst = rm.getInstance(entity)
      if (rInst == 0) continue
      val nodeName = asset.nameOf(entity).lowercase()
      var score = 0.0
      if (winKeywords.any { nodeName.contains(it) }) score = 2.0
      else if (glassKeywords.any { nodeName.contains(it) }) score = 0.8
      val primCount = rm.getPrimitiveCount(rInst)
      for (p in 0 until primCount) {
        val matName = rm.getMaterialInstanceAt(rInst, p).name.orEmpty().lowercase()
        if (winKeywords.any { matName.contains(it) }) {
          score = max(score, 2.5)
        } else if (glassKeywords.any { matName.contains(it) }) {
          score = max(score, 0.9)
        }
      }
      if (score <= 0.0) continue
      rm.getAxisAlignedBoundingBox(rInst, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val tInst = tm.getInstance(entity)
      val wx: Float
      val wz: Float
      if (tInst != 0) {
        tm.getWorldTransform(tInst, xform)
        wx = xform[0] * lc[0] + xform[4] * lc[1] + xform[8] * lc[2] + xform[12]
        wz = xform[2] * lc[0] + xform[6] * lc[1] + xform[10] * lc[2] + xform[14]
      } else {
        wx = lc[0]; wz = lc[2]
      }
      val dx = (wx - roomCenter[0]).toDouble()
      val dz = (wz - roomCenter[2]).toDouble()
      val dist = hypot(dx, dz)
      if (dist < 0.25) continue
      // Weight perimeter windows/curtains by facade surface area so spatial batch splitting doesn't skew direction.
      val areaWeight = (lh[1] * max(lh[0], lh[2])).coerceIn(0.1f, 36.0f).toDouble()
      val w = score * areaWeight
      sumDx += (dx / dist) * w
      sumDz += (dz / dist) * w
      totalWeight += w
    }
    return if (totalWeight > 0.05 && hypot(sumDx, sumDz) > 0.05) {
      val angle = atan2(sumDz, sumDx)
      Log.i("LumenSample", "Detected interior window direction: ${Math.toDegrees(angle).toInt()}°")
      angle
    } else {
      0.65
    }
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

  private fun updateCamera() {
    cameraDirty = true
    pickGeneration++
    requestRender()
  }

  private fun orbitPose(): VisualizationCameraPose = orbit.pose()

  private fun currentPose() = flightPose ?: walking ?: orbitPose()

  private fun setPose(pose: VisualizationCameraPose) {
    if (pose.walk) {
      if (walking == null && orbitBeforeWalk == null) orbitBeforeWalk = orbitPose()
      walking = pose
    } else {
      walking = null
      orbitBeforeWalk = null
      orbit.setFromPose(pose)
    }
  }

  private fun resetWalkInput() {
    walkRight = 0.0
    walkForward = 0.0
    lastNavigationFrame = 0L
  }

  private fun publishNavigation(flying: Boolean) {
    navigationChannel?.invokeMethod("state", mapOf("walk" to (walking != null), "flying" to flying))
  }

  private fun beginFlight(route: List<VisualizationCameraPose>, durationNs: Double = 1_850_000_000.0) {
    val from = currentPose()
    flightQueue.clear()
    flightQueue.addAll(route.drop(1))
    flight = Flight(from, route.first(), durationNs = durationNs)
    flightPose = from
    resetWalkInput()
    lastPointerCount = 0
    setInteractionResolution(false)
    publishNavigation(true)
    updateCamera()
  }

  private fun stopFlight() {
    if (flight == null) return
    val pose = currentPose()
    flight = null
    flightPose = null
    flightQueue.clear()
    setPose(pose.copy(walk = false))
    publishNavigation(false)
    updateCamera()
  }

  private fun advanceNavigation(time: Long) {
    val motion = flight
    if (motion != null) {
      if (motion.start == 0L) motion.start = time
      val t = (time - motion.start) / motion.durationNs
      flightPose = motion.from.interpolate(motion.to, t)
      if (t >= 1.0) {
        val next = flightQueue.removeFirstOrNull()
        flight = next?.let { Flight(motion.to, it, durationNs = motion.durationNs) }
        if (next == null) {
          setPose(motion.to)
          flightPose = null
          setScreenSpaceReflections(true)
          publishNavigation(false)
        }
      }
    } else {
      val walk = walking ?: return
      if (walkRight == 0.0 && walkForward == 0.0) return
      val delta = if (lastNavigationFrame == 0L) 0.0 else ((time - lastNavigationFrame) * 1e-9).coerceIn(0.0, 0.05)
      lastNavigationFrame = time
      val walkSpeed = (baseSceneDistance * 0.16).coerceIn(4.2, 16.0)
      val next = walk.moved(walkRight, walkForward, delta, walkSpeed)
      val nav = interiorNavigator
      if (nav != null) {
        val (safeX, safeZ) = nav.resolveMove(walk.x, walk.z, next.x, next.z)
        walking = next.copy(x = safeX, z = safeZ)
      } else {
        val range = max(25.0, baseSceneDistance * 1.3)
        walking = next.copy(
          x = next.x.coerceIn(center[0] - range, center[0] + range),
          z = next.z.coerceIn(center[2] - range, center[2] + range),
        )
      }
    }
    cameraDirty = true
    pickGeneration++
  }

  private fun applyCamera() {
    if (!cameraDirty) return
    cameraDirty = false
    val aspect = viewportWidth.toDouble() / viewportHeight.toDouble()
    val pose = currentPose()
    if (projectionAspect != aspect || projectionDistance != pose.focusDistance) {
      val nearPlane = max(0.05, pose.focusDistance / 500.0)
      val farPlane = max(max(500.0, pose.focusDistance * 12.0), baseSceneDistance * 4.0)
      camera.setProjection(45.0, aspect, nearPlane, farPlane, Camera.Fov.VERTICAL)
      projectionAspect = aspect
      projectionDistance = pose.focusDistance
    }
    val flat = pose.focusDistance * cos(pose.pitch)
    camera.lookAt(pose.x, pose.y, pose.z,
      pose.x - flat * cos(pose.yaw), pose.y - pose.focusDistance * sin(pose.pitch),
      pose.z - flat * sin(pose.yaw), 0.0, 1.0, 0.0)
    exteriorEnvironment?.updateCamera(pose, aspect)
    waterReflection?.invalidate()
  }

  private fun requestRender() {
    if (animationFrameScheduled) {
      Choreographer.getInstance().removeFrameCallback(this)
      animationFrameScheduled = false
      frameScheduled = false
    }
    if (disposed || frameScheduled) return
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
    resetWalkInput()
  }
  override fun onResized(width: Int, height: Int) {
    val w = width.coerceAtLeast(1); val h = height.coerceAtLeast(1)
    viewportWidth = w; viewportHeight = h
    if (mediaExporter?.isExporting != true) view.viewport = Viewport(0, 0, w, h)
    updateCamera()
  }
  override fun doFrame(frameTimeNanos: Long) {
    frameScheduled = false
    animationFrameScheduled = false
    if (disposed || mediaExporter?.isExporting == true) return
    val chain = swapChain ?: return
    advanceNavigation(frameTimeNanos)
    if (presentationMode && flight == null && walking == null) {
      val dt = if (presentationLastNanos == 0L) 0.016 else {
        ((frameTimeNanos - presentationLastNanos) * 1e-9).coerceIn(0.001, 0.05)
      }
      presentationLastNanos = frameTimeNanos
      presentationElapsed += dt
      orbit.yaw = presentationStartYaw + presentationElapsed * 0.22
      // Gentle afternoon -> golden hour -> twilight lighting cycle for all scenes.
      val wave = 0.5 + 0.5 * cos(presentationElapsed * 0.18)
      val alt = -3.0 + wave * 42.0
      val preset = when {
        alt < 2.0 -> "night"
        alt < 16.0 -> "sunset"
        else -> "daylight"
      }
      if (lastPresentationLightAlt.isNaN() || kotlin.math.abs(alt - lastPresentationLightAlt) >= 1.5) {
        lastPresentationLightAlt = alt
        applyLighting(preset, "summer", 215.0 + presentationElapsed * 4.0, alt, 0.0, false, interactive = true)
      }
      cameraDirty = true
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
          asset.setBuildingLighting(buildingLighting.uniformValues())
          setScreenSpaceReflections(!interactionResolution)
          settleFrames = 4
          Log.i("LumenSample", "Finished loading $sceneId")
        }
      } catch (error: Throwable) {
        Log.e("LumenSample", "Could not finish loading visualization sample", error)
        asset.destroy()
        sample = null
        loadingLabel.text = "Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}"
      }
    }
    applyCamera()
    val lightingStep = lightingAnimator.update(frameTimeNanos)
    if (lightingStep != null) {
      renderLightingState(lightingStep.state, interactive = !lightingStep.isFinalFrame)
    }
    val lightsWereAnimating = buildingLighting.isAnimating
    val lightsAnimating = buildingLighting.update(frameTimeNanos)
    val floorsAnimating = asset?.buildingExplorer?.update(frameTimeNanos) == true
    if (floorsAnimating) waterReflection?.invalidate()
    if (lightsWereAnimating) {
      val lightVals = buildingLighting.uniformValues()
      asset?.setBuildingLighting(lightVals)
      backgroundCity?.setBuildingLighting(lightVals)
    }
    asset?.waterPlane?.takeUnless { lightingPreview }?.let { plane ->
      try {
        waterReflection?.render(renderer, camera, plane, viewportWidth, viewportHeight,
          frameTimeNanos, asset::setPlanarReflection)
      } catch (error: Exception) {
        Log.w("LumenSample", "Unable to render planar water reflections", error)
        asset.setPlanarReflection(null)
        waterReflection?.destroy()
        waterReflection = null
      }
    }
    val frameCpuStartNs = System.nanoTime()
    if (renderer.beginFrame(chain, frameTimeNanos)) {
      renderer.render(view)
      renderer.endFrame()
      val frameCpuNs = System.nanoTime() - frameCpuStartNs
      val activeMotion = interactionResolution || presentationMode || flight != null ||
        (walking != null && (walkRight != 0.0 || walkForward != 0.0))
      if (activeMotion) {
        if (perfWindowStartNs == 0L) {
          perfWindowStartNs = frameTimeNanos
          perfFrameCount = 0
          perfCpuRenderNs = 0L
        } else {
          perfFrameCount++
          perfCpuRenderNs += frameCpuNs
          val elapsedNs = frameTimeNanos - perfWindowStartNs
          if (elapsedNs >= 1_500_000_000L && perfFrameCount >= 10) {
            val fps = perfFrameCount * 1_000_000_000.0 / elapsedNs
            val avgMs = elapsedNs / (perfFrameCount * 1_000_000.0)
            val cpuMs = perfCpuRenderNs / (perfFrameCount * 1_000_000.0)
            val mode = if (interactionResolution) "drag" else "motion"
            Log.i("LumenSample", String.format("Perf[%s]: %.1f fps (avg %.2f ms, cpu %.2f ms, frames=%d)", mode, fps, avgMs, cpuMs, perfFrameCount))
            perfWindowStartNs = frameTimeNanos
            perfFrameCount = 0
            perfCpuRenderNs = 0L
          }
        }
      } else {
        perfWindowStartNs = 0L
        perfFrameCount = 0
        perfCpuRenderNs = 0L
      }
      if (settleFrames > 0 && !interactionResolution) {
        settleFrames--
        requestRender()
      }
      if (lightsAnimating || floorsAnimating || lightingAnimator.isAnimating) {
        requestRender()
      }
      if (presentationMode || flight != null ||
        walking != null && (walkRight != 0.0 || walkForward != 0.0)
      ) {
        requestRender()
      }
      // On-demand rendering: once settleFrames and animations finish, stop scheduling
      // frames so static scenes use 0% GPU/battery and have zero temporal shimmer.
    } else {
      requestRender()
    }
  }
  private fun bakeStaticShadowBatch(asset: TexturedGltfAsset) {
    destroyBakedShadowBatch()
    val bounds = asset.bounds
    val half = bounds.halfExtent
    val maxXZ = max(half[0], half[2]).coerceAtLeast(0.5f)
    val baseGroundY = exteriorEnvironment?.groundY ?: (bounds.center[1] - half[1])
    val groundY = baseGroundY + (half[1] * 0.006f).coerceIn(0.01f, 0.35f)

    // Extend the shadow catcher quad slightly beyond the model footprint so
    // directional sun shadows never clip at the boundary.
    val pad = maxXZ * 0.65f
    val minX = bounds.center[0] - half[0] - pad
    val maxX = bounds.center[0] + half[0] + pad
    val minZ = bounds.center[2] - half[2] - pad
    val maxZ = bounds.center[2] + half[2] + pad
    val spanX = (maxX - minX).coerceAtLeast(0.01f)
    val spanZ = (maxZ - minZ).coerceAtLeast(0.01f)

    val sunY = (-sunDirection[1]).coerceAtLeast(0.20f)
    val slopeX = sunDirection[0] / sunY
    val slopeZ = sunDirection[2] / sunY

    val texSize = 256
    val grid = FloatArray(texSize * texSize)
    val manager = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xform = FloatArray(16)

    for (entity in asset.renderableEntities) {
      val rInstance = manager.getInstance(entity)
      if (rInstance == 0 || !manager.isShadowCaster(rInstance)) continue
      manager.getAxisAlignedBoundingBox(rInstance, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent

      val tInstance = tm.getInstance(entity)
      if (tInstance != 0) {
        tm.getWorldTransform(tInstance, xform)
      } else {
        xform.fill(0f)
        xform[0] = 1f; xform[5] = 1f; xform[10] = 1f; xform[15] = 1f
      }

      var wMinX = Float.POSITIVE_INFINITY
      var wMinY = Float.POSITIVE_INFINITY
      var wMinZ = Float.POSITIVE_INFINITY
      var wMaxX = Float.NEGATIVE_INFINITY
      var wMaxY = Float.NEGATIVE_INFINITY
      var wMaxZ = Float.NEGATIVE_INFINITY
      for (sx in -1..1 step 2) {
        for (sy in -1..1 step 2) {
          for (sz in -1..1 step 2) {
            val lx = lc[0] + lh[0] * sx
            val ly = lc[1] + lh[1] * sy
            val lz = lc[2] + lh[2] * sz
            val wx = xform[0] * lx + xform[4] * ly + xform[8] * lz + xform[12]
            val wy = xform[1] * lx + xform[5] * ly + xform[9] * lz + xform[13]
            val wz = xform[2] * lx + xform[6] * ly + xform[10] * lz + xform[14]
            if (wx < wMinX) wMinX = wx
            if (wy < wMinY) wMinY = wy
            if (wz < wMinZ) wMinZ = wz
            if (wx > wMaxX) wMaxX = wx
            if (wy > wMaxY) wMaxY = wy
            if (wz > wMaxZ) wMaxZ = wz
          }
        }
      }

      if (wMaxY <= groundY + 0.02f) continue
      // Skip thin ground-level floor slabs so they don't shadow themselves.
      if (wMinY <= groundY + 0.05f && (wMaxY - wMinY) < half[1] * 0.08f) continue

      val dzTop = (wMaxY - groundY).coerceAtLeast(0f)
      val dzBot = (wMinY - groundY).coerceAtLeast(0f)
      val sMinX = minOf(wMinX + dzBot * slopeX, wMinX + dzTop * slopeX)
      val sMaxX = maxOf(wMaxX + dzBot * slopeX, wMaxX + dzTop * slopeX)
      val sMinZ = minOf(wMinZ + dzBot * slopeZ, wMinZ + dzTop * slopeZ)
      val sMaxZ = maxOf(wMaxZ + dzBot * slopeZ, wMaxZ + dzTop * slopeZ)

      val ix0 = (((sMinX - minX) / spanX) * (texSize - 1)).toInt().coerceIn(0, texSize - 1)
      val ix1 = (((sMaxX - minX) / spanX) * (texSize - 1)).toInt().coerceIn(0, texSize - 1)
      val iz0 = (((sMinZ - minZ) / spanZ) * (texSize - 1)).toInt().coerceIn(0, texSize - 1)
      val iz1 = (((sMaxZ - minZ) / spanZ) * (texSize - 1)).toInt().coerceIn(0, texSize - 1)

      val opacity = if (isExterior) 0.42f else 0.28f
      for (pz in iz0..iz1) {
        val row = pz * texSize
        for (px in ix0..ix1) {
          if (opacity > grid[row + px]) grid[row + px] = opacity
        }
      }
    }

    // Two-pass separable box blur produces a soft architectural penumbra.
    val tmp = FloatArray(texSize * texSize)
    val radius = 3
    val invWindow = 1f / (radius * 2 + 1)
    for (pass in 0 until 2) {
      for (z in 0 until texSize) {
        val row = z * texSize
        for (x in 0 until texSize) {
          var sum = 0f
          for (dx in -radius..radius) {
            val sx = (x + dx).coerceIn(0, texSize - 1)
            sum += grid[row + sx]
          }
          tmp[row + x] = sum * invWindow
        }
      }
      for (z in 0 until texSize) {
        val row = z * texSize
        for (x in 0 until texSize) {
          var sum = 0f
          for (dz in -radius..radius) {
            val sz = (z + dz).coerceIn(0, texSize - 1)
            sum += tmp[sz * texSize + x]
          }
          grid[row + x] = sum * invWindow
        }
      }
    }

    val pixelBytes = ByteBuffer.allocateDirect(texSize * texSize * 4).order(ByteOrder.nativeOrder())
    val edgeMargin = (texSize * 0.08f).coerceAtLeast(1f)
    for (z in 0 until texSize) {
      val vz = minOf(z.toFloat(), (texSize - 1 - z).toFloat())
      val fz = (vz / edgeMargin).coerceIn(0f, 1f)
      for (x in 0 until texSize) {
        val vx = minOf(x.toFloat(), (texSize - 1 - x).toFloat())
        val fx = (vx / edgeMargin).coerceIn(0f, 1f)
        val aNorm = (grid[z * texSize + x] * fz * fx).coerceIn(0f, 0.55f)
        val alpha = (aNorm * 255f).toInt().coerceIn(0, 140)
        // Filament TRANSPARENT blending expects premultiplied alpha:
        // zero alpha must have zero RGB so unshadowed quad areas are invisible.
        val r = (10f * aNorm).toInt().coerceIn(0, 255)
        val g = (14f * aNorm).toInt().coerceIn(0, 255)
        val b = (22f * aNorm).toInt().coerceIn(0, 255)
        pixelBytes.put(r.toByte())
        pixelBytes.put(g.toByte())
        pixelBytes.put(b.toByte())
        pixelBytes.put(alpha.toByte())
      }
    }
    pixelBytes.flip()

    val tex = Texture.Builder()
      .width(texSize)
      .height(texSize)
      .levels(1)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .format(Texture.InternalFormat.RGBA8)
      .build(engine)
    tex.setImage(
      engine,
      0,
      Texture.PixelBufferDescriptor(pixelBytes, Texture.Format.RGBA, Texture.Type.UBYTE),
    )
    bakedShadowTexture = tex

    MaterialBuilder.init()
    val pkg = MaterialBuilder()
      .name("LumenBakedShadowQuad")
      .shading(MaterialBuilder.Shading.UNLIT)
      .blending(MaterialBuilder.BlendingMode.TRANSPARENT)
      .culling(MaterialBuilder.CullingMode.NONE)
      .doubleSided(true)
      .depthWrite(false)
      .targetApi(MaterialBuilder.TargetApi.OPENGL)
      .platform(MaterialBuilder.Platform.MOBILE)
      .optimization(MaterialBuilder.Optimization.NONE)
      .require(MaterialBuilder.VertexAttribute.UV0)
      .samplerParameter(
        MaterialBuilder.SamplerType.SAMPLER_2D,
        MaterialBuilder.SamplerFormat.FLOAT,
        MaterialBuilder.ParameterPrecision.DEFAULT,
        "shadowMap",
      )
      .material(
        """
        void material(inout MaterialInputs material) {
            prepareMaterial(material);
            material.baseColor = texture(materialParams_shadowMap, getUV0());
        }
        """.trimIndent(),
      )
      .build(engine.activeFeatureLevel)

    pkg.buffer.rewind()
    val mat = Material.Builder().payload(pkg.buffer, pkg.buffer.remaining()).build(engine)
    val matInst = mat.createInstance().apply {
      setParameter(
        "shadowMap",
        tex,
        TextureSampler(
          TextureSampler.MinFilter.LINEAR,
          TextureSampler.MagFilter.LINEAR,
          TextureSampler.WrapMode.CLAMP_TO_EDGE,
        ),
      )
    }
    bakedShadowMaterial = mat
    bakedShadowMaterialInstance = matInst

    // Single batched quad: 4 vertices (x, y, z, u, v), 2 triangles (6 indices).
    val vbData = ByteBuffer.allocateDirect(4 * 20).order(ByteOrder.nativeOrder())
    fun putVert(x: Float, y: Float, z: Float, u: Float, v: Float) {
      vbData.putFloat(x); vbData.putFloat(y); vbData.putFloat(z)
      vbData.putFloat(u); vbData.putFloat(v)
    }
    putVert(minX, groundY, minZ, 0f, 0f)
    putVert(maxX, groundY, minZ, 1f, 0f)
    putVert(maxX, groundY, maxZ, 1f, 1f)
    putVert(minX, groundY, maxZ, 0f, 1f)
    vbData.flip()

    val vb = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vbData) }
    bakedShadowVertexBuffer = vb

    val ibData = ByteBuffer.allocateDirect(6 * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    ibData.put(0); ibData.put(2); ibData.put(1)
    ibData.put(0); ibData.put(3); ibData.put(2)
    ibData.flip()

    val ib = IndexBuffer.Builder()
      .indexCount(6)
      .bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine)
      .also { it.setBuffer(engine, ibData) }
    bakedShadowIndexBuffer = ib

    val entity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(bounds.center[0], groundY, bounds.center[2], spanX * 0.5f, 0.05f, spanZ * 0.5f))
      .culling(true)
      .castShadows(false)
      .receiveShadows(false)
      .priority(1)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib, 0, 6)
      .material(0, matInst)
      .build(engine, entity)
    scene.addEntity(entity)
    bakedShadowEntity = entity
  }

  private fun destroyBakedShadowBatch() {
    if (bakedShadowEntity != 0) {
      scene.removeEntity(bakedShadowEntity)
      engine.destroyEntity(bakedShadowEntity)
      EntityManager.get().destroy(bakedShadowEntity)
      bakedShadowEntity = 0
    }
    bakedShadowVertexBuffer?.let { engine.destroyVertexBuffer(it) }
    bakedShadowVertexBuffer = null
    bakedShadowIndexBuffer?.let { engine.destroyIndexBuffer(it) }
    bakedShadowIndexBuffer = null
    bakedShadowMaterialInstance?.let { engine.destroyMaterialInstance(it) }
    bakedShadowMaterialInstance = null
    bakedShadowMaterial?.let { engine.destroyMaterial(it) }
    bakedShadowMaterial = null
    bakedShadowTexture?.let { engine.destroyTexture(it) }
    bakedShadowTexture = null
  }

  private fun applyLighting(
    preset: String,
    season: String,
    azimuthDegrees: Double,
    altitudeDegrees: Double,
    exposureBias: Double,
    reBakeShadows: Boolean,
    cloudCover: Float = 0.45f,
    skyHaze: Float = 0.40f,
    skyWarmth: Float = 0.50f,
    skyTint: String = "natural",
    interactive: Boolean = false,
    animate: Boolean = false,
  ) {
    val nextState = VisualizationLightingAnimator.resolveState(
      preset = preset,
      season = season,
      azimuthDegrees = azimuthDegrees,
      altitudeDegrees = altitudeDegrees,
      exposureBias = exposureBias,
      reBakeShadows = reBakeShadows,
      cloudCover = cloudCover,
      skyHaze = skyHaze,
      skyWarmth = skyWarmth,
      skyTint = skyTint,
      hasExteriorEnv = exteriorEnvironment != null,
    )
    if (animate && !interactive) {
      if (lightingAnimator.animateTo(nextState)) {
        requestRender()
        return
      }
    } else {
      lightingAnimator.snapTo(nextState)
    }
    renderLightingState(nextState, interactive = interactive)
  }

  private fun renderLightingState(
    state: VisualizationLightingAnimator.LightingState,
    interactive: Boolean,
  ) {
    val preset = state.preset
    val season = state.season
    val azimuthDegrees = state.azimuthDegrees
    val altitude = state.altitudeDegrees
    val exposureBias = state.exposureBias
    val reBakeShadows = state.reBakeShadows
    val cloudCover = state.cloudCover
    val skyHaze = state.skyHaze
    val skyWarmth = state.skyWarmth
    val skyTint = state.skyTint

    val previewChanged = lightingPreview != interactive
    lightingPreview = interactive
    val azRad = Math.toRadians(azimuthDegrees)
    val altRad = Math.toRadians(altitude)
    val cosAlt = cos(altRad)
    val dx = -(cosAlt * cos(azRad)).toFloat()
    val dy = -sin(altRad).toFloat()
    val dz = -(cosAlt * sin(azRad)).toFloat()
    sunDirection = floatArrayOf(dx, dy, dz)

    // Season grading parameters: [wbTemp, wbTint, contrast, saturation]
    val seasonVals = when (season) {
      "spring" -> floatArrayOf(0.98f, 1.00f, 0.97f, 1.05f, -0.04f, -0.04f, 1.10f, 1.14f)
      "autumn" -> floatArrayOf(1.00f, 0.86f, 0.68f, 0.88f, 0.16f, 0.02f, 1.14f, 1.14f)
      "winter" -> floatArrayOf(0.84f, 0.92f, 1.00f, 0.82f, -0.18f, 0.02f, 1.08f, 0.86f)
      else -> floatArrayOf(1.00f, 0.98f, 0.92f, 1.00f, 0.04f, 0.00f, 1.12f, 1.10f)
    }

    val sunR = state.sunR
    val sunG = state.sunG
    val sunB = state.sunB
    val outdoorLight = VisualizationLightingAnimator.outdoorLightFactor(altitude, exteriorEnvironment != null)
    val sunIntensity = VisualizationLightingAnimator.sunIntensityFor(state, exteriorEnvironment != null)
    // The urban HDRI contains a brighter sky than the daylight cubemap.
    // Keep interior IBL around ~5200 lux so walls & dark appliances stay softly readable while shadows keep ~4.5:1 contrast.
    val environmentScale = if (isExterior) {
      if (usesUrbanLight) 0.62f else 1.0f
    } else {
      (if (usesUrbanLight) 0.62f else 1.0f) * 0.33f
    }
    val iblIntensity = state.iblBaseIntensity * state.seasonIblScale * (0.11f + 0.89f * outdoorLight) * environmentScale
    val baseSensitivity = state.baseSensitivity
    fixtureGlow = state.fixtureGlowTarget
    lowSun = altitude in 0.0..20.0 && preset != "night" && cloudCover < .85f
    buildingLighting.setTargetGlow(fixtureGlow * 2.35f)
    val lightVals = buildingLighting.uniformValues()
    sample?.setBuildingLighting(lightVals)
    backgroundCity?.setBuildingLighting(lightVals)
    backgroundCity?.setStreetLightGlow(fixtureGlow)
    exteriorEnvironment?.updateStreetLights(fixtureGlow)
    updateBloom()
    if (buildingLighting.isAnimating) requestRender()

    val lm = engine.lightManager
    val sunInstance = lm.getInstance(sun)
    if (sunInstance != 0) {
      lm.setDirection(sunInstance, dx, dy, dz)
      lm.setColor(sunInstance, sunR, sunG, sunB)
      // Unified physical directional sunlight with real shadows across BOTH exterior and interior scenes.
      lm.setIntensity(sunInstance, sunIntensity)
      val dynamicAngularRadius = (state.baseAngularRadius + cloudCover * 3.2f).coerceIn(2.0f, 10.0f)
      lm.setSunAngularRadius(sunInstance, dynamicAngularRadius)
    }
    updateInteriorMoodLights(preset, dx, dy, dz)
    bounceRig.updateMood(preset, altitude, buildingLighting.intensity, buildingLighting.warmth)
    interiorAtmosphere?.updateLighting(preset, sunDirection, altitude)
    if (exteriorEnvironment != null) {
      exteriorEnvironment?.setProceduralSkyVisible(true)
    }
    if (interactive) {
      (scene.indirectLight ?: ibl)?.intensity = iblIntensity
    } else {
      val giLight = globalIllumination.updateIndirectLight(
        reflectionCubemap = iblTexture,
        intensity = iblIntensity,
        sunDirection = sunDirection,
        altitudeDegrees = altitude,
        preset = preset,
        season = season,
        skyWarmth = skyWarmth,
        skyTint = skyTint,
        isExterior = isExterior,
      )
      if (giLight != null) {
        ibl?.let { engine.destroyIndirectLight(it) }
        ibl = null
      } else {
        ibl?.intensity = iblIntensity
      }
      globalIllumination.applyGtao(
        view = view,
        enabled = true,
        radius = aoRadius,
        intensity = aoIntensity,
        sunDirection = if (isExterior) sunDirection else interiorPrimaryShadowDir,
        sceneDistance = baseSceneDistance,
        isExterior = isExterior,
      )
    }
    waterReflection?.invalidate()

    postProcessing.applyColorGrading(
      preset = preset,
      season = season,
      wbTemp = seasonVals[4],
      wbTint = seasonVals[5],
      seasonContrast = seasonVals[6],
      seasonSaturation = seasonVals[7],
      isExterior = isExterior,
    )

    val evMult = Math.pow(2.0, exposureBias).toFloat().coerceIn(0.25f, 4.0f)
    val sensitivity = baseSensitivity * evMult
    camera.setExposure(16f, 1f / 125f, sensitivity)
    val horizon = exteriorEnvironment?.updateLighting(sunDirection, altitude, season, cloudCover, skyHaze, skyWarmth, skyTint)
    view.fogOptions = View.FogOptions().apply {
      enabled = true
      val fogStart = if (isExterior) {
        (baseSceneDistance * 0.19).toFloat().coerceIn(3f, 65f)
      } else {
        (baseSceneDistance * 3.4).toFloat().coerceIn(7.8f, 10.5f)
      }
      distance = if (horizon != null) fogStart
        else (baseSceneDistance * 0.45).toFloat().coerceAtLeast(15f)
      maximumOpacity = if (horizon != null) 1f else when (season) {
        "winter" -> 0.55f
        "autumn" -> 0.42f
        else -> 0.28f
      }
      density = if (horizon != null) {
        val seasonalHaze = when (season) {
          "winter" -> 1.25
          "autumn" -> 1.12
          else -> 1.0
        }
        val haze = skyHaze.coerceIn(0f, 1f)
        if (isExterior) {
          ((0.095 + 0.68 * haze * haze) * seasonalHaze / baseSceneDistance.coerceAtLeast(45.0)).toFloat()
        } else {
          ((0.18 + 0.55 * haze * haze) * seasonalHaze / 22.0).toFloat()
        }
      } else when (season) {
        "winter" -> 0.14f
        "autumn" -> 0.10f
        else -> 0.06f
      }
      color = if (horizon != null) {
        height = exteriorEnvironment?.groundY ?: 0f
        heightFalloff = (1.6 / baseSceneDistance.coerceAtLeast(55.0)).toFloat()
        // The shadowed volume handles sunlight. Keep horizon fog on the sky-matched
        // ambient term so the directional lobe cannot wash out the distant ground.
        inScatteringSize = -1f
        // Filament multiplies fog color by the pre-exposed IBL luminance.
        val luminance = (iblIntensity * sensitivity / (100f * 1.2f * 16f * 16f * 125f)).coerceAtLeast(0.01f)
        val exteriorWash = if (isExterior) 1.0f else 1.38f
        FloatArray(3) { (horizon[it] * exteriorWash) / luminance }
      } else when (season) {
        "winter" -> floatArrayOf(0.76f, 0.84f, 0.94f)
        "autumn" -> floatArrayOf(0.94f, 0.82f, 0.68f)
        "spring" -> floatArrayOf(0.84f, 0.92f, 0.96f)
        else -> floatArrayOf(0.86f, 0.91f, 0.98f)
      }
    }
    exteriorEnvironment?.updateAtmosphere(
      altitude, cloudCover.toDouble(), skyHaze.toDouble(), preset == "golden", lightingPreview,
    )
    if (reBakeShadows && exteriorEnvironment == null) {
      sample?.let { loaded ->
        if (!loaded.isLoading) {
          try {
            bakeStaticShadowBatch(loaded)
          } catch (t: Throwable) {
            Log.w("LumenSample", "Re-bake shadow failed", t)
          }
        }
      }
    }
    if (previewChanged) updateInteractiveEffects()
    settleFrames = if (interactive) 0 else 6
    requestRender()
  }

  override fun dispose() {
    if (disposed) return
    disposed = true
    mediaExporter?.cancelExport()
    container.removeCallbacks(settleRunnable)
    lightingChannel?.setMethodCallHandler(null)
    materialChannel?.setMethodCallHandler(null)
    navigationChannel?.setMethodCallHandler(null)
    Choreographer.getInstance().removeFrameCallback(this)
    ui.detach()
    destroyBakedShadowBatch()
    sample?.setPlanarReflection(null)
    waterReflection?.destroy()
    backgroundCity?.destroy()
    exteriorEnvironment?.destroy()
    interiorAtmosphere?.destroy()
    sample?.destroy()
    interiorLights.forEach { entity ->
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    scene.removeEntity(sun)
    engine.destroyEntity(sun); EntityManager.get().destroy(sun)
    globalIllumination.destroy()
    bounceRig.destroy()
    scene.indirectLight = null
    ibl?.let { engine.destroyIndirectLight(it) }
    iblTexture?.let { engine.destroyTexture(it) }
    scene.skybox = null
    skybox?.let { engine.destroySkybox(it) }
    skyboxTexture?.let { engine.destroyTexture(it) }
    view.colorGrading = null
    postProcessing.destroy()
    engine.destroyView(view); engine.destroyScene(scene); engine.destroyRenderer(renderer)
    engine.destroyCameraComponent(cameraEntity); EntityManager.get().destroy(cameraEntity)
    engine.destroy()
  }
}
