package com.example.viewer_flutter.renderer.viewport

import android.content.SharedPreferences
import com.example.viewer_flutter.renderer.contracts.WALK_EYE_HEIGHT
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin

internal data class VisualizationCameraBookmark(
  val id: String,
  val name: String,
  val pose: VisualizationCameraPose,
  val saved: Boolean = false,
) {
  fun message(): Map<String, Any> = mapOf("id" to id, "name" to name, "saved" to saved)
}

internal class VisualizationCameraBookmarks(
  private val preferences: SharedPreferences,
  private val modelKey: String,
  private val defaults: List<VisualizationCameraBookmark>,
) {
  private val custom = mutableListOf<VisualizationCameraBookmark>()

  init {
    val json = runCatching { JSONArray(preferences.getString(modelKey, "[]")) }.getOrNull()
    for (index in 0 until (json?.length() ?: 0)) {
      val row = json?.optJSONObject(index) ?: continue
      val pose = row.optJSONArray("pose")?.let(VisualizationCameraPose::fromJson) ?: continue
      custom.add(VisualizationCameraBookmark(row.getString("id"), row.getString("name"), pose, saved = true))
    }
  }

  fun all() = defaults + custom
  fun tour() = (if (custom.size >= 2) custom else defaults).map { it.pose }

  fun save(name: String?, pose: VisualizationCameraPose) {
    val next = generateSequence(1) { it + 1 }.first { n -> custom.none { it.id == "saved-$n" } }
    custom.add(VisualizationCameraBookmark(
      "saved-$next", name?.trim()?.take(48)?.ifEmpty { null } ?: "Rakurs $next", pose, saved = true,
    ))
    store()
  }

  fun remove(id: String) {
    if (custom.removeAll { it.id == id }) store()
  }

  private fun store() {
    val json = JSONArray()
    for (entry in custom) {
      json.put(JSONObject().put("id", entry.id).put("name", entry.name).put("pose", entry.pose.toJson()))
    }
    preferences.edit().putString(modelKey, json.toString()).apply()
  }
}

internal fun entranceCamera(x: Double, floor: Double, z: Double, halfZ: Float, exterior: Boolean): VisualizationCameraPose {
  val standOff = if (exterior) (halfZ * 0.42 + 2.8).coerceIn(3.5, 16.0) else 0.0
  return VisualizationCameraPose(
    x = x,
    y = floor + WALK_EYE_HEIGHT,
    z = z + if (exterior) halfZ + standOff else 0.0,
    yaw = PI / 2.0,
    pitch = if (exterior) -0.04 else 0.0,
    focusDistance = 4.0,
    walk = true,
  )
}
