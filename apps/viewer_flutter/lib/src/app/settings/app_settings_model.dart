/// Application-shell theme selection.
///
/// Presentation labels/icons intentionally live in the presentation adapter;
/// this enum is persisted as a stable semantic value only.
enum AppThemeMode {
  light,
  standardDark,
  amoledBlack,
}

/// Persisted viewport appearance preference.
///
/// The renderer-specific `RenderSceneViewportTheme` mapping belongs to the
/// presentation boundary so this settings model stays Flutter-independent.
enum AppViewportTheme {
  light,
  standardDark,
  amoledBlack,
}

/// Persisted application/viewer preferences.
///
/// This model owns values only. File I/O belongs to the settings store and
/// Material/Widget concerns belong to the presentation adapter.
final class ViewerAppSettings {
  const ViewerAppSettings({
    required this.appTheme,
    required this.viewportTheme,
    required this.onboardingComplete,
    required this.largeTouchTargets,
    required this.highContrast,
    required this.textScale,
    // 1. General & Workspace
    this.language = 'uz',
    this.authorName = 'Kanso Team',
    this.organization = 'Design Studio',
    this.openLastProjectOnStartup = false,
    this.autoSaveMinutes = 5,
    // 2. Units & Precision (Revit UN standard)
    this.lengthUnit = 'meter',
    this.unitDecimals = 2,
    this.angleUnit = 'degrees',
    this.areaUnit = 'sqm',
    this.volumeUnit = 'cum',
    this.showUnitSymbols = true,
    // 3. Drafting & Snapping (Revit SO standard)
    this.snappingEnabled = true,
    this.endpointSnap = true,
    this.midpointSnap = true,
    this.intersectionSnap = true,
    this.edgeSnap = true,
    this.perpendicularSnap = true,
    this.angleSnapInterval = 45.0,
    this.snapTolerancePixels = 16.0,
    this.polarTracking = true,
    // 4. Reference Grid & Work Plane
    this.showGrid = true,
    this.autoGridsEnabled = true,
    this.gridSpacing = 1.0,
    this.gridSnap = false,
    this.majorGridDivisions = 5,
    // 5. 2D Architectural Graphics
    this.wallCutPattern = 'solid',
    this.thinLines = false,
    this.doorSwingStyle = 'arc90',
    this.windowGlassTint = true,
    this.showRoomTags = true,
    this.showDimensions = true,
    // 6. 3D Viewport & Camera
    this.orbitMode = 'turntable',
    this.cameraFov = 45.0,
    this.invertZoom = false,
    this.invertHorizontalOrbit = false,
    this.orbitSensitivity = 1.0,
    this.showViewCube = true,
    this.default3DProjection = 'perspective',
    // 7. Appearance & Selection
    this.selectionColor = 'blue',
    // 8. Hardware, Rendering & Battery
    this.targetFps = 60,
    this.batterySaver = false,
    this.antiAliasing = 'msaa4x',
    this.dynamicShadows = true,
    this.ambientOcclusion = true,
    this.cacheWorkingSetMb = 512,
    this.edgeLineStyle = 'revit',
    this.edgeLineWidthPx = 0.52,
    this.sunAzimuthDegrees = 215.0,
    this.sunAltitudeDegrees = 42.0,
    this.shadowIntensity = 0.45,
    this.shadowSoftness = 'sharp',
    this.sectionCutFillColor = 'black',
    this.sectionCutEdgeWidth = 2.4,
    this.sectionSunCutThrough = true,
    this.ambientLightIntensity = 1.0,
    this.edgeLineColorMode = 'dark',
    this.showSectionBoxFrame = true,
    // 9. Tablet & Stylus
    this.palmRejection = true,
    this.stylusDoubleTapAction = 'undo',
    this.pressureSensitivity = false,
    // 10. BIM & IFC Standards
    this.defaultIfcSchema = 'IFC4',
    this.autoJoinWalls = true,
    this.autoRoomBounding = true,
  });

  const ViewerAppSettings.defaults()
      : appTheme = AppThemeMode.light,
        viewportTheme = AppViewportTheme.light,
        onboardingComplete = false,
        largeTouchTargets = true,
        highContrast = false,
        textScale = 1.0,
        language = 'uz',
        authorName = 'Kanso Team',
        organization = 'Design Studio',
        openLastProjectOnStartup = false,
        autoSaveMinutes = 5,
        lengthUnit = 'meter',
        unitDecimals = 2,
        angleUnit = 'degrees',
        areaUnit = 'sqm',
        volumeUnit = 'cum',
        showUnitSymbols = true,
        snappingEnabled = true,
        endpointSnap = true,
        midpointSnap = true,
        intersectionSnap = true,
        edgeSnap = true,
        perpendicularSnap = true,
        angleSnapInterval = 45.0,
        snapTolerancePixels = 16.0,
        polarTracking = true,
        showGrid = true,
        autoGridsEnabled = true,
        gridSpacing = 1.0,
        gridSnap = false,
        majorGridDivisions = 5,
        wallCutPattern = 'solid',
        thinLines = false,
        doorSwingStyle = 'arc90',
        windowGlassTint = true,
        showRoomTags = true,
        showDimensions = true,
        orbitMode = 'turntable',
        cameraFov = 45.0,
        invertZoom = false,
        invertHorizontalOrbit = false,
        orbitSensitivity = 1.0,
        showViewCube = true,
        default3DProjection = 'perspective',
        selectionColor = 'blue',
        targetFps = 60,
        batterySaver = false,
        antiAliasing = 'msaa4x',
        dynamicShadows = true,
        ambientOcclusion = true,
        cacheWorkingSetMb = 512,
        edgeLineStyle = 'revit',
        edgeLineWidthPx = 0.52,
        sunAzimuthDegrees = 215.0,
        sunAltitudeDegrees = 42.0,
        shadowIntensity = 0.45,
        shadowSoftness = 'sharp',
        sectionCutFillColor = 'black',
        sectionCutEdgeWidth = 2.4,
        sectionSunCutThrough = true,
        ambientLightIntensity = 1.0,
        edgeLineColorMode = 'dark',
        showSectionBoxFrame = true,
        palmRejection = true,
        stylusDoubleTapAction = 'undo',
        pressureSensitivity = false,
        defaultIfcSchema = 'IFC4',
        autoJoinWalls = true,
        autoRoomBounding = true;

  final AppThemeMode appTheme;
  final AppViewportTheme viewportTheme;
  final bool onboardingComplete;
  final bool largeTouchTargets;
  final bool highContrast;
  final double textScale;

  // 1. General & Workspace
  final String language;
  final String authorName;
  final String organization;
  final bool openLastProjectOnStartup;
  final int autoSaveMinutes;

  // 2. Units & Precision
  final String lengthUnit;
  final int unitDecimals;
  final String angleUnit;
  final String areaUnit;
  final String volumeUnit;
  final bool showUnitSymbols;

  // 3. Snapping & Drafting
  final bool snappingEnabled;
  final bool endpointSnap;
  final bool midpointSnap;
  final bool intersectionSnap;
  final bool edgeSnap;
  final bool perpendicularSnap;
  final double angleSnapInterval;
  final double snapTolerancePixels;
  final bool polarTracking;

  // 4. Reference Grid
  final bool showGrid;
  final bool autoGridsEnabled;
  final double gridSpacing;
  final bool gridSnap;
  final int majorGridDivisions;

  // 5. 2D Architectural Graphics
  final String wallCutPattern;
  final bool thinLines;
  final String doorSwingStyle;
  final bool windowGlassTint;
  final bool showRoomTags;
  final bool showDimensions;

  // 6. 3D Viewport & Camera
  final String orbitMode;
  final double cameraFov;
  final bool invertZoom;
  final bool invertHorizontalOrbit;
  final double orbitSensitivity;
  final bool showViewCube;
  final String default3DProjection;

  // 7. Appearance & Selection
  final String selectionColor;

  // 8. Hardware & Performance
  final int targetFps;
  final bool batterySaver;
  final String antiAliasing;
  final bool dynamicShadows;
  final bool ambientOcclusion;
  final int cacheWorkingSetMb;
  final String edgeLineStyle;
  final double edgeLineWidthPx;
  final double sunAzimuthDegrees;
  final double sunAltitudeDegrees;
  final double shadowIntensity;
  final String shadowSoftness;
  final String sectionCutFillColor;
  final double sectionCutEdgeWidth;
  final bool sectionSunCutThrough;
  final double ambientLightIntensity;
  final String edgeLineColorMode;
  final bool showSectionBoxFrame;

  // 9. Tablet & Stylus
  final bool palmRejection;
  final String stylusDoubleTapAction;
  final bool pressureSensitivity;

  // 10. BIM & IFC Standards
  final String defaultIfcSchema;
  final bool autoJoinWalls;
  final bool autoRoomBounding;

  ViewerAppSettings copyWith({
    AppThemeMode? appTheme,
    AppViewportTheme? viewportTheme,
    bool? onboardingComplete,
    bool? largeTouchTargets,
    bool? highContrast,
    double? textScale,
    String? language,
    String? authorName,
    String? organization,
    bool? openLastProjectOnStartup,
    int? autoSaveMinutes,
    String? lengthUnit,
    int? unitDecimals,
    String? angleUnit,
    String? areaUnit,
    String? volumeUnit,
    bool? showUnitSymbols,
    bool? snappingEnabled,
    bool? endpointSnap,
    bool? midpointSnap,
    bool? intersectionSnap,
    bool? edgeSnap,
    bool? perpendicularSnap,
    double? angleSnapInterval,
    double? snapTolerancePixels,
    bool? polarTracking,
    bool? showGrid,
    bool? autoGridsEnabled,
    double? gridSpacing,
    bool? gridSnap,
    int? majorGridDivisions,
    String? wallCutPattern,
    bool? thinLines,
    String? doorSwingStyle,
    bool? windowGlassTint,
    bool? showRoomTags,
    bool? showDimensions,
    String? orbitMode,
    double? cameraFov,
    bool? invertZoom,
    bool? invertHorizontalOrbit,
    double? orbitSensitivity,
    bool? showViewCube,
    String? default3DProjection,
    String? selectionColor,
    int? targetFps,
    bool? batterySaver,
    String? antiAliasing,
    bool? dynamicShadows,
    bool? ambientOcclusion,
    int? cacheWorkingSetMb,
    String? edgeLineStyle,
    double? edgeLineWidthPx,
    double? sunAzimuthDegrees,
    double? sunAltitudeDegrees,
    double? shadowIntensity,
    String? shadowSoftness,
    String? sectionCutFillColor,
    double? sectionCutEdgeWidth,
    bool? sectionSunCutThrough,
    double? ambientLightIntensity,
    String? edgeLineColorMode,
    bool? showSectionBoxFrame,
    bool? palmRejection,
    String? stylusDoubleTapAction,
    bool? pressureSensitivity,
    String? defaultIfcSchema,
    bool? autoJoinWalls,
    bool? autoRoomBounding,
  }) {
    return ViewerAppSettings(
      appTheme: appTheme ?? this.appTheme,
      viewportTheme: viewportTheme ?? this.viewportTheme,
      onboardingComplete: onboardingComplete ?? this.onboardingComplete,
      largeTouchTargets: largeTouchTargets ?? this.largeTouchTargets,
      highContrast: highContrast ?? this.highContrast,
      textScale: textScale ?? this.textScale,
      language: language ?? this.language,
      authorName: authorName ?? this.authorName,
      organization: organization ?? this.organization,
      openLastProjectOnStartup:
          openLastProjectOnStartup ?? this.openLastProjectOnStartup,
      autoSaveMinutes: autoSaveMinutes ?? this.autoSaveMinutes,
      lengthUnit: lengthUnit ?? this.lengthUnit,
      unitDecimals: unitDecimals ?? this.unitDecimals,
      angleUnit: angleUnit ?? this.angleUnit,
      areaUnit: areaUnit ?? this.areaUnit,
      volumeUnit: volumeUnit ?? this.volumeUnit,
      showUnitSymbols: showUnitSymbols ?? this.showUnitSymbols,
      snappingEnabled: snappingEnabled ?? this.snappingEnabled,
      endpointSnap: endpointSnap ?? this.endpointSnap,
      midpointSnap: midpointSnap ?? this.midpointSnap,
      intersectionSnap: intersectionSnap ?? this.intersectionSnap,
      edgeSnap: edgeSnap ?? this.edgeSnap,
      perpendicularSnap: perpendicularSnap ?? this.perpendicularSnap,
      angleSnapInterval: angleSnapInterval ?? this.angleSnapInterval,
      snapTolerancePixels: snapTolerancePixels ?? this.snapTolerancePixels,
      polarTracking: polarTracking ?? this.polarTracking,
      showGrid: showGrid ?? this.showGrid,
      autoGridsEnabled: autoGridsEnabled ?? this.autoGridsEnabled,
      gridSpacing: gridSpacing ?? this.gridSpacing,
      gridSnap: gridSnap ?? this.gridSnap,
      majorGridDivisions: majorGridDivisions ?? this.majorGridDivisions,
      wallCutPattern: wallCutPattern ?? this.wallCutPattern,
      thinLines: thinLines ?? this.thinLines,
      doorSwingStyle: doorSwingStyle ?? this.doorSwingStyle,
      windowGlassTint: windowGlassTint ?? this.windowGlassTint,
      showRoomTags: showRoomTags ?? this.showRoomTags,
      showDimensions: showDimensions ?? this.showDimensions,
      orbitMode: orbitMode ?? this.orbitMode,
      cameraFov: cameraFov ?? this.cameraFov,
      invertZoom: invertZoom ?? this.invertZoom,
      invertHorizontalOrbit:
          invertHorizontalOrbit ?? this.invertHorizontalOrbit,
      orbitSensitivity: orbitSensitivity ?? this.orbitSensitivity,
      showViewCube: showViewCube ?? this.showViewCube,
      default3DProjection: default3DProjection ?? this.default3DProjection,
      selectionColor: selectionColor ?? this.selectionColor,
      targetFps: targetFps ?? this.targetFps,
      batterySaver: batterySaver ?? this.batterySaver,
      antiAliasing: antiAliasing ?? this.antiAliasing,
      dynamicShadows: dynamicShadows ?? this.dynamicShadows,
      ambientOcclusion: ambientOcclusion ?? this.ambientOcclusion,
      cacheWorkingSetMb: cacheWorkingSetMb ?? this.cacheWorkingSetMb,
      edgeLineStyle: edgeLineStyle ?? this.edgeLineStyle,
      edgeLineWidthPx: edgeLineWidthPx ?? this.edgeLineWidthPx,
      sunAzimuthDegrees: sunAzimuthDegrees ?? this.sunAzimuthDegrees,
      sunAltitudeDegrees: sunAltitudeDegrees ?? this.sunAltitudeDegrees,
      shadowIntensity: shadowIntensity ?? this.shadowIntensity,
      shadowSoftness: shadowSoftness ?? this.shadowSoftness,
      sectionCutFillColor: sectionCutFillColor ?? this.sectionCutFillColor,
      sectionCutEdgeWidth: sectionCutEdgeWidth ?? this.sectionCutEdgeWidth,
      sectionSunCutThrough: sectionSunCutThrough ?? this.sectionSunCutThrough,
      ambientLightIntensity:
          ambientLightIntensity ?? this.ambientLightIntensity,
      edgeLineColorMode: edgeLineColorMode ?? this.edgeLineColorMode,
      showSectionBoxFrame: showSectionBoxFrame ?? this.showSectionBoxFrame,
      palmRejection: palmRejection ?? this.palmRejection,
      stylusDoubleTapAction:
          stylusDoubleTapAction ?? this.stylusDoubleTapAction,
      pressureSensitivity: pressureSensitivity ?? this.pressureSensitivity,
      defaultIfcSchema: defaultIfcSchema ?? this.defaultIfcSchema,
      autoJoinWalls: autoJoinWalls ?? this.autoJoinWalls,
      autoRoomBounding: autoRoomBounding ?? this.autoRoomBounding,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'appTheme': appTheme.name,
        'viewportTheme': viewportTheme.name,
        'onboardingComplete': onboardingComplete,
        'largeTouchTargets': largeTouchTargets,
        'highContrast': highContrast,
        'textScale': textScale,
        'language': language,
        'authorName': authorName,
        'organization': organization,
        'openLastProjectOnStartup': openLastProjectOnStartup,
        'autoSaveMinutes': autoSaveMinutes,
        'lengthUnit': lengthUnit,
        'unitDecimals': unitDecimals,
        'angleUnit': angleUnit,
        'areaUnit': areaUnit,
        'volumeUnit': volumeUnit,
        'showUnitSymbols': showUnitSymbols,
        'snappingEnabled': snappingEnabled,
        'endpointSnap': endpointSnap,
        'midpointSnap': midpointSnap,
        'intersectionSnap': intersectionSnap,
        'edgeSnap': edgeSnap,
        'perpendicularSnap': perpendicularSnap,
        'angleSnapInterval': angleSnapInterval,
        'snapTolerancePixels': snapTolerancePixels,
        'polarTracking': polarTracking,
        'showGrid': showGrid,
        'autoGridsEnabled': autoGridsEnabled,
        'gridSpacing': gridSpacing,
        'gridSnap': gridSnap,
        'majorGridDivisions': majorGridDivisions,
        'wallCutPattern': wallCutPattern,
        'thinLines': thinLines,
        'doorSwingStyle': doorSwingStyle,
        'windowGlassTint': windowGlassTint,
        'showRoomTags': showRoomTags,
        'showDimensions': showDimensions,
        'orbitMode': orbitMode,
        'cameraFov': cameraFov,
        'invertZoom': invertZoom,
        'invertHorizontalOrbit': invertHorizontalOrbit,
        'orbitSensitivity': orbitSensitivity,
        'showViewCube': showViewCube,
        'default3DProjection': default3DProjection,
        'selectionColor': selectionColor,
        'targetFps': targetFps,
        'batterySaver': batterySaver,
        'antiAliasing': antiAliasing,
        'dynamicShadows': dynamicShadows,
        'dynamicShadowsExplicit': true,
        'ambientOcclusion': ambientOcclusion,
        'cacheWorkingSetMb': cacheWorkingSetMb,
        'edgeLineStyle': edgeLineStyle,
        'edgeLineWidthPx': edgeLineWidthPx,
        'sunAzimuthDegrees': sunAzimuthDegrees,
        'sunAltitudeDegrees': sunAltitudeDegrees,
        'shadowIntensity': shadowIntensity,
        'shadowSoftness': shadowSoftness,
        'sectionCutFillColor': sectionCutFillColor,
        'sectionCutEdgeWidth': sectionCutEdgeWidth,
        'sectionSunCutThrough': sectionSunCutThrough,
        'ambientLightIntensity': ambientLightIntensity,
        'edgeLineColorMode': edgeLineColorMode,
        'showSectionBoxFrame': showSectionBoxFrame,
        'palmRejection': palmRejection,
        'stylusDoubleTapAction': stylusDoubleTapAction,
        'pressureSensitivity': pressureSensitivity,
        'defaultIfcSchema': defaultIfcSchema,
        'autoJoinWalls': autoJoinWalls,
        'autoRoomBounding': autoRoomBounding,
      };

  static ViewerAppSettings fromJson(Map<Object?, Object?> json) {
    AppThemeMode parseAppTheme(Object? value) =>
        AppThemeMode.values
            .where((candidate) => candidate.name == value?.toString())
            .firstOrNull ??
        AppThemeMode.light;

    AppViewportTheme parseViewportTheme(Object? value) =>
        AppViewportTheme.values
            .where((candidate) => candidate.name == value?.toString())
            .firstOrNull ??
        AppViewportTheme.light;

    return ViewerAppSettings(
      appTheme: parseAppTheme(json['appTheme']),
      viewportTheme: parseViewportTheme(json['viewportTheme']),
      onboardingComplete: json['onboardingComplete'] == true,
      largeTouchTargets: json['largeTouchTargets'] != false,
      highContrast: json['highContrast'] == true,
      textScale:
          ((json['textScale'] as num?)?.toDouble() ?? 1.0).clamp(0.9, 1.35),
      language: json['language']?.toString() ?? 'uz',
      authorName: json['authorName']?.toString() ?? 'Kanso Team',
      organization: json['organization']?.toString() ?? 'Design Studio',
      openLastProjectOnStartup: json['openLastProjectOnStartup'] == true,
      autoSaveMinutes: (json['autoSaveMinutes'] as num?)?.toInt() ?? 5,
      lengthUnit: json['lengthUnit']?.toString() ?? 'meter',
      unitDecimals: (json['unitDecimals'] as num?)?.toInt() ?? 2,
      angleUnit: json['angleUnit']?.toString() ?? 'degrees',
      areaUnit: json['areaUnit']?.toString() ?? 'sqm',
      volumeUnit: json['volumeUnit']?.toString() ?? 'cum',
      showUnitSymbols: json['showUnitSymbols'] != false,
      snappingEnabled: json['snappingEnabled'] != false,
      endpointSnap: json['endpointSnap'] != false,
      midpointSnap: json['midpointSnap'] != false,
      intersectionSnap: json['intersectionSnap'] != false,
      edgeSnap: json['edgeSnap'] != false,
      perpendicularSnap: json['perpendicularSnap'] != false,
      angleSnapInterval:
          (json['angleSnapInterval'] as num?)?.toDouble() ?? 45.0,
      snapTolerancePixels:
          (json['snapTolerancePixels'] as num?)?.toDouble() ?? 16.0,
      polarTracking: json['polarTracking'] != false,
      showGrid: json['showGrid'] != false,
      autoGridsEnabled: json['autoGridsEnabled'] != false,
      gridSpacing: (json['gridSpacing'] as num?)?.toDouble() ?? 1.0,
      gridSnap: json['gridSnap'] == true,
      majorGridDivisions:
          (json['majorGridDivisions'] as num?)?.toInt() ?? 5,
      wallCutPattern: json['wallCutPattern']?.toString() ?? 'solid',
      thinLines: json['thinLines'] == true,
      doorSwingStyle: json['doorSwingStyle']?.toString() ?? 'arc90',
      windowGlassTint: json['windowGlassTint'] != false,
      showRoomTags: json['showRoomTags'] != false,
      showDimensions: json['showDimensions'] != false,
      orbitMode: json['orbitMode']?.toString() ?? 'turntable',
      cameraFov: (json['cameraFov'] as num?)?.toDouble() ?? 45.0,
      invertZoom: json['invertZoom'] == true,
      invertHorizontalOrbit: json['invertHorizontalOrbit'] == true,
      orbitSensitivity:
          (json['orbitSensitivity'] as num?)?.toDouble() ?? 1.0,
      showViewCube: json['showViewCube'] != false,
      default3DProjection:
          json['default3DProjection']?.toString() ?? 'perspective',
      selectionColor: json['selectionColor']?.toString() ?? 'blue',
      targetFps: (json['targetFps'] as num?)?.toInt() ?? 60,
      batterySaver: json['batterySaver'] == true,
      antiAliasing: json['antiAliasing']?.toString() ?? 'msaa4x',
      // Dynamic sun shadows default to false. To migrate existing installations that
      // persisted dynamicShadows: true from older defaults, we require dynamicShadowsExplicit == true.
      dynamicShadows: json['dynamicShadowsExplicit'] == true && json['dynamicShadows'] == true,
      // [FIX: 3D Viewport Orbit Noise / SSAO Grain]
      // Ambient occlusion must default to false (matching AppSettings.defaults).
      // Previously '!= false' caused null values to evaluate to true, activating
      // raw screen-space ambient occlusion (SSAO) which creates severe flickering
      // stochastic noise/grain across the entire 3D model during orbit camera motion.
      ambientOcclusion: json['ambientOcclusion'] == true,
      cacheWorkingSetMb:
          (json['cacheWorkingSetMb'] as num?)?.toInt() ?? 512,
      edgeLineStyle: json['edgeLineStyle']?.toString() ?? 'revit',
      edgeLineWidthPx:
          ((json['edgeLineWidthPx'] as num?)?.toDouble() ?? 0.85)
              .clamp(0.40, 1.80),
      sunAzimuthDegrees:
          ((json['sunAzimuthDegrees'] as num?)?.toDouble() ?? 135.0)
              .clamp(0.0, 360.0),
      sunAltitudeDegrees:
          ((json['sunAltitudeDegrees'] as num?)?.toDouble() ?? 45.0)
              .clamp(15.0, 80.0),
      shadowIntensity:
          ((json['shadowIntensity'] as num?)?.toDouble() ?? 0.38)
              .clamp(0.10, 0.90),
      shadowSoftness: json['shadowSoftness']?.toString() ?? 'balanced',
      sectionCutFillColor:
          json['sectionCutFillColor']?.toString() ?? 'charcoal',
      sectionCutEdgeWidth:
          ((json['sectionCutEdgeWidth'] as num?)?.toDouble() ?? 1.8)
              .clamp(0.8, 3.0),
      sectionSunCutThrough: json['sectionSunCutThrough'] != false,
      ambientLightIntensity:
          ((json['ambientLightIntensity'] as num?)?.toDouble() ?? 1.0)
              .clamp(0.5, 1.6),
      edgeLineColorMode: json['edgeLineColorMode']?.toString() ?? 'dark',
      showSectionBoxFrame: json['showSectionBoxFrame'] != false,
      palmRejection: json['palmRejection'] != false,
      stylusDoubleTapAction:
          json['stylusDoubleTapAction']?.toString() ?? 'undo',
      pressureSensitivity: json['pressureSensitivity'] == true,
      defaultIfcSchema: json['defaultIfcSchema']?.toString() ?? 'IFC4',
      autoJoinWalls: json['autoJoinWalls'] != false,
      autoRoomBounding: json['autoRoomBounding'] != false,
    );
  }
}
