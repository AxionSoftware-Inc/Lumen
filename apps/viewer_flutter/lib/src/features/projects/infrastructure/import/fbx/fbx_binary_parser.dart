import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'fbx_node.dart';

class FbxBinaryParser {
  FbxBinaryParser(this._bytes) : _byteData = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _byteData;
  int _offset = 0;
  int _version = 0;
  bool _is64Bit = false;

  static bool isBinaryFbx(Uint8List bytes) {
    if (bytes.length < 27) return false;
    const magic = 'Kaydara FBX Binary  \x00';
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic.codeUnitAt(i)) return false;
    }
    return bytes[21] == 0x1a && bytes[22] == 0x00;
  }

  FbxNode parse() {
    if (!isBinaryFbx(_bytes)) {
      throw const FormatException('Not a valid binary FBX file.');
    }
    _version = _byteData.getUint32(23, Endian.little);
    _is64Bit = _version >= 7500;
    _offset = 27;

    final rootChildren = <FbxNode>[];
    while (_offset < _bytes.length) {
      final node = _readNode();
      if (node == null) break;
      rootChildren.add(node);
    }

    return FbxNode(name: 'Root', children: rootChildren);
  }

  FbxNode? _readNode() {
    if (_offset >= _bytes.length) return null;

    final int endOffset;
    final int numProperties;
    final int propertyListLen;
    final int nameLen;

    if (_is64Bit) {
      if (_offset + 25 > _bytes.length) return null;
      endOffset = _byteData.getUint64(_offset, Endian.little);
      numProperties = _byteData.getUint64(_offset + 8, Endian.little);
      propertyListLen = _byteData.getUint64(_offset + 16, Endian.little);
      nameLen = _bytes[_offset + 24];
      _offset += 25;
    } else {
      if (_offset + 13 > _bytes.length) return null;
      endOffset = _byteData.getUint32(_offset, Endian.little);
      numProperties = _byteData.getUint32(_offset + 4, Endian.little);
      propertyListLen = _byteData.getUint32(_offset + 8, Endian.little);
      nameLen = _bytes[_offset + 12];
      _offset += 13;
    }

    // A null record with all zeros terminates the child list of a node.
    if (endOffset == 0 && numProperties == 0 && propertyListLen == 0 && nameLen == 0) {
      return null;
    }

    if (_offset + nameLen > _bytes.length) {
      throw const FormatException('FBX binary node name extends past file buffer.');
    }

    final name = utf8.decode(_bytes.sublist(_offset, _offset + nameLen), allowMalformed: true);
    _offset += nameLen;

    final properties = <Object?>[];
    for (var i = 0; i < numProperties; i++) {
      properties.add(_readProperty());
    }

    final children = <FbxNode>[];
    if (_offset < endOffset) {
      while (_offset < endOffset) {
        final child = _readNode();
        if (child == null) {
          // Reached null sentinel record within this node's scope.
          break;
        }
        children.add(child);
      }
    }

    // Ensure offset matches endOffset (skip padding if any).
    if (_offset < endOffset && endOffset <= _bytes.length) {
      _offset = endOffset;
    }

    return FbxNode(name: name, properties: properties, children: children);
  }

  Object? _readProperty() {
    if (_offset >= _bytes.length) return null;
    final typeCode = String.fromCharCode(_bytes[_offset]);
    _offset += 1;

    switch (typeCode) {
      case 'Y': // 16-bit signed int
        final value = _byteData.getInt16(_offset, Endian.little);
        _offset += 2;
        return value;
      case 'C': // 1-bit boolean
        final value = _bytes[_offset] != 0;
        _offset += 1;
        return value;
      case 'I': // 32-bit signed int
        final value = _byteData.getInt32(_offset, Endian.little);
        _offset += 4;
        return value;
      case 'F': // 32-bit float
        final value = _byteData.getFloat32(_offset, Endian.little);
        _offset += 4;
        return value.toDouble();
      case 'D': // 64-bit float
        final value = _byteData.getFloat64(_offset, Endian.little);
        _offset += 8;
        return value;
      case 'L': // 64-bit signed int
        final value = _byteData.getInt64(_offset, Endian.little);
        _offset += 8;
        return value;
      case 'R': // Raw binary
        final length = _byteData.getUint32(_offset, Endian.little);
        _offset += 4;
        final data = _bytes.sublist(_offset, _offset + length);
        _offset += length;
        return data;
      case 'S': // String
        final length = _byteData.getUint32(_offset, Endian.little);
        _offset += 4;
        final str = utf8.decode(_bytes.sublist(_offset, _offset + length), allowMalformed: true);
        _offset += length;
        return str;

      // Array types:
      case 'f':
      case 'd':
      case 'l':
      case 'i':
      case 'b':
        return _readArray(typeCode);

      default:
        throw FormatException('Unknown FBX property type code: $typeCode at offset $_offset');
    }
  }

  Object _readArray(String typeCode) {
    final arrayLength = _byteData.getUint32(_offset, Endian.little);
    final encoding = _byteData.getUint32(_offset + 4, Endian.little);
    final compressedLength = _byteData.getUint32(_offset + 8, Endian.little);
    _offset += 12;

    final Uint8List payload;
    if (encoding == 1) {
      final compressedData = _bytes.sublist(_offset, _offset + compressedLength);
      _offset += compressedLength;
      payload = Uint8List.fromList(zlib.decode(compressedData));
    } else {
      final elementSize = _elementSize(typeCode);
      final rawByteLen = arrayLength * elementSize;
      payload = _bytes.sublist(_offset, _offset + rawByteLen);
      _offset += rawByteLen;
    }

    final dataView = ByteData.sublistView(payload);
    switch (typeCode) {
      case 'f':
        final list = List<double>.filled(arrayLength, 0.0);
        for (var i = 0; i < arrayLength; i++) {
          list[i] = dataView.getFloat32(i * 4, Endian.little).toDouble();
        }
        return list;
      case 'd':
        final list = List<double>.filled(arrayLength, 0.0);
        for (var i = 0; i < arrayLength; i++) {
          list[i] = dataView.getFloat64(i * 8, Endian.little);
        }
        return list;
      case 'i':
        final list = List<int>.filled(arrayLength, 0);
        for (var i = 0; i < arrayLength; i++) {
          list[i] = dataView.getInt32(i * 4, Endian.little);
        }
        return list;
      case 'l':
        final list = List<int>.filled(arrayLength, 0);
        for (var i = 0; i < arrayLength; i++) {
          list[i] = dataView.getInt64(i * 8, Endian.little);
        }
        return list;
      case 'b':
        final list = List<int>.filled(arrayLength, 0);
        for (var i = 0; i < arrayLength; i++) {
          list[i] = payload[i];
        }
        return list;
      default:
        return const <Object?>[];
    }
  }

  int _elementSize(String typeCode) {
    switch (typeCode) {
      case 'f':
      case 'i':
        return 4;
      case 'd':
      case 'l':
        return 8;
      case 'b':
        return 1;
      default:
        return 1;
    }
  }
}
