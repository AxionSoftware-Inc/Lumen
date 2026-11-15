part of '../../property_editor.dart';

Widget _buildRoomInspector(_ObjectInspectorContext context) =>
    _RoomPropertiesSection(
      object: context.object,
      scene: context.scene,
      units: context.units,
      commands: context.commands,
      onApplied: context.onApplied,
    );

class _RoomPropertiesSection extends StatefulWidget {
  const _RoomPropertiesSection({
    required this.object,
    required this.scene,
    required this.units,
    required this.commands,
    required this.onApplied,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;

  @override
  State<_RoomPropertiesSection> createState() => _RoomPropertiesSectionState();
}

class _RoomPropertiesSectionState extends State<_RoomPropertiesSection> {
  late TextEditingController _name;
  late TextEditingController _number;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _readParameters();
  }

  @override
  void didUpdateWidget(covariant _RoomPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId != widget.object.elementId ||
        oldWidget.object.revision != widget.object.revision) {
      _restoreFromObject();
    }
  }

  void _readParameters() {
    final parameters = RoomElementParameters.fromObject(widget.object);
    _name = TextEditingController(text: parameters.name);
    _number = TextEditingController(text: parameters.number);
  }

  void _restoreFromObject() {
    final parameters = RoomElementParameters.fromObject(widget.object);
    _name.text = parameters.name;
    _number.text = parameters.number;
  }

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final roomId = widget.object.elementId;
    if (_busy || roomId == null) return;
    final name = _name.text.trim();
    final number = _number.text.trim();
    if (name.isEmpty) {
      _restoreFromObject();
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await widget.commands.updateRoomName(
        scene: widget.scene,
        roomId: roomId,
        name: name,
        number: number.isEmpty ? null : number,
      );
      if (result.scene != null) {
        await widget.onApplied(result, 'Room properties updated.');
      }
    } catch (_) {
      _restoreFromObject();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final parameters = RoomElementParameters.fromObject(widget.object);
    final level =
        widget.scene.levelById(widget.object.levelId)?.name ?? 'Unassigned';
    final areaText = parameters.areaSquareMeters != null
        ? '${parameters.areaSquareMeters!.toStringAsFixed(2)} m²'
        : '-';
    final perimeterText = parameters.perimeterMeters != null
        ? '${parameters.perimeterMeters!.toStringAsFixed(2)} m'
        : '-';
    final heightText = parameters.heightMeters != null
        ? '${parameters.heightMeters!.toStringAsFixed(2)} m'
        : '-';
    final volumeText = parameters.volumeCubicMeters != null
        ? '${parameters.volumeCubicMeters!.toStringAsFixed(2)} m³'
        : '-';

    return _InspectorCard(
      title: 'Room properties',
      icon: Icons.meeting_room_outlined,
      children: <Widget>[
        _row('Level', level),
        _fieldPair(
          'Room Name',
          _name,
          'Number',
          _number,
          onEditingComplete: _save,
        ),
        _row('Area', areaText),
        _row('Perimeter', perimeterText),
        _row('Unbounded Height', heightText),
        _row('Volume', volumeText),
        _row('Boundary walls', '${parameters.boundaryWallCount}'),
        _sectionLabel('BIM & openBIM (IFC)'),
        _row('IFC Entity', 'IfcSpace'),
        _row('Quantity Set', 'Qto_SpaceBaseQuantities'),
      ],
    );
  }
}
