import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../plugins/bim_material_manager/bim_material_manager_plugin.dart';
import 'workspace_app_bar.dart';

/// Handles Android `tbe/app_launch` intent arguments (`onNewIntentArgs`)
/// for deep-linking into templates, element inspection, materials, or render.
class WorkspaceLaunchIntentHandler {
  const WorkspaceLaunchIntentHandler._();

  static const MethodChannel _channel = MethodChannel('tbe/app_launch');

  static void register({
    required bool Function() isMounted,
    required BuildContext Function() contextProvider,
    required Future<void> Function(WorkspaceTemplate template) onCreateTemplate,
    required Future<void> Function(String kind) onSelectElementByKind,
    required Future<void> Function() onOpenRenderDialog,
  }) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onNewIntentArgs') return;
      final args = call.arguments as Map<Object?, Object?>?;
      if (args == null || !isMounted()) return;

      final selectKind = args['select_kind'] as String?;
      final openMaterials = args['open_materials'] as bool? ?? false;
      final openRender = args['open_render'] as bool? ?? false;
      final templateName = args['template'] as String?;

      if (templateName != null && templateName.isNotEmpty) {
        final tmpl = WorkspaceTemplate.values
            .where((t) => t.name == templateName)
            .firstOrNull;
        if (tmpl != null) {
          unawaited(onCreateTemplate(tmpl));
        }
      }
      if (selectKind != null && selectKind.isNotEmpty) {
        unawaited(onSelectElementByKind(selectKind));
      }
      if (openMaterials) {
        unawaited(
          showDialog<void>(
            context: contextProvider(),
            builder: (_) => const BimMaterialManagerDialog(),
          ),
        );
      }
      if (openRender) {
        unawaited(onOpenRenderDialog());
      }
    });
  }
}
