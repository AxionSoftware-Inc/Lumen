import 'dart:typed_data';

/// Result of an export operation.
class BimExportResult {
  const BimExportResult({
    required this.success,
    this.savedPath,
    this.errorMessage,
    this.cancelled = false,
  });

  final bool success;
  final String? savedPath;
  final String? errorMessage;
  final bool cancelled;
}

/// Platform-neutral boundary for persisting exported BIM artifacts.
abstract interface class BimExportFileSaver {
  Future<BimExportResult> saveIfc({
    required String fileName,
    required Future<void> Function(String tempFilePath) writeIfcFile,
  });

  Future<BimExportResult> saveTextFile({
    required String fileName,
    required String mimeType,
    required String content,
  });

  Future<BimExportResult> saveBinaryFile({
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  });
}
