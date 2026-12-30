package com.example.viewer_flutter.renderer.geometry

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.util.Log
import com.example.viewer_flutter.renderer.contracts.BoundSlot
import com.example.viewer_flutter.renderer.contracts.ShadowCacheAssetSource
import com.example.viewer_flutter.renderer.contracts.VisualizationWaterPlane
import com.example.viewer_flutter.renderer.environment.WaterPlaneDetector
import com.example.viewer_flutter.renderer.materials.RoomReflectance
import com.example.viewer_flutter.renderer.materials.ClayMaterialOverride
import com.example.viewer_flutter.renderer.materials.MaterialFinish
import com.example.viewer_flutter.renderer.materials.OpticalSurface
import com.example.viewer_flutter.renderer.materials.ViewportMaterial
import com.example.viewer_flutter.renderer.materials.VisualizationAutoFacade
import com.example.viewer_flutter.renderer.materials.VisualizationAutoInterior
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.example.viewer_flutter.renderer.materials.VisualizationMaterialEditor
import com.example.viewer_flutter.renderer.materials.VisualizationMaterialLibrary
import com.example.viewer_flutter.renderer.materials.VisualizationOptics
import com.example.viewer_flutter.renderer.materials.VisualizationTransmissionSanitizer
import com.example.viewer_flutter.renderer.materials.enhancement.VisualizationMaterialEnhancementLibrary
import com.example.viewer_flutter.renderer.optimizer.GlbCompressedTexturePipeline
import com.example.viewer_flutter.renderer.optimizer.GlbDrawCallConsolidator
import com.example.viewer_flutter.renderer.shadows.ShadowCasterLodPolicy
import com.example.viewer_flutter.renderer.shadows.ShadowProxyController
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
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
  private val appContext: Context?,
  private val shellTexBindings: List<BoundSlot>,
  private val streamingChunks: List<com.example.viewer_flutter.renderer.contracts.FloorChunkMetadata>,
  private val hlodSectors: List<com.example.viewer_flutter.renderer.contracts.HlodSectorMetadata>,
  private val onStreamingChunkReady: (() -> Unit)?,
) : ShadowCacheAssetSource {
  val roomReflectance = if (isExterior) null else RoomReflectance()
  val bounds get() = asset.boundingBox
  override val renderableEntities get() = asset.renderableEntities
  override val filamentAsset get() = asset
  var materialsLayout: VisualizationGlbMaterials? = null
    private set
  override fun nameOf(entity: Int): String = asset.getName(entity).orEmpty()
  val isLoading get() = resources != null
  val progress get() = resources?.asyncGetLoadProgress() ?: 1f
  var hasAnimatedWater = false
    private set
  var waterPlane: VisualizationWaterPlane? = null
    private set
  private val waterEntities = mutableSetOf<Int>()
  private val lightPassthroughEntities = mutableSetOf<Int>()
  private val exteriorShellEntities = mutableSetOf<Int>()
  var interiorStructuralBounds: Box? = null
    private set
  fun isLightPassthroughEntity(entity: Int): Boolean = entity in lightPassthroughEntities
  fun isExteriorShellEntity(entity: Int): Boolean = entity in exteriorShellEntities
  private val optics = VisualizationOptics(engine)
  private val materialLibrary = VisualizationMaterialLibrary(engine, optics, openMaterialAsset, materialPreferences)
  private val autoFacade = VisualizationAutoFacade(engine)
  private val autoInterior = VisualizationAutoInterior(engine)
  private val materialEnhancement = VisualizationMaterialEnhancementLibrary(engine)
  private val clayOverride = ClayMaterialOverride(engine)
  val interiorFixturePositions: List<FloatArray>
    get() = autoInterior.fixturePositions
  private var materialEditor: VisualizationMaterialEditor? = null
  fun giPrimitives(entity: Int) = materialEditor?.giPrimitives(entity)
  fun giPreset(id: Int) = materialEditor?.giPreset(id)
  fun isClaySurface(entity: Int, index: Int) = clayOverride.isClaySurface(entity, index)
  var buildingExplorer: VisualizationBuildingExplorer? = null
    private set
  var streamingController: InteriorStreamingController? = null
    private set
  var hlodController: ExteriorHlodStreamingController? = null
    private set
  private val sharedTexPool = GlbCompressedTexturePipeline.SharedTexturePool(engine)
  private var shellBoundTextures: GlbCompressedTexturePipeline.BoundTextures? = null
  private val shadowProxy = ShadowProxyController(engine, scene)
  private val baseRootTransform = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
  private var baseRootCaptured = false
  private var userTransformOffset = floatArrayOf(0f, 0f, 0f, 0f) // tx, ty, tz, rotYDeg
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
      materialsLayout = layout
      if (appContext != null && shellTexBindings.isNotEmpty()) {
        shellBoundTextures = GlbCompressedTexturePipeline.bindCompressedTexturesPooled(
          context = appContext,
          engine = engine,
          asset = asset,
          layout = layout,
          bindings = shellTexBindings,
          sharedPool = sharedTexPool,
        )
      }
      asset.releaseSourceData()
      source = null
      val manager = engine.renderableManager
      var transparentCasters = 0
      var screenSpaceMaterials = 0
      var glazingPrimitives = 0
      var waterPrimitives = 0
      var scannedPrimitives = 0
      var majorCasters = 0
      var minorCasters = 0
      val casterWorld = FloatArray(16)
      val casterBox = Box()
      val interiorEnvelope = if (!isExterior) {
        InteriorRoomBoundsAnalyzer.computeRoomBounds(engine, this, asset.boundingBox).structuralBounds.also {
          interiorStructuralBounds = it
        }
      } else {
        null
      }
      val officeExterior = isExterior && asset.boundingBox.halfExtent[1] >= 12f &&
        (streamingChunks.isEmpty() || asset.boundingBox.halfExtent[1] >= 40f)
      val shadowCasters = mutableSetOf<Int>()
      val importedNames = mutableMapOf<Int, List<String>>()
      val enhanced = mutableSetOf<Long>()
      asset.renderableEntities.forEach { entity ->
        val instance = manager.getInstance(entity)
        if (instance != 0 && manager.getPrimitiveCount(instance) > 0) {
          val names = List(manager.getPrimitiveCount(instance)) {
            manager.getMaterialInstanceAt(instance, it).name.orEmpty()
          }
          val sourceSlots = layout?.primitives(asset.getName(entity).orEmpty(), names)
          if (layout != null) {
            importedNames[entity] = names
          }
          val transform = if (roomReflectance != null && sourceSlots != null) {
            val tm = engine.transformManager
            val handle = tm.getInstance(entity)
            if (handle != 0) FloatArray(16).also { tm.getWorldTransform(handle, it) } else null
          } else null
          var glazingOnly = true
          var hasAnyGlazing = false
          var glazingPrimCount = 0
          val entityLower = asset.getName(entity).orEmpty().lowercase(Locale.ROOT)
          val primCount = manager.getPrimitiveCount(instance)
          for (index in 0 until primCount) {
            val imported = manager.getMaterialInstanceAt(instance, index)
            var material = imported.material
            val name = names[index]
            val lowerName = name.lowercase(Locale.ROOT)
            val source = sourceSlots?.getOrNull(index)?.let { layout?.description(it.material) }
              ?: layout?.description(name)
            val surface = OpticalSurface.fromMaterialName(name)
            val res = upgradePrimitiveSurface(instance, index, imported, name, source, surface, officeExterior)
            material = res.first
            if (res.second == 1) scannedPrimitives++
            else if (res.second == 2) waterPrimitives++
            else if (res.second == 3) glazingPrimitives++
            if (res.third) enhanced.add(imported.nativeObject)
            if (material.reflectionMode == Material.ReflectionMode.SCREEN_SPACE) screenSpaceMaterials++
            val isSheerCurtain = !isExterior &&
              (source?.transparent == true || material.blendingMode != Material.BlendingMode.OPAQUE) &&
              (lowerName.contains("curtain") || lowerName.contains("tulle") ||
                lowerName.contains("sheer") || lowerName.contains("parda") || lowerName.contains("voile"))
            val isGlazing = surface == OpticalSurface.GLASS || surface == OpticalSurface.FROSTED_GLASS ||
              surface == OpticalSurface.TINTED_GLASS || isSheerCurtain || isGlazingMaterialName(lowerName)
            if (isGlazing) {
              hasAnyGlazing = true
              glazingPrimCount++
            } else {
              glazingOnly = false
              if (transform != null && source != null && layout != null) {
                sourceSlots?.getOrNull(index)?.let { primitive ->
                  roomReflectance?.sample(layout, primitive, source, transform)
                }
              }
            }
          }
          // Transparent glazing (and multi-primitive interior windows, patio doors, or sheer
          // curtains containing glazing) should let daylight stream into the room instead of acting
          // as a solid black shadow blocker in any imported scene.
          val openingName = entityLower.contains("window") || entityLower.contains("oyna") ||
            entityLower.contains("glaz") || entityLower.contains("vitraj") ||
            entityLower.contains("okno") || entityLower.contains("fenetr") ||
            entityLower.contains("door") || entityLower.contains("eshik") ||
            entityLower.contains("balcon") || entityLower.contains("patio") ||
            entityLower.contains("rama") || entityLower.contains("sash") ||
            entityLower.contains("mullion") || entityLower.contains("curtain") ||
            entityLower.contains("parda") || entityLower.contains("tulle") || entityLower.contains("sheer")
          val nonOpeningFurniture = isNonOpeningFurnitureEntity(entityLower)
          val mostlyGlazing = primCount > 0 && glazingPrimCount * 2 >= primCount
          val passWindowLight = !isExterior && hasAnyGlazing && !nonOpeningFurniture &&
            (openingName || mostlyGlazing)
          val entityTriCount = sourceSlots?.sumOf {
            (it.indices?.count ?: it.positions?.count ?: 0) / if (it.mode == 4) 3 else 1
          } ?: Int.MAX_VALUE
          val shadowDecision = ShadowCasterLodPolicy.applyToRenderable(
            engine = engine,
            entity = entity,
            instance = instance,
            isExterior = isExterior,
            glazingOnly = glazingOnly,
            passWindowLight = passWindowLight,
            minorCutoff = if (isExterior) 0.22f else 0.05f,
            exteriorMinorCutoff = 0.22f,
            scratchBox = casterBox,
            scratchWorld = casterWorld,
            interiorEnvelope = interiorEnvelope,
            backdropMargin = 28.0f,
            triCount = entityTriCount,
          )
          // Record shadowCasters and lightPassthroughEntities AFTER LOD/window-glazing/shell policy
          // so GI sun blockers, window spot blockers, and material edits agree cleanly.
          if (shadowDecision.isExteriorShell) exteriorShellEntities.add(entity)
          if (glazingOnly || passWindowLight || shadowDecision.transparentSkipped) {
            lightPassthroughEntities.add(entity)
          }
          if (manager.isShadowCaster(instance)) shadowCasters.add(entity)
          if (shadowDecision.transparentSkipped) transparentCasters++
          if (shadowDecision.majorCaster) majorCasters++
          if (shadowDecision.minorCaster) minorCasters++
        }
      }
      Log.i("LumenSample", "ShadowCasterLod major=$majorCasters minor=$minorCasters")
      val hasAuthoredArchitecture = streamingChunks.isNotEmpty() ||
        asset.renderableEntities.any { nameOf(it).startsWith("Floor_", ignoreCase = true) }
      autoFacade.applyIfExterior(asset, layout, isExterior, skipForAuthoredArchitecture = hasAuthoredArchitecture)
      enhanced += autoInterior.applyIfInterior(asset, layout, isExterior)
      enhanced += materialEnhancement.enhance(asset, layout, isExterior)
      if (layout != null) {
        materialEditor = VisualizationMaterialEditor(
          engine = engine,
          asset = asset,
          layout = layout,
          library = materialLibrary,
          preferences = materialPreferences,
          modelKey = modelKey,
          shadowCasters = shadowCasters,
          importedNames = importedNames,
          enhanced = enhanced,
          isEntityVisible = { entity ->
            val floor = buildingExplorer?.floorForEntity(entity)
            val selected = buildingExplorer?.selectedFloorIndex
            floor == null || selected == null || floor <= selected
          },
        )
      }
      refreshAnimatedWater()
      Log.i("LumenSample", "Mapped optical primitives: glass=$glazingPrimitives water=$waterPrimitives")
      Log.i("LumenSample", "Mapped untextured architectural surfaces: $scannedPrimitives")
      Log.i("LumenSample", "Disabled opaque shadows for $transparentCasters transparent renderables; screen-space materials: $screenSpaceMaterials")
      scene.addEntities(asset.entities)
      // Remove raw glTF KHR_lights_punctual entities from direct Filament scene control because
      // InteriorArtificialLightSystem calibrates imported lights to Lumen's physical exposure,
      // categories, time-of-day mood, and budgeted shadow casters.
      val rawLightEntities = asset.lightEntities
      if (rawLightEntities.isNotEmpty()) {
        scene.removeEntities(rawLightEntities)
        Log.i("LumenSample", "Delegated ${rawLightEntities.size} raw glTF light entity(ies) to Lumen light rig")
      }
      val explorer = VisualizationBuildingExplorer(engine, asset, floorAnchors, streamingChunks, shadowProxy::setVisible)
      if (explorer.floorCount >= 2) {
        buildingExplorer = explorer
        Log.i("LumenSample", "Building explorer ready: ${explorer.floorCount} floors")
      }
      // Rigid-body animations automatically drive transform-parented shadow proxies; only skip skinned meshes.
      if (layout != null && asset.instance.skinCount == 0) {
        shadowProxy.start(
          layout, asset.renderableEntities, importedNames, ::nameOf, isExterior,
          isVisible = { entity ->
            val floor = buildingExplorer?.floorForEntity(entity)
            val selected = buildingExplorer?.selectedFloorIndex
            floor == null || selected == null || floor <= selected
          },
          onReady = { onStreamingChunkReady?.invoke() },
        )
      }
      if (appContext != null && streamingChunks.isNotEmpty()) {
        streamingController = InteriorStreamingController(
          context = appContext,
          engine = engine,
          scene = scene,
          chunks = streamingChunks,
          buildingBounds = asset.boundingBox,
          sharedMaterials = materials,
          sharedTexPool = sharedTexPool,
          onApplyChunkMaterials = { chunkAsset, chunkLayout ->
            upgradeSurfaceAndOptics(chunkAsset, chunkLayout, officeExterior = false)
            materialEditor?.registerAsset(chunkAsset, applySaved = true)
          },
          onChunkEvicted = { chunkAsset ->
            materialEditor?.unregisterAsset(chunkAsset)
          },
          onChunkReady = { onStreamingChunkReady?.invoke() },
        )
        Log.i("LumenSample", "Interior streaming ready: ${streamingChunks.size} on-demand floor chunks")
      }
      if (appContext != null && hlodSectors.isNotEmpty()) {
        hlodController = ExteriorHlodStreamingController(
          context = appContext,
          engine = engine,
          scene = scene,
          shellAsset = asset,
          sectors = hlodSectors,
          buildingBounds = asset.boundingBox,
          sharedMaterials = materials,
          sharedTexPool = sharedTexPool,
          onApplySectorMaterials = { sectorAsset, sectorLayout ->
            upgradeSurfaceAndOptics(sectorAsset, sectorLayout, officeExterior)
          },
          onSectorReady = { onStreamingChunkReady?.invoke() },
        )
      }
      captureBaseRootIfNeeded()
      if (userTransformOffset.any { it != 0f }) {
        applyUserTransformInternal()
      }
      materialLibrary.prewarmBundledBitmapsAsync()
    }
  }

  private fun upgradeSurfaceAndOptics(
    targetAsset: FilamentAsset,
    targetLayout: VisualizationGlbMaterials?,
    officeExterior: Boolean,
  ) {
    val manager = engine.renderableManager
    for (entity in targetAsset.renderableEntities) {
      val instance = manager.getInstance(entity)
      if (instance == 0 || manager.getPrimitiveCount(instance) <= 0) continue
      val names = List(manager.getPrimitiveCount(instance)) {
        manager.getMaterialInstanceAt(instance, it).name.orEmpty()
      }
      val sourceSlots = targetLayout?.primitives(targetAsset.getName(entity).orEmpty(), names)
      for (index in 0 until manager.getPrimitiveCount(instance)) {
        val imported = manager.getMaterialInstanceAt(instance, index)
        val name = names[index]
        val source = sourceSlots?.getOrNull(index)?.let { targetLayout?.description(it.material) }
          ?: targetLayout?.description(name)
        val surface = OpticalSurface.fromMaterialName(name)
        upgradePrimitiveSurface(instance, index, imported, name, source, surface, officeExterior)
      }
    }
  }

  /** Returns `(finalMaterial, upgradeKind[0=none,1=scanned,2=water,3=glass], tunedRoughness)`. */
  private fun upgradePrimitiveSurface(
    instance: Int,
    index: Int,
    imported: MaterialInstance,
    name: String,
    source: VisualizationGlbMaterials.Description?,
    surface: OpticalSurface?,
    officeExterior: Boolean,
  ): Triple<Material, Int, Boolean> {
    val manager = engine.renderableManager
    var material = imported.material
    val hasTangents = VertexBuffer.VertexAttribute.TANGENTS in manager.getEnabledAttributesAt(instance, index)
    if (surface == null && hasTangents && source?.canReplaceSurface == true && !source.explicitMetallic) {
      ViewportMaterial.forUntexturedSurface(name)?.let { preset ->
        materialLibrary.instance(preset, MaterialFinish())?.let { replacement ->
          manager.setMaterialInstanceAt(instance, index, replacement)
          return Triple(replacement.material, 1, false)
        }
      }
    }
    var tuned = false
    if (surface == null && source?.mirrorLike == true && source.canTuneFinish &&
      material.hasParameter("roughnessFactor")
    ) {
      val label = name.trim().lowercase(Locale.ROOT)
      finishRoughness[label]?.let {
        imported.setParameter("roughnessFactor", it)
        tuned = true
      }
    }
    if (surface != null && source?.masked != true && source?.unlit != true &&
      material.blendingMode != Material.BlendingMode.MASKED &&
      (surface == OpticalSurface.WATER || !((source?.transmission) ?: (material.refractionMode != Material.RefractionMode.NONE))) &&
      hasTangents
    ) {
      optics.instance(surface, officeInterior = officeExterior)?.let { replacement ->
        manager.setMaterialInstanceAt(instance, index, replacement)
        val kind = if (surface == OpticalSurface.WATER) 2 else 3
        return Triple(replacement.material, kind, tuned)
      }
    }
    return Triple(material, 0, tuned)
  }

  fun createInteriorNavigator(
    anchorX: Double,
    eyeY: Double,
    anchorZ: Double,
    roomBounds: Box? = null,
    isExterior: Boolean = false,
    explicitFloorY: Double? = null,
  ): VisualizationInteriorNavigator {
    val b = roomBounds ?: asset.boundingBox
    return VisualizationInteriorNavigator(
      engine = engine,
      asset = asset,
      sceneCenter = b.center,
      sceneHalf = b.halfExtent,
      anchorX = anchorX,
      eyeY = eyeY,
      anchorZ = anchorZ,
      isExterior = isExterior,
      sceneFloorY = explicitFloorY ?: (b.center[1] - b.halfExtent[1]).toDouble(),
    )
  }

  fun selectMaterialAtRay(
    origin: FloatArray,
    direction: FloatArray,
    updateSelection: Boolean = true,
  ): Map<String, Any>? = materialEditor?.selectAtRay(origin, direction, updateSelection)

  fun selectMaterialAtRayAsync(
    origin: FloatArray,
    direction: FloatArray,
    updateSelection: Boolean,
    handler: android.os.Handler,
    isStale: () -> Boolean,
    onResolved: (Map<String, Any>?) -> Unit,
  ) {
    val editor = materialEditor
    if (editor == null) {
      onResolved(null)
      return
    }
    editor.selectAtRayAsync(origin, direction, updateSelection, handler, isStale, onResolved)
  }

  fun selectMaterial(
    entity: Int,
    origin: FloatArray,
    direction: FloatArray,
    depth: Float,
    updateSelection: Boolean = true,
  ): Map<String, Any>? {
    val resolvedEntity = shadowProxy.sourceForProxy(entity) ?: entity
    return materialEditor?.select(resolvedEntity, origin, direction, depth, updateSelection)
  }

  fun setMaterialMode(enabled: Boolean) {
    materialEditor?.setMaterialMode(enabled)
  }

  fun setLampIntensity(scale: Float) = autoInterior.setLampIntensity(scale)

  fun setBuildingLighting(params: FloatArray) {
    optics.setBuildingLighting(params)
    autoFacade.setBuildingLighting(params)
  }

  fun setMotionTier(motion: Boolean) {
    optics.setMotionTier(motion)
    autoFacade.setMotionTier(motion)
  }

  fun applyMaterial(id: Int, preset: String?, finish: MaterialFinish?): Map<String, Any>? {
    if (finish != null) {
      return materialEditor?.apply(id, preset, finish)
    }
    shadowProxy.beforeMaterialChange()
    return try {
      materialEditor?.apply(id, preset, finish)?.also { refreshAnimatedWater() }
    } finally {
      shadowProxy.afterMaterialChange()
    }
  }

  fun previewMaterial(id: Int, preset: String): Map<String, Any>? =
    materialEditor?.preview(id, preset)

  fun cancelMaterialPreview() {
    materialEditor?.cancelPreview()
  }

  fun stepMaterialPreview(frameTimeNanos: Long): Boolean =
    materialEditor?.stepPreview(frameTimeNanos) == true

  fun createCustomMaterial(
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
  ): Map<String, Any>? = materialEditor?.createCustomMaterial(
    name, swatch, metallic, roughness, reflectance, clearCoat, emission,
    pattern, profile, variation, wear, dirt,
  )

  fun setPlanarReflection(texture: Texture?) = optics.setPlanarReflection(texture, waterPlane?.height ?: 0f)

  fun setExportTime(seconds: Float?) = optics.setExportTime(seconds)

  fun setWind(wind: com.example.viewer_flutter.renderer.environment.WindController.Snapshot) =
    optics.setWind(
      dirX = wind.dirX,
      dirZ = wind.dirZ,
      strength = wind.effectiveStrength,
      phase = wind.phase,
      offsetX = wind.waterOffsetX,
      offsetZ = wind.waterOffsetZ,
      gust = wind.gustEnvelope,
    )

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
    val result = WaterPlaneDetector.refresh(engine, asset, isExterior, waterEntities)
    hasAnimatedWater = result.hasAnimatedWater
    waterPlane = result.waterPlane
  }

  private fun captureBaseRootIfNeeded() {
    if (baseRootCaptured) return
    val tm = engine.transformManager
    val ti = tm.getInstance(asset.root)
    if (ti != 0) {
      tm.getTransform(ti, baseRootTransform)
    }
    baseRootCaptured = true
  }

  /** Repositions and rotates the entire model around its own XZ center. */
  fun setUserTransform(tx: Float, ty: Float, tz: Float, rotYDeg: Float) {
    userTransformOffset[0] = tx
    userTransformOffset[1] = ty
    userTransformOffset[2] = tz
    userTransformOffset[3] = rotYDeg
    if (!disposed && resources == null) {
      applyUserTransformInternal()
    }
  }

  fun getUserTransform(): FloatArray = userTransformOffset.copyOf()

  private fun applyUserTransformInternal() {
    captureBaseRootIfNeeded()
    val tx = userTransformOffset[0]
    val ty = userTransformOffset[1]
    val tz = userTransformOffset[2]
    val rotRad = Math.toRadians(userTransformOffset[3].toDouble())
    val c = kotlin.math.cos(rotRad).toFloat()
    val s = kotlin.math.sin(rotRad).toFloat()
    val pivotX = asset.boundingBox.center[0]
    val pivotZ = asset.boundingBox.center[2]
    // M = T(pivotX + tx, ty, pivotZ + tz) * R_y(rotRad) * T(-pivotX, 0, -pivotZ)
    val dx = pivotX + tx - (c * pivotX + s * pivotZ)
    val dz = pivotZ + tz - (-s * pivotX + c * pivotZ)
    val delta = floatArrayOf(
      c, 0f, -s, 0f,
      0f, 1f, 0f, 0f,
      s, 0f, c, 0f,
      dx, ty, dz, 1f,
    )
    val out = FloatArray(16)
    for (col in 0..3) {
      val c4 = col * 4
      val b0 = baseRootTransform[c4]; val b1 = baseRootTransform[c4 + 1]
      val b2 = baseRootTransform[c4 + 2]; val b3 = baseRootTransform[c4 + 3]
      out[c4] = delta[0] * b0 + delta[4] * b1 + delta[8] * b2 + delta[12] * b3
      out[c4 + 1] = delta[1] * b0 + delta[5] * b1 + delta[9] * b2 + delta[13] * b3
      out[c4 + 2] = delta[2] * b0 + delta[6] * b1 + delta[10] * b2 + delta[14] * b3
      out[c4 + 3] = delta[3] * b0 + delta[7] * b1 + delta[11] * b2 + delta[15] * b3
    }
    val tm = engine.transformManager
    var ti = tm.getInstance(asset.root)
    if (ti == 0) {
      tm.create(asset.root)
      ti = tm.getInstance(asset.root)
    }
    if (ti != 0) tm.setTransform(ti, out)
    streamingController?.setModelTransform(delta, tx, ty, tz)
    hlodController?.setModelTransform(delta)
  }

  fun setClayMode(enabled: Boolean) {
    if (disposed || resources != null) return
    shadowProxy.beforeMaterialChange()
    try {
      clayOverride.setEnabled(enabled, asset, materialsLayout)
      streamingController?.setClayMode(enabled)
      hlodController?.setClayMode(enabled)
    } finally {
      shadowProxy.afterMaterialChange()
    }
  }

  fun destroy() {
    if (disposed) return
    disposed = true
    resources?.let { it.asyncCancelLoad(); it.destroy() }
    resources = null
    source = null
    streamingController?.destroy()
    streamingController = null
    hlodController?.destroy()
    hlodController = null
    shellBoundTextures?.destroy(engine)
    shellBoundTextures = null
    sharedTexPool.destroyAll()
    shadowProxy.destroy()
    scene.removeEntities(asset.entities)
    assetLoader.destroyAsset(asset)
    clayOverride.destroy()
    materialEditor?.destroy()
    autoFacade.destroy()
    autoInterior.destroy()
    materialEnhancement.destroy()
    materialLibrary.destroy()
    optics.destroy()
    assetLoader.destroy()
    materials.destroyMaterials()
    materials.destroy()
  }

  companion object {
    private val wordRegex = Regex("[\\p{L}]+")
    private val glazingIncludeWords = setOf(
      "glass", "glazing", "windowglass", "window", "windows", "shisha", "oyna", "vitraj", "okno", "deraza", "steklo",
    )
    private val glazingExcludeWords = setOf(
      "fiber", "fibre", "fiberglass", "wool", "brick", "tile", "block", "concrete",
      "gfrc", "glazed", "ceramic", "wall", "carpet", "rug", "frame", "mullion", "sill", "trim",
    )
    private val nonOpeningEntityKeywords = arrayOf(
      "table", "mirror", "cabinet", "shelf", "shower", "stair", "rail", "banister",
      "rug", "carpet", "tapestry", "painting", "artwork", "poster", "canvas",
    )

    fun isGlazingMaterialName(lowerMatName: String): Boolean {
      if (lowerMatName.isEmpty()) return false
      val words = wordRegex.findAll(lowerMatName.lowercase(Locale.ROOT)).map { it.value }.toSet()
      if (words.any { it in glazingExcludeWords }) return false
      return words.any { it in glazingIncludeWords } ||
        lowerMatName.contains("glazing") || lowerMatName.contains("oyna")
    }

    fun isNonOpeningFurnitureEntity(entityLower: String): Boolean =
      nonOpeningEntityKeywords.any { entityLower.contains(it) }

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
      preOptimized: Boolean = false,
      precomputedFloorAnchors: Map<String, FloatArray> = emptyMap(),
      context: Context? = null,
      shellTexBindings: List<BoundSlot> = emptyList(),
      streamingChunks: List<com.example.viewer_flutter.renderer.contracts.FloorChunkMetadata> = emptyList(),
      hlodSectors: List<com.example.viewer_flutter.renderer.contracts.HlodSectorMetadata> = emptyList(),
      onStreamingChunkReady: (() -> Unit)? = null,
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
        val floorAnchors = mutableMapOf<String, FloatArray>().apply { putAll(precomputedFloorAnchors) }
        val finalBytes = if (preOptimized) {
          bytes
        } else {
          val slicedBytes = if (isExterior) {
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
            GlbDrawCallConsolidator.mergeByMaterialIfBeneficial(slicedBytes)
          }.getOrElse { error ->
            Log.w("LumenSample", "GLB static batching skipped", error)
            slicedBytes
          }
          if (batchedBytes !== slicedBytes) {
            batchedBytes
          } else {
            runCatching {
              VisualizationTransmissionSanitizer.sanitize(batchedBytes)
            }.getOrElse { error ->
              Log.w("LumenSample", "Transmission optimization skipped", error)
              batchedBytes
            }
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
          context, shellTexBindings, streamingChunks, hlodSectors, onStreamingChunkReady,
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
