package com.example.viewer_flutter.renderer.city

import com.example.viewer_flutter.renderer.materials.OFFICE_LIGHT_SHADER

/**
 * Filament material shaders for the procedural skyline buildings (with
 * clustered corporate/residential night illumination and aviation beacons) and
 * arterial avenues (with dashed lane markings and 2700K streetlamp pools).
 */
internal object CityShaders {
  const val BG_CITY_SHADER = OFFICE_LIGHT_SHADER + """
    float cityHash(highp float2 p) {
      highp float3 q = fract(float3(p.xyx) * 0.1031);
      q += dot(q, q.yzx + 33.33);
      return fract((q.x + q.y) * q.z);
    }

    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      float4 col = getColor();
      highp float3 p = getUserWorldPosition();
      highp float3 n = abs(getWorldGeometricNormalVector());
      float3 base = col.rgb;

      // Landmark spire & red aviation beacon (encoded via col.a > 0.94).
      if (col.a > 0.94) {
        material.baseColor = float4(0.85, 0.88, 0.92, 1.0);
        material.roughness = 0.35;
        material.reflectance = 0.65;
        float nightGlow = materialParams.buildingLight.x;
        if (nightGlow > 0.01) {
          float stripe = fract(p.y / max(materialParams.floorScale * 1.4, 2.0));
          float3 beacon = stripe > 0.65 ? float3(1.0, 0.14, 0.08) : float3(0.95, 0.97, 1.0);
          material.emissive = float4(beacon * (nightGlow * 3.8), 0.0);
        }
        return;
      }

      float winMask = 0.0;
      highp float2 id = float2(0.0);
      if (n.y < 0.55) {
        highp float u = (n.x > n.z ? p.z : p.x) / materialParams.floorScale;
        highp float v = p.y / materialParams.floorScale;
        highp float2 uv = float2(u, v);
        highp float2 fw = fwidth(uv);
        float gridFade = 1.0 - smoothstep(0.22, 0.68, max(fw.x, fw.y));
        id = floor(uv);
        highp float2 f = fract(uv);
        float wx = smoothstep(0.12, 0.22, f.x) * (1.0 - smoothstep(0.78, 0.88, f.x));
        float wy = smoothstep(0.16, 0.26, f.y) * (1.0 - smoothstep(0.74, 0.84, f.y));
        winMask = wx * wy * gridFade;
        base = mix(col.rgb, float3(0.04, 0.07, 0.11), winMask);
      }
      material.baseColor = float4(base, 1.0);
      material.roughness = n.y > 0.55 ? 0.88 : mix(0.74, 0.14, winMask);
      material.reflectance = n.y > 0.55 ? 0.20 : mix(0.30, 0.78, winMask);

      if (materialParams.buildingLight.x > 0.01 && n.y < 0.55) {
        float4 lighting = materialParams.buildingLight;
        // 1. District activity map: bright downtown cores vs quieter dark neighborhoods.
        float district = 0.5 + 0.5 * sin(p.x * 0.0024 + sin(p.z * 0.0019)) * cos(p.z * 0.0021 - cos(p.x * 0.0017));
        float districtDensity = mix(0.10, 0.62, district * district);

        // 2. Continuous lit office floors (late-night corporate floors like Manhattan).
        float floorSeed = cityHash(float2(id.y, col.a * 137.0));
        float wholeFloor = step(1.0 - districtDensity * 0.34, floorSeed);

        // 3. Clustered multi-window office/apartment runs (3-5 windows lit in a row).
        float clusterSeed = cityHash(float2(floor(id.x * 0.25), id.y + col.a * 91.0));
        float clusterLit = step(1.0 - districtDensity * 0.55, clusterSeed);

        // 4. Individual room windows for organic variation.
        float roomSeed = cityHash(id + float2(col.a * 53.0, col.a * 29.0));
        float singleLit = step(1.0 - districtDensity * 0.45, roomSeed);

        float lit = max(wholeFloor, max(clusterLit * 0.85, singleLit * 0.72));
        float switchOn = smoothstep(roomSeed * 0.85, roomSeed * 0.85 + 0.12, lighting.w * 1.15);
        // Corporate floors lean cooler 4500K-5000K; residential clusters lean warmer 2700K-3200K.
        float colorSeed = wholeFloor > 0.5 ? fract(floorSeed * 7.3) * 0.35 + 0.65 : fract(clusterSeed * 13.7);
        float3 lightColor = officeLightColor(colorSeed, lighting.z * (wholeFloor > 0.5 ? 0.45 : 1.1));
        float intensity = (1.35 + 1.45 * wholeFloor + 0.55 * roomSeed) * lighting.x * switchOn;
        material.emissive = float4(lightColor * (lit * intensity * winMask), 0.0);
      }
    }
  """

  const val CITY_ROAD_SHADER = """
    void material(inout MaterialInputs material) {
      prepareMaterial(material);
      highp float2 uv = getUV0(); // uv.x = meters along road, uv.y = 0..1 across road width
      float across = uv.y;
      float centerDist = abs(across - 0.5);

      // Dark matte asphalt + subtle dashed center lane markings.
      float3 asphalt = float3(0.038, 0.041, 0.046);
      float dash = step(0.45, fract(uv.x / 16.0));
      float centerLine = (1.0 - smoothstep(0.012, 0.024, centerDist)) * dash;
      float edgeLine = 1.0 - smoothstep(0.015, 0.030, min(across, 1.0 - across));
      float3 roadColor = mix(asphalt, float3(0.32, 0.30, 0.25), max(centerLine * 0.65, edgeLine * 0.35));

      material.baseColor = float4(roadColor, 1.0);
      material.roughness = 0.84;
      material.reflectance = 0.20;

      // Rhythmic warm 2700K sodium/LED streetlamp pools along both sides of magistral avenues.
      float glow = materialParams.streetGlow;
      if (glow > 0.01) {
        float spacing = max(materialParams.lampSpacing, 12.0);
        float alongCell = fract(uv.x / spacing) - 0.5;
        // Soft elliptical light pools spilling from both curbs onto the asphalt.
        float curbDist = min(abs(across - 0.14), abs(across - 0.86));
        float pool = exp(-(alongCell * alongCell * 11.5 + curbDist * curbDist * 16.0));
        float lampCore = exp(-(alongCell * alongCell * 95.0 + curbDist * curbDist * 140.0));
        // Continuous soft ambient glow along the arterial corridor so highways read from afar.
        float corridor = exp(-centerDist * centerDist * 4.5) * 0.22;
        float3 warmAmber = float3(1.0, 0.62, 0.22);
        float3 brightCore = float3(1.0, 0.88, 0.62);
        float3 emissive = warmAmber * (pool * 1.65 + corridor) + brightCore * (lampCore * 4.5);
        material.emissive = float4(emissive * glow, 0.0);
      }
    }
  """
}
