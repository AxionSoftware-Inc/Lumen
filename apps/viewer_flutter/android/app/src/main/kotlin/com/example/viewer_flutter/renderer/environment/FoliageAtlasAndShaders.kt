package com.example.viewer_flutter.renderer.environment

/**
 * Holds pure opaque GPU foliage shaders driven by the unified WindController.
 * Both tree trunks/upper branches and 3D leaves/grass respond cohesively to the
 * same rolling gust wave, direction, and strength while roots stay pinned at y=groundY.
 */
internal object FoliageAtlasAndShaders {
  // Subtle height-weighted bend on trunks & upper branches so canopy and wood move as one tree.
  const val BARK_VERTEX_SHADER = """
    void materialVertex(inout MaterialVertexInputs material) {
      float strength = materialParams.windParams.z;
      if (strength > 0.004) {
        highp float3 wp = material.worldPosition.xyz;
        float h = max(0.0, wp.y - materialParams.windExtra.x);
        float bend = clamp(h * 0.14, 0.0, 1.0);
        bend = bend * bend;
        if (bend > 0.002) {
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
      material.baseColor = float4(c.rgb * furrow, 1.0);
      material.roughness = 0.90;
      material.metallic = 0.0;
      material.reflectance = 0.16;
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
        float h = max(0.0, wp.y - materialParams.windExtra.x);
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

  // Opaque vertex-colored 3D leaves and grass blades (early-Z friendly, zero alpha-cutout shimmer).
  const val LEAF_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      float4 c = getColor();
      float3 base = c.rgb * materialParams.seasonTint;
      material.baseColor = float4(base, 1.0);
      material.roughness = 0.64;
      material.metallic = 0.0;
      material.reflectance = 0.22;
    }
  """
}
