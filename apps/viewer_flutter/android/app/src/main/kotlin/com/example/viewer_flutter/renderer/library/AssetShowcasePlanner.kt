package com.example.viewer_flutter.renderer.library

import android.util.Log
import java.util.UUID
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * Computes showcase, bulk-instancing, and unique stress-test placement layouts
 * for [VisualizationAssetLibrary].
 */
internal object AssetShowcasePlanner {
  private const val TAG = "LumenSample"

  private data class LayoutSlot(val id: String, val dx: Float, val dz: Float, val rotY: Float)

  private val baseShowcase = listOf(
    LayoutSlot("dining_table", 0.0f, 0.0f, 0f),
    LayoutSlot("nordic_sofa", 0.0f, -1.75f, 0f),
    LayoutSlot("accent_chair", -1.60f, 0.15f, 72f),
    LayoutSlot("accent_chair", 1.60f, 0.15f, -72f),
    LayoutSlot("arc_floor_lamp", -1.35f, -1.55f, 35f),
    LayoutSlot("ficus_planter", -2.25f, -1.65f, 20f),
    LayoutSlot("ficus_planter", 2.25f, -1.65f, -25f),
  )

  private val exteriorShowcaseExtras = listOf(
    LayoutSlot("park_bench", -4.6f, 0.4f, 88f),
    LayoutSlot("park_bench", 4.6f, 0.4f, -88f),
    LayoutSlot("ficus_planter", -4.6f, 1.8f, 15f),
    LayoutSlot("ficus_planter", 4.6f, -1.1f, -35f),
    LayoutSlot("dining_table", 0.0f, 3.6f, 45f),
    LayoutSlot("accent_chair", -1.35f, 3.6f, 90f),
    LayoutSlot("accent_chair", 1.35f, 3.6f, -90f),
    LayoutSlot("nordic_sofa", 0.0f, 5.2f, 180f),
    LayoutSlot("arc_floor_lamp", 1.45f, 5.0f, -145f),
  )

  fun placeDiverseShowcase(
    anchorX: Float,
    y: Float,
    anchorZ: Float,
    scale: Float,
    isExterior: Boolean,
    hasAsset: (String) -> Boolean,
    spawn: (String, Float, Float, Float, Float, Float) -> PlacedInstance?,
  ): String? {
    val layout = if (isExterior) baseShowcase + exteriorShowcaseExtras else baseShowcase
    var lastPlacedId: String? = null
    for (slot in layout) {
      if (!hasAsset(slot.id)) continue
      val inst = spawn(slot.id, anchorX + slot.dx * scale, y, anchorZ + slot.dz * scale, slot.rotY, scale)
      if (inst != null) lastPlacedId = inst.instanceId
    }
    return lastPlacedId
  }

  fun placeBulkGrid(
    assetId: String,
    count: Int,
    centerX: Float,
    y: Float,
    centerZ: Float,
    scale: Float,
    proto: AssetPrototype,
    spawn: (String, Float, Float, Float, Float, Float) -> PlacedInstance?,
  ): Int {
    val n = count.coerceIn(1, 500)
    val cols = sqrt(n.toDouble()).roundToInt().coerceAtLeast(1)
    val spacingX = max(1.4f, proto.entry.dimW * 1.35f) * scale
    val spacingZ = max(1.4f, proto.entry.dimD * 1.65f) * scale
    var placedIdx = 0
    val rows = (n + cols - 1) / cols
    for (r in 0 until rows) {
      for (c in 0 until cols) {
        if (placedIdx >= n) break
        val px = centerX + (c - (cols - 1) * 0.5f) * spacingX
        val pz = centerZ + (r - (rows - 1) * 0.5f) * spacingZ
        val yaw = ((placedIdx * 37) % 360).toFloat()
        spawn(assetId, px, y, pz, yaw, scale)
        placedIdx++
      }
    }
    return placedIdx
  }

  fun placeUniqueStressGrid(
    count: Int,
    centerX: Float,
    y: Float,
    centerZ: Float,
    scale: Float,
    prototypeLoader: AssetPrototypeLoader,
    renderSystem: AssetRenderSystem,
    placed: MutableMap<String, PlacedInstance>,
  ) {
    val startNs = System.nanoTime()
    val n = count.coerceIn(10, 1200)
    val cols = sqrt(n.toDouble()).roundToInt().coerceAtLeast(1)
    val rows = (n + cols - 1) / cols
    val spacing = 2.25f * scale
    val rng = Random(20261223)

    var created = 0
    for (r in 0 until rows) {
      for (c in 0 until cols) {
        if (created >= n) break
        val uid = "uniq_${created}_${System.nanoTime() % 10000}"
        val shapeKind = created % 4
        val (w, h, d) = when (shapeKind) {
          0 -> Triple(0.74f + rng.nextFloat() * 0.90f, 0.78f + rng.nextFloat() * 0.14f, 0.70f + rng.nextFloat() * 0.18f)
          1 -> Triple(0.90f + rng.nextFloat() * 0.65f, 0.45f + rng.nextFloat() * 0.32f, 0.65f + rng.nextFloat() * 0.40f)
          2 -> Triple(0.85f + rng.nextFloat() * 0.55f, 0.85f + rng.nextFloat() * 0.75f, 0.36f + rng.nextFloat() * 0.16f)
          else -> Triple(0.42f + rng.nextFloat() * 0.24f, 1.25f + rng.nextFloat() * 0.50f, 0.42f + rng.nextFloat() * 0.24f)
        }
        val proto = prototypeLoader.createUniqueProceduralPrototype(uid, shapeKind, w, h, d, rng, renderSystem.currentFrame())
          ?: return
        val px = centerX + (c - (cols - 1) * 0.5f) * spacing + (rng.nextFloat() - 0.5f) * 0.5f * scale
        val pz = centerZ + (r - (rows - 1) * 0.5f) * spacing + (rng.nextFloat() - 0.5f) * 0.5f * scale
        val groundedY = y - proto.localBaseY() * scale
        val inst = PlacedInstance(
          instanceId = UUID.randomUUID().toString(),
          assetId = uid,
          x = px,
          y = groundedY,
          z = pz,
          rotYDeg = rng.nextFloat() * 360f,
          scale = scale,
          activeLod = 1,
          boundingRadius = proto.boundingRadius,
          isProceduralUnique = true,
        )
        renderSystem.createEntityForLod(inst, proto)
        placed[inst.instanceId] = inst
        created++
      }
    }
    val ms = (System.nanoTime() - startNs) / 1_000_000L
    Log.i(TAG, "Generated $created COMPLETELY UNIQUE non-instanced elements in ${ms}ms")
  }
}
