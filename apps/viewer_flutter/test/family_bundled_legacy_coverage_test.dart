import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/catalog/built_in_family_catalog.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/catalog/family_bundled_catalog.dart';
import 'package:viewer_flutter/src/features/families/domain/document/family_document.dart';
import 'package:viewer_flutter/src/features/families/domain/validation/family_validation.dart';
import 'package:viewer_flutter/src/features/families/application/representation/family_plan_symbol.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bundled catalog covers every legacy built-in stable id', () async {
    final legacy = BuiltInFamilyCatalog.families;
    expect(legacy, hasLength(23));

    final bundled = await FamilyBundledCatalog.load();
    final byId = <String, FamilyDocument>{
      for (final family in bundled) family.id: family,
    };

    expect(
      bundled.length,
      greaterThanOrEqualTo(legacy.length),
      reason: 'Every legacy shipped Family must have a bundled asset.',
    );

    for (final family in legacy) {
      expect(
        byId,
        contains(family.id),
        reason:
            'Migrate ${family.id} to assets/families/*.bimfamily before removing legacy coverage.',
      );
      final bundledFamily = byId[family.id]!;
      expect(
        FamilyDocumentValidator.validate(bundledFamily).isValid,
        isTrue,
        reason: 'Bundled Family ${family.id} must pass production validation.',
      );
    }
  });

  test('all bundled families in catalog pass schema validation', () async {
    final bundled = await FamilyBundledCatalog.load();
    for (final family in bundled) {
      final result = FamilyDocumentValidator.validate(family);
      expect(
        result.isValid,
        isTrue,
        reason: 'Family ${family.id} (${family.name}) failed validation: ${result.errors.join(', ')}',
      );
      expect(family.types, isNotEmpty, reason: '${family.id} has no types');
      expect(family.features, isNotEmpty, reason: '${family.id} has no features');
    }
  });

  test('all bundled families produce valid vector plan symbols', () async {
    final bundled = await FamilyBundledCatalog.load();
    for (final family in bundled) {
      for (final type in family.types) {
        final svg = FamilyPlanSymbolGenerator.svgFor(family, type);
        expect(svg, startsWith('<svg'));
        expect(svg, endsWith('</svg>'));
        final parsed = FamilyPlanSymbolPath.parse(svg);
        expect(parsed, isNotEmpty, reason: '${family.id} (${type.id}) produced no 2D paths');
        for (final path in parsed) {
          expect(path.commands, isNotEmpty);
          for (final command in path.commands) {
            expect(command.x.isFinite, isTrue);
            expect(command.y.isFinite, isTrue);
          }
        }
      }
    }
  });
}
