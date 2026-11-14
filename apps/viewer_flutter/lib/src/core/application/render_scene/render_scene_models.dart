import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:meta/meta.dart';

import '../../domain/assemblies/floor_type_catalog.dart';
import '../../domain/assemblies/wall_type_catalog.dart';
import '../../domain/render_scene/render_scene_element_values.dart';
import '../../domain/render_scene/render_scene_geometry.dart';
import '../../domain/elements/bim_element_kind_catalog.dart';

export '../../domain/render_scene/render_scene_element_values.dart';
export '../../domain/render_scene/render_scene_geometry.dart';

part 'render_scene_coordinate_contract.dart';
part 'render_scene_element_models.dart';
part 'render_scene_document_models.dart';
