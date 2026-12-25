package com.example.viewer_flutter.renderer.materials.detail

import com.google.android.filament.Engine
import com.google.android.filament.Texture
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Generates seamless periodic procedural tangent-space normal maps and
 * packed glTF ORM (occlusion / roughness / metallic) micro-detail textures
 * for each interior architectural/furniture surface category.
 */
internal object ProceduralMicroMapSynthesizer {
  data class MapPair(
    val normal: Texture,
    val orm: Texture,
  )

  private const val D = 0.70710677f
  private val GRAD_X = floatArrayOf(1f, D, 0f, -D, -1f, -D, 0f, D)
  private val GRAD_Y = floatArrayOf(0f, D, 1f, D, 0f, -D, -1f, -D)

  fun buildCategoryMaps(
    engine: Engine,
    category: VisualizationInteriorDetail.Category,
    vertical: Boolean,
  ): MapPair {
    val size = when (category) {
      VisualizationInteriorDetail.Category.POLISHED_METAL -> 128
      else -> 256
    }
    val height = FloatArray(size * size)
    val rough = FloatArray(size * size)

    for (y in 0 until size) {
      for (x in 0 until size) {
        val u = (if (vertical) y else x).toFloat() / size
        val v = (if (vertical) x else y).toFloat() / size
        val idx = y * size + x
        when (category) {
          VisualizationInteriorDetail.Category.CARPET -> {
            val pile = perlinPeriodic(u * 72f, v * 72f, 72)
            val clump = perlinPeriodic(u * 16f, v * 16f, 16)
            val row = cos((v * 32f + clump * 0.35f) * 2f * PI.toFloat())
            height[idx] = pile * 0.60f + clump * 0.25f + (row + 1f) * 0.075f
            rough[idx] = 0.98f - 0.10f * pile
          }
          VisualizationInteriorDetail.Category.CONCRETE -> {
            val aggregate = perlinPeriodic(u * 48f, v * 48f, 48)
            val mottling = perlinPeriodic(u * 7f, v * 7f, 7)
            val pit = ((aggregate - 0.67f) * 5f).coerceIn(0f, 1f)
            height[idx] = 0.34f + 0.24f * mottling + 0.22f * aggregate - 0.48f * pit * pit
            rough[idx] = 0.76f + 0.15f * mottling + 0.09f * pit
          }
          VisualizationInteriorDetail.Category.FABRIC -> {
            // Dual-scale 2/2 twill linen weave + gentle ply ridges (anti-moiré at medium/far distance).
            val threads = 20f
            val phU = u * threads * 2f * PI.toFloat()
            val phV = v * threads * 2f * PI.toFloat()
            val iu = floor(u * threads).toInt()
            val iv = floor(v * threads).toInt()
            val twill = ((iu + iv) and 3) < 2
            val warp = 0.5f + 0.5f * cos(phU)
            val weft = 0.5f + 0.5f * cos(phV)
            val plyRidge = 0.5f + 0.5f * sin((u * 60f + v * 20f) * 2f * PI.toFloat()) * 0.10f
            val slub = perlinPeriodic(u * 20f, v * 20f, 20)
            val weave = if (twill) warp * 0.74f + weft * 0.26f else weft * 0.74f + warp * 0.26f
            height[idx] = weave * 0.74f + slub * 0.18f + plyRidge * 0.08f
            rough[idx] = (0.76f + 0.22f * (1f - weave) + 0.06f * (slub - 0.5f)).coerceIn(0.68f, 1.0f)
          }
          VisualizationInteriorDetail.Category.LEATHER -> {
            // 22x22 Voronoi pebble grain + secondary hide fold creases + pore texture.
            val cell = leatherCell(u * 22f, v * 22f, 22)
            val crease = perlinPeriodic(u * 8f, v * 8f, 8)
            val pores = perlinPeriodic(u * 48f, v * 48f, 48)
            height[idx] = cell * 0.72f + crease * 0.16f + pores * 0.12f
            rough[idx] = (0.62f + 0.36f * (1f - cell)).coerceIn(0.54f, 1.0f)
          }
          VisualizationInteriorDetail.Category.BRUSHED_METAL -> {
            // Mip-safe anisotropic brushed stainless micro-grooves (shimmer-free specular).
            val h1 = perlinPeriodic(u * 3f, v * 64f, 3, 64)
            val h2 = perlinPeriodic(u * 6f, v * 128f, 6, 128)
            val sheen = perlinPeriodic(u * 10f, v * 10f, 10)
            val streak = h1 * 0.58f + h2 * 0.32f + sheen * 0.10f
            height[idx] = streak
            rough[idx] = (0.72f + 0.26f * streak).coerceIn(0.64f, 1.0f)
          }
          VisualizationInteriorDetail.Category.POLISHED_METAL -> {
            val h1 = perlinPeriodic(u * 6f, v * 6f, 6)
            val h2 = perlinPeriodic(u * 24f, v * 24f, 24)
            val micro = h1 * 0.6f + h2 * 0.4f
            height[idx] = micro
            rough[idx] = (0.86f + 0.14f * micro).coerceIn(0.78f, 1.0f)
          }
          VisualizationInteriorDetail.Category.POWDER_COAT -> {
            val n1 = perlinPeriodic(u * 16f, v * 16f, 16)
            val n2 = perlinPeriodic(u * 48f, v * 48f, 48)
            val n3 = perlinPeriodic(u * 96f, v * 96f, 96)
            val p = n1 * 0.28f + n2 * 0.46f + n3 * 0.26f
            height[idx] = p
            rough[idx] = (0.74f + 0.24f * p).coerceIn(0.66f, 1.0f)
          }
          VisualizationInteriorDetail.Category.WOOD -> {
            // Elongated wood vessels, medullary rays, and fine cathedral grain (no artificial banding).
            val grainWarp = (perlinPeriodic(u * 3f, v * 6f, 3, 6) - 0.5f) * 0.32f
            val subtleCathedral = 0.5f + 0.5f * sin((u * 6f + grainWarp * 2.0f) * 2f * PI.toFloat())
            val vessels = perlinPeriodic(u * 12f, v * 96f, 12, 96)
            val pores = perlinPeriodic(u * 28f, v * 160f, 28, 160)
            height[idx] = vessels * 0.54f + pores * 0.30f + subtleCathedral * 0.16f
            rough[idx] = (0.64f + 0.32f * (1f - height[idx])).coerceIn(0.56f, 1.0f)
          }
          VisualizationInteriorDetail.Category.PLASTER -> {
            val n1 = perlinPeriodic(u * 6f, v * 6f, 6)
            val n2 = perlinPeriodic(u * 20f, v * 20f, 20)
            val n3 = perlinPeriodic(u * 56f, v * 56f, 56)
            val p = n1 * 0.40f + n2 * 0.36f + n3 * 0.24f
            height[idx] = p
            rough[idx] = (0.76f + 0.24f * p).coerceIn(0.70f, 1.0f)
          }
          VisualizationInteriorDetail.Category.STONE_TILE -> {
            val n1 = perlinPeriodic(u * 8f, v * 8f, 8)
            val n2 = perlinPeriodic(u * 32f, v * 32f, 32)
            val n3 = perlinPeriodic(u * 80f, v * 80f, 80)
            val s = n1 * 0.42f + n2 * 0.38f + n3 * 0.20f
            height[idx] = s
            rough[idx] = (0.64f + 0.32f * s).coerceIn(0.56f, 1.0f)
          }
        }
      }
    }

    val normBuf = ByteBuffer.allocateDirect(size * size * 4)
    val roughBuf = ByteBuffer.allocateDirect(size * size * 4)
    val strength = when (category) {
      VisualizationInteriorDetail.Category.CARPET -> 1.7f
      VisualizationInteriorDetail.Category.CONCRETE -> 2.1f
      VisualizationInteriorDetail.Category.FABRIC -> 1.7f
      VisualizationInteriorDetail.Category.LEATHER -> 1.6f
      VisualizationInteriorDetail.Category.WOOD -> 2.1f
      VisualizationInteriorDetail.Category.BRUSHED_METAL -> 1.8f
      VisualizationInteriorDetail.Category.POLISHED_METAL -> 0.8f
      VisualizationInteriorDetail.Category.POWDER_COAT -> 1.7f
      VisualizationInteriorDetail.Category.PLASTER -> 1.1f
      VisualizationInteriorDetail.Category.STONE_TILE -> 1.6f
    }

    val isMetalCategory = category == VisualizationInteriorDetail.Category.BRUSHED_METAL ||
      category == VisualizationInteriorDetail.Category.POLISHED_METAL
    val metallicByte: Byte = if (isMetalCategory) 255.toByte() else 0.toByte()
    for (y in 0 until size) {
      val ym = (y - 1 + size) % size
      val yp = (y + 1) % size
      for (x in 0 until size) {
        val xm = (x - 1 + size) % size
        val xp = (x + 1) % size
        val h = height[y * size + x]
        val dx = (height[y * size + xp] - height[y * size + xm]) * strength
        val dy = (height[yp * size + x] - height[ym * size + x]) * strength
        val nx = -dx
        val ny = -dy
        val nz = 1f
        val inv = 1f / sqrt(nx * nx + ny * ny + nz * nz)
        normBuf.put(((nx * inv * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte())
        normBuf.put(((ny * inv * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte())
        normBuf.put(((nz * inv * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte())
        normBuf.put(255.toByte())

        val rawR = rough[y * size + x].coerceIn(0f, 1f)
        // Keep ORM green multiplier gentle so matte plaster/concrete/fabric never become glossy
        // when multiplied by roughnessFactor.
        val minMult = when (category) {
          VisualizationInteriorDetail.Category.CARPET -> 0.90f
          VisualizationInteriorDetail.Category.PLASTER -> 0.88f
          VisualizationInteriorDetail.Category.CONCRETE,
          VisualizationInteriorDetail.Category.FABRIC -> 0.86f
          VisualizationInteriorDetail.Category.POWDER_COAT -> 0.84f
          VisualizationInteriorDetail.Category.STONE_TILE -> 0.80f
          VisualizationInteriorDetail.Category.WOOD,
          VisualizationInteriorDetail.Category.BRUSHED_METAL -> 0.78f
          VisualizationInteriorDetail.Category.LEATHER -> 0.76f
          VisualizationInteriorDetail.Category.POLISHED_METAL -> 0.86f
        }
        val mappedR = minMult + (1f - minMult) * rawR
        val rByte = (mappedR * 255f).toInt().coerceIn(190, 255).toByte()
        // glTF ORM: subtle cavity occlusion in red, gentle roughness in green, metallic mask in blue
        // (0 for dielectrics so non-metals can never turn metallic even if metallicFactor was omitted/1.0).
        val cavity = (0.78f + 0.22f * h).coerceIn(0f, 1f)
        roughBuf.put((cavity * 255f).toInt().toByte())
        roughBuf.put(rByte)
        roughBuf.put(metallicByte)
        roughBuf.put(255.toByte())
      }
    }
    normBuf.flip()
    roughBuf.flip()

    fun upload(buf: ByteBuffer): Texture {
      val tex = Texture.Builder()
        .width(size)
        .height(size)
        .levels(Integer.numberOfTrailingZeros(size) + 1)
        .sampler(Texture.Sampler.SAMPLER_2D)
        .format(Texture.InternalFormat.RGBA8)
        .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
        .build(engine)
      tex.setImage(engine, 0, Texture.PixelBufferDescriptor(buf, Texture.Format.RGBA, Texture.Type.UBYTE))
      tex.generateMipmaps(engine)
      return tex
    }

    return MapPair(upload(normBuf), upload(roughBuf))
  }

  private fun leatherCell(x: Float, y: Float, period: Int): Float {
    val ix = floor(x).toInt()
    val iy = floor(y).toInt()
    val fx = x - ix
    val fy = y - iy
    var minD2 = 9f
    var secD2 = 9f
    for (oy in -1..1) {
      for (ox in -1..1) {
        val cx = ((ix + ox) % period + period) % period
        val cy = ((iy + oy) % period + period) % period
        val px = ox + 0.18f + 0.64f * hash2(cx * 3 + 7, cy * 5 + 11)
        val py = oy + 0.18f + 0.64f * hash2(cx * 11 + 3, cy * 7 + 19)
        val dx = px - fx
        val dy = py - fy
        val d2 = dx * dx + dy * dy
        if (d2 < minD2) {
          secD2 = minD2
          minD2 = d2
        } else if (d2 < secD2) {
          secD2 = d2
        }
      }
    }
    val edge = (sqrt(secD2) - sqrt(minD2)).coerceIn(0f, 0.52f) / 0.52f
    return sqrt(edge)
  }

  private fun perlinPeriodic(x: Float, y: Float, periodX: Int, periodY: Int = periodX): Float {
    val x0 = floor(x).toInt()
    val y0 = floor(y).toInt()
    val fx = x - x0
    val fy = y - y0
    val u = fx * fx * fx * (fx * (fx * 6f - 15f) + 10f)
    val v = fy * fy * fy * (fy * (fy * 6f - 15f) + 10f)
    val ix0 = ((x0 % periodX) + periodX) % periodX
    val iy0 = ((y0 % periodY) + periodY) % periodY
    val ix1 = (ix0 + 1) % periodX
    val iy1 = (iy0 + 1) % periodY
    val n00 = gradDot(ix0, iy0, fx, fy)
    val n10 = gradDot(ix1, iy0, fx - 1f, fy)
    val n01 = gradDot(ix0, iy1, fx, fy - 1f)
    val n11 = gradDot(ix1, iy1, fx - 1f, fy - 1f)
    val nx0 = n00 + (n10 - n00) * u
    val nx1 = n01 + (n11 - n01) * u
    return (0.5f + 0.707f * (nx0 + (nx1 - nx0) * v)).coerceIn(0f, 1f)
  }

  private fun gradDot(ix: Int, iy: Int, dx: Float, dy: Float): Float {
    var h = ix * 374761393 + iy * 668265263
    h = (h xor (h ushr 13)) * 1274126177
    val dir = (h xor (h ushr 16)) and 7
    return GRAD_X[dir] * dx + GRAD_Y[dir] * dy
  }

  private fun hash2(x: Int, y: Int): Float {
    var h = x * 374761393 + y * 668265263
    h = (h xor (h ushr 13)) * 1274126177
    h = h xor (h ushr 16)
    return (h and 0x7FFFFFFF).toFloat() / 0x7FFFFFFF.toFloat()
  }
}
