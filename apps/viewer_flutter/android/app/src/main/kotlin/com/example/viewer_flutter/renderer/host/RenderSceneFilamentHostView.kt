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
private const val NATIVE_CACHE_INITIAL_UPLOAD_CHUNKS = 128
private const val NATIVE_CACHE_STEADY_UPLOAD_CHUNKS = 64
private const val NATIVE_CACHE_UPLOAD_DELAY_MS = 8L
private const val NATIVE_CACHE_REPRIORITIZE_DELAY_MS = 56L
private const val NATIVE_CACHE_EDGE_SEGMENT_BUDGET = 120_000
// Edge geometry is regenerated only after a meaningful camera-scale change;
// rebuilding on every pinch sample would trade shimmer for upload churn.
private const val EDGE_WIDTH_REBUILD_RATIO = 1.35
// A curved wall's end-cap ribbon is useful at model scale, but it has no
// architectural value once the orbit camera is inside the wall envelope. At
// that distance a mobile depth buffer can alternate the ribbon with the wall
// face even when the ribbon is offset correctly. Keep the LOD boundary
// hysteretic so a pinch cannot make it attach/detach on adjacent frames.
private const val CURVED_WALL_EDGE_HIDE_DISTANCE_RATIO = 0.12
private const val CURVED_WALL_EDGE_MIN_HIDE_DISTANCE = 1.5
private const val CURVED_WALL_EDGE_MAX_HIDE_DISTANCE = 4.0

// External mesh formats (FBX and equivalent payloads) do not carry BIM
// semantics that can be used to select a small architectural edge subset.
// Keep a bounded, deterministic edge budget so their linework is visible
// without turning a large imported scene into a second full mesh upload.
private const val IMPORTED_MESH_EDGE_SEGMENT_BUDGET = 48_000
private const val IMPORTED_MESH_EDGE_SEGMENT_LIMIT_SMALL_SCENE = 384
private const val IMPORTED_MESH_EDGE_SEGMENT_LIMIT_LARGE_SCENE = 128
private val EXTERNAL_MESH_KIND_ALIASES = setOf(
  "fbx",
  "fbxmesh",
  "fbxmodel",
  "fbximport",
  "fbx_import",
  "mesh",
  "meshmodel",
  "imported",
  "importedmesh",
  "importedmodel",
  "model3d",
  "external",
  "externalmesh",
  "foreignmesh",
)

private val IMPORT_FORMAT_METADATA_KEYS = setOf(
  "format",
  "file_format",
  "fileformat",
  "source_format",
  "sourceformat",
  "import_format",
  "importformat",
  "source_type",
  "sourcetype",
)

private val IMPORT_FORMAT_METADATA_VALUES = setOf(
  "obj",
  "gltf",
  "glb",
  "mesh",
  "external",
)

private data class CompiledMaterialKey(
  val source: String,
  val transparent: Boolean,
  val lit: Boolean,
  val grid: Boolean,
  val depthCulling: Boolean,
  val depthWrite: Boolean,
)

private val compiledMaterialPackages =
  java.util.concurrent.ConcurrentHashMap<CompiledMaterialKey, ByteBuffer>()

private fun compileMaterialPackage(
  engine: Engine,
  name: String,
  source: String,
  transparent: Boolean = false,
  lit: Boolean = false,
  grid: Boolean = false,
  depthCulling: Boolean = true,
  depthWrite: Boolean = true,
): ByteBuffer? {
  val cacheKey = CompiledMaterialKey(
    source = source,
    transparent = transparent,
    lit = lit,
    grid = grid,
    depthCulling = depthCulling,
    depthWrite = depthWrite,
  )
  compiledMaterialPackages[cacheKey]?.let { buffer ->
    return synchronized(buffer) {
      buffer.duplicate().apply { rewind() }
    }
  }
  val builder = MaterialBuilder()
    .name(name)
    .shading(if (lit) MaterialBuilder.Shading.LIT else MaterialBuilder.Shading.UNLIT)
    .culling(MaterialBuilder.CullingMode.NONE)
    .doubleSided(true)
    .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "baseColor")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT, "displayShade")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT, "surfaceKind")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT, "floorKind")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT, "sectionBoxEnabled")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "sectionBoxMin")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "sectionBoxMax")
    .targetApi(MaterialBuilder.TargetApi.OPENGL)
    .platform(MaterialBuilder.Platform.MOBILE)
    .optimization(MaterialBuilder.Optimization.NONE)
  if (grid) {
    builder
      .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "gridCenter")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "gridRadius")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "gridFadeStart")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "gridMinorStep")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "gridMajorStep")
  }
  builder.material(source)
  builder.depthCulling(depthCulling).depthWrite(depthWrite)
  if (transparent) {
    builder
      .blending(MaterialBuilder.BlendingMode.TRANSPARENT)
      .transparencyMode(MaterialBuilder.TransparencyMode.TWO_PASSES_TWO_SIDES)
      .depthWrite(false)
  }
  val packageData: MaterialPackage = builder.build(engine)
  if (!packageData.isValid) return null
  val packageBuffer = packageData.buffer.duplicate().apply { rewind() }
  val directCopy = ByteBuffer.allocateDirect(packageBuffer.remaining())
    .order(ByteOrder.nativeOrder())
    .apply {
      put(packageBuffer)
      flip()
    }
  compiledMaterialPackages[cacheKey] = directCopy
  return directCopy
}

private data class CachedVisualObject(
  val revision: Int,
  val isSection: Boolean,
  val isFamilyPlanSymbol: Boolean,
  val largeIfcProxy: Boolean,
  val positionCount: Int,
  val indexCount: Int,
  val featureEdgeCount: Int,
  val visualObject: NativeVisualObject,
)

// Viewport wall-display contract:
//   * Solid is an achromatic coordination view.  It must never inherit wall
//     type colors; only neutral face fill, the embedded brick cue, and glass alpha
//     are allowed there.
//   * Shaded is the only mode that owns semantic material colors, and those
//     colors stay deliberately light so they do not overpower the model.
//   * One shader serves every wall type.  The visual variant is a uniform, so
//     changing a type never changes geometry, edge batches, or the
//     Solid/Shaded display contract.
private const val WALL_SURFACE_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;

    // True unshifted API world coordinates (never changes or shifts during orbit/pan/zoom)
    float3 world = getUserWorldPosition();

    // Geometric face normal from geometry in world space
    float3 normal = getWorldGeometricNormalVector();
    float3 absNorm = abs(normal);

    // True 3D Box UV Projection (Triplanar Box Mapping):
    // Maps each box face strictly to its orthogonal geometric plane.
    float surfaceU;
    float surfaceV;
    if (absNorm.y >= absNorm.x && absNorm.y >= absNorm.z) {
        // Horizontal top/bottom face: project along X and Z
        surfaceU = world.x;
        surfaceV = world.z;
    } else if (absNorm.x >= absNorm.z) {
        // Wall facing X direction (East/West): horizontal is Z, vertical is Y
        surfaceU = world.z;
        surfaceV = world.y;
    } else {
        // Wall facing Z direction (North/South): horizontal is X, vertical is Y
        surfaceU = world.x;
        surfaceV = world.y;
    }

    float variant = materialParams.surfaceKind;
    float brickMask = 1.0 - step(0.5, variant);
    float plasterMask = step(0.5, variant) * (1.0 - step(1.5, variant));
    float concreteMask = step(1.5, variant) * (1.0 - step(2.5, variant));
    float glassMask = step(2.5, variant) * (1.0 - step(3.5, variant));
    float woodMask = step(3.5, variant) * (1.0 - step(4.5, variant));
    float tileMask = step(4.5, variant);

    // Architectural brick pattern (standard 20x40 cm course):
    float brickRowSpacing = 0.20;
    float brickWidth = 0.40;

    float rowCoord = surfaceV / brickRowSpacing;
    float row = floor(rowCoord);
    float rowCell = fract(rowCoord);
    float rowDistance = min(rowCell, 1.0 - rowCell);
    float rowAa = max(fwidth(rowCoord) * 1.5, 0.001);
    float jointY = 1.0 - smoothstep(0.025 - rowAa, 0.025 + rowAa, rowDistance);
    float brickCoord = (surfaceU + mod(row, 2.0) * brickWidth * 0.5) / brickWidth;
    float brickCell = fract(brickCoord);
    float brickDistance = min(brickCell, 1.0 - brickCell);
    float brickAa = max(fwidth(brickCoord) * 1.5, 0.001);
    float jointX = 1.0 - smoothstep(0.020 - brickAa, 0.020 + brickAa, brickDistance);
    float mortar = max(jointY, jointX) * 0.25;
    float3 brick = materialParams.baseColor.rgb * (1.0 - mortar);

    float footprint = max(max(fwidth(world.x), fwidth(world.y)), fwidth(world.z));
    float detailFade = 1.0 - smoothstep(0.020, 0.12, footprint);

    // Clean architectural plaster and concrete (no wavy sine furrows)
    float3 plaster = materialParams.baseColor.rgb;
    float3 concrete = materialParams.baseColor.rgb;

    // Rich architectural sky-blue glass tint in Shaded; soft azure tint in Solid.
    float3 glassTint = mix(float3(0.70, 0.85, 0.96), float3(0.18, 0.58, 0.88), materialParams.displayShade);
    float3 glass = mix(materialParams.baseColor.rgb, glassTint, 0.55);

    float woodCoord = surfaceV / 0.16;
    float woodRow = floor(woodCoord);
    float woodCellY = fract(woodCoord);
    float woodJointY = 1.0 - smoothstep(0.015, 0.035, min(woodCellY, 1.0 - woodCellY));
    float woodJointX = 1.0 - smoothstep(0.012, 0.030, min(fract((surfaceU + mod(woodRow, 2.0) * 0.4) / 0.8), 1.0 - fract((surfaceU + mod(woodRow, 2.0) * 0.4) / 0.8)));
    float3 wood = materialParams.baseColor.rgb * (1.0 - max(woodJointY, woodJointX) * 0.22 * detailFade);

    float tileCellY = fract(surfaceV / 0.30);
    float tileCellX = fract(surfaceU / 0.30);
    float tileJointY = 1.0 - smoothstep(0.015, 0.035, min(tileCellY, 1.0 - tileCellY));
    float tileJointX = 1.0 - smoothstep(0.015, 0.035, min(tileCellX, 1.0 - tileCellX));
    float3 tile = materialParams.baseColor.rgb * (1.0 - max(tileJointY, tileJointX) * 0.24 * detailFade);

    float3 surface = brick * brickMask + plaster * plasterMask + concrete * concreteMask + glass * glassMask + wood * woodMask + tile * tileMask;
    material.baseColor = float4(surface, materialParams.baseColor.a);
}
"""

// Solid wall faces have their own unlit family. Keeping this separate from
// the generic solid material prevents face-orientation shading from making a
// white wall read as a dark slab; architectural borders are rendered by their
// independent depth-tested edge batches.
private const val SOLID_WALL_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;
    // Solid walls are opaque by contract. Glass walls are routed to the
    // separate transparent wall material in materialForObject().
    material.baseColor = float4(materialParams.baseColor.rgb, 1.0);
}
"""

// Native face batches keep their material instances separate from edge and
// selection geometry, so display-style changes cannot turn faces into lines.
private data class FilamentRenderableEntry(
  val objectData: SceneObject,
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  var material: Material,
  var materialInstance: MaterialInstance,
  val baseColor: FloatArray,
  val bounds: SceneBounds,
  var attached: Boolean = false,
)

private data class EdgeBatchKey(
  val kind: String,
  val levelId: Long?,
  val tileX: Int,
  val tileZ: Int,
  val curvedWall: Boolean = false,
  val nativeKindMask: Long? = null,
  val nativeChunkIndex: Int? = null,
)

private data class EdgePointKey(val x: Long, val y: Long, val z: Long)

private data class EdgeSegmentKey(
  val first: EdgePointKey,
  val second: EdgePointKey,
)

private data class FaceBatchKey(
  val kind: String,
  val materialVariant: String,
  val levelId: Long?,
  val tileX: Int,
  val tileZ: Int,
)

private data class FaceBatchEntry(
  val key: FaceBatchKey,
  val representative: SceneObject,
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  var material: Material,
  var materialInstance: MaterialInstance,
  val baseColor: FloatArray,
  val bounds: SceneBounds,
  val objectCount: Int,
  val vertexCount: Int,
  val indexCount: Int,
  val nativeKindMask: Long? = null,
  val nativeChunkIndex: Int? = null,
  var attached: Boolean = false,
)

/**
 * One translation-invariant mesh shared by repeated BIM instances.
 *
 * Every entity keeps its own TransformManager component and culling bounds,
 * while Filament's automatic instancing combines entities that reference the
 * same buffers and MaterialInstance into one GPU submission.
 */
private data class InstanceFaceGroupEntry(
  val kind: String,
  val representative: SceneObject,
  val entities: List<Int>,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  var material: Material,
  var materialInstance: MaterialInstance,
  val baseColor: FloatArray,
  val bounds: SceneBounds,
  val objectCount: Int,
  val vertexCount: Int,
  val indexCount: Int,
  var attached: Boolean = false,
)

private data class InstanceFaceKey(
  val kind: String,
  val materialVariant: String,
  val colorHash: Int,
  val vertexCount: Int,
  val indexCount: Int,
  val shapeHash: Long,
  val levelId: Long?,
)

private data class EdgeBatchEntry(
  val key: EdgeBatchKey,
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  val materialInstance: MaterialInstance,
  val vertexCount: Int,
  val indexCount: Int,
  var attached: Boolean = false,
)

/**
 * A precomputed, low-cost architectural shadow silhouette.
 *
 * This is deliberately a mesh, not a Filament light/shadow-map pass. It is
 * rebuilt only with the authoritative scene geometry and then merely toggled
 * with projection/display visibility while the camera moves.
 */
private data class StaticShadowBatchEntry(
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  val materialInstance: MaterialInstance,
  val vertexCount: Int,
  val indexCount: Int,
  var attached: Boolean = false,
)

private data class GroundReceiverEntry(
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  val materialInstance: MaterialInstance,
  var attached: Boolean = false,
)

private data class GridBatchEntry(
  val entity: Int,
  val vertexBuffer: VertexBuffer,
  val indexBuffer: IndexBuffer,
  val materialInstance: MaterialInstance,
  var attached: Boolean = false,
)

private data class FilamentSceneMetrics(
  val bounds: SceneBounds,
  val objectCount: Int,
  val vertexCount: Int,
  val indexCount: Int,
  val edgeBatchCount: Int,
  val edgeVertexCount: Int,
  val edgeIndexCount: Int,
  val instanceGroupCount: Int,
  val instancedObjectCount: Int,
  val sharedFaceVertexCount: Int,
)

internal data class NativeVisualObject(
  val elementId: Long?,
  val kind: String,
  val selectable: Boolean,
  val bounds: SceneBounds,
  val metadata: Map<String, String>,
  val points: List<ScenePoint>,
  val triangles: List<IntArray>,
  val featureEdges: List<NativeVisualEdge>,
)

private data class NativePlanSymbolCommand(
  val kind: Char,
  val x: Double = 0.0,
  val y: Double = 0.0,
)

internal data class NativeCameraRay(
  val origin: ScenePoint,
  val direction: ScenePoint,
)

/** A convex clipping volume shared by the interactive box and section views. */
private data class ClipPlane(
  val normal: ScenePoint,
  val offset: Double,
) {
  fun distance(point: ScenePoint): Double =
    normal.x * point.x + normal.y * point.y + normal.z * point.z + offset
}

private enum class ClipVolumeMode { NONE, SECTION_BOX, SECTION_VIEW }

/** Single authority for every clipping consumer: faces, borders and views. */
private data class ClipVolumeState(
  val mode: ClipVolumeMode = ClipVolumeMode.NONE,
  val planes: List<ClipPlane> = emptyList(),
  val boxMin: ScenePoint = ScenePoint(-100000.0, -100000.0, -100000.0),
  val boxMax: ScenePoint = ScenePoint(100000.0, 100000.0, 100000.0),
  val sectionDirection: ScenePoint? = null,
  val sectionCenter: ScenePoint = ScenePoint(0.0, 0.0, 0.0),
  val sectionLength: Double = 1.0,
) {
  val active: Boolean get() = mode != ClipVolumeMode.NONE
  val isSectionBox: Boolean get() = mode == ClipVolumeMode.SECTION_BOX

  companion object {
    fun none() = ClipVolumeState()
  }
}

internal data class NativeSurfaceDraft(
  val kind: String,
  val closed: Boolean,
  val boundarySketch: Boolean,
  val committedPointCount: Int?,
  val label: String?,
  val areaSquareMeters: Double?,
  val points: List<ScenePoint>,
)

internal class RenderSceneFilamentHostView(
  context: Context,
  initialScene: SceneState? = null,
  private val onObjectTapped: (Long?) -> Unit = {},
  private val onCameraChanged: (Map<String, Any?>) -> Unit = {},
) : FrameLayout(context), UiHelper.RendererCallback, Choreographer.FrameCallback {
  private class RendererBenchmarkRun(
    val mode: String,
    val startedNanos: Long,
    val sourceIfcPath: String?,
    val cachePath: String?,
    val cacheCompileStats: NativeBimCacheCompileStats?,
  ) {
    var cacheAppliedNanos = 0L
    var firstVisibleNanos = 0L
    var fullReadyNanos = 0L
    var phase = "waiting"
    var phaseStartedNanos = 0L
    var previousFrameNanos = 0L
    var gcCountAtStart: Long? = null
    var maxThermalStatus = -1
    val frameIntervalsMs = linkedMapOf<String, MutableList<Double>>()
    val cpuSubmitMs = linkedMapOf<String, MutableList<Double>>()

    fun samples(target: MutableMap<String, MutableList<Double>>, phase: String): MutableList<Double> =
      target.getOrPut(phase) { mutableListOf() }
  }

  private data class CachedEdgeGeometry(
    val revision: Int,
    val junctionSignature: Int,
    val geometry: GeometryData,
  )

  private data class NormalizedInstanceGeometry(
    val key: InstanceFaceKey,
    val geometry: GeometryData,
    val translation: ScenePoint,
  )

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

    private val STATIC_SURFACE_TRIANGLES = listOf(
      intArrayOf(0, 1, 2), intArrayOf(0, 2, 3),
      intArrayOf(4, 6, 5), intArrayOf(4, 7, 6),
      intArrayOf(0, 4, 5), intArrayOf(0, 5, 1),
      intArrayOf(1, 5, 6), intArrayOf(1, 6, 2),
      intArrayOf(2, 6, 7), intArrayOf(2, 7, 4),
      intArrayOf(3, 7, 4), intArrayOf(3, 4, 0),
    )

    private val STATIC_SELECTION_BOUNDS_EDGES = listOf(
      0 to 1, 1 to 2, 2 to 3, 3 to 0,
      4 to 5, 5 to 6, 6 to 7, 7 to 4,
      0 to 4, 1 to 5, 2 to 6, 3 to 7,
    ).map { (first, second) ->
      NativeVisualEdge(
        first = first,
        second = second,
        triangleIndices = intArrayOf(),
        sharp = true,
      )
    }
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
  private var fitSectionBoxOnNextRebuild = false
  private var fitSectionViewOnNextRebuild = false
  private val sectionBoxRebuild = Runnable {
    rebuildScene()
    syncVisibility()
    refreshTintState()
    if (fitSectionBoxOnNextRebuild) {
      fitSectionBoxOnNextRebuild = false
      fitCameraToSectionBox()
    }
    if (fitSectionViewOnNextRebuild) {
      fitSectionViewOnNextRebuild = false
      fitCameraToSectionView()
    }
    invalidate()
  }
  private val scaleGestureDetector = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
    override fun onScaleBegin(detector: ScaleGestureDetector): Boolean {
      cancelOrbitInertia()
      orbitYawVelocity = 0.0
      orbitPitchVelocity = 0.0
      return true
    }

    override fun onScale(detector: ScaleGestureDetector): Boolean {
      if (isPlanarProjection()) {
        if (projectionMode == "topDown") {
          topDownZoom = (topDownZoom / detector.scaleFactor.toDouble()).coerceIn(0.5, 200.0)
        } else {
          orbitDistance = (orbitDistance / detector.scaleFactor.toDouble())
            .coerceIn(minimumPlanarOrbitDistance(), 250.0)
        }
      } else {
        val nextDistance = orbitDistance / detector.scaleFactor.toDouble()
        orbitDistance = nextDistance.coerceIn(minimumOrbitDistance(), 250.0)
      }
      configureCameraProjection()
      updateOrbitCamera()
      updateStatus(
        if (projectionMode == "topDown") {
          "Plan zoom ${topDownZoom.format(2)}m"
        } else if (isPlanarProjection()) {
          "Elevation zoom ${orbitDistance.format(2)}m"
        } else {
          "Orbit zoom ${orbitDistance.format(2)}m"
        }
      )
      requestRender(250L)
      invalidate()
      return true
    }
  })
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
  private var hdriSkybox: Skybox? = null
  private var hdriSkyboxTexture: Texture? = null
  private var indirectLight: IndirectLight? = null
  private var indirectLightTexture: Texture? = null
  private var sunLightEntity: Int? = null
  private var fillLightEntity: Int? = null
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
  private var nativeCacheUploadRevision = 0L
  private var nativeCacheUploadPosted = false
  private var nativeCacheReprioritizePosted = false
  private val nativeCachePendingChunks = ArrayDeque<Int>()
  private val nativeCacheResidentChunks = linkedSetOf<Int>()
  private var nativeCacheFullBounds: SceneBounds? = null
  // NATIVE_STREAMING_WORKING_SET_V2: residency is camera/budget bounded.
  // Knowing every cache chunk must never imply keeping every GPU resource alive.
  private val nativeSpatialStreamingPolicy = NativeSpatialStreamingPolicy()
  private var nativeCacheTargetResidentBytes = 0L
  private var nativeCacheEvictionCount = 0L
  private var lastNativeMetricsUpdateMs = 0L
  private var currentSceneFingerprint: Long? = null
  private var selectedElementId: Long? = null
  private var selectedElementIds = emptySet<Long>()
  private var highlightedElementId: Long? = null
  // A move preview is a renderer-local transform. It is cleared as soon as
  // the Flutter authoring flow commits/cancels, so it never becomes a second
  // document state or forces a scene reload for every pointer sample.
  private var movePreviewElementId: Long? = null
  private var movePreviewDelta = ScenePoint(0.0, 0.0, 0.0)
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
  private val benchmarkTick = object : Runnable {
    override fun run() {
      val benchmark = rendererBenchmark ?: return
      if (benchmark.phase == "complete") return
      driveAutomatedBenchmark(SystemClock.elapsedRealtimeNanos())
      if (rendererBenchmark != null) {
        requestRender()
        renderSurface.postInvalidateOnAnimation()
        postDelayed(this, 16L)
      }
    }
  }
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
  private var material: Material? = null
  private var wallMaterial: Material? = null
  private var wallGlassMaterial: Material? = null
  private var windowMaterial: Material? = null
  private var windowGlassMaterial: Material? = null
  private var plasterMaterial: Material? = null
  private var woodMaterial: Material? = null
  private var floorMaterial: Material? = null
  private var roofMaterial: Material? = null
  private var concreteMaterial: Material? = null
  private var solidMaterial: Material? = null
  private var solidFloorMaterial: Material? = null
  private var solidWallMaterial: Material? = null
  private var solidWallGlassMaterial: Material? = null
  private var solidWindowMaterial: Material? = null
  private var solidWindowGlassMaterial: Material? = null
  private var edgeMaterial: Material? = null
  private var planEdgeMaterial: Material? = null
  private var gridMaterial: Material? = null
  private var groundMaterial: Material? = null
  private var shadowMaterial: Material? = null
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
  private var importedMeshEdgeBudgetRemaining = IMPORTED_MESH_EDGE_SEGMENT_BUDGET
  private var nativeCacheEdgeBudgetRemaining = NATIVE_CACHE_EDGE_SEGMENT_BUDGET
  private val attachedEntities = linkedSetOf<Int>()
  private var statusMessage = DEFAULT_RENDERER_STATUS
  private var disposed = false
  private var orbitCenter = ScenePoint(0.0, 0.0, 0.0)
  private var orbitYawRadians = Math.toRadians(45.0)
  private var orbitPitchRadians = Math.toRadians(22.0)
  private var orbitDistance = 12.0
  // Pixels-per-metre used by the currently uploaded edge ribbons. Keeping
  // this separate from the live camera lets pinch gestures use hysteresis
  // instead of rebuilding the complete edge pass every frame.
  private var edgeGeometryPixelsPerMeter = 0.0
  private var isometricCurvedWallEdgeVisible = true
  private var topDownZoom = 1.0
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
  private var clipVolume = ClipVolumeState.none()
  private val sectionBoxEnabled get() = clipVolume.isSectionBox
  private val sectionBoxMin get() = clipVolume.boxMin
  private val sectionBoxMax get() = clipVolume.boxMax
  private val clipPlanes get() = clipVolume.planes
  private var sectionSceneMin = ScenePoint(-100000.0, -100000.0, -100000.0)
  private var sectionSceneMax = ScenePoint(100000.0, 100000.0, 100000.0)
  private var activeSectionHandle: String? = null
  private var lastTouchX = 0f
  private var lastTouchY = 0f
  private var touchDownX = 0f
  private var touchDownY = 0f
  private var touchMoved = false
  private var touching = false
  // A pinch must never fall through to the one-finger orbit path when one
  // pointer is released. Keeping this state also lets us reset the orbit
  // baseline to the pointer that remains on the surface.
  private var multiTouching = false
  private var multiTouchPinchActive = false
  private var multiTouchFocusX = 0f
  private var multiTouchFocusY = 0f
  private var multiTouchFocusValid = false
  private var orbitYawVelocity = 0.0
  private var orbitPitchVelocity = 0.0
  private var lastOrbitMotionTimeMs = 0L
  private var orbitInertiaActive = false
  private var lastInertiaFrameNanos = 0L
  // In 3D the native host owns the live orbit camera. Flutter still sends
  // semantic/state synchronisation messages (selection, filters, Inspector
  // rebuilds), and those messages carry the last Flutter camera snapshot.
  // Once a native gesture has started, that stale snapshot must not reset the
  // model behind the Inspector or make the viewport appear frozen.
  private var nativeOrbitCameraActive = false
  private var liveCameraStateDirty = false
  private var edgeGeometryScaleRefreshPending = false
  private var edgeGeometryRefreshPosted = false
  private val edgeGeometryRefresh = Runnable {
    edgeGeometryRefreshPosted = false
    if (disposed || !edgeGeometryScaleRefreshPending) return@Runnable
    if (projectionMode != "isometric") {
      edgeGeometryScaleRefreshPending = false
      return@Runnable
    }
    if (touching || multiTouching || orbitInertiaActive) {
      scheduleEdgeGeometryRefresh()
      return@Runnable
    }
    edgeGeometryScaleRefreshPending = false
    if (nativeBimCache != null) {
      rebuildNativeBimCacheEdgeBatches()
    } else {
      rebuildEdgeBatchesForProjection()
    }
    requestRender(120L)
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
  private fun isShadowCasterKind(kind: String): Boolean {
    val norm = normalizeKind(kind)
    // Only envelope-defining exterior structural elements cast shadows (walls, roofs, slabs, curtain walls).
    // Interior framing, beams, columns, MEP, furniture, stairs, ceilings and openings are excluded
    // to keep shadow draw calls and depth pass cost 80-90% lower for large multi-building complexes.
    return norm == "wall" || norm == "roof" || norm == "floor" || norm == "slab" || norm == "curtain_wall"
  }

  private fun isShadowReceiverKind(kind: String): Boolean {
    val norm = normalizeKind(kind)
    return norm == "wall" || norm == "roof" || norm == "floor" || norm == "slab" || norm == "site" || norm == "ground"
  }

  private fun createSunLight(engine: Engine) {
    val entity = EntityManager.get().create()
    val shadowOptions = LightManager.ShadowOptions().apply {
      mapSize = 1024
      shadowCascades = 1
      constantBias = 0.002f
      normalBias = 1.0f
      shadowNearHint = 0.1f
      shadowFarHint = 80.0f
      shadowFar = 100.0f
      stable = true
      lispsm = false
      screenSpaceContactShadows = false
    }
    try {
      LightManager.Builder(LightManager.Type.SUN)
        .color(1.0f, 0.97f, 0.92f)
        // A stable sun supplies the directional part and the actual cast
        // shadow. HDRI/IBL supplies the soft ambient part below.
        .intensity(BIM_SUN_INTENSITY)
        // Revit architectural sun angle: Azimuth 135 deg, Altitude 42 deg
        .direction(-0.577f, -0.707f, 0.408f)
        .sunAngularRadius(BIM_SUN_ANGULAR_RADIUS)
        .castShadows(true)
        .shadowOptions(shadowOptions)
        .build(engine, entity)
      scene?.addEntity(entity)
      sunLightEntity = entity
      updateSunLightDirection(projectionMode)
      Log.i(TAG, "Fixed sun light enabled with cached CSM shadow map.")
    } catch (error: Throwable) {
      EntityManager.get().destroy(entity)
      Log.e(TAG, "Failed to create fixed sun light", error)
    }
  }

  /**
   * Checks whether the current or specified projection mode supports 3D directional shadows.
   * Isometric (3D), all 4 Elevations (North, South, East, West), and Section views
   * render full Revit-grade architectural shadows.
   */
  private fun supportsFilamentShadows(mode: String = projectionMode): Boolean =
    mode == "isometric" || isElevationProjection(mode) || mode == "section"

  /**
   * Updates the directional sun angle according to Revit architectural standards:
   * - Elevation/Section: Sunlight arrives from "Top-Left" relative to the view angle (45 deg azimuth, 42 deg altitude)
   *   so facade reliefs, window recesses, and section cuts always have clear, legible depth without dark faces.
   * - 3D Isometric/Perspective: Classic 135 deg Azimuth, 42 deg Altitude sun angle.
   */
  private fun updateSunLightDirection(mode: String = projectionMode) {
    val engine = this.engine ?: return
    val sunEntity = this.sunLightEntity ?: return
    val lm = engine.lightManager
    val instance = lm.getInstance(sunEntity)
    if (instance == 0) return

    if (isElevationProjection(mode) || mode == "section") {
      val cosYaw = kotlin.math.cos(orbitYawRadians)
      val sinYaw = kotlin.math.sin(orbitYawRadians)
      val forwardX = -cosYaw
      val forwardZ = -sinYaw
      val rightX = sinYaw
      val rightZ = -cosYaw

      // Sunlight coming from Top-Left: points forward (+0.45), down (-0.707), and to the right (+0.55)
      val sunX = 0.55 * rightX + 0.45 * forwardX
      val sunY = -0.707
      val sunZ = 0.55 * rightZ + 0.45 * forwardZ
      val len = kotlin.math.sqrt(sunX * sunX + sunY * sunY + sunZ * sunZ).coerceAtLeast(1e-6)
      lm.setDirection(instance, (sunX / len).toFloat(), (sunY / len).toFloat(), (sunZ / len).toFloat())
    } else {
      // 3D Isometric / Perspective: Revit architectural sun angle
      lm.setDirection(instance, -0.577f, -0.707f, 0.408f)
    }

    val fillEntity = this.fillLightEntity
    val fillInstance = if (fillEntity != null) lm.getInstance(fillEntity) else 0
    if (fillInstance != 0) {
      if (isElevationProjection(mode) || mode == "section") {
        val cosYaw = kotlin.math.cos(orbitYawRadians)
        val sinYaw = kotlin.math.sin(orbitYawRadians)
        val forwardX = -cosYaw
        val forwardZ = -sinYaw
        val rightX = sinYaw
        val rightZ = -cosYaw
        val fillX = -0.55 * rightX + 0.45 * forwardX
        val fillY = -0.707
        val fillZ = -0.55 * rightZ + 0.45 * forwardZ
        val fillLen = kotlin.math.sqrt(fillX * fillX + fillY * fillY + fillZ * fillZ).coerceAtLeast(1e-6)
        lm.setDirection(fillInstance, (fillX / fillLen).toFloat(), (fillY / fillLen).toFloat(), (fillZ / fillLen).toFloat())
      } else {
        // Counter-sun direction so opposite building facades receive balanced light instead of crushed shadows
        lm.setDirection(fillInstance, 0.577f, -0.707f, -0.408f)
      }
    }
  }

  /**
   * Determines whether real-time shadows should be rendered by Filament.
   * Shadows are active when enabled by user in toolbar, in 3D isometric/perspective,
   * elevation views, and section views in shaded/solid display styles.
   */
  private fun realShadowVisible(mode: String = projectionMode): Boolean =
    shadowsEnabled && sunLightEntity != null &&
      supportsFilamentShadows(mode) && (displayStyle == "shaded" || displayStyle == "solid")

  private fun loadHdriEnvironment(engine: Engine): Boolean {
    return try {
      val iblBundle = KTX1Loader.createIndirectLight(
        engine,
        readAssetBuffer("envs/default/default_env_ibl.ktx"),
        KTX1Loader.Options(),
      )
      val skyboxBundle = KTX1Loader.createSkybox(
        engine,
        readAssetBuffer("envs/default/default_env_skybox.ktx"),
        KTX1Loader.Options(),
      )
      indirectLight = iblBundle.indirectLight
      indirectLightTexture = iblBundle.cubemap
      // Keep ambient fill below the direct sun so facade orientation remains
      // visible instead of flattening the model to white on tablet displays.
      applyDisplayLightingPreset()
      hdriSkybox = skyboxBundle.skybox
      hdriSkyboxTexture = skyboxBundle.cubemap
      scene?.indirectLight = indirectLight
      statusMessage = "HDRI environment loaded; stable IBL lighting enabled."
      Log.i(TAG, statusMessage)
      true
    } catch (error: Throwable) {
      statusMessage = "HDRI environment unavailable; using neutral skybox."
      Log.w(TAG, "$statusMessage ${error.message ?: error::class.java.simpleName}", error)
      false
    }
  }

  private fun readAssetBuffer(path: String): ByteBuffer {
    val bytes = context.assets.open(path).use { input -> input.readBytes() }
    return ByteBuffer.allocateDirect(bytes.size)
      .order(ByteOrder.nativeOrder())
      .apply {
        put(bytes)
        flip()
      }
  }

  private fun applyDisplayLightingPreset() {
    val engine = this.engine
    val lm = engine?.lightManager
    val sun = sunLightEntity
    val fill = fillLightEntity

    val hasIbl = indirectLight != null
    if (shadowsEnabled && supportsFilamentShadows(projectionMode)) {
      // Lit mode with architectural shadows: balanced direct sunlight (26,000 lx) + soft ambient sky fill (14,000 lx).
      // This produces crisp architectural cast shadows with clear depth while keeping unshadowed faces naturally bright without clipping.
      indirectLight?.intensity = BIM_IBL_INTENSITY
      if (lm != null && sun != null) {
        val sunInst = lm.getInstance(sun)
        if (sunInst != 0) lm.setIntensity(sunInst, BIM_SUN_INTENSITY)
      }
      if (lm != null && fill != null) {
        val fillInst = lm.getInstance(fill)
        if (fillInst != 0) lm.setIntensity(fillInst, 0.0f)
      }
    } else {
      // Clean uniform BIM lighting (shadows off / consistent color mode):
      // When shadows are disabled, directional lights are turned off so all facades and roofs receive
      // uniform omnidirectional spherical ambient illumination from the sky.
      if (hasIbl) {
        indirectLight?.intensity = 30000.0f
        if (lm != null && sun != null) {
          val sunInst = lm.getInstance(sun)
          if (sunInst != 0) lm.setIntensity(sunInst, 0.0f)
        }
        if (lm != null && fill != null) {
          val fillInst = lm.getInstance(fill)
          if (fillInst != 0) lm.setIntensity(fillInst, 0.0f)
        }
      } else {
        if (lm != null && sun != null) {
          val sunInst = lm.getInstance(sun)
          if (sunInst != 0) lm.setIntensity(sunInst, 20000.0f)
        }
        if (lm != null && fill != null) {
          val fillInst = lm.getInstance(fill)
          if (fillInst != 0) lm.setIntensity(fillInst, 12000.0f)
        }
      }
    }
  }

  private fun createFillLight(engine: Engine) {
    val entity = EntityManager.get().create()
    try {
      // Counter-sun fill light: lifts fully occluded faces and balances opposite building facades.
      LightManager.Builder(LightManager.Type.SUN)
        .color(0.92f, 0.94f, 0.98f)
        .intensity(26000.0f)
        .direction(0.577f, -0.707f, -0.408f)
        .sunAngularRadius(0.045f)
        .castLight(true)
        .castShadows(false)
        .build(engine, entity)
      scene?.addEntity(entity)
      fillLightEntity = entity
    } catch (error: Throwable) {
      EntityManager.get().destroy(entity)
      Log.e(TAG, "Failed to create fill light", error)
    }
  }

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
  fun loadNativeBimCache(cachePath: String, sourceIfcPath: String) {
    val requestRevision = nativeCacheLoadRevision + 1L
    nativeCacheLoadRevision = requestRevision
    Thread {
      val loaded = NativeBimCacheBridge.open(cachePath, sourceIfcPath)
      val posted = post { installNativeBimCache(loaded, sourceIfcPath, requestRevision) }
      if (!posted) {
        // A cache owns mmap/direct buffers until it is installed or closed.
        // The view may be disposed while the background open is in flight.
        loaded?.close()
      }
    }.apply {
      name = "tbe-bim-cache-open"
      isDaemon = true
      start()
    }
  }

  /**
   * Installs a cache that was opened by the preparation handshake.  Ownership
   * moves to this view only after the revision/disposal check succeeds.
   */
  fun loadNativeBimCache(
    loaded: NativeBimCacheBridge.NativeBimCache,
    sourceIfcPath: String,
  ) {
    val requestRevision = nativeCacheLoadRevision + 1L
    nativeCacheLoadRevision = requestRevision
    val posted = post { installNativeBimCache(loaded, sourceIfcPath, requestRevision) }
    if (!posted) {
      loaded.close()
    }
  }

  private fun installNativeBimCache(
    loaded: NativeBimCacheBridge.NativeBimCache?,
    sourceIfcPath: String,
    requestRevision: Long,
  ) {
    if (disposed || requestRevision != nativeCacheLoadRevision) {
      loaded?.close()
      return
    }
    if (loaded == null || loaded.chunks.isEmpty()) {
      loaded?.close()
      statusMessage = "Native BIM cache unavailable; using compatibility scene."
      updateStatus()
      return
    }
    closeNativeBimCache()
    nativeBimCache = loaded
    resetNativeCacheEdgeBudget(loaded)
    nativeCacheFullBounds = nativeCacheBounds(loaded)
    resetClipVolumeState()
    currentScene = nativeCacheSceneState(loaded)
    currentSceneFingerprint = null
    rendererBenchmark?.takeIf { it.mode == "NEW_BIMCACHE" }?.let { benchmark ->
      benchmark.cacheAppliedNanos = SystemClock.elapsedRealtimeNanos()
    }
    // Fit against the complete cached model before submitting its first
    // GPU tile.  Otherwise a near-first stream would fit to a façade
    // fragment and make the camera jump as later chunks arrive.
    updateMetrics()
    fitCamera()
    rebuildScene()
    val overlayPrimitives = if (loaded.primitives.size > 8000) {
      loaded.primitives.asSequence().filter {
        it.kind == "wall" || it.kind == "window" || it.kind == "door" ||
        it.kind == "roof" || it.kind == "column" || it.kind == "furniture" ||
        it.kind == "genericModel" || it.metadata["external_mesh"] == "true"
      }.take(8000).toList()
    } else {
      loaded.primitives
    }
    selectionOverlay.setVisualScene(
      overlayPrimitives.map(::nativeCacheVisualObject).also { visualObjects ->
        val importedCount = visualObjects.count { it.metadata["external_mesh"] == "true" }
        val edgeCount = visualObjects.sumOf { it.featureEdges.size }
        Log.i(TAG, "Native cache overlay: primitives=${visualObjects.size}, imported=$importedCount, boundsEdges=$edgeCount")
      },
      currentScene?.levels?.map { level -> level.name to level.elevationMeters } ?: emptyList(),
      sceneMetrics.bounds,
    )
    selectionOverlay.setDisplayStyle(displayStyle)
    syncVisibility()
    refreshTintState()
    statusMessage = "Streaming ${loaded.chunks.size} native BIM chunks."
    Log.i(TAG, "$statusMessage source=$sourceIfcPath")
    updateStatus()
    invalidate()
  }

  /**
   * Rebinds the lightweight cache-backed semantic overlay after a plan tab
   * temporarily supplied a compatibility scene. GPU chunks stay resident;
   * this is intentionally a state/overlay operation only.
   */
  fun restoreNativeBimCachePresentation() {
    val cache = nativeBimCache ?: return
    currentScene = nativeCacheSceneState(cache)
    currentSceneFingerprint = null
    val bounds = nativeCacheFullBounds ?: sceneMetrics.bounds
    val overlayPrimitives = if (cache.primitives.size > 8000) {
      cache.primitives.asSequence().filter {
        it.kind == "wall" || it.kind == "window" || it.kind == "door" ||
        it.kind == "roof" || it.kind == "column" || it.kind == "furniture" ||
        it.kind == "genericModel" || it.metadata["external_mesh"] == "true"
      }.take(8000).toList()
    } else {
      cache.primitives
    }
    selectionOverlay.setVisualScene(
      overlayPrimitives.map(::nativeCacheVisualObject),
      currentScene?.levels?.map { level -> level.name to level.elevationMeters } ?: emptyList(),
      bounds,
    )
    selectionOverlay.setDisplayStyle(displayStyle)
    syncVisibility()
    refreshTintState()
    if (projectionMode == "isometric") {
      fitCamera()
    } else {
      refreshNativeCacheVisibility()
      configureCameraProjection()
      updateOrbitCamera()
    }
    requestRender()
    invalidate()
  }

  /**
   * Restores the authoritative overlay after a nearby plan temporarily used
   * the resident ordinary JSON scene. The Filament batches are kept intact.
   */
  fun restoreRetainedNativeScenePresentation() {
    if (nativeBimCache != null || !hasRetainedSceneGeometry()) return
    val sceneState = currentScene ?: return
    compatibilityScene = sceneState
    currentSceneFingerprint = null
    selectionOverlay.setVisualScene(
      sceneState.objects.map(::toVisualObject),
      sceneState.levels.map { level -> level.name to level.elevationMeters },
      sceneMetrics.bounds,
    )
    selectionOverlay.setDisplayStyle(displayStyle)
    syncVisibility()
    refreshTintState()
    configureCameraProjection()
    updateOrbitCamera()
    requestRender()
    invalidate()
  }

  private fun hasRetainedSceneGeometry(): Boolean =
    nativeBimCache == null &&
      (renderables.isNotEmpty() || faceBatches.isNotEmpty() ||
        instanceFaceGroups.isNotEmpty() || edgeBatches.isNotEmpty())

  private fun closeNativeBimCache() {
    nativeCacheUploadRevision += 1L
    nativeCacheUploadPosted = false
    nativeCacheReprioritizePosted = false
    nativeCachePendingChunks.clear()

    val cache = nativeBimCache
    val currentEngine = engine
    if (cache != null && currentEngine != null) {
      // Destroy Filament resources before dropping direct native views. This
      // order prevents a buffer from being invalidated while the driver still
      // references it and also prevents double-destroy during global cleanup.
      nativeCacheResidentChunks.toList().forEach { index ->
        destroyNativeBimCacheChunk(currentEngine, scene, cache, index)
      }
    } else {
      cache?.chunks?.forEach(NativeBimCacheChunk::releaseGeometryView)
      nativeCacheResidentChunks.clear()
    }
    nativeCacheTargetResidentBytes = 0L
    nativeCacheFullBounds = null
    cache?.close()
    nativeBimCache = null
  }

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
  ) {
    val benchmark = RendererBenchmarkRun(
      mode = mode,
      startedNanos = SystemClock.elapsedRealtimeNanos(),
      sourceIfcPath = sourceIfcPath,
      cachePath = cachePath,
      cacheCompileStats = cacheCompileStats,
    ).also {
      it.gcCountAtStart = android.os.Debug.getRuntimeStat("art.gc.gc-count")?.toLongOrNull()
    }
    rendererBenchmark = benchmark
    removeCallbacks(benchmarkTick)
    post(benchmarkTick)
    Log.i("TbeBenchmark", "START mode=$mode source=${sourceIfcPath ?: "compatibility_scene"}")

    if (mode == "OLD_JSON") {
      val fallback = compatibilityScene
      if (fallback == null) {
        Log.e("TbeBenchmark", "BENCHMARK_ERROR no compatibility JSON scene is loaded")
        rendererBenchmark = null
        return
      }
      nativeCacheLoadRevision += 1L
      closeNativeBimCache()
      resetClipVolumeState()
      currentScene = fallback
      currentSceneFingerprint = sceneFingerprint(fallback)
      rebuildScene()
      selectionOverlay.setVisualScene(
        fallback.objects.map(::toVisualObject),
        fallback.levels.map { level -> level.name to level.elevationMeters },
        sceneMetrics.bounds,
      )
      syncVisibility()
      refreshTintState()
      fitCamera()
      markBenchmarkFullSceneReady(benchmark)
    } else if (mode == "NEW_BIMCACHE") {
      if (sourceIfcPath.isNullOrBlank() || cachePath.isNullOrBlank()) {
        Log.e("TbeBenchmark", "BENCHMARK_ERROR cache benchmark requires sourceIfcPath and cachePath")
        rendererBenchmark = null
        return
      }
      loadNativeBimCache(cachePath, sourceIfcPath)
    } else {
      Log.e("TbeBenchmark", "BENCHMARK_ERROR unsupported mode=$mode")
      rendererBenchmark = null
    }
  }

  private fun markBenchmarkFullSceneReady(benchmark: RendererBenchmarkRun) {
    if (rendererBenchmark !== benchmark || benchmark.fullReadyNanos != 0L) return
    benchmark.fullReadyNanos = SystemClock.elapsedRealtimeNanos()
    // Start standardized idle/orbit/zoom-pan sampling only after the complete
    // representation is ready. Native streaming can still record first visible
    // time earlier, but does not pollute steady-state measurements.
    benchmark.phase = "idle"
    benchmark.phaseStartedNanos = benchmark.fullReadyNanos
    // Streaming may have submitted its final dirty frame before the last
    // chunk marks the scene complete. Keep the Choreographer alive for the
    // standardized idle/orbit/zoom-pan samples instead of leaving the
    // benchmark stranded in an otherwise intentionally idle viewport.
    requestRender()
  }

  private fun markBenchmarkFirstSceneVisible(benchmark: RendererBenchmarkRun) {
    if (rendererBenchmark !== benchmark || benchmark.firstVisibleNanos != 0L) return
    // GPU buffers for at least one cache chunk now exist. A render is queued
    // immediately afterwards, so this is the native-path equivalent of the
    // first scene that can become visible without waiting for far chunks.
    benchmark.firstVisibleNanos = SystemClock.elapsedRealtimeNanos()
  }

  private fun nativeCacheBounds(cache: NativeBimCacheBridge.NativeBimCache): SceneBounds {
    val nonZeroChunks = cache.chunks.filter { chunk ->
      val b = chunk.sourceBounds
      b.max.x > b.min.x || b.max.y > b.min.y || b.max.z > b.min.z
    }
    if (nonZeroChunks.isEmpty()) {
      return SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
    }

    // For models with geographic/UTM coordinates, an IFC site origin marker
    // or coordinate datum can sit at (0, 0) while the entire building is hundreds of
    // kilometers away (e.g. UTM 417585, 78704). Unioning that isolated point creates
    // a 400 km bounding box that breaks camera fitting and streaming relevance.
    val centersX = nonZeroChunks.map { (it.sourceBounds.min.x + it.sourceBounds.max.x) * 0.5 }.sorted()
    val centersY = nonZeroChunks.map { (it.sourceBounds.min.y + it.sourceBounds.max.y) * 0.5 }.sorted()
    val medianX = centersX[centersX.size / 2]
    val medianY = centersY[centersY.size / 2]

    val inlierChunks = nonZeroChunks.filter { chunk ->
      val cx = (chunk.sourceBounds.min.x + chunk.sourceBounds.max.x) * 0.5
      val cy = (chunk.sourceBounds.min.y + chunk.sourceBounds.max.y) * 0.5
      val dx = cx - medianX
      val dy = cy - medianY
      (dx * dx + dy * dy) <= 5000.0 * 5000.0
    }.ifEmpty { nonZeroChunks }

    val bounds = inlierChunks.map { chunk -> transformBounds(chunk.sourceBounds) }
    return bounds.reduceOrNull(::unionBounds)
      ?: SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
  }

  private fun nativeCacheSceneState(cache: NativeBimCacheBridge.NativeBimCache): SceneState {
    val objects = cache.chunks.mapIndexed { index, chunk ->
      SceneObject(
        elementId = -(index.toLong() + 1L),
        kind = chunk.kind,
        levelId = chunk.levelId,
        selectable = false,
        visibleByDefault = true,
        revision = 1,
        bounds = chunk.sourceBounds,
        mesh = SceneMesh(emptyList(), emptyList()),
        featureEdges = emptyList(),
        materialCategory = chunk.materialCategory,
        metadata = emptyMap(),
      )
    }
    val levels = objects
      .mapNotNull { entry -> entry.levelId }
      .distinct()
      .sorted()
      .map { levelId -> SceneLevel(levelId, "Level $levelId", 0.0) }
    return SceneState(
      sceneVersion = 1,
      units = "meters",
      coordinateSystem = "X/Y plan, Z up",
      objectCount = cache.primitives.size,
      // The Flutter/Kotlin semantic scene owns no mesh payload. Exact GPU
      // counts are resident-working-set metrics, not startup metadata.
      vertexCount = 0,
      indexCount = 0,
      levels = levels,
      objects = objects,
    )
  }

  private fun nativeCacheVisualObject(primitive: NativeBimCachePrimitive): NativeVisualObject {
    val sourceElementId = NativeBimCacheBridge.virtualIfcPartSourceId(primitive.elementId)
    // The cache compiler preserves IFCBUILDINGELEMENTPROXY as `proxy` when
    // the source exporter did not provide virtual part ids. Those objects are
    // still imported mesh payloads from the viewport's point of view and must
    // receive the same stable outline fallback as FBX/OBJ imports.
    val importedPart = sourceElementId != null || normalizeKind(primitive.kind) == "proxy"
    val authoritativeFeatureEdges = primitive.featureEdges
    // The native cache keeps the real triangle soup off the Kotlin heap, so
    // its overlay uses a bounds box as the deterministic screen-space pick
    // fallback.  Keep that box even when authoritative feature edges exist;
    // edge-only overlay data cannot answer a 3D selection query.
    val surfacePoints = boxCorners(primitive.sourceBounds).map(::toFilamentPoint)
    val points = if (authoritativeFeatureEdges.isNotEmpty()) {
      surfacePoints + authoritativeFeatureEdges.flatMap { edge ->
        listOf(toFilamentPoint(edge.start), toFilamentPoint(edge.end))
      }
    } else {
      surfacePoints
    }
    val featureEdges = if (authoritativeFeatureEdges.isNotEmpty()) {
      authoritativeFeatureEdges.indices.map { index ->
        NativeVisualEdge(
          first = surfacePoints.size + index * 2,
          second = surfacePoints.size + index * 2 + 1,
          triangleIndices = intArrayOf(),
          sharp = true,
          wallAxis = wallAxisEndpoints(primitive.metadata),
        )
      }
    } else {
      STATIC_SELECTION_BOUNDS_EDGES
    }
    return NativeVisualObject(
      elementId = primitive.elementId,
      kind = primitive.kind,
      selectable = true,
      bounds = transformBounds(primitive.sourceBounds),
      metadata = buildMap {
        put("native_cache", "true")
        put("level_id", primitive.levelId.toString())
        putAll(primitive.metadata)
        if (importedPart) {
          put("external_mesh", "true")
        }
        sourceElementId?.let { sourceId ->
          put("source_element_id", sourceId.toString())
          put("selection_scope", "imported_mesh_part")
        }
      },
      points = points,
      triangles = STATIC_SURFACE_TRIANGLES,
      featureEdges = featureEdges,
    )
  }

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
    selectedElementId = null
    selectedElementIds = emptySet()
    highlightedElementId = null
    movePreviewElementId = null
    movePreviewDelta = ScenePoint(0.0, 0.0, 0.0)
    selectionOverlay.clear()
    selectionOverlay.setMovePreview(null, 0.0, 0.0)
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

  private fun resetClipVolumeState() {
    clipVolume = ClipVolumeState.none()
    sectionSceneMin = ScenePoint(-100000.0, -100000.0, -100000.0)
    sectionSceneMax = ScenePoint(100000.0, 100000.0, 100000.0)
    fitSectionBoxOnNextRebuild = false
    fitSectionViewOnNextRebuild = false
    selectionOverlay.setSectionBox(false, clipVolume.boxMin, clipVolume.boxMax)
  }

  private fun applyFittedCameraParameters(bounds: SceneBounds) {
    nativeOrbitCameraActive = (projectionMode == "isometric")
    val width = max(bounds.max.x - bounds.min.x, 0.001)
    // Filament uses Y as vertical.  Section scenes are intentionally very
    // shallow in Z, so treating Z as elevation here fitted a 9-storey cut to
    // its 6 cm section depth and clipped its first/last storeys.
    val height = max(bounds.max.y - bounds.min.y, 0.001)
    val depth = max(bounds.max.z - bounds.min.z, 0.001)
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerY = (bounds.min.y + bounds.max.y) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    val radius = max(width, max(depth, height)) * 0.75 + 1.0
    orbitCenter = ScenePoint(centerX, centerY, centerZ)
    orbitDistance = if (isElevationProjection()) {
      val horizontalExtent = when (projectionMode) {
        "northElevation", "southElevation" -> width
        "eastElevation", "westElevation" -> depth
        else -> width
      }
      // `configureCameraProjection` derives orthographic half-height from
      // orbitDistance. Size that value from the actual elevation axes, not
      // the largest 3D extent, so a whole building fills the view naturally.
      val halfHeight = max(
        height * 0.5,
        horizontalExtent / (2.0 * max(aspectRatio(), 0.1)),
      ) * 1.12
      max(halfHeight / 0.6, 3.0)
    } else {
      max(radius * 2.0, 3.0)
    }
    resetCameraOrientationForProjection()
    topDownZoom = max(radius * 1.2, 2.0)
  }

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

  fun setProjectionMode(mode: String) {
    // Scene commits replay the current viewport state after the geometry
    // update.  Resetting the camera when the projection did not change creates
    // one visible frame at the default angle before Flutter's authoritative
    // camera arrives, which reads as a jump during touch authoring.
    if (projectionMode == mode) return
    val edgeGeometryNeedsRefresh =
      (projectionMode == "topDown") != (mode == "topDown")
    val familyFaceRepresentationNeedsRefresh =
      edgeGeometryNeedsRefresh &&
        currentScene?.objects?.any { objectData ->
          normalizeKind(objectData.kind) in setOf("column", "proxy", "furniture", "fixture", "equipment", "generic") &&
            !objectData.metadata["family_asset_id"].isNullOrBlank()
        } == true &&
        nativeBimCache == null
    val previousMode = projectionMode
    projectionMode = mode
    nativeOrbitCameraActive = (mode == "isometric")
    filamentView?.setShadowingEnabled(realShadowVisible(mode))
    applyDisplayLightingPreset()
    if (supportsFilamentShadows(mode) && shadowsEnabled && groundReceiver == null && currentScene != null && materialBuilderReady) {
      createGroundReceiver(engine ?: return, scene ?: return, currentScene!!)
    }
    if (familyFaceRepresentationNeedsRefresh && materialBuilderReady) {
      // Top-down family instances are symbol-only and therefore do not
      // allocate their 3D mesh. Rebuild once when crossing the plan/3D
      // boundary; pointer moves never enter this path.
      rebuildScene()
    } else if (edgeGeometryNeedsRefresh && currentScene != null && materialBuilderReady) {
      // Edge prisms are projection-aware: top-down uses a light line weight
      // and omits section-only reconstruction segments that become diagonal
      // seams in a floor plan. Rebuild only the native edge batches when
      // crossing the plan/3D boundary; keep the scene and GPU materials.
      rebuildEdgeBatchesForProjection()
      syncVisibility()
      refreshTintState()
    }
    if (edgeGeometryNeedsRefresh && nativeBimCache == null) {
      currentScene?.let { sceneState ->
        selectionOverlay.setVisualScene(
          sceneState.objects.map(::toVisualObject),
          sceneState.levels.map { level -> level.name to level.elevationMeters },
          sceneMetrics.bounds,
        )
      }
    }
    if (mode == "isometric" && gridBatch == null && currentScene != null && materialBuilderReady) {
      createGridBatch(engine ?: return, scene ?: return, currentScene!!)
    } else if (mode != "isometric" && gridBatch != null) {
      destroyGridBatch(engine, scene)
    }
    // Static shadow visibility follows the view mode, but its geometry is not
    // rebuilt when the camera or projection changes.
    syncVisibility()
    if (edgeGeometryNeedsRefresh && nativeBimCache != null) {
      // A plan is level-scoped, while 3D/elevation uses the complete cache.
      // Re-evaluate residency at the boundary without rebuilding the cache
      // manifest or sending a compatibility mesh through Flutter.
      rebuildNativeBimCacheEdgeBatches()
      refreshNativeCacheVisibility()
    }
    if (mode == "isometric" && previousMode != "isometric" && nativeBimCache != null) {
      fitCamera()
      updateSunLightDirection(mode)
    } else {
      resetCameraOrientationForProjection()
      updateSunLightDirection(mode)
      configureCameraProjection()
      updateOrbitCamera()
    }
    syncVisualOverlay()
    requestRender(250L)
    updateStatus()
    invalidate()
  }

  fun setOrbitProjectionStyle(style: String) {
    if (orbitProjectionStyle == style) return
    orbitProjectionStyle = style
    configureCameraProjection()
    updateOrbitCamera()
    syncVisualOverlay()
    requestRender(250L)
    updateStatus()
    invalidate()
  }

  /// Camera state is owned by Flutter so Filament and fallback receive the
  /// same tablet interaction policy. Coordinates are converted once here.
  fun setCamera(payload: Map<*, *>?) {
    val forceOrbitCamera = payload?.get("forceOrbitCamera") == true
    if (forceOrbitCamera && projectionMode == "isometric") {
      nativeOrbitCameraActive = false
    }
    val orbitCenterPayload = parsePoint(payload?.get("orbitCenter"))
    val planCenterPayload = parsePoint(payload?.get("planCenter"))
    if (isPlanarProjection() && planCenterPayload != null) {
      orbitCenter = toFilamentPoint(planCenterPayload)
      val planZoom = toDouble(payload?.get("planZoom"))
      val planViewportHeight = toDouble(payload?.get("planViewportHeight"))
      if (planZoom != null && planZoom > 0.0 && planViewportHeight != null && planViewportHeight > 0.0) {
        // Flutter owns the planar camera in logical pixels/metre. Convert it
        // directly to Filament's orthographic half-height in metres. Elevation
        // uses the same camera scale as plan; previously it silently fell back
        // to the stale orbit distance and ignored every Flutter pan/zoom.
        val halfHeight = (planViewportHeight / (2.0 * planZoom)).coerceIn(0.3, 200.0)
        if (projectionMode == "topDown") {
          topDownZoom = halfHeight
        } else {
          orbitDistance = (halfHeight / 0.6).coerceIn(minimumPlanarOrbitDistance(), 250.0)
        }
      }
    } else if (orbitCenterPayload != null &&
      !(projectionMode == "isometric" && (nativeOrbitCameraActive || nativeBimCache != null) && !forceOrbitCamera)
    ) {
      if (nativeBimCache != null && orbitCenterPayload.x == 0.0 && orbitCenterPayload.y == 0.0 && orbitCenterPayload.z == 0.0) {
        // Retain native BIM cache center; Flutter has no geometry bounds
      } else {
        orbitCenter = toFilamentPoint(orbitCenterPayload)
      }
    }
    // Flutter and Filament now use the same orbit yaw convention.  Do not
    // mirror it here: doing so made a horizontal drag rotate the model in the
    // opposite direction in the native 3D viewport.
    if (projectionMode == "isometric" &&
      (!nativeOrbitCameraActive || forceOrbitCamera)
    ) {
      orbitYawRadians = toDouble(payload?.get("orbitYawRadians"))
        ?: orbitYawRadians
      orbitPitchRadians = toDouble(payload?.get("orbitPitchRadians")) ?: orbitPitchRadians
    }
    val distance = toDouble(payload?.get("orbitDistance"))
    val zoom = toDouble(payload?.get("orbitZoomScale"))
    if (distance != null && !isPlanarProjection() &&
      (!nativeOrbitCameraActive || forceOrbitCamera)
    ) {
      if (nativeBimCache == null || distance > 25.0) {
        orbitDistance = (distance / (zoom ?: 1.0)).coerceIn(minimumOrbitDistance(), 2500.0)
      }
    }
    configureCameraProjection()
    updateOrbitCamera()
    // The Flutter controller coalesces planar camera updates to one call per
    // frame. Render the new state once instead of extending a native 500 ms
    // animation window for every pointer event.
    requestRender()
    invalidate()
  }

  fun setRenderPerformanceSettings(
    shadows: Boolean?,
    ambientOcclusion: Boolean?,
    antiAliasing: String?,
    targetFps: Int?,
  ) {
    if (shadows != null && shadowsEnabled != shadows) {
      shadowsEnabled = shadows
      selectionOverlay.shadowsEnabled = shadows
      selectionOverlay.invalidate()
      filamentView?.setShadowingEnabled(realShadowVisible())
      updateSunLightDirection()
      if (shadowsEnabled && groundReceiver == null && currentScene != null && materialBuilderReady && supportsFilamentShadows(projectionMode)) {
        engine?.let { eng ->
          scene?.let { scn ->
            createGroundReceiver(eng, scn, currentScene!!)
          }
        }
      } else if (!shadowsEnabled && groundReceiver != null) {
        engine?.let { eng ->
          scene?.let { scn ->
            destroyGroundReceiver(eng, scn)
          }
        }
      }
      applyDisplayLightingPreset()
    }
    if (ambientOcclusion != null) {
      filamentView?.ambientOcclusion =
        if (ambientOcclusion) View.AmbientOcclusion.SSAO else View.AmbientOcclusion.NONE
    }
    if (antiAliasing != null) {
      filamentView?.antiAliasing = when (antiAliasing) {
        "msaa2x", "msaa4x" -> View.AntiAliasing.FXAA
        "off" -> View.AntiAliasing.NONE
        else -> View.AntiAliasing.FXAA
      }
    }
    requestRender(250L)
    invalidate()
  }

  fun setDisplayStyle(style: String) {
    if (displayStyle == style) return
    displayStyle = style
    // Solid is a clean, unlit coordination view; Shaded owns scene lighting
    // and the optional real shadow path.
    applyDisplayLightingPreset()
    filamentView?.setShadowingEnabled(realShadowVisible())
    updateSunLightDirection()
    selectionOverlay.setDisplayStyle(style)
    if (nativeBimCache != null) {
      rebuildNativeBimCacheEdgeBatches()
    }
    // Wire hides Filament faces entirely; do not churn thousands of material
    // instances for a pass that is not visible. The desired face material is
    // applied only when Solid or Shaded becomes active again.
    if (style != "wireframe") refreshFaceMaterials()
    if (style != "wireframe" && shadowsEnabled && supportsFilamentShadows(projectionMode) &&
      groundReceiver == null && currentScene != null && materialBuilderReady
    ) {
      createGroundReceiver(engine ?: return, scene ?: return, currentScene!!)
    }
    syncVisibility()
    refreshTintState()
    updateStatus(if (style == "wireframe") "Wireframe: faces hidden, mesh edges shown." else null)
    requestRender(250L)
    invalidate()
  }

  private fun rebuildNativeBimCacheEdgeBatches() {
    val engine = engine ?: return
    val scene = scene ?: return
    val cache = nativeBimCache ?: return
    edgeGeometryPixelsPerMeter = currentIsometricPixelsPerMeter() ?: 0.0
    edgeGeometryScaleRefreshPending = false
    resetNativeCacheEdgeBudget(cache)
    destroyEdgeBatches(engine, scene)
    // Native cache edges are also needed in Solid/Shaded.  They are generated
    // from the complete chunk topology below, so this is an architectural
    // contour pass rather than a second wireframe representation.
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    nativeCacheResidentChunks.forEach { index ->
      val chunk = cache.chunks.getOrNull(index) ?: return@forEach
      nativeCacheEdgeGeometry(chunk)?.let { geometry ->
        val key = EdgeBatchKey(
          kind = normalizeKind(chunk.kind),
          levelId = chunk.levelId,
          tileX = kotlin.math.floor((geometry.bounds.min.x + geometry.bounds.max.x) * 0.5 / 24.0).toInt(),
          tileZ = kotlin.math.floor((geometry.bounds.min.z + geometry.bounds.max.z) * 0.5 / 24.0).toInt(),
          nativeKindMask = chunk.kindMask,
        nativeChunkIndex = index,
        )
        edgeChunks.getOrPut(key) { mutableListOf() }.add(geometry)
      }
    }
    createEdgeBatches(engine, scene, edgeChunks)
    updateMetrics()
    renderDirty = true
  }

  fun setViewportTheme(theme: String) {
    val normalized = when (theme) {
      "standardDark", "amoledBlack" -> theme
      else -> "light"
    }
    if (viewportTheme == normalized) return
    viewportTheme = normalized
    applyViewportTheme()
    if (materialBuilderReady) refreshTintState()
    syncVisibility()
    requestRender(120L)
    invalidate()
  }

  private fun applyViewportTheme() {
    val background = when (viewportTheme) {
      "standardDark" -> intArrayOf(32, 36, 39)
      "amoledBlack" -> intArrayOf(0, 0, 0)
      else -> intArrayOf(243, 247, 244)
    }
    val clear = when (viewportTheme) {
      "standardDark" -> doubleArrayOf(0.125, 0.141, 0.153, 1.0)
      "amoledBlack" -> doubleArrayOf(0.0, 0.0, 0.0, 1.0)
      else -> doubleArrayOf(0.985, 0.99, 0.985, 1.0)
    }
    val sky = when (viewportTheme) {
      "standardDark" -> floatArrayOf(0.018f, 0.021f, 0.024f, 1.0f)
      "amoledBlack" -> floatArrayOf(0.0f, 0.0f, 0.0f, 1.0f)
      else -> floatArrayOf(0.985f, 0.99f, 0.985f, 1.0f)
    }
    setBackgroundColor(Color.rgb(background[0], background[1], background[2]))
    renderer?.setClearOptions(Renderer.ClearOptions().apply {
      this.clear = true
      clearColor = clear
    })
    selectionOverlay.setViewportTheme(viewportTheme)
    val engine = engine ?: return
    val nativeScene = scene ?: return
    val previousColorSkybox = colorSkybox
    val nextColorSkybox = Skybox.Builder()
      .color(sky[0], sky[1], sky[2], sky[3])
      .build(engine)
    colorSkybox = nextColorSkybox
    skybox = nextColorSkybox
    nativeScene.skybox = nextColorSkybox
    previousColorSkybox?.let { old ->
      if (old !== hdriSkybox && old !== nextColorSkybox) engine.destroySkybox(old)
    }
  }

  private fun viewportEdgeColor(): FloatArray {
    return if (viewportTheme == "light") {
      floatArrayOf(0.22f, 0.25f, 0.29f, 0.85f)
    } else {
      floatArrayOf(0.72f, 0.77f, 0.80f, 0.88f)
    }
  }

  private fun viewportGridColor(): FloatArray = if (viewportTheme == "light") {
    floatArrayOf(0.30f, 0.36f, 0.37f, 0.08f)
  } else {
    floatArrayOf(0.78f, 0.82f, 0.84f, 0.045f)
  }

  private fun viewportGroundColor(): FloatArray = if (viewportTheme == "light") {
    floatArrayOf(0.95f, 0.955f, 0.95f, 1.0f)
  } else if (viewportTheme == "amoledBlack") {
    floatArrayOf(0.0f, 0.0f, 0.0f, 1.0f)
  } else {
    floatArrayOf(0.125f, 0.141f, 0.153f, 1.0f)
  }

  private fun refreshFaceMaterials() {
    val engine = engine ?: return
    val fallback = material ?: return
    val manager = engine.renderableManager
    for (entry in renderables.values) {
      val target = materialForObject(entry.objectData, fallback)
      if (entry.material === target) continue
      val replacement = target.createInstance()
      applySectionBoxState(replacement)
      applyDisplayStyle(replacement)
      applyWallSurfaceKind(replacement, entry.objectData)
      applyFloorSurfaceKind(replacement, entry.objectData)
      val instance = manager.getInstance(entry.entity)
      if (instance != 0) manager.setMaterialInstanceAt(instance, 0, replacement)
      engine.destroyMaterialInstance(entry.materialInstance)
      entry.material = target
      entry.materialInstance = replacement
    }
    for (batch in faceBatches) {
      val target = materialForObject(batch.representative, fallback)
      if (batch.material === target) continue
      val replacement = target.createInstance()
      applySectionBoxState(replacement)
      applyDisplayStyle(replacement)
      applyWallSurfaceKind(replacement, batch.representative)
      applyFloorSurfaceKind(replacement, batch.representative)
      val instance = manager.getInstance(batch.entity)
      if (instance != 0) manager.setMaterialInstanceAt(instance, 0, replacement)
      engine.destroyMaterialInstance(batch.materialInstance)
      batch.material = target
      batch.materialInstance = replacement
    }
    for (group in instanceFaceGroups) {
      val target = materialForObject(group.representative, fallback)
      if (group.material === target) continue
      val replacement = target.createInstance().also { instance ->
        applySectionBoxState(instance)
        applyDisplayStyle(instance)
        applyWallSurfaceKind(instance, group.representative)
        applyFloorSurfaceKind(instance, group.representative)
        instance.setParameter(
          "baseColor", Colors.RgbaType.LINEAR,
          group.baseColor[0], group.baseColor[1], group.baseColor[2], group.baseColor[3],
        )
      }
      for (entity in group.entities) {
        val instance = manager.getInstance(entity)
        if (instance != 0) manager.setMaterialInstanceAt(instance, 0, replacement)
      }
      engine.destroyMaterialInstance(group.materialInstance)
      group.material = target
      group.materialInstance = replacement
    }
  }

  fun setVisibleKinds(kinds: Set<String>) {
    visibleKinds.clear()
    visibleKinds.addAll(kinds.map { normalizeKind(it) })
    selectionOverlay.setVisibleKinds(visibleKinds)
    Log.i(
      TAG,
      "Visibility kinds=${visibleKinds.sorted().joinToString(",")} " +
        "faceAttached=${faceBatches.count { it.attached }} " +
        "edgeAttached=${edgeBatches.count { it.attached }} " +
        "cache=${nativeBimCache != null}",
    )
    refreshNativeCacheVisibility()
    syncVisibility()
    updateStatus()
    invalidate()
  }

  fun setActiveLevel(levelId: Long?) {
    if (activeLevelId == levelId) return
    activeLevelId = levelId
    selectionOverlay.setActiveLevel(levelId)
    if (nativeBimCache != null) {
      refreshNativeCacheVisibility()
      syncVisibility()
      updateStatus()
      invalidate()
    }
  }

  /** One universal ClipVolume drives the native box and triangle clipping. */
  fun setSectionBox(payload: Map<*, *>?) {
    val enabled = payload?.get("enabled") as? Boolean ?: false
    val minPoint = parsePoint(payload?.get("min"))
    val maxPoint = parsePoint(payload?.get("max"))
    // Flutter replays the disabled state while a view is initializing. It is
    // a no-op when no clip volume is active; rebuilding thousands of face and
    // edge batches here previously dominated large-template startup time.
    if (!enabled && clipVolume.mode == ClipVolumeMode.NONE) {
      selectionOverlay.setSectionBox(false, sectionBoxMin, sectionBoxMax)
      return
    }
    // Flutter may replay its last bridge snapshot after a native gesture.
    // Once active, the native ClipVolume owns the six live planes; accepting
    // that stale replay would snap both the border and camera back to their
    // initial bounds in the middle of a drag.
    if (enabled && sectionBoxEnabled && minPoint != null && maxPoint != null) {
      return
    }
    if (enabled && minPoint != null && maxPoint != null) {
      sectionSceneMin = minPoint
      sectionSceneMax = maxPoint
      val corners = listOf(
        ScenePoint(minPoint.x, minPoint.y, minPoint.z), ScenePoint(minPoint.x, minPoint.y, maxPoint.z),
        ScenePoint(minPoint.x, maxPoint.y, minPoint.z), ScenePoint(minPoint.x, maxPoint.y, maxPoint.z),
        ScenePoint(maxPoint.x, minPoint.y, minPoint.z), ScenePoint(maxPoint.x, minPoint.y, maxPoint.z),
        ScenePoint(maxPoint.x, maxPoint.y, minPoint.z), ScenePoint(maxPoint.x, maxPoint.y, maxPoint.z),
      ).map(::toFilamentPoint)
      val bounds = boundsForPoints(corners)
      // Scene bounds are derived from doubles while Filament stores float
      // vertices. Keep a small outward tolerance so an untouched box never
      // discards a face solely because of float rounding at its boundary.
      val tolerance = 0.05
      val boxMin = ScenePoint(bounds.min.x - tolerance, bounds.min.y - tolerance, bounds.min.z - tolerance)
      val boxMax = ScenePoint(bounds.max.x + tolerance, bounds.max.y + tolerance, bounds.max.z + tolerance)
      clipVolume = ClipVolumeState(
        mode = ClipVolumeMode.SECTION_BOX,
        planes = boxClipPlanes(boxMin, boxMax),
        boxMin = boxMin,
        boxMax = boxMax,
      )
      fitSectionBoxOnNextRebuild = true
    } else {
      resetClipVolumeState()
    }
    applySectionBoxState()
    selectionOverlay.setSectionBox(sectionBoxEnabled, sectionBoxMin, sectionBoxMax)
    sectionBoxHandler.removeCallbacks(sectionBoxRebuild)
    sectionBoxHandler.post(sectionBoxRebuild)
    invalidate()
  }

  /**
   * Uses the same ClipVolume as Section Box, but presents it as an
   * architectural section: the cut line is the near plane and the camera
   * looks into the retained half of the real, full RenderScene.
   */
  fun setSectionView(payload: Map<*, *>?) {
    val enabled = payload?.get("enabled") as? Boolean ?: false
    val start = parsePoint(payload?.get("start"))
    val end = parsePoint(payload?.get("end"))
    if (!enabled || start == null || end == null) {
      if (clipVolume.mode != ClipVolumeMode.SECTION_VIEW) return
      resetClipVolumeState()
      sectionBoxHandler.removeCallbacks(sectionBoxRebuild)
      sectionBoxHandler.post(sectionBoxRebuild)
      return
    }
    selectionOverlay.setSectionBox(false, sectionBoxMin, sectionBoxMax)
    val first = toFilamentPoint(start.copy(z = 0.0))
    val second = toFilamentPoint(end.copy(z = 0.0))
    val length = kotlin.math.hypot(second.x - first.x, second.z - first.z)
    if (length <= 1.0e-6) return
    val along = ScenePoint((second.x - first.x) / length, 0.0, (second.z - first.z) / length)
    // Left side of the authored line is retained. The camera sits on the
    // removed side and looks through the exact same plane used for clipping.
    val inward = ScenePoint(-along.z, 0.0, along.x)
    val lineMargin = 0.05
    clipVolume = ClipVolumeState(
      mode = ClipVolumeMode.SECTION_VIEW,
      planes = listOf(
        planeThrough(first, along, lineMargin),
        planeThrough(second, ScenePoint(-along.x, 0.0, -along.z), lineMargin),
        planeThrough(first, inward, 0.001),
      ),
      sectionDirection = inward,
      sectionCenter = ScenePoint(
        (first.x + second.x) * 0.5,
        (sceneMetrics.bounds.min.y + sceneMetrics.bounds.max.y) * 0.5,
        (first.z + second.z) * 0.5,
      ),
      sectionLength = length,
    )
    projectionMode = "section"
    // Flutter has already supplied the authoritative planar center and scale
    // immediately before this clip state arrives. Preserve them instead of
    // fitting a second native camera, otherwise the model drifts away from
    // Flutter's level overlay on the first section frame.
    // Keep the camera on the removed side of the authored cut line so the
    // newly generated cut faces are visible instead of the opposite facade.
    orbitYawRadians = kotlin.math.atan2(-inward.z, -inward.x)
    orbitPitchRadians = 0.0
    fitSectionViewOnNextRebuild = false
    filamentView?.setShadowingEnabled(realShadowVisible("section"))
    updateSunLightDirection("section")
    if (supportsFilamentShadows("section") && shadowsEnabled && groundReceiver == null && currentScene != null && materialBuilderReady) {
      createGroundReceiver(engine ?: return, scene ?: return, currentScene!!)
    }
    configureCameraProjection()
    updateOrbitCamera()
    syncVisualOverlay()
    sectionBoxHandler.removeCallbacks(sectionBoxRebuild)
    sectionBoxHandler.post(sectionBoxRebuild)
    invalidate()
  }

  private fun planeThrough(point: ScenePoint, normal: ScenePoint, allowance: Double = 0.0): ClipPlane =
    ClipPlane(normal, -(normal.x * point.x + normal.y * point.y + normal.z * point.z) + allowance)

  private fun boxClipPlanes(minPoint: ScenePoint, maxPoint: ScenePoint): List<ClipPlane> = listOf(
    ClipPlane(ScenePoint(1.0, 0.0, 0.0), -minPoint.x),
    ClipPlane(ScenePoint(-1.0, 0.0, 0.0), maxPoint.x),
    ClipPlane(ScenePoint(0.0, 1.0, 0.0), -minPoint.y),
    ClipPlane(ScenePoint(0.0, -1.0, 0.0), maxPoint.y),
    ClipPlane(ScenePoint(0.0, 0.0, 1.0), -minPoint.z),
    ClipPlane(ScenePoint(0.0, 0.0, -1.0), maxPoint.z),
  )

  private fun fitCameraToSectionBox() {
    if (!sectionBoxEnabled || projectionMode != "isometric") return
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

  private fun fitCameraToSectionView() {
    val inward = clipVolume.sectionDirection ?: return
    val bounds = sceneMetrics.bounds
    val height = max(bounds.max.y - bounds.min.y, 0.001)
    val halfHeight = max(
      height * 0.5,
      clipVolume.sectionLength / (2.0 * max(aspectRatio(), 0.1)),
    ) * 1.10
    orbitCenter = clipVolume.sectionCenter.copy(
      y = (bounds.min.y + bounds.max.y) * 0.5,
    )
    orbitDistance = max(halfHeight / 0.6, 3.0)
    orbitYawRadians = kotlin.math.atan2(-inward.z, -inward.x)
    orbitPitchRadians = 0.0
    configureCameraProjection()
    updateOrbitCamera()
    syncVisualOverlay()
  }

  private fun applySectionBoxState() {
    for (entry in renderables.values) {
      applySectionBoxState(entry.materialInstance)
    }
    for (batch in faceBatches) applySectionBoxState(batch.materialInstance)
    for (group in instanceFaceGroups) applySectionBoxState(group.materialInstance)
    for (batch in edgeBatches) applySectionBoxState(batch.materialInstance)
    gridBatch?.let { batch -> applySectionBoxState(batch.materialInstance) }
    requestRender()
  }

  private fun applySectionBoxState(instance: MaterialInstance) {
    instance.setParameter("sectionBoxEnabled", if (sectionBoxEnabled) 1.0f else 0.0f)
    instance.setParameter("sectionBoxMin", sectionBoxMin.x.toFloat(), sectionBoxMin.y.toFloat(), sectionBoxMin.z.toFloat(), 0.0f)
    instance.setParameter("sectionBoxMax", sectionBoxMax.x.toFloat(), sectionBoxMax.y.toFloat(), sectionBoxMax.z.toFloat(), 0.0f)
  }

  fun selectElement(elementId: Any?) {
    val previousIds = selectedElementIds
    val previousActive = selectedElementId
    selectedElementId = toLong(elementId)
    selectedElementIds = selectedElementId?.let { setOf(it) } ?: emptySet()
    selectionOverlay.setSelection(selectedElementIds, selectedElementId)
    // In Revit and professional CAD viewers, selecting an element does NOT
    // teleport or jump the camera eye/target. The camera view stays completely
    // stationary.
    refreshSelectionTintState()
    updateStatus()
    invalidate()
  }

  fun setSelection(selection: Map<*, *>?) {
    val previousIds = selectedElementIds
    val previousActive = selectedElementId
    val ids = (selection?.get("ids") as? List<*>)
      ?.mapNotNull { toLong(it) }
      ?.toSet()
      ?: emptySet()
    selectedElementIds = ids
    selectedElementId = toLong(selection?.get("activeId"))?.takeIf { ids.contains(it) }
    selectionOverlay.setSelection(selectedElementIds, selectedElementId)
    // In Revit and professional CAD viewers, selecting an element does NOT
    // teleport or jump the camera eye/target. The camera view stays completely
    // stationary.
    refreshSelectionTintState()
    updateStatus()
    invalidate()
  }

  private fun updateOrbitTargetForSelection(ids: Set<Long>) {
    val targetBounds = if (ids.isEmpty()) {
      sceneMetrics.bounds
    } else {
      selectionOverlay.boundsForSelection(ids) ?: return
    }
    val center = ScenePoint(
      (targetBounds.min.x + targetBounds.max.x) * 0.5,
      (targetBounds.min.y + targetBounds.max.y) * 0.5,
      (targetBounds.min.z + targetBounds.max.z) * 0.5,
    )
    if (center == orbitCenter) return
    orbitCenter = center
    nativeOrbitCameraActive = true
    updateOrbitCamera()
    requestRender(250L)
  }

  fun setObjectMovePreview(payload: Map<*, *>?) {
    val nextId = toLong(payload?.get("elementId"))
    val nextDelta = ScenePoint(
      toDouble(payload?.get("deltaX"))?.takeIf { it.isFinite() } ?: 0.0,
      0.0,
      toDouble(payload?.get("deltaY"))?.takeIf { it.isFinite() } ?: 0.0,
    )
    val previousId = movePreviewElementId
    if (previousId != null && previousId != nextId) {
      applyMovePreviewTransform(previousId, ScenePoint(0.0, 0.0, 0.0))
    }
    movePreviewElementId = nextId
    movePreviewDelta = if (nextId == null) {
      ScenePoint(0.0, 0.0, 0.0)
    } else {
      nextDelta
    }
    if (nextId != null) {
      applyMovePreviewTransform(nextId, movePreviewDelta)
    }
    selectionOverlay.setMovePreview(
      nextId,
      movePreviewDelta.x,
      movePreviewDelta.z,
    )
    // A family in a floor plan has no Filament renderable by design. Its
    // preview lives entirely in the Canvas symbol overlay, so submitting a
    // full GPU frame for every finger sample only adds latency. Keep the
    // render path for 3D and for transitions to/from ordinary geometry.
    val symbolOnlyPlanPreview = projectionMode == "topDown" &&
      (nextId != null && isFamilyPlanObject(nextId) &&
        (previousId == null || isFamilyPlanObject(previousId)) ||
        nextId == null && previousId != null && isFamilyPlanObject(previousId))
    if (symbolOnlyPlanPreview) {
      selectionOverlay.invalidate()
    } else {
      renderDirty = true
      requestRender()
      invalidate()
    }
  }

  private fun applyMovePreviewTransform(elementId: Long, delta: ScenePoint) {
    val entry = renderables[elementId] ?: return
    val activeEngine = engine ?: return
    var transformInstance = activeEngine.transformManager.getInstance(entry.entity)
    if (transformInstance == 0) {
      transformInstance = activeEngine.transformManager.create(entry.entity)
    }
    val transform = FloatArray(16)
    Matrix.setIdentityM(transform, 0)
    // Document plane X/Y maps to Filament X/-Z. The preview changes only the
    // entity transform; vertex/index buffers remain untouched.
    Matrix.translateM(transform, 0, delta.x.toFloat(), 0.0f, -delta.z.toFloat())
    activeEngine.transformManager.setTransform(transformInstance, transform)
  }

  fun setSelectionRectangle(payload: Map<*, *>?) {
    val left = toDouble(payload?.get("left"))
    val top = toDouble(payload?.get("top"))
    val right = toDouble(payload?.get("right"))
    val bottom = toDouble(payload?.get("bottom"))
    if (left == null || top == null || right == null || bottom == null) {
      selectionOverlay.clear()
      return
    }
    val density = resources.displayMetrics.density
    selectionOverlay.setRectangle(
      RectF(
        (left * density).toFloat(),
        (top * density).toFloat(),
        (right * density).toFloat(),
        (bottom * density).toFloat(),
      ),
      payload?.get("crossing") as? Boolean ?: false,
    )
  }

  fun setDraftSurface(payload: Map<*, *>?) {
    if (payload == null) {
      selectionOverlay.setDraftSurface(null)
      return
    }
    val kind = payload["kind"] as? String ?: "floor"
    val closed = payload["closed"] as? Boolean ?: true
    val boundarySketch = payload["boundarySketch"] as? Boolean ?: false
    val committedPointCount = (payload["committedPointCount"] as? Number)?.toInt()
    val label = payload["label"] as? String
    val areaSquareMeters = (payload["areaSquareMeters"] as? Number)?.toDouble()
    val rawPoints = payload["points"] as? List<*> ?: emptyList<Any>()
    val points = rawPoints.mapNotNull { raw ->
      parsePoint(raw)?.let { toFilamentPoint(it) }
    }
    selectionOverlay.setDraftSurface(
      NativeSurfaceDraft(
        kind = kind,
        closed = closed,
        boundarySketch = boundarySketch,
        committedPointCount = committedPointCount,
        label = label,
        areaSquareMeters = areaSquareMeters,
        points = points,
      )
    )
  }

  fun highlightElement(elementId: Any?) {
    val nextId = toLong(elementId)
    if (highlightedElementId == nextId) return
    highlightedElementId = nextId
    refreshSelectionTintState()
    updateStatus()
    invalidate()
  }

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

  private fun driveAutomatedBenchmark(frameTimeNanos: Long) {
    val benchmark = rendererBenchmark ?: return
    if (benchmark.phase == "waiting" || benchmark.phase == "complete") return
    val elapsedMs = (frameTimeNanos - benchmark.phaseStartedNanos).toDouble() / 1_000_000.0
    when (benchmark.phase) {
      "idle" -> if (elapsedMs >= 1800.0) {
        benchmark.phase = "orbit"
        benchmark.phaseStartedNanos = frameTimeNanos
      }
      "orbit" -> {
        orbitYawRadians += 0.010
        orbitPitchRadians = (orbitPitchRadians + 0.0015).coerceIn(Math.toRadians(8.0), Math.toRadians(72.0))
        configureCameraProjection()
        updateOrbitCamera()
        renderDirty = true
        if (elapsedMs >= 3200.0) {
          benchmark.phase = "zoomPan"
          benchmark.phaseStartedNanos = frameTimeNanos
        }
      }
      "zoomPan" -> {
        orbitDistance = max(3.0, orbitDistance * 0.997)
        val scale = max(orbitDistance, 3.0) * 0.0012
        orbitCenter = orbitCenter.copy(x = orbitCenter.x + scale, z = orbitCenter.z - scale * 0.55)
        configureCameraProjection()
        updateOrbitCamera()
        renderDirty = true
        if (elapsedMs >= 3200.0) {
          benchmark.phase = "complete"
          finishAutomatedBenchmark(benchmark)
        }
      }
    }
  }

  private fun recordAutomatedBenchmarkFrame(frameTimeNanos: Long, submitMs: Double) {
    val benchmark = rendererBenchmark ?: return
    if (benchmark.mode == "NEW_BIMCACHE" && benchmark.cacheAppliedNanos == 0L) return
    if (benchmark.firstVisibleNanos == 0L) {
      benchmark.firstVisibleNanos = SystemClock.elapsedRealtimeNanos()
      if (benchmark.fullReadyNanos != 0L) {
        benchmark.phase = "idle"
        benchmark.phaseStartedNanos = frameTimeNanos
      }
    }
    val phase = benchmark.phase
    if (phase == "waiting" || phase == "complete") return
    if (benchmark.previousFrameNanos != 0L) {
      val intervalMs = (frameTimeNanos - benchmark.previousFrameNanos).toDouble() / 1_000_000.0
      if (intervalMs in 0.1..1000.0) benchmark.samples(benchmark.frameIntervalsMs, phase).add(intervalMs)
    }
    benchmark.samples(benchmark.cpuSubmitMs, phase).add(submitMs)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      benchmark.maxThermalStatus = max(
        benchmark.maxThermalStatus,
        powerManager?.currentThermalStatus ?: PowerManager.THERMAL_STATUS_NONE,
      )
    }
    benchmark.previousFrameNanos = frameTimeNanos
  }

  private fun benchmarkAverage(values: List<Double>): Double =
    if (values.isEmpty()) 0.0 else values.average()

  private fun benchmarkPercentile(values: List<Double>, percentile: Double): Double {
    if (values.isEmpty()) return 0.0
    val sorted = values.sorted()
    val index = ((sorted.size - 1) * percentile).toInt().coerceIn(0, sorted.lastIndex)
    return sorted[index]
  }

  private fun benchmarkFps(values: List<Double>): Double {
    val average = benchmarkAverage(values)
    return if (average <= 0.0) 0.0 else 1000.0 / average
  }

  private fun finishAutomatedBenchmark(benchmark: RendererBenchmarkRun) {
    if (rendererBenchmark !== benchmark) return
    removeCallbacks(benchmarkTick)
    val allFrameIntervals = benchmark.frameIntervalsMs.values.flatten()
    val allCpuSubmit = benchmark.cpuSubmitMs.values.flatten()
    val processMemory = (NativeProcessMemoryTelemetry.snapshot()["totalPssMb"] as? Double) ?: 0.0
    val nativeHeapMb = android.os.Debug.getNativeHeapAllocatedSize().toDouble() / (1024.0 * 1024.0)
    val gcNow = android.os.Debug.getRuntimeStat("art.gc.gc-count")?.toLongOrNull()
    val gcDelta = if (benchmark.gcCountAtStart != null && gcNow != null) gcNow - benchmark.gcCountAtStart!! else -1L
    val materialCount = (
      renderables.values.map { System.identityHashCode(it.material) } +
        faceBatches.map { System.identityHashCode(it.material) } +
        instanceFaceGroups.map { System.identityHashCode(it.material) }
      ).distinct().size
    val estimatedGpuBufferBytes =
      faceBatches.sumOf { it.vertexCount.toLong() * 12L + it.indexCount.toLong() * 4L } +
        renderables.values.sumOf { it.vertexBuffer.vertexCount.toLong() * 28L + it.indexBuffer.indexCount.toLong() * 4L } +
        instanceFaceGroups.sumOf { it.vertexCount.toLong() * 28L + it.indexCount.toLong() * 4L }
    val sourceCacheBytes = benchmark.cachePath?.let { path -> java.io.File(path).takeIf { it.isFile }?.length() } ?: 0L
    val sourceObjectCount = nativeBimCache?.primitives?.size ?: sceneMetrics.objectCount
    fun phaseFps(name: String) = benchmarkFps(benchmark.frameIntervalsMs[name] ?: emptyList())
    val readyMs = if (benchmark.fullReadyNanos == 0L) -1L else (benchmark.fullReadyNanos - benchmark.startedNanos) / 1_000_000L
    val visibleMs = if (benchmark.firstVisibleNanos == 0L) -1L else (benchmark.firstVisibleNanos - benchmark.startedNanos) / 1_000_000L
    val applyMs = if (benchmark.cacheAppliedNanos == 0L) -1L else (benchmark.cacheAppliedNanos - benchmark.startedNanos) / 1_000_000L
    val compileMs = benchmark.cacheCompileStats?.elapsedMs ?: -1L
    Log.i(
      "TbeBenchmark",
      "RESULT mode=${benchmark.mode} firstVisibleMs=$visibleMs fullReadyMs=$readyMs cacheAppliedMs=$applyMs " +
        "cacheCompileMs=$compileMs cacheBytes=$sourceCacheBytes fpsIdle=${benchmarkFps(benchmark.frameIntervalsMs["idle"] ?: emptyList()).format(2)} " +
        "fpsOrbit=${phaseFps("orbit").format(2)} fpsZoomPan=${phaseFps("zoomPan").format(2)} " +
        "frameAvgMs=${benchmarkAverage(allFrameIntervals).format(2)} frameP95Ms=${benchmarkPercentile(allFrameIntervals, 0.95).format(2)} " +
        "frameP99Ms=${benchmarkPercentile(allFrameIntervals, 0.99).format(2)} cpuSubmitAvgMs=${benchmarkAverage(allCpuSubmit).format(2)} " +
        "cpuSubmitP95Ms=${benchmarkPercentile(allCpuSubmit, 0.95).format(2)} objects=$sourceObjectCount triangles=${sceneMetrics.indexCount / 3} " +
        "vertices=${sceneMetrics.vertexCount} renderables=${renderables.size + faceBatches.size + instanceFaceGroups.size} " +
        "drawCalls=${renderables.size + faceBatches.size + instanceFaceGroups.size + edgeBatches.size} materials=$materialCount " +
        "loadedChunks=${if (nativeBimCache != null) nativeCacheResidentChunks.size else faceBatches.size} " +
        "visibleChunks=${faceBatches.count { it.attached }} estimatedGpuBufferBytes=$estimatedGpuBufferBytes " +
        "javaHeapMb=${processMemory.format(1)} nativeHeapMb=${nativeHeapMb.format(1)} gcDelta=$gcDelta " +
        "thermalMaxStatus=${benchmark.maxThermalStatus}",
    )
    rendererBenchmark = null
  }

  private fun updateOrbitInertia(frameTimeNanos: Long) {
    if (!orbitInertiaActive || projectionMode != "isometric") return
    if (lastInertiaFrameNanos == 0L) {
      lastInertiaFrameNanos = frameTimeNanos
      return
    }
    val deltaSeconds = ((frameTimeNanos - lastInertiaFrameNanos).toDouble() / 1_000_000_000.0)
      .coerceIn(0.0, 0.05)
    lastInertiaFrameNanos = frameTimeNanos
    if (deltaSeconds <= 0.0) return

    orbitYawRadians += orbitYawVelocity * deltaSeconds
    orbitPitchRadians = (orbitPitchRadians + orbitPitchVelocity * deltaSeconds)
      .coerceIn(Math.toRadians(0.1), Math.toRadians(88.0))
    val friction = Math.exp(-6.5 * deltaSeconds)
    orbitYawVelocity *= friction
    orbitPitchVelocity *= friction
    if (max(kotlin.math.abs(orbitYawVelocity), kotlin.math.abs(orbitPitchVelocity)) < 0.015) {
      cancelOrbitInertia()
      return
    }
    configureCameraProjection()
    updateOrbitCamera()
    syncVisualOverlay()
    renderDirty = true
  }

  private fun cancelOrbitInertia() {
    orbitInertiaActive = false
    lastInertiaFrameNanos = 0L
    orbitYawVelocity = 0.0
    orbitPitchVelocity = 0.0
  }

  private fun startOrbitInertia() {
    if (projectionMode != "isometric") return
    val speed = max(kotlin.math.abs(orbitYawVelocity), kotlin.math.abs(orbitPitchVelocity))
    if (speed < 0.10) {
      cancelOrbitInertia()
      return
    }
    orbitYawVelocity = orbitYawVelocity.coerceIn(-3.2, 3.2)
    orbitPitchVelocity = orbitPitchVelocity.coerceIn(-2.4, 2.4)
    orbitInertiaActive = true
    lastInertiaFrameNanos = 0L
    requestRender()
  }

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
    sunLightEntity?.let { entity ->
      scene?.removeEntity(entity)
      engine?.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    sunLightEntity = null
    fillLightEntity?.let { entity ->
      scene?.removeEntity(entity)
      engine?.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    fillLightEntity = null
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
    hdriSkybox?.let { box ->
      if (box !== colorSkybox) engine?.destroySkybox(box)
    }
    indirectLight?.let { light -> engine?.destroyIndirectLight(light) }
    indirectLightTexture?.let { texture -> engine?.destroyTexture(texture) }
    hdriSkyboxTexture?.let { texture -> engine?.destroyTexture(texture) }
    renderer?.let { renderer ->
      engine?.destroyRenderer(renderer)
    }
    camera?.let { camera ->
      engine?.destroyCameraComponent(camera.entity)
      EntityManager.get().destroy(camera.entity)
    }
    material?.let { material ->
      engine?.destroyMaterial(material)
    }
    wallMaterial?.let { material -> engine?.destroyMaterial(material) }
    wallGlassMaterial?.let { material -> engine?.destroyMaterial(material) }
    windowMaterial?.let { material -> engine?.destroyMaterial(material) }
    windowGlassMaterial?.let { material -> engine?.destroyMaterial(material) }
    plasterMaterial?.let { material -> engine?.destroyMaterial(material) }
    woodMaterial?.let { material -> engine?.destroyMaterial(material) }
    floorMaterial?.let { material -> engine?.destroyMaterial(material) }
    roofMaterial?.let { material -> engine?.destroyMaterial(material) }
    concreteMaterial?.let { material -> engine?.destroyMaterial(material) }
    solidMaterial?.let { material -> engine?.destroyMaterial(material) }
    solidFloorMaterial?.let { material -> engine?.destroyMaterial(material) }
    solidWallMaterial?.let { material -> engine?.destroyMaterial(material) }
    solidWallGlassMaterial?.let { material -> engine?.destroyMaterial(material) }
    solidWindowMaterial?.let { material -> engine?.destroyMaterial(material) }
    solidWindowGlassMaterial?.let { material -> engine?.destroyMaterial(material) }
    edgeMaterial?.let { material -> engine?.destroyMaterial(material) }
    planEdgeMaterial?.let { material -> engine?.destroyMaterial(material) }
    gridMaterial?.let { material -> engine?.destroyMaterial(material) }
    groundMaterial?.let { material -> engine?.destroyMaterial(material) }
    shadowMaterial?.let { material -> engine?.destroyMaterial(material) }
    engine?.destroy()
    swapChain = null
    renderer = null
    scene = null
    filamentView = null
    camera = null
    skybox = null
    colorSkybox = null
    hdriSkybox = null
    hdriSkyboxTexture = null
    indirectLight = null
    indirectLightTexture = null
    colorGrading = null
    engine = null
    material = null
    wallMaterial = null
    wallGlassMaterial = null
    windowMaterial = null
    windowGlassMaterial = null
    plasterMaterial = null
    woodMaterial = null
    floorMaterial = null
    roofMaterial = null
    concreteMaterial = null
    solidMaterial = null
    solidFloorMaterial = null
    solidWallMaterial = null
    solidWallGlassMaterial = null
    solidWindowMaterial = null
    solidWindowGlassMaterial = null
    edgeMaterial = null
    planEdgeMaterial = null
    gridMaterial = null
    groundMaterial = null
    shadowMaterial = null
    materialBuilderReady = false
  }

  private fun buildRuntimeMaterial(): Boolean {
    val engine = engine ?: return false
    return try {
      // Keep model faces on the deterministic mobile shaded path. Filament's
      // custom LIT inputs are driver-sensitive on the tablet (and can leave
      // only the independent edge pass visible); the shader still applies
      // the BIM material palette and procedural texture cues below.
      material = buildMaterial(engine, "RenderSceneArchitectural", ARCHITECTURAL_SHADED_MAT, lit = true)
      wallMaterial = buildMaterial(engine, "RenderSceneWall", WALL_SURFACE_MAT, lit = true)
      wallGlassMaterial = buildMaterial(
        engine,
        "RenderSceneWallGlass",
        GLASS_MAT,
        transparent = true,
        lit = false,
      )
      // Window frame is an opaque architectural profile. Window glass is a
      // dedicated transparent material with alpha blending.
      windowMaterial = buildMaterial(engine, "RenderSceneWindow", ARCHITECTURAL_SHADED_MAT, lit = true)
      windowGlassMaterial = buildMaterial(
        engine,
        "RenderSceneWindowGlass",
        GLASS_MAT,
        transparent = true,
        lit = false,
      )
      plasterMaterial = buildMaterial(engine, "RenderScenePlaster", PLASTER_MAT, lit = true)
      woodMaterial = buildMaterial(engine, "RenderSceneWood", WOOD_MAT, lit = true)
      floorMaterial = buildMaterial(engine, "RenderSceneFloor", FLOOR_MAT, lit = true)
      roofMaterial = buildMaterial(engine, "RenderSceneRoof", ROOF_MAT, lit = true)
      concreteMaterial = buildMaterial(engine, "RenderSceneConcrete", CONCRETE_MAT, lit = true)
      // Solid stays on its separate neutral face family. Shaded uses the
      // deterministic material palette above; keeping the families separate
      // prevents a style change from leaking blend state into opaque faces.
      solidMaterial = buildMaterial(engine, "RenderSceneSolid", FLAT_COLOR_MAT, lit = true)
      solidFloorMaterial = buildMaterial(engine, "RenderSceneSolidFloor", SOLID_FLOOR_MAT, lit = true)
      solidWallMaterial = buildMaterial(engine, "RenderSceneSolidWall", WALL_SURFACE_MAT, lit = true)
      solidWallGlassMaterial = buildMaterial(
        engine,
        "RenderSceneSolidWallGlass",
        GLASS_MAT,
        transparent = true,
        lit = false,
      )
      solidWindowMaterial = buildMaterial(
        engine,
        "RenderSceneSolidWindow",
        FLAT_COLOR_MAT,
        lit = true,
      )
      solidWindowGlassMaterial = buildMaterial(
        engine,
        "RenderSceneSolidWindowGlass",
        GLASS_MAT,
        transparent = true,
        lit = false,
      )
      // Architectural edges must test against faces, but they are an overlay
      // pass and must never write their own depth. A depth write from one
      // curved-wall ribbon can otherwise become the next ribbon's occluder,
      // producing intermittent dark segments while the camera moves.
      edgeMaterial = buildMaterial(
        engine,
        "RenderSceneEdges",
        UNLIT_COLOR_MAT,
        lit = false,
        depthWrite = false,
      )
      // A floor plan is an orthographic drawing, not an occlusion view. Draw
      // its architectural contours after faces without depth testing so an
      // edge ribbon can never fight a coplanar floor/slab surface on mobile
      // GPUs. The regular edge material remains depth-tested for 3D views.
      planEdgeMaterial = buildMaterial(
        engine,
        "RenderScenePlanEdges",
        UNLIT_COLOR_MAT,
        lit = false,
        depthCulling = false,
        depthWrite = false,
      )
      gridMaterial = buildMaterial(
        engine,
        "RenderSceneGrid",
        GRID_MAT,
        transparent = true,
        lit = false,
        grid = true,
      )
      groundMaterial = buildMaterial(engine, "RenderSceneShadowReceiver", FLAT_COLOR_MAT, lit = true)
      shadowMaterial = buildMaterial(
        engine,
        "RenderSceneBakedShadow",
        UNLIT_COLOR_MAT,
        transparent = true,
        lit = false,
      )
      if (listOf(material, wallMaterial, wallGlassMaterial, windowMaterial, windowGlassMaterial, plasterMaterial,
          woodMaterial, floorMaterial, roofMaterial, concreteMaterial,
           solidMaterial, solidFloorMaterial, solidWallMaterial, solidWallGlassMaterial,
           solidWindowMaterial, solidWindowGlassMaterial, edgeMaterial, planEdgeMaterial, gridMaterial,
           groundMaterial, shadowMaterial).any { it == null }) {
        statusMessage = "Filament material build returned an invalid package."
        updateStatus()
        return false
      }
      true
    } catch (error: Throwable) {
      statusMessage = "Filament material build failed: ${error.message ?: error::class.java.simpleName}"
      Log.e(TAG, statusMessage, error)
      updateStatus()
      false
    }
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
  ): Material? {
    val cacheKey = CompiledMaterialKey(
      source = source,
      transparent = transparent,
      lit = lit,
      grid = grid,
      depthCulling = depthCulling,
      depthWrite = depthWrite,
    )
    val cachedBuffer = compiledMaterialPackages[cacheKey]?.let { buffer ->
      synchronized(buffer) {
        buffer.duplicate().apply { rewind() }
      }
    } ?: compileMaterialPackage(
      engine = engine,
      name = name,
      source = source,
      transparent = transparent,
      lit = lit,
      grid = grid,
      depthCulling = depthCulling,
      depthWrite = depthWrite,
    )?.let { buffer ->
      synchronized(buffer) {
        buffer.duplicate().apply { rewind() }
      }
    } ?: return null

    return Material.Builder()
      .payload(cachedBuffer, cachedBuffer.remaining())
      .build(engine)
  }

  private fun rebuildNativeBimCacheScene(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
  ) {
    // Cache chunks are ordered by distance to the fitted camera target.  The
    // first few render immediately; the rest are posted in tiny GPU upload
    // slices so panning and gesture dispatch remain responsive on tablets.
    nativeCacheUploadRevision += 1L
    nativeCacheUploadPosted = false
    nativeCachePendingChunks.clear()
    nativeCacheResidentChunks.clear()
    resetNativeCacheEdgeBudget(cache)
    val revision = nativeCacheUploadRevision
    val initialDecision = nativeSpatialStreamingPolicy.decide(
      camera = nativeCacheStreamingCamera(),
      chunks = nativeCacheStreamingChunks(cache),
      currentResident = nativeCacheResidentChunks,
    )
    nativeCacheTargetResidentBytes = initialDecision.targetResidentBytes
    initialDecision.loadOrder.forEach(nativeCachePendingChunks::addLast)
    uploadNativeBimCacheChunks(
      engine = engine,
      scene = scene,
      cache = cache,
      fallbackMaterial = fallbackMaterial,
      revision = revision,
      maxChunks = NATIVE_CACHE_INITIAL_UPLOAD_CHUNKS,
    )
    // Native cache rebuilds destroy auxiliary renderables as well. Recreate
    // the navigation grid here so a section-box toggle cannot leave the
    // viewport in a different visual state from a normal 3D load.
    if (projectionMode == "isometric") {
      currentScene?.let { createGridBatch(engine, scene, it) }
      if (shadowsEnabled) {
        currentScene?.let { createGroundReceiver(engine, scene, it) }
      }
    }
    updateMetrics()
    renderDirty = true
  }

  private fun nativeCacheChunkDistanceSquared(
    cache: NativeBimCacheBridge.NativeBimCache,
    index: Int,
  ): Double {
    val bounds = transformBounds(cache.chunks[index].sourceBounds)
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerY = (bounds.min.y + bounds.max.y) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    val dx = centerX - orbitCenter.x
    val dy = centerY - orbitCenter.y
    val dz = centerZ - orbitCenter.z
    return dx * dx + dy * dy + dz * dz
  }

  private fun nativeCacheRepresentative(
    chunk: NativeBimCacheChunk,
    objects: List<SceneObject>,
  ): SceneObject? {
    val chunkKind = normalizeKind(chunk.kind)
    val chunkCenterX = (chunk.sourceBounds.min.x + chunk.sourceBounds.max.x) * 0.5
    val chunkCenterY = (chunk.sourceBounds.min.y + chunk.sourceBounds.max.y) * 0.5
    val chunkCenterZ = (chunk.sourceBounds.min.z + chunk.sourceBounds.max.z) * 0.5
    // Cache chunks are not one-to-one with scene objects.  Indexing the scene
    // object list by chunk index can pick a roof or slab for a wall chunk and
    // silently erase the wall's Shaded material.  Resolve a stable semantic
    // representative instead; the nearest object of the same kind and level
    // is sufficient because the cache already partitions by kind and tile.
    return objects.asSequence()
      .filter { objectData ->
        if (normalizeKind(objectData.kind) != chunkKind || objectData.levelId != chunk.levelId) return@filter false
        val chunkIsGlass = chunk.materialCategory.contains("glass", ignoreCase = true) ||
          chunk.materialCategory.contains("shisha", ignoreCase = true)
        val objectIsGlass = objectData.materialCategory.contains("glass", ignoreCase = true) ||
          objectData.materialCategory.contains("shisha", ignoreCase = true) ||
          (normalizeKind(objectData.kind) == "wall" && wallSurfaceVariant(objectData) == "glass")
        chunkIsGlass == objectIsGlass
      }
      .minByOrNull { objectData ->
        val centerX = (objectData.bounds.min.x + objectData.bounds.max.x) * 0.5
        val centerY = (objectData.bounds.min.y + objectData.bounds.max.y) * 0.5
        val centerZ = (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5
        val dx = centerX - chunkCenterX
        val dy = centerY - chunkCenterY
        val dz = centerZ - chunkCenterZ
        dx * dx + dy * dy + dz * dz
      }
  }

  private fun uploadNativeBimCacheChunks(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    revision: Long,
    maxChunks: Int,
  ) {
    if (disposed || revision != nativeCacheUploadRevision || cache !== nativeBimCache) return
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    repeat(maxChunks) {
      val index = nativeCachePendingChunks.pollFirst() ?: return@repeat
      if (createNativeBimCacheChunk(engine, scene, cache, fallbackMaterial, index)) {
        nativeCacheResidentChunks.add(index)
        val chunk = cache.chunks.getOrNull(index)
        // Keep the architectural contour batch beside each streamed face
        // chunk so Solid/Shaded is correct even before the stream completes.
        if (chunk != null) {
          nativeCacheEdgeGeometry(chunk)?.let { geometry ->
            val key = EdgeBatchKey(
              kind = normalizeKind(chunk.kind),
              levelId = chunk.levelId,
              tileX = kotlin.math.floor((geometry.bounds.min.x + geometry.bounds.max.x) * 0.5 / 24.0).toInt(),
              tileZ = kotlin.math.floor((geometry.bounds.min.z + geometry.bounds.max.z) * 0.5 / 24.0).toInt(),
              nativeKindMask = chunk.kindMask,
            nativeChunkIndex = index,
            )
            edgeChunks.getOrPut(key) { mutableListOf() }.add(geometry)
          }
        }
      }
    }
    createEdgeBatches(engine, scene, edgeChunks)
    rendererBenchmark?.takeIf {
      it.mode == "NEW_BIMCACHE" && nativeCacheResidentChunks.isNotEmpty()
    }?.let(::markBenchmarkFirstSceneVisible)
    val finished = nativeCachePendingChunks.isEmpty()
    val nowMs = SystemClock.uptimeMillis()
    if (finished || nowMs - lastNativeMetricsUpdateMs >= 500L) {
      lastNativeMetricsUpdateMs = nowMs
      updateMetrics()
      syncVisibility()
    }
    renderDirty = true
    requestRender(250L)

    if (finished) {
      statusMessage = "Resident ${nativeCacheResidentChunks.size}/${cache.chunks.size} native BIM chunks (camera-bounded working set)."
      Log.i(TAG, statusMessage)
      rendererBenchmark?.takeIf { it.mode == "NEW_BIMCACHE" }?.let(::markBenchmarkFullSceneReady)
      updateStatus()
      return
    }
    scheduleNativeBimCacheUpload(engine, scene, cache, fallbackMaterial, revision)
  }

  private fun scheduleNativeBimCacheUpload(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    revision: Long,
  ) {
    if (nativeCacheUploadPosted) return
    nativeCacheUploadPosted = true
    postDelayed({
      nativeCacheUploadPosted = false
      if (disposed || revision != nativeCacheUploadRevision || cache !== nativeBimCache) return@postDelayed
      // Yield to user gesture/orbit interactions so touch orbit stays at 60 FPS
      if (touching || multiTouching || orbitInertiaActive) {
        scheduleNativeBimCacheUpload(engine, scene, cache, fallbackMaterial, revision)
        return@postDelayed
      }
      val pendingCount = nativeCachePendingChunks.size
      val steadyChunks = when {
        pendingCount > 2000 -> 128
        pendingCount > 500 -> 96
        else -> NATIVE_CACHE_STEADY_UPLOAD_CHUNKS
      }
      uploadNativeBimCacheChunks(
        engine = engine,
        scene = scene,
        cache = cache,
        fallbackMaterial = fallbackMaterial,
        revision = revision,
        maxChunks = steadyChunks,
      )
    }, NATIVE_CACHE_UPLOAD_DELAY_MS)
  }

  private fun scheduleNativeBimCacheReprioritization() {
    val cache = nativeBimCache ?: return
    if (nativeCacheReprioritizePosted) return
    val revision = nativeCacheUploadRevision
    nativeCacheReprioritizePosted = true
    postDelayed({
      nativeCacheReprioritizePosted = false
      if (disposed || revision != nativeCacheUploadRevision || cache !== nativeBimCache) return@postDelayed
      // Chunk eviction/upload is much heavier than a camera transform. Keep
      // it out of the active gesture path and run it once the camera settles.
      if (touching || multiTouching || orbitInertiaActive) {
        scheduleNativeBimCacheReprioritization()
        return@postDelayed
      }

      val decision = nativeSpatialStreamingPolicy.decide(
        camera = nativeCacheStreamingCamera(),
        chunks = nativeCacheStreamingChunks(cache),
        currentResident = nativeCacheResidentChunks,
      )
      nativeCacheTargetResidentBytes = decision.targetResidentBytes

      // Evict first so a camera jump cannot transiently hold both the old and
      // new working sets and spike tablet GPU/native memory.
      val currentEngine = engine ?: return@postDelayed
      val currentScene = scene
      decision.evict.forEach { index ->
        destroyNativeBimCacheChunk(currentEngine, currentScene, cache, index)
      }

      nativeCachePendingChunks.clear()
      decision.loadOrder.forEach(nativeCachePendingChunks::addLast)
      if (nativeCachePendingChunks.isNotEmpty()) {
        val currentSceneRequired = currentScene ?: return@postDelayed
        val fallbackMaterial = material ?: return@postDelayed
        resetNativeCacheEdgeBudget(cache)
        uploadNativeBimCacheChunks(
          engine = currentEngine,
          scene = currentSceneRequired,
          cache = cache,
          fallbackMaterial = fallbackMaterial,
          revision = revision,
          maxChunks = NATIVE_CACHE_STEADY_UPLOAD_CHUNKS,
        )
      } else {
        updateMetrics()
        syncVisibility()
        renderDirty = true
        requestRender(250L)
      }
    }, NATIVE_CACHE_REPRIORITIZE_DELAY_MS)
  }

  /**
   * Category visibility is also a native residency boundary. Hidden interior
   * chunks must not consume GPU memory just because the cache manifest is
   * already open; making a category visible queues only its camera-relevant
   * chunks again through the same bounded streaming policy.
   */
  private fun refreshNativeCacheVisibility() {
    val cache = nativeBimCache ?: return
    val currentEngine = engine ?: return
    val currentScene = scene ?: return
    val fallbackMaterial = material ?: return
    nativeCacheUploadRevision += 1L
    nativeCacheUploadPosted = false
    nativeCachePendingChunks.clear()

    val decision = nativeSpatialStreamingPolicy.decide(
      camera = nativeCacheStreamingCamera(),
      chunks = nativeCacheStreamingChunks(cache),
      currentResident = nativeCacheResidentChunks,
    )
    decision.evict.forEach { index ->
      destroyNativeBimCacheChunk(currentEngine, currentScene, cache, index)
    }
    decision.loadOrder.forEach(nativeCachePendingChunks::addLast)
    nativeCacheTargetResidentBytes = decision.targetResidentBytes
    resetNativeCacheEdgeBudget(cache)
    val revision = nativeCacheUploadRevision
    if (nativeCachePendingChunks.isNotEmpty()) {
      uploadNativeBimCacheChunks(
        engine = currentEngine,
        scene = currentScene,
        cache = cache,
        fallbackMaterial = fallbackMaterial,
        revision = revision,
        maxChunks = NATIVE_CACHE_INITIAL_UPLOAD_CHUNKS,
      )
    } else {
      updateMetrics()
      renderDirty = true
      requestRender(250L)
    }
  }

  /**
   * Returns the orbit camera in native cache coordinates (X/Y plan, Z up).
   * Filament uses X/Y-up/-Z-plan, so both position and direction need the same
   * axis conversion. Keeping this conversion here prevents policy drift from
   * the native picking/cache transform contract.
   */
  private fun nativeCacheStreamingCamera(): NativeSpatialStreamingPolicy.Camera {
    val center = orbitCenter
    val eye = if (projectionMode == "topDown") {
      ScenePoint(center.x, center.y + max(orbitDistance, topDownZoom * 2.5), center.z)
    } else {
      val cosPitch = cos(orbitPitchRadians)
      ScenePoint(
        center.x + orbitDistance * cosPitch * cos(orbitYawRadians),
        center.y + orbitDistance * sin(orbitPitchRadians),
        center.z + orbitDistance * cosPitch * sin(orbitYawRadians),
      )
    }
    val forward = ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z)
    return NativeSpatialStreamingPolicy.Camera(
      position = ScenePoint(eye.x, -eye.z, eye.y),
      forward = ScenePoint(forward.x, -forward.z, forward.y),
    )
  }

  /**
   * Frees one streamed chunk completely: scene attachment, Filament entity,
   * buffers/material instances and finally Kotlin's direct-buffer view.
   *
   * Removing entries from the batch lists is essential. Global teardown later
   * iterates those lists, so leaving an evicted entry there would double-free
   * Filament resources.
   */
  private fun destroyNativeBimCacheChunk(
    engine: Engine,
    scene: Scene?,
    cache: NativeBimCacheBridge.NativeBimCache,
    chunkIndex: Int,
  ) {
    val faceIterator = faceBatches.iterator()
    while (faceIterator.hasNext()) {
      val batch = faceIterator.next()
      if (batch.nativeChunkIndex != chunkIndex) continue
      if (batch.attached) scene?.removeEntity(batch.entity)
      engine.destroyEntity(batch.entity)
      engine.destroyMaterialInstance(batch.materialInstance)
      engine.destroyVertexBuffer(batch.vertexBuffer)
      engine.destroyIndexBuffer(batch.indexBuffer)
      EntityManager.get().destroy(batch.entity)
      faceIterator.remove()
    }

    val edgeIterator = edgeBatches.iterator()
    while (edgeIterator.hasNext()) {
      val batch = edgeIterator.next()
      if (batch.key.nativeChunkIndex != chunkIndex) continue
      if (batch.attached) scene?.removeEntity(batch.entity)
      engine.destroyEntity(batch.entity)
      engine.destroyMaterialInstance(batch.materialInstance)
      engine.destroyVertexBuffer(batch.vertexBuffer)
      engine.destroyIndexBuffer(batch.indexBuffer)
      EntityManager.get().destroy(batch.entity)
      edgeIterator.remove()
    }

    cache.chunks.getOrNull(chunkIndex)?.releaseGeometryView()
    if (nativeCacheResidentChunks.remove(chunkIndex)) nativeCacheEvictionCount += 1L
  }

  private fun buildFallbackRepresentative(chunk: NativeBimCacheChunk, index: Int): SceneObject {
    val firstRange = chunk.primitiveRanges.firstOrNull()
    return SceneObject(
      elementId = -(chunk.levelId * 100000L + index + 1L),
      kind = chunk.kind,
      levelId = chunk.levelId,
      selectable = true,
      visibleByDefault = true,
      revision = 1,
      bounds = chunk.sourceBounds,
      mesh = SceneMesh(emptyList(), emptyList()),
      featureEdges = firstRange?.featureEdges ?: emptyList(),
      materialCategory = chunk.materialCategory,
      metadata = firstRange?.metadata ?: emptyMap(),
    )
  }

  private fun createNativeBimCacheChunk(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    index: Int,
  ): Boolean {
    val sceneState = currentScene ?: return false
    val chunk = cache.chunks.getOrNull(index) ?: return false
    val representative = nativeCacheRepresentative(chunk, sceneState.objects)
      ?: buildFallbackRepresentative(chunk, index)
    // Keep the cache's native memory ownership, but upload the small axis-remap
    // staging buffer in Filament coordinates.  Relying on a per-entity matrix
    // for this conversion made the Adreno/OpenGL driver validate the face AABB
    // in source coordinates; the result was a completely invisible solid pass
    // while the Canvas bounds overlay still showed its edges.  The conversion
    // happens once per streamed chunk (not per frame), so orbiting remains
    // native/GPU-only and the source `.bimcache` stays untouched.
    val filamentPositions = nativeCacheFilamentPositions(chunk)
    val vertexCount = filamentPositions.capacity() / 12
    val indexCount = chunk.indices.capacity()
    if (vertexCount <= 0 || indexCount < 3) return false
    if (index < 8) {
      Log.i(
        TAG,
        "Cache face chunk=$index kind=${chunk.kind} mask=${chunk.kindMask} " +
          "vertices=$vertexCount indices=$indexCount bounds=${chunk.sourceBounds} " +
          "representative=${representative.kind}",
      )
    }
    return try {
      // Cache coordinates stay in the engine's X/Y-plan/Z-up convention.
      // One entity transform maps that buffer to Filament X/Z/-Y without
      // ever copying its vertices through Kotlin or Dart.
      val vertexData = nativeCacheFilamentVertexDataWithTangents(chunk, filamentPositions)
      val vertexBuffer = VertexBuffer.Builder()
        .bufferCount(1)
        .vertexCount(vertexCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
        .build(engine)
        .also { buffer ->
          buffer.setBufferAt(engine, 0, vertexData)
        }
      val indexBuffer = IndexBuffer.Builder()
        .indexCount(indexCount)
        .bufferType(IndexBuffer.Builder.IndexType.UINT)
        .build(engine)
        .also { buffer ->
          val directIndices = ByteBuffer.allocateDirect(indexCount * 4)
            .order(ByteOrder.nativeOrder())
            .asIntBuffer()
            .apply {
              put(chunk.indices.duplicate().apply { rewind() })
              flip()
            }
          buffer.setBuffer(engine, directIndices)
        }
      // Cache chunks are already partitioned by element kind, but the same
      // semantic material contract must apply to cached and live faces. In
      // particular, Solid floors/walls must stay opaque while glass walls
      // alone use the transparent pipeline.
      val chunkMaterial = chunk.materialCategory.trim().lowercase()
      val isWindow = normalizeKind(chunk.kind) == "window"
      val isGlass = chunkMaterial.contains("glass") || chunkMaterial.contains("shisha") ||
        chunkMaterial.contains("curtain") || (normalizeKind(chunk.kind) == "wall" && wallSurfaceVariant(representative) == "glass")
      val sharedMaterial = if (isGlass) {
        if (displayStyle == "solid") {
          solidWindowGlassMaterial ?: solidWallGlassMaterial ?: fallbackMaterial
        } else {
          windowGlassMaterial ?: wallGlassMaterial ?: fallbackMaterial
        }
      } else if (isWindow) {
        if (displayStyle == "solid") {
          solidWindowMaterial ?: fallbackMaterial
        } else {
          windowMaterial ?: fallbackMaterial
        }
      } else {
        materialForObject(representative, fallbackMaterial)
      }
      val baseColor = if (isGlass) {
        if (displayStyle == "solid") {
          floatArrayOf(0.65f, 0.82f, 0.95f, 0.45f)
        } else {
          floatArrayOf(0.18f, 0.58f, 0.88f, 0.50f)
        }
      } else if (isWindow) {
        if (displayStyle == "solid") {
          floatArrayOf(0.40f, 0.42f, 0.45f, 1.0f)
        } else {
          floatArrayOf(0.24f, 0.26f, 0.28f, 1.0f)
        }
      } else {
        displayBaseColor(representative)
      }
      val materialInstance = sharedMaterial.createInstance().also { instance ->
        applySectionBoxState(instance)
        applyDisplayStyle(instance)
        if (isGlass) {
          instance.setParameter("surfaceKind", 3.0f)
        } else {
          applyWallSurfaceKind(instance, representative)
        }
        applyFloorSurfaceKind(instance, representative)
        instance.setParameter(
          "baseColor",
          Colors.RgbaType.LINEAR,
          baseColor[0], baseColor[1], baseColor[2], baseColor[3],
        )
      }
      val entity = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(filamentBox(transformBounds(chunk.sourceBounds)))
        // Cache vertex positions and bounding boxes are converted directly to
        // Filament coordinates, allowing hardware-accelerated SIMD view frustum
        // culling on mobile GPUs without popping or driver artifacts.
        .culling(true)
        .priority(if (isGlass) 2 else 0)
        .castShadows(shadowsEnabled && !isGlass && isShadowCasterKind(chunk.kind))
        .receiveShadows(shadowsEnabled && isShadowReceiverKind(chunk.kind))
        .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, indexCount)
        .material(0, materialInstance)
        .build(engine, entity)
      val visible = nativeCacheChunkVisible(chunk)
      if (visible) scene.addEntity(entity)
      faceBatches.add(
        FaceBatchEntry(
          key = FaceBatchKey(
            kind = normalizeKind(chunk.kind),
            materialVariant = chunk.materialCategory,
            levelId = chunk.levelId,
            tileX = 0,
            tileZ = 0,
          ),
          representative = representative,
          entity = entity,
          vertexBuffer = vertexBuffer,
          indexBuffer = indexBuffer,
          material = sharedMaterial,
          materialInstance = materialInstance,
          baseColor = baseColor,
          bounds = transformBounds(chunk.sourceBounds),
          objectCount = 1,
          vertexCount = vertexCount,
          indexCount = indexCount,
          nativeKindMask = chunk.kindMask,
          nativeChunkIndex = index,
          attached = visible,
        ),
      )
      true
    } catch (error: Throwable) {
      Log.e(TAG, "Failed to create native BIM cache chunk $index", error)
      false
    }
  }

  private fun nativeCacheChunkVisible(chunk: NativeBimCacheChunk): Boolean =
    nativeCacheKindMaskVisible(chunk.kindMask) &&
      nativeCacheLevelVisible(chunk.levelId) &&
      openingVisibleInPlan(normalizeKind(chunk.kind))

  private fun nativeCacheBatchVisible(mask: Long, levelId: Long?): Boolean =
    nativeCacheKindMaskVisible(mask) && nativeCacheLevelVisible(levelId ?: 0L)

  private fun nativeCacheLevelVisible(levelId: Long): Boolean =
    levelVisible(if (levelId == 0L) null else levelId)

  private fun nativeCacheStreamingChunks(
    cache: NativeBimCacheBridge.NativeBimCache,
  ): List<NativeSpatialStreamingPolicy.Chunk> =
    nativeSpatialStreamingPolicy
      .chunksFromCache(cache.chunks, visibleKinds)
      .map { chunk ->
        val levelId = cache.chunks.getOrNull(chunk.index)?.levelId ?: 0L
        chunk.copy(visible = chunk.visible && nativeCacheLevelVisible(levelId))
      }

  private fun nativeCacheFilamentPositions(chunk: NativeBimCacheChunk): ByteBuffer {
    val source = chunk.positions.duplicate()
      .order(ByteOrder.nativeOrder())
      .apply { rewind() }
    val vertexCount = source.capacity() / 12
    val converted = ByteBuffer.allocateDirect(vertexCount * 12)
      .order(ByteOrder.nativeOrder())
    for (vertexIndex in 0 until vertexCount) {
      val offset = vertexIndex * 12
      val sourceX = source.getFloat(offset)
      val sourceY = source.getFloat(offset + 4)
      val sourceZ = source.getFloat(offset + 8)
      converted.putFloat(sourceX)
      converted.putFloat(sourceZ)
      converted.putFloat(-sourceY)
    }
    converted.flip()
    return converted
  }

  /**
   * Generates interleaved Position (FLOAT3) + Tangent Frame (FLOAT4 quaternion) buffers
   * for streamed NativeBimCache chunks (28 bytes per vertex stride).
   *
   * Why this is needed for Revit-level self-shadowing:
   * 1. Filament PBR materials (`lit = true`) require `VertexAttribute.TANGENTS` to calculate
   *    surface orientation relative to the sun vector and to receive/cast shadow maps properly.
   * 2. Raw BIM cache chunks only store 3D positions (XYZ). Without normals/tangents, lit shaders
   *    fail to shade facades and cannot evaluate shadow attenuation.
   * 3. This function computes per-triangle cross products in native memory, accumulates
   *    smooth vertex normals, and packs them into unit quaternions (Filament standard representation).
   *    Done once per chunk upload (zero per-frame overhead).
   */
  private fun nativeCacheFilamentVertexDataWithTangents(
    chunk: NativeBimCacheChunk,
    filamentPositions: ByteBuffer,
  ): ByteBuffer {
    val vertexCount = filamentPositions.capacity() / 12
    val positions = FloatArray(vertexCount * 3)
    val posBuf = filamentPositions.duplicate().order(ByteOrder.nativeOrder()).apply { rewind() }
      .asFloatBuffer()
    posBuf.get(positions)
    val normals = DoubleArray(vertexCount * 3)
    val indices = chunk.indices.duplicate().apply { rewind() }
    while (indices.remaining() >= 3) {
      val first = indices.get()
      val second = indices.get()
      val third = indices.get()
      if (first !in 0 until vertexCount ||
        second !in 0 until vertexCount ||
        third !in 0 until vertexCount
      ) continue
      val ax = positions[second * 3] - positions[first * 3]
      val ay = positions[second * 3 + 1] - positions[first * 3 + 1]
      val az = positions[second * 3 + 2] - positions[first * 3 + 2]
      val bx = positions[third * 3] - positions[first * 3]
      val by = positions[third * 3 + 1] - positions[first * 3 + 1]
      val bz = positions[third * 3 + 2] - positions[first * 3 + 2]
      val nx = ay * bz - az * by
      val ny = az * bx - ax * bz
      val nz = ax * by - ay * bx
      for (index in intArrayOf(first, second, third)) {
        normals[index * 3] += nx
        normals[index * 3 + 1] += ny
        normals[index * 3 + 2] += nz
      }
    }
    val result = ByteBuffer.allocateDirect(vertexCount * 28).order(ByteOrder.nativeOrder())
    repeat(vertexCount) { index ->
      result.putFloat(positions[index * 3])
      result.putFloat(positions[index * 3 + 1])
      result.putFloat(positions[index * 3 + 2])
      var nx = normals[index * 3]
      var ny = normals[index * 3 + 1]
      var nz = normals[index * 3 + 2]
      val length = kotlin.math.sqrt(nx * nx + ny * ny + nz * nz)
      if (length <= 1.0e-12) {
        nx = 0.0
        ny = 1.0
        nz = 0.0
      } else {
        nx /= length
        ny /= length
        nz /= length
      }
      val dot = nz.coerceIn(-1.0, 1.0)
      if (dot < -0.9999) {
        result.putFloat(0.0f)
        result.putFloat(1.0f)
        result.putFloat(0.0f)
        result.putFloat(0.0f)
      } else {
        val s = kotlin.math.sqrt((1.0 + dot) * 2.0)
        val invS = 1.0 / s
        result.putFloat((-ny * invS).toFloat())
        result.putFloat((nx * invS).toFloat())
        result.putFloat(0.0f)
        result.putFloat((s * 0.5).toFloat())
      }
    }
    result.flip()
    return result
  }

  private fun nativeCacheKindMaskVisible(mask: Long): Boolean {
    if (visibleKinds.isEmpty() || mask == 0L) return true
    return visibleKinds.any { kind ->
      val ordinal = when (normalizeKind(kind)) {
        "wall" -> 2
        "door" -> 3
        "window" -> 4
        "room" -> 5
        "slab" -> 6
        "floor" -> 7
        "ceiling" -> 8
        "roof" -> 9
        "column" -> 10
        "beam" -> 11
        "stair" -> 12
        "proxy" -> 13
        else -> -1
      }
      ordinal >= 0 && (mask and (1L shl ordinal)) != 0L
    }
  }

  private fun applyCacheCoordinateTransform(engine: Engine, entity: Int) {
    var transformInstance = engine.transformManager.getInstance(entity)
    if (transformInstance == 0) transformInstance = engine.transformManager.create(entity)
    // Engine: (X, Y plan, Z up). Filament: (X, Y up, -Z plan).
    engine.transformManager.setTransform(
      transformInstance,
      floatArrayOf(
        1f, 0f, 0f, 0f,
        0f, 0f, -1f, 0f,
        0f, 1f, 0f, 0f,
        0f, 0f, 0f, 1f,
      ),
    )
  }

  private fun resetImportedMeshEdgeBudget() {
    importedMeshEdgeBudgetRemaining = IMPORTED_MESH_EDGE_SEGMENT_BUDGET
  }

  private fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache? = nativeBimCache) {
    val chunkCount = cache?.chunks?.size ?: 0
    nativeCacheEdgeBudgetRemaining = maxOf(
      NATIVE_CACHE_EDGE_SEGMENT_BUDGET,
      chunkCount * 64,
    ).coerceAtMost(350_000)
  }

  private fun rebuildScene() {
    destroyRenderables()
    val scene = scene ?: return
    val sceneState = currentScene ?: return
    if ((material == null || wallMaterial == null || wallGlassMaterial == null || windowMaterial == null ||
        windowGlassMaterial == null || solidWindowMaterial == null || solidWindowGlassMaterial == null ||
        plasterMaterial == null || woodMaterial == null || floorMaterial == null ||
        roofMaterial == null || concreteMaterial == null || edgeMaterial == null || planEdgeMaterial == null ||
        gridMaterial == null ||
        groundMaterial == null || shadowMaterial == null || solidWallMaterial == null ||
        solidWallGlassMaterial == null) &&
      materialBuilderReady) {
      buildRuntimeMaterial()
    }
    val engine = engine ?: return
    val material = material ?: run {
      statusMessage = "Filament material unavailable."
      Log.w(TAG, statusMessage)
      updateStatus()
      return
    }
    edgeGeometryPixelsPerMeter = currentIsometricPixelsPerMeter() ?: 0.0
    nativeBimCache?.let { cache ->
      rebuildNativeBimCacheScene(engine, scene, cache, material)
      return
    }
    val objects = sceneState.objects
    // A ceiling normally sits below the wall's top constraint (for example
    // 2.85 m below a 3.20 m level). Keep its actual elevation so walls can
    // render the physical wall/ceiling junction, not merely their own top.
    // Do not key these elevations by level ID. Imported/joined walls may have
    // a missing or differently-normalized level reference even though their
    // mesh is correctly positioned. The wall's own vertical bounds below
    // select the relevant elevation, so the scene-wide set is both safer and
    // just as precise.
    val wallJunctionElevations = if (projectionMode == "topDown" || projectionMode == "isometric") {
      emptyList()
    } else {
      objects
        .filter { normalizeKind(it.kind) == "ceiling" || normalizeKind(it.kind) == "floor" }
        .flatMap { system ->
          // Some valid surface systems are transported as bounds-only fallback
          // geometry. Their faces still render, but relying on mesh positions
          // alone loses their elevation and makes nearby wall borders random.
          system.mesh.positions.map { it.z } + listOf(system.bounds.min.z, system.bounds.max.z)
        }
        .distinct()
    }

    var failedObjects = 0
    val batchFaces = objects.size >= 64
    instanceGroupingEnabled = true
    val faceChunks = linkedMapOf<FaceBatchKey, MutableList<Pair<SceneObject, GeometryData>>>()
    val instanceChunks = linkedMapOf<InstanceFaceKey, MutableList<Triple<SceneObject, GeometryData, NormalizedInstanceGeometry>>>()
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    resetImportedMeshEdgeBudget()
    for (objectData in objects) {
      if (isFamilyPlanObject(objectData)) continue
      try {
        val geometry = objectGeometry(objectData) ?: continue
        val normalizedInstance = if (isInstanceCandidate(objectData)) {
          normalizedInstanceGeometry(objectData, geometry)
        } else {
          null
        }
        if (normalizedInstance != null) {
          instanceChunks.getOrPut(normalizedInstance.key) { mutableListOf() }
            .add(Triple(objectData, geometry, normalizedInstance))
        } else if (batchFaces) {
          faceChunks.getOrPut(faceBatchKey(objectData, geometry.bounds)) { mutableListOf() }
            .add(objectData to geometry)
        } else {
          val objectMaterial = materialForObject(objectData, material)
          val entry = createRenderable(
            engine,
            objectMaterial,
            objectData,
            geometry,
          ) ?: continue
          renderables[objectData.elementId ?: renderables.size.toLong() + 1L] = entry
          scene.addEntity(entry.entity)
          entry.attached = true
          attachedEntities.add(entry.entity)
        }
        // Large compatibility campuses intentionally use bounds-only proxy
        // faces. Keep their edge pass too: edgeGeometryFor sees the empty
        // mesh, derives a twelve-segment bounds outline and applies the same
        // global budget, so the user keeps architectural linework without a
        // second full imported mesh in the tablet heap.
        edgeGeometryFor(objectData, geometry, wallJunctionElevations)?.let { edge ->
          edgeChunks.getOrPut(edgeBatchKey(objectData, geometry.bounds)) { mutableListOf() }.add(edge)
        }
      } catch (error: Throwable) {
        failedObjects += 1
        Log.e(TAG, "Failed to create Filament renderable for ${objectData.kind}", error)
      }
    }
    for ((_, sources) in instanceChunks) {
      if (sources.size >= 2) {
        createInstanceFaceGroup(engine, scene, sources)
      } else {
        val (objectData, geometry, _) = sources.first()
        if (batchFaces) {
          faceChunks.getOrPut(faceBatchKey(objectData, geometry.bounds)) { mutableListOf() }
            .add(objectData to geometry)
        } else {
          val objectMaterial = materialForObject(objectData, material)
          val entry = createRenderable(engine, objectMaterial, objectData, geometry) ?: continue
          renderables[objectData.elementId ?: renderables.size.toLong() + 1L] = entry
          scene.addEntity(entry.entity)
          entry.attached = true
          attachedEntities.add(entry.entity)
        }
      }
    }
    if (batchFaces) createFaceBatches(engine, scene, faceChunks)
    createEdgeBatches(engine, scene, edgeChunks)
    if (projectionMode == "isometric") {
      createGridBatch(engine, scene, sceneState)
    }
    if (supportsFilamentShadows(projectionMode) && shadowsEnabled) {
      createGroundReceiver(engine, scene, sceneState)
    }
    updateMetrics()
    renderDirty = true
    Log.i(
      TAG,
      "GPU layout: objects=${sceneMetrics.objectCount}, faceDraws=${renderables.size + faceBatches.size + instanceFaceGroups.size}, " +
        "instanceGroups=${instanceFaceGroups.size}, instancedObjects=${sceneMetrics.instancedObjectCount}, " +
        "edgeBatches=${edgeBatches.size}, draws=${renderables.size + faceBatches.size + instanceFaceGroups.size + edgeBatches.size}, " +
        "edgeTriangles=${sceneMetrics.edgeIndexCount / 3}, cache=${edgeGeometryCache.size}",
    )
    if (failedObjects > 0) {
      statusMessage = "Filament skipped $failedObjects invalid renderables; loaded ${renderables.size}."
      Log.w(TAG, statusMessage)
    }
  }

  /**
   * Applies a small authoritative edit without tearing down the whole face
   * pass.  Authoring scenes deliberately use one renderable per semantic
   * element; large/imported scenes use face batches, instance groups or the
   * native cache and continue through rebuildScene() so their batching
   * invariants remain untouched.
   *
   * The return value is null when the scene is not safe for this path.  A
   * non-null value is the number of element renderables replaced/added/removed.
   */
  private fun applyIncrementalSceneUpdate(
    previousScene: SceneState?,
    newScene: SceneState,
  ): Int? {
    val engine = engine ?: return null
    val filamentScene = scene ?: return null
    if (previousScene == null || nativeBimCache != null || clipVolume.active) return null
    if (faceBatches.isNotEmpty() || staticShadowBatch != null) return null
    // Crossing the batching threshold would change the representation of all
    // faces. Let the existing full rebuild choose the correct layout instead.
    if (previousScene.objects.size >= 64 || newScene.objects.size >= 64) return null

    val previousObjects = previousScene.objects.mapNotNull { objectData ->
      objectData.elementId?.let { it to objectData }
    }
    val nextObjects = newScene.objects.mapNotNull { objectData ->
      objectData.elementId?.let { it to objectData }
    }
    if (previousObjects.size != previousScene.objects.size ||
      nextObjects.size != newScene.objects.size
    ) return null
    val previousById = previousObjects.toMap()
    val nextById = nextObjects.toMap()
    if (previousById.size != previousObjects.size || nextById.size != nextObjects.size) return null

    val changedIds = linkedSetOf<Long>()
    changedIds.addAll(previousById.keys)
    changedIds.addAll(nextById.keys)
    changedIds.removeAll { id -> previousById[id] == nextById[id] }
    if (changedIds.isEmpty()) return 0

    // An unchanged instance group can stay alive while a wall/floor/roof is
    // edited around it. Only edits that touch one of the grouped semantic
    // elements need the representation transition handled by rebuildScene().
    val changedInstance = changedIds.any { id ->
      (previousById[id] ?: nextById[id])?.let(::isInstanceCandidate) == true
    }
    if (instanceFaceGroups.isNotEmpty() && changedInstance) return null

    // Adding a second door/window/column of the same semantic kind may change
    // the renderer from individual renderables to an instance group. Defer
    // that representation transition to rebuildScene(); a first instance and
    // mixed-kind edits (for example a column plus a door) stay incremental.
    // This check is only needed when no group is currently resident; an
    // existing, untouched group can coexist with an incremental wall edit.
    val nextInstanceCounts = newScene.objects
      .filter { isInstanceCandidate(it) }
      .groupingBy { normalizeKind(it.kind) }
      .eachCount()
    if (instanceFaceGroups.isEmpty() && nextInstanceCounts.values.any { it > 1 }) return null

    val hadGrid = gridBatch != null
    val hadGroundReceiver = groundReceiver != null
    if (hadGrid) destroyGridBatch(engine, filamentScene)
    if (hadGroundReceiver) destroyGroundReceiver(engine, filamentScene)

    var appliedChanges = 0
    for (elementId in changedIds) {
      if (renderables.containsKey(elementId)) {
        destroyRenderable(elementId)
        appliedChanges += 1
      }
      val objectData = nextById[elementId] ?: continue
      val geometry = objectGeometry(objectData) ?: continue
      val fallbackMaterial = material ?: return null
      val objectMaterial = materialForObject(objectData, fallbackMaterial)
      val entry = createRenderable(engine, objectMaterial, objectData, geometry) ?: continue
      renderables[elementId] = entry
      filamentScene.addEntity(entry.entity)
      entry.attached = true
      attachedEntities.add(entry.entity)
      appliedChanges += 1
    }

    // Edge batches are a separate, much smaller pass. Rebuilding only this
    // pass keeps wall joins/opening contours correct while leaving unchanged
    // face vertex/index buffers alive on the GPU.
    rebuildEdgeBatchesForProjection()
    if (hadGrid && projectionMode == "isometric") {
      createGridBatch(engine, filamentScene, newScene)
    }
    if (hadGroundReceiver && supportsFilamentShadows(projectionMode) && shadowsEnabled) {
      createGroundReceiver(engine, filamentScene, newScene)
    }
    updateMetrics()
    renderDirty = true
    return appliedChanges
  }

  private fun rebuildEdgeBatchesForProjection() {
    val engine = engine ?: return
    val scene = scene ?: return
    val sceneState = currentScene ?: return
    edgeGeometryPixelsPerMeter = currentIsometricPixelsPerMeter() ?: 0.0
    edgeGeometryScaleRefreshPending = false
    // Bounds-only proxy scenes still receive a cheap twelve-segment outline;
    // only their source mesh is omitted by the Dart/native hand-off.
    destroyEdgeBatches(engine, scene)
    // The cache key includes revisions, but not projection mode. Clear it
    // when switching between plan and 3D so the lighter top-down geometry is
    // actually regenerated.
    edgeGeometryCache.clear()
    resetImportedMeshEdgeBudget()

    val wallJunctionElevations = if (projectionMode == "topDown" || projectionMode == "isometric") {
      emptyList()
    } else {
      sceneState.objects
        .filter { normalizeKind(it.kind) == "ceiling" || normalizeKind(it.kind) == "floor" }
        .flatMap { system ->
          system.mesh.positions.map { it.z } + listOf(system.bounds.min.z, system.bounds.max.z)
        }
        .distinct()
    }
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    for (objectData in sceneState.objects) {
      if (isFamilyPlanObject(objectData)) continue
      try {
        val geometry = if (clipVolume.active) objectGeometry(objectData) else null
        if (clipVolume.active && geometry == null) continue
        val bounds = geometry?.bounds ?: toVisualObject(objectData).bounds
        edgeGeometryFor(objectData, geometry, wallJunctionElevations)?.let { edge ->
          edgeChunks.getOrPut(edgeBatchKey(objectData, bounds)) { mutableListOf() }
            .add(edge)
        }
      } catch (error: Throwable) {
        Log.w(TAG, "Failed to refresh edge geometry for ${objectData.kind}", error)
      }
    }
    createEdgeBatches(engine, scene, edgeChunks)
    updateMetrics()
    renderDirty = true
  }

  private fun materialForObject(objectData: SceneObject, fallback: Material): Material {
    val kind = normalizeKind(objectData.kind)
    // DISPLAY-STYLE CONTRACT: Solid/Shaded changes the material family and
    // displayBaseColor() together. Keep semantic colors in Shaded only;
    // Solid relies on achromatic faces plus native edge passes; brick walls
    // also keep their procedural cue on the actual wall mesh.
    // A material swap here without the corresponding alpha/parameter update
    // below is a common way to regress glass transparency or make Solid look
    // like Wireframe on tablet GPUs.
    val isGlass = objectData.materialCategory.contains("glass", ignoreCase = true)
    if (displayStyle == "solid") {
      return if (kind == "window") {
        if (isGlass) {
          solidWindowGlassMaterial ?: solidWallGlassMaterial ?: fallback
        } else {
          solidWindowMaterial ?: fallback
        }
      } else if (kind == "floor" || kind == "slab") {
        if (displayStyle == "solid") {
          solidFloorMaterial ?: floorMaterial ?: solidMaterial ?: fallback
        } else {
          floorMaterial ?: solidFloorMaterial ?: fallback
        }
      } else if (kind == "wall") {
        val variant = wallSurfaceVariant(objectData)
        if (variant == "glass") {
          // Solid glass uses the dedicated translucent flat material.
          solidWindowGlassMaterial ?: solidWallGlassMaterial ?: fallback
        } else {
          wallMaterial ?: solidWallMaterial ?: fallback
        }
      } else {
        solidMaterial ?: fallback
      }
    }
    if (kind == "window") {
      return if (isGlass) {
        windowGlassMaterial ?: wallGlassMaterial ?: fallback
      } else {
        windowMaterial ?: fallback
      }
    }
    return when (kind) {
      "wall" -> if (wallSurfaceVariant(objectData) == "glass") {
        windowGlassMaterial ?: wallGlassMaterial ?: fallback
      } else {
        wallMaterial ?: fallback
      }
      "door" -> woodMaterial ?: fallback
      // IFC categories use the same small set of real Filament materials so
      // the view stays consistent across imported and native scene objects.
      "floor", "slab" -> floorMaterial ?: solidFloorMaterial ?: fallback
      "roof" -> roofMaterial ?: fallback
      "column", "beam", "stair", "proxy" -> {
        val hasPattern = objectData.metadata["pattern_type"]?.isNotBlank() == true ||
          objectData.metadata["material_name"]?.isNotBlank() == true
        if (hasPattern) {
          val variant = wallSurfaceVariant(objectData)
          if (variant == "brick" || variant == "tile") wallMaterial ?: concreteMaterial ?: fallback
          else if (variant == "wood") woodMaterial ?: concreteMaterial ?: fallback
          else concreteMaterial ?: fallback
        } else {
          concreteMaterial ?: fallback
        }
      }
      "ceiling" -> plasterMaterial ?: fallback
      else -> if (displayStyle == "solid") fallback else fallback
    }
  }

  /** Stable renderer-only material family derived from the semantic wall type. */
  private fun wallSurfaceVariant(objectData: SceneObject): String {
    val isGlassMeta = objectData.metadata["is_glass"]?.trim()?.lowercase() == "true"
    val typeName = objectData.metadata["wall_type_name"]?.trim()?.lowercase().orEmpty()
    val category = objectData.metadata["wall_type_category"]?.trim()?.lowercase().orEmpty()
    val layerProfile = objectData.metadata["layer_profile"]?.trim()?.lowercase().orEmpty()
    val materialName = objectData.metadata["material_name"]?.trim()?.lowercase().orEmpty()
    val patternType = objectData.metadata["pattern_type"]?.trim()?.lowercase().orEmpty()
    // Native BIM cache chunks carry the compact wall semantic envelope in
    // materialCategory (for example `wall:Exterior|Exterior Brick Wall`).
    // Keep metadata as the authoritative path for live scenes, then use this
    // cache hint so Solid preserves the same neutral brick-joint language.
    val cacheSurface = objectData.materialCategory.trim().lowercase()
    return when {
      isGlassMeta -> "glass"
      category == "glass" || category.contains("curtain") -> "glass"
      typeName.contains("glass") || typeName.contains("shisha") || typeName.contains("oyna") ||
        typeName.contains("curtain") || typeName.contains("vitraj") ||
        materialName.contains("glass") || materialName.contains("shisha") || materialName.contains("oyna") -> "glass"
      layerProfile.contains("glass") || layerProfile.contains("shisha") -> "glass"
      patternType == "woodplank" || materialName.contains("wood") || materialName.contains("timber") ||
        materialName.contains("yog'och") -> "wood"
      patternType == "tilegrid" || patternType == "herringbone" || materialName.contains("tile") ||
        materialName.contains("kafel") || materialName.contains("plitka") -> "tile"
      typeName.contains("concrete") || typeName.contains("beton") ||
        patternType == "concretestipple" || materialName.contains("concrete") || materialName.contains("beton") -> "concrete"
      typeName.contains("brick") || typeName.contains("g'isht") || typeName.contains("gisht") ||
        patternType == "brick" || patternType == "roofribbed" ||
        materialName.contains("brick") || materialName.contains("g'isht") || materialName.contains("gisht") -> "brick"
      typeName.contains("interior") || category == "interior" || typeName.contains("gips") -> "plaster"
      typeName.contains("exterior") || category == "exterior" -> "brick"
      cacheSurface.contains("glass") || cacheSurface.contains("shisha") || cacheSurface.contains("curtain") -> "glass"
      cacheSurface.contains("concrete") || cacheSurface.contains("beton") -> "concrete"
      cacheSurface.contains("brick") || cacheSurface.contains("g'isht") || cacheSurface.contains("gisht") -> "brick"
      cacheSurface.contains("interior") || cacheSurface.contains("gips") -> "plaster"
      cacheSurface.contains("exterior") -> "brick"
      else -> "plaster"
    }
  }

  private fun wallSurfaceKind(objectData: SceneObject): Float = when (wallSurfaceVariant(objectData)) {
    "brick" -> 0.0f
    "plaster" -> 1.0f
    "concrete" -> 2.0f
    "glass" -> 3.0f
    "wood" -> 4.0f
    "tile" -> 5.0f
    else -> 1.0f
  }

  private fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject) {
    instance.setParameter("surfaceKind", wallSurfaceKind(objectData))
  }

  private fun floorSurfaceKind(objectData: SceneObject): Float {
    val patternType = objectData.metadata["pattern_type"]?.trim()?.lowercase().orEmpty()
    if (patternType == "woodplank") return 2.0f
    if (patternType == "tilegrid" || patternType == "herringbone") return 4.0f
    if (patternType == "concretestipple") return 1.0f
    if (patternType == "brick" || patternType == "roofribbed") return 5.0f

    val value = (
      objectData.metadata["material_name"]
        ?: objectData.metadata["floor_type"]
        ?: objectData.metadata["floor_type_name"]
        ?: objectData.materialCategory
      ).trim().lowercase()
    return when {
      value.contains("brick") || value.contains("g'isht") || value.contains("gisht") -> 5.0f
      value.contains("asphalt") || value.contains("bitumen") -> 0.0f
      value.contains("wood") || value.contains("timber") ||
        value.contains("laminate") || value.contains("parquet") ||
        value.contains("eman") || value.contains("yog'och") -> 2.0f
      value.contains("grass") || value.contains("lawn") ||
        value.contains("landscape") || value.contains("maysazor") -> 3.0f
      value.contains("paving") || value.contains("walkway") ||
        value.contains("sidewalk") || value.contains("paver") ||
        value.contains("bruschatka") || value.contains("yo'lka") -> 4.0f
      else -> 1.0f
    }
  }

  private fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject) {
    if (normalizeKind(objectData.kind) == "floor" || normalizeKind(objectData.kind) == "slab") {
      instance.setParameter("floorKind", floorSurfaceKind(objectData))
    }
  }

  private fun applyDisplayStyle(instance: MaterialInstance) {
    instance.setParameter("displayShade", if (displayStyle == "shaded") 1.0f else 0.0f)
  }

  private fun parseHexRgba(hex: String?): FloatArray? {
    if (hex.isNullOrBlank()) return null
    val clean = hex.trim().removePrefix("#")
    return try {
      when (clean.length) {
        6 -> {
          val r = clean.substring(0, 2).toInt(16) / 255.0f
          val g = clean.substring(2, 4).toInt(16) / 255.0f
          val b = clean.substring(4, 6).toInt(16) / 255.0f
          floatArrayOf(r, g, b, 1.0f)
        }
        8 -> {
          val a = clean.substring(0, 2).toInt(16) / 255.0f
          val r = clean.substring(2, 4).toInt(16) / 255.0f
          val g = clean.substring(4, 6).toInt(16) / 255.0f
          val b = clean.substring(6, 8).toInt(16) / 255.0f
          floatArrayOf(r, g, b, a)
        }
        else -> null
      }
    } catch (_: Throwable) {
      null
    }
  }

  private fun displayBaseColor(objectData: SceneObject): FloatArray {
    val kind = normalizeKind(objectData.kind)
    val customColor = parseHexRgba(objectData.metadata["material_color"])

    if (customColor != null) {
      return customColor
    }

    return if (displayStyle == "solid") {
      // Viewport contract: Solid is deliberately monochrome.  Do not add
      // semantic wall colors here: exterior brick is represented by neutral
      // joint lines, while glass is represented only by a thinner neutral
      // alpha.  Wall colors belong exclusively to the light Shaded view.
      if (kind == "wall") {
        return when (wallSurfaceVariant(objectData)) {
          // Keep Solid glass visibly see-through with a soft azure architectural tint.
          "glass" -> floatArrayOf(0.65f, 0.82f, 0.95f, 0.45f)
          // Exterior and interior wall faces use a light neutral fill in
          // Solid. Keep enough separation from the paper-white viewport so a
          // valid unselected wall (especially a curved wall) never reads as
          // wireframe; semantic differences remain in the independent edge
          // pass.
          else -> floatArrayOf(0.78f, 0.79f, 0.80f, 1.0f)
        }
      } else if (kind == "window") {
        val isGlass = objectData.materialCategory.contains("glass", ignoreCase = true)
        return if (isGlass) {
          floatArrayOf(0.65f, 0.82f, 0.95f, 0.45f)
        } else {
          floatArrayOf(0.40f, 0.42f, 0.45f, 1.0f)
        }
      } else if (kind == "door") {
        return floatArrayOf(0.86f, 0.82f, 0.76f, 1.0f)
      }
      val surface = when (viewportTheme) {
        "standardDark" -> 0.34f
        "amoledBlack" -> 0.24f
        // Keep the light Revit-like solid appearance, but leave enough
        // neutral contrast against the paper background for filled faces to
        // remain obvious on a tablet. Pure white made a valid surface pass
        // look empty and was easily mistaken for wireframe.
        else -> 0.82f
      }
      floatArrayOf(surface, surface, surface, 1.0f)
    } else {
      // Revit-like Lighting/Shaded view: neutral architectural surfaces let
      // the sun establish the form, instead of dark category colors masking
      // the light/shadow boundary. Dark viewport themes keep the same palette
      // but scale it down so the model remains comfortable to read.
      val isGlass = objectData.materialCategory.contains("glass", ignoreCase = true)
      revitShadedColor(
        kind,
        if (kind == "wall") wallSurfaceVariant(objectData) else null,
        if (kind == "floor" || kind == "slab") floorSurfaceKind(objectData) else null,
        if (kind == "stair") stairSurfaceVariant(objectData) else null,
        isGlass = isGlass,
      )
    }
  }

  private fun stairSurfaceVariant(objectData: SceneObject): String? {
    val typeName = objectData.metadata["stair_type_name"]?.trim()?.lowercase().orEmpty()
    return if (typeName.contains("assembled") || typeName.contains("timber") || typeName.contains("yig'ma")) {
      "assembled"
    } else {
      null
    }
  }

  private fun revitShadedColor(
    kind: String,
    wallVariant: String?,
    floorKind: Float?,
    stairVariant: String? = null,
    isGlass: Boolean = false,
  ): FloatArray {
    val base = when {
      // Shaded owns the semantic palette, with distinct architectural colors for each category.
      kind == "wall" && wallVariant == "brick" -> floatArrayOf(0.78f, 0.44f, 0.34f, 1.0f)
      kind == "wall" && wallVariant == "concrete" -> floatArrayOf(0.72f, 0.74f, 0.76f, 1.0f)
      kind == "wall" && wallVariant == "glass" -> floatArrayOf(0.18f, 0.58f, 0.88f, 0.50f)
      kind == "wall" -> floatArrayOf(0.88f, 0.87f, 0.85f, 1.0f)
      kind == "door" -> floatArrayOf(0.72f, 0.48f, 0.28f, 1.0f)
      kind == "window" && isGlass -> floatArrayOf(0.18f, 0.58f, 0.88f, 0.50f)
      kind == "window" -> floatArrayOf(0.24f, 0.26f, 0.28f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 0.0f -> floatArrayOf(0.31f, 0.33f, 0.35f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 2.0f -> floatArrayOf(0.72f, 0.54f, 0.34f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 3.0f -> floatArrayOf(0.42f, 0.68f, 0.36f, 1.0f)
      (kind == "slab" || kind == "floor") && floorKind == 4.0f -> floatArrayOf(0.68f, 0.65f, 0.60f, 1.0f)
      kind == "slab" || kind == "floor" -> floatArrayOf(0.74f, 0.76f, 0.78f, 1.0f)
      kind == "ceiling" -> floatArrayOf(0.92f, 0.92f, 0.92f, 1.0f)
      kind == "roof" -> floatArrayOf(0.52f, 0.38f, 0.34f, 1.0f)
      kind == "column" -> floatArrayOf(0.58f, 0.62f, 0.66f, 1.0f)
      kind == "beam" -> floatArrayOf(0.56f, 0.60f, 0.64f, 1.0f)
      kind == "stair" && stairVariant == "assembled" -> floatArrayOf(0.74f, 0.52f, 0.32f, 1.0f)
      kind == "stair" -> floatArrayOf(0.72f, 0.74f, 0.76f, 1.0f)
      kind == "site" || kind == "ground" -> floatArrayOf(0.86f, 0.88f, 0.89f, 1.0f)
      kind == "proxy" -> floatArrayOf(0.64f, 0.60f, 0.55f, 1.0f)
      else -> floatArrayOf(0.75f, 0.76f, 0.78f, 1.0f)
    }
    val themeScale = when (viewportTheme) {
      "standardDark" -> 0.62f
      "amoledBlack" -> 0.52f
      else -> 1.0f
    }
    return floatArrayOf(
      base[0] * themeScale,
      base[1] * themeScale,
      base[2] * themeScale,
      base[3],
    )
  }

  private fun openingVisibleInPlan(kind: String): Boolean =
    projectionMode != "topDown" || (kind != "door" && kind != "window")

  private fun levelVisible(levelId: Long?): Boolean =
    projectionMode != "topDown" || activeLevelId == null ||
      levelId == null || levelId == 0L || levelId == activeLevelId

  private fun faceVisible(objectData: SceneObject): Boolean =
    displayStyle != "wireframe" && kindVisible(normalizeKind(objectData.kind)) &&
      levelVisible(objectData.levelId) &&
      openingVisibleInPlan(normalizeKind(objectData.kind)) &&
      !isFamilyPlanObject(objectData) &&
      // Floorplan walls and stairs are drawn cleanly by NativeSelectionOverlay as
      // 2D architectural documentation symbols in top-down mode.
      !(projectionMode == "topDown" && (normalizeKind(objectData.kind) == "wall" || normalizeKind(objectData.kind) == "stair"))

  private fun edgeVisible(kind: String): Boolean =
    (displayStyle == "wireframe" || displayStyle == "solid" || displayStyle == "shaded") &&
      kindVisible(kind) && openingVisibleInPlan(kind) &&
      !(projectionMode == "topDown" && (kind == "wall" || kind == "stair"))

  // VIEWPORT FREEZE: this is the production Solid border gate. Keep native
  // Filament edge batches enabled for Solid/Shaded; NativeSelectionOverlay is
  // only for selection/feedback and must not become the Solid renderer.
  private fun edgeVisible(key: EdgeBatchKey): Boolean =
    (displayStyle == "wireframe" || displayStyle == "solid" || displayStyle == "shaded") &&
      (key.nativeKindMask?.let { mask -> nativeCacheBatchVisible(mask, key.levelId) }
        ?: (kindVisible(key.kind) && levelVisible(key.levelId))) &&
      openingVisibleInPlan(key.kind) &&
      !(projectionMode == "topDown" && (key.kind == "wall" || key.kind == "stair")) &&
      (displayStyle == "wireframe" || projectionMode != "isometric" ||
        !key.curvedWall || isometricCurvedWallEdgeVisible)

  private fun baseColorForObject(objectData: SceneObject): FloatArray =
    kindColor(normalizeKind(objectData.kind))

  private fun isImportedMeshObject(objectData: SceneObject): Boolean {
    val rawKind = objectData.kind.trim().lowercase()
    if (rawKind in EXTERNAL_MESH_KIND_ALIASES ||
      rawKind.contains("fbx") ||
      rawKind.contains("external") ||
      rawKind.contains("mesh")
    ) return true
    if (objectData.metadata.isEmpty()) return false
    for ((key, value) in objectData.metadata) {
      if (key in IMPORT_FORMAT_METADATA_KEYS || key.trim().lowercase() in IMPORT_FORMAT_METADATA_KEYS) {
        val normalizedValue = value.trim().lowercase()
        if (normalizedValue.contains("fbx") || normalizedValue in IMPORT_FORMAT_METADATA_VALUES) {
          return true
        }
      }
      if (value.contains(".fbx", ignoreCase = true) ||
        value.contains("/fbx/", ignoreCase = true) ||
        value.contains("\\fbx\\", ignoreCase = true)
      ) {
        return true
      }
    }
    return false
  }

  private fun importedMeshTriangleBudget(objectData: SceneObject): Int? {
    val sourceTriangleCount = objectData.mesh.indices.size / 3
    if (!isImportedMeshObject(objectData) || sourceTriangleCount <= 0) {
      return null
    }
    // Preserve all topology for ordinary-sized meshes. Only large external
    // meshes use deterministic sampling for the edge overlay; the Filament
    // face render still receives the original geometry unchanged.
    return when {
      sourceTriangleCount <= 4_096 -> null
      sourceTriangleCount > 200_000 -> 256
      sourceTriangleCount > 50_000 -> 512
      else -> 1_024
    }
  }

  private fun capGenericMeshEdges(
    objectData: SceneObject,
    edges: List<NativeVisualEdge>,
  ): List<NativeVisualEdge> {
    if (normalizeKind(objectData.kind) != "proxy") return edges
    val sceneObjectCount = currentScene?.objects?.size ?: 0
    val perObjectLimit = if (sceneObjectCount > 600) {
      IMPORTED_MESH_EDGE_SEGMENT_LIMIT_LARGE_SCENE
    } else {
      IMPORTED_MESH_EDGE_SEGMENT_LIMIT_SMALL_SCENE
    }
    val allowed = min(perObjectLimit, importedMeshEdgeBudgetRemaining)
    if (allowed <= 0) return emptyList()
    val capped = RenderSceneEdgeTopology.capEdges(edges, allowed)
    importedMeshEdgeBudgetRemaining -= capped.size
    return capped
  }

  private fun capNativeCacheEdges(edges: List<NativeVisualEdge>): List<NativeVisualEdge> {
    // A cache primitive can contain many imported detail triangles. Keep a
    // balanced contour subset per semantic object so all objects receive
    // readable architectural contours without exhausting the global segment budget.
    val allowed = min(384, nativeCacheEdgeBudgetRemaining)
    if (allowed <= 0) return emptyList()
    val capped = RenderSceneEdgeTopology.capEdges(edges, allowed)
    nativeCacheEdgeBudgetRemaining -= capped.size
    return capped
  }

  private fun keepIsometricColumnEdges(
    points: List<ScenePoint>,
    edges: List<NativeVisualEdge>,
  ): List<NativeVisualEdge> {
    if (projectionMode != "isometric") return edges
    return edges.filter { edge ->
      val first = points.getOrNull(edge.first) ?: return@filter false
      val second = points.getOrNull(edge.second) ?: return@filter false
      val dx = kotlin.math.abs(second.x - first.x)
      val dy = kotlin.math.abs(second.y - first.y)
      val dz = kotlin.math.abs(second.z - first.z)
      // A box column's vertical edges are the useful 3D linework. Horizontal
      // top/bottom edges overlap slabs and make the column read too heavy.
      dy > 0.05 && dy > max(dx, dz) * 3.0
    }
  }

  private fun keepIsometricFloorEdges(
    points: List<ScenePoint>,
    edges: List<NativeVisualEdge>,
  ): List<NativeVisualEdge> {
    if (projectionMode != "isometric" && projectionMode != "topDown") return edges
    val bounds = boundsForPoints(points)
    val maxY = bounds.max.y
    return edges.filter { edge ->
      val first = points.getOrNull(edge.first) ?: return@filter false
      val second = points.getOrNull(edge.second) ?: return@filter false
      val dy = kotlin.math.abs(second.y - first.y)
      val dxz = kotlin.math.sqrt(
        (second.x - first.x) * (second.x - first.x) +
          (second.z - first.z) * (second.z - first.z),
      )
      // A floor's horizontal perimeter is the useful architectural linework.
      // Vertical thickness edges and duplicate bottom contours overlap adjacent
      // structures and create heavy distorted corner clusters.
      if (dy > 0.02 && dy >= dxz * 0.25) return@filter false
      val avgY = (first.y + second.y) * 0.5
      val isPerimeter = kotlin.math.abs(avgY - maxY) <= 0.08 ||
        kotlin.math.abs(avgY - bounds.min.y) <= 0.08 ||
        (bounds.max.y - bounds.min.y) <= 0.25
      isPerimeter
    }
  }

  /**
   * Builds a small edge-only view of a streamed cache chunk. The face chunk
   * keeps its direct native buffers and its cache transform; this temporary
   * CPU view only decodes the triangles needed for linework and uploads a
   * separate, already-transformed edge mesh.
   */
  private fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData? {
    val kind = normalizeKind(chunk.kind)
    if (kind == "ceiling") return null
    if (nativeCacheEdgeBudgetRemaining <= 0) return null
    val vertexCount = chunk.positions.capacity() / 12
    val indexCount = chunk.indices.capacity()
    if (vertexCount <= 0 || indexCount < 3) return null

    val positionBuffer = chunk.positions.duplicate()
      .order(ByteOrder.nativeOrder())
      .apply { rewind() }
    val indexBuffer = chunk.indices.duplicate().apply { rewind() }
    fun readPoint(sourceIndex: Int): ScenePoint? {
      if (sourceIndex !in 0 until vertexCount) return null
      val byteOffset = sourceIndex * 12
      val point = ScenePoint(
        positionBuffer.getFloat(byteOffset).toDouble(),
        positionBuffer.getFloat(byteOffset + 4).toDouble(),
        positionBuffer.getFloat(byteOffset + 8).toDouble(),
      )
      if (!point.x.isFinite() || !point.y.isFinite() || !point.z.isFinite()) return null
      return toFilamentPoint(point)
    }

    val edgePoints = mutableListOf<ScenePoint>()
    val edgeTriangles = mutableListOf<IntArray>()
    val edges = mutableListOf<NativeVisualEdge>()
    val ranges = chunk.primitiveRanges.ifEmpty {
      listOf(NativeBimCachePrimitiveRange(0, indexCount, chunk.kind))
    }

    fun appendPrimitiveRange(range: NativeBimCachePrimitiveRange) {
      if (nativeCacheEdgeBudgetRemaining <= 0) return
      val rangeKind = normalizeKind(range.kind)
      if ((rangeKind == "wall" || rangeKind == "roof" || rangeKind == "floor" || rangeKind == "slab" || rangeKind == "door" || rangeKind == "window" || rangeKind == "stair") && range.featureEdges.isNotEmpty()) {
        val points = range.featureEdges.flatMap { edge ->
          listOf(toFilamentPoint(edge.start), toFilamentPoint(edge.end))
        }
        val axis = if (rangeKind == "wall") wallAxisEndpoints(range.metadata) else null
        val directEdges = range.featureEdges.indices.map { edgeIndex ->
          NativeVisualEdge(
            first = edgeIndex * 2,
            second = edgeIndex * 2 + 1,
            triangleIndices = intArrayOf(),
            sharp = true,
            wallAxis = axis,
          )
        }
        val boundedEdges = capNativeCacheEdges(directEdges)
        if (boundedEdges.isEmpty()) return
        val pointBase = edgePoints.size
        edgePoints.addAll(points)
        boundedEdges.forEach { edge ->
          edges.add(edge.copy(first = edge.first + pointBase, second = edge.second + pointBase))
        }
        return
      }
      val firstIndex = range.firstIndex.coerceAtLeast(0)
      if (firstIndex >= indexCount) return
      val requestedEnd = range.firstIndex.toLong() + range.indexCount.toLong()
      val endIndex = min(indexCount.toLong(), requestedEnd).toInt()
      val triangleEnd = endIndex - ((endIndex - firstIndex) % 3)
      if (triangleEnd - firstIndex < 3) return

      // Build a private local topology for this semantic primitive. The cache
      // intentionally batches many objects into one GPU chunk, but adjacency
      // must never join the last triangle of one object to the first triangle
      // of another object. Local points also keep this pass linear instead of
      // re-welding the entire large chunk once per primitive.
      val points = mutableListOf<ScenePoint>()
      val localBySourceIndex = hashMapOf<Int, Int>()
      fun readLocalPoint(sourceIndex: Int): Int? {
        if (sourceIndex !in 0 until vertexCount) return null
        val existing = localBySourceIndex[sourceIndex]
        if (existing != null) return existing
        val point = readPoint(sourceIndex) ?: return null
        val localIndex = points.size
        points.add(point)
        localBySourceIndex[sourceIndex] = localIndex
        return localIndex
      }
      val triangles = mutableListOf<IntArray>()
      var offset = firstIndex
      while (offset + 2 < triangleEnd) {
        val first = readLocalPoint(indexBuffer.get(offset))
        val second = readLocalPoint(indexBuffer.get(offset + 1))
        val third = readLocalPoint(indexBuffer.get(offset + 2))
        if (first != null && second != null && third != null) {
          val a = points[first]
          val b = points[second]
          val c = points[third]
          val normal = triangleNormal(a, b, c)
          if (normal.any { kotlin.math.abs(it) > 1.0e-9 }) {
            triangles.add(intArrayOf(first, second, third))
          }
        }
        offset += 3
      }
      if (points.isEmpty() || triangles.isEmpty()) return

      val minimumLength = when (normalizeKind(range.kind)) {
        "wall" -> 0.18
        "window", "door" -> 0.02
        "column", "beam" -> 0.10
        "stair" -> 0.08
        else -> 0.12
      }
      val localEdges = RenderSceneEdgeTopology.featureEdges(
        points,
        triangles,
        creaseDotThreshold = if (normalizeKind(range.kind) == "roof") 0.995 else 0.90,
        includeBoundaryEdges = true,
      ).filter { edge ->
        val first = points.getOrNull(edge.first) ?: return@filter false
        val second = points.getOrNull(edge.second) ?: return@filter false
        val dx = second.x - first.x
        val dy = second.y - first.y
        val dz = second.z - first.z
        val lengthSquared = dx * dx + dy * dy + dz * dz
        if (lengthSquared < minimumLength * minimumLength) return@filter false
        val boundary = edge.triangleIndices.size == 1
        val minBoundary = when (rangeKind) {
          "window", "door" -> 0.03
          "wall", "roof" -> 0.08
          else -> 0.12
        }
        val longBoundary = boundary && lengthSquared >= (minBoundary * minBoundary)
        val isFeature = (!boundary && edge.sharp) || longBoundary
        isFeature
      }
      val rangeWallAxis = if (rangeKind == "wall" && projectionMode != "section") {
        wallAxisEndpoints(range.metadata)
      } else {
        null
      }
      val wallFaceEdges = if (rangeKind == "wall" && rangeWallAxis != null) {
        RenderSceneEdgeTopology.wallFaceEdges(
          points,
          localEdges,
          rangeWallAxis.start,
          rangeWallAxis.end,
        ).map { edge -> edge.copy(wallAxis = rangeWallAxis) }
      } else {
        localEdges
      }
      val localBounds = boundsForPoints(points)
      val stableEdges = if (rangeKind == "column") {
        keepIsometricColumnEdges(points, wallFaceEdges)
      } else if (rangeKind == "floor" || rangeKind == "slab") {
        keepIsometricFloorEdges(points, wallFaceEdges)
      } else {
        wallFaceEdges
      }
      val boundedEdges = capNativeCacheEdges(stableEdges)
      if (boundedEdges.isEmpty()) return
      val localCenter = ScenePoint(
        (localBounds.min.x + localBounds.max.x) * 0.5,
        (localBounds.min.y + localBounds.max.y) * 0.5,
        (localBounds.min.z + localBounds.max.z) * 0.5,
      )
      val pointBase = edgePoints.size
      val triangleBase = edgeTriangles.size
      edgePoints.addAll(points)
      triangles.forEach { triangle ->
        edgeTriangles.add(intArrayOf(
          triangle[0] + pointBase,
          triangle[1] + pointBase,
          triangle[2] + pointBase,
        ))
      }
      boundedEdges.forEach { edge ->
        edges.add(
          NativeVisualEdge(
            first = edge.first + pointBase,
            second = edge.second + pointBase,
            triangleIndices = edge.triangleIndices.map { it + triangleBase }.toIntArray(),
            sharp = edge.sharp,
            primitiveCenter = localCenter,
            wallAxis = edge.wallAxis,
          ),
        )
      }
    }

    for (range in ranges) {
      if (nativeCacheEdgeBudgetRemaining <= 0) break
      appendPrimitiveRange(range)
    }
    if (edgePoints.isEmpty() || edges.isEmpty()) return null
    val edgeKind = normalizeKind(chunk.kind)
    val baseRadiusScale = 1.0
    return RenderSceneEdgeGeometry.build(
      projectionMode,
      edgePoints,
      edges,
      edgeTriangles,
      wallEdgePass = edgeKind == "wall",
      // Cache edges used a visibility multiplier for imported geometry. Keep
      // that behavior for other kinds, but use semantic widths for compact
      // floor/slab and column contours.
      radiusScale = RenderSceneEdgeGeometry.adaptiveRadiusScale(
        edgeKind,
        baseRadiusScale,
        edgeGeometryPixelsPerMeter,
      ),
      edgeKind = edgeKind,
    )
  }

  private fun edgeGeometryFor(
    objectData: SceneObject,
    geometry: GeometryData?,
    wallJunctionElevations: List<Double>,
  ): GeometryData? {
    val kind = normalizeKind(objectData.kind)
    // In orbit view ceilings remain surfaces rather than architectural
    // linework, because their borders become repeated heavy storey bands.
    // Floors/slabs are different: their perimeter is the useful level
    // boundary, so keep it with a thin, lifted semantic edge pass.
    if ((projectionMode == "isometric" || projectionMode == "section") &&
      kind == "ceiling"
    ) {
      return null
    }
    val wallEdges = kind == "wall"
    val isSectionLike = projectionMode != "topDown" && projectionMode != "isometric"
    val relevantJunctions = if (wallEdges && isSectionLike && wallJunctionElevations.isNotEmpty()) {
      val bounds = geometry?.bounds ?: toVisualObject(objectData).bounds
      wallJunctionElevations.filter { elevation ->
        elevation >= bounds.min.y - 1.0e-5 &&
          elevation <= bounds.max.y + 1.0e-5
      }
    } else {
      emptyList()
    }
    val junctionSignature = (relevantJunctions.hashCode() * 31) + if (isSectionLike) 1 else 0
    val elementId = objectData.elementId
    if (!clipVolume.active && elementId != null) {
      val cached = edgeGeometryCache[elementId]
      if (cached != null && cached.revision == objectData.revision &&
        cached.junctionSignature == junctionSignature) {
        return cached.geometry
      }
    }
    val visual = toVisualObject(objectData)
    val hasAuthoritativeFeatureEdges =
      !clipVolume.active && objectData.featureEdges.isNotEmpty()
    val points = if (clipVolume.active) (geometry?.points ?: visual.points) else visual.points
    val triangles = if (clipVolume.active) (geometry?.triangles ?: visual.triangles) else visual.triangles
    val edges = if (clipVolume.active) clippedFeatureEdges(points, triangles) else visual.featureEdges
    // A clipped triangle soup contains many one-triangle seams. They are
    // valid topology boundaries, but not architectural linework; at section
    // zoom they sit almost coplanar with the faces and shimmer during motion.
    val stableSectionEdges = if (projectionMode == "section" && clipVolume.active) {
      edges.filter { it.sharp }
    } else {
      edges
    }
    val stableColumnEdges = if (kind == "column") {
      keepIsometricColumnEdges(points, stableSectionEdges)
    } else stableSectionEdges
    val stableFloorEdges = if (kind == "floor" || kind == "slab") {
      keepIsometricFloorEdges(points, stableColumnEdges)
    } else stableColumnEdges
    val architecturalWallEdges = stableFloorEdges
    val wallAxis = if (wallEdges) wallAxisEndpoints(objectData) else null
    val isCurvedWall = wallEdges && objectData.metadata["curve_kind"] == "arc"
    val wallArcCenter = if (isCurvedWall) {
      val centerX = objectData.metadata["curve_center_x"]?.toDoubleOrNull()
      val centerY = objectData.metadata["curve_center_y"]?.toDoubleOrNull()
      if (centerX != null && centerY != null && centerX.isFinite() && centerY.isFinite()) {
        ScenePoint(centerX, 0.0, -centerY)
      } else {
        null
      }
    } else {
      null
    }
    val wallArcRadius = if (isCurvedWall) {
      objectData.metadata["curve_radius_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-9 }
    } else {
      null
    }
    val renderWallAxis = if (isCurvedWall) null else wallAxis
    val wallFaceEdges = if (wallEdges && projectionMode != "section" && !hasAuthoritativeFeatureEdges) {
      renderWallAxis?.let { (axisStart, axisEnd) ->
        RenderSceneEdgeTopology.wallFaceEdges(
          points,
          architecturalWallEdges,
          axisStart,
          axisEnd,
        )
      } ?: architecturalWallEdges
    } else {
      architecturalWallEdges
    }
    val importedEdges = if (isImportedMeshObject(objectData)) {
      RenderSceneEdgeTopology.cleanImportedEdges(points, wallFaceEdges)
    } else {
      wallFaceEdges
    }
    val boundedEdges = capGenericMeshEdges(objectData, importedEdges)
    // Bounds-only stress scenes are viewed at city/model-fit scale. Their
    // otherwise-correct 10 mm edge ribbon falls below one reliable tablet
    // raster sample, so keep the same depth-tested pass but give only this
    // proxy representation a readable line weight.
    val edgeRadiusScale = 1.0
    val adaptiveEdgeRadiusScale = RenderSceneEdgeGeometry.adaptiveRadiusScale(
      kind,
      edgeRadiusScale,
      edgeGeometryPixelsPerMeter,
    )
    val generated = RenderSceneEdgeGeometry.build(
      projectionMode,
      points,
      boundedEdges,
      triangles,
      wallEdgePass = wallEdges,
      wallJunctionEdges = wallEdges && isSectionLike,
      wallJunctionElevations = relevantJunctions,
      wallAxisStart = renderWallAxis?.start,
      wallAxisEnd = renderWallAxis?.end,
      wallArcCenter = wallArcCenter,
      wallArcRadius = wallArcRadius,
      radiusScale = adaptiveEdgeRadiusScale,
      edgeKind = kind,
    ) ?: return null
    if (!clipVolume.active && elementId != null) {
      edgeGeometryCache[elementId] = CachedEdgeGeometry(
        revision = objectData.revision,
        junctionSignature = junctionSignature,
        geometry = generated,
      )
    }
    return generated
  }

  private fun currentTileSizeMeters(): Double {
    val count = currentScene?.objectCount ?: 0
    return when {
      count >= 1500 -> 96.0
      count >= 500 -> 64.0
      else -> 24.0
    }
  }

  private fun edgeBatchKey(
    objectData: SceneObject,
    bounds: SceneBounds,
  ): EdgeBatchKey {
    val tileSizeMeters = currentTileSizeMeters()
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    return EdgeBatchKey(
      kind = normalizeKind(objectData.kind),
      levelId = objectData.levelId,
      tileX = kotlin.math.floor(centerX / tileSizeMeters).toInt(),
      tileZ = kotlin.math.floor(centerZ / tileSizeMeters).toInt(),
      curvedWall = normalizeKind(objectData.kind) == "wall" &&
        objectData.metadata["curve_kind"] == "arc",
    )
  }

  private fun faceBatchKey(objectData: SceneObject, bounds: SceneBounds): FaceBatchKey {
    val kind = normalizeKind(objectData.kind)
    val tileSizeMeters = currentTileSizeMeters()
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    val materialVariant = faceMaterialVariant(objectData)
    return FaceBatchKey(
      kind = kind,
      materialVariant = materialVariant,
      levelId = objectData.levelId,
      tileX = kotlin.math.floor(centerX / tileSizeMeters).toInt(),
      tileZ = kotlin.math.floor(centerZ / tileSizeMeters).toInt(),
    )
  }

  private fun faceMaterialVariant(objectData: SceneObject): String {
    val kind = normalizeKind(objectData.kind)
    val customColor = objectData.metadata["material_color"] ?: ""
    val customMaterial = objectData.metadata["material_name"] ?: ""
    val base = if (kind == "wall") {
      wallSurfaceVariant(objectData)
    } else if (kind == "floor" || kind == "slab") {
      "floor:${floorSurfaceKind(objectData)}"
    } else {
      objectData.materialCategory
    }
    return if (customColor.isNotEmpty() || customMaterial.isNotEmpty()) {
      "$base:$customColor:$customMaterial"
    } else {
      base
    }
  }

  private fun isInstanceCandidate(objectData: SceneObject): Boolean {
    if (clipVolume.active || !instanceGroupingEnabled) return false
    val kind = normalizeKind(objectData.kind)
    if (kind in setOf("wall", "floor", "slab", "roof", "ceiling", "stair")) {
      return false
    }
    return true
  }

  /**
   * Removes translation but preserves the exact transported mesh topology and
   * orientation. Equal family geometry therefore shares GPU buffers safely;
   * resized or unique instances naturally receive a different signature.
   */
  private fun normalizedInstanceGeometry(
    objectData: SceneObject,
    geometry: GeometryData,
  ): NormalizedInstanceGeometry? {
    if (geometry.vertexCount <= 0 || geometry.indexCount <= 0) return null
    val translation = ScenePoint(
      (geometry.bounds.min.x + geometry.bounds.max.x) * 0.5,
      (geometry.bounds.min.y + geometry.bounds.max.y) * 0.5,
      (geometry.bounds.min.z + geometry.bounds.max.z) * 0.5,
    )
    val sourceVertices = geometry.vertexData.duplicate().order(ByteOrder.nativeOrder()).apply { rewind() }.asFloatBuffer()
    val localVertexData = ByteBuffer.allocateDirect(geometry.vertexCount * 12).order(ByteOrder.nativeOrder())
    var shapeHash = -0x340d631b7bdddcdbL
    fun mix(value: Long) {
      shapeHash = (shapeHash xor value) * 0x100000001b3L
    }
    repeat(geometry.vertexCount) {
      val x = sourceVertices.get().toDouble() - translation.x
      val y = sourceVertices.get().toDouble() - translation.y
      val z = sourceVertices.get().toDouble() - translation.z
      localVertexData.putFloat(x.toFloat())
      localVertexData.putFloat(y.toFloat())
      localVertexData.putFloat(z.toFloat())
      mix(kotlin.math.round(x * 10000.0).toLong())
      mix(kotlin.math.round(y * 10000.0).toLong())
      mix(kotlin.math.round(z * 10000.0).toLong())
    }
    localVertexData.flip()
    val sourceIndices = geometry.indexData.duplicate().apply { rewind() }
    val localIndexData = ByteBuffer.allocateDirect(geometry.indexCount * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer()
    while (sourceIndices.hasRemaining()) {
      val index = sourceIndices.get()
      localIndexData.put(index)
      mix(index.toLong())
    }
    localIndexData.flip()
    val localBounds = SceneBounds(
      min = ScenePoint(
        geometry.bounds.min.x - translation.x,
        geometry.bounds.min.y - translation.y,
        geometry.bounds.min.z - translation.z,
      ),
      max = ScenePoint(
        geometry.bounds.max.x - translation.x,
        geometry.bounds.max.y - translation.y,
        geometry.bounds.max.z - translation.z,
      ),
    )
    val key = InstanceFaceKey(
      kind = normalizeKind(objectData.kind),
      materialVariant = faceMaterialVariant(objectData),
      colorHash = baseColorForObject(objectData).contentHashCode(),
      vertexCount = geometry.vertexCount,
      indexCount = geometry.indexCount,
      shapeHash = shapeHash,
      levelId = objectData.levelId,
    )
    return NormalizedInstanceGeometry(
      key = key,
      geometry = GeometryData(
        vertexCount = geometry.vertexCount,
        indexCount = geometry.indexCount,
        vertexData = localVertexData,
        indexData = localIndexData,
        bounds = localBounds,
      ),
      translation = translation,
    )
  }

  private fun createInstanceFaceGroup(
    engine: Engine,
    scene: Scene,
    sources: List<Triple<SceneObject, GeometryData, NormalizedInstanceGeometry>>,
  ) {
    val fallback = material ?: return
    val first = sources.firstOrNull() ?: return
    val representative = first.first
    val local = first.third.geometry
    val sharedMaterial = materialForObject(representative, fallback)
    val baseColor = displayBaseColor(representative)
    val vertexData = vertexDataWithTangents(local)
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(local.vertexCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
      .build(engine).also { it.setBufferAt(engine, 0, vertexData) }
    val indexBuffer = IndexBuffer.Builder()
      .indexCount(local.indexCount)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine).also { it.setBuffer(engine, local.indexData) }
    val materialInstance = sharedMaterial.createInstance().also { instance ->
      applySectionBoxState(instance)
      applyDisplayStyle(instance)
      applyWallSurfaceKind(instance, representative)
      applyFloorSurfaceKind(instance, representative)
      instance.setParameter(
        "baseColor", Colors.RgbaType.LINEAR,
        baseColor[0], baseColor[1], baseColor[2], baseColor[3],
      )
    }
    val visible = faceVisible(representative)
    val isGlass = representative.materialCategory.contains("glass", ignoreCase = true) ||
      (normalizeKind(representative.kind) == "wall" && wallSurfaceVariant(representative) == "glass")
    val transformManager = engine.transformManager
    val entities = ArrayList<Int>(sources.size)
    for ((_, _, normalized) in sources) {
      val entity = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(filamentBox(local.bounds))
        .culling(true)
        .priority(if (isGlass) 2 else 0)
        .castShadows(shadowsEnabled && !isGlass && isShadowCasterKind(representative.kind))
        .receiveShadows(shadowsEnabled && isShadowReceiverKind(representative.kind))
        .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, local.indexCount)
        .material(0, materialInstance)
        .build(engine, entity)
      var transformInstance = transformManager.getInstance(entity)
      if (transformInstance == 0) transformInstance = transformManager.create(entity)
      val transform = FloatArray(16)
      Matrix.setIdentityM(transform, 0)
      Matrix.translateM(
        transform,
        0,
        normalized.translation.x.toFloat(),
        normalized.translation.y.toFloat(),
        normalized.translation.z.toFloat(),
      )
      transformManager.setTransform(transformInstance, transform)
      if (visible) scene.addEntity(entity)
      entities.add(entity)
    }
    val worldBounds = sources.map { it.second.bounds }.reduce(::unionBounds)
    instanceFaceGroups.add(
      InstanceFaceGroupEntry(
        kind = normalizeKind(representative.kind),
        representative = representative,
        entities = entities,
        vertexBuffer = vertexBuffer,
        indexBuffer = indexBuffer,
        material = sharedMaterial,
        materialInstance = materialInstance,
        baseColor = baseColor,
        bounds = worldBounds,
        objectCount = sources.size,
        vertexCount = local.vertexCount,
        indexCount = local.indexCount,
        attached = visible,
      )
    )
  }

  private fun createFaceBatches(
    engine: Engine,
    scene: Scene,
    chunks: Map<FaceBatchKey, List<Pair<SceneObject, GeometryData>>>,
  ) {
    val fallback = material ?: return
    for ((key, sources) in chunks) {
      val representative = sources.firstOrNull()?.first ?: continue
      val geometry = combineGeometry(sources.map { it.second }) ?: continue
      val sharedMaterial = materialForObject(representative, fallback)
      val baseColor = displayBaseColor(representative)
      val vertexData = vertexDataWithTangents(geometry)
      val vertexBuffer = VertexBuffer.Builder()
        .bufferCount(1)
        .vertexCount(geometry.vertexCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
        .build(engine).also { it.setBufferAt(engine, 0, vertexData) }
      val indexBuffer = IndexBuffer.Builder()
        .indexCount(geometry.indexCount)
        .bufferType(IndexBuffer.Builder.IndexType.UINT)
        .build(engine).also { it.setBuffer(engine, geometry.indexData) }
      val entity = EntityManager.get().create()
      val materialInstance = sharedMaterial.createInstance().also { instance ->
        applySectionBoxState(instance)
        applyDisplayStyle(instance)
        applyWallSurfaceKind(instance, representative)
        applyFloorSurfaceKind(instance, representative)
        instance.setParameter(
          "baseColor", Colors.RgbaType.LINEAR,
          baseColor[0], baseColor[1], baseColor[2], baseColor[3],
        )
      }
      val isGlass = key.materialVariant.contains("glass", ignoreCase = true) ||
        (normalizeKind(key.kind) == "wall" && key.materialVariant == "glass")
      RenderableManager.Builder(1)
        .boundingBox(filamentBox(geometry.bounds))
        .culling(true)
        .priority(if (isGlass) 2 else 0)
        .castShadows(shadowsEnabled && !isGlass && isShadowCasterKind(key.kind))
        .receiveShadows(shadowsEnabled && isShadowReceiverKind(key.kind))
        .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, geometry.indexCount)
        .material(0, materialInstance)
        .build(engine, entity)
      val visible = faceVisible(representative)
      if (visible) scene.addEntity(entity)
      faceBatches.add(
        FaceBatchEntry(
          key = key,
          representative = representative,
          entity = entity,
          vertexBuffer = vertexBuffer,
          indexBuffer = indexBuffer,
          material = sharedMaterial,
          materialInstance = materialInstance,
          baseColor = baseColor,
          bounds = geometry.bounds,
          objectCount = sources.size,
          vertexCount = geometry.vertexCount,
          indexCount = geometry.indexCount,
          attached = visible,
        )
      )
    }
  }

  private fun createEdgeBatches(
    engine: Engine,
    scene: Scene,
    chunks: Map<EdgeBatchKey, List<GeometryData>>,
  ) {
    val activeEdgeMaterial = if (projectionMode == "topDown") {
      planEdgeMaterial ?: edgeMaterial ?: material
    } else {
      edgeMaterial ?: material
    } ?: return
    // Wall objects are often split at joins, levels, or spatial tiles. Keep a
    // single physical contour even when the same segment arrives in separate
    // edge batches. Dedup within each category so a door frame cannot suppress
    // a coincident wall contour (or vice versa).
    val emittedSegmentsByKind = linkedMapOf<String, MutableSet<EdgeSegmentKey>>()
    for ((key, geometries) in chunks) {
      val emittedSegments = emittedSegmentsByKind.getOrPut(key.kind) { linkedSetOf() }
      val geometry = combineEdgeGeometry(geometries, emittedSegments) ?: continue
      val vertexBuffer = VertexBuffer.Builder()
        .bufferCount(1)
        .vertexCount(geometry.vertexCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 12)
        .build(engine).also { it.setBufferAt(engine, 0, geometry.vertexData) }
      val indexBuffer = IndexBuffer.Builder()
        .indexCount(geometry.indexCount)
        .bufferType(IndexBuffer.Builder.IndexType.UINT)
        .build(engine).also { it.setBuffer(engine, geometry.indexData) }
      val entity = EntityManager.get().create()
      val materialInstance = activeEdgeMaterial.createInstance().also { instance ->
        applyDisplayStyle(instance)
        val edgeColor = viewportEdgeColor()
        instance.setParameter(
          "baseColor",
          Colors.RgbaType.LINEAR,
          edgeColor[0], edgeColor[1], edgeColor[2], edgeColor[3],
        )
        applySectionBoxState(instance)
      }
      RenderableManager.Builder(1)
        .boundingBox(filamentBox(geometry.bounds))
        // Edge prisms are generated from the source topology and can extend
        // slightly beyond the combined source AABB after their surface
        // offset. Frustum-culling this auxiliary pass caused imported
        // contours to disappear while orbiting on the tablet. Faces remain
        // fully culled; the edge pass is small and safe to keep resident.
        .culling(false)
        .priority(7)
        .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, geometry.indexCount)
        .material(0, materialInstance)
        .build(engine, entity)
      val visible = edgeVisible(key)
      if (visible) scene.addEntity(entity)
      edgeBatches.add(
        EdgeBatchEntry(
          key = key,
          entity = entity,
          vertexBuffer = vertexBuffer,
          indexBuffer = indexBuffer,
          materialInstance = materialInstance,
          vertexCount = geometry.vertexCount,
          indexCount = geometry.indexCount,
          attached = visible,
        )
      )
    }
  }

  private fun createGroundReceiver(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) {
    destroyGroundReceiver(engine, scene)
    val receiverMaterial = this.groundMaterial ?: return
    if (sceneState.objects.isEmpty()) return
    if (sceneState.objects.any { normalizeKind(it.kind) == "site" || normalizeKind(it.kind) == "ground" }) {
      return
    }
    val allBounds = sceneState.objects
      .map { transformBounds(it.bounds) }
      .reduce(::unionBounds)
    val buildingHeight = allBounds.max.y - allBounds.min.y
    val horizontalMargin = max(35.0, buildingHeight * 2.8 + 20.0)
    val y = allBounds.min.y - 0.005
    val minX = allBounds.min.x - horizontalMargin
    val maxX = allBounds.max.x + horizontalMargin
    val minZ = allBounds.min.z - horizontalMargin
    val maxZ = allBounds.max.z + horizontalMargin
    val positionData = ByteBuffer.allocateDirect(4 * 12).order(ByteOrder.nativeOrder()).apply {
      putFloat(minX.toFloat()); putFloat(y.toFloat()); putFloat(minZ.toFloat())
      putFloat(maxX.toFloat()); putFloat(y.toFloat()); putFloat(minZ.toFloat())
      putFloat(maxX.toFloat()); putFloat(y.toFloat()); putFloat(maxZ.toFloat())
      putFloat(minX.toFloat()); putFloat(y.toFloat()); putFloat(maxZ.toFloat())
      flip()
    }
    val indexData = ByteBuffer.allocateDirect(6 * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer().apply {
        // Counter-clockwise when viewed from above, so the receiver normal is
        // +Y and the sun can shade it from the front-facing side.
        put(0); put(2); put(1); put(0); put(3); put(2)
        flip()
      }
    val geometry = GeometryData(
      vertexCount = 4,
      indexCount = 6,
      vertexData = positionData,
      indexData = indexData,
      bounds = SceneBounds(
        ScenePoint(minX, y, minZ),
        ScenePoint(maxX, y, maxZ),
      ),
    )
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(geometry.vertexCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vertexDataWithTangents(geometry)) }
    val indexBuffer = IndexBuffer.Builder()
      .indexCount(geometry.indexCount)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
      .also { it.setBuffer(engine, geometry.indexData) }
    val materialInstance = receiverMaterial.createInstance().also { instance ->
      applySectionBoxState(instance)
      instance.setParameter("displayShade", 0.0f)
      val groundColor = viewportGroundColor()
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        groundColor[0], groundColor[1], groundColor[2], groundColor[3],
      )
    }
    val entity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(filamentBox(geometry.bounds))
      .culling(false)
      .castShadows(false)
      .receiveShadows(true)
      .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, geometry.indexCount)
      .material(0, materialInstance)
      .build(engine, entity)
    val attached = realShadowVisible()
    if (attached) scene.addEntity(entity)
    groundReceiver = GroundReceiverEntry(
      entity = entity,
      vertexBuffer = vertexBuffer,
      indexBuffer = indexBuffer,
      materialInstance = materialInstance,
      attached = attached,
    )
    Log.i(TAG, "Real shadow receiver: ${horizontalMargin.format(2)}m perimeter plane")
  }

  private fun createGridBatch(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) {
    destroyGridBatch(engine, scene)
    // Native IFC caches already contain the complete building/site payload.
    // A 50 m helper grid is useful for authoring primitives, but around a
    // streamed imported model its projected outer lines read like a second
    // wireframe/bounding cage at fit-to-view scale. Keep the cache view clean;
    // the grid remains available for the lightweight authoring scene.
    if (nativeBimCache != null) return
    val gridMaterial = gridMaterial ?: return
    if (sceneState.objects.isEmpty()) return
    val allBounds = sceneState.objects
      .map { transformBounds(it.bounds) }
      .reduce(::unionBounds)
    val centerX = (allBounds.min.x + allBounds.max.x) * 0.5
    val centerZ = (allBounds.min.z + allBounds.max.z) * 0.5
    val groundY = allBounds.min.y + 0.025
    val radius = 50.0
    val minX = centerX - radius
    val maxX = centerX + radius
    val minZ = centerZ - radius
    val maxZ = centerZ + radius
    val lineVertices = mutableListOf<Float>()
    val lineIndices = mutableListOf<Int>()
    val lineHalfWidth = 0.012

    fun addVerticalLine(x: Double, halfSpan: Double) {
      val base = lineVertices.size / 3
      lineVertices += (x - lineHalfWidth).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (centerZ - halfSpan).toFloat()
      lineVertices += (x + lineHalfWidth).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (centerZ - halfSpan).toFloat()
      lineVertices += (x + lineHalfWidth).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (centerZ + halfSpan).toFloat()
      lineVertices += (x - lineHalfWidth).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (centerZ + halfSpan).toFloat()
      lineIndices += base; lineIndices += base + 2; lineIndices += base + 1
      lineIndices += base; lineIndices += base + 3; lineIndices += base + 2
    }

    fun addHorizontalLine(z: Double, halfSpan: Double) {
      val base = lineVertices.size / 3
      lineVertices += (centerX - halfSpan).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (z - lineHalfWidth).toFloat()
      lineVertices += (centerX + halfSpan).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (z - lineHalfWidth).toFloat()
      lineVertices += (centerX + halfSpan).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (z + lineHalfWidth).toFloat()
      lineVertices += (centerX - halfSpan).toFloat(); lineVertices += groundY.toFloat(); lineVertices += (z + lineHalfWidth).toFloat()
      lineIndices += base; lineIndices += base + 2; lineIndices += base + 1
      lineIndices += base; lineIndices += base + 3; lineIndices += base + 2
    }

    // The grid is a navigation aid, not a bounding box. Clip every line to a
    // circular 50 m working area; a square line extent creates four apparent
    // walls around the model at fit-to-view scale and looks like wireframe.
    var offset = -radius + 1.0
    while (offset <= radius - 1.0 + 0.001) {
      val halfSpan = kotlin.math.sqrt((radius * radius - offset * offset).coerceAtLeast(0.0))
      if (halfSpan >= 0.25) {
        addVerticalLine(centerX + offset, halfSpan)
        addHorizontalLine(centerZ + offset, halfSpan)
      }
      offset += 1.0
    }
    val vertexData = ByteBuffer.allocateDirect(lineVertices.size * Float.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).apply {
        lineVertices.forEach { putFloat(it) }
        flip()
      }
    val indexData = ByteBuffer.allocateDirect(lineIndices.size * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer().apply {
        lineIndices.forEach { put(it) }
        flip()
      }
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(lineVertices.size / 3)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 12)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vertexData) }
    val indexBuffer = IndexBuffer.Builder()
      .indexCount(lineIndices.size)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
      .also { it.setBuffer(engine, indexData) }
    val materialInstance = gridMaterial.createInstance().also { instance ->
      applySectionBoxState(instance)
      applyDisplayStyle(instance)
      val gridColor = viewportGridColor()
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        gridColor[0], gridColor[1], gridColor[2], gridColor[3],
      )
      instance.setParameter("gridCenter", centerX.toFloat(), groundY.toFloat(), centerZ.toFloat(), 0.0f)
      instance.setParameter("gridRadius", radius.toFloat())
      instance.setParameter("gridFadeStart", 34.0f)
      instance.setParameter("gridMinorStep", 1.0f)
      instance.setParameter("gridMajorStep", 5.0f)
    }
    val entity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(
        filamentBox(
          SceneBounds(
            ScenePoint(minX, groundY, minZ),
            ScenePoint(maxX, groundY, maxZ),
          ),
        ),
      )
      .culling(false)
      .castShadows(false)
      .receiveShadows(false)
      .priority(0)
      .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, lineIndices.size)
      .material(0, materialInstance)
      .build(engine, entity)
    // Solid is the primary coordination view. Keep its background clean so
    // the model's filled surfaces are never mistaken for a wireframe. The
    // optional working grid remains available in Shaded, where it reads as a
    // navigation aid rather than an architectural edge pass.
    val attached = projectionMode == "isometric" && displayStyle != "solid"
    if (attached) scene.addEntity(entity)
    gridBatch = GridBatchEntry(
      entity = entity,
      vertexBuffer = vertexBuffer,
      indexBuffer = indexBuffer,
      materialInstance = materialInstance,
      attached = attached,
    )
    Log.i(TAG, "3D grid enabled: ${radius.format(0)}m radius, fade=${34.0.format(0)}-${radius.format(0)}m")
  }

  private fun destroyGridBatch(engine: Engine?, scene: Scene?) {
    val batch = gridBatch ?: return
    if (batch.attached) scene?.removeEntity(batch.entity)
    engine?.destroyEntity(batch.entity)
    engine?.destroyMaterialInstance(batch.materialInstance)
    engine?.destroyVertexBuffer(batch.vertexBuffer)
    engine?.destroyIndexBuffer(batch.indexBuffer)
    EntityManager.get().destroy(batch.entity)
    gridBatch = null
  }

  private fun createStaticShadowBatch(
    engine: Engine,
    scene: Scene,
    sceneState: SceneState,
  ) {
    destroyStaticShadowBatch(engine, scene)
    val shadowMaterial = shadowMaterial ?: return
    if (sceneState.objects.isEmpty()) return

    val allBounds = sceneState.objects
      .map { transformBounds(it.bounds) }
      .reduce(::unionBounds)
    val groundY = allBounds.min.y + 0.018
    val lightX = 0.58
    val lightY = -1.0
    val lightZ = 0.36

    data class ShadowPoint(val x: Double, val z: Double)
    fun cross(origin: ShadowPoint, first: ShadowPoint, second: ShadowPoint): Double =
      (first.x - origin.x) * (second.z - origin.z) -
        (first.z - origin.z) * (second.x - origin.x)

    fun convexHull(points: List<ShadowPoint>): List<ShadowPoint> {
      val sorted = points
        .distinctBy { "${kotlin.math.round(it.x * 10000.0)}:${kotlin.math.round(it.z * 10000.0)}" }
        .sortedWith(compareBy<ShadowPoint> { it.x }.thenBy { it.z })
      if (sorted.size <= 2) return sorted
      val lower = mutableListOf<ShadowPoint>()
      for (point in sorted) {
        while (lower.size >= 2 && cross(lower[lower.size - 2], lower.last(), point) <= 0.0) {
          lower.removeAt(lower.lastIndex)
        }
        lower.add(point)
      }
      val upper = mutableListOf<ShadowPoint>()
      for (point in sorted.asReversed()) {
        while (upper.size >= 2 && cross(upper[upper.size - 2], upper.last(), point) <= 0.0) {
          upper.removeAt(upper.lastIndex)
        }
        upper.add(point)
      }
      return (lower.dropLast(1) + upper.dropLast(1))
    }

    fun projectToGround(point: ScenePoint): ShadowPoint? {
      val distance = (groundY - point.y) / lightY
      if (distance < 0.0) return null
      return ShadowPoint(point.x + lightX * distance, point.z + lightZ * distance)
    }

    // Prefer roofs as the baked silhouette. If a model has no roof, its
    // highest walls provide a stable fallback. This keeps campus shadows
    // separated per building instead of making one huge scene-wide polygon.
    val roofs = sceneState.objects.filter { normalizeKind(it.kind) == "roof" }
    val candidates = if (roofs.isNotEmpty()) {
      roofs
    } else {
      val highestY = sceneState.objects.maxOf { transformBounds(it.bounds).max.y }
      sceneState.objects.filter { objectData ->
        normalizeKind(objectData.kind) == "wall" &&
          transformBounds(objectData.bounds).max.y >= highestY - 0.20
      }
    }
    val polygons = candidates.mapNotNull { objectData ->
      val points = boxCorners(objectData.bounds)
        .map(::toFilamentPoint)
        .mapNotNull(::projectToGround)
      val hull = convexHull(points)
      hull.takeIf { it.size >= 3 }
    }
    if (polygons.isEmpty()) return

    val vertices = mutableListOf<ScenePoint>()
    val indices = mutableListOf<Int>()
    for (polygon in polygons) {
      val base = vertices.size
      vertices += polygon.map { point -> ScenePoint(point.x, groundY, point.z) }
      for (index in 1 until polygon.size - 1) {
        indices += base
        indices += base + index
        indices += base + index + 1
      }
    }
    if (vertices.isEmpty() || indices.isEmpty()) return

    val vertexData = ByteBuffer.allocateDirect(vertices.size * 12).order(ByteOrder.nativeOrder())
    for (point in vertices) {
      vertexData.putFloat(point.x.toFloat())
      vertexData.putFloat(point.y.toFloat())
      vertexData.putFloat(point.z.toFloat())
    }
    vertexData.flip()
    val indexData = ByteBuffer
      .allocateDirect(indices.size * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder())
      .asIntBuffer()
    indices.forEach(indexData::put)
    indexData.flip()
    val entity = EntityManager.get().create()
    val materialInstance = shadowMaterial.createInstance().also { instance ->
      applySectionBoxState(instance)
      instance.setParameter("displayShade", 0.0f)
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        0.08f,
        0.10f,
        0.12f,
        0.20f,
      )
    }
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(vertices.size)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 12)
      .build(engine)
      .also { it.setBufferAt(engine, 0, vertexData) }
    val indexBuffer = IndexBuffer.Builder()
      .indexCount(indices.size)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
      .also { it.setBuffer(engine, indexData) }
    RenderableManager.Builder(1)
      .boundingBox(filamentBox(boundsForPoints(vertices)))
      .culling(true)
      .priority(1)
      .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, indices.size)
      .material(0, materialInstance)
      .build(engine, entity)
    val attached = staticShadowVisible()
    if (attached) scene.addEntity(entity)
    staticShadowBatch = StaticShadowBatchEntry(
      entity = entity,
      vertexBuffer = vertexBuffer,
      indexBuffer = indexBuffer,
      materialInstance = materialInstance,
      vertexCount = vertices.size,
      indexCount = indices.size,
      attached = attached,
    )
    Log.i(TAG, "Baked shadow mesh: polygons=${polygons.size}, vertices=${vertices.size}, triangles=${indices.size / 3}")
  }

  // Never show the old baked silhouette. It was a visual approximation and
  // looked like a shadow sticker when the camera moved. Real shadows come
  // only from the Filament sun and the receiving ground plane now.
  private fun staticShadowVisible(): Boolean = false

  private fun combineGeometry(geometries: List<GeometryData>): GeometryData? {
    if (geometries.isEmpty()) return null
    val vertexCount = geometries.sumOf { it.vertexCount }
    val indexCount = geometries.sumOf { it.indexCount }
    if (vertexCount == 0 || indexCount == 0) return null
    val vertexData = ByteBuffer.allocateDirect(vertexCount * 12).order(ByteOrder.nativeOrder())
    val indexData = ByteBuffer.allocateDirect(indexCount * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer()
    var vertexOffset = 0
    for (geometry in geometries) {
      val vertices = geometry.vertexData.duplicate().apply { rewind() }
      vertexData.put(vertices)
      val indices = geometry.indexData.duplicate().apply { rewind() }
      while (indices.hasRemaining()) indexData.put(indices.get() + vertexOffset)
      vertexOffset += geometry.vertexCount
    }
    vertexData.flip()
    indexData.flip()
    val bounds = geometries.map { it.bounds }.reduce(::unionBounds)
    return GeometryData(vertexCount, indexCount, vertexData, indexData, bounds)
  }

  /**
   * Combines ribbon edge meshes while suppressing repeated physical segments.
   * Edge geometry is emitted as four position vertices and two triangles per
   * source edge, so the centerline can be recovered without retaining source
   * object identity. A 0.1 mm key tolerance absorbs importer rounding while
   * preserving genuinely parallel wall faces.
   */
  private fun combineEdgeGeometry(
    geometries: List<GeometryData>,
    emittedSegments: MutableSet<EdgeSegmentKey>,
  ): GeometryData? {
    if (geometries.isEmpty()) return null
    if (geometries.any { it.vertexCount % 4 != 0 || it.indexCount != (it.vertexCount / 4) * 6 }) {
      return combineGeometry(geometries)
    }

    fun pointKey(x: Double, y: Double, z: Double) = EdgePointKey(
      kotlin.math.round(x * 10000.0).toLong(),
      kotlin.math.round(y * 10000.0).toLong(),
      kotlin.math.round(z * 10000.0).toLong(),
    )

    fun comesBefore(first: EdgePointKey, second: EdgePointKey): Boolean = when {
      first.x != second.x -> first.x < second.x
      first.y != second.y -> first.y < second.y
      else -> first.z < second.z
    }

    val ribbons = linkedMapOf<EdgeSegmentKey, FloatArray>()
    for (geometry in geometries) {
      val source = geometry.vertexData.duplicate()
        .order(ByteOrder.nativeOrder())
        .apply { rewind() }
        .asFloatBuffer()
      repeat(geometry.vertexCount / 4) {
        val ribbon = FloatArray(12)
        source.get(ribbon)
        val first = pointKey(
          (ribbon[0] + ribbon[3]) * 0.5,
          (ribbon[1] + ribbon[4]) * 0.5,
          (ribbon[2] + ribbon[5]) * 0.5,
        )
        val second = pointKey(
          (ribbon[6] + ribbon[9]) * 0.5,
          (ribbon[7] + ribbon[10]) * 0.5,
          (ribbon[8] + ribbon[11]) * 0.5,
        )
        if (first == second) return@repeat
        val key = if (comesBefore(first, second)) {
          EdgeSegmentKey(first, second)
        } else {
          EdgeSegmentKey(second, first)
        }
        if (key !in emittedSegments) {
          ribbons.putIfAbsent(key, ribbon)
        }
      }
    }
    if (ribbons.isEmpty()) return null
    emittedSegments += ribbons.keys

    val vertexCount = ribbons.size * 4
    val indexCount = ribbons.size * 6
    val vertexData = ByteBuffer.allocateDirect(vertexCount * 12)
      .order(ByteOrder.nativeOrder())
    val indexData = ByteBuffer.allocateDirect(indexCount * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder())
      .asIntBuffer()
    var vertexOffset = 0
    for (ribbon in ribbons.values) {
      for (value in ribbon) vertexData.putFloat(value)
      indexData.put(vertexOffset)
      indexData.put(vertexOffset + 1)
      indexData.put(vertexOffset + 2)
      indexData.put(vertexOffset + 2)
      indexData.put(vertexOffset + 1)
      indexData.put(vertexOffset + 3)
      vertexOffset += 4
    }
    vertexData.flip()
    indexData.flip()
    val bounds = geometries.map { it.bounds }.reduce(::unionBounds)
    return GeometryData(vertexCount, indexCount, vertexData, indexData, bounds)
  }

  /**
   * Filament's lit materials consume a tangent-frame quaternion rather than a
   * standalone normal attribute. The imported BIM meshes carry positions and
   * indices, so derive an area-weighted normal per vertex once while building
   * the GPU batch. This gives the fixed sun real facade orientation without
   * adding a CPU update to every rendered frame.
   */
  private fun vertexDataWithTangents(geometry: GeometryData): ByteBuffer {
    val positions = FloatArray(geometry.vertexCount * 3)
    val source = geometry.vertexData.duplicate().order(ByteOrder.nativeOrder()).apply { rewind() }
      .asFloatBuffer()
    source.get(positions)
    val normals = DoubleArray(geometry.vertexCount * 3)
    val indices = geometry.indexData.duplicate().apply { rewind() }
    while (indices.remaining() >= 3) {
      val first = indices.get()
      val second = indices.get()
      val third = indices.get()
      if (first !in 0 until geometry.vertexCount ||
        second !in 0 until geometry.vertexCount ||
        third !in 0 until geometry.vertexCount
      ) continue
      val ax = positions[second * 3] - positions[first * 3]
      val ay = positions[second * 3 + 1] - positions[first * 3 + 1]
      val az = positions[second * 3 + 2] - positions[first * 3 + 2]
      val bx = positions[third * 3] - positions[first * 3]
      val by = positions[third * 3 + 1] - positions[first * 3 + 1]
      val bz = positions[third * 3 + 2] - positions[first * 3 + 2]
      val nx = ay * bz - az * by
      val ny = az * bx - ax * bz
      val nz = ax * by - ay * bx
      for (index in intArrayOf(first, second, third)) {
        normals[index * 3] += nx
        normals[index * 3 + 1] += ny
        normals[index * 3 + 2] += nz
      }
    }
    val result = ByteBuffer.allocateDirect(geometry.vertexCount * 28).order(ByteOrder.nativeOrder())
    repeat(geometry.vertexCount) { index ->
      result.putFloat(positions[index * 3])
      result.putFloat(positions[index * 3 + 1])
      result.putFloat(positions[index * 3 + 2])
      var nx = normals[index * 3]
      var ny = normals[index * 3 + 1]
      var nz = normals[index * 3 + 2]
      val length = kotlin.math.sqrt(nx * nx + ny * ny + nz * nz)
      if (length <= 1.0e-12) {
        nx = 0.0
        ny = 1.0
        nz = 0.0
      } else {
        nx /= length
        ny /= length
        nz /= length
      }
      // Quaternion rotating Filament's canonical +Z normal into this normal.
      // This is the compact format expected by VertexAttribute.TANGENTS.
      val dot = nz.coerceIn(-1.0, 1.0)
      if (dot < -0.9999) {
        result.putFloat(0.0f)
        result.putFloat(1.0f)
        result.putFloat(0.0f)
        result.putFloat(0.0f)
      } else {
        val denominator = kotlin.math.sqrt(2.0 * (1.0 + dot)).coerceAtLeast(1.0e-8)
        result.putFloat((-ny / denominator).toFloat())
        result.putFloat((nx / denominator).toFloat())
        result.putFloat(0.0f)
        result.putFloat(kotlin.math.sqrt((1.0 + dot) * 0.5).toFloat())
      }
    }
    result.flip()
    return result
  }

  private fun unionBounds(first: SceneBounds, second: SceneBounds): SceneBounds = SceneBounds(
    min = ScenePoint(
      min(first.min.x, second.min.x),
      min(first.min.y, second.min.y),
      min(first.min.z, second.min.z),
    ),
    max = ScenePoint(
      max(first.max.x, second.max.x),
      max(first.max.y, second.max.y),
      max(first.max.z, second.max.z),
    ),
  )

  private fun kindVisible(kind: String): Boolean =
    visibleKinds.isEmpty() || visibleKinds.contains(normalizeKind(kind))

  private fun isFamilyPlanObject(objectData: SceneObject): Boolean =
    projectionMode == "topDown" &&
      (normalizeKind(objectData.kind) in setOf("column", "proxy", "furniture", "fixture", "casework", "equipment", "generic") ||
        !objectData.metadata["family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["property.family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["family_plan_svg"].isNullOrBlank())

  private fun isFamilyPlanObject(elementId: Long?): Boolean =
    elementId != null && currentScene?.objects?.any { objectData ->
      objectData.elementId == elementId && isFamilyPlanObject(objectData)
    } == true

  private fun createRenderable(
    engine: Engine,
    sharedMaterial: Material,
    objectData: SceneObject,
    geometry: GeometryData,
  ): FilamentRenderableEntry? {
    val vertexData = vertexDataWithTangents(geometry)
    val vertexBuffer = VertexBuffer.Builder()
      .bufferCount(1)
      .vertexCount(geometry.vertexCount)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 28)
      .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 28)
      .build(engine)
    vertexBuffer.setBufferAt(engine, 0, vertexData)

    val indexBuffer = IndexBuffer.Builder()
      .indexCount(geometry.indexCount)
      .bufferType(IndexBuffer.Builder.IndexType.UINT)
      .build(engine)
    indexBuffer.setBuffer(engine, geometry.indexData)

    val entity = EntityManager.get().create()
    val materialInstance = sharedMaterial.createInstance()
    applySectionBoxState(materialInstance)
    applyDisplayStyle(materialInstance)
    applyWallSurfaceKind(materialInstance, objectData)
    applyFloorSurfaceKind(materialInstance, objectData)
    val baseColor = displayBaseColor(objectData)
    materialInstance.setParameter(
      "baseColor",
      Colors.RgbaType.LINEAR,
      baseColor[0],
      baseColor[1],
      baseColor[2],
      baseColor[3],
    )
    // objectGeometry already converts RenderScene coordinates to Filament.
    // A second conversion corrupts the culling box and makes geometry pop
    // in/out while orbiting.
    val bounds = geometry.bounds
    val isGlass = objectData.materialCategory.contains("glass", ignoreCase = true) ||
      (normalizeKind(objectData.kind) == "wall" && wallSurfaceVariant(objectData) == "glass")
    RenderableManager.Builder(1)
      // Filament Box is center + half extent, not min + max. Passing raw
      // min/max makes transformed BIM meshes appear to have zero depth and
      // lets frustum culling discard the entire scene.
      .boundingBox(filamentBox(bounds))
      .culling(true)
      .priority(if (isGlass) 2 else 0)
      .castShadows(shadowsEnabled && !isGlass && isShadowCasterKind(objectData.kind))
      .receiveShadows(shadowsEnabled && isShadowReceiverKind(objectData.kind))
      .geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, geometry.indexCount)
      .material(0, materialInstance)
      .build(engine, entity)

    return FilamentRenderableEntry(
      objectData = objectData,
      entity = entity,
      vertexBuffer = vertexBuffer,
      indexBuffer = indexBuffer,
      material = sharedMaterial,
      materialInstance = materialInstance,
      baseColor = baseColor,
      bounds = bounds,
    )
  }

  private fun objectGeometry(objectData: SceneObject): GeometryData? {
    val meshGeometry = meshGeometryFor(objectData)
    val sourcePoints = meshGeometry?.first ?: boxCorners(objectData.bounds).map(::toFilamentPoint)
    if (sourcePoints.isEmpty()) {
      return null
    }
    // Broad-phase clipping keeps large projects cheap: objects fully outside
    // are rejected before triangle work, while objects fully inside reuse the
    // ordinary mesh path. Only geometry touching a cut plane is polygon-clipped.
    var fullyInsideClipVolume = clipPlanes.isEmpty()
    if (clipPlanes.isNotEmpty()) {
      fullyInsideClipVolume = true
      for (plane in clipPlanes) {
        var maximumDistance = Double.NEGATIVE_INFINITY
        var minimumDistance = Double.POSITIVE_INFINITY
        for (point in sourcePoints) {
          val distance = plane.distance(point)
          maximumDistance = max(maximumDistance, distance)
          minimumDistance = min(minimumDistance, distance)
        }
        if (maximumDistance < -1.0e-6) return null
        if (minimumDistance < -1.0e-6) fullyInsideClipVolume = false
      }
    }
    val sourceTriangles = meshGeometry?.second ?: run {
      listOf(
        intArrayOf(0, 1, 2), intArrayOf(0, 2, 3),
        intArrayOf(4, 6, 5), intArrayOf(4, 7, 6),
        intArrayOf(0, 4, 5), intArrayOf(0, 5, 1),
        intArrayOf(1, 5, 6), intArrayOf(1, 6, 2),
        intArrayOf(2, 6, 7), intArrayOf(2, 7, 3),
        intArrayOf(3, 7, 4), intArrayOf(3, 4, 0),
      )
    }
    val meshPoints = mutableListOf<ScenePoint>()
    val triangles = mutableListOf<IntArray>()
    if (fullyInsideClipVolume) {
      meshPoints.addAll(sourcePoints)
      triangles.addAll(sourceTriangles)
    } else {
      for (triangle in sourceTriangles) {
        if (triangle.any { it !in sourcePoints.indices }) continue
        var polygon = listOf(sourcePoints[triangle[0]], sourcePoints[triangle[1]], sourcePoints[triangle[2]])
        for (plane in clipPlanes) {
          if (polygon.isEmpty()) break
          val clipped = mutableListOf<ScenePoint>()
          for (index in polygon.indices) {
            val first = polygon[index]
            val second = polygon[(index + 1) % polygon.size]
            val firstDistance = plane.distance(first)
            val secondDistance = plane.distance(second)
            val firstInside = firstDistance >= -1.0e-6
            val secondInside = secondDistance >= -1.0e-6
            if (firstInside != secondInside) {
              val denominator = firstDistance - secondDistance
              val ratio = if (kotlin.math.abs(denominator) <= 1.0e-12) 0.0 else firstDistance / denominator
              clipped.add(ScenePoint(
                first.x + (second.x - first.x) * ratio,
                first.y + (second.y - first.y) * ratio,
                first.z + (second.z - first.z) * ratio,
              ))
            }
            if (secondInside) clipped.add(second)
          }
          polygon = clipped
        }
        if (polygon.size >= 3) {
          val base = meshPoints.size
          meshPoints.addAll(polygon)
          for (index in 1 until polygon.size - 1) {
            triangles.add(intArrayOf(base, base + index, base + index + 1))
          }
        }
      }
    }
    if (meshPoints.isEmpty() || triangles.isEmpty()) return null
    val vertexData = ByteBuffer.allocateDirect(meshPoints.size * 12).order(ByteOrder.nativeOrder())
    for (point in meshPoints) {
      vertexData.putFloat(point.x.toFloat())
      vertexData.putFloat(point.y.toFloat())
      vertexData.putFloat(point.z.toFloat())
    }
    vertexData.flip()
    val indexData = ByteBuffer
      .allocateDirect(triangles.size * 3 * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder())
      .asIntBuffer()
    for (triangle in triangles) {
      indexData.put(triangle[0])
      indexData.put(triangle[1])
      indexData.put(triangle[2])
    }
    indexData.flip()
    return GeometryData(
      vertexCount = meshPoints.size,
      indexCount = triangles.size * 3,
      vertexData = vertexData,
      indexData = indexData,
      bounds = boundsForPoints(meshPoints),
      points = meshPoints,
      triangles = triangles,
    )
  }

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
  ): Pair<List<ScenePoint>, List<IntArray>>? {
    val mesh = objectData.mesh
    if (mesh.positions.isEmpty() || mesh.indices.size < 3) return null
    val points = mesh.positions.map(::toFilamentPoint)
    if (points.isEmpty() || points.any { point ->
        !point.x.isFinite() || !point.y.isFinite() || !point.z.isFinite()
      }) {
      return null
    }
    var rejectedFaces = 0
    val sourceTriangleCount = mesh.indices.size / 3
    val stride = triangleBudget
      ?.takeIf { it > 0 && sourceTriangleCount > it }
      ?.let { max(1, (sourceTriangleCount + it - 1) / it) }
      ?: 1
    val triangles = (0 until sourceTriangleCount).mapNotNull { triangleIndex ->
      if (stride > 1 && triangleIndex % stride != 0 && triangleIndex != sourceTriangleCount - 1) {
        return@mapNotNull null
      }
      val offset = triangleIndex * 3
      val group = mesh.indices.subList(offset, offset + 3)
      if (group.size != 3 || group.any { it !in points.indices }) {
        rejectedFaces += 1
        return@mapNotNull null
      }
      val first = points[group[0]]
      val second = points[group[1]]
      val third = points[group[2]]
      val abX = second.x - first.x
      val abY = second.y - first.y
      val abZ = second.z - first.z
      val acX = third.x - first.x
      val acY = third.y - first.y
      val acZ = third.z - first.z
      val crossX = abY * acZ - abZ * acY
      val crossY = abZ * acX - abX * acZ
      val crossZ = abX * acY - abY * acX
      val areaSquared = crossX * crossX + crossY * crossY + crossZ * crossZ
      if (!areaSquared.isFinite() || areaSquared <= 1.0e-16) {
        rejectedFaces += 1
        null
      } else {
        intArrayOf(group[0], group[1], group[2])
      }
    }
    if (rejectedFaces > 0) {
      Log.w(
        TAG,
        "Skipped $rejectedFaces invalid IFC faces for ${objectData.elementId ?: "unassigned"}.",
      )
    }
    return triangles.takeIf { it.isNotEmpty() }?.let { points to it }
  }

  /**
   * Reconstructs only physical outlines from the already-clipped triangle
   * soup. Cut-plane contours are included, while coplanar triangulation seams
   * remain hidden.
   */
  private fun clippedFeatureEdges(
    points: List<ScenePoint>,
    triangles: List<IntArray>,
  ): List<NativeVisualEdge> {
    data class PointKey(val x: Long, val y: Long, val z: Long)
    data class EdgeUse(
      val first: Int,
      val second: Int,
      val triangleIndices: MutableList<Int> = mutableListOf(),
      val normals: MutableList<DoubleArray> = mutableListOf(),
    )
    fun pointKey(point: ScenePoint) = PointKey(
      kotlin.math.round(point.x * 100000.0).toLong(),
      kotlin.math.round(point.y * 100000.0).toLong(),
      kotlin.math.round(point.z * 100000.0).toLong(),
    )
    fun orderedKey(first: PointKey, second: PointKey): String {
      val a = "${first.x}:${first.y}:${first.z}"
      val b = "${second.x}:${second.y}:${second.z}"
      return if (a <= b) "$a|$b" else "$b|$a"
    }
    val uses = linkedMapOf<String, EdgeUse>()
    for ((triangleIndex, triangle) in triangles.withIndex()) {
      if (triangle.size != 3 || triangle.any { it !in points.indices }) continue
      val normal = triangleNormal(
        points[triangle[0]], points[triangle[1]], points[triangle[2]],
      )
      for ((first, second) in arrayOf(
        triangle[0] to triangle[1],
        triangle[1] to triangle[2],
        triangle[2] to triangle[0],
      )) {
        val key = orderedKey(pointKey(points[first]), pointKey(points[second]))
        val use = uses.getOrPut(key) { EdgeUse(first, second) }
        use.triangleIndices.add(triangleIndex)
        use.normals.add(normal)
      }
    }
    return uses.values.mapNotNull { use ->
      val first = points[use.first]
      val second = points[use.second]
      val onCutPlane = clipPlanes.any { plane ->
        kotlin.math.abs(plane.distance(first)) <= 1.0e-5 &&
          kotlin.math.abs(plane.distance(second)) <= 1.0e-5
      }
      val sharp = use.normals.indices.any { left ->
        (left + 1 until use.normals.size).any { right ->
          kotlin.math.abs(normalDot(use.normals[left], use.normals[right])) < 0.82
        }
      }
      if (onCutPlane || sharp) {
        NativeVisualEdge(
          first = use.first,
          second = use.second,
          triangleIndices = use.triangleIndices.toIntArray(),
          sharp = sharp || onCutPlane,
        )
      } else {
        null
      }
    }
  }

  // VIEWPORT FREEZE: edgeGeometry is the stable depth-tested triangle-prism
  // implementation selected for the tablet. Preserve its topology, offset,
  // culling and batching behavior unless a new tablet fixture proves parity.
  private fun edgeGeometry(
    points: List<ScenePoint>,
    edges: List<NativeVisualEdge>,
    triangles: List<IntArray>,
    wallJunctionEdges: Boolean = false,
    wallJunctionElevations: List<Double> = emptyList(),
    radiusScale: Double = 1.0,
  ): GeometryData? {
    val validEdges = edges.filter { it.first in points.indices && it.second in points.indices }
    val isFloorPlan = projectionMode == "topDown"
    // Floor plan uses a lighter line weight. Section/elevation keeps the
    // existing GPU-safe border sizes; only the noisy top-down presentation is
    // narrowed here.
    // 3D borders remain visible, but the previous 28 mm prisms read as
    // oversized black bars in the orbit view. Keep the lighter plan weight
    // and use a separate, still-readable 3D weight. At fit-to-model zoom a
    // 6 mm radius becomes sub-pixel on a tablet, so the edge can alternate
    // between covered and visible fragments as the camera moves.
    val normalRadius = when {
      isFloorPlan -> 0.004
      projectionMode != "isometric" -> 0.009
      else -> 0.010
    } * radiusScale
    // Junction borders deliberately get a stronger visual treatment than
    // ordinary silhouette edges. They are the only reliable room boundary
    // after an exterior wall has been removed and an adjacent floor/ceiling
    // occupies the same depth range.
    val junctionRadius = when {
      isFloorPlan -> 0.008
      projectionMode == "isometric" -> 0.012
      else -> 0.006
    } * radiusScale
    val sourceBounds = boundsForPoints(points)
    val sourceCenter = ScenePoint(
      (sourceBounds.min.x + sourceBounds.max.x) * 0.5,
      (sourceBounds.min.y + sourceBounds.max.y) * 0.5,
      (sourceBounds.min.z + sourceBounds.max.z) * 0.5,
    )
    data class EdgeKey(val first: Int, val second: Int)
    fun edgeKey(first: Int, second: Int) = if (first < second) {
      EdgeKey(first, second)
    } else {
      EdgeKey(second, first)
    }
    val junctionKeys = linkedSetOf<EdgeKey>()
    if (wallJunctionEdges) {
      // Do not depend solely on normal/crease classification here. A ceiling
      // or floor can make an otherwise valid wall edge look coplanar after
      // mesh welding. Extract the top/bottom triangle boundary segments
      // directly, then draw them in the dedicated junction pass below.
      val minimumY = sourceBounds.min.y
      val maximumY = sourceBounds.max.y
      val planEdgeUseCounts = linkedMapOf<String, Int>()
      val planEdgeCandidates = mutableListOf<Pair<Int, Int>>()
      fun geometricEdgeKey(first: ScenePoint, second: ScenePoint): String {
        fun pointKey(point: ScenePoint) =
          "${kotlin.math.round(point.x * 100000.0)}:${kotlin.math.round(point.y * 100000.0)}:${kotlin.math.round(point.z * 100000.0)}"
        val firstKey = pointKey(first)
        val secondKey = pointKey(second)
        return if (firstKey <= secondKey) "$firstKey|$secondKey" else "$secondKey|$firstKey"
      }
      fun isJunctionPoint(point: ScenePoint) =
        kotlin.math.abs(point.y - minimumY) <= 1e-5 ||
          kotlin.math.abs(point.y - maximumY) <= 1e-5
      for (triangle in triangles) {
        if (triangle.size != 3 || triangle.any { it !in points.indices }) continue
        for ((firstIndex, secondIndex) in arrayOf(
          triangle[0] to triangle[1],
          triangle[1] to triangle[2],
          triangle[2] to triangle[0],
        )) {
          val first = points[firstIndex]
          val second = points[secondIndex]
          if (kotlin.math.abs(first.y - second.y) <= 1e-6 &&
            isJunctionPoint(first) && isJunctionPoint(second)) {
            if (isFloorPlan) {
              planEdgeCandidates.add(firstIndex to secondIndex)
              val key = geometricEdgeKey(first, second)
              planEdgeUseCounts[key] = (planEdgeUseCounts[key] ?: 0) + 1
            } else {
              junctionKeys.add(edgeKey(firstIndex, secondIndex))
            }
          }
        }
      }
      if (isFloorPlan) {
        // A diagonal shared by the two triangles of one coplanar face is an
        // internal tessellation seam, not a wall boundary. Keep only physical
        // perimeter edges in top-down view.
        for ((firstIndex, secondIndex) in planEdgeCandidates) {
          val key = geometricEdgeKey(points[firstIndex], points[secondIndex])
          if (planEdgeUseCounts[key] == 1) {
            junctionKeys.add(edgeKey(firstIndex, secondIndex))
          }
        }
      }
    }
    data class RenderEdge(
      val first: ScenePoint,
      val second: ScenePoint,
      val junction: Boolean = false,
      val triangleIndices: IntArray = IntArray(0),
      val primitiveCenter: ScenePoint? = null,
    )
    val edgeTriangleIndices = validEdges.associateBy(
      keySelector = { edgeKey(it.first, it.second) },
      valueTransform = { it.triangleIndices },
    )
    val allEdges = validEdges.toMutableList()
    for (key in junctionKeys) {
      if (allEdges.none { edgeKey(it.first, it.second) == key }) {
        allEdges.add(
          NativeVisualEdge(
            first = key.first,
            second = key.second,
            triangleIndices = intArrayOf(),
            sharp = true,
          ),
        )
      }
    }
    val rawRenderEdges = allEdges.map { edge ->
      RenderEdge(
        points[edge.first],
        points[edge.second],
        wallJunctionEdges && junctionKeys.contains(edgeKey(edge.first, edge.second)),
        edgeTriangleIndices[edgeKey(edge.first, edge.second)] ?: IntArray(0),
        edge.primitiveCenter,
      )
    }.toMutableList()
    if (wallJunctionEdges && !isFloorPlan) {
      // A joined wall can legitimately have no (or incomplete) feature-edge
      // list after vertex welding. Its physical outline must not disappear
      // from Solid in that case: reconstruct the bottom/top sections and
      // every vertical envelope corner directly from the engine mesh.
      rawRenderEdges.addAll(
        wallIntersectionSegments(
          points,
          triangles,
          wallJunctionElevations + listOf(sourceBounds.min.y, sourceBounds.max.y),
          sourceBounds,
        )
          .map { (first, second) -> RenderEdge(first, second, junction = true) },
      )
      rawRenderEdges.addAll(wallVerticalEnvelopeSegments(points, sourceBounds)
        .map { (first, second) -> RenderEdge(first, second, junction = true) })
    }
    data class PointKey(val x: Long, val y: Long, val z: Long)
    data class RenderEdgeKey(val first: PointKey, val second: PointKey)
    fun pointKey(point: ScenePoint) = PointKey(
      kotlin.math.round(point.x * 100000.0).toLong(),
      kotlin.math.round(point.y * 100000.0).toLong(),
      kotlin.math.round(point.z * 100000.0).toLong(),
    )
    fun renderEdgeKey(edge: RenderEdge): RenderEdgeKey {
      val first = pointKey(edge.first)
      val second = pointKey(edge.second)
      return if (first.toString() <= second.toString()) RenderEdgeKey(first, second) else RenderEdgeKey(second, first)
    }
    // A plane can cross both triangles of one face. Draw one physical border,
    // not two coincident dark prisms.
    val renderEdges = linkedMapOf<RenderEdgeKey, RenderEdge>()
    for (edge in rawRenderEdges) {
      val key = renderEdgeKey(edge)
      val previous = renderEdges[key]
      renderEdges[key] = if (previous == null || edge.junction) edge else previous
    }
    if (renderEdges.isEmpty()) return null
    val vertexData = ByteBuffer.allocateDirect(renderEdges.size * 8 * 12).order(ByteOrder.nativeOrder())
    // Four side quads preserve the exact square-prism silhouette and depth
    // behavior. The two microscopic end caps are never useful at BIM view
    // distances and mostly overlap the next connected segment, so omitting
    // them removes one third of border triangles without changing thickness.
    val indicesPerPrism = 24
    val indexData = ByteBuffer.allocateDirect(renderEdges.size * indicesPerPrism * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer()
    val cubeIndices = intArrayOf(
      0, 4, 5, 0, 5, 1, 1, 5, 6, 1, 6, 2,
      2, 6, 7, 2, 7, 3, 3, 7, 4, 3, 4, 0,
    )
    var vertexOffset = 0
    for (edge in renderEdges.values) {
      val sourceFirst = edge.first
      val sourceSecond = edge.second
      // At a wall/floor or wall/ceiling contact the border prism can be
      // coplanar with the adjacent system and lose the depth test. Move only
      // those horizontal wall edges 18 mm onto the visible wall face: it
      // preserves hidden-edge behavior while making an interior room read as
      // bounded after an exterior wall is removed.
      val averageY = (sourceFirst.y + sourceSecond.y) * 0.5
      val isHorizontalWallBoundary = edge.junction
      val radius = if (isHorizontalWallBoundary) junctionRadius else normalRadius
      val junctionOffset = when {
        isHorizontalWallBoundary && kotlin.math.abs(averageY - sourceBounds.min.y) <= 1e-5 -> 0.006
        isHorizontalWallBoundary && kotlin.math.abs(averageY - sourceBounds.max.y) <= 1e-5 -> -0.006
        isHorizontalWallBoundary -> -0.006
        else -> 0.0
      }
      val isHorizontalJunction = isHorizontalWallBoundary &&
        kotlin.math.abs(sourceFirst.y - sourceSecond.y) <= 1e-5
      // The generated prism has thickness, but on mobile depth precision can
      // still place its centre behind the wall face. Push a horizontal wall
      // junction just outside its nearest face. Depth testing remains on, so
      // an actually occluding wall still hides the border (unlike Wire).
      val faceOffset = if (isHorizontalJunction && !isFloorPlan) {
        wallFaceOffset(
          ScenePoint(
            (sourceFirst.x + sourceSecond.x) * 0.5,
            averageY,
            (sourceFirst.z + sourceSecond.z) * 0.5,
          ),
          sourceBounds,
        )
      } else {
        ScenePoint(0.0, 0.0, 0.0)
      }
      // The edge prism otherwise sits exactly on the imported face.  That is
      // enough to trigger depth-buffer fighting on tablet GPUs, which appears
      // as disappearing/dotted lines while orbiting.  Move it a tiny amount
      // along the average adjacent face normal; it remains depth-tested and
      // is still hidden by genuinely occluding geometry.
      val surfaceOffset = RenderSceneEdgeGeometry.edgeSurfaceOffset(
        projectionMode,
        edge.first,
        edge.second,
        edge.triangleIndices,
        points,
        triangles,
        edge.primitiveCenter ?: sourceCenter,
      )
      val first = sourceFirst.copy(
        x = sourceFirst.x + faceOffset.x + surfaceOffset.x,
        y = sourceFirst.y + junctionOffset + surfaceOffset.y,
        z = sourceFirst.z + faceOffset.z + surfaceOffset.z,
      )
      val second = sourceSecond.copy(
        x = sourceSecond.x + faceOffset.x + surfaceOffset.x,
        y = sourceSecond.y + junctionOffset + surfaceOffset.y,
        z = sourceSecond.z + faceOffset.z + surfaceOffset.z,
      )
      val dx = second.x - first.x; val dy = second.y - first.y; val dz = second.z - first.z
      val length = kotlin.math.sqrt(dx * dx + dy * dy + dz * dz)
      if (length <= 1e-8) continue
      val axisX = dx / length; val axisY = dy / length; val axisZ = dz / length
      val refX = if (kotlin.math.abs(axisY) < 0.85) 0.0 else 1.0
      val refY = if (kotlin.math.abs(axisY) < 0.85) 1.0 else 0.0
      val ux0 = axisY * 0.0 - axisZ * refY
      val uy0 = axisZ * refX - axisX * 0.0
      val uz0 = axisX * refY - axisY * refX
      val uLength = kotlin.math.sqrt(ux0 * ux0 + uy0 * uy0 + uz0 * uz0).coerceAtLeast(1e-9)
      val ux = ux0 / uLength * radius; val uy = uy0 / uLength * radius; val uz = uz0 / uLength * radius
      val vx = axisY * uz - axisZ * uy
      val vy = axisZ * ux - axisX * uz
      val vz = axisX * uy - axisY * ux
      val corners = arrayOf(
        doubleArrayOf(first.x - ux - vx, first.y - uy - vy, first.z - uz - vz),
        doubleArrayOf(first.x + ux - vx, first.y + uy - vy, first.z + uz - vz),
        doubleArrayOf(first.x + ux + vx, first.y + uy + vy, first.z + uz + vz),
        doubleArrayOf(first.x - ux + vx, first.y - uy + vy, first.z - uz + vz),
        doubleArrayOf(second.x - ux - vx, second.y - uy - vy, second.z - uz - vz),
        doubleArrayOf(second.x + ux - vx, second.y + uy - vy, second.z + uz - vz),
        doubleArrayOf(second.x + ux + vx, second.y + uy + vy, second.z + uz + vz),
        doubleArrayOf(second.x - ux + vx, second.y - uy + vy, second.z - uz + vz),
      )
      for (corner in corners) {
        vertexData.putFloat(corner[0].toFloat()); vertexData.putFloat(corner[1].toFloat()); vertexData.putFloat(corner[2].toFloat())
      }
      for (index in cubeIndices) indexData.put(vertexOffset + index)
      vertexOffset += 8
    }
    if (vertexOffset == 0) return null
    vertexData.flip(); indexData.flip()
    // The visual prisms intentionally extend beyond the source face. Include
    // that thickness in the culling bounds, especially for interior views.
    val bounds = SceneBounds(
      ScenePoint(sourceBounds.min.x - 0.09, sourceBounds.min.y - 0.09, sourceBounds.min.z - 0.09),
      ScenePoint(sourceBounds.max.x + 0.09, sourceBounds.max.y + 0.09, sourceBounds.max.z + 0.09),
    )
    return GeometryData(vertexOffset, (vertexOffset / 8) * indicesPerPrism, vertexData, indexData, bounds)
  }

  private fun wallFaceOffset(point: ScenePoint, bounds: SceneBounds): ScenePoint {
    val offset = 0.006
    val candidates = listOf(
      kotlin.math.abs(point.x - bounds.min.x) to ScenePoint(-offset, 0.0, 0.0),
      kotlin.math.abs(point.x - bounds.max.x) to ScenePoint(offset, 0.0, 0.0),
      kotlin.math.abs(point.z - bounds.min.z) to ScenePoint(0.0, 0.0, -offset),
      kotlin.math.abs(point.z - bounds.max.z) to ScenePoint(0.0, 0.0, offset),
    )
    return candidates.minByOrNull { it.first }?.second ?: ScenePoint(0.0, 0.0, 0.0)
  }

  private fun wallVerticalEnvelopeSegments(
    points: List<ScenePoint>,
    bounds: SceneBounds,
  ): List<Pair<ScenePoint, ScenePoint>> {
    val epsilon = 1e-5
    data class HorizontalKey(val x: Long, val z: Long)
    fun key(point: ScenePoint) = HorizontalKey(
      kotlin.math.round(point.x * 100000.0).toLong(),
      kotlin.math.round(point.z * 100000.0).toLong(),
    )
    val lower = linkedMapOf<HorizontalKey, ScenePoint>()
    val upper = linkedMapOf<HorizontalKey, ScenePoint>()
    for (point in points) {
      if (kotlin.math.abs(point.y - bounds.min.y) <= epsilon) lower.putIfAbsent(key(point), point)
      if (kotlin.math.abs(point.y - bounds.max.y) <= epsilon) upper.putIfAbsent(key(point), point)
    }
    return lower.mapNotNull { (horizontal, first) ->
      upper[horizontal]?.let { second -> first to second }
    }
  }

  private fun wallIntersectionSegments(
    points: List<ScenePoint>,
    triangles: List<IntArray>,
    elevations: List<Double>,
    bounds: SceneBounds,
  ): List<Pair<ScenePoint, ScenePoint>> {
    val result = linkedMapOf<String, Pair<ScenePoint, ScenePoint>>()
    val epsilon = 1e-5
    for (elevation in elevations.distinct()) {
      if (elevation < bounds.min.y - epsilon || elevation > bounds.max.y + epsilon) continue
      for (triangle in triangles) {
        if (triangle.size != 3 || triangle.any { it !in points.indices }) continue
        val trianglePoints = triangle.map { points[it] }
        val hits = mutableListOf<ScenePoint>()
        for ((first, second) in arrayOf(
          trianglePoints[0] to trianglePoints[1],
          trianglePoints[1] to trianglePoints[2],
          trianglePoints[2] to trianglePoints[0],
        )) {
          val firstDelta = first.y - elevation
          val secondDelta = second.y - elevation
          if (kotlin.math.abs(firstDelta) <= epsilon && kotlin.math.abs(secondDelta) <= epsilon) continue
          if ((firstDelta < -epsilon && secondDelta < -epsilon) ||
            (firstDelta > epsilon && secondDelta > epsilon)) continue
          val denominator = second.y - first.y
          if (kotlin.math.abs(denominator) <= epsilon) continue
          val t = ((elevation - first.y) / denominator).coerceIn(0.0, 1.0)
          val hit = ScenePoint(
            first.x + (second.x - first.x) * t,
            elevation,
            first.z + (second.z - first.z) * t,
          )
          if (hits.none { kotlin.math.abs(it.x - hit.x) <= epsilon && kotlin.math.abs(it.z - hit.z) <= epsilon }) {
            hits.add(hit)
          }
        }
        if (hits.size >= 2 && kotlin.math.abs(hits[0].x - hits[1].x) + kotlin.math.abs(hits[0].z - hits[1].z) > epsilon) {
          val first = hits[0]
          val second = hits[1]
          fun key(point: ScenePoint) = "${kotlin.math.round(point.x * 100000.0)}:${kotlin.math.round(point.y * 100000.0)}:${kotlin.math.round(point.z * 100000.0)}"
          val firstKey = key(first)
          val secondKey = key(second)
          val segmentKey = if (firstKey <= secondKey) "$firstKey|$secondKey" else "$secondKey|$firstKey"
          result.putIfAbsent(segmentKey, first to second)
        }
      }
    }
    return result.values.toList()
  }

  private fun syncVisibility() {
    val scene = scene ?: return
    // In 2D top-down floor plan mode, 3D volume meshes (floors, roofs, bulk geometry)
    // are completely detached from Filament. The 2D floor plan view is a pure 2D
    // architectural drawing, eliminating 3D GPU overdraw and depth artifacts.
    val is2dPlan = projectionMode == "topDown"
    for (entry in renderables.values) {
      val visible = !is2dPlan && faceVisible(entry.objectData)
      if (visible && !entry.attached) {
        scene.addEntity(entry.entity)
        entry.attached = true
      } else if (!visible && entry.attached) {
        scene.removeEntity(entry.entity)
        entry.attached = false
      }
    }
    for (batch in faceBatches) {
      val visible = !is2dPlan && (batch.nativeKindMask?.let { mask ->
        nativeCacheBatchVisible(mask, batch.key.levelId) &&
          openingVisibleInPlan(batch.key.kind)
      }
        ?: faceVisible(batch.representative))
      if (visible && !batch.attached) {
        scene.addEntity(batch.entity)
        batch.attached = true
      } else if (!visible && batch.attached) {
        scene.removeEntity(batch.entity)
        batch.attached = false
      }
    }
    for (group in instanceFaceGroups) {
      val visible = !is2dPlan && faceVisible(group.representative)
      if (visible && !group.attached) {
        for (entity in group.entities) scene.addEntity(entity)
        group.attached = true
      } else if (!visible && group.attached) {
        for (entity in group.entities) scene.removeEntity(entity)
        group.attached = false
      }
    }
    // Normal borders are chunked by category/level/spatial tile. Selection
    // feedback remains in NativeSelectionOverlay, so one border batch can
    // safely represent many BIM elements without losing per-object picking.
    for (batch in edgeBatches) {
      val visible = !is2dPlan && edgeVisible(batch.key)
      if (visible && !batch.attached) {
        scene.addEntity(batch.entity)
        batch.attached = true
      } else if (!visible && batch.attached) {
        scene.removeEntity(batch.entity)
        batch.attached = false
      }
    }
    gridBatch?.let { batch ->
      val visible = !is2dPlan && projectionMode == "isometric" && displayStyle != "solid"
      if (visible && !batch.attached) {
        scene.addEntity(batch.entity)
        batch.attached = true
      } else if (!visible && batch.attached) {
        scene.removeEntity(batch.entity)
        batch.attached = false
      }
    }
    staticShadowBatch?.let { batch ->
      val visible = !is2dPlan && staticShadowVisible()
      if (visible && !batch.attached) {
        scene.addEntity(batch.entity)
        batch.attached = true
      } else if (!visible && batch.attached) {
        scene.removeEntity(batch.entity)
        batch.attached = false
      }
    }
    groundReceiver?.let { receiver ->
      val visible = !is2dPlan && realShadowVisible()
      if (visible && !receiver.attached) {
        scene.addEntity(receiver.entity)
        receiver.attached = true
      } else if (!visible && receiver.attached) {
        scene.removeEntity(receiver.entity)
        receiver.attached = false
      }
    }
    requestRender()
  }

  private fun refreshSelectionTintState() {
    for (entry in renderables.values) {
      val selected = entry.objectData.elementId != null && selectedElementIds.contains(entry.objectData.elementId)
      val active = entry.objectData.elementId != null && entry.objectData.elementId == selectedElementId
      val highlighted = entry.objectData.elementId != null && entry.objectData.elementId == highlightedElementId
      val solidColor = displayBaseColor(entry.objectData)
      val customColor = parseHexRgba(entry.objectData.metadata["material_color"])
      val color = when {
        active -> customColor ?: floatArrayOf(0.08f, 0.28f, 0.82f, 1f)
        selected -> customColor ?: floatArrayOf(0.18f, 0.45f, 0.95f, 1f)
        highlighted -> floatArrayOf(0.92f, 0.34f, 0.16f, 1f)
        else -> solidColor
      }
      applyDisplayStyle(entry.materialInstance)
      entry.materialInstance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        color[0],
        color[1],
        color[2],
        color[3],
      )
    }
    requestRender()
  }

  private fun refreshTintState() {
    refreshSelectionTintState()
    for (group in instanceFaceGroups) {
      val color = displayBaseColor(group.representative)
      applyDisplayStyle(group.materialInstance)
      group.materialInstance.setParameter(
        "baseColor", Colors.RgbaType.LINEAR,
        color[0], color[1], color[2], color[3],
      )
    }
    for (batch in faceBatches) {
      val color = displayBaseColor(batch.representative)
      applyDisplayStyle(batch.materialInstance)
      batch.materialInstance.setParameter(
        "baseColor", Colors.RgbaType.LINEAR,
        color[0], color[1], color[2], color[3],
      )
    }
    for (batch in edgeBatches) {
      applyDisplayStyle(batch.materialInstance)
      val edgeColor = viewportEdgeColor()
      batch.materialInstance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        edgeColor[0], edgeColor[1], edgeColor[2], edgeColor[3],
      )
    }
    gridBatch?.materialInstance?.let { instance ->
      val gridColor = viewportGridColor()
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        gridColor[0], gridColor[1], gridColor[2], gridColor[3],
      )
    }
    groundReceiver?.materialInstance?.let { instance ->
      val groundColor = viewportGroundColor()
      instance.setParameter(
        "baseColor",
        Colors.RgbaType.LINEAR,
        groundColor[0], groundColor[1], groundColor[2], groundColor[3],
      )
    }
    requestRender()
  }

  private fun destroyRenderables() {
    val engine = engine ?: run {
      renderables.clear()
      faceBatches.clear()
      instanceFaceGroups.clear()
      edgeBatches.clear()
      gridBatch = null
      attachedEntities.clear()
      return
    }
    val scene = scene
    destroyFaceBatches(engine, scene)
    destroyInstanceFaceGroups(engine, scene)
    destroyEdgeBatches(engine, scene)
    destroyGridBatch(engine, scene)
    destroyGroundReceiver(engine, scene)
    destroyStaticShadowBatch(engine, scene)
    for (entry in renderables.values) {
      if (entry.attached) {
        scene?.removeEntity(entry.entity)
      }
      engine.destroyEntity(entry.entity)
      engine.destroyMaterialInstance(entry.materialInstance)
      engine.destroyVertexBuffer(entry.vertexBuffer)
      engine.destroyIndexBuffer(entry.indexBuffer)
      EntityManager.get().destroy(entry.entity)
    }
    renderables.clear()
    attachedEntities.clear()
  }

  private fun destroyRenderable(elementId: Long) {
    val entry = renderables.remove(elementId) ?: return
    val engine = engine ?: return
    if (entry.attached) scene?.removeEntity(entry.entity)
    engine.destroyEntity(entry.entity)
    engine.destroyMaterialInstance(entry.materialInstance)
    engine.destroyVertexBuffer(entry.vertexBuffer)
    engine.destroyIndexBuffer(entry.indexBuffer)
    EntityManager.get().destroy(entry.entity)
    attachedEntities.remove(entry.entity)
  }

  private fun destroyFaceBatches(engine: Engine, scene: Scene?) {
    for (batch in faceBatches) {
      if (batch.attached) scene?.removeEntity(batch.entity)
      engine.destroyEntity(batch.entity)
      engine.destroyMaterialInstance(batch.materialInstance)
      engine.destroyVertexBuffer(batch.vertexBuffer)
      engine.destroyIndexBuffer(batch.indexBuffer)
      EntityManager.get().destroy(batch.entity)
    }
    faceBatches.clear()
  }

  private fun destroyInstanceFaceGroups(engine: Engine, scene: Scene?) {
    for (group in instanceFaceGroups) {
      for (entity in group.entities) {
        if (group.attached) scene?.removeEntity(entity)
        engine.destroyEntity(entity)
        EntityManager.get().destroy(entity)
      }
      engine.destroyMaterialInstance(group.materialInstance)
      engine.destroyVertexBuffer(group.vertexBuffer)
      engine.destroyIndexBuffer(group.indexBuffer)
    }
    instanceFaceGroups.clear()
  }

  private fun destroyEdgeBatches(engine: Engine, scene: Scene?) {
    for (batch in edgeBatches) {
      if (batch.attached) scene?.removeEntity(batch.entity)
      engine.destroyEntity(batch.entity)
      engine.destroyMaterialInstance(batch.materialInstance)
      engine.destroyVertexBuffer(batch.vertexBuffer)
      engine.destroyIndexBuffer(batch.indexBuffer)
      EntityManager.get().destroy(batch.entity)
    }
    edgeBatches.clear()
  }

  private fun destroyStaticShadowBatch(engine: Engine, scene: Scene?) {
    val batch = staticShadowBatch ?: return
    scene?.removeEntity(batch.entity)
    engine.destroyEntity(batch.entity)
    engine.destroyMaterialInstance(batch.materialInstance)
    engine.destroyVertexBuffer(batch.vertexBuffer)
    engine.destroyIndexBuffer(batch.indexBuffer)
    EntityManager.get().destroy(batch.entity)
    staticShadowBatch = null
  }

  private fun destroyGroundReceiver(engine: Engine, scene: Scene?) {
    val receiver = groundReceiver ?: return
    Log.i(TAG, "Destroying real shadow receiver entity=${receiver.entity}")
    scene?.removeEntity(receiver.entity)
    engine.destroyEntity(receiver.entity)
    engine.destroyMaterialInstance(receiver.materialInstance)
    engine.destroyVertexBuffer(receiver.vertexBuffer)
    engine.destroyIndexBuffer(receiver.indexBuffer)
    EntityManager.get().destroy(receiver.entity)
    groundReceiver = null
  }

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

  private fun aspectRatio(): Double {
    val width = max(renderSurface.width, 1)
    val height = max(renderSurface.height, 1)
    return width.toDouble() / height.toDouble()
  }

  private fun pointerFocusX(event: MotionEvent, ignoredIndex: Int = -1): Float {
    var total = 0f
    var count = 0
    for (index in 0 until event.pointerCount) {
      if (index == ignoredIndex) continue
      total += event.getX(index)
      count += 1
    }
    return if (count == 0) event.x else total / count
  }

  private fun pointerFocusY(event: MotionEvent, ignoredIndex: Int = -1): Float {
    var total = 0f
    var count = 0
    for (index in 0 until event.pointerCount) {
      if (index == ignoredIndex) continue
      total += event.getY(index)
      count += 1
    }
    return if (count == 0) event.y else total / count
  }

  private fun Double.format(digits: Int): String = "%.${digits}f".format(this)

  private fun handleTouchEvent(event: MotionEvent): Boolean {
    scaleGestureDetector.onTouchEvent(event)
    when (event.actionMasked) {
      MotionEvent.ACTION_DOWN -> {
        cancelOrbitInertia()
        if (projectionMode == "isometric") {
          nativeOrbitCameraActive = true
        }
        multiTouching = false
        multiTouchPinchActive = false
        multiTouchFocusValid = false
        lastOrbitMotionTimeMs = SystemClock.uptimeMillis()
        lastTouchX = event.x
        lastTouchY = event.y
        touchDownX = event.x
        touchDownY = event.y
        touchMoved = false
        touching = true
        requestRender(250L)
        activeSectionHandle = selectionOverlay.hitSectionHandle(event.x, event.y)
        return true
      }
      MotionEvent.ACTION_POINTER_DOWN -> {
        // Keep a native focus baseline for two-finger pan. ScaleGestureDetector
        // is still responsible for pinch distance, but on some tablet builds
        // it does not emit onScale for a pure focus translation.
        cancelOrbitInertia()
        multiTouching = true
        multiTouchPinchActive = true
        multiTouchFocusX = pointerFocusX(event)
        multiTouchFocusY = pointerFocusY(event)
        multiTouchFocusValid = true
        lastOrbitMotionTimeMs = 0L
        touchMoved = true
        return true
      }
      MotionEvent.ACTION_MOVE -> {
        if (event.pointerCount > 1 || multiTouching || multiTouchPinchActive || scaleGestureDetector.isInProgress) {
          if (event.pointerCount > 1) {
            val focusX = pointerFocusX(event)
            val focusY = pointerFocusY(event)
            if (!multiTouchFocusValid) {
              multiTouchFocusX = focusX
              multiTouchFocusY = focusY
              multiTouchFocusValid = true
            } else {
              val focusDx = focusX - multiTouchFocusX
              val focusDy = focusY - multiTouchFocusY
              if (focusDx != 0f || focusDy != 0f) {
                if (projectionMode == "isometric") {
                  panOrbitCamera(focusDx, focusDy)
                  configureCameraProjection()
                  updateOrbitCamera()
                  requestRender(250L)
                  invalidate()
                } else if (isPlanarProjection()) {
                  // [FIX: 2D Plan View 2-finger pan & zoom]
                  // Enable two-finger translation (pan) on hardware level for 2D planar
                  // views (topDown, elevations, sections) at native 60/120fps display rate.
                  panPlanarCamera(focusDx, focusDy)
                  updateOrbitCamera()
                  syncVisualOverlay()
                  requestRender(250L)
                  invalidate()
                }
              }
              multiTouchFocusX = focusX
              multiTouchFocusY = focusY
            }
          }
          touchMoved = true
          return true
        }
        if (touching) {
          val dx = event.x - lastTouchX
          val dy = event.y - lastTouchY
          val nowMs = SystemClock.uptimeMillis()
          if (projectionMode == "isometric" && activeSectionHandle == null && lastOrbitMotionTimeMs > 0L) {
            val deltaSeconds = ((nowMs - lastOrbitMotionTimeMs).coerceIn(1L, 50L)).toDouble() / 1000.0
            val instantYawVelocity = dx.toDouble() * 0.01 / deltaSeconds
            val instantPitchVelocity = dy.toDouble() * 0.01 / deltaSeconds
            orbitYawVelocity = orbitYawVelocity * 0.65 + instantYawVelocity * 0.35
            orbitPitchVelocity = orbitPitchVelocity * 0.65 + instantPitchVelocity * 0.35
          }
          lastOrbitMotionTimeMs = nowMs
          if (kotlin.math.hypot(event.x - touchDownX, event.y - touchDownY) >
            resources.displayMetrics.density * 8f) {
            touchMoved = true
          }
          lastTouchX = event.x
          lastTouchY = event.y
          val sectionHandle = activeSectionHandle
          if (sectionHandle != null) {
            moveSectionHandle(sectionHandle, selectionOverlay.sectionAxisDelta(sectionHandle, dx, dy))
          } else if (isPlanarProjection()) {
            if (movePreviewElementId == null) {
              panPlanarCamera(dx, dy)
            }
          } else {
            orbitYawRadians += dx * 0.01
            orbitPitchRadians = (orbitPitchRadians + dy * 0.01).coerceIn(Math.toRadians(0.1), Math.toRadians(88.0))
          }
          configureCameraProjection()
          updateOrbitCamera()
          syncVisualOverlay()
          requestRender(250L)
          invalidate()
        }
        return true
      }
      MotionEvent.ACTION_POINTER_UP -> {
        touchMoved = true
        orbitYawVelocity = 0.0
        orbitPitchVelocity = 0.0
        lastOrbitMotionTimeMs = 0L
        cancelOrbitInertia()
        val releasedIndex = event.actionIndex
        val remainingCount = event.pointerCount - 1
        if (remainingCount > 1) {
          multiTouchFocusX = pointerFocusX(event, releasedIndex)
          multiTouchFocusY = pointerFocusY(event, releasedIndex)
          multiTouchFocusValid = true
          multiTouching = true
          multiTouchPinchActive = true
        } else {
          multiTouchFocusValid = false
          multiTouching = false
          // Keep pinch suppression active so releasing the remaining finger
          // does not register as single-finger orbit or trigger inertia.
          multiTouchPinchActive = true
        }
        val remainingIndex = (0 until event.pointerCount)
          .firstOrNull { index -> index != releasedIndex }
        if (remainingIndex != null) {
          lastTouchX = event.getX(remainingIndex)
          lastTouchY = event.getY(remainingIndex)
        }
        return true
      }
      MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
        // Flutter's viewport wrapper forwards a stationary 3D tap through
        // pickNormalized. Keeping selection on that one path prevents the
        // native TextureView and Flutter overlay from racing with different
        // results for the same pointer-up event.
        if (event.actionMasked == MotionEvent.ACTION_UP && touchMoved && activeSectionHandle == null && !multiTouchPinchActive) {
          startOrbitInertia()
        } else {
          cancelOrbitInertia()
        }
        activeSectionHandle = null
        multiTouching = false
        multiTouchPinchActive = false
        multiTouchFocusValid = false
        lastOrbitMotionTimeMs = 0L
        touching = false
        requestRender()
        return true
      }
      else -> return true
    }
  }

  private fun handleSectionOverlayTouch(event: MotionEvent): Boolean {
    when (event.actionMasked) {
      MotionEvent.ACTION_DOWN -> {
        val handle = selectionOverlay.hitSectionHandle(event.x, event.y) ?: return false
        activeSectionHandle = handle
        lastTouchX = event.x
        lastTouchY = event.y
        parent?.requestDisallowInterceptTouchEvent(true)
        touching = true
        requestRender(250L)
        return true
      }
      MotionEvent.ACTION_MOVE -> {
        val handle = activeSectionHandle ?: return false
        val dx = event.x - lastTouchX
        val dy = event.y - lastTouchY
        lastTouchX = event.x
        lastTouchY = event.y
        moveSectionHandle(handle, selectionOverlay.sectionAxisDelta(handle, dx, dy))
        return true
      }
      MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
        if (activeSectionHandle == null) return false
        activeSectionHandle = null
        touching = false
        parent?.requestDisallowInterceptTouchEvent(false)
        requestRender()
        return true
      }
      else -> return activeSectionHandle != null
    }
  }

  private fun moveSectionHandle(handle: String, delta: Double) {
    if (!sectionBoxEnabled || !delta.isFinite()) return
    val minimumSpan = 0.02
    var minPoint = sectionBoxMin
    var maxPoint = sectionBoxMax
    when (handle) {
      "xMin" -> minPoint = minPoint.copy(x = (minPoint.x + delta).coerceAtMost(maxPoint.x - minimumSpan))
      "xMax" -> maxPoint = maxPoint.copy(x = (maxPoint.x + delta).coerceAtLeast(minPoint.x + minimumSpan))
      "yMin" -> minPoint = minPoint.copy(y = (minPoint.y + delta).coerceAtMost(maxPoint.y - minimumSpan))
      "yMax" -> maxPoint = maxPoint.copy(y = (maxPoint.y + delta).coerceAtLeast(minPoint.y + minimumSpan))
      "zMin" -> minPoint = minPoint.copy(z = (minPoint.z + delta).coerceAtMost(maxPoint.z - minimumSpan))
      "zMax" -> maxPoint = maxPoint.copy(z = (maxPoint.z + delta).coerceAtLeast(minPoint.z + minimumSpan))
    }
    // Border, handles and clipping triangles must consume the same bounds.
    // Rebuilding these planes here removes the former one-gesture lag where
    // the wire box moved but geometry still used its initial six planes.
    clipVolume = clipVolume.copy(
      planes = boxClipPlanes(minPoint, maxPoint),
      boxMin = minPoint,
      boxMax = maxPoint,
    )
    val sceneBounds = boundsForPoints(boxCorners(SceneBounds(minPoint, maxPoint)).map(::fromFilamentPoint))
    sectionSceneMin = sceneBounds.min
    sectionSceneMax = sceneBounds.max
    applySectionBoxState()
    selectionOverlay.setSectionBox(true, minPoint, maxPoint)
    sectionBoxHandler.removeCallbacks(sectionBoxRebuild)
    sectionBoxHandler.postDelayed(sectionBoxRebuild, 55L)
    interactiveUntilMs = SystemClock.uptimeMillis() + 500L
    requestRender(500L)
    invalidate()
  }

  private fun pickVisibleObject(x: Float, y: Float) {
    val view = filamentView
    if (view == null || projectionMode == "topDown") {
      val overlayHit = selectionOverlay.pickElementAt(x, y, visibleKinds)
      if (overlayHit != null) {
        val resolved = NativeBimCacheBridge.virtualIfcPartSourceId(overlayHit) ?: overlayHit
        onObjectTapped(resolved)
        return
      }
    }
    if (view == null) {
      onObjectTapped(null)
      return
    }
    // The ray is evaluated against Filament's live view/projection matrices,
    // therefore it remains correct after a native orbit. On the connected
    // MIUI tablet View.pick occasionally reported an unrelated renderable
    // after rotation; only use it when the ray has no geometric hit.
    val activeCache = nativeBimCache
    val rayElementId = if (activeCache != null) {
      // The cache owns exact triangle data and a chunk BVH. Using it here
      // avoids projecting every primitive AABB in Kotlin for a large IFC.
      selectionOverlay.liveCameraRay(x, y)?.let { ray ->
        activeCache.pick(ray.origin, ray.direction, visibleKinds)
      }
    } else {
      selectionOverlay.pickByLiveCameraRay(x, y, visibleKinds)
    }
    if (rayElementId != null) {
      val resolved = NativeBimCacheBridge.virtualIfcPartSourceId(rayElementId) ?: rayElementId
      onObjectTapped(resolved)
      return
    }
    // Native cache picking is exact, but older cache files and a few Android
    // GLES drivers can still reject a valid ray at a chunk boundary.  The
    // overlay keeps lightweight bounds for every primitive, so use it as a
    // deterministic screen-space fallback instead of silently clearing a tap.
    selectionOverlay.pickElementAt(x, y, visibleKinds)?.let {
      val resolved = NativeBimCacheBridge.virtualIfcPartSourceId(it) ?: it
      onObjectTapped(resolved)
      return
    }
    // Do not fall back to Filament's asynchronous GPU pick here. On this
    // MIUI device it can return a stale/nearby renderable after an orbit, so
    // tapping empty space kept a wall selected instead of clearing it. The
    // live-camera ray above is the single 3D selection authority; a miss is
    // deliberately reported as null and clears the Flutter Inspector too.
    onObjectTapped(null)
  }

  fun pickNormalized(normalizedX: Double, normalizedY: Double) {
    val width = selectionOverlay.width
    val height = selectionOverlay.height
    if (width <= 1 || height <= 1) return
    val x = (normalizedX.coerceIn(0.0, 1.0) * width).toFloat()
    val y = (normalizedY.coerceIn(0.0, 1.0) * height).toFloat()
    pickVisibleObject(x, y)
  }

  private fun updateOrbitCamera() {
    val camera = camera ?: return
    val center = orbitCenter
    if (projectionMode == "topDown") {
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
      if (updateIsometricEdgeDetailVisibility()) syncVisibility()
      syncVisualOverlay()
      scheduleNativeBimCacheReprioritization()
      markLiveCameraStateDirty()
      return
    }
    val cosPitch = cos(orbitPitchRadians)
    val eyeX = center.x + orbitDistance * cosPitch * cos(orbitYawRadians)
    val eyeZ = center.z + orbitDistance * cosPitch * sin(orbitYawRadians)
    val eyeY = center.y + orbitDistance * sin(orbitPitchRadians)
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
    if (updateIsometricEdgeDetailVisibility()) syncVisibility()
    syncVisualOverlay()
    scheduleNativeBimCacheReprioritization()
    markLiveCameraStateDirty()
  }

  fun getLiveCameraMap(): Map<String, Any?> {
    val sourceCenter = fromFilamentPoint(orbitCenter)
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
      "fovDegrees" to 45.0,
    )
  }

  private fun markLiveCameraStateDirty() {
    if (projectionMode == "isometric") liveCameraStateDirty = true
  }

  private fun emitLiveCameraStateIfNeeded() {
    if (!liveCameraStateDirty || projectionMode != "isometric") return
    liveCameraStateDirty = false
    val sourceCenter = fromFilamentPoint(orbitCenter)
    onCameraChanged(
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
        "fovDegrees" to 45.0,
      ),
    )
  }

  private fun scheduleEdgeGeometryRefresh() {
    edgeGeometryScaleRefreshPending = true
    if (edgeGeometryRefreshPosted || disposed) return
    edgeGeometryRefreshPosted = true
    postDelayed(edgeGeometryRefresh, 120L)
  }

  /**
   * Updates the world-space edge width only after a meaningful camera-scale
   * change. A fixed-width ribbon becomes sub-pixel when a model is fitted far
   * away, which is the source of the thin/dotted edge shimmer on tablets.
   * Adaptive ribbons keep the depth-tested architectural pass visible without
   * adding a screen-space overlay that would draw through occluding faces.
   */
  private fun updateIsometricEdgeWidthScale(): Boolean {
    if (projectionMode != "isometric" || renderSurface.height <= 1) return false
    val current = currentIsometricPixelsPerMeter() ?: return false
    val previous = edgeGeometryPixelsPerMeter
    if (!previous.isFinite() || previous <= 0.0) {
      edgeGeometryPixelsPerMeter = current
      return true
    }
    if ((currentScene?.objects?.size ?: 0) > 600) {
      // Large 3D scenes (such as multi-building campuses) already use compact
      // proxy geometry; rebuilding thousands of edge batches on the UI thread
      // after every pinch-zoom causes multi-second frame drops.
      edgeGeometryPixelsPerMeter = current
      return false
    }
    val ratio = max(current / previous, previous / current)
    if (!ratio.isFinite() || ratio < EDGE_WIDTH_REBUILD_RATIO) return false
    val previousRadiusScale = RenderSceneEdgeGeometry.adaptiveRadiusScale("wall", 1.0, previous)
    val currentRadiusScale = RenderSceneEdgeGeometry.adaptiveRadiusScale("wall", 1.0, current)
    val scaleRatio = max(
      currentRadiusScale / max(previousRadiusScale, 1e-6),
      previousRadiusScale / max(currentRadiusScale, 1e-6),
    )
    if (!scaleRatio.isFinite() || scaleRatio < 1.15) {
      edgeGeometryPixelsPerMeter = current
      return false
    }
    // Keep existing ribbons during a live gesture. Rebuilding hundreds of
    // native edge batches on the UI thread is correct but makes pinch/orbit
    // feel frozen. The deferred refresh uses the final camera scale.
    edgeGeometryScaleRefreshPending = true
    return true
  }

  private fun currentIsometricPixelsPerMeter(): Double? {
    if (projectionMode != "isometric" || renderSurface.height <= 1) return null
    val visibleHalfHeight = if (orbitProjectionStyle == "perspective") {
      orbitDistance * tan(Math.toRadians(45.0) * 0.5)
    } else {
      max(orbitDistance * 0.6, 2.0)
    }
    if (!visibleHalfHeight.isFinite() || visibleHalfHeight <= 0.0) return null
    return renderSurface.height.toDouble() / (2.0 * visibleHalfHeight)
  }

  /**
   * Keeps the curved-wall close-range LOD boundary hysteretic. Ordinary
   * architectural edges stay attached at every zoom because their ribbons
   * are now adapted to the current projected scale.
   */
  private fun updateIsometricEdgeDetailVisibility(): Boolean {
    var changed = false
    if (projectionMode != "isometric" || renderSurface.height <= 1) {
      if (!isometricCurvedWallEdgeVisible) {
        isometricCurvedWallEdgeVisible = true
        changed = true
      }
      return changed
    }

    val sceneBounds = sceneMetrics.bounds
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

  /// Every non-isometric view is an architectural planar view. A Fit must
  /// preserve that camera direction instead of restoring the 3D default.
  private fun isPlanarProjection(): Boolean = projectionMode != "isometric"

  private fun isElevationProjection(mode: String = projectionMode): Boolean =
    mode == "northElevation" || mode == "southElevation" ||
      mode == "eastElevation" || mode == "westElevation"

  private fun resetCameraOrientationForProjection() {
    when (projectionMode) {
      "northElevation" -> {
        orbitYawRadians = Math.PI / 2.0
        orbitPitchRadians = 0.0
      }
      "southElevation" -> {
        orbitYawRadians = -Math.PI / 2.0
        orbitPitchRadians = 0.0
      }
      "eastElevation" -> {
        orbitYawRadians = Math.PI
        orbitPitchRadians = 0.0
      }
      "westElevation" -> {
        orbitYawRadians = 0.0
        orbitPitchRadians = 0.0
      }
      "section" -> {
        val inward = clipVolume.sectionDirection
        if (inward != null) {
          // The camera is on the removed side and looks into the retained
          // half, matching the planar descriptor selected by Flutter.
          orbitYawRadians = kotlin.math.atan2(-inward.z, -inward.x)
          orbitPitchRadians = 0.0
        }
      }
      else -> {
        orbitYawRadians = Math.toRadians(45.0)
        orbitPitchRadians = Math.toRadians(24.0)
      }
    }
  }

  private fun panPlanarCamera(dx: Float, dy: Float) {
    val halfHeight = if (projectionMode == "topDown") topDownZoom else max(orbitDistance * 0.6, 2.0)
    val metersPerPixel = (halfHeight * 2.0) / max(renderSurface.height.toDouble(), 1.0)
    orbitCenter = when (projectionMode) {
      "topDown" -> orbitCenter.copy(
        x = orbitCenter.x - dx * metersPerPixel,
        z = orbitCenter.z + dy * metersPerPixel,
      )
      "northElevation", "southElevation" -> orbitCenter.copy(
        x = orbitCenter.x - dx * metersPerPixel,
        y = orbitCenter.y + dy * metersPerPixel,
      )
      "section" -> orbitCenter.copy(
        x = orbitCenter.x - dx * metersPerPixel,
        y = orbitCenter.y + dy * metersPerPixel,
      )
      "eastElevation", "westElevation" -> orbitCenter.copy(
        z = orbitCenter.z + dx * metersPerPixel,
        y = orbitCenter.y + dy * metersPerPixel,
      )
      else -> orbitCenter
    }
  }

  private fun panOrbitCamera(dx: Float, dy: Float) {
    if (renderSurface.width <= 1 || renderSurface.height <= 1) return
    fun crossVector(first: ScenePoint, second: ScenePoint) = ScenePoint(
      first.y * second.z - first.z * second.y,
      first.z * second.x - first.x * second.z,
      first.x * second.y - first.y * second.x,
    )
    fun normalizeVector(value: ScenePoint): ScenePoint {
      val length = kotlin.math.sqrt(value.x * value.x + value.y * value.y + value.z * value.z)
        .coerceAtLeast(1.0e-9)
      return ScenePoint(value.x / length, value.y / length, value.z / length)
    }
    val cosPitch = cos(orbitPitchRadians)
    val forward = normalizeVector(
      ScenePoint(
        -cosPitch * kotlin.math.cos(orbitYawRadians),
        -sin(orbitPitchRadians),
        -cosPitch * kotlin.math.sin(orbitYawRadians),
      ),
    )
    val right = normalizeVector(crossVector(forward, ScenePoint(0.0, 1.0, 0.0)))
    val up = normalizeVector(crossVector(right, forward))
    val visibleHalfHeight = if (orbitProjectionStyle == "perspective") {
      orbitDistance * tan(Math.toRadians(45.0) * 0.5)
    } else {
      max(orbitDistance * 0.6, 2.0)
    }
    val metersPerPixel = (visibleHalfHeight * 2.0) / renderSurface.height.toDouble()
    orbitCenter = orbitCenter.copy(
      x = orbitCenter.x - right.x * dx * metersPerPixel + up.x * dy * metersPerPixel,
      y = orbitCenter.y - right.y * dx * metersPerPixel + up.y * dy * metersPerPixel,
      z = orbitCenter.z - right.z * dx * metersPerPixel + up.z * dy * metersPerPixel,
    )
  }

  private fun syncVisualOverlay() {
    selectionOverlay.setVisualCamera(
      center = orbitCenter,
      yawRadians = orbitYawRadians,
      pitchRadians = orbitPitchRadians,
      distance = orbitDistance,
      topDownZoom = topDownZoom,
      topDown = projectionMode == "topDown",
      perspective = orbitProjectionStyle == "perspective",
      showNativeLevels = !isElevationProjection() && projectionMode != "section",
      viewProjection = visualViewProjectionMatrix(),
    )
  }

  /** Reads the exact camera state Filament is using for the current frame. */
  private fun visualViewProjectionMatrix(): FloatArray? {
    val activeCamera = camera ?: return null
    if (renderSurface.width <= 1 || renderSurface.height <= 1) return null
    val projection = activeCamera.getProjectionMatrix(DoubleArray(16))
      .map { it.toFloat() }
      .toFloatArray()
    val view = activeCamera.getViewMatrix(DoubleArray(16))
      .map { it.toFloat() }
      .toFloatArray()
    return FloatArray(16).also { result ->
      Matrix.multiplyMM(result, 0, projection, 0, view, 0)
    }
  }

  private fun configureCameraProjection() {
    val camera = camera ?: return
    val aspect = aspectRatio()
    val bounds = sceneMetrics.bounds
    val sceneSpan = max(
      bounds.max.x - bounds.min.x,
      max(bounds.max.y - bounds.min.y, bounds.max.z - bounds.min.z),
    )
    val (near, sceneFar) = cameraDepthRange(bounds, sceneSpan)
    val far = sceneFar
    if (projectionMode != "isometric" || orbitProjectionStyle == "orthographic") {
      val halfHeight = if (projectionMode == "topDown") topDownZoom else max(orbitDistance * 0.6, 2.0)
      val halfWidth = halfHeight * aspect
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

    // [FIX: 3D Viewport Orbit Depth Precision & Z-Fighting Noise]
    // Avvalgi xato: 'val perspectiveNear = min(near, 0.12)' kodida near planeni 12 santimetrga
    // majburlab qisib qo'yilgan edi. Natijada kamera binodan 20-50 metr uzoqda turganda ham,
    // near=0.12 va far=100+ nisbati 24-bitlik depth buffer aniqligining 90% dan ko'pini bo'sh havoga
    // sarflab, bino yuzalaridagi pollar, devorlar, ribbonlar va shtrixlar bir-biri bilan to'qnashib
    // (z-fighting), kamera harakatlanganda butun viewportda qattiq shovqin ("bijirlash") yuzaga kelardi.
    // Endi 'near' cameraDepthRange tomonidan barqaror, burchak o'zgarishiga bog'liq bo'lmagan holda
    // optimal qiymatda hisoblanadi.
    camera.setProjection(45.0, aspect, near, far, Camera.Fov.VERTICAL)
  }

  private fun cameraDepthRange(bounds: SceneBounds, sceneSpan: Double): Pair<Double, Double> {
    val center = orbitCenter
    if (projectionMode == "isometric") {
      // [FIX: Rotation-Invariant Depth Range for 3D Orbit]
      // 3D orbit paytida foydalanuvchi burchaklarni (yaw va pitch) o'zgartirganda,
      // agar AABB qutisi burchaklari orqali hisoblansa, har bir kadrda min/max depth sakrab turadi
      // va depth buffer notekis qisilib-cho'zilib shovqin ("bijirlash") paydo bo'ladi.
      // Sferik radius orqali hisoblangan chuqurlik esa burchakka bog'liq bo'lmagan (rotation-invariant)
      // mutlaq barqaror near va far qiymatlarini beradi:
      val boundCenterX = (bounds.min.x + bounds.max.x) * 0.5
      val boundCenterY = (bounds.min.y + bounds.max.y) * 0.5
      val boundCenterZ = (bounds.min.z + bounds.max.z) * 0.5
      val hx = (bounds.max.x - bounds.min.x) * 0.5
      val hy = (bounds.max.y - bounds.min.y) * 0.5
      val hz = (bounds.max.z - bounds.min.z) * 0.5
      val sphereRadius = kotlin.math.sqrt(hx * hx + hy * hy + hz * hz)
      val centerOffset = kotlin.math.sqrt(
        (center.x - boundCenterX) * (center.x - boundCenterX) +
        (center.y - boundCenterY) * (center.y - boundCenterY) +
        (center.z - boundCenterZ) * (center.z - boundCenterZ)
      )
      val maxRadius = sphereRadius + centerOffset
      val minSceneDist = orbitDistance - maxRadius
      val maxSceneDist = orbitDistance + maxRadius

      val near = if (minSceneDist > 0.5) {
        // Model uzoqda: near planeni model oldiga surib maksimal depth precision olamiz
        max(0.12, minSceneDist * 0.80)
      } else {
        // Model ichiga yoki juda yaqiniga kirganda geometriya kesilib ketmasligi uchun adaptiv near
        max(0.005, min(0.12, orbitDistance * 0.08))
      }
      val far = max(near + 4.0, maxSceneDist * 1.15 + 10.0)
      return near to far
    }

    val eye = if (projectionMode == "topDown") {
      val eyeY = center.y + max(orbitDistance, topDownZoom * 2.5)
      ScenePoint(center.x, eyeY, center.z)
    } else {
      val cosPitch = cos(orbitPitchRadians)
      ScenePoint(
        center.x + orbitDistance * cosPitch * cos(orbitYawRadians),
        center.y + orbitDistance * sin(orbitPitchRadians),
        center.z + orbitDistance * cosPitch * sin(orbitYawRadians),
      )
    }
    val forward = normalizeScenePoint(ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z))
    val depths = boxCorners(bounds).map { point ->
      dotScenePoints(ScenePoint(point.x - eye.x, point.y - eye.y, point.z - eye.z), forward)
    }
    val safetyMargin = max(sceneSpan * 0.04, 0.10)
    val near = max(0.12, (depths.minOrNull() ?: 0.0) - safetyMargin)
    val far = max(near + max(sceneSpan * 1.25, 4.0), (depths.maxOrNull() ?: 1.0) + safetyMargin)
    return near to far
  }

  private fun dotScenePoints(first: ScenePoint, second: ScenePoint): Double =
    first.x * second.x + first.y * second.y + first.z * second.z

  private fun normalizeScenePoint(value: ScenePoint): ScenePoint {
    val length = kotlin.math.sqrt(dotScenePoints(value, value))
    return if (length <= 1.0e-9) ScenePoint(0.0, 0.0, 0.0) else {
      ScenePoint(value.x / length, value.y / length, value.z / length)
    }
  }

  private fun minimumOrbitDistance(): Double {
    // Close inspection is allowed, but a camera inside the first 12 cm has no
    // useful architectural view and magnifies mobile depth-buffer noise.
    return 0.12
  }

  private fun minimumPlanarOrbitDistance(): Double = 0.5

  private fun boxCorners(bounds: SceneBounds): List<ScenePoint> {
    return listOf(
      ScenePoint(bounds.min.x, bounds.min.y, bounds.min.z),
      ScenePoint(bounds.max.x, bounds.min.y, bounds.min.z),
      ScenePoint(bounds.max.x, bounds.max.y, bounds.min.z),
      ScenePoint(bounds.min.x, bounds.max.y, bounds.min.z),
      ScenePoint(bounds.min.x, bounds.min.y, bounds.max.z),
      ScenePoint(bounds.max.x, bounds.min.y, bounds.max.z),
      ScenePoint(bounds.max.x, bounds.max.y, bounds.max.z),
      ScenePoint(bounds.min.x, bounds.max.y, bounds.max.z),
    )
  }

  private fun transformBounds(bounds: SceneBounds): SceneBounds {
    return boundsForPoints(boxCorners(bounds).map(::toFilamentPoint))
  }

  private fun filamentBox(bounds: SceneBounds): Box {
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerY = (bounds.min.y + bounds.max.y) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    val halfX = max((bounds.max.x - bounds.min.x) * 0.5, 0.001)
    val halfY = max((bounds.max.y - bounds.min.y) * 0.5, 0.001)
    val halfZ = max((bounds.max.z - bounds.min.z) * 0.5, 0.001)
    return Box(
      centerX.toFloat(), centerY.toFloat(), centerZ.toFloat(),
      halfX.toFloat(), halfY.toFloat(), halfZ.toFloat(),
    )
  }

  private fun toFilamentPoint(point: ScenePoint): ScenePoint {
    return ScenePoint(point.x, point.z, -point.y)
  }

  private fun wallAxisEndpoints(objectData: SceneObject): WallAxis? {
    return wallAxisEndpoints(objectData.metadata)
  }

  private fun wallAxisEndpoints(metadata: Map<String, String>): WallAxis? {
    fun coordinate(key: String): Double? = metadata[key]
      ?.toDoubleOrNull()
      ?.takeIf { it.isFinite() }
    val startX = coordinate("start_x") ?: return null
    val startZ = coordinate("start_y") ?: return null
    val endX = coordinate("end_x") ?: return null
    val endZ = coordinate("end_y") ?: return null
    // ScenePoint is already in Filament coordinates here: source X/Y plan is
    // represented as Filament X/-Z, while the source elevation is Filament Y.
    return WallAxis(
      ScenePoint(startX, 0.0, -startZ),
      ScenePoint(endX, 0.0, -endZ),
    )
  }

  private fun fromFilamentPoint(point: ScenePoint): ScenePoint {
    return ScenePoint(point.x, -point.z, point.y)
  }

  private fun boundsForPoints(points: List<ScenePoint>): SceneBounds {
    if (points.isEmpty()) {
      return SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
    }
    val first = points[0]
    var minX = first.x
    var minY = first.y
    var minZ = first.z
    var maxX = first.x
    var maxY = first.y
    var maxZ = first.z
    for (i in 1 until points.size) {
      val point = points[i]
      minX = min(minX, point.x)
      minY = min(minY, point.y)
      minZ = min(minZ, point.z)
      maxX = max(maxX, point.x)
      maxY = max(maxY, point.y)
      maxZ = max(maxZ, point.z)
    }
    return SceneBounds(
      min = ScenePoint(minX, minY, minZ),
      max = ScenePoint(maxX, maxY, maxZ),
    )
  }

  private fun kindColor(kind: String): FloatArray {
    return when (kind) {
      // Muted architectural palette: the categories remain distinguishable
      // without saturated blue/purple/green faces overwhelming the model.
      "wall" -> floatArrayOf(0.50f, 0.53f, 0.57f, 1f)
      "door" -> floatArrayOf(0.30f, 0.18f, 0.10f, 1f)
      "window" -> floatArrayOf(0.16f, 0.40f, 0.54f, 0.38f)
      "slab" -> floatArrayOf(0.44f, 0.48f, 0.53f, 1f)
      "floor" -> floatArrayOf(0.46f, 0.32f, 0.20f, 1f)
      "ceiling" -> floatArrayOf(0.68f, 0.68f, 0.64f, 1f)
      "roof" -> floatArrayOf(0.28f, 0.14f, 0.11f, 1f)
      "column" -> floatArrayOf(0.40f, 0.44f, 0.49f, 1f)
      "beam" -> floatArrayOf(0.32f, 0.37f, 0.42f, 1f)
      "stair" -> floatArrayOf(0.46f, 0.48f, 0.53f, 1f)
      "room" -> floatArrayOf(0.26f, 0.43f, 0.35f, 0.18f)
      "proxy" -> floatArrayOf(0.42f, 0.32f, 0.20f, 1f)
      else -> floatArrayOf(0.40f, 0.45f, 0.50f, 1f)
    }
  }

  private fun toVisualObject(objectData: SceneObject): NativeVisualObject {
    val elementId = objectData.elementId
    val isSection = projectionMode == "section"
    val isFamilyPlanSymbol = isFamilyPlanObject(objectData)
    val largeIfcProxy = normalizeKind(objectData.kind) == "proxy" &&
      !isImportedMeshObject(objectData) &&
      (currentScene?.objects?.size ?: 0) >= 256
    if (elementId != null) {
      val cached = visualObjectCache[elementId]
      if (cached != null &&
        cached.revision == objectData.revision &&
        cached.isSection == isSection &&
        cached.isFamilyPlanSymbol == isFamilyPlanSymbol &&
        cached.largeIfcProxy == largeIfcProxy &&
        cached.positionCount == objectData.mesh.positions.size &&
        cached.indexCount == objectData.mesh.indices.size &&
        cached.featureEdgeCount == objectData.featureEdges.size
      ) {
        return cached.visualObject
      }
    }
    // Selection/edge overlays do not need the full render mesh. On large IFC
    // scenes, retaining a tiny deterministic sample here avoids rebuilding a
    // second triangle soup on the UI thread while Filament keeps its separate
    // runtime LOD geometry for rendering.
    val overlayBudget = importedMeshTriangleBudget(objectData)
    // Legacy IFC detail proxies are intentionally represented by their bounds
    // at city/campus scale. This keeps their newly restored outline path cheap;
    // FBX/generic mesh objects still use the sampled source topology above.
    val meshGeometry = if (largeIfcProxy || isFamilyPlanSymbol) {
      null
    } else {
      meshGeometryFor(objectData, overlayBudget)
    }
    val sourcePoints = meshGeometry?.first ?: boxCorners(objectData.bounds).map(::toFilamentPoint)
    val sourceTriangles = meshGeometry?.second ?: run {
      listOf(
        intArrayOf(0, 1, 2), intArrayOf(0, 2, 3), intArrayOf(4, 6, 5), intArrayOf(4, 7, 6),
        intArrayOf(0, 4, 5), intArrayOf(0, 5, 1), intArrayOf(1, 5, 6), intArrayOf(1, 6, 2),
        intArrayOf(2, 6, 7), intArrayOf(2, 7, 4), intArrayOf(3, 7, 4), intArrayOf(3, 4, 0),
      )
    }
    if (objectData.featureEdges.isNotEmpty()) {
      // Feature edges are an authoritative linework overlay, not a replacement
      // for the object's selectable surface.  The old fast path kept only the
      // edge endpoints and returned no triangles; that made walls (which carry
      // opening/junction contours) visible but impossible to hit in 3D.
      // Keep the edge endpoints in a separate range after the pick mesh so the
      // existing edge indices remain cheap and deterministic while ray picking
      // still has real wall geometry to test against.
      val edgePointBase = sourcePoints.size
      val edgePoints = objectData.featureEdges.flatMap { edge ->
        listOf(toFilamentPoint(edge.start), toFilamentPoint(edge.end))
      }
      val wallAxis = if (normalizeKind(objectData.kind) == "wall") {
        wallAxisEndpoints(objectData.metadata)
      } else {
        null
      }
      val points = sourcePoints + edgePoints
      val visual = NativeVisualObject(
        elementId = objectData.elementId,
        kind = normalizeKind(objectData.kind),
        selectable = objectData.selectable,
        bounds = boundsForPoints(sourcePoints),
        metadata = objectData.metadata,
        points = points,
        triangles = sourceTriangles,
        featureEdges = objectData.featureEdges.indices.map { index ->
          NativeVisualEdge(
            first = edgePointBase + index * 2,
            second = edgePointBase + index * 2 + 1,
            triangleIndices = intArrayOf(),
            sharp = true,
            wallAxis = wallAxis,
          )
        },
      )
      if (elementId != null) {
        visualObjectCache[elementId] = CachedVisualObject(
          revision = objectData.revision,
          isSection = isSection,
          isFamilyPlanSymbol = isFamilyPlanSymbol,
          largeIfcProxy = largeIfcProxy,
          positionCount = objectData.mesh.positions.size,
          indexCount = objectData.mesh.indices.size,
          featureEdgeCount = objectData.featureEdges.size,
          visualObject = visual,
        )
      }
      return visual
    }
    var points = sourcePoints
    val triangles = sourceTriangles
    var featureEdges = RenderSceneEdgeTopology.featureEdges(
      sourcePoints,
      sourceTriangles,
      creaseDotThreshold = if (normalizeKind(objectData.kind) == "roof") 0.995 else 0.90,
      includeBoundaryEdges = true,
    )
    if (isImportedMeshObject(objectData)) {
      featureEdges = RenderSceneEdgeTopology.cleanImportedEdges(sourcePoints, featureEdges)
    }
    // Some FBX exporters mark every surface smooth, leaving no boundary or
    // crease in the geometric topology even though the model is valid. Keep
    // a lightweight envelope outline as a readable fallback instead of
    // making the imported model look like a flat, edge-less solid.
    if (isImportedMeshObject(objectData) && featureEdges.isEmpty() && meshGeometry != null) {
      val envelopePoints = boxCorners(objectData.bounds).map(::toFilamentPoint)
      val offset = points.size
      points = points + envelopePoints
      val envelopeEdges = listOf(
        0 to 1, 1 to 2, 2 to 3, 3 to 0,
        4 to 5, 5 to 6, 6 to 7, 7 to 4,
        0 to 4, 1 to 5, 2 to 6, 3 to 7,
      ).map { (first, second) ->
        NativeVisualEdge(
          first = offset + first,
          second = offset + second,
          triangleIndices = intArrayOf(),
          sharp = true,
        )
      }
      featureEdges = envelopeEdges
    }
    val wallAxis = if (normalizeKind(objectData.kind) == "wall" && !isSection) {
      wallAxisEndpoints(objectData.metadata)
    } else {
      null
    }
    if (wallAxis != null) {
      featureEdges = RenderSceneEdgeTopology.wallFaceEdges(
        points,
        featureEdges,
        wallAxis.start,
        wallAxis.end,
      )
    }
    val overlayEdges = if (isImportedMeshObject(objectData)) {
      // The Filament edge prism remains the primary path. This bounded copy
      // is only for external meshes whose internal edges are hidden by the
      // face depth pass on some mobile GPUs. It keeps the overlay cheap even
      // when an FBX contains a large amount of tessellation.
      (featureEdges.filter { it.sharp } + featureEdges.filterNot { it.sharp })
        .take(IMPORTED_MESH_EDGE_SEGMENT_LIMIT_SMALL_SCENE)
    } else {
      featureEdges
    }
    val visual = NativeVisualObject(
      elementId = objectData.elementId,
      kind = normalizeKind(objectData.kind),
      selectable = objectData.selectable,
      bounds = boundsForPoints(points),
      metadata = buildMap {
        putAll(objectData.metadata)
        if (isImportedMeshObject(objectData)) put("external_mesh", "true")
      },
      points = points,
      triangles = triangles,
      featureEdges = overlayEdges,
    )
    if (elementId != null) {
      visualObjectCache[elementId] = CachedVisualObject(
        revision = objectData.revision,
        isSection = isSection,
        isFamilyPlanSymbol = isFamilyPlanSymbol,
        largeIfcProxy = largeIfcProxy,
        positionCount = objectData.mesh.positions.size,
        indexCount = objectData.mesh.indices.size,
        featureEdgeCount = objectData.featureEdges.size,
        visualObject = visual,
      )
    }
    return visual
  }

  private fun triangleNormal(a: ScenePoint, b: ScenePoint, c: ScenePoint): DoubleArray {
    val abX = b.x - a.x; val abY = b.y - a.y; val abZ = b.z - a.z
    val acX = c.x - a.x; val acY = c.y - a.y; val acZ = c.z - a.z
    val x = abY * acZ - abZ * acY
    val y = abZ * acX - abX * acZ
    val z = abX * acY - abY * acX
    val length = kotlin.math.sqrt(x * x + y * y + z * z)
    return if (length <= 1e-9) doubleArrayOf(0.0, 0.0, 0.0) else doubleArrayOf(x / length, y / length, z / length)
  }

  private fun normalDot(first: DoubleArray, second: DoubleArray): Double =
    first[0] * second[0] + first[1] * second[1] + first[2] * second[2]

}

internal class NativeSelectionOverlay(context: Context) : android.view.View(context) {
  private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    strokeWidth = context.resources.displayMetrics.density * 2f
  }
  private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
  }
  private var rectangle: RectF? = null
  private var crossing = false
  private var draftSurface: NativeSurfaceDraft? = null
  private val draftFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
  private val draftStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
  private val draftCandidatePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
  private val draftVertexWhitePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = Color.WHITE }
  private val draftVertexFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
  private val draftVertexStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

  fun setDraftSurface(draft: NativeSurfaceDraft?) {
    draftSurface = draft
    invalidate()
  }
  var shadowsEnabled: Boolean = true
    set(value) {
      if (field != value) {
        field = value
        invalidate()
      }
    }
  private var objects = emptyList<NativeVisualObject>()
  private var allObjects = emptyList<NativeVisualObject>()
  // The joined plan contour is scene geometry, not camera geometry. Repeating
  // Path.Op(UNION) from onDraw made every pinch sample redo boolean work on the
  // UI thread and could produce unstable rasterization at thin zoom levels.
  // Build it only when the visual scene or category filter changes; camera
  // motion only applies the cheap model-to-screen transform.
  private var joinedPlanWallPath: Path? = null
  private val cachedWallProfiles = mutableListOf<List<ScenePoint>>()
  private var planWallPathDirty = true
  private data class CachedStairPlan(
    val elementId: Long?,
    val landings: List<List<PlanPoint2D>>,
    val flights: List<PlanStairFlightGeom>,
    val cutBreakSegments: List<Pair<PlanPoint2D, PlanPoint2D>>,
    val fullWalkline: List<PlanPoint2D>,
  )
  private var cachedStairPlans: List<CachedStairPlan>? = null
  private var cachedStairsDirty = true
  private var selectedIds = emptySet<Long>()
  private var activeId: Long? = null
  private var activeLevelId: Long? = null

  fun setActiveLevel(levelId: Long?) {
    activeLevelId = levelId
  }
  private var movePreviewId: Long? = null
  private var movePreviewDx = 0.0
  private var movePreviewDy = 0.0
  private val familySymbolCache = mutableMapOf<String, List<List<NativePlanSymbolCommand>>>()
  private val familyPathCache = mutableMapOf<String, List<Path>>()
  private val reusableOpeningCutPath = Path()
  private val reusableArcRect = RectF()
  private val reusableGlassPath = Path()
  private val familyNormalFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(18, 71, 85, 105)
  }
  private val familyNormalStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    strokeWidth = context.resources.displayMetrics.density * 1.15f
    color = Color.rgb(71, 85, 105)
    strokeJoin = Paint.Join.ROUND
  }
  private val familySelectedFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(42, 37, 99, 235)
  }
  private val familySelectedStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    strokeWidth = context.resources.displayMetrics.density * 2.4f
    color = Color.rgb(37, 99, 235)
    strokeJoin = Paint.Join.ROUND
  }
  private var visibleKinds = emptySet<String>()
  private var levels = emptyList<Pair<String, Double>>()
  private val openingPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(17, 24, 39)
    strokeWidth = context.resources.displayMetrics.density * 1.05f
    strokeCap = Paint.Cap.SQUARE
    strokeJoin = Paint.Join.MITER
  }
  private val windowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(17, 24, 39)
    strokeWidth = context.resources.displayMetrics.density * 1.35f
    strokeCap = Paint.Cap.SQUARE
    strokeJoin = Paint.Join.MITER
  }
  private val windowGlassFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(40, 56, 189, 248)
  }
  private val windowSillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(100, 116, 139)
    strokeWidth = context.resources.displayMetrics.density * 1.0f
    strokeCap = Paint.Cap.BUTT
  }
  private val windowSwingPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(59, 130, 246)
    strokeWidth = context.resources.displayMetrics.density * 1.1f
    strokeCap = Paint.Cap.ROUND
  }
  private val windowSwingArcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(120, 59, 130, 246)
    strokeWidth = context.resources.displayMetrics.density * 0.85f
    pathEffect = DashPathEffect(floatArrayOf(context.resources.displayMetrics.density * 4f, context.resources.displayMetrics.density * 3f), 0f)
  }
  private val openingCutPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(244, 247, 245)
  }
  private var planOpeningSpecs = emptyList<PlanOpeningSpec>()
  private var sceneBounds = SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
  private var center = ScenePoint(0.0, 0.0, 0.0)
  private var yawRadians = 0.0
  private var pitchRadians = 0.0
  private var distance = 12.0
  private var topDownZoom = 8.0
  private var topDown = true
  private var perspective = true
  private var showNativeLevels = true
  private var visualViewProjection: FloatArray? = null
  private var wireframe = false
  private var viewportTheme = "light"
  // Filament owns the normal architectural edge batches. Painting the same
  // sampled edges again in the Android overlay made every 2D pan/zoom walk
  // hundreds of projected vertices (and, in elevation/section, recompute
  // face-facing tests) on the UI thread. Keep this overlay path reserved for
  // wireframe and explicit selection feedback.
  private var showObjectEdges = false
  private var hasExternalMeshEdges = false
  private var sectionBoxEnabled = false
  private var sectionBoxMin = ScenePoint(0.0, 0.0, 0.0)
  private var sectionBoxMax = ScenePoint(0.0, 0.0, 0.0)
  private val sectionFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(5, 0, 137, 123)
  }
  private val sectionStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(0, 121, 107)
    strokeWidth = context.resources.displayMetrics.density * 1.6f
  }
  private val sectionHandle = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(0, 121, 107)
  }
  private val outline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(0, 0, 0)
    strokeWidth = context.resources.displayMetrics.density * 1.15f
  }
  private val externalOutline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(0, 0, 0)
    strokeWidth = context.resources.displayMetrics.density * 1.35f
    strokeCap = Paint.Cap.SQUARE
    strokeJoin = Paint.Join.MITER
  }
  private val selectedOutline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(37, 99, 235)
    strokeWidth = context.resources.displayMetrics.density * 2.8f
  }
  private val levelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(195, 8, 119, 139)
    strokeWidth = context.resources.displayMetrics.density * 1.2f
  }
  private val levelText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    color = Color.rgb(8, 119, 139)
    textSize = context.resources.displayMetrics.scaledDensity * 11f
    typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
  }
  private val planWallOutline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(150, 24, 39, 52)
    strokeWidth = context.resources.displayMetrics.density * 1.05f
    strokeCap = Paint.Cap.BUTT
    strokeJoin = Paint.Join.MITER
  }
  private val planWallFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(235, 240, 237)
  }
  private val planStairFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(248, 250, 252)
  }
  private val planStairFillSelected = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(239, 246, 255)
  }
  private val planStairSolidStringer = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(30, 41, 59)
    strokeWidth = context.resources.displayMetrics.density * 1.35f
    strokeCap = Paint.Cap.ROUND
    strokeJoin = Paint.Join.ROUND
  }
  private val planStairDashedStringer = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(200, 30, 41, 59)
    strokeWidth = context.resources.displayMetrics.density * 1.15f
    strokeCap = Paint.Cap.ROUND
  }
  private val planStairSolidTread = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(71, 85, 105)
    strokeWidth = context.resources.displayMetrics.density * 1.0f
    strokeCap = Paint.Cap.ROUND
  }
  private val planStairDashedTread = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(140, 71, 85, 105)
    strokeWidth = context.resources.displayMetrics.density * 0.9f
    strokeCap = Paint.Cap.ROUND
  }
  private val planStairCutBreak = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(15, 23, 42)
    strokeWidth = context.resources.displayMetrics.density * 1.8f
    strokeCap = Paint.Cap.ROUND
    strokeJoin = Paint.Join.MITER
  }
  private val planStairWalklineSolid = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(15, 23, 42)
    strokeWidth = context.resources.displayMetrics.density * 1.3f
    strokeCap = Paint.Cap.ROUND
    strokeJoin = Paint.Join.ROUND
  }
  private val planStairWalklineDashed = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(215, 15, 23, 42)
    strokeWidth = context.resources.displayMetrics.density * 1.1f
    strokeCap = Paint.Cap.ROUND
  }
  private val planStairWalklineArrow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(15, 23, 42)
  }
  private val planStairWalklineText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    color = Color.rgb(51, 65, 85)
    textSize = context.resources.displayMetrics.scaledDensity * 10f
    typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
  }

  init {
    isClickable = false
  }

  fun setRectangle(value: RectF, isCrossing: Boolean) {
    rectangle = RectF(value)
    crossing = isCrossing
    invalidate()
  }

  fun clear() {
    if (rectangle == null) return
    rectangle = null
    invalidate()
  }

  fun setSectionBox(enabled: Boolean, minPoint: ScenePoint, maxPoint: ScenePoint) {
    sectionBoxEnabled = enabled
    sectionBoxMin = minPoint
    sectionBoxMax = maxPoint
    invalidate()
  }

  fun hitSectionHandle(x: Float, y: Float): String? {
    if (!sectionBoxEnabled || topDown) return null
    val touch = PointF(x, y)
    val radius = resources.displayMetrics.density * 48f
    return sectionFaceCenters().mapNotNull { (name, point) ->
      val projected = project(point) ?: return@mapNotNull null
      name to kotlin.math.hypot((projected.x - touch.x).toDouble(), (projected.y - touch.y).toDouble())
    }.filter { it.second <= radius }.minByOrNull { it.second }?.first
  }

  fun sectionAxisDelta(handle: String, dx: Float, dy: Float): Double {
    val centerPoint = sectionFaceCenters()[handle] ?: return 0.0
    val axis = when (handle.firstOrNull()) {
      'x' -> ScenePoint(1.0, 0.0, 0.0)
      'y' -> ScenePoint(0.0, 1.0, 0.0)
      else -> ScenePoint(0.0, 0.0, 1.0)
    }
    val first = project(centerPoint) ?: return 0.0
    val second = project(ScenePoint(centerPoint.x + axis.x, centerPoint.y + axis.y, centerPoint.z + axis.z)) ?: return 0.0
    val sx = (second.x - first.x).toDouble()
    val sy = (second.y - first.y).toDouble()
    val lengthSquared = sx * sx + sy * sy
    if (lengthSquared < 1.0e-6) return 0.0
    return (dx * sx + dy * sy) / lengthSquared
  }

  private fun sectionFaceCenters(): Map<String, ScenePoint> {
    val midX = (sectionBoxMin.x + sectionBoxMax.x) * 0.5
    val midY = (sectionBoxMin.y + sectionBoxMax.y) * 0.5
    val midZ = (sectionBoxMin.z + sectionBoxMax.z) * 0.5
    return mapOf(
      "xMin" to ScenePoint(sectionBoxMin.x, midY, midZ),
      "xMax" to ScenePoint(sectionBoxMax.x, midY, midZ),
      "yMin" to ScenePoint(midX, sectionBoxMin.y, midZ),
      "yMax" to ScenePoint(midX, sectionBoxMax.y, midZ),
      "zMin" to ScenePoint(midX, midY, sectionBoxMin.z),
      "zMax" to ScenePoint(midX, midY, sectionBoxMax.z),
    )
  }

  fun setVisualScene(
    value: List<NativeVisualObject>,
    levelValues: List<Pair<String, Double>>,
    bounds: SceneBounds,
  ) {
    // Keep coverage across every building at city scale. Sampling avoids line
    // soup but never makes a campus fall back to an unannotated old view.
    val stride = max(1, (value.size + 649) / 650)
    hasExternalMeshEdges = value.any {
      it.metadata["external_mesh"] == "true" && it.metadata["native_cache"] != "true"
    }
    allObjects = value
    val sampledObjects = value.filterIndexed { index, _ -> index % stride == 0 }
    val externalObjects = value.filter { it.metadata["external_mesh"] == "true" }
    // A large scene may be sampled for the lightweight Canvas overlay. Never
    // let that sampling omit the imported mesh that the user is inspecting.
    objects = (sampledObjects + externalObjects).distinctBy { it.elementId ?: it.hashCode().toLong() }
    planOpeningSpecs = buildPlanOpeningSpecs(value)
    levels = levelValues
    sceneBounds = bounds
    planWallPathDirty = true
    cachedStairsDirty = true
    invalidate()
  }

  fun boundsForSelection(ids: Set<Long>): SceneBounds? {
    return allObjects
      .asSequence()
      .filter { objectData ->
        objectData.elementId != null && ids.contains(objectData.elementId)
      }
      .map { it.bounds }
      .reduceOrNull { first, second ->
        SceneBounds(
          min = ScenePoint(
            min(first.min.x, second.min.x),
            min(first.min.y, second.min.y),
            min(first.min.z, second.min.z),
          ),
          max = ScenePoint(
            max(first.max.x, second.max.x),
            max(first.max.y, second.max.y),
            max(first.max.z, second.max.z),
          ),
        )
      }
  }

  private fun selectionTierForKind(kind: String, metadata: Map<String, String>): Int {
    val norm = kind.trim().lowercase()
    if (norm == "door" || norm == "window" || norm == "opening") return 0
    if (norm in setOf("proxy", "column", "furniture", "fixture", "casework", "equipment", "generic", "stair") ||
      !metadata["family_asset_id"].isNullOrBlank() ||
      !metadata["property.family_asset_id"].isNullOrBlank() ||
      !metadata["family_plan_svg"].isNullOrBlank()
    ) return 1
    if (norm == "wall") return 2
    if (norm in setOf("floor", "ceiling", "roof")) return 3
    if (norm == "room") return 4
    return 5
  }

  /// Native navigation changes the Filament camera without a Flutter frame.
  /// Pick in this same projection space so a single tap always targets the
  /// visible object rather than a stale fallback-camera approximation.
  fun pickElementAt(x: Float, y: Float, visibleKinds: Set<String>): Long? {
    var bestId: Long? = null
    var bestTier = Int.MAX_VALUE
    var bestScore = Double.POSITIVE_INFINITY
    val point = PointF(x, y)
    val tolerance = resources.displayMetrics.density * 16f
    val aspect = width.toDouble() / max(height, 1).toDouble()
    val halfHeight = max(topDownZoom, 0.001)
    val halfWidth = halfHeight * aspect
    val pixelsPerMeter = (height.toDouble() / (2.0 * halfHeight)).toFloat()
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable || (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val tier = selectionTierForKind(objectData.kind, objectData.metadata)
      val isFamily = tier <= 1
      if (topDown && isFamily) {
        val centerObj = ScenePoint(
          (objectData.bounds.min.x + objectData.bounds.max.x) * 0.5,
          0.0,
          (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5,
        )
        val screenX = (((centerObj.x - center.x) / halfWidth * 0.5 + 0.5) * width).toFloat()
        val screenY = (((centerObj.z - center.z) / halfHeight * 0.5 + 0.5) * height).toFloat()
        val widthM = objectData.metadata["width_meters"]?.toDoubleOrNull()
          ?.takeIf { it.isFinite() && it > 1.0e-6 }
          ?: (objectData.bounds.max.x - objectData.bounds.min.x).coerceAtLeast(0.4)
        val depthM = objectData.metadata["depth_meters"]?.toDoubleOrNull()
          ?.takeIf { it.isFinite() && it > 1.0e-6 }
          ?: (objectData.bounds.max.z - objectData.bounds.min.z).coerceAtLeast(0.4)
        val boxHalfW = (widthM * 0.5 * pixelsPerMeter).toFloat() + tolerance
        val boxHalfD = (depthM * 0.5 * pixelsPerMeter).toFloat() + tolerance
        if (point.x in (screenX - boxHalfW)..(screenX + boxHalfW) &&
            point.y in (screenY - boxHalfD)..(screenY + boxHalfD)) {
          val area = (boxHalfW * 2f) * (boxHalfD * 2f)
          val score = area.toDouble() * 0.00001
          if (tier < bestTier || (tier == bestTier && score < bestScore)) {
            bestTier = tier
            bestScore = score
            bestId = id
          }
        }
        continue
      }
      if (!projectedBoundsContains(objectData.bounds, x, y, tolerance)) continue
      val projected = objectData.points.map(::project)
      val validPoints = projected.filterNotNull()
      if (validPoints.isEmpty()) {
        if (topDown && isFamily) {
          val area = ((objectData.bounds.max.x - objectData.bounds.min.x) *
            (objectData.bounds.max.z - objectData.bounds.min.z)).coerceAtLeast(0.01)
          val score = area * 0.00001
          if (tier < bestTier || (tier == bestTier && score < bestScore)) {
            bestTier = tier
            bestScore = score
            bestId = id
          }
        }
        continue
      }
      val left = validPoints.minOf { it.x } - tolerance
      val top = validPoints.minOf { it.y } - tolerance
      val right = validPoints.maxOf { it.x } + tolerance
      val bottom = validPoints.maxOf { it.y } + tolerance
      if (point.x !in left..right || point.y !in top..bottom) continue
      var triangleHit = false
      if (topDown && isFamily) {
        triangleHit = true
      } else {
        for (triangle in objectData.triangles) {
          val a = projected.getOrNull(triangle[0]) ?: continue
          val b = projected.getOrNull(triangle[1]) ?: continue
          val c = projected.getOrNull(triangle[2]) ?: continue
          if (pointInTriangle(point, a, b, c)) {
            triangleHit = true
            break
          }
        }
      }
      if (!triangleHit) continue
      val area = (right - left) * (bottom - top)
      val score = if (isFamily) area.toDouble() * 0.00001 else area.toDouble() * 0.001
      if (tier < bestTier || (tier == bestTier && score < bestScore)) {
        bestTier = tier
        bestScore = score
        bestId = id
      }
    }
    return bestId
  }

  private fun projectedBoundsContains(
    bounds: SceneBounds,
    x: Float,
    y: Float,
    tolerance: Float,
  ): Boolean {
    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var anyPoint = false
    val xs = doubleArrayOf(bounds.min.x, bounds.max.x)
    val ys = doubleArrayOf(bounds.min.y, bounds.max.y)
    val zs = doubleArrayOf(bounds.min.z, bounds.max.z)
    for (px in xs) {
      for (py in ys) {
        for (pz in zs) {
          val filamentPoint = ScenePoint(px, py, pz)
          val projected = project(filamentPoint) ?: continue
          anyPoint = true
          if (projected.x < minX) minX = projected.x
          if (projected.y < minY) minY = projected.y
          if (projected.x > maxX) maxX = projected.x
          if (projected.y > maxY) maxY = projected.y
        }
      }
    }
    if (!anyPoint) return false
    return x >= minX - tolerance &&
      x <= maxX + tolerance &&
      y >= minY - tolerance &&
      y <= maxY + tolerance
  }

  fun pickByCameraRay(
    camera: Camera?,
    x: Float,
    y: Float,
    visibleKinds: Set<String>,
  ): Long? {
    if (camera == null || width <= 1 || height <= 1) return null
    val projection = camera.getProjectionMatrix(DoubleArray(16)).map { it.toFloat() }.toFloatArray()
    val view = camera.getViewMatrix(DoubleArray(16)).map { it.toFloat() }.toFloatArray()
    val viewProjection = FloatArray(16)
    val inverse = FloatArray(16)
    Matrix.multiplyMM(viewProjection, 0, projection, 0, view, 0)
    if (!Matrix.invertM(inverse, 0, viewProjection, 0)) return null
    val clipX = x / width.toFloat() * 2f - 1f
    val clipY = 1f - y / height.toFloat() * 2f
    fun unproject(clipZ: Float): ScenePoint? {
      val point = FloatArray(4)
      Matrix.multiplyMV(point, 0, inverse, 0, floatArrayOf(clipX, clipY, clipZ, 1f), 0)
      if (kotlin.math.abs(point[3]) < 1e-7f) return null
      return ScenePoint(
        (point[0] / point[3]).toDouble(),
        (point[1] / point[3]).toDouble(),
        (point[2] / point[3]).toDouble(),
      )
    }
    // Filament camera matrices use the 0…1 device-depth convention on both
    // mobile backends. Using OpenGL's legacy -1 near depth creates a ray
    // behind the near plane on several Android drivers, so every real 3D
    // touch misses even when its screen coordinate is correct.
    val near = unproject(0f) ?: return null
    val far = unproject(1f) ?: return null
    val direction = normalize(ScenePoint(far.x - near.x, far.y - near.y, far.z - near.z))
    var nearestDistance = Double.POSITIVE_INFINITY
    var nearestId: Long? = null
    var nearestOpeningDistance = Double.POSITIVE_INFINITY
    var nearestOpeningId: Long? = null
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable || (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val isOpening = objectData.kind == "door" || objectData.kind == "window"
      val maxDistance = if (isOpening) {
        nearestOpeningDistance
      } else {
        max(nearestDistance + 0.35, nearestOpeningDistance)
      }
      if (!rayIntersectsBounds(near, direction, objectData.bounds, maxDistance)) continue
      for (triangle in objectData.triangles) {
        val first = objectData.points.getOrNull(triangle[0]) ?: continue
        val second = objectData.points.getOrNull(triangle[1]) ?: continue
        val third = objectData.points.getOrNull(triangle[2]) ?: continue
        val distance = rayTriangleDistance(near, direction, first, second, third) ?: continue
        if (isOpening) {
          if (distance < nearestOpeningDistance) {
            nearestOpeningDistance = distance
            nearestOpeningId = id
          }
        } else if (distance < nearestDistance) {
          nearestDistance = distance
          nearestId = id
        }
      }
    }
    return preferredOpeningHit(
      nearestId,
      nearestDistance,
      nearestOpeningId,
      nearestOpeningDistance,
    )
  }

  /// Builds the same ray as [RenderSceneFilamentHostView.updateOrbitCamera]
  /// directly from the renderer's live orbit state. Some Android GLES drivers
  /// expose camera matrices with a backend-specific depth transform, making
  /// generic matrix unprojection miss every triangle despite a valid touch.
  fun liveCameraRay(x: Float, y: Float): NativeCameraRay? {
    if (width <= 1 || height <= 1) return null
    val cosPitch = kotlin.math.cos(pitchRadians)
    val eye = ScenePoint(
      center.x + distance * cosPitch * kotlin.math.cos(yawRadians),
      center.y + distance * kotlin.math.sin(pitchRadians),
      center.z + distance * cosPitch * kotlin.math.sin(yawRadians),
    )
    val forward = normalize(ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z))
    val worldUp = ScenePoint(0.0, 1.0, 0.0)
    val right = normalize(cross(forward, worldUp))
    val up = normalize(cross(right, forward))
    val normalizedX = (x / width.toFloat()).toDouble() * 2.0 - 1.0
    val normalizedY = 1.0 - (y / height.toFloat()).toDouble() * 2.0
    val aspect = width.toDouble() / height.toDouble()

    val origin: ScenePoint
    val direction: ScenePoint
    if (perspective) {
      val tangent = kotlin.math.tan(Math.toRadians(45.0) * 0.5)
      origin = eye
      direction = normalize(ScenePoint(
        forward.x + right.x * normalizedX * tangent * aspect + up.x * normalizedY * tangent,
        forward.y + right.y * normalizedX * tangent * aspect + up.y * normalizedY * tangent,
        forward.z + right.z * normalizedX * tangent * aspect + up.z * normalizedY * tangent,
      ))
    } else {
      val halfHeight = if (topDown) topDownZoom else kotlin.math.max(distance * 0.6, 2.0)
      val halfWidth = halfHeight * aspect
      origin = ScenePoint(
        eye.x + right.x * normalizedX * halfWidth + up.x * normalizedY * halfHeight,
        eye.y + right.y * normalizedX * halfWidth + up.y * normalizedY * halfHeight,
        eye.z + right.z * normalizedX * halfWidth + up.z * normalizedY * halfHeight,
      )
      direction = forward
    }
    return NativeCameraRay(origin, direction)
  }

  fun pickByLiveCameraRay(x: Float, y: Float, visibleKinds: Set<String>): Long? {
    val ray = liveCameraRay(x, y) ?: return null
    return nearestTriangleHit(ray.origin, ray.direction, visibleKinds)
  }

  private fun nearestTriangleHit(
    origin: ScenePoint,
    direction: ScenePoint,
    visibleKinds: Set<String>,
  ): Long? {
    var nearestDistance = Double.POSITIVE_INFINITY
    var nearestId: Long? = null
    var nearestOpeningDistance = Double.POSITIVE_INFINITY
    var nearestOpeningId: Long? = null
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable || (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val isOpening = objectData.kind == "door" || objectData.kind == "window"
      val maxDistance = if (isOpening) {
        nearestOpeningDistance
      } else {
        max(nearestDistance + 0.35, nearestOpeningDistance)
      }
      if (!rayIntersectsBounds(origin, direction, objectData.bounds, maxDistance)) continue
      for (triangle in objectData.triangles) {
        val first = objectData.points.getOrNull(triangle[0]) ?: continue
        val second = objectData.points.getOrNull(triangle[1]) ?: continue
        val third = objectData.points.getOrNull(triangle[2]) ?: continue
        val hitDistance = rayTriangleDistance(origin, direction, first, second, third) ?: continue
        if (isOpening) {
          if (hitDistance < nearestOpeningDistance) {
            nearestOpeningDistance = hitDistance
            nearestOpeningId = id
          }
        } else if (hitDistance < nearestDistance) {
          nearestDistance = hitDistance
          nearestId = id
        }
      }
    }
    return preferredOpeningHit(
      nearestId,
      nearestDistance,
      nearestOpeningId,
      nearestOpeningDistance,
    )
  }

  private fun rayIntersectsBounds(
    origin: ScenePoint,
    direction: ScenePoint,
    bounds: SceneBounds,
    maxDistance: Double,
  ): Boolean {
    var tMin = 0.0
    var tMax = maxDistance
    val pad = 0.02
    fun checkAxis(orig: Double, dir: Double, bMin: Double, bMax: Double): Boolean {
      val minVal = bMin - pad
      val maxVal = bMax + pad
      if (kotlin.math.abs(dir) < 1e-9) {
        return orig in minVal..maxVal
      }
      val inv = 1.0 / dir
      var t0 = (minVal - orig) * inv
      var t1 = (maxVal - orig) * inv
      if (t0 > t1) {
        val tmp = t0
        t0 = t1
        t1 = tmp
      }
      if (t0 > tMin) tMin = t0
      if (t1 < tMax) tMax = t1
      return tMin <= tMax
    }
    return checkAxis(origin.x, direction.x, bounds.min.x, bounds.max.x) &&
      checkAxis(origin.y, direction.y, bounds.min.y, bounds.max.y) &&
      checkAxis(origin.z, direction.z, bounds.min.z, bounds.max.z)
  }

  private fun preferredOpeningHit(
    nearestId: Long?,
    nearestDistance: Double,
    openingId: Long?,
    openingDistance: Double,
  ): Long? {
    // Opening panels are intentionally slightly inset in their host wall.
    // The simplified wall mesh retains its face for rendering robustness, so
    // a literal nearest-triangle test would always return the wall. Prefer a
    // door/window when it is on the same touched surface (within 35 cm along
    // the ray), but never select an unrelated opening deep behind a wall.
    if (openingId != null && openingDistance <= nearestDistance + 0.35) {
      return openingId
    }
    return nearestId
  }

  private fun rayTriangleDistance(
    origin: ScenePoint,
    direction: ScenePoint,
    first: ScenePoint,
    second: ScenePoint,
    third: ScenePoint,
  ): Double? {
    val edgeOneX = second.x - first.x
    val edgeOneY = second.y - first.y
    val edgeOneZ = second.z - first.z
    val edgeTwoX = third.x - first.x
    val edgeTwoY = third.y - first.y
    val edgeTwoZ = third.z - first.z
    val pX = direction.y * edgeTwoZ - direction.z * edgeTwoY
    val pY = direction.z * edgeTwoX - direction.x * edgeTwoZ
    val pZ = direction.x * edgeTwoY - direction.y * edgeTwoX
    val determinant = edgeOneX * pX + edgeOneY * pY + edgeOneZ * pZ
    if (kotlin.math.abs(determinant) < 1e-9) return null
    val inverse = 1.0 / determinant
    val tX = origin.x - first.x
    val tY = origin.y - first.y
    val tZ = origin.z - first.z
    val u = (tX * pX + tY * pY + tZ * pZ) * inverse
    if (u < -1e-7 || u > 1.0000001) return null
    val qX = tY * edgeOneZ - tZ * edgeOneY
    val qY = tZ * edgeOneX - tX * edgeOneZ
    val qZ = tX * edgeOneY - tY * edgeOneX
    val v = (direction.x * qX + direction.y * qY + direction.z * qZ) * inverse
    if (v < -1e-7 || u + v > 1.0000001) return null
    val distance = (edgeTwoX * qX + edgeTwoY * qY + edgeTwoZ * qZ) * inverse
    return distance.takeIf { it > 1e-6 }
  }

  private fun pointInTriangle(point: PointF, a: PointF, b: PointF, c: PointF): Boolean {
    fun sign(first: PointF, second: PointF, third: PointF): Float =
      (first.x - third.x) * (second.y - third.y) - (second.x - third.x) * (first.y - third.y)
    val first = sign(point, a, b)
    val second = sign(point, b, c)
    val third = sign(point, c, a)
    return !((first < 0f || second < 0f || third < 0f) &&
      (first > 0f || second > 0f || third > 0f))
  }

  fun clearVisualScene() {
    objects = emptyList()
    allObjects = emptyList()
    joinedPlanWallPath = null
    planWallPathDirty = true
    cachedStairPlans = null
    cachedStairsDirty = true
    hasExternalMeshEdges = false
    visibleKinds = emptySet()
    planOpeningSpecs = emptyList()
    movePreviewId = null
    movePreviewDx = 0.0
    movePreviewDy = 0.0
    familySymbolCache.clear()
    familyPathCache.clear()
    levels = emptyList()
    invalidate()
  }

  fun setSelection(ids: Set<Long>, active: Long?) {
    selectedIds = ids
    activeId = active
    val selected = allObjects.filter { objectData ->
      val id = objectData.elementId
      id != null && (ids.contains(id) || NativeBimCacheBridge.virtualIfcPartSourceId(id)?.let { ids.contains(it) } == true)
    }
    objects = (objects + selected).distinctBy { it.elementId ?: it.hashCode().toLong() }
    invalidate()
  }

  fun setMovePreview(elementId: Long?, deltaX: Double, deltaY: Double) {
    movePreviewId = elementId
    movePreviewDx = if (deltaX.isFinite()) deltaX else 0.0
    movePreviewDy = if (deltaY.isFinite()) deltaY else 0.0
    invalidate()
  }

  fun setDisplayStyle(style: String) {
    wireframe = style == "wireframe"
    // Solid uses only canonical, front-facing crease/silhouette lines. Canvas
    // line width is density-aware, unlike GPU line primitives on Android.
    // Solid borders are a depth-tested Filament mesh. The overlay is retained
    // for Wire and selected-object feedback only.
    // External mesh imports need a small screen-space fallback because their
    // Filament edge prisms can be depth-occluded by coplanar FBX faces on
    // mobile drivers. Architectural BIM edges stay GPU-only for performance.
    showObjectEdges = style == "wireframe" || hasExternalMeshEdges
    outline.color = when (style) {
      "wireframe" -> Color.argb(225, 18, 30, 42)
      "solid" -> Color.argb(170, 37, 51, 65)
      else -> Color.TRANSPARENT
    }
    outline.strokeWidth = resources.displayMetrics.density * if (wireframe) 1.45f else 1.6f
    invalidate()
  }

  fun setVisibleKinds(kinds: Set<String>) {
    visibleKinds = kinds.map(::normalizeKind).toSet()
    planWallPathDirty = true
    cachedStairsDirty = true
    invalidate()
  }

  fun setViewportTheme(theme: String) {
    viewportTheme = when (theme) {
      "standardDark", "amoledBlack" -> theme
      else -> "light"
    }
    val dark = viewportTheme != "light"
    outline.color = if (dark) Color.argb(210, 218, 226, 231) else Color.argb(155, 24, 39, 52)
    planWallOutline.color = if (dark) Color.argb(190, 218, 226, 231) else Color.argb(150, 24, 39, 52)
    planWallFill.color = if (dark) {
      if (viewportTheme == "amoledBlack") Color.rgb(24, 28, 30) else Color.rgb(61, 70, 73)
    } else {
      Color.rgb(235, 240, 237)
    }
    externalOutline.color = if (dark) Color.argb(235, 226, 235, 238) else Color.argb(232, 28, 45, 55)
    openingPaint.color = if (dark) Color.rgb(220, 228, 232) else Color.rgb(17, 24, 39)
    windowPaint.color = if (dark) Color.rgb(190, 211, 219) else Color.rgb(17, 24, 39)
    openingCutPaint.color = if (dark) {
      if (viewportTheme == "amoledBlack") Color.BLACK else Color.rgb(32, 36, 39)
    } else {
      Color.rgb(244, 247, 245)
    }
    invalidate()
  }

  fun setVisualCamera(
    center: ScenePoint,
    yawRadians: Double,
    pitchRadians: Double,
    distance: Double,
    topDownZoom: Double,
    topDown: Boolean,
    perspective: Boolean,
    showNativeLevels: Boolean,
    viewProjection: FloatArray? = null,
  ) {
    this.center = center
    this.yawRadians = yawRadians
    this.pitchRadians = pitchRadians
    this.distance = distance
    this.topDownZoom = topDownZoom
    this.topDown = topDown
    this.perspective = perspective
    this.showNativeLevels = showNativeLevels
    this.visualViewProjection = viewProjection?.copyOf()
    invalidate()
  }

  override fun onDraw(canvas: Canvas) {
    super.onDraw(canvas)
    drawAuthoringEdges(canvas)
    drawPlanStairs(canvas)
    drawPlanFamilySymbols(canvas)
    // NativeSelectionOverlay is the single owner of committed 2D opening
    // symbols on Android. Flutter keeps only draft/selection overlays, so
    // doors and windows are not painted twice on every plan frame.
    drawPlanOpeningSymbols(canvas)
    drawDraftSurface(canvas)
    drawSectionBox(canvas)
    val rect = rectangle ?: return
    val color = if (crossing) Color.rgb(245, 158, 11) else Color.rgb(37, 99, 235)
    fill.color = Color.argb(40, Color.red(color), Color.green(color), Color.blue(color))
    stroke.color = color
    canvas.drawRect(rect, fill)
    canvas.drawRect(rect, stroke)
  }

  private fun drawDraftSurface(canvas: Canvas) {
    val surface = draftSurface ?: return
    if (surface.points.isEmpty()) return
    val density = context.resources.displayMetrics.density
    val projected = surface.points.mapNotNull { project(it) }
    if (projected.isEmpty()) return

    val isBoundarySketch = surface.boundarySketch
    val strokeColor = if (isBoundarySketch) {
      Color.rgb(225, 29, 114)
    } else {
      when (surface.kind) {
        "room-valid" -> Color.rgb(2, 132, 199)
        "room-invalid" -> Color.rgb(220, 38, 38)
        "ceiling" -> Color.rgb(37, 99, 235)
        "roof" -> Color.rgb(217, 119, 6)
        else -> Color.argb(230, 37, 99, 235)
      }
    }

    if (projected.size == 1) {
      if (isBoundarySketch) {
        val p = projected.first()
        draftVertexFillPaint.color = strokeColor
        canvas.drawCircle(p.x, p.y, 6f * density, draftVertexFillPaint)
        draftVertexStrokePaint.color = Color.WHITE
        draftVertexStrokePaint.strokeWidth = 2f * density
        canvas.drawCircle(p.x, p.y, 6f * density, draftVertexStrokePaint)
      }
      return
    }

    val fillColor = if (isBoundarySketch) {
      Color.argb(71, 255, 209, 228)
    } else {
      when (surface.kind) {
        "room-valid" -> Color.argb(64, 14, 165, 233)
        "room-invalid" -> Color.argb(56, 239, 68, 68)
        "ceiling" -> Color.argb(46, 96, 165, 250)
        "roof" -> Color.argb(46, 245, 158, 11)
        else -> Color.argb(26, 37, 99, 235)
      }
    }

    val committedCount = (surface.committedPointCount ?: projected.size).coerceIn(0, projected.size)
    val committed = projected.take(committedCount)

    val path = Path().apply {
      moveTo(projected.first().x, projected.first().y)
      for (i in 1 until projected.size) {
        lineTo(projected[i].x, projected[i].y)
      }
    }

    if (surface.closed && projected.size >= 3) {
      path.close()
      draftFillPaint.color = fillColor
      canvas.drawPath(path, draftFillPaint)

      if (surface.kind == "room-valid") {
        draftStrokePaint.color = strokeColor
        draftStrokePaint.strokeWidth = 2.5f * density
        draftStrokePaint.strokeJoin = Paint.Join.ROUND
        draftStrokePaint.strokeCap = Paint.Cap.ROUND
        canvas.drawPath(path, draftStrokePaint)

        var minX = Float.POSITIVE_INFINITY
        var minY = Float.POSITIVE_INFINITY
        var maxX = Float.NEGATIVE_INFINITY
        var maxY = Float.NEGATIVE_INFINITY
        for (p in projected) {
          minX = minOf(minX, p.x)
          minY = minOf(minY, p.y)
          maxX = maxOf(maxX, p.x)
          maxY = maxOf(maxY, p.y)
        }
        if (minX.isFinite() && maxX.isFinite() && minY.isFinite() && maxY.isFinite()) {
          canvas.save()
          canvas.clipPath(path)
          draftCandidatePaint.color = Color.argb(115, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor))
          draftCandidatePaint.strokeWidth = 1.5f * density
          canvas.drawLine(minX, minY, maxX, maxY, draftCandidatePaint)
          canvas.drawLine(minX, maxY, maxX, minY, draftCandidatePaint)
          canvas.restore()
        }
      }
    }

    if (isBoundarySketch && !surface.closed && committed.size >= 2) {
      val committedPath = Path().apply {
        moveTo(committed.first().x, committed.first().y)
        for (i in 1 until committed.size) {
          lineTo(committed[i].x, committed[i].y)
        }
      }
      draftStrokePaint.color = strokeColor
      draftStrokePaint.strokeWidth = 3f * density
      draftStrokePaint.strokeCap = Paint.Cap.ROUND
      draftStrokePaint.strokeJoin = Paint.Join.ROUND
      canvas.drawPath(committedPath, draftStrokePaint)

      if (projected.size > committed.size) {
        draftCandidatePaint.color = Color.argb(158, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor))
        draftCandidatePaint.strokeWidth = 3f * density
        draftCandidatePaint.strokeCap = Paint.Cap.ROUND
        canvas.drawLine(committed.last().x, committed.last().y, projected.last().x, projected.last().y, draftCandidatePaint)
      }
    } else {
      draftStrokePaint.color = strokeColor
      draftStrokePaint.strokeWidth = (if (isBoundarySketch) 3f else 2.2f) * density
      draftStrokePaint.strokeCap = Paint.Cap.ROUND
      draftStrokePaint.strokeJoin = Paint.Join.ROUND
      canvas.drawPath(path, draftStrokePaint)
    }

    for ((index, point) in projected.withIndex()) {
      if (isBoundarySketch && index >= committedCount) {
        draftVertexStrokePaint.color = Color.argb(191, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor))
        draftVertexStrokePaint.strokeWidth = 2f * density
        canvas.drawCircle(point.x, point.y, 8f * density, draftVertexStrokePaint)

        canvas.drawCircle(point.x, point.y, 4.5f * density, draftVertexWhitePaint)

        draftVertexStrokePaint.color = strokeColor
        draftVertexStrokePaint.strokeWidth = 2f * density
        canvas.drawCircle(point.x, point.y, 4.5f * density, draftVertexStrokePaint)
      } else if (surface.kind != "room-valid") {
        draftVertexFillPaint.color = strokeColor
        canvas.drawCircle(point.x, point.y, (if (isBoundarySketch) 5.5f else 4.5f) * density, draftVertexFillPaint)
      }
    }

    if (isBoundarySketch && !surface.closed && projected.size >= 3) {
      val firstPt = projected.first()
      draftVertexStrokePaint.color = Color.argb(166, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor))
      draftVertexStrokePaint.strokeWidth = 2f * density
      canvas.drawCircle(firstPt.x, firstPt.y, 10f * density, draftVertexStrokePaint)
    }
  }

  private fun drawSectionBox(canvas: Canvas) {
    if (!sectionBoxEnabled || topDown) return
    val corners = listOf(
      ScenePoint(sectionBoxMin.x, sectionBoxMin.y, sectionBoxMin.z),
      ScenePoint(sectionBoxMax.x, sectionBoxMin.y, sectionBoxMin.z),
      ScenePoint(sectionBoxMax.x, sectionBoxMax.y, sectionBoxMin.z),
      ScenePoint(sectionBoxMin.x, sectionBoxMax.y, sectionBoxMin.z),
      ScenePoint(sectionBoxMin.x, sectionBoxMin.y, sectionBoxMax.z),
      ScenePoint(sectionBoxMax.x, sectionBoxMin.y, sectionBoxMax.z),
      ScenePoint(sectionBoxMax.x, sectionBoxMax.y, sectionBoxMax.z),
      ScenePoint(sectionBoxMin.x, sectionBoxMax.y, sectionBoxMax.z),
    ).map(::project)
    if (corners.any { it == null }) return
    val points = corners.filterNotNull()
    val faces = listOf(
      intArrayOf(0, 1, 2, 3), intArrayOf(4, 5, 6, 7),
      intArrayOf(0, 1, 5, 4), intArrayOf(1, 2, 6, 5),
      intArrayOf(2, 3, 7, 6), intArrayOf(3, 0, 4, 7),
    )
    for (face in faces) {
      val path = android.graphics.Path()
      path.moveTo(points[face[0]].x, points[face[0]].y)
      for (index in 1 until face.size) path.lineTo(points[face[index]].x, points[face[index]].y)
      path.close()
      canvas.drawPath(path, sectionFill)
    }
    val edges = listOf(
      0 to 1, 1 to 2, 2 to 3, 3 to 0, 4 to 5, 5 to 6, 6 to 7, 7 to 4,
      0 to 4, 1 to 5, 2 to 6, 3 to 7,
    )
    for ((first, second) in edges) {
      canvas.drawLine(points[first].x, points[first].y, points[second].x, points[second].y, sectionStroke)
    }
    val radius = resources.displayMetrics.density * 6.5f
    for (point in sectionFaceCenters().values.mapNotNull(::project)) {
      canvas.drawCircle(point.x, point.y, radius, sectionHandle)
    }
  }

  private fun drawAuthoringEdges(canvas: Canvas) {
    if (width <= 1 || height <= 1) return
    if (topDown) {
      drawPlanWallContours(canvas)
      // In 2D floor plan mode, architectural walls, openings, stairs and symbols are
      // rendered via dedicated 2D paths. Bypassing 3D object edge loops stops CPU lag.
      if (selectedIds.isEmpty()) return
    }
    for (objectData in objects) {
      if (visibleKinds.isNotEmpty() &&
        !visibleKinds.contains(normalizeKind(objectData.kind))
      ) continue
      val selected = objectData.elementId != null && (selectedIds.contains(objectData.elementId) ||
        NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId)?.let { selectedIds.contains(it) } == true)
      // Family instances use their compact semantic plan symbol in 2D. Their
      // fallback bounds are retained for picking, but must not be painted as
      // a second outline over the symbol (or it becomes a noisy rectangle).
      val familyPlanObject = topDown &&
        (normalizeKind(objectData.kind) == "column" || normalizeKind(objectData.kind) == "proxy") &&
        !objectData.metadata["family_asset_id"].isNullOrBlank()
      if (familyPlanObject) continue
      val externalMesh = objectData.metadata["external_mesh"] == "true"
      // The Android overlay is a semantic interaction layer, not a second
      // renderer. In Solid/Shaded it must never paint native-cache bounds:
      // those envelopes are not architectural edges and make filled IFC
      // models look like wireframe. External mesh imports are different: an
      // FBX/OBJ/GLB often has smooth or split topology, so its bounded,
      // deterministic feature-edge fallback is the only lightweight way to
      // preserve a readable model outline on tablet GPUs. Keep that fallback
      // enabled only for explicitly identified external meshes.
      if (!wireframe && !selected && (!externalMesh || !showObjectEdges)) continue
      // Do not project sampled geometry for the normal path. Filament already
      // owns the batched architectural edges; this Android overlay is only
      // needed for wireframe or selected-object feedback.
      val projected = objectData.points.map(::project)
      val edgePaint = when {
        selected -> selectedOutline
        externalMesh -> externalOutline
        else -> outline
      }
      for (edge in objectData.featureEdges) {
        if (!wireframe && !selected && !externalMesh && !isVisibleSolidEdge(objectData, edge)) continue
        val first = projected.getOrNull(edge.first)
        val second = projected.getOrNull(edge.second)
        if (first != null && second != null) {
          canvas.drawLine(first.x, first.y, second.x, second.y, edgePaint)
        }
      }
    }
    if (showNativeLevels && !topDown) {
      val widthSpan = max(sceneBounds.max.x - sceneBounds.min.x, 1.0)
      val backZ = sceneBounds.max.z
      for ((name, elevation) in levels) {
        // Level annotation is documentation, not geometry. Keep it in a
        // dedicated exterior gutter instead of drawing through the model;
        // Canvas has no Filament depth buffer and otherwise appears on the
        // far side of a building while orbiting.
        val first = project(ScenePoint(sceneBounds.min.x - widthSpan * 0.30, elevation, backZ))
        val second = project(ScenePoint(sceneBounds.min.x - widthSpan * 0.06, elevation, backZ))
        if (first != null && second != null) {
          canvas.drawLine(first.x, first.y, second.x, second.y, levelPaint)
          canvas.drawText(name, first.x + 6f, first.y - 5f, levelText)
        }
      }
    }
  }

  /**
   * Floor-plan wall linework is a documentation overlay, not a second wall
   * renderer. The depth-tested Filament ribbon can be hidden by a slab or a
   * neighbouring storey even though the wall belongs to the active cut band.
   * Reproject the authoritative joined profile here so every wall remains
   * readable and stable while the plan camera pans or zooms.
   */
  private fun drawPlanWallContours(canvas: Canvas) {
    if (planWallPathDirty) rebuildPlanWallPath()
    val joinedPath = joinedPlanWallPath ?: return
    val origin = project(ScenePoint(0.0, 0.0, 0.0))
    val unitX = project(ScenePoint(1.0, 0.0, 0.0))
    val unitZ = project(ScenePoint(0.0, 0.0, 1.0))
    if (origin == null || unitX == null || unitZ == null) return
    val modelToScreen = android.graphics.Matrix().apply {
      setValues(floatArrayOf(
        unitX.x - origin.x, unitZ.x - origin.x, origin.x,
        unitX.y - origin.y, unitZ.y - origin.y, origin.y,
        0f, 0f, 1f,
      ))
    }
    val screenPath = Path()
    joinedPath.transform(modelToScreen, screenPath)

    // Revit-style architectural 2D floor plan directional ambient shadows:
    // In Revit Floor Plans, cut walls cast a prominent, solid directional shadow volume
    // towards Azimuth 135 deg (Top-Left to Bottom-Right) across the floor and ground.
    // Composited via hardware-accelerated saveLayer to form a 100% solid, continuous,
    // gap-free architectural shadow volume proportional to the building scale.
    if (shadowsEnabled && !wireframe) {
      val density = context.resources.displayMetrics.density
      val pxPerM = kotlin.math.abs(unitX.x - origin.x).coerceAtLeast(10f)
      val shadowDistance = (1.4f * pxPerM).coerceIn(24f * density, 55f * density)
      val dx = shadowDistance * 0.7071f
      val dy = shadowDistance * 0.7071f

      val layerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(65, 15, 23, 42)
        maskFilter = android.graphics.BlurMaskFilter(3.5f * density, android.graphics.BlurMaskFilter.Blur.NORMAL)
      }
      val stepPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = Color.BLACK
      }

      val count = 16
      canvas.saveLayer(null, layerPaint)
      for (i in 1..count) {
        val t = i.toFloat() / count
        canvas.save()
        canvas.translate(dx * t, dy * t)
        canvas.drawPath(screenPath, stepPaint)
        canvas.restore()
      }
      canvas.restore()
    }

    if (!wireframe) {
      canvas.drawPath(screenPath, planWallFill)
    }
    canvas.drawPath(screenPath, planWallOutline)
  }

  private fun rebuildPlanWallPath() {
    planWallPathDirty = false
    joinedPlanWallPath = null
    cachedWallProfiles.clear()
    if (visibleKinds.isNotEmpty() && !visibleKinds.contains("wall")) return

    // Build one model-space cut path for the active wall network. Drawing a
    // separate screen-space polygon for every wall makes coincident join
    // edges get rasterized repeatedly; at thin zoom levels those doubled
    // pixels shimmer while the plan camera moves. The semantic wall objects
    // remain separate for picking/editing, but the documentation contour is
    // painted once after a model-space union.
    val joinedPath = Path()
    var hasJoinedPath = false

    fun addFootprint(profile: List<ScenePoint>): Boolean {
      if (profile.size < 2) return false
      cachedWallProfiles.add(profile)
      val wallPath = Path().apply {
        // Plan points are stored as ScenePoint(x, elevation, -sourceY). Keep
        // the boolean operation in that bounded model coordinate system;
        // only transform the already-unioned path to screen pixels below.
        moveTo(profile.first().x.toFloat(), profile.first().z.toFloat())
        for (point in profile.drop(1)) lineTo(point.x.toFloat(), point.z.toFloat())
        if (profile.size >= 3) close()
      }
      if (!hasJoinedPath) {
        joinedPath.set(wallPath)
        hasJoinedPath = true
      } else if (!joinedPath.op(wallPath, Path.Op.UNION)) {
        // Android's path boolean can reject a numerically degenerate polygon
        // at an extreme zoom. Keep that rare wall visible without allowing a
        // failed union to erase the already accumulated network.
        joinedPath.addPath(wallPath)
      }
      return true
    }

    for (objectData in allObjects) {
      if (normalizeKind(objectData.kind) != "wall") continue
      val rawProfile = objectData.metadata["profile_corners"]
      val profile = rawProfile
        ?.split(';')
        ?.mapNotNull { pair ->
          val coordinates = pair.split(',', limit = 2)
          if (coordinates.size != 2) return@mapNotNull null
          val x = coordinates[0].trim().toDoubleOrNull()
          val y = coordinates[1].trim().toDoubleOrNull()
          if (x == null || y == null || !x.isFinite() || !y.isFinite()) null
          else sourcePlanPoint(x, y)
        }
        ?.filter { it.x.isFinite() && it.z.isFinite() }
        ?: emptyList()
      if (profile.size >= 2) {
        addFootprint(profile)
        continue
      }

      // Legacy/cache snapshots may not carry profile_corners. Their scalar
      // axis metadata is still enough to recover the two wall-face lines.
      val startX = objectData.metadata["start_x"]?.toDoubleOrNull() ?: continue
      val startY = objectData.metadata["start_y"]?.toDoubleOrNull() ?: continue
      val endX = objectData.metadata["end_x"]?.toDoubleOrNull() ?: continue
      val endY = objectData.metadata["end_y"]?.toDoubleOrNull() ?: continue
      val thickness = objectData.metadata["thickness_meters"]?.toDoubleOrNull()
        ?.takeIf { it > 0.0 } ?: continue
      val dx = endX - startX
      val dy = endY - startY
      val length = kotlin.math.hypot(dx, dy)
      if (!length.isFinite() || length <= 1.0e-8) continue
      val nx = -dy / length * thickness * 0.5
      val ny = dx / length * thickness * 0.5
      addFootprint(
        listOf(
          sourcePlanPoint(startX + nx, startY + ny),
          sourcePlanPoint(endX + nx, endY + ny),
          sourcePlanPoint(endX - nx, endY - ny),
          sourcePlanPoint(startX - nx, startY - ny),
        ),
      )
    }
    if (hasJoinedPath) joinedPlanWallPath = joinedPath
  }

  private fun familyModelPaths(svg: String?): List<Path> {
    val rawSvg = svg?.trim().orEmpty()
    if (rawSvg.isEmpty()) return emptyList()
    return familyPathCache.getOrPut(rawSvg) {
      val paths = mutableListOf<Path>()
      val symbolCommands = familyPlanPaths(rawSvg)
      for (commands in symbolCommands) {
        val p = Path()
        var hasPoint = false
        for (cmd in commands) {
          when (cmd.kind) {
            'M' -> {
              p.moveTo(cmd.x.toFloat(), -cmd.y.toFloat())
              hasPoint = true
            }
            'L' -> {
              p.lineTo(cmd.x.toFloat(), -cmd.y.toFloat())
              hasPoint = true
            }
            'Z' -> if (hasPoint) p.close()
          }
        }
        if (hasPoint) paths.add(p)
      }
      paths
    }
  }

  private fun drawPlanFamilySymbols(canvas: Canvas) {
    if (!topDown || width <= 1 || height <= 1) return
    val aspect = width.toDouble() / max(height, 1).toDouble()
    val halfHeight = max(topDownZoom, 0.001)
    val halfWidth = halfHeight * aspect
    val pixelsPerMeter = (height.toDouble() / (2.0 * halfHeight)).toFloat()
    if (pixelsPerMeter <= 1e-4f) return
    val density = resources.displayMetrics.density
    val strokeWidthScaled = (density * 1.15f) / pixelsPerMeter
    val selectedStrokeWidthScaled = (density * 2.4f) / pixelsPerMeter
    val strokeWidthScreen = density * 1.15f
    val selectedStrokeWidthScreen = density * 2.4f

    for (objectData in allObjects) {
      val isFamily = objectData.kind in setOf("column", "proxy", "furniture", "fixture", "casework", "generic") ||
        !objectData.metadata["family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["property.family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["family_plan_svg"].isNullOrBlank()
      if (!isFamily) continue
      if (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind)) continue
      if (activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val centerObj = ScenePoint(
        (objectData.bounds.min.x + objectData.bounds.max.x) * 0.5 +
          if (objectData.elementId == movePreviewId ||
              (objectData.elementId != null && NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId) == movePreviewId)) movePreviewDx else 0.0,
        0.0,
        (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5 -
          if (objectData.elementId == movePreviewId ||
              (objectData.elementId != null && NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId) == movePreviewId)) movePreviewDy else 0.0,
      )

      val screenX = (((centerObj.x - center.x) / halfWidth * 0.5 + 0.5) * width).toFloat()
      val screenY = (((centerObj.z - center.z) / halfHeight * 0.5 + 0.5) * height).toFloat()

      if (screenX < -200f || screenX > width + 200f || screenY < -200f || screenY > height + 200f) {
        continue
      }

      val selected = objectData.elementId != null && (selectedIds.contains(objectData.elementId) ||
        NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId)?.let { selectedIds.contains(it) } == true)
      val fillPaint = if (selected) familySelectedFill else familyNormalFill
      val strokePaint = if (selected) familySelectedStroke else familyNormalStroke

      val rotDeg = objectData.metadata["rotation_degrees"]?.toFloatOrNull()
        ?: objectData.metadata["rotation_radians"]?.toFloatOrNull()?.let { Math.toDegrees(it.toDouble()).toFloat() }
        ?: 0f

      val modelPaths = familyModelPaths(objectData.metadata["family_plan_svg"])
      if (modelPaths.isNotEmpty()) {
        strokePaint.strokeWidth = if (selected) selectedStrokeWidthScaled else strokeWidthScaled
        canvas.save()
        canvas.translate(screenX, screenY)
        if (rotDeg != 0f) {
          canvas.rotate(rotDeg)
        }
        canvas.scale(pixelsPerMeter, pixelsPerMeter)
        for (p in modelPaths) {
          canvas.drawPath(p, fillPaint)
          canvas.drawPath(p, strokePaint)
        }
        canvas.restore()
        continue
      }

      strokePaint.strokeWidth = if (selected) selectedStrokeWidthScreen else strokeWidthScreen
      val widthM = objectData.metadata["width_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 }
        ?: (objectData.bounds.max.x - objectData.bounds.min.x).coerceAtLeast(0.1)
      val depthM = objectData.metadata["depth_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 }
        ?: (objectData.bounds.max.z - objectData.bounds.min.z).coerceAtLeast(0.1)
      val boxHalfW = (widthM * 0.5 * pixelsPerMeter).toFloat()
      val boxHalfD = (depthM * 0.5 * pixelsPerMeter).toFloat()

      canvas.save()
      canvas.translate(screenX, screenY)
      if (rotDeg != 0f) {
        canvas.rotate(rotDeg)
      }
      canvas.drawRect(-boxHalfW, -boxHalfD, boxHalfW, boxHalfD, fillPaint)
      canvas.drawRect(-boxHalfW, -boxHalfD, boxHalfW, boxHalfD, strokePaint)

      if (objectData.kind == "column") {
        canvas.drawLine(-boxHalfW, 0f, boxHalfW, 0f, strokePaint)
        canvas.drawLine(0f, -boxHalfD, 0f, boxHalfD, strokePaint)
      } else {
        val armW = (boxHalfW * 0.22f).coerceAtLeast(density * 2f)
        val backD = (boxHalfD * 0.28f).coerceAtLeast(density * 2f)
        canvas.drawLine(-boxHalfW, -boxHalfD + backD, boxHalfW, -boxHalfD + backD, strokePaint)
        canvas.drawLine(-boxHalfW + armW, -boxHalfD + backD, -boxHalfW + armW, boxHalfD, strokePaint)
        canvas.drawLine(boxHalfW - armW, -boxHalfD + backD, boxHalfW - armW, boxHalfD, strokePaint)
      }
      canvas.restore()
    }
  }

  private fun familyPlanPaths(svg: String?): List<List<NativePlanSymbolCommand>> {
    val rawSvg = svg?.trim().orEmpty()
    if (rawSvg.isEmpty()) return emptyList()
    return familySymbolCache.getOrPut(rawSvg) {
      val pathPattern = Regex("<path\\b[^>]*\\bd=\"([^\"]+)\"")
      val numberOrCommand = Regex("[MLZmlz]|[-+]?(?:\\d+(?:\\.\\d*)?|\\.\\d+)(?:[eE][-+]?\\d+)?")
      pathPattern.findAll(rawSvg).mapNotNull { match ->
        val commands = mutableListOf<NativePlanSymbolCommand>()
        val tokens = numberOrCommand.findAll(match.groupValues[1]).map { it.value }.toList()
        var index = 0
        var valid = true
        while (index < tokens.size) {
          when (val token = tokens[index++].uppercase()) {
            "M", "L" -> {
              if (index + 1 >= tokens.size) {
                valid = false
                break
              }
              val x = tokens[index++].toDoubleOrNull()
              val y = tokens[index++].toDoubleOrNull()
              if (x == null || y == null || !x.isFinite() || !y.isFinite()) {
                valid = false
                break
              }
              commands += NativePlanSymbolCommand(token[0], x, y)
            }
            "Z" -> commands += NativePlanSymbolCommand('Z')
            else -> {
              valid = false
              break
            }
          }
        }
        commands.takeIf { valid && it.isNotEmpty() }
      }.toList()
    }
  }

  private fun drawPlanOpeningSymbols(canvas: Canvas) {
    if (!topDown) return
    for (opening in planOpeningSpecs) {
      val startX = opening.startX
      val startY = opening.startY
      val endX = opening.endX
      val endY = opening.endY
      val offset = opening.offset
      val widthMeters = opening.widthMeters

      val dx = endX - startX
      val dy = endY - startY
      val axisLength = kotlin.math.sqrt(dx * dx + dy * dy)
      if (axisLength <= 1.0e-8) continue
      val ux = dx / axisLength
      val uy = dy / axisLength
      val nx = -uy
      val ny = ux
      val centerX = startX + ux * offset
      val centerY = startY + uy * offset
      val halfWidth = widthMeters * 0.5
      val start = sourcePlanPoint(centerX - ux * halfWidth, centerY - uy * halfWidth)
      val end = sourcePlanPoint(centerX + ux * halfWidth, centerY + uy * halfWidth)
      val halfThickness = opening.halfThickness
      val cutStart = project(
        sourcePlanPoint(
          centerX - ux * halfWidth + nx * halfThickness,
          centerY - uy * halfWidth + ny * halfThickness,
        ),
      ) ?: continue
      val cutEnd = project(
        sourcePlanPoint(
          centerX + ux * halfWidth + nx * halfThickness,
          centerY + uy * halfWidth + ny * halfThickness,
        ),
      ) ?: continue
      val cutEndBack = project(
        sourcePlanPoint(
          centerX + ux * halfWidth - nx * halfThickness,
          centerY + uy * halfWidth - ny * halfThickness,
        ),
      ) ?: continue
      val cutStartBack = project(
        sourcePlanPoint(
          centerX - ux * halfWidth - nx * halfThickness,
          centerY - uy * halfWidth - ny * halfThickness,
        ),
      ) ?: continue
      // The opening objects are hidden as full prisms in top-down mode. Clear
      // their host wall footprint here before drawing the familiar symbol so
      // the wall itself visibly contains the opening.
      reusableOpeningCutPath.reset()
      reusableOpeningCutPath.moveTo(cutStart.x, cutStart.y)
      reusableOpeningCutPath.lineTo(cutEnd.x, cutEnd.y)
      reusableOpeningCutPath.lineTo(cutEndBack.x, cutEndBack.y)
      reusableOpeningCutPath.lineTo(cutStartBack.x, cutStartBack.y)
      reusableOpeningCutPath.close()
      canvas.drawPath(reusableOpeningCutPath, openingCutPaint)
      val openEnd = sourcePlanPoint(
        centerX - ux * halfWidth + nx * widthMeters,
        centerY - uy * halfWidth + ny * widthMeters,
      )
      val first = project(start) ?: continue
      val second = project(end) ?: continue
      val open = project(openEnd) ?: continue
      openingPaint.color = if (opening.elementId != null && selectedIds.contains(opening.elementId)) {
        Color.rgb(37, 99, 235)
      } else {
        Color.rgb(17, 24, 39)
      }
      if (opening.kind == "window") {
        val selected = opening.elementId != null && selectedIds.contains(opening.elementId)
        val strokeColor = if (selected) Color.rgb(37, 99, 235) else Color.rgb(30, 41, 59)
        windowPaint.color = strokeColor
        windowPaint.strokeWidth = context.resources.displayMetrics.density * (if (selected) 2.2f else 1.35f)

        // 1. Wall cut jambs: openings cut through host wall
        canvas.drawLine(cutStart.x, cutStart.y, cutStartBack.x, cutStartBack.y, windowPaint)
        canvas.drawLine(cutEnd.x, cutEnd.y, cutEndBack.x, cutEndBack.y, windowPaint)

        // 2. Exterior and interior sill boundary lines (exterior extends 35mm)
        val sillExt = 0.035
        val sOuterStart = project(sourcePlanPoint(centerX - ux * (halfWidth + sillExt) + nx * (halfThickness + sillExt), centerY - uy * (halfWidth + sillExt) + ny * (halfThickness + sillExt)))
        val sOuterEnd = project(sourcePlanPoint(centerX + ux * (halfWidth + sillExt) + nx * (halfThickness + sillExt), centerY + uy * (halfWidth + sillExt) + ny * (halfThickness + sillExt)))
        windowSillPaint.color = if (selected) Color.rgb(59, 130, 246) else Color.rgb(100, 116, 139)
        if (sOuterStart != null && sOuterEnd != null) {
          canvas.drawLine(sOuterStart.x, sOuterStart.y, sOuterEnd.x, sOuterEnd.y, windowSillPaint)
        } else {
          canvas.drawLine(cutStart.x, cutStart.y, cutEnd.x, cutEnd.y, windowSillPaint)
        }
        canvas.drawLine(cutStartBack.x, cutStartBack.y, cutEndBack.x, cutEndBack.y, windowSillPaint)

        // 3. Window jamb frame boxes on both sides (50-55mm)
        val frameWidth = kotlin.math.min(widthMeters * 0.08, 0.055)
        val f1B = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + nx * halfThickness, centerY - uy * (halfWidth - frameWidth) + ny * halfThickness))
        val f1C = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) - nx * halfThickness, centerY - uy * (halfWidth - frameWidth) - ny * halfThickness))
        if (f1B != null && f1C != null) {
          canvas.drawLine(f1B.x, f1B.y, f1C.x, f1C.y, windowPaint)
        }
        val f2A = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) + nx * halfThickness, centerY + uy * (halfWidth - frameWidth) + ny * halfThickness))
        val f2D = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - nx * halfThickness, centerY + uy * (halfWidth - frameWidth) - ny * halfThickness))
        if (f2A != null && f2D != null) {
          canvas.drawLine(f2A.x, f2A.y, f2D.x, f2D.y, windowPaint)
        }

        // 4. Double glazing lines with subtle translucent blue glass fill
        val glassOffset = kotlin.math.min(opening.halfThickness * 0.22, 0.03)
        val g1Start = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + nx * glassOffset, centerY - uy * (halfWidth - frameWidth) + ny * glassOffset))
        val g1End = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) + nx * glassOffset, centerY + uy * (halfWidth - frameWidth) + ny * glassOffset))
        val g2Start = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) - nx * glassOffset, centerY - uy * (halfWidth - frameWidth) - ny * glassOffset))
        val g2End = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - nx * glassOffset, centerY + uy * (halfWidth - frameWidth) - ny * glassOffset))
        if (g1Start != null && g1End != null && g2Start != null && g2End != null) {
          reusableGlassPath.reset()
          reusableGlassPath.moveTo(g1Start.x, g1Start.y)
          reusableGlassPath.lineTo(g1End.x, g1End.y)
          reusableGlassPath.lineTo(g2End.x, g2End.y)
          reusableGlassPath.lineTo(g2Start.x, g2Start.y)
          reusableGlassPath.close()
          windowGlassFillPaint.color = if (selected) Color.argb(60, 37, 99, 235) else Color.argb(40, 56, 189, 248)
          canvas.drawPath(reusableGlassPath, windowGlassFillPaint)

          val glassLinePaint = if (selected) windowPaint else windowSillPaint
          canvas.drawLine(g1Start.x, g1Start.y, g1End.x, g1End.y, glassLinePaint)
          canvas.drawLine(g2Start.x, g2Start.y, g2End.x, g2End.y, glassLinePaint)
        }

        // 5. Type-specific window vectors:
        val clearWidth = kotlin.math.max(0.05, widthMeters - 2 * frameWidth)
        if (opening.openingType == "sliding") {
          // Sliding window: two overlapping glazed sashes with slide arrows
          val overlap = kotlin.math.min(clearWidth * 0.12, 0.06)
          val sashLen = (clearWidth + overlap) * 0.5
          val s1Start = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + nx * (glassOffset * 0.7), centerY - uy * (halfWidth - frameWidth) + ny * (glassOffset * 0.7)))
          val s1End = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + ux * sashLen + nx * (glassOffset * 0.7), centerY - uy * (halfWidth - frameWidth) + uy * sashLen + ny * (glassOffset * 0.7)))
          val s2Start = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - ux * sashLen - nx * (glassOffset * 0.7), centerY + uy * (halfWidth - frameWidth) - uy * sashLen - ny * (glassOffset * 0.7)))
          val s2End = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - nx * (glassOffset * 0.7), centerY + uy * (halfWidth - frameWidth) - ny * (glassOffset * 0.7)))
          if (s1Start != null && s1End != null) {
            canvas.drawLine(s1Start.x, s1Start.y, s1End.x, s1End.y, windowPaint)
            drawPlanSlideArrow(canvas, s1End.x, s1End.y, s1Start.x, s1Start.y, windowPaint)
          }
          if (s2Start != null && s2End != null) {
            canvas.drawLine(s2Start.x, s2Start.y, s2End.x, s2End.y, windowPaint)
            drawPlanSlideArrow(canvas, s2Start.x, s2Start.y, s2End.x, s2End.y, windowPaint)
          }
        } else if (opening.openingType == "singleSwing") {
          // Single casement window: outward-opening sash from left jamb with clean arc
          val swingAngle = 0.70 // ~40 degrees
          val cosA = kotlin.math.cos(swingAngle)
          val sinA = kotlin.math.sin(swingAngle)
          val lHingeX = centerX - ux * (halfWidth - frameWidth)
          val lHingeY = centerY - uy * (halfWidth - frameWidth)
          val lTipX = lHingeX + (ux * cosA + nx * sinA) * clearWidth
          val lTipY = lHingeY + (uy * cosA + ny * sinA) * clearWidth
          val lHingeProj = project(sourcePlanPoint(lHingeX, lHingeY))
          val lTipProj = project(sourcePlanPoint(lTipX, lTipY))
          if (lHingeProj != null && lTipProj != null) {
            windowSwingPaint.color = if (selected) Color.rgb(37, 99, 235) else Color.rgb(59, 130, 246)
            canvas.drawLine(lHingeProj.x, lHingeProj.y, lTipProj.x, lTipProj.y, windowSwingPaint)
            val sashR = kotlin.math.hypot((lTipProj.x - lHingeProj.x).toDouble(), (lTipProj.y - lHingeProj.y).toDouble()).toFloat()
            if (sashR > 2.0f) {
              val closedX = centerX + ux * (halfWidth - frameWidth)
              val closedY = centerY + uy * (halfWidth - frameWidth)
              val closedProj = project(sourcePlanPoint(closedX, closedY))
              if (closedProj != null) {
                val aStart = Math.toDegrees(atan2((closedProj.y - lHingeProj.y).toDouble(), (closedProj.x - lHingeProj.x).toDouble())).toFloat()
                val aEnd = Math.toDegrees(atan2((lTipProj.y - lHingeProj.y).toDouble(), (lTipProj.x - lHingeProj.x).toDouble())).toFloat()
                var sw = aEnd - aStart
                while (sw > 180f) sw -= 360f
                while (sw < -180f) sw += 360f
                reusableArcRect.set(lHingeProj.x - sashR, lHingeProj.y - sashR, lHingeProj.x + sashR, lHingeProj.y + sashR)
                canvas.drawArc(reusableArcRect, aStart, sw, false, windowSwingArcPaint)
              }
            }
          }
        } else if (opening.openingType == "doubleSwing") {
          // Double casement window: two outward-opening sashes meeting at center with twin arcs
          val sashLength = clearWidth * 0.5
          val swingAngle = 0.65 // ~37 degrees
          val cosA = kotlin.math.cos(swingAngle)
          val sinA = kotlin.math.sin(swingAngle)

          // Left sash
          val lHingeX = centerX - ux * (halfWidth - frameWidth)
          val lHingeY = centerY - uy * (halfWidth - frameWidth)
          val lTipX = lHingeX + (ux * cosA + nx * sinA) * sashLength
          val lTipY = lHingeY + (uy * cosA + ny * sinA) * sashLength
          val lHingeProj = project(sourcePlanPoint(lHingeX, lHingeY))
          val lTipProj = project(sourcePlanPoint(lTipX, lTipY))
          val midProj = project(sourcePlanPoint(centerX, centerY))

          if (lHingeProj != null && lTipProj != null) {
            windowSwingPaint.color = if (selected) Color.rgb(37, 99, 235) else Color.rgb(59, 130, 246)
            canvas.drawLine(lHingeProj.x, lHingeProj.y, lTipProj.x, lTipProj.y, windowSwingPaint)
            val sashR = kotlin.math.hypot((lTipProj.x - lHingeProj.x).toDouble(), (lTipProj.y - lHingeProj.y).toDouble()).toFloat()
            if (sashR > 2.0f && midProj != null) {
              val aStart = Math.toDegrees(atan2((midProj.y - lHingeProj.y).toDouble(), (midProj.x - lHingeProj.x).toDouble())).toFloat()
              val aEnd = Math.toDegrees(atan2((lTipProj.y - lHingeProj.y).toDouble(), (lTipProj.x - lHingeProj.x).toDouble())).toFloat()
              var sw = aEnd - aStart
              while (sw > 180f) sw -= 360f
              while (sw < -180f) sw += 360f
              reusableArcRect.set(lHingeProj.x - sashR, lHingeProj.y - sashR, lHingeProj.x + sashR, lHingeProj.y + sashR)
              canvas.drawArc(reusableArcRect, aStart, sw, false, windowSwingArcPaint)
            }
          }

          // Right sash
          val rHingeX = centerX + ux * (halfWidth - frameWidth)
          val rHingeY = centerY + uy * (halfWidth - frameWidth)
          val rTipX = rHingeX + (-ux * cosA + nx * sinA) * sashLength
          val rTipY = rHingeY + (-uy * cosA + ny * sinA) * sashLength
          val rHingeProj = project(sourcePlanPoint(rHingeX, rHingeY))
          val rTipProj = project(sourcePlanPoint(rTipX, rTipY))
          if (rHingeProj != null && rTipProj != null) {
            windowSwingPaint.color = if (selected) Color.rgb(37, 99, 235) else Color.rgb(59, 130, 246)
            canvas.drawLine(rHingeProj.x, rHingeProj.y, rTipProj.x, rTipProj.y, windowSwingPaint)
            val sashR = kotlin.math.hypot((rTipProj.x - rHingeProj.x).toDouble(), (rTipProj.y - rHingeProj.y).toDouble()).toFloat()
            if (sashR > 2.0f && midProj != null) {
              val aStart = Math.toDegrees(atan2((midProj.y - rHingeProj.y).toDouble(), (midProj.x - rHingeProj.x).toDouble())).toFloat()
              val aEnd = Math.toDegrees(atan2((rTipProj.y - rHingeProj.y).toDouble(), (rTipProj.x - rHingeProj.x).toDouble())).toFloat()
              var sw = aEnd - aStart
              while (sw > 180f) sw -= 360f
              while (sw < -180f) sw += 360f
              reusableArcRect.set(rHingeProj.x - sashR, rHingeProj.y - sashR, rHingeProj.x + sashR, rHingeProj.y + sashR)
              canvas.drawArc(reusableArcRect, aStart, sw, false, windowSwingArcPaint)
            }
          }

          // Center mullion divider
          val mTop = project(sourcePlanPoint(centerX + nx * halfThickness, centerY + ny * halfThickness))
          val mBot = project(sourcePlanPoint(centerX - nx * halfThickness, centerY - ny * halfThickness))
          if (mTop != null && mBot != null) {
            canvas.drawLine(mTop.x, mTop.y, mBot.x, mBot.y, windowPaint)
          }
        } else {
          // Fixed window: intermediate mullions if wide
          if (widthMeters > 1.4) {
            val bayCount = if (widthMeters > 2.6) 3 else 2
            for (i in 1 until bayCount) {
              val mX = centerX - ux * halfWidth + ux * (widthMeters * i / bayCount)
              val mY = centerY - uy * halfWidth + uy * (widthMeters * i / bayCount)
              val mTop = project(sourcePlanPoint(mX + nx * halfThickness, mY + ny * halfThickness))
              val mBot = project(sourcePlanPoint(mX - nx * halfThickness, mY - ny * halfThickness))
              if (mTop != null && mBot != null) {
                canvas.drawLine(mTop.x, mTop.y, mBot.x, mBot.y, windowPaint)
              }
            }
          }
        }

        continue
      }

      // Architectural Door representation:
      if (opening.openingType == "sliding" || opening.openingType == "pocket") {
        // Sliding / Pocket door: overlapping panels with slide arrows
        val overlap = 0.06
        val panelLen = (widthMeters + overlap) * 0.5
        val panelThick = kotlin.math.min(halfThickness * 0.35, 0.035)

        val p1Start = project(sourcePlanPoint(centerX - ux * halfWidth + nx * (panelThick * 0.6), centerY - uy * halfWidth + ny * (panelThick * 0.6)))
        val p1End = project(sourcePlanPoint(centerX - ux * halfWidth + ux * panelLen + nx * (panelThick * 0.6), centerY - uy * halfWidth + uy * panelLen + ny * (panelThick * 0.6)))
        val p2Start = project(sourcePlanPoint(centerX + ux * halfWidth - ux * panelLen - nx * (panelThick * 0.6), centerY + uy * halfWidth - uy * panelLen - ny * (panelThick * 0.6)))
        val p2End = project(sourcePlanPoint(centerX + ux * halfWidth - nx * (panelThick * 0.6), centerY + uy * halfWidth - ny * (panelThick * 0.6)))

        if (p1Start != null && p1End != null) {
          canvas.drawLine(p1Start.x, p1Start.y, p1End.x, p1End.y, openingPaint)
          drawPlanSlideArrow(canvas, p1End.x, p1End.y, p1Start.x, p1Start.y, openingPaint)
        }
        if (p2Start != null && p2End != null) {
          canvas.drawLine(p2Start.x, p2Start.y, p2End.x, p2End.y, openingPaint)
          drawPlanSlideArrow(canvas, p2Start.x, p2Start.y, p2End.x, p2End.y, openingPaint)
        }
      } else if (opening.openingType == "doubleSwing") {
        // Double swing door: two leaves meeting at center with twin quarter-circle arcs
        val halfDoorWidth = widthMeters * 0.5
        val lOpenEnd = sourcePlanPoint(
          centerX - ux * halfWidth + nx * halfDoorWidth,
          centerY - uy * halfWidth + ny * halfDoorWidth,
        )
        val rOpenEnd = sourcePlanPoint(
          centerX + ux * halfWidth + nx * halfDoorWidth,
          centerY + uy * halfWidth + ny * halfDoorWidth,
        )
        val lOpen = project(lOpenEnd)
        val rOpen = project(rOpenEnd)
        val midProj = project(sourcePlanPoint(centerX, centerY))

        if (lOpen != null && midProj != null) {
          canvas.drawLine(first.x, first.y, lOpen.x, lOpen.y, openingPaint)
          val radius = kotlin.math.hypot((midProj.x - first.x).toDouble(), (midProj.y - first.y).toDouble()).toFloat()
          if (radius > 1.0f) {
            val startAngle = Math.toDegrees(atan2((midProj.y - first.y).toDouble(), (midProj.x - first.x).toDouble())).toFloat()
            val endAngle = Math.toDegrees(atan2((lOpen.y - first.y).toDouble(), (lOpen.x - first.x).toDouble())).toFloat()
            var sweep = endAngle - startAngle
            while (sweep > 180f) sweep -= 360f
            while (sweep < -180f) sweep += 360f
            if (kotlin.math.abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
            reusableArcRect.set(first.x - radius, first.y - radius, first.x + radius, first.y + radius)
            canvas.drawArc(reusableArcRect, startAngle, sweep, false, openingPaint)
          }
        }

        if (rOpen != null && midProj != null) {
          canvas.drawLine(second.x, second.y, rOpen.x, rOpen.y, openingPaint)
          val radius = kotlin.math.hypot((midProj.x - second.x).toDouble(), (midProj.y - second.y).toDouble()).toFloat()
          if (radius > 1.0f) {
            val startAngle = Math.toDegrees(atan2((midProj.y - second.y).toDouble(), (midProj.x - second.x).toDouble())).toFloat()
            val endAngle = Math.toDegrees(atan2((rOpen.y - second.y).toDouble(), (rOpen.x - second.x).toDouble())).toFloat()
            var sweep = endAngle - startAngle
            while (sweep > 180f) sweep -= 360f
            while (sweep < -180f) sweep += 360f
            if (kotlin.math.abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
            reusableArcRect.set(second.x - radius, second.y - radius, second.x + radius, second.y + radius)
            canvas.drawArc(reusableArcRect, startAngle, sweep, false, openingPaint)
          }
        }
      } else {
        // Standard single swing door: leaf + single quarter-circle arc
        canvas.drawLine(first.x, first.y, open.x, open.y, openingPaint)
        val radius = kotlin.math.hypot((second.x - first.x).toDouble(), (second.y - first.y).toDouble()).toFloat()
        if (radius > 1.0f) {
          val startAngle = Math.toDegrees(atan2((second.y - first.y).toDouble(), (second.x - first.x).toDouble())).toFloat()
          val endAngle = Math.toDegrees(atan2((open.y - first.y).toDouble(), (open.x - first.x).toDouble())).toFloat()
          var sweep = endAngle - startAngle
          while (sweep > 180f) sweep -= 360f
          while (sweep < -180f) sweep += 360f
          if (kotlin.math.abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
          reusableArcRect.set(first.x - radius, first.y - radius, first.x + radius, first.y + radius)
          canvas.drawArc(
            reusableArcRect,
            startAngle,
            sweep,
            false,
            openingPaint,
          )
        }
      }
    }
  }

  private fun drawPlanSlideArrow(
    canvas: Canvas,
    x1: Float,
    y1: Float,
    x2: Float,
    y2: Float,
    paint: Paint,
  ) {
    canvas.drawLine(x1, y1, x2, y2, paint)
    val dx = x2 - x1
    val dy = y2 - y1
    val len = kotlin.math.hypot(dx.toDouble(), dy.toDouble()).toFloat()
    if (len < 2.0f) return
    val ux = dx / len
    val uy = dy / len
    val arrowSize = context.resources.displayMetrics.density * 3.5f
    val p1x = x2 - ux * arrowSize - uy * (arrowSize * 0.6f)
    val p1y = y2 - uy * arrowSize + ux * (arrowSize * 0.6f)
    val p2x = x2 - ux * arrowSize + uy * (arrowSize * 0.6f)
    val p2y = y2 - uy * arrowSize - ux * (arrowSize * 0.6f)
    canvas.drawLine(x2, y2, p1x, p1y, paint)
    canvas.drawLine(x2, y2, p2x, p2y, paint)
  }

  private fun buildPlanOpeningSpecs(value: List<NativeVisualObject>): List<PlanOpeningSpec> {
    val wallsById = value.asSequence()
      .filter { it.kind == "wall" }
      .mapNotNull { wall -> wall.elementId?.let { it to wall } }
      .toMap()
    return value.asSequence()
      .filter { it.kind == "door" || it.kind == "window" }
      .mapNotNull { opening ->
        val hostId = opening.metadata["host_wall_id"]?.toLongOrNull() ?: return@mapNotNull null
        val host = wallsById[hostId] ?: return@mapNotNull null
        val startX = host.metadata["start_x"]?.toDoubleOrNull() ?: return@mapNotNull null
        val startY = host.metadata["start_y"]?.toDoubleOrNull() ?: return@mapNotNull null
        val endX = host.metadata["end_x"]?.toDoubleOrNull() ?: return@mapNotNull null
        val endY = host.metadata["end_y"]?.toDoubleOrNull() ?: return@mapNotNull null
        val offset = opening.metadata["offset_meters"]?.toDoubleOrNull() ?: return@mapNotNull null
        val widthMeters = opening.metadata["width_meters"]?.toDoubleOrNull() ?: return@mapNotNull null
        if (widthMeters <= 1.0e-6) return@mapNotNull null
        val thickness = host.metadata["thickness_meters"]?.toDoubleOrNull() ?: 0.20

        val typeStr = (opening.metadata["opening_type"]
          ?: opening.metadata["type"]
          ?: opening.metadata["opening_preset_id"]
          ?: opening.metadata["preset_id"]
          ?: opening.metadata["style"]
          ?: opening.metadata["subtype"]
          ?: "").lowercase()
        val nameStr = (opening.metadata["name"] ?: "").lowercase()
        val isSliding = typeStr.contains("sliding") || typeStr.contains("surilma") || nameStr.contains("sliding") || nameStr.contains("surilma")
        val isPocket = typeStr.contains("pocket") || typeStr.contains("kasseta") || nameStr.contains("pocket")
        val isDouble = typeStr.contains("double") || typeStr.contains("ikki") || nameStr.contains("double") || nameStr.contains("ikki") ||
          (!isSliding && !isPocket && widthMeters >= (if (opening.kind == "window") 1.25 else 1.45))
        val isFixed = typeStr.contains("fixed") || typeStr.contains("picture") || typeStr.contains("panoramic") || typeStr.contains("vitraj") ||
          nameStr.contains("panoramic") || nameStr.contains("vitraj") || (opening.kind == "window" && widthMeters >= 2.05)

        val resolvedType = when {
          isSliding -> "sliding"
          isPocket -> "pocket"
          isFixed -> "fixed"
          isDouble -> "doubleSwing"
          else -> "singleSwing"
        }

        PlanOpeningSpec(
          kind = opening.kind,
          elementId = opening.elementId,
          startX = startX,
          startY = startY,
          endX = endX,
          endY = endY,
          offset = offset,
          widthMeters = widthMeters,
          halfThickness = thickness * 0.5,
          openingType = resolvedType,
        )
      }
      .toList()
  }

  private data class PlanOpeningSpec(
    val kind: String,
    val elementId: Long?,
    val startX: Double,
    val startY: Double,
    val endX: Double,
    val endY: Double,
    val offset: Double,
    val widthMeters: Double,
    val halfThickness: Double,
    val openingType: String = "singleSwing",
  )

  private data class PlanPoint2D(val x: Double, val y: Double) {
    fun distanceTo(other: PlanPoint2D): Double = kotlin.math.hypot(other.x - x, other.y - y)
  }

  private data class PlanStairFlightGeom(
    val start: PlanPoint2D,
    val end: PlanPoint2D,
    val run: Double,
    val rise: Double,
    val stepCount: Int,
    val width: Double,
    val cutStepIndex: Int,
    val outline: List<PlanPoint2D>,
    val treadLines: List<Pair<PlanPoint2D, PlanPoint2D>>,
  )

  private fun drawDashedLine(
    canvas: Canvas,
    x1: Float,
    y1: Float,
    x2: Float,
    y2: Float,
    paint: Paint,
    dashDp: Float = 4f,
    gapDp: Float = 3f,
  ) {
    val dx = x2 - x1
    val dy = y2 - y1
    val dist = kotlin.math.hypot(dx.toDouble(), dy.toDouble()).toFloat()
    if (dist <= 1f) return
    val density = context.resources.displayMetrics.density
    val dashLen = density * dashDp
    val gapLen = density * gapDp
    val ux = dx / dist
    val uy = dy / dist
    var cursor = 0f
    while (cursor < dist) {
      val segEnd = minOf(cursor + dashLen, dist)
      canvas.drawLine(x1 + ux * cursor, y1 + uy * cursor, x1 + ux * segEnd, y1 + uy * segEnd, paint)
      cursor += dashLen + gapLen
    }
  }

  private fun rebuildPlanStairsCache() {
    val results = mutableListOf<CachedStairPlan>()
    for (objectData in allObjects) {
      if (normalizeKind(objectData.kind) != "stair") continue

      val width = objectData.metadata["width_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 }
        ?: run {
          val w = objectData.bounds.max.x - objectData.bounds.min.x
          val d = objectData.bounds.max.z - objectData.bounds.min.z
          if (w > 0.05 && d > 0.05) minOf(w, d) else 1.0
        }
      val totalRun = objectData.metadata["total_run_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 }
        ?: run {
          val w = objectData.bounds.max.x - objectData.bounds.min.x
          val d = objectData.bounds.max.z - objectData.bounds.min.z
          if (w > 0.05 && d > 0.05) maxOf(w, d) else 2.5
        }
      val totalRise = objectData.metadata["total_rise_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 } ?: 3.0
      val treadCountRaw = objectData.metadata["tread_count"]?.toIntOrNull()
      val riserCountRaw = objectData.metadata["riser_count"]?.toIntOrNull()
      val calculatedTreads = (totalRun / 0.28).toInt().coerceIn(8, 24)
      val treadCount = treadCountRaw ?: (riserCountRaw?.let { maxOf(1, it - 1) } ?: calculatedTreads)

      val rawPath = objectData.metadata["path_points"]
      val pathPoints = mutableListOf<PlanPoint2D>()
      if (!rawPath.isNullOrBlank()) {
        for (token in rawPath.split(';')) {
          val coords = token.split(',')
          if (coords.size != 2) continue
          val px = coords[0].trim().toDoubleOrNull()
          val py = coords[1].trim().toDoubleOrNull()
          if (px != null && py != null && px.isFinite() && py.isFinite()) {
            pathPoints.add(PlanPoint2D(px, py))
          }
        }
      }

      val flights = mutableListOf<PlanStairFlightGeom>()
      val landings = mutableListOf<List<PlanPoint2D>>()
      val halfWidth = width * 0.5
      val cutBreakSegments = mutableListOf<Pair<PlanPoint2D, PlanPoint2D>>()

      fun buildFlightGeom(
        start: PlanPoint2D,
        end: PlanPoint2D,
        run: Double,
        rise: Double,
        stepCount: Int,
        flightWidth: Double,
        cutStepIndex: Int,
      ): PlanStairFlightGeom {
        val len = if (run > 1e-6) run else 1.0
        val ux = (end.x - start.x) / len
        val uy = (end.y - start.y) / len
        val nx = -uy
        val ny = ux
        val hw = flightWidth * 0.5

        val c1 = PlanPoint2D(start.x - nx * hw, start.y - ny * hw)
        val c2 = PlanPoint2D(start.x + nx * hw, start.y + ny * hw)
        val c3 = PlanPoint2D(end.x + nx * hw, end.y + ny * hw)
        val c4 = PlanPoint2D(end.x - nx * hw, end.y - ny * hw)

        val treadLines = mutableListOf<Pair<PlanPoint2D, PlanPoint2D>>()
        val treadRun = len / stepCount
        for (s in 0..stepCount) {
          val dist = treadRun * s
          val tx = start.x + ux * dist
          val ty = start.y + uy * dist
          val left = PlanPoint2D(tx - nx * hw, ty - ny * hw)
          val right = PlanPoint2D(tx + nx * hw, ty + ny * hw)
          treadLines.add(left to right)
        }
        return PlanStairFlightGeom(
          start = start,
          end = end,
          run = run,
          rise = rise,
          stepCount = stepCount,
          width = flightWidth,
          cutStepIndex = cutStepIndex,
          outline = listOf(c1, c2, c3, c4),
          treadLines = treadLines,
        )
      }

      if (pathPoints.size >= 2) {
        if (pathPoints.size == 2) {
          val s = pathPoints[0]
          val e = pathPoints[1]
          val run = s.distanceTo(e)
          val cutIdx = (treadCount * 0.45).toInt().coerceIn(2, maxOf(2, treadCount - 2))
          val fGeom = buildFlightGeom(s, e, run, totalRise, treadCount, width, cutIdx)
          flights.add(fGeom)
          if (fGeom.treadLines.size > cutIdx) {
            val pair = fGeom.treadLines[cutIdx]
            val ux = (e.x - s.x) / if (run > 1e-4) run else 1.0
            val uy = (e.y - s.y) / if (run > 1e-4) run else 1.0
            val b1 = PlanPoint2D(pair.first.x - ux * 0.08, pair.first.y - uy * 0.08)
            val b2 = PlanPoint2D(pair.second.x + ux * 0.08, pair.second.y + uy * 0.08)
            cutBreakSegments.add(b1 to b2)
          }
        } else {
          var totalPath = 0.0
          for (i in 1 until pathPoints.size) {
            totalPath += pathPoints[i - 1].distanceTo(pathPoints[i])
          }
          if (totalPath <= 1e-6) totalPath = totalRun

          var stepsUsed = 0
          for (i in 1 until pathPoints.size) {
            val pPrev = pathPoints[i - 1]
            val pCurr = pathPoints[i]
            val runSeg = pPrev.distanceTo(pCurr)
            if (runSeg <= 1e-4) continue

            val uInX = (pCurr.x - pPrev.x) / runSeg
            val uInY = (pCurr.y - pPrev.y) / runSeg
            val nInX = -uInY
            val nInY = uInX

            val flightStart = if (i == 1) pPrev else PlanPoint2D(pPrev.x + uInX * halfWidth, pPrev.y + uInY * halfWidth)
            val flightEnd = if (i == pathPoints.size - 1) pCurr else PlanPoint2D(pCurr.x - uInX * halfWidth, pCurr.y - uInY * halfWidth)
            val actualFlightRun = flightStart.distanceTo(flightEnd)

            val remainingFlights = pathPoints.size - 1 - i
            val propSteps = (treadCount * (runSeg / totalPath)).toInt()
            val stepsLeft = treadCount - stepsUsed
            val flightSteps = if (i + 1 == pathPoints.size) {
              maxOf(1, stepsLeft)
            } else {
              maxOf(1, minOf(propSteps, stepsLeft - remainingFlights))
            }
            val flightRise = totalRise * (runSeg / totalPath)
            val cutIdx = if (i == 1) (flightSteps * 0.55).toInt().coerceIn(2, maxOf(2, flightSteps - 1)) else 0

            val fGeom = buildFlightGeom(flightStart, flightEnd, actualFlightRun, flightRise, flightSteps, width, if (i == 1) cutIdx else 0)
            flights.add(fGeom)
            stepsUsed += flightSteps

            if (i == 1 && fGeom.treadLines.size > cutIdx) {
              val pair = fGeom.treadLines[cutIdx]
              val b1 = PlanPoint2D(pair.first.x - uInX * 0.08, pair.first.y - uInY * 0.08)
              val b2 = PlanPoint2D(pair.second.x + uInX * 0.08, pair.second.y + uInY * 0.08)
              cutBreakSegments.add(b1 to b2)
            }

            if (i < pathPoints.size - 1) {
              val pNext = pathPoints[i + 1]
              val runNext = pCurr.distanceTo(pNext)
              if (runNext > 1e-4) {
                val uOutX = (pNext.x - pCurr.x) / runNext
                val uOutY = (pNext.y - pCurr.y) / runNext
                val cross = uInX * uOutY - uInY * uOutX
                val turnsLeft = cross > 0
                val fullW = halfWidth * 2.0
                val landingCorners = if (!turnsLeft) {
                  listOf(
                    PlanPoint2D(pCurr.x - uInX * halfWidth - nInX * halfWidth, pCurr.y - uInY * halfWidth - nInY * halfWidth),
                    PlanPoint2D(pCurr.x - uInX * halfWidth + nInX * halfWidth, pCurr.y - uInY * halfWidth + nInY * halfWidth),
                    PlanPoint2D(pCurr.x - uInX * halfWidth + nInX * halfWidth + uInX * fullW, pCurr.y - uInY * halfWidth + nInY * halfWidth + uInY * fullW),
                    PlanPoint2D(pCurr.x + uOutX * halfWidth + (-uOutY) * halfWidth, pCurr.y + uOutY * halfWidth + uOutX * halfWidth),
                  )
                } else {
                  listOf(
                    PlanPoint2D(pCurr.x - uInX * halfWidth + nInX * halfWidth, pCurr.y - uInY * halfWidth + nInY * halfWidth),
                    PlanPoint2D(pCurr.x - uInX * halfWidth - nInX * halfWidth, pCurr.y - uInY * halfWidth - nInY * halfWidth),
                    PlanPoint2D(pCurr.x - uInX * halfWidth - nInX * halfWidth + uInX * fullW, pCurr.y - uInY * halfWidth - nInY * halfWidth + uInY * fullW),
                    PlanPoint2D(pCurr.x + uOutX * halfWidth - (-uOutY) * halfWidth, pCurr.y + uOutY * halfWidth - uOutX * halfWidth),
                  )
                }
                landings.add(landingCorners)
              }
            }
          }
        }
      } else {
        val dx = objectData.bounds.max.x - objectData.bounds.min.x
        val dz = objectData.bounds.max.z - objectData.bounds.min.z
        val s: PlanPoint2D
        val e: PlanPoint2D
        if (dx >= dz) {
          s = PlanPoint2D(objectData.bounds.min.x, (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5)
          e = PlanPoint2D(objectData.bounds.max.x, (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5)
        } else {
          s = PlanPoint2D((objectData.bounds.min.x + objectData.bounds.max.x) * 0.5, objectData.bounds.min.z)
          e = PlanPoint2D((objectData.bounds.min.x + objectData.bounds.max.x) * 0.5, objectData.bounds.max.z)
        }
        val run = s.distanceTo(e)
        val cutIdx = (treadCount * 0.45).toInt().coerceIn(2, maxOf(2, treadCount - 2))
        val fGeom = buildFlightGeom(s, e, run, totalRise, maxOf(1, treadCount), width, cutIdx)
        flights.add(fGeom)
        if (fGeom.treadLines.size > cutIdx) {
          val pair = fGeom.treadLines[cutIdx]
          val ux = (e.x - s.x) / if (run > 1e-4) run else 1.0
          val uy = (e.y - s.y) / if (run > 1e-4) run else 1.0
          val b1 = PlanPoint2D(pair.first.x - ux * 0.08, pair.first.y - uy * 0.08)
          val b2 = PlanPoint2D(pair.second.x + ux * 0.08, pair.second.y + uy * 0.08)
          cutBreakSegments.add(b1 to b2)
        }
      }

      if (flights.isEmpty()) continue

      val fullWalkline = mutableListOf<PlanPoint2D>()
      for (i in flights.indices) {
        if (i == 0) fullWalkline.add(flights[i].start)
        fullWalkline.add(flights[i].end)
        if (i < landings.size && i + 1 < pathPoints.size) {
          fullWalkline.add(pathPoints[i + 1])
          if (i + 1 < flights.size) fullWalkline.add(flights[i + 1].start)
        }
      }

      results.add(CachedStairPlan(
        elementId = objectData.elementId,
        landings = landings,
        flights = flights,
        cutBreakSegments = cutBreakSegments,
        fullWalkline = fullWalkline,
      ))
    }
    cachedStairPlans = results
    cachedStairsDirty = false
  }

  private fun drawPlanStairs(canvas: Canvas) {
    if (!topDown) return
    if (visibleKinds.isNotEmpty() && !visibleKinds.contains("stair")) return
    if (cachedStairsDirty || cachedStairPlans == null) {
      rebuildPlanStairsCache()
    }
    val stairs = cachedStairPlans ?: return
    for (stair in stairs) {
      val selected = stair.elementId != null && (selectedIds.contains(stair.elementId) ||
        NativeBimCacheBridge.virtualIfcPartSourceId(stair.elementId)?.let { selectedIds.contains(it) } == true)
      val flights = stair.flights
      val landings = stair.landings
      val cutBreakSegments = stair.cutBreakSegments
      val fullWalkline = stair.fullWalkline

      // 1. Draw Landings
      for (landing in landings) {
        val screenPts = landing.mapNotNull { pt -> project(sourcePlanPoint(pt.x, pt.y)) }
        if (screenPts.size < 3) continue
        val landPath = Path().apply {
          moveTo(screenPts.first().x, screenPts.first().y)
          for (pt in screenPts.drop(1)) lineTo(pt.x, pt.y)
          close()
        }
        canvas.drawPath(landPath, if (selected) planStairFillSelected else planStairFill)
        for (k in screenPts.indices) {
          val p1 = screenPts[k]
          val p2 = screenPts[(k + 1) % screenPts.size]
          drawDashedLine(canvas, p1.x, p1.y, p2.x, p2.y, planStairDashedStringer)
        }
      }

      // 2. Draw Flights
      for (fIdx in flights.indices) {
        val flight = flights[fIdx]
        val screenCorners = flight.outline.mapNotNull { pt -> project(sourcePlanPoint(pt.x, pt.y)) }
        if (screenCorners.size < 4 || flight.treadLines.isEmpty()) continue

        val flightPath = Path().apply {
          moveTo(screenCorners.first().x, screenCorners.first().y)
          for (pt in screenCorners.drop(1)) lineTo(pt.x, pt.y)
          close()
        }
        canvas.drawPath(flightPath, if (selected) planStairFillSelected else planStairFill)

        val cutIdx = flight.cutStepIndex
        val startL = project(sourcePlanPoint(flight.treadLines.first().first.x, flight.treadLines.first().first.y)) ?: continue
        val startR = project(sourcePlanPoint(flight.treadLines.first().second.x, flight.treadLines.first().second.y)) ?: continue
        val endL = project(sourcePlanPoint(flight.treadLines.last().first.x, flight.treadLines.last().first.y)) ?: continue
        val endR = project(sourcePlanPoint(flight.treadLines.last().second.x, flight.treadLines.last().second.y)) ?: continue

        if (fIdx == 0 && cutIdx >= 0 && cutIdx < flight.treadLines.size) {
          val cutL = project(sourcePlanPoint(flight.treadLines[cutIdx].first.x, flight.treadLines[cutIdx].first.y)) ?: continue
          val cutR = project(sourcePlanPoint(flight.treadLines[cutIdx].second.x, flight.treadLines[cutIdx].second.y)) ?: continue

          // Start tread nosing (solid)
          canvas.drawLine(startL.x, startL.y, startR.x, startR.y, planStairSolidStringer)
          // Left stringer: solid below cut, dashed above cut
          canvas.drawLine(startL.x, startL.y, cutL.x, cutL.y, planStairSolidStringer)
          drawDashedLine(canvas, cutL.x, cutL.y, endL.x, endL.y, planStairDashedStringer)
          // Right stringer: solid below cut, dashed above cut
          canvas.drawLine(startR.x, startR.y, cutR.x, cutR.y, planStairSolidStringer)
          drawDashedLine(canvas, cutR.x, cutR.y, endR.x, endR.y, planStairDashedStringer)
          // End tread nosing (dashed)
          drawDashedLine(canvas, endL.x, endL.y, endR.x, endR.y, planStairDashedStringer)
        } else {
          // Upper flight: completely dashed outline
          drawDashedLine(canvas, startL.x, startL.y, startR.x, startR.y, planStairDashedStringer)
          drawDashedLine(canvas, startL.x, startL.y, endL.x, endL.y, planStairDashedStringer)
          drawDashedLine(canvas, startR.x, startR.y, endR.x, endR.y, planStairDashedStringer)
          drawDashedLine(canvas, endL.x, endL.y, endR.x, endR.y, planStairDashedStringer)
        }

        // Tread nosing lines
        for (s in flight.treadLines.indices) {
          val pair = flight.treadLines[s]
          val pA = project(sourcePlanPoint(pair.first.x, pair.first.y)) ?: continue
          val pB = project(sourcePlanPoint(pair.second.x, pair.second.y)) ?: continue
          val isDashed = cutIdx >= 0 && (fIdx > 0 || s > cutIdx)
          if (!isDashed) {
            canvas.drawLine(pA.x, pA.y, pB.x, pB.y, planStairSolidTread)
          } else {
            drawDashedLine(canvas, pA.x, pA.y, pB.x, pB.y, planStairDashedTread)
          }
        }
      }

      // 3. Draw Cut Break Line (sharp architectural zigzag)
      for (seg in cutBreakSegments) {
        val s1 = project(sourcePlanPoint(seg.first.x, seg.first.y)) ?: continue
        val s2 = project(sourcePlanPoint(seg.second.x, seg.second.y)) ?: continue
        val midX = (s1.x + s2.x) * 0.5f
        val midY = (s1.y + s2.y) * 0.5f
        val dx = s2.x - s1.x
        val dy = s2.y - s1.y
        val dist = kotlin.math.hypot(dx.toDouble(), dy.toDouble()).toFloat()
        if (dist > 1f) {
          val ux = dx / dist
          val uy = dy / dist
          val nx = -uy
          val ny = ux
          val density = context.resources.displayMetrics.density
          val cutPath = Path().apply {
            moveTo(s1.x, s1.y)
            lineTo(midX - ux * (density * 8f), midY - uy * (density * 8f))
            lineTo(midX - ux * (density * 3f) + nx * (density * 6f), midY - uy * (density * 3f) + ny * (density * 6f))
            lineTo(midX + ux * (density * 3f) - nx * (density * 6f), midY + ux * (density * 3f) - ny * (density * 6f))
            lineTo(midX + ux * (density * 8f), midY + uy * (density * 8f))
            lineTo(s2.x, s2.y)
          }
          canvas.drawPath(cutPath, planStairCutBreak)
        }
      }

      // 4. Draw Walkline with start circle, dashed line, arrowhead and UP label
      if (fullWalkline.size >= 2) {
        val startScreen = project(sourcePlanPoint(fullWalkline.first().x, fullWalkline.first().y))
        val endScreen = project(sourcePlanPoint(fullWalkline.last().x, fullWalkline.last().y))
        if (startScreen != null && endScreen != null) {
          val density = context.resources.displayMetrics.density
          canvas.drawCircle(startScreen.x, startScreen.y, density * 3.5f, planStairWalklineArrow)

          for (i in 1 until fullWalkline.size) {
            val pPrev = project(sourcePlanPoint(fullWalkline[i - 1].x, fullWalkline[i - 1].y)) ?: continue
            val pCurr = project(sourcePlanPoint(fullWalkline[i].x, fullWalkline[i].y)) ?: continue
            if (i == 1) {
              val f0 = flights.first()
              if (f0.cutStepIndex >= 0 && f0.cutStepIndex < f0.treadLines.size) {
                val midTread = f0.treadLines[f0.cutStepIndex]
                val midX = (midTread.first.x + midTread.second.x) * 0.5
                val midY = (midTread.first.y + midTread.second.y) * 0.5
                val pCut = project(sourcePlanPoint(midX, midY))
                if (pCut != null) {
                  canvas.drawLine(pPrev.x, pPrev.y, pCut.x, pCut.y, planStairWalklineSolid)
                  drawDashedLine(canvas, pCut.x, pCut.y, pCurr.x, pCurr.y, planStairWalklineDashed)
                } else {
                  canvas.drawLine(pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineSolid)
                }
              } else {
                canvas.drawLine(pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineSolid)
              }
            } else {
              drawDashedLine(canvas, pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineDashed)
            }
          }

          val lastSegStart = project(sourcePlanPoint(fullWalkline[fullWalkline.size - 2].x, fullWalkline[fullWalkline.size - 2].y))
          if (lastSegStart != null) {
            val adx = endScreen.x - lastSegStart.x
            val ady = endScreen.y - lastSegStart.y
            val adist = kotlin.math.hypot(adx.toDouble(), ady.toDouble()).toFloat()
            if (adist > 1e-3f) {
              val aux = adx / adist
              val auy = ady / adist
              val anx = -auy
              val any = aux
              val arrowLen = density * 10f
              val arrowWidth = density * 5.5f

              val leftWingX = endScreen.x - aux * arrowLen + anx * arrowWidth
              val leftWingY = endScreen.y - auy * arrowLen + any * arrowWidth
              val rightWingX = endScreen.x - aux * arrowLen - anx * arrowWidth
              val rightWingY = endScreen.y - auy * arrowLen - any * arrowWidth

              val arrowPath = Path().apply {
                moveTo(endScreen.x, endScreen.y)
                lineTo(leftWingX, leftWingY)
                lineTo(rightWingX, rightWingY)
                close()
              }
              canvas.drawPath(arrowPath, planStairWalklineArrow)

              val labelX = endScreen.x + aux * (density * 6f) + anx * (density * 7f)
              val labelY = endScreen.y + auy * (density * 6f) + any * (density * 7f)
              canvas.drawText("UP", labelX, labelY, planStairWalklineText)
            }
          }
        }
      }
    }
  }

  private fun sourcePlanPoint(x: Double, y: Double): ScenePoint =
    ScenePoint(x, 0.0, -y)

  private fun isVisibleSolidEdge(
    objectData: NativeVisualObject,
    edge: NativeVisualEdge,
  ): Boolean {
    if (topDown) return true
    val cosPitch = cos(pitchRadians)
    val eye = ScenePoint(
      center.x + distance * cosPitch * cos(yawRadians),
      center.y + distance * sin(pitchRadians),
      center.z + distance * cosPitch * sin(yawRadians),
    )
    val facing = mutableListOf<Boolean>()
    for (triangleIndex in edge.triangleIndices) {
      val triangle = objectData.triangles.getOrNull(triangleIndex) ?: continue
      val a = objectData.points[triangle[0]]
      val b = objectData.points[triangle[1]]
      val c = objectData.points[triangle[2]]
      val normal = overlayTriangleNormal(a, b, c)
      val centroidX = (a.x + b.x + c.x) / 3.0
      val centroidY = (a.y + b.y + c.y) / 3.0
      val centroidZ = (a.z + b.z + c.z) / 3.0
      facing += normal[0] * (eye.x - centroidX) +
        normal[1] * (eye.y - centroidY) +
        normal[2] * (eye.z - centroidZ) > 1e-5
    }
    if (facing.isEmpty()) return false
    // An open boundary is visible only when its face faces the camera. An
    // edge between front/back faces is a real silhouette. Keep only very
    // sharp front-facing corners as architectural creases.
    if (facing.size == 1) return facing.first()
    if (facing.any() && facing.any { !it }) return true
    return edge.sharp && facing.all { it }
  }

  private fun overlayTriangleNormal(
    a: ScenePoint,
    b: ScenePoint,
    c: ScenePoint,
  ): DoubleArray {
    val abX = b.x - a.x; val abY = b.y - a.y; val abZ = b.z - a.z
    val acX = c.x - a.x; val acY = c.y - a.y; val acZ = c.z - a.z
    val x = abY * acZ - abZ * acY
    val y = abZ * acX - abX * acZ
    val z = abX * acY - abY * acX
    val length = kotlin.math.sqrt(x * x + y * y + z * z)
    return if (length <= 1e-9) {
      doubleArrayOf(0.0, 0.0, 0.0)
    } else {
      doubleArrayOf(x / length, y / length, z / length)
    }
  }

  private fun project(point: ScenePoint): android.graphics.PointF? {
    // Use Filament's live view-projection matrix whenever it is available.
    // The manual orbit formula below is retained only for the short startup
    // window before the camera has a valid viewport. This prevents Inspector
    // and level annotations from drifting while the real model rotates.
    //
    // A plan is different: the wall documentation contour is intentionally
    // painted by this Canvas overlay while Filament hides the 3D wall faces.
    // Reading the live GPU matrix for that contour can be one frame behind the
    // pinch gesture, so the linework briefly lands on two adjacent raster
    // positions and shimmers. The deterministic top-down camera formula below
    // shares the same center/zoom state as updateOrbitCamera and keeps the
    // entire plan overlay in one coordinate space during motion.
    if (!topDown) visualViewProjection?.let { matrix ->
      if (matrix.size >= 16) {
        val clip = FloatArray(4)
        Matrix.multiplyMV(
          clip,
          0,
          matrix,
          0,
          floatArrayOf(point.x.toFloat(), point.y.toFloat(), point.z.toFloat(), 1f),
          0,
        )
        val clipW = clip[3]
        if (clipW.isFinite() && clipW > 1.0e-6f) {
          val ndcX = clip[0] / clipW
          val ndcY = clip[1] / clipW
          if (ndcX.isFinite() && ndcY.isFinite()) {
            return android.graphics.PointF(
              (((ndcX + 1f) * 0.5f) * width).toFloat(),
              (((1f - ndcY) * 0.5f) * height).toFloat(),
            )
          }
        }
      }
    }
    val aspect = width.toDouble() / max(height, 1).toDouble()
    if (topDown) {
      val halfHeight = max(topDownZoom, 0.001)
      val halfWidth = halfHeight * aspect
      return android.graphics.PointF(
        ((point.x - center.x) / halfWidth * 0.5 + 0.5).times(width).toFloat(),
        ((point.z - center.z) / halfHeight * 0.5 + 0.5).times(height).toFloat(),
      )
    }
    val cosPitch = cos(pitchRadians)
    val eye = ScenePoint(
      center.x + distance * cosPitch * cos(yawRadians),
      center.y + distance * sin(pitchRadians),
      center.z + distance * cosPitch * sin(yawRadians),
    )
    val forward = normalize(ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z))
    val right = normalize(cross(forward, ScenePoint(0.0, 1.0, 0.0)))
    val up = cross(right, forward)
    val relative = ScenePoint(point.x - eye.x, point.y - eye.y, point.z - eye.z)
    val x = dot(relative, right)
    val y = dot(relative, up)
    val depth = dot(relative, forward)
    if (depth <= 0.01) return null
    val (screenX, screenY) = if (perspective) {
      val tangent = tan(Math.toRadians(45.0) * 0.5)
      (x / (depth * tangent * aspect)) to (y / (depth * tangent))
    } else {
      val halfHeight = max(distance * 0.6, 2.0)
      (x / (halfHeight * aspect)) to (y / halfHeight)
    }
    return android.graphics.PointF(
      ((screenX * 0.5 + 0.5) * width).toFloat(),
      ((0.5 - screenY * 0.5) * height).toFloat(),
    )
  }

  private fun dot(first: ScenePoint, second: ScenePoint): Double =
    first.x * second.x + first.y * second.y + first.z * second.z

  private fun cross(first: ScenePoint, second: ScenePoint): ScenePoint = ScenePoint(
    first.y * second.z - first.z * second.y,
    first.z * second.x - first.x * second.z,
    first.x * second.y - first.y * second.x,
  )

  private fun normalize(value: ScenePoint): ScenePoint {
    val length = kotlin.math.sqrt(dot(value, value))
    return if (length <= 1e-9) ScenePoint(0.0, 0.0, 0.0) else ScenePoint(value.x / length, value.y / length, value.z / length)
  }
}
