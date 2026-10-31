import 'dart:convert';
import 'bcf_models.dart';

/// Serialization service for exporting and importing BCF topics.
///
/// Supports buildingSMART BCF 2.1 / 3.0 compatible JSON interchange
/// format, preserving camera positions, pin annotations, author details,
/// and discussion threads.
class BcfSerializationService {
  const BcfSerializationService();

  /// Converts a list of BCF topics into an indented JSON string.
  static String exportToJson(List<BcfTopic> topics) {
    final payload = {
      'format': 'BCF-JSON',
      'version': '3.0',
      'exported_at': DateTime.now().toIso8601String(),
      'topic_count': topics.length,
      'topics': topics.map((t) => t.toJson()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Parses a JSON string into a list of BCF topics.
  static List<BcfTopic> importFromJson(String rawJson) {
    try {
      final decoded = json.decode(rawJson);
      if (decoded is List) {
        return decoded
            .map((item) => BcfTopic.fromJson(item as Map<String, dynamic>))
            .toList();
      } else if (decoded is Map<String, dynamic>) {
        final topicsList = decoded['topics'];
        if (topicsList is List) {
          return topicsList
              .map((item) => BcfTopic.fromJson(item as Map<String, dynamic>))
              .toList();
        }
      }
    } catch (_) {
      // Return empty list on parse error
    }
    return [];
  }
}
