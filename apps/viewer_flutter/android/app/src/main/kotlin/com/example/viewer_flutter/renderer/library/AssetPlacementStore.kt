package com.example.viewer_flutter.renderer.library

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * Persists placed library asset transforms per scene key in SharedPreferences.
 */
internal class AssetPlacementStore(
  private val context: Context,
  private val sceneKey: String,
) {
  companion object {
    private const val PREFS_NAME = "lumen_placed_assets_v1"
  }

  data class SavedPlacement(
    val instanceId: String,
    val assetId: String,
    val x: Float,
    val y: Float,
    val z: Float,
    val rotYDeg: Float,
    val scale: Float,
  )

  fun load(defaultScale: Float): List<SavedPlacement> {
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    val raw = prefs.getString(sceneKey, null) ?: return emptyList()
    val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
    val result = ArrayList<SavedPlacement>(arr.length())
    for (i in 0 until arr.length()) {
      val obj = arr.optJSONObject(i) ?: continue
      val assetId = obj.optString("assetId")
      if (assetId.isBlank()) continue
      result.add(
        SavedPlacement(
          instanceId = obj.optString("instanceId").ifBlank { UUID.randomUUID().toString() },
          assetId = assetId,
          x = obj.optDouble("x", 0.0).toFloat(),
          y = obj.optDouble("y", 0.0).toFloat(),
          z = obj.optDouble("z", 0.0).toFloat(),
          rotYDeg = obj.optDouble("rotY", 0.0).toFloat(),
          scale = obj.optDouble("scale", defaultScale.toDouble()).toFloat().coerceIn(0.15f, 20f),
        ),
      )
    }
    return result
  }

  fun save(instances: Collection<PlacedInstance>) {
    val arr = JSONArray()
    for (p in instances) {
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
}
