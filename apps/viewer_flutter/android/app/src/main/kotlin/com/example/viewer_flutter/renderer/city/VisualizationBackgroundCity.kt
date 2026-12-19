package com.example.viewer_flutter.renderer.city

import android.util.Log
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Scene
import com.google.android.filament.VertexBuffer
import com.google.android.filament.filamat.MaterialBuilder
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max

internal data class CityGeneratorConfig(
  val heightScale: Float = 1.0f,
  val roadsEnabled: Boolean = true,
  val streetLightIntensity: Float = 1.0f,
)

/**
 * Procedural horizon-city & arterial-road coordinator managing Filament
 * GPU buffers, material uniforms, visibility, and teardown.
 */
internal class VisualizationBackgroundCity(
  private val engine: Engine,
  private val scene: Scene,
  private val bounds: Box,
) {
  private var cityEntity: Int = 0
  private var cityVb: VertexBuffer? = null
  private var cityIb: IndexBuffer? = null
  private var cityMaterial: Material? = null
  private var cityInstance: MaterialInstance? = null

  private var roadEntity: Int = 0
  private var roadVb: VertexBuffer? = null
  private var roadIb: IndexBuffer? = null
  private var roadMaterial: Material? = null
  private var roadInstance: MaterialInstance? = null

  private var visible: Boolean = false
  private var config = CityGeneratorConfig()
  private val buildingLight = floatArrayOf(0f, 0.35f, 0.72f, 0f)
  private var streetGlow: Float = 0f

  fun load() {
    ensureMaterials()
    rebuildGeometry()
  }

  fun configure(
    heightScale: Float = config.heightScale,
    roadsEnabled: Boolean = config.roadsEnabled,
    streetLightIntensity: Float = config.streetLightIntensity,
  ) {
    val next = CityGeneratorConfig(
      heightScale = heightScale.coerceIn(0.4f, 2.2f),
      roadsEnabled = roadsEnabled,
      streetLightIntensity = streetLightIntensity.coerceIn(0.0f, 2.0f),
    )
    val needsRebuild = abs(next.heightScale - config.heightScale) > 0.01f
    val roadsChanged = next.roadsEnabled != config.roadsEnabled
    config = next
    if (needsRebuild) {
      rebuildGeometry()
    } else if (roadsChanged) {
      updateVisibility()
    }
    updateRoadUniforms()
  }

  fun setBuildingLighting(params: FloatArray) {
    if (params.size < 4) return
    System.arraycopy(params, 0, buildingLight, 0, 4)
    cityInstance?.setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
  }

  fun setStreetLightGlow(glow: Float) {
    streetGlow = glow.coerceAtLeast(0f)
    updateRoadUniforms()
  }

  fun setVisible(isVisible: Boolean) {
    visible = isVisible
    updateVisibility()
  }

  private fun updateVisibility() {
    val rm = engine.renderableManager
    if (cityEntity != 0) {
      val ri = rm.getInstance(cityEntity)
      if (ri != 0) rm.setLayerMask(ri, 0xff, if (visible) 1 else 0)
    }
    if (roadEntity != 0) {
      val ri = rm.getInstance(roadEntity)
      if (ri != 0) rm.setLayerMask(ri, 0xff, if (visible && config.roadsEnabled) 1 else 0)
    }
  }

  private fun updateRoadUniforms() {
    roadInstance?.setParameter("streetGlow", streetGlow * config.streetLightIntensity)
  }

  private fun ensureMaterials() {
    if (cityMaterial != null && roadMaterial != null) return
    MaterialBuilder.init()
    if (cityMaterial == null) {
      val mat = checkNotNull(
        LumenMaterialCache.getOrCompile(engine, "LumenBackgroundCity", "bgcity|tan|col|opt=PERF|${CityShaders.BG_CITY_SHADER}") { fl ->
          MaterialBuilder().name("LumenBackgroundCity")
            .shading(MaterialBuilder.Shading.LIT)
            .platform(MaterialBuilder.Platform.MOBILE)
            .targetApi(MaterialBuilder.TargetApi.OPENGL)
            .optimization(MaterialBuilder.Optimization.PERFORMANCE)
            .require(MaterialBuilder.VertexAttribute.TANGENTS)
            .require(MaterialBuilder.VertexAttribute.COLOR)
            .uniformParameter(MaterialBuilder.UniformType.FLOAT, "floorScale")
            .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "buildingLight")
            .material(CityShaders.BG_CITY_SHADER)
            .build(fl)
        },
      ) { "Could not compile LumenBackgroundCity" }
      cityMaterial = mat
      cityInstance = mat.createInstance().apply {
        setParameter("buildingLight", buildingLight[0], buildingLight[1], buildingLight[2], buildingLight[3])
      }
    }
    if (roadMaterial == null) {
      val mat = checkNotNull(
        LumenMaterialCache.getOrCompile(engine, "LumenCityRoads", "bgroads|tan|uv0|opt=PERF|${CityShaders.CITY_ROAD_SHADER}") { fl ->
          MaterialBuilder().name("LumenCityRoads")
            .shading(MaterialBuilder.Shading.LIT)
            .platform(MaterialBuilder.Platform.MOBILE)
            .targetApi(MaterialBuilder.TargetApi.OPENGL)
            .optimization(MaterialBuilder.Optimization.PERFORMANCE)
            .require(MaterialBuilder.VertexAttribute.TANGENTS)
            .require(MaterialBuilder.VertexAttribute.UV0)
            .uniformParameter(MaterialBuilder.UniformType.FLOAT, "streetGlow")
            .uniformParameter(MaterialBuilder.UniformType.FLOAT, "lampSpacing")
            .material(CityShaders.CITY_ROAD_SHADER)
            .build(fl)
        },
      ) { "Could not compile LumenCityRoads" }
      roadMaterial = mat
      roadInstance = mat.createInstance().apply {
        setParameter("streetGlow", streetGlow * config.streetLightIntensity)
      }
    }
  }

  private fun destroyGeometryOnly() {
    if (cityEntity != 0) {
      scene.removeEntity(cityEntity)
      engine.destroyEntity(cityEntity)
      EntityManager.get().destroy(cityEntity)
      cityEntity = 0
    }
    cityVb?.let(engine::destroyVertexBuffer); cityVb = null
    cityIb?.let(engine::destroyIndexBuffer); cityIb = null

    if (roadEntity != 0) {
      scene.removeEntity(roadEntity)
      engine.destroyEntity(roadEntity)
      EntityManager.get().destroy(roadEntity)
      roadEntity = 0
    }
    roadVb?.let(engine::destroyVertexBuffer); roadVb = null
    roadIb?.let(engine::destroyIndexBuffer); roadIb = null
  }

  private fun rebuildGeometry() {
    destroyGeometryOnly()
    val startNs = System.nanoTime()
    val c = bounds.center
    val h = bounds.halfExtent
    val siteHalfX = max(h[0], 8f)
    val siteHalfZ = max(h[2], 8f)
    val siteSize = max(siteHalfX, siteHalfZ)
    val groundY = c[1] - h[1] - 0.005f

    val clearX = siteHalfX + max(siteHalfX * 0.55f, 36f)
    val clearZ = siteHalfZ + max(siteHalfZ * 0.55f, 36f)
    val outerRadius = max(siteSize * 5.0f, 2200f)
    val blockStep = (outerRadius / 34f).coerceIn(28f, 140f)
    val avenuePeriod = 6

    val skyline = CityMeshBuilder.buildSkyline(
      center = c,
      half = h,
      groundY = groundY,
      clearX = clearX,
      clearZ = clearZ,
      outerRadius = outerRadius,
      blockStep = blockStep,
      avenuePeriod = avenuePeriod,
      heightScale = config.heightScale,
    )
    cityInstance?.setParameter("floorScale", skyline.floorScale)

    if (skyline.buildingCount > 0) {
      val vFloatCount = skyline.vertexCount * 11
      val vBytes = ByteBuffer.allocateDirect(vFloatCount * 4).order(ByteOrder.nativeOrder())
      for (i in 0 until vFloatCount) vBytes.putFloat(skyline.verts[i])
      vBytes.flip()
      cityVb = VertexBuffer.Builder().bufferCount(1).vertexCount(skyline.vertexCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 44)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 44)
        .attribute(VertexBuffer.VertexAttribute.COLOR, 0, VertexBuffer.AttributeType.FLOAT4, 28, 44)
        .build(engine).also { it.setBufferAt(engine, 0, vBytes) }

      val iBytes = ByteBuffer.allocateDirect(skyline.indexCount * 4).order(ByteOrder.nativeOrder())
      for (i in 0 until skyline.indexCount) iBytes.putInt(skyline.indices[i])
      iBytes.flip()
      cityIb = IndexBuffer.Builder().indexCount(skyline.indexCount).bufferType(IndexBuffer.Builder.IndexType.UINT)
        .build(engine).also { it.setBuffer(engine, iBytes) }

      cityEntity = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(Box(c[0], groundY + skyline.maxHeight * 0.6f, c[2], outerRadius, skyline.maxHeight * 0.7f, outerRadius))
        .culling(true)
        .fog(true)
        .priority(6)
        .layerMask(0xff, if (visible) 1 else 0)
        .castShadows(false)
        .receiveShadows(false)
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, cityVb!!, cityIb!!)
        .material(0, cityInstance!!)
        .build(engine, cityEntity)
      scene.addEntity(cityEntity)
    }

    val roadY = groundY + 0.08f
    val roads = CityMeshBuilder.buildArterialRoads(
      cx = c[0],
      roadY = roadY,
      cz = c[2],
      clearX = clearX,
      clearZ = clearZ,
      outerRadius = outerRadius,
      blockStep = blockStep,
      avenuePeriod = avenuePeriod,
    )
    roadInstance?.setParameter("lampSpacing", roads.lampSpacing)
    if (roads.vertexCount > 0) {
      val vFloatCount = roads.vertexCount * 9
      val vBytes = ByteBuffer.allocateDirect(vFloatCount * 4).order(ByteOrder.nativeOrder())
      for (i in 0 until vFloatCount) vBytes.putFloat(roads.verts[i])
      vBytes.flip()
      roadVb = VertexBuffer.Builder().bufferCount(1).vertexCount(roads.vertexCount)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 36)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, 36)
        .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 28, 36)
        .build(engine).also { it.setBufferAt(engine, 0, vBytes) }

      val iBytes = ByteBuffer.allocateDirect(roads.indexCount * 4).order(ByteOrder.nativeOrder())
      for (i in 0 until roads.indexCount) iBytes.putInt(roads.indices[i])
      iBytes.flip()
      roadIb = IndexBuffer.Builder().indexCount(roads.indexCount).bufferType(IndexBuffer.Builder.IndexType.UINT)
        .build(engine).also { it.setBuffer(engine, iBytes) }

      roadEntity = EntityManager.get().create()
      RenderableManager.Builder(1)
        .boundingBox(Box(c[0], roadY, c[2], outerRadius, 1.0f, outerRadius))
        .culling(true)
        .fog(true)
        .layerMask(0xff, if (visible && config.roadsEnabled) 1 else 0)
        .castShadows(false)
        .receiveShadows(false)
        .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, roadVb!!, roadIb!!)
        .material(0, roadInstance!!)
        .build(engine, roadEntity)
      scene.addEntity(roadEntity)
    }

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "Generated metropolis: ${skyline.buildingCount} buildings (${skyline.indexCount / 3} tris) + arterial roads in ${elapsedMs}ms",
    )
  }

  fun destroy() {
    destroyGeometryOnly()
    cityInstance?.let(engine::destroyMaterialInstance); cityInstance = null
    cityMaterial?.let(engine::destroyMaterial); cityMaterial = null
    roadInstance?.let(engine::destroyMaterialInstance); roadInstance = null
    roadMaterial?.let(engine::destroyMaterial); roadMaterial = null
  }
}
