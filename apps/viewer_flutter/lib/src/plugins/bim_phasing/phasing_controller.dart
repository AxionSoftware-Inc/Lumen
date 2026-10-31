import 'dart:convert';
import 'package:flutter/material.dart';
import 'phasing_models.dart';
import 'phasing_registry.dart';
import 'phasing_graphic_overrides.dart';

/// Central reactive controller for BIM Project Phasing (4D BIM).
///
/// Decoupled from core scene rendering. Provides fast O(1) lookups
/// for element visibility, color overrides, and line styles.
class PhasingController extends ChangeNotifier {
  PhasingController({
    List<ConstructionPhase>? phases,
    String? initialActivePhaseId,
    PhaseFilterKind initialFilter = PhaseFilterKind.showAll,
    PhasingRegistry? initialRegistry,
  })  : _phases = List<ConstructionPhase>.of(
            phases ?? ConstructionPhase.defaultPhases),
        _activeFilter = initialFilter,
        _registry = initialRegistry ?? PhasingRegistry() {
    _activePhaseId = initialActivePhaseId ??
        (_phases.isNotEmpty ? _phases.last.id : 'phase_new_construction');
    _rebuildSequenceMap();
  }

  final List<ConstructionPhase> _phases;
  late String _activePhaseId;
  PhaseFilterKind _activeFilter;
  final PhasingRegistry _registry;

  final Map<String, int> _phaseSequenceMap = {};

  List<ConstructionPhase> get phases => List.unmodifiable(_phases);
  String get activePhaseId => _activePhaseId;
  PhaseFilterKind get activeFilter => _activeFilter;
  PhasingRegistry get registry => _registry;

  ConstructionPhase? get activePhase {
    try {
      return _phases.firstWhere((p) => p.id == _activePhaseId);
    } catch (_) {
      return _phases.isNotEmpty ? _phases.first : null;
    }
  }

  void _rebuildSequenceMap() {
    _phaseSequenceMap.clear();
    for (final p in _phases) {
      _phaseSequenceMap[p.id] = p.sequenceNumber;
    }
  }

  void selectPhase(String phaseId) {
    if (_activePhaseId == phaseId) return;
    _activePhaseId = phaseId;
    notifyListeners();
  }

  void setFilter(PhaseFilterKind filter) {
    if (_activeFilter == filter) return;
    _activeFilter = filter;
    notifyListeners();
  }

  /// Evaluates real-time visual appearance (visibility, colors, dashes) for an element.
  PhasingAppearance evaluateElement(String elementId) {
    final record = _registry.getRecord(elementId);
    return PhasingGraphicEvaluator.evaluate(
      record: record,
      activePhaseId: _activePhaseId,
      phaseSequenceMap: _phaseSequenceMap,
      filter: _activeFilter,
    );
  }

  /// Convenience check whether an element should be drawn on screen.
  bool isElementVisible(String elementId) {
    return evaluateElement(elementId).isVisible;
  }

  /// Convenience lookup for element graphic override color.
  Color? getOverrideColor(String elementId) {
    return evaluateElement(elementId).colorOverride;
  }

  /// Convenience lookup for dashed outline style.
  bool isElementDashed(String elementId) {
    return evaluateElement(elementId).isDashed;
  }

  /// Assigns lifecycle phases to a single BIM element.
  void assignElementPhase({
    required String elementId,
    required String createdPhaseId,
    String? demolishedPhaseId,
  }) {
    _registry.assign(
      elementId: elementId,
      createdPhaseId: createdPhaseId,
      demolishedPhaseId: demolishedPhaseId,
    );
    notifyListeners();
  }

  /// Bulk assigns a created or demolished phase to multiple elements at once.
  void bulkAssignPhase({
    required Iterable<String> elementIds,
    String? createdPhaseId,
    String? demolishedPhaseId,
    bool clearDemolished = false,
  }) {
    for (final id in elementIds) {
      final existing = _registry.getRecord(id);
      if (existing != null) {
        _registry.setRecord(
          existing.copyWith(
            createdPhaseId: createdPhaseId,
            demolishedPhaseId: demolishedPhaseId,
            clearDemolished: clearDemolished,
          ),
        );
      } else {
        _registry.assign(
          elementId: id,
          createdPhaseId: createdPhaseId ?? _activePhaseId,
          demolishedPhaseId: clearDemolished ? null : demolishedPhaseId,
        );
      }
    }
    notifyListeners();
  }

  /// Adds a custom project phase.
  void addPhase({
    required String name,
    required String description,
  }) {
    final nextSeq = _phases.isEmpty
        ? 1
        : _phases.map((p) => p.sequenceNumber).reduce((a, b) => a > b ? a : b) + 1;
    final newPhase = ConstructionPhase(
      id: 'phase_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      sequenceNumber: nextSeq,
      description: description,
    );
    _phases.add(newPhase);
    _rebuildSequenceMap();
    notifyListeners();
  }

  /// Exports phasing records and active settings to JSON string.
  String exportJson() {
    final payload = {
      'format': 'BIM-Phasing',
      'version': '1.0',
      'active_phase_id': _activePhaseId,
      'active_filter': _activeFilter.name,
      'phases': _phases.map((p) => p.toJson()).toList(),
      'registry': _registry.toJson(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Restores phasing records from JSON string.
  void importJson(String rawJson) {
    try {
      final decoded = json.decode(rawJson) as Map<String, dynamic>;
      if (decoded['phases'] is List) {
        _phases.clear();
        for (final p in decoded['phases'] as List) {
          _phases.add(ConstructionPhase.fromJson(p as Map<String, dynamic>));
        }
        _rebuildSequenceMap();
      }
      if (decoded['active_phase_id'] is String) {
        _activePhaseId = decoded['active_phase_id'] as String;
      }
      if (decoded['active_filter'] is String) {
        _activeFilter = PhaseFilterKind.values.firstWhere(
          (e) => e.name == decoded['active_filter'],
          orElse: () => PhaseFilterKind.showAll,
        );
      }
      if (decoded['registry'] is Map<String, dynamic>) {
        final reg = PhasingRegistry.fromJson(
            decoded['registry'] as Map<String, dynamic>);
        _registry.clear();
        for (final entry in reg.allRecords.entries) {
          _registry.setRecord(entry.value);
        }
      }
      notifyListeners();
    } catch (_) {}
  }
}
