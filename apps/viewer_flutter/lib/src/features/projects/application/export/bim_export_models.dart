import 'package:flutter/material.dart';

/// Supported BIM and CAD export formats in Arvela.
enum BimExportFormat {
  ifc(
    extension: 'ifc',
    displayName: 'IFC BIM Standarti',
    shortLabel: 'IFC',
    description: 'Xalqaro ochiq BIM standarti (Revit, Archicad, Tekla, Blender BIM).',
    mimeType: 'application/x-step',
    icon: Icons.apartment_outlined,
  ),
  obj(
    extension: 'obj',
    displayName: '3D Mesh Model',
    shortLabel: 'OBJ',
    description: 'Universal 3D format (Blender, 3ds Max, Maya, SketchUp, Game engines).',
    mimeType: 'model/obj',
    icon: Icons.view_in_ar_outlined,
  ),
  dxf(
    extension: 'dxf',
    displayName: '2D/3D CAD Chizma',
    shortLabel: 'DXF',
    description: 'AutoCAD va barcha muhandislik CAD tizimlari uchun vektor chizma.',
    mimeType: 'application/dxf',
    icon: Icons.architecture_outlined,
  ),
  pdf(
    extension: 'pdf',
    displayName: 'Chizma Hujjati',
    shortLabel: 'PDF',
    description: 'Chop etish va taqdimotlar uchun arxitektura rejasi va spetsifikatsiyalar.',
    mimeType: 'application/pdf',
    icon: Icons.picture_as_pdf_outlined,
  ),
  json(
    extension: 'tbe.json',
    displayName: 'Arvela BIM Zaxirasi',
    shortLabel: 'JSON',
    description: 'To‘liq parametrik BIM ma’lumotlar bazasi va zaxira nusxasi.',
    mimeType: 'application/json',
    icon: Icons.data_object_outlined,
  ),
  binary(
    extension: 'tbe.bin',
    displayName: 'Arvela Ikkilik (Revit Fast Sync)',
    shortLabel: 'BINARY',
    description: 'Revit va boshqa qurilmalar bilan o‘ta tezkor va ixcham ikkilik almashinuv formati.',
    mimeType: 'application/octet-stream',
    icon: Icons.speed_outlined,
  ),
  png(
    extension: 'png',
    displayName: 'Tasvir (Render)',
    shortLabel: 'PNG',
    description: 'Joriy kamera ko‘rinishining yuqori aniqlikdagi tasviri.',
    mimeType: 'image/png',
    icon: Icons.image_outlined,
  );

  const BimExportFormat({
    required this.extension,
    required this.displayName,
    required this.shortLabel,
    required this.description,
    required this.mimeType,
    required this.icon,
  });

  final String extension;
  final String displayName;
  final String shortLabel;
  final String description;
  final String mimeType;
  final IconData icon;
}

/// Scope of elements to include in export.
enum BimExportScope {
  wholeProject(
    label: 'Butun loyiha',
    description: 'Barcha qavatlar va elementlar to‘liq eksport qilinadi',
    icon: Icons.public_outlined,
  ),
  activeLevel(
    label: 'Joriy qavat',
    description: 'Faqat tanlangan qavat elementlari eksport qilinadi',
    icon: Icons.layers_outlined,
  ),
  selectedOnly(
    label: 'Faqat tanlanganlar',
    description: 'Ekranda tanlangan elementlargina eksport qilinadi',
    icon: Icons.highlight_alt_outlined,
  );

  const BimExportScope({
    required this.label,
    required this.description,
    required this.icon,
  });

  final String label;
  final String description;
  final IconData icon;
}

/// Unit scale for coordinate output.
enum BimExportUnit {
  millimeters(
    label: 'Millimetr (mm)',
    scaleFromMeters: 1000.0,
    unitName: 'millimeters',
  ),
  meters(
    label: 'Metr (m)',
    scaleFromMeters: 1.0,
    unitName: 'meters',
  ),
  centimeters(
    label: 'Santimetr (cm)',
    scaleFromMeters: 100.0,
    unitName: 'centimeters',
  );

  const BimExportUnit({
    required this.label,
    required this.scaleFromMeters,
    required this.unitName,
  });

  final String label;
  final double scaleFromMeters;
  final String unitName;
}

/// Complete configuration for a BIM export operation.
class BimExportConfiguration {
  const BimExportConfiguration({
    required this.format,
    required this.fileName,
    this.scope = BimExportScope.wholeProject,
    this.unit = BimExportUnit.millimeters,
    this.includeNormals = true,
    this.includeProperties = true,
    this.includeGrids = true,
    this.ifcSchema = 'IFC2X3',
    this.dxf2DOnly = true,
  });

  final BimExportFormat format;
  final String fileName;
  final BimExportScope scope;
  final BimExportUnit unit;
  final bool includeNormals;
  final bool includeProperties;
  final bool includeGrids;
  final String ifcSchema;
  final bool dxf2DOnly;

  String get normalizedFileName {
    final clean = fileName.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final ext = format.extension;
    if (clean.endsWith('.$ext')) return clean;
    // Strip other common extensions
    final withoutExt = clean.replaceAll(
      RegExp(r'\.(ifc|obj|dxf|pdf|json|png|tbe\.json)$', caseSensitive: false),
      '',
    );
    return '$withoutExt.$ext';
  }

  BimExportConfiguration copyWith({
    BimExportFormat? format,
    String? fileName,
    BimExportScope? scope,
    BimExportUnit? unit,
    bool? includeNormals,
    bool? includeProperties,
    bool? includeGrids,
    String? ifcSchema,
    bool? dxf2DOnly,
  }) {
    return BimExportConfiguration(
      format: format ?? this.format,
      fileName: fileName ?? this.fileName,
      scope: scope ?? this.scope,
      unit: unit ?? this.unit,
      includeNormals: includeNormals ?? this.includeNormals,
      includeProperties: includeProperties ?? this.includeProperties,
      includeGrids: includeGrids ?? this.includeGrids,
      ifcSchema: ifcSchema ?? this.ifcSchema,
      dxf2DOnly: dxf2DOnly ?? this.dxf2DOnly,
    );
  }
}
