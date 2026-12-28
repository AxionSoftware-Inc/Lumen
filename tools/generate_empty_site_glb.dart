import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

Uint8List packGlb(Map<String, dynamic> root, Uint8List bin) {
  final jsonBytes = Uint8List.fromList(utf8.encode(jsonEncode(root)));
  final jsonPad = (4 - jsonBytes.length % 4) % 4;
  final binPad = (4 - bin.length % 4) % 4;
  final jsonLength = jsonBytes.length + jsonPad;
  final binLength = bin.length + binPad;
  final total = 12 + 8 + jsonLength + 8 + binLength;
  final out = Uint8List(total);
  final data = ByteData.sublistView(out);
  data.setUint32(0, 0x46546c67, Endian.little);
  data.setUint32(4, 2, Endian.little);
  data.setUint32(8, total, Endian.little);
  data.setUint32(12, jsonLength, Endian.little);
  data.setUint32(16, 0x4e4f534a, Endian.little);
  out.setRange(20, 20 + jsonBytes.length, jsonBytes);
  for (var i = jsonBytes.length; i < jsonLength; i++) out[20 + i] = 0x20;
  final binHeader = 20 + jsonLength;
  data.setUint32(binHeader, binLength, Endian.little);
  data.setUint32(binHeader + 4, 0x004e4942, Endian.little);
  out.setRange(binHeader + 8, binHeader + 8 + bin.length, bin);
  return out;
}

void main(List<String> args) {
  final output = File(
    args.isEmpty
        ? 'apps/viewer_flutter/assets/visualization/empty_site.glb'
        : args[0],
  );
  final positions = <double>[
    -0.04,
    0,
    -0.04,
    0.04,
    0,
    -0.04,
    0.04,
    0,
    0.04,
    -0.04,
    0,
    0.04,
  ];
  final normals = <double>[0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0];
  final uvs = <double>[0, 0, 1, 0, 1, 1, 0, 1];
  final indices = <int>[0, 2, 1, 0, 3, 2];
  final bytes = BytesBuilder(copy: false);
  final views = <Map<String, dynamic>>[];

  void align() {
    while (bytes.length % 4 != 0) bytes.addByte(0);
  }

  int addFloats(List<double> values) {
    align();
    final offset = bytes.length;
    bytes.add(Float32List.fromList(values).buffer.asUint8List());
    views.add({
      'buffer': 0,
      'byteOffset': offset,
      'byteLength': values.length * 4,
      'target': 34962,
    });
    return views.length - 1;
  }

  align();
  final indexOffset = bytes.length;
  bytes.add(Uint16List.fromList(indices).buffer.asUint8List());
  views.add({
    'buffer': 0,
    'byteOffset': indexOffset,
    'byteLength': indices.length * 2,
    'target': 34963,
  });
  final indexView = views.length - 1;
  final posView = addFloats(positions);
  final normView = addFloats(normals);
  final uvView = addFloats(uvs);
  final bin = bytes.toBytes();
  final root = <String, dynamic>{
    'asset': {'version': '2.0', 'generator': 'Lumen Empty Site'},
    'scene': 0,
    'scenes': [
      {
        'nodes': [0],
      },
    ],
    'nodes': [
      {'name': 'EmptySiteGround', 'mesh': 0},
    ],
    'meshes': [
      {
        'name': 'EmptySiteGround',
        'primitives': [
          {
            'attributes': {'POSITION': 0, 'NORMAL': 1, 'TEXCOORD_0': 2},
            'indices': 3,
            'material': 0,
          },
        ],
      },
    ],
    'materials': [
      {
        'name': 'Empty Site Ground',
        'doubleSided': true,
        // The renderer supplies the real procedural site plane, grass and trees.
        // Keep this tiny bounds-only mesh transparent so it does not appear as a
        // green square above that plane while still giving the camera a valid
        // one-metre scene envelope.
        'alphaMode': 'BLEND',
        'pbrMetallicRoughness': {
          'baseColorFactor': [0.12, 0.18, 0.055, 0.0],
          'metallicFactor': 0.0,
          'roughnessFactor': 0.96,
        },
      },
    ],
    'accessors': [
      {
        'bufferView': posView,
        'componentType': 5126,
        'count': 4,
        'type': 'VEC3',
        'min': [-0.04, 0, -0.04],
        'max': [0.04, 0, 0.04],
      },
      {
        'bufferView': normView,
        'componentType': 5126,
        'count': 4,
        'type': 'VEC3',
      },
      {'bufferView': uvView, 'componentType': 5126, 'count': 4, 'type': 'VEC2'},
      {
        'bufferView': indexView,
        'componentType': 5123,
        'count': 6,
        'type': 'SCALAR',
        'min': [0],
        'max': [3],
      },
    ],
    'bufferViews': views,
    'buffers': [
      {'byteLength': bin.length},
    ],
  };
  output.parent.createSync(recursive: true);
  output.writeAsBytesSync(packGlb(root, bin), flush: true);
  stdout.writeln('Wrote ${output.path} (${output.lengthSync()} bytes)');
}
