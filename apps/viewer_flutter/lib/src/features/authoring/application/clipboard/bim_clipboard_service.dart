import 'package:meta/meta.dart';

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
