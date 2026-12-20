package com.example.viewer_flutter.renderer.materials

import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.filamat.MaterialBuilder
import com.google.android.filament.filamat.MaterialPackage
import com.google.android.filament.gltfio.FilamentAsset
import kotlin.math.abs
import kotlin.math.max

/**
 * Automatically upgrades untextured clay/white exterior buildings and flat
 * site platforms with world-space procedural PBR architectural facades,
 * roofs, and paved plazas — without requiring a neural network or UVs.
 */
internal class VisualizationAutoFacade(private val engine: Engine) {
  private var facadeMaterial: Material? = null
  private var plazaMaterial: Material? = null
  private val instances = mutableListOf<MaterialInstance>()
  private var buildingLight = floatArrayOf(0f, 0.38f, 0.72f, 0f)
  private var fastMotion = false

  fun applyIfExterior(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    isExterior: Boolean,
    skipForAuthoredArchitecture: Boolean = false,
  ): Int {
    if (!isExterior || layout == null || skipForAuthoredArchitecture) return 0
    val bounds = asset.boundingBox
    val half = bounds.halfExtent
    val sceneHalfX = half[0].coerceAtLeast(1f)
    val sceneHalfY = half[1].coerceAtLeast(1f)
    val sceneHalfZ = half[2].coerceAtLeast(1f)
    val floorHeight = (sceneHalfY * 0.055f).coerceIn(2.8f, 12.0f)
    val bayWidth = (floorHeight * 1.15f).coerceIn(3.2f, 14.0f)
    val plazaTile = (max(sceneHalfX, sceneHalfZ) * 0.015f).coerceIn(1.5f, 18.0f)

    val manager = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xform = FloatArray(16)
    var upgraded = 0
    val upgradedNames = mutableMapOf<String, Int>()
    val skippedNames = mutableMapOf<String, Int>()

    val wordRegex = Regex("[\\p{L}]+")
    val archElementRegex = Regex("^(floor|f\\d+_|level|qavat|etaj|wall|devor|roof|slab|door|window|column|beam|stair|railing|balcony|parapet|plinth|facade|curtain|mullion)", RegexOption.IGNORE_CASE)
    for ((idx, entity) in asset.renderableEntities.withIndex()) {
      val entityName = asset.getName(entity).orEmpty()
      if (entityName.startsWith("HLOD_Proxy_") || archElementRegex.containsMatchIn(entityName)) continue
      val rInst = manager.getInstance(entity)
      if (rInst == 0 || manager.getPrimitiveCount(rInst) <= 0) continue

      manager.getAxisAlignedBoundingBox(rInst, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val tInst = tm.getInstance(entity)
      if (tInst != 0) {
        tm.getWorldTransform(tInst, xform)
      } else {
        xform.fill(0f)
        xform[0] = 1f; xform[5] = 1f; xform[10] = 1f; xform[15] = 1f
      }

      var wMinX = Float.POSITIVE_INFINITY
      var wMinY = Float.POSITIVE_INFINITY
      var wMinZ = Float.POSITIVE_INFINITY
      var wMaxX = Float.NEGATIVE_INFINITY
      var wMaxY = Float.NEGATIVE_INFINITY
      var wMaxZ = Float.NEGATIVE_INFINITY
      for (sx in -1..1 step 2) {
        for (sy in -1..1 step 2) {
          for (sz in -1..1 step 2) {
            val lx = lc[0] + lh[0] * sx
            val ly = lc[1] + lh[1] * sy
            val lz = lc[2] + lh[2] * sz
            val wx = xform[0] * lx + xform[4] * ly + xform[8] * lz + xform[12]
            val wy = xform[1] * lx + xform[5] * ly + xform[9] * lz + xform[13]
            val wz = xform[2] * lx + xform[6] * ly + xform[10] * lz + xform[14]
            if (wx < wMinX) wMinX = wx
            if (wy < wMinY) wMinY = wy
            if (wz < wMinZ) wMinZ = wz
            if (wx > wMaxX) wMaxX = wx
            if (wy > wMaxY) wMaxY = wy
            if (wz > wMaxZ) wMaxZ = wz
          }
        }
      }

      val dx = (wMaxX - wMinX).coerceAtLeast(0.01f)
      val dy = (wMaxY - wMinY).coerceAtLeast(0.01f)
      val dz = (wMaxZ - wMinZ).coerceAtLeast(0.01f)
      val names = List(manager.getPrimitiveCount(rInst)) {
        manager.getMaterialInstanceAt(rInst, it).name.orEmpty()
      }
      val slots = layout.primitives(asset.getName(entity).orEmpty(), names)

      for (pIndex in 0 until manager.getPrimitiveCount(rInst)) {
        val imported = manager.getMaterialInstanceAt(rInst, pIndex)
        val matName = imported.name.orEmpty()
        val existingMat = imported.material
        if (existingMat.name == "LumenWater" ||
          existingMat.name == "LumenGlazing" ||
          existingMat.name == "LumenScannedPbr" ||
          existingMat.name == "LumenArchitecturalPbr" ||
          existingMat.blendingMode != Material.BlendingMode.OPAQUE
        ) {
          continue
        }
        val source = slots?.getOrNull(pIndex)?.let { layout.description(it.material) } ?: layout.description(matName)
        val isUntexturedOpaque = source != null &&
          !source.transparent && !source.masked && !source.unlit &&
          !source.hasColorMap && !source.hasSurfaceMaps && !source.explicitMetallic
        if (!isUntexturedOpaque) {
          skippedNames["$matName(textured)"] = (skippedNames["$matName(textured)"] ?: 0) + 1
          continue
        }
        val lowerName = matName.lowercase()
        val nameTokens = wordRegex.findAll(lowerName).map { it.value }.toSet()
        // Never turn real architectural elements (walls, plaster, concrete, steel, wood, generic Material_*)
        // into procedural glass skyscrapers. Only upgrade untextured massing blocks (`bldg` / `bldgs` / `light grey`).
        val hasRealArchWord = nameTokens.any {
          it in setOf(
            "wall", "devor", "plaster", "stucco", "gypsum", "concrete", "beton", "brick", "stone",
            "marble", "granite", "wood", "oak", "walnut", "timber", "paint", "painted", "coat",
            "steel", "stainless", "aluminum", "aluminium", "metal", "chrome", "iron", "brass",
            "bronze", "copper", "roof", "slab", "floor", "door", "window", "frame", "mullion",
            "railing", "stair", "tile", "ceramic", "porcelain", "carpet", "fabric", "glass",
            "glazing", "oyna", "insulation", "membrane", "asphalt", "paving", "grass", "soil",
          )
        }
        if (hasRealArchWord) {
          skippedNames["$matName(arch)"] = (skippedNames["$matName(arch)"] ?: 0) + 1
          continue
        }
        val isExplicitBuildingName = nameTokens.any { it == "bldg" || it == "bldgs" || it == "building" }
        val isGenericClayName = isExplicitBuildingName ||
          (nameTokens.contains("light") && (nameTokens.contains("grey") || nameTokens.contains("gray")))
        if (!isGenericClayName) {
          skippedNames["$matName(name)"] = (skippedNames["$matName(name)"] ?: 0) + 1
          continue
        }

        val isPlatform = !isExplicitBuildingName &&
          (dx > sceneHalfX * 0.55f || dz > sceneHalfZ * 0.55f) &&
          dy < sceneHalfY * 0.14f
        val isBuilding = isExplicitBuildingName || (!isPlatform && dy > sceneHalfY * 0.04f)
        if (!isPlatform && !isBuilding) continue

        val replacement = if (isPlatform) {
          createPlazaInstance(plazaTile)
        } else {
          val seed = (((idx * 2654435761L) ushr 16) and 0xFF).toFloat() / 255.0f
          val isTallTower = dy > max(dx, dz) * 1.8f && dy > sceneHalfY * 0.35f
          createFacadeInstance(
            floorHeight = floorHeight,
            bayWidth = bayWidth,
            seed = seed,
            glassRatio = if (isTallTower) 0.62f else 0.48f,
          )
        } ?: continue
        manager.setMaterialInstanceAt(rInst, pIndex, replacement)
        upgraded++
        upgradedNames[matName] = (upgradedNames[matName] ?: 0) + 1
      }
    }
    if (upgraded > 0) {
      Log.i("LumenSample", "AutoFacade upgraded $upgraded untextured exterior primitives ($upgradedNames)")
    }
    return upgraded
  }

  fun setBuildingLighting(params: FloatArray) {
    if (params.size < 4) return
    System.arraycopy(params, 0, buildingLight, 0, 4)
    for (instance in instances) {
      if (instance.material.name == "LumenAutoFacade") {
        instance.setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
      }
    }
  }

  fun setMotionTier(motion: Boolean) {
    if (fastMotion == motion) return
    fastMotion = motion
    val flag = if (motion) 1f else 0f
    for (instance in instances) {
      if (instance.material.name == "LumenAutoFacade") {
        instance.setParameter("fastMotion", flag)
      }
    }
  }

  private fun createFacadeInstance(
    floorHeight: Float,
    bayWidth: Float,
    seed: Float,
    glassRatio: Float,
  ): MaterialInstance? {
    val mat = facadeMaterial ?: buildFacadeMaterial().also { facadeMaterial = it } ?: return null
    return mat.createInstance().apply {
      setParameter("facadeParams", floorHeight, bayWidth, seed, glassRatio)
      setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
      setParameter("fastMotion", if (fastMotion) 1f else 0f)
      instances.add(this)
    }
  }

  private fun createPlazaInstance(tileSize: Float): MaterialInstance? {
    val mat = plazaMaterial ?: buildPlazaMaterial().also { plazaMaterial = it } ?: return null
    return mat.createInstance().apply {
      setParameter("tileSize", tileSize)
      instances.add(this)
    }
  }

  private fun buildFacadeMaterial(): Material? =
    LumenMaterialCache.getOrCompile(engine, "LumenAutoFacade", FACADE_SIG) { fl ->
      buildFacadePackage(fl)
    }

  private fun buildPlazaMaterial(): Material? =
    LumenMaterialCache.getOrCompile(engine, "LumenAutoPlaza", PLAZA_SIG) { fl ->
      buildPlazaPackage(fl)
    }

  fun destroy() {
    instances.forEach(engine::destroyMaterialInstance)
    instances.clear()
    facadeMaterial?.let(engine::destroyMaterial)
    facadeMaterial = null
    plazaMaterial?.let(engine::destroyMaterial)
    plazaMaterial = null
  }

  companion object {
    private const val FACADE_SIG = "facade|ds=1|aa=0|fm=1|opt=PERF|$AUTO_FACADE_SHADER"
    private const val PLAZA_SIG = "plaza|ds=1|aa=0|g=1|opt=PERF|$AUTO_PLAZA_SHADER"

    private fun buildFacadePackage(featureLevel: Engine.FeatureLevel): MaterialPackage =
      MaterialBuilder()
        .name("LumenAutoFacade")
        .shading(MaterialBuilder.Shading.LIT)
        .doubleSided(true)
        .specularAntiAliasing(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "facadeParams")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "buildingLight")
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "fastMotion")
        .material(AUTO_FACADE_SHADER)
        .build(featureLevel)

    private fun buildPlazaPackage(featureLevel: Engine.FeatureLevel): MaterialPackage =
      MaterialBuilder()
        .name("LumenAutoPlaza")
        .shading(MaterialBuilder.Shading.LIT)
        .doubleSided(true)
        .specularAntiAliasing(false)
        .platform(MaterialBuilder.Platform.MOBILE)
        .targetApi(MaterialBuilder.TargetApi.OPENGL)
        .optimization(MaterialBuilder.Optimization.PERFORMANCE)
        .uniformParameter(MaterialBuilder.UniformType.FLOAT, "tileSize")
        .material(AUTO_PLAZA_SHADER)
        .build(featureLevel)

    fun prewarmShaders(featureLevel: Engine.FeatureLevel) {
      LumenMaterialCache.prewarmBytes("LumenAutoFacade", featureLevel, FACADE_SIG) { buildFacadePackage(it) }
      LumenMaterialCache.prewarmBytes("LumenAutoPlaza", featureLevel, PLAZA_SIG) { buildPlazaPackage(it) }
    }
  }
}

private const val AUTO_FACADE_SHADER = OFFICE_INTERIOR_SHADER + """
  float hash21(highp float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
  }

  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    highp float3 wp = getUserWorldPosition();
    float3 n = normalize(getWorldGeometricNormalVector());
    float floorH = max(materialParams.facadeParams.x, 1.0);
    float bayW = max(materialParams.facadeParams.y, 1.0);
    float seed = materialParams.facadeParams.z;
    float glassRatio = materialParams.facadeParams.w;

    // Vary architectural palette per city block so batched skyscrapers each look distinct.
    float blockSeed = fract(seed + hash21(floor(wp.xz / 52.0)) * 0.85);
    float3 palA = float3(0.76, 0.73, 0.68); // Sunlit warm limestone
    float3 palB = float3(0.62, 0.66, 0.72); // Bright architectural concrete
    float3 palC = float3(0.82, 0.76, 0.67); // Light travertine
    float3 wallBase = blockSeed < 0.33
      ? mix(palA, palB, blockSeed * 3.0)
      : (blockSeed < 0.66 ? mix(palB, palC, (blockSeed - 0.33) * 3.0) : mix(palC, palA, (blockSeed - 0.66) * 3.0));

    // Roof / top-facing surfaces
    if (n.y > 0.55) {
      highp float2 rp = wp.xz / max(bayW * 1.5, 2.0);
      float rNoise = hash21(floor(rp * 3.0));
      material.baseColor = float4(wallBase * (0.72 + 0.12 * rNoise), 1.0);
      material.roughness = 0.86;
      material.metallic = 0.0;
      material.reflectance = 0.28;
      return;
    }

    // World-space facade UV for vertical walls
    highp float horiz = abs(n.x) > abs(n.z) ? wp.z : wp.x;
    highp float2 cell = float2(horiz / bayW, wp.y / floorH);
    highp float2 f = fract(cell);
    highp float2 id = floor(cell);

    // Anti-aliased grid fade so distant buildings never produce moire stripes
    highp float2 fw = fwidth(cell);
    float gridFade = 1.0 - smoothstep(0.20, 0.65, max(fw.x, fw.y));

    float halfW = mix(0.24, 0.38, glassRatio);
    float halfH = mix(0.26, 0.38, glassRatio);
    float dx = abs(f.x - 0.5);
    float dy = abs(f.y - 0.52);
    float winMaskX = 1.0 - smoothstep(halfW - fw.x * 1.2, halfW + fw.x * 1.2, dx);
    float winMaskY = 1.0 - smoothstep(halfH - fw.y * 1.2, halfH + fw.y * 1.2, dy);
    float winMask = winMaskX * winMaskY * gridFade;

    float roomRand = hash21(id + float2(seed * 19.0, 7.0));
    float3 glassColor = mix(float3(0.18, 0.29, 0.40), float3(0.28, 0.42, 0.56), roomRand);
    float3 wallColor = wallBase * (0.92 + 0.14 * hash21(id * 0.5));
    float roomDetail = materialParams.fastMotion > 0.5 ? 0.0 : (1.0 - smoothstep(0.035, 0.20, max(fw.x, fw.y)));
    float facing = smoothstep(0.08, 0.55, getNdotV());
    float4 room = float4(0.18, 0.19, 0.20, 0.0);
    if (winMask > 0.0 && roomDetail > 0.0) {
      float2 pane = (f - float2(0.50 - halfW, 0.52 - halfH)) / float2(2.0 * halfW, 2.0 * halfH);
      room = mix(room, officeInterior(pane, n, bayW * 2.0 * halfW, floorH * 2.0 * halfH, roomRand), roomDetail);
    }
    glassColor = mix(glassColor, room.rgb * float3(0.85, 0.94, 1.05), 0.62 * facing);

    material.baseColor = float4(mix(wallColor, glassColor, winMask), 1.0);
    material.roughness = mix(0.78, 0.10, winMask);
    material.metallic = mix(0.0, 0.14, winMask);
    material.reflectance = mix(0.32, 0.90, winMask);

    float night = officeLightLevel(roomRand, materialParams.buildingLight);
    float3 light = officeLightColor(roomRand, materialParams.buildingLight.z);
    float3 litRoom = light * (1.22 * room.rgb + 2.7 * room.a + 0.22 * (1.0 - roomDetail));
    material.emissive = float4(litRoom * (night * winMask * facing), 0.0);
  }
"""

private const val AUTO_PLAZA_SHADER = SURFACE_RELIEF_SHADER + """
  float plazaHash(highp float2 p) {
    p = fract(p * float2(234.34, 567.21));
    p += dot(p, p + 34.23);
    return fract(p.x * p.y);
  }

  void material(inout MaterialInputs material) {
    highp float3 wp = getUserWorldPosition();
    float3 n = normalize(getWorldGeometricNormalVector());
    float tile = max(materialParams.tileSize, 1.0);

    highp float2 uv = wp.xz / tile;
    highp float pixel = max(length(dFdx(wp.xz)), length(dFdy(wp.xz)));
    highp float2 fw = fwidth(uv);
    float fade = 1.0 - smoothstep(0.18, 0.58, max(fw.x, fw.y));

    highp float2 cell = fract(uv);
    float2 edge = min(cell, 1.0 - cell);
    float2 seams = (1.0 - smoothstep(float2(0.015), 0.045 + fw, edge)) * fade;
    float seam = max(seams.x, seams.y);

    float tone = plazaHash(floor(uv));
    tone = mix(0.5, tone, fade);
    float3 grit = surfaceGrain(wp.xz, 9.0, pixel);
    float2 seamSlope = seams * (1.0 - 2.0 * step(float2(0.5), cell));
    material.normal = horizontalBump((grit.yz * 0.046 + seamSlope * 0.11) * smoothstep(0.60, 0.85, n.y));
    prepareMaterial(material);
    float3 stone = mix(float3(0.34, 0.34, 0.33), float3(0.42, 0.41, 0.39), tone);
    float3 curb = float3(0.28, 0.28, 0.29);
    float3 topColor = stone * (0.90 + 0.18 * grit.x - 0.18 * seam);

    material.baseColor = float4(n.y > 0.6 ? topColor : curb, 1.0);
    material.roughness = mix(0.48 + 0.20 * tone + 0.22 * grit.x, 0.94, seam);
    material.metallic = 0.0;
    material.reflectance = 0.30;
  }
"""
