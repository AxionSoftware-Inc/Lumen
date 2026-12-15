package com.example.viewer_flutter.renderer.materials

internal const val SURFACE_RELIEF_SHADER = """
  highp float reliefHash(highp float2 p) {
    highp float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
  }

  // Value noise and its analytic slope, with a footprint fade to suppress shimmer.
  float3 surfaceGrain(highp float2 p, float frequency, float footprint) {
    float detail = 1.0 - smoothstep(0.25, 0.80, footprint * frequency);
    if (detail <= 0.0) return float3(0.5, 0.0, 0.0);
    highp float2 cell = floor(p * frequency);
    float2 f = fract(p * frequency);
    float2 s = f * f * (3.0 - 2.0 * f);
    float2 ds = 6.0 * f * (1.0 - f);
    float a = reliefHash(cell);
    float b = reliefHash(cell + float2(1.0, 0.0));
    float c = reliefHash(cell + float2(0.0, 1.0));
    float d = reliefHash(cell + float2(1.0, 1.0));
    float low = mix(a, b, s.x);
    float high = mix(c, d, s.x);
    float2 slope = ds * float2(mix(b - a, d - c, s.y), high - low);
    return float3(mix(0.5, mix(low, high, s.y), detail), slope * (detail * frequency));
  }

  float3 horizontalBump(float2 slope) {
    float3x3 frame = getWorldTangentFrame();
    float3 world = float3(-slope.x, 0.0, -slope.y);
    return normalize(float3(dot(world, frame[0]), dot(world, frame[1]), 1.0));
  }
"""
