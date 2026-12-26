class LumenProject {
  const LumenProject({
    required this.id,
    required this.name,
    required this.isExterior,
    this.templateId,
    this.modelPath,
    this.sizeBytes = 0,
    this.sourceFormat,
  });

  final String id;
  final String name;
  final bool isExterior;
  final String? templateId;
  final String? modelPath;
  final int sizeBytes;
  final String? sourceFormat;

  bool get isEmpty => templateId == null && modelPath == null;
}
