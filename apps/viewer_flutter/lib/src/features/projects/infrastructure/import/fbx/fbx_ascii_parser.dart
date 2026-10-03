import 'fbx_node.dart';

class FbxAsciiParser {
  FbxAsciiParser(this._source);

  final String _source;
  int _pos = 0;

  FbxNode parse() {
    final rootChildren = <FbxNode>[];
    _skipWhitespaceAndComments();
    while (_pos < _source.length) {
      final node = _readNode();
      if (node != null) {
        rootChildren.add(node);
      }
      _skipWhitespaceAndComments();
    }
    return FbxNode(name: 'Root', children: rootChildren);
  }

  FbxNode? _readNode() {
    _skipWhitespaceAndComments();
    if (_pos >= _source.length) return null;

    final name = _readIdentifier();
    if (name.isEmpty) return null;

    _skipWhitespaceAndComments();
    if (_pos < _source.length && _source[_pos] == ':') {
      _pos++; // skip ':'
    }

    final properties = <Object?>[];
    var hasBrace = false;

    // Read properties until newline, '{', or '}'
    while (_pos < _source.length) {
      _skipInlineWhitespace();
      if (_pos >= _source.length) break;

      final char = _source[_pos];
      if (char == '\n' || char == '\r') {
        _pos++;
        _skipWhitespaceAndComments();
        if (_pos < _source.length && _source[_pos] == '{') {
          _pos++;
          hasBrace = true;
        }
        break;
      }
      if (char == ';') {
        _skipComment();
        continue;
      }
      if (char == '{') {
        _pos++;
        hasBrace = true;
        break;
      }
      if (char == '}') {
        break;
      }
      if (char == ',') {
        _pos++;
        continue;
      }

      final prop = _readPropertyValue();
      if (prop != null) {
        properties.add(prop);
      }
    }

    final children = <FbxNode>[];
    if (hasBrace) {
      _skipWhitespaceAndComments();
      while (_pos < _source.length) {
        if (_source[_pos] == '}') {
          _pos++;
          break;
        }
        final child = _readNode();
        if (child != null) {
          children.add(child);
        }
        _skipWhitespaceAndComments();
      }
    }

    return FbxNode(name: name, properties: properties, children: children);
  }

  Object? _readPropertyValue() {
    _skipInlineWhitespace();
    if (_pos >= _source.length) return null;

    final char = _source[_pos];
    if (char == '"') {
      return _readString();
    }
    if (char == '*' && _pos + 1 < _source.length && _isDigit(_source.codeUnitAt(_pos + 1))) {
      // e.g. *24 (count indicator for arrays)
      _pos++;
      return _readNumber();
    }

    // Number or identifier
    final start = _pos;
    while (_pos < _source.length) {
      final c = _source[_pos];
      if (c == ',' || c == '{' || c == '}' || c == '\n' || c == '\r' || c == ';' || c == ' ' || c == '\t') {
        break;
      }
      _pos++;
    }

    final token = _source.substring(start, _pos).trim();
    if (token.isEmpty) return null;

    final numValue = num.tryParse(token);
    if (numValue != null) {
      return numValue is int ? numValue : numValue.toDouble();
    }
    return token;
  }

  String _readIdentifier() {
    final start = _pos;
    while (_pos < _source.length) {
      final code = _source.codeUnitAt(_pos);
      if (_isIdentifierChar(code)) {
        _pos++;
      } else {
        break;
      }
    }
    return _source.substring(start, _pos).trim();
  }

  String _readString() {
    _pos++; // skip opening quote
    final buffer = StringBuffer();
    while (_pos < _source.length) {
      final char = _source[_pos++];
      if (char == '"') break;
      if (char == '\\' && _pos < _source.length) {
        buffer.write(_source[_pos++]);
      } else {
        buffer.write(char);
      }
    }
    return buffer.toString();
  }

  num? _readNumber() {
    final start = _pos;
    while (_pos < _source.length) {
      final code = _source.codeUnitAt(_pos);
      if (_isDigit(code) || code == 0x2D || code == 0x2E || code == 0x65 || code == 0x45) { // -, ., e, E
        _pos++;
      } else {
        break;
      }
    }
    final str = _source.substring(start, _pos);
    return num.tryParse(str);
  }

  void _skipInlineWhitespace() {
    while (_pos < _source.length) {
      final c = _source[_pos];
      if (c == ' ' || c == '\t') {
        _pos++;
      } else {
        break;
      }
    }
  }

  void _skipWhitespaceAndComments() {
    while (_pos < _source.length) {
      final c = _source[_pos];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
        _pos++;
      } else if (c == ';') {
        _skipComment();
      } else {
        break;
      }
    }
  }

  void _skipComment() {
    while (_pos < _source.length && _source[_pos] != '\n' && _source[_pos] != '\r') {
      _pos++;
    }
  }

  bool _isIdentifierChar(int code) {
    return (code >= 0x61 && code <= 0x7A) || // a-z
        (code >= 0x41 && code <= 0x5A) || // A-Z
        (code >= 0x30 && code <= 0x39) || // 0-9
        code == 0x5F || // _
        code == 0x2D; // -
  }

  bool _isDigit(int code) => code >= 0x30 && code <= 0x39;
}
