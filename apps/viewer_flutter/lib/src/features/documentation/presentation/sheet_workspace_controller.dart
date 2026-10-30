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

  List<ProjectSheet> get sheets => List<ProjectSheet>.unmodifiable(_sheets);
  String? get activeSheetId => _activeSheetId;

  ProjectSheet? get activeSheet {
    final id = _activeSheetId;
    if (id == null) return null;
    for (final sheet in _sheets) {
      if (sheet.id == id) return sheet;
    }
    return null;
  }

  ProjectSheet createSheet({String title = 'Unnamed Sheet'}) {
    final number = 'A${_nextSheetNumber.toString().padLeft(3, '0')}';
    _nextSheetNumber += 1;
    final sheet = ProjectSheet(
      id: 'sheet-$number',
      number: number,
      title: title,
    );
    _sheets.add(sheet);
    _activeSheetId = sheet.id;
    notifyListeners();
    return sheet;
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
    final placement = SheetViewportPlacement(
      id: 'viewport-${_nextPlacementId++}',
      view: view,
      left: (centerX - defaultWidth * 0.5).clamp(0.015, 0.985 - defaultWidth),
      top: (centerY - defaultHeight * 0.5).clamp(0.015, 0.88 - defaultHeight),
      width: defaultWidth,
      height: defaultHeight,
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
          placement.copyWith(
            left:
                (placement.left + deltaX).clamp(0.005, 0.995 - placement.width),
            top:
                (placement.top + deltaY).clamp(0.005, 0.895 - placement.height),
          )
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

  void updateSheetMetadata(
    String sheetId, {
    String? title,
    String? number,
  }) {
    final index = _sheets.indexWhere((sheet) => sheet.id == sheetId);
    if (index < 0) return;
    final current = _sheets[index];
    final updated = current.copyWith(
      title: title?.trim().isEmpty == true ? current.title : title?.trim(),
      number: number?.trim().isEmpty == true ? current.number : number?.trim(),
    );
    _sheets[index] = updated;
    notifyListeners();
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
