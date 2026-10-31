import 'phasing_models.dart';

/// Registry holding phase assignment records for BIM elements.
///
/// Decoupled from core scene trees and geometry mesh pipelines.
class PhasingRegistry {
  PhasingRegistry({Map<String, ElementPhaseRecord>? initialRecords})
      : _records = Map<String, ElementPhaseRecord>.of(initialRecords ?? {});

  final Map<String, ElementPhaseRecord> _records;

  Map<String, ElementPhaseRecord> get allRecords =>
      Map<String, ElementPhaseRecord>.unmodifiable(_records);

  bool hasRecord(String elementId) => _records.containsKey(elementId);

  ElementPhaseRecord? getRecord(String elementId) => _records[elementId];

  void setRecord(ElementPhaseRecord record) {
    _records[record.elementId] = record;
  }

  void assign({
    required String elementId,
    required String createdPhaseId,
    String? demolishedPhaseId,
  }) {
    _records[elementId] = ElementPhaseRecord(
      elementId: elementId,
      createdPhaseId: createdPhaseId,
      demolishedPhaseId: demolishedPhaseId,
    );
  }

  void removeRecord(String elementId) {
    _records.remove(elementId);
  }

  void clear() {
    _records.clear();
  }

  Map<String, dynamic> toJson() => {
        'version': '1.0',
        'records': _records.map((k, v) => MapEntry(k, v.toJson())),
      };

  factory PhasingRegistry.fromJson(Map<String, dynamic> json) {
    final registry = PhasingRegistry();
    final rawRecords = json['records'];
    if (rawRecords is Map<String, dynamic>) {
      for (final entry in rawRecords.entries) {
        if (entry.value is Map<String, dynamic>) {
          registry.setRecord(
            ElementPhaseRecord.fromJson(entry.value as Map<String, dynamic>),
          );
        }
      }
    }
    return registry;
  }
}
