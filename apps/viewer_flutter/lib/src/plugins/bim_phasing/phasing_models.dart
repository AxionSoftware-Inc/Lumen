import 'package:flutter/foundation.dart';

/// Supported phase filter presentation modes.
enum PhaseFilterKind {
  showAll,
  showComplete,
  showPreviousAndDemo,
  showNew;

  String get labelUz {
    switch (this) {
      case PhaseFilterKind.showAll:
        return 'Barchasini ko\'rsatish (Show All)';
      case PhaseFilterKind.showComplete:
        return 'Tugallangan holat (Show Complete)';
      case PhaseFilterKind.showPreviousAndDemo:
        return 'Mavjud va Buziladiganlar (Demo)';
      case PhaseFilterKind.showNew:
        return 'Faqat yangi qurilish (Show New)';
    }
  }
}

/// Real-time status of a single BIM element under an active construction phase.
enum ElementPhaseStatus {
  existing,
  demolished,
  newConstruction,
  temporary,
  future,
  historical;

  String get labelUz {
    switch (this) {
      case ElementPhaseStatus.existing:
        return 'Mavjud';
      case ElementPhaseStatus.demolished:
        return 'Buziladigan (Demolish)';
      case ElementPhaseStatus.newConstruction:
        return 'Yangi qurilish';
      case ElementPhaseStatus.temporary:
        return 'Vaqtinchalik';
      case ElementPhaseStatus.future:
        return 'Kelajakdagi faza';
      case ElementPhaseStatus.historical:
        return 'Oldinroq buzilgan';
    }
  }
}

/// An individual construction project phase (e.g. Existing, Demolition, Phase 1, Phase 2).
@immutable
class ConstructionPhase {
  const ConstructionPhase({
    required this.id,
    required this.name,
    required this.sequenceNumber,
    this.description = '',
  });

  final String id;
  final String name;
  final int sequenceNumber;
  final String description;

  /// Standard industry phases for architectural BIM workflows.
  static const List<ConstructionPhase> defaultPhases = [
    ConstructionPhase(
      id: 'phase_existing',
      name: '1. Mavjud bino (Existing)',
      sequenceNumber: 1,
      description: 'Qurilishdan oldingi mavjud bino va inshootlar holati',
    ),
    ConstructionPhase(
      id: 'phase_demolition',
      name: '2. Buzish ishlari (Demolition)',
      sequenceNumber: 2,
      description: 'Olib tashlanadigan, buziladigan to\'siq va devorlar',
    ),
    ConstructionPhase(
      id: 'phase_new_construction',
      name: '3. Yangi qurilish (New Construction)',
      sequenceNumber: 3,
      description: 'Yangi ko\'tariladigan devorlar, orayopmalar va xonalar',
    ),
  ];

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'sequence_number': sequenceNumber,
        'description': description,
      };

  factory ConstructionPhase.fromJson(Map<String, dynamic> json) {
    return ConstructionPhase(
      id: json['id'] as String? ?? 'phase_${UniqueKey()}',
      name: json['name'] as String? ?? 'Faza',
      sequenceNumber: (json['sequence_number'] as num?)?.toInt() ?? 1,
      description: json['description'] as String? ?? '',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConstructionPhase &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}

/// Phase assignment record for a specific BIM element.
@immutable
class ElementPhaseRecord {
  const ElementPhaseRecord({
    required this.elementId,
    required this.createdPhaseId,
    this.demolishedPhaseId,
  });

  final String elementId;

  /// The phase in which this element was constructed/created.
  final String createdPhaseId;

  /// The phase in which this element was demolished/removed (null if not demolished).
  final String? demolishedPhaseId;

  ElementPhaseRecord copyWith({
    String? createdPhaseId,
    String? demolishedPhaseId,
    bool clearDemolished = false,
  }) {
    return ElementPhaseRecord(
      elementId: elementId,
      createdPhaseId: createdPhaseId ?? this.createdPhaseId,
      demolishedPhaseId:
          clearDemolished ? null : (demolishedPhaseId ?? this.demolishedPhaseId),
    );
  }

  Map<String, dynamic> toJson() => {
        'element_id': elementId,
        'created_phase_id': createdPhaseId,
        if (demolishedPhaseId != null)
          'demolished_phase_id': demolishedPhaseId,
      };

  factory ElementPhaseRecord.fromJson(Map<String, dynamic> json) {
    return ElementPhaseRecord(
      elementId: json['element_id'] as String? ?? '',
      createdPhaseId:
          json['created_phase_id'] as String? ?? 'phase_new_construction',
      demolishedPhaseId: json['demolished_phase_id'] as String?,
    );
  }
}
