#include "EngineApiRenderScenePlan.hpp"

namespace tbe::api::detail {

RenderSceneDTO build_render_scene(
    const Document& document,
    const std::set<ElementId>* visible_level_ids,
    RenderSceneDetail detail,
    RenderSceneStage stage
) {
    RenderSceneDTO scene;
    scene.scene_version = 2;
    scene.units = "meters";
    scene.coordinate_system = "X/Y plan, Z up";

    const auto elevations = level_elevation_map(document);

    const auto mesh_for_render = [&](const tbe::core::MeshBuffer& mesh, double z_offset, const Element& owner) {
        return mesh_dto_from_mesh_buffer(
            mesh,
            z_offset,
            interactive_triangle_budget(owner, mesh, detail));
    };

    auto is_metadata_only_arvela = [](const auto& meta) -> bool {
        const auto it = meta.find("arvela_type");
        if (it == meta.end()) return false;
        const auto& t = it->second;
        return t == "grid" || t == "section" || t == "floor_plan" ||
            t == "elevation" || t == "view_3d" || t == "sheet" || t == "room";
    };

    auto append_object = [&](RenderSceneObjectDTO object, const Element* source_element = nullptr) {
        const auto* source = source_element != nullptr ? source_element : document.find_ptr(object.element_id.value);
        bool is_meta_only = is_metadata_only_arvela(object.metadata);
        if (!is_meta_only && source != nullptr) {
            const auto it = source->metadata().find("arvela_type");
            if (it != source->metadata().end()) {
                const auto& t = it->second.value;
                is_meta_only = (t == "grid" || t == "section" || t == "floor_plan" ||
                    t == "elevation" || t == "view_3d" || t == "sheet" || t == "room");
            }
        }
        if (!is_meta_only && visible_level_ids != nullptr && !visible_level_ids->contains(object.level_id.value)) {
            const auto host_level = object.metadata.find("host_render_level_id");
            if (host_level == object.metadata.end() ||
                !visible_level_ids->contains(static_cast<ElementId>(std::stoull(host_level->second)))) {
                return;
            }
        }
        if (!is_meta_only && !render_scene_stage_includes_kind(stage, object.kind)) {
            return;
        }
        if (source != nullptr) {
            for (const auto& [key, value] : source->metadata()) {
                object.metadata[key] = value.value;
                const auto property_key = "property." + key;
                object.metadata[property_key] = value.value;
                object.metadata[property_key + ".type"] = std::to_string(static_cast<int>(value.kind));
                if (!value.unit.empty()) object.metadata[property_key + ".unit"] = value.unit;
            }
            const auto mat_name_it = source->metadata().find("material_name");
            if (mat_name_it != source->metadata().end() && !mat_name_it->second.value.empty()) {
                object.material_category = mat_name_it->second.value;
            } else {
                const auto ifc_mat_it = source->metadata().find("ifc_material");
                if (ifc_mat_it != source->metadata().end() && !ifc_mat_it->second.value.empty()) {
                    object.material_category = ifc_mat_it->second.value;
                    object.metadata["material_name"] = ifc_mat_it->second.value;
                }
            }
            const auto mat_color_it = source->metadata().find("material_color");
            if (mat_color_it != source->metadata().end() && !mat_color_it->second.value.empty()) {
                object.metadata["material_color"] = mat_color_it->second.value;
            }
            const auto mat_id_it = source->metadata().find("material_id");
            if (mat_id_it != source->metadata().end() && !mat_id_it->second.value.empty()) {
                object.metadata["material_id"] = mat_id_it->second.value;
            } else {
                std::optional<ElementId> found_mat_id;
                if (const auto* w = source->wall()) {
                    const auto wt_it = document.wall_types().find(w->wall_type_id);
                    if (wt_it != document.wall_types().end() && !wt_it->second.layers.empty()) {
                        found_mat_id = wt_it->second.layers[0].material_id;
                    }
                } else if (const auto* sl = source->slab()) {
                    const auto as_it = document.layered_assemblies().find(sl->assembly_id);
                    if (as_it != document.layered_assemblies().end() && !as_it->second.layers.empty()) {
                        found_mat_id = as_it->second.layers[0].material_id;
                    }
                } else if (const auto* col = source->column()) {
                    if (col->material_id != 0) found_mat_id = col->material_id;
                } else if (const auto* bm = source->beam()) {
                    if (bm->material_id != 0) found_mat_id = bm->material_id;
                }
                if (found_mat_id.has_value()) {
                    const auto mat_def_it = document.materials().find(*found_mat_id);
                    if (mat_def_it != document.materials().end()) {
                        object.metadata["material_id"] = std::to_string(*found_mat_id);
                        if (object.material_category.empty() || object.material_category == "generic" || object.material_category == "basic") {
                            object.material_category = mat_def_it->second.name;
                        }
                        if (object.metadata.find("material_name") == object.metadata.end()) {
                            object.metadata["material_name"] = mat_def_it->second.name;
                        }
                        if (object.metadata.find("material_color") == object.metadata.end()) {
                            object.metadata["material_color"] = mat_def_it->second.display_color;
                        }
                    }
                }
            }
        }
        if (is_meta_only) {
            object.selectable = false;
            object.visible_by_default = false;
            scene.objects.push_back(std::move(object));
            return;
        }
        const auto is_wall_opening_obj =
            object.metadata.find("opening_role") != object.metadata.end() &&
            object.metadata.at("opening_role") == "wall_opening";
        if (!is_wall_opening_obj &&
            (object.mesh.positions.empty() || object.mesh.indices.empty())) {
            return;
        }
        for (const auto& point : object.mesh.positions) {
            if (!is_finite_vec3(point)) {
                return;
            }
        }
        scene.vertex_count += object.mesh.positions.size();
        scene.index_count += object.mesh.indices.size();
        scene.objects.push_back(std::move(object));
    };

    for (const auto& element : document.elements()) {
        if (const auto* level = element.level(); level != nullptr) {
            scene.levels.push_back(RenderSceneLevelDTO{
                .level_id = to_id(element.id()),
                .name = level->name,
                .elevation_meters = level->elevation_meters,
                .default_wall_height_meters = level->default_wall_height_meters,
            });
        }
    }

    for (const auto& [material_id, material] : document.materials()) {
        scene.materials.push_back(RenderSceneMaterialDTO{
            .id = to_id(material_id),
            .name = material.name,
            .category = to_api_material_category(material.category),
            .display_color = material.display_color,
        });
    }

    for (const auto& [wall_type_id, wall_type] : document.wall_types()) {
        RenderSceneWallTypeDTO dto{
            .id = to_id(wall_type_id),
            .name = wall_type.name,
            .category = to_api_wall_type_category(wall_type.category),
            .total_thickness_meters = std::accumulate(
                wall_type.layers.begin(),
                wall_type.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = wall_type.core_start_layer,
            .core_end_layer = wall_type.core_end_layer,
        };
        dto.layers.reserve(wall_type.layers.size());
        for (const auto& layer : wall_type.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.wall_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Floor) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = floor_surface_key(document, &assembly),
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.floor_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Roof) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = "roof",
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.roof_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Stair) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = "stair",
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.stair_types.push_back(std::move(dto));
    }

    std::unordered_map<ElementId, std::string> wall_type_layer_profiles;
    std::unordered_map<ElementId, bool> wall_type_glass_flags;
    std::unordered_map<ElementId, std::string> assembly_layer_profiles;
    std::unordered_map<ElementId, bool> assembly_glass_flags;

    auto check_is_glass_name = [](std::string name) {
        for (char& c : name) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        return (name.find("glass") != std::string::npos || name.find("shisha") != std::string::npos ||
                name.find("curtain") != std::string::npos || name.find("vitraj") != std::string::npos ||
                name.find("oyna") != std::string::npos);
    };

    for (const auto& [id, wt] : document.wall_types()) {
        wall_type_layer_profiles[id] = layer_profile(wt.layers);
        const auto& lp = wall_type_layer_profiles[id];
        bool glass = check_is_glass_name(wt.name) ||
                     (lp.find("Glass") != std::string::npos || lp.find("glass") != std::string::npos ||
                      lp.find("Shisha") != std::string::npos || lp.find("shisha") != std::string::npos);
        wall_type_glass_flags[id] = glass;
    }

    for (const auto& [id, asmb] : document.layered_assemblies()) {
        assembly_layer_profiles[id] = layer_profile(asmb.layers);
        const auto& lp = assembly_layer_profiles[id];
        bool glass = check_is_glass_name(asmb.name) ||
                     (lp.find("Glass") != std::string::npos || lp.find("glass") != std::string::npos ||
                      lp.find("Shisha") != std::string::npos || lp.find("shisha") != std::string::npos);
        assembly_glass_flags[id] = glass;
    }

    for (const auto& element : document.elements()) {
        if (const auto* wall = element.wall(); wall != nullptr) {
            const auto base_elevation = resolved_wall_base_elevation(*wall, elevations);
            const auto* wall_type = wall->wall_type_id == 0 ? nullptr : document.get_wall_type(wall->wall_type_id);
            const auto* wall_assembly = wall->assembly_id == 0
                ? nullptr
                : document.get_layered_assembly(wall->assembly_id);

            std::string layer_profile_str;
            bool is_glass = document.wall_uses_glass(*wall);
            if (wall->wall_type_id != 0) {
                if (const auto it = wall_type_layer_profiles.find(wall->wall_type_id); it != wall_type_layer_profiles.end()) {
                    layer_profile_str = it->second;
                } else {
                    layer_profile_str = wall_layer_profile(document, *wall);
                }
                if (!is_glass) {
                    if (const auto it = wall_type_glass_flags.find(wall->wall_type_id); it != wall_type_glass_flags.end()) {
                        is_glass = it->second;
                    }
                }
            } else if (wall->assembly_id != 0) {
                if (const auto it = assembly_layer_profiles.find(wall->assembly_id); it != assembly_layer_profiles.end()) {
                    layer_profile_str = it->second;
                } else {
                    layer_profile_str = wall_layer_profile(document, *wall);
                }
                if (!is_glass) {
                    if (const auto it = assembly_glass_flags.find(wall->assembly_id); it != assembly_glass_flags.end()) {
                        is_glass = it->second;
                    }
                }
            } else {
                layer_profile_str = wall_layer_profile(document, *wall);
            }
            auto wall_object = make_object_dto(
                element.id(),
                ApiElementKind::Wall,
                wall->level_id,
                element.revision(),
                mesh_for_render(wall->geometry.mesh, base_elevation, element),
                is_glass ? "glass" : material_category_name(ApiElementKind::Wall),
                {
                    {"start_x", std::to_string(wall->axis.start.x)},
                    {"start_y", std::to_string(wall->axis.start.y)},
                    {"end_x", std::to_string(wall->axis.end.x)},
                    {"end_y", std::to_string(wall->axis.end.y)},
                    // Keep Inspector geometry derived from the same semantic
                    // centerline that owns hosted openings.  For an arc this
                    // is the true arc length, not the endpoint chord.
                    {"length_meters", std::to_string(wall->arc.has_value()
                        ? std::abs(wall->arc->radius_meters * wall->arc->sweep_radians)
                        : std::hypot(
                            wall->axis.end.x - wall->axis.start.x,
                            wall->axis.end.y - wall->axis.start.y))},
                    {"thickness_meters", std::to_string(wall->thickness_meters)},
                    {"assembly_id", std::to_string(wall->assembly_id)},
                    {"wall_type_id", std::to_string(wall->wall_type_id)},
                    {"wall_type_name", wall_type != nullptr
                        ? wall_type->name
                        : wall_assembly != nullptr ? wall_assembly->name : "Generic Wall"},
                    {"wall_type_category", wall_type != nullptr
                        ? wall_type_category_name(wall_type->category)
                        : "Generic"},
                    {"height_meters", std::to_string(resolved_wall_height(*wall, elevations))},
                    {"opening_area_m2", std::to_string(std::accumulate(
                        wall->openings.begin(), wall->openings.end(), 0.0,
                        [](double area, const auto& opening) {
                            return area + opening.width_meters * opening.height_meters;
                        }))},
                    {"base_level_id", std::to_string(wall->base_level_id)},
                    {"top_level_id", std::to_string(wall->top_level_id)},
                    {"base_offset_meters", std::to_string(wall->base_offset_meters)},
                    {"top_offset_meters", std::to_string(wall->top_offset_meters)},
                    {"height_mode", wall->height_mode == tbe::core::WallHeightMode::TopLevel ? "TopLevel" : "Unconnected"},
                    {"level_locked", "true"},
                    {"is_glass", is_glass ? "true" : "false"},
                    {"layer_profile", layer_profile_str},
                    {"profile_corners", wall_profile_corners(*wall)},
                    {"curve_kind", wall->arc.has_value() ? "arc" : "straight"},
                    {"curve_points", wall_centerline_points_string(*wall)},
                    {"curve_center_x", wall->arc.has_value() ? std::to_string(wall->arc->center.x) : std::string{}},
                    {"curve_center_y", wall->arc.has_value() ? std::to_string(wall->arc->center.y) : std::string{}},
                    {"curve_radius_meters", wall->arc.has_value() ? std::to_string(wall->arc->radius_meters) : std::string{}},
                    {"curve_start_angle_radians", wall->arc.has_value() ? std::to_string(wall->arc->start_angle_radians) : std::string{}},
                    {"curve_sweep_radians", wall->arc.has_value() ? std::to_string(wall->arc->sweep_radians) : std::string{}},
                    {"disallow_join_start", wall->disallow_join_start ? "true" : "false"},
                    {"disallow_join_end", wall->disallow_join_end ? "true" : "false"},
                }
            );
            wall_object.feature_edges = wall_feature_edges(*wall, base_elevation);
            append_object(std::move(wall_object), &element);
            for (const auto& opening : wall->openings) {
                // Structural voids cut the host wall geometry but the cutter
                // (column/beam) is rendered once as its own authoritative
                // object. Never emit a duplicate selectable opening object.
                if (opening.kind == tbe::core::OpeningKind::StructuralVoid) continue;
                const auto* opening_element = document.find_ptr(opening.element_id);
                const auto is_wall_opening = opening_element != nullptr && (
                    opening_element->name() == "Wall Opening" ||
                    (opening_element->metadata().contains("opening_role") &&
                     opening_element->metadata().at("opening_role").value == "wall_opening")
                );
                const auto opening_kind = opening.kind == tbe::core::OpeningKind::Door ? ApiElementKind::Door : ApiElementKind::Window;
                // Do not build opening meshes that the current startup stage
                // will immediately discard. Large projects request these in
                // the dedicated Openings stage, which keeps the structural
                // first frame cheap without changing the source document.
                if (!render_scene_stage_includes_kind(stage, opening_kind)) continue;
                const auto opening_level_id =
                    opening_element != nullptr && opening_element->door() != nullptr
                        ? opening_element->door()->level_id
                        : (opening_element != nullptr && opening_element->window() != nullptr
                               ? opening_element->window()->level_id
                               : wall->level_id);
                const auto opening_locked = opening_element != nullptr && opening_element->door() != nullptr
                    ? opening_element->door()->level_locked
                    : (opening_element != nullptr && opening_element->window() != nullptr ? opening_element->window()->level_locked : true);
                const auto opening_level_offset = opening_element != nullptr && opening_element->door() != nullptr
                    ? opening_element->door()->level_offset_meters
                    : (opening_element != nullptr && opening_element->window() != nullptr
                           ? opening_element->window()->level_offset_meters
                           : 0.0);
                // Hosted door/window geometry is parametric. Always rebuild
                // the lightweight panel from the authoritative opening
                // dimensions so legacy/imported meshes cannot keep an old
                // height or sill after the Inspector changes it.
                std::vector<RenderSceneFeatureEdgeDTO> opening_edges;
                std::vector<RenderSceneFeatureEdgeDTO> glass_edges;
                RenderSceneMeshDTO glass_mesh;
                const auto is_window = !is_wall_opening && opening.kind == tbe::core::OpeningKind::Window;
                AABB3D void_bounds{};
                RenderSceneMeshDTO opening_mesh;
                if (is_wall_opening) {
                    void_bounds = make_opening_void_bounds_and_edges(
                        *wall,
                        opening,
                        base_elevation,
                        &opening_edges
                    );
                } else {
                    opening_mesh = make_opening_mesh(
                        *wall,
                        opening,
                        base_elevation,
                        &opening_edges,
                        is_window ? &glass_mesh : nullptr,
                        is_window ? &glass_edges : nullptr
                    );
                }
                std::string opening_material = is_wall_opening
                    ? "generic"
                    : (is_window ? "window_frame" : material_category_name(opening_kind));
                const auto host_op_mat = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_name");
                if (host_op_mat != element.metadata().end() && !host_op_mat->second.value.empty()) {
                    opening_material = host_op_mat->second.value;
                }
                const auto host_op_color = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_color");
                const auto host_op_id = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_id");
                std::map<std::string, std::string> opening_meta = {
                    {"host_wall_id", std::to_string(element.id())},
                    {"host_render_level_id", std::to_string(wall->level_id)},
                    {"offset_meters", std::to_string(opening.offset_meters)},
                    {"width_meters", std::to_string(opening.width_meters)},
                    {"height_meters", std::to_string(opening.height_meters)},
                    {"sill_height_meters", std::to_string(opening.sill_height_meters)},
                    {"vertical_offset_meters", std::to_string(opening.vertical_offset_meters)},
                    {"level_offset_meters", std::to_string(opening_level_offset)},
                    {"level_locked", opening_locked ? "true" : "false"},
                };
                if (is_wall_opening) {
                    opening_meta["opening_role"] = "wall_opening";
                    opening_meta["name"] = "Wall Opening";
                }
                if (host_op_mat != element.metadata().end()) opening_meta["material_name"] = host_op_mat->second.value;
                if (host_op_color != element.metadata().end()) opening_meta["material_color"] = host_op_color->second.value;
                if (host_op_id != element.metadata().end()) opening_meta["material_id"] = host_op_id->second.value;

                auto opening_object = make_object_dto(
                    opening.element_id,
                    opening_kind,
                    opening_level_id,
                    element.revision(),
                    std::move(opening_mesh),
                    opening_material,
                    std::move(opening_meta)
                );
                if (is_wall_opening) {
                    opening_object.bounds = void_bounds;
                }
                opening_object.feature_edges = std::move(opening_edges);
                append_object(std::move(opening_object), opening_element);

                if (!glass_mesh.positions.empty()) {
                    constexpr std::uint64_t kVirtualOpeningGlassTag = 0x4000000000000000ULL;
                    const auto glass_id = kVirtualOpeningGlassTag | (static_cast<std::uint64_t>(opening.element_id) << 16) | 1ULL;
                    auto glass_object = make_object_dto(
                        glass_id,
                        opening_kind,
                        opening_level_id,
                        element.revision(),
                        std::move(glass_mesh),
                        "glass",
                        {
                            {"host_wall_id", std::to_string(element.id())},
                            {"host_render_level_id", std::to_string(wall->level_id)},
                            {"parent_element_id", std::to_string(opening.element_id)},
                            {"sub_part", "glazing"},
                            {"offset_meters", std::to_string(opening.offset_meters)},
                            {"width_meters", std::to_string(opening.width_meters)},
                            {"height_meters", std::to_string(opening.height_meters)},
                            {"sill_height_meters", std::to_string(opening.sill_height_meters)},
                            {"vertical_offset_meters", std::to_string(opening.vertical_offset_meters)},
                            {"level_offset_meters", std::to_string(opening_level_offset)},
                            {"level_locked", opening_locked ? "true" : "false"},
                        }
                    );
                    glass_object.feature_edges = std::move(glass_edges);
                    append_object(std::move(glass_object), opening_element);
                }
            }
            continue;
        }
        if (const auto* room = element.room(); room != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Room)) continue;
            const auto& polygon = room->interior_boundary_polygon.empty()
                ? room->centerline_boundary_polygon
                : room->interior_boundary_polygon;
            if (polygon.size() >= 3) {
                const auto elevation = level_elevation(elevations, room->level_id, 0.0);
                auto boundary_ids = std::string{};
                for (std::size_t index = 0; index < room->boundary_wall_ids.size(); ++index) {
                    if (index != 0) boundary_ids += ',';
                    boundary_ids += std::to_string(room->boundary_wall_ids[index]);
                }
                auto boundary_polygon = std::string{};
                for (std::size_t index = 0; index < polygon.size(); ++index) {
                    if (index != 0) boundary_polygon += ';';
                    boundary_polygon += std::to_string(polygon[index].x) + ',' +
                        std::to_string(polygon[index].y);
                }
                const auto area = room->interior_area_square_meters > 0.0
                    ? room->interior_area_square_meters
                    : room->centerline_area_square_meters;
                const auto perimeter = room->interior_perimeter_meters > 0.0
                    ? room->interior_perimeter_meters
                    : room->centerline_perimeter_meters;
                const auto raw_name = element.name();
                const auto room_name = raw_name.empty()
                    ? ("Room " + std::to_string(element.id()))
                    : std::string(raw_name);
                const auto num_it = element.metadata().find("room_number");
                const auto room_number = num_it != element.metadata().end() && !num_it->second.value.empty()
                    ? num_it->second.value
                    : std::to_string(element.id());

                double room_height = 3.0;
                const auto* lvl_elem = document.find_ptr(room->level_id);
                if (lvl_elem != nullptr && lvl_elem->level() != nullptr) {
                    room_height = lvl_elem->level()->default_wall_height_meters;
                }
                if (!room->boundary_wall_ids.empty()) {
                    if (const auto* w_elem = document.find_ptr(room->boundary_wall_ids.front())) {
                        if (const auto* w = w_elem->wall()) {
                            room_height = resolved_wall_height(*w, elevations);
                        }
                    }
                }
                const auto volume = area * room_height;

                append_object(make_object_dto(
                    element.id(),
                    ApiElementKind::Room,
                    room->level_id,
                    element.revision(),
                    make_flat_polygon_mesh(polygon, elevation + 0.01, 0.01),
                    material_category_name(ApiElementKind::Room),
                    {
                        {"boundary_wall_ids", boundary_ids},
                        {"boundary_polygon", boundary_polygon},
                        {"area_m2", std::to_string(area)},
                        {"perimeter_m", std::to_string(perimeter)},
                        {"height_m", std::to_string(room_height)},
                        {"volume_m3", std::to_string(volume)},
                        {"room_name", room_name},
                        {"name", room_name},
                        {"room_number", room_number},
                    }
                ), &element);
            }
            continue;
        }
        if (const auto* slab = element.slab(); slab != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Slab)) continue;
            const auto elevation = level_elevation(elevations, slab->level_id, 0.0) + slab->elevation_offset_meters;
            const auto* assembly = slab->assembly_id == 0
                ? nullptr
                : document.get_layered_assembly(slab->assembly_id);
            const auto surface_key = floor_surface_key(document, assembly, slab->material_id);
            const auto resolved_material_id = slab->material_id != 0
                ? slab->material_id
                : (assembly != nullptr && !assembly->layers.empty() ? assembly->layers.front().material_id : 0);
            const auto* resolved_mat = resolved_material_id != 0 ? document.get_material(resolved_material_id) : nullptr;
            const std::string mat_cat = !surface_key.empty() && surface_key != "generic"
                ? surface_key
                : (resolved_mat != nullptr ? resolved_mat->name : material_category_name(ApiElementKind::Slab));
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Slab,
                slab->level_id,
                element.revision(),
                mesh_for_render(slab->mesh, level_elevation(elevations, slab->level_id, 0.0), element),
                mat_cat,
                {
                    {"elevation_offset_meters", std::to_string(slab->elevation_offset_meters)},
                    {"assembly_id", std::to_string(slab->assembly_id)},
                    {"thickness_meters", std::to_string(slab->thickness_meters)},
                    {"area_m2", std::to_string(slab->area_square_meters)},
                    {"material_id", std::to_string(resolved_material_id)},
                    {"floor_type", surface_key},
                    {"floor_type_name", assembly == nullptr ? "Generic Floor" : assembly->name},
                    {"material_name", resolved_mat != nullptr ? resolved_mat->name : ""},
                    {"material_color", resolved_mat != nullptr ? resolved_mat->display_color : ""},
                    {"footprint_points", polygon_points_string(slab->boundary_polygon)},
                }
            ), &element);
            (void)elevation;
            continue;
        }
        if (const auto* roof = element.roof(); roof != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Roof)) continue;
            const auto roof_base_elevation = level_elevation(elevations, roof->level_id, 0.0);
            auto roof_object = make_object_dto(
                element.id(),
                ApiElementKind::Roof,
                roof->level_id,
                element.revision(),
                mesh_for_render(roof->mesh, roof_base_elevation, element),
                material_category_name(ApiElementKind::Roof),
                {
                    {"assembly_id", std::to_string(roof->assembly_id)},
                    {"material_id", std::to_string(roof->material_id)},
                    {"roof_type_name", roof->assembly_id == 0
                        ? "Generic Roof"
                        : document.get_layered_assembly(roof->assembly_id) != nullptr
                            ? document.get_layered_assembly(roof->assembly_id)->name
                            : "Generic Roof"},
                    {"roof_type", roof->roof_type == tbe::core::RoofType::SimpleGable
                        ? "SimpleGable"
                        : roof->roof_type == tbe::core::RoofType::AutoFootprint ? "AutoFootprint" : "Flat"},
                    {"slope_degrees", roof->slope_degrees.has_value() ? std::to_string(*roof->slope_degrees) : ""},
                    {"overhang_meters", roof->overhang_meters.has_value() ? std::to_string(*roof->overhang_meters) : ""},
                    {"footprint_points", polygon_points_string(roof->boundary_polygon)},
                    {"area_m2", std::to_string(roof->area_square_meters)},
                    {"thickness_meters", std::to_string(roof->thickness_meters)},
                }
            );
            roof_object.feature_edges = roof_feature_edges(*roof, roof_base_elevation);
            append_object(std::move(roof_object), &element);
            continue;
        }
        if (const auto* column = element.column(); column != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Column)) continue;
            std::string column_mat = material_category_name(ApiElementKind::Column);
            if (column->material_id != 0) {
                if (const auto* mat = document.get_material(column->material_id)) {
                    column_mat = mat->category == tbe::core::MaterialCategory::Glass ? "glass" : "structural";
                }
            }
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Column,
                column->level_id,
                element.revision(),
                mesh_for_render(column->mesh, level_elevation(elevations, column->level_id, 0.0), element),
                column_mat,
                {
                    {"position_x", std::to_string(column->position.x)},
                    {"position_y", std::to_string(column->position.y)},
                    {"width_meters", std::to_string(column->width_meters)},
                    {"depth_meters", std::to_string(column->depth_meters)},
                    {"height_meters", std::to_string(column->height_meters)},
                    {"volume_cubic_meters", std::to_string(column->volume_cubic_meters)},
                    {"discipline", "structure"},
                    {"level_locked", "true"},
                }
            ), &element);
            continue;
        }
        if (const auto* beam = element.beam(); beam != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Beam)) continue;
            std::string beam_mat = material_category_name(ApiElementKind::Beam);
            if (beam->material_id != 0) {
                if (const auto* mat = document.get_material(beam->material_id)) {
                    beam_mat = mat->category == tbe::core::MaterialCategory::Glass ? "glass" : "structural";
                }
            }
            const auto justification_str = [&]() -> std::string {
                switch (beam->vertical_justification) {
                    case tbe::core::BeamVerticalJustification::Bottom: return "bottom";
                    case tbe::core::BeamVerticalJustification::Center: return "center";
                    default: return "top";
                }
            }();
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Beam,
                beam->level_id,
                element.revision(),
                mesh_for_render(beam->mesh, level_elevation(elevations, beam->level_id, 0.0), element),
                beam_mat,
                {
                    {"start_x", std::to_string(beam->start.x)},
                    {"start_y", std::to_string(beam->start.y)},
                    {"end_x", std::to_string(beam->end.x)},
                    {"end_y", std::to_string(beam->end.y)},
                    {"width_meters", std::to_string(beam->width_meters)},
                    {"height_meters", std::to_string(beam->height_meters)},
                    {"length_meters", std::to_string(beam->length_meters)},
                    {"elevation_offset_meters", std::to_string(beam->elevation_offset_meters)},
                    {"start_cutback_meters", std::to_string(beam->start_cutback_meters)},
                    {"end_cutback_meters", std::to_string(beam->end_cutback_meters)},
                    {"vertical_justification", justification_str},
                    {"volume_cubic_meters", std::to_string(beam->volume_cubic_meters)},
                    {"discipline", "structure"},
                    {"level_locked", "true"},
                }
            ), &element);
            continue;
        }
        if (const auto* stair = element.stair(); stair != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Stair)) continue;
            std::string path_points;
            if (stair->path_points.empty()) {
                const auto dir_len = std::hypot(stair->direction.x, stair->direction.y);
                if (dir_len > 1e-6 && stair->total_run_meters > 1e-6) {
                    const auto end_x = stair->start.x + (stair->direction.x / dir_len) * stair->total_run_meters;
                    const auto end_y = stair->start.y + (stair->direction.y / dir_len) * stair->total_run_meters;
                    path_points = std::to_string(stair->start.x) + ',' + std::to_string(stair->start.y) +
                        ';' + std::to_string(end_x) + ',' + std::to_string(end_y);
                }
            } else {
                for (std::size_t point_index = 0; point_index < stair->path_points.size(); ++point_index) {
                    if (point_index != 0) path_points += ';';
                    path_points += std::to_string(stair->path_points[point_index].x);
                    path_points += ',';
                    path_points += std::to_string(stair->path_points[point_index].y);
                }
            }
            const auto* assembly = stair->assembly_id == 0 ? nullptr : document.get_layered_assembly(stair->assembly_id);
            const std::string stair_type_name = assembly != nullptr ? assembly->name : "Monolithic Stair";
            const auto base_elevation = level_elevation(elevations, stair->base_level_id, 0.0);
            auto stair_object = make_object_dto(
                element.id(),
                ApiElementKind::Stair,
                stair->base_level_id,
                element.revision(),
                mesh_for_render(stair->mesh, base_elevation, element),
                material_category_name(ApiElementKind::Stair),
                {
                    {"base_level_id", std::to_string(stair->base_level_id)},
                    {"top_level_id", std::to_string(stair->top_level_id)},
                    {"width_meters", std::to_string(stair->width_meters)},
                    {"total_rise_meters", std::to_string(stair->total_rise_meters)},
                    {"total_run_meters", std::to_string(stair->total_run_meters)},
                    {"riser_count", std::to_string(stair->riser_count)},
                    {"tread_count", std::to_string(stair->tread_count)},
                    {"assembly_id", std::to_string(stair->assembly_id)},
                    {"stair_type_name", stair_type_name},
                    {"layout_kind", std::to_string(static_cast<int>(stair->layout_kind))},
                    {"landing_depth_meters", std::to_string(stair->landing_depth_meters)},
                    {"railing_enabled", stair->railing_enabled ? "true" : "false"},
                    {"path_points", path_points},
                    {"level_locked", "true"},
                }
            );
            stair_object.feature_edges = stair_feature_edges(*stair, assembly, base_elevation);
            append_object(std::move(stair_object), &element);
            continue;
        }
        if (const auto* proxy = element.proxy(); proxy != nullptr) {
            const auto arvela_type_it = element.metadata().find("arvela_type");
            const bool is_metadata_only_proxy = arvela_type_it != element.metadata().end() && (
                arvela_type_it->second.value == "grid" ||
                arvela_type_it->second.value == "section" ||
                arvela_type_it->second.value == "floor_plan" ||
                arvela_type_it->second.value == "elevation" ||
                arvela_type_it->second.value == "view_3d" ||
                arvela_type_it->second.value == "sheet" ||
                arvela_type_it->second.value == "room");
            if (!is_metadata_only_proxy && !render_scene_stage_includes_kind(stage, ApiElementKind::Proxy)) continue;
            if (!is_metadata_only_proxy && is_runtime_hidden_ifc_proxy(element, detail)) continue;
            const auto elevation = level_elevation(elevations, proxy->level_id, 0.0);
            // Small exact IFC detail stays visually faithful. The interactive
            // mesh_for_render path applies the deterministic triangle budget;
            // replacing it with a generic box was cheap but made furniture and
            // fixtures read as a wireframe cage. Only true fallback proxies
            // (with no source mesh) use the selectable envelope.
            auto proxy_mesh = proxy->mesh.vertices.empty() || proxy->mesh.indices.empty()
                ? (is_metadata_only_proxy
                    ? RenderSceneMeshDTO{}
                    : make_section_box(
                        proxy->position.x - proxy->width_meters * 0.5,
                        proxy->position.x + proxy->width_meters * 0.5,
                        proxy->position.y - proxy->depth_meters * 0.5,
                        proxy->position.y + proxy->depth_meters * 0.5,
                        elevation,
                        elevation + proxy->height_meters,
                        0))
                : mesh_for_render(proxy->mesh, elevation, element);
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Proxy,
                proxy->level_id,
                element.revision(),
                std::move(proxy_mesh),
                material_category_name(ApiElementKind::Proxy),
                {
                    {"name", std::string(element.name())},
                    {"element_name", std::string(element.name())},
                    {"position_x", std::to_string(proxy->position.x)},
                    {"position_y", std::to_string(proxy->position.y)},
                    {"width_meters", std::to_string(proxy->width_meters)},
                    {"depth_meters", std::to_string(proxy->depth_meters)},
                    {"height_meters", std::to_string(proxy->height_meters)},
                    {"level_locked", "true"},
                    {"ifc_proxy", "true"},
                    // Keep the source entity at the render/cache boundary.
                    // In particular, a CAD import can be a single
                    // IFCBUILDINGELEMENTPROXY that needs part-level touch
                    // targets even though the source has no Door/Window IDs.
                    {"ifc_entity", std::string(ifc_entity_type(element))},
                }
            ), &element);
        }
    }

    for (const auto& [system_id, system] : document.floor_systems()) {
        if (!render_scene_stage_includes_kind(stage, ApiElementKind::FloorSystem)) continue;
        const auto elevation = level_elevation(elevations, system.level_id, 0.0);
        const auto* assembly = system.assembly_id == 0
            ? nullptr
            : document.get_layered_assembly(system.assembly_id);
        auto mesh = make_flat_polygon_mesh(system.boundary_polygon, elevation, 0.02);
        append_object(make_object_dto(
            system_id,
            ApiElementKind::FloorSystem,
            system.level_id,
            system.dirty ? 0 : 1,
            std::move(mesh),
            material_category_name(ApiElementKind::FloorSystem),
            {{"assembly_id", std::to_string(system.assembly_id)},
             {"area_m2", std::to_string(system.area_square_meters)},
             {"floor_type", floor_surface_key(document, assembly)},
             {"floor_type_name", assembly == nullptr ? "Generic Floor" : assembly->name},
             {"footprint_points", polygon_points_string(system.boundary_polygon)},
             {"stair_opening_count", std::to_string(system.stair_opening_ids.size())}}
        ));
    }

    for (const auto& [system_id, system] : document.ceiling_systems()) {
        if (!render_scene_stage_includes_kind(stage, ApiElementKind::CeilingSystem)) continue;
        const auto elevation = level_elevation(elevations, system.level_id, 0.0) + system.height_offset_meters;
        std::string quantity_layers;
        if (const auto* assembly = document.get_layered_assembly(system.assembly_id)) {
            for (const auto& layer : assembly->layers) {
                if (!quantity_layers.empty()) quantity_layers += ';';
                quantity_layers += std::to_string(layer.material_id) + "," +
                    std::to_string(layer.thickness_meters);
            }
        }
        auto mesh = make_flat_polygon_mesh(system.boundary_polygon, elevation, 0.02);
        append_object(make_object_dto(
            system_id,
            ApiElementKind::CeilingSystem,
            system.level_id,
            system.dirty ? 0 : 1,
            std::move(mesh),
            material_category_name(ApiElementKind::CeilingSystem),
            {{"assembly_id", std::to_string(system.assembly_id)},
             {"vertical_offset_meters", std::to_string(system.height_offset_meters)},
             {"quantity_layers", quantity_layers},
             {"area_m2", std::to_string(system.area_square_meters)},
             {"footprint_points", polygon_points_string(system.boundary_polygon)},
             {"stair_opening_count", std::to_string(system.stair_opening_ids.size())}}
        ));
    }

    scene.object_count = scene.objects.size();
    return scene;
}


} // namespace tbe::api::detail
