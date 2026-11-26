import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_element_creation_gateway.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/authoring_command_service.dart';
import 'package:viewer_flutter/src/features/authoring/application/unified_scene_mutation_coordinator.dart';

class _FakeCreationGateway implements ViewerElementCreationGateway {
  @override
  int? get lastCreatedElementId => 42;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

RenderScene _makeEmptyScene() {
  final result = parseRenderSceneJson(
    jsonEncode(<String, Object?>{
      'scene_version': 1,
      'units': 'metric',
      'coordinate_system': 'X/Y plan, Z up',
      'object_count': 0,
      'vertex_count': 0,
      'index_count': 0,
      'bounds': <String, Object?>{
        'min': <String, double>{'x': -10, 'y': -10, 'z': 0},
        'max': <String, double>{'x': 10, 'y': 10, 'z': 3},
      },
      'levels': const <Object?>[],
      'materials': const <Object?>[],
      'sections': const <Object?>[],
      'objects': const <Object?>[],
    }),
    source: 'unified scene mutation coordinator test',
  );
  return result.scene!;
}

void main() {
  test('routes to engineAction when engine-backed mode is active', () async {
    final emptyScene = _makeEmptyScene();
    var engineCalled = false;
    var fallbackCalled = false;
    String? appliedMessage;
    int? selectedId;

    final commands = AuthoringCommandService(
      ports: () => null,
      creationGateway: () => _FakeCreationGateway(),
      engineEnabled: () => true,
    );

    final coordinator = UnifiedSceneMutationCoordinator(
      isEngineBacked: () => true,
      commands: commands,
      applyEngineResult: (
        result, {
        required String message,
        int? revealElementId,
        int? selectElementId,
      }) async {
        appliedMessage = message;
        selectedId = selectElementId;
      },
      applyFallbackScene: (
        scene, {
        required String message,
        bool authoritative = false,
        int? revealElementId,
        int? selectElementId,
      }) async {
        fallbackCalled = true;
      },
    );

    final ok = await coordinator.execute(
      scene: emptyScene,
      message: 'Created',
      engineAction: (_) async {
        engineCalled = true;
        return RenderSceneLoadResult(
          scene: emptyScene,
          warnings: const <String>[],
          errors: const <String>[],
        );
      },
      fallbackAction: (s) => s,
      selectElementId: (c) => c.lastCreatedElementId,
    );

    expect(ok, isTrue);
    expect(engineCalled, isTrue);
    expect(fallbackCalled, isFalse);
    expect(appliedMessage, 'Created');
    expect(selectedId, 42);
  });

  test('routes to fallbackAction when engine-backed mode is inactive', () async {
    final emptyScene = _makeEmptyScene();
    var engineCalled = false;
    var fallbackCalled = false;
    bool? wasAuthoritative;

    final commands = AuthoringCommandService(
      ports: () => null,
      creationGateway: () => null,
      engineEnabled: () => false,
    );

    final coordinator = UnifiedSceneMutationCoordinator(
      isEngineBacked: () => false,
      commands: commands,
      applyEngineResult: (
        result, {
        required String message,
        int? revealElementId,
        int? selectElementId,
      }) async {},
      applyFallbackScene: (
        scene, {
        required String message,
        bool authoritative = false,
        int? revealElementId,
        int? selectElementId,
      }) async {
        fallbackCalled = true;
        wasAuthoritative = authoritative;
      },
    );

    final ok = await coordinator.execute(
      scene: emptyScene,
      message: 'Fallback updated',
      engineAction: (_) async {
        engineCalled = true;
        return RenderSceneLoadResult(
          scene: emptyScene,
          warnings: const <String>[],
          errors: const <String>[],
        );
      },
      fallbackAction: (s) => s,
      authoritativeFallback: true,
    );

    expect(ok, isTrue);
    expect(engineCalled, isFalse);
    expect(fallbackCalled, isTrue);
    expect(wasAuthoritative, isTrue);
  });
}
