import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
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

/// Tablet-optimized modal dialog for configuring multi-format project exports.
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
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 920,
            maxHeight: 660,
            minWidth: 420,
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

    final initialName = widget.projectName.isNotEmpty
        ? widget.projectName
        : 'Tecton_BIM_Project';
    _nameController = TextEditingController(text: initialName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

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
    final isCompact = MediaQuery.of(context).size.width < 720;

    return Scaffold(
      backgroundColor: colors.surface,
      body: Column(
        children: <Widget>[
          _buildHeader(context, colors),
          const Divider(height: 1),
          Expanded(
            child: isCompact ? _buildCompactBody(colors) : _buildWideBody(colors),
          ),
          const Divider(height: 1),
          _buildFooter(context, colors),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 16, 14),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.ios_share_rounded, color: colors.primary, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'Loyiha eksporti (Export Settings)',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 19,
                      ),
                ),
                Text(
                  'Format, qamrov, o‘lcham birliklari va saqlash sozlamalari',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Yopish',
            onPressed: _isExporting ? null : () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Widget _buildWideBody(ColorScheme colors) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Left Column: Format selection
        SizedBox(
          width: 310,
          child: Container(
            color: colors.surfaceContainerLowest,
            child: _buildFormatSelector(colors),
          ),
        ),
        const VerticalDivider(width: 1),
        // Right Column: Options & Settings
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: _buildSettingsForm(colors),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactBody(ColorScheme colors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _buildFormatSelector(colors),
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 16),
          _buildSettingsForm(colors),
        ],
      ),
    );
  }

  Widget _buildFormatSelector(ColorScheme colors) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      shrinkWrap: true,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Text(
            'EKSPORT FORMATINI TANLANG',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
        for (final format in BimExportFormat.values)
          _buildFormatTile(format, colors),
      ],
    );
  }

  Widget _buildFormatTile(BimExportFormat format, ColorScheme colors) {
    final isSelected = _selectedFormat == format;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        onTap: _isExporting
            ? null
            : () {
                setState(() {
                  _selectedFormat = format;
                });
              },
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? colors.primary.withValues(alpha: 0.10)
                : colors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? colors.primary
                  : colors.outlineVariant.withValues(alpha: 0.6),
              width: isSelected ? 1.8 : 1.0,
            ),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                format.icon,
                size: 20,
                color: isSelected ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      format.displayName,
                      style: TextStyle(
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w600,
                        fontSize: 13.5,
                        color: isSelected ? colors.primary : colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      format.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: isSelected
                      ? colors.primary
                      : colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '.${format.extension}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isSelected
                        ? colors.onPrimary
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsForm(ColorScheme colors) {
    final ext = _selectedFormat.extension;
    final hasSelection = widget.selectedElementIds.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // File Name
        Text(
          'Fayl nomi (File name)',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _nameController,
          enabled: !_isExporting,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Loyiha nomi',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            suffixText: '.$ext',
            suffixStyle: TextStyle(
              fontWeight: FontWeight.bold,
              color: colors.primary,
            ),
          ),
        ),
        const SizedBox(height: 20),

        // Scope
        Text(
          'Model qamrovi (Export Scope)',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            ChoiceChip(
              avatar: const Icon(Icons.public_outlined, size: 16),
              label: const Text('Butun model'),
              selected: _selectedScope == BimExportScope.wholeProject,
              onSelected: _isExporting
                  ? null
                  : (val) {
                      if (val) {
                        setState(() => _selectedScope = BimExportScope.wholeProject);
                      }
                    },
            ),
            ChoiceChip(
              avatar: const Icon(Icons.layers_outlined, size: 16),
              label: Text(
                widget.activeLevelName != null
                    ? 'Qavat: ${widget.activeLevelName}'
                    : 'Joriy qavat',
              ),
              selected: _selectedScope == BimExportScope.activeLevel,
              onSelected: _isExporting
                  ? null
                  : (val) {
                      if (val) {
                        setState(() => _selectedScope = BimExportScope.activeLevel);
                      }
                    },
            ),
            ChoiceChip(
              avatar: const Icon(Icons.highlight_alt_outlined, size: 16),
              label: Text(
                hasSelection
                    ? 'Tanlangan (${widget.selectedElementIds.length})'
                    : 'Tanlanganlar (yo‘q)',
              ),
              selected: _selectedScope == BimExportScope.selectedOnly,
              onSelected: (!hasSelection || _isExporting)
                  ? null
                  : (val) {
                      if (val) {
                        setState(() => _selectedScope = BimExportScope.selectedOnly);
                      }
                    },
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Unit / Scale
        if (_selectedFormat == BimExportFormat.ifc ||
            _selectedFormat == BimExportFormat.obj ||
            _selectedFormat == BimExportFormat.dxf) ...<Widget>[
          Text(
            'O‘lcham birligi (Units & Scale)',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<BimExportUnit>(
            segments: const <ButtonSegment<BimExportUnit>>[
              ButtonSegment<BimExportUnit>(
                value: BimExportUnit.millimeters,
                label: Text('Millimetr (mm)'),
              ),
              ButtonSegment<BimExportUnit>(
                value: BimExportUnit.meters,
                label: Text('Metr (m)'),
              ),
              ButtonSegment<BimExportUnit>(
                value: BimExportUnit.centimeters,
                label: Text('Santimetr (cm)'),
              ),
            ],
            selected: <BimExportUnit>{_selectedUnit},
            onSelectionChanged: _isExporting
                ? null
                : (set) {
                    setState(() => _selectedUnit = set.first);
                  },
          ),
          const SizedBox(height: 20),
        ],

        // Format-specific settings
        Text(
          'Qo‘shimcha parametrlar',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.6)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: <Widget>[
              if (_selectedFormat == BimExportFormat.ifc) ...<Widget>[
                ListTile(
                  dense: true,
                  title: const Text('IFC Standart sxemasi'),
                  subtitle: Text(_ifcSchema == 'IFC2X3'
                      ? 'IFC 2x3 Coordination View 2.0 (Ommabop)'
                      : 'IFC 4 Design Transfer View'),
                  trailing: DropdownButton<String>(
                    value: _ifcSchema,
                    underline: const SizedBox(),
                    items: const [
                      DropdownMenuItem(
                        value: 'IFC2X3',
                        child: Text('IFC 2x3'),
                      ),
                      DropdownMenuItem(
                        value: 'IFC4',
                        child: Text('IFC 4'),
                      ),
                    ],
                    onChanged: _isExporting
                        ? null
                        : (val) {
                            if (val != null) setState(() => _ifcSchema = val);
                          },
                  ),
                ),
                SwitchListTile(
                  dense: true,
                  title: const Text('Element xususiyatlari (Properties & Quantities)'),
                  subtitle: const Text('Parametrlar, materiallar va o‘lchamlar'),
                  value: _includeProperties,
                  onChanged: _isExporting
                      ? null
                      : (val) => setState(() => _includeProperties = val),
                ),
              ],
              if (_selectedFormat == BimExportFormat.obj) ...<Widget>[
                SwitchListTile(
                  dense: true,
                  title: const Text('Geometriya normallari (Normals)'),
                  subtitle: const Text('Silliq soyalar va to‘g‘ri yorug‘lik akslanishi uchun'),
                  value: _includeNormals,
                  onChanged: _isExporting
                      ? null
                      : (val) => setState(() => _includeNormals = val),
                ),
              ],
              if (_selectedFormat == BimExportFormat.dxf) ...<Widget>[
                SwitchListTile(
                  dense: true,
                  title: const Text('2D Qavat rejasi sifatida eksport qilish'),
                  subtitle: const Text('Barcha chiziqlarni tekis Z=0 koordinataga proyeksiya qilish'),
                  value: _dxf2DOnly,
                  onChanged: _isExporting
                      ? null
                      : (val) => setState(() => _dxf2DOnly = val),
                ),
                SwitchListTile(
                  dense: true,
                  title: const Text('BIM Qatlamlari (Layers: WALLS, DOORS, etc.)'),
                  subtitle: const Text('Element turlari bo‘yicha AutoCAD qatlamlariga ajratish'),
                  value: _includeGrids,
                  onChanged: _isExporting
                      ? null
                      : (val) => setState(() => _includeGrids = val),
                ),
              ],
              if (_selectedFormat == BimExportFormat.pdf) ...<Widget>[
                const ListTile(
                  dense: true,
                  leading: Icon(Icons.picture_as_pdf_outlined),
                  title: Text('Vektor chizma hujjati'),
                  subtitle: Text('Joriy reja va spetsifikatsiyalarni A3/A4 varaqda chop etish yoki PDF saqlash'),
                ),
              ],
              if (_selectedFormat == BimExportFormat.json) ...<Widget>[
                const ListTile(
                  dense: true,
                  leading: Icon(Icons.data_object_outlined),
                  title: Text('Native Tecton loyihasi'),
                  subtitle: Text('Loyiha elementlari, qavatlar va assemblylarni to‘liq o‘z ichiga oladi'),
                ),
              ],
              if (_selectedFormat == BimExportFormat.binary) ...<Widget>[
                const ListTile(
                  dense: true,
                  leading: Icon(Icons.speed_outlined),
                  title: Text('Arvela Ikkilik formati (.tbe.bin)'),
                  subtitle: Text('Revit va boshqa qurilmalar bilan xotirani tejovchi va o‘ta tezkor sinxronlash'),
                ),
              ],
              if (_selectedFormat == BimExportFormat.png) ...<Widget>[
                const ListTile(
                  dense: true,
                  leading: Icon(Icons.image_outlined),
                  title: Text('Yuqori aniqlikdagi tasvir'),
                  subtitle: Text('Ekranda ko‘rinib turgan 2D/3D holatining toza rasmi'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Storage Banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: colors.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.folder_special_outlined,
                  size: 20, color: colors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Eksport qilish tugmasini bosganingizda tizim fayl saqlash oynasi ochiladi va istalgan papkaga saqlashingiz mumkin.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colors.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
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
            Expanded(
              child: Text(
                'Tanlangan: ${_selectedFormat.displayName} (.${_selectedFormat.extension})',
                style: TextStyle(
                  fontSize: 12,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: _isExporting ? null : () => Navigator.of(context).pop(),
            child: const Text('Bekor qilish'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _isExporting ? null : _handleExport,
            icon: _isExporting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.file_upload_outlined, size: 18),
            label: Text(_isExporting ? 'Eksport qilinmoqda...' : 'Eksport qilish'),
          ),
        ],
      ),
    );
  }
}
