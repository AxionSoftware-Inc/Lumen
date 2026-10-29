import 'dart:io';

import '../../application/import/ifc_source_inventory.dart';
import '../../application/import/model_import_models.dart';
import 'fbx/fbx_document.dart';
import 'gltf/gltf_document.dart';
import 'obj/obj_document.dart';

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
      final doc = ObjDocument.parse(text, defaultName: source.displayName);
      final products = <IfcSourceProduct>[
        for (var i = 0; i < doc.elements.length; i++)
          IfcSourceProduct(
            stepId: i + 1,
            entityType: 'OBJ_MODEL',
            globalId: doc.elements[i].name,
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
      final doc = GltfDocument.fromBytes(bytes, defaultName: source.displayName);
      final products = <IfcSourceProduct>[
        for (var i = 0; i < doc.elements.length; i++)
          IfcSourceProduct(
            stepId: i + 1,
            entityType: 'GLTF_MODEL',
            globalId: doc.elements[i].name,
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
