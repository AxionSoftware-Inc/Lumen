import 'package:flutter/material.dart';

class VisualizationPresentationPanel extends StatelessWidget {
  const VisualizationPresentationPanel({
    required this.resolution,
    required this.durationSeconds,
    required this.exporting,
    required this.exportProgress,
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
  final bool presentationMode;
  final ValueChanged<String> onResolutionChanged;
  final ValueChanged<int> onDurationChanged;
  final VoidCallback onCapturePhoto;
  final VoidCallback onExportVideo;
  final VoidCallback onCancelExport;
  final VoidCallback onTogglePresentation;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 280,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xE60F172A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Taqdimot va Eksport',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: exporting ? null : onCapturePhoto,
              icon: const Icon(Icons.photo_camera_outlined, size: 18),
              label: const Text('Rasmga olish (PNG)'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF1E293B),
                foregroundColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: exporting ? null : onTogglePresentation,
              icon: Icon(
                presentationMode ? Icons.stop_rounded : Icons.slideshow_rounded,
                size: 18,
              ),
              label: Text(
                presentationMode ? 'Prezentatsiyani to‘xtatish' : 'Avto-prezentatsiya',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: presentationMode
                    ? const Color(0xFF176E62)
                    : const Color(0xFF1E293B),
                foregroundColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Video sifat (MP4)',
            style: TextStyle(
              color: Color(0xFFCBD5E1),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              for (final item in const [
                ('1080p', '1080p'),
                ('2k', '2K'),
                ('4k', '4K'),
              ])
                ChoiceChip(
                  label: Text(
                    item.$2,
                    style: TextStyle(
                      fontSize: 11,
                      color: resolution == item.$1
                          ? Colors.white
                          : const Color(0xFFCBD5E1),
                    ),
                  ),
                  selected: resolution == item.$1,
                  selectedColor: const Color(0xFF2563EB),
                  backgroundColor: const Color(0xFF1E293B),
                  side: BorderSide.none,
                  onSelected: exporting ? null : (_) => onResolutionChanged(item.$1),
                ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Davomiyligi',
            style: TextStyle(
              color: Color(0xFFCBD5E1),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              for (final sec in const [6, 10, 15])
                ChoiceChip(
                  label: Text(
                    '${sec}s',
                    style: TextStyle(
                      fontSize: 11,
                      color: durationSeconds == sec
                          ? Colors.white
                          : const Color(0xFFCBD5E1),
                    ),
                  ),
                  selected: durationSeconds == sec,
                  selectedColor: const Color(0xFF2563EB),
                  backgroundColor: const Color(0xFF1E293B),
                  side: BorderSide.none,
                  onSelected: exporting ? null : (_) => onDurationChanged(sec),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (exporting) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: exportProgress.clamp(0.0, 1.0),
                minHeight: 7,
                backgroundColor: const Color(0xFF1E293B),
                color: const Color(0xFF38BDF8),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Render: ${(exportProgress * 100).round()}%',
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
                TextButton(
                  onPressed: onCancelExport,
                  child: const Text('Bekor qilish', style: TextStyle(color: Color(0xFFF87171))),
                ),
              ],
            ),
          ] else
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onExportVideo,
                icon: const Icon(Icons.movie_creation_outlined, size: 18),
                label: const Text('Video yozish (MP4)'),
              ),
            ),
        ],
      ),
    );
  }
}
