part of 'render_scene_viewport_widget.dart';

extension _RenderSceneViewportAnnotationHost on _RenderSceneViewportState {
  Widget _buildAnnotationTextEditor(BuildContext context) {
    final controller = _annotationTextController!;
    final focusNode = _annotationTextFocusNode!;
    final theme = Theme.of(context);
    return Positioned(
      left: 16,
      right: 16,
      bottom: 24,
      child: SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              elevation: 12,
              shadowColor: Colors.black45,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color:
                      theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.edit_note,
                          color: theme.colorScheme.primary,
                          size: 24,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _annotationTextTitle,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          tooltip: 'Cancel',
                          onPressed: _cancelAnnotationTextEditor,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      focusNode: focusNode,
                      autofocus: true,
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        labelText: _annotationTextHint,
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) =>
                          _finishAnnotationTextEditor(controller.text),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton(
                          onPressed: _cancelAnnotationTextEditor,
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () => _finishAnnotationTextEditor(
                            controller.text,
                          ),
                          child: Text(_annotationTextActionLabel),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _finishAnnotationTextEditor(String rawValue) {
    final completer = _annotationTextCompleter;
    if (completer == null || completer.isCompleted) return;
    final value = rawValue.trim();
    _annotationTextFocusNode?.unfocus();
    completer.complete(value.isEmpty ? null : value);
  }

  void _cancelAnnotationTextEditor() {
    final completer = _annotationTextCompleter;
    if (completer == null || completer.isCompleted) return;
    _annotationTextFocusNode?.unfocus();
    completer.complete(null);
  }

  RenderSceneProjection? _annotationProjection() {
    final scene = widget.controller.scene;
    final size = context.size;
    if (scene == null || size == null || size.isEmpty) return null;
    return RenderSceneProjection(
      sceneBounds: scene.bounds,
      canvasSize: size,
      projectionMode: widget.controller.projectionMode,
      orbitProjectionStyle: widget.controller.orbitProjectionStyle,
      planCamera: widget.controller.planCamera,
      camera: widget.controller.camera,
      padding: 48,
    );
  }

  RenderSceneObject? _annotationObjectAt(Offset position) {
    final scene = widget.controller.scene;
    final size = context.size;
    if (scene == null || size == null || size.isEmpty) return null;
    return RenderSceneViewportHitTest.objectAtPosition(
      scene: scene,
      controller: widget.controller,
      size: size,
      position: position,
      interactionMode: RenderSceneInteractionMode.select,
      authoringPickKinds: const <String>{},
      touchFriendly: true,
    );
  }


  Future<void> _editSelectedLabel() async {
    final selectedId = AnnotationWorkspaceRuntime.selectedAnnotationId.value;
    final annotationIndex = _selectedAnnotationIndex();
    if (selectedId == null || annotationIndex == null) return;
    final current = _selectedAnnotationLabel(annotationIndex);
    if (current == null) return;
    final value = await _promptText(
      title: 'Edit annotation',
      hint: 'Annotation text',
      initialValue: current,
      actionLabel: 'Save',
    );
    if (!mounted || value == null || value.isEmpty) return;
    final changed = AnnotationWorkspaceRuntime.document
        .replaceAnnotationLabel(selectedId, value);
    if (changed) _showAnnotationMessage('Annotation updated.');
  }

  void _duplicateSelectedAnnotation() {
    final selectedId = AnnotationWorkspaceRuntime.selectedAnnotationId.value;
    if (selectedId == null) return;
    final duplicated =
        AnnotationWorkspaceRuntime.document.duplicateAnnotation(selectedId);
    if (!duplicated) return;
    _showAnnotationMessage('Annotation duplicated.');
  }

  void _toggleSelectedMove() {
    if (AnnotationWorkspaceRuntime.moveSelectedArmed.value) {
      AnnotationWorkspaceRuntime.cancelSelectedMove();
      _showAnnotationMessage('Annotation move cancelled.');
      return;
    }
    if (_selectedAnnotationIndex() == null) return;
    AnnotationWorkspaceRuntime.armSelectedMove();
    _showAnnotationMessage('Tap the new annotation location.');
  }

  void _deleteSelectedAnnotation() {
    final selectedId = AnnotationWorkspaceRuntime.selectedAnnotationId.value;
    if (selectedId == null) return;
    final deleted =
        AnnotationWorkspaceRuntime.document.deleteAnnotation(selectedId);
    if (!deleted) return;
    AnnotationWorkspaceRuntime.clearSelection();
    _showAnnotationMessage('Annotation deleted. Undo is available.');
  }

  Future<String?> _promptText({
    required String title,
    required String hint,
    String initialValue = '',
    String actionLabel = 'Place',
  }) async {
    if (_annotationTextCompleter != null) return null;
    final controller = TextEditingController(text: initialValue);
    final focusNode = FocusNode();
    final completer = Completer<String?>();
    _rebuildViewport(() {
      _annotationTextController = controller;
      _annotationTextFocusNode = focusNode;
      _annotationTextCompleter = completer;
      _annotationTextTitle = title;
      _annotationTextHint = hint;
      _annotationTextActionLabel = actionLabel;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_annotationTextFocusNode, focusNode)) {
        focusNode.requestFocus();
      }
    });

    final value = await completer.future;
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    await Future<void>.delayed(Duration.zero);
    if (mounted && identical(_annotationTextController, controller)) {
      _rebuildViewport(() {
        _annotationTextController = null;
        _annotationTextFocusNode = null;
        _annotationTextCompleter = null;
      });
    }
    controller.dispose();
    focusNode.dispose();
    return value;
  }

  void _showAnnotationMessage(String value) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(value),
        duration: const Duration(milliseconds: 1400),
      ),
    );
  }
}
