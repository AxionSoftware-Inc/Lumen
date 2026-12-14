import 'package:flutter/material.dart';
import 'visualization_style.dart';

class VisualizationPresentationPanel extends StatelessWidget {
  const VisualizationPresentationPanel({
    required this.resolution,
    required this.durationSeconds,
    required this.exporting,
    required this.exportProgress,
    this.cooling = false,
    required this.presentationMode,
    required this.onResolutionChanged,
    required this.onDurationChanged,
    required this.onCapturePhoto,
    required this.onExportVideo,
    required this.onCancelExport,
    required this.onTogglePresentation,
    super.key,
  });

  final String resolution;
  final int durationSeconds;
  final bool exporting;
  final double exportProgress;
  final bool cooling;
  final bool presentationMode;
  final ValueChanged<String> onResolutionChanged;
  final ValueChanged<int> onDurationChanged;
  final VoidCallback onCapturePhoto;
  final VoidCallback onExportVideo;
  final VoidCallback onCancelExport;
  final VoidCallback onTogglePresentation;

  @override
  Widget build(BuildContext context) => ViewportPanel(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Taqdimot', style: ViewportStyle.title),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [
                  ViewportTool(
                      label: 'Rasmga olish (PNG)',
                      icon: Icons.photo_camera_outlined,
                      onPressed: exporting ? null : onCapturePhoto),
                  ViewportTool(
                      label: presentationMode
                          ? 'To‘xtatish'
                          : 'Avto-prezentatsiya',
                      icon: presentationMode
                          ? Icons.stop_rounded
                          : Icons.slideshow_outlined,
                      onPressed: exporting ? null : onTogglePresentation),
                ],
              ),
              const Divider(height: 18),
              const Text('Video sifati', style: ViewportStyle.sectionLabel),
              const SizedBox(height: 6),
              ViewportSegmentedControl(
                items: const [('1080p', '1080p'), ('2k', '2K'), ('4k', '4K')],
                selected: resolution,
                onSelected: exporting ? null : onResolutionChanged,
              ),
              const SizedBox(height: 10),
              const Text('Davomiyligi', style: ViewportStyle.sectionLabel),
              const SizedBox(height: 6),
              ViewportSegmentedControl(
                items: const [('6', '6 s'), ('10', '10 s'), ('15', '15 s')],
                selected: durationSeconds.toString(),
                onSelected: exporting
                    ? null
                    : (value) => onDurationChanged(int.parse(value)),
              ),
              const SizedBox(height: 10),
              if (exporting) ...[
                LinearProgressIndicator(
                  value: exportProgress.clamp(0.0, 1.0),
                  borderRadius: BorderRadius.circular(3),
                ),
                Row(children: [
                  Expanded(
                    child: Text(
                      cooling
                          ? 'Qurilma sovishi kutilmoqda'
                          : 'Render: ${(exportProgress * 100).round()}%',
                      style: ViewportStyle.detail,
                    ),
                  ),
                  TextButton(
                      onPressed: onCancelExport,
                      child: const Text('Bekor qilish')),
                ]),
              ] else
                FilledButton.icon(
                  onPressed: onExportVideo,
                  icon: const Icon(Icons.movie_creation_outlined, size: 18),
                  label: const Text('Video yozish (MP4)'),
                ),
            ],
          ),
        ),
      );
}
