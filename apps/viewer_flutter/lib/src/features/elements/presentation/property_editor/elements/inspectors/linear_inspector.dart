part of '../../property_editor.dart';

Widget _buildLinearInspector(_ObjectInspectorContext context) {
  final kind = context.object.kindKey;
  if (context.object.elementId != null &&
      (kind == 'column' || kind == 'beam')) {
    return StructuralInspectorSection(
      key: ValueKey<String>(
        'structural-${context.object.elementId}-$kind',
      ),
      object: context.object,
      scene: context.scene,
      units: context.units,
      commands: context.commands,
      onApplied: context.onApplied,
    );
  }
  return _buildLinearInspectorFromParameters(
    context,
    LinearElementParameters.fromObject(context.object),
  );
}

Widget _buildLinearInspectorFromParameters(
  _ObjectInspectorContext context,
  LinearElementParameters parameters,
) {
  final level = context.scene.levelById(context.object.levelId);
  final familyName = elementParameterText(
    context.object,
    'property.family_name',
  );
  final familyType = elementParameterText(
    context.object,
    'property.family_type_name',
  );
  final isColumn = context.object.kindKey == 'column';
  final rows = <String, String>{
    if (familyName != null) 'Family': familyName,
    if (familyType != null) 'Type': familyType,
    'Qavat (Level)': level?.name ??
        (context.object.levelId != null ? 'Qavat ${context.object.levelId}' : '-'),
    if (isColumn) ...<String, String>{
      'Kengligi (${context.units.lengthSymbol})': parameters.widthMeters == null
          ? '-'
          : context.units.formatLength(parameters.widthMeters!),
      'Chuqurligi (${context.units.lengthSymbol})': parameters.depthMeters == null
          ? '-'
          : context.units.formatLength(parameters.depthMeters!),
    },
    'Balandligi (${context.units.lengthSymbol})': parameters.heightMeters == null
        ? '-'
        : context.units.formatLength(parameters.heightMeters!),
    if (!isColumn)
      'Uzunligi (${context.units.lengthSymbol})': parameters.lengthMeters == null
          ? '-'
          : context.units.formatLength(parameters.lengthMeters!),
  };
  return _ReadOnlyObjectSection(
    object: context.object,
    title: isColumn ? 'Ustun sozlamalari' : 'Balka sozlamalari',
    rows: rows,
  );
}
