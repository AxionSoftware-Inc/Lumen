package com.example.viewer_flutter.renderer.materials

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
    float warmCut = mix(0.20, 0.68, warmth);
    float neutralCut = mix(0.42, 0.86, warmth);
    // Physically inspired linear RGB tints: 2700K warm, 3500K neutral, 5000K cool office white.
    if (choice < warmCut) return float3(1.0, 0.52, 0.18);
    if (choice < neutralCut) return float3(1.0, 0.78, 0.52);
    return float3(0.84, 0.93, 1.0);
  }
"""

internal const val OFFICE_INTERIOR_SHADER = OFFICE_LIGHT_SHADER + """
  // Intersect an inward view ray with a room in pane-relative coordinates.
  // RGB is the diffuse room shade; alpha is the ceiling/wall fixture's visible emissive core.
  float4 officeInterior(float2 pane, float3 normal, float bay, float height, float seed) {
    float3 view = getWorldViewVector();
    bool xFacing = abs(normal.x) > abs(normal.z);
    float depth = bay * mix(1.05, 1.85, fract(seed * 7.13));
    float2 ray = -float2(xFacing ? view.z : view.x, view.y) *
      float2(depth / bay, depth / height) / max(abs(dot(normal, view)), 0.06);
    float2 entry = clamp(pane, float2(0.002), float2(0.998));
    float2 exitEdge = step(float2(0.0), ray);
    float2 side = abs(exitEdge - entry) / max(abs(ray), float2(0.0001));
    float distance = min(min(side.x, side.y), 1.0);
    float2 hit = entry + ray * distance;

    // Varied architectural interior palettes (warm plaster, cool concrete, timber office).
    float palette = fract(seed * 19.73);
    float3 room = mix(float3(0.11, 0.12, 0.13), float3(0.24, 0.20, 0.16), palette);
    float fixture = 0.0;
    if (distance >= 1.0) {
      float desk = step(0.18, hit.x) * step(hit.x, 0.82) *
        smoothstep(0.20, 0.23, hit.y) * (1.0 - smoothstep(0.35, 0.38, hit.y));
      float divider = 1.0 - smoothstep(0.015, 0.030, abs(hit.x - mix(0.28, 0.72, seed)));
      room *= 0.85 + 0.22 * hit.y - 0.42 * desk - 0.16 * divider;
      float wallLamp = (1.0 - smoothstep(0.016, 0.032, abs(hit.y - 0.78))) *
        (1.0 - smoothstep(0.22, 0.28, abs(hit.x - 0.5))) * step(0.45, seed);
      fixture = 0.85 * wallLamp;
    } else if (side.x < side.y) {
      room *= (0.76 + 0.28 * hit.y) * (1.0 - 0.26 * distance);
    } else if (ray.y < 0.0) {
      // Floor with subtle rug/wood tone.
      room *= (0.48 + 0.28 * (1.0 - distance)) * float3(0.95, 0.90, 0.84);
    } else {
      // Ceiling with recessed linear LED troffer.
      room *= 1.28 - 0.34 * distance;
      float lamp = (1.0 - smoothstep(0.09, 0.16, abs(hit.x - 0.5))) *
        smoothstep(0.16, 0.24, distance) * (1.0 - smoothstep(0.68, 0.78, distance));
      fixture = 1.25 * lamp;
    }
    // Subtle upper window blinds on a subset of offices for realistic facade rhythm.
    float blindDrop = mix(0.68, 0.94, fract(seed * 31.17));
    float hasBlind = step(0.42, fract(seed * 11.91));
    float blind = hasBlind * smoothstep(blindDrop, blindDrop + 0.025, entry.y);
    room = mix(room, float3(0.16, 0.16, 0.17), blind * 0.72);
    fixture *= (1.0 - blind * 0.85);
    return float4(room, fixture);
  }
"""
