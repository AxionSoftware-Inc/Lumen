import 'package:flutter/material.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../application/clipboard/bim_clipboard_service.dart';

/// Modal dialog for choosing which project levels to paste copied elements or levels to.
class PasteToLevelsDialog extends StatefulWidget {
  const PasteToLevelsDialog({
    super.key,
    required this.clipboardData,
    required this.levels,
    required this.units,
  });

  final BimClipboardData clipboardData;
  final List<RenderSceneLevel> levels;
  final ProjectUnitSettings units;

  static Future<List<int>?> show({
    required BuildContext context,
    required BimClipboardData clipboardData,
    required List<RenderSceneLevel> levels,
    required ProjectUnitSettings units,
  }) {
    return showDialog<List<int>>(
      context: context,
      builder: (context) => PasteToLevelsDialog(
        clipboardData: clipboardData,
        levels: levels,
        units: units,
      ),
    );
  }

  @override
  State<PasteToLevelsDialog> createState() => _PasteToLevelsDialogState();
}

class _PasteToLevelsDialogState extends State<PasteToLevelsDialog> {
  final Set<int> _selectedLevelIds = <int>{};
  String _filter = '';

  @override
  void initState() {
    super.initState();
    // Default selection: if there are upper levels, suggest upper levels
    _selectUpperLevels();
  }

  void _selectUpperLevels() {
    setState(() {
      _selectedLevelIds.clear();
      final srcId = widget.clipboardData.sourceLevelId;
      RenderSceneLevel? srcLevel;
      if (srcId != null) {
        srcLevel = widget.levels.where((l) => l.levelId == srcId).firstOrNull;
      }
      final baseElevation = srcLevel?.elevationMeters ?? 0.0;
      for (final lvl in widget.levels) {
        if (lvl.levelId != srcId && lvl.elevationMeters > baseElevation) {
          _selectedLevelIds.add(lvl.levelId);
        }
      }
    });
  }

  void _selectAll() {
    setState(() {
      _selectedLevelIds.clear();
      final srcId = widget.clipboardData.sourceLevelId;
      for (final lvl in widget.levels) {
        // Exclude the source level by default so user doesn't accidentally duplicate
        if (lvl.levelId != srcId) {
          _selectedLevelIds.add(lvl.levelId);
        }
      }
    });
  }

  void _clearAll() {
    setState(() {
      _selectedLevelIds.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sortedLevels = List<RenderSceneLevel>.from(widget.levels)
      ..sort((a, b) => b.elevationMeters.compareTo(a.elevationMeters));

    final filteredLevels = sortedLevels.where((l) {
      if (_filter.isEmpty) return true;
      return l.name.toLowerCase().contains(_filter.toLowerCase());
    }).toList();

    final srcId = widget.clipboardData.sourceLevelId;

    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.content_paste_go_rounded,
              color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Qavatlarga nusxalash',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Info banner
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        widget.clipboardData.isEntireLevel
                            ? Icons.layers
                            : Icons.dashboard_customize_outlined,
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.clipboardData.summaryUz,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (widget.clipboardData.sourceLevelName != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Manba qavat: ${widget.clipboardData.sourceLevelName}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Quick selection chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  ActionChip(
                    avatar: const Icon(Icons.arrow_upward, size: 16),
                    label: const Text('Yuqoridagi barcha qavatlar'),
                    onPressed: _selectUpperLevels,
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.select_all, size: 16),
                    label: const Text('Barchasi'),
                    onPressed: _selectAll,
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.clear, size: 16),
                    label: const Text('Tozalash'),
                    onPressed: _clearAll,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Search filter if more than 5 levels
            if (widget.levels.length > 5) ...[
              TextField(
                decoration: const InputDecoration(
                  hintText: 'Qavat nomini qidirish...',
                  prefixIcon: Icon(Icons.search, size: 18),
                  isDense: true,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(),
                ),
                onChanged: (val) => setState(() => _filter = val),
              ),
              const SizedBox(height: 8),
            ],

            // Level list
            Flexible(
              child: Container(
                constraints: const BoxConstraints(maxHeight: 280),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: filteredLevels.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final lvl = filteredLevels[index];
                    final isSource = lvl.levelId == srcId;
                    final isChecked = _selectedLevelIds.contains(lvl.levelId);

                    return CheckboxListTile(
                      dense: true,
                      value: isChecked,
                      onChanged: (bool? value) {
                        setState(() {
                          if (value == true) {
                            _selectedLevelIds.add(lvl.levelId);
                          } else {
                            _selectedLevelIds.remove(lvl.levelId);
                          }
                        });
                      },
                      title: Row(
                        children: <Widget>[
                          Text(
                            lvl.name,
                            style: TextStyle(
                              fontWeight: isSource
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          if (isSource) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'Manba',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: theme.colorScheme.onPrimaryContainer,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      subtitle: Text(
                        'Balandlik: ${widget.units.formatLength(lvl.elevationMeters)}',
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Bekor qilish'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.paste_rounded, size: 18),
          label: Text(
            _selectedLevelIds.isEmpty
                ? 'Qavatlarni tanlang'
                : 'Joylash (${_selectedLevelIds.length} ta qavat)',
          ),
          onPressed: _selectedLevelIds.isEmpty
              ? null
              : () => Navigator.of(context).pop(_selectedLevelIds.toList()),
        ),
      ],
    );
  }
}
