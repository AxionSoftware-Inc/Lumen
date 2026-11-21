package com.example.viewer_flutter

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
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
import android.view.TextureView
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
  private val onObjectTapped: (Long?) -> Unit = {},
  private val onCameraChanged: (Map<String, Any?>) -> Unit = {},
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
          val engine = Engine.create(Engine.Backend.OPENGL)
          try {
            compileMaterialPackage(engine, "RenderSceneArchitectural", ARCHITECTURAL_SHADED_MAT, lit = true)
            compileMaterialPackage(engine, "RenderSceneWindowGlass", GLASS_MAT, transparent = true, lit = false)
            compileMaterialPackage(engine, "RenderSceneWall", WALL_SURFACE_MAT, lit = true)
            compileMaterialPackage(engine, "RenderSceneWallGlass", GLASS_MAT, transparent = true, lit = false)
            compileMaterialPackage(engine, "RenderSceneFloor", FLOOR_MAT, lit = true)
            compileMaterialPackage(engine, "RenderSceneSolid", FLAT_COLOR_MAT, lit = true)
            compileMaterialPackage(engine, "RenderSceneSolidWindowGlass", GLASS_MAT, transparent = true, lit = false)
            compileMaterialPackage(engine, "RenderSceneSolidFloor", SOLID_FLOOR_MAT, lit = true)
            compileMaterialPackage(engine, "RenderSceneSolidWall", WALL_SURFACE_MAT, lit = true)
            compileMaterialPackage(engine, "RenderSceneSolidWallGlass", GLASS_MAT, transparent = true, lit = false)
            compileMaterialPackage(engine, "RenderSceneEdges", UNLIT_COLOR_MAT, lit = false, depthWrite = false)
            compileMaterialPackage(engine, "RenderScenePlanEdges", UNLIT_COLOR_MAT, lit = false, depthCulling = false, depthWrite = false)
            compileMaterialPackage(engine, "RenderSceneGrid", GRID_MAT, transparent = true, lit = false, grid = true)
            compileMaterialPackage(engine, "RenderSceneShadowReceiver", FLAT_COLOR_MAT, lit = true)
            compileMaterialPackage(engine, "RenderSceneBakedShadow", UNLIT_COLOR_MAT, transparent = true, lit = false)
            Log.i(TAG, "Filament prewarm complete: precompiled ${compiledMaterialPackages.size} material packages in background.")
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

  private val renderSurface = TextureView(context)
  private val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
  private val selectionOverlay = NativeSelectionOverlay(context)
  private val statusView = TextView(context)
  private val choreographer = Choreographer.getInstance()
  private val uiHelper = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)
  private val displayHelper = DisplayHelper(context, Handler(Looper.getMainLooper()))
  private val sectionBoxHandler = Handler(Looper.getMainLooper())
  private val shadowResume = Runnable {
    if (!touching && realShadowVisible()) {
      filamentView?.setShadowingEnabled(true)
      requestRender()
    }
  }
  private var fitSectionBoxOnNextRebuild: Boolean
    get() = clipController.fitSectionBoxOnNextRebuild
    set(value) { clipController.fitSectionBoxOnNextRebuild = value }
  private var fitSectionViewOnNextRebuild: Boolean
    get() = clipController.fitSectionViewOnNextRebuild
    set(value) { clipController.fitSectionViewOnNextRebuild = value }
  private val sectionBoxRebuild: Runnable get() = clipController.sectionBoxRebuild
  private val visibleKinds = linkedSetOf<String>().apply {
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

  private var engine: Engine? = null
  private var renderer: Renderer? = null
  private var scene: Scene? = null
  private var filamentView: View? = null
  private var camera: Camera? = null
  private var skybox: Skybox? = null
  private var colorSkybox: Skybox? = null
  private val lightingManager: RenderSceneLightingManager by lazy {
    RenderSceneLightingManager(
      object : RenderSceneLightingManager.Host {
        override val context: Context get() = this@RenderSceneFilamentHostView.context
        override val engine: Engine? get() = this@RenderSceneFilamentHostView.engine
        override val scene: Scene? get() = this@RenderSceneFilamentHostView.scene
        override val projectionMode: String get() = this@RenderSceneFilamentHostView.projectionMode
        override val orbitYawRadians: Double get() = this@RenderSceneFilamentHostView.orbitYawRadians
        override val shadowsEnabled: Boolean get() = this@RenderSceneFilamentHostView.shadowsEnabled
        override val displayStyle: String get() = this@RenderSceneFilamentHostView.displayStyle

        override fun onStatusUpdate(message: String) {
          statusMessage = message
          updateStatus()
        }
      }
    )
  }
  private val indirectLight: IndirectLight? get() = lightingManager.indirectLight
  private val indirectLightTexture: Texture? get() = lightingManager.indirectLightTexture
  private val hdriSkybox: Skybox? get() = lightingManager.hdriSkybox
  private val hdriSkyboxTexture: Texture? get() = lightingManager.hdriSkyboxTexture
  private val sunLightEntity: Int? get() = lightingManager.sunLightEntity
  private val fillLightEntity: Int? get() = lightingManager.fillLightEntity
  private var colorGrading: ColorGrading? = null
  private var swapChain: SwapChain? = null
  private var currentSurface: Surface? = null
  private var sceneMetrics = FilamentSceneMetrics(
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
  private var currentScene: SceneState? = initialScene
  // The authoritative compatibility scene remains available while a native
  // cache is displayed. Edits still return here during the migration, and the
  // A/B harness can restore the identical JSON renderer without reparsing IFC.
  private var compatibilityScene: SceneState? = initialScene
  private var nativeBimCache: NativeBimCacheBridge.NativeBimCache? = null
  private var nativeCacheLoadRevision = 0L
  private val nativeCacheStreamer by lazy {
    RenderSceneNativeCacheStreamer(
      object : RenderSceneNativeCacheStreamer.Host {
        override val nativeBimCache get() = this@RenderSceneFilamentHostView.nativeBimCache
        override val currentScene get() = this@RenderSceneFilamentHostView.currentScene
        override val engine get() = this@RenderSceneFilamentHostView.engine
        override val scene get() = this@RenderSceneFilamentHostView.scene
        override val fallbackMaterial get() = this@RenderSceneFilamentHostView.material
        override val projectionMode get() = this@RenderSceneFilamentHostView.projectionMode
        override val shadowsEnabled get() = this@RenderSceneFilamentHostView.shadowsEnabled
        override val visibleKinds get() = this@RenderSceneFilamentHostView.visibleKinds
        override val orbitCenter get() = this@RenderSceneFilamentHostView.orbitCenter
        override val orbitDistance get() = this@RenderSceneFilamentHostView.orbitDistance
        override val topDownZoom get() = this@RenderSceneFilamentHostView.topDownZoom
        override val orbitPitchRadians get() = this@RenderSceneFilamentHostView.orbitPitchRadians
        override val orbitYawRadians get() = this@RenderSceneFilamentHostView.orbitYawRadians
        override val faceBatches get() = this@RenderSceneFilamentHostView.faceBatches
        override val edgeBatches get() = this@RenderSceneFilamentHostView.edgeBatches
        override val isInteracting get() = touching || multiTouching || orbitInertiaActive
        override val isDisposed get() = disposed

        override fun postDelayed(runnable: Runnable, delayMs: Long): Boolean =
          this@RenderSceneFilamentHostView.postDelayed(runnable, delayMs)
        override fun levelVisible(levelId: Long?): Boolean =
          this@RenderSceneFilamentHostView.levelVisible(levelId)
        override fun openingVisibleInPlan(kind: String): Boolean =
          this@RenderSceneFilamentHostView.openingVisibleInPlan(kind)
        override fun createNativeBimCacheChunk(engine: Engine, scene: Scene, cache: NativeBimCacheBridge.NativeBimCache, fallbackMaterial: Material, index: Int): Boolean =
          this@RenderSceneFilamentHostView.createNativeBimCacheChunk(engine, scene, cache, fallbackMaterial, index)
        override fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData? =
          this@RenderSceneFilamentHostView.nativeCacheEdgeGeometry(chunk)
        override fun createEdgeBatches(engine: Engine, scene: Scene, edgeChunks: Map<EdgeBatchKey, List<GeometryData>>) =
          this@RenderSceneFilamentHostView.createEdgeBatches(engine, scene, edgeChunks)
        override fun createGridBatch(engine: Engine, scene: Scene, sceneState: SceneState) =
          this@RenderSceneFilamentHostView.createGridBatch(engine, scene, sceneState)
        override fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState) =
          this@RenderSceneFilamentHostView.createGroundReceiver(engine, scene, sceneState)
        override fun onNativeCacheUploadFinished(residentCount: Int, totalCount: Int) {
          statusMessage = "Resident $residentCount/$totalCount native BIM chunks (camera-bounded working set)."
          Log.i(TAG, statusMessage)
          updateStatus()
        }
        override fun onNativeCacheFirstSceneVisible() {
          rendererBenchmark?.takeIf { it.mode == "NEW_BIMCACHE" }?.let(::markBenchmarkFirstSceneVisible)
        }
        override fun onNativeCacheFullSceneReady() {
          rendererBenchmark?.takeIf { it.mode == "NEW_BIMCACHE" }?.let(::markBenchmarkFullSceneReady)
        }
        override fun updateMetrics() = this@RenderSceneFilamentHostView.updateMetrics()
        override fun syncVisibility() = this@RenderSceneFilamentHostView.syncVisibility()
        override fun requestRender(durationMs: Long) = this@RenderSceneFilamentHostView.requestRender(durationMs)
        override fun markRenderDirty() { renderDirty = true }
      }
    )
  }
  private val nativeCacheResidentChunks: LinkedHashSet<Int> get() = nativeCacheStreamer.nativeCacheResidentChunks
  private val nativeCachePendingChunks: ArrayDeque<Int> get() = nativeCacheStreamer.nativeCachePendingChunks
  private val nativeCacheTargetResidentBytes: Long get() = nativeCacheStreamer.nativeCacheTargetResidentBytes
  private val nativeCacheEvictionCount: Long get() = nativeCacheStreamer.nativeCacheEvictionCount
  private var nativeCacheFullBounds: SceneBounds? = null
  private var currentSceneFingerprint: Long? = null
  private var selectedElementId: Long?
    get() = authoringPresenter.selectedElementId
    set(value) { authoringPresenter.selectedElementId = value }
  private var selectedElementIds: Set<Long>
    get() = authoringPresenter.selectedElementIds
    set(value) { authoringPresenter.selectedElementIds = value }
  private var highlightedElementId: Long?
    get() = authoringPresenter.highlightedElementId
    set(value) { authoringPresenter.highlightedElementId = value }
  // A move preview is a renderer-local transform. It is cleared as soon as
  // the Flutter authoring flow commits/cancels, so it never becomes a second
  // document state or forces a scene reload for every pointer sample.
  private var movePreviewElementId: Long?
    get() = authoringPresenter.movePreviewElementId
    set(value) { authoringPresenter.movePreviewElementId = value }
  private var movePreviewDelta: ScenePoint
    get() = authoringPresenter.movePreviewDelta
    set(value) { authoringPresenter.movePreviewDelta = value }
  private var framePosted = false
  private var renderDirty = true
  private var frameWatchdogPosted = false
  private var consecutiveBeginFrameFailures = 0
  private var beginFrameFailureCount = 0L
  private var lastFrameCallbackElapsedRealtimeMs = 0L
  private var renderedFrameCount = 0L
  private var lastRenderedFrameNanos = 0L
  private var interactiveUntilMs = 0L
  private var telemetrySampleMs = 0L
  private var telemetryCpuMs = 0L
  private var telemetryFrameCount = 0L
  private var cpuPercent = 0.0
  // A static viewport intentionally stops requesting VSYNC. Benchmarks use a
  // small UI-thread heartbeat so their timed phases keep advancing after the
  // final native chunk upload has made the normal renderer idle.
  private val benchmarkTick: Runnable get() = benchmarkController.benchmarkTick
  // TextureView/PlatformView composition can occasionally lose a VSYNC
  // callback while the surface is resized or while Flutter is committing a
  // large overlay tree. Keep a lightweight watchdog only while a frame is
  // actually needed; it re-arms the frame request without running a permanent
  // render loop or rebuilding Filament state.
  private val frameWatchdog = object : Runnable {
    override fun run() {
      frameWatchdogPosted = false
      if (disposed) return
      val needsFrame = surfaceReady &&
        (renderDirty || touching || orbitInertiaActive ||
          rendererBenchmark != null ||
          SystemClock.uptimeMillis() < interactiveUntilMs)
      if (needsFrame) {
        renderSurface.postInvalidateOnAnimation()
        scheduleFrame()
        postFrameWatchdog()
      }
    }
  }
  private var framesPerSecond = 0.0
  private var residentMemoryMb = 0.0
  private var nativeThreadCount = 0
  private var rendererBenchmark: RendererBenchmarkRun? = null
  private var surfaceReady = false
  private var materialBuilderReady = false
  private var materials: RenderSceneMaterialBundle? = null
  private val material: Material? get() = materials?.material
  private val wallMaterial: Material? get() = materials?.wallMaterial
  private val wallGlassMaterial: Material? get() = materials?.wallGlassMaterial
  private val windowMaterial: Material? get() = materials?.windowMaterial
  private val windowGlassMaterial: Material? get() = materials?.windowGlassMaterial
  private val plasterMaterial: Material? get() = materials?.plasterMaterial
  private val woodMaterial: Material? get() = materials?.woodMaterial
  private val floorMaterial: Material? get() = materials?.floorMaterial
  private val roofMaterial: Material? get() = materials?.roofMaterial
  private val concreteMaterial: Material? get() = materials?.concreteMaterial
  private val solidMaterial: Material? get() = materials?.solidMaterial
  private val solidFloorMaterial: Material? get() = materials?.solidFloorMaterial
  private val solidWallMaterial: Material? get() = materials?.solidWallMaterial
  private val solidWallGlassMaterial: Material? get() = materials?.solidWallGlassMaterial
  private val solidWindowMaterial: Material? get() = materials?.solidWindowMaterial
  private val solidWindowGlassMaterial: Material? get() = materials?.solidWindowGlassMaterial
  private val edgeMaterial: Material? get() = materials?.edgeMaterial
  private val planEdgeMaterial: Material? get() = materials?.planEdgeMaterial
  private val gridMaterial: Material? get() = materials?.gridMaterial
  private val groundMaterial: Material? get() = materials?.groundMaterial
  private val shadowMaterial: Material? get() = materials?.shadowMaterial
  private val renderables = linkedMapOf<Long, FilamentRenderableEntry>()
  private val faceBatches = mutableListOf<FaceBatchEntry>()
  private val instanceFaceGroups = mutableListOf<InstanceFaceGroupEntry>()
  // Keep small interactive authoring scenes element-local.  Repeated doors
  // and windows are instanced only once the scene is large enough to use the
  // batched renderer; this lets a single opening edit replace one renderable
  // instead of rebuilding an instance group and all surrounding faces.
  private var instanceGroupingEnabled = false
  private val edgeBatches = mutableListOf<EdgeBatchEntry>()
  private var staticShadowBatch: StaticShadowBatchEntry? = null
  private var gridBatch: GridBatchEntry? = null
  private var groundReceiver: GroundReceiverEntry? = null
  private val edgeGeometryCache = linkedMapOf<Long, CachedEdgeGeometry>()
  private val visualObjectCache = linkedMapOf<Long, CachedVisualObject>()
  private var importedMeshEdgeBudgetRemaining = RenderSceneHostEdgeBuilder.IMPORTED_MESH_EDGE_SEGMENT_BUDGET
  private var nativeCacheEdgeBudgetRemaining: Int
    get() = nativeCacheStreamer.nativeCacheEdgeBudgetRemaining
    set(value) {
      val delta = nativeCacheStreamer.nativeCacheEdgeBudgetRemaining - value
      if (delta > 0) nativeCacheStreamer.consumeEdgeBudget(delta)
    }
  private val attachedEntities = linkedSetOf<Int>()
  private var statusMessage = DEFAULT_RENDERER_STATUS
  private var disposed = false
  private var orbitCenter: ScenePoint
    get() = cameraController.orbitCenter
    set(value) { cameraController.orbitCenter = value }
  private var orbitYawRadians: Double
    get() = cameraController.orbitYawRadians
    set(value) { cameraController.orbitYawRadians = value }
  private var orbitPitchRadians: Double
    get() = cameraController.orbitPitchRadians
    set(value) { cameraController.orbitPitchRadians = value }
  private var orbitDistance: Double
    get() = cameraController.orbitDistance
    set(value) { cameraController.orbitDistance = value }
  private var topDownZoom: Double
    get() = cameraController.topDownZoom
    set(value) { cameraController.topDownZoom = value }
  private var edgeGeometryPixelsPerMeter: Double
    get() = cameraController.edgeGeometryPixelsPerMeter
    set(value) { cameraController.edgeGeometryPixelsPerMeter = value }
  private var isometricCurvedWallEdgeVisible: Boolean
    get() = cameraController.isometricCurvedWallEdgeVisible
    set(value) { cameraController.isometricCurvedWallEdgeVisible = value }
  private var projectionMode = "topDown"
  // Plan filtering is a renderer presentation concern. The semantic scene
  // remains the source of truth, while cache chunks can be attached/detached
  // by level without rebuilding the native scene.
  private var activeLevelId: Long? = null
  private var orbitProjectionStyle = "perspective"
  // VIEWPORT FREEZE (2026-08-27): keep the 4c61f3c Solid/Shaded contract
  // intact. Faces stay filled and every scene uses the depth-tested,
  // Revit-like edge pass. Edge ribbons adapt their world width at model-fit
  // scale; they do not switch to an unoccluded wireframe-like pass.
  private var displayStyle = "solid"
  private var viewportTheme = "light"
  private var shadowsEnabled = true
  private var hdriVisible = false
  private var clipVolume: ClipVolumeState
    get() = clipController.clipVolume
    set(value) { clipController.clipVolume = value }
  private val sectionBoxEnabled: Boolean get() = clipController.sectionBoxEnabled
  private val sectionBoxMin: ScenePoint get() = clipController.sectionBoxMin
  private val sectionBoxMax: ScenePoint get() = clipController.sectionBoxMax
  private val clipPlanes: List<ClipPlane> get() = clipController.clipPlanes
  private var sectionSceneMin: ScenePoint
    get() = clipController.sectionSceneMin
    set(value) { clipController.sectionSceneMin = value }
  private var sectionSceneMax: ScenePoint
    get() = clipController.sectionSceneMax
    set(value) { clipController.sectionSceneMax = value }
  private val touchHandler: RenderSceneTouchHandler by lazy {
    RenderSceneTouchHandler(
      object : RenderSceneTouchHandler.Host {
        override val context: Context get() = this@RenderSceneFilamentHostView.context
        override val projectionMode: String get() = this@RenderSceneFilamentHostView.projectionMode
        override var nativeOrbitCameraActive: Boolean
          get() = this@RenderSceneFilamentHostView.nativeOrbitCameraActive
          set(value) { this@RenderSceneFilamentHostView.nativeOrbitCameraActive = value }
        override val selectionOverlay: NativeSelectionOverlay get() = this@RenderSceneFilamentHostView.selectionOverlay
        override val displayDensity: Float get() = resources.displayMetrics.density
        override val movePreviewElementId: Long? get() = this@RenderSceneFilamentHostView.movePreviewElementId
        override val filamentView: View? get() = this@RenderSceneFilamentHostView.filamentView
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = this@RenderSceneFilamentHostView.nativeBimCache
        override val visibleKinds: Set<String> get() = this@RenderSceneFilamentHostView.visibleKinds

        override var orbitYawRadians: Double
          get() = this@RenderSceneFilamentHostView.orbitYawRadians
          set(value) { this@RenderSceneFilamentHostView.orbitYawRadians = value }
        override var orbitPitchRadians: Double
          get() = this@RenderSceneFilamentHostView.orbitPitchRadians
          set(value) { this@RenderSceneFilamentHostView.orbitPitchRadians = value }
        override var orbitDistance: Double
          get() = this@RenderSceneFilamentHostView.orbitDistance
          set(value) { this@RenderSceneFilamentHostView.orbitDistance = value }
        override var topDownZoom: Double
          get() = this@RenderSceneFilamentHostView.topDownZoom
          set(value) { this@RenderSceneFilamentHostView.topDownZoom = value }

        override fun isPlanarProjection(): Boolean = this@RenderSceneFilamentHostView.isPlanarProjection()
        override fun minimumPlanarOrbitDistance(): Double = this@RenderSceneFilamentHostView.minimumPlanarOrbitDistance()
        override fun minimumOrbitDistance(): Double = this@RenderSceneFilamentHostView.minimumOrbitDistance()
        override fun panOrbitCamera(focusDx: Float, focusDy: Float) = this@RenderSceneFilamentHostView.panOrbitCamera(focusDx, focusDy)
        override fun panPlanarCamera(dx: Float, dy: Float) = this@RenderSceneFilamentHostView.panPlanarCamera(dx, dy)
        override fun configureCameraProjection() = this@RenderSceneFilamentHostView.configureCameraProjection()
        override fun updateOrbitCamera() = this@RenderSceneFilamentHostView.updateOrbitCamera()
        override fun syncVisualOverlay() = this@RenderSceneFilamentHostView.syncVisualOverlay()
        override fun requestRender(durationMs: Long) = this@RenderSceneFilamentHostView.requestRender(durationMs)
        override fun invalidate() = this@RenderSceneFilamentHostView.invalidate()
        override fun updateStatus(customMessage: String?) = this@RenderSceneFilamentHostView.updateStatus(customMessage)
        override fun moveSectionHandle(handle: String, delta: Double) = this@RenderSceneFilamentHostView.moveSectionHandle(handle, delta)
        override fun onObjectTapped(elementId: Long?) = this@RenderSceneFilamentHostView.onObjectTapped(elementId)
        override fun requestDisallowInterceptTouchEvent(disallow: Boolean) {
          parent?.requestDisallowInterceptTouchEvent(disallow)
        }
        override fun markRenderDirty() { renderDirty = true }
      }
    )
  }
  private val touching: Boolean get() = touchHandler.touching
  private val multiTouching: Boolean get() = touchHandler.multiTouching
  private val orbitInertiaActive: Boolean get() = touchHandler.orbitInertiaActive
  private val cameraController: RenderSceneCameraController by lazy {
    RenderSceneCameraController(
      object : RenderSceneCameraController.Host {
        override val camera: Camera? get() = this@RenderSceneFilamentHostView.camera
        override val projectionMode: String get() = this@RenderSceneFilamentHostView.projectionMode
        override val orbitProjectionStyle: String get() = this@RenderSceneFilamentHostView.orbitProjectionStyle
        override val surfaceWidth: Int get() = renderSurface.width
        override val surfaceHeight: Int get() = renderSurface.height
        override val aspectRatio: Double get() = this@RenderSceneFilamentHostView.aspectRatio()
        override val sceneBounds: SceneBounds get() = sceneMetrics.bounds
        override val sceneObjectCount: Int get() = currentScene?.objects?.size ?: 0
        override val clipVolume: ClipVolumeState get() = this@RenderSceneFilamentHostView.clipVolume
        override val selectionOverlay: NativeSelectionOverlay get() = this@RenderSceneFilamentHostView.selectionOverlay
        override val isDisposed: Boolean get() = disposed
        override val isInteracting: Boolean get() = touchHandler.isInteracting
        override val hasNativeBimCache: Boolean get() = nativeBimCache != null

        override fun postDelayed(runnable: Runnable, delayMs: Long): Boolean =
          this@RenderSceneFilamentHostView.postDelayed(runnable, delayMs)
        override fun onCameraChanged(cameraMap: Map<String, Any?>) =
          this@RenderSceneFilamentHostView.onCameraChanged(cameraMap)
        override fun syncVisibility() = this@RenderSceneFilamentHostView.syncVisibility()
        override fun scheduleNativeBimCacheReprioritization() =
          this@RenderSceneFilamentHostView.scheduleNativeBimCacheReprioritization()
        override fun rebuildNativeBimCacheEdgeBatches() =
          this@RenderSceneFilamentHostView.rebuildNativeBimCacheEdgeBatches()
        override fun rebuildEdgeBatchesForProjection() =
          this@RenderSceneFilamentHostView.rebuildEdgeBatchesForProjection()
        override fun requestRender(durationMs: Long) =
          this@RenderSceneFilamentHostView.requestRender(durationMs)
      }
    )
  }
  private var nativeOrbitCameraActive: Boolean
    get() = cameraController.nativeOrbitCameraActive
    set(value) { cameraController.nativeOrbitCameraActive = value }
  private var liveCameraStateDirty: Boolean
    get() = cameraController.liveCameraStateDirty
    set(value) { cameraController.liveCameraStateDirty = value }
  private var edgeGeometryScaleRefreshPending: Boolean
    get() = cameraController.edgeGeometryScaleRefreshPending
    set(value) { cameraController.edgeGeometryScaleRefreshPending = value }
  private var edgeGeometryRefreshPosted: Boolean
    get() = cameraController.edgeGeometryRefreshPosted
    set(value) { cameraController.edgeGeometryRefreshPosted = value }
  private val edgeGeometryRefresh: Runnable
    get() = cameraController.edgeGeometryRefresh

  private val cachePresenter: RenderSceneCachePresenter by lazy {
    RenderSceneCachePresenter(
      object : RenderSceneCachePresenter.Host {
        override val disposed: Boolean get() = this@RenderSceneFilamentHostView.disposed
        override var nativeBimCache: NativeBimCacheBridge.NativeBimCache?
          get() = this@RenderSceneFilamentHostView.nativeBimCache
          set(value) { this@RenderSceneFilamentHostView.nativeBimCache = value }
        override var nativeCacheLoadRevision: Long
          get() = this@RenderSceneFilamentHostView.nativeCacheLoadRevision
          set(value) { this@RenderSceneFilamentHostView.nativeCacheLoadRevision = value }
        override var nativeCacheFullBounds: SceneBounds?
          get() = this@RenderSceneFilamentHostView.nativeCacheFullBounds
          set(value) { this@RenderSceneFilamentHostView.nativeCacheFullBounds = value }
        override var currentScene: SceneState?
          get() = this@RenderSceneFilamentHostView.currentScene
          set(value) { this@RenderSceneFilamentHostView.currentScene = value }
        override var currentSceneFingerprint: Long?
          get() = this@RenderSceneFilamentHostView.currentSceneFingerprint
          set(value) { this@RenderSceneFilamentHostView.currentSceneFingerprint = value }
        override var compatibilityScene: SceneState?
          get() = this@RenderSceneFilamentHostView.compatibilityScene
          set(value) { this@RenderSceneFilamentHostView.compatibilityScene = value }
        override var statusMessage: String
          get() = this@RenderSceneFilamentHostView.statusMessage
          set(value) { this@RenderSceneFilamentHostView.statusMessage = value }
        override val displayStyle: String get() = this@RenderSceneFilamentHostView.displayStyle
        override val projectionMode: String get() = this@RenderSceneFilamentHostView.projectionMode
        override val sceneMetrics: FilamentSceneMetrics get() = this@RenderSceneFilamentHostView.sceneMetrics
        override val renderables: Map<Long, FilamentRenderableEntry> get() = this@RenderSceneFilamentHostView.renderables
        override val faceBatches: List<FaceBatchEntry> get() = this@RenderSceneFilamentHostView.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = this@RenderSceneFilamentHostView.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = this@RenderSceneFilamentHostView.edgeBatches
        override val selectionOverlay: NativeSelectionOverlay get() = this@RenderSceneFilamentHostView.selectionOverlay
        override val nativeCacheStreamer: RenderSceneNativeCacheStreamer get() = this@RenderSceneFilamentHostView.nativeCacheStreamer
        override var rendererBenchmark: RendererBenchmarkRun?
          get() = this@RenderSceneFilamentHostView.rendererBenchmark
          set(value) { this@RenderSceneFilamentHostView.rendererBenchmark = value }

        override fun post(action: Runnable): Boolean = this@RenderSceneFilamentHostView.post(action)
        override fun invalidate() = this@RenderSceneFilamentHostView.invalidate()
        override fun requestRender(keepAliveMs: Long) = this@RenderSceneFilamentHostView.requestRender(keepAliveMs)
        override fun updateStatus(customMessage: String?) = this@RenderSceneFilamentHostView.updateStatus(customMessage)
        override fun updateMetrics() = this@RenderSceneFilamentHostView.updateMetrics()
        override fun fitCamera() = this@RenderSceneFilamentHostView.fitCamera()
        override fun rebuildScene() = this@RenderSceneFilamentHostView.rebuildScene()
        override fun syncVisibility() = this@RenderSceneFilamentHostView.syncVisibility()
        override fun refreshTintState() = this@RenderSceneFilamentHostView.refreshTintState()
        override fun refreshNativeCacheVisibility() = this@RenderSceneFilamentHostView.refreshNativeCacheVisibility()
        override fun configureCameraProjection() = this@RenderSceneFilamentHostView.configureCameraProjection()
        override fun updateOrbitCamera() = this@RenderSceneFilamentHostView.updateOrbitCamera()
        override fun resetClipVolumeState() = this@RenderSceneFilamentHostView.resetClipVolumeState()
        override fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache?) =
          this@RenderSceneFilamentHostView.resetNativeCacheEdgeBudget(cache)
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject =
          this@RenderSceneFilamentHostView.toVisualObject(objectData)
      }
    )
  }

  private val benchmarkController: RenderSceneBenchmarkController by lazy {
    RenderSceneBenchmarkController(
      object : RenderSceneBenchmarkController.Host {
        override var rendererBenchmark: RendererBenchmarkRun?
          get() = this@RenderSceneFilamentHostView.rendererBenchmark
          set(value) { this@RenderSceneFilamentHostView.rendererBenchmark = value }
        override var compatibilityScene: SceneState?
          get() = this@RenderSceneFilamentHostView.compatibilityScene
          set(value) { this@RenderSceneFilamentHostView.compatibilityScene = value }
        override var currentScene: SceneState?
          get() = this@RenderSceneFilamentHostView.currentScene
          set(value) { this@RenderSceneFilamentHostView.currentScene = value }
        override var currentSceneFingerprint: Long?
          get() = this@RenderSceneFilamentHostView.currentSceneFingerprint
          set(value) { this@RenderSceneFilamentHostView.currentSceneFingerprint = value }
        override var nativeCacheLoadRevision: Long
          get() = this@RenderSceneFilamentHostView.nativeCacheLoadRevision
          set(value) { this@RenderSceneFilamentHostView.nativeCacheLoadRevision = value }
        override var orbitYawRadians: Double
          get() = this@RenderSceneFilamentHostView.orbitYawRadians
          set(value) { this@RenderSceneFilamentHostView.orbitYawRadians = value }
        override var orbitPitchRadians: Double
          get() = this@RenderSceneFilamentHostView.orbitPitchRadians
          set(value) { this@RenderSceneFilamentHostView.orbitPitchRadians = value }
        override var orbitDistance: Double
          get() = this@RenderSceneFilamentHostView.orbitDistance
          set(value) { this@RenderSceneFilamentHostView.orbitDistance = value }
        override var orbitCenter: ScenePoint
          get() = this@RenderSceneFilamentHostView.orbitCenter
          set(value) { this@RenderSceneFilamentHostView.orbitCenter = value }
        override var renderDirty: Boolean
          get() = this@RenderSceneFilamentHostView.renderDirty
          set(value) { this@RenderSceneFilamentHostView.renderDirty = value }
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = this@RenderSceneFilamentHostView.nativeBimCache
        override val sceneMetrics: FilamentSceneMetrics get() = this@RenderSceneFilamentHostView.sceneMetrics
        override val powerManager: PowerManager? get() = this@RenderSceneFilamentHostView.powerManager
        override val renderables: Map<Long, FilamentRenderableEntry> get() = this@RenderSceneFilamentHostView.renderables
        override val faceBatches: List<FaceBatchEntry> get() = this@RenderSceneFilamentHostView.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = this@RenderSceneFilamentHostView.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = this@RenderSceneFilamentHostView.edgeBatches
        override val nativeCacheResidentChunks: Set<Int> get() = this@RenderSceneFilamentHostView.nativeCacheResidentChunks
        override val selectionOverlay: NativeSelectionOverlay get() = this@RenderSceneFilamentHostView.selectionOverlay

        override fun post(action: Runnable): Boolean = this@RenderSceneFilamentHostView.post(action)
        override fun postDelayed(action: Runnable, delayMillis: Long): Boolean = this@RenderSceneFilamentHostView.postDelayed(action, delayMillis)
        override fun removeCallbacks(action: Runnable): Boolean = this@RenderSceneFilamentHostView.removeCallbacks(action)
        override fun requestRender(keepAliveMs: Long) = this@RenderSceneFilamentHostView.requestRender(keepAliveMs)
        override fun postInvalidateOnAnimation() = this@RenderSceneFilamentHostView.renderSurface.postInvalidateOnAnimation()
        override fun closeNativeBimCache() = this@RenderSceneFilamentHostView.closeNativeBimCache()
        override fun resetClipVolumeState() = this@RenderSceneFilamentHostView.resetClipVolumeState()
        override fun sceneFingerprint(scene: SceneState): Long = this@RenderSceneFilamentHostView.sceneFingerprint(scene)
        override fun rebuildScene() = this@RenderSceneFilamentHostView.rebuildScene()
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject = this@RenderSceneFilamentHostView.toVisualObject(objectData)
        override fun syncVisibility() = this@RenderSceneFilamentHostView.syncVisibility()
        override fun refreshTintState() = this@RenderSceneFilamentHostView.refreshTintState()
        override fun fitCamera() = this@RenderSceneFilamentHostView.fitCamera()
        override fun loadNativeBimCache(cachePath: String, sourceIfcPath: String) =
          this@RenderSceneFilamentHostView.loadNativeBimCache(cachePath, sourceIfcPath)
        override fun configureCameraProjection() = this@RenderSceneFilamentHostView.configureCameraProjection()
        override fun updateOrbitCamera() = this@RenderSceneFilamentHostView.updateOrbitCamera()
      }
    )
  }

  private val authoringPresenter: RenderSceneAuthoringPresenter by lazy {
    RenderSceneAuthoringPresenter(
      object : RenderSceneAuthoringPresenter.Host {
        override val engine: Engine? get() = this@RenderSceneFilamentHostView.engine
        override val sceneMetrics: FilamentSceneMetrics get() = this@RenderSceneFilamentHostView.sceneMetrics
        override val selectionOverlay: NativeSelectionOverlay get() = this@RenderSceneFilamentHostView.selectionOverlay
        override val renderables: Map<Long, FilamentRenderableEntry> get() = this@RenderSceneFilamentHostView.renderables
        override val projectionMode: String get() = this@RenderSceneFilamentHostView.projectionMode
        override val density: Float get() = this@RenderSceneFilamentHostView.resources.displayMetrics.density
        override var orbitCenter: ScenePoint
          get() = this@RenderSceneFilamentHostView.orbitCenter
          set(value) { this@RenderSceneFilamentHostView.orbitCenter = value }
        override var nativeOrbitCameraActive: Boolean
          get() = this@RenderSceneFilamentHostView.nativeOrbitCameraActive
          set(value) { this@RenderSceneFilamentHostView.nativeOrbitCameraActive = value }
        override var renderDirty: Boolean
          get() = this@RenderSceneFilamentHostView.renderDirty
          set(value) { this@RenderSceneFilamentHostView.renderDirty = value }

        override fun refreshSelectionTintState() = this@RenderSceneFilamentHostView.refreshSelectionTintState()
        override fun updateStatus(customMessage: String?) = this@RenderSceneFilamentHostView.updateStatus(customMessage)
        override fun invalidate() = this@RenderSceneFilamentHostView.invalidate()
        override fun updateOrbitCamera() = this@RenderSceneFilamentHostView.updateOrbitCamera()
        override fun requestRender(keepAliveMs: Long) = this@RenderSceneFilamentHostView.requestRender(keepAliveMs)
        override fun isFamilyPlanObject(elementId: Long?): Boolean = this@RenderSceneFilamentHostView.isFamilyPlanObject(elementId)
        override fun toFilamentPoint(point: ScenePoint): ScenePoint = this@RenderSceneFilamentHostView.toFilamentPoint(point)
      }
    )
  }

  private val clipController: RenderSceneClipController by lazy {
    RenderSceneClipController(
      object : RenderSceneClipController.Host {
        override val engine: Engine? get() = this@RenderSceneFilamentHostView.engine
        override val scene: Scene? get() = this@RenderSceneFilamentHostView.scene
        override val filamentView: View? get() = this@RenderSceneFilamentHostView.filamentView
        override val selectionOverlay: NativeSelectionOverlay get() = this@RenderSceneFilamentHostView.selectionOverlay
        override val renderables: Map<Long, FilamentRenderableEntry> get() = this@RenderSceneFilamentHostView.renderables
        override val faceBatches: List<FaceBatchEntry> get() = this@RenderSceneFilamentHostView.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = this@RenderSceneFilamentHostView.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = this@RenderSceneFilamentHostView.edgeBatches
        override val gridBatch: GridBatchEntry? get() = this@RenderSceneFilamentHostView.gridBatch
        override val currentScene: SceneState? get() = this@RenderSceneFilamentHostView.currentScene
        override val materialBuilderReady: Boolean get() = this@RenderSceneFilamentHostView.materialBuilderReady
        override val shadowsEnabled: Boolean get() = this@RenderSceneFilamentHostView.shadowsEnabled
        override val groundReceiver: GroundReceiverEntry? get() = this@RenderSceneFilamentHostView.groundReceiver
        override val sceneMetrics: FilamentSceneMetrics get() = this@RenderSceneFilamentHostView.sceneMetrics
        override var projectionMode: String
          get() = this@RenderSceneFilamentHostView.projectionMode
          set(value) { this@RenderSceneFilamentHostView.projectionMode = value }
        override var orbitYawRadians: Double
          get() = this@RenderSceneFilamentHostView.orbitYawRadians
          set(value) { this@RenderSceneFilamentHostView.orbitYawRadians = value }
        override var orbitPitchRadians: Double
          get() = this@RenderSceneFilamentHostView.orbitPitchRadians
          set(value) { this@RenderSceneFilamentHostView.orbitPitchRadians = value }
        override var interactiveUntilMs: Long
          get() = this@RenderSceneFilamentHostView.interactiveUntilMs
          set(value) { this@RenderSceneFilamentHostView.interactiveUntilMs = value }

        override fun realShadowVisible(mode: String): Boolean = this@RenderSceneFilamentHostView.realShadowVisible(mode)
        override fun updateSunLightDirection(mode: String) = this@RenderSceneFilamentHostView.updateSunLightDirection(mode)
        override fun supportsFilamentShadows(mode: String): Boolean = this@RenderSceneFilamentHostView.supportsFilamentShadows(mode)
        override fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState) =
          this@RenderSceneFilamentHostView.createGroundReceiver(engine, scene, sceneState)
        override fun configureCameraProjection() = this@RenderSceneFilamentHostView.configureCameraProjection()
        override fun updateOrbitCamera() = this@RenderSceneFilamentHostView.updateOrbitCamera()
        override fun syncVisualOverlay() = this@RenderSceneFilamentHostView.syncVisualOverlay()
        override fun fitCameraToSectionBox() = this@RenderSceneFilamentHostView.fitCameraToSectionBox()
        override fun fitCameraToSectionView() = this@RenderSceneFilamentHostView.fitCameraToSectionView()
        override fun rebuildScene() = this@RenderSceneFilamentHostView.rebuildScene()
        override fun syncVisibility() = this@RenderSceneFilamentHostView.syncVisibility()
        override fun refreshTintState() = this@RenderSceneFilamentHostView.refreshTintState()
        override fun invalidate() = this@RenderSceneFilamentHostView.invalidate()
        override fun requestRender(keepAliveMs: Long) = this@RenderSceneFilamentHostView.requestRender(keepAliveMs)
        override fun toFilamentPoint(point: ScenePoint): ScenePoint = this@RenderSceneFilamentHostView.toFilamentPoint(point)
        override fun fromFilamentPoint(point: ScenePoint): ScenePoint = this@RenderSceneFilamentHostView.fromFilamentPoint(point)
      }
    )
  }

  private val viewportController: RenderSceneViewportController by lazy {
    RenderSceneViewportController(
      object : RenderSceneViewportController.Host {
        override val engine: Engine? get() = this@RenderSceneFilamentHostView.engine
        override val scene: Scene? get() = this@RenderSceneFilamentHostView.scene
        override val filamentView: View? get() = this@RenderSceneFilamentHostView.filamentView
        override val renderer: Renderer? get() = this@RenderSceneFilamentHostView.renderer
        override val selectionOverlay: NativeSelectionOverlay get() = this@RenderSceneFilamentHostView.selectionOverlay
        override val currentScene: SceneState? get() = this@RenderSceneFilamentHostView.currentScene
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = this@RenderSceneFilamentHostView.nativeBimCache
        override val sceneMetrics: FilamentSceneMetrics get() = this@RenderSceneFilamentHostView.sceneMetrics
        override val materialBuilderReady: Boolean get() = this@RenderSceneFilamentHostView.materialBuilderReady
        override val fallbackMaterial: Material? get() = this@RenderSceneFilamentHostView.material
        override val hdriSkybox: Skybox? get() = this@RenderSceneFilamentHostView.hdriSkybox
        override val groundReceiver: GroundReceiverEntry? get() = this@RenderSceneFilamentHostView.groundReceiver
        override val gridBatch: GridBatchEntry? get() = this@RenderSceneFilamentHostView.gridBatch
        override val renderables: Map<Long, FilamentRenderableEntry> get() = this@RenderSceneFilamentHostView.renderables
        override val faceBatches: List<FaceBatchEntry> get() = this@RenderSceneFilamentHostView.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = this@RenderSceneFilamentHostView.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = this@RenderSceneFilamentHostView.edgeBatches
        override val nativeCacheResidentChunks: Set<Int> get() = this@RenderSceneFilamentHostView.nativeCacheResidentChunks

        override var projectionMode: String
          get() = this@RenderSceneFilamentHostView.projectionMode
          set(value) { this@RenderSceneFilamentHostView.projectionMode = value }
        override var orbitProjectionStyle: String
          get() = this@RenderSceneFilamentHostView.orbitProjectionStyle
          set(value) { this@RenderSceneFilamentHostView.orbitProjectionStyle = value }
        override var displayStyle: String
          get() = this@RenderSceneFilamentHostView.displayStyle
          set(value) { this@RenderSceneFilamentHostView.displayStyle = value }
        override var viewportTheme: String
          get() = this@RenderSceneFilamentHostView.viewportTheme
          set(value) { this@RenderSceneFilamentHostView.viewportTheme = value }
        override var shadowsEnabled: Boolean
          get() = this@RenderSceneFilamentHostView.shadowsEnabled
          set(value) { this@RenderSceneFilamentHostView.shadowsEnabled = value }
        override var activeLevelId: Long?
          get() = this@RenderSceneFilamentHostView.activeLevelId
          set(value) { this@RenderSceneFilamentHostView.activeLevelId = value }
        override val visibleKinds: MutableSet<String> get() = this@RenderSceneFilamentHostView.visibleKinds
        override var nativeOrbitCameraActive: Boolean
          get() = this@RenderSceneFilamentHostView.nativeOrbitCameraActive
          set(value) { this@RenderSceneFilamentHostView.nativeOrbitCameraActive = value }
        override var colorSkybox: Skybox?
          get() = this@RenderSceneFilamentHostView.colorSkybox
          set(value) { this@RenderSceneFilamentHostView.colorSkybox = value }
        override var skybox: Skybox?
          get() = this@RenderSceneFilamentHostView.skybox
          set(value) { this@RenderSceneFilamentHostView.skybox = value }
        override var orbitCenter: ScenePoint
          get() = this@RenderSceneFilamentHostView.orbitCenter
          set(value) { this@RenderSceneFilamentHostView.orbitCenter = value }
        override var topDownZoom: Double
          get() = this@RenderSceneFilamentHostView.topDownZoom
          set(value) { this@RenderSceneFilamentHostView.topDownZoom = value }
        override var orbitDistance: Double
          get() = this@RenderSceneFilamentHostView.orbitDistance
          set(value) { this@RenderSceneFilamentHostView.orbitDistance = value }
        override var orbitYawRadians: Double
          get() = this@RenderSceneFilamentHostView.orbitYawRadians
          set(value) { this@RenderSceneFilamentHostView.orbitYawRadians = value }
        override var orbitPitchRadians: Double
          get() = this@RenderSceneFilamentHostView.orbitPitchRadians
          set(value) { this@RenderSceneFilamentHostView.orbitPitchRadians = value }
        override var edgeGeometryPixelsPerMeter: Double
          get() = this@RenderSceneFilamentHostView.edgeGeometryPixelsPerMeter
          set(value) { this@RenderSceneFilamentHostView.edgeGeometryPixelsPerMeter = value }
        override var edgeGeometryScaleRefreshPending: Boolean
          get() = this@RenderSceneFilamentHostView.edgeGeometryScaleRefreshPending
          set(value) { this@RenderSceneFilamentHostView.edgeGeometryScaleRefreshPending = value }
        override var renderDirty: Boolean
          get() = this@RenderSceneFilamentHostView.renderDirty
          set(value) { this@RenderSceneFilamentHostView.renderDirty = value }

        override fun realShadowVisible(mode: String): Boolean = this@RenderSceneFilamentHostView.realShadowVisible(mode)
        override fun supportsFilamentShadows(mode: String): Boolean = this@RenderSceneFilamentHostView.supportsFilamentShadows(mode)
        override fun applyDisplayLightingPreset() = this@RenderSceneFilamentHostView.applyDisplayLightingPreset()
        override fun updateSunLightDirection(mode: String) = this@RenderSceneFilamentHostView.updateSunLightDirection(mode)
        override fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState) =
          this@RenderSceneFilamentHostView.createGroundReceiver(engine, scene, sceneState)
        override fun destroyGroundReceiver(engine: Engine, scene: Scene) =
          this@RenderSceneFilamentHostView.destroyGroundReceiver(engine, scene)
        override fun createGridBatch(engine: Engine, scene: Scene, sceneState: SceneState) =
          this@RenderSceneFilamentHostView.createGridBatch(engine, scene, sceneState)
        override fun destroyGridBatch(engine: Engine?, scene: Scene?) =
          this@RenderSceneFilamentHostView.destroyGridBatch(engine, scene)
        override fun rebuildScene() = this@RenderSceneFilamentHostView.rebuildScene()
        override fun rebuildEdgeBatchesForProjection() = this@RenderSceneFilamentHostView.rebuildEdgeBatchesForProjection()
        override fun syncVisibility() = this@RenderSceneFilamentHostView.syncVisibility()
        override fun refreshTintState() = this@RenderSceneFilamentHostView.refreshTintState()
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject = this@RenderSceneFilamentHostView.toVisualObject(objectData)
        override fun refreshNativeCacheVisibility() = this@RenderSceneFilamentHostView.refreshNativeCacheVisibility()
        override fun fitCamera() = this@RenderSceneFilamentHostView.fitCamera()
        override fun resetCameraOrientationForProjection() = this@RenderSceneFilamentHostView.resetCameraOrientationForProjection()
        override fun configureCameraProjection() = this@RenderSceneFilamentHostView.configureCameraProjection()
        override fun updateOrbitCamera() = this@RenderSceneFilamentHostView.updateOrbitCamera()
        override fun syncVisualOverlay() = this@RenderSceneFilamentHostView.syncVisualOverlay()
        override fun requestRender(keepAliveMs: Long) = this@RenderSceneFilamentHostView.requestRender(keepAliveMs)
        override fun updateStatus(customMessage: String?) = this@RenderSceneFilamentHostView.updateStatus(customMessage)
        override fun invalidate() = this@RenderSceneFilamentHostView.invalidate()
        override fun setBackgroundColor(color: Int) = this@RenderSceneFilamentHostView.setBackgroundColor(color)
        override fun isPlanarProjection(mode: String): Boolean = this@RenderSceneFilamentHostView.isPlanarProjection(mode)
        override fun minimumPlanarOrbitDistance(): Double = this@RenderSceneFilamentHostView.minimumPlanarOrbitDistance()
        override fun minimumOrbitDistance(): Double = this@RenderSceneFilamentHostView.minimumOrbitDistance()
        override fun currentIsometricPixelsPerMeter(): Double? = this@RenderSceneFilamentHostView.currentIsometricPixelsPerMeter()
        override fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache?) =
          this@RenderSceneFilamentHostView.resetNativeCacheEdgeBudget(cache)
        override fun destroyEdgeBatches(engine: Engine, scene: Scene?) =
          this@RenderSceneFilamentHostView.destroyEdgeBatches(engine, scene)
        override fun createEdgeBatches(engine: Engine, scene: Scene, edgeChunks: Map<EdgeBatchKey, List<GeometryData>>) =
          this@RenderSceneFilamentHostView.createEdgeBatches(engine, scene, edgeChunks)
        override fun updateMetrics() = this@RenderSceneFilamentHostView.updateMetrics()
        override fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData? =
          this@RenderSceneFilamentHostView.nativeCacheEdgeGeometry(chunk)
        override fun materialForObject(objectData: SceneObject, fallback: Material): Material =
          this@RenderSceneFilamentHostView.materialForObject(objectData, fallback)
        override fun applySectionBoxState(instance: MaterialInstance) =
          this@RenderSceneFilamentHostView.applySectionBoxState(instance)
        override fun applyDisplayStyle(instance: MaterialInstance) =
          this@RenderSceneFilamentHostView.applyDisplayStyle(instance)
        override fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject) =
          this@RenderSceneFilamentHostView.applyWallSurfaceKind(instance, objectData)
        override fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject) =
          this@RenderSceneFilamentHostView.applyFloorSurfaceKind(instance, objectData)
        override fun toFilamentPoint(point: ScenePoint): ScenePoint = this@RenderSceneFilamentHostView.toFilamentPoint(point)
      }
    )
  }

  private val batchController: RenderSceneBatchController by lazy {
    RenderSceneBatchController(
      object : RenderSceneBatchController.Host {
        override val engine: Engine? get() = this@RenderSceneFilamentHostView.engine
        override val scene: Scene? get() = this@RenderSceneFilamentHostView.scene
        override val filamentView: View? get() = this@RenderSceneFilamentHostView.filamentView
        override val materials: RenderSceneMaterialBundle? get() = this@RenderSceneFilamentHostView.materials
        override val material: Material? get() = this@RenderSceneFilamentHostView.material
        override val planEdgeMaterial: Material? get() = this@RenderSceneFilamentHostView.planEdgeMaterial
        override val edgeMaterial: Material? get() = this@RenderSceneFilamentHostView.edgeMaterial
        override val groundMaterial: Material? get() = this@RenderSceneFilamentHostView.groundMaterial
        override val gridMaterial: Material? get() = this@RenderSceneFilamentHostView.gridMaterial
        override val shadowMaterial: Material? get() = this@RenderSceneFilamentHostView.shadowMaterial
        override val solidWindowGlassMaterial: Material? get() = this@RenderSceneFilamentHostView.solidWindowGlassMaterial
        override val solidWallGlassMaterial: Material? get() = this@RenderSceneFilamentHostView.solidWallGlassMaterial
        override val windowGlassMaterial: Material? get() = this@RenderSceneFilamentHostView.windowGlassMaterial
        override val wallGlassMaterial: Material? get() = this@RenderSceneFilamentHostView.wallGlassMaterial
        override val solidWindowMaterial: Material? get() = this@RenderSceneFilamentHostView.solidWindowMaterial
        override val windowMaterial: Material? get() = this@RenderSceneFilamentHostView.windowMaterial
        override val materialBuilderReady: Boolean get() = this@RenderSceneFilamentHostView.materialBuilderReady
        override val currentScene: SceneState? get() = this@RenderSceneFilamentHostView.currentScene
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = this@RenderSceneFilamentHostView.nativeBimCache
        override val selectionOverlay: NativeSelectionOverlay get() = this@RenderSceneFilamentHostView.selectionOverlay
        override val sceneMetrics: FilamentSceneMetrics get() = this@RenderSceneFilamentHostView.sceneMetrics

        override var projectionMode: String
          get() = this@RenderSceneFilamentHostView.projectionMode
          set(value) { this@RenderSceneFilamentHostView.projectionMode = value }
        override var displayStyle: String
          get() = this@RenderSceneFilamentHostView.displayStyle
          set(value) { this@RenderSceneFilamentHostView.displayStyle = value }
        override val viewportTheme: String get() = this@RenderSceneFilamentHostView.viewportTheme
        override val activeLevelId: Long? get() = this@RenderSceneFilamentHostView.activeLevelId
        override val visibleKinds: MutableSet<String> get() = this@RenderSceneFilamentHostView.visibleKinds
        override val shadowsEnabled: Boolean get() = this@RenderSceneFilamentHostView.shadowsEnabled
        override val clipVolume: ClipVolumeState get() = this@RenderSceneFilamentHostView.clipVolume
        override val clipPlanes: List<ClipPlane> get() = this@RenderSceneFilamentHostView.clipPlanes
        override val isometricCurvedWallEdgeVisible: Boolean get() = this@RenderSceneFilamentHostView.isometricCurvedWallEdgeVisible
        override val renderables: MutableMap<Long, FilamentRenderableEntry> get() = this@RenderSceneFilamentHostView.renderables
        override val faceBatches: MutableList<FaceBatchEntry> get() = this@RenderSceneFilamentHostView.faceBatches
        override val instanceFaceGroups: MutableList<InstanceFaceGroupEntry> get() = this@RenderSceneFilamentHostView.instanceFaceGroups
        override val edgeBatches: MutableList<EdgeBatchEntry> get() = this@RenderSceneFilamentHostView.edgeBatches
        override val attachedEntities: MutableSet<Int> get() = this@RenderSceneFilamentHostView.attachedEntities
        override var gridBatch: GridBatchEntry?
          get() = this@RenderSceneFilamentHostView.gridBatch
          set(value) { this@RenderSceneFilamentHostView.gridBatch = value }
        override var groundReceiver: GroundReceiverEntry?
          get() = this@RenderSceneFilamentHostView.groundReceiver
          set(value) { this@RenderSceneFilamentHostView.groundReceiver = value }
        override var staticShadowBatch: StaticShadowBatchEntry?
          get() = this@RenderSceneFilamentHostView.staticShadowBatch
          set(value) { this@RenderSceneFilamentHostView.staticShadowBatch = value }
        override val selectedElementId: Long? get() = this@RenderSceneFilamentHostView.selectedElementId
        override val selectedElementIds: Set<Long> get() = this@RenderSceneFilamentHostView.selectedElementIds
        override val highlightedElementId: Long? get() = this@RenderSceneFilamentHostView.highlightedElementId
        override val edgeGeometryCache: MutableMap<Long, CachedEdgeGeometry> get() = this@RenderSceneFilamentHostView.edgeGeometryCache
        override var importedMeshEdgeBudgetRemaining: Int
          get() = this@RenderSceneFilamentHostView.importedMeshEdgeBudgetRemaining
          set(value) { this@RenderSceneFilamentHostView.importedMeshEdgeBudgetRemaining = value }
        override var edgeGeometryPixelsPerMeter: Double
          get() = this@RenderSceneFilamentHostView.edgeGeometryPixelsPerMeter
          set(value) { this@RenderSceneFilamentHostView.edgeGeometryPixelsPerMeter = value }
        override var edgeGeometryScaleRefreshPending: Boolean
          get() = this@RenderSceneFilamentHostView.edgeGeometryScaleRefreshPending
          set(value) { this@RenderSceneFilamentHostView.edgeGeometryScaleRefreshPending = value }
        override var instanceGroupingEnabled: Boolean
          get() = this@RenderSceneFilamentHostView.instanceGroupingEnabled
          set(value) { this@RenderSceneFilamentHostView.instanceGroupingEnabled = value }
        override var renderDirty: Boolean
          get() = this@RenderSceneFilamentHostView.renderDirty
          set(value) { this@RenderSceneFilamentHostView.renderDirty = value }
        override var statusMessage: String
          get() = this@RenderSceneFilamentHostView.statusMessage
          set(value) { this@RenderSceneFilamentHostView.statusMessage = value }

        override fun buildRuntimeMaterial(): Boolean = this@RenderSceneFilamentHostView.buildRuntimeMaterial()
        override fun rebuildNativeBimCacheScene(engine: Engine, scene: Scene, cache: NativeBimCacheBridge.NativeBimCache, material: Material) =
          this@RenderSceneFilamentHostView.rebuildNativeBimCacheScene(engine, scene, cache, material)
        override fun currentIsometricPixelsPerMeter(): Double? = this@RenderSceneFilamentHostView.currentIsometricPixelsPerMeter()
        override fun supportsFilamentShadows(mode: String): Boolean = this@RenderSceneFilamentHostView.supportsFilamentShadows(mode)
        override fun realShadowVisible(mode: String): Boolean = this@RenderSceneFilamentHostView.realShadowVisible(mode)
        override fun applySectionBoxState(instance: MaterialInstance) = this@RenderSceneFilamentHostView.applySectionBoxState(instance)
        override fun applyDisplayStyle(instance: MaterialInstance) = this@RenderSceneFilamentHostView.applyDisplayStyle(instance)
        override fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject) =
          this@RenderSceneFilamentHostView.applyWallSurfaceKind(instance, objectData)
        override fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject) =
          this@RenderSceneFilamentHostView.applyFloorSurfaceKind(instance, objectData)
        override fun viewportEdgeColor(): FloatArray = this@RenderSceneFilamentHostView.viewportEdgeColor()
        override fun viewportGridColor(): FloatArray = this@RenderSceneFilamentHostView.viewportGridColor()
        override fun viewportGroundColor(): FloatArray = this@RenderSceneFilamentHostView.viewportGroundColor()
        override fun displayBaseColor(objectData: SceneObject): FloatArray = this@RenderSceneFilamentHostView.displayBaseColor(objectData)
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject = this@RenderSceneFilamentHostView.toVisualObject(objectData)
        override fun objectGeometry(objectData: SceneObject): GeometryData? = this@RenderSceneFilamentHostView.objectGeometry(objectData)
        override fun edgeGeometryFor(objectData: SceneObject, geometry: GeometryData?, wallJunctionElevations: List<Double>): GeometryData? =
          this@RenderSceneFilamentHostView.edgeGeometryFor(objectData, geometry, wallJunctionElevations)
        override fun nativeCacheBatchVisible(mask: Long, levelId: Long?): Boolean =
          this@RenderSceneFilamentHostView.nativeCacheBatchVisible(mask, levelId)
        override fun nativeCacheChunkVisible(chunk: NativeBimCacheChunk): Boolean =
          this@RenderSceneFilamentHostView.nativeCacheChunkVisible(chunk)
        override fun transformBounds(bounds: SceneBounds): SceneBounds = this@RenderSceneFilamentHostView.transformBounds(bounds)
        override fun updateMetrics() = this@RenderSceneFilamentHostView.updateMetrics()
        override fun updateStatus(customMessage: String?) = this@RenderSceneFilamentHostView.updateStatus(customMessage)
        override fun requestRender(keepAliveMs: Long) = this@RenderSceneFilamentHostView.requestRender(keepAliveMs)
      }
    )
  }

  init {
    setBackgroundColor(Color.rgb(243, 247, 244))
    addView(
      renderSurface,
      LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT),
    )
    // TextureView may otherwise expose an uninitialised tile while the
    // SurfaceTexture is handing a new frame to Flutter's compositor.  The
    // Filament clear pass is opaque, so make that contract explicit to the
    // Android compositor as well.
    renderSurface.isOpaque = true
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
    // Flutter owns Android touch dispatch. In 3D it forwards a normalized
    // viewport point through the channel, which we map back to this actual
    // SurfaceView before ray-picking with Filament's live camera.
    renderSurface.isClickable = false

    try {
      // Keep the known-good OpenGL backend for the connected tablet. Vulkan
      // was tested here but the device terminated the app while opening the
      // large KIT scene, so it is not a safe runtime fallback yet.
      val filamentEngine = Engine.create(Engine.Backend.OPENGL)
      // Repeated BIM types share one geometry and MaterialInstance below.
      // Filament can then collapse their independent entities/transforms into
      // hardware-instanced submissions automatically.
      filamentEngine.isAutomaticInstancingEnabled = true
      engine = filamentEngine
      renderer = filamentEngine.createRenderer()
      renderer?.setClearOptions(Renderer.ClearOptions().apply {
        // Explicitly clear every submitted frame. This matters when the
        // shadow receiver is removed: otherwise a TextureView can retain the
        // previous black shadow pixels until an unrelated redraw.
        clear = true
        clearColor = doubleArrayOf(0.95, 0.96, 0.95, 1.0)
      })
      scene = filamentEngine.createScene()
      filamentView = filamentEngine.createView()
      filamentView?.isFrustumCullingEnabled = true
      // Windows use an opaque shaded material; include them in GPU picks so
      // tapping the panel selects the window rather than the wall behind it.
      // Transparency here caused the window faces to fight the wall/opening
      // depth on the tablet while zooming and orbiting.
      filamentView?.isTransparentPickingEnabled = true
      filamentView?.antiAliasing = View.AntiAliasing.FXAA
      filamentView?.dithering = View.Dithering.NONE
      // [FIX: 3D Orbit Viewport Noise / SSAO Grain Elimination]
      // 1. Configure high-quality bilateral filter for ambient occlusion to prevent raw stochastic noise.
      val aoOptions = View.AmbientOcclusionOptions().apply {
        enabled = false
        quality = View.QualityLevel.HIGH
        upsampling = View.QualityLevel.HIGH
        bilateralThreshold = 0.05f
      }
      filamentView?.ambientOcclusionOptions = aoOptions
      filamentView?.ambientOcclusion = View.AmbientOcclusion.NONE
      val bloomOptions = View.BloomOptions().apply {
        enabled = false
      }
      filamentView?.bloomOptions = bloomOptions
      // 2. High-precision 16-bit half-float HDR color buffer (RGBA16F).
      // QualityLevel.LOW forces 8-bit integer buffers which causes color banding,
      // truncation dithering, and sparkly quantization noise during 3D camera rotation.
      val qualityOptions = View.RenderQuality().apply {
        hdrColorBuffer = View.QualityLevel.HIGH
      }
      filamentView?.renderQuality = qualityOptions
      camera = filamentEngine.createCamera(EntityManager.get().create())
      filamentView?.scene = scene
      filamentView?.camera = camera
      filamentView?.setShadowingEnabled(false)
      filamentView?.setShadowType(View.ShadowType.PCF)
      filamentView?.setDithering(View.Dithering.NONE)
      colorGrading = ColorGrading.Builder()
        // Keep Solid on the same linear presentation curve as the proven
        // tablet renderer. ACES compresses the near-white unlit BIM faces
        // into the light background and makes them look transparent.
        .toneMapping(ColorGrading.ToneMapping.LINEAR)
        .build(filamentEngine)
      filamentView?.colorGrading = colorGrading
      filamentView?.viewport = Viewport(0, 0, 1, 1)
      // Light paper canvas preserves true-white Solid geometry without the
      // old overall grey cast. The selected viewport theme can replace both
      // the clear color and skybox later without rebuilding model geometry.
      colorSkybox = Skybox.Builder().color(0.91f, 0.92f, 0.91f, 1.0f).build(filamentEngine)
      skybox = colorSkybox
      scene?.skybox = colorSkybox
      applyViewportTheme()
      createSunLight(filamentEngine)
      createFillLight(filamentEngine)
      loadHdriEnvironment(filamentEngine)
      applyDisplayLightingPreset()
      filamentView?.setShadowingEnabled(realShadowVisible())
      statusMessage = "Filament renderer created."
      Log.i(TAG, statusMessage)
      updateStatus()
      materialBuilderReady = buildRuntimeMaterial()
      currentScene?.let { loadScene(it) }
    } catch (error: Throwable) {
      statusMessage = "Filament init failed: ${error.message ?: error::class.java.simpleName}"
      Log.e(TAG, statusMessage, error)
      updateStatus()
    }
  }

  /**
   * Revit-level architectural sun light and shadow map configuration.
   *
   * Revit Sun Simulation & Shadowing:
   * 1. Sun Direction: Azimuth 135 deg, Altitude 42 deg (-0.577, -0.707, 0.408 in Filament coords).
   *    This classic architectural lighting angle ensures that building facades, overhangs,
   *    and roofs cast natural, readable shadows onto adjacent walls and ground.
   * 2. Cascaded Shadow Map (CSM): 2 cascades, 2048x2048 map size with constant & normal bias
   *    tuned to eliminate shadow acne and light leaking around thin slabs and window frames.
   * 3. Screen-space Contact Shadows: Enhances micro-shadows under window sills, door frames,
   *    and wall cornices where shadow map resolution alone would soften the contact edge.
   */
  private fun isShadowCasterKind(kind: String): Boolean =
    RenderSceneLightingMath.isShadowCasterKind(kind)

  private fun isShadowReceiverKind(kind: String): Boolean =
    RenderSceneLightingMath.isShadowReceiverKind(kind)

  private fun createSunLight(engine: Engine): Unit = lightingManager.createSunLight(engine)

  private fun supportsFilamentShadows(mode: String = projectionMode): Boolean =
    lightingManager.supportsFilamentShadows(mode)

  private fun updateSunLightDirection(mode: String = projectionMode): Unit =
    lightingManager.updateSunLightDirection(mode)

  private fun realShadowVisible(mode: String = projectionMode): Boolean =
    lightingManager.realShadowVisible(mode)

  private fun loadHdriEnvironment(engine: Engine): Boolean =
    lightingManager.loadHdriEnvironment(engine)

  private fun applyDisplayLightingPreset(): Unit =
    lightingManager.applyDisplayLightingPreset()

  private fun createFillLight(engine: Engine): Unit =
    lightingManager.createFillLight(engine)


  fun loadScene(
    newScene: SceneState?,
    preserveNativeCache: Boolean = false,
    targetProjectionMode: String? = null,
    preserveCameraOverride: Boolean? = null,
  ) {
    movePreviewElementId?.let { previousId ->
      applyMovePreviewTransform(previousId, ScenePoint(0.0, 0.0, 0.0))
    }
    movePreviewElementId = null
    movePreviewDelta = ScenePoint(0.0, 0.0, 0.0)
    selectionOverlay.setMovePreview(null, 0.0, 0.0)
    val isTopDownPlan = (targetProjectionMode == "topDown" || projectionMode == "topDown")
    val keepNativeGeometry = preserveNativeCache && isTopDownPlan &&
      (nativeBimCache != null || hasRetainedSceneGeometry())
    if (!keepNativeGeometry) {
      nativeCacheLoadRevision += 1L
      closeNativeBimCache()
    }
    if (newScene == null) {
      clearScene("RenderScene load failed or scene cleared.")
      return
    }
    if (keepNativeGeometry) {
      // A floor plan still needs its compact semantic scene for joined wall
      // contours, door/window symbols and picking. Keep the already-resident
      // native geometry as the GPU owner and replace only this compatibility
      // overlay; rebuilding thousands of Filament resources here made closing
      // a plan tab appear frozen and could race a second tab transition. This
      // also applies to ordinary JSON scenes after a full 3D view is ready.
      if (targetProjectionMode != null && targetProjectionMode != projectionMode) {
        projectionMode = targetProjectionMode
        nativeOrbitCameraActive = (projectionMode == "isometric")
        filamentView?.setShadowingEnabled(realShadowVisible(projectionMode))
        updateSunLightDirection(projectionMode)
        applyDisplayLightingPreset()
      }
      currentScene = currentScene ?: nativeBimCache?.let(::nativeCacheSceneState)
      compatibilityScene = newScene
      currentSceneFingerprint = null
      resetClipVolumeState()
      val overlayBounds = nativeCacheFullBounds ?: (
        newScene.objects
          .map { it.bounds }
          .reduceOrNull(::unionBounds)
          ?: sceneMetrics.bounds
      )
      selectionOverlay.setVisualScene(
        newScene.objects.map(::toVisualObject),
        newScene.levels.map { level -> level.name to level.elevationMeters },
        overlayBounds,
      )
      selectionOverlay.setDisplayStyle(displayStyle)
      syncVisibility()
      refreshTintState()
      configureCameraProjection()
      updateOrbitCamera()
      statusMessage = if (nativeBimCache != null) {
        "Updated compatibility scene; native BIM cache retained."
      } else {
        "Updated compatibility scene; native JSON geometry retained."
      }
      Log.i(TAG, statusMessage)
      updateStatus()
      requestRender()
      invalidate()
      return
    }
    // Keep the live camera while an authoritative edit is being committed.
    // Re-fitting here makes the model jump between the preview frame and the
    // committed frame, especially on touch-driven wall/opening authoring.
    val previousScene = currentScene
    val previousSceneWasCompatibility = currentSceneFingerprint != null
    val projectionChanged =
      targetProjectionMode != null && targetProjectionMode != projectionMode
    if (projectionChanged) {
      projectionMode = targetProjectionMode!!
      nativeOrbitCameraActive = (projectionMode == "isometric")
      filamentView?.setShadowingEnabled(realShadowVisible(projectionMode))
      updateSunLightDirection(projectionMode)
      applyDisplayLightingPreset()
      if (projectionMode != "isometric" && gridBatch != null) {
        destroyGridBatch(engine, scene)
      }
    }
    val preserveCamera = preserveCameraOverride
      ?: (currentScene != null && currentSceneFingerprint != null && !projectionChanged)
    val fingerprint = sceneFingerprint(newScene)
    if (!projectionChanged &&
      currentSceneFingerprint == fingerprint &&
      clipVolume.mode == ClipVolumeMode.NONE
    ) {
      // Flutter may replay an unchanged authoritative snapshot while its
      // surrounding widgets settle. Reuse native GPU batches when every
      // element revision and geometry cardinality is identical.
      currentScene = newScene
      compatibilityScene = newScene
      syncVisibility()
      refreshTintState()
      requestRender()
      return
    }
    // A RenderScene snapshot is always authoritative and uncut. The Flutter
    // controller reapplies its current ClipVolume after loading; clearing it
    // here prevents a stale box/section from deleting a differently-bounded
    // building during the intermediate rebuild.
    resetClipVolumeState()
    currentScene = newScene
    compatibilityScene = newScene
    currentSceneFingerprint = fingerprint
    if (!preserveCamera) {
      // Pre-fit the camera scale from the incoming scene bounds before
      // rebuildScene() so adaptive 3D edge ribbons are generated at the
      // fitted orbit distance on the first pass instead of scheduling a
      // second full edge rebuild 120 ms later.
      newScene.objects
        .map { transformBounds(it.bounds) }
        .reduceOrNull(::unionBounds)
        ?.let(::applyFittedCameraParameters)
    }
    val liveElementIds = newScene.objects.mapNotNull { it.elementId }.toSet()
    edgeGeometryCache.keys.retainAll(liveElementIds)
    visualObjectCache.keys.retainAll(liveElementIds)
    val incrementalChanges = if (previousSceneWasCompatibility && !projectionChanged) {
      applyIncrementalSceneUpdate(previousScene, newScene)
    } else {
      null
    }
    if (incrementalChanges == null) {
      rebuildScene()
    } else {
      Log.i(TAG, "GPU incremental update: changedObjects=$incrementalChanges")
    }
    selectionOverlay.setVisualScene(
      newScene.objects.map(::toVisualObject),
      newScene.levels.map { level -> level.name to level.elevationMeters },
      sceneMetrics.bounds,
    )
    selectionOverlay.setDisplayStyle(displayStyle)
    syncVisibility()
    refreshTintState()
    applyDisplayLightingPreset()
    if (preserveCamera) {
      configureCameraProjection()
      updateOrbitCamera()
      syncVisualOverlay()
      requestRender()
    } else {
      fitCamera()
    }
    statusMessage = "Loaded ${sceneMetrics.objectCount} renderables from RenderScene."
    Log.i(TAG, statusMessage)
    updateStatus()
    invalidate()
  }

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

  private fun installNativeBimCache(
    loaded: NativeBimCacheBridge.NativeBimCache?,
    sourceIfcPath: String,
    requestRevision: Long,
  ) = cachePresenter.installNativeBimCache(loaded, sourceIfcPath, requestRevision)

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

  private fun hasRetainedSceneGeometry(): Boolean =
    cachePresenter.hasRetainedSceneGeometry()

  private fun closeNativeBimCache() =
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

  private fun markBenchmarkFullSceneReady(benchmark: RendererBenchmarkRun) =
    benchmarkController.markBenchmarkFullSceneReady(benchmark)

  private fun markBenchmarkFirstSceneVisible(benchmark: RendererBenchmarkRun) =
    benchmarkController.markBenchmarkFirstSceneVisible(benchmark)

  private fun nativeCacheBounds(cache: NativeBimCacheBridge.NativeBimCache): SceneBounds =
    cachePresenter.nativeCacheBounds(cache)

  private fun nativeCacheSceneState(cache: NativeBimCacheBridge.NativeBimCache): SceneState =
    cachePresenter.nativeCacheSceneState(cache)

  private fun nativeCacheVisualObject(primitive: NativeBimCachePrimitive): NativeVisualObject =
    cachePresenter.nativeCacheVisualObject(primitive)

  fun clearScene() {
    clearScene("Scene cleared.")
  }

  private fun clearScene(message: String) {
    removeCallbacks(benchmarkTick)
    rendererBenchmark = null
    nativeOrbitCameraActive = false
    nativeCacheLoadRevision += 1L
    closeNativeBimCache()
    resetClipVolumeState()
    currentScene = null
    currentSceneFingerprint = null
    authoringPresenter.clearSelectionState()
    selectionOverlay.clearVisualScene()
    destroyRenderables()
    edgeGeometryCache.clear()
    visualObjectCache.clear()
    updateMetrics()
    updateStatus(message)
    Log.i(TAG, message)
    invalidate()
  }

  private fun sceneFingerprint(scene: SceneState): Long {
    var hash = 1125899906842597L
    hash = hash * 31L + scene.sceneVersion
    hash = hash * 31L + scene.objects.size
    hash = hash * 31L + scene.vertexCount
    hash = hash * 31L + scene.indexCount
    for (objectData in scene.objects) {
      hash = hash * 31L + (objectData.elementId ?: 0L)
      hash = hash * 31L + objectData.revision
      hash = hash * 31L + objectData.mesh.positions.size
      hash = hash * 31L + objectData.mesh.indices.size
      hash = hash * 31L + objectData.bounds.hashCode()
      hash = hash * 31L + objectData.metadata.hashCode()
    }
    return hash
  }

  private fun resetClipVolumeState() = clipController.resetClipVolumeState()

  private fun applyFittedCameraParameters(bounds: SceneBounds) = cameraController.applyFittedCameraParameters(bounds)


  fun fitCamera() {
    if (camera == null) return
    // An explicit fit is a new camera authority boundary. The next Flutter
    // sync may safely apply its freshly reset fit snapshot.
    val metrics = sceneMetrics
    val cacheBounds = nativeCacheFullBounds
    val boundsToFit = if (nativeBimCache != null && cacheBounds != null &&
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
    updateStatus("Camera fitted to ${metrics.objectCount} objects.")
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
  ) = viewportController.setRenderPerformanceSettings(shadows, ambientOcclusion, antiAliasing, targetFps)

  fun setDisplayStyle(style: String) = viewportController.setDisplayStyle(style)

  private fun rebuildNativeBimCacheEdgeBatches() = viewportController.rebuildNativeBimCacheEdgeBatches()

  fun setViewportTheme(theme: String) = viewportController.setViewportTheme(theme)

  private fun applyViewportTheme() = viewportController.applyViewportTheme()

  private fun viewportEdgeColor(): FloatArray = RenderSceneStyle.viewportEdgeColor(viewportTheme)
  private fun viewportGridColor(): FloatArray = RenderSceneStyle.viewportGridColor(viewportTheme)
  private fun viewportGroundColor(): FloatArray = RenderSceneStyle.viewportGroundColor(viewportTheme)

  private fun refreshFaceMaterials() = viewportController.refreshFaceMaterials()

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

  private fun fitCameraToSectionBox() = cameraController.fitCameraToSectionBox(sectionBoxMin, sectionBoxMax)

  private fun fitCameraToSectionView() = cameraController.fitCameraToSectionView()

  private fun applySectionBoxState() = clipController.applySectionBoxState()

  private fun applySectionBoxState(instance: MaterialInstance) = clipController.applySectionBoxState(instance)

  fun selectElement(elementId: Any?) = authoringPresenter.selectElement(elementId)

  fun setSelection(selection: Map<*, *>?) = authoringPresenter.setSelection(selection)

  private fun updateOrbitTargetForSelection(ids: Set<Long>) = authoringPresenter.updateOrbitTargetForSelection(ids)

  fun setObjectMovePreview(payload: Map<*, *>?) = authoringPresenter.setObjectMovePreview(payload)

  private fun applyMovePreviewTransform(elementId: Long, delta: ScenePoint) =
    authoringPresenter.applyMovePreviewTransform(elementId, delta)

  fun setSelectionRectangle(payload: Map<*, *>?) = authoringPresenter.setSelectionRectangle(payload)

  fun setDraftSurface(payload: Map<*, *>?) = authoringPresenter.setDraftSurface(payload)

  fun highlightElement(elementId: Any?) = authoringPresenter.highlightElement(elementId)

  private fun destroySwapChainSafely() {
    val chain = swapChain
    swapChain = null
    surfaceReady = false
    if (chain != null) {
      try {
        engine?.destroySwapChain(chain)
      } catch (t: Throwable) {
        Log.w(TAG, "Error destroying old swapChain", t)
      }
    }
  }

  private fun recoverSwapChain() {
    val engine = engine ?: return
    Log.w(TAG, "Attempting to recover Filament SwapChain (failure count=$consecutiveBeginFrameFailures)...")
    destroySwapChainSafely()

    var targetSurface = currentSurface
    if (targetSurface == null || !targetSurface.isValid) {
      val st = renderSurface.surfaceTexture
      if (st != null) {
        try {
          targetSurface = Surface(st)
          currentSurface = targetSurface
        } catch (t: Throwable) {
          Log.w(TAG, "Failed to create Surface from TextureView SurfaceTexture", t)
          targetSurface = null
        }
      }
    }

    if (targetSurface != null && targetSurface.isValid) {
      try {
        swapChain = engine.createSwapChain(targetSurface)
        if (swapChain != null) {
          surfaceReady = true
          consecutiveBeginFrameFailures = 0
          renderDirty = true
          renderSurface.display?.let { display ->
            renderer?.let { displayHelper.attach(it, display) }
          }
          Log.i(TAG, "Successfully recovered Filament SwapChain!")
          requestRender()
        }
      } catch (e: Throwable) {
        Log.e(TAG, "Failed to recover SwapChain", e)
        swapChain = null
        surfaceReady = false
      }
    } else {
      Log.w(TAG, "Cannot recover SwapChain: No valid surface available.")
    }
  }

  override fun onNativeWindowChanged(surface: Surface) {
    val engine = engine ?: return
    if (!surface.isValid) {
      Log.w(TAG, "onNativeWindowChanged called with invalid surface.")
      return
    }
    if (currentSurface == surface && swapChain != null) {
      surfaceReady = true
      requestRender()
      return
    }
    destroySwapChainSafely()
    currentSurface = surface
    try {
      swapChain = engine.createSwapChain(surface)
      surfaceReady = (swapChain != null)
      consecutiveBeginFrameFailures = 0
      statusMessage = "Surface attached."
      Log.i(TAG, statusMessage)
      updateStatus()
      renderSurface.display?.let { display ->
        renderer?.let { displayHelper.attach(it, display) }
      }
      requestRender()
      postFrameWatchdog()
    } catch (error: Throwable) {
      statusMessage = "SwapChain creation failed: ${error.message}"
      Log.e(TAG, statusMessage, error)
      swapChain = null
      surfaceReady = false
      updateStatus()
    }
  }

  override fun onDetachedFromSurface() {
    surfaceReady = false
    displayHelper.detach()
    destroySwapChainSafely()
    currentSurface = null
    statusMessage = "Surface detached."
    Log.i(TAG, statusMessage)
    updateStatus()
    cancelFrame()
    sectionBoxHandler.removeCallbacks(frameWatchdog)
    frameWatchdogPosted = false
  }

  override fun onResized(width: Int, height: Int) {
    filamentView?.viewport = Viewport(0, 0, width.coerceAtLeast(1), height.coerceAtLeast(1))
    // Reserve the upper-right quadrant for Flutter's compact model card.
    // Telemetry wraps here instead of disappearing behind that card.
    statusView.maxWidth = (width * 0.60f).toInt().coerceAtLeast(220)
    // Flutter owns every planar camera's scale and center. A TextureView
    // resize must only update the projection matrix; fitting here uses the
    // native 3D bounds and makes a floor plan open zoomed too far out until
    // the next Flutter gesture restores its authoritative camera.
    if (isPlanarProjection()) {
      configureCameraProjection()
      updateOrbitCamera()
    } else {
      fitCamera()
    }
    syncVisualOverlay()
    requestRender()
  }

  override fun doFrame(frameTimeNanos: Long) {
    framePosted = false
    lastFrameCallbackElapsedRealtimeMs = SystemClock.elapsedRealtime()
    updateOrbitInertia(frameTimeNanos)
    driveAutomatedBenchmark(frameTimeNanos)
    emitLiveCameraStateIfNeeded()
    val renderer = renderer
    val view = filamentView
    val swapChain = swapChain
    // A static BIM viewport is event-driven. Rendering forever at an idle
    // 30 FPS made every face and border draw call a permanent battery cost.
    // Gestures retain display-cadence feedback; after interaction one final
    // dirty frame is submitted and the Choreographer loop goes completely idle.
    val benchmarking = rendererBenchmark != null
    val interactive = touching || orbitInertiaActive || benchmarking || SystemClock.uptimeMillis() < interactiveUntilMs
    val shouldRender = renderDirty || interactive
    if (shouldRender && renderer != null && view != null && swapChain != null) {
      if (renderer.beginFrame(swapChain, frameTimeNanos)) {
        consecutiveBeginFrameFailures = 0
        val submitStartedNanos = SystemClock.elapsedRealtimeNanos()
        renderer.render(view)
        renderer.endFrame()
        val submitMs = (SystemClock.elapsedRealtimeNanos() - submitStartedNanos).toDouble() / 1_000_000.0
        renderedFrameCount += 1
        lastRenderedFrameNanos = frameTimeNanos
        renderDirty = false
        recordAutomatedBenchmarkFrame(frameTimeNanos, submitMs)
        sampleTelemetry()
      } else {
        // Do not consume the dirty bit when the swapchain rejects a frame.
        // The old code could then go idle permanently, leaving a stale
        // TextureView tile while Flutter's overlay continued to move.
        consecutiveBeginFrameFailures += 1
        beginFrameFailureCount += 1L
        if (consecutiveBeginFrameFailures == 1 || consecutiveBeginFrameFailures % 60 == 0) {
          Log.w(TAG, "Filament beginFrame skipped; retrying (consecutive=$consecutiveBeginFrameFailures)")
        }
        val targetSurface = currentSurface
        if (targetSurface == null || !targetSurface.isValid || consecutiveBeginFrameFailures > 60) {
          recoverSwapChain()
        }
      }
    }
    if (interactive || (renderDirty && surfaceReady)) {
      scheduleFrame()
      postFrameWatchdog()
    }
  }

  private fun driveAutomatedBenchmark(frameTimeNanos: Long) =
    benchmarkController.driveAutomatedBenchmark(frameTimeNanos)

  private fun recordAutomatedBenchmarkFrame(frameTimeNanos: Long, submitMs: Double) =
    benchmarkController.recordAutomatedBenchmarkFrame(frameTimeNanos, submitMs)

  private fun finishAutomatedBenchmark(benchmark: RendererBenchmarkRun) =
    benchmarkController.finishAutomatedBenchmark(benchmark)

  private fun updateOrbitInertia(frameTimeNanos: Long) = touchHandler.updateOrbitInertia(frameTimeNanos)
  private fun cancelOrbitInertia() = touchHandler.cancelOrbitInertia()
  private fun startOrbitInertia() = touchHandler.startOrbitInertia()


  fun disposeResources() {
    if (disposed) {
      return
    }
    disposed = true
    sectionBoxHandler.removeCallbacks(sectionBoxRebuild)
    sectionBoxHandler.removeCallbacks(shadowResume)
    sectionBoxHandler.removeCallbacks(frameWatchdog)
    removeCallbacks(edgeGeometryRefresh)
    edgeGeometryRefreshPosted = false
    edgeGeometryScaleRefreshPending = false
    frameWatchdogPosted = false
    cancelFrame()
    uiHelper.detach()
    displayHelper.detach()
    swapChain?.let { chain ->
      engine?.destroySwapChain(chain)
    }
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
    swapChain = null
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

  private fun buildRuntimeMaterial(): Boolean {
    val engine = engine ?: return false
    val bundle = RenderSceneMaterialFactory.buildRuntimeMaterials(engine)
    if (bundle == null) {
      statusMessage = "Filament material build returned an invalid package."
      updateStatus()
      return false
    }
    materials = bundle
    return true
  }

  private fun buildMaterial(
    engine: Engine,
    name: String,
    source: String,
    transparent: Boolean = false,
    lit: Boolean = false,
    grid: Boolean = false,
    depthCulling: Boolean = true,
    depthWrite: Boolean = true,
  ): Material? = com.example.viewer_flutter.buildMaterial(
    engine = engine,
    name = name,
    source = source,
    transparent = transparent,
    lit = lit,
    grid = grid,
    depthCulling = depthCulling,
    depthWrite = depthWrite,
  )

  private fun rebuildNativeBimCacheScene(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
  ) = nativeCacheStreamer.rebuildNativeBimCacheScene(engine, scene, cache, fallbackMaterial)

  private fun scheduleNativeBimCacheReprioritization() =
    nativeCacheStreamer.scheduleNativeBimCacheReprioritization()

  private fun refreshNativeCacheVisibility() =
    nativeCacheStreamer.refreshNativeCacheVisibility()

  private fun destroyNativeBimCacheChunk(
    engine: Engine,
    scene: Scene?,
    cache: NativeBimCacheBridge.NativeBimCache,
    chunkIndex: Int,
  ) = nativeCacheStreamer.destroyNativeBimCacheChunk(engine, scene, cache, chunkIndex)

  private fun buildFallbackRepresentative(chunk: NativeBimCacheChunk, index: Int): SceneObject =
    RenderSceneStreamingMath.buildFallbackRepresentative(chunk, index)

  private fun createNativeBimCacheChunk(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    index: Int,
  ): Boolean = batchController.createNativeBimCacheChunk(engine, scene, cache, fallbackMaterial, index)

  private fun nativeCacheChunkVisible(chunk: NativeBimCacheChunk): Boolean =
    nativeCacheStreamer.nativeCacheChunkVisible(chunk)

  private fun nativeCacheBatchVisible(mask: Long, levelId: Long?): Boolean =
    nativeCacheStreamer.nativeCacheBatchVisible(mask, levelId)

  private fun nativeCacheLevelVisible(levelId: Long): Boolean =
    nativeCacheStreamer.nativeCacheLevelVisible(levelId)

  private fun resetImportedMeshEdgeBudget() = batchController.resetImportedMeshEdgeBudget()

  private fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache? = nativeBimCache) {
    nativeCacheStreamer.resetNativeCacheEdgeBudget(cache)
  }

  private fun rebuildScene() = batchController.rebuildScene()

  private fun applyIncrementalSceneUpdate(
    previousScene: SceneState?,
    newScene: SceneState,
  ): Int? = batchController.applyIncrementalSceneUpdate(previousScene, newScene)

  private fun rebuildEdgeBatchesForProjection() = batchController.rebuildEdgeBatchesForProjection()

  private fun materialForObject(objectData: SceneObject, fallback: Material): Material =
    RenderSceneMaterialFactory.materialForObject(materials, objectData, displayStyle, fallback)

  private fun wallSurfaceVariant(objectData: SceneObject): String =
    RenderSceneStyle.wallSurfaceVariant(objectData)

  private fun wallSurfaceKind(objectData: SceneObject): Float =
    RenderSceneStyle.wallSurfaceKind(objectData)

  private fun floorSurfaceKind(objectData: SceneObject): Float =
    RenderSceneStyle.floorSurfaceKind(objectData)

  private fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject) {
    RenderSceneStyle.applyWallSurfaceKind(instance, objectData)
  }

  private fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject) {
    RenderSceneStyle.applyFloorSurfaceKind(instance, objectData)
  }

  private fun applyDisplayStyle(instance: MaterialInstance) {
    RenderSceneStyle.applyDisplayStyle(instance, displayStyle)
  }

  private fun parseHexRgba(hex: String?): FloatArray? =
    RenderSceneStyle.parseHexRgba(hex)

  private fun displayBaseColor(objectData: SceneObject): FloatArray =
    RenderSceneStyle.displayBaseColor(objectData, displayStyle, viewportTheme)

  private fun stairSurfaceVariant(objectData: SceneObject): String? =
    RenderSceneStyle.stairSurfaceVariant(objectData)

  private fun revitShadedColor(
    kind: String,
    wallVariant: String?,
    floorKind: Float?,
    stairVariant: String? = null,
    isGlass: Boolean = false,
  ): FloatArray = RenderSceneStyle.revitShadedColor(
    kind,
    wallVariant,
    floorKind,
    stairVariant,
    isGlass,
    viewportTheme,
  )

  private fun openingVisibleInPlan(kind: String): Boolean = batchController.openingVisibleInPlan(kind)

  private fun levelVisible(levelId: Long?): Boolean = batchController.levelVisible(levelId)

  private fun faceVisible(objectData: SceneObject): Boolean = batchController.faceVisible(objectData)

  private fun edgeVisible(kind: String): Boolean = batchController.edgeVisible(kind)

  private fun edgeVisible(key: EdgeBatchKey): Boolean = batchController.edgeVisible(key)

  private fun baseColorForObject(objectData: SceneObject): FloatArray =
    kindColor(normalizeKind(objectData.kind))

  private fun isImportedMeshObject(objectData: SceneObject): Boolean =
    RenderSceneStyle.isImportedMeshObject(objectData)

  private fun importedMeshTriangleBudget(objectData: SceneObject): Int? =
    RenderSceneStyle.importedMeshTriangleBudget(objectData)

  private fun capGenericMeshEdges(
    objectData: SceneObject,
    edges: List<NativeVisualEdge>,
  ): List<NativeVisualEdge> = RenderSceneHostEdgeBuilder.capGenericMeshEdges(
    objectData = objectData,
    edges = edges,
    sceneObjectCount = currentScene?.objects?.size ?: 0,
    importedMeshEdgeBudgetRemaining = importedMeshEdgeBudgetRemaining,
    onBudgetConsumed = { importedMeshEdgeBudgetRemaining -= it },
  )

  private fun capNativeCacheEdges(edges: List<NativeVisualEdge>): List<NativeVisualEdge> =
    RenderSceneHostEdgeBuilder.capNativeCacheEdges(
      edges = edges,
      nativeCacheEdgeBudgetRemaining = nativeCacheEdgeBudgetRemaining,
      onBudgetConsumed = { nativeCacheEdgeBudgetRemaining -= it },
    )

  private fun keepIsometricColumnEdges(
    points: List<ScenePoint>,
    edges: List<NativeVisualEdge>,
  ): List<NativeVisualEdge> =
    RenderSceneHostEdgeBuilder.keepIsometricColumnEdges(points, edges, projectionMode)

  private fun keepIsometricFloorEdges(
    points: List<ScenePoint>,
    edges: List<NativeVisualEdge>,
  ): List<NativeVisualEdge> =
    RenderSceneHostEdgeBuilder.keepIsometricFloorEdges(points, edges, projectionMode)

  private fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData? =
    RenderSceneHostEdgeBuilder.nativeCacheEdgeGeometry(
      chunk = chunk,
      projectionMode = projectionMode,
      edgeGeometryPixelsPerMeter = edgeGeometryPixelsPerMeter,
      nativeCacheEdgeBudgetRemaining = nativeCacheEdgeBudgetRemaining,
      onBudgetConsumed = { nativeCacheEdgeBudgetRemaining -= it },
    )

  private fun edgeGeometryFor(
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

  private fun createEdgeBatches(
    engine: Engine,
    scene: Scene,
    chunks: Map<EdgeBatchKey, List<GeometryData>>,
  ) = batchController.createEdgeBatches(engine, scene, chunks)

  private fun createGroundReceiver(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) = batchController.createGroundReceiver(engine, scene, sceneState)

  private fun createGridBatch(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) = batchController.createGridBatch(engine, scene, sceneState)

  private fun destroyGridBatch(engine: Engine?, scene: Scene?) =
    batchController.destroyGridBatch(engine, scene)

  private fun createStaticShadowBatch(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) = batchController.createStaticShadowBatch(engine, scene, sceneState)

  private fun staticShadowVisible(): Boolean = batchController.staticShadowVisible()

  private fun combineGeometry(geometries: List<GeometryData>): GeometryData? =
    RenderSceneGeometryUtils.combineGeometry(geometries)

  private fun combineEdgeGeometry(
    geometries: List<GeometryData>,
    emittedSegments: MutableSet<EdgeSegmentKey>,
  ): GeometryData? = RenderSceneGeometryUtils.combineEdgeGeometry(geometries, emittedSegments)

  private fun vertexDataWithTangents(geometry: GeometryData): ByteBuffer =
    RenderSceneGeometryUtils.vertexDataWithTangents(geometry)

  private fun unionBounds(first: SceneBounds, second: SceneBounds): SceneBounds =
    RenderSceneGeometryUtils.unionBounds(first, second)

  private fun kindVisible(kind: String): Boolean = batchController.kindVisible(kind)

  private fun isFamilyPlanObject(objectData: SceneObject): Boolean = batchController.isFamilyPlanObject(objectData)

  private fun isFamilyPlanObject(elementId: Long?): Boolean = batchController.isFamilyPlanObject(elementId)

  private fun createRenderable(
    engine: Engine,
    sharedMaterial: Material,
    objectData: SceneObject,
    geometry: GeometryData,
  ): FilamentRenderableEntry? = batchController.createRenderable(engine, sharedMaterial, objectData, geometry)

  private fun objectGeometry(objectData: SceneObject): GeometryData? =
    RenderSceneGeometryUtils.objectGeometry(
      objectData = objectData,
      clipPlanes = clipPlanes,
      onInvalidFacesSkipped = { count ->
        Log.w(TAG, "Skipped $count invalid IFC faces for ${objectData.elementId ?: "unassigned"}.")
      },
    )

  /**
   * Validate imported triangle data before it reaches an Android GPU index
   * buffer. A single out-of-range index is undefined behaviour on GLES and
   * can present as intermittent red/black tiles while the camera exposes a
   * different part of a large IFC mesh. Invalid or zero-area faces are safe
   * to skip; supported IFC geometry remains exact and unsupported elements
   * still use the bounds box fallback.
   */
  private fun meshGeometryFor(
    objectData: SceneObject,
    triangleBudget: Int? = null,
  ): Pair<List<ScenePoint>, List<IntArray>>? =
    RenderSceneGeometryUtils.meshGeometryFor(
      objectData,
      triangleBudget,
      onInvalidFacesSkipped = { count ->
        Log.w(TAG, "Skipped $count invalid IFC faces for ${objectData.elementId ?: "unassigned"}.")
      },
    )

  private fun syncVisibility() = batchController.syncVisibility()

  private fun refreshSelectionTintState() = batchController.refreshSelectionTintState()

  private fun refreshTintState() = batchController.refreshTintState()

  private fun destroyRenderables() = batchController.destroyRenderables()

  private fun destroyRenderable(elementId: Long) = batchController.destroyRenderable(elementId)

  private fun destroyFaceBatches(engine: Engine, scene: Scene?) =
    batchController.destroyFaceBatches(engine, scene)

  private fun destroyInstanceFaceGroups(engine: Engine, scene: Scene?) =
    batchController.destroyInstanceFaceGroups(engine, scene)

  private fun destroyEdgeBatches(engine: Engine, scene: Scene?) =
    batchController.destroyEdgeBatches(engine, scene)

  private fun destroyStaticShadowBatch(engine: Engine, scene: Scene?) =
    batchController.destroyStaticShadowBatch(engine, scene)

  private fun destroyGroundReceiver(engine: Engine, scene: Scene?) =
    batchController.destroyGroundReceiver(engine, scene)

  private fun updateMetrics() {
    val entries = renderables.values.toList()
    val allBounds = entries.map { it.bounds } + faceBatches.map { it.bounds } + instanceFaceGroups.map { it.bounds }
    val uploadedBounds = if (allBounds.isEmpty()) {
      SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
    } else {
      allBounds.reduce(::unionBounds)
    }
    // A progressive cache renderer may have only its nearest tiles resident.
    // Camera fitting and section/elevation extents must nevertheless describe
    // the complete immutable model, otherwise every background upload shifts
    // the user’s camera target.  The counters below intentionally remain the
    // full cache totals as well: they describe the opened BIM asset, not a
    // transient GPU upload slice.
    val cache = nativeBimCache
    val bounds = nativeCacheFullBounds ?: uploadedBounds
    sceneMetrics = FilamentSceneMetrics(
      bounds = bounds,
      objectCount = cache?.primitives?.size
        ?: (entries.size + faceBatches.sumOf { it.objectCount } + instanceFaceGroups.sumOf { it.objectCount }),
      // Resident counts only. Reading cache.positions/indices here would
      // defeat lazy CPU streaming during a diagnostics/status refresh.
      vertexCount = entries.sumOf { it.vertexBuffer.vertexCount } +
        faceBatches.sumOf { it.vertexCount } +
        instanceFaceGroups.sumOf { it.vertexCount * it.objectCount },
      indexCount = entries.sumOf { it.indexBuffer.indexCount } +
        faceBatches.sumOf { it.indexCount } +
        instanceFaceGroups.sumOf { it.indexCount * it.objectCount },
      edgeBatchCount = edgeBatches.size,
      edgeVertexCount = edgeBatches.sumOf { it.vertexCount },
      edgeIndexCount = edgeBatches.sumOf { it.indexCount },
      instanceGroupCount = instanceFaceGroups.size,
      instancedObjectCount = instanceFaceGroups.sumOf { it.objectCount },
      sharedFaceVertexCount = instanceFaceGroups.sumOf { it.vertexCount },
    )
    // `fitCamera` initializes a cache scene from its full bounds.  Never
    // overwrite a user pan while later cache chunks become resident.
    if (cache == null || nativeCacheFullBounds == null) {
      val centerX = (bounds.min.x + bounds.max.x) * 0.5
      val centerY = (bounds.min.y + bounds.max.y) * 0.5
      val centerZ = (bounds.min.z + bounds.max.z) * 0.5
      orbitCenter = ScenePoint(centerX, centerY, centerZ)
    }
  }

  private fun updateStatus(customMessage: String? = null) {
    val scene = currentScene
    val objectCount = sceneMetrics.objectCount
    val triangleCount = sceneMetrics.indexCount / 3
    val selectedLabel = selectedElementId?.let { "selected=$it" } ?: "selected=none"
    val highlightLabel = highlightedElementId?.let { "highlighted=$it" } ?: "highlighted=none"
    val status = customMessage ?: buildString {
      append(if (scene != null) "Loaded" else "Idle")
      append(" · ")
      append(objectCount)
      append(" objects · ")
      append(sceneMetrics.vertexCount)
      append(" vertices · ")
      append(triangleCount)
      append(" triangles · ")
      append(selectedLabel)
      append(" · ")
      append(highlightLabel)
      if (surfaceReady) {
        append(" · CPU ")
        append(cpuPercent.format(0))
        append("% · ")
        append(framesPerSecond.format(0))
        append(" fps · ")
        append(residentMemoryMb.format(0))
        append(" MB · ")
        append(nativeThreadCount)
        append(" threads/")
        append(Runtime.getRuntime().availableProcessors())
        append(" cores")
      }
    }
    statusMessage = status
    statusView.text = status
  }

  fun diagnostics(): Map<String, Any> = mapOf(
    "status" to statusMessage,
    "inputObjects" to (currentScene?.objects?.size ?: 0),
    "renderables" to sceneMetrics.objectCount,
    "nativeCacheChunks" to (nativeBimCache?.chunks?.size ?: 0),
    "nativeCacheResidentChunks" to nativeCacheResidentChunks.size,
    "nativeCachePendingChunks" to nativeCachePendingChunks.size,
    "nativeCacheTargetResidentMb" to nativeCacheTargetResidentBytes.toDouble() / (1024.0 * 1024.0),
    "nativeCacheEvictions" to nativeCacheEvictionCount,
    "processMemory" to NativeProcessMemoryTelemetry.snapshot(),
    "faceBatches" to faceBatches.size,
    "instanceGroups" to sceneMetrics.instanceGroupCount,
    "instancedObjects" to sceneMetrics.instancedObjectCount,
    "sharedFaceVertices" to sceneMetrics.sharedFaceVertexCount,
    "vertices" to sceneMetrics.vertexCount,
    "indices" to sceneMetrics.indexCount,
    "edgeBatches" to sceneMetrics.edgeBatchCount,
    "edgeVertices" to sceneMetrics.edgeVertexCount,
    "edgeIndices" to sceneMetrics.edgeIndexCount,
    "estimatedDrawCalls" to (renderables.size + faceBatches.size + instanceFaceGroups.size + edgeBatches.size),
    "automaticInstancing" to (engine?.isAutomaticInstancingEnabled ?: false),
    "frustumCulling" to (filamentView?.isFrustumCullingEnabled ?: false),
    "edgeCacheEntries" to edgeGeometryCache.size,
    "materialReady" to (material != null),
    "surfaceReady" to surfaceReady,
    "swapChainReady" to (swapChain != null),
    "framePosted" to framePosted,
    "renderDirty" to renderDirty,
    "beginFrameFailures" to beginFrameFailureCount,
    "consecutiveBeginFrameFailures" to consecutiveBeginFrameFailures,
    "lastFrameAgeMs" to if (lastRenderedFrameNanos == 0L) -1L else
      (SystemClock.elapsedRealtimeNanos() - lastRenderedFrameNanos) / 1_000_000L,
    "lastFrameCallbackAgeMs" to if (lastFrameCallbackElapsedRealtimeMs == 0L) -1L else
      SystemClock.elapsedRealtime() - lastFrameCallbackElapsedRealtimeMs,
    "renderedFrames" to renderedFrameCount,
    "cpuPercent" to cpuPercent,
    "fps" to framesPerSecond,
    "residentMemoryMb" to residentMemoryMb,
    "threadCount" to nativeThreadCount,
    "cpuCores" to Runtime.getRuntime().availableProcessors(),
    "thermalStatus" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      powerManager?.currentThermalStatus ?: PowerManager.THERMAL_STATUS_NONE
    } else {
      -1
    },
  )

  private fun sampleTelemetry() {
    val nowMs = SystemClock.elapsedRealtime()
    if (telemetrySampleMs == 0L) {
      telemetrySampleMs = nowMs
      telemetryCpuMs = Process.getElapsedCpuTime()
      telemetryFrameCount = renderedFrameCount
      return
    }
    val elapsedMs = nowMs - telemetrySampleMs
    if (elapsedMs < 1000L) return
    val processCpuMs = Process.getElapsedCpuTime()
    cpuPercent = ((processCpuMs - telemetryCpuMs).toDouble() / elapsedMs.toDouble() * 100.0).coerceAtLeast(0.0)
    framesPerSecond = (renderedFrameCount - telemetryFrameCount).toDouble() * 1000.0 / elapsedMs.toDouble()
    residentMemoryMb = (NativeProcessMemoryTelemetry.snapshot()["totalPssMb"] as? Double) ?: 0.0
    nativeThreadCount = java.io.File("/proc/self/task").list()?.size ?: Thread.activeCount()
    telemetrySampleMs = nowMs
    telemetryCpuMs = processCpuMs
    telemetryFrameCount = renderedFrameCount
    updateStatus()
  }

  private fun scheduleFrame() {
    if (!framePosted) {
      framePosted = true
      choreographer.postFrameCallback(this)
    }
  }

  private fun postFrameWatchdog() {
    if (disposed || frameWatchdogPosted) return
    frameWatchdogPosted = true
    sectionBoxHandler.postDelayed(frameWatchdog, 250L)
  }

  internal fun requestRender(interactiveForMs: Long = 0L) {
    renderDirty = true
    if (interactiveForMs > 0L) {
      interactiveUntilMs = max(interactiveUntilMs, SystemClock.uptimeMillis() + interactiveForMs)
    }
    if (!surfaceReady && swapChain == null && renderSurface.isAvailable) {
      recoverSwapChain()
    }
    if (surfaceReady) {
      // TextureView does not always invalidate itself after Flutter moves or
      // resizes the PlatformView (notably when the Inspector opens). Keep the
      // explicit Filament frame request and the TextureView invalidation in
      // lockstep so a native camera update cannot leave the old model tile on
      // screen while the Android overlay continues to repaint.
      renderSurface.postInvalidateOnAnimation()
      scheduleFrame()
      postFrameWatchdog()
    }
  }

  override fun onWindowVisibilityChanged(visibility: Int) {
    super.onWindowVisibilityChanged(visibility)
    if (visibility == android.view.View.VISIBLE) {
      if (swapChain == null || !surfaceReady) {
        if (renderSurface.isAvailable) {
          recoverSwapChain()
        }
      }
      requestRender()
    }
  }

  override fun onVisibilityAggregated(isVisible: Boolean) {
    super.onVisibilityAggregated(isVisible)
    if (isVisible) {
      if (swapChain == null || !surfaceReady) {
        if (renderSurface.isAvailable) {
          recoverSwapChain()
        }
      }
      requestRender()
    }
  }

  private fun cancelFrame() {
    if (framePosted) {
      choreographer.removeFrameCallback(this)
      framePosted = false
    }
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

  private fun aspectRatio(): Double =
    RenderSceneCameraMath.aspectRatio(renderSurface.width, renderSurface.height)

  private fun handleTouchEvent(event: MotionEvent): Boolean = touchHandler.handleTouchEvent(event)

  private fun handleSectionOverlayTouch(event: MotionEvent): Boolean = touchHandler.handleSectionOverlayTouch(event)


  private fun moveSectionHandle(handle: String, delta: Double) =
    clipController.moveSectionHandle(handle, delta)

  fun pickVisibleObject(x: Float, y: Float) = touchHandler.pickVisibleObject(x, y)

  fun pickNormalized(normalizedX: Double, normalizedY: Double) = touchHandler.pickNormalized(normalizedX, normalizedY)


  private fun updateOrbitCamera(): Unit = cameraController.updateOrbitCamera()

  fun getLiveCameraMap(): Map<String, Any?> = cameraController.getLiveCameraMap()

  private fun markLiveCameraStateDirty(): Unit = cameraController.markLiveCameraStateDirty()

  private fun emitLiveCameraStateIfNeeded(): Unit = cameraController.emitLiveCameraStateIfNeeded()

  private fun scheduleEdgeGeometryRefresh(): Unit = cameraController.scheduleEdgeGeometryRefresh()

  private fun updateIsometricEdgeWidthScale(): Boolean = cameraController.updateIsometricEdgeWidthScale()

  private fun currentIsometricPixelsPerMeter(): Double? = cameraController.currentIsometricPixelsPerMeter()

  private fun updateIsometricEdgeDetailVisibility(): Boolean = cameraController.updateIsometricEdgeDetailVisibility()

  private fun isPlanarProjection(mode: String = projectionMode): Boolean = cameraController.isPlanarProjection(mode)

  private fun isElevationProjection(mode: String = projectionMode): Boolean = cameraController.isElevationProjection(mode)

  private fun resetCameraOrientationForProjection(): Unit = cameraController.resetCameraOrientationForProjection()

  private fun panPlanarCamera(dx: Float, dy: Float): Unit = cameraController.panPlanarCamera(dx, dy)

  private fun panOrbitCamera(dx: Float, dy: Float): Unit = cameraController.panOrbitCamera(dx, dy)

  private fun syncVisualOverlay(): Unit = cameraController.syncVisualOverlay()

  private fun visualViewProjectionMatrix(): FloatArray? = cameraController.visualViewProjectionMatrix()

  private fun configureCameraProjection(): Unit = cameraController.configureCameraProjection()

  private fun cameraDepthRange(bounds: SceneBounds, sceneSpan: Double): Pair<Double, Double> = cameraController.cameraDepthRange(bounds, sceneSpan)

  private fun minimumOrbitDistance(): Double = cameraController.minimumOrbitDistance()

  private fun minimumPlanarOrbitDistance(): Double = cameraController.minimumPlanarOrbitDistance()


  private fun boxCorners(bounds: SceneBounds): List<ScenePoint> =
    RenderSceneGeometryUtils.boxCorners(bounds)

  private fun transformBounds(bounds: SceneBounds): SceneBounds =
    RenderSceneGeometryUtils.transformBounds(bounds)

  private fun filamentBox(bounds: SceneBounds): Box =
    RenderSceneGeometryUtils.filamentBox(bounds)

  private fun toFilamentPoint(point: ScenePoint): ScenePoint =
    RenderSceneGeometryUtils.toFilamentPoint(point)

  private fun wallAxisEndpoints(objectData: SceneObject): WallAxis? =
    RenderSceneGeometryUtils.wallAxisEndpoints(objectData)

  private fun wallAxisEndpoints(metadata: Map<String, String>): WallAxis? =
    RenderSceneGeometryUtils.wallAxisEndpoints(metadata)

  private fun fromFilamentPoint(point: ScenePoint): ScenePoint =
    RenderSceneGeometryUtils.fromFilamentPoint(point)

  private fun boundsForPoints(points: List<ScenePoint>): SceneBounds =
    RenderSceneGeometryUtils.boundsForPoints(points)

  private fun kindColor(kind: String): FloatArray =
    RenderSceneStyle.kindColor(kind)

  private fun toVisualObject(objectData: SceneObject): NativeVisualObject {
    val isSection = projectionMode == "section"
    val isFamilyPlanSymbol = isFamilyPlanObject(objectData)
    val isImported = isImportedMeshObject(objectData)
    val largeIfcProxy = normalizeKind(objectData.kind) == "proxy" &&
      !isImported &&
      (currentScene?.objects?.size ?: 0) >= 256
    val overlayBudget = importedMeshTriangleBudget(objectData)
    val meshGeometry = if (largeIfcProxy || isFamilyPlanSymbol) {
      null
    } else {
      meshGeometryFor(objectData, overlayBudget)
    }
    val wallAxis = if (normalizeKind(objectData.kind) == "wall" && !isSection) {
      wallAxisEndpoints(objectData.metadata)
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

  private fun triangleNormal(a: ScenePoint, b: ScenePoint, c: ScenePoint): DoubleArray =
    RenderSceneGeometryUtils.triangleNormal(a, b, c)

  private fun normalDot(first: DoubleArray, second: DoubleArray): Double =
    RenderSceneGeometryUtils.normalDot(first, second)

}
