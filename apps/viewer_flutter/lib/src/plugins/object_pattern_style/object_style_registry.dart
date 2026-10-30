import 'package:flutter/foundation.dart';

import 'object_pattern_style.dart';

/// Central reactive registry managing customized colors and patterns for BIM elements.
///
/// Decoupled from the geometry kernel and authoring databases.
/// Can be wired into any Viewport painter, Inspector panel, or exported to JSON.
class ObjectStyleRegistry extends ChangeNotifier {
  ObjectStyleRegistry({
    Map<String, ObjectPatternStyle>? initialOverrides,
    Map<String, ObjectPatternStyle>? kindDefaults,
  })  : _overrides = Map<String, ObjectPatternStyle>.of(initialOverrides ?? {}),
        _kindDefaults = Map<String, ObjectPatternStyle>.of(kindDefaults ?? {});

  /// Custom styles explicitly assigned to specific elements by ID.
  final Map<String, ObjectPatternStyle> _overrides;

  /// Default styles applied by semantic kind (e.g., 'wall', 'roof', 'floor').
  final Map<String, ObjectPatternStyle> _kindDefaults;

  /// Immutable view of active element overrides.
  Map<String, ObjectPatternStyle> get overrides =>
      Map<String, ObjectPatternStyle>.unmodifiable(_overrides);

  /// Immutable view of active kind defaults.
  Map<String, ObjectPatternStyle> get kindDefaults =>
      Map<String, ObjectPatternStyle>.unmodifiable(_kindDefaults);

  /// Checks whether an element has an explicit user style override.
  bool hasCustomStyle(String elementId) => _overrides.containsKey(elementId);

  /// Retrieves the explicit override for an element, if any.
  ObjectPatternStyle? getStyle(String elementId) => _overrides[elementId];

  /// Resolves the effective style: checks element override first, then category/kind default.
  ObjectPatternStyle? getEffectiveStyle({
    String? elementId,
    String? kindKey,
  }) {
    if (elementId != null && _overrides.containsKey(elementId)) {
      return _overrides[elementId];
    }
    if (kindKey != null && _kindDefaults.containsKey(kindKey)) {
      return _kindDefaults[kindKey];
    }
    return null;
  }

  /// Assigns or updates the style for a specific element.
  void setStyle(String elementId, ObjectPatternStyle style) {
    if (_overrides[elementId] == style) return;
    _overrides[elementId] = style;
    notifyListeners();
  }

  /// Clears the custom style for a specific element.
  void clearStyle(String elementId) {
    if (!_overrides.containsKey(elementId)) return;
    _overrides.remove(elementId);
    notifyListeners();
  }

  /// Sets a category-wide default style for an element kind (e.g. 'roof', 'floor', 'wall').
  void setKindDefault(String kindKey, ObjectPatternStyle style) {
    if (_kindDefaults[kindKey] == style) return;
    _kindDefaults[kindKey] = style;
    notifyListeners();
  }

  /// Clears the category-wide default style for an element kind.
  void clearKindDefault(String kindKey) {
    if (!_kindDefaults.containsKey(kindKey)) return;
    _kindDefaults.remove(kindKey);
    notifyListeners();
  }

  /// Clears all element overrides and category defaults.
  void clearAll() {
    if (_overrides.isEmpty && _kindDefaults.isEmpty) return;
    _overrides.clear();
    _kindDefaults.clear();
    notifyListeners();
  }

  /// Exports registry state to a serializable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'overrides': {
          for (final entry in _overrides.entries)
            entry.key: entry.value.toJson(),
        },
        'kind_defaults': {
          for (final entry in _kindDefaults.entries)
            entry.key: entry.value.toJson(),
        },
      };

  /// Restores registry state from JSON.
  void loadFromJson(Map<String, Object?> json) {
    _overrides.clear();
    _kindDefaults.clear();

    final rawOverrides = json['overrides'];
    if (rawOverrides is Map) {
      for (final entry in rawOverrides.entries) {
        final style = ObjectPatternStyle.fromJson(entry.value);
        if (style != null) {
          _overrides[entry.key.toString()] = style;
        }
      }
    }

    final rawDefaults = json['kind_defaults'];
    if (rawDefaults is Map) {
      for (final entry in rawDefaults.entries) {
        final style = ObjectPatternStyle.fromJson(entry.value);
        if (style != null) {
          _kindDefaults[entry.key.toString()] = style;
        }
      }
    }

    notifyListeners();
  }
}
