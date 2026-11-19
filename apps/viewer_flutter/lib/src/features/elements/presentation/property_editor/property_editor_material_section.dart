// ignore_for_file: unused_element, unused_element_parameter

part of 'property_editor.dart';

class _InspectorMaterialSectionCard extends StatelessWidget {
  const _InspectorMaterialSectionCard({
    required this.object,
    required this.scene,
    required this.styleRegistry,
    required this.commands,
    required this.onApplied,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final ObjectStyleRegistry styleRegistry;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;

  void _openMaterialEditor(BuildContext context) {
    final elementId = object.elementId;
    if (elementId == null) return;

    int? initialMatId = int.tryParse(
      object.metadata['material_id']?.toString() ?? '',
    );

    if (initialMatId == null && object.materialCategory.isNotEmpty) {
      final all = BimMaterialRegistry.instance.getAllMaterials();
      final currentCategory = object.materialCategory.toLowerCase();
      final match = all.where((m) =>
          m.name.toLowerCase() == currentCategory ||
          m.category.toLowerCase() == currentCategory).firstOrNull;
      if (match != null) {
        initialMatId = match.id;
      }
    }

    BimMaterialManagerDialog.show(
      context,
      initialMaterialId: initialMatId,
      selectedObjectId: elementId,
      selectedObjectKind: object.kind,
      selectedObjectName:
          '${BimElementRegistry.standard.displayName(object.kindKey)} #$elementId',
      onApplyToElement: (material) async {
        final service = BimMaterialService(
          commands: commands,
          registry: BimMaterialRegistry.instance,
          styleRegistry: styleRegistry,
        );
        final result = await service.applyMaterialToElement(
          elementId: elementId,
          material: material,
          currentScene: scene,
        );
        await onApplied(
          result,
          'Material "${material.name}" obyektga qo‘llandi',
        );
      },
    );
  }

  Color? _resolveCurrentColor(ObjectPatternStyle? style) {
    if (style?.fillColor != null) return style!.fillColor;
    final metaColor = object.metadata['material_color']?.toString();
    if (metaColor != null && metaColor.startsWith('#')) {
      final hex = metaColor.replaceAll('#', '');
      final val = int.tryParse(hex, radix: 16);
      if (val != null) {
        return Color(hex.length <= 6 ? (0xFF000000 | val) : val);
      }
    }
    final matIdStr = object.metadata['material_id']?.toString();
    final matId = matIdStr != null ? int.tryParse(matIdStr) : null;
    if (matId != null) {
      final bimMat = BimMaterialRegistry.instance.getMaterial(matId);
      if (bimMat != null) return bimMat.color;
      final sceneMat = scene.materials.where((m) => m.id == matId).firstOrNull;
      if (sceneMat != null) {
        final hex = sceneMat.displayColor.replaceAll('#', '');
        final val = int.tryParse(hex, radix: 16);
        if (val != null) {
          return Color(hex.length <= 6 ? (0xFF000000 | val) : val);
        }
      }
    }
    return null;
  }

  String _resolveMaterialName(ObjectPatternStyle? customStyle) {
    final metaName = object.metadata['material_name']?.toString();
    if (metaName != null && metaName.trim().isNotEmpty) {
      return metaName.trim();
    }
    final matIdStr = object.metadata['material_id']?.toString();
    final matId = matIdStr != null ? int.tryParse(matIdStr) : null;
    if (matId != null) {
      final bimMat = BimMaterialRegistry.instance.getMaterial(matId);
      if (bimMat != null) return bimMat.name;
    }
    if (object.materialCategory.isNotEmpty &&
        object.materialCategory != 'generic' &&
        object.materialCategory != 'basic') {
      return object.materialCategory;
    }
    if (customStyle != null && customStyle.hasPattern) {
      return customStyle.patternType.label;
    }
    return 'Standart material';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final elementIdStr = object.elementId?.toString() ?? '';

    return ListenableBuilder(
      listenable: styleRegistry,
      builder: (context, _) {
        final customStyle = styleRegistry.getStyle(elementIdStr);
        final effectiveStyle = styleRegistry.getEffectiveStyle(
          elementId: elementIdStr,
          kindKey: object.kindKey,
        );
        final hasCustom = styleRegistry.hasCustomStyle(elementIdStr);
        final activeStyle = customStyle ?? effectiveStyle;
        final currentColor = _resolveCurrentColor(activeStyle) ?? colors.surfaceContainerHighest;
        final currentName = _resolveMaterialName(customStyle);
        final pattern = activeStyle?.patternType ?? ArchitecturalPatternType.none;

        final subtitleText = pattern != ArchitecturalPatternType.none
            ? '${pattern.label} (${(activeStyle?.scale ?? 1.0).toStringAsFixed(1)}x)'
            : (activeStyle?.fillColor != null ? 'Tekis rang' : 'Tahrirlash uchun bosing');

        return Container(
          margin: const EdgeInsets.only(bottom: 7),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: hasCustom
                  ? colors.primary.withValues(alpha: 0.6)
                  : colors.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _openMaterialEditor(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.palette_outlined,
                          size: 15,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'MATERIAL VA VIZUAL KO‘RINISH',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: colors.onSurface,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                        if (hasCustom)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'Moslangan',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                          ),
                        Icon(
                          Icons.open_in_new,
                          size: 14,
                          color: colors.primary.withValues(alpha: 0.8),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: currentColor,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: colors.outlineVariant,
                              width: 1,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.08),
                                blurRadius: 2,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: pattern != ArchitecturalPatternType.none
                              ? Icon(
                                  pattern.icon,
                                  size: 18,
                                  color: currentColor.computeLuminance() > 0.5
                                      ? Colors.black87
                                      : Colors.white,
                                )
                              : null,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentName,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 1),
                              Text(
                                subtitleText,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: colors.onSurfaceVariant,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        if (hasCustom)
                          IconButton(
                            icon: const Icon(Icons.restart_alt, size: 16),
                            tooltip: 'Standartga qaytarish',
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                            onPressed: () {
                              styleRegistry.clearStyle(elementIdStr);
                            },
                          ),
                        const SizedBox(width: 4),
                        FilledButton.tonalIcon(
                          key: const ValueKey('open_material_editor_dialog_btn'),
                          icon: const Icon(Icons.tune, size: 13),
                          label: const Text(
                            'Tahrirlash',
                            style: TextStyle(fontSize: 11),
                          ),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                          ),
                          onPressed: () => _openMaterialEditor(context),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

