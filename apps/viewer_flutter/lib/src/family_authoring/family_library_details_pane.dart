import 'package:flutter/material.dart';

import '../core/presentation/design_system/arvela_tokens.dart';
import '../features/families/application/library/family_asset_file.dart';
import '../features/families/domain/document/family_document.dart';
import '../features/families/domain/geometry/family_geometry.dart';
import 'family_library_items.dart';

class FamilyLibraryDetailsPane extends StatelessWidget {
  const FamilyLibraryDetailsPane({
    super.key,
    required this.asset,
    required this.type,
    required this.mesh,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onTypeChanged,
    required this.onPlace,
    this.refreshing = false,
  });

  final FamilyAssetFile asset;
  final FamilyTypeDefinition type;
  final FamilyEvaluatedMesh mesh;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final ValueChanged<String?> onTypeChanged;
  final VoidCallback onPlace;
  final bool refreshing;

  @override
  Widget build(BuildContext context) {
    final document = asset.document;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Family title and favorite button
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      document.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      familyCategoryLabel(document.category),
                      style: TextStyle(
                        fontSize: 12,
                        color:
                            isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: isFavorite ? 'Remove favorite' : 'Add favorite',
                visualDensity: VisualDensity.compact,
                onPressed: onToggleFavorite,
                icon: Icon(
                  isFavorite ? Icons.star : Icons.star_outline,
                  size: 20,
                  color: isFavorite ? const Color(0xFFEAB308) : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Adaptive 3D solid preview viewport
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 80),
              decoration: BoxDecoration(
                color: isDark
                    ? ArvelaColors.surfaceDarkContainer
                    : ArvelaColors.canvasLight,
                borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                border: Border.all(
                  color: isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(
                painter: FamilyLibraryPreviewPainter(
                  mesh: mesh,
                  isDark: isDark,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Family type dropdown
          DropdownButtonFormField<String>(
            key: ValueKey<String>('${document.id}:${type.id}'),
            initialValue: type.id,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Family Type',
              prefixIcon: const Icon(Icons.tune_outlined, size: 20),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                borderSide: BorderSide(
                  color:
                      isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                borderSide: BorderSide(
                  color:
                      isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                borderSide:
                    const BorderSide(color: ArvelaColors.primary, width: 1.5),
              ),
              isDense: true,
            ),
            items: document.types
                .map(
                  (candidate) => DropdownMenuItem<String>(
                    value: candidate.id,
                    child: Text(
                      candidate.name,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                )
                .toList(growable: false),
            onChanged: onTypeChanged,
          ),
          const SizedBox(height: 12),
          // Prominent Place button
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: ArvelaColors.primary,
              foregroundColor: ArvelaColors.onPrimary,
              minimumSize: const Size.fromHeight(42),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ArvelaRadius.sm),
              ),
            ),
            onPressed: refreshing ? null : onPlace,
            icon: const Icon(Icons.add_location_alt_outlined, size: 18),
            label: Text('Place ${type.name}'),
          ),
        ],
      ),
    );
  }
}
