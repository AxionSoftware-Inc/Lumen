part of 'start_screen.dart';

class _HelpDocumentationDialog extends StatelessWidget {
  const _HelpDocumentationDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.menu_book_rounded, color: colors.primary),
          ArvelaSpacing.hGapSm,
          const Expanded(child: Text('Arvela BIM Documentation')),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _helpSection(
                title: '3D Viewport & Navigation',
                icon: Icons.threed_rotation_outlined,
                body:
                    '• 1-Finger / Left Click: Select elements or draw geometry.\n'
                    '• 2-Fingers / Right Click + Drag: Orbit and pan camera.\n'
                    '• Pinch / Scroll Wheel: Zoom in and out smoothly.\n'
                    '• ViewCube: Tap faces (Top, Front, Right) or corners to snap to standard views.',
                colors: colors,
                theme: theme,
              ),
              ArvelaSpacing.vGapMd,
              _helpSection(
                title: 'BIM Authoring Tools',
                icon: Icons.architecture_outlined,
                body:
                    '• Walls: Create exterior and interior partitions with real-time length snapping.\n'
                    '• Openings: Hosted doors and windows cut CSG voids automatically into walls.\n'
                    '• Multi-Level: Add and manage stories with independent floor plans.\n'
                    '• Families: Author custom parametric furniture and architectural components.',
                colors: colors,
                theme: theme,
              ),
              ArvelaSpacing.vGapMd,
              _helpSection(
                title: 'Projects & Auto-Recovery',
                icon: Icons.save_outlined,
                body:
                    '• Built-in Templates: Kickstart residential, tower, and campus projects.\n'
                    '• Autosave & Recovery: Work is continuously backed up locally.\n'
                    '• Formats: Native high-performance JSON format and open IFC support.',
                colors: colors,
                theme: theme,
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  static Widget _helpSection({
    required String title,
    required IconData icon,
    required String body,
    required ColorScheme colors,
    required ThemeData theme,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: ArvelaSpacing.paddingMd,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: ArvelaRadius.borderMd,
        border: Border.fromBorderSide(
          isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 18, color: colors.primary),
              ArvelaSpacing.hGapSm,
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          ArvelaSpacing.vGapXs,
          Text(
            body,
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.45,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _LicenseStatusDialog extends StatelessWidget {
  const _LicenseStatusDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.verified_outlined, color: colors.primary),
          ArvelaSpacing.hGapSm,
          const Text('License & Workspace'),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: ArvelaColors.successContainer.withValues(alpha: 0.35),
                borderRadius: ArvelaRadius.borderMd,
                border: Border.all(
                  color: ArvelaColors.success.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: ArvelaColors.success,
                  ),
                  ArvelaSpacing.hGapSm,
                  Text(
                    'Active License — Commercial Professional',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: ArvelaColors.onSuccessContainer,
                    ),
                  ),
                ],
              ),
            ),
            ArvelaSpacing.vGapBase,
            _infoRow(theme, 'Edition', 'Tecton Native BIM Client'),
            _infoRow(theme, 'Version', '${ArvelaBrand.releaseVersion} (Release)'),
            _infoRow(theme, 'Core Engine', 'Native C++ High-Performance CSG'),
            _infoRow(theme, 'Workspace', 'Offline-First Device Storage'),
            _infoRow(theme, 'Cloud Sync', 'Ready (Conflict-free synchronization)'),
          ],
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    );
  }

  static Widget _infoRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
          Text(
            value,
            style: ArvelaTypography.mono.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showGoogleDriveProjectsDialog(
  BuildContext context, {
  required void Function(String path, String name) onOpenFile,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _GoogleDriveProjectsDialog(onOpenFile: onOpenFile),
  );
}

class _GoogleDriveProjectsDialog extends StatefulWidget {
  const _GoogleDriveProjectsDialog({required this.onOpenFile});

  final void Function(String path, String name) onOpenFile;

  @override
  State<_GoogleDriveProjectsDialog> createState() =>
      _GoogleDriveProjectsDialogState();
}

class _GoogleDriveProjectsDialogState extends State<_GoogleDriveProjectsDialog> {
  bool _loading = true;
  bool _downloading = false;
  String? _error;
  List<GoogleDriveBimFile> _files = const <GoogleDriveBimFile>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await GoogleDriveService.instance.listProjects();
      if (!mounted) return;
      setState(() {
        _files = files;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _openDriveFile(GoogleDriveBimFile file) async {
    setState(() {
      _downloading = true;
      _error = null;
    });
    try {
      final bytes = await GoogleDriveService.instance.downloadProject(file.id);
      final localFile = File('${Directory.systemTemp.path}/${file.name}');
      await localFile.writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onOpenFile(localFile.path, file.name);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Yuklab olishda xato: $e';
        _downloading = false;
      });
    }
  }

  String _formatSize(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.add_to_drive_rounded, color: colors.primary),
          ArvelaSpacing.hGapSm,
          const Expanded(child: Text('Google Drive (Kanso BIM)')),
          IconButton(
            tooltip: 'Yangilash',
            onPressed: _loading || _downloading ? null : _load,
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        height: 300,
        child: _loading || _downloading
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const CircularProgressIndicator(),
                    ArvelaSpacing.vGapSm,
                    Text(
                      _downloading
                          ? 'Loyiha yuklab olinmoqda...'
                          : 'Google Drive papkasi tekshirilmoqda...',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              )
            : _error != null
                ? Center(
                    child: Text(
                      _error!,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: colors.error),
                      textAlign: TextAlign.center,
                    ),
                  )
                : _files.isEmpty
                    ? Center(
                        child: Text(
                          'Google Drive dagi "Kanso BIM" papkasida .tbe.bin fayllar topilmadi.\n'
                          'Revit plaginidan "Bulutga Yuklash" tugmasini bosing.',
                          style: theme.textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      )
                    : ListView.separated(
                        itemCount: _files.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final f = _files[index];
                          return ListTile(
                            leading: Icon(
                              Icons.view_in_ar_rounded,
                              color: colors.primary,
                            ),
                            title: Text(
                              f.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(_formatSize(f.sizeBytes)),
                            trailing: const Icon(Icons.download_rounded),
                            onTap: () => _openDriveFile(f),
                          );
                        },
                      ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed:
              _downloading ? null : () => Navigator.of(context).pop(),
          child: const Text('Yopish'),
        ),
      ],
    );
  }
}

class _UserProfileDialog extends StatelessWidget {
  const _UserProfileDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final auth = GoogleAuthService.instance;

    return ValueListenableBuilder<GoogleSignInAccount?>(
      valueListenable: auth.currentUser,
      builder: (context, user, _) {
        final photoUrl = user?.photoUrl;
        final initials = GoogleAuthService.initialsFor(user);
        final displayName = user == null
            ? 'Kanso Account'
            : (user.displayName?.trim().isNotEmpty ?? false)
                ? user.displayName!
                : 'Google User';
        final email = user?.email ?? 'Not signed in';

        return AlertDialog(
          title: Row(
            children: <Widget>[
              CircleAvatar(
                radius: 20,
                backgroundColor: colors.primaryContainer,
                backgroundImage: (photoUrl != null && photoUrl.isNotEmpty)
                    ? NetworkImage(photoUrl)
                    : null,
                child: (photoUrl == null || photoUrl.isEmpty)
                    ? Text(
                        initials,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colors.onPrimaryContainer,
                        ),
                      )
                    : null,
              ),
              ArvelaSpacing.hGapMd,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      displayName,
                      style: theme.textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      email,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 360,
            child: ValueListenableBuilder<bool>(
              valueListenable: auth.isBusy,
              builder: (context, busy, _) {
                return ValueListenableBuilder<String?>(
                  valueListenable: auth.lastError,
                  builder: (context, error, _) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Divider(height: 1),
                        ArvelaSpacing.vGapSm,
                        _LicenseStatusDialog._infoRow(
                          theme,
                          'Workspace',
                          ArvelaBrand.name,
                        ),
                        _LicenseStatusDialog._infoRow(
                          theme,
                          'Status',
                          user != null ? 'Signed in with Google' : 'Local Mode',
                        ),
                        if (user != null)
                          _LicenseStatusDialog._infoRow(
                            theme,
                            'Account ID',
                            user.id,
                          ),
                        if (error != null && error.isNotEmpty) ...<Widget>[
                          ArvelaSpacing.vGapSm,
                          Text(
                            error,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.error,
                            ),
                          ),
                        ],
                        ArvelaSpacing.vGapSm,
                        Container(
                          padding: ArvelaSpacing.paddingSm,
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHighest
                                .withValues(alpha: 0.5),
                            borderRadius: ArvelaRadius.borderMd,
                            border: Border.fromBorderSide(
                              isDark
                                  ? ArvelaBorders.sideDark
                                  : ArvelaBorders.sideLight,
                            ),
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                user != null
                                    ? Icons.verified_user_outlined
                                    : Icons.cloud_off_outlined,
                                size: 16,
                                color: colors.primary,
                              ),
                              ArvelaSpacing.hGapSm,
                              Expanded(
                                child: Text(
                                  user != null
                                      ? 'Google OAuth active for com.kanso.app'
                                      : 'Sign in with Google to sync your Kanso profile',
                                  style: theme.textTheme.labelSmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (busy) ...<Widget>[
                          ArvelaSpacing.vGapSm,
                          const LinearProgressIndicator(minHeight: 2),
                        ],
                      ],
                    );
                  },
                );
              },
            ),
          ),
          actions: <Widget>[
            ValueListenableBuilder<bool>(
              valueListenable: auth.isBusy,
              builder: (context, busy, _) {
                if (user == null) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      TextButton(
                        onPressed:
                            busy ? null : () => Navigator.of(context).pop(),
                        child: const Text('Close'),
                      ),
                      ArvelaSpacing.hGapXs,
                      FilledButton.icon(
                        onPressed: busy ? null : () => auth.signIn(),
                        icon: const Icon(Icons.login_rounded, size: 18),
                        label: const Text('Sign in with Google'),
                      ),
                    ],
                  );
                }
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => auth.signOut(),
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: const Text('Sign out'),
                    ),
                    ArvelaSpacing.hGapXs,
                    FilledButton(
                      onPressed:
                          busy ? null : () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }
}
