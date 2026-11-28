import 'package:file_selector/file_selector.dart';

import '../../application/start_screen/project_open_document_picker.dart';

/// Host file-selector adapter for opening an Arvela project document.
final class FileProjectOpenDocumentPicker implements ProjectOpenDocumentPicker {
  const FileProjectOpenDocumentPicker({required this.label});

  final String label;

  @override
  Future<ProjectOpenDocument?> pick() async {
    final typeGroup = XTypeGroup(
      label: label,
      extensions: const <String>['tec', 'json', 'tbe.json', 'bin', 'tbe.bin', 'arvela'],
      mimeTypes: const <String>['*/*'],
    );
    final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
    if (file == null) return null;
    final lowerName = file.name.toLowerCase();
    final isBin = lowerName.endsWith('.tec') ||
        lowerName.endsWith('.bin') ||
        lowerName.endsWith('.tbe.bin');
    final jsonContent = isBin ? '' : await file.readAsString();
    return ProjectOpenDocument(
      json: jsonContent,
      projectName: file.name,
      projectPath: file.path,
    );
  }
}
