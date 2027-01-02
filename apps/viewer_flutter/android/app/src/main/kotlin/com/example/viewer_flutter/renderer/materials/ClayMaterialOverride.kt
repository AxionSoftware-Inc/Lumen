package com.example.viewer_flutter.renderer.materials

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.VertexBuffer
import com.google.android.filament.filamat.MaterialBuilder
import com.google.android.filament.gltfio.FilamentAsset
import java.util.Locale

/**
 * Swaps all solid/opaque architectural, prop, and exterior primitives to a
 * uniform matte plaster white clay material (preserving transparent glass and
 * water glazing) so geometry and lighting can be inspected distraction-free.
 */
internal class ClayMaterialOverride(
  private val engine: Engine,
) {
  private var clayMode = false
  private var clayMaterial: Material? = null
  private var clayInstance: MaterialInstance? = null
  private val savedClayMaterials = mutableMapOf<Pair<Int, Int>, MaterialInstance>()
  private val createdClayInstances = mutableListOf<MaterialInstance>()

  fun isClaySurface(entity: Int, index: Int): Boolean =
    clayMode && savedClayMaterials.containsKey(entity to index)

  fun setEnabled(
    enabled: Boolean,
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
  ) {
    if (clayMode == enabled) return
    clayMode = enabled
    val manager = engine.renderableManager
    if (enabled) {
      if (clayInstance == null) {
        val mat = LumenMaterialCache.getOrCompile(engine, "LumenClayOverride", CLAY_SIG) { fl ->
          MaterialBuilder()
            .name("LumenClayOverride")
            // Interior shell meshes often have outward winding and two-sided glTF materials.
            .culling(MaterialBuilder.CullingMode.NONE)
            .doubleSided(true)
            .shading(MaterialBuilder.Shading.LIT)
            .targetApi(MaterialBuilder.TargetApi.OPENGL)
            .platform(MaterialBuilder.Platform.MOBILE)
            .optimization(MaterialBuilder.Optimization.NONE)
            .material(
              """
              void material(inout MaterialInputs material) {
                  prepareMaterial(material);
                  material.baseColor = float4(0.62, 0.615, 0.605, 1.0);
                  material.roughness = 0.88;
                  material.metallic = 0.0;
                  material.reflectance = 0.24;
              }
              """.trimIndent(),
            )
            .build(fl)
        } ?: return
        clayMaterial = mat
        clayInstance = mat.createInstance()
      }
      val clay = clayInstance ?: return
      savedClayMaterials.clear()
      val perMaterialClay = mutableMapOf<Long, MaterialInstance>()
      var uberCount = 0
      var overrideCount = 0
      var skippedGlass = 0

      for (entity in asset.renderableEntities) {
        val instance = manager.getInstance(entity)
        if (instance == 0) continue
        val primCount = manager.getPrimitiveCount(instance)
        val names = List(primCount) { manager.getMaterialInstanceAt(instance, it).name.orEmpty() }
        val entityName = asset.getName(entity).orEmpty()
        if (com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isBooleanCutterName(
            entityName.lowercase(Locale.ROOT),
            names.map { it.lowercase(Locale.ROOT) },
          )
        ) {
          skippedGlass++
          continue
        }
        val slots = layout?.primitives(entityName, names)
        for (pIndex in 0 until primCount) {
          val cur = manager.getMaterialInstanceAt(instance, pIndex)
          val matName = cur.name.orEmpty()
          val lower = matName.lowercase(Locale.ROOT)
          val source = slots?.getOrNull(pIndex)?.let { layout?.description(it.material) }
            ?: layout?.description(matName)
          val optical = OpticalSurface.fromMaterialName(matName)
          val hasExplicitGlassName = optical == OpticalSurface.GLASS ||
            optical == OpticalSurface.FROSTED_GLASS ||
            optical == OpticalSurface.TINTED_GLASS ||
            optical == OpticalSurface.WATER ||
            lower.contains("glass") ||
            lower.contains("glaz") ||
            lower.contains("oyna")
          val isTransparentWindow = lower.contains("window") &&
            (cur.material.blendingMode == Material.BlendingMode.TRANSPARENT ||
              source?.transparent == true ||
              source?.transmission == true)
          val isWindowOrWater = hasExplicitGlassName || isTransparentWindow ||
            (cur.material.blendingMode == Material.BlendingMode.TRANSPARENT && source?.transparent == true)
          if (isWindowOrWater) {
            skippedGlass++
            continue
          }

          val mat = cur.material
          val attrs = manager.getEnabledAttributesAt(instance, pIndex)
          val hasVertexColor = VertexBuffer.VertexAttribute.COLOR in attrs
          if (!mat.name.startsWith("Lumen") && mat.hasParameter("baseColorFactor") && !hasVertexColor) {
            val matKey = mat.nativeObject
            val inst = perMaterialClay.getOrPut(matKey) {
              mat.createInstance().apply {
                setParameter("baseColorFactor", 0.62f, 0.615f, 0.605f, 1.0f)
                if (mat.hasParameter("baseColorIndex")) setParameter("baseColorIndex", -1)
                if (mat.hasParameter("metallicFactor")) setParameter("metallicFactor", 0.0f)
                if (mat.hasParameter("roughnessFactor")) setParameter("roughnessFactor", 0.88f)
                if (mat.hasParameter("metallicRoughnessIndex")) setParameter("metallicRoughnessIndex", -1)
                if (mat.hasParameter("normalIndex")) setParameter("normalIndex", -1)
                if (mat.hasParameter("aoIndex")) setParameter("aoIndex", -1)
                if (mat.hasParameter("occlusionIndex")) setParameter("occlusionIndex", -1)
                if (mat.hasParameter("emissiveFactor")) setParameter("emissiveFactor", 0f, 0f, 0f)
                if (mat.hasParameter("emissiveIndex")) setParameter("emissiveIndex", -1)
                if (mat.hasParameter("clearcoatFactor")) setParameter("clearcoatFactor", 0f)
                if (mat.hasParameter("clearCoatFactor")) setParameter("clearCoatFactor", 0f)
                if (mat.hasParameter("sheenColorFactor")) setParameter("sheenColorFactor", 0f, 0f, 0f)
                if (mat.hasParameter("reflectance")) setParameter("reflectance", 0.24f)
              }.also(createdClayInstances::add)
            }
            savedClayMaterials[entity to pIndex] = cur
            manager.setMaterialInstanceAt(instance, pIndex, inst)
            uberCount++
          } else {
            // LumenClayOverride reads neither TANGENTS nor UV/vertex colors, so every opaque
            // primitive (consolidated Lumen buckets, vertex-color meshes, no-tangent boxes)
            // receives uniform matte clay shading and shadow reception cleanly.
            savedClayMaterials[entity to pIndex] = cur
            manager.setMaterialInstanceAt(instance, pIndex, clay)
            overrideCount++
          }
        }
      }
      Log.i(
        "LumenSample",
        "ClayMode enabled=true replaced=${savedClayMaterials.size} (ubershader=$uberCount, override=$overrideCount, keptGlass=$skippedGlass)",
      )
    } else {
      var restored = 0
      for ((key, original) in savedClayMaterials) {
        val instance = manager.getInstance(key.first)
        if (instance != 0) {
          manager.setMaterialInstanceAt(instance, key.second, original)
          restored++
        }
      }
      savedClayMaterials.clear()
      createdClayInstances.forEach(engine::destroyMaterialInstance)
      createdClayInstances.clear()
      Log.i("LumenSample", "ClayMode enabled=false restored=$restored")
    }
  }

  fun destroy() {
    savedClayMaterials.clear()
    createdClayInstances.forEach(engine::destroyMaterialInstance)
    createdClayInstances.clear()
    clayInstance?.let { engine.destroyMaterialInstance(it) }
    clayInstance = null
    clayMaterial?.let { engine.destroyMaterial(it) }
    clayMaterial = null
  }

  private companion object {
    const val CLAY_SIG = "clay|cull=NONE|ds=1|lit|opt=NONE|v1"
  }
}
