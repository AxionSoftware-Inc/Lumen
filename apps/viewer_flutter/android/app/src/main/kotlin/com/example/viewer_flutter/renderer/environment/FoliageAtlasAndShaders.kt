package com.example.viewer_flutter.renderer.environment

/**
 * Pure opaque GPU foliage shaders driven by the unified WindController and
 * true world-anchored elastic tree bending (camera movement never scrubs wind phases).
 *
 * `windExtra.x` carries the ground height for the shared leaf/clump path. The tree root is
 * already returned in world coordinates by `getWorldFromModelMatrix()`; keeping it camera
 * independent prevents a camera move from changing the wind phase or stopping the sway.
 */
internal object FoliageAtlasAndShaders {
  const val BARK_VERTEX_SHADER = """
    void materialVertex(inout MaterialVertexInputs material) {
      float strength = materialParams.windParams.z;
      if (strength > 0.004) {
        highp float3 origin = (getWorldFromModelMatrix() * float4(0.0, 0.0, 0.0, 1.0)).xyz;
        highp float2 rootXZ = origin.xz;
        float h = max(0.0, getPosition().y);
        float bend = pow(clamp(h * 0.17, 0.0, 1.0), 1.65);
        if (bend > 0.002) {
          float treeSeed = fract(sin(dot(floor(rootXZ * 0.5 + 0.5), float2(12.9898, 78.233))) * 43758.5453);
          float freq = 0.84 + treeSeed * 0.34;
          highp float2 dir = materialParams.windParams.xy;
          highp float2 perp = float2(-dir.y, dir.x);
          highp float phase = materialParams.windParams.w * freq + treeSeed * 6.28318;
          // Rolling air-mass gust wave sweeping across the landscape + smooth natural back-sway.
          float gust = sin(dot(rootXZ, dir) * 0.075 - phase * 0.78) * 0.62
                     + sin(dot(rootXZ, perp) * 0.055 - phase * 0.44 + 1.4) * 0.38;
          float treeMicroGust = sin(dot(rootXZ, float2(1.31, -0.87)) + phase * 2.15 + treeSeed * 6.28318) * 0.10;
          gust = clamp(gust + treeMicroGust, -1.0, 1.0);
          // Deliberately visible at the default breeze setting: a tree should not look frozen
          // on a tablet, while the low-frequency wave keeps the motion broad and natural.
          float windWave = clamp(0.58 + 0.42 * gust, 0.18, 1.0);
          float sway = windWave * strength * 0.62 * bend;
          float cross = sin(phase * 0.92 + treeSeed * 4.1) * strength * 0.16 * bend;
          material.worldPosition.x += dir.x * sway + perp.x * cross;
          material.worldPosition.z += dir.y * sway + perp.y * cross;
          material.worldPosition.y -= (sway * sway) * 0.26;
        }
      }
    }
  """

  const val BARK_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      float4 c = getColor();
      highp float2 uv = getUV0();
      highp float3 wp = getUserWorldPosition();
      float isBirch = smoothstep(0.38, 0.56, c.r);
      float furrow = 0.84 + 0.16 * sin(uv.x * 44.0 + sin(uv.y * 12.0));
      float lenticel = smoothstep(0.64, 0.92, sin(wp.y * 22.0 + sin(uv.x * 9.0) * 1.4)) * 0.45
                     + smoothstep(0.76, 0.97, sin(wp.y * 54.0 + uv.x * 14.0)) * 0.30;
      float3 birchBark = mix(c.rgb * (0.93 + 0.07 * sin(wp.y * 13.0)), float3(0.14, 0.12, 0.10), lenticel);
      float3 bark = mix(c.rgb * furrow, birchBark, isBirch);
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

  // Cohesive elastic branch & canopy sway locked to exact BARK cantilever + gentle bough bounce.
  // Low spatial frequency on local coordinates keeps every 3D leaf rosette crisp without rubber distortion.
  const val LEAF_VERTEX_SHADER = """
    void materialVertex(inout MaterialVertexInputs material) {
      float strength = materialParams.windParams.z;
      float w = material.color.a * materialParams.windScale;
      if (strength > 0.004 && w > 0.001) {
        highp float3 origin = (getWorldFromModelMatrix() * float4(0.0, 0.0, 0.0, 1.0)).xyz;
        highp float2 rootXZ = origin.xz;
        highp float3 lp = getPosition().xyz;
        // Tree prototypes sit in local y>=0; batched grass clumps sit at world groundY (`w <= 0.45`).
        float h = max(0.0, w < 0.49 ? (lp.y - materialParams.windExtra.x) : lp.y);
        float treeSeed = fract(sin(dot(floor(rootXZ * 0.5 + 0.5), float2(12.9898, 78.233))) * 43758.5453);
        float freq = 0.84 + treeSeed * 0.34;
        highp float2 dir = materialParams.windParams.xy;
        highp float2 perp = float2(-dir.y, dir.x);
        highp float phase = materialParams.windParams.w * freq + treeSeed * 6.28318;

        // 1. Exact shared trunk cantilever bend so leaves stay seamlessly attached to wood branches.
        float bend = pow(clamp(h * 0.17, 0.0, 1.0), 1.65);
        float gust = sin(dot(rootXZ, dir) * 0.075 - phase * 0.78) * 0.62
                   + sin(dot(rootXZ, perp) * 0.055 - phase * 0.44 + 1.4) * 0.38;
        float treeMicroGust = sin(dot(rootXZ, float2(1.31, -0.87)) + phase * 2.15 + treeSeed * 6.28318) * 0.10;
        gust = clamp(gust + treeMicroGust, -1.0, 1.0);
        float windWave = clamp(0.58 + 0.42 * gust, 0.18, 1.0);
        float trunkSway = windWave * strength * 0.62 * bend;
        float trunkCross = sin(phase * 0.92 + treeSeed * 4.1) * strength * 0.16 * bend;

        // 2. Smooth coherent secondary bough sway (low spatial frequency, zero leaf polygon tearing).
        float boughPhase = dot(lp.xz, float2(0.85, 0.65)) + lp.y * 0.55 + phase * 1.45;
        float boughSway = sin(boughPhase) * 0.65 + sin(boughPhase * 1.62 + 0.9) * 0.35;
        float leafDelta = (0.10 * (0.3 + 0.7 * gust) + 0.072 * boughSway) * w * strength;

        material.worldPosition.x += dir.x * (trunkSway + leafDelta) + perp.x * (trunkCross + boughSway * 0.06 * w * strength);
        material.worldPosition.z += dir.y * (trunkSway + leafDelta) + perp.y * (trunkCross + boughSway * 0.06 * w * strength);
        material.worldPosition.y -= (trunkSway * trunkSway) * 0.26 + boughSway * 0.03 * w * strength;
      }
    }
  """

  // Opaque vertex-colored 3D leaves and grass blades with per-tree 4-season botanical palettes.
  // Far-tree LOD material: the compact cross-card geometry already carries the silhouette, so
  // avoid the expensive folded-leaf / transmission math used by hero canopies.
  const val LEAF_LOD_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      float4 c = getColor();
      highp float3 wp = getUserWorldPosition();
      float groveSeed = 0.5 + 0.5 * sin(wp.x * 0.11 + wp.z * 0.17);
      float luma = dot(c.rgb, float3(0.30, 0.59, 0.11));
      float isConifer = smoothstep(0.20, 0.29, c.b / max(c.g, 0.001));
      float isPalm = smoothstep(0.30, 0.36, c.g) * (1.0 - smoothstep(0.13, 0.18, c.r));
      float deciduous = (1.0 - isConifer) * (1.0 - isPalm);
      float leafDrop = materialParams.seasonState.z;
      if (leafDrop > 0.01 && deciduous > 0.40 && groveSeed > (1.0 - leafDrop * 0.70)) discard;
      float3 base = c.rgb * materialParams.seasonTint * (0.94 + 0.10 * groveSeed);
      float seasonId = materialParams.seasonState.x;
      if (seasonId > 1.5 && seasonId < 2.5 && deciduous > 0.4) {
        base = mix(base, float3(0.34, 0.15, 0.025) * (0.78 + 1.20 * luma), 0.68);
      } else if (seasonId > 2.5) {
        base = mix(base, float3(0.18, 0.20, 0.22) * (0.72 + 1.25 * luma), deciduous * 0.42);
      }
      float topLight = smoothstep(0.42, 0.92, getWorldGeometricNormalVector().y);
      base *= 0.90 + 0.14 * topLight;
      material.baseColor = float4(base, 1.0);
      material.roughness = 0.80;
      material.metallic = 0.0;
      material.reflectance = 0.22;
    }
  """

  const val LEAF_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      float4 c = getColor();
      highp float3 wp = getUserWorldPosition();
      // Continuous organic grove tint wave (zero grid seams across wide canopies).
      float groveSeed = 0.5 + 0.5 * sin(wp.x * 0.19 + cos(wp.z * 0.15) * 2.1 + sin((wp.x - wp.z) * 0.09) * 1.7);
      float luma = dot(c.rgb, float3(0.30, 0.59, 0.11));
      float isConifer = smoothstep(0.20, 0.29, c.b / max(c.g, 0.001));
      float seasonId = materialParams.seasonState.x;
      float frost = materialParams.seasonState.y;
      float leafDrop = materialParams.seasonState.z;
      // Palm rosettes are evergreen even though their leaf palette is not conifer-like.
      // The compact color test keeps the species flag in the existing vertex stream and
      // avoids a second material or a per-instance custom attribute on mobile GPUs.
      float isPalm = smoothstep(0.30, 0.36, c.g) * (1.0 - smoothstep(0.13, 0.18, c.r));
      float deciduous = (1.0 - isConifer) * (1.0 - isPalm);

      // Winter is not just a blue tint: broadleaf canopies lose most of their leaves while
      // conifers and palms stay full. World-space noise creates natural retained-leaf patches
      // instead of a hard species-wide pop when the season changes.
      if (leafDrop > 0.01 && deciduous > 0.40 && groveSeed > (1.0 - leafDrop * 0.78)) {
        discard;
      }

      float3 base = c.rgb * materialParams.seasonTint * (0.92 + 0.16 * groveSeed);
      if (seasonId > 0.5 && seasonId < 1.5) {
        float3 freshGreen = float3(0.115, 0.285, 0.055) * (0.65 + 1.85 * luma);
        float3 blossom = float3(0.46, 0.28, 0.31) * (0.72 + 1.45 * luma);
        float isBlossom = (1.0 - isConifer) * smoothstep(0.76, 0.86, groveSeed);
        base = mix(mix(freshGreen, blossom, isBlossom), base * float3(0.95, 1.12, 0.92), isConifer);
      } else if (seasonId > 1.5 && seasonId < 2.5) {
        float3 gold = float3(0.42, 0.26, 0.032);
        float3 orange = float3(0.38, 0.135, 0.022);
        float3 crimson = float3(0.28, 0.058, 0.022);
        float3 warmOlive = float3(0.20, 0.19, 0.048);
        float3 autumnHue = groveSeed < 0.34
          ? mix(gold, orange, groveSeed / 0.34)
          : (groveSeed < 0.68
              ? mix(orange, crimson, (groveSeed - 0.34) / 0.34)
              : mix(crimson, warmOlive, (groveSeed - 0.68) / 0.32));
        float3 autumnLeaf = autumnHue * (0.58 + 2.35 * luma);
        base = mix(autumnLeaf, c.rgb * float3(0.84, 0.92, 0.86), isConifer * 0.88);
      } else if (seasonId > 2.5) {
        float3 coolEver = c.rgb * float3(0.72, 0.86, 0.95);
        float3 mutedLeaf = float3(0.19, 0.20, 0.21) * (0.65 + 1.85 * luma);
        base = mix(mutedLeaf, coolEver, isConifer);
      }

      if (frost > 0.01) {
        float up = smoothstep(0.18, 0.84, getWorldGeometricNormalVector().y);
        base = mix(base, float3(0.78, 0.84, 0.92), up * frost * 0.82);
      }

      // Subtle folded-leaf response. The generator gives each blade a raised centre
      // ridge, so normal-based shading adds depth without another texture or mesh pass.
      float3 leafNormal = normalize(getWorldGeometricNormalVector());
      float topLight = smoothstep(0.58, 0.96, leafNormal.y);
      float foldShade = 0.91 + 0.13 * topLight;
      float microTone = 0.975 + 0.025 * sin(wp.x * 3.7 + wp.z * 4.1 + groveSeed * 5.2);
      base *= foldShade * microTone;
      base += float3(0.004, 0.010, 0.001) * (1.0 - topLight) * (0.35 + 0.65 * luma);
      // A restrained transmission hint keeps thin leaves from reading as opaque
      // plastic when the light reaches them from behind.
      float edgeLight = (1.0 - abs(leafNormal.y)) * (0.35 + 0.65 * groveSeed);
      base += float3(0.010, 0.024, 0.004) * edgeLight;

      material.baseColor = float4(base, 1.0);
      material.roughness = mix(0.64, 0.78, frost * 0.6);
      material.metallic = 0.0;
      material.reflectance = mix(0.22, 0.30, frost * 0.5);
    }
  """
}
