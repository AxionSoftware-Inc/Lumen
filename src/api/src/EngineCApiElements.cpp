#include "EngineCApiInternal.hpp"

extern "C" {

TbeApiStatusCode tbe_move_wall(TbeEngineHandle* handle, uint64_t wall_id, double dx_meters, double dy_meters) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    const auto wall = handle->session->get_wall(wall_id);
    if (!wall.ok() || !wall.value.has_value()) {
        return apply_result(handle, wall);
    }
    const auto current = *wall.value;
    return apply_result(handle, handle->session->set_wall_axis(
        wall_id,
        tbe::api::Vec2{.x = current.start.x + dx_meters, .y = current.start.y + dy_meters},
        tbe::api::Vec2{.x = current.end.x + dx_meters, .y = current.end.y + dy_meters}
    ));
}

TbeApiStatusCode tbe_create_door(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t host_wall_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    uint64_t* out_door_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr || out_door_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_door(name, host_wall_id, offset_meters, width_meters, height_meters);
    if (result.ok() && result.value.has_value()) {
        *out_door_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_window(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t host_wall_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters,
    uint64_t* out_window_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr || out_window_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_window(name, host_wall_id, offset_meters, width_meters, height_meters, sill_height_meters);
    if (result.ok() && result.value.has_value()) {
        *out_window_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_column(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeVec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    uint64_t material_id,
    uint64_t* out_column_id
) {
    if (handle == nullptr || handle->session == nullptr || out_column_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_column(
        level_id,
        tbe::api::Vec2{.x = position.x, .y = position.y},
        width_meters,
        depth_meters,
        height_meters,
        material_id
    );
    if (result.ok() && result.value.has_value()) {
        *out_column_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_beam(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeVec2 start,
    TbeVec2 end,
    double width_meters,
    double height_meters,
    uint64_t material_id,
    double elevation_offset_meters,
    int vertical_justification,
    uint64_t* out_beam_id
) {
    if (handle == nullptr || handle->session == nullptr || out_beam_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_beam(
        level_id,
        tbe::api::Vec2{.x = start.x, .y = start.y},
        tbe::api::Vec2{.x = end.x, .y = end.y},
        width_meters,
        height_meters,
        material_id,
        elevation_offset_meters,
        vertical_justification
    );
    if (result.ok() && result.value.has_value()) {
        *out_beam_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_proxy(
    TbeEngineHandle* handle,
    const char* name,
    uint64_t level_id,
    TbeVec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    const TbeVec3* vertices,
    size_t vertex_count,
    const uint32_t* indices,
    size_t index_count,
    uint64_t* out_proxy_id
) {
    if (handle == nullptr || handle->session == nullptr || name == nullptr || out_proxy_id == nullptr) {
        return null_handle_error(handle);
    }
    if ((vertex_count > 0 && vertices == nullptr) || (index_count > 0 && indices == nullptr)) {
        return TBE_API_INVALID_ARGUMENT;
    }
    std::vector<tbe::api::Vec3> mesh_vertices;
    mesh_vertices.reserve(vertex_count);
    for (size_t index = 0; index < vertex_count; ++index) {
        mesh_vertices.push_back(tbe::api::Vec3{
            .x = vertices[index].x,
            .y = vertices[index].y,
            .z = vertices[index].z,
        });
    }
    std::vector<uint32_t> mesh_indices;
    mesh_indices.reserve(index_count);
    for (size_t index = 0; index < index_count; ++index) {
        mesh_indices.push_back(indices[index]);
    }
    const auto result = handle->session->create_proxy(
        name,
        level_id,
        tbe::api::Vec2{.x = position.x, .y = position.y},
        width_meters,
        depth_meters,
        height_meters,
        std::move(mesh_vertices),
        std::move(mesh_indices)
    );
    if (result.ok() && result.value.has_value()) {
        *out_proxy_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_stair(
    TbeEngineHandle* handle, uint64_t base_level_id, uint64_t top_level_id,
    TbeVec2 start, TbeVec2 direction, double width_meters, double total_rise_meters,
    double total_run_meters, int riser_count, int tread_count, uint64_t* out_stair_id
) {
    if (handle == nullptr || handle->session == nullptr || out_stair_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_stair(
        base_level_id, top_level_id,
        tbe::api::Vec2{.x = start.x, .y = start.y},
        tbe::api::Vec2{.x = direction.x, .y = direction.y},
        width_meters, total_rise_meters, total_run_meters, riser_count, tread_count, 0
    );
    if (result.ok() && result.value.has_value()) {
        *out_stair_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_stair_layout(
    TbeEngineHandle* handle,
    uint64_t base_level_id,
    uint64_t top_level_id,
    const TbeVec2* path_points,
    size_t path_count,
    double width_meters,
    double total_rise_meters,
    int riser_count,
    int tread_count,
    double landing_depth_meters,
    int layout_kind,
    int railing_enabled,
    uint64_t* out_stair_id
) {
    if (handle == nullptr || handle->session == nullptr || path_points == nullptr || out_stair_id == nullptr) {
        return null_handle_error(handle);
    }
    std::vector<tbe::api::Vec2> points;
    points.reserve(path_count);
    for (size_t index = 0; index < path_count; ++index) {
        points.push_back(tbe::api::Vec2{.x = path_points[index].x, .y = path_points[index].y});
    }
    const auto result = handle->session->create_stair_layout(
        base_level_id,
        top_level_id,
        points,
        width_meters,
        total_rise_meters,
        riser_count,
        tread_count,
        landing_depth_meters,
        layout_kind,
        railing_enabled != 0,
        0
    );
    if (result.ok() && result.value.has_value()) {
        *out_stair_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_update_stair_layout(
    TbeEngineHandle* handle,
    uint64_t stair_id,
    const TbeVec2* path_points,
    size_t path_count,
    double width_meters,
    double landing_depth_meters,
    int layout_kind,
    int railing_enabled
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    if (path_count > 0 && path_points == nullptr) {
        return invalid_argument_error(handle, "stair path points are missing");
    }
    std::vector<tbe::api::Vec2> points;
    points.reserve(path_count);
    for (size_t index = 0; index < path_count; ++index) {
        points.push_back(tbe::api::Vec2{.x = path_points[index].x, .y = path_points[index].y});
    }
    return apply_result(handle, handle->session->update_stair_layout(
        stair_id,
        points,
        width_meters,
        landing_depth_meters,
        layout_kind,
        railing_enabled != 0
    ));
}

TbeApiStatusCode tbe_set_opening_level_lock(TbeEngineHandle* handle, uint64_t opening_id, int locked) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_opening_level_lock(opening_id, locked != 0));
}

TbeApiStatusCode tbe_set_opening_level(TbeEngineHandle* handle, uint64_t opening_id, uint64_t level_id) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_opening_level(opening_id, level_id));
}

TbeApiStatusCode tbe_set_opening_level_constraint(
    TbeEngineHandle* handle,
    uint64_t opening_id,
    uint64_t level_id,
    double level_offset_meters
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->set_opening_level_constraint(opening_id, level_id, level_offset_meters));
}

TbeApiStatusCode tbe_move_hosted_opening(TbeEngineHandle* handle, uint64_t opening_id, double offset_meters) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->move_hosted_opening(opening_id, offset_meters));
}

TbeApiStatusCode tbe_resize_door(TbeEngineHandle* handle, uint64_t door_id, double width_meters, double height_meters) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->resize_door(door_id, width_meters, height_meters));
}

TbeApiStatusCode tbe_resize_window(TbeEngineHandle* handle, uint64_t window_id, double width_meters, double height_meters, double sill_height_meters) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->resize_window(window_id, width_meters, height_meters, sill_height_meters));
}

TbeApiStatusCode tbe_update_hosted_opening(
    TbeEngineHandle* handle,
    uint64_t opening_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(
        handle,
        handle->session->update_hosted_opening(
            opening_id,
            offset_meters,
            width_meters,
            height_meters,
            sill_height_meters
        )
    );
}

TbeApiStatusCode tbe_create_profile(
    TbeEngineHandle* handle,
    int target_kind,
    int draft_mode,
    uint64_t level_id,
    const TbeVec2* points,
    size_t point_count,
    const uint64_t* wall_ids,
    size_t wall_id_count,
    int closed,
    double thickness_meters,
    double height_meters,
    double vertical_offset_meters,
    uint64_t material_id,
    uint64_t assembly_id,
    int roof_type,
    uint64_t* out_first_id,
    uint64_t* out_created_count
) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    tbe::api::ProfileDraftDTO draft{
        .mode = static_cast<tbe::api::ApiProfileDraftMode>(draft_mode),
        .target_kind = static_cast<tbe::api::ApiProfileTargetKind>(target_kind),
        .level_id = {.value = level_id},
        .closed = closed != 0,
        .thickness_meters = thickness_meters,
        .height_meters = height_meters,
        .vertical_offset_meters = vertical_offset_meters,
        .material_id = {.value = material_id},
        .assembly_id = {.value = assembly_id},
        .roof_type = static_cast<tbe::api::ApiRoofType>(roof_type),
    };
    for (size_t index = 0; index < point_count; ++index) {
        draft.points.push_back(tbe::api::Vec2{.x = points[index].x, .y = points[index].y});
    }
    for (size_t index = 0; index < wall_id_count; ++index) {
        draft.picked_wall_ids.push_back({.value = wall_ids[index]});
    }
    const auto result = handle->session->create_elements_from_profile(std::move(draft));
    if (result.ok() && result.value.has_value()) {
        const auto& ids = *result.value;
        if (out_created_count != nullptr) {
            *out_created_count = static_cast<uint64_t>(ids.size());
        }
        if (out_first_id != nullptr && !ids.empty()) {
            *out_first_id = ids.front().value;
        }
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_floor_system_for_room(
    TbeEngineHandle* handle,
    uint64_t room_id,
    uint64_t assembly_id,
    uint64_t* out_floor_id
) {
    if (handle == nullptr || handle->session == nullptr || out_floor_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_floor_system_for_room(room_id, assembly_id);
    if (result.ok() && result.value.has_value()) {
        *out_floor_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_create_ceiling_system_for_room(
    TbeEngineHandle* handle,
    uint64_t room_id,
    uint64_t assembly_id,
    double height_offset_meters,
    uint64_t* out_ceiling_id
) {
    if (handle == nullptr || handle->session == nullptr || out_ceiling_id == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->create_ceiling_system_for_room(room_id, assembly_id, height_offset_meters);
    if (result.ok() && result.value.has_value()) {
        *out_ceiling_id = result.value->value;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_delete_element(TbeEngineHandle* handle, uint64_t element_id) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->delete_element(element_id));
}

TbeApiStatusCode tbe_detect_rooms(TbeEngineHandle* handle, uint64_t* out_room_count) {
    if (handle == nullptr || handle->session == nullptr || out_room_count == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->detect_rooms();
    if (result.ok() && result.value.has_value()) {
        *out_room_count = static_cast<uint64_t>(result.value->size());
    }
    return apply_result(handle, result);
}


} // extern "C"
