package com.example.viewer_flutter

internal const val OFFICE_LIGHT_SHADER = """
  float officeLightLevel(float seed, float4 lighting) {
    float density = clamp(lighting.y, 0.0, 0.96);
    float occupied = smoothstep(1.0 - density - 0.03, 1.0 - density + 0.03, seed);
    float order = fract(seed * 17.31 + 0.13);
    float switching = smoothstep(order - 0.12, order + 0.04, lighting.w * 1.10);
    return density > 0.003 ? lighting.x * occupied * switching : 0.0;
  }

  float3 officeLightColor(float seed, float warmth) {
    float choice = fract(seed * 43.17 + 0.27);
    // Approximate linear RGB tints for warm 2700 K and neutral/cool 5000 K fixtures.
    return choice < mix(0.12, 0.88, warmth)
      ? float3(1.0, 0.43, 0.15) : float3(0.91, 0.95, 1.0);
  }
"""

internal const val OFFICE_INTERIOR_SHADER = OFFICE_LIGHT_SHADER + """
  // Intersect an inward view ray with a room in pane-relative coordinates.
  // RGB is the diffuse room shade; alpha is the ceiling fixture's visible core.
  float4 officeInterior(float2 pane, float3 normal, float bay, float height, float seed) {
    float3 view = getWorldViewVector();
    bool xFacing = abs(normal.x) > abs(normal.z);
    float depth = bay * mix(1.0, 1.75, fract(seed * 7.13));
    float2 ray = -float2(xFacing ? view.z : view.x, view.y) *
      float2(depth / bay, depth / height) / max(abs(dot(normal, view)), 0.06);
    float2 entry = clamp(pane, float2(0.002), float2(0.998));
    float2 exitEdge = step(float2(0.0), ray);
    float2 side = abs(exitEdge - entry) / max(abs(ray), float2(0.0001));
    float distance = min(min(side.x, side.y), 1.0);
    float2 hit = entry + ray * distance;
    float3 room = mix(float3(0.073, 0.080, 0.085), float3(0.17, 0.15, 0.12), seed);
    if (distance >= 1.0) {
      float desk = step(0.21, hit.x) * step(hit.x, 0.80) *
        smoothstep(0.22, 0.24, hit.y) * (1.0 - smoothstep(0.34, 0.36, hit.y));
      float divider = 1.0 - smoothstep(0.015, 0.028, abs(hit.x - mix(0.32, 0.70, seed)));
      room *= 0.82 + 0.18 * hit.y - 0.43 * desk - 0.15 * divider;
      float wallLamp = (1.0 - smoothstep(0.014, 0.027, abs(hit.y - 0.78))) *
        (1.0 - smoothstep(0.23, 0.27, abs(hit.x - 0.5))) * step(0.55, seed);
      return float4(room, 0.65 * wallLamp);
    } else if (side.x < side.y) {
      room *= (0.75 + 0.27 * hit.y) * (1.0 - 0.27 * distance);
    } else if (ray.y < 0.0) {
      room *= 0.45 + 0.27 * (1.0 - distance);
    } else {
      room *= 1.2 - 0.35 * distance;
      float lamp = (1.0 - smoothstep(0.10, 0.15, abs(hit.x - 0.5))) *
        smoothstep(0.18, 0.25, distance) * (1.0 - smoothstep(0.69, 0.77, distance));
      return float4(room, lamp);
    }
    return float4(room, 0.0);
  }
"""
