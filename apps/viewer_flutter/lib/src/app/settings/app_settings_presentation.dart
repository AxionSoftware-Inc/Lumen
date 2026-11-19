import 'package:flutter/material.dart';

import 'app_settings_model.dart';
import 'app_settings_store.dart';
import 'app_settings_theme.dart';

export 'app_settings_theme.dart';

part 'app_settings_sections.dart';

enum _SettingsCategory {
  general('Umumiy', 'General & Workspace', Icons.tune_outlined),
  units('O‘lchov birliklari', 'Units & Precision (Revit UN)', Icons.straighten_outlined),
  snaps('Chizish va Pritsepka', 'Drafting & Snaps (Revit SO)', Icons.gps_fixed_outlined),
  grid('Modul to‘ri', 'Reference Grid & Work Plane', Icons.grid_4x4_outlined),
  arch2d('2D Me‘moriy grafika', '2D Architectural Graphics', Icons.architecture_outlined),
  viewport3d('3D Kamera va Fazoviy', '3D Viewport & Navigation', Icons.view_in_ar_outlined),
  appearance('Tashqi ko‘rinish', 'Appearance & Themes', Icons.palette_outlined),
  performance('Unumdorlik va Batareya', 'Hardware, Render & FPS', Icons.speed_outlined),
  stylus('Planshet va Qalam', 'Tablet & Stylus / Pen', Icons.draw_outlined),
  bim('BIM & IFC standartlari', 'BIM & IFC Data Exchange', Icons.account_tree_outlined),
  about('Dastur haqida', 'About & System Diagnostics', Icons.info_outline);

  const _SettingsCategory(this.titleUz, this.subtitleEn, this.icon);

  final String titleUz;
  final String subtitleEn;
  final IconData icon;
}

class ViewerSettingsDialog extends StatefulWidget {
  const ViewerSettingsDialog({
    super.key,
    required this.appTheme,
    required this.viewportTheme,
    required this.largeTouchTargets,
    required this.highContrast,
    required this.textScale,
    required this.onAppThemeChanged,
    required this.onViewportThemeChanged,
    required this.onLargeTouchTargetsChanged,
    required this.onHighContrastChanged,
    required this.onTextScaleChanged,
    this.settings,
    this.onSettingsChanged,
  });

  final AppThemeMode appTheme;
  final AppViewportTheme viewportTheme;
  final bool largeTouchTargets;
  final bool highContrast;
  final double textScale;
  final ValueChanged<AppThemeMode> onAppThemeChanged;
  final ValueChanged<AppViewportTheme> onViewportThemeChanged;
  final ValueChanged<bool> onLargeTouchTargetsChanged;
  final ValueChanged<bool> onHighContrastChanged;
  final ValueChanged<double> onTextScaleChanged;
  final ViewerAppSettings? settings;
  final ValueChanged<ViewerAppSettings>? onSettingsChanged;

  @override
  State<ViewerSettingsDialog> createState() => _ViewerSettingsDialogState();
}

class _ViewerSettingsDialogState extends State<ViewerSettingsDialog> {
  _SettingsCategory _selectedCategory = _SettingsCategory.general;
  String _searchFilter = '';
  late ViewerAppSettings _current;

  @override
  void initState() {
    super.initState();
    _current = widget.settings ??
        ViewerAppSettings(
          appTheme: widget.appTheme,
          viewportTheme: widget.viewportTheme,
          onboardingComplete: true,
          largeTouchTargets: widget.largeTouchTargets,
          highContrast: widget.highContrast,
          textScale: widget.textScale,
        );
  }

  void _applyChange(ViewerAppSettings next) {
    setState(() => _current = next);
    if (next.appTheme != widget.appTheme) {
      widget.onAppThemeChanged(next.appTheme);
    }
    if (next.viewportTheme != widget.viewportTheme) {
      widget.onViewportThemeChanged(next.viewportTheme);
    }
    if (next.largeTouchTargets != widget.largeTouchTargets) {
      widget.onLargeTouchTargetsChanged(next.largeTouchTargets);
    }
    if (next.highContrast != widget.highContrast) {
      widget.onHighContrastChanged(next.highContrast);
    }
    if (next.textScale != widget.textScale) {
      widget.onTextScaleChanged(next.textScale);
    }
    widget.onSettingsChanged?.call(next);
    ViewerAppSettingsStore.save(next);
  }

  void _resetToDefaults() {
    final def = const ViewerAppSettings.defaults().copyWith(
      onboardingComplete: _current.onboardingComplete,
    );
    _applyChange(def);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Barcha sozlamalar standart holatga qaytarildi.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: theme.scaffoldBackgroundColor,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 960,
          maxHeight: 660,
          minWidth: 780,
          minHeight: 520,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Column(
            children: [
              // Dialog Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                decoration: BoxDecoration(
                  color: isDark ? colorScheme.surfaceContainer : Colors.white,
                  border: Border(
                    bottom: BorderSide(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.tune, color: colorScheme.primary, size: 22),
                    ),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sozlamalar tizimi (Preferences)',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Arvela BIM Professional • Loyiha va Dastur parametrlari',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Yopish (Close)',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),

              // Main Body: Split View (Sidebar + Content Pane)
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Left Navigation Rail / Categories
                    Container(
                      width: 250,
                      decoration: BoxDecoration(
                        color: isDark
                            ? colorScheme.surfaceContainerLow
                            : const Color(0xFFF7F9F8),
                        border: Border(
                          right: BorderSide(
                            color: colorScheme.outlineVariant.withValues(alpha: 0.4),
                          ),
                        ),
                      ),
                      child: Column(
                        children: [
                          // Search Box
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                            child: TextField(
                              decoration: InputDecoration(
                                hintText: 'Qidirish...',
                                prefixIcon: const Icon(Icons.search, size: 20),
                                isDense: true,
                                filled: true,
                                fillColor: isDark ? colorScheme.surface : Colors.white,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(
                                    color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(
                                    color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                                  ),
                                ),
                              ),
                              onChanged: (val) => setState(() => _searchFilter = val.trim().toLowerCase()),
                            ),
                          ),
                          // Categories List
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              children: [
                                for (final cat in _SettingsCategory.values)
                                  if (_searchFilter.isEmpty ||
                                      cat.titleUz.toLowerCase().contains(_searchFilter) ||
                                      cat.subtitleEn.toLowerCase().contains(_searchFilter))
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 2),
                                      child: ListTile(
                                        dense: true,
                                        visualDensity: VisualDensity.compact,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        selected: _selectedCategory == cat,
                                        selectedTileColor: colorScheme.primary.withValues(alpha: 0.14),
                                        selectedColor: colorScheme.primary,
                                        leading: Icon(
                                          cat.icon,
                                          size: 20,
                                          color: _selectedCategory == cat
                                              ? colorScheme.primary
                                              : colorScheme.onSurfaceVariant,
                                        ),
                                        title: Text(
                                          cat.titleUz,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: _selectedCategory == cat
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                        ),
                                        subtitle: Text(
                                          cat.subtitleEn,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
                                          ),
                                        ),
                                        onTap: () => setState(() => _selectedCategory = cat),
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Right Content Area
                    Expanded(
                      child: Container(
                        color: theme.scaffoldBackgroundColor,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(28, 20, 28, 24),
                          child: _buildCategoryContent(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Dialog Footer Action Bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                decoration: BoxDecoration(
                  color: isDark ? colorScheme.surfaceContainer : Colors.white,
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.restore_outlined, size: 18),
                      label: const Text('Standartga qaytarish (Reset All)'),
                      style: TextButton.styleFrom(
                        foregroundColor: colorScheme.error,
                      ),
                      onPressed: _resetToDefaults,
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text('Tayyor (Saqlash)'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryContent(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return switch (_selectedCategory) {
      _SettingsCategory.general => _buildGeneralSection(theme, colorScheme),
      _SettingsCategory.units => _buildUnitsSection(theme, colorScheme),
      _SettingsCategory.snaps => _buildSnapsSection(theme, colorScheme),
      _SettingsCategory.grid => _buildGridSection(theme, colorScheme),
      _SettingsCategory.arch2d => _buildArch2dSection(theme, colorScheme),
      _SettingsCategory.viewport3d => _buildViewport3dSection(theme, colorScheme),
      _SettingsCategory.appearance => _buildAppearanceSection(theme, colorScheme),
      _SettingsCategory.performance => _buildPerformanceSection(theme, colorScheme),
      _SettingsCategory.stylus => _buildStylusSection(theme, colorScheme),
      _SettingsCategory.bim => _buildBimSection(theme, colorScheme),
      _SettingsCategory.about => _buildAboutSection(theme, colorScheme),
    };
  }

  // 1. Umumiy (General & Workspace)
  // Helper UI Builders
  Widget _sectionHeader(String title, String subtitle) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardContainer(List<Widget> children) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surfaceContainerLow : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _dropdownTile<T>({
    required String title,
    String? subtitle,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 11.5,
            ),
          ),
        ],
        const SizedBox(height: 8),
        DropdownButtonFormField<T>(
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          items: items,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _textEditTile({
    required String title,
    required String initialValue,
    required ValueChanged<String> onSubmitted,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        TextFormField(
          initialValue: initialValue,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onChanged: onSubmitted,
        ),
      ],
    );
  }
}
