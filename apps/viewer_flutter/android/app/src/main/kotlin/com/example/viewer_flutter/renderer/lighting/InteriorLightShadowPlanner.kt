package com.example.viewer_flutter.renderer.lighting

import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Pure camera-aware interior light & shadow-slot planner for small and large multi-room scenes.
 *
 * Ranks enabled interior lights by visual relevance to the active camera pose (distance to both
 * the fixture and its illuminated floor pool, view-frustum alignment, source/category priority,
 * luminous flux, and hysteresis stability) so up to [maxActiveLights] Filament lights,
 * [maxShadowCasters] real-time shadow maps, and [heroShadowCount] 1024px hero casters seamlessly
 * follow the viewer across rooms without ping-ponging or dropping FPS.
 */
internal object InteriorLightShadowPlanner {

  data class CameraView(
    val x: Float,
    val y: Float,
    val z: Float,
    val yawRad: Double,
    val pitchRad: Double,
    val walkMode: Boolean = false,
  )

  data class LightCandidate(
    val id: String,
    val source: String, // "user" | "imported" | "library" | "detected"
    val category: String,
    val x: Float,
    val y: Float,
    val z: Float,
    val dx: Float,
    val dy: Float,
    val dz: Float,
    val range: Float,
    val lumens: Float,
    val intensityScale: Float,
    val wantsSpot: Boolean,
    val castShadows: Boolean,
  )

  data class AllocationPlan(
    val activeIds: List<String>,
    val shadowIds: List<String>,
    val heroShadowIds: Set<String>,
  )

  private const val SPATIAL_SPREAD_METERS = 1.4f
  private const val HYSTERESIS_SHADOW_MULT = 1.16f
  private const val HYSTERESIS_HERO_MULT = 1.10f

  fun plan(
    candidates: List<LightCandidate>,
    roomCenter: FloatArray,
    roomFloorY: Float,
    camera: CameraView?,
    selectedLightId: String?,
    previousShadowIds: Set<String>,
    previousHeroIds: Set<String>,
    maxActiveLights: Int,
    maxShadowCasters: Int,
    heroShadowCount: Int = 2,
  ): AllocationPlan {
    if (candidates.isEmpty() || maxActiveLights <= 0) {
      return AllocationPlan(emptyList(), emptyList(), emptySet())
    }

    val camFwdX: Float
    val camFwdY: Float
    val camFwdZ: Float
    if (camera != null) {
      val cp = cos(camera.pitchRad).toFloat()
      camFwdX = (-cos(camera.yawRad) * cp).toFloat()
      camFwdY = (-sin(camera.pitchRad)).toFloat()
      camFwdZ = (-sin(camera.yawRad) * cp).toFloat()
    } else {
      camFwdX = 0f
      camFwdY = 0f
      camFwdZ = -1f
    }

    val scored = candidates.map { c ->
      val score = scoreCandidate(
        c = c,
        roomCenter = roomCenter,
        roomFloorY = roomFloorY,
        camera = camera,
        camFwdX = camFwdX,
        camFwdY = camFwdY,
        camFwdZ = camFwdZ,
        selectedLightId = selectedLightId,
        wasShadow = c.id in previousShadowIds,
        wasHero = c.id in previousHeroIds,
      )
      c to score
    }.sortedWith(
      compareByDescending<Pair<LightCandidate, Float>> { it.first.id == selectedLightId }
        .thenByDescending { it.second }
        .thenBy { it.first.id },
    )

    val activeEntries = scored.take(maxActiveLights).map { it.first }
    val activeIds = activeEntries.map { it.id }

    if (maxShadowCasters <= 0) {
      return AllocationPlan(activeIds, emptyList(), emptySet())
    }

    val chosenShadowIds = LinkedHashSet<String>(maxShadowCasters)
    val chosenShadowEntries = ArrayList<LightCandidate>(maxShadowCasters)

    // Pass 1: spatially spread shadow casters (>= 1.4m apart) so distinct zones (dining, island,
    // living area, adjoining room) each receive crisp shadows before filling dense clusters.
    for (entry in activeEntries) {
      if (chosenShadowEntries.size >= maxShadowCasters) break
      if (!entry.wantsSpot || !entry.castShadows) continue
      val isSelected = entry.id == selectedLightId
      val tooClose = !isSelected && chosenShadowEntries.any { prev ->
        val dx = prev.x - entry.x
        val dz = prev.z - entry.z
        dx * dx + dz * dz < SPATIAL_SPREAD_METERS * SPATIAL_SPREAD_METERS
      }
      if (!tooClose) {
        chosenShadowEntries.add(entry)
        chosenShadowIds.add(entry.id)
      }
    }

    // Pass 2: fill any remaining shadow slots with highest-ranked remaining spot lights.
    for (entry in activeEntries) {
      if (chosenShadowEntries.size >= maxShadowCasters) break
      if (entry.wantsSpot && entry.castShadows && entry.id !in chosenShadowIds) {
        chosenShadowEntries.add(entry)
        chosenShadowIds.add(entry.id)
      }
    }

    val shadowList = chosenShadowEntries.map { it.id }
    val heroIds = shadowList.take(heroShadowCount.coerceAtLeast(0)).toSet()
    return AllocationPlan(
      activeIds = activeIds,
      shadowIds = shadowList,
      heroShadowIds = heroIds,
    )
  }

  private fun scoreCandidate(
    c: LightCandidate,
    roomCenter: FloatArray,
    roomFloorY: Float,
    camera: CameraView?,
    camFwdX: Float,
    camFwdY: Float,
    camFwdZ: Float,
    selectedLightId: String?,
    wasShadow: Boolean,
    wasHero: Boolean,
  ): Float {
    val sourceWeight = when (c.source) {
      "user" -> 1.42f
      "imported" -> 1.26f
      "library" -> 1.24f
      else -> 1.00f
    }
    val categoryWeight = when (c.category) {
      "chandelier", "pendant", "downlight", "spotlight", "floor_lamp" -> 1.15f
      "sconce" -> 0.94f
      "table_lamp" -> 0.84f
      else -> 0.72f
    }
    val fluxWeight = ((c.lumens * c.intensityScale) / 1200f).coerceIn(0.45f, 1.85f)
    val selectedBoost = if (c.id == selectedLightId) 3.2f else 1.0f
    val hysteresis = (if (wasShadow) HYSTERESIS_SHADOW_MULT else 1.0f) *
      (if (wasHero) HYSTERESIS_HERO_MULT else 1.0f)

    if (camera == null) {
      // Initial fallback before first camera frame: favor central room fixtures.
      val dx = c.x - roomCenter[0]
      val dz = c.z - roomCenter[2]
      val distSq = dx * dx + dz * dz
      val centerWeight = 1.0f / (1.0f + distSq / 24.0f)
      return sourceWeight * categoryWeight * fluxWeight * centerWeight * selectedBoost * hysteresis
    }

    // Evaluate proximity & visibility to BOTH the fixture and its illuminated floor pool
    // so an overhead pendant slightly above/behind the camera still scores high when its
    // light pool & shadows sit directly in front of the viewer.
    val toFixX = c.x - camera.x
    val toFixY = c.y - camera.y
    val toFixZ = c.z - camera.z
    val distFix = sqrt(toFixX * toFixX + toFixY * toFixY + toFixZ * toFixZ).coerceAtLeast(0.05f)
    val dotFix = (toFixX * camFwdX + toFixY * camFwdY + toFixZ * camFwdZ) / distFix

    val heightAboveFloor = (c.y - roomFloorY).coerceIn(0.4f, max(c.range * 0.75f, 2.5f))
    val rayT = if (c.dy < -0.15f) {
      (heightAboveFloor / -c.dy).coerceAtMost(c.range * 0.85f)
    } else {
      min(heightAboveFloor, c.range * 0.45f)
    }
    val poolX = c.x + c.dx * rayT
    val poolY = max(roomFloorY + 0.15f, c.y + c.dy * rayT)
    val poolZ = c.z + c.dz * rayT
    val toPoolX = poolX - camera.x
    val toPoolY = poolY - camera.y
    val toPoolZ = poolZ - camera.z
    val distPool = sqrt(toPoolX * toPoolX + toPoolY * toPoolY + toPoolZ * toPoolZ).coerceAtLeast(0.05f)
    val dotPool = (toPoolX * camFwdX + toPoolY * camFwdY + toPoolZ * camFwdZ) / distPool

    val effectiveDist = min(distFix, distPool * 0.92f)
    val bestDot = max(dotFix, dotPool)

    val distRef = max(c.range * 0.72f, 4.2f)
    val distRatio = effectiveDist / distRef
    val distWeight = 1.0f / (1.0f + distRatio * distRatio)

    // Smooth frustum weighting: center of view wins, periphery stays well-supported,
    // lights far behind the viewer yield slots to rooms ahead of the camera.
    val viewWeight = when {
      bestDot >= 0.25f -> 1.0f + (bestDot - 0.25f) * 0.60f // 1.00 .. 1.45
      bestDot >= -0.20f -> 0.68f + ((bestDot + 0.20f) / 0.45f) * 0.32f // 0.68 .. 1.00
      effectiveDist < 3.0f -> 0.62f // immediate overhead/adjacent zone keeps shadow stability
      else -> (0.24f + ((bestDot + 1.0f) / 0.80f) * 0.40f).coerceIn(0.22f, 0.64f)
    }

    return sourceWeight * categoryWeight * fluxWeight * distWeight * viewWeight * selectedBoost * hysteresis
  }
}
