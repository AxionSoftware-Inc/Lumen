import '../../../app/settings/app_settings_model.dart';
import 'lumen_project.dart';

class ViewerProjectItem {
  const ViewerProjectItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.category,
    required this.sizeLabel,
    required this.isExterior,
    this.assetPath,
    this.filePath,
    this.project,
  });

  final String id;
  final String title;
  final String subtitle;
  final String category;
  final String sizeLabel;
  final bool isExterior;
  final String? assetPath;
  final String? filePath;
  final LumenProject? project;

  Map<String, Object> toCreationParams(ViewerAppSettings settings) {
    final emptySandbox = project?.isEmpty == true;
    return <String, Object>{
      'scene': emptySandbox ? 'empty_site' : id,
      // A new blank project is an exterior sandbox by design: it gives the
      // user a real ground, meadow, and grove to tune before importing a model.
      'isExterior': emptySandbox ? true : isExterior,
      'orbitMode': settings.orbitMode,
      'orbitSensitivity': settings.orbitSensitivity,
      'invertZoom': settings.invertZoom,
      'invertHorizontalOrbit': settings.invertHorizontalOrbit,
      'cameraFov': settings.cameraFov,
      if (project != null) 'projectKey': project!.id,
      if (emptySandbox)
        'assetPath': 'assets/visualization/empty_site.glb'
      else if (assetPath != null)
        'assetPath': assetPath!,
      if (filePath != null) 'filePath': filePath!,
    };
  }
}

const List<ViewerProjectItem> bundledVisualizationProjects =
    <ViewerProjectItem>[
  ViewerProjectItem(
    id: 'interyer1',
    title: 'Interyer 1',
    subtitle:
        'Yuqori sifatli Lumen paketi — zamonaviy oshxona va yashash xonasi',
    category: 'Interyer',
    sizeLabel: '120.1 MB',
    isExterior: false,
    assetPath: 'assets/visualization/interyer1.lumenpkg',
  ),
  ViewerProjectItem(
    id: 'interior3',
    title: 'Interyer 3',
    subtitle: 'Keng premium kvartira interyeri',
    category: 'Interyer',
    sizeLabel: '35.6 MB',
    isExterior: false,
    assetPath: 'assets/visualization/interior3.glb',
  ),
  ViewerProjectItem(
    id: 'modern_house',
    title: 'Zamonaviy Uy',
    subtitle: 'Kunduzgi yorug‘likdagi zamonaviy villa eksteryeri',
    category: 'Eksteryer',
    sizeLabel: '1.4 MB',
    isExterior: true,
    assetPath: 'assets/visualization/modern_house.glb',
  ),
  ViewerProjectItem(
    id: 'mossgate',
    title: 'Mossgate Bino',
    subtitle: 'Ko‘p qavatli arxitektura va fasad eksteryeri',
    category: 'Eksteryer',
    sizeLabel: '25.0 MB',
    isExterior: true,
    assetPath: 'assets/visualization/mossgate_lightweight.glb',
  ),
  ViewerProjectItem(
    id: 'city',
    title: 'Shahar (City)',
    subtitle: 'Suvli sohil, ko‘priklar va keng shahar panoramasi',
    category: 'Eksteryer',
    sizeLabel: '45.0 MB',
    isExterior: true,
    assetPath: 'assets/visualization/city.glb',
  ),
];

const List<String> _interiorNameKeywords = <String>[
  'interior',
  'interyer',
  'apartment',
  'kvartira',
  'honadon',
  'xonadon',
  'bedroom',
  'room',
  'xona',
  'oshxona',
  'mehmonxona',
  'hammom',
  'bath',
  'zal',
  'office',
  'ofis',
  'kitchen',
  'living',
  'lobby',
  'salon',
  'hall',
  'foyer',
  'loft',
  'penthouse',
  'dressing',
  'showroom',
  'studio',
  'kabinet',
  'cafe',
  'kafe',
  'shop',
  'store',
  'boutique',
  'reception',
  'corridor',
];

bool isExteriorProjectName(String name) {
  final lower = name.toLowerCase();
  return !_interiorNameKeywords.any(lower.contains);
}

ViewerProjectItem viewerProjectItemFromSaved(LumenProject project) {
  final template = bundledVisualizationProjects
      .where((item) => item.id == project.templateId)
      .firstOrNull;
  final size = project.sizeBytes > 0
      ? '${(project.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
      : template?.sizeLabel ?? '';
  return ViewerProjectItem(
    id: 'lumen:${project.id}',
    title: project.name,
    subtitle: project.isEmpty
        ? 'Bo‘sh sahna'
        : template == null
            ? (project.sourceFormat != null
                ? 'Import qilingan ${project.sourceFormat}'
                : 'Import qilingan 3D model')
            : 'Namuna asosidagi loyiha',
    category: project.isExterior ? 'Eksteryer' : 'Interyer',
    sizeLabel: size,
    isExterior: project.isExterior,
    assetPath: template?.assetPath,
    filePath: project.modelPath,
    project: project,
  );
}
