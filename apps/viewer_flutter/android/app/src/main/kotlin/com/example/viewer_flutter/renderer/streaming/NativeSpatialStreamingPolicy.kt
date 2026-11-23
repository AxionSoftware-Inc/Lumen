package com.example.viewer_flutter

import kotlin.math.sqrt

/**
 * Google-Earth-style residency policy for very large BIM projects.
 *
 * The renderer may know about every building/floor/chunk, but only a bounded
 * camera-relevant working set should be resident on the GPU. This policy is
 * deliberately independent from Filament resources so it can be tested and
 * later shared by Android/desktop render backends.
 *
 * IMPORTANT: policy evaluation must be metadata-only. Reading a chunk's
 * positions/indices here would materialize cold native geometry merely to
 * decide whether that geometry should be loaded, defeating CPU lazy loading.
 */
internal class NativeSpatialStreamingPolicy(
  private val config: Config = Config(),
) {
  data class Config(
    val maxResidentChunks: Int = 4096,
    val maxResidentBytes: Long = 512L * 1024L * 1024L,
    val alwaysResidentDistanceMeters: Double = 120.0,
    val streamDistanceMeters: Double = 1800.0,
    val residentHysteresisMultiplier: Double = 1.35,
    val rearHemisphereDotThreshold: Double = -0.35,
  )

  data class Camera(
    val position: ScenePoint,
    val forward: ScenePoint,
  )

  data class Chunk(
    val index: Int,
    val bounds: SceneBounds,
    val estimatedGpuBytes: Long,
    val kind: String = "proxy",
    val visible: Boolean = true,
  )

  data class Decision(
    val loadOrder: List<Int>,
    val keepResident: Set<Int>,
    val evict: Set<Int>,
    val targetResidentBytes: Long,
  )

  private var cachedBoundsData = DoubleArray(0)
  private var cachedBytesData = LongArray(0)
  private var cachedPrioData = IntArray(0)
  private var cachedVisData = BooleanArray(0)
  private var cachedResidentArray = IntArray(0)

  fun decide(
    camera: Camera,
    chunks: List<Chunk>,
    currentResident: Set<Int>,
  ): Decision {
    if (chunks.isEmpty()) {
      return Decision(
        loadOrder = emptyList(),
        keepResident = emptySet(),
        evict = currentResident,
        targetResidentBytes = 0L,
      )
    }

    try {
      val chunkCount = chunks.size
      val neededBounds = chunkCount * 6
      if (cachedBoundsData.size < neededBounds) {
        cachedBoundsData = DoubleArray(neededBounds)
      }
      if (cachedBytesData.size < chunkCount) {
        cachedBytesData = LongArray(chunkCount)
      }
      if (cachedPrioData.size < chunkCount) {
        cachedPrioData = IntArray(chunkCount)
      }
      if (cachedVisData.size < chunkCount) {
        cachedVisData = BooleanArray(chunkCount)
      }
      val boundsData = cachedBoundsData
      val bytesData = cachedBytesData
      val prioData = cachedPrioData
      val visData = cachedVisData
      for (i in 0 until chunkCount) {
        val c = chunks[i]
        boundsData[i * 6] = c.bounds.min.x
        boundsData[i * 6 + 1] = c.bounds.min.y
        boundsData[i * 6 + 2] = c.bounds.min.z
        boundsData[i * 6 + 3] = c.bounds.max.x
        boundsData[i * 6 + 4] = c.bounds.max.y
        boundsData[i * 6 + 5] = c.bounds.max.z
        bytesData[i] = c.estimatedGpuBytes
        prioData[i] = kindPriority(c.kind)
        visData[i] = c.visible
      }
      val resSize = currentResident.size
      val resArray: IntArray? = if (resSize > 0) {
        if (cachedResidentArray.size < resSize) {
          cachedResidentArray = IntArray(resSize)
        }
        var rIdx = 0
        for (item in currentResident) {
          cachedResidentArray[rIdx++] = item
        }
        cachedResidentArray
      } else {
        null
      }
      val raw = NativeBimCacheBridge.nativeDecideSpatialStreaming(
        cameraPosX = camera.position.x,
        cameraPosY = camera.position.y,
        cameraPosZ = camera.position.z,
        cameraFwdX = camera.forward.x,
        cameraFwdY = camera.forward.y,
        cameraFwdZ = camera.forward.z,
        chunkBoundsData = boundsData,
        chunkBytesData = bytesData,
        chunkPrioritiesData = prioData,
        chunkVisibilitiesData = visData,
        chunkCount = chunkCount,
        residentIndicesData = resArray,
        residentCount = currentResident.size,
        maxResidentChunks = config.maxResidentChunks,
        maxResidentBytes = config.maxResidentBytes,
        alwaysResidentDist = config.alwaysResidentDistanceMeters,
        streamDist = config.streamDistanceMeters,
        hysteresisMult = config.residentHysteresisMultiplier,
        rearDotThreshold = config.rearHemisphereDotThreshold,
      )
      if (raw != null && raw.size >= 5) {
        val loadCount = raw[0]
        val keepCount = raw[1]
        val evictCount = raw[2]
        val targetBytesHigh = raw[3].toLong() and 0xFFFFFFFFL
        val targetBytesLow = raw[4].toLong() and 0xFFFFFFFFL
        val targetBytes = (targetBytesHigh shl 32) or targetBytesLow
        var offset = 5
        val loadOrder = ArrayList<Int>(loadCount)
        repeat(loadCount) { loadOrder.add(raw[offset++]) }
        val keep = LinkedHashSet<Int>(keepCount)
        repeat(keepCount) { keep.add(raw[offset++]) }
        val evict = LinkedHashSet<Int>(evictCount)
        repeat(evictCount) { evict.add(raw[offset++]) }
        return Decision(
          loadOrder = loadOrder,
          keepResident = keep,
          evict = evict,
          targetResidentBytes = targetBytes,
        )
      }
    } catch (_: Throwable) {
      // Fall back to Kotlin implementation below
    }

    val forward = normalize(camera.forward)
    val ranked = ArrayList<RankedChunk>(minOf(chunks.size, config.maxResidentChunks * 4))
    var nearest: RankedChunk? = null
    for (chunk in chunks) {
      if (!chunk.visible) continue
      val center = center(chunk.bounds)
      val dx = center.x - camera.position.x
      val dy = center.y - camera.position.y
      val dz = center.z - camera.position.z
      val distanceSquared = dx * dx + dy * dy + dz * dz
      val distance = sqrt(distanceSquared).coerceAtLeast(1e-9)
      val viewDot = (dx * forward.x + dy * forward.y + dz * forward.z) / distance
      val candidate = RankedChunk(
        chunk = chunk,
        distance = distance,
        viewDot = viewDot,
        kindPriority = kindPriority(chunk.kind),
      )
      if (nearest == null || candidate.distance < nearest!!.distance) nearest = candidate

      val wasResident = currentResident.contains(chunk.index)
      val distanceLimit = config.streamDistanceMeters *
        if (wasResident) config.residentHysteresisMultiplier else 1.0
      val near = distance <= config.alwaysResidentDistanceMeters
      if (!near && (distance > distanceLimit || viewDot < config.rearHemisphereDotThreshold)) {
        continue
      }
      ranked.add(candidate)
    }

    // A bad/temporary camera vector must never blank the viewport completely.
    // Keep the nearest chunk as a deterministic emergency LOD0 fallback when
    // no chunk passes the normal distance/frustum relevance test.
    if (ranked.isEmpty()) nearest?.let(ranked::add)

    ranked.sortWith(
      compareBy<RankedChunk> { it.kindPriority }
        .thenByDescending { it.distance <= config.alwaysResidentDistanceMeters }
        .thenByDescending { it.viewDot }
        .thenBy { it.distance }
        .thenBy { it.chunk.index },
    )

    val target = LinkedHashSet<Int>(minOf(config.maxResidentChunks, ranked.size))
    var targetBytes = 0L
    for (rankedChunk in ranked) {
      if (target.size >= config.maxResidentChunks) break
      val bytes = rankedChunk.chunk.estimatedGpuBytes.coerceAtLeast(0L)
      if (target.isNotEmpty() && targetBytes + bytes > config.maxResidentBytes) continue
      target.add(rankedChunk.chunk.index)
      targetBytes += bytes
    }

    val loadOrder = ArrayList<Int>(target.size)
    for (rankedChunk in ranked) {
      val index = rankedChunk.chunk.index
      if (target.contains(index) && !currentResident.contains(index)) loadOrder.add(index)
    }
    val keep = currentResident.filterTo(linkedSetOf()) { target.contains(it) }
    val evict = currentResident.filterTo(linkedSetOf()) { !target.contains(it) }

    return Decision(
      loadOrder = loadOrder,
      keepResident = keep,
      evict = evict,
      targetResidentBytes = targetBytes,
    )
  }

  fun chunksFromCache(
    chunks: List<NativeBimCacheChunk>,
    visibleKinds: Set<String> = emptySet(),
  ): List<Chunk> =
    chunks.mapIndexed { index, chunk ->
      val normalizedKind = normalizeKind(chunk.kind)
      Chunk(
        index = index,
        bounds = chunk.sourceBounds,
        // Metadata-only estimate: do not touch chunk.positions/indices here.
        estimatedGpuBytes = chunk.estimatedGpuBytes,
        kind = normalizedKind,
        visible = visibleKinds.isEmpty() || visibleKinds.contains(normalizedKind),
      )
    }

  private data class RankedChunk(
    val chunk: Chunk,
    val distance: Double,
    val viewDot: Double,
    val kindPriority: Int,
  )

  private fun kindPriority(kind: String): Int = when (normalizeKind(kind)) {
    "wall", "floor", "ceiling", "slab", "roof", "column", "beam" -> 0
    "door", "window" -> 1
    "room" -> 2
    "stair" -> 3
    else -> 4
  }

  private fun center(bounds: SceneBounds): ScenePoint = ScenePoint(
    (bounds.min.x + bounds.max.x) * 0.5,
    (bounds.min.y + bounds.max.y) * 0.5,
    (bounds.min.z + bounds.max.z) * 0.5,
  )

  private fun normalize(value: ScenePoint): ScenePoint {
    val length = sqrt(value.x * value.x + value.y * value.y + value.z * value.z)
    if (length <= 1e-9) return ScenePoint(0.0, 0.0, -1.0)
    return ScenePoint(value.x / length, value.y / length, value.z / length)
  }
}
