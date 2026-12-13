package com.example.viewer_flutter

import android.content.SharedPreferences
import android.opengl.Matrix
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.FilamentAsset
import org.json.JSONObject
import java.io.InputStream
import kotlin.math.abs

internal class VisualizationMaterialEditor(
  private val engine: Engine,
  asset: FilamentAsset,
  private val layout: VisualizationGlbMaterials,
  optics: VisualizationOptics,
  private val preferences: SharedPreferences?,
  modelKey: String,
  private val shadowCasters: Set<Int>,
  importedNames: Map<Int, List<String>>,
  openMaterialAsset: ((String) -> InputStream)?,
) {
  private data class Slot(
    val entity: Int,
    val index: Int,
    val primitive: VisualizationGlbMaterials.Primitive,
    val original: MaterialInstance,
  )

  private val renderables = engine.renderableManager
  private val library = VisualizationMaterialLibrary(engine, optics, openMaterialAsset)
  private val entities = mutableMapOf<Int, List<Slot>>()
  private val groups = mutableMapOf<Int, MutableList<Slot>>()
  private val overrides = mutableMapOf<Int, ViewportMaterial>()
  private val key = "materials:${layout.fingerprint}:$modelKey"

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
          val preset = ViewportMaterial.find(json.optString(name)) ?: continue
          replace(id, preset)
        }
      }
    }
  }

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

  fun apply(id: Int, presetId: String?): Map<String, Any>? {
    val preset = if (presetId == null) null else ViewportMaterial.find(presetId) ?: return null
    if (!replace(id, preset)) return null
    val json = JSONObject()
    for ((slot, value) in overrides) json.put(slot.toString(), value.id)
    preferences?.edit()?.putString(key, json.toString())?.apply()
    return selection(id)
  }

  private fun selection(id: Int): Map<String, Any> {
    val slots = groups.getValue(id)
    return buildMap {
      put("id", id)
      put("name", if (id < 0) "Standart material" else layout.name(id))
      put("count", slots.size)
      overrides[id]?.let { put("preset", it.id) }
    }
  }

  private fun replace(id: Int, preset: ViewportMaterial?): Boolean {
    val slots = groups[id] ?: return false
    val material = if (preset == null) null else library.instance(preset) ?: return false
    if (material != null && slots.any { slot ->
      val instance = renderables.getInstance(slot.entity)
      VertexBuffer.VertexAttribute.TANGENTS !in renderables.getEnabledAttributesAt(instance, slot.index)
    }) return false
    val affected = mutableSetOf<Int>()
    for (slot in slots) {
      val instance = renderables.getInstance(slot.entity)
      val replacement = material ?: slot.original
      renderables.setMaterialInstanceAt(instance, slot.index, replacement)
      affected.add(slot.entity)
    }
    if (preset == null) overrides.remove(id) else overrides[id] = preset
    for (entity in affected) {
      val instance = renderables.getInstance(entity)
      val castsShadow = entity in shadowCasters && entities[entity].orEmpty().any { slot ->
        val active = overrides[slot.primitive.material]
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

  fun destroy() = library.destroy()
}
