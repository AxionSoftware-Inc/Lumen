import 'package:flutter/foundation.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';

/// Holds metadata and element IDs in the authoring clipboard.
@immutable
class BimClipboardData {
  const BimClipboardData({
    required this.elementIds,
    this.sourceLevelId,
    this.sourceLevelName,
    required this.countsByKind,
    this.isEntireLevel = false,
  });

  final List<int> elementIds;
  final int? sourceLevelId;
  final String? sourceLevelName;
  final Map<String, int> countsByKind;
  final bool isEntireLevel;

  int get totalCount => elementIds.length;
  bool get hasData => elementIds.isNotEmpty;

  /// Human-readable summary in Uzbek.
  String get summaryUz {
    if (elementIds.isEmpty) return 'Bo\'sh bufer';
    if (isEntireLevel) {
      final name = sourceLevelName ?? 'Qavat';
      return '$name to\'liq nusxalandi ($totalCount ta element)';
    }
    final parts = <String>[];
    countsByKind.forEach((kind, count) {
      final kindName = switch (kind.toLowerCase()) {
        'wall' => 'devor',
        'door' => 'eshik',
        'window' => 'deraza',
        'column' => 'ustun',
        'beam' => 'to\'sin',
        'slab' || 'floor' => 'plita',
        'roof' => 'tom',
        'ceiling' => 'shift',
        'stair' => 'zina',
        'room' => 'xona',
        'familyproxy' => 'family ob\'ekti',
        _ => kind,
      };
      parts.add('$count ta $kindName');
    });
    return parts.isEmpty ? '$totalCount ta element' : parts.join(', ');
  }
}

/// In-memory clipboard service for copying elements or whole levels
/// and pasting aligned to selected target levels.
class BimClipboardService extends ChangeNotifier {
  BimClipboardData? _data;

  BimClipboardData? get data => _data;
  bool get hasData => _data != null && _data!.elementIds.isNotEmpty;

  /// Copies currently selected elements.
  void copySelection({
    required Iterable<int> elementIds,
    required RenderScene scene,
    int? activeLevelId,
  }) {
    final list = elementIds.toList(growable: false);
    if (list.isEmpty) {
      _data = null;
      notifyListeners();
      return;
    }

    final idSet = list.toSet();
    final counts = <String, int>{};
    int? sourceLevel = activeLevelId;

    for (final obj in scene.objects) {
      final eid = obj.elementId;
      if (eid != null && idSet.contains(eid)) {
        counts[obj.kind] = (counts[obj.kind] ?? 0) + 1;
        if (sourceLevel == null && obj.levelId != null) {
          sourceLevel = obj.levelId;
        }
      }
    }

    String? sourceLevelName;
    if (sourceLevel != null) {
      for (final lvl in scene.levels) {
        if (lvl.levelId == sourceLevel) {
          sourceLevelName = lvl.name;
          break;
        }
      }
    }

    _data = BimClipboardData(
      elementIds: list,
      sourceLevelId: sourceLevel,
      sourceLevelName: sourceLevelName,
      countsByKind: counts,
      isEntireLevel: false,
    );
    notifyListeners();
  }

  /// Copies an entire level and all its elements.
  void copyEntireLevel({
    required int levelId,
    required RenderScene scene,
  }) {
    final elementIds = <int>[];
    final counts = <String, int>{};
    String? levelName;

    for (final lvl in scene.levels) {
      if (lvl.levelId == levelId) {
        levelName = lvl.name;
        break;
      }
    }

    for (final obj in scene.objects) {
      if (obj.levelId == levelId && obj.elementId != null) {
        elementIds.add(obj.elementId!);
        counts[obj.kind] = (counts[obj.kind] ?? 0) + 1;
      }
    }

    _data = BimClipboardData(
      elementIds: List<int>.unmodifiable(elementIds),
      sourceLevelId: levelId,
      sourceLevelName: levelName ?? 'Level $levelId',
      countsByKind: counts,
      isEntireLevel: true,
    );
    notifyListeners();
  }

  void clear() {
    _data = null;
    notifyListeners();
  }
}
