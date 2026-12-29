package com.example.viewer_flutter.renderer.materials

import android.content.SharedPreferences
import android.opengl.Matrix
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.FilamentAsset
import org.json.JSONObject
import kotlin.math.abs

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
) {
  private data class Slot(
    val entity: Int,
    val index: Int,
    val primitive: VisualizationGlbMaterials.Primitive,
    val original: MaterialInstance,
  )
  private data class Applied(val preset: MaterialDefinition, val finish: MaterialFinish, val instance: MaterialInstance)
  private data class Preview(
    val id: Int,
    val preset: MaterialDefinition,
    val finish: MaterialFinish,
    val instance: MaterialInstance,
    val startedNs: Long,
    val seed: Float,
  )

  private val renderables = engine.renderableManager
  private val entities = mutableMapOf<Int, List<Slot>>()
  private val groups = mutableMapOf<Int, MutableList<Slot>>()
  private val overrides = mutableMapOf<Int, Applied>()
  private val key = "materials_v2:${layout.fingerprint}:$modelKey"
  private var preview: Preview? = null

  init {
    for (entity in asset.renderableEntities) {
      val instance = renderables.getInstance(entity)
      if (instance == 0) continue
      val originals = List(renderables.getPrimitiveCount(instance)) {
        renderables.getMaterialInstanceAt(instance, it)
      }
      val names = importedNames[entity] ?: continue
      val primitives = layout.primitives(asset.getName(entity).orEmpty(), names) ?: continue
      val slots = primitives.mapIndexed { index, primitive ->
        Slot(entity, index, primitive, originals[index]).also {
          groups.getOrPut(primitive.material) { mutableListOf() }.add(it)
        }
      }
      entities[entity] = slots
    }
    val saved = preferences?.getString(key, null)
    if (saved != null) {
      runCatching { JSONObject(saved) }.getOrNull()?.let { json ->
        for (name in json.keys()) {
          val id = name.toIntOrNull() ?: continue
          val stored = json.optJSONObject(name)
          val preset = ViewportMaterial.find(stored?.optString("preset") ?: json.optString(name)) ?: continue
          val finish = MaterialFinish.from(stored?.optDouble("scale"), stored?.optDouble("relief"),
            stored?.optDouble("roughness"), stored?.optDouble("wear"), stored?.optDouble("dirt"))
          replace(id, preset, finish)
        }
      }
    }
  }

  fun giPrimitives(entity: Int) = entities[entity]?.map { it.primitive }
  fun giPreset(id: Int) = overrides[id]?.preset

  fun select(entity: Int, origin: FloatArray, direction: FloatArray, depth: Float): Map<String, Any>? {
    val slots = entities[entity]?.takeIf { it.isNotEmpty() } ?: return null
    val id = if (slots.all { it.primitive.material == slots.first().primitive.material }) {
      slots.first().primitive.material
    } else {
      val transforms = engine.transformManager
      val inverse = FloatArray(16)
      val world = transforms.getWorldTransform(transforms.getInstance(entity), FloatArray(16))
      if (!Matrix.invertM(inverse, 0, world, 0)) return null
      val localOrigin = FloatArray(4)
      val localDirection = FloatArray(4)
      Matrix.multiplyMV(localOrigin, 0, inverse, 0, origin, 0)
      Matrix.multiplyMV(localDirection, 0, inverse, 0, direction, 0)
      var nearest: Slot? = null
      var error = Float.POSITIVE_INFINITY
      for (slot in slots) {
        val hit = layout.hit(slot.primitive, localOrigin, localDirection, depth) ?: continue
        val distance = if (depth.isFinite()) abs(hit - depth) else hit
        if (distance < error) {
          nearest = slot
          error = distance
        }
      }
      val tolerance = maxOf(0.03f, abs(depth) * 0.025f)
      if (depth.isFinite() && error > tolerance) return null
      nearest?.primitive?.material ?: return null
    }
    return selection(id)
  }

  fun apply(id: Int, presetId: String?, finish: MaterialFinish?): Map<String, Any>? {
    val preset = if (presetId == null) null else ViewportMaterial.find(presetId) ?: return null
    preview?.let { current ->
      if (current.id == id && current.preset == preset) {
        val previous = overrides[id]
        overrides[id] = Applied(current.preset, current.finish, current.instance)
        preview = null
        previous?.takeUnless { it.instance === current.instance }?.let {
          library.release(it.instance, it.preset, it.finish)
        }
        library.setPreview(current.instance, 1f, current.seed, active = false)
        persist()
        updateShadows(id)
        return selection(id)
      }
      cancelPreview()
    }
    val settings = finish ?: overrides[id]?.takeIf { it.preset == preset }?.finish ?: MaterialFinish()
    val previous = overrides[id]
    if (previous != null && previous.preset == preset && preset.optical == null &&
      !library.isSharedDefault(previous.instance, preset)
    ) {
      if (previous.finish != settings) {
        library.updateFinish(previous.instance, preset, settings)
        overrides[id] = previous.copy(finish = settings)
        persist()
      }
      return selection(id)
    }
    if (!replace(id, preset, settings)) return null
    persist()
    return selection(id)
  }

  fun preview(id: Int, presetId: String): Map<String, Any>? {
    val preset = ViewportMaterial.find(presetId) ?: return null
    val current = preview
    if (current?.id == id && current.preset == preset) return selection(id)
    cancelPreview()
    val settings = overrides[id]?.takeIf { it.preset == preset }?.finish ?: MaterialFinish()
    val material = library.previewInstance(preset, settings) ?: return null
    val seed = ((id * 0.173f) + (preset.id.hashCode() and 0x7fffffff) * 0.00017f)
      .let { value -> value - value.toInt() }
    preview = Preview(id, preset, settings, material, System.nanoTime(), seed)
    attach(id, material)
    library.setPreview(material, 0f, seed, active = true)
    return selection(id)
  }

  fun cancelPreview() {
    val current = preview ?: return
    attach(current.id, overrides[current.id]?.instance)
    library.releasePreview(current.instance, current.preset)
    preview = null
    updateShadows(current.id)
  }

  fun stepPreview(frameTimeNanos: Long): Boolean {
    val current = preview ?: return false
    val progress = ((frameTimeNanos - current.startedNs).toFloat() / 380_000_000f)
      .coerceIn(0f, 1f)
    library.setPreview(current.instance, progress, current.seed, active = progress < 0.999f)
    return progress < 0.999f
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
      put("name", if (id < 0) "Standart material" else layout.name(id))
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

  private fun replace(id: Int, preset: MaterialDefinition?, settings: MaterialFinish): Boolean {
    val slots = groups[id] ?: return false
    val finish = if (preset?.optical == null) settings else MaterialFinish()
    val previous = overrides[id]
    if (previous?.preset == preset && (preset == null || previous?.finish == finish)) return true
    if (preset != null && slots.any { slot ->
      val instance = renderables.getInstance(slot.entity)
      VertexBuffer.VertexAttribute.TANGENTS !in renderables.getEnabledAttributesAt(instance, slot.index)
    }) return false
    val material = if (preset == null) null else library.instance(preset, finish) ?: return false
    val affected = mutableSetOf<Int>()
    for (slot in slots) {
      val instance = renderables.getInstance(slot.entity)
      val replacement = material ?: slot.original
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
    preview?.let { library.releasePreview(it.instance, it.preset) }
    overrides.values.forEach { library.release(it.instance, it.preset, it.finish) }
  }

  private fun attach(id: Int, material: MaterialInstance?) {
    val slots = groups[id] ?: return
    for (slot in slots) {
      val instance = renderables.getInstance(slot.entity)
      renderables.setMaterialInstanceAt(instance, slot.index, material ?: slot.original)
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
      "LumenWater", "LumenGlazing", "LumenAutoFacade", "LumenAutoPlaza", "LumenScannedPbr", "LumenArchitecturalPbr",
    )
  }
}
