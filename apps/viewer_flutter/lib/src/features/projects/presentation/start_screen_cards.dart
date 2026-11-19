part of 'start_screen.dart';

class _StartSectionHeader extends StatelessWidget {
  const _StartSectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _StartCardGrid extends StatelessWidget {
  const _StartCardGrid({
    required this.columnCount,
    required this.gap,
    required this.children,
  });

  final int columnCount;
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: children.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columnCount,
        crossAxisSpacing: gap,
        mainAxisSpacing: gap,
        mainAxisExtent: columnCount == 5 ? 198 : 224,
      ),
      itemBuilder: (context, index) => children[index],
    );
  }
}

class _StartProjectCard extends StatefulWidget {
  const _StartProjectCard({
    required this.title,
    required this.icon,
    required this.onPressed,
    this.onLongPress,
    this.onAction,
    required this.preview,
  });

  final String title;
  final IconData icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final VoidCallback? onAction;
  final Widget preview;

  @override
  State<_StartProjectCard> createState() => _StartProjectCardState();
}

class _StartProjectCardState extends State<_StartProjectCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          boxShadow: _isHovered
              ? <BoxShadow>[
                  BoxShadow(
                    color: colors.shadow.withValues(alpha: 0.10),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Card(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          elevation: 0,
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: _isHovered
                  ? colors.primary.withValues(alpha: 0.75)
                  : colors.outlineVariant.withValues(alpha: 0.9),
              width: _isHovered ? 1.4 : 1.0,
            ),
          ),
          child: InkWell(
            onTap: widget.onPressed,
            onLongPress: widget.onLongPress,
            child: Column(
              children: <Widget>[
                Expanded(
                  child: SizedBox(
                    width: double.infinity,
                    child: RepaintBoundary(child: widget.preview),
                  ),
                ),
                Divider(
                  height: 1,
                  color: colors.outlineVariant.withValues(alpha: 0.68),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  child: Row(
                    children: <Widget>[
                      Icon(widget.icon, size: 16, color: colors.primary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                          ),
                        ),
                      ),
                      if (widget.onAction != null)
                        IconButton(
                          iconSize: 16,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 26,
                          ),
                          tooltip: 'Card options',
                          icon: Icon(
                            Icons.more_vert,
                            color: colors.onSurfaceVariant
                                .withValues(alpha: 0.75),
                          ),
                          onPressed: widget.onAction,
                        ),
                    ],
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

class _RecoveryBanner extends StatelessWidget {
  const _RecoveryBanner({
    required this.entry,
    required this.busy,
    required this.onRecover,
    required this.onDismiss,
  });

  final ProjectRecoverySummary entry;
  final bool busy;
  final VoidCallback? onRecover;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
      decoration: BoxDecoration(
        color: colors.tertiaryContainer.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.9)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.restore_outlined, size: 20, color: colors.tertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Unsaved recovery available · ${entry.projectName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge,
            ),
          ),
          TextButton(
            onPressed: busy ? null : onDismiss,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Dismiss'),
          ),
          FilledButton.tonal(
            onPressed: busy ? null : onRecover,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            child: const Text('Recover'),
          ),
        ],
      ),
    );
  }
}

class _StartError extends StatelessWidget {
  const _StartError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        message,
        style: TextStyle(color: colors.onErrorContainer),
      ),
    );
  }
}

class _ViewportCameraBadge extends StatelessWidget {
  const _ViewportCameraBadge({
    required this.label,
    required this.isSaved,
  });

  final String label;
  final bool isSaved;

  @override
  Widget build(BuildContext context) {
    final isOrthographic = isSaved &&
        (label.contains('Level') ||
            label.contains('Floor') ||
            label.contains('Plan'));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 0.6,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isOrthographic ? Icons.grid_on_outlined : Icons.videocam_outlined,
            size: 11,
            color: isSaved
                ? const Color(0xFF81C784)
                : Colors.white.withValues(alpha: 0.9),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniViewCubeIndicator extends StatelessWidget {
  const _MiniViewCubeIndicator();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.48),
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 0.8,
        ),
      ),
      child: const Center(
        child: CustomPaint(
          size: Size(20, 20),
          painter: _MiniViewCubePainter(),
        ),
      ),
    );
  }
}

class _MiniViewCubePainter extends CustomPainter {
  const _MiniViewCubePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final r = size.width * 0.42;
    const cos30 = 0.86602540378;

    final topPt = Offset(center.dx, center.dy - r);
    final centerPt = center;
    final btmPt = Offset(center.dx, center.dy + r);

    final trPt = Offset(center.dx + r * cos30, center.dy - r * 0.5);
    final brPt = Offset(center.dx + r * cos30, center.dy + r * 0.5);
    final tlPt = Offset(center.dx - r * cos30, center.dy - r * 0.5);
    final blPt = Offset(center.dx - r * cos30, center.dy + r * 0.5);

    final edgePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    // Top face
    final topPath = Path()
      ..moveTo(topPt.dx, topPt.dy)
      ..lineTo(trPt.dx, trPt.dy)
      ..lineTo(centerPt.dx, centerPt.dy)
      ..lineTo(tlPt.dx, tlPt.dy)
      ..close();
    canvas.drawPath(
      topPath,
      Paint()..color = const Color(0xFF64B5F6).withValues(alpha: 0.85),
    );
    canvas.drawPath(topPath, edgePaint);

    // Front (left) face
    final frontPath = Path()
      ..moveTo(tlPt.dx, tlPt.dy)
      ..lineTo(centerPt.dx, centerPt.dy)
      ..lineTo(btmPt.dx, btmPt.dy)
      ..lineTo(blPt.dx, blPt.dy)
      ..close();
    canvas.drawPath(
      frontPath,
      Paint()..color = Colors.white.withValues(alpha: 0.90),
    );
    canvas.drawPath(frontPath, edgePaint);

    // Right face
    final rightPath = Path()
      ..moveTo(centerPt.dx, centerPt.dy)
      ..lineTo(trPt.dx, trPt.dy)
      ..lineTo(brPt.dx, brPt.dy)
      ..lineTo(btmPt.dx, btmPt.dy)
      ..close();
    canvas.drawPath(
      rightPath,
      Paint()..color = const Color(0xFFB0BEC5).withValues(alpha: 0.90),
    );
    canvas.drawPath(rightPath, edgePaint);
  }

  @override
  bool shouldRepaint(covariant _MiniViewCubePainter oldDelegate) => false;
}
