import 'package:flutter/foundation.dart';

import '../application/document_models.dart';
import '../../viewer/domain/view/view_configuration.dart';

/// Owns sheet composition state independently from the model viewport.
///
/// The controller intentionally stores view references and normalized paper
/// rectangles only. Authoritative geometry stays in RenderScene and is
/// resolved by the application service when a viewport is painted.
class SheetWorkspaceController extends ChangeNotifier {
  final List<ProjectSheet> _sheets = <ProjectSheet>[];
  String? _activeSheetId;
  int _nextSheetNumber = 101;
  int _nextPlacementId = 1;
  bool _showGrid = false;
  bool _snapToGrid = false;

  List<ProjectSheet> get sheets => List<ProjectSheet>.unmodifiable(_sheets);
  String? get activeSheetId => _activeSheetId;
  bool get showGrid => _showGrid;
  bool get snapToGrid => _snapToGrid;

  void toggleGrid() {
    _showGrid = !_showGrid;
    notifyListeners();
  }

  void toggleSnap() {
    _snapToGrid = !_snapToGrid;
    notifyListeners();
  }

  ProjectSheet? get activeSheet {
    final id = _activeSheetId;
    if (id == null) return null;
    for (final sheet in _sheets) {
      if (sheet.id == id) return sheet;
    }
    return null;
  }

  ProjectSheet createSheet({
    String title = 'Unnamed Sheet',
    SheetPaperSize paperSize = SheetPaperSize.a3,
    SheetOrientation orientation = SheetOrientation.landscape,
    String projectName = 'BIM Architecture Project',
    String designer = 'Architect',
    String checker = 'Lead Engineer',
  }) {
    final number = 'A${_nextSheetNumber.toString().padLeft(3, '0')}';
    _nextSheetNumber += 1;
    final sheet = ProjectSheet(
      id: 'sheet-$number',
      number: number,
      title: title,
      paperSize: paperSize,
      orientation: orientation,
      projectName: projectName,
      designer: designer,
      checker: checker,
    );
    _sheets.add(sheet);
    _activeSheetId = sheet.id;
    notifyListeners();
    return sheet;
  }

  bool deleteSheet(String sheetId) {
    final index = _sheets.indexWhere((s) => s.id == sheetId);
    if (index < 0) return false;
    _sheets.removeAt(index);
    if (_activeSheetId == sheetId) {
      _activeSheetId = _sheets.isNotEmpty ? _sheets.last.id : null;
    }
    notifyListeners();
    return true;
  }

  ProjectSheet? duplicateSheet(String sheetId) {
    final index = _sheets.indexWhere((s) => s.id == sheetId);
    if (index < 0) return null;
    final source = _sheets[index];
    final number = 'A${_nextSheetNumber.toString().padLeft(3, '0')}';
    _nextSheetNumber += 1;
    final duplicate = source.copyWith(
      id: 'sheet-$number',
      number: number,
      title: '${source.title} (Nusxa)',
      placements: <SheetViewportPlacement>[
        for (final p in source.placements)
          p.copyWith(id: 'viewport-${_nextPlacementId++}'),
      ],
    );
    _sheets.add(duplicate);
    _activeSheetId = duplicate.id;
    notifyListeners();
    return duplicate;
  }

  void updatePaperFormat(
    String sheetId, {
    SheetPaperSize? paperSize,
    SheetOrientation? orientation,
  }) {
    final index = _sheets.indexWhere((s) => s.id == sheetId);
    if (index < 0) return;
    final current = _sheets[index];
    _sheets[index] = current.copyWith(
      paperSize: paperSize ?? current.paperSize,
      orientation: orientation ?? current.orientation,
    );
    notifyListeners();
  }

  void openSheet(String sheetId) {
    if (_activeSheetId == sheetId ||
        !_sheets.any((sheet) => sheet.id == sheetId)) {
      return;
    }
    _activeSheetId = sheetId;
    notifyListeners();
  }

  void closeSheet() {
    if (_activeSheetId == null) return;
    _activeSheetId = null;
    notifyListeners();
  }

  bool placeView({
    required SheetViewReference view,
    required double centerX,
    required double centerY,
  }) {
    final sheet = activeSheet;
    if (sheet == null) return false;
    if (sheet.placements.any((placement) => placement.view.id == view.id)) {
      return false;
    }

    final (defaultWidth, defaultHeight) = switch (view.kind) {
      SheetViewKind.floorPlan => (0.52, 0.60),
      SheetViewKind.threeD => (0.42, 0.42),
      SheetViewKind.elevation || SheetViewKind.section => (0.43, 0.30),
      SheetViewKind.schedule => (0.45, 0.35),
    };
    final defaultScale = switch (view.kind) {
      SheetViewKind.floorPlan ||
      SheetViewKind.elevation ||
      SheetViewKind.section =>
        '1:${view.scaleDenominator}',
      SheetViewKind.threeD => 'NTS',
      SheetViewKind.schedule => 'Jadval',
    };
    var left = (centerX - defaultWidth * 0.5).clamp(0.015, 0.985 - defaultWidth);
    var top = (centerY - defaultHeight * 0.5).clamp(0.015, 0.88 - defaultHeight);
    if (_snapToGrid) {
      left = ((left / 0.02).round() * 0.02).clamp(0.01, 0.985 - defaultWidth);
      top = ((top / 0.02).round() * 0.02).clamp(0.01, 0.88 - defaultHeight);
    }
    final placement = SheetViewportPlacement(
      id: 'viewport-${_nextPlacementId++}',
      view: view,
      left: left,
      top: top,
      width: defaultWidth,
      height: defaultHeight,
      scale: defaultScale,
      viewNumber: sheet.placements.length + 1,
    );
    _replaceSheet(
      sheet.copyWith(
        placements: <SheetViewportPlacement>[
          ...sheet.placements,
          placement,
        ],
      ),
    );
    return true;
  }

  void movePlacement(String placementId, double deltaX, double deltaY) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final next = <SheetViewportPlacement>[
      for (final placement in sheet.placements)
        if (placement.id == placementId)
          () {
            var rawLeft = placement.left + deltaX;
            var rawTop = placement.top + deltaY;
            if (_snapToGrid) {
              rawLeft = (rawLeft / 0.02).round() * 0.02;
              rawTop = (rawTop / 0.02).round() * 0.02;
            }
            return placement.copyWith(
              left: rawLeft.clamp(0.005, 0.995 - placement.width),
              top: rawTop.clamp(0.005, 0.895 - placement.height),
            );
          }()
        else
          placement,
    ];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  void updateViewPresentation(
    String viewId, {
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    var changed = false;
    for (var sheetIndex = 0; sheetIndex < _sheets.length; sheetIndex++) {
      final sheet = _sheets[sheetIndex];
      final next = <SheetViewportPlacement>[
        for (final placement in sheet.placements) ...[
          if (placement.view.id != viewId) placement,
          if (placement.view.id == viewId)
            placement.copyWith(
              view: placement.view.copyWith(
                displayStyle: displayStyle,
                orbitProjectionStyle: orbitProjectionStyle,
              ),
            ),
        ],
      ];
      final sheetChanged = next.indexed.any((entry) {
        final placement = entry.$2;
        final previous = sheet.placements[entry.$1];
        return placement.view.displayStyle != previous.view.displayStyle ||
            placement.view.orbitProjectionStyle !=
                previous.view.orbitProjectionStyle;
      });
      if (sheetChanged) {
        changed = true;
        _sheets[sheetIndex] = sheet.copyWith(placements: next);
      }
    }
    if (changed) notifyListeners();
  }

  void resizePlacement(
      String placementId, double deltaWidth, double deltaHeight) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final next = <SheetViewportPlacement>[
      for (final placement in sheet.placements)
        if (placement.id == placementId)
          placement.copyWith(
            width: (placement.width + deltaWidth)
                .clamp(0.22, 0.99 - placement.left),
            height: (placement.height + deltaHeight)
                .clamp(0.16, 0.89 - placement.top),
          )
        else
          placement,
    ];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  void removePlacement(String placementId) {
    final sheet = activeSheet;
    if (sheet == null) return;
    _replaceSheet(
      sheet.copyWith(
        placements: sheet.placements
            .where((placement) => placement.id != placementId)
            .toList(growable: false),
      ),
    );
  }

  void panPlacementModel(String placementId, double deltaX, double deltaY) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final next = <SheetViewportPlacement>[
      for (final p in sheet.placements)
        if (p.id == placementId)
          p.copyWith(
            panX: p.panX + deltaX,
            panY: p.panY + deltaY,
          )
        else
          p,
    ];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  void resetPlacementPan(String placementId) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final next = <SheetViewportPlacement>[
      for (final p in sheet.placements)
        if (p.id == placementId)
          p.copyWith(
            panX: 0.0,
            panY: 0.0,
          )
        else
          p,
    ];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  void updateSheetMetadata(
    String sheetId, {
    String? title,
    String? number,
    String? projectName,
    String? designer,
    String? checker,
    String? date,
    String? revision,
    String? status,
    String? generalNotes,
  }) {
    final index = _sheets.indexWhere((sheet) => sheet.id == sheetId);
    if (index < 0) return;
    final current = _sheets[index];
    final updated = current.copyWith(
      title: title?.trim().isEmpty == true ? current.title : title?.trim(),
      number: number?.trim().isEmpty == true ? current.number : number?.trim(),
      projectName: projectName?.trim().isEmpty == true
          ? current.projectName
          : projectName?.trim(),
      designer: designer?.trim().isEmpty == true
          ? current.designer
          : designer?.trim(),
      checker: checker?.trim().isEmpty == true
          ? current.checker
          : checker?.trim(),
      date: date?.trim().isEmpty == true ? current.date : date?.trim(),
      revision: revision?.trim().isEmpty == true
          ? current.revision
          : revision?.trim(),
      status: status?.trim().isEmpty == true
          ? current.status
          : status?.trim(),
      generalNotes: generalNotes ?? current.generalNotes,
    );
    _sheets[index] = updated;
    notifyListeners();
  }

  void updateGeneralNotes(String sheetId, String notes) {
    final index = _sheets.indexWhere((sheet) => sheet.id == sheetId);
    if (index < 0) return;
    _sheets[index] = _sheets[index].copyWith(generalNotes: notes.trim());
    notifyListeners();
  }

  void updatePlacementScale(String placementId, String scale) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final next = <SheetViewportPlacement>[
      for (final p in sheet.placements)
        if (p.id == placementId) p.copyWith(scale: scale) else p,
    ];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  void togglePlacementTitle(String placementId, [bool? showTitle]) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final next = <SheetViewportPlacement>[
      for (final p in sheet.placements)
        if (p.id == placementId)
          p.copyWith(showTitle: showTitle ?? !p.showTitle)
        else
          p,
    ];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  void reorderPlacement(String placementId, {required bool bringToFront}) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final target =
        sheet.placements.where((p) => p.id == placementId).firstOrNull;
    if (target == null) return;
    final remaining =
        sheet.placements.where((p) => p.id != placementId).toList();
    final next =
        bringToFront ? [...remaining, target] : [target, ...remaining];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  void alignPlacement(String placementId, SheetAlignment alignment) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final next = <SheetViewportPlacement>[
      for (final p in sheet.placements)
        if (p.id == placementId)
          switch (alignment) {
            SheetAlignment.alignLeft => p.copyWith(left: 0.02),
            SheetAlignment.centerHorizontal => p.copyWith(
                left: ((1.0 - p.width) * 0.5).clamp(0.01, 0.99 - p.width),
              ),
            SheetAlignment.alignRight => p.copyWith(
                left: (0.98 - p.width).clamp(0.01, 0.98),
              ),
            SheetAlignment.alignTop => p.copyWith(top: 0.02),
            SheetAlignment.centerVertical => p.copyWith(
                top: ((0.90 - p.height) * 0.5).clamp(0.01, 0.90 - p.height),
              ),
            SheetAlignment.alignBottom => p.copyWith(
                top: (0.88 - p.height).clamp(0.01, 0.88),
              ),
          }
        else
          p,
    ];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  (double, double) calculateOptimalPlacementSlot() {
    final sheet = activeSheet;
    if (sheet == null || sheet.placements.isEmpty) {
      return (0.48, 0.42);
    }
    final count = sheet.placements.length;
    if (count == 1) {
      final first = sheet.placements.first;
      if (first.left < 0.45) {
        return (0.72, 0.42);
      } else {
        return (0.28, 0.42);
      }
    }
    final slotIndex = count % 4;
    return switch (slotIndex) {
      0 => (0.28, 0.26),
      1 => (0.72, 0.26),
      2 => (0.28, 0.60),
      _ => (0.72, 0.60),
    };
  }

  void applyPlacementPreset(String placementId, SheetViewportLayoutPreset preset) {
    final sheet = activeSheet;
    if (sheet == null) return;
    final next = <SheetViewportPlacement>[
      for (final placement in sheet.placements)
        if (placement.id == placementId)
          switch (preset) {
            SheetViewportLayoutPreset.center => placement.copyWith(
                left: 0.24,
                top: 0.12,
                width: 0.52,
                height: 0.60,
              ),
            SheetViewportLayoutPreset.leftHalf => placement.copyWith(
                left: 0.03,
                top: 0.05,
                width: 0.45,
                height: 0.78,
              ),
            SheetViewportLayoutPreset.rightHalf => placement.copyWith(
                left: 0.51,
                top: 0.05,
                width: 0.45,
                height: 0.78,
              ),
            SheetViewportLayoutPreset.fullSheet => placement.copyWith(
                left: 0.03,
                top: 0.04,
                width: 0.94,
                height: 0.80,
              ),
          }
        else
          placement,
    ];
    _replaceSheet(sheet.copyWith(placements: next));
  }

  void replaceSheets(List<ProjectSheet> sheets) {
    _sheets
      ..clear()
      ..addAll(sheets);
    _activeSheetId = null;
    for (final sheet in _sheets) {
      final numDigits = int.tryParse(sheet.number.replaceAll(RegExp(r'\D'), ''));
      if (numDigits != null && numDigits >= _nextSheetNumber) {
        _nextSheetNumber = numDigits + 1;
      }
      _nextPlacementId += sheet.placements.length;
    }
    notifyListeners();
  }

  void _replaceSheet(ProjectSheet replacement) {
    final index = _sheets.indexWhere((sheet) => sheet.id == replacement.id);
    if (index < 0) return;
    _sheets[index] = replacement;
    notifyListeners();
  }
}

enum SheetViewportLayoutPreset {
  center,
  leftHalf,
  rightHalf,
  fullSheet,
}
