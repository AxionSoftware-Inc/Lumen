import '../../../../core/application/render_scene/render_scene_models.dart';
import 'bim_export_models.dart';

/// AutoCAD DXF vector drawing exporter for Arvela BIM floor plans and wireframes.
class BimDxfExporter {
  const BimDxfExporter();

  /// Generates standard ASCII DXF format string from [scene].
  String export({
    required RenderScene scene,
    required BimExportConfiguration config,
    Set<int>? selectedElementIds,
    int? activeLevelId,
  }) {
    final buffer = StringBuffer();
    final scale = config.unit.scaleFromMeters;

    // AutoCAD INSUNITS: 4 = Millimeters, 5 = Centimeters, 6 = Meters
    final insunits = switch (config.unit) {
      BimExportUnit.millimeters => 4,
      BimExportUnit.centimeters => 5,
      BimExportUnit.meters => 6,
    };

    // Header section
    buffer.write('''0
SECTION
2
HEADER
9
\$ACADVER
1
AC1015
9
\$INSUNITS
70
$insunits
0
ENDSEC
''');

    // Tables section with BIM layers
    buffer.write('''0
SECTION
2
TABLES
0
TABLE
2
LAYER
70
8
0
LAYER
2
0
70
0
62
7
6
CONTINUOUS
0
LAYER
2
WALLS
70
0
62
1
6
CONTINUOUS
0
LAYER
2
DOORS
70
0
62
3
6
CONTINUOUS
0
LAYER
2
WINDOWS
70
0
62
4
6
CONTINUOUS
0
LAYER
2
SLABS
70
0
62
8
6
CONTINUOUS
0
LAYER
2
ROOFS
70
0
62
5
6
CONTINUOUS
0
LAYER
2
GRIDS
70
0
62
9
6
CONTINUOUS
0
LAYER
2
FURNITURE
70
0
62
2
6
CONTINUOUS
0
ENDTAB
0
ENDSEC
''');

    // Entities section
    buffer.write('''0
SECTION
2
ENTITIES
''');

    for (final obj in scene.objects) {
      if (config.scope == BimExportScope.selectedOnly &&
          selectedElementIds != null &&
          (obj.elementId == null || !selectedElementIds.contains(obj.elementId))) {
        continue;
      }
      if (config.scope == BimExportScope.activeLevel &&
          activeLevelId != null &&
          obj.levelId != null &&
          obj.levelId != activeLevelId) {
        continue;
      }

      final layer = _layerForKind(obj.kind);

      // Write feature edges if present (highest fidelity BIM lines)
      if (obj.featureEdges.isNotEmpty) {
        for (final edge in obj.featureEdges) {
          if (!edge.isFinite) continue;
          final start = edge.start;
          final end = edge.end;
          final z1 = config.dxf2DOnly ? 0.0 : start.z * scale;
          final z2 = config.dxf2DOnly ? 0.0 : end.z * scale;

          buffer.write('''0
LINE
8
$layer
10
${(start.x * scale).toStringAsFixed(4)}
20
${(start.y * scale).toStringAsFixed(4)}
30
${z1.toStringAsFixed(4)}
11
${(end.x * scale).toStringAsFixed(4)}
21
${(end.y * scale).toStringAsFixed(4)}
31
${z2.toStringAsFixed(4)}
''');
        }
      } else {
        // Fall back to mesh triangle edges
        final mesh = obj.mesh;
        final positions = mesh.positions;
        final indices = mesh.indices;
        if (positions.isNotEmpty && indices.isNotEmpty) {
          for (var i = 0; i <= indices.length - 3; i += 3) {
            final p1 = positions[indices[i]];
            final p2 = positions[indices[i + 1]];
            final p3 = positions[indices[i + 2]];

            _writeDxfLine(buffer, layer, p1, p2, scale, config.dxf2DOnly);
            _writeDxfLine(buffer, layer, p2, p3, scale, config.dxf2DOnly);
            _writeDxfLine(buffer, layer, p3, p1, scale, config.dxf2DOnly);
          }
        }
      }
    }

    // End entities & file
    buffer.write('''0
ENDSEC
0
EOF
''');

    return buffer.toString();
  }

  void _writeDxfLine(
    StringBuffer buffer,
    String layer,
    RenderScenePoint p1,
    RenderScenePoint p2,
    double scale,
    bool is2D,
  ) {
    final z1 = is2D ? 0.0 : p1.z * scale;
    final z2 = is2D ? 0.0 : p2.z * scale;
    buffer.write('''0
LINE
8
$layer
10
${(p1.x * scale).toStringAsFixed(4)}
20
${(p1.y * scale).toStringAsFixed(4)}
30
${z1.toStringAsFixed(4)}
11
${(p2.x * scale).toStringAsFixed(4)}
21
${(p2.y * scale).toStringAsFixed(4)}
31
${z2.toStringAsFixed(4)}
''');
  }

  String _layerForKind(String kind) {
    final lower = kind.toLowerCase();
    if (lower.contains('wall')) return 'WALLS';
    if (lower.contains('door')) return 'DOORS';
    if (lower.contains('window')) return 'WINDOWS';
    if (lower.contains('slab') || lower.contains('floor')) return 'SLABS';
    if (lower.contains('roof')) return 'ROOFS';
    if (lower.contains('grid')) return 'GRIDS';
    if (lower.contains('furniture')) return 'FURNITURE';
    return '0';
  }
}
