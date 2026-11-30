package com.example.viewer_flutter

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.max
import kotlin.math.min

internal data class ScenePoint(val x: Double, val y: Double, val z: Double)
internal data class SceneBounds(val min: ScenePoint, val max: ScenePoint)
internal class SceneMesh(
  positions: List<ScenePoint> = emptyList(),
  indices: List<Int> = emptyList(),
  val flatPositions: FloatArray? = null,
  val intIndices: IntArray? = null,
) {
  private val _positions: List<ScenePoint> = positions
  private val _indices: List<Int> = indices

  val vertexCount: Int
    get() {
      if (_positions.isNotEmpty()) return _positions.size
      if (flatPositions != null) return flatPositions.size / 3
      return 0
    }

  val indexCount: Int
    get() {
      if (_indices.isNotEmpty()) return _indices.size
      if (intIndices != null) return intIndices.size
      return 0
    }

  val positions: List<ScenePoint> by lazy {
    if (_positions.isNotEmpty()) return@lazy _positions
    val fp = flatPositions ?: return@lazy emptyList()
    val count = fp.size / 3
    val list = ArrayList<ScenePoint>(count)
    var i = 0
    while (i <= fp.size - 3) {
      list.add(ScenePoint(fp[i].toDouble(), fp[i + 1].toDouble(), fp[i + 2].toDouble()))
      i += 3
    }
    list
  }

  val indices: List<Int> by lazy {
    if (_indices.isNotEmpty()) return@lazy _indices
    val ii = intIndices ?: return@lazy emptyList()
    val list = ArrayList<Int>(ii.size)
    for (element in ii) {
      list.add(element)
    }
    list
  }

  override fun equals(other: Any?): Boolean {
    if (this === other) return true
    if (other !is SceneMesh) return false
    return positions == other.positions && indices == other.indices
  }

  override fun hashCode(): Int {
    var result = positions.hashCode()
    result = 31 * result + indices.hashCode()
    return result
  }
}
internal data class SceneFeatureEdge(
  val start: ScenePoint,
  val end: ScenePoint,
  val role: String,
)
internal data class SceneLevel(
  val levelId: Long,
  val name: String,
  val elevationMeters: Double,
)

internal data class SceneObject(
  val elementId: Long?,
  val kind: String,
  val levelId: Long?,
  val selectable: Boolean,
  val visibleByDefault: Boolean,
  val revision: Int,
  val bounds: SceneBounds,
  val mesh: SceneMesh,
  val featureEdges: List<SceneFeatureEdge>,
  val materialCategory: String,
  val metadata: Map<String, String>,
)

internal data class SceneState(
  val sceneVersion: Int,
  val units: String,
  val coordinateSystem: String,
  val objectCount: Int,
  val vertexCount: Int,
  val indexCount: Int,
  val levels: List<SceneLevel>,
  val objects: List<SceneObject>,
  // Large compatibility scenes may intentionally carry bounds-only proxy
  // geometry. Their faces are still useful for a complete campus overview;
  // the native renderer derives only a bounded box-outline pass from these
  // bounds so edge readability does not require retaining a second full mesh.
  val proxyGeometry: Boolean = false,
)

internal fun normalizeKind(value: String): String {
  val trimmed = value.trim().lowercase()
  return when (trimmed) {
    "floorsystem" -> "floor"
    "ceilingsystem" -> "ceiling"
    "opening" -> "door"
    // External mesh importers use several names for the same renderable
    // category. Keep the viewport's visibility, material and edge passes on
    // the single generic-mesh path instead of treating FBX as an unknown BIM
    // category that gets filtered out by the architectural kind mask.
    "fbx", "fbxmesh", "fbxmodel", "fbximport", "fbx_import", "mesh",
    "meshmodel", "imported", "importedmesh", "importedmodel", "model3d",
    "external", "externalmesh", "foreignmesh" -> "proxy"
    else -> if (trimmed.isEmpty()) "unknown" else trimmed
  }
}

internal fun resolveVisualKind(kind: String, metadata: Map<String, String> = emptyMap()): String {
  val normalized = normalizeKind(kind)
  if (normalized != "proxy" && normalized != "unknown" && normalized != "generic") {
    return normalized
  }
  val cat = metadata["category"]?.trim()?.lowercase() ?: ""
  val fam = metadata["family_name"]?.trim()?.lowercase() ?: ""
  return when {
    cat.contains("wall") || fam.contains("wall") -> "wall"
    cat.contains("door") || fam.contains("door") -> "door"
    cat.contains("window") || fam.contains("window") -> "window"
    cat.contains("column") || fam.contains("column") -> "column"
    cat.contains("stair") || fam.contains("stair") -> "stair"
    cat.contains("floor") || cat.contains("slab") || fam.contains("floor") || fam.contains("slab") -> "floor"
    cat.contains("roof") || fam.contains("roof") -> "roof"
    cat.contains("ceiling") || fam.contains("ceiling") -> "ceiling"
    cat.contains("railing") || fam.contains("railing") -> "railing"
    cat.contains("furniture") || cat.contains("casework") || cat.contains("chair") ||
      cat.contains("table") || cat.contains("desk") || fam.contains("furniture") ||
      fam.contains("casework") || fam.contains("table") || fam.contains("desk") ||
      fam.contains("chair") -> "furniture"
    else -> normalized
  }
}

internal fun toSceneObject(
  entry: Any?,
  warnings: MutableList<String> = mutableListOf(),
): SceneObject? {
  val objectMap = entry as? Map<*, *> ?: return null
  val mesh = parseMesh(objectMap["mesh"], warnings)
  val bounds = parseBounds(objectMap["bounds"]) ?: boundsFromPoints(mesh.positions)
  return SceneObject(
    elementId = toLong(objectMap["element_id"]),
    kind = toStringValue(objectMap["kind"], "Unknown"),
    levelId = toLong(objectMap["level_id"]),
    selectable = objectMap["selectable"] != false,
    visibleByDefault = objectMap["visible_by_default"] != false,
    revision = toInt(objectMap["revision"]) ?: 0,
    bounds = if (isFinite(bounds)) bounds else SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0)),
    mesh = mesh,
    featureEdges = parseFeatureEdges(
      objectMap["flat_feature_edges"] ?: objectMap["feature_edges"] ?: objectMap["featureEdges"]
    ),
    materialCategory = toStringValue(objectMap["material_category"], "generic"),
    metadata = (objectMap["metadata"] as? Map<*, *>)
      ?.entries
      ?.associate { (key, value) -> key.toString() to value.toString() }
      ?: emptyMap(),
  )
}

internal fun toSceneState(payload: Any?): SceneState? {
  if (payload == null) {
    return null
  }
  val root = normalizeScenePayload(payload) ?: return null
  // AndroidView creation parameters wrap the actual RenderScene. Method
  // channel updates send the scene directly, so accept both contracts.
  val sceneRoot = (root["renderScene"] as? Map<*, *>)
    ?.entries
    ?.associate { (key, value) -> key.toString() to value }
    ?: root
  val warnings = mutableListOf<String>()
  val errors = mutableListOf<String>()
  val objects = mutableListOf<SceneObject>()
  val levels = mutableListOf<SceneLevel>()
  val rawLevels = sceneRoot["levels"]
  if (rawLevels is List<*>) {
    for (entry in rawLevels) {
      val level = entry as? Map<*, *> ?: continue
      val levelId = toLong(level["level_id"] ?: level["levelId"]) ?: continue
      levels.add(
        SceneLevel(
          levelId = levelId,
          name = toStringValue(level["name"], "Level $levelId"),
          elevationMeters = toDouble(level["elevation_meters"] ?: level["elevationMeters"]) ?: 0.0,
        ),
      )
    }
  }
  val rawObjects = sceneRoot["objects"]
  if (rawObjects is List<*>) {
    for (entry in rawObjects) {
      toSceneObject(entry, warnings)?.let(objects::add)
    }
  } else {
    errors.add("Missing object list.")
  }
  val sceneVersion = toInt(sceneRoot["scene_version"]) ?: toInt(sceneRoot["sceneVersion"]) ?: 1
  val objectCount = toInt(sceneRoot["object_count"]) ?: toInt(sceneRoot["objectCount"]) ?: objects.size
  val vertexCount = toInt(sceneRoot["vertex_count"]) ?: toInt(sceneRoot["vertexCount"]) ?: objects.sumOf { it.mesh.vertexCount }
  val indexCount = toInt(sceneRoot["index_count"]) ?: toInt(sceneRoot["indexCount"]) ?: objects.sumOf { it.mesh.indexCount }
  if (warnings.isNotEmpty()) {
    // Intentionally left as a debug hook for the skeleton; Dart side owns user-facing diagnostics.
  }
  if (errors.isNotEmpty()) {
    return null
  }
  return SceneState(
    sceneVersion = sceneVersion,
    units = toStringValue(sceneRoot["units"], "meters"),
    coordinateSystem = toStringValue(sceneRoot["coordinate_system"] ?: sceneRoot["coordinateSystem"], "X/Y plan, Z up"),
    objectCount = objectCount,
    vertexCount = vertexCount,
    indexCount = indexCount,
    levels = levels.sortedBy { it.elevationMeters },
    objects = objects,
    proxyGeometry = sceneRoot["proxy_geometry"] == true || sceneRoot["proxyGeometry"] == true,
  )
}

internal fun parseFeatureEdges(payload: Any?): List<SceneFeatureEdge> {
  if (payload is FloatArray) {
    val count = payload.size / 7
    val list = ArrayList<SceneFeatureEdge>(count)
    var offset = 0
    while (offset <= payload.size - 7) {
      val role = if (payload[offset].toInt() == 1) "opening_contour" else "silhouette"
      val start = ScenePoint(payload[offset + 1].toDouble(), payload[offset + 2].toDouble(), payload[offset + 3].toDouble())
      val end = ScenePoint(payload[offset + 4].toDouble(), payload[offset + 5].toDouble(), payload[offset + 6].toDouble())
      list.add(SceneFeatureEdge(start, end, role))
      offset += 7
    }
    return list
  }
  val values = payload as? List<*> ?: return emptyList()
  return values.mapNotNull { entry ->
    val edge = entry as? Map<*, *> ?: return@mapNotNull null
    val start = parsePoint(edge["start"]) ?: return@mapNotNull null
    val end = parsePoint(edge["end"]) ?: return@mapNotNull null
    if (!start.x.isFinite() || !start.y.isFinite() || !start.z.isFinite() ||
      !end.x.isFinite() || !end.y.isFinite() || !end.z.isFinite()
    ) return@mapNotNull null
    SceneFeatureEdge(start, end, toStringValue(edge["role"], "silhouette"))
  }
}

private fun normalizeScenePayload(payload: Any?): Map<String, Any?>? {
  return when (payload) {
    // StandardMessageCodec already gives us nested Maps/Lists. Rebuilding the
    // entire mesh payload here doubles the peak Java heap during a full 3D
    // scope reload and can OOM large tablet models. Only normalize the root
    // keys; the typed scene parser below reads nested values without copying.
    is Map<*, *> -> payload.entries.associate { (key, value) ->
      key.toString() to value
    }
    is String -> try {
      val parsed = JSONObject(payload)
      parsed.keys().asSequence().associateWith { key -> normalizeJsonValue(parsed.get(key)) }
    } catch (_: Exception) {
      null
    }
    else -> null
  }
}

private fun normalizeJsonValue(value: Any?): Any? {
  return when (value) {
    null, JSONObject.NULL -> null
    is JSONObject -> value.keys().asSequence().associateWith { key -> normalizeJsonValue(value.get(key)) }
    is JSONArray -> List(value.length()) { index -> normalizeJsonValue(value.get(index)) }
    is Map<*, *> -> value.entries.associate { (key, entryValue) -> key.toString() to normalizeJsonValue(entryValue) }
    is List<*> -> value.map { normalizeJsonValue(it) }
    else -> value
  }
}

internal fun parseMesh(payload: Any?, warnings: MutableList<String>): SceneMesh {
  if (payload !is Map<*, *>) {
    warnings.add("Missing mesh payload.")
    return SceneMesh(emptyList(), emptyList())
  }
  val rawFlatPositions = payload["flat_positions"]
  val rawIndices = payload["indices"]
  val flatPositions: FloatArray? = when (rawFlatPositions) {
    is FloatArray -> rawFlatPositions
    is DoubleArray -> {
      val arr = FloatArray(rawFlatPositions.size)
      for (i in rawFlatPositions.indices) arr[i] = rawFlatPositions[i].toFloat()
      arr
    }
    is List<*> -> {
      val arr = FloatArray(rawFlatPositions.size)
      for (i in rawFlatPositions.indices) arr[i] = (toDouble(rawFlatPositions[i]) ?: 0.0).toFloat()
      arr
    }
    else -> null
  }
  val intIndices: IntArray? = when (rawIndices) {
    is IntArray -> rawIndices
    is List<*> -> {
      val arr = IntArray(rawIndices.size)
      for (i in rawIndices.indices) arr[i] = toInt(rawIndices[i]) ?: 0
      arr
    }
    else -> null
  }
  if (flatPositions != null && intIndices != null) {
    return SceneMesh(
      flatPositions = flatPositions,
      intIndices = intIndices,
    )
  }

  val positions = mutableListOf<ScenePoint>()
  val rawPositions = payload["positions"]
  if (rawPositions is List<*>) {
    for (entry in rawPositions) {
      val point = parsePoint(entry)
      if (point != null) {
        positions.add(point)
      }
    }
  }
  val indices = mutableListOf<Int>()
  if (intIndices != null) {
    for (element in intIndices) {
      indices.add(element)
    }
  }
  return SceneMesh(positions = positions, indices = indices)
}

internal fun parsePoint(payload: Any?): ScenePoint? {
  val map = payload as? Map<*, *> ?: return null
  val x = toDouble(map["x"]) ?: return null
  val y = toDouble(map["y"]) ?: return null
  val z = toDouble(map["z"]) ?: return null
  return ScenePoint(x, y, z)
}

internal fun parseBounds(payload: Any?): SceneBounds? {
  val map = payload as? Map<*, *> ?: return null
  val min = parsePoint(map["min"]) ?: return null
  val max = parsePoint(map["max"]) ?: return null
  return SceneBounds(min, max)
}

internal fun boundsFromPoints(points: List<ScenePoint>): SceneBounds {
  if (points.isEmpty()) {
    return SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
  }
  var minX = points.first().x
  var minY = points.first().y
  var minZ = points.first().z
  var maxX = points.first().x
  var maxY = points.first().y
  var maxZ = points.first().z
  for (point in points.drop(1)) {
    minX = min(minX, point.x)
    minY = min(minY, point.y)
    minZ = min(minZ, point.z)
    maxX = max(maxX, point.x)
    maxY = max(maxY, point.y)
    maxZ = max(maxZ, point.z)
  }
  return SceneBounds(ScenePoint(minX, minY, minZ), ScenePoint(maxX, maxY, maxZ))
}

internal fun isFinite(bounds: SceneBounds): Boolean {
  return listOf(
    bounds.min.x, bounds.min.y, bounds.min.z, bounds.max.x, bounds.max.y, bounds.max.z
  ).all { it.isFinite() }
}

internal fun toDouble(payload: Any?): Double? {
  return when (payload) {
    is Int -> payload.toDouble()
    is Long -> payload.toDouble()
    is Double -> if (payload.isFinite()) payload else null
    is Float -> if (payload.isFinite()) payload.toDouble() else null
    is String -> payload.toDoubleOrNull()
    else -> null
  }
}

internal fun toInt(payload: Any?): Int? {
  return when (payload) {
    is Int -> payload
    is Long -> payload.toInt()
    is Double -> if (payload.isFinite()) payload.toInt() else null
    is String -> payload.toIntOrNull()
    else -> null
  }
}

internal fun toLong(payload: Any?): Long? {
  return when (payload) {
    is Int -> payload.toLong()
    is Long -> payload
    is Double -> if (payload.isFinite()) payload.toLong() else null
    is String -> payload.toLongOrNull()
    else -> null
  }
}

internal fun toStringValue(payload: Any?, fallback: String): String {
  return when (payload) {
    is String -> if (payload.isNotEmpty()) payload else fallback
    else -> fallback
  }
}
