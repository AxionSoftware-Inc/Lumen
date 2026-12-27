package com.example.viewer_flutter.renderer.optimizer

import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import com.example.viewer_flutter.renderer.binary.GlbMatrixMath
import com.example.viewer_flutter.renderer.contracts.InteriorLightSpec
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * Extracts, classifies, and serializes architectural light sources from `.lumenpkg`
 * manifests (`lights`) and `.glb` containers (`extras.lumenLights` + `KHR_lights_punctual`)
 * without losing world transforms or architectural fixture categories.
 */
internal object InteriorLightExtractor {

  fun extractFromGlbFile(file: java.io.File): List<InteriorLightSpec> {
    if (!file.isFile || file.length() < 28L) return emptyList()
    return runCatching {
      java.io.RandomAccessFile(file, "r").use { raf ->
        val hdr = ByteArray(20)
        raf.readFully(hdr)
        val bb = ByteBuffer.wrap(hdr).order(ByteOrder.LITTLE_ENDIAN)
        if (bb.getInt(0) != GlbBinaryPacker.GLB_MAGIC || bb.getInt(4) != 2) return@use emptyList()
        val jsonLen = bb.getInt(12)
        val chunkType = bb.getInt(16)
        if (chunkType != GlbBinaryPacker.CHUNK_JSON || jsonLen <= 0 || jsonLen > 32 * 1024 * 1024) {
          return@use emptyList()
        }
        val jsonBytes = ByteArray(jsonLen)
        raf.readFully(jsonBytes)
        val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
        val explicit = parseLumenLightsJson(root.optJSONObject("extras")?.optJSONArray("lumenLights"))
        val punctual = extractPunctualLights(root)
        mergeLights(explicit, punctual)
      }
    }.getOrDefault(emptyList())
  }

  fun extractFromGlb(source: ByteBuffer): List<InteriorLightSpec> {
    val buf = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
    if (buf.remaining() < 28 || buf.getInt(0) != GlbBinaryPacker.GLB_MAGIC || buf.getInt(4) != 2) {
      return emptyList()
    }
    var jsonBytes: ByteArray? = null
    var pos = 12
    val limit = buf.limit()
    while (pos + 8 <= limit) {
      val chunkLen = buf.getInt(pos)
      val chunkType = buf.getInt(pos + 4)
      val dataStart = pos + 8
      if (chunkLen < 0 || dataStart + chunkLen > limit) break
      if (chunkType == GlbBinaryPacker.CHUNK_JSON) {
        jsonBytes = ByteArray(chunkLen)
        buf.position(dataStart)
        buf.get(jsonBytes)
        break
      }
      pos = dataStart + ((chunkLen + 3) and 3.inv())
    }
    val raw = jsonBytes ?: return emptyList()
    val root = runCatching {
      JSONObject(String(raw, Charsets.UTF_8).trimEnd('\u0000', ' '))
    }.getOrNull() ?: return emptyList()

    val explicit = parseLumenLightsJson(root.optJSONObject("extras")?.optJSONArray("lumenLights"))
    val punctual = extractPunctualLights(root)
    return mergeLights(explicit, punctual)
  }

  fun parseLumenLightsJson(arr: JSONArray?): List<InteriorLightSpec> {
    if (arr == null || arr.length() == 0) return emptyList()
    val out = ArrayList<InteriorLightSpec>(arr.length())
    for (i in 0 until arr.length()) {
      val o = arr.optJSONObject(i) ?: continue
      val type = o.optString("type", "point").lowercase().let {
        when (it) {
          "spot", "area", "point" -> it
          else -> "point"
        }
      }
      val pos = o.optJSONArray("position")
      val x = pos?.optDouble(0, o.optDouble("x", 0.0))?.toFloat() ?: o.optDouble("x", 0.0).toFloat()
      val y = pos?.optDouble(1, o.optDouble("y", 2.4))?.toFloat() ?: o.optDouble("y", 2.4).toFloat()
      val z = pos?.optDouble(2, o.optDouble("z", 0.0))?.toFloat() ?: o.optDouble("z", 0.0).toFloat()
      if (!x.isFinite() || !y.isFinite() || !z.isFinite()) continue

      val dir = o.optJSONArray("direction")
      var dx = dir?.optDouble(0, o.optDouble("dx", 0.0))?.toFloat() ?: o.optDouble("dx", 0.0).toFloat()
      var dy = dir?.optDouble(1, o.optDouble("dy", -1.0))?.toFloat() ?: o.optDouble("dy", -1.0).toFloat()
      var dz = dir?.optDouble(2, o.optDouble("dz", 0.0))?.toFloat() ?: o.optDouble("dz", 0.0).toFloat()
      val dlen = sqrt(dx * dx + dy * dy + dz * dz)
      if (!dlen.isFinite() || dlen < 1e-4f) {
        dx = 0f; dy = -1f; dz = 0f
      } else {
        dx /= dlen; dy /= dlen; dz /= dlen
      }

      val col = o.optJSONArray("color")
      val kelvin = o.optInt("kelvin", 3000).coerceIn(1800, 9000)
      val fallbackRgb = kelvinToLinearRgb(kelvin)
      val r = (col?.optDouble(0, fallbackRgb[0].toDouble())?.toFloat() ?: fallbackRgb[0]).coerceIn(0f, 1f)
      val g = (col?.optDouble(1, fallbackRgb[1].toDouble())?.toFloat() ?: fallbackRgb[1]).coerceIn(0f, 1f)
      val b = (col?.optDouble(2, fallbackRgb[2].toDouble())?.toFloat() ?: fallbackRgb[2]).coerceIn(0f, 1f)

      val name = o.optString("name").ifBlank { "Light_${i + 1}" }
      val rawCat = o.optString("category").lowercase()
      val category = if (rawCat in InteriorLightSpec.VALID_CATEGORIES) {
        rawCat
      } else {
        inferCategory(name, type, y, -dy)
      }
      val rawLumens = o.optDouble("lumens", 1000.0).toFloat().let {
        if (!it.isFinite() || it <= 1f) 900f else it.coerceIn(120f, 6000f)
      }
      val range = o.optDouble("range", if (category == "chandelier" || category == "linear") 7.5 else 6.0)
        .toFloat().coerceIn(2.0f, 20.0f)
      val outer = o.optDouble("outerConeRad", 0.88).toFloat().coerceIn(0.22f, 1.50f)
      val inner = o.optDouble("innerConeRad", (outer * 0.42f).toDouble()).toFloat().coerceIn(0.05f, outer * 0.92f)
      val castShadows = if (o.has("castShadows")) {
        o.optBoolean("castShadows", true)
      } else {
        category != "table_lamp" && category != "linear"
      }

      out.add(
        InteriorLightSpec(
          id = o.optString("id").ifBlank { "imp_${i}_$name" },
          name = name,
          source = o.optString("source").ifBlank { "gltf" },
          type = type,
          category = category,
          x = x,
          y = y,
          z = z,
          dx = dx,
          dy = dy,
          dz = dz,
          r = r,
          g = g,
          b = b,
          kelvin = kelvin,
          lumens = rawLumens,
          range = range,
          innerConeRad = inner,
          outerConeRad = outer,
          castShadows = castShadows,
          floorTag = o.optString("floorTag").ifBlank { "Floor_01" },
        ),
      )
    }
    return out
  }

  private fun extractPunctualLights(root: JSONObject): List<InteriorLightSpec> {
    val lightsArr = root.optJSONObject("extensions")?.optJSONObject("KHR_lights_punctual")?.optJSONArray("lights")
      ?: return emptyList()
    val nodes = root.optJSONArray("nodes") ?: return emptyList()
    val sceneIdx = root.optInt("scene", 0).coerceAtLeast(0)
    val rootNodes = root.optJSONArray("scenes")?.optJSONObject(sceneIdx)?.optJSONArray("nodes")
      ?: return emptyList()

    val out = mutableListOf<InteriorLightSpec>()
    val identity = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }

    fun traverse(nodeIdx: Int, parent: FloatArray, inheritedName: String) {
      val node = nodes.optJSONObject(nodeIdx) ?: return
      val world = GlbMatrixMath.mulMat4(parent, GlbMatrixMath.nodeMatrix(node))
      val name = node.optString("name").ifBlank { inheritedName }
      val lightIdx = node.optJSONObject("extensions")?.optJSONObject("KHR_lights_punctual")?.optInt("light", -1) ?: -1
      if (lightIdx in 0 until lightsArr.length()) {
        val lObj = lightsArr.optJSONObject(lightIdx)
        val rawType = lObj?.optString("type", "point")?.lowercase().orEmpty()
        if (lObj != null && rawType != "directional") {
          val type = if (rawType == "spot") "spot" else "point"
          val px = world[12]
          val py = world[13]
          val pz = world[14]
          // glTF punctual light emits along local -Z = negated column 2
          var dx = -world[8]
          var dy = -world[9]
          var dz = -world[10]
          val dlen = sqrt(dx * dx + dy * dy + dz * dz)
          if (!dlen.isFinite() || dlen < 1e-4f) {
            dx = 0f; dy = -1f; dz = 0f
          } else {
            dx /= dlen; dy /= dlen; dz /= dlen
          }

          val lName = lObj.optString("name").ifBlank { name }.ifBlank { "Light_${out.size + 1}" }
          val col = lObj.optJSONArray("color")
          val r = (col?.optDouble(0, 1.0)?.toFloat() ?: 1f).coerceIn(0f, 1f)
          val g = (col?.optDouble(1, 0.92)?.toFloat() ?: 0.92f).coerceIn(0f, 1f)
          val b = (col?.optDouble(2, 0.80)?.toFloat() ?: 0.80f).coerceIn(0f, 1f)
          val rawInt = lObj.optDouble("intensity", 100.0).toFloat()
          // Blender writes Watts (~5..1000) or candela, Revit writes lumens (~200..4000)
          val lumens = when {
            rawInt <= 2f -> 800f
            rawInt <= 260f -> (rawInt * 14f).coerceIn(250f, 4500f)
            else -> rawInt.coerceIn(250f, 5500f)
          }
          val spotObj = lObj.optJSONObject("spot")
          val outer = (spotObj?.optDouble("outerConeAngle", PI * 0.25)?.toFloat() ?: (PI.toFloat() * 0.25f))
            .coerceIn(0.22f, 1.50f)
          val inner = (spotObj?.optDouble("innerConeAngle", (outer * 0.42f).toDouble())?.toFloat() ?: (outer * 0.42f))
            .coerceIn(0.05f, outer * 0.92f)
          val range = (lObj.optDouble("range", 6.5).toFloat()).let {
            if (!it.isFinite() || it <= 0f) 6.5f else it.coerceIn(2.2f, 18.0f)
          }
          val category = inferCategory(lName, type, py, -dy)
          val kelvin = inferKelvin(r, b)
          out.add(
            InteriorLightSpec(
              id = "gltf_${out.size}_$lName",
              name = lName,
              source = "gltf",
              type = type,
              category = category,
              x = px,
              y = py,
              z = pz,
              dx = dx,
              dy = dy,
              dz = dz,
              r = r,
              g = g,
              b = b,
              kelvin = kelvin,
              lumens = lumens,
              range = range,
              innerConeRad = inner,
              outerConeRad = outer,
              castShadows = category != "table_lamp" && category != "linear",
            ),
          )
        }
      }
      val children = node.optJSONArray("children") ?: return
      for (i in 0 until children.length()) traverse(children.optInt(i, -1), world, name)
    }

    for (i in 0 until rootNodes.length()) traverse(rootNodes.optInt(i, -1), identity, "")
    return out
  }

  private fun mergeLights(
    primary: List<InteriorLightSpec>,
    secondary: List<InteriorLightSpec>,
  ): List<InteriorLightSpec> {
    if (primary.isEmpty()) return secondary
    if (secondary.isEmpty()) return primary
    val merged = ArrayList<InteriorLightSpec>(primary.size + secondary.size)
    merged.addAll(primary)
    for (cand in secondary) {
      val dup = primary.any { p ->
        val dx = p.x - cand.x
        val dy = p.y - cand.y
        val dz = p.z - cand.z
        dx * dx + dy * dy + dz * dz < 0.04f
      }
      if (!dup) merged.add(cand)
    }
    return merged
  }

  fun serialize(lights: List<InteriorLightSpec>): JSONArray {
    val arr = JSONArray()
    for (l in lights) {
      arr.put(
        JSONObject()
          .put("id", l.id)
          .put("name", l.name)
          .put("source", l.source)
          .put("type", l.type)
          .put("category", l.category)
          .put("position", JSONArray().put(l.x.toDouble()).put(l.y.toDouble()).put(l.z.toDouble()))
          .put("direction", JSONArray().put(l.dx.toDouble()).put(l.dy.toDouble()).put(l.dz.toDouble()))
          .put("color", JSONArray().put(l.r.toDouble()).put(l.g.toDouble()).put(l.b.toDouble()))
          .put("kelvin", l.kelvin)
          .put("lumens", l.lumens.toDouble())
          .put("range", l.range.toDouble())
          .put("innerConeRad", l.innerConeRad.toDouble())
          .put("outerConeRad", l.outerConeRad.toDouble())
          .put("castShadows", l.castShadows)
          .put("floorTag", l.floorTag),
      )
    }
    return arr
  }

  fun inferCategory(name: String, typeHint: String, heightMeters: Float, downDot: Float): String {
    val l = name.lowercase()
    return when {
      l.contains("chandelier") || l.contains("lyustra") || l.contains("lustre") -> "chandelier"
      l.contains("pendant") || l.contains("suspend") || l.contains("osma") -> "pendant"
      l.contains("sconce") || l.contains("wall") || l.contains("bra") || l.contains("devor") -> "sconce"
      l.contains("floor") || l.contains("standing") || l.contains("torsher") -> "floor_lamp"
      l.contains("table") || l.contains("desk") || l.contains("bedside") || l.contains("stol") -> "table_lamp"
      l.contains("linear") || l.contains("strip") || l.contains("cove") || l.contains("lenta") || l.contains("troffer") -> "linear"
      l.contains("downlight") || l.contains("recessed") || l.contains("potlight") -> "downlight"
      l.contains("spot") || l.contains("track") || l.contains("projector") -> "spotlight"
      typeHint == "area" -> "linear"
      typeHint == "spot" -> if (downDot > 0.7f && heightMeters >= 1.9f) "downlight" else "spotlight"
      heightMeters >= 2.15f -> "pendant"
      heightMeters >= 1.35f -> "sconce"
      heightMeters >= 0.70f -> "table_lamp"
      else -> "floor_lamp"
    }
  }

  private fun inferKelvin(r: Float, b: Float): Int = when {
    r > b * 1.25f -> 2700
    b > r * 1.15f -> 5600
    else -> 3200
  }

  fun kelvinToLinearRgb(kelvin: Int): FloatArray {
    val temp = kelvin.coerceIn(1500, 12000) / 100.0
    val r: Double
    val g: Double
    val b: Double
    if (temp <= 66.0) {
      r = 1.0
      g = ((99.4708025861 * ln(max(temp, 1.0)) - 161.1195681661) / 255.0).coerceIn(0.0, 1.0)
      b = if (temp <= 19.0) 0.0 else ((138.5177312231 * ln(max(temp - 10.0, 1.0)) - 305.0447927307) / 255.0).coerceIn(0.0, 1.0)
    } else {
      r = ((329.698727446 * (temp - 60.0).pow(-0.1332047592)) / 255.0).coerceIn(0.0, 1.0)
      g = ((288.1221695283 * (temp - 60.0).pow(-0.0755148492)) / 255.0).coerceIn(0.0, 1.0)
      b = 1.0
    }
    return floatArrayOf(r.toFloat().pow(2.2f), g.toFloat().pow(2.2f), b.toFloat().pow(2.2f))
  }
}
