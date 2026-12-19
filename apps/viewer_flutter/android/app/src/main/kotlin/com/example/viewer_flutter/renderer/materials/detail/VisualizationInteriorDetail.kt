package com.example.viewer_flutter.renderer.materials.detail

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.FilamentAsset
import kotlin.math.sqrt
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials

/**
 * Interior-only procedural material detail synthesizer.
 *
 * Activates exclusively when entering an interior scene (`!isExterior`) so exterior
 * environments stay untouched and lightweight. Automatically classifies interior materials
 * via semantic tokens, PBR factors, base-color chroma, embedded color-texture pixel
 * frequency/anisotropy analysis, and mesh UV density, then binds shared seamless
 * normal and packed occlusion/roughness/metallic maps tiled in physical millimeters.
 */
internal class VisualizationInteriorDetail(private val engine: Engine) {
  enum class Category(
    val tileMeters: Float,
    val normalScale: Float,
    val aoStrength: Float,
  ) {
    CARPET(0.115f, 0.68f, 0.60f),
    CONCRETE(0.42f, 0.34f, 0.42f),
    FABRIC(0.058f, 0.56f, 0.54f),
    LEATHER(0.095f, 0.46f, 0.52f),
    BRUSHED_METAL(0.14f, 0.22f, 0.20f),
    POLISHED_METAL(0.16f, 0.04f, 0.04f),
    POWDER_COAT(0.18f, 0.16f, 0.24f),
    WOOD(0.26f, 0.30f, 0.52f),
    PLASTER(0.34f, 0.24f, 0.34f),
    STONE_TILE(0.25f, 0.24f, 0.38f),
  }

  private data class Tile(val category: Category, val vertical: Boolean)
  private val cache = mutableMapOf<Tile, ProceduralMicroMapSynthesizer.MapPair>()
  private val sampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
    TextureSampler.MagFilter.LINEAR,
    TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 1f }
  private val trilinearSampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
    TextureSampler.MagFilter.LINEAR,
    TextureSampler.WrapMode.REPEAT,
  )

  fun applyIfInterior(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    isExterior: Boolean,
  ): Set<Long> {
    if (isExterior || layout == null) return emptySet()
    val started = System.nanoTime()
    var normals = 0
    var shaded = 0
    val manager = engine.renderableManager
    val transforms = engine.transformManager
    val matBuf = FloatArray(16)
    val touched = mutableSetOf<Long>()
    val counts = IntArray(Category.entries.size)

    for (entity in asset.renderableEntities) {
      val rInst = manager.getInstance(entity)
      if (rInst == 0) continue
      val primCount = manager.getPrimitiveCount(rInst)
      if (primCount <= 0) continue

      val entityName = asset.getName(entity).orEmpty()
      val names = List(primCount) { manager.getMaterialInstanceAt(rInst, it).name.orEmpty() }
      val slots = layout.primitives(entityName, names)

      val tInst = transforms.getInstance(entity)
      val worldScale = if (tInst != 0) {
        transforms.getWorldTransform(tInst, matBuf)
        val sx = sqrt(matBuf[0] * matBuf[0] + matBuf[1] * matBuf[1] + matBuf[2] * matBuf[2])
        if (sx.isFinite() && sx > 1e-4f) sx else 1f
      } else 1f

      for (pIndex in 0 until primCount) {
        val inst = manager.getMaterialInstanceAt(rInst, pIndex)
        val identity = inst.nativeObject
        if (identity in touched) continue
        val mat = inst.material
        if (mat.blendingMode != Material.BlendingMode.OPAQUE || mat.name.startsWith("Lumen")) continue

        val primitive = slots?.getOrNull(pIndex)
        val source = primitive?.let { layout.description(it.material) }
          ?: layout.description(names[pIndex]) ?: continue
        if (source.transparent || source.masked || source.unlit || source.isArchitecturalLampEmissive) continue

        val attrs = manager.getEnabledAttributesAt(rInst, pIndex)
        val hasUv0 = VertexBuffer.VertexAttribute.UV0 in attrs
        val hasTangents = VertexBuffer.VertexAttribute.TANGENTS in attrs
        if (!hasUv0) continue

        val uvDensity = primitive?.uvDensity
        if (uvDensity != null && (uvDensity.uvPerMeterU < 0.002f || uvDensity.uvPerMeterV < 0.002f)) continue

        val category = InteriorSurfaceClassifier.classify(entityName, names[pIndex], source) ?: continue
        val addNormal = !source.hasNormalMap && hasTangents && mat.hasParameter("normalMap")
        val addRoughness = !source.hasMetallicRoughnessMap && mat.hasParameter("metallicRoughnessMap")
        val addOcclusion = !source.hasOcclusionMap && mat.hasParameter("aoIndex") &&
          mat.hasParameter("occlusionMap") &&
          mat.hasParameter("occlusionUvMatrix")
        var modified = false

        if (addNormal || addRoughness || addOcclusion) {
          val (scaleU, scaleV) = computeUvScale(category, uvDensity, worldScale)
          val vertical = source.verticalGrain && (category == Category.WOOD || category == Category.BRUSHED_METAL)
          val maps = mapsFor(category, vertical)
          val uvMat = floatArrayOf(scaleU, 0f, 0f, 0f, scaleV, 0f, 0f, 0f, 1f)

          if (addNormal) {
            normals++
            inst.setParameter("normalMap", maps.normal, sampler)
            if (mat.hasParameter("normalIndex")) inst.setParameter("normalIndex", 0)
            if (mat.hasParameter("normalScale")) inst.setParameter("normalScale", category.normalScale)
            if (mat.hasParameter("normalUvMatrix")) {
              inst.setParameter("normalUvMatrix", MaterialInstance.FloatElement.MAT3, uvMat, 0, 1)
            }
            modified = true
          }

          if (addRoughness) {
            inst.setParameter("metallicRoughnessMap", maps.orm, trilinearSampler)
            if (mat.hasParameter("metallicRoughnessIndex")) inst.setParameter("metallicRoughnessIndex", 0)
            if (mat.hasParameter("metallicRoughnessUvMatrix")) {
              inst.setParameter("metallicRoughnessUvMatrix", MaterialInstance.FloatElement.MAT3, uvMat, 0, 1)
            }
            if (mat.hasParameter("roughnessFactor")) {
              val rawR = source.roughnessFactor
              val targetR = when (category) {
                Category.POLISHED_METAL -> rawR.coerceIn(0.06f, 0.16f)
                Category.BRUSHED_METAL -> rawR.coerceIn(0.22f, 0.40f)
                Category.POWDER_COAT -> rawR.coerceIn(0.46f, 0.78f)
                Category.CARPET -> rawR.coerceIn(0.84f, 1f)
                Category.CONCRETE -> rawR.coerceIn(0.66f, 0.94f)
                Category.FABRIC -> rawR.coerceIn(0.76f, 0.94f)
                Category.LEATHER -> rawR.coerceIn(0.36f, 0.56f)
                Category.WOOD -> rawR.coerceIn(0.34f, 0.62f)
                Category.STONE_TILE -> rawR.coerceIn(0.24f, 0.48f)
                Category.PLASTER -> rawR.coerceIn(0.74f, 0.92f)
              }
              inst.setParameter("roughnessFactor", targetR)
            }
            modified = true
          }

          // Bind micro-cavity ambient occlusion when material lacks authored occlusionTexture
          // so woven yarn valleys, leather pores, and wood grain gain tactile crevice depth.
          if (addOcclusion) {
            inst.setParameter("occlusionMap", maps.orm, trilinearSampler)
            if (mat.hasParameter("aoIndex")) inst.setParameter("aoIndex", 0)
            if (mat.hasParameter("aoStrength")) inst.setParameter("aoStrength", category.aoStrength)
            inst.setParameter("occlusionUvMatrix", MaterialInstance.FloatElement.MAT3, uvMat, 0, 1)
            modified = true
          }
        }

        // Phase 2 Stage 6: Physical surface shading (sheen/fuzz, lacquer clearcoat, IOR, anisotropy).
        var categoryShaded = false
        when (category) {
          Category.FABRIC -> {
            if (mat.hasParameter("sheenColorFactor")) {
              val sr = (source.baseColorR * 0.45f + 0.55f) * 0.44f
              val sg = (source.baseColorG * 0.45f + 0.55f) * 0.44f
              val sb = (source.baseColorB * 0.45f + 0.55f) * 0.44f
              inst.setParameter("sheenColorFactor", sr, sg, sb)
              if (mat.hasParameter("sheenRoughnessFactor")) inst.setParameter("sheenRoughnessFactor", 0.62f)
              categoryShaded = true
            }
          }
          Category.CARPET -> {
            if (mat.hasParameter("sheenColorFactor")) {
              val sr = (source.baseColorR * 0.55f + 0.42f) * 0.34f
              val sg = (source.baseColorG * 0.55f + 0.42f) * 0.34f
              val sb = (source.baseColorB * 0.55f + 0.42f) * 0.34f
              inst.setParameter("sheenColorFactor", sr, sg, sb)
              if (mat.hasParameter("sheenRoughnessFactor")) inst.setParameter("sheenRoughnessFactor", 0.78f)
              categoryShaded = true
            }
          }
          Category.WOOD -> {
            if (setOptionalFloat(mat, inst, 0.28f, "clearcoatFactor", "clearCoatFactor")) {
              setOptionalFloat(mat, inst, 0.26f, "clearcoatRoughnessFactor", "clearCoatRoughnessFactor")
              categoryShaded = true
            }
          }
          Category.STONE_TILE -> {
            if (setOptionalFloat(mat, inst, 0.36f, "clearcoatFactor", "clearCoatFactor")) {
              setOptionalFloat(mat, inst, 0.16f, "clearcoatRoughnessFactor", "clearCoatRoughnessFactor")
              categoryShaded = true
            }
            if (setOptionalFloat(mat, inst, 1.54f, "ior")) categoryShaded = true
          }
          Category.LEATHER -> {
            if (setOptionalFloat(mat, inst, 0.24f, "clearcoatFactor", "clearCoatFactor")) {
              setOptionalFloat(mat, inst, 0.32f, "clearcoatRoughnessFactor", "clearCoatRoughnessFactor")
              categoryShaded = true
            }
            if (mat.hasParameter("sheenColorFactor")) {
              inst.setParameter("sheenColorFactor", 0.14f, 0.13f, 0.12f)
              if (mat.hasParameter("sheenRoughnessFactor")) inst.setParameter("sheenRoughnessFactor", 0.55f)
              categoryShaded = true
            }
          }
          Category.BRUSHED_METAL -> {
            if (setOptionalFloat(mat, inst, 0.55f, "anisotropyStrength", "anisotropy")) {
              categoryShaded = true
            }
          }
          Category.POWDER_COAT -> {
            if (setOptionalFloat(mat, inst, 0.14f, "clearcoatFactor", "clearCoatFactor")) {
              setOptionalFloat(mat, inst, 0.34f, "clearcoatRoughnessFactor", "clearCoatRoughnessFactor")
              categoryShaded = true
            }
            if (setOptionalFloat(mat, inst, 1.50f, "ior")) categoryShaded = true
          }
          Category.PLASTER, Category.CONCRETE -> {
            if (setOptionalFloat(mat, inst, 1.46f, "ior")) categoryShaded = true
          }
          Category.POLISHED_METAL -> Unit
        }
        if (categoryShaded) {
          shaded++
          modified = true
        }

        if (modified) {
          touched.add(identity)
          counts[category.ordinal]++
        }
      }
    }

    if (touched.isNotEmpty()) {
      Log.i(
        "LumenSample",
        "InteriorDetail surfaces=${touched.size} normals=$normals shaded=$shaded pairs=${cache.size} " +
          "time=${(System.nanoTime() - started) / 1_000_000}ms " +
          Category.entries.joinToString { "${it.name}=${counts[it.ordinal]}" },
      )
    }
    return touched
  }

  private fun setOptionalFloat(
    mat: Material,
    inst: MaterialInstance,
    value: Float,
    vararg names: String,
  ): Boolean {
    for (name in names) {
      if (mat.hasParameter(name)) {
        inst.setParameter(name, value)
        return true
      }
    }
    return false
  }

  private fun computeUvScale(
    category: Category,
    uvDensity: VisualizationGlbMaterials.UvDensity?,
    worldScale: Float,
  ): Pair<Float, Float> {
    if (uvDensity == null) {
      val fallback = (0.30f / category.tileMeters).coerceIn(1.5f, 8.0f)
      return fallback to fallback
    }
    val desiredRepeatsPerMeter = 1f / category.tileMeters
    val rateU = (uvDensity.uvPerMeterU / worldScale).coerceAtLeast(1e-3f)
    val rateV = (uvDensity.uvPerMeterV / worldScale).coerceAtLeast(1e-3f)
    val scaleU = (desiredRepeatsPerMeter / rateU).coerceIn(0.45f, 32.0f)
    val scaleV = (desiredRepeatsPerMeter / rateV).coerceIn(0.45f, 32.0f)
    return scaleU to scaleV
  }

  private fun mapsFor(category: Category, vertical: Boolean): ProceduralMicroMapSynthesizer.MapPair =
    cache.getOrPut(Tile(category, vertical)) {
      ProceduralMicroMapSynthesizer.buildCategoryMaps(engine, category, vertical)
    }

  fun destroy() {
    for (pair in cache.values) {
      engine.destroyTexture(pair.normal)
      engine.destroyTexture(pair.orm)
    }
    cache.clear()
  }
}
