import 'package:flutter/foundation.dart';

enum WorkspaceToolTab { model, annotate }

enum AuthoringToolDockSide { left, right }

enum AnnotationWorkspaceTool {
  select,
  dimension,
  chainDimension,
  angularDimension,
  radialDimension,
  roomTag,
  hatchRegion,
  leaderNote,
  spotElevation,
  tag,
  revisionCloud,
  text,
  detailLine,
  symbol,
}

abstract final class WorkspaceToolSelection {
  static WorkspaceToolTab _tab = WorkspaceToolTab.model;
  static AnnotationWorkspaceTool _annotationTool =
      AnnotationWorkspaceTool.select;
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static WorkspaceToolTab get tab => _tab;
  static set tab(WorkspaceToolTab value) {
    if (_tab == value) return;
    _tab = value;
    changes.value++;
  }

  static AnnotationWorkspaceTool get annotationTool => _annotationTool;
  static set annotationTool(AnnotationWorkspaceTool value) {
    if (_annotationTool == value) return;
    _annotationTool = value;
    changes.value++;
  }
}
