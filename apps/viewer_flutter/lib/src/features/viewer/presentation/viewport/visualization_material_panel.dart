import 'package:flutter/material.dart';

class VisualizationMaterialPreset {
  const VisualizationMaterialPreset(
      this.id, this.title, this.color, this.preview);

  factory VisualizationMaterialPreset.fromMessage(Map<Object?, Object?> value) {
    return VisualizationMaterialPreset(
      value['id'] as String,
      value['title'] as String,
      Color(0xff000000 | (value['swatch'] as int)),
      value['preview'] as String?,
    );
  }

  final String id;
  final String title;
  final Color color;
  final String? preview;
}

class VisualizationMaterialSelection {
  const VisualizationMaterialSelection(
      this.id, this.name, this.count, this.preset);

  factory VisualizationMaterialSelection.fromMessage(
      Map<Object?, Object?> value) {
    return VisualizationMaterialSelection(
      value['id'] as int,
      value['name'] as String,
      value['count'] as int,
      value['preset'] as String?,
    );
  }

  final int id;
  final String name;
  final int count;
  final String? preset;
}

class VisualizationMaterialPanel extends StatelessWidget {
  const VisualizationMaterialPanel({
    super.key,
    required this.presets,
    required this.selection,
    required this.applying,
    required this.onApply,
    required this.onDragActivity,
    this.error,
  });

  final List<VisualizationMaterialPreset> presets;
  final VisualizationMaterialSelection? selection;
  final bool applying;
  final ValueChanged<String?> onApply;
  final ValueChanged<bool> onDragActivity;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final selected = selection;
    return Material(
      color: const Color(0xF0192433),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0x3DFFFFFF)),
      ),
      child: SizedBox(
        width: 314,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected == null)
                const Text(
                  'Materialni model yuzasiga sudrab tashlang.',
                  style: TextStyle(color: Color(0xFFE1E8EE)),
                )
              else ...[
                Text(
                  selected.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (selected.count > 1)
                  Text(
                    'Shu material ${selected.count} ta yuzada ishlatilgan',
                    style:
                        const TextStyle(color: Color(0xFFBCCAD5), fontSize: 12),
                  ),
                if (selected.preset != null)
                  TextButton.icon(
                    onPressed: applying ? null : () => onApply(null),
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: const Text('Asl materialni tiklash'),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF9CEFD9),
                    ),
                  ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final preset in presets)
                    Draggable<VisualizationMaterialPreset>(
                      key: ValueKey(preset.id),
                      data: preset,
                      maxSimultaneousDrags: applying ? 0 : 1,
                      dragAnchorStrategy: pointerDragAnchorStrategy,
                      onDragStarted: () => onDragActivity(true),
                      onDragEnd: (_) => onDragActivity(false),
                      feedback: Transform.translate(
                        offset: const Offset(12, -45),
                        child: _MaterialTile(preset: preset, selected: true),
                      ),
                      childWhenDragging: Opacity(
                        opacity: .36,
                        child: _MaterialTile(preset: preset),
                      ),
                      child: _MaterialTile(
                        preset: preset,
                        selected: selected?.preset == preset.id,
                        onTap: applying || selected == null
                            ? null
                            : () => onApply(preset.id),
                      ),
                    ),
                ],
              ),
              if (applying) const LinearProgressIndicator(),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(error!,
                      style: const TextStyle(color: Color(0xFFFFCBAE))),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MaterialTile extends StatelessWidget {
  const _MaterialTile(
      {required this.preset, this.selected = false, this.onTap});

  final VisualizationMaterialPreset preset;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final preview = preset.preview;
    return SizedBox(
      width: 88,
      child: Material(
        color: selected ? const Color(0xFF176E62) : const Color(0xFF263648),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(
            color: selected ? const Color(0xFF68DCC7) : const Color(0x336C879B),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                height: 43,
                child: preview == null
                    ? ColoredBox(color: preset.color)
                    : Image.asset(
                        preview,
                        fit: BoxFit.cover,
                        cacheWidth: 180,
                        excludeFromSemantics: true,
                        errorBuilder: (_, __, ___) =>
                            ColoredBox(color: preset.color),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 5, 4, 6),
                child: Text(
                  preset.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 10),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
