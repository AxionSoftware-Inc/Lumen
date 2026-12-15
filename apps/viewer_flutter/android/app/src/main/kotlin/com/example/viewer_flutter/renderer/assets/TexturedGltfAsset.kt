package com.example.viewer_flutter

import android.content.SharedPreferences
import android.graphics.Bitmap
import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Material
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.Gltfio
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
import java.io.InputStream
import java.nio.ByteBuffer
import java.util.Locale

/** Owns a self-contained GLB and its Filament resources on the render thread. */
internal class TexturedGltfAsset private constructor(
  private val engine: Engine,
  private val scene: Scene,
  private val materials: UbershaderProvider,
  private val assetLoader: AssetLoader,
  private val asset: FilamentAsset,
  private var resources: ResourceLoader?,
  private var source: ByteBuffer?,
  private val materialPreferences: SharedPreferences?,
  private val modelKey: String,
  private val isExterior: Boolean,
  private val originalFingerprint: String?,
  private val openMaterialAsset: ((String) -> InputStream)?,
  private val floorAnchors: Map<String, FloatArray>,
) {
  val bounds get() = asset.boundingBox
  val renderableEntities get() = asset.renderableEntities
  fun nameOf(entity: Int): String = asset.getName(entity).orEmpty()
  val isLoading get() = resources != null
  val progress get() = resources?.asyncGetLoadProgress() ?: 1f
  var hasAnimatedWater = false
    private set
  var waterPlane: VisualizationWaterPlane? = null
    private set
  private val waterEntities = mutableSetOf<Int>()
  private val detailedShadowCasters = mutableListOf<Int>()
  private val optics = VisualizationOptics(engine)
  private val materialLibrary = VisualizationMaterialLibrary(engine, optics, openMaterialAsset)
  private val autoFacade = VisualizationAutoFacade(engine)
  private val autoInterior = VisualizationAutoInterior(engine)
  private val interiorDetail = VisualizationInteriorDetail(engine)
  private val pbrCalibrator = VisualizationPbrCalibrator(engine)
  val interiorFixturePositions: List<FloatArray>
    get() = autoInterior.fixturePositions
  private var materialEditor: VisualizationMaterialEditor? = null
  var buildingExplorer: VisualizationBuildingExplorer? = null
    private set
  private var disposed = false

  /** Advances uploads on the render thread; image decoding runs asynchronously. */
  fun update() {
    val loader = resources ?: return
    loader.asyncUpdateLoad()
    if (loader.asyncGetLoadProgress() >= 1f) {
      loader.destroy()
      resources = null
      val layout = source?.let { bytes ->
        runCatching { VisualizationGlbMaterials.read(bytes, originalFingerprint) }.onFailure {
          Log.w("LumenSample", "Could not read GLB material slots", it)
        }.getOrNull()
      }
      asset.releaseSourceData()
      source = null
      // Transparent glazing should transmit daylight instead of behaving like
      // an opaque wall in the sun's shadow map. Keep masked foliage casting.
      val manager = engine.renderableManager
      var transparentCasters = 0
      var screenSpaceMaterials = 0
      var glazingPrimitives = 0
      var waterPrimitives = 0
      var scannedPrimitives = 0
      val officeExterior = isExterior && asset.boundingBox.halfExtent[1] >= 6f
      val shadowCasters = mutableSetOf<Int>()
      val importedNames = mutableMapOf<Int, List<String>>()
      val enhanced = mutableSetOf<Long>()
      asset.renderableEntities.forEach { entity ->
        val instance = manager.getInstance(entity)
        if (instance != 0 && manager.getPrimitiveCount(instance) > 0) {
          if (manager.isShadowCaster(instance)) shadowCasters.add(entity)
          val names = List(manager.getPrimitiveCount(instance)) {
            manager.getMaterialInstanceAt(instance, it).name.orEmpty()
          }
          val sourceSlots = layout?.primitives(asset.getName(entity).orEmpty(), names)
          if (layout != null) {
            importedNames[entity] = names
          }
          var glazingOnly = true
          var hasAnyGlazing = false
          val entityLower = asset.getName(entity).orEmpty().lowercase(Locale.ROOT)
          for (index in 0 until manager.getPrimitiveCount(instance)) {
            val imported = manager.getMaterialInstanceAt(instance, index)
            var material = imported.material
            val name = names[index]
            val lowerName = name.lowercase(Locale.ROOT)
            val source = sourceSlots?.getOrNull(index)?.let { layout?.description(it.material) }
              ?: layout?.description(name)
            val surface = OpticalSurface.fromMaterialName(name)
            val hasTangents = VertexBuffer.VertexAttribute.TANGENTS in manager.getEnabledAttributesAt(instance, index)
            var scanned = false
            if (surface == null && hasTangents && source?.canReplaceSurface == true && !source.explicitMetallic) {
              ViewportMaterial.forUntexturedSurface(name)?.let { preset ->
                materialLibrary.instance(preset, MaterialFinish())?.let { replacement ->
                  manager.setMaterialInstanceAt(instance, index, replacement)
                  material = replacement.material
                  scanned = true
                  scannedPrimitives++
                }
              }
            }
            if (!scanned && surface == null && source?.mirrorLike == true && source.canTuneFinish &&
              material.hasParameter("roughnessFactor")
            ) {
              val label = name.trim().lowercase(Locale.ROOT)
              finishRoughness[label]?.let {
                imported.setParameter("roughnessFactor", it)
                enhanced.add(imported.nativeObject)
              }
            }
            // Keep authored glTF transmission, including its texture maps and volume, for glazing.
            if (surface != null && source?.masked != true && source?.unlit != true &&
              material.blendingMode != Material.BlendingMode.MASKED &&
              (surface == OpticalSurface.WATER || !((source?.transmission) ?: (material.refractionMode != Material.RefractionMode.NONE))) &&
              hasTangents
            ) {
              optics.instance(surface, officeInterior = officeExterior)?.let { replacement ->
                manager.setMaterialInstanceAt(instance, index, replacement)
                material = replacement.material
                if (surface == OpticalSurface.WATER) waterPrimitives++ else glazingPrimitives++
              }
            }
            if (material.reflectionMode == Material.ReflectionMode.SCREEN_SPACE) screenSpaceMaterials++
            val isSheerCurtain = !isExterior &&
              (source?.transparent == true || material.blendingMode != Material.BlendingMode.OPAQUE) &&
              (lowerName.contains("curtain") || lowerName.contains("tulle") ||
                lowerName.contains("sheer") || lowerName.contains("parda") || lowerName.contains("voile"))
            val isGlazing = surface == OpticalSurface.GLASS || surface == OpticalSurface.FROSTED_GLASS ||
              surface == OpticalSurface.TINTED_GLASS || isSheerCurtain ||
              lowerName.contains("glass") || lowerName.contains("glazing") ||
              lowerName.contains("window") || lowerName.contains("oyna")
            if (isGlazing) {
              hasAnyGlazing = true
            } else {
              glazingOnly = false
            }
          }
          // Transparent glazing (and multi-primitive interior windows containing glass) should let sunlight
          // stream into the room instead of acting as a solid black shadow wall.
          val passWindowLight = !isExterior && hasAnyGlazing &&
            (entityLower.contains("window") || entityLower.contains("oyna") || entityLower.contains("glaz"))
          if (glazingOnly || passWindowLight) {
            if (manager.isShadowCaster(instance)) {
              manager.setCastShadows(instance, false)
              transparentCasters++
            }
          } else {
            val aabb = manager.getAxisAlignedBoundingBox(instance, Box())
            val maxExtent = maxOf(aabb.halfExtent[0], aabb.halfExtent[1], aabb.halfExtent[2])
            val castShadow = isExterior || maxExtent >= 0.05f
            val isSmallBatched = entityLower.startsWith("batched_small_")
            if (!isExterior && castShadow && (isSmallBatched || maxExtent < 0.76f)) {
              detailedShadowCasters.add(entity)
            }
            manager.setCastShadows(instance, castShadow)
            manager.setReceiveShadows(instance, true)
          }
        }
      }
      autoFacade.applyIfExterior(asset, layout, isExterior)
      enhanced += autoInterior.applyIfInterior(asset, layout, isExterior)
      val detailed = interiorDetail.applyIfInterior(asset, layout, isExterior)
      enhanced += detailed
      if (!isExterior) {
        enhanced += pbrCalibrator.calibrate(asset, layout, skipRoughnessMapFor = detailed)
      }
      if (layout != null) {
        materialEditor = VisualizationMaterialEditor(
          engine, asset, layout, materialLibrary, materialPreferences, modelKey, shadowCasters, importedNames, enhanced,
        )
      }
      refreshAnimatedWater()
      Log.i("LumenSample", "Mapped optical primitives: glass=$glazingPrimitives water=$waterPrimitives")
      Log.i("LumenSample", "Mapped untextured architectural surfaces: $scannedPrimitives")
      Log.i("LumenSample", "Disabled opaque shadows for $transparentCasters transparent renderables; screen-space materials: $screenSpaceMaterials")
      scene.addEntities(asset.entities)
      val explorer = VisualizationBuildingExplorer(engine, asset, floorAnchors)
      if (explorer.floorCount >= 2) {
        buildingExplorer = explorer
        Log.i("LumenSample", "Building explorer ready: ${explorer.floorCount} floors")
      }
    }
  }

  fun createInteriorNavigator(anchorX: Double, eyeY: Double, anchorZ: Double): VisualizationInteriorNavigator {
    val b = asset.boundingBox
    return VisualizationInteriorNavigator(engine, asset, b.center, b.halfExtent, anchorX, eyeY, anchorZ)
  }

  fun selectMaterial(entity: Int, origin: FloatArray, direction: FloatArray, depth: Float): Map<String, Any>? =
    materialEditor?.select(entity, origin, direction, depth)

  fun setBuildingLighting(params: FloatArray) {
    optics.setBuildingLighting(params)
    autoFacade.setBuildingLighting(params)
  }

  fun applyMaterial(id: Int, preset: String?, finish: MaterialFinish?): Map<String, Any>? =
    materialEditor?.apply(id, preset, finish)?.also { if (finish == null) refreshAnimatedWater() }

  fun setPlanarReflection(texture: Texture?) = optics.setPlanarReflection(texture, waterPlane?.height ?: 0f)

  fun setExportTime(seconds: Float?) = optics.setExportTime(seconds)

  fun setCityShoreline(bitmap: Bitmap) {
    val plane = waterPlane ?: return
    // The shipped mask is baked against the original city.glb terrain.
    if (kotlin.math.abs(plane.minX - 43.537f) < .05f &&
      kotlin.math.abs(plane.maxX - 562.657f) < .05f &&
      kotlin.math.abs(plane.minZ + 566.229f) < .05f &&
      kotlin.math.abs(plane.maxZ - 318.577f) < .05f &&
      kotlin.math.abs(plane.height + 7.288f) < .05f
    ) optics.setShoreline(bitmap, plane)
  }

  private fun refreshAnimatedWater() {
    val manager = engine.renderableManager
    for (entity in waterEntities) {
      manager.setLayerMask(manager.getInstance(entity), 1 or WATER_LAYER, 1)
    }
    waterEntities.clear()
    hasAnimatedWater = false
    waterPlane = null
    for (entity in asset.renderableEntities) {
      val instance = manager.getInstance(entity)
      if (instance == 0) continue
      val primitives = 0 until manager.getPrimitiveCount(instance)
      val water = primitives.count { manager.getMaterialInstanceAt(instance, it).material.name == "LumenWater" }
      if (water == 0) continue
      hasAnimatedWater = true
      if (isExterior && water == primitives.count()) {
        waterEntities.add(entity)
        manager.setLayerMask(instance, 1 or WATER_LAYER, WATER_LAYER)
        val plane = horizontalWaterPlane(entity, manager.getAxisAlignedBoundingBox(instance, Box()))
        if (plane != null && plane.area > (waterPlane?.area ?: 0f)) waterPlane = plane
      }
    }
  }

  private fun horizontalWaterPlane(entity: Int, box: Box): VisualizationWaterPlane? {
    val transforms = engine.transformManager
    val instance = transforms.getInstance(entity)
    if (instance == 0) return null
    val matrix = transforms.getWorldTransform(instance, FloatArray(16))
    val center = box.center
    val extents = box.halfExtent
    val world = FloatArray(3) { i ->
      matrix[i] * center[0] + matrix[i + 4] * center[1] + matrix[i + 8] * center[2] + matrix[i + 12]
    }
    val half = FloatArray(3) { i ->
      kotlin.math.abs(matrix[i]) * extents[0] + kotlin.math.abs(matrix[i + 4]) * extents[1] +
        kotlin.math.abs(matrix[i + 8]) * extents[2]
    }
    if (half[1] > minOf(half[0], half[2]) * .03f || minOf(half[0], half[2]) < .1f) return null
    return VisualizationWaterPlane(
      world[1] + half[1], world[0] - half[0], world[0] + half[0], world[2] - half[2], world[2] + half[2],
    )
  }

  fun setDetailedShadows(enabled: Boolean) {
    if (disposed || detailedShadowCasters.isEmpty()) return
    val manager = engine.renderableManager
    for (entity in detailedShadowCasters) {
      val instance = manager.getInstance(entity)
      if (instance != 0) manager.setCastShadows(instance, enabled)
    }
  }

  fun destroy() {
    if (disposed) return
    disposed = true
    resources?.let { it.asyncCancelLoad(); it.destroy() }
    resources = null
    source = null
    scene.removeEntities(asset.entities)
    assetLoader.destroyAsset(asset)
    materialEditor?.destroy()
    autoFacade.destroy()
    autoInterior.destroy()
    interiorDetail.destroy()
    pbrCalibrator.destroy()
    materialLibrary.destroy()
    optics.destroy()
    assetLoader.destroy()
    materials.destroyMaterials()
    materials.destroy()
  }

  companion object {
    private val finishRoughness = mapOf(
      "concrete" to .77f, "paving" to .70f, "black pave" to .76f, "street" to .84f,
      "sand" to .88f, "grass" to .87f, "grasss" to .87f, "light grey" to .62f,
      "bldgs" to .62f, "stainless steel" to .25f,
    )
    /** The input must be a direct buffer containing a complete, embedded GLB. */
    fun load(
      engine: Engine,
      scene: Scene,
      bytes: ByteBuffer,
      materialPreferences: SharedPreferences? = null,
      modelKey: String = "",
      isExterior: Boolean = false,
      openMaterialAsset: ((String) -> InputStream)? = null,
    ): TexturedGltfAsset {
      require(bytes.isDirect) { "GLB input must be a direct ByteBuffer" }
      Gltfio.init()
      val materials = UbershaderProvider(engine)
      val loader = AssetLoader(engine, materials, EntityManager.get())
      var asset: FilamentAsset? = null
      var resources: ResourceLoader? = null
      try {
        val origFingerprint = runCatching { VisualizationGlbMaterials.readFingerprint(bytes) }.getOrNull()
        val floorAnchors = mutableMapOf<String, FloatArray>()
        val slicedBytes = if (isExterior && !modelKey.contains("city", ignoreCase = true)) {
          runCatching {
            VisualizationFloorSlicer.sliceIntoFloorsIfNeeded(bytes, targetFloors = 8, outFloorAnchors = floorAnchors)
          }.getOrElse { error ->
            Log.w("LumenSample", "Floor slicing skipped", error)
            bytes
          }
        } else {
          bytes
        }
        val batchedBytes = runCatching {
          VisualizationGlbBatcher.mergeByMaterialIfBeneficial(slicedBytes)
        }.getOrElse { error ->
          Log.w("LumenSample", "GLB static batching skipped", error)
          slicedBytes
        }
        val finalBytes = if (batchedBytes !== slicedBytes) {
          batchedBytes
        } else {
          runCatching {
            VisualizationTransmissionSanitizer.sanitize(batchedBytes)
          }.getOrElse { error ->
            Log.w("LumenSample", "Transmission optimization skipped", error)
            batchedBytes
          }
        }
        asset = loader.createAsset(finalBytes)
          ?: throw IllegalArgumentException("Could not parse GLB asset")
        require(asset.resourceUris.isEmpty()) { "External glTF resources are not supported" }
        resources = ResourceLoader(engine)
        check(resources.asyncBeginLoad(asset)) { "Could not begin loading GLB resources" }
        return TexturedGltfAsset(
          engine, scene, materials, loader, asset, resources, finalBytes,
          materialPreferences, modelKey, isExterior, origFingerprint, openMaterialAsset, floorAnchors,
        )
      } catch (error: Throwable) {
        resources?.destroy()
        asset?.let { loader.destroyAsset(it) }
        loader.destroy()
        materials.destroyMaterials()
        materials.destroy()
        throw error
      }
    }
  }
}
