import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/plugins/architectural_style_renderer/architectural_drawing_renderer.dart';
import 'package:viewer_flutter/src/plugins/architectural_style_renderer/architectural_style_plugin.dart';

class CountingCanvas implements Canvas {
  int drawLineCount = 0;
  List<(Offset, Offset)> lines = [];

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) {
    drawLineCount++;
    lines.add((p1, p2));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('Analyze real scene occlusion', () async {
    final file = File('assets/render_scene.json');
    final jsonStr = await file.readAsString();
    final parsed = parseRenderSceneJson(jsonStr, source: 'assets/render_scene.json');
    final scene = parsed.scene!;
    print('Scene objects count: ${scene.objects.length}');
    for (final o in scene.objects) {
      print('  Object #${o.elementId} kind=${o.kindKey} meshPos=${o.mesh.positions.length} featureEdges=${o.featureEdges.length}');
    }

    final camera = RenderSceneCameraState(
      center: scene.bounds.center,
      distance: 25.0,
      pitchRadians: 0.45,
      yawRadians: 0.78,
      zoomScale: 1.0,
    );

    const renderer = ArchitecturalDrawingRenderer();
    const options = ArchitecturalStyleOptions.shadedEdgesPreset;

    final canvas = CountingCanvas();
    const size = Size(1920, 1080);

    renderer.paintDrawing(
      canvas: canvas,
      targetSize: size,
      scene: scene,
      camera: camera,
      options: options,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
    );

    expect(canvas.drawLineCount, lessThan(100));
  });
}
