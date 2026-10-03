class FbxNode {
  FbxNode({
    required this.name,
    List<Object?>? properties,
    List<FbxNode>? children,
  })  : properties = properties ?? <Object?>[],
        children = children ?? <FbxNode>[];

  final String name;
  final List<Object?> properties;
  final List<FbxNode> children;

  FbxNode? child(String childName) {
    final target = childName.toLowerCase();
    for (final c in children) {
      if (c.name.toLowerCase() == target) return c;
    }
    return null;
  }

  List<FbxNode> childrenNamed(String childName) {
    final target = childName.toLowerCase();
    return children
        .where((c) => c.name.toLowerCase() == target)
        .toList(growable: false);
  }

  T? propertyAt<T>(int index) {
    if (index < 0 || index >= properties.length) return null;
    final value = properties[index];
    if (value is T) return value;
    if (T == double && value is num) return value.toDouble() as T;
    if (T == int && value is num) return value.toInt() as T;
    if (T == String) return value.toString() as T;
    return null;
  }

  String? stringProperty(int index) => propertyAt<String>(index);
  int? intProperty(int index) => propertyAt<int>(index);
  double? doubleProperty(int index) => propertyAt<double>(index);

  List<double> floatArray({int propertyIndex = 0}) {
    if (propertyIndex < properties.length) {
      final prop = properties[propertyIndex];
      if (prop is List<double>) return prop;
      if (prop is List) {
        return prop.map((e) => (e as num).toDouble()).toList(growable: false);
      }
    }
    final aChild = child('a');
    if (aChild != null) {
      return aChild.properties
          .map((e) => (e as num).toDouble())
          .toList(growable: false);
    }
    return const <double>[];
  }

  List<int> intArray({int propertyIndex = 0}) {
    if (propertyIndex < properties.length) {
      final prop = properties[propertyIndex];
      if (prop is List<int>) return prop;
      if (prop is List) {
        return prop.map((e) => (e as num).toInt()).toList(growable: false);
      }
    }
    final aChild = child('a');
    if (aChild != null) {
      return aChild.properties
          .map((e) => (e as num).toInt())
          .toList(growable: false);
    }
    return const <int>[];
  }

  @override
  String toString() =>
      'FbxNode($name, props: ${properties.length}, children: ${children.length})';
}
