import '../../../core/application/render_scene/render_scene_models.dart';
import '../../schedules/domain/project_schedule_kind.dart';
import '../../viewer/domain/view/view_configuration.dart';
import '../../viewer/domain/view/view_presentation.dart';

enum DocumentationScope {
  currentFloorPlan,
  allFloorPlans,
}

class SheetDocumentSettings {
  const SheetDocumentSettings({
    required this.projectName,
    required this.author,
    required this.sheetPrefix,
    required this.scaleDenominator,
    required this.scope,
    required this.generatedAt,
  });

  final String projectName;
  final String author;
  final String sheetPrefix;
  final int scaleDenominator;
  final DocumentationScope scope;
  final DateTime generatedAt;

  String get safeFileName {
    final normalized = projectName
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return '${normalized.isEmpty ? 'tablet_bim' : normalized}_documentation.pdf';
  }

  SheetDocumentSettings copyWith({
    String? projectName,
    String? author,
    String? sheetPrefix,
    int? scaleDenominator,
    DocumentationScope? scope,
    DateTime? generatedAt,
  }) {
    return SheetDocumentSettings(
      projectName: projectName ?? this.projectName,
      author: author ?? this.author,
      sheetPrefix: sheetPrefix ?? this.sheetPrefix,
      scaleDenominator: scaleDenominator ?? this.scaleDenominator,
      scope: scope ?? this.scope,
      generatedAt: generatedAt ?? this.generatedAt,
    );
  }
}

class DocumentationSheet {
  const DocumentationSheet({
    required this.number,
    required this.title,
    required this.level,
  });

  final String number;
  final String title;
  final RenderSceneLevel level;
}

enum SheetViewKind {
  threeD,
  floorPlan,
  elevation,
  section,
  schedule,
}

/// Immutable browser payload used by the tablet drag-and-drop sheet workflow.
///
/// It contains only a semantic view reference. RenderScene snapshots are kept
/// outside the document model so a sheet cannot accidentally become a second
/// source of truth for building geometry.
class SheetViewReference {
  SheetViewReference({
    required this.id,
    required this.label,
    required this.kind,
    this.projectionMode = RenderSceneProjectionMode.topDown,
    this.levelId,
    this.section,
    this.scheduleKind,
    this.scaleDenominator = 100,
    this.cropBounds,
    this.camera,
    RenderSceneDisplayStyle displayStyle = RenderSceneDisplayStyle.solid,
    RenderSceneOrbitProjectionStyle orbitProjectionStyle =
        RenderSceneOrbitProjectionStyle.perspective,
  }) : presentation = ViewPresentation(
          displayStyle: displayStyle,
          orbitProjectionStyle: orbitProjectionStyle,
        );

  final String id;
  final String label;
  final SheetViewKind kind;
  final RenderSceneProjectionMode projectionMode;
  final int? levelId;
  final RenderSceneSection? section;
  final ProjectScheduleKind? scheduleKind;
  final int scaleDenominator;
  final RenderSceneBounds? cropBounds;
  final RenderSceneImportedCamera? camera;
  final ViewPresentation presentation;

  RenderSceneDisplayStyle get displayStyle => presentation.displayStyle;
  RenderSceneOrbitProjectionStyle get orbitProjectionStyle =>
      presentation.orbitProjectionStyle;

  SheetViewReference copyWith({
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
    ProjectScheduleKind? scheduleKind,
    int? scaleDenominator,
  }) {
    return SheetViewReference(
      id: id,
      label: label,
      kind: kind,
      projectionMode: projectionMode,
      levelId: levelId,
      section: section,
      scheduleKind: scheduleKind ?? this.scheduleKind,
      scaleDenominator: scaleDenominator ?? this.scaleDenominator,
      cropBounds: cropBounds,
      camera: camera,
      displayStyle: displayStyle ?? this.displayStyle,
      orbitProjectionStyle: orbitProjectionStyle ?? this.orbitProjectionStyle,
    );
  }
}

enum SheetPaperSize {
  a4(widthMm: 210, heightMm: 297, label: 'A4 (210 × 297 mm)'),
  a3(widthMm: 297, heightMm: 420, label: 'A3 (297 × 420 mm)'),
  a2(widthMm: 420, heightMm: 594, label: 'A2 (420 × 594 mm)'),
  a1(widthMm: 594, heightMm: 841, label: 'A1 (594 × 841 mm)'),
  a0(widthMm: 841, heightMm: 1189, label: 'A0 (841 × 1189 mm)');

  const SheetPaperSize({
    required this.widthMm,
    required this.heightMm,
    required this.label,
  });

  final double widthMm;
  final double heightMm;
  final String label;

  double get shorterMm => widthMm < heightMm ? widthMm : heightMm;
  double get longerMm => widthMm > heightMm ? widthMm : heightMm;
}

enum SheetOrientation {
  landscape,
  portrait;

  bool get isLandscape => this == SheetOrientation.landscape;
  bool get isPortrait => this == SheetOrientation.portrait;
  String get label => this == SheetOrientation.landscape ? 'Landscape (Albom)' : 'Portrait (Kitob)';
}

enum SheetAlignment {
  alignLeft,
  centerHorizontal,
  alignRight,
  alignTop,
  centerVertical,
  alignBottom,
}

class SheetViewportPlacement {
  const SheetViewportPlacement({
    required this.id,
    required this.view,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    this.scale = '1:100',
    this.viewNumber = 1,
    this.showTitle = true,
    this.panX = 0.0,
    this.panY = 0.0,
  });

  final String id;
  final SheetViewReference view;

  /// Normalized paper coordinates. Keeping layout independent of pixels
  /// makes the same sheet deterministic on tablets and in PDF output.
  final double left;
  final double top;
  final double width;
  final double height;
  final String scale;
  final int viewNumber;
  final bool showTitle;
  final double panX;
  final double panY;

  SheetViewportPlacement copyWith({
    String? id,
    SheetViewReference? view,
    double? left,
    double? top,
    double? width,
    double? height,
    String? scale,
    int? viewNumber,
    bool? showTitle,
    double? panX,
    double? panY,
  }) {
    return SheetViewportPlacement(
      id: id ?? this.id,
      view: view ?? this.view,
      left: left ?? this.left,
      top: top ?? this.top,
      width: width ?? this.width,
      height: height ?? this.height,
      scale: scale ?? this.scale,
      viewNumber: viewNumber ?? this.viewNumber,
      showTitle: showTitle ?? this.showTitle,
      panX: panX ?? this.panX,
      panY: panY ?? this.panY,
    );
  }
}

class ProjectSheet {
  const ProjectSheet({
    required this.id,
    required this.number,
    required this.title,
    this.paperSize = SheetPaperSize.a3,
    this.orientation = SheetOrientation.landscape,
    this.projectName = 'BIM Architecture Project',
    this.designer = 'Architect',
    this.checker = 'Lead Engineer',
    this.date = '',
    this.revision = '01',
    this.status = 'Preliminary',
    this.generalNotes = '',
    this.customWidthMm,
    this.customHeightMm,
    this.placements = const <SheetViewportPlacement>[],
  });

  final String id;
  final String number;
  final String title;
  final SheetPaperSize paperSize;
  final SheetOrientation orientation;
  final String projectName;
  final String designer;
  final String checker;
  final String date;
  final String revision;
  final String status;
  final String generalNotes;
  final double? customWidthMm;
  final double? customHeightMm;
  final List<SheetViewportPlacement> placements;

  double get widthMm =>
      customWidthMm ??
      (orientation.isLandscape ? paperSize.longerMm : paperSize.shorterMm);
  double get heightMm =>
      customHeightMm ??
      (orientation.isLandscape ? paperSize.shorterMm : paperSize.longerMm);
  double get aspectRatio => widthMm / heightMm;

  String get formatLabel {
    if (customWidthMm != null && customHeightMm != null) {
      return '${customWidthMm!.round()}×${customHeightMm!.round()} mm';
    }
    return '${paperSize.name.toUpperCase()} ${orientation == SheetOrientation.landscape ? 'Landscape' : 'Portrait'}';
  }

  ProjectSheet copyWith({
    String? id,
    String? number,
    String? title,
    SheetPaperSize? paperSize,
    SheetOrientation? orientation,
    String? projectName,
    String? designer,
    String? checker,
    String? date,
    String? revision,
    String? status,
    String? generalNotes,
    List<SheetViewportPlacement>? placements,
  }) {
    return ProjectSheet(
      id: id ?? this.id,
      number: number ?? this.number,
      title: title ?? this.title,
      paperSize: paperSize ?? this.paperSize,
      orientation: orientation ?? this.orientation,
      projectName: projectName ?? this.projectName,
      designer: designer ?? this.designer,
      checker: checker ?? this.checker,
      date: date ?? this.date,
      revision: revision ?? this.revision,
      status: status ?? this.status,
      generalNotes: generalNotes ?? this.generalNotes,
      customWidthMm: customWidthMm,
      customHeightMm: customHeightMm,
      placements: placements ?? this.placements,
    );
  }
}

List<DocumentationSheet> resolveDocumentationSheets({
  required RenderScene scene,
  required SheetDocumentSettings settings,
  required int? activeLevelId,
}) {
  final levels = scene.levels.toList(growable: false)
    ..sort((a, b) => a.elevationMeters.compareTo(b.elevationMeters));
  if (levels.isEmpty) return const <DocumentationSheet>[];
  final selectedLevels = settings.scope == DocumentationScope.allFloorPlans
      ? levels
      : <RenderSceneLevel>[
          scene.levelById(activeLevelId) ?? levels.first,
        ];
  final prefix = settings.sheetPrefix.trim().isEmpty
      ? 'A'
      : settings.sheetPrefix.trim().toUpperCase();
  return <DocumentationSheet>[
    for (var index = 0; index < selectedLevels.length; index += 1)
      DocumentationSheet(
        number: '$prefix${(101 + index).toString().padLeft(3, '0')}',
        title: _sheetTitle(selectedLevels[index]),
        level: selectedLevels[index],
      ),
  ];
}

String _sheetTitle(RenderSceneLevel level) {
  final lower = level.name.toLowerCase();
  if (lower.contains('roof')) return 'Roof Plan';
  return '${level.name} Floor Plan';
}
