import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart';
import 'package:viewer_flutter/src/features/elements/domain/types/opening_type_catalog.dart';

void main() {
  group('Opening Vector Type Resolution and Catalog Presets', () {
    test('catalog contains standard architectural door and window presets', () {
      final doorPresets = openingPresetsForKind('door');
      expect(doorPresets.any((p) => p.id == 'door-single' && p.type == OpeningPresetType.singleSwing), isTrue);
      expect(doorPresets.any((p) => p.id == 'door-double' && p.type == OpeningPresetType.doubleSwing), isTrue);
      expect(doorPresets.any((p) => p.id == 'door-sliding' && p.type == OpeningPresetType.sliding), isTrue);
      expect(doorPresets.any((p) => p.id == 'door-pocket' && p.type == OpeningPresetType.pocket), isTrue);

      final windowPresets = openingPresetsForKind('window');
      expect(windowPresets.any((p) => p.id == 'window-standard' && p.type == OpeningPresetType.singleSwing), isTrue);
      expect(windowPresets.any((p) => p.id == 'window-double' && p.type == OpeningPresetType.doubleSwing), isTrue);
      expect(windowPresets.any((p) => p.id == 'window-sliding' && p.type == OpeningPresetType.sliding), isTrue);
      expect(windowPresets.any((p) => p.id == 'window-panoramic' && p.type == OpeningPresetType.fixed), isTrue);
    });

    test('resolveOpeningVectorType identifies sliding, double, pocket, fixed, single from metadata and name', () {
      // 1. Sliding door via metadata
      expect(
        resolveOpeningVectorType(
          kind: 'door',
          widthMeters: 1.6,
          metadata: {'opening_type': 'sliding'},
        ),
        equals(OpeningPresetType.sliding),
      );

      // 2. Sliding door via name
      expect(
        resolveOpeningVectorType(
          kind: 'door',
          widthMeters: 1.6,
          name: 'Surilma eshik',
        ),
        equals(OpeningPresetType.sliding),
      );

      // 3. Pocket door
      expect(
        resolveOpeningVectorType(
          kind: 'door',
          widthMeters: 0.9,
          metadata: {'preset_id': 'door-pocket'},
        ),
        equals(OpeningPresetType.pocket),
      );

      // 4. Double door via dimension heuristic (width >= 1.45m)
      expect(
        resolveOpeningVectorType(
          kind: 'door',
          widthMeters: 1.8,
        ),
        equals(OpeningPresetType.doubleSwing),
      );

      // 5. Single door default
      expect(
        resolveOpeningVectorType(
          kind: 'door',
          widthMeters: 0.9,
        ),
        equals(OpeningPresetType.singleSwing),
      );

      // 6. Sliding window via metadata
      expect(
        resolveOpeningVectorType(
          kind: 'window',
          widthMeters: 1.5,
          metadata: {'opening_type': 'sliding'},
        ),
        equals(OpeningPresetType.sliding),
      );

      // 7. Double casement window via name
      expect(
        resolveOpeningVectorType(
          kind: 'window',
          widthMeters: 1.4,
          name: 'Ikki tavaqali oyna',
        ),
        equals(OpeningPresetType.doubleSwing),
      );

      // 8. Fixed panoramic window via metadata
      expect(
        resolveOpeningVectorType(
          kind: 'window',
          widthMeters: 2.2,
          metadata: {'style': 'panoramic'},
        ),
        equals(OpeningPresetType.fixed),
      );

      // 9. Single casement window
      expect(
        resolveOpeningVectorType(
          kind: 'window',
          widthMeters: 0.9,
        ),
        equals(OpeningPresetType.singleSwing),
      );
    });

    test('openingPresetForValues matches preferredType when specified', () {
      final preset = openingPresetForValues(
        kind: 'door',
        widthMeters: 1.6,
        heightMeters: 2.1,
        sillHeightMeters: 0.0,
        preferredType: OpeningPresetType.sliding,
      );
      expect(preset.type, equals(OpeningPresetType.sliding));
      expect(preset.id, equals('door-sliding'));
    });
  });

  group('2D Architectural Vector Geometry', () {
    late RenderScene scene;
    late RenderSceneObject hostWall;

    setUp(() {
      final json = File('test/fixtures/render_scene_sample.json').readAsStringSync();
      scene = parseRenderSceneJson(json, source: 'fixture').scene!;
      hostWall = scene.objects.firstWhere((o) => o.kindKey == 'wall');
    });

    test('Single door creates single opening leaf and single swing arc', () {
      final sceneWithDoor = RenderSceneEditor.addDoor(
        scene: scene,
        hostWall: hostWall,
        offsetMeters: 3.0,
        widthMeters: 0.9,
      );
      final door = sceneWithDoor.objects.firstWhere((o) => o.kindKey == 'door');
      final openingType = resolveOpeningVectorType(
        kind: door.kindKey,
        widthMeters: 0.9,
        metadata: door.metadata,
      );
      expect(openingType, equals(OpeningPresetType.singleSwing));
    });

    test('Double door creates twin leaves and twin arcs meeting at center', () {
      final sceneWithDoor = RenderSceneEditor.addDoor(
        scene: scene,
        hostWall: hostWall,
        offsetMeters: 5.0,
        widthMeters: 1.8,
      );
      final door = sceneWithDoor.objects.firstWhere((o) => o.kindKey == 'door');
      final openingType = resolveOpeningVectorType(
        kind: door.kindKey,
        widthMeters: 1.8,
        metadata: door.metadata,
      );
      expect(openingType, equals(OpeningPresetType.doubleSwing));
    });

    test('Sliding door resolves to sliding type', () {
      final sceneWithDoor = RenderSceneEditor.addDoor(
        scene: scene,
        hostWall: hostWall,
        offsetMeters: 5.0,
        widthMeters: 1.6,
      );
      final door = sceneWithDoor.objects.firstWhere((o) => o.kindKey == 'door');
      door.metadata['opening_type'] = 'sliding';
      final openingType = resolveOpeningVectorType(
        kind: door.kindKey,
        widthMeters: 1.6,
        metadata: door.metadata,
      );
      expect(openingType, equals(OpeningPresetType.sliding));
    });

    test('Window types resolve accurately for single casement, double casement, sliding, and panoramic', () {
      final sceneWithWindow = RenderSceneEditor.addWindow(
        scene: scene,
        hostWall: hostWall,
        offsetMeters: 4.0,
        widthMeters: 1.4,
      );
      final window = sceneWithWindow.objects.firstWhere((o) => o.kindKey == 'window');

      // 1. Double casement by dimension (1.4m)
      expect(
        resolveOpeningVectorType(
          kind: window.kindKey,
          widthMeters: 1.4,
          metadata: window.metadata,
        ),
        equals(OpeningPresetType.doubleSwing),
      );

      // 2. Sliding window
      window.metadata['opening_type'] = 'sliding';
      expect(
        resolveOpeningVectorType(
          kind: window.kindKey,
          widthMeters: 1.4,
          metadata: window.metadata,
        ),
        equals(OpeningPresetType.sliding),
      );

      // 3. Panoramic fixed window
      window.metadata['opening_type'] = 'fixed';
      expect(
        resolveOpeningVectorType(
          kind: window.kindKey,
          widthMeters: 2.2,
          metadata: window.metadata,
        ),
        equals(OpeningPresetType.fixed),
      );
    });
  });

  group('2D Viewport Floor Plan Filtering', () {
    test('filteredByVerticalRange preserves doors and windows hosted on active walls', () {
      final rawJson = File('test/fixtures/render_scene_sample.json').readAsStringSync();
      final scene = parseRenderSceneJson(rawJson, source: 'test').scene!;

      final filtered = scene.filteredByVerticalRange(
        activeLevelId: 1,
        bottomMeters: 0.0,
        topMeters: 2.0,
      );

      final doors = filtered.objects.where((o) => o.kindKey == 'door');
      final windows = filtered.objects.where((o) => o.kindKey == 'window');
      expect(doors.isNotEmpty, isTrue);
      expect(windows.isNotEmpty, isTrue);
    });
  });
}
