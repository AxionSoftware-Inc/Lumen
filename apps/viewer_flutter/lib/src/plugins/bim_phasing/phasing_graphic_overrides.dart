import 'package:flutter/material.dart';
import 'phasing_models.dart';

/// Computed visual rendering appearance for an element under the active phase and filter.
@immutable
class PhasingAppearance {
  const PhasingAppearance({
    required this.isVisible,
    required this.status,
    required this.statusLabel,
    this.colorOverride,
    this.opacity = 1.0,
    this.isDashed = false,
  });

  final bool isVisible;
  final ElementPhaseStatus status;
  final String statusLabel;
  final Color? colorOverride;
  final double opacity;
  final bool isDashed;

  static const PhasingAppearance normal = PhasingAppearance(
    isVisible: true,
    status: ElementPhaseStatus.newConstruction,
    statusLabel: 'Normal',
  );

  static const PhasingAppearance hidden = PhasingAppearance(
    isVisible: false,
    status: ElementPhaseStatus.future,
    statusLabel: 'Yashirilgan',
  );
}

/// Evaluator that determines element visibility and graphic overrides
/// based on Autodesk Revit / buildingSMART phasing rules.
class PhasingGraphicEvaluator {
  const PhasingGraphicEvaluator();

  /// Resolves the lifecycle status of an element in relation to the active phase.
  static ElementPhaseStatus resolveElementStatus({
    required ElementPhaseRecord? record,
    required String activePhaseId,
    required Map<String, int> phaseSequenceMap,
  }) {
    if (record == null) {
      // Elements without explicit phase belong to the default new construction
      return ElementPhaseStatus.newConstruction;
    }

    final activeSeq = phaseSequenceMap[activePhaseId] ?? 1;
    final createdSeq = phaseSequenceMap[record.createdPhaseId] ?? 1;
    final demolishedSeq = record.demolishedPhaseId != null
        ? phaseSequenceMap[record.demolishedPhaseId!]
        : null;

    // Case 1: Created in a future phase
    if (createdSeq > activeSeq) {
      return ElementPhaseStatus.future;
    }

    // Case 2: Demolished in a past phase
    if (demolishedSeq != null && demolishedSeq < activeSeq) {
      return ElementPhaseStatus.historical;
    }

    // Case 3: Created in this phase AND demolished in this phase (Temporary)
    if (createdSeq == activeSeq && demolishedSeq == activeSeq) {
      return ElementPhaseStatus.temporary;
    }

    // Case 4: Demolished in this phase
    if (demolishedSeq == activeSeq) {
      return ElementPhaseStatus.demolished;
    }

    // Case 5: Created in this phase
    if (createdSeq == activeSeq) {
      return ElementPhaseStatus.newConstruction;
    }

    // Case 6: Created earlier and not yet demolished (Existing)
    return ElementPhaseStatus.existing;
  }

  /// Evaluates full rendering appearance according to the selected PhaseFilterKind.
  static PhasingAppearance evaluate({
    required ElementPhaseRecord? record,
    required String activePhaseId,
    required Map<String, int> phaseSequenceMap,
    required PhaseFilterKind filter,
  }) {
    final status = resolveElementStatus(
      record: record,
      activePhaseId: activePhaseId,
      phaseSequenceMap: phaseSequenceMap,
    );

    // Historical elements (demolished in the past) or future elements are never visible
    if (status == ElementPhaseStatus.future ||
        status == ElementPhaseStatus.historical) {
      return PhasingAppearance(
        isVisible: false,
        status: status,
        statusLabel: status.labelUz,
      );
    }

    switch (filter) {
      case PhaseFilterKind.showAll:
        return _evaluateShowAll(status);

      case PhaseFilterKind.showComplete:
        return _evaluateShowComplete(status);

      case PhaseFilterKind.showPreviousAndDemo:
        return _evaluateShowPreviousAndDemo(status);

      case PhaseFilterKind.showNew:
        return _evaluateShowNew(status);
    }
  }

  static PhasingAppearance _evaluateShowAll(ElementPhaseStatus status) {
    switch (status) {
      case ElementPhaseStatus.existing:
        return const PhasingAppearance(
          isVisible: true,
          status: ElementPhaseStatus.existing,
          statusLabel: 'Mavjud',
          colorOverride: Color(0xFF9E9E9E), // Halftone grey
          opacity: 0.85,
        );
      case ElementPhaseStatus.demolished:
        return const PhasingAppearance(
          isVisible: true,
          status: ElementPhaseStatus.demolished,
          statusLabel: 'Buzish',
          colorOverride: Color(0xFFE53935), // Red
          opacity: 0.75,
          isDashed: true,
        );
      case ElementPhaseStatus.newConstruction:
        return const PhasingAppearance(
          isVisible: true,
          status: ElementPhaseStatus.newConstruction,
          statusLabel: 'Yangi',
          colorOverride: null, // Natural BIM color
        );
      case ElementPhaseStatus.temporary:
        return const PhasingAppearance(
          isVisible: true,
          status: ElementPhaseStatus.temporary,
          statusLabel: 'Vaqtinchalik',
          colorOverride: Color(0xFFFFB300), // Amber
          opacity: 0.8,
          isDashed: true,
        );
      case ElementPhaseStatus.future:
      case ElementPhaseStatus.historical:
        return PhasingAppearance.hidden;
    }
  }

  static PhasingAppearance _evaluateShowComplete(ElementPhaseStatus status) {
    switch (status) {
      case ElementPhaseStatus.existing:
      case ElementPhaseStatus.newConstruction:
        return PhasingAppearance(
          isVisible: true,
          status: status,
          statusLabel: status.labelUz,
          colorOverride: null, // Render natural element materials
        );
      case ElementPhaseStatus.demolished:
      case ElementPhaseStatus.temporary:
      case ElementPhaseStatus.future:
      case ElementPhaseStatus.historical:
        // Demolished objects must not appear in completed phase view
        return const PhasingAppearance(
          isVisible: false,
          status: ElementPhaseStatus.demolished,
          statusLabel: 'Buzilgan (Yashirilgan)',
        );
    }
  }

  static PhasingAppearance _evaluateShowPreviousAndDemo(
      ElementPhaseStatus status) {
    switch (status) {
      case ElementPhaseStatus.existing:
        return const PhasingAppearance(
          isVisible: true,
          status: ElementPhaseStatus.existing,
          statusLabel: 'Mavjud',
          colorOverride: Color(0xFF9E9E9E), // Halftone grey
          opacity: 0.65,
        );
      case ElementPhaseStatus.demolished:
        return const PhasingAppearance(
          isVisible: true,
          status: ElementPhaseStatus.demolished,
          statusLabel: 'Buzish',
          colorOverride: Color(0xFFE53935), // Red
          isDashed: true,
        );
      case ElementPhaseStatus.newConstruction:
      case ElementPhaseStatus.temporary:
      case ElementPhaseStatus.future:
      case ElementPhaseStatus.historical:
        return PhasingAppearance.hidden;
    }
  }

  static PhasingAppearance _evaluateShowNew(ElementPhaseStatus status) {
    switch (status) {
      case ElementPhaseStatus.newConstruction:
        return const PhasingAppearance(
          isVisible: true,
          status: ElementPhaseStatus.newConstruction,
          statusLabel: 'Yangi qurilish',
          colorOverride: null,
        );
      case ElementPhaseStatus.existing:
      case ElementPhaseStatus.demolished:
      case ElementPhaseStatus.temporary:
      case ElementPhaseStatus.future:
      case ElementPhaseStatus.historical:
        return PhasingAppearance.hidden;
    }
  }
}
