import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/presentation/design_system/design_system.dart';
import '../../application/export/bim_export_models.dart';
import '../../application/export/bim_export_service.dart';
import '../../application/project_persistence_service.dart';
import '../../infrastructure/export/platform_bim_export_file_saver.dart';

extension _BimExportFormatPresentation on BimExportFormat {
  IconData get icon => switch (this) {
        BimExportFormat.ifc => Icons.apartment_outlined,
        BimExportFormat.obj => Icons.view_in_ar_outlined,
        BimExportFormat.dxf => Icons.architecture_outlined,
        BimExportFormat.pdf => Icons.picture_as_pdf_outlined,
        BimExportFormat.json => Icons.data_object_outlined,
        BimExportFormat.binary => Icons.speed_outlined,
        BimExportFormat.png => Icons.image_outlined,
      };
}

/// Minimalist tablet-optimized modal dialog for project exports.
class BimExportDialog extends StatefulWidget {
  const BimExportDialog({
    super.key,
    required this.projectName,
    required this.scene,
    required this.projectPersistence,
    this.selectedElementIds = const <int>{},
    this.activeLevelId,
    this.activeLevelName,
    this.onCaptureViewportImage,
    this.onGeneratePdfBytes,
    this.exportService = const BimExportService(
      fileSaver: PlatformBimExportFileSaver(),
    ),
  });

  final String projectName;
  final RenderScene? scene;
  final ProjectPersistenceService projectPersistence;
  final Set<int> selectedElementIds;
  final int? activeLevelId;
  final String? activeLevelName;
  final Future<Uint8List?> Function()? onCaptureViewportImage;
  final Future<Uint8List?> Function()? onGeneratePdfBytes;
  final BimExportService exportService;

  static Future<BimExportResult?> show({
    required BuildContext context,
    required String projectName,
    required RenderScene? scene,
    required ProjectPersistenceService projectPersistence,
    Set<int> selectedElementIds = const <int>{},
    int? activeLevelId,
    String? activeLevelName,
    Future<Uint8List?> Function()? onCaptureViewportImage,
    Future<Uint8List?> Function()? onGeneratePdfBytes,
  }) {
    return showDialog<BimExportResult>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: ArvelaRadius.shapeXl,
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 720,
            maxHeight: 540,
            minWidth: 360,
          ),
          child: BimExportDialog(
            projectName: projectName,
            scene: scene,
            projectPersistence: projectPersistence,
            selectedElementIds: selectedElementIds,
            activeLevelId: activeLevelId,
            activeLevelName: activeLevelName,
            onCaptureViewportImage: onCaptureViewportImage,
            onGeneratePdfBytes: onGeneratePdfBytes,
          ),
        ),
      ),
    );
  }

  @override
  State<BimExportDialog> createState() => _BimExportDialogState();
}

class _BimExportDialogState extends State<BimExportDialog> {
  late TextEditingController _nameController;
  late BimExportFormat _selectedFormat;
  late BimExportScope _selectedScope;
  late BimExportUnit _selectedUnit;

  bool _includeNormals = true;
  bool _includeProperties = true;
  bool _includeGrids = true;
  bool _dxf2DOnly = true;
  String _ifcSchema = 'IFC2X3';

  bool _isExporting = false;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _selectedFormat = BimExportFormat.ifc;
    _selectedScope = BimExportScope.wholeProject;
    _selectedUnit = BimExportUnit.millimeters;

    final initialName = widget.projectName.trim().isNotEmpty
        ? widget.projectName.trim()
        : ArvelaBrand.projectName.replaceAll(' ', '_');
    _nameController = TextEditingController(text: initialName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool get _hasUnitOption =>
      _selectedFormat == BimExportFormat.ifc ||
      _selectedFormat == BimExportFormat.obj ||
      _selectedFormat == BimExportFormat.dxf;

  bool get _hasExtraOptions =>
      _selectedFormat == BimExportFormat.ifc ||
      _selectedFormat == BimExportFormat.obj ||
      _selectedFormat == BimExportFormat.dxf;

  Future<void> _handleExport() async {
    setState(() {
      _isExporting = true;
      _statusError = null;
    });

    try {
      Uint8List? imageBytes;
      if (_selectedFormat == BimExportFormat.png &&
          widget.onCaptureViewportImage != null) {
        imageBytes = await widget.onCaptureViewportImage!();
      }

      Uint8List? pdfBytes;
      if (_selectedFormat == BimExportFormat.pdf &&
          widget.onGeneratePdfBytes != null) {
        pdfBytes = await widget.onGeneratePdfBytes!();
      }

      final config = BimExportConfiguration(
        format: _selectedFormat,
        fileName: _nameController.text.trim(),
        scope: _selectedScope,
        unit: _selectedUnit,
        includeNormals: _includeNormals,
        includeProperties: _includeProperties,
        includeGrids: _includeGrids,
        ifcSchema: _ifcSchema,
        dxf2DOnly: _dxf2DOnly,
      );

      final result = await widget.exportService.executeExport(
        config: config,
        scene: widget.scene,
        projectPersistence: widget.projectPersistence,
        selectedElementIds: widget.selectedElementIds,
        activeLevelId: widget.activeLevelId,
        imageBytes: imageBytes,
        pdfBytes: pdfBytes,
      );

      if (!mounted) return;

      if (result.success || result.cancelled) {
        Navigator.of(context).pop(result);
      } else {
        setState(() {
          _isExporting = false;
          _statusError = result.errorMessage ?? 'Eksportda xatolik yuz berdi.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isExporting = false;
        _statusError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isCompact = MediaQuery.of(context).size.width < 660;

    return Scaffold(
      backgroundColor: colors.surface,
      body: Column(
        children: <Widget>[
          _buildHeader(context, theme, colors),
          const Divider(height: 1),
          Expanded(
            child: isCompact
                ? _buildCompactBody(theme, colors)
                : _buildWideBody(theme, colors),
          ),
          const Divider(height: 1),
          _buildFooter(context, colors),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
      child: Row(
        children: <Widget>[
          Text(
            'Eksport',
            style: theme.textTheme.titleLarge?.copyWith(
              fontFamily: ArvelaBrand.displayFontFamily,
              fontFamilyFallback: ArvelaBrand.fontFallback,
              fontWeight: FontWeight.w700,
            ),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.close, size: 20),
            tooltip: 'Yopish',
            onPressed: _isExporting ? null : () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Widget _buildWideBody(ThemeData theme, ColorScheme colors) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          width: 224,
          child: Container(
            color: colors.surfaceContainerLow.withValues(alpha: 0.45),
            child: _buildFormatList(colors),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: _buildSettingsForm(theme, colors),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactBody(ThemeData theme, ColorScheme colors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final format in BimExportFormat.values)
                ChoiceChip(
                  avatar: Icon(format.icon, size: 15),
                  label: Text('.${format.extension}'),
                  selected: _selectedFormat == format,
                  onSelected: _isExporting
                      ? null
                      : (val) {
                          if (val) setState(() => _selectedFormat = format);
                        },
                ),
            ],
          ),
          ArvelaSpacing.vGapBase,
          _buildSettingsForm(theme, colors),
        ],
      ),
    );
  }

  Widget _buildFormatList(ColorScheme colors) {
    return ListView(
      padding: const EdgeInsets.all(10),
      children: <Widget>[
        for (final format in BimExportFormat.values)
          _buildFormatTile(format, colors),
      ],
    );
  }

  Widget _buildFormatTile(BimExportFormat format, ColorScheme colors) {
    final isSelected = _selectedFormat == format;

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        onTap: _isExporting
            ? null
            : () => setState(() => _selectedFormat = format),
        borderRadius: ArvelaRadius.borderMd,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: isSelected
                ? colors.primary.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: ArvelaRadius.borderMd,
            border: Border.all(
              color: isSelected ? colors.primary : Colors.transparent,
              width: 1.2,
            ),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                format.icon,
                size: 18,
                color: isSelected ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  format.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    fontSize: 13,
                    color: isSelected ? colors.primary : colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '.${format.extension}',
                style: ArvelaTypography.dimensionBadge.copyWith(
                  fontSize: 10.5,
                  color: isSelected ? colors.primary : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsForm(ThemeData theme, ColorScheme colors) {
    final ext = _selectedFormat.extension;
    final hasSelection = widget.selectedElementIds.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionLabel('Fayl nomi', colors),
        ArvelaSpacing.vGapXs,
        TextField(
          controller: _nameController,
          enabled: !_isExporting,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Loyiha nomi',
            suffixText: '.$ext',
            suffixStyle: ArvelaTypography.mono.copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: colors.primary,
            ),
          ),
        ),
        ArvelaSpacing.vGapBase,
        _sectionLabel('Qamrov', colors),
        ArvelaSpacing.vGapSm,
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            ChoiceChip(
              label: const Text('Butun model'),
              selected: _selectedScope == BimExportScope.wholeProject,
              onSelected: _isExporting
                  ? null
                  : (val) {
                      if (val) {
                        setState(
                          () => _selectedScope = BimExportScope.wholeProject,
                        );
                      }
                    },
            ),
            ChoiceChip(
              label: Text(
                widget.activeLevelName != null
                    ? widget.activeLevelName!
                    : 'Joriy qavat',
              ),
              selected: _selectedScope == BimExportScope.activeLevel,
              onSelected: _isExporting
                  ? null
                  : (val) {
                      if (val) {
                        setState(
                          () => _selectedScope = BimExportScope.activeLevel,
                        );
                      }
                    },
            ),
            ChoiceChip(
              label: Text(
                hasSelection
                    ? 'Tanlangan (${widget.selectedElementIds.length})'
                    : 'Tanlanganlar',
              ),
              selected: _selectedScope == BimExportScope.selectedOnly,
              onSelected: (!hasSelection || _isExporting)
                  ? null
                  : (val) {
                      if (val) {
                        setState(
                          () => _selectedScope = BimExportScope.selectedOnly,
                        );
                      }
                    },
            ),
          ],
        ),
        if (_hasUnitOption) ...<Widget>[
          ArvelaSpacing.vGapBase,
          _sectionLabel('Birlik', colors),
          ArvelaSpacing.vGapSm,
          SegmentedButton<BimExportUnit>(
            segments: const <ButtonSegment<BimExportUnit>>[
              ButtonSegment<BimExportUnit>(
                value: BimExportUnit.millimeters,
                label: Text('mm'),
              ),
              ButtonSegment<BimExportUnit>(
                value: BimExportUnit.meters,
                label: Text('m'),
              ),
              ButtonSegment<BimExportUnit>(
                value: BimExportUnit.centimeters,
                label: Text('cm'),
              ),
            ],
            selected: <BimExportUnit>{_selectedUnit},
            onSelectionChanged: _isExporting
                ? null
                : (set) => setState(() => _selectedUnit = set.first),
          ),
        ],
        if (_hasExtraOptions) ...<Widget>[
          ArvelaSpacing.vGapBase,
          _sectionLabel('Parametrlar', colors),
          ArvelaSpacing.vGapSm,
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: colors.outline),
              borderRadius: ArvelaRadius.borderMd,
            ),
            child: Column(
              children: <Widget>[
                if (_selectedFormat == BimExportFormat.ifc) ...<Widget>[
                  ListTile(
                    dense: true,
                    title: const Text('IFC sxemasi'),
                    trailing: DropdownButton<String>(
                      value: _ifcSchema,
                      underline: const SizedBox(),
                      items: const <DropdownMenuItem<String>>[
                        DropdownMenuItem(value: 'IFC2X3', child: Text('IFC 2x3')),
                        DropdownMenuItem(value: 'IFC4', child: Text('IFC 4')),
                      ],
                      onChanged: _isExporting
                          ? null
                          : (val) {
                              if (val != null) setState(() => _ifcSchema = val);
                            },
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    dense: true,
                    title: const Text('Element xususiyatlari'),
                    value: _includeProperties,
                    onChanged: _isExporting
                        ? null
                        : (val) => setState(() => _includeProperties = val),
                  ),
                ],
                if (_selectedFormat == BimExportFormat.obj)
                  SwitchListTile(
                    dense: true,
                    title: const Text('Normallar (Normals)'),
                    value: _includeNormals,
                    onChanged: _isExporting
                        ? null
                        : (val) => setState(() => _includeNormals = val),
                  ),
                if (_selectedFormat == BimExportFormat.dxf) ...<Widget>[
                  SwitchListTile(
                    dense: true,
                    title: const Text('Faqat 2D reja (Z = 0)'),
                    value: _dxf2DOnly,
                    onChanged: _isExporting
                        ? null
                        : (val) => setState(() => _dxf2DOnly = val),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    dense: true,
                    title: const Text('BIM qatlamlari (Layers)'),
                    value: _includeGrids,
                    onChanged: _isExporting
                        ? null
                        : (val) => setState(() => _includeGrids = val),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _sectionLabel(String text, ColorScheme colors) {
    return Text(
      text,
      style: TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 12.5,
        color: colors.onSurfaceVariant,
      ),
    );
  }

  Widget _buildFooter(BuildContext context, ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: <Widget>[
          if (_statusError != null)
            Expanded(
              child: Text(
                _statusError!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: colors.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else
            const Spacer(),
          const SizedBox(width: 12),
          TextButton(
            onPressed: _isExporting ? null : () => Navigator.of(context).pop(),
            child: const Text('Bekor qilish'),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _isExporting ? null : _handleExport,
            child: _isExporting
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.onPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text('Saqlanmoqda...'),
                    ],
                  )
                : Text('Eksport (.${_selectedFormat.extension})'),
          ),
        ],
      ),
    );
  }
}
