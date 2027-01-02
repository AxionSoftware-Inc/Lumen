package com.example.viewer_flutter.renderer.lighting

import android.util.Log
import com.google.android.filament.Engine
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.materials.OpticalSurface

/** Approximate diffuse transport, projected onto the three lights used by the mobile rig. */
internal class InteriorGiSolver {
  data class GiSolution(
    val floorBleedPos: FloatArray,
    val floorBleedRgb: FloatArray,
    val floorBleedPower: Float,
    val wallBleedPos: FloatArray,
    val wallBleedRgb: FloatArray,
    val wallBleedPower: Float,
    val deepFillPos: FloatArray,
    val deepFillRgb: FloatArray,
    val deepFillPower: Float,
    val avgFloorRgb: FloatArray,
    val avgWallRgb: FloatArray,
    val avgCeilingRgb: FloatArray,
  )

  private data class CachedSurfelTransport(
    val transfer: InteriorLightTransfer,
    val floorRgb: FloatArray,
    val wallRgb: FloatArray,
    val ceilRgb: FloatArray,
  )

  internal var transport: InteriorLightTransfer = InteriorLightTransfer()
  private val transportByClay = HashMap<Boolean, CachedSurfelTransport>(2)
  private val surfelCount get() = transport.patches.size

  private var avgFloorRgb = floatArrayOf(0.45f, 0.39f, 0.32f)
  private var avgWallRgb = floatArrayOf(0.62f, 0.59f, 0.56f)
  private var avgCeilingRgb = floatArrayOf(0.74f, 0.73f, 0.71f)

  private var lastKey: String = ""
  private var lastSunDiagKey: String = ""
  private var cachedSolution: GiSolution? = null
  private val solutionCache = object : LinkedHashMap<String, GiSolution>(8, 0.75f, true) {
    override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, GiSolution>?): Boolean = size > 6
  }

  fun invalidate() {
    lastKey = ""
    lastSunDiagKey = ""
    solutionCache.clear()
  }

  fun sampleSurfels(
    engine: Engine,
    asset: TexturedGltfAsset,
    roomCenter: FloatArray,
    roomHalf: FloatArray,
    floorY: Float,
    ceilingY: Float,
    clayMode: Boolean = false,
    clearCache: Boolean = true,
  ) {
    if (clearCache) {
      transportByClay.clear()
      solutionCache.clear()
    } else {
      transportByClay[clayMode]?.let { cached ->
        transport = cached.transfer
        avgFloorRgb = cached.floorRgb
        avgWallRgb = cached.wallRgb
        avgCeilingRgb = cached.ceilRgb
        lastKey = ""
        lastSunDiagKey = ""
        Log.i("LumenSample", "GI surfel cache hit (clay=$clayMode, patches=$surfelCount)")
        return
      }
    }
    transport = InteriorLightTransfer()
    lastKey = ""
    cachedSolution = null
    val layout = asset.materialsLayout ?: return
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val xform = FloatArray(16)

    var fSumR = 0f; var fSumG = 0f; var fSumB = 0f; var fArea = 0f
    var wSumR = 0f; var wSumG = 0f; var wSumB = 0f; var wArea = 0f
    var cSumR = 0f; var cSumG = 0f; var cSumB = 0f; var cArea = 0f

    val start = System.nanoTime()
    val maxTrisPerPrim = 48
    val roomSpan = max(roomHalf[0], roomHalf[2]).coerceAtLeast(1.5f)
    val maxDistSq = (roomSpan * 2.2f) * (roomSpan * 2.2f)
    val maxBlockerDistSq = max(roomSpan * 3.8f, 18f).let { it * it }

    for (entity in asset.renderableEntities) {
      if (asset.isLightPassthroughEntity(entity) || asset.isExteriorShellEntity(entity)) continue
      val eLower = asset.nameOf(entity).lowercase(Locale.ROOT)
      val entityIsSheerCurtain = !TexturedGltfAsset.isNonOpeningFurnitureEntity(eLower) && (
        eLower.contains("curtain") || eLower.contains("tulle") || eLower.contains("sheer") ||
          eLower.contains("parda") || eLower.contains("voile")
      )
      if (entityIsSheerCurtain) continue
      val rInst = rm.getInstance(entity)
      if (rInst == 0) continue
      val primCount = rm.getPrimitiveCount(rInst)
      if (primCount <= 0) continue

      val matNames = List(primCount) { rm.getMaterialInstanceAt(rInst, it).name.orEmpty() }
      val slots = asset.giPrimitives(entity) ?: layout.primitives(asset.nameOf(entity), matNames) ?: continue

      val tInst = tm.getInstance(entity)
      if (tInst != 0) {
        tm.getWorldTransform(tInst, xform)
      } else {
        xform.fill(0f)
        xform[0] = 1f; xform[5] = 1f; xform[10] = 1f; xform[15] = 1f
      }

      for (pIndex in 0 until primCount) {
        val prim = slots.getOrNull(pIndex) ?: continue
        if (prim.positions == null) continue
        val mat = layout.description(prim.material) ?: continue
        val override = asset.giPreset(prim.material)
        val mRaw: String = matNames.getOrElse(pIndex) { "" }
        val mLower = mRaw.lowercase(Locale.ROOT)
        val primMatName: String = layout.name(prim.material)
        val pLower = primMatName.lowercase(Locale.ROOT)
        val isCurtain =
          mLower.contains("curtain") || mLower.contains("tulle") || mLower.contains("sheer") ||
            mLower.contains("parda") || mLower.contains("voile") ||
            pLower.contains("curtain") || pLower.contains("tulle") || pLower.contains("sheer") ||
            pLower.contains("parda") || pLower.contains("voile")
        val opticalSurface = OpticalSurface.fromMaterialName(mRaw)
          ?: OpticalSurface.fromMaterialName(primMatName)
        val isOpticalGlazing = opticalSurface != null && opticalSurface != OpticalSurface.WATER
        val isGlazingOrCurtain = TexturedGltfAsset.isGlazingMaterialName(mLower) ||
          TexturedGltfAsset.isGlazingMaterialName(pLower) ||
          isOpticalGlazing || isCurtain
        if (override?.optical != null || isGlazingOrCurtain || (override == null &&
            (mat.transparent || mat.transmission || mat.masked || mat.unlit ||
              mat.isArchitecturalLampEmissive))
        ) continue
        val clay = asset.isClaySurface(entity, pIndex)
        val metal = override?.let { it.metallic > 0.5f } ?: mat.explicitMetallic
        fun reflectance(channel: Int, base: Float): Float {
          if (clay) return when (channel) { 0 -> 0.64f; 1 -> 0.63f; else -> 0.61f }
          if (metal) return 0f
          if (override != null) {
            val value = (override.swatch shr (16 - 8*channel) and 255) / 255.0
            return Math.pow(value, 2.2).toFloat().coerceIn(0.04f, 0.85f)
          }
          val mean = mat.diffuseMean?.get(channel) ?: if (mat.hasColorMap) 0.45f else 1f
          return (base*mean).coerceIn(0.04f, 0.85f)
        }
        val albR = reflectance(0, mat.baseColorR)
        val albG = reflectance(1, mat.baseColorG)
        val albB = reflectance(2, mat.baseColorB)

        val triTotal = (prim.indices?.count ?: prim.positions.count) / if (prim.mode == 4) 3 else 1
        val limit = maxTrisPerPrim
        val areaScale = max(1f, triTotal.toFloat() / limit.toFloat())

        layout.forEachShadowTriangle(prim, maxTriangles = limit) { ax, ay, az, bx, by, bz, cx, cy, cz ->
          val wax = xform[0] * ax + xform[4] * ay + xform[8] * az + xform[12]
          val way = xform[1] * ax + xform[5] * ay + xform[9] * az + xform[13]
          val waz = xform[2] * ax + xform[6] * ay + xform[10] * az + xform[14]
          val wbx = xform[0] * bx + xform[4] * by + xform[8] * bz + xform[12]
          val wby = xform[1] * bx + xform[5] * by + xform[9] * bz + xform[13]
          val wbz = xform[2] * bx + xform[6] * by + xform[10] * bz + xform[14]
          val wcx = xform[0] * cx + xform[4] * cy + xform[8] * cz + xform[12]
          val wcy = xform[1] * cx + xform[5] * cy + xform[9] * cz + xform[13]
          val wcz = xform[2] * cx + xform[6] * cy + xform[10] * cz + xform[14]

          val mx = (wax + wbx + wcx) / 3f
          val my = (way + wby + wcy) / 3f
          val mz = (waz + wbz + wcz) / 3f
          val ddx = mx - roomCenter[0]
          val ddz = mz - roomCenter[2]
          val distSq = ddx * ddx + ddz * ddz
          if (distSq > maxBlockerDistSq) return@forEachShadowTriangle

          val ux = wbx - wax; val uy = wby - way; val uz = wbz - waz
          val vx = wcx - wax; val vy = wcy - way; val vz = wcz - waz
          val crx = uy * vz - uz * vy
          val cry = uz * vx - ux * vz
          val crz = ux * vy - uy * vx
          val len = sqrt(crx * crx + cry * cry + crz * crz)
          if (!len.isFinite() || len < 1e-5f) return@forEachShadowTriangle
          if (distSq > maxDistSq || my < floorY - 0.12f || my > ceilingY + 0.12f) {
            transport.addBlockerOnly(wax, way, waz, ux, uy, uz, vx, vy, vz, crx / len, cry / len, crz / len, len)
            return@forEachShadowTriangle
          }

          // Orient large enclosing faces toward the occupied side of the room.
          // Preserve the authored normals of smaller furniture and internal partitions.
          val shell = (abs(cry) > len * 0.75f && (my < floorY + 0.08f || my > ceilingY - 0.08f)) ||
            (abs(cry) < len * 0.25f && (abs(ddx) > roomHalf[0] * 0.95f || abs(ddz) > roomHalf[2] * 0.95f))
          val outward = crx * ddx + cry * (my - roomCenter[1]) + crz * ddz
          val normalScale = if (shell && outward > 0f) -1f / len else 1f / len
          val snx = crx * normalScale
          val sny = cry * normalScale
          val snz = crz * normalScale
          val triArea = (len * 0.5f * areaScale).coerceIn(0.002f, 24f)

          transport.triangle(wax,way,waz,ux,uy,uz,vx,vy,vz,crx/len,cry/len,crz/len,len,triArea,albR,albG,albB, normalScale < 0f)
          if (metal && !clay) return@forEachShadowTriangle

          if (sny > 0.65f && my <= floorY + 0.55f) {
            fSumR += albR * triArea; fSumG += albG * triArea; fSumB += albB * triArea; fArea += triArea
          } else if (sny < -0.65f && my >= ceilingY - 0.65f) {
            cSumR += albR * triArea; cSumG += albG * triArea; cSumB += albB * triArea; cArea += triArea
          } else if (abs(sny) < 0.55f) {
            wSumR += albR * triArea; wSumG += albG * triArea; wSumB += albB * triArea; wArea += triArea
          }
        }
      }

    }

    transport.prepare()
    Log.i("LumenSample", "GI visibility: $surfelCount patches in ${(System.nanoTime()-start)/1000000}ms")
    avgFloorRgb = floatArrayOf(0.45f, 0.39f, 0.32f)
    avgWallRgb = floatArrayOf(0.62f, 0.59f, 0.56f)
    avgCeilingRgb = floatArrayOf(0.74f, 0.73f, 0.71f)
    if (fArea > 0.05f) avgFloorRgb = floatArrayOf(fSumR / fArea, fSumG / fArea, fSumB / fArea)
    if (wArea > 0.05f) avgWallRgb = floatArrayOf(wSumR / wArea, wSumG / wArea, wSumB / wArea)
    if (cArea > 0.05f) avgCeilingRgb = floatArrayOf(cSumR / cArea, cSumG / cArea, cSumB / cArea)
    transportByClay[clayMode] = CachedSurfelTransport(transport, avgFloorRgb, avgWallRgb, avgCeilingRgb)
  }

  fun solveIfDirty(
    lightKey: String,
    sunDirection: FloatArray,
    sunRgb: FloatArray,
    sunStrength: Float,
    portals: List<WindowPortal>,
    skyRgb: FloatArray,
    skyStrength: Float,
    roomCenter: FloatArray,
    roomHalf: FloatArray,
    floorY: Float,
    fixturePositions: List<FloatArray> = emptyList(),
    fixtureRgb: FloatArray = floatArrayOf(1.0f, 0.78f, 0.54f),
    fixtureStrength: Float = 0f,
    clayMode: Boolean = false,
  ): GiSolution? {
    val key = lightKey
    if (key == lastKey) return cachedSolution
    solutionCache[key]?.let { hit ->
      lastKey = key
      cachedSolution = hit
      Log.i("LumenSample", "InteriorGI cache hit (key=$key)")
      return hit
    }
    if (surfelCount == 0) return null
    val t0 = System.nanoTime()

    val footprint = max(1f, 4f*roomHalf[0]*roomHalf[2])
    val sx = -sunDirection[0]
    val sy = -sunDirection[1]
    val sz = -sunDirection[2]
    val activeFixtures = if (fixtureStrength > 0.01f && fixturePositions.isNotEmpty()) {
      fixturePositions.take(6)
    } else {
      emptyList()
    }
    val fixturePerLightGain = if (activeFixtures.isNotEmpty()) {
      fixtureStrength / sqrt(activeFixtures.size.toFloat())
    } else {
      0f
    }

    // Accumulators for 3 spatial bounce lobes: floor bleed, wall bleed, and deep room fill.
    var flW = 0f; var flR = 0f; var flG = 0f; var flB = 0f
    var flX = 0f; var flY = 0f; var flZ = 0f

    var wlW = 0f; var wlR = 0f; var wlG = 0f; var wlB = 0f
    var wlX = 0f; var wlY = 0f; var wlZ = 0f
    var wlNx = 0f; var wlNz = 0f

    var dpW = 0f; var dpR = 0f; var dpG = 0f; var dpB = 0f
    var dpX = 0f; var dpY = 0f; var dpZ = 0f

    val first = FloatArray(surfelCount * 3)
    for ((i,p) in transport.patches.withIndex()) {
      val cosine = max(0f,p.nx*sx + p.ny*sy + p.nz*sz)
      val sun = if (cosine > 0f && portals.any { transport.sunVisible(p,sx,sy,sz,it) })
        cosine*sunStrength else 0f
      var sky = 0f
      for (window in portals) sky += transport.sky(p,window)
      sky = sky.coerceAtMost(1f)*skyStrength
      var fixtureIrr = 0f
      if (fixturePerLightGain > 0f) {
        for (fp in activeFixtures) {
          val lx = fp[0] - p.x
          val ly = fp[1] - p.y
          val lz = fp[2] - p.z
          val distSq = lx * lx + ly * ly + lz * lz
          val dist = sqrt(distSq).coerceAtLeast(0.25f)
          val ndl = (p.nx * lx + p.ny * ly + p.nz * lz) / dist
          if (ndl > 0f) {
            val att = 1.0f / (1.0f + distSq * 0.28f)
            fixtureIrr += ndl * att * fixturePerLightGain
          }
        }
        fixtureIrr = fixtureIrr.coerceAtMost(2.2f)
      }
      first[3*i] = (sunRgb[0]*sun + skyRgb[0]*sky + fixtureRgb[0]*fixtureIrr)*p.r
      first[3*i+1] = (sunRgb[1]*sun + skyRgb[1]*sky + fixtureRgb[1]*fixtureIrr)*p.g
      first[3*i+2] = (sunRgb[2]*sun + skyRgb[2]*sky + fixtureRgb[2]*fixtureIrr)*p.b
    }
    val second = transport.secondBounce(first)
    for ((i,p) in transport.patches.withIndex()) {
      val x = p.x; val y = p.y; val z = p.z
      val nX = p.nx; val nY = p.ny; val nZ = p.nz
      val radR = first[3*i]*p.area
      val radG = first[3*i+1]*p.area
      val radB = first[3*i+2]*p.area
      val energy = radR + radG + radB

      when {
        nY > 0.65f && y <= floorY + 0.50f -> {
          flW += energy
          flR += radR; flG += radG; flB += radB
          flX += x * energy; flY += y * energy; flZ += z * energy
        }
        abs(nY) < 0.55f -> {
          wlW += energy
          wlR += radR; wlG += radG; wlB += radB
          wlX += x * energy; wlY += y * energy; wlZ += z * energy
          wlNx += nX * energy; wlNz += nZ * energy
        }
      }

      val dEnergy = (second[3*i]+second[3*i+1]+second[3*i+2])*p.area
      dpW += dEnergy
      dpR += second[3*i]*p.area
      dpG += second[3*i+1]*p.area
      dpB += second[3*i+2]*p.area
      dpX += x * dEnergy; dpY += y * dEnergy; dpZ += z * dEnergy
    }

    fun normalizeChroma(r: Float, g: Float, b: Float, fallback: FloatArray): FloatArray {
      val mx = max(r, max(g, b))
      if (mx <= 1e-5f) return fallback.clone()
      // Preserve authentic warm/cool material color bleeding while avoiding oversaturation.
      val nr = r / mx
      val ng = g / mx
      val nb = b / mx
      return floatArrayOf(
        (0.32f + 0.68f * nr).coerceIn(0.25f, 1.0f),
        (0.32f + 0.68f * ng).coerceIn(0.25f, 1.0f),
        (0.32f + 0.68f * nb).coerceIn(0.25f, 1.0f),
      )
    }

    val floorBleedPos = if (flW > 1e-4f) {
      floatArrayOf(
        (flX / flW).coerceIn(roomCenter[0] - roomHalf[0] * 0.75f, roomCenter[0] + roomHalf[0] * 0.75f),
        (flY / flW + 0.34f).coerceIn(floorY + 0.25f, floorY + 0.85f),
        (flZ / flW).coerceIn(roomCenter[2] - roomHalf[2] * 0.75f, roomCenter[2] + roomHalf[2] * 0.75f),
      )
    } else {
      floatArrayOf(roomCenter[0], floorY + 0.42f, roomCenter[2])
    }
    val bounceGain = if (clayMode) 0.42f else 1.0f
    val floorBleedRgb = if (clayMode) {
      floatArrayOf(0.97f, 0.96f, 0.94f)
    } else {
      normalizeChroma(flR, flG, flB, floatArrayOf(1.0f, 0.90f, 0.78f))
    }
    val floorPower = ((flW / (footprint * 0.35f)) * bounceGain).coerceIn(0f, 1.85f)

    val wallBleedPos = if (wlW > 1e-4f) {
      val nLen = sqrt(wlNx * wlNx + wlNz * wlNz).coerceAtLeast(1e-4f)
      floatArrayOf(
        (wlX / wlW + (wlNx / nLen) * 0.45f).coerceIn(roomCenter[0] - roomHalf[0] * 0.80f, roomCenter[0] + roomHalf[0] * 0.80f),
        (wlY / wlW).coerceIn(floorY + 0.7f, max(floorY + 0.7f, roomCenter[1] + roomHalf[1] * 0.55f)),
        (wlZ / wlW + (wlNz / nLen) * 0.45f).coerceIn(roomCenter[2] - roomHalf[2] * 0.80f, roomCenter[2] + roomHalf[2] * 0.80f),
      )
    } else {
      floatArrayOf(roomCenter[0], roomCenter[1] + roomHalf[1] * 0.15f, roomCenter[2])
    }
    val wallBleedRgb = if (clayMode) {
      floatArrayOf(0.98f, 0.97f, 0.96f)
    } else {
      normalizeChroma(wlR, wlG, wlB, floatArrayOf(0.98f, 0.95f, 0.91f))
    }
    val wallPower = ((wlW / (footprint * 0.40f)) * bounceGain).coerceIn(0f, 1.75f)

    val deepFillPos = if (dpW > 1e-4f) {
      floatArrayOf(
        (dpX / dpW).coerceIn(roomCenter[0] - roomHalf[0] * 0.75f, roomCenter[0] + roomHalf[0] * 0.75f),
        (dpY / dpW + 0.35f).coerceIn(floorY + 1.0f, max(floorY + 1.0f, roomCenter[1] + roomHalf[1] * 0.75f)),
        (dpZ / dpW).coerceIn(roomCenter[2] - roomHalf[2] * 0.75f, roomCenter[2] + roomHalf[2] * 0.75f),
      )
    } else {
      floatArrayOf(roomCenter[0], roomCenter[1] + roomHalf[1] * 0.25f, roomCenter[2])
    }
    val deepFillRgb = if (clayMode) {
      floatArrayOf(0.96f, 0.96f, 0.96f)
    } else {
      normalizeChroma(dpR, dpG, dpB, floatArrayOf(0.96f, 0.94f, 0.92f))
    }
    val deepPower = ((dpW / (footprint * 0.12f)) * (if (clayMode) 0.38f else 1.0f)).coerceIn(0f, 1.65f)

    val solution = GiSolution(
      floorBleedPos = floorBleedPos,
      floorBleedRgb = floorBleedRgb,
      floorBleedPower = floorPower,
      wallBleedPos = wallBleedPos,
      wallBleedRgb = wallBleedRgb,
      wallBleedPower = wallPower,
      deepFillPos = deepFillPos,
      deepFillRgb = deepFillRgb,
      deepFillPower = deepPower,
      avgFloorRgb = avgFloorRgb,
      avgWallRgb = avgWallRgb,
      avgCeilingRgb = avgCeilingRgb,
    )
    lastKey = lightKey
    cachedSolution = solution
    solutionCache[lightKey] = solution
    val elapsedMs = (System.nanoTime() - t0) / 1_000_000L
    Log.i(
      "LumenSample",
      "InteriorGI solved 2-bounce radiosity (patches=$surfelCount, first=${flW+wlW}, second=$dpW, " +
        "floorBleed=[${"%.2f".format(Locale.US, floorBleedRgb[0])},${"%.2f".format(Locale.US, floorBleedRgb[1])},${"%.2f".format(Locale.US, floorBleedRgb[2])}], " +
        "wallBleed=[${"%.2f".format(Locale.US, wallBleedRgb[0])},${"%.2f".format(Locale.US, wallBleedRgb[1])},${"%.2f".format(Locale.US, wallBleedRgb[2])}]) " +
        "in ${elapsedMs}ms (key=$lightKey)",
    )
    return solution
  }

  private fun measureSunlitSurfels(
    sunDirection: FloatArray,
    portals: List<WindowPortal>,
    focusCenter: FloatArray? = null,
    zoneRadius: Float = Float.POSITIVE_INFINITY,
  ): Pair<Int, Float> {
    if (surfelCount == 0 || portals.isEmpty()) return 0 to 0f
    val sx = -sunDirection[0]
    val sy = -sunDirection[1]
    val sz = -sunDirection[2]
    if (sy <= 0.02f) return 0 to 0f
    var lit = 0
    var litArea = 0f
    var failCos = 0
    var failSkyVis = 0
    var failPortal = 0
    var failInner = 0
    var failOuter = 0
    val rSq = if (zoneRadius.isFinite()) zoneRadius * zoneRadius else Float.POSITIVE_INFINITY
    var checked = 0
    for (p in transport.patches) {
      if (focusCenter != null && rSq.isFinite()) {
        val dx = p.x - focusCenter[0]
        val dz = p.z - focusCenter[2]
        if (dx * dx + dz * dz > rSq) continue
      }
      checked++
      val cosine = p.nx * sx + p.ny * sy + p.nz * sz
      if (cosine <= 0.08f) {
        failCos++
        continue
      }
      var bestCode = 9
      for (it in portals) {
        if (it.skyVisibility < (if (it.isGlazedWindow) 0.26f else 0.38f)) {
          bestCode = minOf(bestCode, 8)
          continue
        }
        val st = transport.sunCheckStatus(p, sx, sy, sz, it)
        if (st == 0) {
          bestCode = 0
          break
        }
        if (st < bestCode) bestCode = st
      }
      when (bestCode) {
        0 -> {
          lit++
          litArea += p.area
        }
        1 -> failPortal++
        2 -> failInner++
        3 -> failOuter++
        else -> failSkyVis++
      }
    }
    if (focusCenter == null || !zoneRadius.isFinite()) {
      val threshold = max(6, surfelCount / 16)
      val diagKey = "${(sx * 20).toInt()}_${(sy * 20).toInt()}_${(sz * 20).toInt()}|${portals.size}|$surfelCount"
      if (diagKey != lastSunDiagKey) {
        lastSunDiagKey = diagKey
        Log.i(
          "LumenSample",
          "GI SunCheck: lit=$lit/$surfelCount area=${"%.2f".format(Locale.US, litArea)}m2 (need>=$threshold or >=3 & 0.50m2) " +
            "failCos=$failCos failSkyVis=$failSkyVis failPortal=$failPortal failInner=$failInner failOuter=$failOuter",
        )
      }
    } else if (checked < 8) {
      return measureSunlitSurfels(sunDirection, portals)
    }
    return lit to litArea
  }

  /** Fraction of sampled room surfels (`0f..1f`) receiving unoccluded direct sunlight. */
  fun sunCoverageFraction(sunDirection: FloatArray, portals: List<WindowPortal>): Float {
    if (surfelCount == 0 || portals.isEmpty()) return 0f
    return (measureSunlitSurfels(sunDirection, portals).first.toFloat() / surfelCount.toFloat()).coerceIn(0f, 1f)
  }

  /**
   * Returns true if meaningful direct sunlight enters the interior room surfels
   * along [sunDirection] (false before geometry is sampled or when overhang/walls block sun).
   */
  fun sunReachesInterior(sunDirection: FloatArray, portals: List<WindowPortal>): Boolean {
    if (surfelCount == 0) return true
    if (portals.isEmpty()) return false
    val (lit, litArea) = measureSunlitSurfels(sunDirection, portals)
    val threshold = max(6, surfelCount / 16)
    return lit >= threshold || (lit >= 3 && litArea >= 0.50f) || (lit >= 2 && litArea >= 4.0f)
  }

  /**
   * Evaluates direct sunlight reach specifically within the camera's active zone/room
   * so moving into a windowless or shaded wing switches to window-portal shadows even
   * when another wing of the building receives sunlight.
   */
  fun sunReachesCameraZone(
    sunDirection: FloatArray,
    portals: List<WindowPortal>,
    focusCenter: FloatArray?,
    zoneRadius: Float,
  ): Boolean {
    if (surfelCount == 0) return true
    if (portals.isEmpty()) return false
    if (focusCenter == null || !zoneRadius.isFinite()) {
      return sunReachesInterior(sunDirection, portals)
    }
    val (lit, litArea) = measureSunlitSurfels(sunDirection, portals, focusCenter, zoneRadius)
    val scale = (zoneRadius / 7.0f).coerceAtLeast(1.0f)
    return lit >= 3 || (lit >= 2 && litArea >= 0.30f * scale * scale) || (zoneRadius >= 16f && lit >= 1 && litArea >= 2.5f)
  }

  fun destroy() {
    transport = InteriorLightTransfer()
    lastKey = ""
    lastSunDiagKey = ""
    cachedSolution = null
    solutionCache.clear()
  }
}
