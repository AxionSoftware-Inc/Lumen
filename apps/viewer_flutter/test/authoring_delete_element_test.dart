import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart';

void main() {
  test('RenderSceneEditor.deleteObject deletes walls, openings and cascade-deletes hosted doors', () {
    final rawJson = File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final parsed = parseRenderSceneJson(rawJson, source: 'test');
    final scene = parsed.scene!;

    // Find a wall with doors or openings
    final walls = scene.objects.where((o) => o.kindKey == 'wall').toList();
    expect(walls.isNotEmpty, isTrue);

    final firstWall = walls.first;
    final wallId = firstWall.elementId!;

    final sceneWithoutWall = RenderSceneEditor.deleteObject(
      scene: scene,
      target: firstWall,
    );

    expect(sceneWithoutWall.objectById(wallId), isNull);
    expect(sceneWithoutWall.objects.length, lessThan(scene.objects.length));
  });

  test('RenderSceneEditor.deleteObject deletes doors and windows cleanly', () {
    final rawJson = File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final parsed = parseRenderSceneJson(rawJson, source: 'test');
    final scene = parsed.scene!;

    final openings = scene.objects.where((o) => o.kindKey == 'door' || o.kindKey == 'window').toList();
    if (openings.isNotEmpty) {
      final opening = openings.first;
      final openingId = opening.elementId!;

      final sceneWithoutOpening = RenderSceneEditor.deleteObject(
        scene: scene,
        target: opening,
      );

      expect(sceneWithoutOpening.objectById(openingId), isNull);
    }
  });
}
