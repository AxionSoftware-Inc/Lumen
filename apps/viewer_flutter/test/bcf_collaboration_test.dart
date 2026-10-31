import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/plugins/bim_collaboration_bcf/bim_collaboration_bcf_plugin.dart';

void main() {
  group('BIM Collaboration BCF Plugin Tests', () {
    test('BcfTopic creation, comment addition, and status updates work correctly', () {
      final controller = BcfCollaborationController(currentAuthor: 'Engineer');

      expect(controller.topics.isEmpty, isTrue);
      expect(controller.openIssueCount, equals(0));

      // 1. Create a topic
      const vp = BcfViewpoint(
        guid: 'vp_1',
        cameraPosition: BcfVec3(10, 5, 2),
        cameraTarget: BcfVec3(0, 0, 1),
        selectedElementIds: ['wall_101', 'pipe_202'],
        pins: [
          BcfPin3D(
            guid: 'pin_1',
            position: BcfVec3(2, 3, 1),
            label: 'To\'qnashuv joyi',
            elementId: 'wall_101',
          ),
        ],
      );

      final topic = controller.createTopic(
        title: 'Ventilyatsiya quvuri devor bilan to\'qnashdi',
        description: 'Quvur 2-qavat devoridan teshiksiz o\'tmoqda',
        topicType: BcfTopicType.clash,
        priority: BcfTopicPriority.critical,
        viewpoint: vp,
      );

      expect(controller.topics.length, equals(1));
      expect(controller.openIssueCount, equals(1));
      expect(controller.urgentIssueCount, equals(1));
      expect(topic.title, contains('to\'qnashdi'));
      expect(topic.topicStatus, equals(BcfTopicStatus.open));
      expect(topic.viewpoints.length, equals(1));
      expect(topic.viewpoints.first.pins.length, equals(1));

      // 2. Add comment
      controller.addComment(
        topicGuid: topic.guid,
        commentText: 'Devorga 200mm diametrli tuynuk ochiladi',
        author: 'Konstruktor',
      );

      final updated = controller.selectedTopic;
      expect(updated, isNotNull);
      expect(updated!.comments.length, equals(1));
      expect(updated.comments.first.author, equals('Konstruktor'));
      expect(updated.comments.first.comment, contains('200mm'));

      // 3. Resolve and Close
      controller.resolveTopic(topic.guid);
      expect(controller.selectedTopic!.topicStatus, equals(BcfTopicStatus.resolved));
      expect(controller.openIssueCount, equals(0));

      controller.closeTopic(topic.guid);
      expect(controller.selectedTopic!.topicStatus, equals(BcfTopicStatus.closed));

      controller.reopenTopic(topic.guid);
      expect(controller.selectedTopic!.topicStatus, equals(BcfTopicStatus.reopened));
      expect(controller.openIssueCount, equals(1));
    });

    test('BcfCollaborationController filtering and search works accurately', () {
      final controller = BcfCollaborationController();

      controller.createTopic(
        title: 'Eshik o\'lchami noto\'g\'ri',
        topicType: BcfTopicType.error,
        priority: BcfTopicPriority.high,
      );
      controller.createTopic(
        title: 'Zina qoplamasi materiali tanlanmagan',
        topicType: BcfTopicType.inquiry,
        priority: BcfTopicPriority.low,
      );
      final clash = controller.createTopic(
        title: 'Kolonna va oyna to\'qnashuvi',
        topicType: BcfTopicType.clash,
        priority: BcfTopicPriority.critical,
      );

      expect(controller.filteredTopics.length, equals(3));

      // Status filter
      controller.resolveTopic(clash.guid);
      controller.setStatusFilter(BcfTopicStatus.open);
      expect(controller.filteredTopics.length, equals(2));

      controller.setStatusFilter(BcfTopicStatus.resolved);
      expect(controller.filteredTopics.length, equals(1));
      expect(controller.filteredTopics.first.title, contains('Kolonna'));

      controller.setStatusFilter(null);

      // Type filter
      controller.setTypeFilter(BcfTopicType.inquiry);
      expect(controller.filteredTopics.length, equals(1));
      expect(controller.filteredTopics.first.title, contains('Zina'));

      controller.setTypeFilter(null);

      // Search query
      controller.setSearchQuery('eshik');
      expect(controller.filteredTopics.length, equals(1));
      expect(controller.filteredTopics.first.title, contains('Eshik'));
    });

    test('BcfSerializationService JSON export and import preserves data fidelity', () {
      final topic = BcfTopic(
        guid: 'guid_test_1',
        index: 10,
        title: 'Burchak devor deformatsiyasi',
        description: 'Tashqi burchakda 15mm og\'ish aniqlandi',
        topicType: BcfTopicType.warning,
        topicStatus: BcfTopicStatus.inProgress,
        priority: BcfTopicPriority.high,
        creationDate: DateTime(2026, 10, 31, 14, 30),
        creationAuthor: 'BIM Nazoratchi',
        comments: [
          BcfComment(
            guid: 'c_1',
            date: DateTime(2026, 10, 31, 15, 0),
            author: 'Usta',
            comment: 'Tuzatish ishlari boshlandi',
          ),
        ],
        viewpoints: const [
          BcfViewpoint(
            guid: 'vp_test',
            cameraPosition: BcfVec3(5, 5, 2.5),
            cameraTarget: BcfVec3(0, 0, 0),
            selectedElementIds: ['wall_corner_1'],
            pins: [
              BcfPin3D(
                guid: 'pin_test',
                position: BcfVec3(5, 5, 1),
                label: 'Og\'ish nuqtasi',
              ),
            ],
          ),
        ],
      );

      final jsonStr = BcfSerializationService.exportToJson([topic]);
      expect(jsonStr, contains('format'));
      expect(jsonStr, contains('Burchak devor deformatsiyasi'));

      final importedList = BcfSerializationService.importFromJson(jsonStr);
      expect(importedList.length, equals(1));
      final imp = importedList.first;

      expect(imp.guid, equals(topic.guid));
      expect(imp.index, equals(10));
      expect(imp.title, equals(topic.title));
      expect(imp.description, equals(topic.description));
      expect(imp.topicType, equals(BcfTopicType.warning));
      expect(imp.topicStatus, equals(BcfTopicStatus.inProgress));
      expect(imp.priority, equals(BcfTopicPriority.high));
      expect(imp.comments.length, equals(1));
      expect(imp.comments.first.comment, equals('Tuzatish ishlari boshlandi'));
      expect(imp.viewpoints.length, equals(1));
      expect(imp.viewpoints.first.pins.length, equals(1));
      expect(imp.viewpoints.first.pins.first.position.x, equals(5.0));
    });

    testWidgets('BcfPinOverlayPainter renders pins without exception', (tester) async {
      final controller = BcfCollaborationController();
      controller.createTopic(
        title: 'Ogohlantirish',
        viewpoint: const BcfViewpoint(
          guid: 'vp_draw',
          cameraPosition: BcfVec3(0, 0, 0),
          cameraTarget: BcfVec3(0, 0, 0),
          pins: [
            BcfPin3D(
              guid: 'p1',
              position: BcfVec3(1, 2, 0),
              label: 'Pin 1',
            ),
          ],
        ),
      );

      final painter = BcfPinOverlayPainter(
        controller: controller,
        projectToScreen: (pos) => Offset(pos.x * 20, pos.y * 20),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomPaint(
              size: const Size(400, 400),
              painter: painter,
            ),
          ),
        ),
      );

      expect(find.byType(CustomPaint), findsWidgets);
    });
  });
}
