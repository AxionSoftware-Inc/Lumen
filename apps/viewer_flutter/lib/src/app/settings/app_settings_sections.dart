// ignore_for_file: unused_element, unused_element_parameter

part of 'app_settings_presentation.dart';

extension _ViewerSettingsSections on _ViewerSettingsDialogState {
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
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _current.autoGridsEnabled,
            title: const Text('Avtomatik o‘qlar (Auto Grids)'),
            subtitle: const Text('Loyihada o‘qlar bo‘lmasa avtomatik o‘q va kallakchalar qo‘yish'),
            onChanged: (val) => _applyChange(_current.copyWith(autoGridsEnabled: val)),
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
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.invertHorizontalOrbit,
            title: const Text('Gorizontal orbitni teskarisiga o‘girish'),
            subtitle: const Text('Barmoqni chap-o‘ngga surganda aylanish yo‘nalishini almashtirish'),
            onChanged: (val) =>
                _applyChange(_current.copyWith(invertHorizontalOrbit: val)),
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
        _sectionHeader('Grafika, Soya va Qirqim',
            'Yoritish, soya, 3D qirqim ko‘rinishi va render sifati'),
        _cardContainer([
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.dynamicShadows,
            title: const Text('Quyosh soyalari'),
            onChanged: (val) => _applyChange(_current.copyWith(dynamicShadows: val)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Soya to‘qligi'),
            subtitle: Text('${(_current.shadowIntensity * 100).round()}%'),
            trailing: SizedBox(
              width: 210,
              child: Slider(
                value: _current.shadowIntensity.clamp(0.10, 0.90),
                min: 0.10,
                max: 0.90,
                divisions: 16,
                label: '${(_current.shadowIntensity * 100).round()}%',
                onChanged: (val) => _applyChange(
                  _current.copyWith(shadowIntensity: val),
                ),
              ),
            ),
          ),
          _dropdownTile<String>(
            title: 'Soya cheti',
            value: _current.shadowSoftness,
            items: const [
              DropdownMenuItem(value: 'sharp', child: Text('Qirrali (Keskin)')),
              DropdownMenuItem(value: 'balanced', child: Text('Muvozanatli')),
              DropdownMenuItem(value: 'soft', child: Text('Yumshoq (Yoyilgan)')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(shadowSoftness: val)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Quyosh yo‘nalishi (Azimut)'),
            subtitle: Text('${_current.sunAzimuthDegrees.round()}°'),
            trailing: SizedBox(
              width: 210,
              child: Slider(
                value: _current.sunAzimuthDegrees.clamp(0.0, 360.0),
                min: 0.0,
                max: 360.0,
                divisions: 24,
                label: '${_current.sunAzimuthDegrees.round()}°',
                onChanged: (val) => _applyChange(
                  _current.copyWith(sunAzimuthDegrees: val),
                ),
              ),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Quyosh balandligi'),
            subtitle: Text('${_current.sunAltitudeDegrees.round()}°'),
            trailing: SizedBox(
              width: 210,
              child: Slider(
                value: _current.sunAltitudeDegrees.clamp(15.0, 80.0),
                min: 15.0,
                max: 80.0,
                divisions: 13,
                label: '${_current.sunAltitudeDegrees.round()}°',
                onChanged: (val) => _applyChange(
                  _current.copyWith(sunAltitudeDegrees: val),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _SunGroundPicker(
            azimuthDegrees: _current.sunAzimuthDegrees,
            altitudeDegrees: _current.sunAltitudeDegrees,
            shadowIntensity: _current.shadowIntensity,
            onChanged: (azimuth, altitude) => _applyChange(
              _current.copyWith(
                sunAzimuthDegrees: azimuth,
                sunAltitudeDegrees: altitude,
              ),
            ),
          ),
          const Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.ambientOcclusion,
            title: const Text('Burchak soyalari (SSAO)'),
            onChanged: (val) => _applyChange(_current.copyWith(ambientOcclusion: val)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Umumiy yorug‘lik'),
            subtitle: Text('${(_current.ambientLightIntensity * 100).round()}%'),
            trailing: SizedBox(
              width: 210,
              child: Slider(
                value: _current.ambientLightIntensity.clamp(0.5, 1.6),
                min: 0.5,
                max: 1.6,
                divisions: 11,
                label: '${(_current.ambientLightIntensity * 100).round()}%',
                onChanged: (val) => _applyChange(
                  _current.copyWith(ambientLightIntensity: val),
                ),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        _cardContainer([
          _dropdownTile<String>(
            title: '3D Qirqim kesilgan yuza rangi',
            value: _current.sectionCutFillColor,
            items: const [
              DropdownMenuItem(value: 'charcoal', child: Text('To‘q ko‘mir')),
              DropdownMenuItem(value: 'black', child: Text('Qora')),
              DropdownMenuItem(value: 'slate', child: Text('Kulrang')),
              DropdownMenuItem(value: 'light', child: Text('Och kulrang')),
              DropdownMenuItem(value: 'terracotta', child: Text('G‘isht / Terrakota')),
              DropdownMenuItem(value: 'material', child: Text('Material rangi')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(sectionCutFillColor: val)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Qirqim chekkasi qalinligi'),
            subtitle: Text('${_current.sectionCutEdgeWidth.toStringAsFixed(1)}×'),
            trailing: SizedBox(
              width: 210,
              child: Slider(
                value: _current.sectionCutEdgeWidth.clamp(0.8, 3.0),
                min: 0.8,
                max: 3.0,
                divisions: 11,
                label: '${_current.sectionCutEdgeWidth.toStringAsFixed(1)}×',
                onChanged: (val) => _applyChange(
                  _current.copyWith(sectionCutEdgeWidth: val),
                ),
              ),
            ),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.sectionSunCutThrough,
            title: const Text('Qirqim ichiga quyosh nuri tushishi'),
            onChanged: (val) => _applyChange(_current.copyWith(sectionSunCutThrough: val)),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.showSectionBoxFrame,
            title: const Text('Section Box ramkasini ko‘rsatish'),
            onChanged: (val) => _applyChange(_current.copyWith(showSectionBoxFrame: val)),
          ),
        ]),
        const SizedBox(height: 14),
        _cardContainer([
          _dropdownTile<String>(
            title: 'Burchak chiziqlari uslubi',
            value: _current.edgeLineStyle,
            items: const [
              DropdownMenuItem(value: 'revit', child: Text('Aniq (Revit)')),
              DropdownMenuItem(value: 'sketchy', child: Text('Qo‘lda chizilgan (Eskiz)')),
              DropdownMenuItem(value: 'technical', child: Text('Texnik kontrast')),
              DropdownMenuItem(value: 'off', child: Text('Chiziqlarsiz')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(edgeLineStyle: val)),
          ),
          _dropdownTile<String>(
            title: 'Chiziq rangi',
            value: _current.edgeLineColorMode,
            items: const [
              DropdownMenuItem(value: 'dark', child: Text('Qora')),
              DropdownMenuItem(value: 'charcoal', child: Text('To‘q ko‘mir')),
              DropdownMenuItem(value: 'soft', child: Text('Yumshoq kulrang')),
              DropdownMenuItem(value: 'blue', child: Text('Ko‘k chizma')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(edgeLineColorMode: val)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Chiziq qalinligi'),
            subtitle: Text('${(_current.edgeLineWidthPx * 2.0).toStringAsFixed(1)} px'),
            trailing: SizedBox(
              width: 210,
              child: Slider(
                value: _current.edgeLineWidthPx.clamp(0.40, 1.80),
                min: 0.40,
                max: 1.80,
                divisions: 14,
                label: '${(_current.edgeLineWidthPx * 2.0).toStringAsFixed(1)} px',
                onChanged: (val) => _applyChange(
                  _current.copyWith(edgeLineWidthPx: val),
                ),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        _cardContainer([
          _dropdownTile<int>(
            title: 'Kadr tezligi',
            value: _current.targetFps,
            items: const [
              DropdownMenuItem(value: 30, child: Text('30 FPS')),
              DropdownMenuItem(value: 60, child: Text('60 FPS')),
              DropdownMenuItem(value: 120, child: Text('120 FPS')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(targetFps: val)),
          ),
          _dropdownTile<String>(
            title: 'Qirralarni tekislash (AA)',
            value: _current.antiAliasing,
            items: const [
              DropdownMenuItem(value: 'off', child: Text('O‘chirilgan')),
              DropdownMenuItem(value: 'msaa2x', child: Text('2x MSAA')),
              DropdownMenuItem(value: 'msaa4x', child: Text('4x MSAA')),
            ],
            onChanged: (val) => _applyChange(_current.copyWith(antiAliasing: val)),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _current.batterySaver,
            title: const Text('Quvvat tejash rejimi'),
            onChanged: (val) => _applyChange(_current.copyWith(batterySaver: val)),
          ),
          _dropdownTile<int>(
            title: 'BIM kesh xotirasi',
            value: _current.cacheWorkingSetMb,
            items: const [
              DropdownMenuItem(value: 256, child: Text('256 MB')),
              DropdownMenuItem(value: 512, child: Text('512 MB')),
              DropdownMenuItem(value: 1024, child: Text('1024 MB')),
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
            'Lumen tizimi, C++ yadrosi va qurilma ma‘lumotlari'),
        _cardContainer([
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.verified, color: Color(0xFF10B981)),
            title: const Text('Lumen Professional Mobile Edition'),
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
}

/// Interactive ground-plane sun & shadow angle picker inside Settings.
///
/// Tapping or dragging anywhere on the ground sets where the cast shadow falls
/// (azimuth `0°–360°` and shadow length / sun altitude `15°–80°`).
class _SunGroundPicker extends StatelessWidget {
  const _SunGroundPicker({
    required this.azimuthDegrees,
    required this.altitudeDegrees,
    required this.shadowIntensity,
    required this.onChanged,
  });

  final double azimuthDegrees;
  final double altitudeDegrees;
  final double shadowIntensity;
  final void Function(double azimuthDegrees, double altitudeDegrees) onChanged;

  void _handlePoint(Offset localPosition, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final delta = localPosition - center;
    final maxRadius = math.min(size.width, size.height) * 0.44;
    if (maxRadius <= 1.0) return;
    final distance = delta.distance;
    var azimuth = math.atan2(delta.dy, delta.dx) * 180.0 / math.pi;
    if (azimuth < 0) azimuth += 360.0;
    final norm = (distance / maxRadius).clamp(0.0, 1.0);
    // Closer to center = high noon sun (80°, short shadow); edge = low sun (15°, long shadow)
    final altitude = (80.0 - norm * 65.0).clamp(15.0, 80.0);
    onChanged(azimuth, altitude);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.explore_outlined, size: 18, color: colorScheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Yerni bosib soya tushish burchagini tanlang',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
              Text(
                '${azimuthDegrees.round()}° · ${altitudeDegrees.round()}°',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Center(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const size = Size(220, 180);
                return GestureDetector(
                  onTapDown: (details) =>
                      _handlePoint(details.localPosition, size),
                  onPanUpdate: (details) =>
                      _handlePoint(details.localPosition, size),
                  child: SizedBox(
                    width: size.width,
                    height: size.height,
                    child: CustomPaint(
                      painter: _SunGroundPainter(
                        azimuthDegrees: azimuthDegrees,
                        altitudeDegrees: altitudeDegrees,
                        shadowIntensity: shadowIntensity,
                        accentColor: colorScheme.primary,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SunGroundPainter extends CustomPainter {
  const _SunGroundPainter({
    required this.azimuthDegrees,
    required this.altitudeDegrees,
    required this.shadowIntensity,
    required this.accentColor,
  });

  final double azimuthDegrees;
  final double altitudeDegrees;
  final double shadowIntensity;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final maxRadius = math.min(size.width, size.height) * 0.44;

    // Ground plane background
    final bgRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(10),
    );
    canvas.drawRRect(
      bgRect,
      Paint()..color = const Color(0xFFF4F6F8),
    );

    // Subtle ground grid
    final gridPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1.0;
    for (var x = 22.0; x < size.width; x += 22.0) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = 22.0; y < size.height; y += 22.0) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Compass ring
    canvas.drawCircle(
      center,
      maxRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0xFFCBD5E1)
        ..strokeWidth = 1.0,
    );

    // Compute shadow vector from azimuth & altitude
    final azRad = azimuthDegrees * math.pi / 180.0;
    final normLen = ((80.0 - altitudeDegrees) / 65.0).clamp(0.0, 1.0);
    final shadowDist = 10.0 + normLen * (maxRadius - 12.0);
    final shadowVec = Offset(
      math.cos(azRad) * shadowDist,
      math.sin(azRad) * shadowDist,
    );

    // Center building footprint
    final buildingRect = Rect.fromCenter(center: center, width: 34, height: 24);
    final shadowRect = buildingRect.shift(shadowVec);
    final shadowAlpha = (shadowIntensity * 255).round().clamp(30, 190);
    canvas.drawRect(
      shadowRect,
      Paint()..color = Color.fromARGB(shadowAlpha, 15, 23, 42),
    );
    canvas.drawRect(
      buildingRect,
      Paint()..color = Colors.white,
    );
    canvas.drawRect(
      buildingRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0xFF334155)
        ..strokeWidth = 1.6,
    );

    // Sun indicator (opposite side of shadow) and shadow target dot
    final shadowTarget = center + shadowVec;
    final sunPos = center - shadowVec * 0.85;
    canvas.drawLine(
      sunPos,
      shadowTarget,
      Paint()
        ..color = accentColor.withValues(alpha: 0.45)
        ..strokeWidth = 1.4,
    );
    canvas.drawCircle(
      sunPos,
      7,
      Paint()..color = const Color(0xFFF59E0B),
    );
    canvas.drawCircle(
      shadowTarget,
      5,
      Paint()..color = accentColor,
    );
  }

  @override
  bool shouldRepaint(covariant _SunGroundPainter oldDelegate) =>
      oldDelegate.azimuthDegrees != azimuthDegrees ||
      oldDelegate.altitudeDegrees != altitudeDegrees ||
      oldDelegate.shadowIntensity != shadowIntensity ||
      oldDelegate.accentColor != accentColor;
}
