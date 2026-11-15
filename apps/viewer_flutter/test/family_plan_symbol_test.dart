import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/families/application/representation/family_plan_symbol.dart';
import 'package:viewer_flutter/src/features/families/domain/document/family_document.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/catalog/built_in_family_catalog.dart';

void main() {
  group('FamilyPlanSymbolGenerator & 2D Vector Representation', () {
    test('generates valid vector SVG for plumbing fixtures (shower, toilet, urinal)', () {
      final showerSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.9,
        depth: 0.9,
        name: 'Corner Shower Cabin',
        category: FamilyCategory.casework,
      );
      expect(showerSvg.contains('<svg'), isTrue);
      expect(showerSvg.contains('path'), isTrue);
      final showerPaths = FamilyPlanSymbolPath.parse(showerSvg);
      expect(showerPaths, isNotEmpty);

      final toiletSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.45,
        depth: 0.70,
        name: 'Wall-hung Toilet Unitaz',
        category: FamilyCategory.casework,
      );
      expect(toiletSvg.contains('data-family-category="casework"'), isTrue);
      final toiletPaths = FamilyPlanSymbolPath.parse(toiletSvg);
      expect(toiletPaths, isNotEmpty);

      final urinalSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.4,
        depth: 0.35,
        name: 'Public Urinal Pissuar',
        category: FamilyCategory.casework,
      );
      final urinalPaths = FamilyPlanSymbolPath.parse(urinalSvg);
      expect(urinalPaths, isNotEmpty);
    });

    test('generates valid vector SVG for kitchen appliances (cooktop, fridge, washing machine)', () {
      final cooktopSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.60,
        depth: 0.60,
        name: 'Induction Cooktop Plita',
        category: FamilyCategory.casework,
      );
      final cooktopPaths = FamilyPlanSymbolPath.parse(cooktopSvg);
      expect(cooktopPaths, isNotEmpty);

      final fridgeSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.70,
        depth: 0.70,
        name: 'Refrigerator Muzlatgich',
        category: FamilyCategory.casework,
      );
      final fridgePaths = FamilyPlanSymbolPath.parse(fridgeSvg);
      expect(fridgePaths, isNotEmpty);

      final washerSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.60,
        depth: 0.60,
        name: 'Front-load Washing Machine',
        category: FamilyCategory.casework,
      );
      final washerPaths = FamilyPlanSymbolPath.parse(washerSvg);
      expect(washerPaths, isNotEmpty);
    });

    test('generates valid vector SVG for HVAC diffuser and MEP symbols', () {
      final ventSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.60,
        depth: 0.60,
        name: 'Ceiling Supply Diffuser Vent',
        category: FamilyCategory.genericModel,
      );
      final ventPaths = FamilyPlanSymbolPath.parse(ventSvg);
      expect(ventPaths.length, greaterThanOrEqualTo(2));
    });

    test('supports 2D LOD (Level of Detail): coarse vs fine', () {
      final fineSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 2.2,
        depth: 0.9,
        name: 'Living Room 3-Seat Sofa',
        category: FamilyCategory.furniture,
        detailLevel: FamilyPlanDetailLevel.fine,
      );
      final finePaths = FamilyPlanSymbolPath.parse(fineSvg);

      final coarseSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 2.2,
        depth: 0.9,
        name: 'Living Room 3-Seat Sofa',
        category: FamilyCategory.furniture,
        detailLevel: FamilyPlanDetailLevel.coarse,
      );
      final coarsePaths = FamilyPlanSymbolPath.parse(coarseSvg);

      // Fine detail includes individual cushion divides
      expect(finePaths.length, greaterThan(coarsePaths.length));
    });

    test('generates rich architectural 2D vectors for all built-in catalog families', () {
      final catalogFamilies = BuiltInFamilyCatalog.families;
      expect(catalogFamilies, isNotEmpty);

      for (final family in catalogFamilies) {
        final type = family.types.first;
        final svg = FamilyPlanSymbolGenerator.svgFor(family, type);
        expect(svg.startsWith('<svg'), isTrue, reason: 'Failed for ${family.name}');
        expect(svg.contains('path'), isTrue, reason: 'No paths for ${family.name}');
        final paths = FamilyPlanSymbolPath.parse(svg);
        expect(paths, isNotEmpty, reason: 'Parsed paths empty for ${family.name}');
      }
    });

    test('door family generates 90-degree swing arc and jamb frames', () {
      final singleDoor = BuiltInFamilyCatalog.families.firstWhere((f) => f.id == 'builtin-door-single-flush-v1');
      final svg = FamilyPlanSymbolGenerator.svgFor(singleDoor, singleDoor.types.first);
      final paths = FamilyPlanSymbolPath.parse(svg);
      // Single flush door has jambs, leaf panel, swing arc, lever handle
      expect(paths.length, greaterThanOrEqualTo(3));

      final doubleDoor = BuiltInFamilyCatalog.families.firstWhere((f) => f.id == 'builtin-door-double-glazed-v1');
      final doubleSvg = FamilyPlanSymbolGenerator.svgFor(doubleDoor, doubleDoor.types.first);
      final doublePaths = FamilyPlanSymbolPath.parse(doubleSvg);
      // Double door has jambs, two leaves, two swing arcs, glazing lines
      expect(doublePaths.length, greaterThanOrEqualTo(4));
    });

    test('window family generates glazing lines and architectural sills', () {
      final window = BuiltInFamilyCatalog.families.firstWhere((f) => f.id == 'builtin-window-single-casement-v1');
      final svg = FamilyPlanSymbolGenerator.svgFor(window, window.types.first);
      final paths = FamilyPlanSymbolPath.parse(svg);
      expect(paths.length, greaterThanOrEqualTo(4));
    });

    test('office chair generates 5-star base and anatomical seat/backrest', () {
      final officeChair = BuiltInFamilyCatalog.families.firstWhere((f) => f.id == 'builtin-chair-office-v1');
      final svg = FamilyPlanSymbolGenerator.svgFor(officeChair, officeChair.types.first);
      final paths = FamilyPlanSymbolPath.parse(svg);
      // 5 star legs + castors + gas cylinder + seat + backrest + armrests
      expect(paths.length, greaterThanOrEqualTo(6));
    });

    test('sectional sofa generates true L-shaped footprint and chaise cushions', () {
      final secSofa = BuiltInFamilyCatalog.families.firstWhere((f) => f.id == 'builtin-sofa-sectional-v1');
      final svg = FamilyPlanSymbolGenerator.svgFor(secSofa, secSofa.types.first);
      final paths = FamilyPlanSymbolPath.parse(svg);
      expect(paths.length, greaterThanOrEqualTo(5));
    });

    test('dining table generates chairs placed around tabletop', () {
      final diningTable = BuiltInFamilyCatalog.families.firstWhere((f) => f.id == 'builtin-table-dining-v1');
      final svg = FamilyPlanSymbolGenerator.svgFor(diningTable, diningTable.types.first);
      final paths = FamilyPlanSymbolPath.parse(svg);
      // Tabletop + 4 or more chairs
      expect(paths.length, greaterThanOrEqualTo(5));
    });

    test('kitchen island generates breakfast bar overhang and bar stools', () {
      final island = BuiltInFamilyCatalog.families.firstWhere((f) => f.id == 'builtin-table-kitchen-island-v1');
      final svg = FamilyPlanSymbolGenerator.svgFor(island, island.types.first);
      final paths = FamilyPlanSymbolPath.parse(svg);
      expect(paths.length, greaterThanOrEqualTo(4));
    });

    test('nightstand, bookshelf, coffee table, car and gates generate distinctive architectural symbols', () {
      final nightstandSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.45,
        depth: 0.40,
        name: 'Master Suite Nightstand Left',
        category: FamilyCategory.casework,
      );
      final nightstandPaths = FamilyPlanSymbolPath.parse(nightstandSvg);
      expect(nightstandPaths.length, greaterThanOrEqualTo(3));

      final bookshelfSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 0.90,
        depth: 0.35,
        name: 'Bookshelf Open Simple',
        category: FamilyCategory.casework,
      );
      final bookshelfPaths = FamilyPlanSymbolPath.parse(bookshelfSvg);
      expect(bookshelfPaths.length, greaterThanOrEqualTo(4));

      final coffeeTableSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 1.0,
        depth: 0.50,
        name: 'Living Room Coffee Table',
        category: FamilyCategory.furniture,
      );
      final coffeeTablePaths = FamilyPlanSymbolPath.parse(coffeeTableSvg);
      expect(coffeeTablePaths, isNotEmpty);

      final carSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 1.85,
        depth: 4.80,
        name: 'Family Car Sedan',
        category: FamilyCategory.genericModel,
      );
      final carPaths = FamilyPlanSymbolPath.parse(carSvg);
      expect(carPaths.length, greaterThanOrEqualTo(5));

      final gateSvg = FamilyPlanSymbolGenerator.svgForDimensions(
        width: 3.60,
        depth: 0.20,
        name: 'Courtyard Vehicle Swing Gate',
        category: FamilyCategory.genericModel,
      );
      final gatePaths = FamilyPlanSymbolPath.parse(gateSvg);
      expect(gatePaths.length, greaterThanOrEqualTo(4));

      // Verify that open linework paths (like centerlines, swing arcs) have isClosed == false
      final openArcs = gatePaths.where((p) => !p.isClosed);
      expect(openArcs, isNotEmpty);
    });
  });
}
