package com.example.viewer_flutter.renderer.environment

/**
 * Holds pure opaque GPU foliage shaders (bark + wind-swaying 3D leaves/grass).
 * No cutout atlas texture or flat billboard impostors are allocated in memory.
 */
internal object FoliageAtlasAndShaders {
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
