import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/presentation/design_system/arvela_tokens.dart';
import '../features/families/application/library/family_asset_file.dart';
import '../features/families/domain/document/family_document.dart';
import '../features/families/domain/geometry/family_geometry.dart';

String familyCategoryLabel(FamilyCategory category) => switch (category) {
      FamilyCategory.genericModel => 'Generic model',
      FamilyCategory.column => 'Column',
      FamilyCategory.door => 'Door',
      FamilyCategory.window => 'Window',
      FamilyCategory.wallSweep => 'Wall sweep',
      FamilyCategory.furniture => 'Furniture',
      FamilyCategory.casework => 'Casework',
      FamilyCategory.stair => 'Stair',
      FamilyCategory.structural => 'Structural',
    };

IconData familyCategoryIcon(FamilyCategory category) => switch (category) {
      FamilyCategory.genericModel => Icons.category_outlined,
      FamilyCategory.column => Icons.view_column_outlined,
      FamilyCategory.door => Icons.door_front_door_outlined,
      FamilyCategory.window => Icons.window_outlined,
      FamilyCategory.wallSweep => Icons.linear_scale_outlined,
      FamilyCategory.furniture => Icons.chair_outlined,
      FamilyCategory.casework => Icons.kitchen_outlined,
      FamilyCategory.stair => Icons.stairs_outlined,
      FamilyCategory.structural => Icons.foundation_outlined,
    };

class FamilyListTile extends StatelessWidget {
  const FamilyListTile({
    super.key,
    required this.asset,
    required this.selected,
    required this.favorite,
    required this.onTap,
    required this.onFavorite,
  });

  final FamilyAssetFile asset;
  final bool selected;
  final bool favorite;
  final VoidCallback onTap;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final document = asset.document;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: selected
            ? (isDark
                ? ArvelaColors.surfaceDarkContainer
                : ArvelaColors.primaryContainer.withValues(alpha: 0.35))
            : (isDark ? ArvelaColors.surfaceDark : ArvelaColors.surfaceLight),
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        border: Border.all(
          color: selected
              ? ArvelaColors.primary
              : (isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight),
          width: selected ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: selected
                      ? ArvelaColors.primary.withValues(alpha: 0.12)
                      : (isDark ? ArvelaColors.slate800 : ArvelaColors.slate100),
                  borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                ),
                child: Icon(
                  familyCategoryIcon(document.category),
                  size: 17,
                  color: selected
                      ? ArvelaColors.primary
                      : (isDark ? ArvelaColors.slate400 : ArvelaColors.slate600),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      document.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        color: selected
                            ? (isDark ? ArvelaColors.white : ArvelaColors.slate900)
                            : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${familyCategoryLabel(document.category)} · ${document.types.length} type${document.types.length == 1 ? '' : 's'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                tooltip: favorite ? 'Remove favorite' : 'Add favorite',
                onPressed: onFavorite,
                icon: Icon(
                  favorite ? Icons.star : Icons.star_outline,
                  size: 19,
                  color: favorite
                      ? const Color(0xFFEAB308)
                      : (isDark ? ArvelaColors.slate500 : ArvelaColors.slate400),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class FamilyCard extends StatelessWidget {
  const FamilyCard({
    super.key,
    required this.asset,
    required this.mesh,
    required this.selected,
    required this.favorite,
    required this.onTap,
    required this.onFavorite,
  });

  final FamilyAssetFile asset;
  final FamilyEvaluatedMesh mesh;
  final bool selected;
  final bool favorite;
  final VoidCallback onTap;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final document = asset.document;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: selected
          ? (isDark
              ? ArvelaColors.surfaceDarkContainer
              : ArvelaColors.primaryContainer.withValues(alpha: 0.35))
          : (isDark ? ArvelaColors.surfaceDark : ArvelaColors.surfaceLight),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        side: BorderSide(
          color: selected
              ? ArvelaColors.primary
              : (isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight),
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: Container(
                      color: isDark
                          ? ArvelaColors.surfaceDarkContainer.withValues(alpha: 0.5)
                          : ArvelaColors.canvasLight,
                      child: CustomPaint(
                        painter: FamilyLibraryPreviewPainter(
                          mesh: mesh,
                          isDark: isDark,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: favorite ? 'Remove favorite' : 'Add favorite',
                      onPressed: onFavorite,
                      icon: Icon(
                        favorite ? Icons.star : Icons.star_outline,
                        size: 19,
                        color: favorite ? const Color(0xFFEAB308) : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    document.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${familyCategoryLabel(document.category)} · ${document.types.length} type${document.types.length == 1 ? '' : 's'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EmptyLibraryState extends StatelessWidget {
  const EmptyLibraryState({
    super.key,
    required this.preferencesLoaded,
    required this.onClear,
  });

  final bool preferencesLoaded;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              preferencesLoaded ? Icons.search_off : Icons.hourglass_empty,
              size: 40,
              color: isDark ? ArvelaColors.slate500 : ArvelaColors.slate400,
            ),
            const SizedBox(height: 10),
            Text(
              preferencesLoaded ? 'No matching families' : 'Loading library...',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? ArvelaColors.slate300 : ArvelaColors.slate700,
              ),
            ),
            if (preferencesLoaded) ...<Widget>[
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: onClear,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                    color:
                        isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                  ),
                ),
                child: const Text('Clear filters', style: TextStyle(fontSize: 13)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class NoSelectionState extends StatelessWidget {
  const NoSelectionState({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Text(
        'Choose a family to inspect and place.',
        style: TextStyle(color: ArvelaColors.slate500),
      ),
    );
  }
}

final class PreviewFaceData {
  const PreviewFaceData({
    required this.indices,
    required this.depth,
    required this.illumination,
  });

  final List<int> indices;
  final double depth;
  final double illumination;
}

/// Clean CAD solid geometry painter with subtle architectural edges and directional lighting.
class FamilyLibraryPreviewPainter extends CustomPainter {
  const FamilyLibraryPreviewPainter({
    required this.mesh,
    this.isDark = false,
  });

  final FamilyEvaluatedMesh mesh;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (mesh.vertices.isEmpty ||
        mesh.faces.isEmpty ||
        size.width <= 2 ||
        size.height <= 2) {
      return;
    }

    // 1. Project 3D vertices to axonometric 2D screen coordinates
    final projected = <Offset>[
      for (final vertex in mesh.vertices)
        Offset(
          vertex.x - vertex.z * 0.50,
          -vertex.y + (vertex.x * 0.22 + vertex.z * 0.25),
        ),
    ];

    final minX = projected.map((point) => point.dx).reduce(math.min);
    final maxX = projected.map((point) => point.dx).reduce(math.max);
    final minY = projected.map((point) => point.dy).reduce(math.min);
    final maxY = projected.map((point) => point.dy).reduce(math.max);

    final spanX = math.max(maxX - minX, 0.05);
    final spanY = math.max(maxY - minY, 0.05);
    const padding = 16.0;
    final scale = math.max(
      0.01,
      math.min(
            (size.width - padding * 2) / spanX,
            (size.height - padding * 2) / spanY,
          ) *
          0.82,
    );

    final centerX = (minX + maxX) * 0.5;
    final centerY = (minY + maxY) * 0.5;
    final origin = Offset(
      size.width * 0.5 - centerX * scale,
      size.height * 0.5 - centerY * scale,
    );

    Offset screen(int index) => Offset(
          origin.dx + projected[index].dx * scale,
          origin.dy + projected[index].dy * scale,
        );

    // Directional light vector pointing down-right-forward
    const lightDirX = 0.577;
    const lightDirY = 0.577;
    const lightDirZ = 0.577;

    final faceDataList = <PreviewFaceData>[];
    for (final face in mesh.faces) {
      if (face.indices.length < 3) continue;

      // Calculate face center depth for painter's algorithm back-to-front sorting
      var avgZ = 0.0;
      var avgX = 0.0;
      var avgY = 0.0;
      for (final index in face.indices) {
        final v = mesh.vertices[index];
        avgX += v.x;
        avgY += v.y;
        avgZ += v.z;
      }
      final invCount = 1.0 / face.indices.length;
      avgX *= invCount;
      avgY *= invCount;
      avgZ *= invCount;
      final depth = avgY * 1.5 - avgZ + avgX * 0.5;

      // Calculate Newell normal vector for directional shading
      var nx = 0.0;
      var ny = 0.0;
      var nz = 0.0;
      for (var i = 0; i < face.indices.length; i++) {
        final current = mesh.vertices[face.indices[i]];
        final next = mesh.vertices[face.indices[(i + 1) % face.indices.length]];
        nx += (current.y - next.y) * (current.z + next.z);
        ny += (current.z - next.z) * (current.x + next.x);
        nz += (current.x - next.x) * (current.y + next.y);
      }
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      final illumination = len > 0.0001
          ? ((nx / len * lightDirX +
                          ny / len * lightDirY +
                          nz / len * lightDirZ)
                      .clamp(-1.0, 1.0) +
                  1.0) *
              0.5
          : 0.5;

      faceDataList.add(
        PreviewFaceData(
          indices: face.indices,
          depth: depth,
          illumination: illumination,
        ),
      );
    }

    // Sort back-to-front (smaller depth first)
    faceDataList.sort((a, b) => a.depth.compareTo(b.depth));

    final baseShade = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final litShade = isDark ? const Color(0xFF64748B) : const Color(0xFFFFFFFF);

    final fillPaint = Paint()..style = PaintingStyle.fill;
    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = isDark ? const Color(0xFF1E293B) : const Color(0xFF94A3B8);

    // 2. Draw ground shadow / base plane footprint
    final groundPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = isDark
          ? const Color(0x22000000)
          : ArvelaColors.primary.withValues(alpha: 0.06);

    final groundPath = Path();
    final lowestY = mesh.vertices.map((v) => v.y).reduce(math.min);
    final groundIndices = <int>[];
    for (var i = 0; i < mesh.vertices.length; i++) {
      if ((mesh.vertices[i].y - lowestY).abs() < 0.005) {
        groundIndices.add(i);
      }
    }
    if (groundIndices.length >= 3) {
      final first = screen(groundIndices.first);
      groundPath.moveTo(first.dx, first.dy);
      for (var i = 1; i < groundIndices.length; i++) {
        final pt = screen(groundIndices[i]);
        groundPath.lineTo(pt.dx, pt.dy);
      }
      groundPath.close();
      canvas.drawPath(groundPath, groundPaint);
    }

    final footprintRect = Rect.fromCenter(
      center: Offset(size.width * 0.5, size.height * 0.85),
      width: size.width * 0.65,
      height: 10,
    );
    canvas.drawOval(
      footprintRect,
      groundPaint,
    );

    // 3. Draw sorted solid faces with fine architectural edges
    for (final faceData in faceDataList) {
      final path = Path();
      final first = screen(faceData.indices.first);
      path.moveTo(first.dx, first.dy);
      for (var i = 1; i < faceData.indices.length; i++) {
        final pt = screen(faceData.indices[i]);
        path.lineTo(pt.dx, pt.dy);
      }
      path.close();

      fillPaint.color = Color.lerp(baseShade, litShade, faceData.illumination)!;
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, edgePaint);
    }
  }

  @override
  bool shouldRepaint(covariant FamilyLibraryPreviewPainter oldDelegate) =>
      oldDelegate.mesh != mesh || oldDelegate.isDark != isDark;
}
