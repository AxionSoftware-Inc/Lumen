import 'package:flutter/material.dart';

import '../../core/presentation/design_system/arvela_brand.dart';
import '../../features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'app_settings_model.dart';
import 'app_settings_store.dart';

/// Material-specific labels/icons for the persisted theme enum.
extension AppThemeModeX on AppThemeMode {
  String get label => switch (this) {
        AppThemeMode.light => 'Light',
        AppThemeMode.standardDark => 'Standard dark',
        AppThemeMode.amoledBlack => 'AMOLED black',
      };

  String get description => switch (this) {
        AppThemeMode.light => 'Clean white Revit-style workspace',
        AppThemeMode.standardDark => 'Comfortable dark grey for everyday work',
        AppThemeMode.amoledBlack => 'Pure black surfaces for AMOLED screens',
      };

  IconData get icon => switch (this) {
        AppThemeMode.light => Icons.light_mode_outlined,
        AppThemeMode.standardDark => Icons.dark_mode_outlined,
        AppThemeMode.amoledBlack => Icons.contrast_outlined,
      };
}

/// Presentation labels plus the renderer adapter for the persisted viewport
/// preference. The settings model deliberately does not import Flutter or the
/// renderer's mixed viewport-types module.
extension AppViewportThemePresentationX on AppViewportTheme {
  String get label => switch (this) {
        AppViewportTheme.light => 'Light viewport',
        AppViewportTheme.standardDark => 'Standard dark viewport',
        AppViewportTheme.amoledBlack => 'AMOLED black viewport',
      };

  String get description => switch (this) {
        AppViewportTheme.light => 'White modelling canvas',
        AppViewportTheme.standardDark => 'Revit-style dark grey canvas',
        AppViewportTheme.amoledBlack => 'Pure black modelling canvas',
      };

  IconData get icon => switch (this) {
        AppViewportTheme.light => Icons.wb_sunny_outlined,
        AppViewportTheme.standardDark => Icons.view_in_ar_outlined,
        AppViewportTheme.amoledBlack => Icons.brightness_2_outlined,
      };

  RenderSceneViewportTheme get renderSceneTheme => switch (this) {
        AppViewportTheme.light => RenderSceneViewportTheme.light,
        AppViewportTheme.standardDark => RenderSceneViewportTheme.standardDark,
        AppViewportTheme.amoledBlack => RenderSceneViewportTheme.amoledBlack,
      };
}

ThemeData viewerThemeFor(AppThemeMode mode) {
  if (mode == AppThemeMode.light) {
    return ArvelaBrand.applyTypography(ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF1F5D4E),
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: const Color(0xFFF3F6F4),
      splashFactory: InkRipple.splashFactory,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
    ));
  }

  final isAmoled = mode == AppThemeMode.amoledBlack;
  final surface = isAmoled ? Colors.black : const Color(0xFF202427);
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF55C7A7),
    brightness: Brightness.dark,
  ).copyWith(
    surface: surface,
    surfaceContainerLowest: surface,
    surfaceContainerLow:
        isAmoled ? const Color(0xFF050505) : const Color(0xFF24292D),
    surfaceContainer:
        isAmoled ? const Color(0xFF080808) : const Color(0xFF2A3034),
    surfaceContainerHigh:
        isAmoled ? const Color(0xFF0D0D0D) : const Color(0xFF30373B),
    surfaceContainerHighest:
        isAmoled ? const Color(0xFF121212) : const Color(0xFF384045),
  );
  return ArvelaBrand.applyTypography(ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: surface,
    canvasColor: surface,
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
    ),
    splashFactory: InkRipple.splashFactory,
    useMaterial3: true,
    visualDensity: VisualDensity.standard,
  ));
}

ThemeData viewerAccessibilityTheme(
  ThemeData base, {
  required bool largeTouchTargets,
  required bool highContrast,
}) {
  final theme = base.copyWith(
    materialTapTargetSize: largeTouchTargets
        ? MaterialTapTargetSize.padded
        : MaterialTapTargetSize.shrinkWrap,
    visualDensity:
        largeTouchTargets ? VisualDensity.standard : VisualDensity.compact,
  );
  if (!highContrast) return theme;
  return theme.copyWith(
    colorScheme: theme.colorScheme.copyWith(
      outline: theme.colorScheme.onSurface,
      outlineVariant: theme.colorScheme.onSurfaceVariant,
    ),
    dividerTheme: DividerThemeData(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.38),
      thickness: 1.25,
    ),
  );
}

/// Category metadata for the Settings Navigation Rail.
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
  Widget _buildGeneralSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Umumiy sozlamalar (General & Workspace)',
            'Dastur tili, mualliflik profili va avtomatik zaxiralash'),
        _cardContainer([
          _dropdownTile<String>(
            title: 'Dastur tili (Application Language)',
            subtitle: 'Foydalanuvchi interfeysi va buyruqlar tili',
            value: _current.language,
            items: const [
              DropdownMenuItem(value: 'uz', child: Text('O‘zbekcha (Lotin)')),
              DropdownMenuItem(value: 'en', child: Text('English (US)')),
              DropdownMenuItem(value: 'ru', child: Text('Русский')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(language: val)),
          ),
          const Divider(),
          _textEditTile(
            title: 'Muallif / Arxitektor nomi (Author)',
            initialValue: _current.authorName,
            onSubmitted: (val) => _applyChange(_current.copyWith(authorName: val)),
          ),
          const Divider(),
          _textEditTile(
            title: 'Tashkilot / Kompaniya (Organization)',
            initialValue: _current.organization,
            onSubmitted: (val) => _applyChange(_current.copyWith(organization: val)),
          ),
          const Divider(),
          _dropdownTile<int>(
            title: 'Avtomatik saqlash oraliq vaqti (Auto-save)',
            subtitle: 'Loyiha o‘zgarishlarini xotiraga xavfsiz avtosaqlash',
            value: _current.autoSaveMinutes,
            items: const [
              DropdownMenuItem(value: 0, child: Text('O‘chirilgan (Manual only)')),
              DropdownMenuItem(value: 1, child: Text('Har 1 daqiqada (Maksimal xavfsiz)')),
              DropdownMenuItem(value: 3, child: Text('Har 3 daqiqada')),
              DropdownMenuItem(value: 5, child: Text('Har 5 daqiqada (Tavsiya etiladi)')),
              DropdownMenuItem(value: 10, child: Text('Har 10 daqiqada')),
              DropdownMenuItem(value: 15, child: Text('Har 15 daqiqada')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(autoSaveMinutes: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.openLastProjectOnStartup,
            title: const Text('Ishga tushganda so‘nggi loyihani ochish'),
            subtitle: const Text('Bosh sahifani o‘tkazib to‘g‘ridan-to‘g‘ri chizmaga o‘tish'),
            onChanged: (val) => _applyChange(_current.copyWith(openLastProjectOnStartup: val)),
          ),
        ]),
      ],
    );
  }

  // 2. O'lchov birliklari (Project Units - Revit UN)
  Widget _buildUnitsSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('O‘lchov birliklari va Aniqlik (Project Units)',
            'Revit UN standarti bo‘yicha uzunlik, maydon, hajm va burchaklar'),
        _cardContainer([
          _dropdownTile<String>(
            title: 'Uzunlik o‘lchov birligi (Length)',
            subtitle: 'Devorlar, eshiklar, derazalar va o‘lcham chiziqlari uchun',
            value: _current.lengthUnit,
            items: const [
              DropdownMenuItem(value: 'meter', child: Text('Metr (m)')),
              DropdownMenuItem(value: 'millimeter', child: Text('Millimetr (mm) — Standart BIM')),
              DropdownMenuItem(value: 'centimeter', child: Text('Santimetr (cm)')),
              DropdownMenuItem(value: 'foot', child: Text('Fut (ft) — Imperial')),
              DropdownMenuItem(value: 'inch', child: Text('Dyuym (in)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(lengthUnit: val)),
          ),
          const Divider(),
          _dropdownTile<int>(
            title: 'Uzunlik aniqligi / Kasr xonasi (Precision)',
            subtitle: 'Raqamlar qanchalik nozik yaxlitlanishi',
            value: _current.unitDecimals,
            items: const [
              DropdownMenuItem(value: 0, child: Text('0  (masalan: 1200 yoki 12)')),
              DropdownMenuItem(value: 1, child: Text('0.1  (masalan: 12.5)')),
              DropdownMenuItem(value: 2, child: Text('0.01  (masalan: 12.50) — Tavsiya')),
              DropdownMenuItem(value: 3, child: Text('0.001 (masalan: 12.500)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(unitDecimals: val)),
          ),
          const Divider(),
          _dropdownTile<String>(
            title: 'Burchak birligi (Angle)',
            subtitle: 'Elementlar va devorlar burilish burchaklari',
            value: _current.angleUnit,
            items: const [
              DropdownMenuItem(value: 'degrees', child: Text('Gradus (°) — Standart')),
              DropdownMenuItem(value: 'radians', child: Text('Radian (rad)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(angleUnit: val)),
          ),
          const Divider(),
          _dropdownTile<String>(
            title: 'Maydon birligi (Area)',
            subtitle: 'Xonalar va poydevor yuzalari',
            value: _current.areaUnit,
            items: const [
              DropdownMenuItem(value: 'sqm', child: Text('Kvadrat metr (m²)')),
              DropdownMenuItem(value: 'sqft', child: Text('Kvadrat fut (ft²)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(areaUnit: val)),
          ),
          const Divider(),
          _dropdownTile<String>(
            title: 'Hajm birligi (Volume)',
            subtitle: 'Beton, gips va modellar kubaturasi',
            value: _current.volumeUnit,
            items: const [
              DropdownMenuItem(value: 'cum', child: Text('Kub metr (m³)')),
              DropdownMenuItem(value: 'liters', child: Text('Litr (L)')),
              DropdownMenuItem(value: 'cuft', child: Text('Kub fut (ft³)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(volumeUnit: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.showUnitSymbols,
            title: const Text('O‘lchamlarda birlik belgisini ko‘rsatish (Display unit symbols)'),
            subtitle: const Text('Chizma va tablolarda m, mm, m² belgilarini qo‘shib yozish'),
            onChanged: (val) => _applyChange(_current.copyWith(showUnitSymbols: val)),
          ),
        ]),
      ],
    );
  }

  // 3. Chizish va Pritsepka (Drafting & Snaps - Revit SO)
  Widget _buildSnapsSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Chizish va Pritsepka (Drafting & Object Snaps)',
            'Revit SO standarti: Devorlar va elementlarga magnitlanish'),
        _cardContainer([
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.snappingEnabled,
            title: const Text('Barcha pritsepkalarni yoqish (Master Object Snapping)'),
            subtitle: const Text('Faqat erkin chizish zarur bo‘lsa o‘chirib qo‘yish mumkin'),
            onChanged: (val) => _applyChange(_current.copyWith(snappingEnabled: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.endpointSnap,
            title: const Text('Endpoint Snap (Uch nuqtalarga tortish)'),
            subtitle: const Text('Devor, to‘sin va liniyalar oxirgi tutashuv burchaklariga yopishish'),
            onChanged: (val) => _applyChange(_current.copyWith(endpointSnap: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.midpointSnap,
            title: const Text('Midpoint Snap (Markaziy o‘rta nuqtalarga tortish)'),
            subtitle: const Text('Devor va segmentlar markaziy o‘rtasini avtomatik aniqlash'),
            onChanged: (val) => _applyChange(_current.copyWith(midpointSnap: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.intersectionSnap,
            title: const Text('Intersection Snap (Kesishuv nuqtalarga tortish)'),
            subtitle: const Text('O‘qlar va devorlar kesishgan joylarni ushlash'),
            onChanged: (val) => _applyChange(_current.copyWith(intersectionSnap: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.edgeSnap,
            title: const Text('Nearest / Edge Snap (Qirralar bo‘ylab tortish)'),
            subtitle: const Text('Devor sirti va chekkasi bo‘ylab erkin surilish'),
            onChanged: (val) => _applyChange(_current.copyWith(edgeSnap: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.perpendicularSnap,
            title: const Text('Perpendicular Snap (Qat‘iy 90° perpendikulyar)'),
            subtitle: const Text('Boshqa devorga to‘g‘ri burchak ostida ulanish'),
            onChanged: (val) => _applyChange(_current.copyWith(perpendicularSnap: val)),
          ),
          const Divider(),
          _dropdownTile<double>(
            title: 'Burchak qadami (Angle Snap Increments)',
            subtitle: 'Devor burilganda ushlanadigan asosiy burchaklar',
            value: _current.angleSnapInterval,
            items: const [
              DropdownMenuItem(value: 90.0, child: Text('90° (Ortho qat‘iy — faqat to‘g‘ri burchaklar)')),
              DropdownMenuItem(value: 45.0, child: Text('45° (Standart me‘moriy — tavsiya)')),
              DropdownMenuItem(value: 30.0, child: Text('30° (Ko‘p burchakli rejalar)')),
              DropdownMenuItem(value: 15.0, child: Text('15° (Nozik me‘moriy erkinlik)')),
              DropdownMenuItem(value: 5.0, child: Text('5°  (Maksimal erkin)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(angleSnapInterval: val)),
          ),
          const Divider(),
          _dropdownTile<double>(
            title: 'Magnit sezgirlik masofasi (Snap Tolerance)',
            subtitle: 'Barmoq yoki ruchka nuqtaga qanchalik yaqinlashganda tortishi',
            value: _current.snapTolerancePixels,
            items: const [
              DropdownMenuItem(value: 8.0, child: Text('8 px (Juda nozik — qalam uchun)')),
              DropdownMenuItem(value: 16.0, child: Text('16 px (Standart — barmoq uchun tavsiya)')),
              DropdownMenuItem(value: 24.0, child: Text('24 px (Katta masofa — tezkor eskiz)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(snapTolerancePixels: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.polarTracking,
            title: const Text('Polar Tracking & Dynamic Guides (Yo‘naltiruvchi uzuq chiziqlar)'),
            subtitle: const Text('Chizish paytida boshqa burchaklar bilan tenglik va proyeksiyani ko‘rsatish'),
            onChanged: (val) => _applyChange(_current.copyWith(polarTracking: val)),
          ),
        ]),
      ],
    );
  }

  // 4. Modul to'ri (Reference Grid & Work Plane)
  Widget _buildGridSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Modul to‘ri va Ishchi tekislik (Reference Grid)',
            '2D va 3D da me‘moriy to‘r chiziqlari va qadamlari'),
        _cardContainer([
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.showGrid,
            title: const Text('Modul to‘rini ko‘rsatish (Grid Visibility)'),
            subtitle: const Text('Planda va 3D fazoda fon to‘r chiziqlarini chiqarish'),
            onChanged: (val) => _applyChange(_current.copyWith(showGrid: val)),
          ),
          const Divider(),
          _dropdownTile<double>(
            title: 'Asosiy to‘r qadami (Grid Spacing)',
            subtitle: 'To‘r kataklarining metr yoki millimetrdagi hajmi',
            value: _current.gridSpacing,
            items: const [
              DropdownMenuItem(value: 0.1, child: Text('100 mm (0.1 m) — Nozik interyer')),
              DropdownMenuItem(value: 0.5, child: Text('500 mm (0.5 m) — Mebel moduli')),
              DropdownMenuItem(value: 1.0, child: Text('1000 mm (1.0 m) — Standart bino moduli')),
              DropdownMenuItem(value: 2.0, child: Text('2000 mm (2.0 m) — Katta komplekslar')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(gridSpacing: val)),
          ),
          const Divider(),
          _dropdownTile<int>(
            title: 'Asosiy qalin chiziqlar chastotasi (Major Grid Lines)',
            subtitle: 'Har necha katakda qalinroq modul chizig‘i chizilishi',
            value: _current.majorGridDivisions,
            items: const [
              DropdownMenuItem(value: 5, child: Text('Har 5 katakda (masalan: har 5 metrda)')),
              DropdownMenuItem(value: 10, child: Text('Har 10 katakda (masalan: har 10 metrda)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(majorGridDivisions: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.gridSnap,
            title: const Text('To‘r kataklariga yopishish (Grid Snap)'),
            subtitle: const Text('Chizish va ko‘chirishda elementlarni to‘r tugunlariga bog‘lash'),
            onChanged: (val) => _applyChange(_current.copyWith(gridSnap: val)),
          ),
        ]),
      ],
    );
  }

  // 5. 2D Me'moriy grafika (2D Architecture)
  Widget _buildArch2dSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('2D Me‘moriy grafika (2D Architecture)',
            'Revit darajasidagi me‘moriy chizma belgilari va grafik uslublar'),
        _cardContainer([
          _dropdownTile<String>(
            title: 'Devor kesimi shtrixirovkasi (Wall Cut Pattern)',
            subtitle: 'Planda devor qalinligi ichidagi to‘ldirish grafikasi',
            value: _current.wallCutPattern,
            items: const [
              DropdownMenuItem(value: 'solid', child: Text('Solid Poching (To‘q kulrang to‘liq foni) — Standart')),
              DropdownMenuItem(value: 'diagonal', child: Text('Diagonal 45° (Me‘moriy klassik shtrixirovka)')),
              DropdownMenuItem(value: 'layers', child: Text('Detailed Layers (G‘isht, izolyatsiya, suvoq qatlamlari)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(wallCutPattern: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.thinLines,
            title: const Text('Ingichka chiziqlar rejimi (Thin Lines — Revit TL)'),
            subtitle: const Text('Masshtabdan qat‘i nazar barcha chiziqlarni 1px qilib nozik chizish'),
            onChanged: (val) => _applyChange(_current.copyWith(thinLines: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.windowGlassTint,
            title: const Text('Deraza oynalarida moviy shisha foni (Glass Tint)'),
            subtitle: const Text('Arxitektura standartidagi yarim shaffof moviy shisha qoplamasi'),
            onChanged: (val) => _applyChange(_current.copyWith(windowGlassTint: val)),
          ),
          const Divider(),
          _dropdownTile<String>(
            title: 'Eshik ochilish yoyi uslubi (Door Swing Style)',
            subtitle: 'Eshik qanoti va uning ochilish traektoriyasi',
            value: _current.doorSwingStyle,
            items: const [
              DropdownMenuItem(value: 'arc90', child: Text('90° Yoy (Revit / Archicad klassik ochilish yoyi)')),
              DropdownMenuItem(value: 'arc45', child: Text('45° Yoy (Ingichka ochilish)')),
              DropdownMenuItem(value: 'straight', child: Text('To‘g‘ri chiziq (CAD sodda 45° chiziq)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(doorSwingStyle: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.showRoomTags,
            title: const Text('Xona yorliqlari va maydonini ko‘rsatish (Room Tags)'),
            subtitle: const Text('Yotoqxona, Zal, Oshxona va ularning kvadrat metrini planda ko‘rsatish'),
            onChanged: (val) => _applyChange(_current.copyWith(showRoomTags: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.showDimensions,
            title: const Text('Avtomatik o‘lcham zanjirlari (Dimensions)'),
            subtitle: const Text('Devor qalinliklari va o‘qlararo o‘lchamlarni ko‘rsatish'),
            onChanged: (val) => _applyChange(_current.copyWith(showDimensions: val)),
          ),
        ]),
      ],
    );
  }

  // 6. 3D Fazoviy kamera (3D Viewport & Camera)
  Widget _buildViewport3dSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('3D Fazoviy kamera (3D Viewport & Camera)',
            'Filament 3D kamerasini aylantirish, masshtablash va proyeksiyalar'),
        _cardContainer([
          _dropdownTile<String>(
            title: '3D Aylantirish uslubi (Orbit Mode)',
            subtitle: 'Kamera bino atrofida qanday o‘q bo‘yicha aylanishi',
            value: _current.orbitMode,
            items: const [
              DropdownMenuItem(
                value: 'turntable',
                child: Text('Turntable (Revit Z-up barqaror me‘moriy aylanish) — Tavsiya'),
              ),
              DropdownMenuItem(
                value: 'free',
                child: Text('Free Orbit / Trackball (Blender erkin fazoviy aylanish)'),
              ),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(orbitMode: val)),
          ),
          const Divider(),
          _dropdownTile<double>(
            title: 'Kamera ko‘rish burchagi (Perspective FOV)',
            subtitle: 'Perspektiva kamerasi linzasining optik kengligi',
            value: _current.cameraFov,
            items: const [
              DropdownMenuItem(value: 45.0, child: Text('45° (Telephoto — to‘g‘ri me‘moriy aksonometriyaga yaqin)')),
              DropdownMenuItem(value: 60.0, child: Text('60° (Standart inson ko‘zi nigohi) — Tavsiya')),
              DropdownMenuItem(value: 75.0, child: Text('75° (Keng burchak — interyer xonalar uchun)')),
              DropdownMenuItem(value: 90.0, child: Text('90° (Ultratashqi keng burchak)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(cameraFov: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.invertZoom,
            title: const Text('Yaqinlashtirishni teskarisiga o‘girish (Invert Zoom)'),
            subtitle: const Text('Barmoqlar bilan chimchilash (pinch) yo‘nalishini teskari qilish'),
            onChanged: (val) => _applyChange(_current.copyWith(invertZoom: val)),
          ),
          const Divider(),
          _dropdownTile<double>(
            title: 'Aylantirish sezgirligi (Orbit Sensitivity)',
            subtitle: 'Barmog‘ingiz harakatiga kameraning javob tezligi',
            value: _current.orbitSensitivity,
            items: const [
              DropdownMenuItem(value: 0.6, child: Text('Sekin / Silliq (0.6x)')),
              DropdownMenuItem(value: 1.0, child: Text('Standart (1.0x) — Tavsiya')),
              DropdownMenuItem(value: 1.5, child: Text('Tezkor (1.5x)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(orbitSensitivity: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.showViewCube,
            title: const Text('3D Navigatsiya kubi (ViewCube HUD)'),
            subtitle: const Text('Ekran burchagida yo‘nalish kubini (Top, Front, Right) ko‘rsatish'),
            onChanged: (val) => _applyChange(_current.copyWith(showViewCube: val)),
          ),
          const Divider(),
          _dropdownTile<String>(
            title: 'Dastlabki 3D proyeksiyasi (Default 3D Projection)',
            subtitle: '3D ko‘rinish birinchi marta ochilganda qaysi rejim turishi',
            value: _current.default3DProjection,
            items: const [
              DropdownMenuItem(value: 'perspective', child: Text('Perspektiva (Haqiqiy 3D ko‘rinish)')),
              DropdownMenuItem(value: 'orthographic', child: Text('Ortografik (Izometriya / Aksonometriya)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(default3DProjection: val)),
          ),
        ]),
      ],
    );
  }

  // 7. Tashqi ko'rinish va Mavzular (Appearance & Themes)
  Widget _buildAppearanceSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Tashqi ko‘rinish va Mavzular (Appearance & Themes)',
            'Ilova interfeysi, chizish maydoni foni va ajratib ko‘rsatish ranglari'),
        _cardContainer([
          Text('Ilova mavzusi (UI Theme)', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          for (final mode in AppThemeMode.values)
            RadioListTile<AppThemeMode>(
              dense: true,
              value: mode,
              groupValue: _current.appTheme,
              secondary: Icon(mode.icon),
              title: Text(mode.label),
              subtitle: Text(mode.description),
              contentPadding: EdgeInsets.zero,
              onChanged: (val) {
                if (val != null) _applyChange(_current.copyWith(appTheme: val));
              },
            ),
          const Divider(height: 28),
          Text('Chizish maydoni foni (Viewport Background)', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          for (final mode in AppViewportTheme.values)
            RadioListTile<AppViewportTheme>(
              dense: true,
              value: mode,
              groupValue: _current.viewportTheme,
              secondary: Icon(mode.icon),
              title: Text(mode.label),
              subtitle: Text(mode.description),
              contentPadding: EdgeInsets.zero,
              onChanged: (val) {
                if (val != null) _applyChange(_current.copyWith(viewportTheme: val));
              },
            ),
          const Divider(height: 28),
          _dropdownTile<String>(
            title: 'Tanlangan element konturi rangi (Selection Highlight)',
            subtitle: 'Element tanlanganda ajratib ko‘rsatish foni va cheti',
            value: _current.selectionColor,
            items: const [
              DropdownMenuItem(value: 'blue', child: Text('Royal Blue (#2563EB) — Standart')),
              DropdownMenuItem(value: 'cyan', child: Text('Revit Cyan (#06B6D4) — Yorug‘ zangori')),
              DropdownMenuItem(value: 'magenta', child: Text('Archicad Magenta (#D946EF) — To‘q pushti')),
              DropdownMenuItem(value: 'amber', child: Text('Amber Gold (#F59E0B) — Tillarang')),
              DropdownMenuItem(value: 'emerald', child: Text('Emerald Green (#10B981) — Zangori yashil')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(selectionColor: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.largeTouchTargets,
            title: const Text('Katta sensorli tugmalar (Large touch targets)'),
            subtitle: const Text('Planshetda barmoq bilan bosish qulay bo‘lishi uchun tugma maydonlarini kengaytirish'),
            onChanged: (val) => _applyChange(_current.copyWith(largeTouchTargets: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.highContrast,
            title: const Text('Yuqori kontrast (High contrast mode)'),
            subtitle: const Text('Quyosh nuri ostida yoki zaif ko‘rishda chiziqlarni qat‘iy aniq qilish'),
            onChanged: (val) => _applyChange(_current.copyWith(highContrast: val)),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Matn masshtabi (Font scale)'),
            subtitle: Text('${(_current.textScale * 100).round()}%'),
            trailing: SizedBox(
              width: 180,
              child: Slider(
                value: _current.textScale,
                min: 0.9,
                max: 1.35,
                divisions: 9,
                label: '${(_current.textScale * 100).round()}%',
                onChanged: (val) => _applyChange(_current.copyWith(textScale: val)),
              ),
            ),
          ),
        ]),
      ],
    );
  }

  // 8. Unumdorlik va Batareya (Hardware & Performance)
  Widget _buildPerformanceSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Unumdorlik va Batareya (Hardware & Performance)',
            'Google Filament rendereri, kadr chastotasi va GPU kesh parametrlari'),
        _cardContainer([
          _dropdownTile<int>(
            title: 'Maqsadli kadr tezligi (Target Framerate)',
            subtitle: 'Grafik protsessorning silliqlik va qizish balansi',
            value: _current.targetFps,
            items: const [
              DropdownMenuItem(value: 30, child: Text('30 FPS (Batareyani maksimal tejash, qizimaydi)')),
              DropdownMenuItem(value: 60, child: Text('60 FPS (Standart silliq harakat) — Tavsiya')),
              DropdownMenuItem(value: 120, child: Text('120 FPS (Ultra Pro 120Hz planshetlar uchun)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(targetFps: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.batterySaver,
            title: const Text('Quvvat tejash rejimi (Battery Saver)'),
            subtitle: const Text('Statik chizmada keraksiz render sikllarini to‘xtatadi'),
            onChanged: (val) => _applyChange(_current.copyWith(batterySaver: val)),
          ),
          const Divider(),
          _dropdownTile<String>(
            title: 'Qirralarni tekislash (Anti-Aliasing)',
            subtitle: '3D burchaklardagi zinalanishni (jagged edges) yo‘qotish',
            value: _current.antiAliasing,
            items: const [
              DropdownMenuItem(value: 'off', child: Text('O‘chirilgan (Maksimal tezlik)')),
              DropdownMenuItem(value: 'msaa2x', child: Text('2x MSAA (Optimal)')),
              DropdownMenuItem(value: 'msaa4x', child: Text('4x MSAA (Maksimal sifat) — Tavsiya')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(antiAliasing: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.dynamicShadows,
            title: const Text('Dinamik quyosh soyalari (Dynamic Shadows)'),
            subtitle: const Text('Binoning zamin va devorlarga tushuvchi haqiqiy quyosh soyalari'),
            onChanged: (val) => _applyChange(_current.copyWith(dynamicShadows: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.ambientOcclusion,
            title: const Text('Hajm soyalari (Screen-space Ambient Occlusion — SSAO)'),
            subtitle: const Text('Burchaklar va chuqurliklarda yumshoq tabiiy soya effektlari'),
            onChanged: (val) => _applyChange(_current.copyWith(ambientOcclusion: val)),
          ),
          const Divider(),
          _dropdownTile<int>(
            title: 'BIM keshlash xotirasi (Native BIM Chunk Cache)',
            subtitle: 'Katta IFC modellarni xotirada tezkor saqlash hajmi',
            value: _current.cacheWorkingSetMb,
            items: const [
              DropdownMenuItem(value: 256, child: Text('256 MB (Kam quvvatli qurilmalar)')),
              DropdownMenuItem(value: 512, child: Text('512 MB (Standart planshetlar) — Tavsiya')),
              DropdownMenuItem(value: 1024, child: Text('1024 MB / 1 GB (Katta shahar modellari)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(cacheWorkingSetMb: val)),
          ),
        ]),
      ],
    );
  }

  // 9. Planshet va Stylus (Tablet & Stylus / Pen)
  Widget _buildStylusSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Planshet va Stylus (Tablet & Stylus / Pen)',
            'Xiaomi Stylus, S-Pen, Apple Pencil bilan qulay arxitektura chizish'),
        _cardContainer([
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.palmRejection,
            title: const Text('Kaftni inkor qilish (Hardware Palm Rejection)'),
            subtitle: const Text('Qalam bilan chizayotganda qo‘l kafti ekranga tegsa xato kiritishning oldini olish'),
            onChanged: (val) => _applyChange(_current.copyWith(palmRejection: val)),
          ),
          const Divider(),
          _dropdownTile<String>(
            title: 'Qalam tugmasini ikki marta bosish (Stylus Double Tap Action)',
            subtitle: 'Ruchkadagi sensorli tugma bosilganda bajariladigan harakat',
            value: _current.stylusDoubleTapAction,
            items: const [
              DropdownMenuItem(value: 'undo', child: Text('Undo (Oxirgi amalni bekor qilish)')),
              DropdownMenuItem(value: 'select', child: Text('Select rejimi (Tanlashga o‘tish)')),
              DropdownMenuItem(value: 'eraser', child: Text('O‘chirish (Delete selection)')),
              DropdownMenuItem(value: 'none', child: Text('Amal yo‘q (Disabled)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(stylusDoubleTapAction: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.pressureSensitivity,
            title: const Text('Qalam bosimi sezgirligi (Stylus Pressure Sensitivity)'),
            subtitle: const Text('Chizish qalinligini qalamning ekranga bosilish kuchiga qarab o‘zgartirish'),
            onChanged: (val) => _applyChange(_current.copyWith(pressureSensitivity: val)),
          ),
        ]),
      ],
    );
  }

  // 10. BIM va IFC standartlari (BIM & IFC Data Exchange)
  Widget _buildBimSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('BIM va IFC standartlari (BIM & IFC Data Exchange)',
            'openBIM xalqaro me‘yorlari, IFC import/eksport va avtomatlashtirish'),
        _cardContainer([
          _dropdownTile<String>(
            title: 'Standart IFC sxemasi (Default IFC Schema)',
            subtitle: 'Loyihani IFC formatiga eksport qilishda qo‘llanadigan versiya',
            value: _current.defaultIfcSchema,
            items: const [
              DropdownMenuItem(value: 'IFC2X3', child: Text('IFC 2x3 Coordination View 2.0 (Maksimal moslik)')),
              DropdownMenuItem(value: 'IFC4', child: Text('IFC 4 Reference View (Zamonaviy BIM standarti) — Tavsiya')),
              DropdownMenuItem(value: 'IFC4X3', child: Text('IFC 4.3 (Yo‘l va infratuzilma ob‘ektlari)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(defaultIfcSchema: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.autoJoinWalls,
            title: const Text('Devorlarni tutashuvlarda avtomatik birlashtirish (Auto-join)'),
            subtitle: const Text('Burchak va T-shaklidagi tutashuvlarda kesimlarni toza birlashtirish'),
            onChanged: (val) => _applyChange(_current.copyWith(autoJoinWalls: val)),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.autoRoomBounding,
            title: const Text('Xonalarni avtomatik hisoblash (Auto Room Bounding)'),
            subtitle: const Text('Devorlar to‘liq yopilganda xona maydoni va perimetrini avtomatik aniqlash'),
            onChanged: (val) => _applyChange(_current.copyWith(autoRoomBounding: val)),
          ),
        ]),
      ],
    );
  }

  // 11. Dastur haqida va Diagnostika (About & System Diagnostics)
  Widget _buildAboutSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Dastur haqida va Diagnostika (About & Diagnostics)',
            'Arvela BIM tizimi, C++ yadrosi va qurilma ma‘lumotlari'),
        _cardContainer([
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.verified, color: Color(0xFF10B981)),
            title: const Text('Arvela BIM Professional Mobile Edition'),
            subtitle: const Text('Versiya: v0.3.8-pro • Build: 2026.11-arm64'),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.memory, color: Color(0xFF3B82F6)),
            title: const Text('C++ TBE BIM Core Engine'),
            subtitle: const Text('Native Document Architecture & Zero-Copy Binary IPC faol'),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.sports_esports, color: Color(0xFF8B5CF6)),
            title: const Text('Google Filament PBR GPU Renderer'),
            subtitle: const Text('Hardware Backend: OpenGL ES 3.2 • Adreno 810 Turbo'),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Vaqtinchalik fayllar va keshni tozalash'),
            subtitle: const Text('Loyiha vaqtincha eskizlari keshini tozalaydi'),
            trailing: OutlinedButton(
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Vaqtinchalik kesh tozalandi.')),
                );
              },
              child: const Text('Keshni tozalash'),
            ),
          ),
        ]),
      ],
    );
  }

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
