import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_ground_helper.dart';

void main() {
  test('RenderSceneEditor.deleteObject preserves walls and levels when deleting ground plane', () {
    final rawJson = File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final parsed = parseRenderSceneJson(rawJson, source: 'test');
    final baseScene = parsed.scene!;

    // 1. Add default ground plane
    final sceneWithGround = RenderSceneGroundHelper.ensureDefaultGround(baseScene);
    final ground = RenderSceneGroundHelper.findGround(sceneWithGround);
    expect(ground, isNotNull);
    expect(RenderSceneGroundHelper.hasGround(sceneWithGround), isTrue);

    final initialWallCount = sceneWithGround.objects.where((o) => o.kindKey == 'wall').length;
    final initialLevelCount = sceneWithGround.levels.length;
    final firstWallBefore = sceneWithGround.objects.firstWhere((o) => o.kindKey == 'wall');

    // 2. Delete ground plane
    final sceneAfterGroundDelete = RenderSceneEditor.deleteObject(
      scene: sceneWithGround,
      target: ground!,
    );

    // 3. Ground plane must be gone
    expect(RenderSceneGroundHelper.findGround(sceneAfterGroundDelete), isNull);
    expect(RenderSceneGroundHelper.hasGround(sceneAfterGroundDelete), isFalse);

    // 4. Walls and levels must remain identical and preserved
    final wallCountAfter = sceneAfterGroundDelete.objects.where((o) => o.kindKey == 'wall').length;
    expect(wallCountAfter, equals(initialWallCount));
    expect(sceneAfterGroundDelete.levels.length, equals(initialLevelCount));

    final firstWallAfter = sceneAfterGroundDelete.objects.firstWhere((o) => o.kindKey == 'wall');
    expect(firstWallAfter.mesh.hasGeometry, isTrue);
    expect(firstWallAfter.mesh.positions.length, equals(firstWallBefore.mesh.positions.length));
    expect(firstWallAfter.bounds.min.z, equals(firstWallBefore.bounds.min.z));
    expect(firstWallAfter.bounds.max.z, equals(firstWallBefore.bounds.max.z));

    // 5. ensureDefaultGround with userDeletedGround: true must respect deletion
    final respectedScene = RenderSceneGroundHelper.ensureDefaultGround(
      sceneAfterGroundDelete,
      userDeletedGround: true,
    );
    expect(RenderSceneGroundHelper.hasGround(respectedScene), isFalse);
  });
}
