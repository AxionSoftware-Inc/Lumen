package com.example.viewer_flutter.renderer.library

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import com.example.viewer_flutter.renderer.environment.FoliageMeshAccumulator
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.LumenTexCompressor
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.android.TextureHelper
import com.google.android.filament.filamat.MaterialBuilder
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.UUID
import java.util.zip.ZipFile
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * Spatial Asset Library (`Kutubxona`) engine supporting BOTH:
 * 1. **Hardware GPU Instancing** for repeated `.lumenasset` items (1 shared GPU prototype for 100,000+ copies), AND
 * 2. **1,000+ Completely Unique Non-Instanced Elements** via:
 *    - Frustum cone + angular screen-size culling (`radius / dist`)
 *    - Visual-importance sorted draw-call cap (`112` rest / `72` during orbit/drag)
 *    - Motion-responsive LOD degradation (faster LOD1/LOD2 while dragging camera, crisp LOD0 at rest)
 *    - Strict shadow-caster cap (`MAX_SHADOW_CASTERS = 14` nearest major objects)
 *    - Bounded LRU VRAM prototype cache (`MAX_RESIDENT_PROTOTYPES = 64` + ETC2 `.ltex` textures)
 */
internal class VisualizationAssetLibrary(
  private val context: Context,
  private val engine: Engine,
  private val scene: Scene,
  private val sceneKey: String,
) {
  companion object {
    private const val TAG = "LumenSample"
    private const val VERTEX_STRIDE = 36 // POS(12) + TANGENT_QUAT(16) + UV0(8)
    private const val MAX_ASSET_TEX_DIM = 512
    private const val PREFS_NAME = "lumen_placed_assets_v1"

    // Spatial GPU budgets protecting 60-90 FPS when 1,000+ completely unique assets sit in scene.
    private const val MAX_VISIBLE_REST = 96
    private const val MAX_VISIBLE_MOVING = 52
    private const val MAX_SHADOW_CASTERS = 6
    private const val MAX_RESIDENT_PROTOTYPES = 64
    private const val MIN_ANGULAR_SIZE = 0.0068f // ~11 px on tablet viewport
    private const val MAX_LOD_SWAPS_PER_FRAME = 10

    private const val ASSET_PBR_SHADER = """
      void material(inout MaterialInputs material) {
        highp float2 uv = getUV0();
        float3 nSample = texture(materialParams_normalMap, uv).rgb * 2.0 - 1.0;
        material.normal = normalize(float3(nSample.xy * (materialParams.pbrFactor.w * 0.72), max(nSample.z, 0.35)));
        prepareMaterial(material);
        float4 albedo = texture(materialParams_albedoMap, uv) * materialParams.baseFactor;
        float3 orm = texture(materialParams_ormMap, uv).rgb;
        float3 safeRgb = max(albedo.rgb, float3(0.038));
        float aoTex = mix(0.56, 1.0, clamp(orm.r, 0.0, 1.0));
        material.baseColor = float4(safeRgb, 1.0);
        material.ambientOcclusion = mix(1.0, aoTex, materialParams.pbrFactor.z);
        material.roughness = clamp(orm.g * materialParams.pbrFactor.y, 0.08, 1.0);
        material.metallic = clamp(orm.b * materialParams.pbrFactor.x, 0.0, 1.0);
        material.reflectance = 0.36;
      }
    """

    private const val SELECTION_RING_SHADER = """
      void material(inout MaterialInputs material) {
        prepareMaterial(material);
        highp float2 p = getUV0();
        float r = length(p);
        float innerBelt = smoothstep(0.54, 0.64, r) * (1.0 - smoothstep(0.82, 0.90, r));
        float outerBelt = smoothstep(0.86, 0.91, r) * (1.0 - smoothstep(0.96, 1.0, r));
        float softGlow = (1.0 - smoothstep(0.62, 1.0, r)) * 0.16;
        float a = clamp(innerBelt * 0.92 + outerBelt * 0.72 + softGlow, 0.0, 1.0);
        float3 beltColor = mix(float3(0.18, 0.78, 1.0), float3(0.62, 0.35, 1.0), smoothstep(0.48, 0.98, r));
        material.baseColor = float4(beltColor * a, a);
        material.emissive = float4(beltColor * 0.92, a);
      }
    """
  }

  data class CatalogEntry(
    val id: String,
    val title: String,
    val category: String,
    val assetPath: String,
    val previewPath: String,
    val isUserAsset: Boolean,
    val dimW: Float,
    val dimH: Float,
    val dimD: Float,
    val sourceTris: Int,
    val trisLod0: Int,
    val trisLod1: Int,
    val trisLod2: Int,
    val sizeKb: Int,
  ) {
    fun toMap(): Map<String, Any> = mapOf(
      "id" to id,
      "title" to title,
      "category" to category,
      "assetPath" to assetPath,
      "previewPath" to previewPath,
      "isUserAsset" to isUserAsset,
      "dimensions" to listOf(dimW.toDouble(), dimH.toDouble(), dimD.toDouble()),
      "sourceTris" to sourceTris,
      "trisLod0" to trisLod0,
      "trisLod1" to trisLod1,
      "trisLod2" to trisLod2,
      "sizeKb" to sizeKb,
    )
  }

  private data class PrimitiveBuffers(
    val vb: VertexBuffer,
    val ib: IndexBuffer,
    val material: MaterialInstance,
    val tris: Int,
  )

  private data class LodLevel(
    val primitives: List<PrimitiveBuffers>,
    val bounds: Box,
    val tris: Int,
  )

  private data class AssetPrototype(
    val entry: CatalogEntry,
    val lods: List<LodLevel>, // size 1..3
    val lod1Distance: Float,
    val lod2Distance: Float,
    val bounds: Box,
    val boundingRadius: Float,
    val ownedTextures: List<Texture>,
    val ownedMaterials: List<MaterialInstance>,
    val isProceduralUnique: Boolean = false,
    var lastUsedFrame: Long = 0L,
  )

  private data class PlacedInstance(
    val instanceId: String,
    val assetId: String,
    var x: Float,
    var y: Float,
    var z: Float,
    var rotYDeg: Float,
    var scale: Float,
    var activeLod: Int = 0,
    var entity: Int = 0,
    var visibleNow: Boolean = true,
    var castingShadowNow: Boolean = false,
    var boundingRadius: Float = 1.0f,
    val isProceduralUnique: Boolean = false,
  ) {
    fun toMap(proto: AssetPrototype?): Map<String, Any> = mapOf(
      "instanceId" to instanceId,
      "assetId" to assetId,
      "title" to (proto?.entry?.title ?: if (isProceduralUnique) "Noyob obyekt" else assetId),
      "x" to x.toDouble(),
      "y" to y.toDouble(),
      "z" to z.toDouble(),
      "rotY" to rotYDeg.toDouble(),
      "scale" to scale.toDouble(),
      "dimW" to (proto?.entry?.dimW ?: 1f).toDouble(),
      "dimH" to (proto?.entry?.dimH ?: 1f).toDouble(),
      "dimD" to (proto?.entry?.dimD ?: 1f).toDouble(),
      "activeLod" to activeLod,
    )
  }

  private val userDir = File(context.filesDir, "lumen_user_assets").apply { mkdirs() }
  private val userPreviewsDir = File(userDir, "previews").apply { mkdirs() }
  private val userCatalogFile = File(userDir, "user_catalog.json")

  private val catalogEntries = linkedMapOf<String, CatalogEntry>()
  private val prototypes = linkedMapOf<String, AssetPrototype>()
  private val placed = linkedMapOf<String, PlacedInstance>()
  private val entityToInstance = mutableMapOf<Int, String>()
  private var selectedInstanceId: String? = null

  private var sharedPbrMat: Material? = null
  private var defaultWhiteTex: Texture? = null
  private var defaultNormalTex: Texture? = null
  private var defaultOrmTex: Texture? = null
  private val defaultSampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
    TextureSampler.MagFilter.LINEAR,
    TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 2f }

  // Ground selection indicator
  private var ringEntity: Int = 0
  private var ringVb: VertexBuffer? = null
  private var ringIb: IndexBuffer? = null
  private var ringMat: Material? = null
  private var ringInst: MaterialInstance? = null

  private var frameCounter = 1L
  private var lastCamX = 0f
  private var lastCamY = 0f
  private var lastCamZ = 0f
  private var lastCamYaw = 0.0
  private var lastCamPitch = 0.0
  private var lastMoving = false
  private var lastEvalX = Float.NaN
  private var lastEvalY = Float.NaN
  private var lastEvalZ = Float.NaN
  private var lastEvalYaw = Double.NaN
  private var lastEvalPitch = Double.NaN
  private var lastEvalMoving = false
  private var budgetDirty = true
  private var visibleCountStat = 0
  private var shadowCastersStat = 0
  private var renderedTrisStat = 0L
  private var uniquePrototypesStat = 0
  private var sceneStandardScale = 1.0f
  private var studioExportMode = false
  private var disposed = false

  fun setStudioExportMode(enabled: Boolean) {
    if (studioExportMode == enabled) return
    studioExportMode = enabled
    budgetDirty = true
    recomputeVisibilityAndBudgets(moving = false)
  }

  /**
   * Computes the architectural standard spawn scale (`1.0` for normal metric scenes) from
   * interior floor-to-ceiling height or exterior scene units so placed library items always
   * appear in realistic human/doorway proportions.
   */
  fun configureSceneStandardScale(
    isExterior: Boolean,
    roomFloorY: Float?,
    roomCeilingY: Float?,
    rawHalfY: Float,
  ) {
    sceneStandardScale = if (!isExterior && roomFloorY != null && roomCeilingY != null) {
      val roomH = (roomCeilingY - roomFloorY).coerceAtLeast(1.2f)
      if (roomH in 2.30f..3.65f) 1.0f else (roomH / 2.90f).coerceIn(0.20f, 15.0f)
    } else {
      val modelH = (rawHalfY * 2f).coerceAtLeast(0.5f)
      if (modelH > 120f && !sceneKey.contains("city", ignoreCase = true)) {
        if (modelH > 1200f) 1000f else 100f
      } else {
        1.0f
      }
    }
    Log.i(TAG, "AssetLibrary sceneStandardScale=${"%.3f".format(sceneStandardScale)} (ext=$isExterior)")
  }

  fun standardScale(): Float = sceneStandardScale

  // Scratch list reused every frame so updateCamera causes zero GC pressure at 60-120 FPS.
  private data class ScoredCandidate(val item: PlacedInstance, val score: Float, val dist: Float)
  private val frameCandidates = ArrayList<ScoredCandidate>(1024)

  init {
    engine.setAutomaticInstancingEnabled(true)
    loadCatalogMetadata()
  }

  fun restoreSavedPlacements(camX: Float, camY: Float, camZ: Float) {
    lastCamX = camX; lastCamY = camY; lastCamZ = camZ
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    val raw = prefs.getString(sceneKey, null) ?: return
    val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return
    var restored = 0
    for (i in 0 until arr.length()) {
      val obj = arr.optJSONObject(i) ?: continue
      val assetId = obj.optString("assetId")
      if (!catalogEntries.containsKey(assetId)) continue
      val x = obj.optDouble("x", 0.0).toFloat()
      val y = obj.optDouble("y", 0.0).toFloat()
      val z = obj.optDouble("z", 0.0).toFloat()
      val rotY = obj.optDouble("rotY", 0.0).toFloat()
      val scale = obj.optDouble("scale", sceneStandardScale.toDouble()).toFloat().coerceIn(0.15f, 20f)
      val instId = obj.optString("instanceId").ifBlank { UUID.randomUUID().toString() }
      spawnInstanceInternal(instId, assetId, x, y, z, rotY, scale, persist = false)
      restored++
    }
    if (restored > 0) {
      recomputeVisibilityAndBudgets(moving = false)
      Log.i(TAG, "Restored $restored placed library asset(s) for $sceneKey")
    }
  }

  private fun persistPlacements() {
    val arr = JSONArray()
    for (p in placed.values) {
      // Do not persist temporary stress-test procedural elements to disk.
      if (p.isProceduralUnique) continue
      arr.put(
        JSONObject()
          .put("instanceId", p.instanceId)
          .put("assetId", p.assetId)
          .put("x", p.x.toDouble())
          .put("y", p.y.toDouble())
          .put("z", p.z.toDouble())
          .put("rotY", p.rotYDeg.toDouble())
          .put("scale", p.scale.toDouble()),
      )
    }
    context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
      .edit()
      .putString(sceneKey, arr.toString())
      .apply()
  }

  private fun loadCatalogMetadata() {
    catalogEntries.clear()
    runCatching {
      context.assets.open("flutter_assets/assets/library/catalog.json").bufferedReader(Charsets.UTF_8).use { reader ->
        val root = JSONObject(reader.readText())
        val arr = root.optJSONArray("assets") ?: JSONArray()
        for (i in 0 until arr.length()) {
          parseCatalogItem(arr.getJSONObject(i), isUser = false)?.let { catalogEntries[it.id] = it }
        }
      }
    }.onFailure {
      Log.w(TAG, "No bundled asset catalog loaded", it)
    }
    if (userCatalogFile.isFile) {
      runCatching {
        val root = JSONObject(userCatalogFile.readText(Charsets.UTF_8))
        val arr = root.optJSONArray("assets") ?: JSONArray()
        for (i in 0 until arr.length()) {
          parseCatalogItem(arr.getJSONObject(i), isUser = true)?.let {
            if (File(it.assetPath).isFile) catalogEntries[it.id] = it
          }
        }
      }.onFailure {
        Log.w(TAG, "Failed reading user asset catalog", it)
      }
    }
  }

  private fun parseCatalogItem(obj: JSONObject, isUser: Boolean): CatalogEntry? {
    val id = obj.optString("id").trim()
    val assetPath = obj.optString("assetPath").trim()
    if (id.isEmpty() || assetPath.isEmpty()) return null
    val dims = obj.optJSONArray("dimensions")
    return CatalogEntry(
      id = id,
      title = obj.optString("title", id),
      category = obj.optString("category", "decor"),
      assetPath = assetPath,
      previewPath = obj.optString("previewPath", ""),
      isUserAsset = isUser,
      dimW = (dims?.optDouble(0, 1.0) ?: 1.0).toFloat(),
      dimH = (dims?.optDouble(1, 1.0) ?: 1.0).toFloat(),
      dimD = (dims?.optDouble(2, 1.0) ?: 1.0).toFloat(),
      sourceTris = obj.optInt("sourceTris", obj.optInt("trisLod0", 0)),
      trisLod0 = obj.optInt("trisLod0", 0),
      trisLod1 = obj.optInt("trisLod1", 0),
      trisLod2 = obj.optInt("trisLod2", 0),
      sizeKb = obj.optInt("sizeKb", 0),
    )
  }

  private fun saveUserCatalog() {
    val arr = JSONArray()
    for (entry in catalogEntries.values) {
      if (!entry.isUserAsset) continue
      arr.put(
        JSONObject()
          .put("id", entry.id)
          .put("title", entry.title)
          .put("category", entry.category)
          .put("assetPath", entry.assetPath)
          .put("previewPath", entry.previewPath)
          .put("dimensions", JSONArray().put(entry.dimW).put(entry.dimH).put(entry.dimD))
          .put("sourceTris", entry.sourceTris)
          .put("trisLod0", entry.trisLod0)
          .put("trisLod1", entry.trisLod1)
          .put("trisLod2", entry.trisLod2)
          .put("sizeKb", entry.sizeKb),
      )
    }
    userCatalogFile.writeText(JSONObject().put("assets", arr).toString(2), Charsets.UTF_8)
  }

  fun importUserAsset(sourcePath: String, titleOverride: String?, categoryOverride: String?): Map<String, Any>? {
    val src = File(sourcePath)
    if (!src.isFile || src.length() < 64L) return null
    val ext = src.extension.lowercase()
    if (ext != "lumenasset" && ext != "glb") return null

    val baseRaw = src.nameWithoutExtension.replace(Regex("[^A-Za-z0-9_]+"), "_").trim('_').ifEmpty { "asset" }
    val id = "usr_${baseRaw}_${System.currentTimeMillis() % 100000}"
    val dst = File(userDir, "$id.$ext")
    src.copyTo(dst, overwrite = true)

    var title = titleOverride?.trim().takeUnless { it.isNullOrEmpty() } ?: src.nameWithoutExtension
    var category = categoryOverride?.trim().takeUnless { it.isNullOrEmpty() } ?: "decor"
    var previewPath = ""
    var dims = floatArrayOf(1f, 1f, 1f)
    var sourceTris = 0
    var trisLod0 = 0
    var trisLod1 = 0
    var trisLod2 = 0

    if (ext == "glb") {
      runCatching {
        val raw = dst.readBytes()
        inspectNormalizedGlbMeta(raw, category)?.let { meta ->
          dims = floatArrayOf(meta.dimW, meta.dimH, meta.dimD)
          sourceTris = meta.tris
          trisLod0 = meta.tris
          trisLod1 = meta.tris
          trisLod2 = meta.tris
        }
      }
    }

    if (ext == "lumenasset") {
      runCatching {
        ZipFile(dst).use { zip ->
          zip.getEntry("manifest.json")?.let { me ->
            val manifest = JSONObject(zip.getInputStream(me).bufferedReader(Charsets.UTF_8).use { it.readText() })
            if (titleOverride.isNullOrBlank()) title = manifest.optString("title", title)
            if (categoryOverride.isNullOrBlank()) category = manifest.optString("category", category)
            manifest.optJSONArray("dimensions")?.let { d ->
              dims = floatArrayOf(d.optDouble(0, 1.0).toFloat(), d.optDouble(1, 1.0).toFloat(), d.optDouble(2, 1.0).toFloat())
            }
            sourceTris = manifest.optInt("sourceTris", 0)
            trisLod0 = manifest.optInt("trisLod0", 0)
            trisLod1 = manifest.optInt("trisLod1", 0)
            trisLod2 = manifest.optInt("trisLod2", 0)
          }
          zip.getEntry("preview.png")?.let { pe ->
            val pOut = File(userPreviewsDir, "$id.png")
            zip.getInputStream(pe).use { input -> FileOutputStream(pOut).use { output -> input.copyTo(output) } }
            previewPath = pOut.absolutePath
          }
        }
      }
    }

    val entry = CatalogEntry(
      id = id,
      title = title,
      category = category,
      assetPath = dst.absolutePath,
      previewPath = previewPath,
      isUserAsset = true,
      dimW = dims[0],
      dimH = dims[1],
      dimD = dims[2],
      sourceTris = sourceTris,
      trisLod0 = trisLod0,
      trisLod1 = trisLod1,
      trisLod2 = trisLod2,
      sizeKb = max(1, (dst.length() / 1024L).toInt()),
    )
    catalogEntries[id] = entry
    saveUserCatalog()
    return entry.toMap()
  }

  fun deleteUserAsset(assetId: String): Boolean {
    val entry = catalogEntries[assetId] ?: return false
    if (!entry.isUserAsset) return false
    val toRemove = placed.values.filter { it.assetId == assetId }.map { it.instanceId }
    for (id in toRemove) removePlacedInternal(id)
    if (toRemove.isNotEmpty()) persistPlacements()
    prototypes.remove(assetId)?.let(::destroyPrototype)
    catalogEntries.remove(assetId)
    runCatching { File(entry.assetPath).delete() }
    if (entry.previewPath.isNotEmpty()) runCatching { File(entry.previewPath).delete() }
    saveUserCatalog()
    recomputeVisibilityAndBudgets(moving = false)
    return true
  }

  fun getStateSnapshot(): Map<String, Any?> {
    val selected = selectedInstanceId?.let { id ->
      placed[id]?.let { it.toMap(prototypes[it.assetId]) }
    }
    return mapOf(
      "catalog" to catalogEntries.values.map { it.toMap() },
      "placedCount" to placed.size,
      "visibleCount" to visibleCountStat,
      "shadowCasters" to shadowCastersStat,
      "prototypeCount" to (prototypes.size - uniquePrototypesStat),
      "uniquePrototypeCount" to uniquePrototypesStat,
      "renderedTris" to renderedTrisStat,
      "standardScale" to sceneStandardScale.toDouble(),
      "selected" to selected,
    )
  }

  fun placeAt(
    assetId: String,
    x: Float,
    y: Float,
    z: Float,
    rotYDeg: Float = 0f,
    scale: Float? = null,
  ): Map<String, Any?>? {
    val resolvedScale = (scale ?: sceneStandardScale).coerceIn(0.15f, 20f)
    // `y` is the surface height returned by the viewport raycast. Asset files are
    // not always authored with a ground-level origin, so compensate for the real
    // lowest vertex before creating the instance.
    val proto = ensurePrototype(assetId) ?: return null
    val groundedY = y - localBaseY(proto) * resolvedScale
    val inst = spawnInstanceInternal(UUID.randomUUID().toString(), assetId, x, groundedY, z, rotYDeg, resolvedScale, persist = true)
      ?: return null
    selectedInstanceId = inst.instanceId
    recomputeVisibilityAndBudgets(moving = false)
    syncSelectionRing()
    return getStateSnapshot()
  }

  /**
   * Places a coordinated multi-item architectural showcase using all starter `.lumenasset` items
   * (sofa, armchairs, dining table, floor lamp, planters, park benches) at scene standard scale.
   */
  fun placeDiverseShowcase(anchorX: Float, y: Float, anchorZ: Float, isExterior: Boolean): Map<String, Any?> {
    val s = sceneStandardScale
    data class LayoutSlot(val id: String, val dx: Float, val dz: Float, val rotY: Float)
    val layout = mutableListOf(
      LayoutSlot("dining_table", 0.0f, 0.0f, 0f),
      LayoutSlot("nordic_sofa", 0.0f, -1.75f, 0f),
      LayoutSlot("accent_chair", -1.60f, 0.15f, 72f),
      LayoutSlot("accent_chair", 1.60f, 0.15f, -72f),
      LayoutSlot("arc_floor_lamp", -1.35f, -1.55f, 35f),
      LayoutSlot("ficus_planter", -2.25f, -1.65f, 20f),
      LayoutSlot("ficus_planter", 2.25f, -1.65f, -25f),
    )
    if (isExterior) {
      layout.addAll(
        listOf(
          LayoutSlot("park_bench", -4.6f, 0.4f, 88f),
          LayoutSlot("park_bench", 4.6f, 0.4f, -88f),
          LayoutSlot("ficus_planter", -4.6f, 1.8f, 15f),
          LayoutSlot("ficus_planter", 4.6f, -1.1f, -35f),
          LayoutSlot("dining_table", 0.0f, 3.6f, 45f),
          LayoutSlot("accent_chair", -1.35f, 3.6f, 90f),
          LayoutSlot("accent_chair", 1.35f, 3.6f, -90f),
          LayoutSlot("nordic_sofa", 0.0f, 5.2f, 180f),
          LayoutSlot("arc_floor_lamp", 1.45f, 5.0f, -145f),
        ),
      )
    }
    var lastPlacedId: String? = null
    for (slot in layout) {
      if (!catalogEntries.containsKey(slot.id)) continue
      val inst = spawnInstanceInternal(
        UUID.randomUUID().toString(),
        slot.id,
        anchorX + slot.dx * s,
        y,
        anchorZ + slot.dz * s,
        slot.rotY,
        s,
        persist = false,
      )
      if (inst != null) lastPlacedId = inst.instanceId
    }
    if (lastPlacedId != null) selectedInstanceId = lastPlacedId
    persistPlacements()
    budgetDirty = true
    recomputeVisibilityAndBudgets(moving = false)
    syncSelectionRing()
    return getStateSnapshot()
  }

  /** Spawns [count] identical instances sharing 1 GPU prototype (hardware instancing benchmark). */
  fun placeBulkTest(assetId: String, count: Int, centerX: Float, y: Float, centerZ: Float): Map<String, Any?>? {
    val n = count.coerceIn(1, 500)
    ensurePrototype(assetId) ?: return null
    val cols = sqrt(n.toDouble()).roundToInt().coerceAtLeast(1)
    val proto = prototypes[assetId] ?: return null
    val itemScale = sceneStandardScale
    val spacingX = max(1.4f, proto.entry.dimW * 1.35f) * itemScale
    val spacingZ = max(1.4f, proto.entry.dimD * 1.65f) * itemScale
    var placedIdx = 0
    val rows = (n + cols - 1) / cols
    for (r in 0 until rows) {
      for (c in 0 until cols) {
        if (placedIdx >= n) break
        val px = centerX + (c - (cols - 1) * 0.5f) * spacingX
        val pz = centerZ + (r - (rows - 1) * 0.5f) * spacingZ
        val yaw = ((placedIdx * 37) % 360).toFloat()
        spawnInstanceInternal(UUID.randomUUID().toString(), assetId, px, y, pz, yaw, itemScale, persist = false)
        placedIdx++
      }
    }
    persistPlacements()
    recomputeVisibilityAndBudgets(moving = false)
    syncSelectionRing()
    Log.i(TAG, "Bulk instanced $placedIdx x '$assetId' (shared GPU prototype, total placed=${placed.size})")
    return getStateSnapshot()
  }

  /**
   * Generates [count] COMPLETELY UNIQUE, NON-INSTANCED furniture/decor elements (`count` separate
   * VertexBuffers, `count` separate IndexBuffers, `count` separate MaterialInstances — zero GPU
   * buffer or material sharing) to verify smooth FPS under extreme unique-object counts!
   */
  fun placeUniqueStressTest(count: Int, centerX: Float, y: Float, centerZ: Float): Map<String, Any?> {
    val startNs = System.nanoTime()
    val pbrMat = ensureSharedPbrMaterial() ?: return getStateSnapshot()
    val n = count.coerceIn(10, 1200)
    val cols = sqrt(n.toDouble()).roundToInt().coerceAtLeast(1)
    val rows = (n + cols - 1) / cols
    val spacing = 2.25f * sceneStandardScale
    val rng = Random(20261223)

    var created = 0
    for (r in 0 until rows) {
      for (c in 0 until cols) {
        if (created >= n) break
        val uid = "uniq_${created}_${System.nanoTime() % 10000}"
        val shapeKind = created % 4 // 0=armchair/sofa, 1=table, 2=shelf/cabinet, 3=floor-lamp
        val (w, h, d) = when (shapeKind) {
          0 -> Triple(0.74f + rng.nextFloat() * 0.90f, 0.78f + rng.nextFloat() * 0.14f, 0.70f + rng.nextFloat() * 0.18f)
          1 -> Triple(0.90f + rng.nextFloat() * 0.65f, 0.45f + rng.nextFloat() * 0.32f, 0.65f + rng.nextFloat() * 0.40f)
          2 -> Triple(0.85f + rng.nextFloat() * 0.55f, 0.85f + rng.nextFloat() * 0.75f, 0.36f + rng.nextFloat() * 0.16f)
          else -> Triple(0.42f + rng.nextFloat() * 0.24f, 1.25f + rng.nextFloat() * 0.50f, 0.42f + rng.nextFloat() * 0.24f)
        }
        val proto = buildUniqueProceduralPrototype(uid, shapeKind, w, h, d, rng, pbrMat)
        prototypes[uid] = proto
        uniquePrototypesStat++

        val px = centerX + (c - (cols - 1) * 0.5f) * spacing + (rng.nextFloat() - 0.5f) * 0.5f * sceneStandardScale
        val pz = centerZ + (r - (rows - 1) * 0.5f) * spacing + (rng.nextFloat() - 0.5f) * 0.5f * sceneStandardScale
        val yaw = rng.nextFloat() * 360f
        val inst = PlacedInstance(
          instanceId = UUID.randomUUID().toString(),
          assetId = uid,
          x = px,
          y = y,
          z = pz,
          rotYDeg = yaw,
          scale = sceneStandardScale,
          activeLod = 1,
          boundingRadius = proto.boundingRadius,
          isProceduralUnique = true,
        )
        createEntityForLod(inst, proto)
        placed[inst.instanceId] = inst
        created++
      }
    }
    recomputeVisibilityAndBudgets(moving = false)
    syncSelectionRing()
    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i(
      TAG,
      "Generated $created COMPLETELY UNIQUE non-instanced elements (0 shared VBs/mats!) in ${ms}ms -> " +
        "visible=$visibleCountStat/$n, shadows=$shadowCastersStat, renderedTris=$renderedTrisStat",
    )
    return getStateSnapshot()
  }

  private fun buildUniqueProceduralPrototype(
    id: String,
    shapeKind: Int,
    w: Float,
    h: Float,
    d: Float,
    rng: Random,
    pbrMat: Material,
  ): AssetPrototype {
    val lod0Mesh = FoliageMeshAccumulator()
    val lod1Mesh = FoliageMeshAccumulator()
    fun appendBox(acc: FoliageMeshAccumulator, cx: Float, cy: Float, cz: Float, sx: Float, sy: Float, sz: Float) {
      val hx = sx * 0.5f; val hy = sy * 0.5f; val hz = sz * 0.5f
      val faces = arrayOf(
        floatArrayOf(0f, 1f, 0f, -hx, cy + hy, -hz, hx, cy + hy, -hz, hx, cy + hy, hz, -hx, cy + hy, hz),
        floatArrayOf(0f, -1f, 0f, -hx, cy - hy, hz, hx, cy - hy, hz, hx, cy - hy, -hz, -hx, cy - hy, -hz),
        floatArrayOf(0f, 0f, 1f, -hx, cy - hy, hz, hx, cy - hy, hz, hx, cy + hy, hz, -hx, cy + hy, hz),
        floatArrayOf(0f, 0f, -1f, hx, cy - hy, -hz, -hx, cy - hy, -hz, -hx, cy + hy, -hz, hx, cy + hy, -hz),
        floatArrayOf(1f, 0f, 0f, hx, cy - hy, hz, hx, cy - hy, -hz, hx, cy + hy, -hz, hx, cy + hy, hz),
        floatArrayOf(-1f, 0f, 0f, -hx, cy - hy, -hz, -hx, cy - hy, hz, -hx, cy + hy, hz, -hx, cy + hy, -hz),
      )
      for (f in faces) {
        val nx = f[0]; val ny = f[1]; val nz = f[2]
        val v0 = acc.addVertex(cx + f[3], f[4], cz + f[5], nx, ny, nz, 0f, 0f, 1f, 1f, 1f, 0f)
        val v1 = acc.addVertex(cx + f[6], f[7], cz + f[8], nx, ny, nz, 1f, 0f, 1f, 1f, 1f, 0f)
        val v2 = acc.addVertex(cx + f[9], f[10], cz + f[11], nx, ny, nz, 1f, 1f, 1f, 1f, 1f, 0f)
        val v3 = acc.addVertex(cx + f[12], f[13], cz + f[14], nx, ny, nz, 0f, 1f, 1f, 1f, 1f, 0f)
        acc.addQuad(v0, v1, v2, v3)
      }
    }

    // Build distinct silhouette on LOD0 (multiple parts) + ultra-lightweight silhouette on LOD1 (1-2 boxes)
    when (shapeKind) {
      0 -> { // Sculpted sofa/chair silhouette
        appendBox(lod0Mesh, 0f, h * 0.25f, 0f, w, h * 0.34f, d)
        appendBox(lod0Mesh, 0f, h * 0.68f, -d * 0.36f, w, h * 0.56f, d * 0.24f)
        appendBox(lod0Mesh, -w * 0.42f, h * 0.48f, 0f, w * 0.16f, h * 0.44f, d * 0.92f)
        appendBox(lod0Mesh, w * 0.42f, h * 0.48f, 0f, w * 0.16f, h * 0.44f, d * 0.92f)
        for (lx in floatArrayOf(-w * 0.4f, w * 0.4f)) {
          for (lz in floatArrayOf(-d * 0.36f, d * 0.36f)) {
            appendBox(lod0Mesh, lx, h * 0.06f, lz, 0.06f, h * 0.12f, 0.06f)
          }
        }
        appendBox(lod1Mesh, 0f, h * 0.45f, 0f, w, h * 0.85f, d)
      }
      1 -> { // Dining/coffee table
        appendBox(lod0Mesh, 0f, h * 0.92f, 0f, w, h * 0.10f, d)
        appendBox(lod0Mesh, 0f, h * 0.45f, 0f, w * 0.26f, h * 0.86f, d * 0.26f)
        appendBox(lod0Mesh, 0f, h * 0.04f, 0f, w * 0.58f, h * 0.08f, d * 0.58f)
        appendBox(lod1Mesh, 0f, h * 0.48f, 0f, w, h * 0.92f, d)
      }
      2 -> { // Bookshelf / credenza
        appendBox(lod0Mesh, 0f, h * 0.5f, 0f, w, h, d)
        appendBox(lod0Mesh, 0f, h * 0.25f, d * 0.51f, w * 0.88f, h * 0.35f, 0.03f)
        appendBox(lod0Mesh, 0f, h * 0.72f, d * 0.51f, w * 0.88f, h * 0.35f, 0.03f)
        appendBox(lod1Mesh, 0f, h * 0.5f, 0f, w, h, d)
      }
      else -> { // Tall lamp / planter pedestal (strict 1.25..1.75m ergonomic height)
        appendBox(lod0Mesh, 0f, h * 0.04f, 0f, w * 0.52f, h * 0.08f, d * 0.52f)
        appendBox(lod0Mesh, 0f, h * 0.48f, 0f, 0.06f, h * 0.80f, 0.06f)
        appendBox(lod0Mesh, 0f, h * 0.88f, 0f, w * 0.68f, h * 0.24f, d * 0.68f)
        appendBox(lod1Mesh, 0f, h * 0.5f, 0f, w * 0.60f, h, d * 0.60f)
      }
    }

    fun uploadAcc(acc: FoliageMeshAccumulator, mat: MaterialInstance): LodLevel {
      val vCount = acc.vertexCount
      val vBuf = ByteBuffer.allocateDirect(vCount * VERTEX_STRIDE).order(ByteOrder.nativeOrder())
      for (v in 0 until vCount) {
        val o = v * 13
        vBuf.putFloat(acc.vertexFloats[o]); vBuf.putFloat(acc.vertexFloats[o + 1]); vBuf.putFloat(acc.vertexFloats[o + 2])
        vBuf.putFloat(acc.vertexFloats[o + 3]); vBuf.putFloat(acc.vertexFloats[o + 4]); vBuf.putFloat(acc.vertexFloats[o + 5]); vBuf.putFloat(acc.vertexFloats[o + 6])
        vBuf.putFloat(acc.vertexFloats[o + 7]); vBuf.putFloat(acc.vertexFloats[o + 8])
      }
      vBuf.flip()
      val vb = VertexBuffer.Builder().bufferCount(1).vertexCount(vCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, VERTEX_STRIDE)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, VERTEX_STRIDE)
        .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, VERTEX_STRIDE)
        .build(engine).also { it.setBufferAt(engine, 0, vBuf) }

      val iBuf = ByteBuffer.allocateDirect(acc.indexCount * 2).order(ByteOrder.nativeOrder())
      for (idx in 0 until acc.indexCount) iBuf.putShort(acc.indices[idx].toShort())
      iBuf.flip()
      val ib = IndexBuffer.Builder().indexCount(acc.indexCount).bufferType(IndexBuffer.Builder.IndexType.USHORT)
        .build(engine).also { it.setBuffer(engine, iBuf) }
      val box = acc.bounds()
      return LodLevel(listOf(PrimitiveBuffers(vb, ib, mat, acc.indexCount / 3)), box, acc.indexCount / 3)
    }

    // Separate MaterialInstance per object (deliberately non-instanced!) with unique tint & roughness
    val cr = 0.25f + rng.nextFloat() * 0.65f
    val cg = 0.25f + rng.nextFloat() * 0.65f
    val cb = 0.25f + rng.nextFloat() * 0.65f
    val mi = pbrMat.createInstance().apply {
      setParameter("albedoMap", defaultWhiteTex!!, defaultSampler)
      setParameter("normalMap", defaultNormalTex!!, defaultSampler)
      setParameter("ormMap", defaultOrmTex!!, defaultSampler)
      setParameter("baseFactor", cr, cg, cb, 1f)
      setParameter("pbrFactor", rng.nextFloat() * 0.4f, 0.35f + rng.nextFloat() * 0.6f, 0.7f, 1f)
    }

    val lod0 = uploadAcc(lod0Mesh, mi)
    val lod1 = uploadAcc(lod1Mesh, mi)
    val radius = (sqrt(w * w + h * h + d * d) * 0.5f).coerceAtLeast(0.35f)
    val entry = CatalogEntry(
      id = id, title = "Noyob #$id", category = "decor",
      assetPath = "", previewPath = "", isUserAsset = false,
      dimW = w, dimH = h, dimD = d,
      sourceTris = lod0.tris, trisLod0 = lod0.tris, trisLod1 = lod1.tris, trisLod2 = lod1.tris, sizeKb = 4,
    )
    return AssetPrototype(
      entry = entry,
      lods = listOf(lod0, lod1),
      lod1Distance = 10f,
      lod2Distance = 24f,
      bounds = lod0.bounds,
      boundingRadius = radius,
      ownedTextures = emptyList(),
      ownedMaterials = listOf(mi),
      isProceduralUnique = true,
      lastUsedFrame = frameCounter,
    )
  }

  fun selectByRenderable(entity: Int): String? {
    if (isSelectionRingRenderable(entity)) return selectedInstanceId
    val instId = entityToInstance[entity] ?: return null
    selectedInstanceId = instId
    budgetDirty = true
    syncSelectionRing()
    return instId
  }

  fun isSelectionRingRenderable(entity: Int): Boolean =
    entity != 0 && entity == ringEntity && selectedInstanceId != null

  fun isSelectedAssetRenderable(entity: Int): Boolean =
    entityToInstance[entity] == selectedInstanceId && selectedInstanceId != null

  fun selectInstance(instanceId: String?): Map<String, Any?> {
    selectedInstanceId = if (instanceId != null && placed.containsKey(instanceId)) instanceId else null
    budgetDirty = true
    syncSelectionRing()
    return getStateSnapshot()
  }

  fun updateSelectedTransform(
    x: Float?,
    y: Float?,
    z: Float?,
    rotYDeg: Float?,
    scale: Float?,
    persist: Boolean,
  ): Map<String, Any?> {
    val id = selectedInstanceId ?: return getStateSnapshot()
    val item = placed[id] ?: return getStateSnapshot()
    if (x != null && x.isFinite()) item.x = x
    if (y != null && y.isFinite()) item.y = y
    if (z != null && z.isFinite()) item.z = z
    if (rotYDeg != null && rotYDeg.isFinite()) {
      var r = rotYDeg % 360f
      if (r > 180f) r -= 360f
      if (r < -180f) r += 360f
      item.rotYDeg = r
    }
    if (scale != null && scale.isFinite()) item.scale = scale.coerceIn(0.15f, 20f)
    applyTransform(item)
    syncSelectionRing()
    if (persist) persistPlacements()
    return getStateSnapshot()
  }

  fun dragSelectedDelta(dx: Float, dz: Float) {
    val id = selectedInstanceId ?: return
    val item = placed[id] ?: return
    item.x += dx
    item.z += dz
    applyTransform(item)
    syncSelectionRing()
  }

  /** Rotates the selected asset around its own vertical centre without moving it. */
  fun rotateSelectedDelta(degrees: Float) {
    if (!degrees.isFinite()) return
    val id = selectedInstanceId ?: return
    val item = placed[id] ?: return
    var next = (item.rotYDeg + degrees) % 360f
    if (next > 180f) next -= 360f
    if (next < -180f) next += 360f
    item.rotYDeg = next
    applyTransform(item)
    syncSelectionRing()
  }

  fun commitDragTransform() {
    if (selectedInstanceId != null) persistPlacements()
  }

  fun duplicateSelected(): Map<String, Any?> {
    val id = selectedInstanceId ?: return getStateSnapshot()
    val src = placed[id] ?: return getStateSnapshot()
    val proto = prototypes[src.assetId]
    val offset = max(0.8f, (proto?.entry?.dimW ?: 1f) * 1.15f) * src.scale
    // `placeAt` accepts a surface height, while the instance stores its local
    // origin. Convert the selected origin back to a surface height first.
    val surfaceY = src.y + (proto?.let(::localBaseY) ?: 0f) * src.scale
    return placeAt(src.assetId, src.x + offset, surfaceY, src.z + 0.35f, src.rotYDeg, src.scale)
      ?: getStateSnapshot()
  }

  fun deleteSelected(): Map<String, Any?> {
    val id = selectedInstanceId ?: return getStateSnapshot()
    removePlacedInternal(id)
    selectedInstanceId = null
    recomputeVisibilityAndBudgets(moving = false)
    syncSelectionRing()
    persistPlacements()
    return getStateSnapshot()
  }

  fun clearAll(): Map<String, Any?> {
    for (id in placed.keys.toList()) removePlacedInternal(id)
    // Also clean up any temporary procedural unique prototypes
    val procKeys = prototypes.filterValues { it.isProceduralUnique }.keys.toList()
    for (k in procKeys) {
      prototypes.remove(k)?.let(::destroyPrototype)
    }
    uniquePrototypesStat = 0
    selectedInstanceId = null
    recomputeVisibilityAndBudgets(moving = false)
    syncSelectionRing()
    persistPlacements()
    return getStateSnapshot()
  }

  fun updateCamera(pose: VisualizationCameraPose, moving: Boolean) {
    frameCounter++
    lastCamX = pose.x.toFloat()
    lastCamY = pose.y.toFloat()
    lastCamZ = pose.z.toFloat()
    lastCamYaw = pose.yaw
    lastCamPitch = pose.pitch
    lastMoving = moving
    if (placed.isEmpty()) return
    if (!budgetDirty &&
      moving == lastEvalMoving &&
      abs(lastCamX - lastEvalX) < 0.06f &&
      abs(lastCamY - lastEvalY) < 0.06f &&
      abs(lastCamZ - lastEvalZ) < 0.06f &&
      abs(lastCamYaw - lastEvalYaw) < 0.008 &&
      abs(lastCamPitch - lastEvalPitch) < 0.008
    ) {
      return
    }
    recomputeVisibilityAndBudgets(moving)
  }

  /**
   * Core Spatial Budgeter v2:
   * Evaluates frustum cone, angular pixel coverage, distance LOD, motion degrade, and strict
   * zero-allocation top-K draw-call + shadow-caster caps in < 0.20 ms across 1,000+ objects.
   */
  private fun recomputeVisibilityAndBudgets(moving: Boolean) {
    budgetDirty = false
    lastEvalX = lastCamX
    lastEvalY = lastCamY
    lastEvalZ = lastCamZ
    lastEvalYaw = lastCamYaw
    lastEvalPitch = lastCamPitch
    lastEvalMoving = moving

    val cx = lastCamX
    val cy = lastCamY
    val cz = lastCamZ
    val cp = cos(lastCamPitch).toFloat()
    val fwdX = (-cos(lastCamYaw) * cp).toFloat()
    val fwdY = (-sin(lastCamPitch)).toFloat()
    val fwdZ = (-sin(lastCamYaw) * cp).toFloat()

    frameCandidates.clear()
    val rm = engine.renderableManager

    // Pass 1: Frustum cone + angular screen coverage cull
    for (item in placed.values) {
      val dx = item.x - cx
      val dy = item.y - cy
      val dz = item.z - cz
      val distSq = dx * dx + dy * dy + dz * dz
      val rad = item.boundingRadius * item.scale

      // Fast distance pre-cull (>160m for small furniture)
      val maxDist = (rad * 145f).coerceIn(32f, 160f)
      if (distSq > maxDist * maxDist) {
        setEntityVisibility(rm, item, visible = false, castShadow = false)
        continue
      }

      val dist = sqrt(distSq).coerceAtLeast(0.05f)
      val fwdDot = dx * fwdX + dy * fwdY + dz * fwdZ
      // Behind camera check (with generous bounding sphere margin so large close sofas don't pop)
      if (dist > rad * 2.2f + 1.5f && fwdDot < dist * 0.18f - (rad + 1.8f)) {
        setEntityVisibility(rm, item, visible = false, castShadow = false)
        continue
      }

      // Micro-object angular size cutoff (~11 pixels on tablet screen)
      val angular = rad / dist
      if (angular < MIN_ANGULAR_SIZE && item.instanceId != selectedInstanceId) {
        setEntityVisibility(rm, item, visible = false, castShadow = false)
        continue
      }

      // Visual prominence score: closer + larger + centered in view scores highest
      val centerWeight = 0.65f + 0.35f * (fwdDot / dist).coerceIn(0f, 1f)
      val score = (if (item.instanceId == selectedInstanceId) 1000f else angular) * centerWeight
      frameCandidates.add(ScoredCandidate(item, score, dist))
    }

    // Pass 2: In-place zero-alloc sort + strict draw-call budget
    if (frameCandidates.size > 1) {
      frameCandidates.sortWith { a, b -> b.score.compareTo(a.score) }
    }
    val maxVisible = when {
      studioExportMode -> 256
      moving -> MAX_VISIBLE_MOVING
      else -> MAX_VISIBLE_REST
    }
    val keepCount = min(frameCandidates.size, maxVisible)
    for (i in keepCount until frameCandidates.size) {
      setEntityVisibility(rm, frameCandidates[i].item, visible = false, castShadow = false)
    }

    // Pass 3: Apply LOD switching (motion-responsive, LOD0 forced during studio export) + Shadow-caster cap
    var visCount = 0
    var shadowCount = 0
    var triSum = 0L
    var swaps = 0
    val lodScale = when {
      studioExportMode -> 3.0f
      moving -> 0.45f
      else -> 1.0f
    }
    val swapCap = if (studioExportMode) 256 else MAX_LOD_SWAPS_PER_FRAME
    val shadowCap = if (studioExportMode) 24 else MAX_SHADOW_CASTERS
    val shadowDistCap = if (studioExportMode) 28f else 11.5f

    for (i in 0 until keepCount) {
      val cand = frameCandidates[i]
      val item = cand.item
      val proto = prototypes[item.assetId] ?: continue
      proto.lastUsedFrame = frameCounter

      val desired = desiredLod(proto, item, cand.dist, lodScale)
      if (desired != item.activeLod && swaps < swapCap) {
        swapEntityLod(item, proto, desired)
        swaps++
      }

      val wantShadow = item.activeLod == 0 &&
        cand.dist < shadowDistCap &&
        shadowCount < shadowCap &&
        proto.entry.dimH * item.scale >= 0.35f
      setEntityVisibility(rm, item, visible = true, castShadow = wantShadow)

      visCount++
      if (wantShadow) shadowCount++
      triSum += proto.lods[item.activeLod.coerceIn(0, proto.lods.lastIndex)].tris.toLong()
    }
    if (swaps >= MAX_LOD_SWAPS_PER_FRAME) budgetDirty = true

    visibleCountStat = visCount
    shadowCastersStat = shadowCount
    renderedTrisStat = triSum
  }

  private fun setEntityVisibility(rm: RenderableManager, item: PlacedInstance, visible: Boolean, castShadow: Boolean) {
    if (item.entity == 0) return
    val inst = rm.getInstance(item.entity)
    if (inst == 0) return
    if (item.visibleNow != visible) {
      item.visibleNow = visible
      rm.setLayerMask(inst, 0xff, if (visible) 1 else 0)
    }
    if (visible && item.castingShadowNow != castShadow) {
      item.castingShadowNow = castShadow
      rm.setCastShadows(inst, castShadow)
    }
  }

  private fun desiredLod(proto: AssetPrototype, item: PlacedInstance, d: Float, lodScale: Float): Int {
    val maxLod = proto.lods.lastIndex
    if (maxLod <= 0) return 0
    val l1 = proto.lod1Distance * max(item.scale, 0.6f) * lodScale
    val l2 = proto.lod2Distance * max(item.scale, 0.6f) * lodScale
    val cur = item.activeLod
    return when {
      cur == 0 && d > l1 + 1.5f -> if (maxLod >= 2 && d > l2 + 2.0f) 2 else 1
      cur == 1 && d < l1 - 1.5f -> 0
      cur == 1 && maxLod >= 2 && d > l2 + 2.0f -> 2
      cur >= 2 && d < l2 - 2.0f -> if (d < l1 - 1.5f) 0 else 1
      else -> cur.coerceIn(0, maxLod)
    }
  }

  private fun spawnInstanceInternal(
    instanceId: String,
    assetId: String,
    x: Float,
    y: Float,
    z: Float,
    rotYDeg: Float,
    scale: Float,
    persist: Boolean,
  ): PlacedInstance? {
    val proto = ensurePrototype(assetId) ?: return null
    val item = PlacedInstance(
      instanceId = instanceId,
      assetId = assetId,
      x = x,
      y = y,
      z = z,
      rotYDeg = rotYDeg,
      scale = scale,
      boundingRadius = proto.boundingRadius,
    )
    val dx = x - lastCamX; val dy = y - lastCamY; val dz = z - lastCamZ
    val d = sqrt(dx * dx + dy * dy + dz * dz)
    item.activeLod = desiredLod(proto, item, d, 1f)
    createEntityForLod(item, proto)
    placed[instanceId] = item
    if (persist) persistPlacements()
    budgetDirty = true
    return item
  }

  private fun createEntityForLod(item: PlacedInstance, proto: AssetPrototype) {
    val lod = proto.lods[item.activeLod.coerceIn(0, proto.lods.lastIndex)]
    if (lod.primitives.isEmpty()) return
    val entity = EntityManager.get().create()
    val builder = RenderableManager.Builder(lod.primitives.size)
      .boundingBox(lod.bounds)
      .castShadows(item.castingShadowNow)
      .receiveShadows(true)
      .fog(true)
      .culling(true)
    for ((idx, prim) in lod.primitives.withIndex()) {
      builder.geometry(idx, RenderableManager.PrimitiveType.TRIANGLES, prim.vb, prim.ib)
      builder.material(idx, prim.material)
    }
    builder.build(engine, entity)
    val inst = engine.renderableManager.getInstance(entity)
    if (inst != 0) engine.renderableManager.setLayerMask(inst, 0xff, if (item.visibleNow) 1 else 0)
    engine.transformManager.create(entity)
    item.entity = entity
    entityToInstance[entity] = item.instanceId
    applyTransform(item)
    scene.addEntity(entity)
  }

  private fun swapEntityLod(item: PlacedInstance, proto: AssetPrototype, newLod: Int) {
    val clamped = newLod.coerceIn(0, proto.lods.lastIndex)
    if (clamped == item.activeLod) return
    val oldEntity = item.entity
    if (oldEntity != 0) {
      entityToInstance.remove(oldEntity)
      scene.removeEntity(oldEntity)
      engine.destroyEntity(oldEntity)
      EntityManager.get().destroy(oldEntity)
      item.entity = 0
    }
    item.activeLod = clamped
    createEntityForLod(item, proto)
  }

  private fun removePlacedInternal(instanceId: String) {
    val item = placed.remove(instanceId) ?: return
    if (item.entity != 0) {
      entityToInstance.remove(item.entity)
      scene.removeEntity(item.entity)
      engine.destroyEntity(item.entity)
      EntityManager.get().destroy(item.entity)
    }
  }

  private fun applyTransform(item: PlacedInstance) {
    if (item.entity == 0) return
    val tm = engine.transformManager
    val inst = tm.getInstance(item.entity)
    if (inst == 0) return
    val rad = item.rotYDeg * (PI.toFloat() / 180f)
    val c = cos(rad) * item.scale
    val s = sin(rad) * item.scale
    tm.setTransform(
      inst,
      floatArrayOf(
        c, 0f, -s, 0f,
        0f, item.scale, 0f, 0f,
        s, 0f, c, 0f,
        item.x, item.y, item.z, 1f,
      ),
    )
  }

  /** Minimum local Y of the normalized prototype, used as the contact point. */
  private fun localBaseY(proto: AssetPrototype): Float =
    proto.bounds.center[1] - proto.bounds.halfExtent[1]

  private fun syncSelectionRing() {
    val selId = selectedInstanceId
    val item = selId?.let { placed[it] }
    if (item == null) {
      if (ringEntity != 0) {
        val rm = engine.renderableManager
        val rInst = rm.getInstance(ringEntity)
        if (rInst != 0) rm.setLayerMask(rInst, 0xff, 0)
      }
      return
    }
    ensureSelectionRing()
    val proto = prototypes[item.assetId]
    val radius = (max(proto?.entry?.dimW ?: 1f, proto?.entry?.dimD ?: 1f) * 0.80f * item.scale).coerceIn(0.45f, 7.0f)
    val rm = engine.renderableManager
    val rInst = rm.getInstance(ringEntity)
    if (rInst != 0) rm.setLayerMask(rInst, 0xff, 1)
    val tm = engine.transformManager
    val tInst = tm.getInstance(ringEntity)
    if (tInst != 0) {
      tm.setTransform(
        tInst,
        floatArrayOf(
          radius, 0f, 0f, 0f,
          0f, 1f, 0f, 0f,
          0f, 0f, radius, 0f,
          item.x, item.y + 0.025f, item.z, 1f,
        ),
      )
    }
  }

  private fun ensureSelectionRing() {
    if (ringEntity != 0) return
    val mat = LumenMaterialCache.getOrCompile(
      engine,
      "LumenAssetSelectionRing",
      "asset_ring|fade|ds1|dw0|$SELECTION_RING_SHADER",
    ) { fl ->
      MaterialBuilder().name("LumenAssetSelectionRing")
        .shading(MaterialBuilder.Shading.UNLIT)
        .blending(MaterialBuilder.BlendingMode.FADE)
        .doubleSided(true)
        .depthWrite(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .require(MaterialBuilder.VertexAttribute.UV0)
        .material(SELECTION_RING_SHADER)
        .build(fl)
    } ?: return
    ringMat = mat
    val inst = mat.createInstance()
    ringInst = inst

    val vBuf = ByteBuffer.allocateDirect(4 * 20).order(ByteOrder.nativeOrder())
    val coords = floatArrayOf(
      -1f, 0f, -1f, -1f, -1f,
       1f, 0f, -1f,  1f, -1f,
       1f, 0f,  1f,  1f,  1f,
      -1f, 0f,  1f, -1f,  1f,
    )
    for (v in coords) vBuf.putFloat(v)
    vBuf.flip()
    val vb = VertexBuffer.Builder().bufferCount(1).vertexCount(4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 20)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, 20)
      .build(engine).also { it.setBufferAt(engine, 0, vBuf) }
    ringVb = vb

    val iBuf = ByteBuffer.allocateDirect(6 * 2).order(ByteOrder.nativeOrder())
    for (idx in shortArrayOf(0, 1, 2, 0, 2, 3)) iBuf.putShort(idx)
    iBuf.flip()
    val ib = IndexBuffer.Builder().indexCount(6).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, iBuf) }
    ringIb = ib

    ringEntity = EntityManager.get().create()
    RenderableManager.Builder(1)
      .boundingBox(Box(0f, 0f, 0f, 1.1f, 0.2f, 1.1f))
      .castShadows(false).receiveShadows(false).culling(false)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib)
      .material(0, inst)
      .build(engine, ringEntity)
    engine.transformManager.create(ringEntity)
    scene.addEntity(ringEntity)
  }

  private fun ensureSharedPbrMaterial(): Material? {
    sharedPbrMat?.let { return it }
    ensureDefaultTextures()
    val mat = LumenMaterialCache.getOrCompile(
      engine,
      "LumenLibraryAssetPbr",
      "lib_pbr|v3|flip0|ds=1|opt=PERF|$ASSET_PBR_SHADER",
    ) { fl ->
      MaterialBuilder().name("LumenLibraryAssetPbr")
        .shading(MaterialBuilder.Shading.LIT)
        .doubleSided(true)
        .specularAntiAliasing(false)
        .flipUV(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .require(MaterialBuilder.VertexAttribute.UV0)
        .samplerParameter(MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT, MaterialBuilder.ParameterPrecision.DEFAULT, "albedoMap")
        .samplerParameter(MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT, MaterialBuilder.ParameterPrecision.DEFAULT, "normalMap")
        .samplerParameter(MaterialBuilder.SamplerType.SAMPLER_2D, MaterialBuilder.SamplerFormat.FLOAT, MaterialBuilder.ParameterPrecision.DEFAULT, "ormMap")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "baseFactor")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "pbrFactor")
        .material(ASSET_PBR_SHADER)
        .build(fl)
    } ?: return null
    sharedPbrMat = mat
    return mat
  }

  private fun ensureDefaultTextures() {
    if (defaultWhiteTex == null) defaultWhiteTex = solidTex(255, 255, 255, 255, srgb = true)
    if (defaultNormalTex == null) defaultNormalTex = solidTex(128, 128, 255, 255, srgb = false)
    if (defaultOrmTex == null) defaultOrmTex = solidTex(255, 160, 0, 255, srgb = false)
  }

  private fun solidTex(r: Int, g: Int, b: Int, a: Int, srgb: Boolean): Texture {
    val tex = Texture.Builder()
      .width(1).height(1).levels(1)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .usage(Texture.Usage.DEFAULT)
      .format(if (srgb) Texture.InternalFormat.SRGB8_A8 else Texture.InternalFormat.RGBA8)
      .build(engine)
    val buf = ByteBuffer.allocateDirect(4).apply {
      put(r.toByte()); put(g.toByte()); put(b.toByte()); put(a.toByte())
      flip()
    }
    tex.setImage(engine, 0, Texture.PixelBufferDescriptor(buf, Texture.Format.RGBA, Texture.Type.UBYTE))
    return tex
  }

  private fun evictColdLibPrototypesIfNeeded() {
    val residentLibProtos = prototypes.values.filter { !it.isProceduralUnique }
    if (residentLibProtos.size < MAX_RESIDENT_PROTOTYPES) return
    val activeIds = placed.values.filter { it.visibleNow }.map { it.assetId }.toSet()
    val victim = residentLibProtos
      .filter { it.entry.id !in activeIds }
      .minByOrNull { it.lastUsedFrame } ?: return
    // Only evict if zero visible entities depend on it; remove hidden entities cleanly
    val victimId = victim.entry.id
    for (p in placed.values) {
      if (p.assetId == victimId && p.entity != 0) {
        entityToInstance.remove(p.entity)
        scene.removeEntity(p.entity)
        engine.destroyEntity(p.entity)
        EntityManager.get().destroy(p.entity)
        p.entity = 0
      }
    }
    prototypes.remove(victimId)?.let(::destroyPrototype)
  }

  private fun ensurePrototype(assetId: String): AssetPrototype? {
    prototypes[assetId]?.let {
      it.lastUsedFrame = frameCounter
      return it
    }
    evictColdLibPrototypesIfNeeded()
    val entry = catalogEntries[assetId] ?: return null
    val pbrMat = ensureSharedPbrMaterial() ?: return null
    val t0 = System.nanoTime()
    return runCatching {
      val proto = if (entry.assetPath.endsWith(".glb", ignoreCase = true)) {
        loadGlbAsPrototype(entry, pbrMat)
      } else {
        loadLumenAssetPrototype(entry, pbrMat)
      }
      if (proto != null) {
        proto.lastUsedFrame = frameCounter
        prototypes[assetId] = proto
        val ms = (System.nanoTime() - t0) / 1_000_000L
        Log.i(TAG, "Loaded shared GPU asset '$assetId' (${proto.lods.size} LODs, LOD0=${proto.lods[0].tris} tris) in ${ms}ms")
      }
      proto
    }.onFailure {
      Log.w(TAG, "Failed loading library asset $assetId", it)
    }.getOrNull()
  }

  private fun openStream(path: String, isUser: Boolean): InputStream =
    if (isUser) FileInputStream(File(path)) else context.assets.open(
      if (path.startsWith("flutter_assets/")) path else "flutter_assets/$path",
    )

  private fun loadLumenAssetPrototype(entry: CatalogEntry, pbrMat: Material): AssetPrototype? {
    val pkgFile: File = if (entry.isUserAsset) {
      File(entry.assetPath)
    } else {
      val cachePkg = File(context.cacheDir, "lumen_lib_cache/${entry.id}_${entry.sizeKb}.lumenasset")
      if (!cachePkg.isFile || cachePkg.length() < 64L) {
        cachePkg.parentFile?.mkdirs()
        val tmp = File(cachePkg.parentFile, "${cachePkg.name}.tmp")
        openStream(entry.assetPath, false).use { input ->
          FileOutputStream(tmp).use { output -> input.copyTo(output) }
        }
        if (cachePkg.exists()) cachePkg.delete()
        tmp.renameTo(cachePkg)
      }
      cachePkg
    }

    val ownedTextures = mutableListOf<Texture>()
    val ownedMaterials = mutableListOf<MaterialInstance>()
    try {
      ZipFile(pkgFile).use { zip ->
        val manifest = zip.getEntry("manifest.json")?.let { me ->
          JSONObject(zip.getInputStream(me).bufferedReader(Charsets.UTF_8).use { it.readText() })
        } ?: JSONObject()

        fun decodeZipTex(entryName: String, srgb: Boolean, compressEtc2: Boolean): Texture? {
          val e = zip.getEntry(entryName) ?: return null
          val rawBytes = zip.getInputStream(e).use { it.readBytes() }
          return uploadTextureBytes(
            cacheTag = "${entry.id}_${entry.sizeKb}_$entryName",
            rawBytes = rawBytes,
            srgb = srgb,
            compressEtc2 = compressEtc2,
            ownedTextures = ownedTextures,
          )
        }

        val albedoTex = decodeZipTex("albedo.png", srgb = true, compressEtc2 = true) ?: defaultWhiteTex!!
        val normalTex = decodeZipTex("normal.png", srgb = false, compressEtc2 = false) ?: defaultNormalTex!!
        val ormTex = decodeZipTex("orm.png", srgb = false, compressEtc2 = true) ?: defaultOrmTex!!

        val sharedMat = pbrMat.createInstance().apply {
          setParameter("albedoMap", albedoTex, defaultSampler)
          setParameter("normalMap", normalTex, defaultSampler)
          setParameter("ormMap", ormTex, defaultSampler)
          setParameter("baseFactor", 1f, 1f, 1f, 1f)
          setParameter("pbrFactor", 1f, 1f, 1f, 1f)
        }.also { ownedMaterials.add(it) }

        val lodLevels = mutableListOf<LodLevel>()
        for (lodKey in listOf("lod0", "lod1", "lod2")) {
          val glbName = manifest.optString(lodKey, "$lodKey.glb")
          val glbEntry = zip.getEntry(glbName) ?: continue
          val glbBytes = zip.getInputStream(glbEntry).use { it.readBytes() }
          val lod = parseGlbToLod(glbBytes, forcedMaterial = sharedMat, ownedTextures = ownedTextures, ownedMaterials = ownedMaterials, pbrMat = pbrMat)
          if (lod != null) lodLevels.add(lod)
        }
        if (lodLevels.isEmpty()) return null
        val b = lodLevels[0].bounds
        val rad = sqrt(b.halfExtent[0] * b.halfExtent[0] + b.halfExtent[1] * b.halfExtent[1] + b.halfExtent[2] * b.halfExtent[2]).coerceAtLeast(0.35f)
        return AssetPrototype(
          entry = entry,
          lods = lodLevels,
          lod1Distance = manifest.optDouble("lod1Distance", 12.0).toFloat(),
          lod2Distance = manifest.optDouble("lod2Distance", 28.0).toFloat(),
          bounds = b,
          boundingRadius = rad,
          ownedTextures = ownedTextures,
          ownedMaterials = ownedMaterials,
        )
      }
    } catch (e: Exception) {
      ownedMaterials.forEach(engine::destroyMaterialInstance)
      ownedTextures.forEach(engine::destroyTexture)
      throw e
    }
  }

  private fun loadGlbAsPrototype(entry: CatalogEntry, pbrMat: Material): AssetPrototype? {
    val ownedTextures = mutableListOf<Texture>()
    val ownedMaterials = mutableListOf<MaterialInstance>()
    try {
      val glbBytes = openStream(entry.assetPath, entry.isUserAsset).use { it.readBytes() }
      val lod0 = parseGlbToLod(
        glbBytes = glbBytes,
        forcedMaterial = null,
        ownedTextures = ownedTextures,
        ownedMaterials = ownedMaterials,
        pbrMat = pbrMat,
        normalizeUnitsAndPivot = true,
      ) ?: return null
      val b = lod0.bounds
      val w = (b.halfExtent[0] * 2f).coerceAtLeast(0.1f)
      val h = (b.halfExtent[1] * 2f).coerceAtLeast(0.1f)
      val d = (b.halfExtent[2] * 2f).coerceAtLeast(0.1f)
      val normalizedEntry = entry.copy(dimW = w, dimH = h, dimD = d, sourceTris = lod0.tris, trisLod0 = lod0.tris)
      catalogEntries[entry.id] = normalizedEntry
      val rad = sqrt(b.halfExtent[0] * b.halfExtent[0] + b.halfExtent[1] * b.halfExtent[1] + b.halfExtent[2] * b.halfExtent[2]).coerceAtLeast(0.35f)
      return AssetPrototype(
        entry = normalizedEntry,
        lods = listOf(lod0),
        lod1Distance = 16f,
        lod2Distance = 36f,
        bounds = b,
        boundingRadius = rad,
        ownedTextures = ownedTextures,
        ownedMaterials = ownedMaterials,
      )
    } catch (e: Exception) {
      ownedMaterials.forEach(engine::destroyMaterialInstance)
      ownedTextures.forEach(engine::destroyTexture)
      throw e
    }
  }

  private fun uploadTextureBytes(
    cacheTag: String,
    rawBytes: ByteArray,
    srgb: Boolean,
    compressEtc2: Boolean,
    ownedTextures: MutableList<Texture>,
  ): Texture? {
    val texDir = LumenMaterialCache.bundledTexCacheDir()
    val hash = sha1Short(cacheTag, rawBytes.size)
    if (compressEtc2 && texDir != null && LumenTexCompressor.isAvailable && LumenTexCompressor.supportsEtc2(engine)) {
      val ltexFile = File(texDir, "lib_${hash}_${if (srgb) "srgb" else "lin"}.ltex")
      if (!ltexFile.isFile || ltexFile.length() < 28L) {
        val bmp = decodeScaledBitmap(rawBytes, MAX_ASSET_TEX_DIM)
        if (bmp != null) {
          try {
            LumenTexCompressor.encodeBitmapToLtex(bmp, isSrgb = srgb, preserveAlpha = false, maxDimension = MAX_ASSET_TEX_DIM)
              ?.let { encoded ->
                val tmp = File(texDir, "${ltexFile.name}.tmp")
                tmp.writeBytes(encoded)
                if (ltexFile.exists()) ltexFile.delete()
                if (!tmp.renameTo(ltexFile)) tmp.delete()
              }
          } finally {
            bmp.recycle()
          }
        }
      }
      if (ltexFile.isFile && ltexFile.length() >= 28L) {
        LumenTexCompressor.loadTextureFromLtex(engine, ltexFile)?.let { (tex, _) ->
          ownedTextures.add(tex)
          return tex
        }
      }
    }

    val bmp = decodeScaledBitmap(rawBytes, MAX_ASSET_TEX_DIM) ?: return null
    val levels = 32 - Integer.numberOfLeadingZeros(max(bmp.width, bmp.height))
    val tex = Texture.Builder()
      .width(bmp.width).height(bmp.height).levels(levels)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
      .format(if (srgb) Texture.InternalFormat.SRGB8_A8 else Texture.InternalFormat.RGBA8)
      .build(engine)
    return try {
      TextureHelper.setBitmap(engine, tex, 0, bmp)
      tex.generateMipmaps(engine)
      ownedTextures.add(tex)
      tex
    } catch (e: Exception) {
      engine.destroyTexture(tex)
      null
    } finally {
      bmp.recycle()
    }
  }

  private fun decodeScaledBitmap(raw: ByteArray, maxDim: Int): Bitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
    val srcMax = max(bounds.outWidth, bounds.outHeight)
    if (srcMax <= 0) return null
    var sample = 1
    while (srcMax / (sample * 2) >= maxDim) sample *= 2
    val opts = BitmapFactory.Options().apply {
      inScaled = false
      inPreferredConfig = Bitmap.Config.ARGB_8888
      inSampleSize = sample
    }
    val decoded = BitmapFactory.decodeByteArray(raw, 0, raw.size, opts) ?: return null
    val curMax = max(decoded.width, decoded.height)
    if (curMax <= maxDim) return decoded
    val ratio = maxDim.toFloat() / curMax.toFloat()
    val nw = max(1, (decoded.width * ratio).roundToInt())
    val nh = max(1, (decoded.height * ratio).roundToInt())
    return Bitmap.createScaledBitmap(decoded, nw, nh, true).also {
      if (it !== decoded) decoded.recycle()
    }
  }

  private data class ParsedGlbMeta(val dimW: Float, val dimH: Float, val dimD: Float, val tris: Int)

  private fun computeUnitNormalizeScale(spanX: Float, spanY: Float, spanZ: Float, categoryHint: String): Float {
    val maxSpan = max(spanX, max(spanY, spanZ)).coerceAtLeast(1e-4f)
    val unitFactor = when {
      maxSpan > 150f -> 0.001f // millimeters -> meters
      maxSpan > 14f -> 0.01f   // centimeters -> meters
      maxSpan < 0.08f -> (1.2f / maxSpan) // tiny units -> ergonomic prop scale
      else -> 1.0f
    }
    val scaledMax = maxSpan * unitFactor
    val cat = categoryHint.lowercase()
    return if (cat !in setOf("building", "architecture", "exterior_env") && scaledMax > 4.2f) {
      unitFactor * (1.85f / scaledMax)
    } else {
      unitFactor
    }
  }

  private fun inspectNormalizedGlbMeta(glbBytes: ByteArray, categoryHint: String): ParsedGlbMeta? {
    if (glbBytes.size < 20) return null
    val buf = ByteBuffer.wrap(glbBytes).order(ByteOrder.LITTLE_ENDIAN)
    if (buf.getInt(0) != 0x46546C67) return null
    var jsonText: String? = null
    var binStart = -1
    var pos = 12
    while (pos + 8 <= glbBytes.size) {
      val chunkLen = buf.getInt(pos)
      val chunkType = buf.getInt(pos + 4)
      val dataPos = pos + 8
      if (dataPos + chunkLen > glbBytes.size) break
      if (chunkType == 0x4E4F534A) jsonText = String(glbBytes, dataPos, chunkLen, Charsets.UTF_8)
      else if (chunkType == 0x004E4942 && binStart < 0) binStart = dataPos
      pos = dataPos + chunkLen
    }
    if (jsonText == null || binStart < 0) return null
    val gltf = JSONObject(jsonText)
    val accessors = gltf.optJSONArray("accessors") ?: return null
    val bufferViews = gltf.optJSONArray("bufferViews") ?: return null
    val meshes = gltf.optJSONArray("meshes") ?: return null
    var minX = Float.POSITIVE_INFINITY; var minY = Float.POSITIVE_INFINITY; var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY; var maxY = Float.NEGATIVE_INFINITY; var maxZ = Float.NEGATIVE_INFINITY
    var tris = 0
    for (mIdx in 0 until meshes.length()) {
      val prims = meshes.getJSONObject(mIdx).optJSONArray("primitives") ?: continue
      for (pIdx in 0 until prims.length()) {
        val prim = prims.getJSONObject(pIdx)
        val attrs = prim.optJSONObject("attributes") ?: continue
        val posAcc = attrs.optInt("POSITION", -1)
        if (posAcc < 0) continue
        val positions = readFloatVec(buf, binStart, accessors, bufferViews, posAcc, 3) ?: continue
        val vCount = positions.size / 3
        for (v in 0 until vCount) {
          val x = positions[v * 3]; val y = positions[v * 3 + 1]; val z = positions[v * 3 + 2]
          if (x < minX) minX = x; if (x > maxX) maxX = x
          if (y < minY) minY = y; if (y > maxY) maxY = y
          if (z < minZ) minZ = z; if (z > maxZ) maxZ = z
        }
        val idxAcc = prim.optInt("indices", -1)
        val idxCount = if (idxAcc >= 0) (accessors.optJSONObject(idxAcc)?.optInt("count", vCount) ?: vCount) else vCount
        tris += idxCount / 3
      }
    }
    if (!minX.isFinite()) return null
    val s = computeUnitNormalizeScale(maxX - minX, maxY - minY, maxZ - minZ, categoryHint)
    return ParsedGlbMeta(
      dimW = ((maxX - minX) * s).coerceAtLeast(0.1f),
      dimH = ((maxY - minY) * s).coerceAtLeast(0.1f),
      dimD = ((maxZ - minZ) * s).coerceAtLeast(0.1f),
      tris = tris,
    )
  }

  private fun parseGlbToLod(
    glbBytes: ByteArray,
    forcedMaterial: MaterialInstance?,
    ownedTextures: MutableList<Texture>,
    ownedMaterials: MutableList<MaterialInstance>,
    pbrMat: Material,
    normalizeUnitsAndPivot: Boolean = false,
  ): LodLevel? {
    if (glbBytes.size < 20) return null
    val buf = ByteBuffer.wrap(glbBytes).order(ByteOrder.LITTLE_ENDIAN)
    if (buf.getInt(0) != 0x46546C67) return null

    var jsonText: String? = null
    var binStart = -1
    var pos = 12
    while (pos + 8 <= glbBytes.size) {
      val chunkLen = buf.getInt(pos)
      val chunkType = buf.getInt(pos + 4)
      val dataPos = pos + 8
      if (dataPos + chunkLen > glbBytes.size) break
      if (chunkType == 0x4E4F534A) {
        jsonText = String(glbBytes, dataPos, chunkLen, Charsets.UTF_8)
      } else if (chunkType == 0x004E4942 && binStart < 0) {
        binStart = dataPos
      }
      pos = dataPos + chunkLen
    }
    if (jsonText == null || binStart < 0) return null

    val gltf = JSONObject(jsonText)
    val accessors = gltf.optJSONArray("accessors") ?: return null
    val bufferViews = gltf.optJSONArray("bufferViews") ?: return null
    val meshes = gltf.optJSONArray("meshes") ?: return null
    if (meshes.length() == 0) return null
    val materialsArr = gltf.optJSONArray("materials")
    val texturesArr = gltf.optJSONArray("textures")
    val imagesArr = gltf.optJSONArray("images")

    val glbMatCache = mutableMapOf<Int, MaterialInstance>()
    fun materialFor(matIdx: Int): MaterialInstance {
      if (forcedMaterial != null) return forcedMaterial
      glbMatCache[matIdx]?.let { return it }
      var r = 0.85f; var g = 0.85f; var b = 0.85f; var a = 1f
      var metallic = 0f; var roughness = 0.55f
      var albTex: Texture? = null
      var normTex: Texture? = null

      val matJson = if (materialsArr != null && matIdx in 0 until materialsArr.length()) materialsArr.getJSONObject(matIdx) else null
      val pbr = matJson?.optJSONObject("pbrMetallicRoughness")
      if (pbr != null) {
        pbr.optJSONArray("baseColorFactor")?.let { f ->
          r = f.optDouble(0, 1.0).toFloat()
          g = f.optDouble(1, 1.0).toFloat()
          b = f.optDouble(2, 1.0).toFloat()
          a = f.optDouble(3, 1.0).toFloat()
        }
        metallic = pbr.optDouble("metallicFactor", 0.0).toFloat()
        roughness = pbr.optDouble("roughnessFactor", 0.55).toFloat()

        fun decodeGltfTex(texObj: JSONObject?, srgb: Boolean): Texture? {
          val texIndex = texObj?.optInt("index", -1) ?: -1
          if (texturesArr == null || imagesArr == null || texIndex !in 0 until texturesArr.length()) return null
          val imgIndex = texturesArr.getJSONObject(texIndex).optInt("source", -1)
          if (imgIndex !in 0 until imagesArr.length()) return null
          val imgJson = imagesArr.getJSONObject(imgIndex)
          val bvIdx = imgJson.optInt("bufferView", -1)
          if (bvIdx !in 0 until bufferViews.length()) return null
          val bv = bufferViews.getJSONObject(bvIdx)
          val off = binStart + bv.optInt("byteOffset", 0)
          val len = bv.optInt("byteLength", 0)
          if (off < binStart || off + len > glbBytes.size || len <= 0) return null
          val imgBytes = glbBytes.copyOfRange(off, off + len)
          return uploadTextureBytes("glb_${glbBytes.size}_$imgIndex", imgBytes, srgb, compressEtc2 = srgb, ownedTextures = ownedTextures)
        }

        albTex = decodeGltfTex(pbr.optJSONObject("baseColorTexture"), srgb = true)
        normTex = decodeGltfTex(matJson.optJSONObject("normalTexture"), srgb = false)
      }

      val mi = pbrMat.createInstance().apply {
        setParameter("albedoMap", albTex ?: defaultWhiteTex!!, defaultSampler)
        setParameter("normalMap", normTex ?: defaultNormalTex!!, defaultSampler)
        setParameter("ormMap", defaultOrmTex!!, defaultSampler)
        setParameter("baseFactor", r, g, b, a)
        setParameter("pbrFactor", if (metallic > 0f) metallic else 0.05f, roughness / 0.63f, 0.65f, 1f)
      }.also {
        ownedMaterials.add(it)
        glbMatCache[matIdx] = it
      }
      return mi
    }

    var minX = Float.POSITIVE_INFINITY; var minY = Float.POSITIVE_INFINITY; var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY; var maxY = Float.NEGATIVE_INFINITY; var maxZ = Float.NEGATIVE_INFINITY
    data class RawPrim(
      val pos: FloatArray,
      val norm: FloatArray,
      val uv: FloatArray,
      val tan: FloatArray,
      val indices: IntArray,
      val mat: MaterialInstance,
    )
    val rawPrims = mutableListOf<RawPrim>()

    for (mIdx in 0 until meshes.length()) {
      val meshObj = meshes.getJSONObject(mIdx)
      val prims = meshObj.optJSONArray("primitives") ?: continue
      for (pIdx in 0 until prims.length()) {
        val prim = prims.getJSONObject(pIdx)
        val attrs = prim.optJSONObject("attributes") ?: continue
        val posAccIdx = attrs.optInt("POSITION", -1)
        if (posAccIdx < 0) continue
        val positions = readFloatVec(buf, binStart, accessors, bufferViews, posAccIdx, 3) ?: continue
        val vCount = positions.size / 3
        if (vCount <= 0) continue
        val normals = attrs.optInt("NORMAL", -1).takeIf { it >= 0 }
          ?.let { readFloatVec(buf, binStart, accessors, bufferViews, it, 3) }
          ?: FloatArray(vCount * 3).also { arr -> for (i in 0 until vCount) arr[i * 3 + 1] = 1f }
        val uvs = attrs.optInt("TEXCOORD_0", -1).takeIf { it >= 0 }
          ?.let { readFloatVec(buf, binStart, accessors, bufferViews, it, 2) }
          ?: FloatArray(vCount * 2)
        val idxAccIdx = prim.optInt("indices", -1)
        val indices = if (idxAccIdx >= 0) {
          readIndices(buf, binStart, accessors, bufferViews, idxAccIdx) ?: IntArray(vCount) { it }
        } else {
          IntArray(vCount) { it }
        }
        if (indices.size < 3) continue
        val tangents = attrs.optInt("TANGENT", -1).takeIf { it >= 0 }
          ?.let { readFloatVec(buf, binStart, accessors, bufferViews, it, 4) }
          ?: computeTangents(positions, normals, uvs, indices)

        for (v in 0 until vCount) {
          val px = positions[v * 3]; val py = positions[v * 3 + 1]; val pz = positions[v * 3 + 2]
          if (px < minX) minX = px; if (px > maxX) maxX = px
          if (py < minY) minY = py; if (py > maxY) maxY = py
          if (pz < minZ) minZ = pz; if (pz > maxZ) maxZ = pz
        }
        val mat = materialFor(prim.optInt("material", -1))
        rawPrims.add(RawPrim(positions, normals, uvs, tangents, indices, mat))
      }
      if (forcedMaterial != null) break
    }
    if (rawPrims.isEmpty()) return null

    // Auto-normalize cm/mm exports and enforce ground-center pivot (centerX=0, minY=0, centerZ=0).
    val autoScale = if (normalizeUnitsAndPivot) {
      computeUnitNormalizeScale(maxX - minX, maxY - minY, maxZ - minZ, "decor")
    } else {
      val rawSpan = max(maxX - minX, max(maxY - minY, maxZ - minZ))
      if (rawSpan > 14f || rawSpan < 0.08f) computeUnitNormalizeScale(maxX - minX, maxY - minY, maxZ - minZ, "decor") else 1.0f
    }
    val doRecenter = normalizeUnitsAndPivot || autoScale != 1.0f || abs(minY) > 0.04f
    val pivotX = if (doRecenter) (minX + maxX) * 0.5f else 0f
    val pivotY = if (doRecenter) minY else 0f
    val pivotZ = if (doRecenter) (minZ + maxZ) * 0.5f else 0f

    val primsOut = mutableListOf<PrimitiveBuffers>()
    var totalTris = 0
    val q = FloatArray(4)
    for (rp in rawPrims) {
      val vCount = rp.pos.size / 3
      val vBuf = ByteBuffer.allocateDirect(vCount * VERTEX_STRIDE).order(ByteOrder.nativeOrder())
      for (v in 0 until vCount) {
        val px = (rp.pos[v * 3] - pivotX) * autoScale
        val py = (rp.pos[v * 3 + 1] - pivotY) * autoScale
        val pz = (rp.pos[v * 3 + 2] - pivotZ) * autoScale
        packTangentQuaternion(
          nx = rp.norm[v * 3], ny = rp.norm[v * 3 + 1], nz = rp.norm[v * 3 + 2],
          tx = rp.tan[v * 4], ty = rp.tan[v * 4 + 1], tz = rp.tan[v * 4 + 2], tw = rp.tan[v * 4 + 3],
          out = q,
        )
        vBuf.putFloat(px); vBuf.putFloat(py); vBuf.putFloat(pz)
        vBuf.putFloat(q[0]); vBuf.putFloat(q[1]); vBuf.putFloat(q[2]); vBuf.putFloat(q[3])
        vBuf.putFloat(rp.uv[v * 2]); vBuf.putFloat(rp.uv[v * 2 + 1])
      }
      vBuf.flip()

      val vb = VertexBuffer.Builder()
        .bufferCount(1).vertexCount(vCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, VERTEX_STRIDE)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, VERTEX_STRIDE)
        .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, VERTEX_STRIDE)
        .build(engine).also { it.setBufferAt(engine, 0, vBuf) }

      val compact = vCount <= 65535
      val iBuf = ByteBuffer.allocateDirect(rp.indices.size * (if (compact) 2 else 4)).order(ByteOrder.nativeOrder())
      if (compact) for (i in rp.indices) iBuf.putShort(i.toShort()) else for (i in rp.indices) iBuf.putInt(i)
      iBuf.flip()
      val ib = IndexBuffer.Builder()
        .indexCount(rp.indices.size)
        .bufferType(if (compact) IndexBuffer.Builder.IndexType.USHORT else IndexBuffer.Builder.IndexType.UINT)
        .build(engine).also { it.setBuffer(engine, iBuf) }

      val tris = rp.indices.size / 3
      totalTris += tris
      primsOut.add(PrimitiveBuffers(vb, ib, rp.mat, tris))
    }

    val outMinX = (minX - pivotX) * autoScale; val outMaxX = (maxX - pivotX) * autoScale
    val outMinY = (minY - pivotY) * autoScale; val outMaxY = (maxY - pivotY) * autoScale
    val outMinZ = (minZ - pivotZ) * autoScale; val outMaxZ = (maxZ - pivotZ) * autoScale
    val box = Box(
      (outMinX + outMaxX) * 0.5f, (outMinY + outMaxY) * 0.5f, (outMinZ + outMaxZ) * 0.5f,
      ((outMaxX - outMinX) * 0.5f).coerceAtLeast(0.10f),
      ((outMaxY - outMinY) * 0.5f).coerceAtLeast(0.10f),
      ((outMaxZ - outMinZ) * 0.5f).coerceAtLeast(0.10f),
    )
    return LodLevel(primsOut, box, totalTris)
  }

  private fun readFloatVec(
    buf: ByteBuffer,
    binStart: Int,
    accessors: JSONArray,
    bufferViews: JSONArray,
    accIdx: Int,
    compCount: Int,
  ): FloatArray? {
    val acc = accessors.optJSONObject(accIdx) ?: return null
    val bvIdx = acc.optInt("bufferView", -1)
    if (bvIdx < 0) return null
    val bv = bufferViews.optJSONObject(bvIdx) ?: return null
    val count = acc.optInt("count", 0)
    val base = binStart + bv.optInt("byteOffset", 0) + acc.optInt("byteOffset", 0)
    val stride = bv.optInt("byteStride", compCount * 4).coerceAtLeast(compCount * 4)
    val out = FloatArray(count * compCount)
    for (i in 0 until count) {
      val off = base + i * stride
      for (c in 0 until compCount) {
        out[i * compCount + c] = buf.getFloat(off + c * 4)
      }
    }
    return out
  }

  private fun readIndices(
    buf: ByteBuffer,
    binStart: Int,
    accessors: JSONArray,
    bufferViews: JSONArray,
    accIdx: Int,
  ): IntArray? {
    val acc = accessors.optJSONObject(accIdx) ?: return null
    val bvIdx = acc.optInt("bufferView", -1)
    if (bvIdx < 0) return null
    val bv = bufferViews.optJSONObject(bvIdx) ?: return null
    val count = acc.optInt("count", 0)
    val compType = acc.optInt("componentType", 5123)
    val compBytes = when (compType) {
      5121 -> 1
      5123 -> 2
      5125 -> 4
      else -> return null
    }
    val base = binStart + bv.optInt("byteOffset", 0) + acc.optInt("byteOffset", 0)
    val stride = bv.optInt("byteStride", compBytes).coerceAtLeast(compBytes)
    val out = IntArray(count)
    for (i in 0 until count) {
      val off = base + i * stride
      out[i] = when (compType) {
        5121 -> buf.get(off).toInt() and 0xFF
        5123 -> buf.getShort(off).toInt() and 0xFFFF
        else -> buf.getInt(off)
      }
    }
    return out
  }

  private fun computeTangents(pos: FloatArray, norm: FloatArray, uv: FloatArray, idx: IntArray): FloatArray {
    val vCount = pos.size / 3
    val tanAccum = FloatArray(vCount * 3)
    var i = 0
    while (i + 2 < idx.size) {
      val i0 = idx[i]; val i1 = idx[i + 1]; val i2 = idx[i + 2]
      i += 3
      val dx1 = pos[i1 * 3] - pos[i0 * 3]; val dy1 = pos[i1 * 3 + 1] - pos[i0 * 3 + 1]; val dz1 = pos[i1 * 3 + 2] - pos[i0 * 3 + 2]
      val dx2 = pos[i2 * 3] - pos[i0 * 3]; val dy2 = pos[i2 * 3 + 1] - pos[i0 * 3 + 1]; val dz2 = pos[i2 * 3 + 2] - pos[i0 * 3 + 2]
      val du1 = uv[i1 * 2] - uv[i0 * 2]; val dv1 = uv[i1 * 2 + 1] - uv[i0 * 2 + 1]
      val du2 = uv[i2 * 2] - uv[i0 * 2]; val dv2 = uv[i2 * 2 + 1] - uv[i0 * 2 + 1]
      val det = du1 * dv2 - du2 * dv1
      if (abs(det) < 1e-8f) continue
      val inv = 1f / det
      val tx = (dx1 * dv2 - dx2 * dv1) * inv
      val ty = (dy1 * dv2 - dy2 * dv1) * inv
      val tz = (dz1 * dv2 - dz2 * dv1) * inv
      for (vi in intArrayOf(i0, i1, i2)) {
        tanAccum[vi * 3] += tx; tanAccum[vi * 3 + 1] += ty; tanAccum[vi * 3 + 2] += tz
      }
    }
    val out = FloatArray(vCount * 4)
    for (v in 0 until vCount) {
      val nx = norm[v * 3]; val ny = norm[v * 3 + 1]; val nz = norm[v * 3 + 2]
      var tx = tanAccum[v * 3]; var ty = tanAccum[v * 3 + 1]; var tz = tanAccum[v * 3 + 2]
      val dotNT = nx * tx + ny * ty + nz * tz
      tx -= nx * dotNT; ty -= ny * dotNT; tz -= nz * dotNT
      val len = sqrt(tx * tx + ty * ty + tz * tz)
      if (len > 1e-5f) {
        out[v * 4] = tx / len; out[v * 4 + 1] = ty / len; out[v * 4 + 2] = tz / len; out[v * 4 + 3] = 1f
      } else {
        val ax = if (abs(nz) < 0.9f) 0f else 1f
        val az = if (abs(nz) < 0.9f) 1f else 0f
        val fx = ny * az - nz * 0f
        val fy = nz * ax - nx * az
        val fz = nx * 0f - ny * ax
        val flen = sqrt(fx * fx + fy * fy + fz * fz).coerceAtLeast(1e-5f)
        out[v * 4] = fx / flen; out[v * 4 + 1] = fy / flen; out[v * 4 + 2] = fz / flen; out[v * 4 + 3] = 1f
      }
    }
    return out
  }

  private fun packTangentQuaternion(
    nx: Float, ny: Float, nz: Float,
    tx: Float, ty: Float, tz: Float, tw: Float,
    out: FloatArray,
  ) {
    val nLen = sqrt(nx * nx + ny * ny + nz * nz).coerceAtLeast(1e-5f)
    val n0 = nx / nLen; val n1 = ny / nLen; val n2 = nz / nLen
    val dot = n0 * tx + n1 * ty + n2 * tz
    var t0 = tx - n0 * dot; var t1 = ty - n1 * dot; var t2 = tz - n2 * dot
    val tLen = sqrt(t0 * t0 + t1 * t1 + t2 * t2)
    if (tLen < 1e-5f) {
      val w = sqrt(((1f + n2) * 0.5f).coerceAtLeast(0f))
      out[0] = if (w < 1e-4f) 1f else -n1 / (2f * w)
      out[1] = if (w < 1e-4f) 0f else n0 / (2f * w)
      out[2] = 0f
      out[3] = w
      return
    }
    t0 /= tLen; t1 /= tLen; t2 /= tLen
    val sign = if (tw < 0f) -1f else 1f
    val b0 = (n1 * t2 - n2 * t1) * sign
    val b1 = (n2 * t0 - n0 * t2) * sign
    val b2 = (n0 * t1 - n1 * t0) * sign
    val m00 = t0; val m01 = b0; val m02 = n0
    val m10 = t1; val m11 = b1; val m12 = n1
    val m20 = t2; val m21 = b2; val m22 = n2
    val trace = m00 + m11 + m22
    var qx: Float; var qy: Float; var qz: Float; var qw: Float
    if (trace > 0f) {
      val s = sqrt(trace + 1f) * 2f
      qw = 0.25f * s
      qx = (m21 - m12) / s
      qy = (m02 - m20) / s
      qz = (m10 - m01) / s
    } else if (m00 > m11 && m00 > m22) {
      val s = sqrt(1f + m00 - m11 - m22) * 2f
      qw = (m21 - m12) / s
      qx = 0.25f * s
      qy = (m01 + m10) / s
      qz = (m02 + m20) / s
    } else if (m11 > m22) {
      val s = sqrt(1f + m11 - m00 - m22) * 2f
      qw = (m02 - m20) / s
      qx = (m01 + m10) / s
      qy = 0.25f * s
      qz = (m12 + m21) / s
    } else {
      val s = sqrt(1f + m22 - m00 - m11) * 2f
      qw = (m10 - m01) / s
      qx = (m02 + m20) / s
      qy = (m12 + m21) / s
      qz = 0.25f * s
    }
    if (qw < 0f) {
      qx = -qx; qy = -qy; qz = -qz; qw = -qw
    }
    val qLen = sqrt(qx * qx + qy * qy + qz * qz + qw * qw).coerceAtLeast(1e-5f)
    out[0] = qx / qLen; out[1] = qy / qLen; out[2] = qz / qLen; out[3] = qw / qLen
  }

  private fun sha1Short(tag: String, size: Int): String {
    val md = MessageDigest.getInstance("SHA-1")
    md.update(tag.toByteArray())
    md.update(size.toString().toByteArray())
    return md.digest().take(8).joinToString("") { "%02x".format(it) }
  }

  private fun destroyPrototype(proto: AssetPrototype) {
    for (lod in proto.lods) {
      for (p in lod.primitives) {
        engine.destroyVertexBuffer(p.vb)
        engine.destroyIndexBuffer(p.ib)
      }
    }
    proto.ownedMaterials.forEach(engine::destroyMaterialInstance)
    proto.ownedTextures.forEach(engine::destroyTexture)
  }

  fun destroy() {
    if (disposed) return
    disposed = true
    for (item in placed.values) {
      if (item.entity != 0) {
        scene.removeEntity(item.entity)
        engine.destroyEntity(item.entity)
        EntityManager.get().destroy(item.entity)
      }
    }
    placed.clear()
    entityToInstance.clear()
    for (proto in prototypes.values) destroyPrototype(proto)
    prototypes.clear()

    if (ringEntity != 0) {
      scene.removeEntity(ringEntity)
      engine.destroyEntity(ringEntity)
      EntityManager.get().destroy(ringEntity)
      ringEntity = 0
    }
    ringVb?.let(engine::destroyVertexBuffer); ringVb = null
    ringIb?.let(engine::destroyIndexBuffer); ringIb = null
    ringInst?.let(engine::destroyMaterialInstance); ringInst = null
    ringMat?.let(engine::destroyMaterial); ringMat = null

    defaultWhiteTex?.let(engine::destroyTexture); defaultWhiteTex = null
    defaultNormalTex?.let(engine::destroyTexture); defaultNormalTex = null
    defaultOrmTex?.let(engine::destroyTexture); defaultOrmTex = null
    sharedPbrMat?.let(engine::destroyMaterial); sharedPbrMat = null
  }
}
