import 'package:flutter/foundation.dart';

import 'workspace_chrome.dart';

/// Holds transient workspace UI chrome state (side panel, status messages,
/// busy indicators, diagnostics) independently from scene authoring state.
class ViewerWorkspaceUiController extends ChangeNotifier {
  bool showSidePanel = true;
  AuthoringToolDockSide authoringToolDockSide = AuthoringToolDockSide.left;
  WorkspaceSidePanelTab sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
  bool showDiagnostics = false;
  String? engineLoadDiagnostic;
  String? statusMessage;
  String? editStatusMessage;
  String? loadError;
  bool isBusy = false;
  bool isViewNavigationBusy = false;

  bool get workspaceBusy => isBusy || isViewNavigationBusy;

  void notify() => notifyListeners();
}
