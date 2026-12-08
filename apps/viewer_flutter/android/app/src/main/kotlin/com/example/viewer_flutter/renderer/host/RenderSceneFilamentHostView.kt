package com.example.viewer_flutter

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.PointF
import android.graphics.RectF
import android.graphics.DashPathEffect
import android.opengl.Matrix
import android.view.MotionEvent
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import android.view.Choreographer
import android.view.Gravity
import android.view.Surface
import android.view.ScaleGestureDetector
import android.view.SurfaceView
import android.widget.FrameLayout
import android.widget.TextView
import com.google.android.filament.Camera
import com.google.android.filament.Colors
import com.google.android.filament.ColorGrading
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Filament
import com.google.android.filament.IndexBuffer
import com.google.android.filament.IndirectLight
import com.google.android.filament.LightManager
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.RenderableManager.PrimitiveType
import com.google.android.filament.Renderer
import com.google.android.filament.Scene
import com.google.android.filament.Skybox
import com.google.android.filament.SwapChain
import com.google.android.filament.Texture
import com.google.android.filament.VertexBuffer
import com.google.android.filament.View
import com.google.android.filament.Viewport
import com.google.android.filament.Box
import com.google.android.filament.android.DisplayHelper
import com.google.android.filament.android.UiHelper
import com.google.android.filament.filamat.MaterialBuilder
import com.google.android.filament.filamat.MaterialPackage
import com.google.android.filament.utils.KTX1Loader
import com.google.android.filament.utils.Utils
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.IntBuffer
import java.util.ArrayDeque
import kotlin.math.cos
import kotlin.math.atan2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.tan

private const val DEFAULT_RENDERER_STATUS = "Renderer initializing..."
private const val TAG = "RenderSceneFilament"
// A cache tile can still contain a substantial piece of facade geometry.  Do
// not turn a cache hit into one giant UI-thread GPU upload: show a useful
// first image, then submit the remaining immutable tiles in small pulses.

// External mesh formats (FBX and equivalent payloads) do not carry BIM
// semantics that can be used to select a small architectural edge subset.
// Keep a bounded, deterministic edge budget so their linework is visible
// without turning a large imported scene into a second full mesh upload.

internal class RenderSceneFilamentHostView(
  context: Context,
  initialScene: SceneState? = null,
  internal val onObjectTapped: (Long?) -> Unit = {},
  internal val onCameraChanged: (Map<String, Any?>) -> Unit = {},
) : FrameLayout(context), UiHelper.RendererCallback, Choreographer.FrameCallback {

  companion object {
    init {
      Filament.init()
      MaterialBuilder.init()
      Utils.init()
    }

    @Volatile
    private var prewarmStarted = false

    fun prewarm() {
      if (prewarmStarted) return
      prewarmStarted = true
      Thread({
        try {
          Filament.init()
          MaterialBuilder.init()
          Utils.init()
          val prewarmBackend = Engine.Backend.OPENGL
          val engine = Engine.create(prewarmBackend)
          val targetApi = MaterialBuilder.TargetApi.OPENGL
          try {
            compileMaterialPackage(engine, "RenderSceneArchitectural", ARCHITECTURAL_SHADED_MAT, lit = true, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneWindowGlass", GLASS_MAT, transparent = true, lit = false, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneWall", WALL_SURFACE_MAT, lit = true, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneWallGlass", GLASS_MAT, transparent = true, lit = false, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneFloor", FLOOR_MAT, lit = true, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneSolid", FLAT_COLOR_MAT, lit = true, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneSolidWindowGlass", GLASS_MAT, transparent = true, lit = false, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneSolidFloor", SOLID_FLOOR_MAT, lit = true, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneSolidWall", WALL_SURFACE_MAT, lit = true, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneSolidWallGlass", GLASS_MAT, transparent = true, lit = false, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneEdges", UNLIT_COLOR_MAT, lit = false, depthWrite = false, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderScenePlanEdges", UNLIT_COLOR_MAT, lit = false, depthCulling = false, depthWrite = false, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneGrid", GRID_MAT, transparent = true, lit = false, grid = true, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneShadowReceiver", FLAT_COLOR_MAT, lit = true, targetApi = targetApi)
            compileMaterialPackage(engine, "RenderSceneBakedShadow", UNLIT_COLOR_MAT, transparent = true, lit = false, targetApi = targetApi)
            Log.i(TAG, "Filament prewarm complete ($prewarmBackend): precompiled ${compiledMaterialPackages.size} material packages in background.")
          } finally {
            engine.destroy()
          }
        } catch (t: Throwable) {
          Log.w(TAG, "Filament prewarm non-fatal: ${t.message}")
        }
      }, "filament-prewarm").start()
    }

    private val STATIC_SURFACE_TRIANGLES = RenderSceneStyle.STATIC_SURFACE_TRIANGLES
    private val STATIC_SELECTION_BOUNDS_EDGES = RenderSceneStyle.STATIC_SELECTION_BOUNDS_EDGES
  }

  internal val renderSurface = SurfaceView(context)
  internal var activeBackend: Engine.Backend = Engine.Backend.OPENGL
  internal fun activeMaterialTargetApi(): MaterialBuilder.TargetApi =
    if (activeBackend == Engine.Backend.VULKAN) MaterialBuilder.TargetApi.VULKAN else MaterialBuilder.TargetApi.OPENGL
  internal val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
  internal val selectionOverlay = NativeSelectionOverlay(context)
  internal val statusView = TextView(context)
  internal val choreographer = Choreographer.getInstance()
  private val uiHelper = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)
  internal val displayHelper = DisplayHelper(context, Handler(Looper.getMainLooper()))
  internal val sectionBoxHandler = Handler(Looper.getMainLooper())
  private var antiAliasingBeforeInteraction: View.AntiAliasing? = null
  private var ambientOcclusionBeforeInteraction: View.AmbientOcclusion? = null
  private var interactionQualityReduced = false
  private val shadowResume = Runnable {
    if (!touching && !orbitInertiaActive) {
      if (lightingManager.realShadowVisible(projectionMode)) {
        filamentView?.setShadowingEnabled(true)
      }
      antiAliasingBeforeInteraction?.let { savedAa ->
        filamentView?.antiAliasing = savedAa
        antiAliasingBeforeInteraction = null
      }
      ambientOcclusionBeforeInteraction?.let { savedAo ->
        filamentView?.ambientOcclusion = savedAo
        ambientOcclusionBeforeInteraction = null
      }
      if (interactionQualityReduced) {
        filamentView?.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
          enabled = false
          minScale = 1.0f
          maxScale = 1.0f
          sharpness = 0.95f
        }
        interactionQualityReduced = false
      }
      selectionOverlay.invalidate()
      requestRender()
    }
  }

  internal fun pauseShadowsDuringInteraction() {
    sectionBoxHandler.removeCallbacks(shadowResume)
    val faceDraws = renderables.size + faceBatches.size + instanceFaceGroups.size
    if (faceDraws <= 2500) return
    if (lightingManager.realShadowVisible(projectionMode)) {
      filamentView?.setShadowingEnabled(false)
    }
    if (antiAliasingBeforeInteraction == null) {
      antiAliasingBeforeInteraction = filamentView?.antiAliasing
    }
    filamentView?.antiAliasing = View.AntiAliasing.NONE
    if (!interactionQualityReduced) {
      ambientOcclusionBeforeInteraction = filamentView?.ambientOcclusion
      filamentView?.ambientOcclusion = View.AmbientOcclusion.NONE
      filamentView?.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
        enabled = true
        minScale = 0.78f
        maxScale = 1.0f
        sharpness = 0.95f
      }
      interactionQualityReduced = true
    }
  }

  internal fun scheduleShadowResume() {
    sectionBoxHandler.removeCallbacks(shadowResume)
    sectionBoxHandler.postDelayed(shadowResume, 100L)
  }
  private var fitSectionBoxOnNextRebuild: Boolean
    get() = clipController.fitSectionBoxOnNextRebuild
    set(value) { clipController.fitSectionBoxOnNextRebuild = value }
  private var fitSectionViewOnNextRebuild: Boolean
    get() = clipController.fitSectionViewOnNextRebuild
    set(value) { clipController.fitSectionViewOnNextRebuild = value }
  private val sectionBoxRebuild: Runnable get() = clipController.sectionBoxRebuild
  internal val visibleKinds = linkedSetOf<String>().apply {
    addAll(
      setOf(
        "wall",
        "door",
        "window",
        "slab",
        "floor",
        "ceiling",
        "roof",
        "column",
        "beam",
        "stair",
        "room",
        "proxy",
      )
    )
  }

  internal var engine: Engine? = null
  internal var renderer: Renderer? = null
  internal var scene: Scene? = null
  internal var filamentView: View? = null
  internal var camera: Camera? = null
  internal var skybox: Skybox? = null
  internal var colorSkybox: Skybox? = null

  private val bindings = RenderScenePresenterBindings(this)
  internal val lightingManager get() = bindings.lightingManager
  internal val nativeCacheStreamer get() = bindings.streamer
  internal val touchHandler get() = bindings.touchHandler
  internal val cameraController get() = bindings.cameraController
  internal val cachePresenter get() = bindings.cachePresenter
  internal val benchmarkController get() = bindings.benchmarkController
  internal val authoringPresenter get() = bindings.authoringPresenter
  internal val clipController get() = bindings.clipController
  internal val viewportController get() = bindings.viewportController
  internal val batchController get() = bindings.batchController
  internal val objectLoader get() = bindings.objectLoader
  internal val frameRenderer get() = bindings.frameRenderer
  internal val diagnosticsPresenter get() = bindings.diagnosticsPresenter

  internal val hdriSkybox: Skybox? get() = lightingManager.hdriSkybox
  internal var colorGrading: ColorGrading? = null
  internal var sceneMetrics = FilamentSceneMetrics(
    bounds = SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0)),
    objectCount = 0,
    vertexCount = 0,
    indexCount = 0,
    edgeBatchCount = 0,
    edgeVertexCount = 0,
    edgeIndexCount = 0,
    instanceGroupCount = 0,
    instancedObjectCount = 0,
    sharedFaceVertexCount = 0,
  )
  internal var currentScene: SceneState? = initialScene
  // The authoritative compatibility scene remains available while a native
  // cache is displayed. Edits still return here during the migration, and the
  // A/B harness can restore the identical JSON renderer without reparsing IFC.
  internal var compatibilityScene: SceneState? = initialScene
  internal var nativeBimCache: NativeBimCacheBridge.NativeBimCache? = null
  internal var nativeCacheLoadRevision = 0L
  internal val nativeCacheResidentChunks: LinkedHashSet<Int> get() = nativeCacheStreamer.nativeCacheResidentChunks
  internal var nativeCacheFullBounds: SceneBounds? = null
  internal var edgeLineStyle: String = "revit"
  internal var edgeLineWidth: Float = 0.52f
  internal var currentSceneFingerprint: Long? = null
  internal var selectedElementId: Long?
    get() = authoringPresenter.selectedElementId
    set(value) { authoringPresenter.selectedElementId = value }
  internal var selectedElementIds: Set<Long>
    get() = authoringPresenter.selectedElementIds
    set(value) { authoringPresenter.selectedElementIds = value }
  internal var highlightedElementId: Long?
    get() = authoringPresenter.highlightedElementId
    set(value) { authoringPresenter.highlightedElementId = value }
  // A move preview is a renderer-local transform. It is cleared as soon as
  // the Flutter authoring flow commits/cancels, so it never becomes a second
  // document state or forces a scene reload for every pointer sample.
  internal var movePreviewElementId: Long?
    get() = authoringPresenter.movePreviewElementId
    set(value) { authoringPresenter.movePreviewElementId = value }
  internal var movePreviewDelta: ScenePoint
    get() = authoringPresenter.movePreviewDelta
    set(value) { authoringPresenter.movePreviewDelta = value }
  internal var renderDirty: Boolean
    get() = frameRenderer.renderDirty
    set(value) { frameRenderer.renderDirty = value }
  internal var interactiveUntilMs: Long
    get() = frameRenderer.interactiveUntilMs
    set(value) { frameRenderer.interactiveUntilMs = value }
  internal val benchmarkTick: Runnable get() = benchmarkController.benchmarkTick
  internal var rendererBenchmark: RendererBenchmarkRun? = null
  internal var materialBuilderReady = false
  internal var materials: RenderSceneMaterialBundle? = null
  internal val material: Material? get() = materials?.material
  internal val wallMaterial: Material? get() = materials?.wallMaterial
  internal val wallGlassMaterial: Material? get() = materials?.wallGlassMaterial
  internal val windowMaterial: Material? get() = materials?.windowMaterial
  internal val windowGlassMaterial: Material? get() = materials?.windowGlassMaterial
  internal val solidWallMaterial: Material? get() = materials?.solidWallMaterial
  internal val solidWallGlassMaterial: Material? get() = materials?.solidWallGlassMaterial
  internal val solidWindowMaterial: Material? get() = materials?.solidWindowMaterial
  internal val solidWindowGlassMaterial: Material? get() = materials?.solidWindowGlassMaterial
  internal val edgeMaterial: Material? get() = materials?.edgeMaterial
  internal val planEdgeMaterial: Material? get() = materials?.planEdgeMaterial
  internal val gridMaterial: Material? get() = materials?.gridMaterial
  internal val groundMaterial: Material? get() = materials?.groundMaterial
  internal val shadowMaterial: Material? get() = materials?.shadowMaterial
  internal val renderables = linkedMapOf<Long, FilamentRenderableEntry>()
  internal val faceBatches = mutableListOf<FaceBatchEntry>()
  internal val instanceFaceGroups = mutableListOf<InstanceFaceGroupEntry>()
  // Keep small interactive authoring scenes element-local.  Repeated doors
  // and windows are instanced only once the scene is large enough to use the
  // batched renderer; this lets a single opening edit replace one renderable
  // instead of rebuilding an instance group and all surrounding faces.
  internal var instanceGroupingEnabled = false
  internal val edgeBatches = mutableListOf<EdgeBatchEntry>()
  internal var staticShadowBatch: StaticShadowBatchEntry? = null
  internal var gridBatch: GridBatchEntry? = null
  internal var groundReceiver: GroundReceiverEntry? = null
  internal val edgeGeometryCache = linkedMapOf<Long, CachedEdgeGeometry>()
  internal val visualObjectCache = linkedMapOf<Long, CachedVisualObject>()
  internal var importedMeshEdgeBudgetRemaining = RenderSceneHostEdgeBuilder.IMPORTED_MESH_EDGE_SEGMENT_BUDGET
  internal var nativeCacheEdgeBudgetRemaining: Int
    get() = nativeCacheStreamer.nativeCacheEdgeBudgetRemaining
    set(value) {
      val delta = nativeCacheStreamer.nativeCacheEdgeBudgetRemaining - value
      if (delta > 0) nativeCacheStreamer.consumeEdgeBudget(delta)
    }
  internal val attachedEntities = linkedSetOf<Int>()
  internal var statusMessage = DEFAULT_RENDERER_STATUS
  internal var disposed = false
  internal var orbitCenter: ScenePoint
    get() = cameraController.orbitCenter
    set(value) { cameraController.orbitCenter = value }
  internal var orbitYawRadians: Double
    get() = cameraController.orbitYawRadians
    set(value) { cameraController.orbitYawRadians = value }
  internal var orbitPitchRadians: Double
    get() = cameraController.orbitPitchRadians
    set(value) { cameraController.orbitPitchRadians = value }
  internal var orbitDistance: Double
    get() = cameraController.orbitDistance
    set(value) { cameraController.orbitDistance = value }
  internal var topDownZoom: Double
    get() = cameraController.topDownZoom
    set(value) { cameraController.topDownZoom = value }
  internal var edgeGeometryPixelsPerMeter: Double
    get() = cameraController.edgeGeometryPixelsPerMeter
    set(value) { cameraController.edgeGeometryPixelsPerMeter = value }
  internal var isometricCurvedWallEdgeVisible: Boolean
    get() = cameraController.isometricCurvedWallEdgeVisible
    set(value) { cameraController.isometricCurvedWallEdgeVisible = value }
  internal var projectionMode = "topDown"
  // Plan filtering is a renderer presentation concern. The semantic scene
  // remains the source of truth, while cache chunks can be attached/detached
  // by level without rebuilding the native scene.
  internal var activeLevelId: Long? = null
  internal var orbitProjectionStyle = "perspective"
  // VIEWPORT FREEZE (2026-08-27): keep the 4c61f3c Solid/Shaded contract
  // intact. Faces stay filled and every scene uses the depth-tested,
  // Revit-like edge pass. Edge ribbons adapt their world width at model-fit
  // scale; they do not switch to an unoccluded wireframe-like pass.
  internal var displayStyle = "shaded"
  internal var activeDiscipline = "architecture"
  internal var viewportTheme = "light"
  internal var shadowsEnabled = true
  internal var ambientOcclusionEnabled = false
  internal var hdriVisible = false
  internal var shadowSoftness: String = "sharp"
  internal var sectionCutFillColor: String = "black"
  internal var sectionCutEdgeWidth: Float = 2.4f
  internal var sectionSunCutThrough: Boolean = true
  internal var edgeLineColorMode: String = "dark"

  internal fun sectionCutCapRgba(): FloatArray = when (sectionCutFillColor) {
    "black" -> floatArrayOf(0.06f, 0.07f, 0.08f, 1.0f)
    "slate" -> floatArrayOf(0.39f, 0.45f, 0.55f, 1.0f)
    "light" -> floatArrayOf(0.89f, 0.91f, 0.94f, 1.0f)
    "terracotta" -> floatArrayOf(0.55f, 0.23f, 0.17f, 1.0f)
    else -> floatArrayOf(0.12f, 0.13f, 0.14f, 1.0f)
  }
  internal var clipVolume: ClipVolumeState
    get() = clipController.clipVolume
    set(value) { clipController.clipVolume = value }
  internal val sectionBoxEnabled: Boolean get() = clipController.sectionBoxEnabled
  internal val sectionBoxMin: ScenePoint get() = clipController.sectionBoxMin
  internal val sectionBoxMax: ScenePoint get() = clipController.sectionBoxMax
  internal val clipPlanes: List<ClipPlane> get() = clipController.clipPlanes
  internal var sectionSceneMin: ScenePoint
    get() = clipController.sectionSceneMin
    set(value) { clipController.sectionSceneMin = value }
  internal var sectionSceneMax: ScenePoint
    get() = clipController.sectionSceneMax
    set(value) { clipController.sectionSceneMax = value }
  internal val touching: Boolean get() = touchHandler.touching
  internal val multiTouching: Boolean get() = touchHandler.multiTouching
  internal val orbitInertiaActive: Boolean get() = touchHandler.orbitInertiaActive
  internal var nativeOrbitCameraActive: Boolean
    get() = cameraController.nativeOrbitCameraActive
    set(value) { cameraController.nativeOrbitCameraActive = value }
  internal var liveCameraStateDirty: Boolean
    get() = cameraController.liveCameraStateDirty
    set(value) { cameraController.liveCameraStateDirty = value }
  internal var edgeGeometryScaleRefreshPending: Boolean
    get() = cameraController.edgeGeometryScaleRefreshPending
    set(value) { cameraController.edgeGeometryScaleRefreshPending = value }
  internal var edgeGeometryRefreshPosted: Boolean
    get() = cameraController.edgeGeometryRefreshPosted
    set(value) { cameraController.edgeGeometryRefreshPosted = value }
  internal val edgeGeometryRefresh: Runnable
    get() = cameraController.edgeGeometryRefresh

  init {
    setBackgroundColor(Color.rgb(243, 247, 244))
    addView(
      renderSurface,
      LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT),
    )
    // Clear background SurfaceView pixels cleanly via an opaque pixel format.
    renderSurface.holder.setFormat(PixelFormat.OPAQUE)
    renderSurface.setOnTouchListener { _, event -> handleTouchEvent(event) }
    addView(
      selectionOverlay,
      LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT),
    )
    selectionOverlay.setOnTouchListener { _, event -> handleSectionOverlayTouch(event) }
    addView(
      statusView,
      LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.START or Gravity.TOP),
    )
    statusView.setPadding(24, 16, 24, 16)
    statusView.setTextColor(Color.rgb(17, 24, 39))
    statusView.setBackgroundColor(Color.argb(180, 255, 255, 255))
    statusView.typeface = Typeface.MONOSPACE
    statusView.textSize = 12f
    statusView.maxLines = 2
    statusView.text = DEFAULT_RENDERER_STATUS
    // Native telemetry remains available through the diagnostics channel, but
    // it is never an on-canvas BIM workspace overlay. The visible UI belongs
    // to Flutter's intentionally scoped debug tools instead.
    statusView.visibility = android.view.View.GONE

    uiHelper.renderCallback = this
    uiHelper.attachTo(renderSurface)
    // Android SurfaceView dispatches directly to the Filament SwapChain without extra copy.
    renderSurface.isClickable = false

    val initialized = initFilamentEngine(Engine.Backend.OPENGL)
    if (initialized) {
      currentScene?.let { loadScene(it) }
    }
  }

  private fun destroyEngineComponents() {
    val eng = engine ?: return
    lightingManager.destroyLights(eng, scene)
    scene?.let { scn -> eng.destroyScene(scn) }
    filamentView?.let { view -> eng.destroyView(view) }
    colorGrading?.let { grading -> eng.destroyColorGrading(grading) }
    colorSkybox?.let { box -> eng.destroySkybox(box) }
    renderer?.let { rend -> eng.destroyRenderer(rend) }
    camera?.let { cam ->
      eng.destroyCameraComponent(cam.entity)
      EntityManager.get().destroy(cam.entity)
    }
    materials?.let { bundle -> bundle.destroy(eng) }
    materials = null
    eng.destroy()
    renderer = null
    scene = null
    filamentView = null
    camera = null
    skybox = null
    colorSkybox = null
    colorGrading = null
    engine = null
    materialBuilderReady = false
  }

  private fun initFilamentEngine(backend: Engine.Backend): Boolean {
    return try {
      val filamentEngine = Engine.create(backend)
      activeBackend = backend
      // Repeated BIM types share one geometry and MaterialInstance below.
      // Filament can then collapse their independent entities/transforms into
      // hardware-instanced submissions automatically.
      filamentEngine.isAutomaticInstancingEnabled = true
      engine = filamentEngine
      renderer = filamentEngine.createRenderer()
      renderer?.setClearOptions(Renderer.ClearOptions().apply {
        clear = true
        clearColor = doubleArrayOf(0.95, 0.96, 0.95, 1.0)
      })
      scene = filamentEngine.createScene()
      filamentView = filamentEngine.createView()
      filamentView?.isFrustumCullingEnabled = true
      filamentView?.isTransparentPickingEnabled = true
      filamentView?.antiAliasing = View.AntiAliasing.FXAA
      filamentView?.multiSampleAntiAliasingOptions = View.MultiSampleAntiAliasingOptions().apply {
        enabled = true
        sampleCount = 4
      }
      filamentView?.dithering = View.Dithering.NONE
      val aoOptions = View.AmbientOcclusionOptions().apply {
        enabled = false
        quality = View.QualityLevel.HIGH
        upsampling = View.QualityLevel.HIGH
        bilateralThreshold = 0.03f
        intensity = 0.50f
        radius = 0.25f
      }
      filamentView?.ambientOcclusionOptions = aoOptions
      filamentView?.ambientOcclusion = View.AmbientOcclusion.NONE
      filamentView?.bloomOptions = View.BloomOptions().apply {
        enabled = false
      }
      filamentView?.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
        enabled = false
        minScale = 1.0f
        maxScale = 1.0f
        sharpness = 0.95f
      }
      filamentView?.renderQuality = View.RenderQuality().apply {
        hdrColorBuffer = View.QualityLevel.HIGH
      }
      camera = filamentEngine.createCamera(EntityManager.get().create())
      filamentView?.scene = scene
      filamentView?.camera = camera
      filamentView?.setShadowingEnabled(false)
      filamentView?.setShadowType(View.ShadowType.PCF)
      filamentView?.setDithering(View.Dithering.NONE)
      colorGrading = ColorGrading.Builder()
        .toneMapping(ColorGrading.ToneMapping.LINEAR)
        .build(filamentEngine)
      filamentView?.colorGrading = colorGrading
      filamentView?.viewport = Viewport(0, 0, 1, 1)
      colorSkybox = Skybox.Builder().color(0.91f, 0.92f, 0.91f, 1.0f).build(filamentEngine)
      skybox = colorSkybox
      scene?.skybox = colorSkybox
      applyViewportTheme()
      lightingManager.createSunLight(filamentEngine)
      lightingManager.createFillLight(filamentEngine)
      lightingManager.loadHdriEnvironment(filamentEngine)
      lightingManager.applyDisplayLightingPreset()
      filamentView?.setShadowingEnabled(lightingManager.realShadowVisible(projectionMode))
      materialBuilderReady = buildRuntimeMaterial()
      if (!materialBuilderReady) {
        Log.w(TAG, "Material build failed on backend=$backend")
        destroyEngineComponents()
        return false
      }
      statusMessage = "Filament renderer created ($backend)."
      Log.i(TAG, "Filament engine initialized with backend=$backend")
      updateStatus()
      true
    } catch (error: Throwable) {
      statusMessage = "Filament init failed ($backend): ${error.message ?: error::class.java.simpleName}"
      Log.w(TAG, statusMessage, error)
      destroyEngineComponents()
      updateStatus()
      false
    }
  }


  fun loadScene(
    newScene: SceneState?,
    preserveNativeCache: Boolean = false,
    targetProjectionMode: String? = null,
    preserveCameraOverride: Boolean? = null,
  ) = objectLoader.loadScene(
    newScene = newScene,
    preserveNativeCache = preserveNativeCache,
    targetProjectionMode = targetProjectionMode,
    preserveCameraOverride = preserveCameraOverride,
  )

  /**
   * Opens a validated engine cache away from the Android UI thread, then uses
   * its direct native vertex/index buffers for Filament. This follows the
   * compatibility scene load so a stale or unavailable cache never prevents a
   * model from opening.
   */
  fun loadNativeBimCache(cachePath: String, sourceIfcPath: String) =
    cachePresenter.loadNativeBimCache(cachePath, sourceIfcPath)

  /**
   * Installs a cache that was opened by the preparation handshake. Ownership
   * moves to this view only after the revision/disposal check succeeds.
   */
  fun loadNativeBimCache(
    loaded: NativeBimCacheBridge.NativeBimCache,
    sourceIfcPath: String,
  ) = cachePresenter.loadNativeBimCache(loaded, sourceIfcPath)

  /**
   * Rebinds the lightweight cache-backed semantic overlay after a plan tab
   * temporarily supplied a compatibility scene. GPU chunks stay resident;
   * this is intentionally a state/overlay operation only.
   */
  fun restoreNativeBimCachePresentation() =
    cachePresenter.restoreNativeBimCachePresentation()

  /**
   * Restores the authoritative overlay after a nearby plan temporarily used
   * the resident ordinary JSON scene. The Filament batches are kept intact.
   */
  fun restoreRetainedNativeScenePresentation() =
    cachePresenter.restoreRetainedNativeScenePresentation()

  internal fun hasRetainedSceneGeometry(): Boolean =
    cachePresenter.hasRetainedSceneGeometry()

  internal fun closeNativeBimCache() =
    cachePresenter.closeNativeBimCache()

  /**
   * Runs a repeatable renderer-only tablet benchmark. The JSON path uses the
   * same already-decoded compatibility scene; the cache path opens the same
   * IFC-derived binary cache. This isolates renderer/open/submission costs
   * from human gesture variability and never edits the IFC or BIM session.
   */
  fun runAutomatedRendererBenchmark(
    mode: String,
    sourceIfcPath: String? = null,
    cachePath: String? = null,
    cacheCompileStats: NativeBimCacheCompileStats? = null,
  ) = benchmarkController.runAutomatedRendererBenchmark(mode, sourceIfcPath, cachePath, cacheCompileStats)

  internal fun nativeCacheSceneState(cache: NativeBimCacheBridge.NativeBimCache): SceneState =
    cachePresenter.nativeCacheSceneState(cache)

  fun clearScene() = objectLoader.clearScene()

  internal fun resetClipVolumeState() = clipController.resetClipVolumeState()

  internal fun applyFittedCameraParameters(bounds: SceneBounds) = cameraController.applyFittedCameraParameters(bounds)


  fun fitCamera() {
    if (camera == null) return
    // An explicit fit is a new camera authority boundary. The next Flutter
    // sync may safely apply its freshly reset fit snapshot.
    val selectedIds = authoringPresenter.selectedElementIds
    val selBounds = if (selectedIds.isNotEmpty()) {
      selectionOverlay.boundsForSelection(selectedIds)
    } else null
    val metrics = sceneMetrics
    val cacheBounds = nativeCacheFullBounds
    val boundsToFit = if (selBounds != null && selBounds.max.x > selBounds.min.x) {
      selBounds
    } else if (sectionBoxEnabled && projectionMode == "isometric" &&
      sectionBoxMax.x > sectionBoxMin.x && sectionBoxMax.y > sectionBoxMin.y && sectionBoxMax.z > sectionBoxMin.z) {
      SceneBounds(sectionBoxMin, sectionBoxMax)
    } else if (nativeBimCache != null && cacheBounds != null &&
      cacheBounds.max.x > cacheBounds.min.x) {
      cacheBounds
    } else {
      metrics.bounds
    }
    applyFittedCameraParameters(boundsToFit)
    configureCameraProjection()
    updateOrbitCamera()
    if (nativeBimCache != null) {
      refreshNativeCacheVisibility()
    }
    interactiveUntilMs = SystemClock.uptimeMillis() + 500L
    syncVisualOverlay()
    requestRender(500L)
    updateStatus(if (selBounds != null) "Focused on selection (${selectedIds.size} objects)." else "Camera fitted to ${metrics.objectCount} objects.")
    invalidate()
  }

  fun setProjectionMode(mode: String) = viewportController.setProjectionMode(mode)

  fun setOrbitProjectionStyle(style: String) = viewportController.setOrbitProjectionStyle(style)

  fun setCamera(payload: Map<*, *>?) = viewportController.setCamera(payload)

  fun setRenderPerformanceSettings(
    shadows: Boolean?,
    ambientOcclusion: Boolean?,
    antiAliasing: String?,
    targetFps: Int?,
    edgeLineStyle: String? = null,
    edgeLineWidth: Float? = null,
    sunAzimuthDegrees: Double? = null,
    sunAltitudeDegrees: Double? = null,
    shadowIntensity: Double? = null,
    shadowSoftness: String? = null,
    sectionCutFillColor: String? = null,
    sectionCutEdgeWidth: Float? = null,
    sectionSunCutThrough: Boolean? = null,
    ambientLightIntensity: Double? = null,
    edgeLineColorMode: String? = null,
    showSectionBoxFrame: Boolean? = null,
  ) = viewportController.setRenderPerformanceSettings(
    shadows,
    ambientOcclusion,
    antiAliasing,
    targetFps,
    edgeLineStyle,
    edgeLineWidth,
    sunAzimuthDegrees,
    sunAltitudeDegrees,
    shadowIntensity,
    shadowSoftness,
    sectionCutFillColor,
    sectionCutEdgeWidth,
    sectionSunCutThrough,
    ambientLightIntensity,
    edgeLineColorMode,
    showSectionBoxFrame,
  )

  internal fun applyEdgeParams(instance: MaterialInstance) {
    if (!instance.material.hasParameter("edgeParams")) return
    val styleMode = when (edgeLineStyle) {
      "sketchy" -> 1.0f
      "technical" -> 2.0f
      "off" -> 3.0f
      else -> 0.0f
    }
    instance.setParameter("edgeParams", edgeLineWidth.coerceIn(0.40f, 1.80f), styleMode, 0.0f, 0.0f)
  }

  fun setDisplayStyle(style: String) = viewportController.setDisplayStyle(style)

  fun setActiveDiscipline(discipline: String) = viewportController.setActiveDiscipline(discipline)

  private fun rebuildNativeBimCacheEdgeBatches() = viewportController.rebuildNativeBimCacheEdgeBatches()

  fun setViewportTheme(theme: String) = viewportController.setViewportTheme(theme)

  private fun applyViewportTheme() = viewportController.applyViewportTheme()

  internal fun viewportEdgeColor(): FloatArray = when (edgeLineColorMode) {
    "charcoal" -> floatArrayOf(0.20f, 0.25f, 0.33f, 1.0f)
    "soft" -> floatArrayOf(0.39f, 0.45f, 0.55f, 1.0f)
    "blue" -> floatArrayOf(0.12f, 0.23f, 0.54f, 1.0f)
    else -> RenderSceneStyle.viewportEdgeColor(viewportTheme)
  }
  internal fun viewportGridColor(): FloatArray = RenderSceneStyle.viewportGridColor(viewportTheme)
  internal fun viewportGroundColor(): FloatArray = RenderSceneStyle.viewportGroundColor(viewportTheme)

  fun setVisibleKinds(kinds: Set<String>) = viewportController.setVisibleKinds(kinds)

  fun setActiveLevel(levelId: Long?) = viewportController.setActiveLevel(levelId)


  /** One universal ClipVolume drives the native box and triangle clipping. */
  fun setSectionBox(payload: Map<*, *>?) = clipController.setSectionBox(payload)

  /**
   * Uses the same ClipVolume as Section Box, but presents it as an
   * architectural section: the cut line is the near plane and the camera
   * looks into the retained half of the real, full RenderScene.
   */
  fun setSectionView(payload: Map<*, *>?) = clipController.setSectionView(payload)

  internal fun fitCameraToSectionBox() = cameraController.fitCameraToSectionBox(sectionBoxMin, sectionBoxMax)

  internal fun fitCameraToSectionView() = cameraController.fitCameraToSectionView()

  internal fun applySectionBoxState(instance: MaterialInstance) = clipController.applySectionBoxState(instance)

  fun selectElement(elementId: Any?) = authoringPresenter.selectElement(elementId)

  fun setSelection(selection: Map<*, *>?) = authoringPresenter.setSelection(selection)

  fun setObjectMovePreview(payload: Map<*, *>?) = authoringPresenter.setObjectMovePreview(payload)

  internal fun applyMovePreviewTransform(elementId: Long, delta: ScenePoint) =
    authoringPresenter.applyMovePreviewTransform(elementId, delta)

  fun setSelectionRectangle(payload: Map<*, *>?) = authoringPresenter.setSelectionRectangle(payload)

  fun setDraftSurface(payload: Map<*, *>?) = authoringPresenter.setDraftSurface(payload)

  fun highlightElement(elementId: Any?) = authoringPresenter.highlightElement(elementId)

  override fun onNativeWindowChanged(surface: Surface) = frameRenderer.onNativeWindowChanged(surface)

  override fun onDetachedFromSurface() = frameRenderer.onDetachedFromSurface()

  override fun onResized(width: Int, height: Int) = frameRenderer.onResized(width, height)

  override fun doFrame(frameTimeNanos: Long) = frameRenderer.doFrame(frameTimeNanos)

  internal fun driveAutomatedBenchmark(frameTimeNanos: Long) =
    benchmarkController.driveAutomatedBenchmark(frameTimeNanos)

  internal fun recordAutomatedBenchmarkFrame(frameTimeNanos: Long, submitMs: Double) =
    benchmarkController.recordAutomatedBenchmarkFrame(frameTimeNanos, submitMs)

  internal fun updateOrbitInertia(frameTimeNanos: Long) = touchHandler.updateOrbitInertia(frameTimeNanos)


  fun disposeResources() {
    if (disposed) {
      return
    }
    disposed = true
    sectionBoxHandler.removeCallbacks(sectionBoxRebuild)
    sectionBoxHandler.removeCallbacks(shadowResume)
    removeCallbacks(edgeGeometryRefresh)
    edgeGeometryRefreshPosted = false
    edgeGeometryScaleRefreshPending = false
    frameRenderer.dispose()
    uiHelper.detach()
    displayHelper.detach()
    clearScene()
    engine?.let { eng -> lightingManager.destroyLights(eng, scene) }
    scene?.let { scene ->
      engine?.destroyScene(scene)
    }
    filamentView?.let { view ->
      engine?.destroyView(view)
    }
    colorGrading?.let { grading ->
      engine?.destroyColorGrading(grading)
    }
    colorSkybox?.let { box ->
      engine?.destroySkybox(box)
    }
    renderer?.let { renderer ->
      engine?.destroyRenderer(renderer)
    }
    camera?.let { camera ->
      engine?.destroyCameraComponent(camera.entity)
      EntityManager.get().destroy(camera.entity)
    }
    materials?.let { bundle ->
      engine?.let { eng -> bundle.destroy(eng) }
    }
    materials = null
    engine?.destroy()
    renderer = null
    scene = null
    filamentView = null
    camera = null
    skybox = null
    colorSkybox = null
    colorGrading = null
    engine = null
    materialBuilderReady = false
  }

  internal fun buildRuntimeMaterial(): Boolean {
    val engine = engine ?: return false
    val bundle = RenderSceneMaterialFactory.buildRuntimeMaterials(
      engine = engine,
      targetApi = activeMaterialTargetApi(),
    )
    if (bundle == null) {
      statusMessage = "Filament material build returned an invalid package."
      updateStatus()
      return false
    }
    materials = bundle
    return true
  }

  internal fun rebuildNativeBimCacheScene(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
  ) = nativeCacheStreamer.rebuildNativeBimCacheScene(engine, scene, cache, fallbackMaterial)

  internal fun scheduleNativeBimCacheReprioritization() =
    nativeCacheStreamer.scheduleNativeBimCacheReprioritization()

  internal fun refreshNativeCacheVisibility() =
    nativeCacheStreamer.refreshNativeCacheVisibility()

  internal fun createNativeBimCacheChunk(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    index: Int,
  ): Boolean = batchController.createNativeBimCacheChunk(engine, scene, cache, fallbackMaterial, index)

  internal fun nativeCacheChunkVisible(chunk: NativeBimCacheChunk): Boolean =
    nativeCacheStreamer.nativeCacheChunkVisible(chunk)

  internal fun nativeCacheBatchVisible(mask: Long, levelId: Long?): Boolean =
    nativeCacheStreamer.nativeCacheBatchVisible(mask, levelId)

  internal fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache? = nativeBimCache) {
    nativeCacheStreamer.resetNativeCacheEdgeBudget(cache)
  }

  internal fun rebuildScene() = batchController.rebuildScene()

  internal fun applyIncrementalSceneUpdate(
    previousScene: SceneState?,
    newScene: SceneState,
  ): Int? = batchController.applyIncrementalSceneUpdate(previousScene, newScene)

  fun removeSceneElements(elementIds: Set<Long>): Boolean =
    batchController.removeSceneElements(elementIds)

  fun patchSceneElements(
    removedIds: Set<Long>,
    updatedObjects: List<SceneObject>,
  ): Boolean = batchController.patchSceneElements(removedIds, updatedObjects)

  internal fun rebuildEdgeBatchesForProjection() = batchController.rebuildEdgeBatchesForProjection()

  internal fun materialForObject(objectData: SceneObject, fallback: Material): Material =
    RenderSceneMaterialFactory.materialForObject(materials, objectData, displayStyle, fallback)

  internal fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData? =
    RenderSceneHostEdgeBuilder.nativeCacheEdgeGeometry(
      chunk = chunk,
      projectionMode = projectionMode,
      edgeGeometryPixelsPerMeter = edgeGeometryPixelsPerMeter,
      nativeCacheEdgeBudgetRemaining = nativeCacheEdgeBudgetRemaining,
      onBudgetConsumed = { nativeCacheEdgeBudgetRemaining -= it },
    )

  internal fun edgeGeometryFor(
    objectData: SceneObject,
    geometry: GeometryData?,
    wallJunctionElevations: List<Double>,
  ): GeometryData? = RenderSceneHostEdgeBuilder.edgeGeometryFor(
    objectData = objectData,
    geometry = geometry,
    wallJunctionElevations = wallJunctionElevations,
    projectionMode = projectionMode,
    clipVolumeActive = clipVolume.active,
    clipPlanes = clipPlanes,
    edgeGeometryPixelsPerMeter = edgeGeometryPixelsPerMeter,
    sceneObjectCount = currentScene?.objects?.size ?: 0,
    importedMeshEdgeBudgetRemaining = importedMeshEdgeBudgetRemaining,
    onImportedBudgetConsumed = { importedMeshEdgeBudgetRemaining -= it },
    edgeGeometryCache = edgeGeometryCache,
    visualObjectProvider = ::toVisualObject,
  )

  internal fun syncVisibility() = batchController.syncVisibility()

  internal fun refreshTintState() = batchController.refreshTintState()

  internal fun refreshSelectionTintState() = batchController.refreshSelectionTintState()

  internal fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState) =
    batchController.createGroundReceiver(engine, scene, sceneState)

  internal fun destroyGroundReceiver(engine: Engine, scene: Scene?) =
    batchController.destroyGroundReceiver(engine, scene)

  internal fun createGridBatch(engine: Engine, scene: Scene, sceneState: SceneState) =
    batchController.createGridBatch(engine, scene, sceneState)

  internal fun destroyGridBatch(engine: Engine?, scene: Scene?) =
    batchController.destroyGridBatch(engine, scene)

  internal fun updateMetrics() {
    diagnosticsPresenter.updateMetrics()
    lightingManager.updateShadowRange(sceneMetrics.bounds)
  }

  internal fun updateStatus(customMessage: String? = null) = diagnosticsPresenter.updateStatus(customMessage)

  fun diagnostics(): Map<String, Any> = diagnosticsPresenter.diagnostics()

  internal fun requestRender(interactiveForMs: Long = 0L) =
    frameRenderer.requestRender(interactiveForMs)

  override fun onWindowVisibilityChanged(visibility: Int) {
    super.onWindowVisibilityChanged(visibility)
    frameRenderer.onWindowVisibilityChanged(visibility)
  }

  override fun onVisibilityAggregated(isVisible: Boolean) {
    super.onVisibilityAggregated(isVisible)
    frameRenderer.onVisibilityAggregated(isVisible)
  }

  override fun onTouchEvent(event: MotionEvent): Boolean {
    // The TextureView normally receives these events directly. This host-level
    // fallback covers PlatformView compositor passes where a child touch
    // target is temporarily skipped while the Inspector changes layout.
    if (projectionMode == "isometric") {
      return handleTouchEvent(event)
    }
    return super.onTouchEvent(event)
  }

  private fun handleTouchEvent(event: MotionEvent): Boolean = touchHandler.handleTouchEvent(event)

  private fun handleSectionOverlayTouch(event: MotionEvent): Boolean = touchHandler.handleSectionOverlayTouch(event)

  internal fun moveSectionHandle(handle: String, delta: Double) =
    clipController.moveSectionHandle(handle, delta)

  fun pickVisibleObject(x: Float, y: Float) = touchHandler.pickVisibleObject(x, y)

  fun pickNormalized(normalizedX: Double, normalizedY: Double) = touchHandler.pickNormalized(normalizedX, normalizedY)

  internal fun updateOrbitCamera(): Unit = cameraController.updateOrbitCamera()

  fun getLiveCameraMap(): Map<String, Any?> = cameraController.getLiveCameraMap()

  internal fun emitLiveCameraStateIfNeeded(force: Boolean = false): Unit = cameraController.emitLiveCameraStateIfNeeded(force)

  internal fun isPlanarProjection(mode: String = projectionMode): Boolean = cameraController.isPlanarProjection(mode)

  internal fun resetCameraOrientationForProjection(): Unit = cameraController.resetCameraOrientationForProjection()

  internal fun panPlanarCamera(dx: Float, dy: Float): Unit = cameraController.panPlanarCamera(dx, dy)

  internal fun panOrbitCamera(dx: Float, dy: Float): Unit = cameraController.panOrbitCamera(dx, dy)

  internal fun syncVisualOverlay(): Unit = cameraController.syncVisualOverlay()

  internal fun configureCameraProjection(): Unit = cameraController.configureCameraProjection()

  internal fun minimumOrbitDistance(): Double = cameraController.minimumOrbitDistance()

  internal fun minimumPlanarOrbitDistance(): Double = cameraController.minimumPlanarOrbitDistance()

  internal fun transformBounds(bounds: SceneBounds): SceneBounds =
    RenderSceneGeometryUtils.transformBounds(bounds)

  internal fun toVisualObject(objectData: SceneObject): NativeVisualObject {
    val isSection = projectionMode == "section"
    val isFamilyPlanSymbol = batchController.isFamilyPlanObject(objectData)
    val isImported = RenderSceneStyle.isImportedMeshObject(objectData)
    val largeIfcProxy = normalizeKind(objectData.kind) == "proxy" &&
      !isImported &&
      (currentScene?.objects?.size ?: 0) >= 256
    val overlayBudget = RenderSceneStyle.importedMeshTriangleBudget(objectData)
    val meshGeometry = if (largeIfcProxy || isFamilyPlanSymbol) {
      null
    } else {
      RenderSceneGeometryUtils.meshGeometryFor(
        objectData,
        overlayBudget,
        onInvalidFacesSkipped = { count ->
          Log.w(TAG, "Skipped $count invalid IFC faces for ${objectData.elementId ?: "unassigned"}.")
        },
      )
    }
    val wallAxis = if (normalizeKind(objectData.kind) == "wall" && !isSection) {
      RenderSceneGeometryUtils.wallAxisEndpoints(objectData.metadata)
    } else {
      null
    }
    return RenderSceneVisualConverter.toVisualObject(
      objectData = objectData,
      projectionMode = projectionMode,
      totalSceneObjectCount = currentScene?.objects?.size ?: 0,
      visualObjectCache = visualObjectCache,
      isFamilyPlanSymbol = isFamilyPlanSymbol,
      isImportedMesh = isImported,
      overlayBudget = overlayBudget,
      meshGeometry = meshGeometry,
      wallAxis = wallAxis,
    )
  }

}
