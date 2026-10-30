import 'package:flutter/material.dart';

import 'object_pattern_style.dart';
import 'object_style_registry.dart';
import 'pattern_type.dart';

/// Architectural color palette for BIM materials.
const List<({String name, Color color})> kArchitecturalColorPalette = [
  (name: 'Gips / Oq', color: Color(0xFFF8FAFC)),
  (name: 'Qizil g‘isht', color: Color(0xFFB94A3E)),
  (name: 'Sariq g‘isht', color: Color(0xFFE2A053)),
  (name: 'Eman / Yog‘och', color: Color(0xFFC8965E)),
  (name: 'To‘q yong‘oq', color: Color(0xFF6B4423)),
  (name: 'Beton kulrang', color: Color(0xFFCBD5E1)),
  (name: 'Grafit / Shifer', color: Color(0xFF334155)),
  (name: 'Moviy metall', color: Color(0xFF1E3A8A)),
  (name: 'Ko‘k shifer', color: Color(0xFF2563EB)),
  (name: 'Zaytun yashil', color: Color(0xFF4D7C0F)),
  (name: 'Terracotta', color: Color(0xFFC2410C)),
  (name: 'Qora bazalt', color: Color(0xFF1E293B)),
];

/// Inspector card allowing architects to customize surface color,
/// pattern types (brick, shifer, tile, wood, hatch), scale, and opacity
/// for any selected BIM element (walls, floors, ceilings, roofs, etc.).
class ObjectPatternInspectorCard extends StatelessWidget {
  const ObjectPatternInspectorCard({
    super.key,
    required this.elementId,
    required this.kindKey,
    required this.registry,
    this.elementLabel,
  });

  final String elementId;
  final String kindKey;
  final ObjectStyleRegistry registry;
  final String? elementLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: registry,
      builder: (context, _) {
        final currentStyle = registry.getStyle(elementId) ??
            registry.getEffectiveStyle(elementId: elementId, kindKey: kindKey) ??
            const ObjectPatternStyle();

        final hasCustom = registry.hasCustomStyle(elementId);

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          elevation: 0,
          color: colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: hasCustom
                  ? colorScheme.primary.withValues(alpha: 0.5)
                  : colorScheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header with custom status indicator
                Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: hasCustom
                            ? colorScheme.primaryContainer
                            : colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.palette_outlined,
                        size: 16,
                        color: hasCustom
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sirt rangi va naqshi',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            elementLabel ?? _kindDisplayName(kindKey),
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasCustom)
                      TextButton(
                        onPressed: () => registry.clearStyle(elementId),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: const Text('Asliga qaytarish',
                            style: TextStyle(fontSize: 11)),
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                // Quick Presets
                _buildQuickPresetsRow(context, currentStyle),
                const SizedBox(height: 10),

                // 1. Surface Fill Color
                Text(
                  'Asosiy sirt rangi:',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                _buildColorSwatches(
                  currentColor: currentStyle.fillColor,
                  onColorSelected: (c) {
                    registry.setStyle(
                      elementId,
                      currentStyle.copyWith(fillColor: c),
                    );
                  },
                ),
                const SizedBox(height: 12),

                // 2. Pattern Type Selector
                Text(
                  'Naqsh / Shtrix turi:',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                _buildPatternChips(context, currentStyle),

                // 3. Pattern Controls (Scale & Stroke)
                if (currentStyle.hasPattern) ...[
                  const SizedBox(height: 10),
                  // Pattern line color
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Chiziq rangi:',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Wrap(
                        spacing: 4,
                        children: [
                          _buildMiniColorCircle(
                            const Color(0xFF1E293B),
                            currentStyle.patternColor,
                            () => registry.setStyle(
                              elementId,
                              currentStyle.copyWith(
                                patternColor: const Color(0xFF1E293B),
                              ),
                            ),
                          ),
                          _buildMiniColorCircle(
                            const Color(0xFF64748B),
                            currentStyle.patternColor,
                            () => registry.setStyle(
                              elementId,
                              currentStyle.copyWith(
                                patternColor: const Color(0xFF64748B),
                              ),
                            ),
                          ),
                          _buildMiniColorCircle(
                            const Color(0xFFF8FAFC),
                            currentStyle.patternColor,
                            () => registry.setStyle(
                              elementId,
                              currentStyle.copyWith(
                                patternColor: const Color(0xFFF8FAFC),
                              ),
                            ),
                          ),
                          _buildMiniColorCircle(
                            const Color(0xFF93C5FD),
                            currentStyle.patternColor,
                            () => registry.setStyle(
                              elementId,
                              currentStyle.copyWith(
                                patternColor: const Color(0xFF93C5FD),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),

                  // Scale slider
                  Row(
                    children: [
                      Text('Zichlik / O‘lcham:',
                          style: theme.textTheme.bodySmall),
                      Expanded(
                        child: Slider(
                          value: currentStyle.scale.clamp(0.4, 2.5),
                          min: 0.4,
                          max: 2.5,
                          divisions: 10,
                          label: '${currentStyle.scale.toStringAsFixed(1)}x',
                          onChanged: (val) {
                            registry.setStyle(
                              elementId,
                              currentStyle.copyWith(scale: val),
                            );
                          },
                        ),
                      ),
                      Text(
                        '${currentStyle.scale.toStringAsFixed(1)}x',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),

                  // Stroke width slider
                  Row(
                    children: [
                      Text('Chiziq qalinligi:',
                          style: theme.textTheme.bodySmall),
                      Expanded(
                        child: Slider(
                          value: currentStyle.strokeWidth.clamp(0.5, 2.5),
                          min: 0.5,
                          max: 2.5,
                          divisions: 8,
                          label:
                              '${currentStyle.strokeWidth.toStringAsFixed(1)}px',
                          onChanged: (val) {
                            registry.setStyle(
                              elementId,
                              currentStyle.copyWith(strokeWidth: val),
                            );
                          },
                        ),
                      ),
                      Text(
                        '${currentStyle.strokeWidth.toStringAsFixed(1)}px',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildQuickPresetsRow(
    BuildContext context,
    ObjectPatternStyle currentStyle,
  ) {
    final presets = _recommendedPresetsForKind(kindKey);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: presets.map((p) {
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ActionChip(
              avatar: Icon(p.style.patternType.icon, size: 14),
              label: Text(p.name, style: const TextStyle(fontSize: 11)),
              visualDensity: VisualDensity.compact,
              onPressed: () {
                registry.setStyle(elementId, p.style);
              },
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildColorSwatches({
    required Color? currentColor,
    required ValueChanged<Color> onColorSelected,
  }) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: kArchitecturalColorPalette.map((item) {
          final isSelected = currentColor?.toARGB32() == item.color.toARGB32();
          return Tooltip(
            message: item.name,
            child: InkWell(
              onTap: () => onColorSelected(item.color),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: 24,
                height: 24,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: item.color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected ? Colors.blue : const Color(0x44888888),
                    width: isSelected ? 2.5 : 1.0,
                  ),
                  boxShadow: isSelected
                      ? const [
                          BoxShadow(
                            color: Color(0x33000000),
                            blurRadius: 4,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                child: isSelected
                    ? Icon(
                        Icons.check,
                        size: 14,
                        color: item.color.computeLuminance() > 0.5
                            ? Colors.black
                            : Colors.white,
                      )
                    : null,
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPatternChips(
    BuildContext context,
    ObjectPatternStyle currentStyle,
  ) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: ArchitecturalPatternType.values.map((type) {
          final isSelected = currentStyle.patternType == type;
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              avatar: Icon(type.icon, size: 14),
              label: Text(type.shortLabel, style: const TextStyle(fontSize: 11)),
              selected: isSelected,
              visualDensity: VisualDensity.compact,
              onSelected: (_) {
                registry.setStyle(
                  elementId,
                  currentStyle.copyWith(patternType: type),
                );
              },
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildMiniColorCircle(
    Color color,
    Color? activeColor,
    VoidCallback onTap,
  ) {
    final isSelected = activeColor?.toARGB32() == color.toARGB32();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: isSelected ? Colors.blue : const Color(0x66888888),
            width: isSelected ? 2.0 : 0.8,
          ),
        ),
      ),
    );
  }

  List<({String name, ObjectPatternStyle style})> _recommendedPresetsForKind(
      String kind) {
    return switch (kind.toLowerCase()) {
      'roof' => [
          (name: 'Kulrang Shifer', style: ObjectPatternStyle.slateShifer),
          (name: 'Moviy Profnastil', style: ObjectPatternStyle.blueProfnastil),
          (name: '45° Shtrix', style: ObjectPatternStyle.cadHatch),
        ],
      'wall' => [
          (name: 'Qizil G‘isht', style: ObjectPatternStyle.redBrick),
          (name: 'Oq Kafel', style: ObjectPatternStyle.whiteTile),
          (name: 'Beton', style: ObjectPatternStyle.rawConcrete),
          (name: '45° Shtrix', style: ObjectPatternStyle.cadHatch),
        ],
      'floor' || 'slab' => [
          (name: 'Eman Parket', style: ObjectPatternStyle.oakParquet),
          (name: 'Oq Kafel', style: ObjectPatternStyle.whiteTile),
          (name: 'Archa Parket', style: ObjectPatternStyle.herringboneWood),
          (name: 'Silliq Beton', style: ObjectPatternStyle.rawConcrete),
        ],
      'ceiling' => [
          (name: 'Armstrong Shift', style: ObjectPatternStyle.armstrongCeiling),
          (name: 'Kafel Shift', style: ObjectPatternStyle.whiteTile),
          (name: 'Yog‘och Patalok', style: ObjectPatternStyle.oakParquet),
        ],
      _ => [
          (name: 'G‘isht', style: ObjectPatternStyle.redBrick),
          (name: 'Kafel', style: ObjectPatternStyle.whiteTile),
          (name: 'Parket', style: ObjectPatternStyle.oakParquet),
          (name: 'Shifer', style: ObjectPatternStyle.slateShifer),
          (name: 'Beton', style: ObjectPatternStyle.rawConcrete),
        ],
    };
  }

  String _kindDisplayName(String kind) => switch (kind.toLowerCase()) {
        'wall' => 'Devor elementi',
        'roof' => 'Tom / Shifer elementi',
        'floor' || 'slab' => 'Pol qoplamasi',
        'ceiling' => 'Shift / Patalok elementi',
        'door' => 'Eshik elementi',
        'window' => 'Deraza elementi',
        'stair' => 'Zina elementi',
        _ => '$kind elementi',
      };
}
