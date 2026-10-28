import 'dart:convert';
import 'dart:io';

void main() {
  const recoveryPath =
      '/Users/macbookpro/Library/Containers/com.example.viewerFlutter/Data/Library/Application Support/TabletBIM/3-storey_starter_building.tbe.recovery.1792429667431509.json';
  final json = jsonDecode(File(recoveryPath).readAsStringSync()) as Map<String, dynamic>;
  final doc = json['document'] as Map<String, dynamic>;
  final elements = doc['elements'] as List<dynamic>? ?? [];
  final kinds = <String, int>{};
  for (final el in elements) {
    if (el is Map<String, dynamic>) {
      final kind = el['kind'] ?? el['element_type'] ?? el['category'] ?? el.keys.join(',');
      kinds[kind.toString()] = (kinds[kind.toString()] ?? 0) + 1;
    }
  }
  print('Total elements: ${elements.length}');
  print('Element kinds: $kinds');
}
