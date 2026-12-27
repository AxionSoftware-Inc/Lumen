package com.example.viewer_flutter.renderer.library

import android.content.Context
import android.util.Log
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import com.example.viewer_flutter.renderer.lighting.InteriorArtificialLightSystem
import com.google.android.filament.Engine
import com.google.android.filament.Scene
import java.util.UUID
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

/**
 * Spatial Asset Library (`Kutubxona`) coordinator delegating catalog management,
 * placement persistence, GPU prototype loading, render budgeting, showcase layout,
 * and selection overlay rendering to dedicated modules.
 */
internal class VisualizationAssetLibrary(
  context: Context,
  engine: Engine,
  scene: Scene,
  private val sceneKey: String,
) {
  companion object {
    private const val TAG = "LumenSample"
  }

  private val catalogRepo = AssetCatalogRepository(context)
  private val placementStore = AssetPlacementStore(context, sceneKey)
  private val prototypeLoader = AssetPrototypeLoader(context, engine)
  private val renderSystem = AssetRenderSystem(engine, scene)
  private val selectionOverlay = SelectionOverlay(engine, scene)

  private val placed = linkedMapOf<String, PlacedInstance>()
  private var selectedInstanceId: String? = null
  private var sceneStandardScale = 1.0f
  private var disposed = false
  var onLightingPlacementsChanged: ((List<InteriorArtificialLightSystem.LibraryLampLight>) -> Unit)? = null

  init {
    engine.setAutomaticInstancingEnabled(true)
    catalogRepo.loadCatalogMetadata()
  }

  fun setStudioExportMode(enabled: Boolean) {
    renderSystem.setStudioExportMode(enabled, placed.values, selectedInstanceId, prototypeLoader::getLoaded)
  }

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

  fun restoreSavedPlacements(camX: Float, camY: Float, camZ: Float) {
    renderSystem.setInitialCamera(camX, camY, camZ)
    val saved = placementStore.load(sceneStandardScale)
    var restored = 0
    for (entry in saved) {
      if (!catalogRepo.contains(entry.assetId)) continue
      val proto = ensurePrototype(entry.assetId) ?: continue
      val surfaceY = entry.y + proto.localBaseY() * entry.scale
      spawnInstanceInternal(entry.instanceId, entry.assetId, entry.x, surfaceY, entry.z, entry.rotYDeg, entry.scale, persist = false)
      restored++
    }
    if (restored > 0) {
      recomputeBudgets(moving = false)
      Log.i(TAG, "Restored $restored placed library asset(s) for $sceneKey")
    }
    notifyLightingPlacementsChanged()
  }

  fun importUserAsset(sourcePath: String, titleOverride: String?, categoryOverride: String?): Map<String, Any>? =
    catalogRepo.importUserAsset(
      sourcePath = sourcePath,
      titleOverride = titleOverride,
      categoryOverride = categoryOverride,
      inspectGlbMeta = prototypeLoader::inspectNormalizedGlbMeta,
    )?.toMap()

  fun deleteUserAsset(assetId: String): Boolean {
    val entry = catalogRepo.get(assetId) ?: return false
    if (!entry.isUserAsset) return false
    val toRemove = placed.values.filter { it.assetId == assetId }.map { it.instanceId }
    for (id in toRemove) removePlacedInternal(id)
    if (toRemove.isNotEmpty()) placementStore.save(placed.values)
    prototypeLoader.removePrototype(assetId)
    if (!catalogRepo.deleteUserAsset(assetId)) return false
    recomputeBudgets(moving = false)
    notifyLightingPlacementsChanged()
    return true
  }

  fun getStateSnapshot(): Map<String, Any?> {
    val selected = selectedInstanceId?.let { id ->
      placed[id]?.let { it.toMap(prototypeLoader.getLoaded(it.assetId)) }
    }
    val renderStats = renderSystem.stats()
    return mapOf(
      "catalog" to catalogRepo.all().map { it.toMap() },
      "placedCount" to placed.size,
      "visibleCount" to renderStats.visibleCount,
      "shadowCasters" to renderStats.shadowCasters,
      "prototypeCount" to prototypeLoader.libraryPrototypeCount(),
      "uniquePrototypeCount" to prototypeLoader.uniquePrototypeCount(),
      "renderedTris" to renderStats.renderedTris,
      "standardScale" to sceneStandardScale.toDouble(),
      "selected" to selected,
    )
  }

  fun placeAt(assetId: String, x: Float, y: Float, z: Float, rotYDeg: Float = 0f, scale: Float? = null): Map<String, Any?>? {
    val resolvedScale = (scale ?: sceneStandardScale).coerceIn(0.15f, 20f)
    ensurePrototype(assetId) ?: return null
    val inst = spawnInstanceInternal(UUID.randomUUID().toString(), assetId, x, y, z, rotYDeg, resolvedScale, persist = true)
      ?: return null
    selectedInstanceId = inst.instanceId
    recomputeBudgets(moving = false)
    syncSelectionRing()
    notifyLightingPlacementsChanged()
    return getStateSnapshot()
  }

  fun placeDiverseShowcase(anchorX: Float, y: Float, anchorZ: Float, isExterior: Boolean): Map<String, Any?> {
    val lastId = AssetShowcasePlanner.placeDiverseShowcase(
      anchorX, y, anchorZ, sceneStandardScale, isExterior, catalogRepo::contains,
    ) { id, px, py, pz, rotY, sc ->
      spawnInstanceInternal(UUID.randomUUID().toString(), id, px, py, pz, rotY, sc, persist = false)
    }
    if (lastId != null) selectedInstanceId = lastId
    placementStore.save(placed.values)
    renderSystem.markBudgetDirty()
    recomputeBudgets(moving = false)
    syncSelectionRing()
    notifyLightingPlacementsChanged()
    return getStateSnapshot()
  }

  fun placeBulkTest(assetId: String, count: Int, centerX: Float, y: Float, centerZ: Float): Map<String, Any?>? {
    val proto = ensurePrototype(assetId) ?: return null
    val placedIdx = AssetShowcasePlanner.placeBulkGrid(
      assetId, count, centerX, y, centerZ, sceneStandardScale, proto,
    ) { id, px, py, pz, rotY, sc ->
      spawnInstanceInternal(UUID.randomUUID().toString(), id, px, py, pz, rotY, sc, persist = false)
    }
    placementStore.save(placed.values)
    recomputeBudgets(moving = false)
    syncSelectionRing()
    Log.i(TAG, "Bulk instanced $placedIdx x '$assetId' (shared GPU prototype, total placed=${placed.size})")
    return getStateSnapshot()
  }

  fun placeUniqueStressTest(count: Int, centerX: Float, y: Float, centerZ: Float): Map<String, Any?> {
    AssetShowcasePlanner.placeUniqueStressGrid(count, centerX, y, centerZ, sceneStandardScale, prototypeLoader, renderSystem, placed)
    recomputeBudgets(moving = false)
    syncSelectionRing()
    notifyLightingPlacementsChanged()
    return getStateSnapshot()
  }

  fun selectByRenderable(entity: Int): String? {
    if (isSelectionRingRenderable(entity)) return selectedInstanceId
    val instId = renderSystem.instanceIdForEntity(entity) ?: return null
    selectedInstanceId = instId
    renderSystem.markBudgetDirty()
    syncSelectionRing()
    return instId
  }

  fun isSelectionRingRenderable(entity: Int): Boolean =
    selectionOverlay.isRingEntity(entity) && selectedInstanceId != null

  fun isSelectedAssetRenderable(entity: Int): Boolean =
    renderSystem.instanceIdForEntity(entity) == selectedInstanceId && selectedInstanceId != null

  fun selectInstance(instanceId: String?): Map<String, Any?> {
    selectedInstanceId = if (instanceId != null && placed.containsKey(instanceId)) instanceId else null
    renderSystem.markBudgetDirty()
    syncSelectionRing()
    return getStateSnapshot()
  }

  fun updateSelectedTransform(x: Float?, y: Float?, z: Float?, rotYDeg: Float?, scale: Float?, persist: Boolean): Map<String, Any?> {
    val item = selectedInstanceId?.let { placed[it] } ?: return getStateSnapshot()
    val proto = prototypeLoader.getLoaded(item.assetId)
    val surfaceY = proto?.localBaseY()?.let { item.y + it * item.scale }
    if (x != null && x.isFinite()) item.x = x
    if (z != null && z.isFinite()) item.z = z
    if (rotYDeg != null && rotYDeg.isFinite()) item.rotYDeg = normalizeDeg(rotYDeg)
    if (scale != null && scale.isFinite()) {
      item.scale = scale.coerceIn(0.15f, 20f)
      // Vertical transform is intentionally locked to the current floor contact.
      // Scaling keeps the same contact point instead of lifting or burying the asset.
      if (surfaceY != null) item.y = surfaceY - proto.localBaseY() * item.scale
    }
    renderSystem.applyTransform(item)
    syncSelectionRing()
    if (persist) placementStore.save(placed.values)
    if (catalogRepo.get(item.assetId)?.category == "lighting") notifyLightingPlacementsChanged()
    return getStateSnapshot()
  }

  fun dragSelectedDelta(dx: Float, dz: Float) {
    val item = selectedInstanceId?.let { placed[it] } ?: return
    item.x += dx
    item.z += dz
    renderSystem.applyTransform(item)
    syncSelectionRing()
    if (catalogRepo.get(item.assetId)?.category == "lighting") notifyLightingPlacementsChanged()
  }

  fun rotateSelectedDelta(degrees: Float) {
    if (!degrees.isFinite()) return
    val item = selectedInstanceId?.let { placed[it] } ?: return
    item.rotYDeg = normalizeDeg(item.rotYDeg + degrees)
    renderSystem.applyTransform(item)
    syncSelectionRing()
    if (catalogRepo.get(item.assetId)?.category == "lighting") notifyLightingPlacementsChanged()
  }

  fun commitDragTransform() {
    if (selectedInstanceId != null) placementStore.save(placed.values)
  }

  fun duplicateSelected(): Map<String, Any?> {
    val src = selectedInstanceId?.let { placed[it] } ?: return getStateSnapshot()
    val proto = prototypeLoader.getLoaded(src.assetId)
    val offset = max(0.8f, (proto?.entry?.dimW ?: 1f) * 1.15f) * src.scale
    val surfaceY = src.y + (proto?.localBaseY() ?: 0f) * src.scale
    return placeAt(src.assetId, src.x + offset, surfaceY, src.z + 0.35f, src.rotYDeg, src.scale) ?: getStateSnapshot()
  }

  fun deleteSelected(): Map<String, Any?> {
    val id = selectedInstanceId ?: return getStateSnapshot()
    removePlacedInternal(id)
    selectedInstanceId = null
    recomputeBudgets(moving = false)
    syncSelectionRing()
    placementStore.save(placed.values)
    notifyLightingPlacementsChanged()
    return getStateSnapshot()
  }

  fun clearAll(): Map<String, Any?> {
    for (id in placed.keys.toList()) removePlacedInternal(id)
    prototypeLoader.clearProceduralPrototypes()
    selectedInstanceId = null
    recomputeBudgets(moving = false)
    syncSelectionRing()
    placementStore.save(placed.values)
    notifyLightingPlacementsChanged()
    return getStateSnapshot()
  }

  private fun notifyLightingPlacementsChanged() {
    val cb = onLightingPlacementsChanged ?: return
    val lamps = ArrayList<InteriorArtificialLightSystem.LibraryLampLight>()
    for (item in placed.values) {
      val entry = catalogRepo.get(item.assetId) ?: continue
      if (!entry.category.equals("lighting", ignoreCase = true)) continue
      val proto = prototypeLoader.getLoaded(item.assetId)
      val minY = proto?.let { it.bounds.center[1] - it.bounds.halfExtent[1] } ?: 0f
      val maxY = proto?.let { it.bounds.center[1] + it.bounds.halfExtent[1] } ?: entry.dimH
      val lx = (proto?.bounds?.center?.get(0) ?: 0f) * item.scale
      val lz = ((proto?.bounds?.center?.get(2) ?: 0f) + (proto?.bounds?.halfExtent?.get(2) ?: 0f) * 0.28f) * item.scale
      val rad = Math.toRadians(item.rotYDeg.toDouble())
      val sinR = sin(rad).toFloat()
      val cosR = cos(rad).toFloat()
      lamps += InteriorArtificialLightSystem.LibraryLampLight(
        instanceId = item.instanceId,
        title = entry.title,
        x = item.x + lx * cosR + lz * sinR,
        y = item.y + (minY + (maxY - minY) * 0.78f) * item.scale,
        z = item.z - lx * sinR + lz * cosR,
        dx = 0.25f * sinR,
        dy = -0.96f,
        dz = 0.25f * cosR,
      )
    }
    cb(lamps)
  }

  fun updateCamera(pose: VisualizationCameraPose, moving: Boolean) {
    renderSystem.updateCamera(pose, moving, placed.values, selectedInstanceId, prototypeLoader::getLoaded)
  }

  private fun recomputeBudgets(moving: Boolean) {
    renderSystem.recomputeVisibilityAndBudgets(moving, placed.values, selectedInstanceId, prototypeLoader::getLoaded)
  }

  private fun ensurePrototype(assetId: String): AssetPrototype? {
    val entry = catalogRepo.get(assetId) ?: return null
    val activeIds = placed.values.filter { it.visibleNow }.map { it.assetId }.toSet()
    return prototypeLoader.ensurePrototype(
      entry = entry,
      frameCounter = renderSystem.currentFrame(),
      activeVisibleAssetIds = activeIds,
      onEvictAssetId = { victimId -> renderSystem.destroyEntitiesForAsset(victimId, placed.values) },
      onEntryNormalized = catalogRepo::updateEntry,
    )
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
    val safeScale = scale.coerceIn(0.15f, 20f)
    // All callers provide a surface Y. Convert it once to the transform origin using
    // the actual prototype bounds, so GLB pivots above/below their mesh still touch floor.
    val groundedY = y - proto.localBaseY() * safeScale
    val item = PlacedInstance(instanceId, assetId, x, groundedY, z, rotYDeg, safeScale, boundingRadius = proto.boundingRadius)
    item.activeLod = renderSystem.computeInitialLod(proto, item)
    renderSystem.createEntityForLod(item, proto)
    placed[instanceId] = item
    if (persist) placementStore.save(placed.values)
    renderSystem.markBudgetDirty()
    return item
  }

  private fun removePlacedInternal(instanceId: String) {
    placed.remove(instanceId)?.let(renderSystem::destroyEntity)
  }

  private fun syncSelectionRing() {
    val item = selectedInstanceId?.let { placed[it] }
    selectionOverlay.sync(item, item?.let { prototypeLoader.getLoaded(it.assetId) })
  }

  private fun normalizeDeg(angle: Float): Float {
    var r = angle % 360f
    if (r > 180f) r -= 360f
    if (r < -180f) r += 360f
    return r
  }

  fun destroy() {
    if (disposed) return
    disposed = true
    placed.values.forEach(renderSystem::destroyEntity)
    placed.clear()
    renderSystem.clearMappings()
    prototypeLoader.destroy()
    selectionOverlay.destroy()
  }
}
