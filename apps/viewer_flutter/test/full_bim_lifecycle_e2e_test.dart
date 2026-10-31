import 'package:flutter_test/flutter_test.dart';
import 'perf/benchmark/bim_performance_benchmark.dart';
import 'package:viewer_flutter/src/features/schedules/application/schedule_table_data.dart';
import 'package:viewer_flutter/src/features/schedules/domain/project_schedule_kind.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';
import 'package:viewer_flutter/src/plugins/bim_collaboration_bcf/bim_collaboration_bcf_plugin.dart';
import 'package:viewer_flutter/src/plugins/bim_phasing/bim_phasing_plugin.dart';

void main() {
  group('Full BIM Lifecycle End-to-End Test (Barcha BIM Qatlamlari)', () {
    test('Complete BIM verification: Native Engine -> Schedules -> BCF -> Phasing -> Memory Guard', () async {
      final memoryGuard = DeviceMemoryGuard(tier: DeviceHardwareTier.tablet6GB);
      expect(memoryGuard.evaluatePressure(), equals(MemoryPressureStatus.normalSafe));

      // ---------------------------------------------------------
      // 1-QADAM: C++ Native BIM Engine & Model yuklash
      // ---------------------------------------------------------
      final api = TbeViewerApi.load();
      final repo = ViewerRepository(api);

      final launch = await repo.createShowcaseTemplate(templateKind: 0);
      expect(launch.scene, isNotNull, reason: 'BIM sahnasi muvaffaqiyatli yaratilishi shart');
      final scene = launch.scene!;

      expect(scene.objects.isNotEmpty, isTrue);
      expect(scene.levels.isNotEmpty, isTrue);

      final wallObjects = scene.objects.where((o) => o.kindKey == 'wall').toList();
      expect(wallObjects.isNotEmpty, isTrue, reason: 'Devorlar mavjud bo\'lishi shart');

      // ---------------------------------------------------------
      // 2-QADAM: Xonalar Eksplikatsiyasi (Room Schedules & Areas)
      // ---------------------------------------------------------
      final scheduleData = resolveScheduleTableData(
        scene,
        ProjectScheduleKind.rooms,
      );

      expect(scheduleData.headers.isNotEmpty, isTrue);
      expect(scheduleData.headers, contains('No.'));
      expect(scheduleData.headers, contains('Xona nomi (Name)'));
      expect(scheduleData.headers, contains('Maydoni (Area)'));
      expect(scheduleData.headers, contains('Perimetri (Perimeter)'));

      // Jadvalda xonalar qatori va JAMI MAYDON summary qatori bo'lishi kerak
      expect(scheduleData.rows.isNotEmpty, isTrue);
      final lastRow = scheduleData.rows.last;
      expect(lastRow[1], contains('JAMI MAYDON'), reason: 'Eksplikatsiya oxirida umumiy maydon hisoblanishi shart');

      // ---------------------------------------------------------
      // 3-QADAM: BCF (BIM Collaboration Format) Muammolar va Izohlar
      // ---------------------------------------------------------
      final bcfController = BcfCollaborationController(currentAuthor: 'BIM Bosh Arxitektor');

      final firstWallId = wallObjects.first.elementId?.toString() ?? 'wall_101';
      final topic = bcfController.createTopic(
        title: 'Devor va kommunikatsiya kesishuvi',
        description: 'Sanuzel devorida diametri 110mm quvur o\'tishi uchun teshik ochilishi lozim',
        topicType: BcfTopicType.clash,
        priority: BcfTopicPriority.high,
        viewpoint: BcfViewpoint(
          guid: 'vp_e2e_1',
          cameraPosition: const BcfVec3(12.5, 8.0, 2.8),
          cameraTarget: const BcfVec3(0, 0, 1.2),
          selectedElementIds: [firstWallId],
          pins: [
            BcfPin3D(
              guid: 'pin_e2e_1',
              position: const BcfVec3(2.5, 3.2, 1.0),
              label: 'Tuynuk o\'rni',
              elementId: firstWallId,
            ),
          ],
        ),
      );

      expect(bcfController.topics.length, equals(1));
      expect(bcfController.openIssueCount, equals(1));
      expect(topic.viewpoints.first.pins.length, equals(1));

      // Izoh qo'shish
      bcfController.addComment(
        topicGuid: topic.guid,
        commentText: 'Loyihaga kiritildi, armaturaga tegilmaydi',
        author: 'Muhandis-konstruktor',
      );
      expect(bcfController.selectedTopic!.comments.length, equals(1));

      // BCF JSON eksport va import round-trip
      final bcfJson = bcfController.exportJson();
      expect(bcfJson, contains('Devor va kommunikatsiya'));

      final importedBcfController = BcfCollaborationController();
      importedBcfController.importJson(bcfJson);
      expect(importedBcfController.topics.length, equals(1));
      expect(importedBcfController.topics.first.comments.first.author, equals('Muhandis-konstruktor'));

      // Masalani hal qilish
      bcfController.resolveTopic(topic.guid);
      expect(bcfController.selectedTopic!.topicStatus, equals(BcfTopicStatus.resolved));
      expect(bcfController.openIssueCount, equals(0));

      // ---------------------------------------------------------
      // 4-QADAM: Phasing (4D Qurilish Bosqichlari & Grafik Override)
      // ---------------------------------------------------------
      final phasingController = PhasingController();
      expect(phasingController.phases.length, greaterThanOrEqualTo(3));

      final wall1 = wallObjects[0].elementId?.toString() ?? 'wall_1';
      final wall2 = wallObjects.length > 1
          ? (wallObjects[1].elementId?.toString() ?? 'wall_2')
          : 'wall_demo_test';

      // wall1: Mavjud bino (Existing)
      phasingController.assignElementPhase(
        elementId: wall1,
        createdPhaseId: 'phase_existing',
      );

      // wall2: Buzilishi kerak bo'lgan devor (Demolition)
      phasingController.assignElementPhase(
        elementId: wall2,
        createdPhaseId: 'phase_existing',
        demolishedPhaseId: 'phase_demolition',
      );

      // Buzish fazasida tekshirish
      phasingController.selectPhase('phase_demolition');
      phasingController.setFilter(PhaseFilterKind.showAll);

      final appExisting = phasingController.evaluateElement(wall1);
      expect(appExisting.status, equals(ElementPhaseStatus.existing));
      expect(appExisting.isVisible, isTrue);

      final appDemo = phasingController.evaluateElement(wall2);
      expect(appDemo.status, equals(ElementPhaseStatus.demolished));
      expect(appDemo.isVisible, isTrue);
      expect(appDemo.isDashed, isTrue, reason: 'Buziladigan devor punktir chiziqda chizilishi lozim');

      // Yangi qurilish tugallanganda (Show Complete) buzilgan devor yashirilishi shart
      phasingController.selectPhase('phase_new_construction');
      phasingController.setFilter(PhaseFilterKind.showComplete);
      expect(phasingController.isElementVisible(wall2), isFalse, reason: 'Buzilgan devor yangi bino ko\'rinishida yashirilishi kerak');

      // ---------------------------------------------------------
      // 5-QADAM: Xotira xavfsizligi va unumdorlik (RAM Safety)
      // ---------------------------------------------------------
      expect(memoryGuard.peakObservedRssMb, lessThan(memoryGuard.safeCeilingBytes / (1024 * 1024)),
          reason: 'BIM amallari xavfsiz RAM byudjetidan oshib ketmasligi shart');

      print('\n=============================================================');
      print('>>> [BIM TO\'LIQ ISHLASHI MUVAFFAQIYATLI TASDIQLANDI] <<<');
      print('=============================================================');
      print('1. C++ Geometriya yadrosi: OK (${scene.objects.length} ta BIM element yaratildi)');
      print('2. Xonalar eksplikatsiyasi: OK (${scheduleData.rows.length} qator jadval va JAMI MAYDON)');
      print('3. buildingSMART BCF:       OK (Masala, 3D Pin, Kamera Viewpoint, Izohlar)');
      print('4. 4D BIM Phasing:          OK (Existing, Demolition punktir va Show Complete)');
      print('5. RAM xotira himoyasi:     OK (${memoryGuard.currentRssMb.toStringAsFixed(1)} MB / 768 MB xavfsiz)');
      print('=============================================================\n');
    });
  });
}
