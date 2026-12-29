package com.example.viewer_flutter.renderer.materials

import android.content.SharedPreferences
import android.opengl.Matrix
import android.os.Handler
import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.FilamentAsset
import org.json.JSONObject
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

internal class VisualizationMaterialEditor(
  private val engine: Engine,
  asset: FilamentAsset,
  private val layout: VisualizationGlbMaterials,
  private val library: VisualizationMaterialLibrary,
  private val preferences: SharedPreferences?,
  modelKey: String,
  private val shadowCasters: Set<Int>,
  importedNames: Map<Int, List<String>>,
  private val enhanced: Set<Long>,
  private val isEntityVisible: (Int) -> Boolean = { true },
) {
  private data class Slot(
    val entity: Int,
    val index: Int,
    val primitive: VisualizationGlbMaterials.Primitive,
    val original: MaterialInstance,
    val hasUv0: Boolean,
    val hasTangents: Boolean,
  )
  private data class SurfaceMapping(
    val useUv0: Boolean = false,
    val uvScale: Pair<Float, Float>? = null,
    val noTangents: Boolean = false,
  )
  private data class Applied(val preset: MaterialDefinition, val finish: MaterialFinish, val instance: MaterialInstance)
  private data class Preview(
    val id: Int,
    val preset: MaterialDefinition,
    val finish: MaterialFinish,
    val mapping: SurfaceMapping,
    val instance: MaterialInstance,
    val startedNs: Long,
  )
  private data class WaveAnim(
    val id: Int,
    val instance: MaterialInstance,
    val focusRadius: Float,
    val maxRadius: Float,
    val origin: FloatArray,
    val startedNs: Long,
  )

  private val renderables = engine.renderableManager
  private val transforms = engine.transformManager
  private val entities = mutableMapOf<Int, List<Slot>>()
  private val entityLocalBoxes = mutableMapOf<Int, FloatArray>()
  private val groups = mutableMapOf<Int, MutableList<Slot>>()
  private val extraNames = mutableMapOf<Int, String>()
  private val extraIdByNormName = mutableMapOf<String, Int>()
  private val savedOverrides = mutableMapOf<Int, Pair<MaterialDefinition, MaterialFinish>>()
  private val overrides = mutableMapOf<Int, Applied>()
  private val ownedOrigins = mutableMapOf<Int, MaterialInstance>()
  private val lastHitPoints = mutableMapOf<Int, FloatArray>()
  private val lastHitEntities = mutableMapOf<Int, Int>()
  private val key = "materials_v2:${layout.fingerprint}:$modelKey"
  private var nextSyntheticId = 1
  private var preview: Preview? = null
  private var wave: WaveAnim? = null
  private var selectedSurfaceId: Int? = null
  private var selectedPulseStartNs: Long = 0L
  private var materialModeActive: Boolean = false
  @Volatile private var destroyed = false
  private val pickExecutor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
    Thread(runnable, "lumen-mat-pick").apply { isDaemon = true }
  }

  init {
    val saved = preferences?.getString(key, null)
    if (saved != null) {
      runCatching { JSONObject(saved) }.getOrNull()?.let { json ->
        for (name in json.keys()) {
          val id = name.toIntOrNull() ?: continue
          val stored = json.optJSONObject(name)
          val preset = ViewportMaterial.find(stored?.optString("preset") ?: json.optString(name)) ?: continue
          val finish = MaterialFinish.from(stored?.optDouble("scale"), stored?.optDouble("relief"),
            stored?.optDouble("roughness"), stored?.optDouble("wear"), stored?.optDouble("dirt"))
          savedOverrides[id] = preset to finish
        }
      }
    }
    registerAsset(asset, importedNames, applySaved = true)
    val noPos = entities.values.flatten().count { it.primitive.positions == null }
    Log.i(
      "LumenMatEdit",
      "Initialized editor: ${entities.size} entities, ${groups.size} surface groups (noPosSlots=$noPos)",
    )
  }

  fun registerAsset(
    targetAsset: FilamentAsset,
    assetImportedNames: Map<Int, List<String>> = emptyMap(),
    applySaved: Boolean = true,
  ) {
    val box = Box()
    val newlyRegisteredIds = mutableSetOf<Int>()
    for (entity in targetAsset.renderableEntities) {
      if (entity in entities) continue
      val instance = renderables.getInstance(entity)
      if (instance == 0) continue
      val primCount = renderables.getPrimitiveCount(instance)
      if (primCount <= 0) continue
      val originals = List(primCount) { renderables.getMaterialInstanceAt(instance, it) }
      val rawNames = assetImportedNames[entity]
      val names = if (rawNames != null && rawNames.size == primCount) {
        rawNames
      } else {
        originals.map { it.name.ifBlank { it.material.name } }
      }
      val nodeName = targetAsset.getName(entity).orEmpty()
      val primitives = layout.primitives(nodeName, names)
        ?: fallbackPrimitives(entity, originals, names)
      renderables.getAxisAlignedBoundingBox(instance, box)
      entityLocalBoxes[entity] = floatArrayOf(
        box.center[0] - box.halfExtent[0],
        box.center[1] - box.halfExtent[1],
        box.center[2] - box.halfExtent[2],
        box.center[0] + box.halfExtent[0],
        box.center[1] + box.halfExtent[1],
        box.center[2] + box.halfExtent[2],
      )
      val slots = primitives.mapIndexed { index, primitive ->
        val attrs = renderables.getEnabledAttributesAt(instance, index)
        Slot(
          entity = entity,
          index = index,
          primitive = primitive,
          original = originals[index],
          hasUv0 = VertexBuffer.VertexAttribute.UV0 in attrs,
          hasTangents = VertexBuffer.VertexAttribute.TANGENTS in attrs,
        ).also {
          groups.getOrPut(primitive.material) { mutableListOf() }.add(it)
          newlyRegisteredIds.add(primitive.material)
        }
      }
      entities[entity] = slots
    }
    if (applySaved) {
      for (id in newlyRegisteredIds) {
        val active = overrides[id]
        if (active != null) {
          val activeSlots = groups[id].orEmpty()
          for (slot in activeSlots) {
            if (slot.entity !in targetAsset.renderableEntities) continue
            val ri = renderables.getInstance(slot.entity)
            if (ri != 0) renderables.setMaterialInstanceAt(ri, slot.index, active.instance)
          }
          updateShadows(id)
        } else {
          savedOverrides[id]?.let { (preset, finish) -> replace(id, preset, finish) }
        }
      }
    }
  }

  fun unregisterAsset(targetAsset: FilamentAsset) {
    val touchedIds = mutableSetOf<Int>()
    for (entity in targetAsset.renderableEntities) {
      val removedSlots = entities.remove(entity) ?: continue
      entityLocalBoxes.remove(entity)
      for (slot in removedSlots) {
        val list = groups[slot.primitive.material] ?: continue
        list.removeAll { it.entity == entity }
        if (list.isEmpty()) {
          groups.remove(slot.primitive.material)
        } else {
          touchedIds.add(slot.primitive.material)
        }
      }
    }
    for (id in touchedIds) {
      if (id !in groups) {
        lastHitEntities.remove(id)
        lastHitPoints.remove(id)
      }
    }
  }

  private fun fallbackPrimitives(
    entity: Int,
    originals: List<MaterialInstance>,
    names: List<String>,
  ): List<VisualizationGlbMaterials.Primitive> = List(originals.size) { index ->
    val matName = names.getOrNull(index).orEmpty().ifBlank { originals[index].name }
    val normName = VisualizationGlbMaterials.Description.normalizeMaterialName(matName)
    val knownId = if (matName.isNotBlank()) layout.materialId(matName) else null
    val id = knownId ?: if (normName.isNotBlank() && normName != "defaultmaterial" && !normName.startsWith("lumen")) {
      extraIdByNormName.getOrPut(normName) {
        val syn = -1000 - nextSyntheticId++
        extraNames[syn] = matName
        syn
      }
    } else {
      val syn = -1000 - nextSyntheticId++
      extraNames[syn] = "Standart yuz"
      syn
    }
    VisualizationGlbMaterials.Primitive(
      material = id,
      positions = null,
      indices = null,
      indexed = false,
      mode = 4,
    )
  }

  fun giPrimitives(entity: Int) = entities[entity]?.map { it.primitive }
  fun giPreset(id: Int) = overrides[id]?.preset

  fun setMaterialMode(enabled: Boolean) {
    materialModeActive = enabled
    if (!enabled) {
      cancelPreview()
      selectedSurfaceId?.let { oldId ->
        setGroupHighlight(oldId, 0f, 0f)
        selectedSurfaceId = null
      }
    }
  }

  private class RayCandidate(
    val entity: Int,
    val tBox: Float,
    val world: FloatArray,
    val localBox: FloatArray?,
    val slots: List<Slot>,
  )

  private class RayPickSnapshot(
    val orig: FloatArray,
    val dir: FloatArray,
    val candidates: List<RayCandidate>,
  )

  private class RayHit(val slot: Slot, val t: Float)

  private fun captureRayPickSnapshot(origin: FloatArray, direction: FloatArray): RayPickSnapshot? {
    val dirLen = sqrt(direction[0] * direction[0] + direction[1] * direction[1] + direction[2] * direction[2])
    if (!dirLen.isFinite() || dirLen < 1e-6f) return null
    val dir = floatArrayOf(direction[0] / dirLen, direction[1] / dirLen, direction[2] / dirLen, 0f)
    val orig = floatArrayOf(origin[0], origin[1], origin[2], 1f)
    val world = FloatArray(16)
    val candidates = ArrayList<RayCandidate>(16)
    for ((entity, slots) in entities) {
      if (slots.isEmpty() || !isEntityVisible(entity)) continue
      val ri = renderables.getInstance(entity)
      if (ri == 0) continue
      val lb = entityLocalBoxes[entity] ?: continue
      val ti = transforms.getInstance(entity)
      if (ti != 0) transforms.getWorldTransform(ti, world) else Matrix.setIdentityM(world, 0)
      val tBox = rayIntersectsTransformedBox(orig, dir, lb, world, Float.POSITIVE_INFINITY)
      if (tBox < Float.POSITIVE_INFINITY) {
        candidates.add(RayCandidate(entity, tBox, world.copyOf(), lb, slots))
      }
    }
    if (candidates.size > 1) candidates.sortBy { it.tBox }
    return RayPickSnapshot(orig, dir, candidates)
  }

  private fun resolveRayPickSnapshot(snapshot: RayPickSnapshot): RayHit? {
    var bestT = Float.POSITIVE_INFINITY
    var bestSlot: Slot? = null
    val inverse = FloatArray(16)
    val localOrigin = FloatArray(4)
    val localDir = FloatArray(4)
    for (cand in snapshot.candidates) {
      if (cand.tBox >= bestT) break
      if (!Matrix.invertM(inverse, 0, cand.world, 0)) continue
      Matrix.multiplyMV(localOrigin, 0, inverse, 0, snapshot.orig, 0)
      Matrix.multiplyMV(localDir, 0, inverse, 0, snapshot.dir, 0)
      for (slot in cand.slots) {
        val tHit = layout.hit(slot.primitive, localOrigin, localDir, Float.POSITIVE_INFINITY, maxT = bestT)
          ?: if (slot.primitive.positions == null && cand.localBox != null) {
            rayIntersectsLocalBoxT(localOrigin, localDir, cand.localBox, bestT)
          } else null
        if (tHit != null && tHit > 0f && tHit < bestT) {
          bestT = tHit
          bestSlot = slot
        }
      }
    }
    return bestSlot?.let { RayHit(it, bestT) }
  }

  private fun applyRayHit(snapshot: RayPickSnapshot, hit: RayHit?, updateSelection: Boolean): Map<String, Any>? {
    val winner = hit ?: return null
    if (winner.slot.primitive.material !in groups) return null
    val id = winner.slot.primitive.material
    lastHitEntities[id] = winner.slot.entity
    lastHitPoints[id] = floatArrayOf(
      snapshot.orig[0] + snapshot.dir[0] * winner.t,
      snapshot.orig[1] + snapshot.dir[1] * winner.t,
      snapshot.orig[2] + snapshot.dir[2] * winner.t,
    )
    if (updateSelection) {
      setSelectedSurface(id)
    }
    return selection(id)
  }

  fun selectAtRay(
    origin: FloatArray,
    direction: FloatArray,
    updateSelection: Boolean = true,
  ): Map<String, Any>? {
    val snapshot = captureRayPickSnapshot(origin, direction) ?: return null
    return applyRayHit(snapshot, resolveRayPickSnapshot(snapshot), updateSelection)
  }

  fun selectAtRayAsync(
    origin: FloatArray,
    direction: FloatArray,
    updateSelection: Boolean,
    handler: Handler,
    isStale: () -> Boolean,
    onResolved: (Map<String, Any>?) -> Unit,
  ) {
    val snapshot = captureRayPickSnapshot(origin, direction)
    if (snapshot == null || destroyed || snapshot.candidates.isEmpty()) {
      onResolved(null)
      return
    }
    runCatching {
      pickExecutor.execute {
        if (destroyed || isStale()) {
          handler.post { onResolved(null) }
          return@execute
        }
        val hit = resolveRayPickSnapshot(snapshot)
        handler.post {
          if (destroyed || isStale()) {
            onResolved(null)
          } else {
            onResolved(applyRayHit(snapshot, hit, updateSelection))
          }
        }
      }
    }.onFailure {
      onResolved(null)
    }
  }

  fun select(
    entity: Int,
    origin: FloatArray,
    direction: FloatArray,
    depth: Float,
    updateSelection: Boolean = true,
  ): Map<String, Any>? {
    val slots = entities[entity]?.takeIf { it.isNotEmpty() } ?: return null
    var pickedHitDepth = depth
    val id = if (slots.all { it.primitive.material == slots.first().primitive.material }) {
      slots.first().primitive.material
    } else {
      val inverse = FloatArray(16)
      val ti = transforms.getInstance(entity)
      val world = if (ti != 0) transforms.getWorldTransform(ti, FloatArray(16)) else FloatArray(16).also { Matrix.setIdentityM(it, 0) }
      if (!Matrix.invertM(inverse, 0, world, 0)) {
        slots.first().primitive.material
      } else {
        val localOrigin = FloatArray(4)
        val localDirection = FloatArray(4)
        Matrix.multiplyMV(localOrigin, 0, inverse, 0, origin, 0)
        Matrix.multiplyMV(localDirection, 0, inverse, 0, direction, 0)
        var nearest: Slot? = null
        var error = Float.POSITIVE_INFINITY
        var nearestHit = Float.POSITIVE_INFINITY
        for (slot in slots) {
          val hit = layout.hit(slot.primitive, localOrigin, localDirection, depth) ?: continue
          val distance = if (depth.isFinite()) abs(hit - depth) else hit
          if (distance < error) {
            nearest = slot
            error = distance
            nearestHit = hit
          }
        }
        if (nearestHit.isFinite()) pickedHitDepth = nearestHit
        (nearest ?: slots.first()).primitive.material
      }
    }
    lastHitEntities[id] = entity
    if (pickedHitDepth.isFinite() && pickedHitDepth > 0f) {
      lastHitPoints[id] = floatArrayOf(
        origin[0] + direction[0] * pickedHitDepth,
        origin[1] + direction[1] * pickedHitDepth,
        origin[2] + direction[2] * pickedHitDepth,
      )
    }
    if (updateSelection) {
      setSelectedSurface(id)
    }
    return selection(id)
  }

  private fun rayIntersectsTransformedBox(
    orig: FloatArray,
    dir: FloatArray,
    lb: FloatArray,
    world: FloatArray,
    maxT: Float,
  ): Float {
    val lcx = (lb[0] + lb[3]) * 0.5f; val lcy = (lb[1] + lb[4]) * 0.5f; val lcz = (lb[2] + lb[5]) * 0.5f
    val lhx = (lb[3] - lb[0]) * 0.5f; val lhy = (lb[4] - lb[1]) * 0.5f; val lhz = (lb[5] - lb[2]) * 0.5f
    val wcx = world[0] * lcx + world[4] * lcy + world[8] * lcz + world[12]
    val wcy = world[1] * lcx + world[5] * lcy + world[9] * lcz + world[13]
    val wcz = world[2] * lcx + world[6] * lcy + world[10] * lcz + world[14]
    val whx = abs(world[0]) * lhx + abs(world[4]) * lhy + abs(world[8]) * lhz + 0.005f
    val why = abs(world[1]) * lhx + abs(world[5]) * lhy + abs(world[9]) * lhz + 0.005f
    val whz = abs(world[2]) * lhx + abs(world[6]) * lhy + abs(world[10]) * lhz + 0.005f
    var tMin = 0f
    var tMax = maxT
    for (axis in 0..2) {
      val bMin = (if (axis == 0) wcx else if (axis == 1) wcy else wcz) -
        (if (axis == 0) whx else if (axis == 1) why else whz)
      val bMax = (if (axis == 0) wcx else if (axis == 1) wcy else wcz) +
        (if (axis == 0) whx else if (axis == 1) why else whz)
      val d = dir[axis]
      val o = orig[axis]
      if (abs(d) < 1e-8f) {
        if (o < bMin || o > bMax) return Float.POSITIVE_INFINITY
      } else {
        val inv = 1f / d
        var t1 = (bMin - o) * inv
        var t2 = (bMax - o) * inv
        if (t1 > t2) { val tmp = t1; t1 = t2; t2 = tmp }
        tMin = max(tMin, t1)
        tMax = min(tMax, t2)
        if (tMin > tMax) return Float.POSITIVE_INFINITY
      }
    }
    return tMin
  }

  private fun rayIntersectsLocalBoxT(
    orig: FloatArray,
    dir: FloatArray,
    bounds: FloatArray,
    maxT: Float,
  ): Float? {
    var tMin = 0f
    var tMax = maxT
    for (axis in 0..2) {
      val bMin = bounds[axis]
      val bMax = bounds[axis + 3]
      val d = dir[axis]
      val o = orig[axis]
      if (abs(d) < 1e-8f) {
        if (o < bMin || o > bMax) return null
      } else {
        val inv = 1f / d
        var t1 = (bMin - o) * inv
        var t2 = (bMax - o) * inv
        if (t1 > t2) { val tmp = t1; t1 = t2; t2 = tmp }
        tMin = max(tMin, t1)
        tMax = min(tMax, t2)
        if (tMin > tMax) return null
      }
    }
    return if (tMin > 0f && tMin < maxT) tMin else null
  }

  fun apply(id: Int, presetId: String?, finish: MaterialFinish?): Map<String, Any>? {
    val preset = if (presetId == null) null else ViewportMaterial.find(presetId) ?: return null
    if (finish != null) {
      val previous = overrides[id]
      if (previous != null && previous.preset == preset && preset.optical == null &&
        !library.isSharedDefault(previous.instance, preset)
      ) {
        if (previous.finish != finish) {
          library.updateFinish(previous.instance, preset, finish)
          overrides[id] = previous.copy(finish = finish)
          persist()
        }
        return selection(id)
      }
    }
    val waveOrigin = if (finish == null) (lastHitPoints[id] ?: groupCenterAndRadius(id).first) else null
    val waveRadius = if (waveOrigin != null) groupCenterAndRadius(id, waveOrigin).second else 1f
    val focusRadius = if (waveOrigin != null) entityRadius(id, waveOrigin, waveRadius) else 1f
    if (finish == null) stopWave()

    preview?.let { current ->
      if (current.id == id && current.preset == preset) {
        val previous = overrides[id]
        overrides[id] = Applied(current.preset, current.finish, current.instance)
        preview = null
        previous?.takeUnless { it.instance === current.instance }?.let {
          library.release(it.instance, it.preset, it.finish)
        }
        setSelectedSurface(id, initialStrength = 0f, animatePulse = false)
        setGroupHighlight(id, 0f, 0f)
        if (finish == null && preset.optical == null && waveOrigin != null) {
          startWave(id, current.instance, focusRadius, waveRadius, waveOrigin)
        } else {
          library.setWave(current.instance, 1f, focusRadius, waveRadius, null, active = false)
        }
        persist()
        updateShadows(id)
        return selection(id)
      }
      cancelPreview()
    }
    val settings = finish ?: overrides[id]?.takeIf { it.preset == preset }?.finish ?: MaterialFinish()
    if (!replace(id, preset, settings, forceOwned = finish == null && preset != null)) return null
    setSelectedSurface(id, initialStrength = if (preset != null) 0f else 0.72f, animatePulse = preset == null)
    if (preset != null) setGroupHighlight(id, 0f, 0f)
    val applied = overrides[id]
    if (finish == null && applied != null && preset?.optical == null && waveOrigin != null) {
      startWave(id, applied.instance, focusRadius, waveRadius, waveOrigin)
    }
    persist()
    return selection(id)
  }

  fun preview(id: Int, presetId: String): Map<String, Any>? {
    val preset = ViewportMaterial.find(presetId) ?: return null
    val slots = groups[id] ?: return null
    val mapping = resolveMapping(slots)
    val current = preview
    val settings = overrides[id]?.takeIf { it.preset == preset }?.finish ?: MaterialFinish()
    if (current != null && current.id == id && current.preset == preset && current.mapping == mapping) {
      library.setHighlight(current.instance, 0.78f, 1f, null)
      return selection(id)
    }
    if (current != null && current.preset == preset && preset.optical == null &&
      current.finish == settings && current.mapping == mapping
    ) {
      val prevId = current.id
      attach(prevId, overrides[prevId]?.instance ?: ownedOrigins[prevId])
      setGroupHighlight(prevId, 0f, 0f)
      if (selectedSurfaceId != null && selectedSurfaceId != id) {
        setGroupHighlight(selectedSurfaceId!!, 0f, 0f)
      }
      preview = current.copy(id = id, startedNs = System.nanoTime())
      attach(id, current.instance)
      library.setWave(current.instance, 1f, 1f, 1f, null, active = false)
      library.setHighlight(current.instance, 0.55f, 0.45f, null)
      return selection(id)
    }
    cancelPreview()
    if (selectedSurfaceId != null && selectedSurfaceId != id) {
      setGroupHighlight(selectedSurfaceId!!, 0f, 0f)
    }
    val material = library.previewInstance(
      preset = preset,
      finish = settings,
      uvScale = mapping.uvScale,
      useUv0 = mapping.useUv0,
      noTangents = mapping.noTangents,
    ) ?: return null
    preview = Preview(id, preset, settings, mapping, material, System.nanoTime())
    attach(id, material)
    library.setWave(material, 1f, 1f, 1f, null, active = false)
    library.setHighlight(material, 0.55f, 0.45f, null)
    return selection(id)
  }

  fun cancelPreview() {
    val current = preview ?: return
    val prevId = current.id
    attach(prevId, overrides[prevId]?.instance ?: ownedOrigins[prevId])
    setGroupHighlight(prevId, 0f, 0f)
    library.releasePreview(current.instance, current.preset)
    preview = null
    updateShadows(prevId)
    if (materialModeActive && wave == null) {
      selectedSurfaceId?.let { selId ->
        setGroupHighlight(selId, 0.35f, 0f)
      }
    }
  }

  fun stepPreview(frameTimeNanos: Long): Boolean {
    var running = false
    var waveJustFinished = false
    wave?.let { activeWave ->
      val p = ((frameTimeNanos - activeWave.startedNs).toFloat() / 1_050_000_000f).coerceIn(0f, 1f)
      if (p >= 0.999f) {
        library.setWave(activeWave.instance, 1f, activeWave.focusRadius, activeWave.maxRadius, activeWave.origin, active = false)
        wave = null
        waveJustFinished = true
      } else {
        library.setWave(activeWave.instance, p, activeWave.focusRadius, activeWave.maxRadius, activeWave.origin, active = true)
        running = true
      }
    }
    val activePreview = preview
    val selId = selectedSurfaceId
    if (materialModeActive && selId != null && wave == null && (activePreview == null || activePreview.id == selId)) {
      if (waveJustFinished) {
        // After an apply wave completes, clear highlight so the applied material reads in 100% pure color.
        selectedPulseStartNs = 0L
        setGroupHighlight(selId, 0f, 0f)
      } else if (selectedPulseStartNs > 0L) {
        val elapsed = (frameTimeNanos - selectedPulseStartNs).toFloat()
        if (elapsed < 1_050_000_000f) {
          val t = (elapsed / 1_050_000_000f).coerceIn(0f, 1f)
          val pulse = 0.5f + 0.5f * cos((t * 2.0 * PI).toFloat())
          val strength = 0.35f + 0.45f * (1f - t)
          if (activePreview?.id == selId) {
            library.setHighlight(activePreview.instance, 0.45f, 0.25f, null)
          } else {
            setGroupHighlight(selId, strength, pulse * (1f - t))
          }
          running = true
        } else if (activePreview?.id != selId) {
          setGroupHighlight(selId, 0.28f, 0f)
        }
      }
    }
    return running
  }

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
  ): Map<String, Any> {
    val material = ViewportMaterial.createCustom(
      name = name,
      swatch = swatch,
      metallic = metallic,
      roughness = roughness,
      reflectance = reflectance,
      clearCoat = clearCoat,
      emission = emission,
      pattern = pattern,
      profile = profile,
      variation = variation,
      wear = wear,
      dirt = dirt,
    )
    return material.toCatalogMap()
  }

  private fun selection(id: Int): Map<String, Any> {
    val slots = groups.getValue(id)
    return buildMap {
      put("id", id)
      put("name", extraNames[id] ?: if (id < 0) "Standart material" else layout.name(id))
      put("count", slots.size)
      put("enhanced", slots.any { it.original.nativeObject in enhanced ||
        it.original.material.name in automaticallyReplaced })
      overrides[id]?.let {
        put("preset", it.preset.id)
        if (it.preset.optical == null) put("finish", mapOf(
          "scale" to it.finish.scale.toDouble(), "relief" to it.finish.relief.toDouble(),
          "roughness" to it.finish.roughness.toDouble(),
          "wear" to it.finish.wear.toDouble(), "dirt" to it.finish.dirt.toDouble(),
        ))
      }
    }
  }

  private fun setSelectedSurface(id: Int, initialStrength: Float = 0.80f, animatePulse: Boolean = true) {
    val oldId = selectedSurfaceId
    if (oldId != null && oldId != id && preview?.id != oldId) {
      setGroupHighlight(oldId, 0f, 0f)
    }
    selectedSurfaceId = id
    selectedPulseStartNs = if (animatePulse) System.nanoTime() else 0L
    if (materialModeActive && preview?.id != id) {
      setGroupHighlight(id, initialStrength, if (animatePulse) 1f else 0f)
    }
  }

  private fun setGroupHighlight(id: Int, strength: Float, pulse: Float) {
    val slots = groups[id] ?: return
    val baseDesc = layout.description(id)
    val owned = overrides[id]?.instance ?: ownedOrigins[id] ?: run {
      if (strength > 0.001f) ensureOwnedOriginIfShared(id, slots) else slots.firstOrNull()?.original
    }
    val inst = owned ?: return
    library.setHighlight(inst, strength, pulse, baseDesc)
  }

  private fun ensureOwnedOriginIfShared(id: Int, slots: List<Slot>): MaterialInstance? {
    val firstOrig = slots.firstOrNull()?.original ?: return null
    if (!library.isSharedAnyDefault(firstOrig)) return firstOrig
    val preset = ViewportMaterial.forUntexturedSurface(layout.name(id)) ?: return firstOrig
    val owned = library.cloneOwned(preset, MaterialFinish()) ?: return firstOrig
    ownedOrigins[id] = owned
    if (overrides[id] == null && preview?.id != id) {
      attach(id, owned)
    }
    return owned
  }

  private fun startWave(
    id: Int,
    instance: MaterialInstance,
    focusRadius: Float,
    maxRadius: Float,
    origin: FloatArray,
  ) {
    wave = WaveAnim(id, instance, focusRadius, maxRadius, origin.copyOf(), System.nanoTime())
    library.setWave(instance, 0f, focusRadius, maxRadius, origin, active = true)
  }

  private fun stopWave() {
    val current = wave ?: return
    library.setWave(current.instance, 1f, current.focusRadius, current.maxRadius, current.origin, active = false)
    wave = null
  }

  private fun entityRadius(id: Int, origin: FloatArray, fallback: Float): Float {
    val entity = lastHitEntities[id] ?: return fallback.coerceAtMost(3.2f)
    val ri = renderables.getInstance(entity)
    if (ri == 0) return fallback.coerceAtMost(3.2f)
    val box = Box()
    renderables.getAxisAlignedBoundingBox(ri, box)
    val ti = transforms.getInstance(entity)
    val world = FloatArray(16)
    if (ti != 0) transforms.getWorldTransform(ti, world) else Matrix.setIdentityM(world, 0)
    val cx = box.center[0]; val cy = box.center[1]; val cz = box.center[2]
    val hx = box.halfExtent[0]; val hy = box.halfExtent[1]; val hz = box.halfExtent[2]
    var maxDistSq = 0f
    for (sx in -1..1 step 2) for (sy in -1..1 step 2) for (sz in -1..1 step 2) {
      val lx = cx + sx * hx
      val ly = cy + sy * hy
      val lz = cz + sz * hz
      val wx = world[0] * lx + world[4] * ly + world[8] * lz + world[12]
      val wy = world[1] * lx + world[5] * ly + world[9] * lz + world[13]
      val wz = world[2] * lx + world[6] * ly + world[10] * lz + world[14]
      val dx = wx - origin[0]; val dy = wy - origin[1]; val dz = wz - origin[2]
      val d2 = dx * dx + dy * dy + dz * dz
      if (d2 > maxDistSq) maxDistSq = d2
    }
    return sqrt(maxDistSq).coerceIn(0.45f, fallback)
  }

  private fun groupCenterAndRadius(id: Int, fromOrigin: FloatArray? = null): Pair<FloatArray, Float> {
    val slots = groups[id].orEmpty()
    if (slots.isEmpty()) return floatArrayOf(0f, 0f, 0f) to 1.5f
    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var maxZ = Float.NEGATIVE_INFINITY
    val box = Box()
    val world = FloatArray(16)
    val visitedEntities = HashSet<Int>(slots.size)
    for (slot in slots) {
      if (!visitedEntities.add(slot.entity)) continue
      val ri = renderables.getInstance(slot.entity)
      if (ri == 0) continue
      renderables.getAxisAlignedBoundingBox(ri, box)
      val ti = transforms.getInstance(slot.entity)
      if (ti != 0) transforms.getWorldTransform(ti, world) else Matrix.setIdentityM(world, 0)
      val cx = box.center[0]; val cy = box.center[1]; val cz = box.center[2]
      val hx = box.halfExtent[0]; val hy = box.halfExtent[1]; val hz = box.halfExtent[2]
      for (sx in -1..1 step 2) for (sy in -1..1 step 2) for (sz in -1..1 step 2) {
        val lx = cx + sx * hx
        val ly = cy + sy * hy
        val lz = cz + sz * hz
        val wx = world[0] * lx + world[4] * ly + world[8] * lz + world[12]
        val wy = world[1] * lx + world[5] * ly + world[9] * lz + world[13]
        val wz = world[2] * lx + world[6] * ly + world[10] * lz + world[14]
        if (wx < minX) minX = wx; if (wy < minY) minY = wy; if (wz < minZ) minZ = wz
        if (wx > maxX) maxX = wx; if (wy > maxY) maxY = wy; if (wz > maxZ) maxZ = wz
      }
    }
    if (!minX.isFinite()) return floatArrayOf(0f, 0f, 0f) to 1.5f
    val center = floatArrayOf((minX + maxX) * 0.5f, (minY + maxY) * 0.5f, (minZ + maxZ) * 0.5f)
    val ref = fromOrigin ?: center
    var maxDistSq = 0f
    for (x in floatArrayOf(minX, maxX)) for (y in floatArrayOf(minY, maxY)) for (z in floatArrayOf(minZ, maxZ)) {
      val dx = x - ref[0]; val dy = y - ref[1]; val dz = z - ref[2]
      val d2 = dx * dx + dy * dy + dz * dz
      if (d2 > maxDistSq) maxDistSq = d2
    }
    return center to sqrt(maxDistSq).coerceIn(0.45f, 45f)
  }

  private fun resolveMapping(slots: List<Slot>): SurfaceMapping {
    val noTangents = slots.any { !it.hasTangents }
    if (slots.isEmpty()) return SurfaceMapping(noTangents = noTangents)
    if (slots.all { it.hasUv0 && it.primitive.uvDensity?.conformal == true }) {
      val us = slots.mapNotNull { it.primitive.uvDensity?.uvPerMeterU }
      val vs = slots.mapNotNull { it.primitive.uvDensity?.uvPerMeterV }
      if (us.size == slots.size && vs.size == slots.size) {
        val minU = us.minOrNull()?.coerceAtLeast(1e-4f) ?: 1f
        val maxU = us.maxOrNull() ?: 1f
        val minV = vs.minOrNull()?.coerceAtLeast(1e-4f) ?: 1f
        val maxV = vs.maxOrNull() ?: 1f
        if ((maxU / minU) <= 2.5f && (maxV / minV) <= 2.5f) {
          val avgU = us.average().toFloat().coerceAtLeast(1e-3f)
          val avgV = vs.average().toFloat().coerceAtLeast(1e-3f)
          val uvScale = (1f / avgU).coerceIn(0.05f, 20f) to (1f / avgV).coerceIn(0.05f, 20f)
          return SurfaceMapping(useUv0 = true, uvScale = uvScale, noTangents = noTangents)
        }
      }
    }
    return SurfaceMapping(useUv0 = false, uvScale = null, noTangents = noTangents)
  }

  private fun replace(
    id: Int,
    preset: MaterialDefinition?,
    settings: MaterialFinish,
    forceOwned: Boolean = false,
  ): Boolean {
    val slots = groups[id] ?: return false
    val finish = if (preset?.optical == null) settings else MaterialFinish()
    val previous = overrides[id]
    if (!forceOwned && previous?.preset == preset && (preset == null || previous?.finish == finish)) return true
    val mapping = resolveMapping(slots)
    val material = if (preset == null) null
    else if (forceOwned) library.cloneOwned(
      preset = preset,
      finish = finish,
      uvScale = mapping.uvScale,
      useUv0 = mapping.useUv0,
      noTangents = mapping.noTangents,
    ) ?: return false
    else library.instance(
      preset = preset,
      finish = finish,
      uvScale = mapping.uvScale,
      useUv0 = mapping.useUv0,
      noTangents = mapping.noTangents,
    ) ?: return false
    val fallbackOrigin = ownedOrigins[id]
    val affected = mutableSetOf<Int>()
    for (slot in slots) {
      val instance = renderables.getInstance(slot.entity)
      val replacement = material ?: fallbackOrigin ?: slot.original
      renderables.setMaterialInstanceAt(instance, slot.index, replacement)
      affected.add(slot.entity)
    }
    if (preset == null) overrides.remove(id) else overrides[id] = Applied(preset, finish, checkNotNull(material))
    previous?.let { library.release(it.instance, it.preset, it.finish) }
    for (entity in affected) {
      val instance = renderables.getInstance(entity)
      val castsShadow = entity in shadowCasters && entities[entity].orEmpty().any { slot ->
        val active = overrides[slot.primitive.material]?.preset
        if (active != null) active.optical == null else {
          val original = slot.original.material
          original.name != "LumenWater" && original.name != "LumenGlazing" &&
            !(layout.description(slot.primitive.material)?.transparent ?:
              (original.blendingMode == Material.BlendingMode.TRANSPARENT ||
                original.blendingMode == Material.BlendingMode.FADE))
        }
      }
      renderables.setCastShadows(instance, castsShadow)
    }
    return true
  }

  fun destroy() {
    destroyed = true
    pickExecutor.shutdownNow()
    preview?.let { library.releasePreview(it.instance, it.preset) }
    overrides.values.forEach { library.release(it.instance, it.preset, it.finish) }
    ownedOrigins.values.forEach(engine::destroyMaterialInstance)
  }

  private fun attach(id: Int, material: MaterialInstance?) {
    val slots = groups[id] ?: return
    val fallback = ownedOrigins[id]
    for (slot in slots) {
      val instance = renderables.getInstance(slot.entity)
      renderables.setMaterialInstanceAt(instance, slot.index, material ?: fallback ?: slot.original)
    }
  }

  private fun updateShadows(id: Int) {
    val slots = groups[id] ?: return
    for (entity in slots.map { it.entity }.toSet()) {
      val instance = renderables.getInstance(entity)
      val castsShadow = entity in shadowCasters && entities[entity].orEmpty().any { slot ->
        val active = overrides[slot.primitive.material]?.preset
        if (active != null) active.optical == null else {
          val original = slot.original.material
          original.name != "LumenWater" && original.name != "LumenGlazing" &&
            !(layout.description(slot.primitive.material)?.transparent ?:
              (original.blendingMode == Material.BlendingMode.TRANSPARENT ||
                original.blendingMode == Material.BlendingMode.FADE))
        }
      }
      renderables.setCastShadows(instance, castsShadow)
    }
  }

  private fun persist() {
    val json = JSONObject()
    for ((slot, value) in overrides) {
      val entry = JSONObject().put("preset", value.preset.id)
        .put("scale", value.finish.scale.toDouble()).put("relief", value.finish.relief.toDouble())
        .put("roughness", value.finish.roughness.toDouble())
        .put("wear", value.finish.wear.toDouble()).put("dirt", value.finish.dirt.toDouble())
      json.put(slot.toString(), entry)
    }
    preferences?.edit()?.putString(key, json.toString())?.apply()
  }

  private companion object {
    val automaticallyReplaced = setOf(
      "LumenWater",
      "LumenGlazing",
      "LumenAutoFacade",
      "LumenAutoPlaza",
      "LumenScannedPbr",
      "LumenScannedUvPbr",
      "LumenScannedUntangentedPbr",
      "LumenScannedUvUntangentedPbr",
      "LumenArchitecturalPbr",
      "LumenArchitecturalUvPbr",
      "LumenArchitecturalUntangentedPbr",
      "LumenArchitecturalUvUntangentedPbr",
    )
  }
}
