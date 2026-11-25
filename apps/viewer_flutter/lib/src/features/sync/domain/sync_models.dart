import 'dart:typed_data';

enum SyncIncomingFormat {
  binary,
  json,
}

/// Wi-Fi orqali Revit yoki boshqa tashqi tizimlardan kelgan BIM loyihasi modeli.
final class SyncIncomingProject {
  const SyncIncomingProject({
    required this.projectName,
    required this.format,
    required this.filePath,
    required this.jsonPayload,
    required this.byteCount,
    required this.receivedAt,
    this.sourceAddress,
  });

  final String projectName;
  final SyncIncomingFormat format;
  final String filePath;
  final String jsonPayload;
  final int byteCount;
  final DateTime receivedAt;
  final String? sourceAddress;

  bool get isBinary => format == SyncIncomingFormat.binary;

  double get megabytes =>
      double.parse((byteCount / (1024 * 1024)).toStringAsFixed(2));

  @override
  String toString() =>
      'SyncIncomingProject(name: $projectName, format: ${format.name}, bytes: $byteCount, path: $filePath)';
}

/// Sinxronizatsiya serverining tarmoqdagi holati.
final class SyncServerStatus {
  const SyncServerStatus({
    required this.isRunning,
    this.port,
    this.address,
    this.activeDeviceCount = 0,
  });

  final bool isRunning;
  final int? port;
  final String? address;
  final int activeDeviceCount;

  static const SyncServerStatus stopped = SyncServerStatus(isRunning: false);
}

/// Faol modelni xotiradan binary (*.tbe.bin) ko'rinishida Revitga eksport qilish uchun provayder.
typedef SyncExportBinaryCallback = Future<Uint8List?> Function();
