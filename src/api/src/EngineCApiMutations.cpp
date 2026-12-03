#include "EngineCApiInternal.hpp"

extern "C" {

TbeApiStatusCode tbe_create_level(
    TbeEngineHandle* handle,
    const char* name,
    double elevation_meters,
    double default_wall_height_meters,
    uint64_t* out_level_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr || out_level_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_level(name, elevation_meters, default_wall_height_meters);
    if (result.ok() && result.value.has_value()) {
        *out_level_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_update_level(
    TbeEngineHandle* handle,
    uint64_t level_id,
    const char* name,
    double elevation_meters,
    double default_wall_height_meters,
    int update_elevation,
    int update_default_wall_height
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->update_level(
        level_id,
        name == nullptr ? std::nullopt : std::optional<std::string>(name),
        update_elevation != 0 ? std::optional<double>(elevation_meters) : std::nullopt,
        update_default_wall_height != 0 ? std::optional<double>(default_wall_height_meters) : std::nullopt
    ));
}

TbeApiStatusCode tbe_move_level_elevation(TbeEngineHandle* handle, uint64_t level_id, double elevation_meters) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->move_level_elevation(level_id, elevation_meters));
}

TbeApiStatusCode tbe_copy_elements_to_levels(
    TbeEngineHandle* handle,
    const uint64_t* element_ids,
    size_t element_count,
    const uint64_t* target_level_ids,
    size_t target_level_count,
    TbeElementIdListResult* out_result
) {
    if (handle == nullptr || handle->session == nullptr || out_result == nullptr) {
        return null_handle_error(handle);
    }
    out_result->count = 0;
    out_result->element_ids = nullptr;
    if (element_ids == nullptr || element_count == 0 || target_level_ids == nullptr || target_level_count == 0) {
        handle->last_error = "element ids and target level ids must not be empty";
        return TBE_API_INVALID_ARGUMENT;
    }
    std::vector<tbe::api::ElementIdDTO> elem_dtos;
    elem_dtos.reserve(element_count);
    for (size_t i = 0; i < element_count; ++i) {
        elem_dtos.push_back(tbe::api::ElementIdDTO{.value = element_ids[i]});
    }

    std::vector<tbe::api::ElementIdDTO> target_dtos;
    target_dtos.reserve(target_level_count);
    for (size_t i = 0; i < target_level_count; ++i) {
        target_dtos.push_back(tbe::api::ElementIdDTO{.value = target_level_ids[i]});
    }

    const auto result = handle->session->copy_elements_to_levels(elem_dtos, target_dtos);
    if (result.ok() && result.value.has_value()) {
        const auto& ids = *result.value;
        out_result->count = static_cast<uint64_t>(ids.size());
        if (!ids.empty()) {
            auto* out_buf = static_cast<uint64_t*>(std::malloc(sizeof(uint64_t) * ids.size()));
            if (out_buf == nullptr) {
                handle->last_error = "failed to allocate result buffer";
                return TBE_API_INTERNAL_ERROR;
            }
            for (size_t i = 0; i < ids.size(); ++i) {
                out_buf[i] = ids[i].value;
            }
            out_result->element_ids = out_buf;
        }
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_copy_level_elements(
    TbeEngineHandle* handle,
    uint64_t source_level_id,
    const uint64_t* target_level_ids,
    size_t target_level_count,
    TbeElementIdListResult* out_result
) {
    if (handle == nullptr || handle->session == nullptr || out_result == nullptr) {
        return null_handle_error(handle);
    }
    out_result->count = 0;
    out_result->element_ids = nullptr;
    if (source_level_id == 0 || target_level_ids == nullptr || target_level_count == 0) {
        handle->last_error = "source level id and target level ids must not be empty";
        return TBE_API_INVALID_ARGUMENT;
    }
    std::vector<tbe::api::ElementIdDTO> target_dtos;
    target_dtos.reserve(target_level_count);
    for (size_t i = 0; i < target_level_count; ++i) {
        target_dtos.push_back(tbe::api::ElementIdDTO{.value = target_level_ids[i]});
    }

    const auto result = handle->session->copy_level_elements(tbe::api::ElementIdDTO{.value = source_level_id}, target_dtos);
    if (result.ok() && result.value.has_value()) {
        const auto& ids = *result.value;
        out_result->count = static_cast<uint64_t>(ids.size());
        if (!ids.empty()) {
            auto* out_buf = static_cast<uint64_t*>(std::malloc(sizeof(uint64_t) * ids.size()));
            if (out_buf == nullptr) {
                handle->last_error = "failed to allocate result buffer";
                return TBE_API_INTERNAL_ERROR;
            }
            for (size_t i = 0; i < ids.size(); ++i) {
                out_buf[i] = ids[i].value;
            }
            out_result->element_ids = out_buf;
        }
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_wall(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t level_id,
    TbeVec2 start,
    TbeVec2 end,
    double thickness_meters,
    double height_meters,
    uint64_t* out_wall_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr || out_wall_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_wall(
        name,
        tbe::api::Vec2{.x = start.x, .y = start.y},
        tbe::api::Vec2{.x = end.x, .y = end.y},
        thickness_meters,
        height_meters,
        level_id
    );
    if (result.ok() && result.value.has_value()) {
        *out_wall_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_curved_wall(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t level_id,
    TbeVec2 start,
    TbeVec2 end,
    TbeVec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians,
    double thickness_meters,
    double height_meters,
    uint64_t* out_wall_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr || out_wall_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_curved_wall(
        name,
        tbe::api::Vec2{.x = start.x, .y = start.y},
        tbe::api::Vec2{.x = end.x, .y = end.y},
        tbe::api::Vec2{.x = center.x, .y = center.y},
        radius_meters,
        start_angle_radians,
        sweep_radians,
        thickness_meters,
        height_meters,
        level_id
    );
    if (result.ok() && result.value.has_value()) {
        *out_wall_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_set_wall_type(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    uint64_t wall_type_id
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_wall_type(wall_id, wall_type_id));
}

TbeApiStatusCode tbe_create_wall_type(
    TbeEngineHandle* handle,
    int category,
    const char* name,
    const uint64_t* material_ids,
    const double* thickness_meters,
    const int* functions,
    const int* priorities,
    const int* structural,
    const int* sides,
    const int* wraps_openings,
    const int* wraps_ends,
    size_t layer_count,
    int core_start_layer,
    int core_end_layer,
    uint64_t* out_wall_type_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr ||
        out_wall_type_id == nullptr || layer_count == 0 ||
        material_ids == nullptr || thickness_meters == nullptr ||
        functions == nullptr || priorities == nullptr || structural == nullptr ||
        sides == nullptr || wraps_openings == nullptr || wraps_ends == nullptr) {
        return null_handle_error(handle);
    }
    if (category < 0 || category > 2) {
        handle->last_error = "wall type category is invalid";
        return TBE_API_INVALID_ARGUMENT;
    }

    std::vector<tbe::api::AssemblyLayerDTO> layers;
    layers.reserve(layer_count);
    for (size_t index = 0; index < layer_count; ++index) {
        layers.push_back(tbe::api::AssemblyLayerDTO{
            .material_id = tbe::api::ElementIdDTO{material_ids[index]},
            .thickness_meters = thickness_meters[index],
            .function = static_cast<tbe::api::ApiWallLayerFunction>(functions[index]),
            .priority = priorities[index],
            .structural = structural[index] != 0,
            .side = static_cast<tbe::api::ApiWallLayerSide>(sides[index]),
            .wraps_openings = wraps_openings[index] != 0,
            .wraps_ends = wraps_ends[index] != 0,
        });
    }
    const auto result = handle->session->create_wall_type(
        static_cast<tbe::api::ApiWallTypeCategory>(category),
        name,
        std::move(layers),
        core_start_layer,
        core_end_layer
    );
    if (result.ok() && result.value.has_value()) {
        *out_wall_type_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_upsert_wall_type_for_wall(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    int category,
    const char* name,
    const uint64_t* material_ids,
    const double* thickness_meters,
    const int* functions,
    const int* priorities,
    const int* structural,
    const int* sides,
    const int* wraps_openings,
    const int* wraps_ends,
    size_t layer_count,
    int core_start_layer,
    int core_end_layer,
    uint64_t* out_wall_type_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr ||
        out_wall_type_id == nullptr || layer_count == 0 ||
        material_ids == nullptr || thickness_meters == nullptr ||
        functions == nullptr || priorities == nullptr || structural == nullptr ||
        sides == nullptr || wraps_openings == nullptr || wraps_ends == nullptr) {
        return null_handle_error(handle);
    }
    if (category < 0 || category > 2) {
        handle->last_error = "wall type category is invalid";
        return TBE_API_INVALID_ARGUMENT;
    }

    std::vector<tbe::api::AssemblyLayerDTO> layers;
    layers.reserve(layer_count);
    for (size_t index = 0; index < layer_count; ++index) {
        layers.push_back(tbe::api::AssemblyLayerDTO{
            .material_id = tbe::api::ElementIdDTO{material_ids[index]},
            .thickness_meters = thickness_meters[index],
            .function = static_cast<tbe::api::ApiWallLayerFunction>(functions[index]),
            .priority = priorities[index],
            .structural = structural[index] != 0,
            .side = static_cast<tbe::api::ApiWallLayerSide>(sides[index]),
            .wraps_openings = wraps_openings[index] != 0,
            .wraps_ends = wraps_ends[index] != 0,
        });
    }
    const auto result = handle->session->upsert_wall_type_for_wall(
        wall_id,
        static_cast<tbe::api::ApiWallTypeCategory>(category),
        name,
        std::move(layers),
        core_start_layer,
        core_end_layer);
    if (result.ok() && result.value.has_value()) {
        *out_wall_type_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_set_wall_level_constraints(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    uint64_t base_level_id,
    uint64_t top_level_id,
    double base_offset_meters,
    double top_offset_meters,
    int height_mode
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_wall_level_constraints(
        wall_id,
        base_level_id,
        top_level_id,
        base_offset_meters,
        top_offset_meters,
        static_cast<tbe::api::ApiWallHeightMode>(height_mode)
    ));
}

TbeApiStatusCode tbe_set_wall_axis(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    TbeVec2 start,
    TbeVec2 end
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_wall_axis(
        wall_id,
        tbe::api::Vec2{.x = start.x, .y = start.y},
        tbe::api::Vec2{.x = end.x, .y = end.y}
    ));
}

TbeApiStatusCode tbe_set_wall_join_allowed(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    int start_allowed,
    int end_allowed
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_wall_join_allowed(
        wall_id,
        start_allowed != 0,
        end_allowed != 0
    ));
}

TbeApiStatusCode tbe_flip_wall(
    TbeEngineHandle* handle,
    uint64_t wall_id
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->flip_wall(wall_id));
}

TbeApiStatusCode tbe_set_curved_wall_geometry(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    TbeVec2 start,
    TbeVec2 end,
    TbeVec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_curved_wall_geometry(
        wall_id,
        tbe::api::Vec2{.x = start.x, .y = start.y},
        tbe::api::Vec2{.x = end.x, .y = end.y},
        tbe::api::Vec2{.x = center.x, .y = center.y},
        radius_meters,
        start_angle_radians,
        sweep_radians
    ));
}

TbeApiStatusCode tbe_auto_join_walls(TbeEngineHandle* handle) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->auto_join_walls());
}

TbeApiStatusCode tbe_trim_extend_walls(
    TbeEngineHandle* handle,
    uint64_t first_wall_id,
    int first_uses_start,
    uint64_t second_wall_id,
    int second_uses_start
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->trim_extend_walls(
        first_wall_id,
        first_uses_start != 0,
        second_wall_id,
        second_uses_start != 0
    ));
}

TbeApiStatusCode tbe_set_element_assembly(TbeEngineHandle* handle, uint64_t element_id, uint64_t assembly_id) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->set_element_assembly(element_id, assembly_id));
}

TbeApiStatusCode tbe_apply_material_to_element(TbeEngineHandle* handle, uint64_t element_id, uint64_t material_id) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->apply_material_to_element(element_id, material_id));
}

TbeApiStatusCode tbe_create_material(
    TbeEngineHandle* handle,
    const char* name,
    int category,
    double density_kg_per_m3,
    double unit_cost,
    const char* display_color,
    uint64_t* out_material_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr || out_material_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_material(
        name,
        static_cast<tbe::api::ApiMaterialCategory>(category),
        density_kg_per_m3 > 0.0 ? std::optional<double>(density_kg_per_m3) : std::nullopt,
        unit_cost >= 0.0 ? std::optional<double>(unit_cost) : std::nullopt,
        display_color != nullptr ? display_color : "#B0B7C3"
    );
    if (result.ok() && result.value.has_value()) {
        *out_material_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_update_material(
    TbeEngineHandle* handle,
    uint64_t material_id,
    const char* name,
    int category,
    double density_kg_per_m3,
    double unit_cost,
    const char* display_color
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->update_material(tbe::api::MaterialDTO{
        .id = {.value = material_id},
        .name = name,
        .category = static_cast<tbe::api::ApiMaterialCategory>(category),
        .density_kg_per_m3 = density_kg_per_m3 > 0.0 ? std::optional<double>(density_kg_per_m3) : std::nullopt,
        .unit_cost = unit_cost >= 0.0 ? std::optional<double>(unit_cost) : std::nullopt,
        .display_color = display_color != nullptr ? display_color : "#B0B7C3"
    }));
}

TbeApiStatusCode tbe_set_element_family_reference(
    TbeEngineHandle* handle,
    uint64_t element_id,
    const char* family_asset_id,
    const char* family_name,
    const char* family_type_id,
    const char* family_type_name,
    const char* family_category,
    const char* family_asset_path,
    const char* family_parameter_definitions_json,
    const char* family_parameter_values_json,
    const char* family_plan_svg
) {
    if (handle == nullptr || handle->session == nullptr || family_asset_id == nullptr ||
        family_name == nullptr || family_type_id == nullptr || family_type_name == nullptr ||
        family_category == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_element_family_reference(
        element_id,
        family_asset_id,
        family_name,
        family_type_id,
        family_type_name,
        family_category,
        family_asset_path == nullptr ? std::string{} : std::string{family_asset_path},
        family_parameter_definitions_json == nullptr ? std::string{} : std::string{family_parameter_definitions_json},
        family_parameter_values_json == nullptr ? std::string{} : std::string{family_parameter_values_json},
        family_plan_svg == nullptr ? std::string{} : std::string{family_plan_svg}
    ));
}

TbeApiStatusCode tbe_move_element(TbeEngineHandle* handle, uint64_t element_id, double delta_x_meters, double delta_y_meters) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->move_element(element_id, delta_x_meters, delta_y_meters));
}

TbeApiStatusCode tbe_rotate_element(TbeEngineHandle* handle, uint64_t element_id, double angle_radians, double center_x, double center_y) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->rotate_element(element_id, angle_radians, center_x, center_y));
}

TbeApiStatusCode tbe_update_family_instance(
    TbeEngineHandle* handle,
    uint64_t element_id,
    TbeVec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    const TbeVec3* vertices,
    size_t vertex_count,
    const uint32_t* indices,
    size_t index_count
) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    if ((vertex_count > 0 && vertices == nullptr) || (index_count > 0 && indices == nullptr)) {
        return TBE_API_INVALID_ARGUMENT;
    }
    std::vector<tbe::api::Vec3> mesh_vertices;
    mesh_vertices.reserve(vertex_count);
    for (size_t index = 0; index < vertex_count; ++index) {
        mesh_vertices.push_back(tbe::api::Vec3{.x = vertices[index].x, .y = vertices[index].y, .z = vertices[index].z});
    }
    std::vector<uint32_t> mesh_indices;
    mesh_indices.reserve(index_count);
    for (size_t index = 0; index < index_count; ++index) mesh_indices.push_back(indices[index]);
    return apply_result(handle, handle->session->update_family_instance(
        element_id,
        tbe::api::Vec2{.x = position.x, .y = position.y},
        width_meters,
        depth_meters,
        height_meters,
        std::move(mesh_vertices),
        std::move(mesh_indices)
    ));
}

TbeApiStatusCode tbe_update_roof_properties(
    TbeEngineHandle* handle, uint64_t roof_id, int roof_type,
    int has_slope, double slope_degrees, int has_overhang, double overhang_meters
) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->update_roof_properties(
        roof_id, static_cast<tbe::api::ApiRoofType>(roof_type),
        has_slope != 0 ? std::optional<double>{slope_degrees} : std::nullopt,
        has_overhang != 0 ? std::optional<double>{overhang_meters} : std::nullopt));
}

TbeApiStatusCode tbe_set_roof_level(TbeEngineHandle* handle, uint64_t roof_id, uint64_t level_id) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->set_roof_level(roof_id, level_id));
}

TbeApiStatusCode tbe_set_structural_wall_cut(
    TbeEngineHandle* handle, uint64_t wall_id, uint64_t cutter_id, int enabled, double clearance_meters
) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->set_structural_wall_cut(wall_id, cutter_id, enabled != 0, clearance_meters));
}

TbeApiStatusCode tbe_set_beam_column_join(TbeEngineHandle* handle, uint64_t beam_id, uint64_t column_id, int enabled) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->set_beam_column_join(beam_id, column_id, enabled != 0));
}

TbeApiStatusCode tbe_update_column(
    TbeEngineHandle* handle,
    uint64_t column_id,
    double width_meters,
    double depth_meters,
    double height_meters,
    uint64_t material_id
) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(
        handle,
        handle->session->update_column(column_id, width_meters, depth_meters, height_meters, material_id)
    );
}

TbeApiStatusCode tbe_update_beam(
    TbeEngineHandle* handle,
    uint64_t beam_id,
    TbeVec2 start,
    TbeVec2 end,
    double width_meters,
    double height_meters,
    double elevation_offset_meters,
    int vertical_justification,
    uint64_t material_id
) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(
        handle,
        handle->session->update_beam(
            beam_id,
            tbe::api::Vec2{.x = start.x, .y = start.y},
            tbe::api::Vec2{.x = end.x, .y = end.y},
            width_meters,
            height_meters,
            elevation_offset_meters,
            vertical_justification,
            material_id
        )
    );
}

TbeApiStatusCode tbe_set_beam_elevation_offset(
    TbeEngineHandle* handle, uint64_t beam_id, double offset_meters
) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->set_beam_elevation_offset(beam_id, offset_meters));
}

TbeApiStatusCode tbe_set_beam_cutbacks(
    TbeEngineHandle* handle,
    uint64_t beam_id,
    double start_cutback_meters,
    double end_cutback_meters
) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(
        handle,
        handle->session->set_beam_cutbacks(beam_id, start_cutback_meters, end_cutback_meters)
    );
}

TbeApiStatusCode tbe_set_beam_vertical_justification(
    TbeEngineHandle* handle, uint64_t beam_id, int vertical_justification
) {
    if (handle == nullptr || handle->session == nullptr) return null_handle_error(handle);
    return apply_result(
        handle,
        handle->session->set_beam_vertical_justification(beam_id, vertical_justification)
    );
}


} // extern "C"
