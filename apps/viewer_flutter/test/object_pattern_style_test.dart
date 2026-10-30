import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/plugins/object_pattern_style/object_pattern_style_plugin.dart';

void main() {
  group('ArchitecturalPatternType', () {
    test('all pattern types have valid labels and icons', () {
      for (final type in ArchitecturalPatternType.values) {
        expect(type.label.isNotEmpty, isTrue);
        expect(type.shortLabel.isNotEmpty, isTrue);
        expect(type.description.isNotEmpty, isTrue);
        expect(type.icon, isNotNull);
      }
    });

    test('recommended kinds match architectural expectations', () {
      expect(
        ArchitecturalPatternType.brick.recommendedKinds,
        contains('wall'),
      );
      expect(
        ArchitecturalPatternType.roofRibbed.recommendedKinds,
        contains('roof'),
      );
      expect(
        ArchitecturalPatternType.woodPlank.recommendedKinds,
        contains('floor'),
      );
    });
  });

  group('ObjectPatternStyle & Presets', () {
    test('default style has no pattern and 1.0 opacity', () {
      const style = ObjectPatternStyle();
      expect(style.patternType, ArchitecturalPatternType.none);
      expect(style.hasPattern, isFalse);
      expect(style.scale, 1.0);
      expect(style.strokeWidth, 1.0);
      expect(style.opacity, 1.0);
    });

    test('presets have distinct configurations', () {
      final brick = ObjectPatternStyle.redBrick;
      final shifer = ObjectPatternStyle.slateShifer;
      final tile = ObjectPatternStyle.whiteTile;
      final wood = ObjectPatternStyle.oakParquet;

      expect(brick.patternType, ArchitecturalPatternType.brick);
      expect(brick.hasPattern, isTrue);
      expect(brick.fillColor, isNotNull);

      expect(shifer.patternType, ArchitecturalPatternType.roofRibbed);
      expect(shifer.hasPattern, isTrue);

      expect(tile.patternType, ArchitecturalPatternType.tileGrid);
      expect(wood.patternType, ArchitecturalPatternType.woodPlank);
    });

    test('copyWith updates properties correctly', () {
      const style = ObjectPatternStyle();
      final updated = style.copyWith(
        fillColor: Colors.blue,
        patternType: ArchitecturalPatternType.brick,
        scale: 1.5,
      );

      expect(updated.fillColor, Colors.blue);
      expect(updated.patternType, ArchitecturalPatternType.brick);
      expect(updated.scale, 1.5);

      final cleared = updated.copyWith(clearPattern: true);
      expect(cleared.patternType, ArchitecturalPatternType.none);
    });

    test('serializes to and from JSON', () {
      final original = ObjectPatternStyle.blueProfnastil;
      final json = original.toJson();
      final restored = ObjectPatternStyle.fromJson(json);

      expect(restored, isNotNull);
      expect(restored!.patternType, original.patternType);
      expect(restored.scale, original.scale);
      expect(restored.strokeWidth, original.strokeWidth);
      expect(restored.fillColor?.toARGB32(), original.fillColor?.toARGB32());
    });
  });

  group('ObjectStyleRegistry', () {
    test('manages element overrides and notifies listeners', () {
      final registry = ObjectStyleRegistry();
      var notificationCount = 0;
      registry.addListener(() => notificationCount++);

      expect(registry.hasCustomStyle('elem-1'), isFalse);

      registry.setStyle('elem-1', ObjectPatternStyle.redBrick);
      expect(registry.hasCustomStyle('elem-1'), isTrue);
      expect(registry.getStyle('elem-1'), ObjectPatternStyle.redBrick);
      expect(notificationCount, 1);

      // Clearing style notifies
      registry.clearStyle('elem-1');
      expect(registry.hasCustomStyle('elem-1'), isFalse);
      expect(notificationCount, 2);
    });

    test('falls back to kind default when element override is absent', () {
      final registry = ObjectStyleRegistry();
      registry.setKindDefault('roof', ObjectPatternStyle.slateShifer);

      // Elem without override gets kind default
      final effective = registry.getEffectiveStyle(
        elementId: 'roof-101',
        kindKey: 'roof',
      );
      expect(effective, ObjectPatternStyle.slateShifer);

      // Specific override takes precedence over kind default
      registry.setStyle('roof-101', ObjectPatternStyle.blueProfnastil);
      final overridden = registry.getEffectiveStyle(
        elementId: 'roof-101',
        kindKey: 'roof',
      );
      expect(overridden, ObjectPatternStyle.blueProfnastil);
    });

    test('serializes and restores registry state', () {
      final registry = ObjectStyleRegistry();
      registry.setStyle('wall-1', ObjectPatternStyle.redBrick);
      registry.setKindDefault('floor', ObjectPatternStyle.oakParquet);

      final json = registry.toJson();
      final restoredRegistry = ObjectStyleRegistry();
      restoredRegistry.loadFromJson(json);

      expect(restoredRegistry.hasCustomStyle('wall-1'), isTrue);
      expect(
        restoredRegistry.getStyle('wall-1')?.patternType,
        ArchitecturalPatternType.brick,
      );
      expect(
        restoredRegistry.kindDefaults['floor']?.patternType,
        ArchitecturalPatternType.woodPlank,
      );
    });
  });

  group('ArchitecturalPatternRasterizer', () {
    const rasterizer = ArchitecturalPatternRasterizer();

    test('rasterizes patterns onto canvas without error', () {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final clipPath = Path()..addRect(const Rect.fromLTWH(0, 0, 200, 200));

      for (final type in ArchitecturalPatternType.values) {
        final style = ObjectPatternStyle(
          fillColor: Colors.grey.shade200,
          patternType: type,
          patternColor: Colors.black,
        );

        rasterizer.drawStyledSurface(
          canvas: canvas,
          path: clipPath,
          style: style,
        );
      }

      final picture = recorder.endRecording();
      expect(picture, isNotNull);
      picture.dispose();
    });
  });

  group('ObjectPatternInspectorCard', () {
    testWidgets('renders controls and applies presets to registry',
        (tester) async {
      final registry = ObjectStyleRegistry();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ObjectPatternInspectorCard(
                elementId: 'roof-42',
                kindKey: 'roof',
                registry: registry,
                elementLabel: 'Tom #42',
              ),
            ),
          ),
        ),
      );

      expect(find.text('Sirt rangi va naqshi'), findsOneWidget);
      expect(find.text('Tom #42'), findsOneWidget);

      // Find Kulrang Shifer preset chip
      expect(find.text('Kulrang Shifer'), findsOneWidget);
      await tester.tap(find.text('Kulrang Shifer'));
      await tester.pumpAndSettle();

      // Registry should now have slateShifer applied for roof-42
      expect(registry.hasCustomStyle('roof-42'), isTrue);
      expect(
        registry.getStyle('roof-42')?.patternType,
        ArchitecturalPatternType.roofRibbed,
      );

      // Reset button should now be visible
      expect(find.text('Asliga qaytarish'), findsOneWidget);
      await tester.tap(find.text('Asliga qaytarish'));
      await tester.pumpAndSettle();

      expect(registry.hasCustomStyle('roof-42'), isFalse);
    });
  });
}
