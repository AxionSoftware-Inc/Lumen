import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/gltf/gltf_document.dart';

void main() {
  test('bundled bedroom GLB contains importable geometry', () async {
    final bytes = await File('assets/visualization/bedroom_interior.glb').readAsBytes();
    final scene = GltfDocument.fromBytes(bytes, defaultName: 'Bedroom');

    expect(scene.elements, isNotEmpty);
    expect(scene.elements.expand((element) => element.indices).length, greaterThan(1000));
    expect(scene.elements.every((element) => element.vertices.isNotEmpty), isTrue);
  });
}
