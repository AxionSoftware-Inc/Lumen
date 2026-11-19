package com.example.viewer_flutter

// BIM sun preset: a strong directional source with restrained environment
// fill. This keeps the sun-facing facade bright while preserving a readable
// light/shadow boundary on the opposite facade and on the receiver plane.
internal const val BIM_SUN_INTENSITY = 65000.0f
// Keep the environment restrained for the lit Shaded view. Solid is unlit and
// therefore independent of scene lighting, matching a clean coordination view.
internal const val BIM_IBL_INTENSITY = 6000.0f
internal const val BIM_SUN_ANGULAR_RADIUS = 0.0f

// Architectural PBR Material Model:
// In Revit and professional BIM viewers, building elements (walls, floors, slabs, roofs)
// are non-metallic dielectrics with matte surfaces (roughness ~0.85, metallic 0.0).
// In Filament, these parameters ensure surfaces participate in the Standard Lit PBR pipeline,
// allowing them to receive soft shadows from the sun and bounce ambient sky light without
// unwanted mirror-like specular glares.
internal const val FLAT_COLOR_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.baseColor = materialParams.baseColor;
    material.roughness = 0.85;
    material.metallic = 0.0;
}
"""

internal const val PLASTER_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;
    float3 world = getUserWorldPosition();
    float footprint = max(max(fwidth(world.x), fwidth(world.y)), fwidth(world.z));
    float detailFade = 1.0 - smoothstep(0.020, 0.12, footprint);
    // Broad, low-contrast grain reads as plaster without turning into a
    // sparkling screen-space pattern when the camera rotates.
    float grain = 0.5 * sin(world.x * 2.1 + world.z * 1.7)
        + 0.5 * sin(world.y * 2.7 - world.x * 1.1);
    float variation = grain * 0.014 * detailFade * materialParams.displayShade;
    material.baseColor = float4(
        materialParams.baseColor.rgb * (1.0 + variation),
        materialParams.baseColor.a
    );
}
"""

internal const val WOOD_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;
    float3 world = getUserWorldPosition();
    float footprint = max(fwidth(world.x + world.z), 0.0005);
    float detailFade = 1.0 - smoothstep(0.012, 0.085, footprint);
    // Keep the grain deliberately broad. The old 46x sinusoid crawled across
    // the surface at grazing angles and looked like a specular highlight.
    float grain = 0.5 * sin((world.x + world.z) * 7.5 + sin(world.y * 1.6))
        + 0.5 * sin((world.x - world.z) * 3.2);
    float variation = grain * 0.045 * detailFade * materialParams.displayShade;
    material.baseColor = float4(
        materialParams.baseColor.rgb * (1.0 + variation),
        materialParams.baseColor.a
    );
}
"""

internal const val FLOOR_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;
    float3 world = getUserWorldPosition();
    float floorKind = materialParams.floorKind;
    float footprint = max(fwidth(world.x), fwidth(world.z));
    float detailFade = 1.0 - smoothstep(0.020, 0.13, footprint);

    // Orthogonal wood plank along X
    float woodCoord = world.x / 0.18;
    float woodCell = fract(woodCoord);
    float woodJoint = 1.0 - smoothstep(0.02, 0.04, min(woodCell, 1.0 - woodCell));

    // Orthogonal square tile grid (60x60 cm)
    float tileX = fract(world.x / 0.60);
    float tileZ = fract(world.z / 0.60);
    float tileJointX = 1.0 - smoothstep(0.015, 0.035, min(tileX, 1.0 - tileX));
    float tileJointZ = 1.0 - smoothstep(0.015, 0.035, min(tileZ, 1.0 - tileZ));
    float tileJoint = max(tileJointX, tileJointZ);

    // Brick paver
    float brickRowCoord = world.z / 0.12;
    float brickRow = floor(brickRowCoord);
    float brickCellZ = fract(brickRowCoord);
    float brickJointZ = 1.0 - smoothstep(0.020, 0.040, min(brickCellZ, 1.0 - brickCellZ));
    float brickCoordX = (world.x + mod(brickRow, 2.0) * 0.125) / 0.25;
    float brickCellX = fract(brickCoordX);
    float brickJointX = 1.0 - smoothstep(0.018, 0.038, min(brickCellX, 1.0 - brickCellX));
    float brickJoint = max(brickJointZ, brickJointX);

    // Clean floors: generic slabs and asphalt have NO fake diagonal lines.
    float line = floorKind < 1.5
        ? 0.0
        : floorKind < 2.5
            ? woodJoint * 0.18
            : floorKind < 3.5
                ? 0.0
                : floorKind < 4.5
                    ? tileJoint * 0.18
                    : brickJoint * 0.22;
    line *= detailFade;

    float3 surface = materialParams.baseColor.rgb * (1.0 - line);
    material.baseColor = float4(surface, materialParams.baseColor.a);
}
"""

internal const val SOLID_FLOOR_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;
    float3 world = getUserWorldPosition();
    float floorKind = materialParams.floorKind;
    float footprint = max(fwidth(world.x), fwidth(world.z));
    float detailFade = 1.0 - smoothstep(0.020, 0.13, footprint);

    // Orthogonal square tile grid (60x60 cm)
    float tileX = fract(world.x / 0.60);
    float tileZ = fract(world.z / 0.60);
    float tileJointX = 1.0 - smoothstep(0.015, 0.035, min(tileX, 1.0 - tileX));
    float tileJointZ = 1.0 - smoothstep(0.015, 0.035, min(tileZ, 1.0 - tileZ));
    float tileJoint = max(tileJointX, tileJointZ);

    // Brick paver
    float brickRowCoord = world.z / 0.14;
    float brickRow = floor(brickRowCoord);
    float brickCellZ = fract(brickRowCoord);
    float brickJointZ = 1.0 - smoothstep(0.020, 0.040, min(brickCellZ, 1.0 - brickCellZ));
    float brickCoordX = (world.x + mod(brickRow, 2.0) * 0.14) / 0.28;
    float brickCellX = fract(brickCoordX);
    float brickJointX = 1.0 - smoothstep(0.018, 0.038, min(brickCellX, 1.0 - brickCellX));
    float brickJoint = max(brickJointZ, brickJointX);

    // Wood plank
    float woodCoord = world.x / 0.18;
    float woodCell = fract(woodCoord);
    float woodJoint = 1.0 - smoothstep(0.020, 0.040, min(woodCell, 1.0 - woodCell));

    // Clean neutral floors: generic slabs and asphalt have 0 lines.
    float line = floorKind < 1.5
        ? 0.0
        : floorKind < 2.5
            ? woodJoint * 0.20
            : floorKind < 3.5
                ? 0.0
                : floorKind < 4.5
                    ? tileJoint * 0.18
                    : brickJoint * 0.24;
    float3 neutral = materialParams.baseColor.rgb * (1.0 - line * detailFade);
    material.baseColor = float4(neutral, 1.0);
}
"""

internal const val ROOF_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;
    material.baseColor = materialParams.baseColor;
}
"""

internal const val CONCRETE_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;
    float3 world = getUserWorldPosition();
    float footprint = max(max(fwidth(world.x), fwidth(world.y)), fwidth(world.z));
    float detailFade = 1.0 - smoothstep(0.020, 0.12, footprint);
    // No hash speckle: broad deterministic grain stays matte while orbiting.
    float grain = 0.5 * sin(world.x * 1.55 + world.y * 0.83)
        + 0.5 * sin(world.z * 2.05 - world.x * 0.74);
    float variation = grain * 0.020 * detailFade * materialParams.displayShade;
    material.baseColor = float4(
        materialParams.baseColor.rgb * (1.0 + variation),
        materialParams.baseColor.a
    );
}
"""

// Stable mobile shaded face material. Keep this path deterministic on the
// tablet OpenGL backend; semantic material colors provide the shaded
// appearance without a fake world-space light band or driver-sensitive custom
// LIT inputs. The real matte-PBR path can be enabled only after device
// validation of normals/IBL on Adreno/Mali.
internal const val ARCHITECTURAL_SHADED_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.baseColor = materialParams.baseColor;
    material.roughness = 0.85;
    material.metallic = 0.0;
}
"""

internal const val GRID_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    float3 world = getUserWorldPosition();
    float2 relative = world.xz - materialParams.gridCenter.xz;
    float distanceFromCenter = length(relative);
    float fade = 1.0 - smoothstep(materialParams.gridFadeStart, materialParams.gridRadius, distanceFromCenter);
    float majorX = 1.0 - smoothstep(0.0, 0.06, abs(fract(relative.x / 5.0 + 0.5) - 0.5));
    float majorZ = 1.0 - smoothstep(0.0, 0.06, abs(fract(relative.y / 5.0 + 0.5) - 0.5));
    float major = max(majorX, majorZ);
    float strength = mix(0.68, 1.0, major);
    material.baseColor = float4(materialParams.baseColor.rgb, materialParams.baseColor.a * fade * strength);
}
"""
