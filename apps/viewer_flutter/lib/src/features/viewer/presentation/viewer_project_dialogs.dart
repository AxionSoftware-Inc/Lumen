import 'package:flutter/material.dart';

import '../../../core/presentation/design_system/lumen_brand.dart';
import '../domain/lumen_project.dart';
import '../domain/viewer_project_item.dart';

Future<bool> showDeleteProjectDialog(
  BuildContext context,
  LumenProject project,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Loyihani o‘chirish'),
      content: Text(
        '“${project.name}” loyihasi qurilmadan butunlay o‘chiriladi. Davom etasizmi?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Bekor qilish'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('O‘chirish'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

Future<(String, String, bool)?> showCreateProjectDialog(
  BuildContext context, {
  required List<ViewerProjectItem> bundledProjects,
}) {
  final form = GlobalKey<FormState>();
  var name = '';
  var templateId = '';
  var exterior = true;
  return showDialog<(String, String, bool)>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        scrollable: true,
        title: Text(
          'Yangi loyiha',
          style: LumenBrand.display.copyWith(fontSize: 25),
        ),
        content: SizedBox(
          width: 400,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  textCapitalization: TextCapitalization.sentences,
                  maxLength: 64,
                  decoration: const InputDecoration(labelText: 'Loyiha nomi'),
                  onChanged: (value) => name = value,
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? 'Loyiha nomini kiriting.'
                      : null,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: templateId,
                  isExpanded: true,
                  decoration:
                      const InputDecoration(labelText: 'Boshlang‘ich sahna'),
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('Bo‘sh sahna')),
                    for (final item in bundledProjects)
                      DropdownMenuItem(
                        value: item.id,
                        child:
                            Text(item.title, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => update(() => templateId = value ?? ''),
                ),
                if (templateId.isEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<bool>(
                    initialValue: exterior,
                    decoration: const InputDecoration(labelText: 'Sahna turi'),
                    items: const [
                      DropdownMenuItem(value: true, child: Text('Eksteryer')),
                      DropdownMenuItem(value: false, child: Text('Interyer')),
                    ],
                    onChanged: (value) => exterior = value ?? true,
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() != true) return;
              final template = bundledProjects
                  .where((item) => item.id == templateId)
                  .firstOrNull;
              Navigator.pop(
                context,
                (name.trim(), templateId, template?.isExterior ?? exterior),
              );
            },
            child: const Text('Yaratish'),
          ),
        ],
      ),
    ),
  );
}

class EmptyProjectScaffold extends StatelessWidget {
  const EmptyProjectScaffold({
    super.key,
    required this.project,
    required this.busy,
    required this.onBack,
    required this.onAddModel,
  });

  final LumenProject project;
  final bool busy;
  final VoidCallback onBack;
  final VoidCallback onAddModel;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy) onBack();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Loyihalar',
            onPressed: busy ? null : onBack,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          title: Text(project.name),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Bo‘sh sahna',
                  style: LumenBrand.display.copyWith(fontSize: 35),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Vizualizatsiyani boshlash uchun 3D modelni qo‘shing (GLB, glTF, OBJ, FBX, STL, PLY, DAE, IFC, DXF, ZIP).',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy ? null : onAddModel,
                  child: const Text('3D model qo‘shish'),
                ),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                      width: 140,
                      child: LinearProgressIndicator(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
