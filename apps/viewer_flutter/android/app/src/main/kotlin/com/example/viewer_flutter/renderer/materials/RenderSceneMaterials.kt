package com.example.viewer_flutter

import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.filamat.MaterialBuilder
import com.google.android.filament.filamat.MaterialPackage
import java.nio.ByteBuffer
import java.nio.ByteOrder

// BIM sun preset: balanced directional source (24,000 lx) with equal ambient sky
// IBL (24,000 lx) so all 4 facades remain evenly bright and materials stay crisp
// while cast shadows from walls and roofs remain clearly readable.
internal const val BIM_SUN_INTENSITY = 24000.0f
// Balanced ambient sky illumination so non-sun-facing walls are never crushed dark.
internal const val BIM_IBL_INTENSITY = 24000.0f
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
    float3 n = getWorldGeometricNormalVector();
    float sky = clamp(n.y * 0.5 + 0.5, 0.0, 1.0);
    float hemi = mix(0.94, 1.02, sky);
    material.baseColor = float4(materialParams.baseColor.rgb * hemi, materialParams.baseColor.a);
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;
}
"""

// Dedicated Unlit Color Material (used for edges, plan contour lines, baked shadows):
// Filament UNLIT shaders only support baseColor (roughness/metallic do not exist on unlit MaterialInputs).
internal const val UNLIT_COLOR_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.baseColor = materialParams.baseColor;
}
"""

// Screen-space constant-pixel architectural edge shader:
// Expands each edge segment in clip space by a configurable pixel half-width
// (default 0.85 px -> ~1.7 px crisp Revit line) and supports architectural
// edge styles via materialParams.edgeParams (x=halfWidthPx, y=styleMode).
internal const val SCREEN_SPACE_EDGE_VERTEX_MAT = """
float edgeHash(float3 p) {
    return fract(sin(dot(p, float3(12.9898, 78.233, 37.719))) * 43758.5453);
}

void materialVertex(inout MaterialVertexInputs material) {
    float3 posA = material.worldPosition.xyz;
    float4 c0 = getCustom0();
    float3 posB = c0.xyz;
    float sideSign = c0.w;
    float4 clipA = getClipFromWorldMatrix() * float4(posA, 1.0);
    float4 clipB = getClipFromWorldMatrix() * float4(posB, 1.0);
    float2 res = max(getResolution().xy, float2(1.0, 1.0));
    float wA = abs(clipA.w) > 1e-4 ? clipA.w : 1e-4;
    float wB = abs(clipB.w) > 1e-4 ? clipB.w : 1e-4;
    float2 ndcA = clipA.xy / wA;
    float2 ndcB = clipB.xy / wB;
    float2 screenDelta = (ndcB - ndcA) * res;
    float len = length(screenDelta);
    float2 screenDir = len > 1e-3 ? (screenDelta / len) : float2(1.0, 0.0);
    float2 screenPerp = float2(-screenDir.y, screenDir.x);

    float halfWidthPx = materialParams.edgeParams.x > 0.05 ? materialParams.edgeParams.x : 0.85;
    float styleMode = materialParams.edgeParams.y;
    float2 jitterPx = float2(0.0, 0.0);
    if (styleMode > 0.5 && styleMode < 1.5) {
        // Sketchy / hand-drawn mode: deterministic world-seeded corner overshoot + wobble
        float h1 = edgeHash(posA) - 0.5;
        float h2 = edgeHash(posB + float3(3.1, 7.3, 1.9)) - 0.5;
        float overshoot = (len > 14.0) ? (h1 * 4.5) : 0.0;
        float wobble = h2 * (1.8 + halfWidthPx * 0.7);
        jitterPx = -screenDir * overshoot + screenPerp * wobble;
        halfWidthPx *= (0.85 + abs(h1) * 0.45);
    }

    float2 offsetNdc = (screenPerp * (sideSign * halfWidthPx * 2.0) + jitterPx * 2.0) / res;
    clipA.xy += offsetNdc * wA;
    // Filament uses a reversed-Z depth buffer (near = 1, far = 0), so a tiny
    // positive clipA.z bias clears 24-bit surface z-fighting without bleeding
    // hidden edges through occluding walls.
    clipA.z += 0.000008 * abs(wA);
    material.worldPosition = getWorldFromClipMatrix() * clipA;
}
"""

internal const val SCREEN_SPACE_EDGE_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    float4 col = materialParams.baseColor;
    float styleMode = materialParams.edgeParams.y;
    if (styleMode > 1.5 && styleMode < 2.5) {
        // Technical CAD mode: crisp darker ink
        col.rgb *= 0.45;
    } else if (styleMode > 0.5 && styleMode < 1.5) {
        // Sketchy graphite ink
        col.rgb *= 0.68;
    }
    material.baseColor = col;
}
"""

// Dedicated Translucent Architectural Glass:
// Clean unlit translucent glass with soft architectural tint and alpha blending.
internal const val GLASS_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    float4 col = materialParams.baseColor;
    material.baseColor = float4(col.rgb * col.a, col.a);
}
"""


internal const val PLASTER_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.baseColor = materialParams.baseColor;
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;
}
"""

internal const val WOOD_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.baseColor = materialParams.baseColor;
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;
}
"""

internal const val FLOOR_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;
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
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;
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
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;
    material.baseColor = materialParams.baseColor;
}
"""

internal const val CONCRETE_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.baseColor = materialParams.baseColor;
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;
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
    float3 n = getWorldGeometricNormalVector();
    float sky = clamp(n.y * 0.5 + 0.5, 0.0, 1.0);
    float hemi = mix(0.87, 1.04, sky);
    material.baseColor = float4(materialParams.baseColor.rgb * hemi, materialParams.baseColor.a);
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;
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

internal data class CompiledMaterialKey(
  val source: String,
  val transparent: Boolean,
  val lit: Boolean,
  val grid: Boolean,
  val depthCulling: Boolean,
  val depthWrite: Boolean,
  val screenSpaceEdge: Boolean = false,
  val vertexSource: String? = null,
  val targetApi: MaterialBuilder.TargetApi = MaterialBuilder.TargetApi.OPENGL,
  val doubleSided: Boolean = true,
  val singlePassTransparent: Boolean = false,
)

internal val compiledMaterialPackages =
  java.util.concurrent.ConcurrentHashMap<CompiledMaterialKey, ByteBuffer>()

internal fun compileMaterialPackage(
  engine: Engine,
  name: String,
  source: String,
  transparent: Boolean = false,
  lit: Boolean = false,
  grid: Boolean = false,
  depthCulling: Boolean = true,
  depthWrite: Boolean = true,
  screenSpaceEdge: Boolean = false,
  vertexSource: String? = null,
  targetApi: MaterialBuilder.TargetApi = MaterialBuilder.TargetApi.OPENGL,
  doubleSided: Boolean = true,
  singlePassTransparent: Boolean = false,
): ByteBuffer? {
  val cacheKey = CompiledMaterialKey(
    source = source,
    transparent = transparent,
    lit = lit,
    grid = grid,
    depthCulling = depthCulling,
    depthWrite = depthWrite,
    screenSpaceEdge = screenSpaceEdge,
    vertexSource = vertexSource,
    targetApi = targetApi,
    doubleSided = doubleSided,
    singlePassTransparent = singlePassTransparent,
  )
  compiledMaterialPackages[cacheKey]?.let { buffer ->
    return synchronized(buffer) {
      buffer.duplicate().apply { rewind() }
    }
  }
  val builder = MaterialBuilder()
    .name(name)
    .shading(if (lit) MaterialBuilder.Shading.LIT else MaterialBuilder.Shading.UNLIT)
    .culling(if (doubleSided) MaterialBuilder.CullingMode.NONE else MaterialBuilder.CullingMode.BACK)
    .doubleSided(doubleSided)
    .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "baseColor")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT, "displayShade")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT, "surfaceKind")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT, "floorKind")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT, "sectionBoxEnabled")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "sectionBoxMin")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "sectionBoxMax")
    .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "sectionCutColor")
    .targetApi(targetApi)
    .platform(MaterialBuilder.Platform.MOBILE)
    .optimization(MaterialBuilder.Optimization.NONE)
  if (lit) {
    builder.uniformParameter(MaterialBuilder.UniformType.FLOAT4, "pbrParams")
  }
  if (screenSpaceEdge) {
    builder
      .require(MaterialBuilder.VertexAttribute.CUSTOM0)
      .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "edgeParams")
  }
  if (grid) {
    builder
      .uniformParameter(MaterialBuilder.UniformType.FLOAT4, "gridCenter")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "gridRadius")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "gridFadeStart")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "gridMinorStep")
      .uniformParameter(MaterialBuilder.UniformType.FLOAT, "gridMajorStep")
  }
  if (!vertexSource.isNullOrBlank()) {
    builder.materialVertex(vertexSource)
  }
  val effectiveSource = if (!grid) {
    source.replace(
      "prepareMaterial(material);",
      """
      prepareMaterial(material);
      if (materialParams.sectionBoxEnabled > 0.5) {
          float3 secW = getUserWorldPosition();
          if (secW.x < materialParams.sectionBoxMin.x - 0.004 || secW.y < materialParams.sectionBoxMin.y - 0.004 || secW.z < materialParams.sectionBoxMin.z - 0.004 ||
              secW.x > materialParams.sectionBoxMax.x + 0.004 || secW.y > materialParams.sectionBoxMax.y + 0.004 || secW.z > materialParams.sectionBoxMax.z + 0.004) {
              discard;
          }
      }
      """.trimIndent(),
    )
  } else {
    source
  }
  builder.material(effectiveSource)
  builder.depthCulling(depthCulling).depthWrite(depthWrite)
  if (transparent) {
    builder
      .blending(MaterialBuilder.BlendingMode.TRANSPARENT)
      .transparencyMode(
        if (singlePassTransparent) MaterialBuilder.TransparencyMode.DEFAULT
        else MaterialBuilder.TransparencyMode.TWO_PASSES_TWO_SIDES,
      )
      .depthWrite(singlePassTransparent && depthWrite)
  }
  val packageData: MaterialPackage = builder.build(engine)
  if (!packageData.isValid) return null
  val packageBuffer = packageData.buffer.duplicate().apply { rewind() }
  val directCopy = ByteBuffer.allocateDirect(packageBuffer.remaining())
    .order(ByteOrder.nativeOrder())
    .apply {
      put(packageBuffer)
      flip()
    }
  compiledMaterialPackages[cacheKey] = directCopy
  return directCopy
}

// Viewport wall-display contract:
//   * Solid is an achromatic coordination view.  It must never inherit wall
//     type colors; only neutral face fill, the embedded brick cue, and glass alpha
//     are allowed there.
//   * Shaded is the only mode that owns semantic material colors, and those
//     colors stay deliberately light so they do not overpower the model.
//   * One shader serves every wall type.  The visual variant is a uniform, so
//     changing a type never changes geometry, edge batches, or the
//     Solid/Shaded display contract.
internal const val WALL_SURFACE_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = materialParams.pbrParams.x;
    material.metallic = materialParams.pbrParams.y;
    material.reflectance = materialParams.pbrParams.z;

    // True unshifted API world coordinates (never changes or shifts during orbit/pan/zoom)
    float3 world = getUserWorldPosition();

    // Geometric face normal from geometry in world space
    float3 normal = getWorldGeometricNormalVector();
    float3 absNorm = abs(normal);

    // True 3D Box UV Projection (Triplanar Box Mapping):
    // Maps each box face strictly to its orthogonal geometric plane.
    float surfaceU;
    float surfaceV;
    if (absNorm.y >= absNorm.x && absNorm.y >= absNorm.z) {
        // Horizontal top/bottom face: project along X and Z
        surfaceU = world.x;
        surfaceV = world.z;
    } else if (absNorm.x >= absNorm.z) {
        // Wall facing X direction (East/West): horizontal is Z, vertical is Y
        surfaceU = world.z;
        surfaceV = world.y;
    } else {
        // Wall facing Z direction (North/South): horizontal is X, vertical is Y
        surfaceU = world.x;
        surfaceV = world.y;
    }

    float variant = materialParams.surfaceKind;
    float brickMask = 1.0 - step(0.5, variant);
    float plasterMask = step(0.5, variant) * (1.0 - step(1.5, variant));
    float concreteMask = step(1.5, variant) * (1.0 - step(2.5, variant));
    float glassMask = step(2.5, variant) * (1.0 - step(3.5, variant));
    float woodMask = step(3.5, variant) * (1.0 - step(4.5, variant));
    float tileMask = step(4.5, variant);

    // Architectural brick pattern (standard 20x40 cm course):
    float brickRowSpacing = 0.20;
    float brickWidth = 0.40;

    float rowCoord = surfaceV / brickRowSpacing;
    float row = floor(rowCoord);
    float rowCell = fract(rowCoord);
    float rowDistance = min(rowCell, 1.0 - rowCell);
    float rowAa = max(fwidth(rowCoord) * 1.5, 0.001);
    float jointY = 1.0 - smoothstep(0.025 - rowAa, 0.025 + rowAa, rowDistance);
    float brickCoord = (surfaceU + mod(row, 2.0) * brickWidth * 0.5) / brickWidth;
    float brickCell = fract(brickCoord);
    float brickDistance = min(brickCell, 1.0 - brickCell);
    float brickAa = max(fwidth(brickCoord) * 1.5, 0.001);
    float jointX = 1.0 - smoothstep(0.020 - brickAa, 0.020 + brickAa, brickDistance);
    float mortar = max(jointY, jointX) * 0.25;
    float3 brick = materialParams.baseColor.rgb * (1.0 - mortar);

    float footprint = max(max(fwidth(world.x), fwidth(world.y)), fwidth(world.z));
    float detailFade = 1.0 - smoothstep(0.020, 0.12, footprint);

    // Clean architectural plaster and concrete (no wavy sine furrows)
    float3 plaster = materialParams.baseColor.rgb;
    float3 concrete = materialParams.baseColor.rgb;

    // Rich architectural sky-blue glass tint in Shaded; soft azure tint in Solid.
    float3 glassTint = mix(float3(0.70, 0.85, 0.96), float3(0.18, 0.58, 0.88), materialParams.displayShade);
    float3 glass = mix(materialParams.baseColor.rgb, glassTint, 0.55);

    float woodCoord = surfaceV / 0.16;
    float woodRow = floor(woodCoord);
    float woodCellY = fract(woodCoord);
    float woodJointY = 1.0 - smoothstep(0.015, 0.035, min(woodCellY, 1.0 - woodCellY));
    float woodJointX = 1.0 - smoothstep(0.012, 0.030, min(fract((surfaceU + mod(woodRow, 2.0) * 0.4) / 0.8), 1.0 - fract((surfaceU + mod(woodRow, 2.0) * 0.4) / 0.8)));
    float3 wood = materialParams.baseColor.rgb * (1.0 - max(woodJointY, woodJointX) * 0.22 * detailFade);

    float tileCellY = fract(surfaceV / 0.30);
    float tileCellX = fract(surfaceU / 0.30);
    float tileJointY = 1.0 - smoothstep(0.015, 0.035, min(tileCellY, 1.0 - tileCellY));
    float tileJointX = 1.0 - smoothstep(0.015, 0.035, min(tileCellX, 1.0 - tileCellX));
    float3 tile = materialParams.baseColor.rgb * (1.0 - max(tileJointY, tileJointX) * 0.24 * detailFade);

    float3 surface = brick * brickMask + plaster * plasterMask + concrete * concreteMask + glass * glassMask + wood * woodMask + tile * tileMask;
    material.baseColor = float4(surface, materialParams.baseColor.a);
}
"""

// Solid wall faces have their own unlit family. Keeping this separate from
// the generic solid material prevents face-orientation shading from making a
// white wall read as a dark slab; architectural borders are rendered by their
// independent depth-tested edge batches.
internal const val SOLID_WALL_MAT = """
void material(inout MaterialInputs material) {
    prepareMaterial(material);
    material.roughness = 0.85;
    material.metallic = 0.0;
    // Solid walls are opaque by contract. Glass walls are routed to the
    // separate transparent wall material in materialForObject().
    material.baseColor = float4(materialParams.baseColor.rgb, 1.0);
}
"""

internal fun buildMaterial(
  engine: Engine,
  name: String,
  source: String,
  transparent: Boolean = false,
  lit: Boolean = false,
  grid: Boolean = false,
  depthCulling: Boolean = true,
  depthWrite: Boolean = true,
  screenSpaceEdge: Boolean = false,
  vertexSource: String? = null,
  targetApi: MaterialBuilder.TargetApi = MaterialBuilder.TargetApi.OPENGL,
  doubleSided: Boolean = true,
  singlePassTransparent: Boolean = false,
): Material? {
  val cacheKey = CompiledMaterialKey(
    source = source,
    transparent = transparent,
    lit = lit,
    grid = grid,
    depthCulling = depthCulling,
    depthWrite = depthWrite,
    screenSpaceEdge = screenSpaceEdge,
    vertexSource = vertexSource,
    targetApi = targetApi,
    doubleSided = doubleSided,
    singlePassTransparent = singlePassTransparent,
  )
  val cachedBuffer = compiledMaterialPackages[cacheKey]?.let { buffer ->
    synchronized(buffer) {
      buffer.duplicate().apply { rewind() }
    }
  } ?: compileMaterialPackage(
    engine = engine,
    name = name,
    source = source,
    transparent = transparent,
    lit = lit,
    grid = grid,
    depthCulling = depthCulling,
    depthWrite = depthWrite,
    screenSpaceEdge = screenSpaceEdge,
    vertexSource = vertexSource,
    targetApi = targetApi,
    doubleSided = doubleSided,
    singlePassTransparent = singlePassTransparent,
  )?.let { buffer ->
    synchronized(buffer) {
      buffer.duplicate().apply { rewind() }
    }
  } ?: return null

  return Material.Builder()
    .payload(cachedBuffer, cachedBuffer.remaining())
    .build(engine)
}

internal data class RenderSceneMaterialBundle(
  val material: Material,
  val wallMaterial: Material,
  val wallGlassMaterial: Material,
  val windowMaterial: Material,
  val windowGlassMaterial: Material,
  val plasterMaterial: Material,
  val woodMaterial: Material,
  val floorMaterial: Material,
  val roofMaterial: Material,
  val concreteMaterial: Material,
  val solidMaterial: Material,
  val solidFloorMaterial: Material,
  val solidWallMaterial: Material,
  val solidWallGlassMaterial: Material,
  val solidWindowMaterial: Material,
  val solidWindowGlassMaterial: Material,
  val underlayMaterial: Material,
  val edgeMaterial: Material,
  val planEdgeMaterial: Material,
  val gridMaterial: Material,
  val groundMaterial: Material,
  val shadowMaterial: Material,
  val sectionCapMaterial: Material,
) {
  val allMaterials: List<Material>
    get() = listOf(
      material, wallMaterial, wallGlassMaterial, windowMaterial, windowGlassMaterial,
      plasterMaterial, woodMaterial, floorMaterial, roofMaterial, concreteMaterial,
      solidMaterial, solidFloorMaterial, solidWallMaterial, solidWallGlassMaterial,
      solidWindowMaterial, solidWindowGlassMaterial, underlayMaterial, edgeMaterial, planEdgeMaterial,
      gridMaterial, groundMaterial, shadowMaterial, sectionCapMaterial,
    )

  fun destroy(engine: Engine) {
    allMaterials.forEach { mat ->
      try {
        engine.destroyMaterial(mat)
      } catch (_: Throwable) {}
    }
  }
}

internal data class ResolvedObjectMaterial(
  val material: Material,
  val baseColor: FloatArray,
  val surfaceKind: Float,
  val floorKind: Float,
  val isGlass: Boolean,
  val lit: Boolean,
  val pbr: ViewportArchitecturalMaterialPolicy.Descriptor,
)

internal object RenderSceneMaterialFactory {
  fun buildRuntimeMaterials(
    engine: Engine,
    targetApi: MaterialBuilder.TargetApi = MaterialBuilder.TargetApi.OPENGL,
  ): RenderSceneMaterialBundle? {
    val material = buildMaterial(engine, "RenderSceneArchitectural", ARCHITECTURAL_SHADED_MAT, lit = true, targetApi = targetApi) ?: return null
    val wallMaterial = buildMaterial(engine, "RenderSceneWall", WALL_SURFACE_MAT, lit = true, targetApi = targetApi) ?: return null
    val wallGlassMaterial = buildMaterial(engine, "RenderSceneWallGlass", GLASS_MAT, transparent = true, lit = false, targetApi = targetApi) ?: return null
    val windowMaterial = buildMaterial(engine, "RenderSceneWindow", ARCHITECTURAL_SHADED_MAT, lit = true, targetApi = targetApi) ?: return null
    val windowGlassMaterial = buildMaterial(engine, "RenderSceneWindowGlass", GLASS_MAT, transparent = true, lit = false, targetApi = targetApi) ?: return null
    val plasterMaterial = buildMaterial(engine, "RenderScenePlaster", PLASTER_MAT, lit = true, targetApi = targetApi) ?: return null
    val woodMaterial = buildMaterial(engine, "RenderSceneWood", WOOD_MAT, lit = true, targetApi = targetApi) ?: return null
    val floorMaterial = buildMaterial(engine, "RenderSceneFloor", FLOOR_MAT, lit = true, targetApi = targetApi) ?: return null
    val roofMaterial = buildMaterial(engine, "RenderSceneRoof", ROOF_MAT, lit = true, targetApi = targetApi) ?: return null
    val concreteMaterial = buildMaterial(engine, "RenderSceneConcrete", CONCRETE_MAT, lit = true, targetApi = targetApi) ?: return null
    val solidMaterial = buildMaterial(engine, "RenderSceneSolid", FLAT_COLOR_MAT, lit = true, targetApi = targetApi) ?: return null
    val solidFloorMaterial = buildMaterial(engine, "RenderSceneSolidFloor", SOLID_FLOOR_MAT, lit = true, targetApi = targetApi) ?: return null
    val solidWallMaterial = buildMaterial(engine, "RenderSceneSolidWall", WALL_SURFACE_MAT, lit = true, targetApi = targetApi) ?: return null
    val solidWallGlassMaterial = buildMaterial(engine, "RenderSceneSolidWallGlass", GLASS_MAT, transparent = true, lit = false, targetApi = targetApi) ?: return null
    val solidWindowMaterial = buildMaterial(engine, "RenderSceneSolidWindow", FLAT_COLOR_MAT, lit = true, targetApi = targetApi) ?: return null
    val solidWindowGlassMaterial = buildMaterial(engine, "RenderSceneSolidWindowGlass", GLASS_MAT, transparent = true, lit = false, targetApi = targetApi) ?: return null
    val underlayMaterial = buildMaterial(
      engine,
      "RenderSceneUnderlay",
      GLASS_MAT,
      transparent = true,
      lit = false,
      depthCulling = true,
      // MEP faces are rendered before this translucent context. Writing the
      // nearest context depth prevents back faces and rear edges accumulating
      // through the building while keeping already-rendered MEP visible.
      depthWrite = true,
      doubleSided = false,
      singlePassTransparent = true,
      targetApi = targetApi,
    ) ?: return null
    val edgeMaterial = buildMaterial(
      engine,
      "RenderSceneScreenSpaceEdges",
      SCREEN_SPACE_EDGE_MAT,
      lit = false,
      depthWrite = false,
      screenSpaceEdge = true,
      vertexSource = SCREEN_SPACE_EDGE_VERTEX_MAT,
      targetApi = targetApi,
    ) ?: buildMaterial(engine, "RenderSceneEdges", UNLIT_COLOR_MAT, lit = false, depthWrite = false, targetApi = targetApi) ?: return null
    val planEdgeMaterial = buildMaterial(engine, "RenderScenePlanEdges", UNLIT_COLOR_MAT, lit = false, depthCulling = false, depthWrite = false, targetApi = targetApi) ?: return null
    val gridMaterial = buildMaterial(engine, "RenderSceneGrid", GRID_MAT, transparent = true, lit = false, grid = true, targetApi = targetApi) ?: return null
    val groundMaterial = buildMaterial(engine, "RenderSceneShadowReceiver", FLAT_COLOR_MAT, lit = true, targetApi = targetApi) ?: return null
    val shadowMaterial = buildMaterial(engine, "RenderSceneBakedShadow", UNLIT_COLOR_MAT, transparent = true, lit = false, targetApi = targetApi) ?: return null
    val sectionCapMaterial = buildMaterial(engine, "RenderSceneSectionCap", UNLIT_COLOR_MAT, lit = false, depthCulling = true, depthWrite = true, targetApi = targetApi) ?: return null

    return RenderSceneMaterialBundle(
      material = material,
      wallMaterial = wallMaterial,
      wallGlassMaterial = wallGlassMaterial,
      windowMaterial = windowMaterial,
      windowGlassMaterial = windowGlassMaterial,
      plasterMaterial = plasterMaterial,
      woodMaterial = woodMaterial,
      floorMaterial = floorMaterial,
      roofMaterial = roofMaterial,
      concreteMaterial = concreteMaterial,
      solidMaterial = solidMaterial,
      solidFloorMaterial = solidFloorMaterial,
      solidWallMaterial = solidWallMaterial,
      solidWallGlassMaterial = solidWallGlassMaterial,
      solidWindowMaterial = solidWindowMaterial,
      solidWindowGlassMaterial = solidWindowGlassMaterial,
      underlayMaterial = underlayMaterial,
      edgeMaterial = edgeMaterial,
      planEdgeMaterial = planEdgeMaterial,
      gridMaterial = gridMaterial,
      groundMaterial = groundMaterial,
      shadowMaterial = shadowMaterial,
      sectionCapMaterial = sectionCapMaterial,
    )
  }

  private fun isStructuralObject(objectData: SceneObject, kind: String): Boolean {
    if (kind == "column" || kind == "beam" || kind == "slab") return true
    val disc = (objectData.metadata["discipline"] ?: objectData.metadata["property.discipline"])
      ?.trim()?.lowercase()
    if (disc == "structure") return true
    val cat = (objectData.metadata["revit_category"]
      ?: objectData.metadata["category"]
      ?: objectData.metadata["family_category"]
      ?: objectData.metadata["property.family_category"])
      ?.trim()?.lowercase().orEmpty()
    return cat.contains("structural") || cat.contains("rebar") || cat == "columns" || cat == "column" || cat == "beam"
  }

  private fun isMepObject(objectData: SceneObject, kind: String): Boolean {
    if (kind == "pipe" || kind == "duct" || kind == "cable_tray" || kind == "mep_equipment") return true
    val disc = (objectData.metadata["discipline"] ?: objectData.metadata["property.discipline"])
      ?.trim()?.lowercase()
    if (disc == "mep") return true
    if (objectData.metadata["mep_system_classification"]?.isNotBlank() == true ||
      objectData.metadata["mep_system_name"]?.isNotBlank() == true ||
      objectData.metadata["mep_size"]?.isNotBlank() == true) {
      return true
    }
    val cat = (objectData.metadata["revit_category"]
      ?: objectData.metadata["category"]
      ?: objectData.metadata["family_category"]
      ?: objectData.metadata["property.family_category"])
      ?.trim()?.lowercase().orEmpty()
    if (cat.isEmpty()) return false
    return cat.contains("pipe") || cat.contains("duct") || cat.contains("cable tray") ||
      cat.contains("cable_tray") || cat.contains("conduit") || cat.contains("wire") ||
      cat.contains("sprinkler") || cat.contains("plumbing") || cat.contains("mechanical") ||
      cat.contains("electrical") || cat.contains("lighting") || cat.contains("fire alarm") ||
      cat.contains("communication") || cat.contains("data device") || cat.contains("security device")
  }

  private fun isNeutralColorRgba(rgba: FloatArray?): Boolean {
    if (rgba == null || rgba.size < 3) return true
    val maxDiff = maxOf(
      kotlin.math.abs(rgba[0] - rgba[1]),
      kotlin.math.abs(rgba[1] - rgba[2]),
      kotlin.math.abs(rgba[0] - rgba[2]),
    )
    return maxDiff < 0.08f
  }

  private fun resolveMepContrastColor(objectData: SceneObject): FloatArray? {
    val sys = (objectData.metadata["mep_system_classification"]
      ?: objectData.metadata["mep_system_name"]
      ?: "").trim().lowercase()
    val cat = (objectData.metadata["revit_category"]
      ?: objectData.metadata["category"]
      ?: objectData.metadata["family_category"]
      ?: "").trim().lowercase()

    val hex = when {
      cat.contains("plumbing fixture") -> "#94A3B8"
      cat.contains("mechanical equipment") -> "#475569"
      cat.contains("electrical equipment") -> "#EA580C"
      sys.contains("hot water") || sys.contains("dhw") -> "#DC2626"
      sys.contains("cold water") || sys.contains("dcw") -> "#0284C7"
      sys.contains("vent") -> "#84CC16"
      sys.contains("sanitary") || sys.contains("waste") || sys.contains("sewer") -> "#15803D"
      sys.contains("storm") || sys.contains("drain") -> "#0D9488"
      sys.contains("fire") || sys.contains("sprinkler") -> "#EF4444"
      sys.contains("hydronic return") || sys.contains("chw return") -> "#2563EB"
      sys.contains("hydronic") || sys.contains("heating") -> "#EA580C"
      sys.contains("outside") || sys.contains("fresh") -> "#10B981"
      sys.contains("supply air") -> "#0EA5E9"
      sys.contains("return air") -> "#8B5CF6"
      sys.contains("exhaust air") -> "#F59E0B"
      cat.contains("fire alarm") -> "#EF4444"
      cat.contains("wire") -> "#E11D48"
      cat.contains("lighting fixture") -> "#FACC15"
      cat.contains("lighting device") -> "#FBBF24"
      cat.contains("electrical fixture") -> "#F97316"
      cat.contains("conduit") -> "#D97706"
      cat.contains("cable tray") -> "#B45309"
      cat.contains("data device") || cat.contains("communication") || cat.contains("security") || cat.contains("telephone") || cat.contains("nurse call") -> "#7C3AED"
      cat.contains("pipe") || objectData.kind.equals("pipe", ignoreCase = true) -> "#0284C7"
      cat.contains("duct") || objectData.kind.equals("duct", ignoreCase = true) -> "#38BDF8"
      else -> null
    } ?: return null
    return RenderSceneStyle.parseHexRgba(hex)
  }

  fun isContextUnderlay(objectData: SceneObject, kind: String, activeDiscipline: String): Boolean {
    if (kind == "sectioncap" || kind == "sectioncutedge") return false
    if (objectData.metadata["is_context_underlay"]?.equals("true", ignoreCase = true) == true ||
      objectData.materialCategory.startsWith("underlay:", ignoreCase = true)) {
      return true
    }
    return when (activeDiscipline.trim().lowercase()) {
      "structure" -> !isStructuralObject(objectData, kind)
      "mep" -> !isMepObject(objectData, kind)
      else -> false
    }
  }

  fun resolveObjectMaterial(
    materials: RenderSceneMaterialBundle?,
    objectData: SceneObject,
    displayStyle: String,
    viewportTheme: String,
    fallback: Material,
    kindOverride: String? = null,
    materialCategoryOverride: String? = null,
    baseColorOverride: FloatArray? = null,
    activeDiscipline: String = "architecture",
  ): ResolvedObjectMaterial {
    val kind = normalizeKind(kindOverride ?: objectData.kind)
    val rawCategory = (materialCategoryOverride ?: objectData.materialCategory).trim()
    val category = rawCategory.lowercase().removePrefix("detail:")
    val pbr = ViewportArchitecturalMaterialPolicy.pbrForObject(
      objectData = objectData,
      kindOverride = kind,
      materialCategoryOverride = category,
    )

    if (materialCategoryOverride?.startsWith("underlay:", ignoreCase = true) == true ||
      isContextUnderlay(objectData, kind, activeDiscipline)) {
      val underlayMat = materials?.underlayMaterial
        ?: (if (displayStyle == "solid") {
          materials?.solidWindowGlassMaterial ?: materials?.solidWallGlassMaterial
        } else {
          materials?.windowGlassMaterial ?: materials?.wallGlassMaterial
        }) ?: fallback
      return ResolvedObjectMaterial(
        material = underlayMat,
        baseColor = ViewportUnderlayPolicy.underlayBaseColor(),
        surfaceKind = 3.0f,
        floorKind = 0.0f,
        isGlass = true,
        lit = false,
        pbr = pbr,
      )
    }

    val isMep = isMepObject(objectData, kind) ||
      materialCategoryOverride?.startsWith("detail:#", ignoreCase = true) == true ||
      objectData.materialCategory.startsWith("detail:#", ignoreCase = true)
    val isWindow = kind == "window"
    val isGlass = category.contains("glass") ||
      category.contains("shisha") ||
      category.contains("curtain") ||
      (baseColorOverride != null && baseColorOverride.size >= 4 && baseColorOverride[3] < 0.99f) ||
      (kind == "wall" && RenderSceneStyle.wallSurfaceVariant(objectData) == "glass")

    val material = if (materials == null) {
      fallback
    } else if (displayStyle == "solid") {
      when {
        isGlass -> materials.solidWindowGlassMaterial ?: materials.solidWallGlassMaterial ?: fallback
        isWindow -> materials.solidWindowMaterial ?: fallback
        else -> materials.solidMaterial ?: fallback
      }
    } else {
      when {
        isGlass -> materials.windowGlassMaterial ?: materials.wallGlassMaterial ?: fallback
        isWindow -> materials.windowMaterial ?: fallback
        isMep -> materials.solidMaterial ?: fallback
        kind == "wall" -> materials.wallMaterial ?: fallback
        kind == "door" -> materials.woodMaterial ?: fallback
        kind == "floor" || kind == "slab" || kind == "site" || kind == "ground" ->
          materials.floorMaterial ?: materials.solidFloorMaterial ?: fallback
        kind == "roof" -> materials.roofMaterial ?: fallback
        kind == "column" || kind == "beam" || kind == "stair" || kind == "proxy" -> {
          val matClass = RenderSceneStyle.classifyMaterial(objectData)
          when (matClass) {
            BimMaterialClass.FOLIAGE, BimMaterialClass.GRASS ->
              materials.solidFloorMaterial ?: materials.floorMaterial ?: fallback
            BimMaterialClass.WOOD -> materials.woodMaterial ?: fallback
            BimMaterialClass.PLASTER -> materials.plasterMaterial ?: fallback
            BimMaterialClass.BRICK -> materials.wallMaterial ?: fallback
            BimMaterialClass.METAL -> materials.solidMaterial ?: materials.concreteMaterial ?: fallback
            else -> {
              val hasPattern = objectData.metadata["pattern_type"]?.isNotBlank() == true ||
                objectData.metadata["material_name"]?.isNotBlank() == true
              if (hasPattern) {
                val variant = RenderSceneStyle.wallSurfaceVariant(objectData)
                if (variant == "brick" || variant == "tile") materials.wallMaterial ?: materials.concreteMaterial ?: fallback
                else if (variant == "wood") materials.woodMaterial ?: materials.concreteMaterial ?: fallback
                else materials.concreteMaterial ?: fallback
              } else {
                materials.concreteMaterial ?: fallback
              }
            }
          }
        }
        kind == "ceiling" -> materials.plasterMaterial ?: fallback
        else -> fallback
      }
    }

    val isDefaultMatCat = objectData.metadata["material_category"]?.equals("default", ignoreCase = true) == true
    val overrideHex = if (materialCategoryOverride?.startsWith("detail:#", ignoreCase = true) == true) {
      RenderSceneStyle.parseHexRgba(materialCategoryOverride)
    } else null
    val parsedColor = if (displayStyle != "solid") {
      overrideHex
        ?: RenderSceneStyle.parseHexRgba(objectData.metadata["material_color"])
        ?: RenderSceneStyle.parseHexRgba(objectData.metadata["materialColor"])
        ?: RenderSceneStyle.parseHexRgba(objectData.metadata["color"])
        ?: RenderSceneStyle.parseHexRgba(objectData.materialCategory)
    } else null
    val customColor = if (overrideHex != null && !isNeutralColorRgba(overrideHex)) {
      overrideHex
    } else if (displayStyle != "solid" && isMep && (isNeutralColorRgba(parsedColor) || isDefaultMatCat)) {
      resolveMepContrastColor(objectData) ?: parsedColor
    } else {
      parsedColor
    }

    val resolvedColor = when {
      baseColorOverride != null -> baseColorOverride
      customColor != null -> customColor
      isGlass -> if (displayStyle == "solid") {
        floatArrayOf(0.70f, 0.85f, 0.95f, 0.30f)
      } else {
        floatArrayOf(0.68f, 0.84f, 0.95f, 0.35f)
      }
      isWindow -> if (displayStyle == "solid") {
        floatArrayOf(0.40f, 0.42f, 0.45f, 1.0f)
      } else {
        floatArrayOf(0.30f, 0.32f, 0.34f, 1.0f)
      }
      else -> {
        val hexCat = if (displayStyle != "solid") RenderSceneStyle.parseHexRgba(category) else null
        hexCat ?: RenderSceneStyle.displayBaseColor(objectData, displayStyle, viewportTheme)
      }
    }
    val mepCat = (objectData.metadata["revit_category"]
      ?: objectData.metadata["category"]
      ?: objectData.metadata["family_category"]
      ?: objectData.metadata["family_name"]
      ?: "").lowercase()
    val isFitting = isMep && baseColorOverride == null && (
      mepCat.contains("fitting") ||
        mepCat.contains("accessory") ||
        mepCat.contains("elbow") ||
        mepCat.contains("tee") ||
        mepCat.contains("transition") ||
        mepCat.contains("damper") ||
        mepCat.contains("valve") ||
        mepCat.contains("coupling") ||
        mepCat.contains("union")
    )
    val baseColor = if (isFitting) {
      floatArrayOf(
        resolvedColor[0] * 0.76f,
        resolvedColor[1] * 0.76f,
        resolvedColor[2] * 0.76f,
        resolvedColor[3],
      )
    } else {
      resolvedColor
    }

    val surfaceKind = if (isGlass) 3.0f else RenderSceneStyle.wallSurfaceKind(objectData)
    val floorKind = RenderSceneStyle.floorSurfaceKind(objectData)
    return ResolvedObjectMaterial(
      material = material,
      baseColor = baseColor,
      surfaceKind = surfaceKind,
      floorKind = floorKind,
      isGlass = isGlass,
      lit = !isGlass,
      pbr = pbr,
    )
  }

  fun applyParameters(
    instance: MaterialInstance,
    resolved: ResolvedObjectMaterial,
    displayStyle: String,
    applySectionBoxState: (MaterialInstance) -> Unit,
  ) {
    applySectionBoxState(instance)
    RenderSceneStyle.applyDisplayStyle(instance, displayStyle)
    instance.setParameter("surfaceKind", resolved.surfaceKind)
    instance.setParameter("floorKind", resolved.floorKind)
    if (resolved.lit) {
      instance.setParameter(
        "pbrParams",
        resolved.pbr.roughness,
        resolved.pbr.metallic,
        resolved.pbr.reflectance,
        resolved.pbr.textureScaleMeters,
      )
    }
    instance.setParameter(
      "baseColor",
      com.google.android.filament.Colors.RgbaType.LINEAR,
      resolved.baseColor[0],
      resolved.baseColor[1],
      resolved.baseColor[2],
      resolved.baseColor[3],
    )
  }

  fun createInstance(
    resolved: ResolvedObjectMaterial,
    displayStyle: String,
    applySectionBoxState: (MaterialInstance) -> Unit,
  ): MaterialInstance =
    resolved.material.createInstance().also { instance ->
      applyParameters(instance, resolved, displayStyle, applySectionBoxState)
    }

  fun materialForObject(
    materials: RenderSceneMaterialBundle?,
    objectData: SceneObject,
    displayStyle: String,
    fallback: Material,
  ): Material =
    resolveObjectMaterial(
      materials = materials,
      objectData = objectData,
      displayStyle = displayStyle,
      viewportTheme = "light",
      fallback = fallback,
    ).material
}

