import 'dart:async';

import '../domain/lumen_project.dart';
import '../domain/viewer_project_item.dart';
import 'viewer_change_notifier.dart';
import 'viewer_ports.dart';

/// Manages project listing, creation, import, deletion, and active project selection.
class ViewerProjectController extends ViewerChangeNotifier {
  ViewerProjectController({
    required ViewerProjectRepository repository,
    this.onMessage,
  }) : _repository = repository;

  final ViewerProjectRepository _repository;
  final void Function(String message)? onMessage;

  List<ViewerProjectItem> _externalProjects = const <ViewerProjectItem>[];
  List<LumenProject> _savedProjects = const <LumenProject>[];
  ViewerProjectItem? _activeProject;
  bool _loadingExternal = false;
  bool _projectBusy = false;

  List<ViewerProjectItem> get bundledProjects => bundledVisualizationProjects;
  List<ViewerProjectItem> get externalProjects => _externalProjects;
  List<LumenProject> get savedProjects => _savedProjects;
  ViewerProjectItem? get activeProject => _activeProject;
  bool get loadingExternal => _loadingExternal;
  bool get projectBusy => _projectBusy;

  ViewerProjectItem savedItem(LumenProject project) =>
      viewerProjectItemFromSaved(project);

  void openProject(ViewerProjectItem project) {
    _activeProject = project;
    notifyListeners();
  }

  void closeProject() {
    _activeProject = null;
    notifyListeners();
  }

  Future<void> loadExternalModels() async {
    if (_loadingExternal || isDisposed) return;
    _loadingExternal = true;
    notifyListeners();
    try {
      final saved = await _repository.listSaved();
      if (!isDisposed) {
        // A project created while refresh was running is already in the shelf.
        _savedProjects = <String, LumenProject>{
          for (final p in _savedProjects) p.id: p,
          for (final p in saved) p.id: p,
        }.values.toList();
        notifyListeners();
      }
    } catch (_) {
      onMessage?.call('Lokal loyihalar ro‘yxatini o‘qib bo‘lmadi.');
    }
    try {
      final items = await _repository.listExternalModels();
      if (!isDisposed) {
        _externalProjects = items;
      }
    } catch (_) {
      // External models directory may be empty or unavailable.
    } finally {
      if (!isDisposed) {
        _loadingExternal = false;
        notifyListeners();
      }
    }
  }

  Future<void> createProject({
    required String name,
    required String templateId,
    required bool isExterior,
  }) =>
      _saveAndOpen(() => _repository.createProject(
            name: name,
            templateId: templateId.isEmpty ? null : templateId,
            isExterior: isExterior,
          ));

  Future<void> pickModel({LumenProject? into}) =>
      _saveAndOpen(() => _repository.importProjectFromPicker(into: into));

  Future<void> deleteProject(LumenProject project) async {
    try {
      await _repository.deleteProject(project);
      if (isDisposed) return;
      _savedProjects =
          _savedProjects.where((p) => p.id != project.id).toList();
      notifyListeners();
      onMessage?.call('Loyiha o‘chirildi.');
    } catch (_) {
      onMessage?.call('Loyihani o‘chirib bo‘lmadi.');
    }
  }

  Future<void> _saveAndOpen(Future<LumenProject?> Function() action) async {
    if (_projectBusy || isDisposed) return;
    _projectBusy = true;
    notifyListeners();
    try {
      final project = await action();
      if (isDisposed || project == null) return;
      _savedProjects = <LumenProject>[
        project,
        ..._savedProjects.where((item) => item.id != project.id),
      ];
      _activeProject = savedItem(project);
    } on FormatException catch (error) {
      onMessage?.call(error.message);
    } on ViewerOperationException catch (error) {
      onMessage?.call(error.message);
    } catch (_) {
      onMessage?.call('Modelni import qilib bo‘lmadi.');
    } finally {
      if (!isDisposed) {
        _projectBusy = false;
        notifyListeners();
      }
    }
  }
}
