import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../application/import/ifc_source_inventory.dart';
import '../../application/import/model_import_models.dart';
import 'fbx/fbx_document.dart';

class MeshSourceInventoryReader {
  const MeshSourceInventoryReader();

  Future<IfcSourceInventory> readSource(ModelImportSource source) async {
    final file = File(source.path);
    final ext = source.format.id.toLowerCase();

    if (ext == 'fbx') {
      final bytes = await file.readAsBytes();
      final doc = FbxDocument.fromBytes(bytes, defaultName: source.displayName);
      final products = <IfcSourceProduct>[];
      for (var i = 0; i < doc.elements.length; i++) {
        final elem = doc.elements[i];
        products.add(
          IfcSourceProduct(
            stepId: elem.nodeId != 0 ? elem.nodeId : i + 1,
            entityType: 'FBX_MODEL',
            globalId: elem.name,
          ),
        );
      }
      return IfcSourceInventory(
        assignmentCount: 0,
        physicalProductCount: products.length,
        products: products,
        typeCounts: <String, int>{'FBX_MODEL': products.length},
      );
    }

    if (ext == 'obj') {
      final text = await file.readAsString();
      final lines = text.split(RegExp(r'\r?\n'));
      final objectNames = <String>[];
      var hasFaces = false;
      var currentObj = '';
      for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.startsWith('o ') || line.startsWith('g ')) {
          final name = line.substring(2).trim();
          if (name.isNotEmpty) {
            currentObj = name;
            objectNames.add(name);
          }
        } else if (line.startsWith('f ')) {
          hasFaces = true;
          if (currentObj.isEmpty) {
            currentObj = source.displayName;
            objectNames.add(currentObj);
          }
        }
      }
      final names = objectNames.isEmpty && hasFaces
          ? <String>[source.displayName]
          : objectNames.toSet().toList(growable: false);
      final products = <IfcSourceProduct>[
        for (var i = 0; i < names.length; i++)
          IfcSourceProduct(
            stepId: i + 1,
            entityType: 'OBJ_MODEL',
            globalId: names[i],
          ),
      ];
      return IfcSourceInventory(
        assignmentCount: 0,
        physicalProductCount: products.length,
        products: products,
        typeCounts: <String, int>{'OBJ_MODEL': products.length},
      );
    }

    if (ext == 'gltf' || ext == 'glb') {
      final bytes = await file.readAsBytes();
      var nodeCount = 1;
      try {
        if (source.path.toLowerCase().endsWith('.glb')) {
          if (bytes.length > 20) {
            final header = ByteData.sublistView(bytes);
            final chunkLength = header.getUint32(12, Endian.little);
            final jsonChunk = utf8.decode(bytes.sublist(20, 20 + chunkLength));
            final parsed = jsonDecode(jsonChunk) as Map<String, dynamic>;
            final meshes = parsed['meshes'] as List?;
            if (meshes != null && meshes.isNotEmpty) {
              nodeCount = meshes.length;
            }
          }
        } else {
          final parsed = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
          final meshes = parsed['meshes'] as List?;
          if (meshes != null && meshes.isNotEmpty) {
            nodeCount = meshes.length;
          }
        }
      } catch (_) {
        nodeCount = 1;
      }

      final products = <IfcSourceProduct>[
        for (var i = 0; i < nodeCount; i++)
          IfcSourceProduct(
            stepId: i + 1,
            entityType: 'GLTF_MODEL',
            globalId: '${source.displayName}_part${i + 1}',
          ),
      ];
      return IfcSourceInventory(
        assignmentCount: 0,
        physicalProductCount: products.length,
        products: products,
        typeCounts: <String, int>{'GLTF_MODEL': products.length},
      );
    }

    if (ext == 'dwg') {
      final product = IfcSourceProduct(
        stepId: 1,
        entityType: 'DWG_MODEL',
        globalId: source.displayName,
      );
      return IfcSourceInventory(
        assignmentCount: 0,
        physicalProductCount: 1,
        products: <IfcSourceProduct>[product],
        typeCounts: const <String, int>{'DWG_MODEL': 1},
      );
    }

    if (ext == 'image') {
      final product = IfcSourceProduct(
        stepId: 1,
        entityType: 'IMAGE_MODEL',
        globalId: source.displayName,
      );
      return IfcSourceInventory(
        assignmentCount: 0,
        physicalProductCount: 1,
        products: <IfcSourceProduct>[product],
        typeCounts: const <String, int>{'IMAGE_MODEL': 1},
      );
    }

    return const IfcSourceInventory(
      assignmentCount: 0,
      physicalProductCount: 0,
      products: <IfcSourceProduct>[],
      typeCounts: <String, int>{},
    );
  }
}
