package com.example.viewer_flutter.renderer.lighting

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import com.example.viewer_flutter.renderer.contracts.InteriorLightSpec
import com.example.viewer_flutter.renderer.optimizer.InteriorLightExtractor
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.LightManager
import com.google.android.filament.Scene
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Unified Interior Artificial Light & Shadow Rig for imported (Revit/Blender/glTF),
 * auto-detected emissive fixtures, library-placed lamps, and user-added lights.
 *
 * Calibrates physical intensity, Planckian color temperature, spot cones,
 * emissive diffuser bloom, and up to [MAX_FIXTURE_SHADOW_CASTERS] real-time
 * `FOCUSED_SPOT` shadow maps alongside [VisualizationShadowCache] soft radial shadows.
 */
internal class InteriorArtificialLightSystem(
  context: Context,
  private val engine: Engine,
  private val scene: Scene,
  sceneKey: String,
  private val onLightsChanged: () -> Unit,
) {
  companion object {
    private const val TAG = "LumenSample"
    private const val PREFS_NAME = "lumen_interior_lights"
    private const val MAX_ACTIVE_FILAMENT_LIGHTS = 12
    private const val MAX_FIXTURE_SHADOW_CASTERS = 6
  }

  data class LibraryLampLight(
    val instanceId: String,
    val title: String,
    val x: Float,
    val y: Float,
    val z: Float,
    val dx: Float,
    val dy: Float,
    val dz: Float,
  )

  private data class LightEntry(
    val id: String,
    var name: String,
    val source: String, // "imported" | "detected" | "library" | "user"
    var type: String, // "spot" | "point" | "area"
    var category: String,
    var x: Float,
    var y: Float,
    var z: Float,
    var dx: Float,
    var dy: Float,
    var dz: Float,
    var kelvin: Int,
    var lumens: Float,
    var intensityScale: Float,
    var range: Float,
    var innerConeRad: Float,
    var outerConeRad: Float,
    var enabled: Boolean,
    var castShadows: Boolean,
  ) {
    fun toSnapshotMap(): Map<String, Any> = mapOf(
      "id" to id,
      "name" to name,
      "source" to source,
      "type" to type,
      "category" to category,
      "x" to x.toDouble(),
      "y" to y.toDouble(),
      "z" to z.toDouble(),
      "dx" to dx.toDouble(),
      "dy" to dy.toDouble(),
      "dz" to dz.toDouble(),
      "kelvin" to kelvin,
      "lumens" to lumens.toDouble(),
      "intensity" to intensityScale.toDouble(),
      "range" to range.toDouble(),
      "outerConeDeg" to Math.toDegrees(outerConeRad.toDouble()),
      "enabled" to enabled,
      "castShadows" to castShadows,
    )
  }

  private data class LiveRigItem(
    val keyLight: Int,
    val fillLight: Int,
    val castingShadows: Boolean,
  )

  private val prefs: SharedPreferences = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
  private val storageKey = "lights_v1:$sceneKey"
  private val meshFactory = InteriorLightMeshFactory(engine, scene)

  private val importedEntries = linkedMapOf<String, LightEntry>()
  private val detectedEntries = linkedMapOf<String, LightEntry>()
  private val libraryEntries = linkedMapOf<String, LightEntry>()
  private val userEntries = linkedMapOf<String, LightEntry>()

  private val liveRigs = mutableMapOf<String, LiveRigItem>()
  private val userVisuals = mutableMapOf<String, InteriorLightMeshFactory.FixtureVisual>()
  private val renderableToLightId = mutableMapOf<Int, String>()

  private var mode: String = "auto" // "auto" | "on" | "off"
  private var selectedLightId: String? = null
  private var placingCategory: String? = null

  private var roomCenter = floatArrayOf(0f, 1.5f, 0f)
  private var roomHalf = floatArrayOf(4f, 1.5f, 4f)
  private var roomFloorY = 0f
  private var roomCeilingY = 3.0f
  private var refD2 = 1.8f

  private var currentPreset = "daylight"
  private var currentLampScale = 1.0f
  private var currentLampWarmth = 0.72f
  private var currentFixtureGlow = 0f
  private var currentSunEnters = false

  val hasActiveFixtures: Boolean
    get() = activeOrderedEntries().any { it.enabled && effectivePowerFor(it) > 0.02f }

  val activeFixturePositions: List<FloatArray>
    get() = activeOrderedEntries()
      .filter { it.enabled && effectivePowerFor(it) > 0.08f }
      .map { floatArrayOf(it.x, it.y, it.z) }

  val activeShadowCasterCount: Int
    get() = liveRigs.values.count { it.castingShadows }

  val primaryFixtureDirection: FloatArray
    get() {
      val hero = activeOrderedEntries().firstOrNull { entry ->
        entry.enabled && liveRigs[entry.id]?.castingShadows == true
      }
      return if (hero != null) floatArrayOf(hero.dx, hero.dy, hero.dz) else floatArrayOf(0f, -1f, 0f)
    }

  fun configureRoom(center: FloatArray, half: FloatArray, floorY: Float, ceilingY: Float) {
    roomCenter = center.clone()
    roomHalf = half.clone()
    roomFloorY = floorY
    roomCeilingY = ceilingY
    val roomH = (ceilingY - floorY).coerceAtLeast(half[1] * 2f).coerceAtLeast(2.2f)
    val refDist = kotlin.math.min(roomH * 0.5f, 1.85f).coerceAtLeast(1.0f)
    refD2 = refDist * refDist
  }

  fun loadImportedAndRestoreUser(
    imported: List<InteriorLightSpec>,
    detectedFixtures: List<FloatArray>,
  ) {
    importedEntries.clear()
    detectedEntries.clear()

    val savedState = loadSavedJson()
    val savedMode = savedState?.optString("mode")
    if (savedMode == "auto" || savedMode == "on" || savedMode == "off") {
      mode = savedMode
    }
    val overrides = savedState?.optJSONObject("overrides")

    for (spec in imported) {
      val entry = LightEntry(
        id = spec.id,
        name = spec.name,
        source = "imported",
        type = spec.type,
        category = spec.category,
        x = spec.x,
        y = spec.y,
        z = spec.z,
        dx = spec.dx,
        dy = spec.dy,
        dz = spec.dz,
        kelvin = spec.kelvin,
        lumens = spec.lumens,
        intensityScale = 1.0f,
        range = spec.range,
        innerConeRad = spec.innerConeRad,
        outerConeRad = spec.outerConeRad,
        enabled = true,
        castShadows = spec.castShadows,
      )
      overrides?.optJSONObject(entry.id)?.let { ov -> applyOverrideJson(entry, ov) }
      importedEntries[entry.id] = entry
    }

    // Add fallback detected emissive bulb fixtures ONLY inside the room envelope when no imported light is nearby
    val maxReachX = (roomHalf[0] * 1.45f).coerceAtLeast(3.5f)
    val maxReachZ = (roomHalf[2] * 1.45f).coerceAtLeast(3.5f)
    var detIdx = 0
    for (pos in detectedFixtures) {
      if (abs(pos[0] - roomCenter[0]) > maxReachX ||
        abs(pos[2] - roomCenter[2]) > maxReachZ ||
        pos[1] < roomFloorY - 0.25f ||
        pos[1] > roomCeilingY + 0.65f
      ) continue
      val covered = importedEntries.values.any { l ->
        val dx = l.x - pos[0]; val dy = l.y - pos[1]; val dz = l.z - pos[2]
        dx * dx + dy * dy + dz * dz < 0.85f * 0.85f
      }
      if (!covered) {
        val idx = detIdx++
        val id = "det_$idx"
        val cat = if (pos[1] >= roomCeilingY - 0.55f) "downlight" else if (pos[1] >= roomFloorY + 1.85f) "pendant" else "sconce"
        // Nudge ceiling/pendant emitters slightly below the shade rim so the fixture housing does not block its own spotlight.
        val emitY = if (cat == "pendant" || cat == "downlight") (pos[1] - 0.10f).coerceAtLeast(roomFloorY + 1.5f) else pos[1]
        val entry = LightEntry(
          id = id,
          name = "Ichki chiroq ${idx + 1}",
          source = "detected",
          type = if (cat == "sconce") "point" else "spot",
          category = cat,
          x = pos[0],
          y = emitY,
          z = pos[2],
          dx = 0f,
          dy = -1f,
          dz = 0f,
          kelvin = 2900,
          lumens = 1650f,
          intensityScale = 1.0f,
          range = 6.5f,
          innerConeRad = 0.48f,
          outerConeRad = 1.15f,
          enabled = true,
          castShadows = cat == "pendant" || cat == "chandelier" || cat == "downlight" || idx < 3,
        )
        overrides?.optJSONObject(id)?.let { ov -> applyOverrideJson(entry, ov) }
        detectedEntries[id] = entry
      }
    }

    // Restore user-added lights once
    if (userEntries.isEmpty() && savedState != null) {
      val userArr = savedState.optJSONArray("userLights")
      if (userArr != null) {
        for (i in 0 until userArr.length()) {
          val o = userArr.optJSONObject(i) ?: continue
          val id = o.optString("id").ifBlank { "usr_${UUID.randomUUID()}" }
          val cat = o.optString("category", "pendant").let {
            if (it in InteriorLightSpec.VALID_CATEGORIES) it else "pendant"
          }
          val entry = LightEntry(
            id = id,
            name = o.optString("name").ifBlank { defaultTitleFor(cat) },
            source = "user",
            type = o.optString("type").ifBlank { defaultTypeFor(cat) },
            category = cat,
            x = o.optDouble("x", roomCenter[0].toDouble()).toFloat(),
            y = o.optDouble("y", (roomCeilingY - 0.15).toDouble()).toFloat(),
            z = o.optDouble("z", roomCenter[2].toDouble()).toFloat(),
            dx = o.optDouble("dx", 0.0).toFloat(),
            dy = o.optDouble("dy", -1.0).toFloat(),
            dz = o.optDouble("dz", 0.0).toFloat(),
            kelvin = o.optInt("kelvin", 3000).coerceIn(1800, 9000),
            lumens = o.optDouble("lumens", 1250.0).toFloat().coerceIn(200f, 5500f),
            intensityScale = o.optDouble("intensity", 1.0).toFloat().coerceIn(0f, 3f),
            range = o.optDouble("range", 6.5).toFloat().coerceIn(2f, 18f),
            innerConeRad = o.optDouble("innerConeRad", 0.34).toFloat().coerceIn(0.05f, 1.4f),
            outerConeRad = o.optDouble("outerConeRad", 0.92).toFloat().coerceIn(0.22f, 1.50f),
            enabled = o.optBoolean("enabled", true),
            castShadows = o.optBoolean("castShadows", cat != "table_lamp" && cat != "linear"),
          )
          userEntries[id] = entry
        }
      }
    }

    syncUserVisuals()
    rebuildFilamentRigs()
    Log.i(
      TAG,
      "InteriorArtificialLightSystem ready: imported=${importedEntries.size}, detected=${detectedEntries.size}, library=${libraryEntries.size}, user=${userEntries.size}",
    )
  }

  fun syncLibraryLamps(lamps: List<LibraryLampLight>) {
    val savedOverrides = loadSavedJson()?.optJSONObject("overrides")
    val nextIds = lamps.mapTo(HashSet()) { "lib_${it.instanceId}" }
    libraryEntries.keys.retainAll(nextIds)

    for (lamp in lamps) {
      val id = "lib_${lamp.instanceId}"
      val existing = libraryEntries[id]
      if (existing != null) {
        existing.x = lamp.x
        existing.y = lamp.y
        existing.z = lamp.z
        existing.dx = lamp.dx
        existing.dy = lamp.dy
        existing.dz = lamp.dz
      } else {
        val cat = if (lamp.title.lowercase().contains("stol")) "table_lamp" else "floor_lamp"
        val entry = LightEntry(
          id = id,
          name = lamp.title,
          source = "library",
          type = "spot",
          category = cat,
          x = lamp.x,
          y = lamp.y,
          z = lamp.z,
          dx = lamp.dx,
          dy = lamp.dy,
          dz = lamp.dz,
          kelvin = 2850,
          lumens = 1650f,
          intensityScale = 1.0f,
          range = 5.8f,
          innerConeRad = 0.42f,
          outerConeRad = 1.08f,
          enabled = true,
          castShadows = true,
        )
        savedOverrides?.optJSONObject(id)?.let { ov -> applyOverrideJson(entry, ov) }
        libraryEntries[id] = entry
      }
    }
    rebuildFilamentRigs()
    onLightsChanged()
  }

  fun updateMood(
    preset: String,
    fixtureGlow: Float,
    lampScale: Float,
    lampWarmth: Float,
    sunEntersPortal: Boolean,
  ) {
    currentPreset = preset
    currentFixtureGlow = fixtureGlow
    currentLampScale = lampScale.coerceIn(0f, 2.5f)
    currentLampWarmth = lampWarmth.coerceIn(0f, 1f)
    currentSunEnters = sunEntersPortal
    applyLiveIntensitiesAndColors()
  }

  fun setMode(nextMode: String): Map<String, Any?> {
    if (nextMode == "auto" || nextMode == "on" || nextMode == "off") {
      mode = nextMode
      saveState()
      applyLiveIntensitiesAndColors()
      onLightsChanged()
    }
    return getSnapshot()
  }

  fun setPlaceCategory(category: String?) {
    placingCategory = category?.takeIf { it in InteriorLightSpec.VALID_CATEGORIES }
    onLightsChanged()
  }

  fun placeAtSurface(
    category: String,
    hx: Float,
    hy: Float,
    hz: Float,
    nx: Float,
    ny: Float,
    nz: Float,
  ): Map<String, Any?> {
    val cat = if (category in InteriorLightSpec.VALID_CATEGORIES) category else "pendant"
    val (px, py, pz, dx, dy, dz) = resolvePlacementPose(cat, hx, hy, hz, nx, ny, nz)
    val id = "usr_${UUID.randomUUID().toString().take(8)}"
    val type = defaultTypeFor(cat)
    val entry = LightEntry(
      id = id,
      name = "${defaultTitleFor(cat)} ${userEntries.size + 1}",
      source = "user",
      type = type,
      category = cat,
      x = px,
      y = py,
      z = pz,
      dx = dx,
      dy = dy,
      dz = dz,
      kelvin = if (cat == "downlight" || cat == "linear") 3400 else 2850,
      lumens = defaultLumensFor(cat),
      intensityScale = 1.0f,
      range = if (cat == "chandelier" || cat == "linear") 7.5f else 6.0f,
      innerConeRad = if (cat == "spotlight" || cat == "downlight") 0.30f else 0.45f,
      outerConeRad = if (cat == "spotlight") 0.72f else if (cat == "downlight") 0.94f else 1.12f,
      enabled = true,
      castShadows = cat != "table_lamp" && cat != "linear",
    )
    userEntries[id] = entry
    selectedLightId = id
    syncUserVisuals()
    rebuildFilamentRigs()
    saveState()
    onLightsChanged()
    return getSnapshot()
  }

  fun selectByRenderable(entity: Int): Boolean {
    val id = renderableToLightId[entity] ?: return false
    selectedLightId = id
    syncSelectionRing()
    onLightsChanged()
    return true
  }

  fun selectLight(id: String?): Map<String, Any?> {
    selectedLightId = id?.takeIf { findEntry(it) != null }
    syncSelectionRing()
    return getSnapshot()
  }

  fun updateLight(
    id: String,
    enabled: Boolean?,
    castShadows: Boolean?,
    intensity: Float?,
    kelvin: Int?,
    outerConeDeg: Float?,
    dx: Float?,
    dy: Float?,
    dz: Float?,
    px: Float?,
    py: Float?,
    pz: Float?,
    category: String?,
  ): Map<String, Any?> {
    val entry = findEntry(id) ?: return getSnapshot()
    var topologyDirty = false
    enabled?.let { entry.enabled = it }
    castShadows?.let {
      if (entry.castShadows != it) {
        entry.castShadows = it
        topologyDirty = true
      }
    }
    intensity?.let { entry.intensityScale = it.coerceIn(0f, 3.5f) }
    kelvin?.let { entry.kelvin = it.coerceIn(1800, 9000) }
    outerConeDeg?.let {
      val rad = Math.toRadians(it.toDouble().coerceIn(18.0, 84.0)).toFloat()
      entry.outerConeRad = rad
      entry.innerConeRad = (rad * 0.44f).coerceIn(0.05f, rad * 0.90f)
      applyConeToLiveRig(id, entry)
    }
    if (px != null || py != null || pz != null) {
      entry.x = px ?: entry.x
      entry.y = py ?: entry.y
      entry.z = pz ?: entry.z
      updateLivePositionsAndVisuals(id, entry)
    }
    if (dx != null && dy != null && dz != null) {
      val len = sqrt(dx * dx + dy * dy + dz * dz).coerceAtLeast(1e-4f)
      entry.dx = dx / len; entry.dy = dy / len; entry.dz = dz / len
      updateLivePositionsAndVisuals(id, entry)
    }
    if (category != null && category in InteriorLightSpec.VALID_CATEGORIES && entry.category != category) {
      entry.category = category
      entry.type = defaultTypeFor(category)
      topologyDirty = true
      if (entry.source == "user") {
        userVisuals.remove(id)?.let(meshFactory::destroyVisual)
      }
    }
    syncUserVisuals()
    if (topologyDirty) rebuildFilamentRigs() else applyLiveIntensitiesAndColors()
    saveState()
    onLightsChanged()
    return getSnapshot()
  }

  fun updateCategory(
    category: String,
    enabled: Boolean?,
    intensity: Float?,
    kelvin: Int?,
  ): Map<String, Any?> {
    for (entry in activeOrderedEntries()) {
      if (entry.category != category) continue
      enabled?.let { entry.enabled = it }
      intensity?.let { entry.intensityScale = it.coerceIn(0f, 3.5f) }
      kelvin?.let { entry.kelvin = it.coerceIn(1800, 9000) }
    }
    applyLiveIntensitiesAndColors()
    saveState()
    onLightsChanged()
    return getSnapshot()
  }

  fun duplicateLight(id: String): Map<String, Any?> {
    val src = userEntries[id] ?: return getSnapshot()
    val nextId = "usr_${UUID.randomUUID().toString().take(8)}"
    val copy = src.copy(
      id = nextId,
      name = "${defaultTitleFor(src.category)} ${userEntries.size + 1}",
      x = src.x + 0.75f,
      z = src.z + 0.45f,
    )
    userEntries[nextId] = copy
    selectedLightId = nextId
    syncUserVisuals()
    rebuildFilamentRigs()
    saveState()
    onLightsChanged()
    return getSnapshot()
  }

  fun deleteLight(id: String): Map<String, Any?> {
    val removed = userEntries.remove(id)
    if (removed != null) {
      if (selectedLightId == id) selectedLightId = null
      syncUserVisuals()
      rebuildFilamentRigs()
      saveState()
      onLightsChanged()
    }
    return getSnapshot()
  }

  fun clearUserLights(): Map<String, Any?> {
    if (userEntries.isEmpty()) return getSnapshot()
    if (selectedLightId in userEntries) selectedLightId = null
    userEntries.clear()
    syncUserVisuals()
    rebuildFilamentRigs()
    saveState()
    onLightsChanged()
    return getSnapshot()
  }

  fun getSnapshot(): Map<String, Any?> {
    val all = activeOrderedEntries()
    val activeCnt = all.count { it.enabled && effectivePowerFor(it) > 0.02f }
    return mapOf(
      "mode" to mode,
      "placingCategory" to placingCategory,
      "selectedId" to selectedLightId,
      "activeCount" to activeCnt,
      "shadowCasters" to activeShadowCasterCount,
      "importedCount" to importedEntries.size,
      "detectedCount" to detectedEntries.size,
      "libraryCount" to libraryEntries.size,
      "userCount" to userEntries.size,
      "lights" to all.map { it.toSnapshotMap() },
    )
  }

  private fun activeOrderedEntries(): List<LightEntry> =
    ArrayList<LightEntry>(userEntries.size + libraryEntries.size + importedEntries.size + detectedEntries.size).apply {
      addAll(userEntries.values)
      addAll(libraryEntries.values)
      addAll(importedEntries.values)
      addAll(detectedEntries.values)
    }

  private fun findEntry(id: String): LightEntry? =
    userEntries[id] ?: libraryEntries[id] ?: importedEntries[id] ?: detectedEntries[id]

  private fun wantsSpotLight(entry: LightEntry): Boolean =
    entry.type == "spot" || entry.category == "downlight" || entry.category == "spotlight" ||
      entry.category == "pendant" || entry.category == "chandelier" || entry.category == "floor_lamp"

  private fun effectivePowerFor(entry: LightEntry): Float {
    if (!entry.enabled) return 0f
    val wantsSpot = wantsSpotLight(entry)
    val actuallyCastsShadows = if (liveRigs.isNotEmpty()) {
      liveRigs[entry.id]?.castingShadows == true
    } else {
      entry.castShadows && wantsSpot
    }
    val shadowlessLight = !actuallyCastsShadows && (entry.source == "detected" || wantsSpot)
    return when (mode) {
      "off" -> 0f
      "on" -> {
        val scale = if (shadowlessLight) 0.22f else 1.12f
        entry.intensityScale * scale
      }
      else -> {
        val isNightLike = currentPreset == "night" || currentPreset == "evening"
        val allowShadowlessDaylight = actuallyCastsShadows || isNightLike
        val autoGain = when (currentPreset) {
          "night" -> if (shadowlessLight) 0.14f else 1.75f
          "evening" -> if (shadowlessLight) 0.18f else 1.35f
          "golden" -> if (allowShadowlessDaylight) 0.32f else 0.0f
          "studio" -> if (allowShadowlessDaylight) 0.18f else 0.0f
          else -> if (!currentSunEnters && allowShadowlessDaylight) 0.24f else 0.0f
        }
        // User-added and library lamps remain visibly active in auto mode unless starved of shadows.
        val floorForAdded = if ((entry.source == "user" || entry.source == "library") && (actuallyCastsShadows || !wantsSpot)) 0.50f else 0f
        max(autoGain, floorForAdded) * entry.intensityScale
      }
    }
  }

  private fun rebuildFilamentRigs() {
    destroyLiveRigs()
    val candidates = activeOrderedEntries()
      .filter { it.enabled }
      .sortedWith(
        compareByDescending<LightEntry> { it.id == selectedLightId }
          .thenByDescending { it.source == "user" }
          .thenByDescending { it.source == "imported" }
          .thenByDescending { it.source == "library" }
          .thenByDescending { it.category == "chandelier" || it.category == "pendant" || it.category == "downlight" }
          .thenBy {
            // Prefer central overhead fixtures over far perimeter ones so dining/island pendants get shadow casters.
            val dx = it.x - roomCenter[0]
            val dz = it.z - roomCenter[2]
            dx * dx + dz * dz
          }
          .thenByDescending { it.lumens * it.intensityScale },
      )
      .take(MAX_ACTIVE_FILAMENT_LIGHTS)

    val chosenShadowIds = HashSet<String>()
    val chosenShadowEntries = mutableListOf<LightEntry>()
    for (entry in candidates) {
      if (!wantsSpotLight(entry) || !entry.castShadows) continue
      // Spread shadow casters spatially (>= 1.4m apart) so distinct room zones (dining, island, etc.) each cast soft shadows.
      val tooClose = chosenShadowEntries.any { prev ->
        val dx = prev.x - entry.x; val dz = prev.z - entry.z
        dx * dx + dz * dz < 1.4f * 1.4f
      }
      if (!tooClose && chosenShadowEntries.size < MAX_FIXTURE_SHADOW_CASTERS) {
        chosenShadowEntries.add(entry)
        chosenShadowIds.add(entry.id)
      }
    }
    for (entry in candidates) {
      if (chosenShadowEntries.size >= MAX_FIXTURE_SHADOW_CASTERS) break
      if (wantsSpotLight(entry) && entry.castShadows && entry.id !in chosenShadowIds) {
        chosenShadowEntries.add(entry)
        chosenShadowIds.add(entry.id)
      }
    }

    for (entry in candidates) {
      val wantsSpot = wantsSpotLight(entry)
      val shadowSlot = chosenShadowEntries.indexOf(entry)
      val canShadow = wantsSpot && entry.castShadows && shadowSlot >= 0
      val isHeroCaster = shadowSlot in 0..1

      val keyType = if (wantsSpot) LightManager.Type.FOCUSED_SPOT else LightManager.Type.POINT
      val keyEntity = EntityManager.get().create()
      val keyBuilder = LightManager.Builder(keyType)
        .color(1f, 0.9f, 0.78f)
        .intensity(0f)
        .position(entry.x, entry.y, entry.z)
        .falloff(max(entry.range, roomHalf[1] * 2.4f))
      if (wantsSpot) {
        val outer = entry.outerConeRad.coerceIn(0.22f, 1.48f)
        val inner = entry.innerConeRad.coerceIn(0.05f, outer * 0.90f)
        keyBuilder.direction(entry.dx, entry.dy, entry.dz)
          .spotLightCone(inner, outer)
          .castShadows(canShadow)
        if (canShadow) {
          keyBuilder.shadowOptions(ShadowSystemModule.buildInteriorFixtureShadowOptions(entry.range, isHero = isHeroCaster))
        }
      } else {
        keyBuilder.castShadows(false)
      }
      keyBuilder.build(engine, keyEntity)
      scene.addEntity(keyEntity)

      // Chandeliers, pendants, and floor lamps add a subtle shadowless warm upward/ambient bounce point
      // so the ceiling & upper walls catch realistic indirect light just like real fixtures!
      var fillEntity = 0
      if (wantsSpot && (entry.category == "chandelier" || entry.category == "pendant" || entry.category == "floor_lamp")) {
        fillEntity = EntityManager.get().create()
        LightManager.Builder(LightManager.Type.POINT)
          .color(1f, 0.9f, 0.78f)
          .intensity(0f)
          .position(entry.x, (entry.y + 0.08f).coerceAtMost(roomCeilingY - 0.06f), entry.z)
          .falloff(max(entry.range * 1.15f, 6.5f))
          .castShadows(false)
          .build(engine, fillEntity)
        scene.addEntity(fillEntity)
      }

      liveRigs[entry.id] = LiveRigItem(keyEntity, fillEntity, canShadow)
    }

    applyLiveIntensitiesAndColors()
  }

  private fun applyLiveIntensitiesAndColors() {
    val lm = engine.lightManager
    val warmthShift = (currentLampWarmth - 0.72f) * 850f
    for ((id, rig) in liveRigs) {
      val entry = findEntry(id) ?: continue
      val power = effectivePowerFor(entry) * currentLampScale
      val effKelvin = (entry.kelvin - warmthShift.toInt()).coerceIn(1900, 8500)
      val rgb = InteriorLightExtractor.kelvinToLinearRgb(effKelvin)
      val baseLumens = (entry.lumens / 1000f) * 8200f * refD2
      val keyIntensity = if (rig.fillLight != 0) baseLumens * 1.22f * power else baseLumens * 1.12f * power

      lm.getInstance(rig.keyLight).takeIf { it != 0 }?.let { inst ->
        lm.setColor(inst, rgb[0], rgb[1], rgb[2])
        lm.setIntensity(inst, keyIntensity.coerceAtLeast(0f))
        lm.setPosition(inst, entry.x, entry.y, entry.z)
        if (lm.getType(inst).let { it == LightManager.Type.FOCUSED_SPOT || it == LightManager.Type.SPOT }) lm.setDirection(inst, entry.dx, entry.dy, entry.dz)
      }
      if (rig.fillLight != 0) {
        lm.getInstance(rig.fillLight).takeIf { it != 0 }?.let { fInst ->
          lm.setColor(fInst, rgb[0], rgb[1], rgb[2])
          lm.setIntensity(fInst, (baseLumens * 0.075f * power).coerceAtLeast(0f))
          lm.setPosition(fInst, entry.x, (entry.y + 0.08f).coerceAtMost(roomCeilingY - 0.06f), entry.z)
        }
      }
    }

    for ((id, visual) in userVisuals) {
      val entry = userEntries[id] ?: continue
      val power = effectivePowerFor(entry) * currentLampScale
      val effKelvin = (entry.kelvin - warmthShift.toInt()).coerceIn(1900, 8500)
      val rgb = InteriorLightExtractor.kelvinToLinearRgb(effKelvin)
      meshFactory.updateBulbGlow(visual, rgb[0], rgb[1], rgb[2], (power * 3.4f).coerceIn(0f, 8f))
    }
    syncSelectionRing()
  }

  private fun applyConeToLiveRig(id: String, entry: LightEntry) {
    val rig = liveRigs[id] ?: return
    val lm = engine.lightManager
    lm.getInstance(rig.keyLight).takeIf { it != 0 && lm.getType(it).let { t -> t == LightManager.Type.FOCUSED_SPOT || t == LightManager.Type.SPOT } }?.let { inst ->
      val outer = entry.outerConeRad.coerceIn(0.22f, 1.48f)
      val inner = entry.innerConeRad.coerceIn(0.05f, outer * 0.90f)
      lm.setSpotLightCone(inst, inner, outer)
    }
  }

  private fun updateLivePositionsAndVisuals(id: String, entry: LightEntry) {
    val rig = liveRigs[id]
    val lm = engine.lightManager
    if (rig != null) {
      lm.getInstance(rig.keyLight).takeIf { it != 0 }?.let { inst ->
        lm.setPosition(inst, entry.x, entry.y, entry.z)
        if (lm.getType(inst).let { it == LightManager.Type.FOCUSED_SPOT || it == LightManager.Type.SPOT }) lm.setDirection(inst, entry.dx, entry.dy, entry.dz)
      }
      if (rig.fillLight != 0) {
        lm.getInstance(rig.fillLight).takeIf { it != 0 }?.let { fInst ->
          lm.setPosition(fInst, entry.x, (entry.y + 0.08f).coerceAtMost(roomCeilingY - 0.06f), entry.z)
        }
      }
    }
    userVisuals[id]?.let { v ->
      meshFactory.updateVisualTransform(v, entry.x, entry.y, entry.z, entry.dx, entry.dy, entry.dz, entry.category)
    }
    syncSelectionRing()
  }

  private fun syncUserVisuals() {
    val stale = userVisuals.keys.filter { it !in userEntries }
    for (id in stale) {
      userVisuals.remove(id)?.let { v ->
        renderableToLightId.remove(v.entity)
        meshFactory.destroyVisual(v)
      }
    }
    for ((id, entry) in userEntries) {
      val visual = userVisuals[id] ?: meshFactory.createFixtureVisual(entry.category)?.also { created ->
        userVisuals[id] = created
        renderableToLightId[created.entity] = id
      }
      if (visual != null) {
        meshFactory.updateVisualTransform(visual, entry.x, entry.y, entry.z, entry.dx, entry.dy, entry.dz, entry.category)
      }
    }
    syncSelectionRing()
  }

  private fun syncSelectionRing() {
    val sel = selectedLightId?.let { userEntries[it] }
    if (sel == null) {
      meshFactory.syncSelectionRing(false, 0f, 0f, 0f)
    } else {
      meshFactory.syncSelectionRing(true, sel.x, sel.y - 0.03f, sel.z)
    }
  }

  private data class PlacementPose(val x: Float, val y: Float, val z: Float, val dx: Float, val dy: Float, val dz: Float)

  private fun resolvePlacementPose(
    category: String,
    hx: Float,
    hy: Float,
    hz: Float,
    nx: Float,
    ny: Float,
    nz: Float,
  ): PlacementPose {
    val ceilingTap = ny < -0.55f || hy >= roomCeilingY - 0.35f
    val wallTap = abs(ny) < 0.45f && hy > roomFloorY + 0.35f && hy < roomCeilingY - 0.25f
    return when (category) {
      "downlight" -> {
        val py = if (ceilingTap) hy - 0.03f else (roomCeilingY - 0.05f)
        PlacementPose(hx, py, hz, 0f, -1f, 0f)
      }
      "chandelier" -> {
        val py = (if (ceilingTap) hy - 0.38f else (roomCeilingY - 0.42f)).coerceAtLeast(roomFloorY + 1.85f)
        PlacementPose(hx, py, hz, 0f, -1f, 0f)
      }
      "pendant" -> {
        val py = (if (ceilingTap) hy - 0.50f else max(hy + 1.05f, roomCeilingY - 0.65f)).coerceAtMost(roomCeilingY - 0.22f)
        PlacementPose(hx, py, hz, 0f, -1f, 0f)
      }
      "linear" -> {
        val py = if (wallTap) hy else (roomCeilingY - 0.06f)
        val px = if (wallTap) hx + nx * 0.06f else hx
        val pz = if (wallTap) hz + nz * 0.06f else hz
        PlacementPose(px, py, pz, 0f, -1f, 0f)
      }
      "sconce" -> {
        val px = hx + nx * 0.09f
        val pz = hz + nz * 0.09f
        val py = hy.coerceIn(roomFloorY + 1.15f, roomCeilingY - 0.25f)
        val dx = (nx * 0.52f).coerceIn(-0.6f, 0.6f)
        val dz = (nz * 0.52f).coerceIn(-0.6f, 0.6f)
        val len = sqrt(dx * dx + 0.85f * 0.85f + dz * dz)
        PlacementPose(px, py, pz, dx / len, -0.85f / len, dz / len)
      }
      "floor_lamp" -> {
        val py = (minOf(hy, roomFloorY + 0.15f) + 1.54f).coerceAtMost(roomCeilingY - 0.25f)
        PlacementPose(hx, py, hz, 0f, -1f, 0f)
      }
      "table_lamp" -> {
        val py = (hy + 0.24f).coerceAtMost(roomCeilingY - 0.25f)
        PlacementPose(hx, py, hz, 0f, -1f, 0f)
      }
      else -> {
        // spotlight aimed diagonally toward room floor center
        val py = if (ceilingTap) hy - 0.10f else max(hy + 0.35f, roomCeilingY - 0.20f)
        val aimX = roomCenter[0] - hx
        val aimY = roomFloorY - py
        val aimZ = roomCenter[2] - hz
        val len = sqrt(aimX * aimX + aimY * aimY + aimZ * aimZ).coerceAtLeast(1e-4f)
        PlacementPose(hx, py, hz, aimX / len, aimY / len, aimZ / len)
      }
    }
  }

  private fun defaultTitleFor(category: String): String = when (category) {
    "chandelier" -> "Lyustra"
    "pendant" -> "Osma chiroq"
    "downlight" -> "Shift spoti"
    "sconce" -> "Devor bra"
    "floor_lamp" -> "Torsher"
    "table_lamp" -> "Stol chirog‘i"
    "linear" -> "LED lenta"
    else -> "Proyektor"
  }

  private fun defaultTypeFor(category: String): String = when (category) {
    "table_lamp", "linear" -> "point"
    else -> "spot"
  }

  private fun defaultLumensFor(category: String): Float = when (category) {
    "chandelier" -> 1650f
    "pendant" -> 1250f
    "downlight" -> 1150f
    "spotlight" -> 1350f
    "floor_lamp" -> 1050f
    "sconce" -> 820f
    "linear" -> 950f
    else -> 680f
  }

  private fun applyOverrideJson(entry: LightEntry, ov: JSONObject) {
    if (ov.has("enabled")) entry.enabled = ov.optBoolean("enabled", entry.enabled)
    if (ov.has("castShadows")) entry.castShadows = ov.optBoolean("castShadows", entry.castShadows)
    if (ov.has("intensity")) entry.intensityScale = ov.optDouble("intensity", entry.intensityScale.toDouble()).toFloat().coerceIn(0f, 3.5f)
    if (ov.has("kelvin")) entry.kelvin = ov.optInt("kelvin", entry.kelvin).coerceIn(1800, 9000)
    if (ov.has("outerConeRad")) {
      val rad = ov.optDouble("outerConeRad", entry.outerConeRad.toDouble()).toFloat().coerceIn(0.22f, 1.50f)
      entry.outerConeRad = rad
      entry.innerConeRad = (rad * 0.44f).coerceIn(0.05f, rad * 0.90f)
    }
    if (ov.has("category")) {
      val cat = ov.optString("category")
      if (cat in InteriorLightSpec.VALID_CATEGORIES) entry.category = cat
    }
  }

  private fun loadSavedJson(): JSONObject? {
    val raw = prefs.getString(storageKey, null) ?: return null
    return runCatching { JSONObject(raw) }.getOrNull()
  }

  private fun saveState() {
    val overrides = JSONObject()
    for (e in importedEntries.values + detectedEntries.values + libraryEntries.values) {
      overrides.put(
        e.id,
        JSONObject()
          .put("enabled", e.enabled)
          .put("castShadows", e.castShadows)
          .put("intensity", e.intensityScale.toDouble())
          .put("kelvin", e.kelvin)
          .put("outerConeRad", e.outerConeRad.toDouble())
          .put("category", e.category),
      )
    }
    val userArr = JSONArray()
    for (u in userEntries.values) {
      userArr.put(
        JSONObject()
          .put("id", u.id)
          .put("name", u.name)
          .put("category", u.category)
          .put("type", u.type)
          .put("x", u.x.toDouble())
          .put("y", u.y.toDouble())
          .put("z", u.z.toDouble())
          .put("dx", u.dx.toDouble())
          .put("dy", u.dy.toDouble())
          .put("dz", u.dz.toDouble())
          .put("kelvin", u.kelvin)
          .put("lumens", u.lumens.toDouble())
          .put("intensity", u.intensityScale.toDouble())
          .put("range", u.range.toDouble())
          .put("innerConeRad", u.innerConeRad.toDouble())
          .put("outerConeRad", u.outerConeRad.toDouble())
          .put("enabled", u.enabled)
          .put("castShadows", u.castShadows),
      )
    }
    val root = JSONObject()
      .put("mode", mode)
      .put("overrides", overrides)
      .put("userLights", userArr)
    prefs.edit().putString(storageKey, root.toString()).apply()
  }

  private fun destroyLiveRigs() {
    for (rig in liveRigs.values) {
      scene.removeEntity(rig.keyLight)
      engine.destroyEntity(rig.keyLight)
      EntityManager.get().destroy(rig.keyLight)
      if (rig.fillLight != 0) {
        scene.removeEntity(rig.fillLight)
        engine.destroyEntity(rig.fillLight)
        EntityManager.get().destroy(rig.fillLight)
      }
    }
    liveRigs.clear()
  }

  fun destroy() {
    destroyLiveRigs()
    for (v in userVisuals.values) {
      renderableToLightId.remove(v.entity)
      meshFactory.destroyVisual(v)
    }
    userVisuals.clear()
    meshFactory.destroy()
  }
}
