import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:viewer_flutter/src/family_authoring/family_authoring_module.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/catalog/built_in_family_catalog.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/application/viewport/viewer_viewport_scene_policy.dart';

void main() {
  test('starter family is an independent parametric document', () {
    final family = FamilyDocument.starter(
      name: 'Column Family',
      category: FamilyCategory.column,
    );
    final restored = FamilyDocument.fromJson(family.toJson());

    expect(restored, isNotNull);
    expect(restored!.name, 'Column Family');
    expect(restored.category, FamilyCategory.column);
    expect(
      restored.parameters.map((item) => item.id),
      containsAll(<String>['width', 'depth', 'height']),
    );
    expect(restored.types.single.values['width'], 1.0);
    expect(restored.features.single.kind, FamilyFeatureKind.box);
    expect(restored.features.single.parameters['width'], 'width');
  });

  test('profile and extrude remain independent from project geometry', () {
    final starter = FamilyDocument.starter();
    const sketch = FamilySketch(
      id: 'sketch-triangle',
      name: 'Triangle profile',
      plane: FamilySketchPlane.xy,
      closed: true,
      points: <FamilySketchPoint>[
        FamilySketchPoint(x: -1, y: 0),
        FamilySketchPoint(x: 1, y: 0),
        FamilySketchPoint(x: 0, y: 2),
      ],
    );
    final document = starter.copyWith(
      sketches: const <FamilySketch>[sketch],
      parameters: <FamilyParameterDefinition>[
        ...starter.parameters,
        const FamilyParameterDefinition(
          id: 'extrusionDepth',
          label: 'Extrusion depth',
          kind: FamilyParameterKind.length,
          defaultValue: 1.0,
        ),
      ],
      types: <FamilyTypeDefinition>[
        starter.types.single.copyWith(
          values: <String, Object?>{
            ...starter.types.single.values,
            'extrusionDepth': 2.5,
          },
        ),
      ],
      features: <FamilyFeature>[
        ...starter.features,
        const FamilyFeature(
          id: 'feature-profile',
          kind: FamilyFeatureKind.profile,
          inputs: <String>['sketch-triangle'],
          parameters: <String, Object?>{'profileId': 'sketch-triangle'},
        ),
        const FamilyFeature(
          id: 'feature-extrude',
          kind: FamilyFeatureKind.extrude,
          inputs: <String>['sketch-triangle'],
          parameters: <String, Object?>{
            'profileId': 'sketch-triangle',
            'depth': 'extrusionDepth',
          },
        ),
      ],
    );
    final restored = FamilyDocument.fromJson(document.toJson());

    expect(restored, isNotNull);
    final shape = FamilyGeometryEvaluator.evaluate(
      restored!,
      restored.types.single,
    );
    expect(shape.source, 'Triangle profile');
    expect(shape.profile, hasLength(3));
    expect(shape.depth, 2.5);
  });

  test('family type dimensions drive curated mesh geometry', () {
    final family = BuiltInFamilyCatalog.families.last;
    final sourceType = family.types.single;
    final type = sourceType.copyWith(values: <String, Object?>{
      ...sourceType.values,
      'width': 3.2,
      'depth': 1.1,
      'height': 2.0,
    });
    final mesh = FamilyGeometryEvaluator.evaluateMesh(family, type);
    final xs = mesh.vertices.map((vertex) => vertex.x);
    final ys = mesh.vertices.map((vertex) => vertex.y);
    final zs = mesh.vertices.map((vertex) => vertex.z);
    expect(
        xs.reduce((a, b) => a > b ? a : b) - xs.reduce((a, b) => a < b ? a : b),
        closeTo(3.2, 1e-9));
    expect(
        ys.reduce((a, b) => a > b ? a : b) - ys.reduce((a, b) => a < b ? a : b),
        closeTo(2.0, 1e-9));
    expect(
        zs.reduce((a, b) => a > b ? a : b) - zs.reduce((a, b) => a < b ? a : b),
        closeTo(1.1, 1e-9));
  });

  test('family plan symbol is compact and independent from the 3D mesh', () {
    final family = BuiltInFamilyCatalog.families.last;
    final svg = FamilyPlanSymbolGenerator.svgFor(family, family.types.single);
    final paths = FamilyPlanSymbolPath.parse(svg);

    expect(svg, contains('<svg'));
    expect(svg, contains('data-family-category="furniture"'));
    expect(paths, isNotEmpty);
    expect(paths.expand((path) => path.commands), isNotEmpty);
    // The plan contract contains strokes only; no family feature vertices are
    // embedded in the instance symbol.
    expect(svg, isNot(contains('vertices')));
  });

  test('floor-plan scene keeps family bounds and SVG but drops its 3D mesh',
      () {
    final family = FamilyDocument.starter(
      name: 'Plan Column',
      category: FamilyCategory.column,
    );
    final svg = FamilyPlanSymbolGenerator.svgFor(family, family.types.single);
    final loaded = parseRenderSceneJson(jsonEncode(<String, Object?>{
      'scene_version': 1,
      'units': 'meters',
      'coordinate_system': 'X/Y plan, Z up',
      'levels': <Object?>[
        <String, Object?>{
          'level_id': 1,
          'name': 'Level 1',
          'elevation_meters': 0.0,
          'default_wall_height_meters': 3.0,
        },
      ],
      'materials': <Object?>[],
      'sections': <Object?>[],
      'objects': <Object?>[
        <String, Object?>{
          'element_id': 7,
          'kind': 'Column',
          'level_id': 1,
          'bounds': <String, Object?>{
            'min': <String, double>{'x': 0, 'y': 0, 'z': 0},
            'max': <String, double>{'x': 1, 'y': 1, 'z': 2},
          },
          'mesh': <String, Object?>{
            'positions': <Object?>[
              <String, double>{'x': 0, 'y': 0, 'z': 0},
              <String, double>{'x': 1, 'y': 0, 'z': 0},
              <String, double>{'x': 0, 'y': 1, 'z': 0},
            ],
            'indices': <int>[0, 1, 2],
          },
          'material_category': 'generic',
          'metadata': <String, Object?>{
            'family_asset_id': 'plan-column',
            'family_plan_svg': svg,
          },
        },
      ],
    }));
    final source = loaded.scene!;
    final plan = const ViewerViewportScenePolicy(
      projectionMode: RenderSceneProjectionMode.topDown,
      activeLevelId: 1,
    ).sceneForViewport(source);

    expect(source.objects.single.mesh.hasGeometry, isTrue);
    expect(plan.objects.single.mesh.hasGeometry, isFalse);
    expect(plan.objects.single.bounds.width, closeTo(1.0, 1e-9));
    expect(plan.objects.single.metadata['family_plan_svg'], svg);
  });

  test('family validation rejects an open profile used by a solid', () {
    final starter = FamilyDocument.starter();
    final document = starter.copyWith(
      sketches: const <FamilySketch>[
        FamilySketch(
          id: 'sketch-open',
          name: 'Open profile',
          plane: FamilySketchPlane.xy,
          points: <FamilySketchPoint>[
            FamilySketchPoint(x: 0, y: 0),
            FamilySketchPoint(x: 1, y: 0),
            FamilySketchPoint(x: 1, y: 1),
          ],
        ),
      ],
      features: <FamilyFeature>[
        ...starter.features,
        const FamilyFeature(
          id: 'feature-open-extrude',
          kind: FamilyFeatureKind.extrude,
          inputs: <String>['sketch-open'],
          parameters: <String, Object?>{'profileId': 'sketch-open'},
        ),
      ],
    );
    final validation = FamilyDocumentValidator.validate(document);

    expect(validation.isValid, isFalse);
    expect(validation.errors, contains('extrude requires a closed profile'));
  });

  test('family evaluator emits isolated box, extrude and revolve meshes', () {
    final starter = FamilyDocument.starter();
    final box = FamilyGeometryEvaluator.evaluateMesh(
      starter,
      starter.types.single,
    );
    expect(box.vertices, hasLength(8));
    expect(box.faces, hasLength(6));

    const sketch = FamilySketch(
      id: 'sketch-mesh',
      name: 'Mesh profile',
      plane: FamilySketchPlane.xy,
      closed: true,
      points: <FamilySketchPoint>[
        FamilySketchPoint(x: 0, y: 0),
        FamilySketchPoint(x: 1, y: 0),
        FamilySketchPoint(x: 0.5, y: 2),
      ],
    );
    final extrude = starter.copyWith(
      sketches: const <FamilySketch>[sketch],
      features: <FamilyFeature>[
        ...starter.features,
        const FamilyFeature(
          id: 'feature-extrude-mesh',
          kind: FamilyFeatureKind.extrude,
          label: 'Extrude mesh profile',
          parameters: <String, Object?>{
            'profileId': 'sketch-mesh',
            'depth': 2.0,
          },
        ),
      ],
    );
    final extruded = FamilyGeometryEvaluator.evaluateMesh(
      extrude,
      extrude.types.single,
    );
    expect(extruded.vertices, hasLength(6));
    expect(extruded.faces, hasLength(5));

    final revolve = extrude.copyWith(features: <FamilyFeature>[
      ...extrude.features,
      const FamilyFeature(
        id: 'feature-revolve-mesh',
        kind: FamilyFeatureKind.revolve,
        label: 'Revolve mesh profile',
        parameters: <String, Object?>{'profileId': 'sketch-mesh'},
      ),
    ]);
    final revolved = FamilyGeometryEvaluator.evaluateMesh(
      revolve,
      revolve.types.single,
    );
    expect(revolved.vertices, hasLength(72));
    expect(revolved.faces, hasLength(48));

    final halfRevolve = extrude.copyWith(features: <FamilyFeature>[
      ...extrude.features,
      const FamilyFeature(
        id: 'feature-half-revolve-mesh',
        kind: FamilyFeatureKind.revolve,
        label: 'Half revolve mesh profile',
        parameters: <String, Object?>{
          'profileId': 'sketch-mesh',
          'angle': 180.0,
        },
      ),
    ]);
    final halfRevolved = FamilyGeometryEvaluator.evaluateMesh(
      halfRevolve,
      halfRevolve.types.single,
    );
    expect(halfRevolved.vertices, hasLength(39));
    expect(halfRevolved.faces, hasLength(24));
  });

  test('Blender OBJ import creates a centred, type-scalable mesh family', () {
    const obj = '''
# Blender-style Z-up cube in metres
v -1 -2 0
v 1 -2 0
v 1 2 0
v -1 2 0
v -1 -2 3
v 1 -2 3
v 1 2 3
v -1 2 3
f 1 2 3 4
f 5 8 7 6
f 1 5 6 2
f 2 6 7 3
f 3 7 8 4
f 5 1 4 8
''';
    final imported = FamilyMeshImporter.fromObjText(
      obj,
      name: 'Blender Chair.obj',
    );

    expect(imported.vertexCount, 8);
    expect(imported.faceCount, 6);
    expect(imported.document.category, FamilyCategory.genericModel);
    expect(FamilyDocumentValidator.validate(imported.document).isValid, isTrue);
    final mesh = FamilyGeometryEvaluator.evaluateMesh(
      imported.document,
      imported.document.types.single,
    );
    final xs = mesh.vertices.map((vertex) => vertex.x);
    final ys = mesh.vertices.map((vertex) => vertex.y);
    final zs = mesh.vertices.map((vertex) => vertex.z);
    expect(xs.reduce(math.max) - xs.reduce(math.min), closeTo(2.0, 1e-9));
    expect(ys.reduce(math.max) - ys.reduce(math.min), closeTo(3.0, 1e-9));
    expect(zs.reduce(math.max) - zs.reduce(math.min), closeTo(4.0, 1e-9));
    expect(ys.reduce(math.min), closeTo(0.0, 1e-9));
  });

  test('FBX import creates a centred, type-scalable mesh family', () {
    const fbx = '''
; FBX 7.4.0
Objects:  {
    Geometry: 1, "Geometry::Box", "Mesh" {
        Vertices: *12 {
            a: 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 2.0, 4.0, 0.0, 0.0, 4.0, 0.0
        }
        PolygonVertexIndex: *4 {
            a: 0, 1, 2, -4
        }
    }
    Model: 2, "Model::Chair", "Mesh" {
        Properties70:  {
            P: "Lcl Translation", "Lcl Translation", "", "A", 0.0, 0.0, 0.0
        }
    }
}
Connections:  {
    C: "OO", 1, 2
    C: "OO", 2, 0
}
''';
    final imported = FamilyMeshImporter.fromFbxBytes(
      Uint8List.fromList(utf8.encode(fbx)),
      name: 'FBX Chair.fbx',
    );

    expect(imported.vertexCount, 4);
    expect(imported.faceCount, 2);
    expect(imported.document.category, FamilyCategory.genericModel);
    expect(FamilyDocumentValidator.validate(imported.document).isValid, isTrue);
  });

  test('curated exterior column and cabinet contain usable project meshes', () {
    final families = BuiltInFamilyCatalog.families;
    expect(families, hasLength(23));
    expect(families.map((family) => family.id).toSet(), hasLength(23));
    expect(
      families.where((family) => family.category == FamilyCategory.column),
      hasLength(2),
    );
    expect(
      families.where((family) => family.category == FamilyCategory.door),
      hasLength(2),
    );
    expect(
      families.where((family) => family.category == FamilyCategory.window),
      hasLength(2),
    );
    expect(
      families.where((family) => family.category == FamilyCategory.wallSweep),
      hasLength(1),
    );
    expect(
      families.where((family) => family.category == FamilyCategory.stair),
      hasLength(2),
    );
    expect(
      families.where((family) => family.category == FamilyCategory.casework),
      hasLength(4),
    );
    expect(
      families
          .where((family) => family.category == FamilyCategory.genericModel),
      hasLength(2),
    );
    expect(
      families.where((family) => family.category == FamilyCategory.furniture),
      hasLength(8),
    );

    for (final family in families) {
      expect(FamilyDocumentValidator.validate(family).isValid, isTrue,
          reason: family.id);
      final mesh = FamilyGeometryEvaluator.evaluateMesh(
        family,
        family.types.single,
      );
      expect(mesh.vertices, isNotEmpty, reason: family.id);
      expect(mesh.faces, isNotEmpty, reason: family.id);
    }

    final column = families.firstWhere(
      (family) => family.category == FamilyCategory.column,
    );
    final cabinet = families.firstWhere(
      (family) => family.category == FamilyCategory.casework,
    );

    final columnMesh = FamilyGeometryEvaluator.evaluateMesh(
      column,
      column.types.single,
    );
    final cabinetMesh = FamilyGeometryEvaluator.evaluateMesh(
      cabinet,
      cabinet.types.single,
    );
    expect(columnMesh.vertices.length, greaterThan(100));
    expect(columnMesh.faces.length, greaterThan(100));
    expect(cabinetMesh.vertices.length, 104);
    expect(cabinetMesh.faces.length, 78);
    expect(cabinetMesh.isApproximate, isFalse);
  });

  test('wall sweep family has a centered host profile and rotated plan symbol',
      () {
    final sweep = BuiltInFamilyCatalog.families.firstWhere(
      (family) => family.category == FamilyCategory.wallSweep,
    );
    final mesh = FamilyGeometryEvaluator.evaluateMesh(
      sweep,
      sweep.types.single,
    );
    final xs = mesh.vertices.map((vertex) => vertex.x);
    final ys = mesh.vertices.map((vertex) => vertex.y);
    final zs = mesh.vertices.map((vertex) => vertex.z);
    expect(xs.reduce(math.max) - xs.reduce(math.min), closeTo(3.0, 1e-9));
    expect(ys.reduce(math.max) - ys.reduce(math.min), closeTo(0.24, 1e-9));
    expect(zs.reduce(math.max) - zs.reduce(math.min), closeTo(0.06, 1e-9));
    expect(zs.reduce(math.min), closeTo(-0.03, 1e-9));
    final rotated = FamilyPlanSymbolGenerator.svgFor(
      sweep,
      sweep.types.single,
      rotationRadians: math.pi / 2,
    );
    final paths = FamilyPlanSymbolPath.parse(rotated);
    expect(paths, isNotEmpty);
    expect(
        paths
            .expand((path) => path.commands)
            .any((command) => command.x.abs() < 0.1 && command.y.abs() > 1.0),
        isTrue);
  });

  testWidgets('family library previews families without opening the keyboard',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final assets = BuiltInFamilyCatalog.families
        .map((family) => FamilyAssetFile(document: family, path: ''))
        .toList(growable: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FamilyLibraryDialog(assets: assets),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Family Library'), findsOneWidget);
    expect(
      find.text('23 reusable families · choose a family and type'),
      findsOneWidget,
    );
    expect(find.textContaining('Place '), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);

    await tester.enterText(find.byType(TextField), 'Window');
    await tester.pump();
    await tester.pump();
    expect(find.text('Window · Single Casement'), findsWidgets);
    expect(find.text('Window · Wide Picture'), findsWidgets);
  });

  testWidgets('Create family opens the detachable authoring page',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => FamilyAuthoringModule.createFamily(context),
              child: const Text('Create family'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Create family'));
    await tester.pumpAndSettle();

    expect(find.byType(FamilyEditorV5Page), findsOneWidget);
    expect(find.text('Family type'), findsOneWidget);
    expect(find.text('CREATE'), findsOneWidget);
    expect(find.text('MODIFY'), findsOneWidget);
    expect(find.text('COMBINE'), findsOneWidget);
    expect(find.text('INSERT'), findsOneWidget);
  });

  testWidgets('profile canvas closes and creates a parametric extrude',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: FamilyEditorV5Page()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sketch').first);
    await tester.pumpAndSettle();
    final canvas = find.byType(FamilySketchCanvas);
    expect(canvas, findsOneWidget);
    await tester.tap(find.text('Rectangle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Extrude').first);
    await tester.pumpAndSettle();
    expect(find.text('Apply Extrude'), findsOneWidget);
    expect(find.textContaining('live preview'), findsWidgets);
  });
}
