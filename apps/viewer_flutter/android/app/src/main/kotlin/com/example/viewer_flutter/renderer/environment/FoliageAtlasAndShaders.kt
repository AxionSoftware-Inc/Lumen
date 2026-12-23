package com.example.viewer_flutter.renderer.environment

/**
 * Holds pure opaque GPU foliage shaders driven by the unified WindController
 * and rich 4-season botanical color grading (Spring blossoms, Summer emerald,
 * multi-hue Autumn forest with evergreen conifers, Winter frost-dusted branches).
 */
internal object FoliageAtlasAndShaders {
  // Subtle height-weighted bend on trunks & upper branches so canopy and wood move as one tree.
  const val BARK_VERTEX_SHADER = """
    void materialVertex(inout MaterialVertexInputs material) {
      float strength = materialParams.windParams.z;
      if (strength > 0.004) {
        // Use local model height above root so trunks stay pinned at y=0 at any camera height.
        float h = max(0.0, getPosition().y);
        float bend = clamp(h * 0.14, 0.0, 1.0);
        bend = bend * bend;
        if (bend > 0.002) {
          highp float3 wp = material.worldPosition.xyz;
          highp float2 dir = materialParams.windParams.xy;
          highp float phase = materialParams.windParams.w;
          float gustWave = sin(dot(wp.xz, dir) * 0.14 - phase * 1.15) * 0.62
                         + sin(dot(wp.xz, float2(-dir.y, dir.x)) * 0.09 - phase * 0.63) * 0.38;
          float lean = (0.34 + 0.66 * gustWave) * strength * 0.18 * bend;
          material.worldPosition.x += dir.x * lean;
          material.worldPosition.z += dir.y * lean;
        }
      }
    }
  """

  const val BARK_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      float4 c = getColor();
      highp float2 uv = getUV0();
      float furrow = 0.84 + 0.16 * sin(uv.x * 44.0 + sin(uv.y * 12.0));
      float3 bark = c.rgb * furrow;
      float frost = materialParams.barkSeason.x;
      if (frost > 0.01) {
        float up = smoothstep(0.32, 0.88, getWorldGeometricNormalVector().y);
        bark = mix(bark, float3(0.76, 0.82, 0.90), up * frost * 0.85);
      }
      material.baseColor = float4(bark, 1.0);
      material.roughness = mix(0.90, 0.72, frost * 0.5);
      material.metallic = 0.0;
      material.reflectance = 0.18;
    }
  """

  // Cohesive downwind lean + sweeping gust waves + delicate tip flutter for 3D leaves and grass.
  const val LEAF_VERTEX_SHADER = """
    void materialVertex(inout MaterialVertexInputs material) {
      float strength = materialParams.windParams.z;
      float w = material.color.a * materialParams.windScale;
      if (strength > 0.004 && w > 0.001) {
        highp float3 wp = material.worldPosition.xyz;
        highp float2 dir = materialParams.windParams.xy;
        highp float2 perp = float2(-dir.y, dir.x);
        highp float phase = materialParams.windParams.w;
        float h = max(0.0, getPosition().y);
        float branchBend = clamp(h * 0.14, 0.0, 1.0);
        branchBend = branchBend * branchBend;
        // Rolling spatial gust matches BARK_VERTEX_SHADER so leaves stay locked to moving branches.
        float gustWave = sin(dot(wp.xz, dir) * 0.14 - phase * 1.15) * 0.62
                       + sin(dot(wp.xz, perp) * 0.09 - phase * 0.63) * 0.38;
        float branchLean = (0.34 + 0.66 * gustWave) * strength * 0.18 * branchBend;
        float flutter = sin(wp.x * 1.9 + wp.y * 1.4 + wp.z * 1.7 + phase * 3.1) * 0.55
                      + sin(wp.x * 3.3 - wp.z * 2.7 + phase * 4.7) * 0.45;
        float leafMove = ((0.22 + 0.78 * gustWave) * 0.11 + flutter * 0.042) * w * strength;
        material.worldPosition.x += dir.x * (branchLean + leafMove) + perp.x * flutter * 0.028 * w * strength;
        material.worldPosition.z += dir.y * (branchLean + leafMove) + perp.y * flutter * 0.028 * w * strength;
        material.worldPosition.y -= abs(leafMove) * 0.12 * w;
      }
    }
  """

  // Opaque vertex-colored 3D leaves and grass blades with per-tree 4-season botanical palettes.
  // seasonState = (seasonId: 0=summer, 1=spring, 2=autumn, 3=winter, frost: 0..1, 0, 0)
  const val LEAF_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      float4 c = getColor();
      highp float3 wp = getUserWorldPosition();
      float treeSeed = fract(sin(dot(floor(wp.xz * 0.19), float2(12.9898, 78.233))) * 43758.5453);
      float luma = dot(c.rgb, float3(0.30, 0.59, 0.11));
      // Broadleaf oaks carry warmer low blue/green ratio (~0.18); pines/cypresses are higher (~0.30).
      float isConifer = smoothstep(0.20, 0.29, c.b / max(c.g, 0.001));
      float seasonId = materialParams.seasonState.x;
      float frost = materialParams.seasonState.y;

      float3 base = c.rgb * materialParams.seasonTint;
      if (seasonId > 0.5 && seasonId < 1.5) {
        // Spring: vivid young emerald + subtle pink-cream blossoms on ~22% of broadleaf trees.
        float3 freshGreen = float3(0.115, 0.285, 0.055) * (0.65 + 1.85 * luma);
        float3 blossom = float3(0.46, 0.28, 0.31) * (0.72 + 1.45 * luma);
        float isBlossom = (1.0 - isConifer) * smoothstep(0.76, 0.84, treeSeed);
        base = mix(mix(freshGreen, blossom, isBlossom), base * float3(0.95, 1.12, 0.92), isConifer);
      } else if (seasonId > 1.5 && seasonId < 2.5) {
        // Autumn: rich multi-hue maple gold, burnt orange, crimson-russet; evergreens stay dark pine.
        float3 gold = float3(0.42, 0.26, 0.032);
        float3 orange = float3(0.38, 0.135, 0.022);
        float3 crimson = float3(0.28, 0.058, 0.022);
        float3 warmOlive = float3(0.20, 0.19, 0.048);
        float3 autumnHue = treeSeed < 0.34
          ? mix(gold, orange, treeSeed / 0.34)
          : (treeSeed < 0.68
              ? mix(orange, crimson, (treeSeed - 0.34) / 0.34)
              : mix(crimson, warmOlive, (treeSeed - 0.68) / 0.32));
        float3 autumnLeaf = autumnHue * (0.58 + 2.35 * luma);
        base = mix(autumnLeaf, c.rgb * float3(0.84, 0.92, 0.86), isConifer * 0.88);
      } else if (seasonId > 2.5) {
        // Winter: frosted cool evergreens & silver-toned foliage with top-facing snow dusting.
        float3 coolEver = c.rgb * float3(0.72, 0.86, 0.95);
        float3 mutedLeaf = float3(0.19, 0.20, 0.21) * (0.65 + 1.85 * luma);
        base = mix(mutedLeaf, coolEver, isConifer);
      }

      if (frost > 0.01) {
        float up = smoothstep(0.18, 0.84, getWorldGeometricNormalVector().y);
        base = mix(base, float3(0.78, 0.84, 0.92), up * frost * 0.82);
      }

      material.baseColor = float4(base, 1.0);
      material.roughness = mix(0.64, 0.78, frost * 0.6);
      material.metallic = 0.0;
      material.reflectance = mix(0.22, 0.30, frost * 0.5);
    }
  """
}
