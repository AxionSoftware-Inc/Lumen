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
        final isDark = theme.brightness == Brightness.dark;
        final borderColor = isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight;

        final subtitleText = pattern != ArchitecturalPatternType.none
            ? '${pattern.label} · ${(activeStyle?.scale ?? 1.0).toStringAsFixed(1)}x'
            : (activeStyle?.fillColor != null ? 'Tekis rang' : 'Material tanlash');

        return Container(
          margin: const EdgeInsets.only(bottom: ArvelaSpacing.sm),
          decoration: BoxDecoration(
            color: isDark ? ArvelaColors.surfaceDarkContainer : ArvelaColors.surfaceLight,
            borderRadius: BorderRadius.circular(ArvelaRadius.sm),
            border: Border.all(
              color: hasCustom ? ArvelaColors.primary : borderColor,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _openMaterialEditor(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.palette_outlined,
                          size: 14,
                          color: isDark ? ArvelaColors.accentDark : ArvelaColors.primary,
                        ),
                        ArvelaSpacing.hGapSm,
                        Expanded(
                          child: Text(
                            'MATERIAL VA SIZDIRISH',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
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
                              color: isDark
                                  ? ArvelaColors.primaryHover
                                  : ArvelaColors.primaryContainer,
                              borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                            ),
                            child: Text(
                              'Moslangan',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: isDark
                                    ? ArvelaColors.accentDark
                                    : ArvelaColors.onPrimaryContainer,
                              ),
                            ),
                          ),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                        ),
                      ],
                    ),
                    ArvelaSpacing.vGapXs,
                    Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: currentColor,
                            borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                            border: Border.all(
                              color: borderColor,
                              width: 1,
                            ),
                          ),
                          child: pattern != ArchitecturalPatternType.none
                              ? Icon(
                                  pattern.icon,
                                  size: 16,
                                  color: currentColor.computeLuminance() > 0.5
                                      ? Colors.black87
                                      : Colors.white,
                                )
                              : null,
                        ),
                        ArvelaSpacing.hGapSm,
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
                              Text(
                                subtitleText,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: isDark
                                      ? ArvelaColors.slate400
                                      : ArvelaColors.slate500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        if (hasCustom)
                          IconButton(
                            icon: const Icon(Icons.restart_alt, size: 15),
                            tooltip: 'Standartga qaytarish',
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.all(2),
                            constraints: const BoxConstraints(),
                            onPressed: () {
                              styleRegistry.clearStyle(elementIdStr);
                            },
                          ),
                        const SizedBox(width: 4),
                        FilledButton.tonalIcon(
                          key: const ValueKey('open_material_editor_dialog_btn'),
                          icon: const Icon(Icons.palette_outlined, size: 13),
                          label: const Text(
                            'Tanlash',
                            style: TextStyle(fontSize: 11),
                          ),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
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

