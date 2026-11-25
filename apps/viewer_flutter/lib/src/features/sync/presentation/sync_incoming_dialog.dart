// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import '../domain/sync_models.dart';

/// Revitdan simsiz tarmoq orqali yangi loyiha kelganda,
/// foydalanuvchining hozirgi ishini xavfsiz saqlash va ogohlantirish dialogi.
class SyncIncomingDialog extends StatelessWidget {
  const SyncIncomingDialog({
    super.key,
    required this.project,
    required this.onAccept,
    required this.onDismiss,
  });

  final SyncIncomingProject project;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  static Future<bool?> show(
    BuildContext context, {
    required SyncIncomingProject project,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => SyncIncomingDialog(
        project: project,
        onAccept: () => Navigator.of(ctx).pop(true),
        onDismiss: () => Navigator.of(ctx).pop(false),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0x202196F3),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.wifi_tethering, color: Colors.blue, size: 24),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Revitdan Yangi Loyiha Keldi',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Kompyuterdan Autodesk Revit orqali yangilangan model uzatildi:',
            style: TextStyle(
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: theme.dividerColor,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.apartment, size: 18, color: Colors.grey),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        project.projectName,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      project.isBinary ? Icons.memory : Icons.code,
                      size: 16,
                      color: Colors.grey,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Format: ${project.isBinary ? 'Arvela Binary (TBEB)' : 'JSON'} • ${project.megabytes} MB',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Hozirgi ochilgan sahnadagi o\'zgarishlar almashtiriladi. Loyihani yuklashni xohlaysizmi?',
            style: TextStyle(fontSize: 12, color: Colors.orange, fontWeight: FontWeight.w500),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: onDismiss,
          child: const Text('Keyinroq'),
        ),
        FilledButton.icon(
          onPressed: onAccept,
          icon: const Icon(Icons.file_download, size: 18),
          label: const Text('Loyihani Ochish'),
        ),
      ],
    );
  }
}
