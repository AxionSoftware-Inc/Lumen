import 'dart:convert';
import 'dart:io';

import '../../../../family_authoring/family_mesh_importer.dart';
import '../../domain/document/family_document.dart';
import '../../domain/validation/family_validation.dart';

/// Imports the standalone Blender Family Creator package contract.
///
/// Blender Family Creator intentionally remains an independent project. This
/// adapter is the only boundary that translates its `axion.family` v2
/// manifest plus baked GLB into the viewer's existing `FamilyDocument` model.
/// The GLB is reduced to the current viewer's family-local freeform mesh; the
/// manifest remains authoritative for identity, category, dimensions and types.
abstract final class AxionFamilyPackageImporter {
  static const String schemaName = 'axion.family';
  static const int schemaVersion = 2;

  /// Returns `null` for a legacy `.bimfamily`/unrelated JSON file.
  ///
  /// Once the Axion schema marker is present, malformed or unsupported package
  /// data throws a [FormatException] instead of silently falling back to a
  /// generic mesh import.
  static Future<FamilyDocument?> tryFromManifestFile(String path) async {
    final file = File(path);
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) return null;
    final manifest = decoded.cast<String, Object?>();
    if (manifest['schema'] != schemaName) return null;
    return _fromManifest(manifest, path);
  }

  static Future<FamilyDocument> _fromManifest(
    Map<String, Object?> manifest,
    String manifestPath,
  ) async {
    if (manifest['schemaVersion'] != schemaVersion) {
      throw FormatException(
        'Unsupported $schemaName schema version '
        '${manifest['schemaVersion'] ?? '(missing)'}. Expected $schemaVersion.',
      );
    }

    final familyId = _requiredString(manifest, 'familyId');
    final name = _requiredString(manifest, 'name');
    final familyKind = _requiredString(manifest, 'familyKind').toUpperCase();
    final activeType = _requiredString(manifest, 'activeType');
    final units = _asMap(manifest['units']);
    if (units?['length'] != 'meter') {
      throw const FormatException(
        'Axion Family package must declare units.length as meter.',
      );
    }
    final coordinates = _asMap(manifest['coordinateSystems']);
    if (coordinates?['family'] != 'RIGHT_HANDED_Z_UP' ||
        coordinates?['geometry'] != 'GLTF_RIGHT_HANDED_Y_UP') {
      throw const FormatException(
        'Axion Family package uses an unsupported coordinate system.',
      );
    }

    _requiredDimensions(manifest['baseDimensions']);
    final dimensions = _requiredDimensions(manifest['dimensions']);
    final rawTypes = _asMap(manifest['types']);
    if (rawTypes == null || rawTypes.isEmpty) {
      throw const FormatException('Axion Family package has no saved types.');
    }

    final geometryUri = _activeGeometryUri(
      manifest,
      activeType: activeType,
    );
    final geometryPath = await _resolvePackageAsset(manifestPath, geometryUri);
    if (!geometryPath.toLowerCase().endsWith('.glb')) {
      throw FormatException(
        'Axion Family geometry must be a baked .glb file: $geometryUri',
      );
    }

    // FamilyMeshImporter owns the glTF/GLB binary parsing. Reusing it keeps
    // the binary format implementation out of the family infrastructure
    // adapter and preserves the existing import limits and validation.
    final imported = await FamilyMeshImporter.fromGltfFile(geometryPath);
    if (imported.document.features.isEmpty) {
      throw const FormatException(
        'Axion Family GLB has no renderable family geometry.',
      );
    }
    final sourceFeature = imported.document.features.last;
    final meshParameters = <String, Object?>{
      ...sourceFeature.parameters,
      'sourceFormat': '$schemaName.v$schemaVersion',
      'sourceFileName': File(geometryPath).uri.pathSegments.last,
      'sourceManifestPath': manifestPath,
      'sourceFamilyId': familyId,
      'sourceFamilyKind': familyKind,
      'sourceGeometryUri': geometryUri,
    };

    final typeValues = <String, Map<String, Object?>>{};
    final semanticDefaults = _asMap(manifest['semanticParameters']) ?? {};
    final profile = _asMap(manifest['familyProfile']);
    final semanticKeys = <String>{};
    final profileParameters = profile?['parameters'];
    if (profileParameters is List) {
      for (final rawParameter in profileParameters) {
        final parameter = rawParameter.toString().trim();
        if (parameter.isNotEmpty) semanticKeys.add(parameter);
      }
    }
    for (final key in semanticDefaults.keys) {
      final parameter = key.toString().trim();
      if (parameter.isNotEmpty) semanticKeys.add(parameter);
    }

    for (final entry in rawTypes.entries) {
      final typeName = entry.key.toString().trim();
      if (typeName.isEmpty) {
        throw const FormatException(
            'Axion Family package contains an empty type name.');
      }
      if (typeValues.containsKey(typeName)) {
        throw FormatException(
            'Axion Family package contains duplicate type "$typeName".');
      }
      final rawType = _asMap(entry.value);
      if (rawType == null) {
        throw FormatException('Axion Family type "$typeName" is invalid.');
      }
      final typeDimensions = _requiredDimensions(rawType);
      final values = <String, Object?>{
        'width': typeDimensions.width,
        'depth': typeDimensions.depth,
        'height': typeDimensions.height,
      };
      final semantic = _asMap(rawType['semanticParameters']);
      if (semantic != null) {
        for (final key in semantic.keys) {
          final parameter = key.toString().trim();
          if (parameter.isEmpty) continue;
          semanticKeys.add(parameter);
          values[parameter] = semantic[key];
        }
      }
      typeValues[typeName] = values;
    }
    if (!typeValues.containsKey(activeType)) {
      throw FormatException(
        'Axion Family activeType "$activeType" is not present in types.',
      );
    }

    final activeValues = typeValues[activeType]!;
    final parameters = <FamilyParameterDefinition>[
      FamilyParameterDefinition(
        id: 'width',
        label: 'Overall width',
        kind: FamilyParameterKind.length,
        defaultValue: dimensions.width,
        minimum: 0.001,
      ),
      FamilyParameterDefinition(
        id: 'depth',
        label: 'Overall depth',
        kind: FamilyParameterKind.length,
        defaultValue: dimensions.depth,
        minimum: 0.001,
      ),
      FamilyParameterDefinition(
        id: 'height',
        label: 'Overall height',
        kind: FamilyParameterKind.length,
        defaultValue: dimensions.height,
        minimum: 0.001,
      ),
    ];
    for (final parameterId in semanticKeys) {
      if (parameterId == 'width' ||
          parameterId == 'depth' ||
          parameterId == 'height') {
        continue;
      }
      final sample = activeValues[parameterId] ?? semanticDefaults[parameterId];
      final kind = _parameterKind(parameterId, sample);
      parameters.add(
        FamilyParameterDefinition(
          id: parameterId,
          label: _labelForParameter(parameterId),
          kind: kind,
          defaultValue: _safeDefault(sample, kind),
        ),
      );
    }

    final types = <FamilyTypeDefinition>[
      for (final entry in typeValues.entries)
        FamilyTypeDefinition(
          id: entry.key,
          name: entry.key,
          values: <String, Object?>{
            ...entry.value,
            for (final parameterId in semanticKeys)
              if (parameterId != 'width' &&
                  parameterId != 'depth' &&
                  parameterId != 'height' &&
                  !entry.value.containsKey(parameterId) &&
                  semanticDefaults.containsKey(parameterId))
                parameterId: semanticDefaults[parameterId],
          },
        ),
    ];

    final familyName = name.trim();
    final feature = FamilyFeature(
      id: 'feature-imported-axion-glb',
      kind: FamilyFeatureKind.freeformMesh,
      label: 'Imported $familyKind mesh · $activeType',
      parameters: meshParameters,
    );
    final document = FamilyDocument(
      id: familyId,
      name: familyName,
      category: _categoryForFamilyKind(familyKind),
      description: 'Imported Axion Family Creator package v$schemaVersion. '
          'Active baked GLB: $geometryUri.',
      parameters: List<FamilyParameterDefinition>.unmodifiable(parameters),
      types: List<FamilyTypeDefinition>.unmodifiable(types),
      features: <FamilyFeature>[feature],
    );

    // Validate at the boundary so a package cannot enter the library in a
    // state that behaves differently from a native .bimfamily asset.
    final validation = FamilyDocumentValidator.validate(document);
    if (!validation.isValid) {
      throw FormatException(
        'Axion Family package could not be adapted: '
        '${validation.errors.join('; ')}',
      );
    }
    return document;
  }

  static String _activeGeometryUri(
    Map<String, Object?> manifest, {
    required String activeType,
  }) {
    final variants = _asMap(manifest['geometryVariants']);
    if (variants != null) {
      if (variants.isEmpty) {
        throw const FormatException(
          'Axion Family geometryVariants must not be empty.',
        );
      }
      final activeVariant = _asMap(variants[activeType]);
      if (activeVariant == null) {
        throw FormatException(
          'Axion Family geometryVariants has no active type "$activeType".',
        );
      }
      if (activeVariant['baked'] != true || activeVariant['primary'] != true) {
        throw FormatException(
          'Axion Family active geometry variant "$activeType" must be baked and primary.',
        );
      }
      final strategy = _asMap(manifest['geometryStrategy']);
      final expectedMode =
          variants.length > 1 ? 'BAKED_TYPE_VARIANTS' : 'BAKED_ACTIVE_TYPE';
      if (strategy == null ||
          strategy['mode'] != expectedMode ||
          strategy['activeType'] != activeType ||
          strategy['variantCount'] != variants.length) {
        throw const FormatException(
          'Axion Family geometryStrategy does not match geometryVariants.',
        );
      }
      final variantUri = activeVariant['uri']?.toString().trim();
      if (variantUri != null && variantUri.isNotEmpty) return variantUri;
      throw FormatException(
        'Axion Family active geometry variant "$activeType" has no URI.',
      );
    }

    final lods = _asMap(manifest['geometryLods']);
    final lod0 = lods == null ? null : _asMap(lods['LOD0']);
    final lodUri = lod0?['uri']?.toString().trim();
    if (lodUri != null && lodUri.isNotEmpty) return lodUri;

    throw FormatException(
      'Axion Family package has no baked geometry for activeType "$activeType".',
    );
  }

  static Future<String> _resolvePackageAsset(
    String manifestPath,
    String uri,
  ) async {
    final normalized = uri.replaceAll('\\', '/').trim();
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        RegExp(r'^[A-Za-z]:/').hasMatch(normalized) ||
        normalized.contains('\u0000')) {
      throw FormatException('Unsafe Axion Family asset URI: $uri');
    }
    final parts =
        normalized.split('/').where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty || parts.any((part) => part == '.' || part == '..')) {
      throw FormatException('Unsafe Axion Family asset URI: $uri');
    }
    final manifestFile = File(manifestPath);
    final packageRoot = await manifestFile.parent.resolveSymbolicLinks();
    final candidate = File(
      <String>[packageRoot, ...parts].join(Platform.pathSeparator),
    );
    if (!await candidate.exists()) {
      throw FormatException('Missing Axion Family asset: $normalized');
    }
    final resolved = await candidate.resolveSymbolicLinks();
    final root = Directory(packageRoot).path;
    final rootPrefix = root.endsWith(Platform.pathSeparator)
        ? root
        : '$root${Platform.pathSeparator}';
    if (resolved != root && !resolved.startsWith(rootPrefix)) {
      throw FormatException('Axion Family asset escapes its package: $uri');
    }
    return resolved;
  }

  static FamilyCategory _categoryForFamilyKind(String familyKind) {
    return switch (familyKind) {
      'SOFA' || 'TABLE' || 'CHAIR' || 'BED' => FamilyCategory.furniture,
      'CABINET' ||
      'WARDROBE' ||
      'SHELF' ||
      'KITCHEN_BASE' ||
      'KITCHEN_WALL' =>
        FamilyCategory.casework,
      'DOOR' => FamilyCategory.door,
      'WINDOW' => FamilyCategory.window,
      'STAIR' => FamilyCategory.stair,
      'STRUCTURAL' => FamilyCategory.structural,
      _ => FamilyCategory.genericModel,
    };
  }

  static FamilyParameterKind _parameterKind(String id, Object? sample) {
    final normalized = id.toLowerCase();
    if (normalized.contains('angle') || normalized.endsWith('rotation')) {
      return FamilyParameterKind.angle;
    }
    if (sample is bool) return FamilyParameterKind.boolean;
    if (sample is String && double.tryParse(sample) == null) {
      return FamilyParameterKind.text;
    }
    const lengthHints = <String>{
      'width',
      'depth',
      'height',
      'thickness',
      'diameter',
      'radius',
      'length',
      'run',
      'rise',
      'tread',
      'riser',
      'sill',
      'offset',
      'clearance',
      'elevation',
      'size',
    };
    if (lengthHints.any(normalized.contains)) return FamilyParameterKind.length;
    if (sample is num || double.tryParse(sample?.toString() ?? '') != null) {
      return FamilyParameterKind.number;
    }
    return FamilyParameterKind.text;
  }

  static Object _safeDefault(Object? value, FamilyParameterKind kind) {
    switch (kind) {
      case FamilyParameterKind.boolean:
        return value is bool ? value : false;
      case FamilyParameterKind.text:
      case FamilyParameterKind.material:
        final text = value?.toString().trim() ?? '';
        return text.isEmpty ? 'Imported' : text;
      case FamilyParameterKind.length:
        final number = _finiteNumber(value);
        return number != null && number > 0.0 ? number : 0.001;
      case FamilyParameterKind.number:
      case FamilyParameterKind.angle:
        final number = _finiteNumber(value);
        return number ?? 0.0;
    }
  }

  static String _labelForParameter(String id) {
    final words = id.replaceAll('_', ' ').replaceAll('-', ' ').trim();
    if (words.isEmpty) return id;
    return words
        .split(RegExp(r'\s+'))
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  static ({double width, double depth, double height}) _requiredDimensions(
    Object? raw,
  ) {
    final map = _asMap(raw);
    final width = _positiveNumber(map?['width']);
    final depth = _positiveNumber(map?['depth']);
    final height = _positiveNumber(map?['height']);
    if (width == null || depth == null || height == null) {
      throw const FormatException(
        'Axion Family dimensions must contain positive width, depth and height.',
      );
    }
    return (width: width, depth: depth, height: height);
  }

  static String _requiredString(Map<String, Object?> data, String key) {
    final value = data[key]?.toString().trim() ?? '';
    if (value.isEmpty) throw FormatException('Axion Family $key is required.');
    return value;
  }

  static Map<String, Object?>? _asMap(Object? value) {
    if (value is! Map) return null;
    return value.cast<String, Object?>();
  }

  static double? _finiteNumber(Object? value) {
    final number = value is num ? value.toDouble() : double.tryParse('$value');
    return number != null && number.isFinite ? number : null;
  }

  static double? _positiveNumber(Object? value) {
    final number = _finiteNumber(value);
    return number != null && number > 0.0 ? number : null;
  }
}
