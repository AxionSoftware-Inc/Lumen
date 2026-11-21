/// Semantic project templates exposed by the application start flow.
enum ProjectTemplate {
  default3,
  tower9,
  campus6x9,
  town9,
  megatown100x9,
  megacity100x90,
  modern3,
  glassTower9,
  glassCampus6x9,
  professionalHouse,
  structuralFrame,
  structuralPlusWalls,
}

/// Presentation-safe recovery metadata.
///
/// Reading/deleting recovery files remains an infrastructure responsibility;
/// the start screen only needs a project label plus callbacks supplied by
/// composition.
final class ProjectRecoverySummary {
  const ProjectRecoverySummary({required this.projectName});

  final String projectName;
}

/// Presentation metadata for a saved user project document on local storage.
final class SavedProjectSummary {
  const SavedProjectSummary({
    required this.id,
    required this.name,
    required this.path,
    required this.modifiedAt,
    this.fileSizeBytes = 0,
  });

  final String id;
  final String name;
  final String path;
  final DateTime modifiedAt;
  final int fileSizeBytes;
}

