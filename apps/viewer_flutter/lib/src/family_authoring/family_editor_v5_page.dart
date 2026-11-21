import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../features/families/presentation/viewport/family_authoring_viewport.dart';
import '../features/families/presentation/panels/family_constraints_panel.dart';
import '../features/families/application/dependencies/family_dependency_resolver.dart';
import '../features/families/domain/document/family_document.dart';
import '../features/families/application/library/family_asset_file.dart';
import '../features/families/infrastructure/library/family_file_store.dart';
import '../features/families/domain/geometry/family_geometry.dart';
import '../features/families/presentation/dialogs/family_import_units_dialog.dart';
import 'family_mesh_importer.dart';
import '../features/families/presentation/dialogs/family_nested_feature_dialog.dart';
import '../features/families/presentation/sketch/family_sketch_canvas.dart';
import '../features/families/domain/validation/family_validation.dart';
import '../features/families/infrastructure/library/family_library_authoring_scene_builder.dart';
import '../features/families/infrastructure/library/family_library_dependency_resolver.dart';

part 'family_editor_ribbon.dart';
part 'family_editor_workspace.dart';
part 'family_editor_inspector.dart';
part 'family_editor_modeling_actions.dart';
part 'family_editor_sketch_actions.dart';
part 'family_editor_storage_actions.dart';

/// Direct-manipulation Family Editor.
///
/// The production project viewport remains the only 3D viewport. V5 changes
/// authoring semantics: tools are modal commands with live preview, viewport
/// picking, direct gizmos and explicit Apply/Cancel boundaries. The feature
/// graph is kept as optional history rather than being the primary interface.
class FamilyEditorV5Page extends StatefulWidget {
  const FamilyEditorV5Page({
    super.key,
    this.initialAsset,
  });

  final FamilyAssetFile? initialAsset;

  @override
  State<FamilyEditorV5Page> createState() => _FamilyEditorV5PageState();
}

enum _Tool {
  select,
  sketch,
  extrude,
  revolve,
  move,
  rotate,
  scale,
  union,
  subtract,
}

enum _CloseAction { save, discard }

final class _TransformSnapshot {
  const _TransformSnapshot({
    required this.x,
    required this.y,
    required this.z,
    required this.rotation,
    required this.scale,
  });

  final double x;
  final double y;
  final double z;
  final double rotation;
  final double scale;
}

class _FamilyEditorV5PageState extends State<FamilyEditorV5Page> {
  late FamilyDocument _document;
  late final TextEditingController _nameController;

  String? _assetPath;
  String? _selectedTypeId;
  String? _selectedFeatureId;
  String? _activeSketchId;
  _Tool _tool = _Tool.select;
  bool _dirty = false;
  bool _showHistory = false;
  bool _showAdvancedSketch = false;
  String? _status;

  final List<FamilyDocument> _undo = <FamilyDocument>[];
  final List<FamilyDocument> _redo = <FamilyDocument>[];
  FamilyDocument? _operationBaseDocument;
  bool _operationBaseDirty = false;

  String? _draftFeatureId;
  String? _profileId;
  String? _transformSourceId;
  String? _booleanBaseId;
  String? _booleanToolId;
  String _extrudeDepth = '1.0';
  String _revolveAngle = '360';
  String _tx = '0';
  String _ty = '0';
  String _tz = '0';
  String _rotation = '0';
  String _scale = '1';
  _TransformSnapshot? _gizmoStart;
  double? _scalarGizmoStart;

  String? _previewKey;
  Future<FamilyEvaluatedMesh>? _previewFuture;

  @override
  void initState() {
    super.initState();
    final asset = widget.initialAsset;
    _document = asset?.document ?? FamilyDocument.starter();
    _assetPath = asset?.path;
    _selectedTypeId = asset?.preferredTypeId ?? _document.types.first.id;
    _selectedFeatureId = _lastSolid(_document)?.id;
    _nameController = TextEditingController(text: _document.name);
    _dirty = asset == null;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  FamilyTypeDefinition get _selectedType {
    for (final type in _document.types) {
      if (type.id == _selectedTypeId) return type;
    }
    return _document.types.first;
  }

  FamilyFeature? get _selectedFeature => _featureById(_selectedFeatureId);

  FamilySketch? get _activeSketch {
    final id = _activeSketchId;
    if (id == null) return null;
    for (final sketch in _document.sketches) {
      if (sketch.id == id) return sketch;
    }
    return null;
  }

  FamilyFeature? _featureById(String? id) {
    if (id == null) return null;
    for (final feature in _document.features) {
      if (feature.id == id) return feature;
    }
    return null;
  }

  void _rebuildFamilyEditor([VoidCallback? fn]) {
    if (mounted) {
      if (fn != null) {
        setState(fn);
      } else {
        setState(() {});
      }
    }
  }

  void _invalidatePreview() {
    _previewKey = null;
    _previewFuture = null;
  }

  void _setWorkingDocument(FamilyDocument next, {String? status}) {
    setState(() {
      _document = next;
      _dirty = true;
      _status = status;
      _invalidatePreview();
      if (!_document.types.any((type) => type.id == _selectedTypeId)) {
        _selectedTypeId = _document.types.first.id;
      }
      if (!_document.features
          .any((feature) => feature.id == _selectedFeatureId)) {
        _selectedFeatureId = _lastSolid(_document)?.id;
      }
    });
  }

  void _commitDocument(FamilyDocument next, {String? status}) {
    if (next.toJsonText() == _document.toJsonText()) return;
    _undo.add(_document);
    _redo.clear();
    _setWorkingDocument(next, status: status);
  }

  void _undoChange() {
    if (_undo.isEmpty || _tool != _Tool.select) return;
    _redo.add(_document);
    final previous = _undo.removeLast();
    setState(() {
      _document = previous;
      _dirty = true;
      _nameController.text = previous.name;
      _selectedFeatureId = _lastSolid(previous)?.id;
      _invalidatePreview();
    });
  }

  void _redoChange() {
    if (_redo.isEmpty || _tool != _Tool.select) return;
    _undo.add(_document);
    final next = _redo.removeLast();
    setState(() {
      _document = next;
      _dirty = true;
      _nameController.text = next.name;
      _selectedFeatureId = _lastSolid(next)?.id;
      _invalidatePreview();
    });
  }

  bool get _textEditingHasFocus {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.escape) {
      if (_tool != _Tool.select) {
        _cancelTool();
        return KeyEventResult.handled;
      }
      if (_selectedFeatureId != null) {
        setState(() {
          _selectedFeatureId = null;
          _status = null;
        });
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Never hijack native text editing. Ctrl/Cmd+Z, Backspace and Enter must
    // keep their normal field semantics while an EditableText owns focus.
    if (_textEditingHasFocus) return KeyEventResult.ignored;

    final keyboard = HardwareKeyboard.instance;
    final command = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (command && key == LogicalKeyboardKey.keyS) {
      if (_tool == _Tool.select) {
        unawaited(_save());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (command && key == LogicalKeyboardKey.keyZ) {
      if (keyboard.isShiftPressed) {
        _redoChange();
      } else {
        _undoChange();
      }
      return KeyEventResult.handled;
    }
    if (command && key == LogicalKeyboardKey.keyY) {
      _redoChange();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (_tool == _Tool.sketch) {
        _finishSketch();
        return KeyEventResult.handled;
      }
      if (_tool != _Tool.select) {
        _commitTool();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (_tool == _Tool.select && _selectedFeature != null) {
        unawaited(_deleteSelected());
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }



  Future<FamilyEvaluatedMesh> _previewMesh() {
    final preview = _previewDocument;
    final key = '${_selectedType.id}\u001f${preview.toJsonText()}';
    if (_previewFuture != null && _previewKey == key) return _previewFuture!;
    _previewKey = key;
    _previewFuture = () async {
      FamilyDocument evaluated = preview;
      if (preview.features.any(
        (feature) => feature.kind == FamilyFeatureKind.nestedFamily,
      )) {
        evaluated = await FamilyLibraryDependencyResolver.resolve(
          preview,
          _selectedType,
        );
      }
      return FamilyGeometryEvaluator.evaluateMesh(evaluated, _selectedType);
    }();
    return _previewFuture!;
  }

  bool get _isCandidatePickMode {
    if (_tool == _Tool.move || _tool == _Tool.rotate || _tool == _Tool.scale) {
      return _transformSourceId == null;
    }
    if (_tool == _Tool.union || _tool == _Tool.subtract) {
      return _booleanBaseId == null || _booleanToolId == null;
    }
    return false;
  }

  Set<String> get _candidateFeatureIds =>
      _eligibleSolids().map((feature) => feature.id).toSet();

  Set<String> get _pickedFeatureIds => <String>{
        if (_transformSourceId != null) _transformSourceId!,
        if (_booleanBaseId != null) _booleanBaseId!,
        if (_booleanToolId != null) _booleanToolId!,
      };

  String? get _viewportPrompt {
    if (_tool == _Tool.move || _tool == _Tool.rotate || _tool == _Tool.scale) {
      if (_transformSourceId == null) {
        return 'Tap a solid, then drag the ${_toolLabel(_tool)} gizmo.';
      }
      return 'Drag the gizmo on the model · release commits one step.';
    }
    if (_tool == _Tool.union || _tool == _Tool.subtract) {
      if (_booleanBaseId == null) return '1/2 · Tap the Base solid.';
      if (_booleanToolId == null) return '2/2 · Tap the Tool solid.';
      return _tool == _Tool.subtract
          ? 'Preview: Tool is cut from Base · Apply or Cancel.'
          : 'Preview: Base and Tool are joined · Apply or Cancel.';
    }
    if (_tool == _Tool.extrude) {
      return 'Drag the blue D handle or enter Depth · live preview · Apply when ready.';
    }
    if (_tool == _Tool.revolve) {
      return 'Drag the orange ring or enter Angle · live preview · Apply when ready.';
    }
    return null;
  }

  FamilyGizmoMode get _gizmoMode => switch (_tool) {
        _Tool.extrude => FamilyGizmoMode.extrude,
        _Tool.revolve => FamilyGizmoMode.revolve,
        _Tool.move => FamilyGizmoMode.move,
        _Tool.rotate => FamilyGizmoMode.rotate,
        _Tool.scale => FamilyGizmoMode.scale,
        _ => FamilyGizmoMode.none,
      };

  bool get _showGizmo => switch (_tool) {
        _Tool.extrude ||
        _Tool.revolve =>
          _profileId != null && _draftFeatureId != null,
        _Tool.move ||
        _Tool.rotate ||
        _Tool.scale =>
          _transformSourceId != null && _draftFeatureId != null,
        _ => false,
      };

  void _handleViewportFeature(String? featureId) {
    if (featureId == null) return;
    if (_tool == _Tool.select) {
      setState(() {
        _selectedFeatureId = featureId;
        _status = null;
      });
      return;
    }
    if (_tool == _Tool.move || _tool == _Tool.rotate || _tool == _Tool.scale) {
      if (!_eligibleSolids().any((feature) => feature.id == featureId)) return;
      setState(() {
        _transformSourceId = featureId;
        _status = 'Drag the ${_toolLabel(_tool)} gizmo on the model.';
        _invalidatePreview();
      });
      return;
    }
    if (_tool == _Tool.union || _tool == _Tool.subtract) {
      if (!_eligibleSolids().any((feature) => feature.id == featureId)) return;
      setState(() {
        if (_booleanBaseId == null || _booleanBaseId == featureId) {
          _booleanBaseId = featureId;
          _booleanToolId = _booleanToolId == featureId ? null : _booleanToolId;
          _status = '2/2 · Now tap the Tool solid.';
        } else if (_booleanToolId == null) {
          _booleanToolId = featureId;
          _status = 'Boolean preview ready. Apply when it looks right.';
        }
        _invalidatePreview();
      });
    }
  }

  void _onGizmoBegin(FamilyGizmoAxis axis) {
    if (_tool == _Tool.extrude) {
      _scalarGizmoStart = math.max(0.01, _parse(_extrudeDepth, 1));
      return;
    }
    if (_tool == _Tool.revolve) {
      _scalarGizmoStart =
          _parse(_revolveAngle, 360).clamp(1.0, 360.0).toDouble();
      return;
    }
    _gizmoStart = _TransformSnapshot(
      x: _parse(_tx, 0),
      y: _parse(_ty, 0),
      z: _parse(_tz, 0),
      rotation: _parse(_rotation, 0),
      scale: math.max(0.001, _parse(_scale, 1)),
    );
  }

  void _onGizmoChanged(FamilyGizmoAxis axis, double delta) {
    if (_tool == _Tool.extrude && axis == FamilyGizmoAxis.z) {
      final start = _scalarGizmoStart;
      if (start == null) return;
      setState(() {
        _extrudeDepth = _format(math.max(0.01, start + delta));
        _invalidatePreview();
      });
      return;
    }
    if (_tool == _Tool.revolve && axis == FamilyGizmoAxis.rotation) {
      final start = _scalarGizmoStart;
      if (start == null) return;
      setState(() {
        _revolveAngle = _format((start + delta).clamp(1.0, 360.0).toDouble());
        _invalidatePreview();
      });
      return;
    }

    final start = _gizmoStart;
    if (start == null) return;
    setState(() {
      switch (axis) {
        case FamilyGizmoAxis.x:
          _tx = _format(start.x + delta);
          break;
        case FamilyGizmoAxis.y:
          _ty = _format(start.y + delta);
          break;
        case FamilyGizmoAxis.z:
          _tz = _format(start.z + delta);
          break;
        case FamilyGizmoAxis.rotation:
          _rotation = _format(start.rotation + delta);
          break;
        case FamilyGizmoAxis.scale:
          _scale = _format(math.max(0.001, start.scale * math.exp(delta)));
          break;
      }
      _invalidatePreview();
    });
  }

  void _onGizmoEnd(FamilyGizmoAxis axis) {
    if (_tool == _Tool.extrude || _tool == _Tool.revolve) {
      _scalarGizmoStart = null;
      return;
    }
    _gizmoStart = null;
    _commitTool(stayInTool: true, status: '${_toolLabel(_tool)} committed.');
  }

  void _commitTool({bool stayInTool = false, String? status}) {
    final candidate = _previewDocument;
    if (candidate.toJsonText() == _document.toJsonText()) {
      setState(() => _status = 'Nothing to apply yet.');
      return;
    }
    final validation = FamilyDocumentValidator.validate(candidate);
    if (!validation.isValid) {
      setState(() => _status = validation.errors.first);
      return;
    }
    _undo.add(_document);
    _redo.clear();
    final committedFeatureId = _draftFeatureId;
    setState(() {
      _document = candidate;
      _dirty = true;
      _selectedFeatureId = committedFeatureId ?? _selectedFeatureId;
      _status = status ?? '${_toolLabel(_tool)} applied.';
      _invalidatePreview();
      if (stayInTool) {
        _operationBaseDocument = _document;
        _operationBaseDirty = true;
        if (_tool == _Tool.move ||
            _tool == _Tool.rotate ||
            _tool == _Tool.scale) {
          _prepareTransform(_tool);
        }
      } else {
        _tool = _Tool.select;
        _operationBaseDocument = null;
        _draftFeatureId = null;
        _transformSourceId = null;
        _booleanBaseId = null;
        _booleanToolId = null;
      }
    });
  }


  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: PopScope<void>(
        canPop: !_dirty && _tool == _Tool.select,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_requestClose());
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          appBar: _buildAppBar(),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 1000;
                return Column(
                  children: <Widget>[
                    _buildRibbon(),
                    const Divider(height: 1),
                    Expanded(
                      child: wide
                          ? Row(
                              children: <Widget>[
                                Expanded(child: _buildWorkspace()),
                                const VerticalDivider(width: 1),
                                SizedBox(width: 330, child: _buildInspector()),
                              ],
                            )
                          : Column(
                              children: <Widget>[
                                Expanded(child: _buildWorkspace()),
                                const Divider(height: 1),
                                SizedBox(height: 265, child: _buildInspector()),
                              ],
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

double _parse(String raw, double fallback) =>
    double.tryParse(raw.trim().replaceAll(',', '.')) ?? fallback;

String _format(double value) {
  final fixed = value.toStringAsFixed(4);
  return fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

bool _isSolid(FamilyFeatureKind kind) =>
    kind == FamilyFeatureKind.box ||
    kind == FamilyFeatureKind.extrude ||
    kind == FamilyFeatureKind.revolve ||
    kind == FamilyFeatureKind.booleanUnion ||
    kind == FamilyFeatureKind.booleanSubtract ||
    kind == FamilyFeatureKind.transform ||
    kind == FamilyFeatureKind.freeformMesh ||
    kind == FamilyFeatureKind.nestedFamily;

FamilyFeature? _lastSolid(FamilyDocument document) {
  for (var index = document.features.length - 1; index >= 0; index--) {
    if (_isSolid(document.features[index].kind)) {
      return document.features[index];
    }
  }
  return null;
}

String _featureName(FamilyFeature feature) =>
    feature.label.trim().isEmpty
        ? _kindLabel(feature.kind)
        : feature.label.trim();

String _kindLabel(FamilyFeatureKind kind) => switch (kind) {
      FamilyFeatureKind.box => 'Box',
      FamilyFeatureKind.profile => 'Profile',
      FamilyFeatureKind.extrude => 'Extrude',
      FamilyFeatureKind.revolve => 'Revolve',
      FamilyFeatureKind.booleanUnion => 'Union',
      FamilyFeatureKind.booleanSubtract => 'Subtract',
      FamilyFeatureKind.transform => 'Transform',
      FamilyFeatureKind.freeformMesh => 'Imported mesh',
      FamilyFeatureKind.nestedFamily => 'Nested family',
    };

IconData _featureIcon(FamilyFeatureKind kind) => switch (kind) {
      FamilyFeatureKind.box => Icons.view_in_ar_outlined,
      FamilyFeatureKind.profile => Icons.polyline_outlined,
      FamilyFeatureKind.extrude => Icons.height,
      FamilyFeatureKind.revolve => Icons.rotate_right_outlined,
      FamilyFeatureKind.booleanUnion => Icons.merge_type_outlined,
      FamilyFeatureKind.booleanSubtract => Icons.call_split_outlined,
      FamilyFeatureKind.transform => Icons.open_with_outlined,
      FamilyFeatureKind.freeformMesh => Icons.category_outlined,
      FamilyFeatureKind.nestedFamily => Icons.account_tree_outlined,
    };

String _featureDescription(FamilyFeature feature) =>
    switch (feature.kind) {
      FamilyFeatureKind.box => 'Base parametric solid.',
      FamilyFeatureKind.profile => '2D sketch used by solid features.',
      FamilyFeatureKind.extrude => 'Closed profile extruded into a solid.',
      FamilyFeatureKind.revolve => 'Closed profile revolved around its axis.',
      FamilyFeatureKind.booleanUnion => 'Two solids joined into one result.',
      FamilyFeatureKind.booleanSubtract =>
        'Tool solid cut from the Base solid.',
      FamilyFeatureKind.transform => 'Moved, rotated or scaled result.',
      FamilyFeatureKind.freeformMesh => 'Imported render-ready mesh.',
      FamilyFeatureKind.nestedFamily => 'Reusable child family instance.',
    };

String _dimensionLabel(String id) => switch (id) {
      'width' => 'W',
      'depth' => 'D',
      'height' => 'H',
      _ => id,
    };

String _toolLabel(_Tool tool) => switch (tool) {
      _Tool.select => 'Select',
      _Tool.sketch => 'Sketch',
      _Tool.extrude => 'Extrude',
      _Tool.revolve => 'Revolve',
      _Tool.move => 'Move',
      _Tool.rotate => 'Rotate',
      _Tool.scale => 'Scale',
      _Tool.union => 'Union',
      _Tool.subtract => 'Subtract',
    };

String _toolVerb(_Tool tool) => switch (tool) {
      _Tool.move => 'move',
      _Tool.rotate => 'rotate',
      _Tool.scale => 'scale',
      _ => 'modify',
    };
