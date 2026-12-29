package com.example.viewer_flutter.renderer.lighting

import android.util.Log
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.google.android.filament.Engine
import com.google.android.filament.Texture
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Generates an architectural prefiltered HDR interior cubemap oriented to the
 * room's detected window wall so metallic appliances, chrome kettles, glass,
 * and glossy floors reflect warm indoor walls, ceiling fixtures, and bright
 * daylight windows instead of an outdoor blue sky.
 */
internal object VisualizationInteriorIbl {
  fun build(
    engine: Engine,
    windowYaw: Double,
    floorRgb: FloatArray? = null,
    wallRgb: FloatArray? = null,
    backdrop: String = "garden",
    portals: List<WindowPortal> = emptyList(),
    preset: String = "daylight",
  ): Texture {
    val size = 64
    val levels = 7 // 64 -> 32 -> 16 -> 8 -> 4 -> 2 -> 1
    val winX = cos(windowYaw).toFloat()
    val winZ = sin(windowYaw).toFloat()
    val sideX = -winZ
    val sideZ = winX
    val flR = floorRgb?.getOrNull(0)?.coerceIn(0.22f, 0.82f) ?: 0.54f
    val flG = floorRgb?.getOrNull(1)?.coerceIn(0.20f, 0.80f) ?: 0.49f
    val flB = floorRgb?.getOrNull(2)?.coerceIn(0.16f, 0.78f) ?: 0.42f
    val wlR = wallRgb?.getOrNull(0)?.coerceIn(0.32f, 0.88f) ?: 0.74f
    val wlG = wallRgb?.getOrNull(1)?.coerceIn(0.32f, 0.88f) ?: 0.73f
    val wlB = wallRgb?.getOrNull(2)?.coerceIn(0.30f, 0.88f) ?: 0.71f
    val wallPortals = portals.filter { !it.isSkylight }
    val hasSkylight = portals.any { it.isSkylight }
    val (bdR, bdG, bdB) = when (backdrop) {
      "city" -> Triple(0.95f, 0.98f, 1.03f)
      "mountain" -> Triple(0.92f, 0.98f, 1.06f)
      "highrise" -> Triple(1.00f, 1.02f, 1.06f)
      "overcast" -> Triple(1.00f, 1.01f, 1.03f)
      else -> Triple(0.98f, 0.99f, 1.02f)
    }

    val linearRgb = FloatArray(6 * size * size * 3)
    var outIdx = 0
    for (face in 0 until 6) {
      for (py in 0 until size) {
        val v = ((py + 0.5f) / size) * 2f - 1f
        for (px in 0 until size) {
          val u = ((px + 0.5f) / size) * 2f - 1f
          val dx: Float
          val dy: Float
          val dz: Float
          when (face) {
            0 -> { dx = 1f; dy = -v; dz = -u }
            1 -> { dx = -1f; dy = -v; dz = u }
            2 -> { dx = u; dy = 1f; dz = v }
            3 -> { dx = u; dy = -1f; dz = -v }
            4 -> { dx = u; dy = -v; dz = 1f }
            else -> { dx = -u; dy = -v; dz = -1f }
          }
          val invLen = 1f / sqrt(dx * dx + dy * dy + dz * dz)
          val x = dx * invLen
          val y = dy * invLen
          val z = dz * invLen

          val wDot = x * winX + z * winZ
          val sDot = x * sideX + z * sideZ

          var r: Float
          var g: Float
          var b: Float
          // High-contrast architectural reflection cubemap: calm walls and rich dark floors
          // keep stone, brass, wood, and charcoal furniture crisp while luminous HDR windows reflect cleanly.
          when {
            y > 0.25f -> {
              val t = ((y - 0.25f) / 0.75f).coerceIn(0f, 1f)
              r = 0.78f + t * 0.22f
              g = 0.79f + t * 0.23f
              b = 0.82f + t * 0.24f
            }
            y < -0.18f -> {
              val t = ((-0.18f - y) / 0.82f).coerceIn(0f, 1f)
              r = flR * 0.42f * (1.0f - t * 0.24f)
              g = flG * 0.42f * (1.0f - t * 0.24f)
              b = flB * 0.42f * (1.0f - t * 0.24f)
            }
            else -> {
              val sideVar = 0.90f + 0.10f * cos(sDot * 4f)
              val backBoost = 0.45f + 0.55f * ((wDot + 1f) * 0.5f)
              val shade = (0.34f + 0.26f * backBoost) * sideVar
              r = shade * (0.55f + 0.45f * wlR)
              g = shade * (0.55f + 0.45f * wlG)
              b = shade * (0.55f + 0.45f * wlB)
            }
          }

          if (wallPortals.isNotEmpty()) {
            for (p in wallPortals) {
              // Outward direction toward the sky is -inwardNormal.
              val outX = -p.inwardNormal[0]
              val outZ = -p.inwardNormal[2]
              val pDot = x * outX + z * outZ
              val pRight = x * p.tangentRight[0] + z * p.tangentRight[2]
              val halfWidthCos = (p.width / 8.0f).coerceIn(0.26f, 0.58f)
              val thresholdDot = (0.76f - (p.width / 22.0f)).coerceIn(0.52f, 0.76f)
              val topY = (0.40f + p.height * 0.08f).coerceIn(0.46f, 0.70f)
              if (pDot > thresholdDot && y in -0.18f..topY && abs(pRight) < halfWidthCos) {
                val horizFade = ((pDot - thresholdDot) / 0.22f).coerceIn(0f, 1f)
                val vertEdge = if (y < 0f) ((y + 0.18f) / 0.12f).coerceIn(0f, 1f) else ((topY - y) / 0.12f).coerceIn(0f, 1f)
                val mullion = if (abs(pRight) < 0.025f) 0.32f else 1f
                val glow = horizFade * vertEdge * mullion
                val skyGrad = ((y + 0.18f) / (topY + 0.18f)).coerceIn(0f, 1f)
                val visGain = 0.58f + 0.42f * p.skyVisibility
                r += glow * (4.4f + 0.90f * skyGrad) * visGain * bdR
                g += glow * (4.5f + 0.95f * skyGrad) * visGain * bdG
                b += glow * (4.7f + 1.05f * skyGrad) * visGain * bdB
              }
            }
          } else if (wDot > 0.45f && y in -0.18f..0.64f && abs(sDot) < 0.78f) {
            val horizFade = ((wDot - 0.45f) / 0.25f).coerceIn(0f, 1f)
            val vertEdge = if (y < 0f) ((y + 0.18f) / 0.12f).coerceIn(0f, 1f) else ((0.64f - y) / 0.12f).coerceIn(0f, 1f)
            val mullion = if (abs(sDot) < 0.035f || abs(abs(sDot) - 0.42f) < 0.03f) 0.30f else 1f
            val glow = horizFade * vertEdge * mullion
            val skyGrad = ((y + 0.18f) / 0.82f).coerceIn(0f, 1f)
            r += glow * (4.2f + 0.90f * skyGrad) * bdR
            g += glow * (4.3f + 0.95f * skyGrad) * bdG
            b += glow * (4.5f + 1.05f * skyGrad) * bdB
          }

          if (hasSkylight && y > 0.72f) {
            val skyPatch = ((y - 0.72f) / 0.18f).coerceIn(0f, 1f)
            r += skyPatch * 3.8f * bdR
            g += skyPatch * 3.9f * bdG
            b += skyPatch * 4.1f * bdB
          }

          if ((preset == "evening" || preset == "night") && y > 0.65f) {
            val spotA = (1f - (abs(sDot - 0.28f) * 4.2f)).coerceIn(0f, 1f) * (1f - (abs(wDot) * 3.5f)).coerceIn(0f, 1f)
            val spotB = (1f - (abs(sDot + 0.28f) * 4.2f)).coerceIn(0f, 1f) * (1f - (abs(wDot) * 3.5f)).coerceIn(0f, 1f)
            val warm = spotA + spotB
            r += warm * 1.4f
            g += warm * 1.25f
            b += warm * 1.05f
          }

          linearRgb[outIdx++] = r
          linearRgb[outIdx++] = g
          linearRgb[outIdx++] = b
        }
      }
    }

    // Primary path: native Filament HDR prefiltered cubemap matching daylight_ibl.ktx (R11F_G11F_B10F + UINT_10F_11F_11F_REV).
    val packedFaceBytes = size * size * 4
    val packedBuf = ByteBuffer.allocateDirect(6 * packedFaceBytes).order(ByteOrder.nativeOrder())
    for (i in linearRgb.indices step 3) {
      packedBuf.putInt(packR11G11B10F(linearRgb[i], linearRgb[i + 1], linearRgb[i + 2]))
    }
    packedBuf.flip()

    val r11Result = runCatching {
      val tex = Texture.Builder()
        .width(size)
        .height(size)
        .levels(levels)
        .sampler(Texture.Sampler.SAMPLER_CUBEMAP)
        .format(Texture.InternalFormat.R11F_G11F_B10F)
        .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
        .build(engine)
      tex.generatePrefilterMipmap(
        engine,
        Texture.PixelBufferDescriptor(packedBuf, Texture.Format.RGB, Texture.Type.UINT_10F_11F_11F_REV),
        IntArray(6) { it * packedFaceBytes },
        Texture.PrefilterOptions().apply { sampleCount = 16; mirror = false },
      )
      tex
    }.onFailure {
      Log.w("LumenSample", "R11F_G11F_B10F prefilter fallback: ${it.message}")
    }.getOrNull()
    if (r11Result != null) return r11Result

    // Universal fallback: upload box-downsampled 7 mip levels directly into RGBA8 cubemap without generatePrefilterMipmap.
    val tex = Texture.Builder()
      .width(size)
      .height(size)
      .levels(levels)
      .sampler(Texture.Sampler.SAMPLER_CUBEMAP)
      .format(Texture.InternalFormat.RGBA8)
      .usage(Texture.Usage.DEFAULT)
      .build(engine)
    var curSize = size
    var curFaces = linearRgb
    for (lvl in 0 until levels) {
      val faceBytes = curSize * curSize * 4
      val lvlBuf = ByteBuffer.allocateDirect(6 * faceBytes).order(ByteOrder.nativeOrder())
      for (i in curFaces.indices step 3) {
        for (c in 0..2) {
          val v = curFaces[i + c]
          val mapped = (v / (1f + v * 0.28f)).coerceIn(0f, 1f)
          lvlBuf.put((mapped * 255f).toInt().toByte())
        }
        lvlBuf.put(255.toByte())
      }
      lvlBuf.flip()
      tex.setImage(
        engine,
        lvl,
        Texture.PixelBufferDescriptor(lvlBuf, Texture.Format.RGBA, Texture.Type.UBYTE),
        IntArray(6) { it * faceBytes },
      )
      if (curSize > 1) {
        val nextSize = curSize / 2
        val nextFaces = FloatArray(6 * nextSize * nextSize * 3)
        for (f in 0 until 6) {
          val srcBase = f * curSize * curSize * 3
          val dstBase = f * nextSize * nextSize * 3
          for (y in 0 until nextSize) {
            for (x in 0 until nextSize) {
              val s00 = srcBase + ((y * 2) * curSize + (x * 2)) * 3
              val s10 = srcBase + ((y * 2) * curSize + (x * 2 + 1)) * 3
              val s01 = srcBase + ((y * 2 + 1) * curSize + (x * 2)) * 3
              val s11 = srcBase + ((y * 2 + 1) * curSize + (x * 2 + 1)) * 3
              val d = dstBase + (y * nextSize + x) * 3
              for (c in 0..2) {
                nextFaces[d + c] = (curFaces[s00 + c] + curFaces[s10 + c] + curFaces[s01 + c] + curFaces[s11 + c]) * 0.25f
              }
            }
          }
        }
        curFaces = nextFaces
        curSize = nextSize
      }
    }
    return tex
  }

  private fun packR11G11B10F(r: Float, g: Float, b: Float): Int {
    val r11 = (floatToHalfBits(r.coerceIn(0f, 65000f)) ushr 4) and 0x7FF
    val g11 = (floatToHalfBits(g.coerceIn(0f, 65000f)) ushr 4) and 0x7FF
    val b10 = (floatToHalfBits(b.coerceIn(0f, 65000f)) ushr 5) and 0x3FF
    return r11 or (g11 shl 11) or (b10 shl 22)
  }

  private fun floatToHalfBits(value: Float): Int {
    val bits = java.lang.Float.floatToRawIntBits(value)
    var mantissa = bits and 0x007FFFFF
    val exp = ((bits ushr 23) and 0xFF) - 127 + 15
    if (exp <= 0) {
      if (exp < -10) return 0
      mantissa = (mantissa or 0x00800000) shr (1 - exp)
      return (mantissa shr 13) and 0x7FFF
    }
    if (exp >= 31) return 0x7BFF
    return ((exp shl 10) or (mantissa shr 13)) and 0x7FFF
  }
}
