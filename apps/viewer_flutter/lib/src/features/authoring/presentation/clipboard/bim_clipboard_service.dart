import 'package:flutter/foundation.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../application/clipboard/bim_clipboard_service.dart';

export '../../application/clipboard/bim_clipboard_service.dart' show BimClipboardData;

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
