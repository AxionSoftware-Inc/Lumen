package com.example.viewer_flutter.renderer.environment

import com.google.android.filament.Engine
import com.google.android.filament.Texture
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * Generates the procedural 512x512 4-quadrant botanical cutout atlas (oak/pine
 * sprays and cypress/oak tree impostor silhouettes) and holds the bark/leaf
 * Filament shader sources.
 */
internal object FoliageAtlasAndShaders {
  fun buildFoliageAtlas(engine: Engine): Texture {
    val size = 512
    val half = size / 2
    val pixels = ByteBuffer.allocateDirect(size * size * 4)

    fun hash(x: Int, y: Int, seed: Int): Float {
      var k = x * 374761393 + y * 668265263 + seed * 69069
      k = (k xor (k ushr 13)) * 1274126177
      return ((k xor (k ushr 16)) and 0xffff) / 65535f
    }

    fun smoothNoise(u: Float, v: Float, freq: Float, seed: Int): Float {
      val fx = u * freq
      val fy = v * freq
      val ix = kotlin.math.floor(fx).toInt()
      val iy = kotlin.math.floor(fy).toInt()
      val tx = fx - ix
      val ty = fy - iy
      val sx = tx * tx * (3f - 2f * tx)
      val sy = ty * ty * (3f - 2f * ty)
      val a = hash(ix, iy, seed)
      val b = hash(ix + 1, iy, seed)
      val c = hash(ix, iy + 1, seed)
      val d = hash(ix + 1, iy + 1, seed)
      return (a + (b - a) * sx) + ((c - a) + (a - b - c + d) * sx) * sy
    }

    // Rasterize each pointed leaf only inside its own small bounding box.
    val canopy = FloatArray(half * half)
    val leafRng = Random(4041)
    repeat(440) {
      val angle = leafRng.nextFloat() * 6.283f
      val radius = sqrt(leafRng.nextFloat()) * half * (.36f + .045f * sin(angle * 7f))
      val cx = half * .5f + cos(angle) * radius
      val cy = half * .5f + sin(angle) * radius
      val turn = angle + (leafRng.nextFloat() - .5f) * 2.6f
      val dx = cos(turn)
      val dy = sin(turn)
      val length = half * (.029f + .029f * leafRng.nextFloat())
      val shade = .52f + .42f * leafRng.nextFloat()
      val y0 = (cy - length).toInt().coerceIn(0, half - 1)
      val y1 = (cy + length).toInt().coerceIn(0, half - 1)
      val x0 = (cx - length).toInt().coerceIn(0, half - 1)
      val x1 = (cx + length).toInt().coerceIn(0, half - 1)
      for (y in y0..y1) {
        for (x in x0..x1) {
          val along = ((x - cx) * dx + (y - cy) * dy) / length
          val across = ((y - cy) * dx - (x - cx) * dy) / length
          if (abs(across) < .49f * (1f - along * along)) {
            val vein = if (abs(across) < .045f) .13f else 0f
            canopy[y * half + x] = shade + across * .32f + vein
          }
        }
      }
    }

    for (py in 0 until size) {
      val qy = if (py < half) 0 else 1
      val lv = (py % half + 0.5f) / half
      for (px in 0 until size) {
        val qx = if (px < half) 0 else 1
        val lu = (px % half + 0.5f) / half

        var alpha = 0f
        var lum = 1f
        var barkMix = 0f

        when {
          // Quadrant (0,0): Broadleaf Oak leaf-cluster
          qx == 0 && qy == 0 -> {
            val value = canopy[py * half + px]
            alpha = if (value > 0f) 1f else 0f
            lum = if (value > 0f) value else .68f
          }
          // Quadrant (1,0): Pine bough / grass blades
          qx == 1 && qy == 0 -> {
            val cx = abs(lu - 0.5f)
            val coneWidth = 0.06f + lv * 0.42f
            val edgeNoise = (hash(px / 2, py / 2, 17) - 0.5f) * 0.14f
            val needle = sin((lu * 24f + lv * 14f) * PI.toFloat()) * 0.5f + 0.5f
            val inCone = cx < (coneWidth + edgeNoise) && lv > 0.06f && lv < 0.96f
            alpha = if (inCone && (cx < coneWidth * 0.65f || needle > 0.32f)) 1f else 0f
            lum = (0.72f + 0.35f * (1f - lv * 0.5f)) * (0.85f + 0.25f * needle)
          }
          // Quadrant (0,1): Full Cypress / Conifer Tree Impostor (with trunk)
          qx == 0 && qy == 1 -> {
            val cx = abs(lu - 0.5f)
            if (lv > 0.82f && cx < 0.055f) {
              alpha = 1f; lum = 0.55f; barkMix = 1f
            } else if (lv in 0.06f..0.86f) {
              val t = (lv - 0.06f) / 0.80f
              val profile = sin(t * PI.toFloat()).coerceAtLeast(0f) * (0.28f + 0.16f * t)
              val jag = (smoothNoise(lu, lv, 18f, 31) - 0.5f) * 0.08f
              alpha = if (cx < profile + jag) 1f else 0f
              lum = (0.70f + 0.38f * (1f - t * 0.6f)) * (0.88f + 0.22f * smoothNoise(lu, lv, 26f, 41))
            }
          }
          // Quadrant (1,1): Full Broadleaf Oak Tree Impostor (with trunk + rounded leafy crown)
          else -> {
            val cx = abs(lu - 0.5f)
            if (lv > 0.66f && cx < 0.048f) {
              alpha = 1f; lum = 0.52f; barkMix = 1f
            } else {
              val dx = (lu - 0.5f) / 0.42f
              val dy = (lv - 0.39f) / 0.34f
              val dist = sqrt(dx * dx + dy * dy)
              val lobe = 0.14f * sin(atan2Approx(dy, dx) * 5f + 0.6f) + (smoothNoise(lu, lv, 14f, 53) - 0.5f) * 0.14f
              if (dist < 0.92f + lobe) {
                alpha = 1f
                lum = (0.68f + 0.42f * (1f - lv * 0.7f)) * (0.84f + 0.26f * smoothNoise(lu, lv, 24f, 67))
              }
            }
          }
        }

        // Smooth organic crown pockets & shade (no blocky integer-cell pixel cutouts).
        if (qy == 1 && barkMix == 0f && alpha > 0f) {
          val pocket = smoothNoise(lu, lv, 9f, 85)
          val spray = smoothNoise(lu, lv, 24f, 88)
          if (pocket * .48f + spray * .52f < .22f) alpha = 0f
          lum *= (.52f + .30f * pocket + .22f * spray) * (1.12f - .44f * lv)
        }
        val r = ((if (barkMix > 0.5f) 0.46f else 1.0f) * lum).coerceIn(0f, 1f)
        val g = ((if (barkMix > 0.5f) 0.30f else 1.0f) * lum).coerceIn(0f, 1f)
        val b = ((if (barkMix > 0.5f) 0.18f else 1.0f) * lum).coerceIn(0f, 1f)
        pixels.put((r * 255f).toInt().toByte())
        pixels.put((g * 255f).toInt().toByte())
        pixels.put((b * 255f).toInt().toByte())
        pixels.put((alpha * 255f).toInt().toByte())
      }
    }
    pixels.flip()

    return Texture.Builder()
      .width(size).height(size)
      .levels(10)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .format(Texture.InternalFormat.RGBA8)
      .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
      .build(engine)
      .also {
        it.setImage(engine, 0, Texture.PixelBufferDescriptor(pixels, Texture.Format.RGBA, Texture.Type.UBYTE))
        it.generateMipmaps(engine)
      }
  }

  private fun atan2Approx(y: Float, x: Float): Float = atan2(y.toDouble(), x.toDouble()).toFloat()

  const val BARK_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      float4 c = getColor();
      highp float2 uv = getUV0();
      float furrow = 0.84 + 0.16 * sin(uv.x * 44.0 + sin(uv.y * 12.0));
      material.baseColor = float4(c.rgb * furrow, 1.0);
      material.roughness = 0.92;
      material.metallic = 0.0;
      material.reflectance = 0.18;
    }
  """

  // Pure GPU vertex wind sway (roots/trunks stay pinned via windWeight == 0 in color.a).
  // Period 64s with integer wave multiples guarantees mathematically seamless looping.
  const val LEAF_VERTEX_SHADER = """
    void materialVertex(inout MaterialVertexInputs material) {
      float w = material.color.a * materialParams.windScale;
      if (w > 0.001) {
        highp float3 wp = material.worldPosition.xyz;
        highp float t = getUserTimeMod(64.0) * 1.9634954;
        float gust = sin(wp.x * 0.23 + wp.z * 0.19 + t * 0.5) * 0.65
                   + sin(wp.x * 0.61 - wp.z * 0.47 + t * 1.0) * 0.35;
        float flutter = sin(wp.x * 2.1 + wp.y * 1.3 + wp.z * 1.7 + t * 2.0) * 0.24;
        float disp = (gust + flutter) * 0.085 * w;
        material.worldPosition.x += disp;
        material.worldPosition.z += disp * 0.68;
      }
    }
  """

  const val LEAF_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      highp float2 uv = getUV0();
      float4 c = getColor();
      if (uv.x == 0.0 && uv.y == 0.0) {
        material.baseColor = float4(c.rgb * materialParams.seasonTint, 1.0);
        material.roughness = 0.68;
        material.reflectance = 0.23;
        return;
      }
      // Subtle internal foliage shimmer synced with vertex sway.
      highp float3 wp = getUserWorldPosition();
      highp float t = getUserTimeMod(64.0) * 1.9634954;
      float sway = sin(wp.x * 0.18 + wp.z * 0.14 + t * 0.5) * 0.0025 * c.a * materialParams.windScale;
      float4 tex = texture(materialParams_atlas, uv + float2(sway, 0.0));
      // Soft translucent sunlit foliage warmth + seasonal palette tint.
      float3 tinted = tex.rgb * c.rgb * materialParams.seasonTint * float3(0.91, 0.73, 0.88);
      // Distant cards share baked canopy shading across both faces, including at grazing angles.
      float light = materialParams.canopyLight;
      material.baseColor = float4(tinted * (light >= 0.0 ? 0.035 : 0.82), tex.a);
      material.emissive = float4(tinted * max(light, 0.0), 0.0);
      material.roughness = 0.92;
      material.metallic = 0.0;
      material.reflectance = 0.0;
    }
  """
}
