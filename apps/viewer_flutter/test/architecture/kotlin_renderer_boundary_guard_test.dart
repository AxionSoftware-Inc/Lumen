import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Kotlin renderer modular boundaries', () {
    test('asset library is split into focused modules', () {
      final libraryDir = _kotlinRendererDir('library');
      for (final fileName in const <String>[
        'AssetLibraryModels.kt',
        'AssetCatalogRepository.kt',
        'AssetPlacementStore.kt',
        'AssetPrototypeLoader.kt',
        'AssetRenderSystem.kt',
        'SelectionOverlay.kt',
        'VisualizationAssetLibrary.kt',
      ]) {
        expect(
          File('${libraryDir.path}/$fileName').existsSync(),
          isTrue,
          reason: 'Expected renderer/library/$fileName to exist.',
        );
      }

      final coordinator =
          File('${libraryDir.path}/VisualizationAssetLibrary.kt');
      expect(
        coordinator.readAsLinesSync().length,
        lessThan(450),
        reason: 'VisualizationAssetLibrary.kt must stay a thin coordinator.',
      );
    });

    test('channel bridges are split across four dedicated bridges', () {
      final viewportDir = _kotlinRendererDir('viewport');
      for (final fileName in const <String>[
        'LightingChannelBridge.kt',
        'MaterialChannelBridge.kt',
        'NavigationChannelBridge.kt',
        'LibraryChannelBridge.kt',
        'VisualizationChannelBridge.kt',
      ]) {
        expect(
          File('${viewportDir.path}/$fileName').existsSync(),
          isTrue,
          reason: 'Expected renderer/viewport/$fileName to exist.',
        );
      }

      final coordinator =
          File('${viewportDir.path}/VisualizationChannelBridge.kt');
      expect(
        coordinator.readAsLinesSync().length,
        lessThan(120),
        reason: 'VisualizationChannelBridge.kt must stay a thin coordinator.',
      );

      final navBridge =
          File('${viewportDir.path}/NavigationChannelBridge.kt')
              .readAsStringSync();
      expect(navBridge, isNot(contains('"libraryGetState"')));
      expect(navBridge, isNot(contains('"librarySetMode"')));
      expect(navBridge, isNot(contains('"libraryState"')));

      final libraryBridge =
          File('${viewportDir.path}/LibraryChannelBridge.kt')
              .readAsStringSync();
      expect(libraryBridge, contains('lumen/visualization_library/'));
      expect(libraryBridge, contains('"libraryGetState"'));
      expect(libraryBridge, contains('"librarySetMode"'));
    });

    test('VisualizationSampleView delegates lifecycle and environment concerns',
        () {
      final viewportDir = _kotlinRendererDir('viewport');
      for (final fileName in const <String>[
        'SceneLifecycle.kt',
        'ViewportFrameScheduler.kt',
        'ModelTransformStore.kt',
        'SceneEnvironmentCoordinator.kt',
        'VisualizationSampleView.kt',
      ]) {
        expect(
          File('${viewportDir.path}/$fileName').existsSync(),
          isTrue,
          reason: 'Expected renderer/viewport/$fileName to exist.',
        );
      }

      final sampleView =
          File('${viewportDir.path}/VisualizationSampleView.kt');
      expect(
        sampleView.readAsLinesSync().length,
        lessThan(600),
        reason:
            'VisualizationSampleView.kt must remain a lean composition root.',
      );
    });
  });
}

Directory _kotlinRendererDir(String subdir) {
  final packageLocal = Directory(
    'android/app/src/main/kotlin/com/example/viewer_flutter/renderer/$subdir',
  );
  if (packageLocal.existsSync()) return packageLocal.absolute;

  final repoLocal = Directory(
    'apps/viewer_flutter/android/app/src/main/kotlin/com/example/viewer_flutter/renderer/$subdir',
  );
  if (repoLocal.existsSync()) return repoLocal.absolute;

  throw StateError('Could not locate Kotlin renderer/$subdir directory.');
}
