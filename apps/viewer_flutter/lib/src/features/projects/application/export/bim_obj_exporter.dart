import '../../../../core/application/render_scene/render_scene_models.dart';
import 'bim_export_models.dart';

/// Wavefront OBJ 3D mesh exporter for Arvela BIM models.
class BimObjExporter {
  const BimObjExporter();

  /// Generates a valid Wavefront OBJ file content string from [scene].
  String export({
    required RenderScene scene,
    required BimExportConfiguration config,
    Set<int>? selectedElementIds,
    int? activeLevelId,
  }) {
    final buffer = StringBuffer();
    final scale = config.unit.scaleFromMeters;

    buffer.writeln('# Arvela BIM Wavefront OBJ Exporter');
    buffer.writeln('# Exported: ${DateTime.now().toUtc().toIso8601String()}');
    buffer.writeln('# Units: ${config.unit.label} (scale factor: $scale)');
    buffer.writeln();

    int vertexOffset = 1;
    int normalOffset = 1;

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

      final mesh = obj.mesh;
      if (mesh.positions.isEmpty || mesh.indices.isEmpty) {
        continue;
      }

      final cleanName = '${obj.kind}_${obj.elementId ?? 'elem'}'
          .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');

      buffer.writeln('o $cleanName');
      buffer.writeln('g ${obj.kind}_${obj.elementId ?? 'elem'}');

      // Write vertices
      for (final p in mesh.positions) {
        final x = (p.x * scale).toStringAsFixed(4);
        final y = (p.y * scale).toStringAsFixed(4);
        final z = (p.z * scale).toStringAsFixed(4);
        buffer.writeln('v $x $y $z');
      }

      // Write normals if requested and available
      final writeNormals =
          config.includeNormals && mesh.normals != null && mesh.normals!.isNotEmpty;
      if (writeNormals) {
        for (final n in mesh.normals!) {
          final nx = n.x.toStringAsFixed(4);
          final ny = n.y.toStringAsFixed(4);
          final nz = n.z.toStringAsFixed(4);
          buffer.writeln('vn $nx $ny $nz');
        }
      }

      // Write faces (1-indexed)
      final indices = mesh.indices;
      for (var i = 0; i <= indices.length - 3; i += 3) {
        final i1 = indices[i] + vertexOffset;
        final i2 = indices[i + 1] + vertexOffset;
        final i3 = indices[i + 2] + vertexOffset;

        if (writeNormals) {
          final n1 = indices[i] + normalOffset;
          final n2 = indices[i + 1] + normalOffset;
          final n3 = indices[i + 2] + normalOffset;
          buffer.writeln('f $i1//$n1 $i2//$n2 $i3//$n3');
        } else {
          buffer.writeln('f $i1 $i2 $i3');
        }
      }

      vertexOffset += mesh.positions.length;
      if (writeNormals) {
        normalOffset += mesh.normals!.length;
      }
      buffer.writeln();
    }

    return buffer.toString();
  }
}
