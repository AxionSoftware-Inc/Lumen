// ignore_for_file: invalid_use_of_protected_member

part of 'family_editor_v5_page.dart';

extension _FamilyEditorRibbonPart on _FamilyEditorV5PageState {
  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      leading: IconButton(
        tooltip: _tool == _Tool.select ? 'Close family' : 'Cancel tool',
        onPressed: _requestClose,
        icon: Icon(_tool == _Tool.select ? Icons.close : Icons.arrow_back),
      ),
      titleSpacing: 4,
      title: SizedBox(
        width: 300,
        child: TextField(
          controller: _nameController,
          decoration: const InputDecoration(
            border: InputBorder.none,
            hintText: 'Family name',
          ),
          style: Theme.of(context).textTheme.titleMedium,
          onChanged: (_) {
            if (!_dirty) setState(() => _dirty = true);
          },
        ),
      ),
      actions: <Widget>[
        IconButton(
          tooltip: 'Undo',
          onPressed:
              _undo.isEmpty || _tool != _Tool.select ? null : _undoChange,
          icon: const Icon(Icons.undo),
        ),
        IconButton(
          tooltip: 'Redo',
          onPressed:
              _redo.isEmpty || _tool != _Tool.select ? null : _redoChange,
          icon: const Icon(Icons.redo),
        ),
        IconButton(
          tooltip: 'Model history',
          onPressed: () => setState(() => _showHistory = !_showHistory),
          icon: Icon(_showHistory ? Icons.history_toggle_off : Icons.history),
        ),
        const SizedBox(width: 4),
        FilledButton.icon(
          onPressed: _tool == _Tool.select ? _save : null,
          icon: const Icon(Icons.save_outlined),
          label: const Text('Save'),
        ),
        const SizedBox(width: 10),
      ],
    );
  }

  Widget _buildRibbon() {
    return SizedBox(
      height: 82,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: <Widget>[
          _RibbonGroup(
            label: 'CREATE',
            children: <Widget>[
              _ToolAction(
                icon: Icons.polyline_outlined,
                label: 'Sketch',
                selected: _tool == _Tool.sketch,
                onTap: () => _beginOperation(_Tool.sketch),
              ),
              _ToolAction(
                icon: Icons.height,
                label: 'Extrude',
                selected: _tool == _Tool.extrude,
                onTap: () => _beginOperation(_Tool.extrude),
              ),
              _ToolAction(
                icon: Icons.rotate_right_outlined,
                label: 'Revolve',
                selected: _tool == _Tool.revolve,
                onTap: () => _beginOperation(_Tool.revolve),
              ),
            ],
          ),
          _RibbonGroup(
            label: 'MODIFY',
            children: <Widget>[
              _ToolAction(
                icon: Icons.open_with_outlined,
                label: 'Move',
                selected: _tool == _Tool.move,
                onTap: () => _beginOperation(_Tool.move),
              ),
              _ToolAction(
                icon: Icons.rotate_90_degrees_ccw_outlined,
                label: 'Rotate',
                selected: _tool == _Tool.rotate,
                onTap: () => _beginOperation(_Tool.rotate),
              ),
              _ToolAction(
                icon: Icons.open_in_full,
                label: 'Scale',
                selected: _tool == _Tool.scale,
                onTap: () => _beginOperation(_Tool.scale),
              ),
            ],
          ),
          _RibbonGroup(
            label: 'COMBINE',
            children: <Widget>[
              _ToolAction(
                icon: Icons.merge_type_outlined,
                label: 'Union',
                selected: _tool == _Tool.union,
                onTap: () => _beginOperation(_Tool.union),
              ),
              _ToolAction(
                icon: Icons.call_split_outlined,
                label: 'Subtract',
                selected: _tool == _Tool.subtract,
                onTap: () => _beginOperation(_Tool.subtract),
              ),
            ],
          ),
          _RibbonGroup(
            label: 'INSERT',
            children: <Widget>[
              _ToolAction(
                icon: Icons.account_tree_outlined,
                label: 'Nested',
                onTap: _addNestedFamily,
              ),
              _ToolAction(
                icon: Icons.file_upload_outlined,
                label: 'Import',
                onTap: _importGltf,
              ),
            ],
          ),
        ],
      ),
    );
  }

}

class _RibbonGroup extends StatelessWidget {
  const _RibbonGroup({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.fromLTRB(5, 3, 5, 2),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        children: <Widget>[
          Expanded(
              child: Row(mainAxisSize: MainAxisSize.min, children: children)),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _ToolAction extends StatelessWidget {
  const _ToolAction({
    required this.icon,
    required this.label,
    this.selected = false,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          width: 67,
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
          decoration: BoxDecoration(
            color: selected
                ? Theme.of(context).colorScheme.primaryContainer
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 20),
              const SizedBox(height: 1),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
