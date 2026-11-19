// ignore_for_file: invalid_use_of_protected_member

part of 'family_editor_v5_page.dart';

extension _FamilyEditorWorkspacePart on _FamilyEditorV5PageState {
  Widget _buildWorkspace() {
    return Column(
      children: <Widget>[
        if (_status != null)
          Material(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.info_outline, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_status!)),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _status = null),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: _tool == _Tool.sketch && _activeSketch != null
                ? _buildSketchWorkspace(_activeSketch!)
                : _buildViewport(),
          ),
        ),
        if (_showHistory) _buildHistory(),
      ],
    );
  }

  Widget _buildViewport() {
    return FutureBuilder<FamilyEvaluatedMesh>(
      future: _previewMesh(),
      builder: (context, snapshot) {
        final mesh = snapshot.data;
        if (mesh == null) {
          if (snapshot.hasError) {
            return Center(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text('Preview error: ${snapshot.error}'),
                ),
              ),
            );
          }
          return const Center(child: CircularProgressIndicator());
        }
        return FamilyAuthoringViewport(
          document: _previewDocument,
          type: _selectedType,
          mesh: mesh,
          candidateSceneLoader:
              FamilyLibraryAuthoringSceneBuilder.buildCandidates,
          mode: _isCandidatePickMode
              ? FamilyAuthoringViewportMode.pickFeatures
              : FamilyAuthoringViewportMode.result,
          candidateFeatureIds: _candidateFeatureIds,
          selectedFeatureIds: _pickedFeatureIds,
          gizmoFeatureId: _draftFeatureId,
          gizmoMode: _showGizmo ? _gizmoMode : FamilyGizmoMode.none,
          prompt: _viewportPrompt,
          onFeatureSelected: _handleViewportFeature,
          onGizmoBegin: _onGizmoBegin,
          onGizmoChanged: _onGizmoChanged,
          onGizmoEnd: _onGizmoEnd,
        );
      },
    );
  }

  Widget _buildSketchWorkspace(FamilySketch sketch) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                const Text('SKETCH',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                FilledButton.tonalIcon(
                  onPressed: _rectangleSketch,
                  icon: const Icon(Icons.crop_square),
                  label: const Text('Rectangle'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _circleSketch,
                  icon: const Icon(Icons.circle_outlined),
                  label: const Text('Circle'),
                ),
                OutlinedButton.icon(
                  onPressed: _toggleSketchClosed,
                  icon: Icon(sketch.closed ? Icons.lock_open : Icons.join_full),
                  label: Text(sketch.closed ? 'Reopen' : 'Close'),
                ),
                TextButton.icon(
                  onPressed: () => _updateSketch(
                    sketch.copyWith(
                      points: const <FamilySketchPoint>[],
                      closed: false,
                    ),
                  ),
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('Clear'),
                ),
                OutlinedButton(
                  onPressed: () => setState(
                    () => _showAdvancedSketch = !_showAdvancedSketch,
                  ),
                  child: Text(
                      _showAdvancedSketch ? 'Hide constraints' : 'Constraints'),
                ),
                FilledButton.icon(
                  onPressed: sketch.isValid ? _finishSketch : null,
                  icon: const Icon(Icons.check),
                  label: const Text('Finish'),
                ),
                TextButton(
                  onPressed: _cancelTool,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: FamilySketchCanvas(
                    sketch: sketch,
                    onAddPoint: _addSketchPoint,
                    onMovePoint: _moveSketchPoint,
                  ),
                ),
                if (_showAdvancedSketch) ...<Widget>[
                  const VerticalDivider(width: 1),
                  SizedBox(
                    width: 330,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(10),
                      child: FamilyConstraintsPanel(
                        document: _document,
                        type: _selectedType,
                        selectedSketchId: sketch.id,
                        onChanged: (next) => _setWorkingDocument(next),
                        onStatus: (message) =>
                            setState(() => _status = message),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistory() {
    return SizedBox(
      height: 70,
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          itemCount: _document.features.length,
          separatorBuilder: (_, __) =>
              const Icon(Icons.chevron_right, size: 17),
          itemBuilder: (context, index) {
            final feature = _document.features[index];
            return ChoiceChip(
              selected: feature.id == _selectedFeatureId,
              avatar: Icon(_featureIcon(feature.kind), size: 16),
              label: Text(_featureName(feature)),
              onSelected: (_) => setState(() {
                _selectedFeatureId = feature.id;
                _tool = _Tool.select;
              }),
            );
          },
        ),
      ),
    );
  }

}

