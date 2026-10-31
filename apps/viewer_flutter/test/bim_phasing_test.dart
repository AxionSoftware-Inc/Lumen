import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/plugins/bim_phasing/bim_phasing_plugin.dart';

void main() {
  group('BIM Phasing Plugin Tests', () {
    test('Default phases and element phase lifecycle resolution', () {
      final controller = PhasingController();

      expect(controller.phases.length, equals(3));
      expect(controller.activePhaseId, equals('phase_new_construction'));

      // Elements
      // e1: Existing wall (created in phase_existing, never demolished)
      controller.assignElementPhase(
        elementId: 'wall_existing',
        createdPhaseId: 'phase_existing',
      );

      // e2: Demolished wall (created in phase_existing, demolished in phase_demolition)
      controller.assignElementPhase(
        elementId: 'wall_to_demolish',
        createdPhaseId: 'phase_existing',
        demolishedPhaseId: 'phase_demolition',
      );

      // e3: New wall (created in phase_new_construction)
      controller.assignElementPhase(
        elementId: 'wall_new',
        createdPhaseId: 'phase_new_construction',
      );

      // --- Under phase_demolition ---
      controller.selectPhase('phase_demolition');

      // Filter: ShowAll
      controller.setFilter(PhaseFilterKind.showAll);

      final appExistingInDemo = controller.evaluateElement('wall_existing');
      expect(appExistingInDemo.status, equals(ElementPhaseStatus.existing));
      expect(appExistingInDemo.isVisible, isTrue);

      final appDemoInDemo = controller.evaluateElement('wall_to_demolish');
      expect(appDemoInDemo.status, equals(ElementPhaseStatus.demolished));
      expect(appDemoInDemo.isVisible, isTrue);
      expect(appDemoInDemo.isDashed, isTrue);
      expect(appDemoInDemo.colorOverride, isNotNull); // Redlined

      final appNewInDemo = controller.evaluateElement('wall_new');
      expect(appNewInDemo.status, equals(ElementPhaseStatus.future));
      expect(appNewInDemo.isVisible, isFalse); // Not created yet

      // Filter: ShowPreviousAndDemo
      controller.setFilter(PhaseFilterKind.showPreviousAndDemo);
      expect(controller.isElementVisible('wall_existing'), isTrue);
      expect(controller.isElementVisible('wall_to_demolish'), isTrue);
      expect(controller.isElementVisible('wall_new'), isFalse);

      // --- Under phase_new_construction ---
      controller.selectPhase('phase_new_construction');

      // Filter: ShowComplete
      controller.setFilter(PhaseFilterKind.showComplete);

      // Demolished element was already demolished in earlier phase -> should be hidden!
      expect(controller.isElementVisible('wall_to_demolish'), isFalse);

      // Existing wall remains visible
      expect(controller.isElementVisible('wall_existing'), isTrue);

      // New wall is now constructed and visible
      expect(controller.isElementVisible('wall_new'), isTrue);

      // Filter: ShowNew
      controller.setFilter(PhaseFilterKind.showNew);
      expect(controller.isElementVisible('wall_existing'), isFalse);
      expect(controller.isElementVisible('wall_to_demolish'), isFalse);
      expect(controller.isElementVisible('wall_new'), isTrue);
    });

    test('Bulk assignment and adding custom phase', () {
      final controller = PhasingController();

      controller.addPhase(
        name: '4. Interior Fit-out (Mebel va jihozlar)',
        description: 'Mebel va yoritgichlarni o\'rnatish',
      );

      expect(controller.phases.length, equals(4));
      final lastPhase = controller.phases.last;
      expect(lastPhase.sequenceNumber, equals(4));

      // Bulk assign
      controller.bulkAssignPhase(
        elementIds: ['chair_1', 'desk_2', 'lamp_3'],
        createdPhaseId: lastPhase.id,
      );

      for (final id in ['chair_1', 'desk_2', 'lamp_3']) {
        final rec = controller.registry.getRecord(id);
        expect(rec, isNotNull);
        expect(rec!.createdPhaseId, equals(lastPhase.id));
      }
    });

    test('PhasingController JSON export and import round-trip', () {
      final controller = PhasingController();
      controller.assignElementPhase(
        elementId: 'door_1',
        createdPhaseId: 'phase_existing',
        demolishedPhaseId: 'phase_demolition',
      );

      final jsonStr = controller.exportJson();
      expect(jsonStr, contains('BIM-Phasing'));
      expect(jsonStr, contains('door_1'));

      final restoredController = PhasingController();
      restoredController.importJson(jsonStr);

      final rec = restoredController.registry.getRecord('door_1');
      expect(rec, isNotNull);
      expect(rec!.elementId, equals('door_1'));
      expect(rec.createdPhaseId, equals('phase_existing'));
      expect(rec.demolishedPhaseId, equals('phase_demolition'));
    });

    testWidgets('PhasingToolbar and PhasingInspectorCard render properly', (tester) async {
      final controller = PhasingController();
      controller.assignElementPhase(
        elementId: 'elem_42',
        createdPhaseId: 'phase_existing',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              title: PhasingToolbar(controller: controller),
            ),
            body: PhasingInspectorCard(
              controller: controller,
              selectedElementId: 'elem_42',
            ),
          ),
        ),
      );

      expect(find.byType(PhasingToolbar), findsOneWidget);
      expect(find.byType(PhasingInspectorCard), findsOneWidget);
      expect(find.textContaining('Phasing'), findsWidgets);
    });
  });
}
