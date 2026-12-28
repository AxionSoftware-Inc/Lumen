package com.example.viewer_flutter.renderer.environment

import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.LightManager
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Scene
import com.google.android.filament.VertexBuffer
import com.google.android.filament.filamat.MaterialBuilder
import java.nio.ByteBuffer
import java.nio.ByteOrder
import com.example.viewer_flutter.renderer.contracts.PROCEDURAL_SKY_LAYER
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.SURFACE_RELIEF_SHADER
import com.example.viewer_flutter.renderer.seasons.SeasonProfiles
import com.example.viewer_flutter.renderer.sky.VisualizationSky

/** Site context for exterior GLB previews. Coordinates follow the imported GLB's Y-up world. */
internal class VisualizationEnvironment(
  private val engine: Engine,
  private val scene: Scene,
  bounds: Box,
  private val castEntourageShadows: Boolean = true,
  private val includeEntourage: Boolean = true,
  groundPlacement: GroundLevelDetector.GroundPlacement? = null,
) {
  private val skyModule = VisualizationSky(engine, scene)
  private val center = bounds.center
  private val half = bounds.halfExtent
  private val siteSize = maxOf(half[0], half[2], 1f)
  // A newly-created project uses a tiny transparent bounds mesh only to give the
  // camera an envelope. Treat it as a landscape sandbox, not as a building
  // footprint, so the default ground is meadow from edge to edge.
  private val isLandscapeSandbox = half[0] < 2f && half[1] < 2f && half[2] < 2f
  private val lightScale = (siteSize / 16f).coerceIn(1f, 18f)
  val groundY = groundPlacement?.groundY ?: (center[1] - half[1] - (siteSize * 0.0002f).coerceIn(0.002f, 0.015f))
  val hasBasement = groundPlacement?.hasBasement == true
  private val baseCutoutRect: GroundLevelDetector.CutoutRect? = groundPlacement?.cutoutRect
  private val extent = maxOf(siteSize * 200f, 12000f)
  private val roadEdge = if (isLandscapeSandbox) 100000f else half[2] + 3.6f
  private val foliageModule = VisualizationFoliage(engine, scene, center, half, groundY, roadEdge, castEntourageShadows)
  private var grassField: VisualizationGrassField? = null
  private val renderables = mutableListOf<Int>()
  private val vertices = mutableListOf<VertexBuffer>()
  private val indices = mutableListOf<IndexBuffer>()
  private val materials = mutableListOf<Material>()
  private val instances = mutableListOf<MaterialInstance>()
  private val cars = mutableListOf<Int>()
  private val lampMeshes = mutableListOf<Int>()
  private val lampLights = mutableListOf<Int>()
  private var lampsMaterial: MaterialInstance? = null
  private var streetVisible = true
  private var interiorOccupancy = false
  private var lampsInScene = false
  private var lightStrength = 0f
  private var lastAtmosphereStrength = 0f
  private var ground: MaterialInstance? = null
  private var groundEntity: Int = 0
  private var lastSurface: String = "site"
  private var groundGrassEnabled: Boolean = true
  private var groundGrassDensity: Float = 0.72f
  private var groundGrassDryness: Float = 0.20f
  private var groundFrost: Float = 0f
  private val landscapePath = mutableListOf<Pair<Float, Float>>()
  private var landscapeZoneMode: String = "grass"
  private var landscapeZoneWidth: Float = 2.4f
  private var landscapeGrassDensity: Float = 0.86f
  private var landscapeTreeDensity: Float = 0.45f
  private var scattering: MaterialInstance? = null
  private val scatteringEntities = mutableListOf<Int>()

  fun load() {
    MaterialBuilder.init()
    engine.setAutomaticInstancingEnabled(true)
    skyModule.load()

    if (includeEntourage) {
      ground = material("LumenSiteGround", MaterialBuilder.Shading.LIT, "ground|uv0|cut|wind|v3|${GROUND_SHADER.length}:${GROUND_SHADER.hashCode()}") {
        require(MaterialBuilder.VertexAttribute.UV0)
        uniformParameter(MaterialBuilder.UniformType.FLOAT2, "footprint")
        uniformParameter(MaterialBuilder.UniformType.FLOAT, "roadEdge")
        uniformParameter(MaterialBuilder.UniformType.FLOAT, "surface")
        uniformParameter(MaterialBuilder.UniformType.FLOAT3, "grassTint")
        uniformParameter(MaterialBuilder.UniformType.FLOAT4, "seasonState") // (id, snow, dryness, reserved)
        uniformParameter(MaterialBuilder.UniformType.FLOAT, "cutoutEnabled")
        uniformParameter(MaterialBuilder.UniformType.FLOAT4, "cutoutRect")
        uniformParameter(MaterialBuilder.UniformType.FLOAT4, "windParams")
        uniformParameter(MaterialBuilder.UniformType.FLOAT4, "grassControl")
        uniformParameter(MaterialBuilder.UniformType.FLOAT2, "siteCenter")
        material(GROUND_SHADER)
      }.apply {
        setParameter(
          "footprint",
          if (isLandscapeSandbox) 0f else half[0],
          if (isLandscapeSandbox) 0f else half[2],
        )
        setParameter("roadEdge", roadEdge)
        setParameter("windParams", 0.67f, 0.74f, 0.38f, 0f)
        setParameter("grassControl", 1f, groundGrassDensity, groundGrassDryness, groundFrost)
        setParameter("seasonState", 0f, 0f, 0.20f, 0f)
        setParameter("grassTint", 1f, 1.04f, 0.98f)
        setParameter("siteCenter", center[0], center[2])
        val r = baseCutoutRect
        if (hasBasement && r != null) {
          setParameter("cutoutEnabled", 1f)
          setParameter("cutoutRect", r.minX - center[0], r.minZ - center[2], r.maxX - center[0], r.maxZ - center[2])
        } else {
          setParameter("cutoutEnabled", 0f)
          setParameter("cutoutRect", 0f, 0f, 0f, 0f)
        }
      }
      groundEntity = quad(floatArrayOf(
        center[0] - extent, groundY, center[2] - extent, -extent, -extent,
        center[0] + extent, groundY, center[2] - extent,  extent, -extent,
        center[0] + extent, groundY, center[2] + extent,  extent,  extent,
        center[0] - extent, groundY, center[2] + extent, -extent,  extent,
      ), Box(center[0], groundY, center[2], extent, 0.05f, extent), ground!!, groundPlane = true)
      addEntourage()
      foliageModule.load(distantGarden = false)
      if (siteSize <= 250f) {
        grassField = VisualizationGrassField(
          engine = engine,
          scene = scene,
          center = center,
          half = half,
          groundY = groundY,
          roadEdge = roadEdge,
          hasBasement = hasBasement,
          baseCutoutRect = baseCutoutRect,
        ).also { it.load() }
      }
      addAtmosphere()
      // Start a new project as a pure landscape testbed: no road/apron overlay,
      // just the procedural soil/grass surface and the surrounding grove.
      setSurface(if (isLandscapeSandbox) "grass" else "site")
    } else {
      skyModule.setBackdropMode("garden")
    }
  }

  /** Shifts the basement ground-plane cutout hole whenever the user moves the building horizontally. */
  fun setCutoutOffset(offsetX: Float, offsetZ: Float) {
    val r = baseCutoutRect ?: return
    if (!hasBasement) return
    ground?.setParameter(
      "cutoutRect",
      r.minX - center[0] + offsetX,
      r.minZ - center[2] + offsetZ,
      r.maxX - center[0] + offsetX,
      r.maxZ - center[2] + offsetZ,
    )
    grassField?.setCutoutOffset(offsetX, offsetZ)
  }

  fun setInteriorBackdrop(mode: String) {
    skyModule.setBackdropMode(mode)
  }

  fun setSurface(surface: String) {
    lastSurface = surface
    ground?.setParameter("surface", when (surface) {
      "plaza" -> 3f
      "grass" -> 1f
      "sand" -> 2f
      "rock" -> 4f
      "clay" -> 5f
      "soil" -> 6f
      else -> 0f
    })
    if (!includeEntourage) return
    val manager = engine.renderableManager
    foliageModule.setVisible(!interiorOccupancy && surface != "sand")
    grassField?.setSurface(surface)
    grassField?.setVisible(!interiorOccupancy)
    streetVisible = surface == "site"
    val entityMask = if (streetVisible && !interiorOccupancy) 1 else 0
    for (entity in cars + lampMeshes) {
      manager.setLayerMask(manager.getInstance(entity), 0xff, entityMask)
    }
    updateStreetLights(lightStrength)
  }

  fun setInteriorOccupancy(inside: Boolean) {
    if (interiorOccupancy == inside || !includeEntourage) return
    interiorOccupancy = inside
    val manager = engine.renderableManager
    val entityMask = if (streetVisible && !interiorOccupancy) 1 else 0
    for (entity in cars + lampMeshes) {
      manager.setLayerMask(manager.getInstance(entity), 0xff, entityMask)
    }
    // Hide heavy exterior foliage and props while inside an interior floor, but keep
    // the ground plane visible so buildings never appear to float over empty sky.
    foliageModule.setVisible(!interiorOccupancy && lastSurface != "sand")
    grassField?.setVisible(!interiorOccupancy)
    if (groundEntity != 0) {
      val gi = manager.getInstance(groundEntity)
      if (gi != 0) manager.setLayerMask(gi, 0xff, 1)
    }
    updateStreetLights(lightStrength)
    val scatterMask = if (!interiorOccupancy && lastAtmosphereStrength > 0.001f) 1 else 0
    for (entity in scatteringEntities) {
      manager.setLayerMask(manager.getInstance(entity), 0xff, scatterMask)
    }
  }

  fun updateStreetLights(strength: Float) {
    lightStrength = strength
    lampsMaterial?.setParameter("emission", strength * 14.0f)
    val visible = streetVisible && !interiorOccupancy && strength > .01f
    val scaledIntensity = strength * 1550f * lightScale * lightScale
    for (light in lampLights) {
      if (visible != lampsInScene) {
        if (visible) scene.addEntity(light) else scene.removeEntity(light)
      }
      if (visible) engine.lightManager.setIntensity(engine.lightManager.getInstance(light), scaledIntensity)
    }
    lampsInScene = visible
  }

  fun updateAtmosphere(altitude: Double, clouds: Double, haze: Double, golden: Boolean, interacting: Boolean) {
    val elevation = ((altitude - 1.0) / 7.0).coerceIn(0.0, 1.0) *
      ((42.0 - altitude) / 18.0).coerceIn(0.0, 1.0)
    val strength = if (golden && !interacting) {
      (elevation * (1.0 - clouds * 0.85) * (0.14 + 0.86 * haze)).toFloat()
    } else 0f
    lastAtmosphereStrength = strength
    scattering?.setParameter("strength", strength)
    for (entity in scatteringEntities) {
      engine.renderableManager.setLayerMask(engine.renderableManager.getInstance(entity), 0xff,
        if (!interiorOccupancy && strength > 0.001f) 1 else 0)
    }
  }

  private fun addAtmosphere() {
    // Shadow-receiving slices approximate sun scattering through a shallow dust volume.
    // They share one material and allocate no extra render targets or animated textures.
    val volume = material("LumenAtmosphericScattering", MaterialBuilder.Shading.LIT, "atmo|uv0|fade|ds1|dw0|${ATMOSPHERE_SHADER.length}|v1") {
      require(MaterialBuilder.VertexAttribute.UV0)
      blending(MaterialBuilder.BlendingMode.FADE)
      doubleSided(true)
      depthWrite(false)
      uniformParameter(MaterialBuilder.UniformType.FLOAT, "strength")
      uniformParameter(MaterialBuilder.UniformType.FLOAT2, "volume")
      material(ATMOSPHERE_SHADER)
    }.apply { setParameter("strength", 0f) }
    scattering = volume
    val radius = siteSize * 1.65f
    val depth = (half[1] * 0.75f).coerceAtLeast(siteSize * 0.08f)
    volume.setParameter("volume", groundY, 1f / depth)
    for (layer in 0 until 12) {
      val y = groundY + depth * (layer + 0.5f) / 12f
      val before = renderables.size
      quad(floatArrayOf(
        center[0] - radius, y, center[2] - radius, -1f, -1f,
        center[0] + radius, y, center[2] - radius, 1f, -1f,
        center[0] + radius, y, center[2] + radius, 1f, 1f,
        center[0] - radius, y, center[2] + radius, -1f, 1f,
      ), Box(center[0], y, center[2], radius, 0.01f, radius), volume, groundPlane = true)
      val entity = renderables[before]
      scatteringEntities.add(entity)
      engine.renderableManager.setLayerMask(engine.renderableManager.getInstance(entity), 0xff, 0)
    }
  }

  val hasAmbientLife: Boolean
    get() = !interiorOccupancy && (skyModule.cloudCover > 0.01f || (includeEntourage && lastSurface != "sand"))

  fun applyWind(wind: WindController.Snapshot) {
    skyModule.setWind(wind.cloudOffsetX, wind.cloudOffsetZ, wind.dirX, wind.dirZ)
    if (includeEntourage) {
      ground?.setParameter("windParams", wind.dirX, wind.dirZ, wind.effectiveStrength, wind.phase)
      foliageModule.setWind(wind)
      grassField?.setWind(wind)
    }
  }

  private fun syncGroundGrassUniform() {
    ground?.setParameter(
      "grassControl",
      if (groundGrassEnabled) 1f else 0f,
      groundGrassDensity,
      groundGrassDryness,
      groundFrost,
    )
  }

  fun configureGrass(enabled: Boolean?, density: Float?, heightScale: Float?, dryness: Float?) {
    if (enabled != null) groundGrassEnabled = enabled
    if (density != null && density.isFinite()) groundGrassDensity = density.coerceIn(0f, 1f)
    if (dryness != null && dryness.isFinite()) groundGrassDryness = dryness.coerceIn(0f, 1f)
    syncGroundGrassUniform()
    grassField?.configure(enabled, density, heightScale, dryness)
  }

  fun setTreeDensity(density: Float) {
    if (includeEntourage) foliageModule.setTreeDensity(density)
  }

  fun setTreeHeight(heightScale: Float) {
    if (includeEntourage) foliageModule.setTreeHeight(heightScale)
  }

  fun setTreeFamily(familyId: String?) {
    if (includeEntourage) foliageModule.setTreeFamily(familyId)
  }

  fun setLandscapeZoneMode(mode: String?, width: Float?, grassDensity: Float?, treeDensity: Float?) {
    landscapeZoneMode = mode?.lowercase()?.takeIf { it in setOf("grass", "trees", "both") } ?: "grass"
    landscapeZoneWidth = width?.takeIf { it.isFinite() }?.coerceIn(0.35f, 12f) ?: landscapeZoneWidth
    landscapeGrassDensity = grassDensity?.takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: landscapeGrassDensity
    landscapeTreeDensity = treeDensity?.takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: landscapeTreeDensity
    landscapePath.clear()
    grassField?.clearPaintPath()
    foliageModule.clearPaintedZoneTrees()
  }

  fun appendLandscapeZonePoint(x: Double, z: Double) {
    if (!x.isFinite() || !z.isFinite()) return
    val px = x.toFloat(); val pz = z.toFloat()
    val previous = landscapePath.lastOrNull()
    if (previous != null) {
      val dx = px - previous.first; val dz = pz - previous.second
      if (dx * dx + dz * dz < 0.45f * 0.45f) return
    }
    landscapePath += px to pz
    val sampled = downsampleLandscapePath(landscapePath, 16)
    if (landscapeZoneMode == "grass" || landscapeZoneMode == "both") {
      grassField?.setPaintPath(sampled, landscapeZoneWidth, landscapeGrassDensity)
    } else {
      grassField?.clearPaintPath()
    }
    if (landscapeZoneMode == "trees" || landscapeZoneMode == "both") {
      foliageModule.paintZoneTrees(downsampleLandscapePath(landscapePath, 24), landscapeZoneWidth, landscapeTreeDensity)
    } else {
      foliageModule.clearPaintedZoneTrees()
    }
  }

  fun clearLandscapeZone() {
    landscapePath.clear()
    grassField?.clearPaintPath()
    foliageModule.clearPaintedZoneTrees()
  }

  private fun downsampleLandscapePath(points: List<Pair<Float, Float>>, maxPoints: Int): List<Pair<Float, Float>> {
    if (points.size <= maxPoints) return points.toList()
    return List(maxPoints) { index ->
      points[(index.toLong() * (points.size - 1) / (maxPoints - 1)).toInt()]
    }
  }

  fun setProceduralSkyVisible(visible: Boolean) {
    skyModule.setVisible(visible)
  }

  fun updateCamera(pose: VisualizationCameraPose, aspect: Double, yShift: Double = 0.0) {
    if (includeEntourage && !interiorOccupancy) {
      foliageModule.updateCamera(pose)
      grassField?.updateCamera(pose.x, pose.z)
    }
    skyModule.updateCamera(pose.yaw, pose.pitch, aspect, yShift)
  }

  fun updateLighting(
    direction: FloatArray,
    altitude: Double,
    season: String,
    preset: String = "daylight",
    cloudCover: Float = 0.45f,
    haze: Float = 0.40f,
    skyWarmth: Float = 0.50f,
    skyTintId: String = "natural",
  ): FloatArray {
    val horizon = skyModule.updateLighting(
      direction = direction,
      altitude = altitude,
      season = season,
      preset = preset,
      cloudCover = cloudCover,
      haze = haze,
      skyWarmth = skyWarmth,
      skyTintId = skyTintId,
    )
    if (includeEntourage) {
      val profile = SeasonProfiles.resolve(season)
      groundFrost = profile.frost
      ground?.setParameter("grassTint", profile.groundTintR, profile.groundTintG, profile.groundTintB)
      ground?.setParameter(
        "seasonState",
        profile.numericId,
        profile.snowCoverage,
        profile.groundDryness,
        0f,
      )
      syncGroundGrassUniform()
      foliageModule.updateLighting(season, altitude, cloudCover)
      grassField?.updateLighting(direction, altitude, season, horizon)
    }
    return horizon
  }

  fun destroy() {
    grassField?.destroy(); grassField = null
    foliageModule.destroy()
    skyModule.destroy()
    for (light in lampLights) {
      if (lampsInScene) scene.removeEntity(light)
      engine.destroyEntity(light)
      EntityManager.get().destroy(light)
    }
    for (entity in renderables) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    vertices.forEach(engine::destroyVertexBuffer)
    indices.forEach(engine::destroyIndexBuffer)
    instances.forEach(engine::destroyMaterialInstance)
    materials.forEach(engine::destroyMaterial)
  }

  private fun material(
    name: String,
    shading: MaterialBuilder.Shading,
    signature: String,
    configure: MaterialBuilder.() -> Unit,
  ): MaterialInstance {
    val mat = checkNotNull(
      LumenMaterialCache.getOrCompile(engine, name, "${shading.name}|flip0|opt=PERF|$signature") { fl ->
        MaterialBuilder().name(name)
          .shading(shading)
          .targetApi(MaterialBuilder.TargetApi.OPENGL)
          .platform(MaterialBuilder.Platform.MOBILE)
          .optimization(MaterialBuilder.Optimization.PERFORMANCE)
          .flipUV(false)
          .apply(configure)
          .build(fl)
      },
    ) { "Could not compile $name" }
    materials.add(mat)
    return mat.createInstance().also(instances::add)
  }

  private fun quad(data: FloatArray, box: Box, material: MaterialInstance, groundPlane: Boolean): Int {
    val stride = if (groundPlane) 36 else 20
    val bytes = ByteBuffer.allocateDirect(4 * stride).order(ByteOrder.nativeOrder())
    for (offset in data.indices step 5) {
      for (i in offset until offset + 5) bytes.putFloat(data[i])
      if (groundPlane) {
        // Quaternion rotating the tangent frame's +Z normal onto +Y.
        bytes.putFloat(-0.70710677f).putFloat(0f).putFloat(0f).putFloat(0.70710677f)
      }
    }
    bytes.flip()
    val builder = VertexBuffer.Builder().bufferCount(1).vertexCount(4)
      .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, stride)
      .attribute(VertexBuffer.VertexAttribute.UV0, 0, VertexBuffer.AttributeType.FLOAT2, 12, stride)
    if (groundPlane) {
      builder.attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 20, stride)
    }
    val vb = builder.build(engine).also { it.setBufferAt(engine, 0, bytes); vertices.add(it) }
    val faces = if (groundPlane) shortArrayOf(0, 2, 1, 0, 3, 2) else shortArrayOf(0, 1, 2, 0, 2, 3)
    val ib = indexBuffer(faces)
    return addRenderable(vb, ib, material, box, isSky = !groundPlane)
  }

  private fun indexBuffer(faces: ShortArray): IndexBuffer {
    val bytes = ByteBuffer.allocateDirect(faces.size * 2).order(ByteOrder.nativeOrder()).asShortBuffer()
    bytes.put(faces).flip()
    return IndexBuffer.Builder().indexCount(faces.size).bufferType(IndexBuffer.Builder.IndexType.USHORT)
      .build(engine).also { it.setBuffer(engine, bytes); indices.add(it) }
  }

  private fun addRenderable(
    vb: VertexBuffer,
    ib: IndexBuffer,
    material: MaterialInstance,
    bounds: Box,
    isSky: Boolean = false,
    castsShadows: Boolean = false,
    receivesShadows: Boolean = true,
  ): Int {
    val entity = EntityManager.get().create()
    renderables.add(entity)
    RenderableManager.Builder(1)
      .boundingBox(bounds)
      .culling(!isSky)
      .fog(!isSky && material !== scattering)
      .priority(if (isSky) 7 else 4)
      .layerMask(0xff, if (isSky) PROCEDURAL_SKY_LAYER else 1)
      .castShadows(castsShadows)
      .receiveShadows(!isSky && receivesShadows)
      .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vb, ib)
      .material(0, material)
      .build(engine, entity)
    scene.addEntity(entity)
    return entity
  }

  private fun addEntourage() {
    val batches = visualizationEntourage(half[0], half[2], roadEdge)
    for (batch in batches) {
      val lamps = batch.name == "StreetLamp"
      val material = material("Lumen${batch.name}", MaterialBuilder.Shading.LIT, "entourage|col|rough|emis|v1") {
        require(MaterialBuilder.VertexAttribute.COLOR)
        uniformParameter(MaterialBuilder.UniformType.FLOAT, "roughness")
        uniformParameter(MaterialBuilder.UniformType.FLOAT, "emission")
        material("""
          void material(inout MaterialInputs material) {
            prepareMaterial(material);
            float4 color = getColor();
            material.baseColor = float4(color.rgb, 1.0);
            material.roughness = materialParams.roughness;
            material.reflectance = 0.35;
            material.emissive = float4(float3(1.0, 0.57, 0.22) * color.a * materialParams.emission, 0.0);
          }
        """.trimIndent())
      }
      material.setParameter("roughness", batch.roughness)
      material.setParameter("emission", 0f)
      if (lamps) {
        lampsMaterial = material
        val lampFalloff = 10.5f * lightScale
        val lampIntensity = 1550f * lightScale * lightScale
        for (placement in batch.placements.sortedBy { kotlin.math.abs(it.x) }.take(6)) {
          val lamp = EntityManager.get().create()
          LightManager.Builder(LightManager.Type.POINT)
            .color(1f, .64f, .31f)
            .intensity(lampIntensity)
            .position(center[0] + placement.x, groundY + 4.52f * lightScale.coerceAtMost(4f), center[2] + placement.z + .66f)
            .falloff(lampFalloff)
            .castShadows(false)
            .build(engine, lamp)
          lampLights.add(lamp)
        }
        // Warm architectural facade uplights around the building/city core.
        val uplightOffsets = arrayOf(
          floatArrayOf(-half[0] * 0.45f, -half[2] * 0.45f),
          floatArrayOf(half[0] * 0.45f, -half[2] * 0.45f),
          floatArrayOf(-half[0] * 0.45f, half[2] * 0.45f),
          floatArrayOf(half[0] * 0.45f, half[2] * 0.45f),
        )
        for (offset in uplightOffsets) {
          val uplight = EntityManager.get().create()
          LightManager.Builder(LightManager.Type.POINT)
            .color(1f, .74f, .42f)
            .intensity(lampIntensity * 1.4f)
            .position(center[0] + offset[0], groundY + half[1] * 0.28f, center[2] + offset[1])
            .falloff(lampFalloff * 1.6f)
            .castShadows(false)
            .build(engine, uplight)
          lampLights.add(uplight)
        }
      }
      val stride = 44
      val data = batch.mesh.vertices
      val buffer = ByteBuffer.allocateDirect(data.size * 4).order(ByteOrder.nativeOrder())
      for (value in data) buffer.putFloat(value)
      buffer.flip()
      val vb = VertexBuffer.Builder().bufferCount(1).vertexCount(data.size / 11)
        .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, stride)
        .attribute(VertexBuffer.VertexAttribute.TANGENTS, 0, VertexBuffer.AttributeType.FLOAT4, 12, stride)
        .attribute(VertexBuffer.VertexAttribute.COLOR, 0, VertexBuffer.AttributeType.FLOAT4, 28, stride)
        .build(engine).also { it.setBufferAt(engine, 0, buffer); vertices.add(it) }
      val ib = indexBuffer(batch.mesh.indices.toShortArray())
      val box = batch.mesh.bounds()
      val entities = if (lamps) lampMeshes else cars
      val transforms = engine.transformManager
      // Filament instances renderables with the same geometry and material after culling.
      for (placement in batch.placements) {
        val entity = addRenderable(vb, ib, material, box, castsShadows = castEntourageShadows)
        entities.add(entity)
        val scale = placement.scale
        transforms.create(entity)
        transforms.setTransform(transforms.getInstance(entity), floatArrayOf(
          scale, 0f, 0f, 0f,
          0f, scale, 0f, 0f,
          0f, 0f, scale, 0f,
          center[0] + placement.x, groundY, center[2] + placement.z, 1f,
        ))
      }
    }
    android.util.Log.i("LumenSample", "Installed ${batches.sumOf { it.placements.size }} site detail instances")
  }
}

private const val ATMOSPHERE_SHADER = """
  void material(inout MaterialInputs material) {
    prepareMaterial(material);
    float2 p = getUV0();
    float altitude = (getUserWorldPosition().y - materialParams.volume.x) * materialParams.volume.y;
    float variation = sin(5.3 * p.x + 3.8 * p.y) * cos(6.7 * p.y - 2.4 * p.x);
    float edge = 1.0 - smoothstep(0.18, 0.98, length(p) + 0.09 * variation);
    float layer = (1.0 - smoothstep(0.22, 1.0, altitude)) * (0.85 + 0.15 * variation);
    float angle = abs(getWorldViewVector().y);
    float angularWeight = smoothstep(0.015, 0.19, angle) / max(angle, 0.30);
    float opacity = materialParams.strength * edge * layer * 0.021 * angularWeight;
    material.baseColor = float4(float3(0.92, 0.79, 0.56) * opacity, opacity);
    material.roughness = 1.0;
    material.reflectance = 0.0;
  }
"""

private const val GROUND_SHADER = SURFACE_RELIEF_SHADER + """
  highp float grain(highp float2 p) {
    highp float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
  }
  highp float noiseAt(highp float2 p) {
    highp float2 i = floor(p);
    highp float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(grain(i), grain(i + float2(1, 0)), f.x),
               mix(grain(i + float2(0, 1)), grain(i + float2(1, 1)), f.x), f.y);
  }
  void material(inout MaterialInputs material) {
    highp float2 p = getUV0();
    // Punch a clean opening in the site ground plane over basement footprints so grass/paving
    // never slices through underground floors or stairs.
    if (materialParams.cutoutEnabled > 0.5 &&
        p.x > materialParams.cutoutRect.x && p.x < materialParams.cutoutRect.z &&
        p.y > materialParams.cutoutRect.y && p.y < materialParams.cutoutRect.w) {
      discard;
    }
    highp float pixel = max(length(dFdx(p)), length(dFdy(p)));
    highp float2 wp2 = p + materialParams.siteCenter;
    float dist = length(p);
    float broad = noiseAt(p * 0.16);
    float meadowPatch = noiseAt(p * 0.055);
    float dryNoise = noiseAt(p * 0.43);
    float3 grit = surfaceGrain(p, 18.0, pixel);
    float micro = grit.x;
    float2 slope = grit.yz * 0.004;

    float grassActive = step(0.5, materialParams.grassControl.x);
    float grassDensity = materialParams.grassControl.y;
    float grassDryness = materialParams.grassControl.z;
    float frost = materialParams.grassControl.w;
    float seasonId = materialParams.seasonState.x;
    float snowCoverage = materialParams.seasonState.y;
    float seasonalDryness = materialParams.seasonState.z;

    highp float2 windDir = materialParams.windParams.xy;
    highp float2 windPerp = float2(-windDir.y, windDir.x);
    float windStr = materialParams.windParams.z;
    highp float phase = materialParams.windParams.w;

    // Directional meadow blade grain + 3-scale rolling wind swells (near 1-to-1 with 3D blades -> 12km horizon).
    float bladeFade = 1.0 - smoothstep(0.035, 0.32, pixel);
    highp float2 streakUv = float2(dot(wp2, windPerp) * 3.6, dot(wp2, windDir) * 0.88);
    float streak = mix(0.5, noiseAt(streakUv), bladeFade);

    float gNear = sin(dot(wp2, windDir) * 0.19 - phase * 1.45) * 0.58
                + sin(dot(wp2, windPerp) * 0.13 - phase * 0.87) * 0.42;
    float gMid = sin(dot(wp2, windDir) * 0.088 - phase * 0.94 + meadowPatch * 1.8) * 0.62
               + sin(dot(wp2, windPerp) * 0.062 - phase * 0.52 + 1.2) * 0.38;
    float gHorizon = sin(dot(wp2, windDir) * 0.032 - phase * 0.48 + broad * 1.6) * 0.66
                   + sin(dot(wp2, windPerp) * 0.022 - phase * 0.29 + 2.1) * 0.34;

    float nearWeight = 1.0 - smoothstep(0.05, 0.38, pixel);
    float midWeight = 1.0 - smoothstep(0.35, 2.8, pixel);
    float horizonWeight = smoothstep(0.12, 1.4, pixel);
    float rollingGust = gNear * nearWeight * 0.46 + gMid * midWeight * 0.62 + gHorizon * (0.44 + 0.56 * horizonWeight) * 0.78;
    float gustAmp = clamp(windStr, 0.0, 1.35) * (0.42 + 0.58 * grassDensity) * grassActive;
    float crest = rollingGust * gustAmp;

    float3 lush = mix(float3(0.028, 0.050, 0.016), float3(0.062, 0.094, 0.033), 0.38 * broad + 0.62 * meadowPatch);
    float dryMask = smoothstep(0.34, 0.78, dryNoise * 0.65 + meadowPatch * 0.35) *
      (0.28 + 0.92 * grassDryness + 0.26 * seasonalDryness);
    float3 grass = mix(lush, float3(0.096, 0.072, 0.036), clamp(dryMask, 0.0, 0.85));
    float3 grassColor = grass * materialParams.grassTint * (0.82 + 0.21 * micro + 0.19 * streak);
    float3 sheenCol = float3(0.165, 0.235, 0.082) * materialParams.grassTint;
    grassColor = grassColor * (1.0 + crest * 0.52) + sheenCol * smoothstep(-0.05, 0.85, crest) * 0.62;
    if (frost > 0.01) {
      float snowPatch = smoothstep(0.24, 0.84, meadowPatch * 0.62 + streak * 0.38);
      grassColor = mix(grassColor, float3(0.68, 0.74, 0.84), frost * (0.36 + 0.36 * snowPatch));
    }

    float3 color = grassColor;
    float roughness = mix(0.92, clamp(0.88 - max(0.0, crest) * 0.18, 0.56, 0.94), grassActive);
    float grassSurfaceMask = grassActive;
    float2 waveSlope = windDir * (crest * (0.045 * nearWeight + 0.115 * (1.0 - nearWeight * 0.35)));
    slope = slope + grit.yz * (0.014 * bladeFade) + waveSlope * grassActive;

    highp float road = p.y - materialParams.roadEdge;
    if (materialParams.surface > 5.5) {
      // Loose dark soil: allow a visible but not overwhelming grass overlay.
      grassSurfaceMask = grassActive * 0.72;
      color = mix(float3(0.18, 0.105, 0.052), float3(0.34, 0.205, 0.11), broad) * (0.84 + 0.26 * micro);
      slope = grit.yz * 0.012;
      roughness = 0.94;
    } else if (materialParams.surface > 4.5) {
      // Clay / compacted earth: warm red-brown mineral surface with sparse grass.
      grassSurfaceMask = grassActive * 0.42;
      color = mix(float3(0.24, 0.105, 0.052), float3(0.48, 0.235, 0.12), broad) * (0.86 + 0.22 * micro);
      slope = grit.yz * 0.018;
      roughness = 0.92;
    } else if (materialParams.surface > 3.5) {
      // Rock / gravel: cool grey fractured ground, only a trace of grass between stones.
      grassSurfaceMask = grassActive * 0.10;
      float3 rock = surfaceGrain(p, 7.0, pixel);
      color = mix(float3(0.20, 0.205, 0.19), float3(0.43, 0.445, 0.42), broad) * (0.84 + 0.22 * rock.x);
      slope = rock.yz * 0.055 + grit.yz * 0.018;
      roughness = 0.94;
    } else if (materialParams.surface > 2.5) {
      grassSurfaceMask = 0.0;
      color = mix(float3(0.42, 0.44, 0.45), float3(0.56, 0.58, 0.59), broad) * (0.90 + 0.18 * micro);
      slope = grit.yz * 0.003;
      roughness = 0.92;
    } else if (materialParams.surface > 1.5) {
      grassSurfaceMask = 0.0;
      color = mix(float3(0.31, 0.215, 0.12), float3(0.52, 0.39, 0.24), broad) * (0.84 + 0.3 * micro);
      slope = grit.yz * 0.003;
      roughness = 0.92;
    } else if (materialParams.surface < 0.5) {
      highp float aa = max(0.015, pixel);
      float asphalt = smoothstep(0.0, aa, road) * (1.0 - smoothstep(6.2, 6.2 + aa, road));
      float walkway = smoothstep(-1.85 - aa, -1.85, road) * (1.0 - smoothstep(0.0, aa, road));
      highp float2 local = abs(p) - materialParams.footprint;
      float buildingApron = 1.0 - smoothstep(0.88, 0.88 + aa, max(local.x, local.y));
      float entry = (1.0 - smoothstep(1.0, 1.0 + aa, abs(p.x)))
        * smoothstep(-aa, 0.0, p.y) * (1.0 - smoothstep(0.0, aa, road));
      highp float2 tileUv = fract(p * 1.25 + 0.5);
      highp float2 tileEdge = min(tileUv, 1.0 - tileUv);
      float seamFade = 1.0 - smoothstep(0.03, 0.20, pixel);
      float2 tileSeams = (1.0 - smoothstep(float2(0.009), float2(0.033 + aa), tileEdge)) * seamFade;
      float seam = max(tileSeams.x, tileSeams.y);
      float2 tileSeamSlope = tileSeams * (1.0 - 2.0 * step(float2(0.5), tileUv));
      float3 stone = surfaceGrain(p, 9.0, pixel);
      float tileTone = reliefHash(floor(p * 1.25 + 0.5));
      tileTone = mix(tileTone, 0.5, smoothstep(0.08, 0.32, pixel));
      float3 paving = float3(0.29, 0.275, 0.244) * (0.84 + 0.14 * tileTone + 0.15 * stone.x - 0.26 * seam);
      float3 tar = float3(0.056, 0.060, 0.064) * (0.72 + 0.58 * micro + 0.23 * broad);
      float lane = (1.0 - smoothstep(0.045, 0.045 + aa, abs(road - 3.10)))
        * (1.0 - smoothstep(0.28, 0.28 + aa, abs(fract(p.x / 6.0) - 0.5)));
      tar = mix(tar, float3(0.47, 0.43, 0.32), lane * (1.0 - smoothstep(0.11, 0.55, pixel)));
      float paved = max(walkway, max(buildingApron, entry));
      float hardCover = clamp(max(paved, asphalt), 0.0, 1.0);
      grassSurfaceMask = grassActive * (1.0 - hardCover);
      color = mix(color, paving, paved);
      color = mix(color, tar, asphalt);
      roughness = mix(roughness, 0.46 + 0.22 * tileTone + 0.24 * seam + 0.12 * stone.x, paved);
      roughness = mix(roughness, 0.56 + 0.24 * micro + 0.12 * broad, asphalt);
      slope = mix(slope, stone.yz * 0.042 + grit.yz * 0.018 + tileSeamSlope * 0.095, paved);
      slope = mix(slope, grit.yz * 0.055 + stone.yz * 0.015, asphalt);
    }

    // Keep micro bump strictly local while long-wavelength meadow wind waves stay softly lit toward the horizon.
    float localBumpMask = 1.0 - smoothstep(65.0, 380.0, dist);
    float horizonWaveMask = (1.0 - smoothstep(1800.0, 9500.0, dist)) * grassSurfaceMask;
    float2 finalSlope = mix(slope * localBumpMask, waveSlope, horizonWaveMask * (1.0 - localBumpMask));
    material.normal = horizontalBump(finalSlope);

    // Seasonal response for non-grass site surfaces. Grass already carries its own botanical
    // palette above; sand, clay, rock, soil and plaza get a restrained moisture/temperature
    // shift so the whole exterior changes together rather than only the trees changing color.
    float hardSurface = step(1.5, materialParams.surface);
    if (hardSurface > 0.5) {
      if (seasonId > 0.5 && seasonId < 1.5) {
        color *= float3(0.98, 1.02, 0.98);
      } else if (seasonId > 1.5 && seasonId < 2.5) {
        color *= float3(1.04, 0.96, 0.86);
      } else if (seasonId > 2.5) {
        color *= float3(0.84, 0.91, 1.02);
      }
    }
    if (snowCoverage > 0.01 && hardSurface > 0.5) {
      float snowPatch = smoothstep(0.20, 0.84, meadowPatch * 0.62 + streak * 0.38);
      color = mix(color, float3(0.74, 0.81, 0.90), snowPatch * snowCoverage * 0.72);
      roughness = mix(roughness, 0.82, snowPatch * snowCoverage * 0.42);
    }

    float farBlend = smoothstep(85.0, 520.0, dist);
    float3 staticHorizon = mix(float3(0.056, 0.062, 0.041) * materialParams.grassTint, float3(0.095, 0.100, 0.092), 0.35);
    float3 meadowHorizon = color * (0.94 + 0.06 * meadowPatch);
    color = mix(color, mix(staticHorizon, meadowHorizon, grassSurfaceMask), farBlend * mix(0.62, 0.28, grassSurfaceMask));
    roughness = mix(roughness, mix(0.96, 0.84, grassSurfaceMask), farBlend);
    prepareMaterial(material);
    material.baseColor = float4(color, 1.0);
    material.roughness = roughness;
    material.reflectance = mix(0.32, mix(0.12, 0.24, grassSurfaceMask), farBlend);
  }
"""
