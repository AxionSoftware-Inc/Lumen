package com.example.viewer_flutter

import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.FilamentAsset
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Automatically upgrades interior GLB materials (`fabric`, `wood`, `wall`,
 * `stone`, `metal`, `glass`) with surface-appropriate roughness, reflectance,
 * sheen/clearcoat, and procedural tileable micro-normal maps — preserving
 * original `BaseColor` textures while eliminating plastic-like glare.
 */
internal class VisualizationAutoInterior(private val engine: Engine) {
  enum class SurfaceClass { FABRIC, WOOD, WALL, STONE, METAL, GLASS, LAMP }

  private data class Candidate(
    val instance: MaterialInstance,
    val surface: SurfaceClass,
    var allowNormal: Boolean,
    var ambiguous: Boolean = false,
  )

  private var fabricNormal: Texture? = null
  private var woodNormal: Texture? = null
  private var plasterNormal: Texture? = null

  private val sampler = TextureSampler(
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
    val bounds = asset.boundingBox
    val half = bounds.halfExtent
    val sceneHalfX = half[0].coerceAtLeast(1f)
    val sceneHalfY = half[1].coerceAtLeast(1f)
    val sceneHalfZ = half[2].coerceAtLeast(1f)
    val centerY = bounds.center[1]

    val manager = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val m = FloatArray(16)
    val candidates = mutableMapOf<Long, Candidate>()

    for (entity in asset.renderableEntities) {
      val rInst = manager.getInstance(entity)
      if (rInst == 0 || manager.getPrimitiveCount(rInst) <= 0) continue

      val nodeName = asset.getName(entity).orEmpty().lowercase(Locale.ROOT)
      manager.getAxisAlignedBoundingBox(rInst, localBox)
      val lc = localBox.center
      val lh = localBox.halfExtent
      val tInst = tm.getInstance(entity)
      val wy: Float
      val hx: Float
      val hy: Float
      val hz: Float
      if (tInst != 0) {
        tm.getWorldTransform(tInst, m)
        wy = m[1] * lc[0] + m[5] * lc[1] + m[9] * lc[2] + m[13]
        hx = abs(m[0]) * lh[0] + abs(m[4]) * lh[1] + abs(m[8]) * lh[2]
        hy = abs(m[1]) * lh[0] + abs(m[5]) * lh[1] + abs(m[9]) * lh[2]
        hz = abs(m[2]) * lh[0] + abs(m[6]) * lh[1] + abs(m[10]) * lh[2]
      } else {
        wy = lc[1]; hx = lh[0]; hy = lh[1]; hz = lh[2]
      }

      val isFlatHorizontal = hy < min(hx, hz) * 0.22f && max(hx, hz) > sceneHalfY * 0.4f
      val isFloorGeom = isFlatHorizontal && wy < centerY - sceneHalfY * 0.15f
      val isCeilingGeom = isFlatHorizontal && wy > centerY + sceneHalfY * 0.15f
      val isWallGeom = min(hx, hz) < max(hx, hz) * 0.28f && hy > sceneHalfY * 0.32f

      val names = List(manager.getPrimitiveCount(rInst)) {
        manager.getMaterialInstanceAt(rInst, it).name.orEmpty()
      }
      val slots = layout.primitives(asset.getName(entity).orEmpty(), names)
      for (pIndex in names.indices) {
        val inst = manager.getMaterialInstanceAt(rInst, pIndex)
        val identity = inst.nativeObject
        val mat = inst.material
        if (mat.name == "LumenWater" || mat.name == "LumenGlazing" ||
          mat.name == "LumenScannedPbr" || mat.name == "LumenArchitecturalPbr"
        ) continue
        if (mat.blendingMode != Material.BlendingMode.OPAQUE) continue

        val name = names[pIndex]
        val lowerMat = name.lowercase(Locale.ROOT)
        val source = slots?.getOrNull(pIndex)?.let { layout.description(it.material) } ?: layout.description(name)
        val isGenericAuto = lowerMat.startsWith("auto") || lowerMat.startsWith("material")
        val eligible = source != null && !source.transparent && !source.masked && !source.unlit &&
          !source.hasSurfaceMaps && (source.canTuneFinish || isGenericAuto)
        if (!eligible) continue
        val surface = classify(lowerMat, false, false, false)
          ?: classify(nodeName, false, false, false)
          ?: (if (!source.hasColorMap || isGenericAuto) classify("", isFloorGeom, isCeilingGeom, isWallGeom) else null)
          ?: continue
        if (source.explicitMetallic && surface != SurfaceClass.METAL) continue
        val hasTangents = VertexBuffer.VertexAttribute.TANGENTS in manager.getEnabledAttributesAt(rInst, pIndex)
        val hasUv = VertexBuffer.VertexAttribute.UV0 in manager.getEnabledAttributesAt(rInst, pIndex)
        val allowNormal = hasTangents && hasUv && source.canReplaceSurface
        val known = candidates[identity]
        if (known == null) {
          candidates[identity] = Candidate(inst, surface, allowNormal)
        } else {
          known.ambiguous = known.ambiguous || known.surface != surface
          known.allowNormal = known.allowNormal && allowNormal
        }
      }
    }

    val touched = candidates.filterValues { !it.ambiguous }
    for (candidate in touched.values) {
      upgradeInstance(candidate.instance, candidate.instance.material, candidate.surface, candidate.allowNormal)
    }
    if (touched.isNotEmpty()) {
      Log.i("LumenSample", "AutoInterior upgraded ${touched.size} interior PBR material instances")
    }
    return touched.keys
  }

  private fun classify(
    label: String,
    isFloorGeom: Boolean,
    isCeilingGeom: Boolean,
    isWallGeom: Boolean,
  ): SurfaceClass? {
    val tokens = surfaceWords.findAll(label).map { it.value }.toSet()
    fun hasAny(vararg keys: String) = keys.any { it in tokens }
    return when {
      hasAny("bulb", "led", "sconce", "chandelier", "spotlight", "lampshade", "emissive", "glow", "chiroq") ->
        SurfaceClass.LAMP
      hasAny("glass", "glazing", "mirror", "shisha", "oyna") &&
        !hasAny("frame", "trim", "rubber") -> SurfaceClass.GLASS
      hasAny(
        "fabric", "sofa", "couch", "chair", "bed", "curtain", "cloth",
        "rug", "carpet", "pillow", "cushion", "textile", "linen", "velvet",
        "upholstery", "mato", "divan", "gilam", "kreslo", "parda",
      ) -> SurfaceClass.FABRIC
      hasAny(
        "metal", "chrome", "steel", "brass", "gold", "silver", "copper",
        "iron", "alu", "nickel", "bronze", "handle", "lamp", "fixture",
      ) -> SurfaceClass.METAL
      hasAny(
        "marble", "granite", "stone", "tile", "ceramic", "porcelain",
        "travertine", "quartz", "marmar", "kafel", "tosh",
      ) -> SurfaceClass.STONE
      hasAny(
        "wood", "parquet", "laminate", "oak", "walnut", "timber", "teak",
        "bamboo", "table", "desk", "shelf", "cabinet", "wardrobe", "door",
        "yogoch", "parket", "stol", "shkaf", "eshik",
      ) -> SurfaceClass.WOOD
      hasAny(
        "wall", "plaster", "paint", "gypsum", "stucco", "concrete",
        "ceiling", "devor", "shift", "potolok",
      ) -> SurfaceClass.WALL
      isFloorGeom -> SurfaceClass.WOOD
      isCeilingGeom || isWallGeom -> SurfaceClass.WALL
      else -> null
    }
  }

  private val surfaceWords = Regex("[\\p{L}]+")

  private fun upgradeInstance(
    inst: MaterialInstance,
    mat: Material,
    surface: SurfaceClass,
    allowNormal: Boolean,
  ) {
    fun setFloat(name: String, value: Float) {
      if (mat.hasParameter(name)) inst.setParameter(name, value)
    }

    when (surface) {
      SurfaceClass.FABRIC -> {
        setFloat("metallicFactor", 0.0f)
        setFloat("roughnessFactor", 0.92f)
        setFloat("reflectance", 0.24f)
        if (mat.hasParameter("sheenColorFactor")) {
          inst.setParameter("sheenColorFactor", 0.32f, 0.30f, 0.28f)
        }
        setFloat("sheenRoughnessFactor", 0.72f)
        if (allowNormal && mat.hasParameter("normalMap")) {
          inst.setParameter("normalMap", ensureFabricNormal(), sampler)
          setFloat("normalScale", 0.65f)
        }
      }
      SurfaceClass.WOOD -> {
        setFloat("metallicFactor", 0.0f)
        setFloat("roughnessFactor", 0.38f)
        setFloat("reflectance", 0.45f)
        setFloat("clearCoatFactor", 0.22f)
        setFloat("clearCoatRoughnessFactor", 0.26f)
        if (allowNormal && mat.hasParameter("normalMap")) {
          inst.setParameter("normalMap", ensureWoodNormal(), sampler)
          setFloat("normalScale", 0.42f)
        }
      }
      SurfaceClass.WALL -> {
        setFloat("metallicFactor", 0.0f)
        setFloat("roughnessFactor", 0.88f)
        setFloat("reflectance", 0.32f)
        if (allowNormal && mat.hasParameter("normalMap")) {
          inst.setParameter("normalMap", ensurePlasterNormal(), sampler)
          setFloat("normalScale", 0.28f)
        }
      }
      SurfaceClass.STONE -> {
        setFloat("metallicFactor", 0.0f)
        setFloat("roughnessFactor", 0.22f)
        setFloat("reflectance", 0.55f)
        setFloat("clearCoatFactor", 0.30f)
        setFloat("clearCoatRoughnessFactor", 0.16f)
        if (allowNormal && mat.hasParameter("normalMap")) {
          inst.setParameter("normalMap", ensurePlasterNormal(), sampler)
          setFloat("normalScale", 0.20f)
        }
      }
      SurfaceClass.METAL -> {
        setFloat("metallicFactor", 0.92f)
        setFloat("roughnessFactor", 0.24f)
        setFloat("reflectance", 0.70f)
      }
      SurfaceClass.GLASS -> {
        setFloat("metallicFactor", 0.0f)
        setFloat("roughnessFactor", 0.04f)
        setFloat("reflectance", 0.85f)
      }
      SurfaceClass.LAMP -> {
        setFloat("metallicFactor", 0.0f)
        setFloat("roughnessFactor", 0.25f)
        if (mat.hasParameter("emissiveFactor")) {
          inst.setParameter("emissiveFactor", 3.6f, 2.5f, 1.35f)
        }
      }
    }
  }

  private fun ensureFabricNormal(): Texture {
    fabricNormal?.let { return it }
    val tex = buildNormalTexture(256) { x, y ->
      // Crisp 2x2 basketweave normal pattern.
      val u = (x / 256.0) * 32.0 * PI * 2.0
      val v = (y / 256.0) * 32.0 * PI * 2.0
      val warp = sin(u) * cos(v * 0.5)
      val weft = sin(v) * cos(u * 0.5)
      val nx = ((warp * 0.42) + (hash2(x, y) - 0.5) * 0.12).toFloat()
      val ny = ((weft * 0.42) + (hash2(y, x) - 0.5) * 0.12).toFloat()
      nx to ny
    }
    fabricNormal = tex
    return tex
  }

  private fun ensureWoodNormal(): Texture {
    woodNormal?.let { return it }
    val tex = buildNormalTexture(256) { x, y ->
      val u = (x / 256.0) * 18.0 * PI * 2.0
      val v = (y / 256.0) * 2.0 * PI * 2.0
      val grain = sin(u + sin(v) * 1.6) * 0.25 + sin(u * 2.7) * 0.10
      val pore = (hash2(x, y / 4) - 0.5) * 0.10
      (grain + pore).toFloat() to ((cos(v) * 0.05) + pore * 0.3).toFloat()
    }
    woodNormal = tex
    return tex
  }

  private fun ensurePlasterNormal(): Texture {
    plasterNormal?.let { return it }
    val tex = buildNormalTexture(256) { x, y ->
      val nx = ((hash2(x, y) - 0.5) * 0.24).toFloat()
      val ny = ((hash2(x + 17, y + 31) - 0.5) * 0.24).toFloat()
      nx to ny
    }
    plasterNormal = tex
    return tex
  }

  private fun hash2(x: Int, y: Int): Double {
    var n = x * 374761393 + y * 668265263
    n = (n xor (n ushr 13)) * 1274126177
    return ((n xor (n ushr 16)) and 0xFFFF) / 65535.0
  }

  private fun buildNormalTexture(size: Int, sampleSlope: (Int, Int) -> Pair<Float, Float>): Texture {
    val buf = ByteBuffer.allocateDirect(size * size * 4).order(ByteOrder.nativeOrder())
    for (y in 0 until size) {
      for (x in 0 until size) {
        val (sx, sy) = sampleSlope(x, y)
        val nz = 1.0f
        val invLen = 1.0f / sqrt(sx * sx + sy * sy + nz * nz)
        val r = (((sx * invLen) * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte()
        val g = (((sy * invLen) * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte()
        val b = (((nz * invLen) * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte()
        buf.put(r); buf.put(g); buf.put(b); buf.put(0xFF.toByte())
      }
    }
    buf.flip()
    val tex = Texture.Builder()
      .width(size)
      .height(size)
      .levels(1)
      .format(Texture.InternalFormat.RGBA8)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .build(engine)
    tex.setImage(
      engine,
      0,
      Texture.PixelBufferDescriptor(
        buf,
        Texture.Format.RGBA,
        Texture.Type.UBYTE,
      ),
    )
    return tex
  }

  fun destroy() {
    fabricNormal?.let { engine.destroyTexture(it) }
    woodNormal?.let { engine.destroyTexture(it) }
    plasterNormal?.let { engine.destroyTexture(it) }
    fabricNormal = null
    woodNormal = null
    plasterNormal = null
  }
}
