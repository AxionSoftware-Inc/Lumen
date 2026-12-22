package com.example.viewer_flutter.renderer.environment

import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.gltfio.FilamentAsset
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Reliably determines the real world ground-level elevation (`groundY`) for Revit, Unreal,
 * Blender, Archicad, and IFC exports so basement / underground parking levels automatically sink
 * beneath the site ground plane, with an optional footprint cutout ("teshib o'tish") so the
 * grass/site plane never slices across interior basement floors or stairs.
 */
internal object GroundLevelDetector {
  private const val GLB_MAGIC = 0x46546C67
  private const val CHUNK_JSON = 0x4E4F534A

  data class LevelDatum(
    val index: Int,
    val tag: String,
    val name: String,
    val elevation: Float,
  )

  data class CutoutRect(
    val minX: Float,
    val minZ: Float,
    val maxX: Float,
    val maxZ: Float,
  )

  data class GroundPlacement(
    val groundY: Float,
    val hasBasement: Boolean,
    val source: String,
    val cutoutRect: CutoutRect? = null,
  )

  private val BASEMENT_KEYWORDS = arrayOf(
    "basement", "podval", "подвал", "cellar", "sublevel", "sub-level", "sub_level",
    "underground", "foundation", "footing", "poydevor", "фундамент", "pile", "svaya",
    "свая", "yerto", "ерто", "цоколь", "crwl", "crawl",
  )

  private val PARKING_UNDER_KEYWORDS = arrayOf(
    "parking", "паркинг", "парковка", "garage", "b1", "b2", "b3", "p-1", "p-2", "-1", "-2", "-3",
  )

  private val GROUND_FLOOR_KEYWORDS = arrayOf(
    "ground floor", "ground_floor", "ground level", "ground", "level 0", "level_0",
    "lvl 0", "lvl0", "l0", "0-qavat", "0 эта", "0 этаж", "0-этаж", "1-qavat", "level 1",
    "level_1", "lvl 1", "lvl1", "l1", "1 этаж", "1-этаж", "первый", "entry", "lobby",
    "podium", "street level", "grade", "ff l", "ffl", "main floor",
  )

  private val SITE_NODE_KEYWORDS = arrayOf(
    "toposurface", "toposolid", "terrain", "site", "road", "asphalt", "sidewalk",
    "plaza", "paving", "paver", "ground", "earth", "landscape", "земля", "участок", "асфальт",
  )

  private val GROUND_CODE_REGEX = Regex("^(?:gf|g\\.f\\.?|l0|l00|level\\s*0|0\\.0|00)\\b", RegexOption.IGNORE_CASE)
  private val BASEMENT_CODE_REGEX = Regex("^(?:b\\d+|ug\\d*|p-\\d+|-\\d+)\\b", RegexOption.IGNORE_CASE)

  /** Reads `extras.lumenLevels` directly from a GLB header chunk if present. */
  fun readGlbLevels(buffer: ByteBuffer): List<LevelDatum> {
    val data = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    data.rewind()
    if (data.remaining() < 24) return emptyList()
    if (data.getInt(0) != GLB_MAGIC || data.getInt(4) != 2) return emptyList()
    val jsonLen = data.getInt(12)
    if (jsonLen <= 0 || 20 + jsonLen > data.limit() || data.getInt(16) != CHUNK_JSON) return emptyList()
    val jsonBytes = ByteArray(jsonLen)
    data.position(20)
    data.get(jsonBytes)
    return runCatching {
      val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
      val arr = root.optJSONObject("extras")?.optJSONArray("lumenLevels") ?: return emptyList()
      parseLevelJsonArray(arr)
    }.getOrDefault(emptyList())
  }

  fun parseLevelJsonArray(arr: JSONArray?): List<LevelDatum> {
    if (arr == null || arr.length() == 0) return emptyList()
    val out = ArrayList<LevelDatum>(arr.length())
    for (i in 0 until arr.length()) {
      val o = arr.optJSONObject(i) ?: continue
      val elev = o.optDouble("elevation", Double.NaN).toFloat()
      if (!elev.isFinite()) continue
      out.add(
        LevelDatum(
          index = o.optInt("index", i + 1),
          tag = o.optString("tag", "Floor_${"%02d".format(i + 1)}"),
          name = o.optString("name", "Level ${i + 1}"),
          elevation = elev,
        ),
      )
    }
    return out.sortedBy { it.elevation }
  }

  fun serializeLevels(levels: List<LevelDatum>): JSONArray = JSONArray().apply {
    for (lv in levels) {
      put(
        JSONObject()
          .put("index", lv.index)
          .put("tag", lv.tag)
          .put("name", lv.name)
          .put("elevation", lv.elevation.toDouble()),
      )
    }
  }

  fun detect(
    engine: Engine,
    asset: FilamentAsset,
    rawBounds: Box,
    manifestLevels: List<LevelDatum>,
    glbBuffer: ByteBuffer?,
    isExterior: Boolean,
  ): GroundPlacement {
    val center = rawBounds.center
    val half = rawBounds.halfExtent
    val minY = center[1] - half[1]
    val maxY = center[1] + half[1]
    val siteSize = maxOf(half[0], half[2], 1f)
    val tinyGap = (siteSize * 0.0002f).coerceIn(0.002f, 0.015f)
    val defaultGround = GroundPlacement(
      groundY = minY - tinyGap,
      hasBasement = false,
      source = "bounds_minY",
      cutoutRect = null,
    )
    if (!isExterior) return defaultGround

    val levels = if (manifestLevels.isNotEmpty()) {
      manifestLevels.sortedBy { it.elevation }
    } else if (glbBuffer != null) {
      readGlbLevels(glbBuffer)
    } else {
      emptyList()
    }

    var candidateY: Float? = null
    var source = "bounds_minY"

    // Signal 1: Explicit Revit `lumenLevels` metadata (highest reliability).
    if (levels.isNotEmpty()) {
      val namedGround = levels.firstOrNull { lv ->
        val lower = lv.name.trim().lowercase()
        val isBasement = isBasementLevelName(lower, lv.elevation)
        !isBasement && (GROUND_CODE_REGEX.containsMatchIn(lower) || GROUND_FLOOR_KEYWORDS.any { lower.contains(it) })
      }
      val nonNegativeLevel = levels.firstOrNull { lv ->
        val lower = lv.name.trim().lowercase()
        !isBasementLevelName(lower, lv.elevation) && lv.elevation >= -0.35f
      }
      val picked = namedGround ?: nonNegativeLevel
      if (picked != null && picked.elevation > minY + 0.45f && picked.elevation < maxY - 0.8f) {
        candidateY = picked.elevation
        source = "lumenLevels:${picked.name}"
      } else if (levels.first().elevation < -0.45f && minY < -0.45f && maxY > 1.2f) {
        candidateY = 0f
        source = "lumenLevels_zero_datum"
      }
    }

    // Signal 2: Named basement / foundation / site nodes in GLB (Unreal / Blender / IFC / Revit).
    if (candidateY == null) {
      val tm = engine.transformManager
      val rm = engine.renderableManager
      val localBox = Box()
      val m = FloatArray(16)
      var hasExplicitBasementBelowZero = false
      var lowestGroundNodeY = Float.POSITIVE_INFINITY
      var siteNodeTopY = Float.NaN
      var siteBestArea = 0f

      for (entity in asset.renderableEntities) {
        val name = asset.getName(entity).orEmpty().trim().lowercase()
        if (name.isEmpty()) continue
        val ri = rm.getInstance(entity)
        if (ri == 0) continue
        rm.getAxisAlignedBoundingBox(ri, localBox)
        val lc = localBox.center
        val lh = localBox.halfExtent
        val ti = tm.getInstance(entity)
        val wy: Float
        val hx: Float
        val hy: Float
        val hz: Float
        if (ti != 0) {
          tm.getWorldTransform(ti, m)
          wy = m[1] * lc[0] + m[5] * lc[1] + m[9] * lc[2] + m[13]
          hx = abs(m[0]) * lh[0] + abs(m[4]) * lh[1] + abs(m[8]) * lh[2]
          hy = abs(m[1]) * lh[0] + abs(m[5]) * lh[1] + abs(m[9]) * lh[2]
          hz = abs(m[2]) * lh[0] + abs(m[6]) * lh[1] + abs(m[10]) * lh[2]
        } else {
          wy = lc[1]; hx = lh[0]; hy = lh[1]; hz = lh[2]
        }
        val eMinY = wy - hy
        val eMaxY = wy + hy
        if (eMinY < -0.45f && (BASEMENT_KEYWORDS.any { name.contains(it) } || BASEMENT_CODE_REGEX.containsMatchIn(name))) {
          hasExplicitBasementBelowZero = true
        }
        if (SITE_NODE_KEYWORDS.any { name.contains(it) } && hy < max(hx, hz) * 0.25f) {
          val area = hx * hz * 4f
          if (area > siteBestArea && eMaxY > minY + 0.45f && eMaxY < maxY - 0.8f) {
            siteBestArea = area
            siteNodeTopY = eMaxY
          }
        }
        if (GROUND_FLOOR_KEYWORDS.any { name.contains(it) } && !BASEMENT_KEYWORDS.any { name.contains(it) }) {
          if (eMinY >= -0.50f && eMinY < lowestGroundNodeY) {
            lowestGroundNodeY = eMinY
          }
        }
      }

      if (siteNodeTopY.isFinite() && hasExplicitBasementBelowZero) {
        candidateY = siteNodeTopY
        source = "site_node_above_basement"
      } else if (hasExplicitBasementBelowZero) {
        candidateY = when {
          lowestGroundNodeY.isFinite() && lowestGroundNodeY < maxY - 1.0f -> lowestGroundNodeY
          minY < -0.45f && maxY > 1.2f -> 0f
          else -> null
        }
        if (candidateY != null) source = "named_basement_datum"
      }
    }

    // Signal 3: Authored world Y = 0.00m datum (standard in Revit / Unreal / Archicad / IFC).
    // Only triggers when geometry extends meaningfully below -0.60m AND above +1.80m AND
    // there is a clear horizontal surface near Y = 0 so generic origin-centered props are never cut.
    if (candidateY == null && minY < -0.60f && maxY > 1.80f && hasHorizontalSlabNearZero(engine, asset, half)) {
      candidateY = 0f
      source = "authored_y0_slab"
    }

    val resolvedY = candidateY ?: return defaultGround
    if (resolvedY <= minY + 0.35f || resolvedY >= maxY - 0.8f) return defaultGround

    val cutout = computeBasementCutout(engine, asset, resolvedY, rawBounds)
    return GroundPlacement(
      groundY = resolvedY - tinyGap,
      hasBasement = true,
      source = source,
      cutoutRect = cutout,
    )
  }

  private fun isBasementLevelName(lower: String, elev: Float): Boolean {
    if (BASEMENT_KEYWORDS.any { lower.contains(it) }) return true
    if (BASEMENT_CODE_REGEX.containsMatchIn(lower)) return true
    if (elev < -0.35f && PARKING_UNDER_KEYWORDS.any { lower.contains(it) }) return true
    return elev < -0.45f
  }

  /**
   * Checks whether the building has an appreciable horizontal floor/site surface within [-0.40m, +0.40m]
   * of world Y = 0.00m (proves Y=0 is an architectural ground datum, not an arbitrary object center).
   */
  private fun hasHorizontalSlabNearZero(engine: Engine, asset: FilamentAsset, buildingHalf: FloatArray): Boolean {
    val tm = engine.transformManager
    val rm = engine.renderableManager
    val localBox = Box()
    val m = FloatArray(16)
    val buildingArea = max(1f, (buildingHalf[0] * 2f) * (buildingHalf[2] * 2f))
    val minSlabSpan = max(1.8f, min(buildingHalf[0], buildingHalf[2]) * 0.25f)
    for (entity in asset.renderableEntities) {
      val ri = rm.getInstance(entity)
      if (ri == 0) continue
      rm.getAxisAlignedBoundingBox(ri, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val ti = tm.getInstance(entity)
      val wy: Float
      val hx: Float
      val hy: Float
      val hz: Float
      if (ti != 0) {
        tm.getWorldTransform(ti, m)
        wy = m[1] * lc[0] + m[5] * lc[1] + m[9] * lc[2] + m[13]
        hx = abs(m[0]) * lh[0] + abs(m[4]) * lh[1] + abs(m[8]) * lh[2]
        hy = abs(m[1]) * lh[0] + abs(m[5]) * lh[1] + abs(m[9]) * lh[2]
        hz = abs(m[2]) * lh[0] + abs(m[6]) * lh[1] + abs(m[10]) * lh[2]
      } else {
        wy = lc[1]; hx = lh[0]; hy = lh[1]; hz = lh[2]
      }
      val area = hx * hz * 4f
      val isFlatNearZero = hy < 0.55f && abs(wy + hy) <= 0.40f &&
        max(hx, hz) >= minSlabSpan && area >= buildingArea * 0.08f
      if (isFlatNearZero) return true
    }
    return false
  }

  /**
   * Computes the XZ footprint rect of geometry extending below `groundY - 0.25m`,
   * slightly inset so exterior foundation walls meet the site ground without a gap.
   */
  private fun computeBasementCutout(
    engine: Engine,
    asset: FilamentAsset,
    groundY: Float,
    rawBounds: Box,
  ): CutoutRect? {
    val tm = engine.transformManager
    val rm = engine.renderableManager
    val localBox = Box()
    val m = FloatArray(16)
    var mnX = Float.POSITIVE_INFINITY
    var mnZ = Float.POSITIVE_INFINITY
    var mxX = Float.NEGATIVE_INFINITY
    var mxZ = Float.NEGATIVE_INFINITY
    var coreMnX = Float.POSITIVE_INFINITY
    var coreMnZ = Float.POSITIVE_INFINITY
    var coreMxX = Float.NEGATIVE_INFINITY
    var coreMxZ = Float.NEGATIVE_INFINITY

    for (entity in asset.renderableEntities) {
      val name = asset.getName(entity).orEmpty().trim().lowercase()
      if (SITE_NODE_KEYWORDS.any { name.contains(it) } || name.contains("ramp")) continue
      val ri = rm.getInstance(entity)
      if (ri == 0) continue
      rm.getAxisAlignedBoundingBox(ri, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val ti = tm.getInstance(entity)
      val wx: Float
      val wy: Float
      val wz: Float
      val hx: Float
      val hy: Float
      val hz: Float
      if (ti != 0) {
        tm.getWorldTransform(ti, m)
        wx = m[0] * lc[0] + m[4] * lc[1] + m[8] * lc[2] + m[12]
        wy = m[1] * lc[0] + m[5] * lc[1] + m[9] * lc[2] + m[13]
        wz = m[2] * lc[0] + m[6] * lc[1] + m[10] * lc[2] + m[14]
        hx = abs(m[0]) * lh[0] + abs(m[4]) * lh[1] + abs(m[8]) * lh[2]
        hy = abs(m[1]) * lh[0] + abs(m[5]) * lh[1] + abs(m[9]) * lh[2]
        hz = abs(m[2]) * lh[0] + abs(m[6]) * lh[1] + abs(m[10]) * lh[2]
      } else {
        wx = lc[0]; wy = lc[1]; wz = lc[2]
        hx = lh[0]; hy = lh[1]; hz = lh[2]
      }
      val eMinY = wy - hy
      val eMaxY = wy + hy
      // Track the main above-ground building shell so the cutout never leaks into open courtyards.
      if (eMinY <= groundY + 1.5f && eMaxY >= groundY + 2.2f && hy >= 1.5f) {
        coreMnX = min(coreMnX, wx - hx)
        coreMxX = max(coreMxX, wx + hx)
        coreMnZ = min(coreMnZ, wz - hz)
        coreMxZ = max(coreMxZ, wz + hz)
      }
      if (eMinY < groundY - 0.25f) {
        mnX = min(mnX, wx - hx)
        mxX = max(mxX, wx + hx)
        mnZ = min(mnZ, wz - hz)
        mxZ = max(mxZ, wz + hz)
      }
    }

    if (!mnX.isFinite() || mxX - mnX < 0.8f || mxZ - mnZ < 0.8f) {
      val bc = rawBounds.center
      val bh = rawBounds.halfExtent
      return CutoutRect(
        bc[0] - bh[0] + 0.35f,
        bc[2] - bh[2] + 0.35f,
        bc[0] + bh[0] - 0.35f,
        bc[2] + bh[2] - 0.35f,
      )
    }
    // Clamp cutout strictly inside the main building shell footprint when available,
    // preventing underground slabs/ramps from punching bright sky holes through courtyards.
    if (coreMnX.isFinite() && coreMxX - coreMnX > 1.5f && coreMxZ - coreMnZ > 1.5f) {
      mnX = max(mnX, coreMnX)
      mxX = min(mxX, coreMxX)
      mnZ = max(mnZ, coreMnZ)
      mxZ = min(mxZ, coreMxZ)
    }
    if (mxX - mnX < 1.0f || mxZ - mnZ < 1.0f) return null
    // Tuck cutout cleanly inside exterior walls so ground meets the facade with zero sky gap.
    val inset = min(0.65f, min((mxX - mnX) * 0.04f, (mxZ - mnZ) * 0.04f))
    return CutoutRect(
      minX = mnX + inset,
      minZ = mnZ + inset,
      maxX = mxX - inset,
      maxZ = mxZ - inset,
    )
  }
}
