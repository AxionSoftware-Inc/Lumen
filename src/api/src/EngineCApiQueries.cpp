#include "EngineCApiInternal.hpp"

extern "C" {

TbeApiStatusCode tbe_generate_schedules(TbeEngineHandle* handle, TbeScheduleSummary* out_summary) {
    if (handle == nullptr || handle->session == nullptr || out_summary == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->generate_schedules();
    if (result.ok() && result.value.has_value()) {
        const auto& summary = *result.value;
        out_summary->wall_rows = summary.wall_rows;
        out_summary->opening_rows = summary.opening_rows;
        out_summary->room_rows = summary.room_rows;
        out_summary->slab_rows = summary.slab_rows;
        out_summary->roof_rows = summary.roof_rows;
        out_summary->column_rows = summary.column_rows;
        out_summary->beam_rows = summary.beam_rows;
        out_summary->stair_rows = summary.stair_rows;
        out_summary->floor_rows = summary.floor_rows;
        out_summary->ceiling_rows = summary.ceiling_rows;
        out_summary->material_takeoff_rows = summary.material_takeoff_rows;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_validate(TbeEngineHandle* handle, TbeValidationSummary* out_summary) {
    if (handle == nullptr || handle->session == nullptr || out_summary == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->get_validation_report();
    if (result.ok() && result.value.has_value()) {
        const auto& summary = *result.value;
        out_summary->issue_count = summary.issue_count;
        out_summary->warning_count = summary.warning_count;
        out_summary->error_count = summary.error_count;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_rebuild_spatial_index(TbeEngineHandle* handle) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->rebuild_spatial_index());
}

TbeApiStatusCode tbe_spatial_index_stats(TbeEngineHandle* handle, TbeSpatialIndexStats* out_stats) {
    if (handle == nullptr || handle->session == nullptr || out_stats == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->spatial_index_stats();
    if (result.ok() && result.value.has_value()) {
        const auto& stats = *result.value;
        out_stats->version = stats.version;
        out_stats->element_count = static_cast<uint64_t>(stats.element_bounds_count);
        out_stats->bucket_count = static_cast<uint64_t>(stats.bucket_count);
        out_stats->average_bucket_occupancy = stats.average_bucket_occupancy;
        out_stats->max_bucket_occupancy = static_cast<uint64_t>(stats.max_bucket_occupancy);
        out_stats->dirty = stats.dirty ? 1 : 0;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_query_rect(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeRect2 bounds,
    TbeElementIdListResult* out_result
) {
    if (handle == nullptr || handle->session == nullptr || out_result == nullptr) {
        return null_handle_error(handle);
    }
    out_result->count = 0;
    out_result->element_ids = nullptr;
    if (!std::isfinite(bounds.min_x) || !std::isfinite(bounds.min_y) ||
        !std::isfinite(bounds.max_x) || !std::isfinite(bounds.max_y) ||
        bounds.min_x > bounds.max_x || bounds.min_y > bounds.max_y) {
        handle->last_error = "query rectangle must be finite and normalized";
        return TBE_API_INVALID_ARGUMENT;
    }
    const auto result = handle->session->query_rect(
        tbe::api::ElementIdDTO{.value = level_id},
        tbe::api::AABB2D{
            .min_x = bounds.min_x,
            .min_y = bounds.min_y,
            .max_x = bounds.max_x,
            .max_y = bounds.max_y,
        }
    );
    if (result.ok() && result.value.has_value()) {
        const auto& elements = *result.value;
        out_result->count = static_cast<uint64_t>(elements.size());
        if (!elements.empty()) {
            auto* ids = static_cast<uint64_t*>(std::malloc(sizeof(uint64_t) * elements.size()));
            if (ids == nullptr) {
                handle->last_error = "failed to allocate rectangle query buffer";
                return TBE_API_INTERNAL_ERROR;
            }
            for (std::size_t index = 0; index < elements.size(); ++index) {
                ids[index] = elements[index].id.value;
            }
            out_result->element_ids = ids;
        }
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_hit_test_point(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeVec2 point,
    double tolerance_meters,
    TbeHitTestResult* out_result
) {
    if (handle == nullptr || handle->session == nullptr || out_result == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->hit_test_point(tbe::api::HitTestPoint{
        .level_id = tbe::api::ElementIdDTO{.value = level_id},
        .point = tbe::api::Vec2{.x = point.x, .y = point.y},
        .tolerance_meters = tolerance_meters,
    });
    if (result.ok() && result.value.has_value()) {
        const auto& candidates = *result.value;
        out_result->candidate_count = static_cast<uint64_t>(candidates.size());
        if (!candidates.empty()) {
            const auto& first = candidates.front();
            out_result->element_id = first.element_id.value;
            out_result->element_kind = static_cast<int>(first.element_kind);
            out_result->hit_kind = static_cast<int>(first.hit_kind);
            out_result->distance_meters = first.distance_meters;
            out_result->priority = first.priority;
        } else {
            out_result->element_id = 0;
            out_result->element_kind = 0;
            out_result->hit_kind = 0;
            out_result->distance_meters = 0.0;
            out_result->priority = 0;
        }
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_hit_test_candidates(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeVec2 point,
    double tolerance_meters,
    TbeHitTestCandidatesResult* out_result
) {
    if (handle == nullptr || handle->session == nullptr || out_result == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->hit_test_point(tbe::api::HitTestPoint{
        .level_id = tbe::api::ElementIdDTO{.value = level_id},
        .point = tbe::api::Vec2{.x = point.x, .y = point.y},
        .tolerance_meters = tolerance_meters,
    });
    out_result->candidate_count = 0;
    out_result->candidates = nullptr;
    if (result.ok() && result.value.has_value()) {
        const auto& candidates = *result.value;
        out_result->candidate_count = static_cast<uint64_t>(candidates.size());
        if (!candidates.empty()) {
            auto* buffer = static_cast<TbeHitTestCandidate*>(std::malloc(sizeof(TbeHitTestCandidate) * candidates.size()));
            if (buffer == nullptr) {
                handle->last_error = "failed to allocate hit candidate buffer";
                return TBE_API_INTERNAL_ERROR;
            }
            for (std::size_t i = 0; i < candidates.size(); ++i) {
                const auto& candidate = candidates[i];
                buffer[i] = TbeHitTestCandidate{
                    .element_id = candidate.element_id.value,
                    .element_kind = static_cast<int>(candidate.element_kind),
                    .hit_kind = static_cast<int>(candidate.hit_kind),
                    .distance_meters = candidate.distance_meters,
                    .priority = candidate.priority,
                };
            }
            out_result->candidates = buffer;
        }
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_compute_wall_free_intervals(
    TbeEngineHandle* handle,
    uint64_t wall_id,
    double requested_width_meters,
    double clearance_meters,
    TbeWallFreeIntervalsResult* out_result
) {
    if (handle == nullptr || handle->session == nullptr || out_result == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->compute_wall_free_intervals(wall_id, requested_width_meters, clearance_meters);
    if (result.ok() && result.value.has_value()) {
        out_result->wall_id = wall_id;
        out_result->interval_count = static_cast<uint64_t>(result.value->size());
        out_result->intervals = nullptr;
        if (!result.value->empty()) {
            auto* intervals = static_cast<TbeWallInterval*>(std::malloc(sizeof(TbeWallInterval) * result.value->size()));
            if (intervals == nullptr) {
                handle->last_error = "failed to allocate intervals buffer";
                return TBE_API_INTERNAL_ERROR;
            }
            for (std::size_t i = 0; i < result.value->size(); ++i) {
                intervals[i] = TbeWallInterval{
                    .start_offset_meters = result.value->at(i).start_offset_meters,
                    .end_offset_meters = result.value->at(i).end_offset_meters,
                    .length_meters = result.value->at(i).length_meters,
                };
            }
            out_result->intervals = intervals;
        }
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_best_snap(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeVec2 point,
    double tolerance_meters,
    TbeSnapResult* out_result
) {
    if (handle == nullptr || handle->session == nullptr || out_result == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->best_snap(
        tbe::api::ElementIdDTO{.value = level_id},
        tbe::api::Vec2{.x = point.x, .y = point.y},
        tolerance_meters
    );
    if (result.ok() && result.value.has_value()) {
        const auto& snap = *result.value;
        out_result->x = snap.point.x;
        out_result->y = snap.point.y;
        out_result->snap_type = static_cast<int>(snap.type);
        out_result->source_element_id = snap.source_element_id.has_value() ? snap.source_element_id->value : 0;
        out_result->distance_meters = snap.distance_meters;
        out_result->priority = snap.priority;
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_find_wall_host_at_point(
    TbeEngineHandle* handle,
    uint64_t level_id,
    TbeVec2 point,
    double tolerance_meters,
    double requested_width_meters,
    double clearance_meters,
    TbeWallHostPlacement* out_result
) {
    if (handle == nullptr || handle->session == nullptr || out_result == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->find_wall_host_at_point(
        tbe::api::ElementIdDTO{.value = level_id},
        tbe::api::Vec2{.x = point.x, .y = point.y},
        tolerance_meters,
        requested_width_meters,
        clearance_meters
    );
    if (result.ok() && result.value.has_value()) {
        const auto& placement = *result.value;
        out_result->wall_id = placement.wall_id.value;
        out_result->requested_offset_meters = placement.requested_offset_meters;
        out_result->wall_local_offset_meters = placement.wall_local_offset_meters;
        out_result->adjusted_valid_offset_meters = placement.adjusted_valid_offset_meters;
        out_result->valid = placement.valid ? 1 : 0;
        out_result->warning_count = static_cast<int>(placement.warnings.size());
        out_result->interval_count = static_cast<uint64_t>(placement.free_intervals.size());
        out_result->intervals = nullptr;
        if (!placement.free_intervals.empty()) {
            auto* intervals = static_cast<TbeWallInterval*>(std::malloc(sizeof(TbeWallInterval) * placement.free_intervals.size()));
            if (intervals == nullptr) {
                handle->last_error = "failed to allocate placement intervals buffer";
                return TBE_API_INTERNAL_ERROR;
            }
            for (std::size_t i = 0; i < placement.free_intervals.size(); ++i) {
                intervals[i] = TbeWallInterval{
                    .start_offset_meters = placement.free_intervals[i].start_offset_meters,
                    .end_offset_meters = placement.free_intervals[i].end_offset_meters,
                    .length_meters = placement.free_intervals[i].length_meters,
                };
            }
            out_result->intervals = intervals;
        }
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_undo(TbeEngineHandle* handle) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->undo());
}

TbeApiStatusCode tbe_redo(TbeEngineHandle* handle) {
    if (handle == nullptr || handle->session == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->redo());
}

TbeApiStatusCode tbe_export_ifc(TbeEngineHandle* handle, const char* path) {
    if (handle == nullptr || handle->session == nullptr || path == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->export_ifc(path));
}

TbeApiStatusCode tbe_import_ifc(TbeEngineHandle* handle, const char* path, int load_mode) {
    if (handle == nullptr || handle->session == nullptr || path == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->import_ifc(path, static_cast<tbe::api::LoadMode>(load_mode)));
}

TbeApiStatusCode tbe_compile_bim_cache(
    TbeEngineHandle* handle,
    const char* source_ifc_path,
    const char* cache_path,
    TbeBimCacheStats* out_stats
) {
    if (handle == nullptr || handle->session == nullptr || source_ifc_path == nullptr ||
        cache_path == nullptr || out_stats == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->compile_bim_cache(source_ifc_path, cache_path);
    if (result.ok() && result.value.has_value()) {
        copy_bim_cache_stats(*result.value, out_stats);
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_inspect_bim_cache(
    TbeEngineHandle* handle,
    const char* source_ifc_path,
    const char* cache_path,
    TbeBimCacheStats* out_stats
) {
    if (handle == nullptr || handle->session == nullptr || source_ifc_path == nullptr ||
        cache_path == nullptr || out_stats == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->inspect_bim_cache(source_ifc_path, cache_path);
    if (result.ok() && result.value.has_value()) {
        copy_bim_cache_stats(*result.value, out_stats);
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_get_unit_settings(TbeEngineHandle* handle, char** out_json) {
    if (handle == nullptr || handle->session == nullptr || out_json == nullptr) return null_handle_error(handle);
    const auto result = handle->session->get_unit_settings();
    if (!result.ok() || !result.value.has_value()) return apply_result(handle, result);
    const auto& settings = *result.value;
    std::ostringstream json;
    json << "{\"system\":\"" << settings.system << "\",\"length\":\"" << settings.length
         << "\",\"angle\":\"" << settings.angle << "\"}";
    const auto value = json.str();
    auto* buffer = static_cast<char*>(std::malloc(value.size() + 1));
    if (buffer == nullptr) {
        handle->last_error = "failed to allocate unit settings buffer";
        return TBE_API_INTERNAL_ERROR;
    }
    std::memcpy(buffer, value.c_str(), value.size() + 1);
    *out_json = buffer;
    handle->last_error.clear();
    return TBE_API_OK;
}

TbeApiStatusCode tbe_set_unit_settings(TbeEngineHandle* handle, const char* system, const char* length, const char* angle) {
    if (handle == nullptr || handle->session == nullptr || system == nullptr || length == nullptr || angle == nullptr) return null_handle_error(handle);
    return apply_result(handle, handle->session->set_unit_settings(tbe::api::UnitSettingsDTO{system, length, angle}));
}

TbeApiStatusCode tbe_get_history_counts(
    TbeEngineHandle* handle,
    uint64_t* out_undo_count,
    uint64_t* out_redo_count
) {
    if (handle == nullptr || handle->session == nullptr || out_undo_count == nullptr || out_redo_count == nullptr) {
        return null_handle_error(handle);
    }
    const auto result = handle->session->get_history_summary();
    if (result.ok() && result.value.has_value()) {
        *out_undo_count = static_cast<uint64_t>(result.value->undo_count);
        *out_redo_count = static_cast<uint64_t>(result.value->redo_count);
    }
    return apply_result(handle, result);
}

TbeApiStatusCode tbe_export_svg(TbeEngineHandle* handle, const char* path) {
    if (handle == nullptr || handle->session == nullptr || path == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->export_svg(path));
}

TbeApiStatusCode tbe_export_obj(TbeEngineHandle* handle, const char* path) {
    if (handle == nullptr || handle->session == nullptr || path == nullptr) {
        return null_handle_error(handle);
    }
    return apply_result(handle, handle->session->export_obj(path));
}

TbeApiStatusCode tbe_get_render_scene_json(TbeEngineHandle* handle, char** out_json) {
    if (handle == nullptr || handle->session == nullptr || out_json == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(handle, handle->session->get_render_scene_json(), out_json);
}

TbeApiStatusCode tbe_get_render_scene_json_full_primary(TbeEngineHandle* handle, char** out_json) {
    if (handle == nullptr || handle->session == nullptr || out_json == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(handle, handle->session->get_render_scene_json_full_primary(), out_json);
}

TbeApiStatusCode tbe_get_render_scene_json_primary(
    TbeEngineHandle* handle,
    uint64_t active_level_id,
    char** out_json
) {
    if (handle == nullptr || handle->session == nullptr || out_json == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(
        handle,
        handle->session->get_render_scene_json_primary(active_level_id),
        out_json
    );
}

TbeApiStatusCode tbe_get_render_scene_json_openings(
    TbeEngineHandle* handle,
    uint64_t active_level_id,
    char** out_json
) {
    if (handle == nullptr || handle->session == nullptr || out_json == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(
        handle,
        handle->session->get_render_scene_json_openings(active_level_id),
        out_json
    );
}

TbeApiStatusCode tbe_get_render_scene_json_near_level(
    TbeEngineHandle* handle,
    uint64_t active_level_id,
    int adjacent_level_count,
    char** out_json
) {
    if (handle == nullptr || handle->session == nullptr || out_json == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(
        handle,
        handle->session->get_render_scene_json_near_level(active_level_id, adjacent_level_count),
        out_json
    );
}

namespace {

TbeApiStatusCode copy_binary_result(
    TbeEngineHandle* handle,
    const tbe::api::ApiResult<std::vector<std::uint8_t>>& result,
    uint8_t** out_bytes,
    uint64_t* out_size
) {
    *out_bytes = nullptr;
    *out_size = 0;
    if (!result.ok()) {
        handle->last_error = result.message;
        return to_c_status(result.status);
    }
    const auto size = result.value->size();
    auto* buffer = static_cast<uint8_t*>(std::malloc(size == 0 ? 1 : size));
    if (buffer == nullptr) {
        handle->last_error = "out of memory";
        return TBE_API_INTERNAL_ERROR;
    }
    if (size > 0) {
        std::memcpy(buffer, result.value->data(), size);
    }
    handle->last_error.clear();
    *out_bytes = buffer;
    *out_size = static_cast<uint64_t>(size);
    return TBE_API_OK;
}

} // namespace

TbeApiStatusCode tbe_get_render_scene_binary(
    TbeEngineHandle* handle,
    uint8_t** out_bytes,
    uint64_t* out_size
) {
    if (handle == nullptr || handle->session == nullptr || out_bytes == nullptr || out_size == nullptr) {
        return null_handle_error(handle);
    }
    return copy_binary_result(handle, handle->session->get_render_scene_binary(), out_bytes, out_size);
}

TbeApiStatusCode tbe_get_render_scene_binary_full_primary(
    TbeEngineHandle* handle,
    uint8_t** out_bytes,
    uint64_t* out_size
) {
    if (handle == nullptr || handle->session == nullptr || out_bytes == nullptr || out_size == nullptr) {
        return null_handle_error(handle);
    }
    return copy_binary_result(handle, handle->session->get_render_scene_binary_full_primary(), out_bytes, out_size);
}

TbeApiStatusCode tbe_get_render_scene_binary_primary(
    TbeEngineHandle* handle,
    uint64_t active_level_id,
    uint8_t** out_bytes,
    uint64_t* out_size
) {
    if (handle == nullptr || handle->session == nullptr || out_bytes == nullptr || out_size == nullptr) {
        return null_handle_error(handle);
    }
    return copy_binary_result(
        handle,
        handle->session->get_render_scene_binary_primary(active_level_id),
        out_bytes,
        out_size
    );
}

TbeApiStatusCode tbe_get_render_scene_binary_openings(
    TbeEngineHandle* handle,
    uint64_t active_level_id,
    uint8_t** out_bytes,
    uint64_t* out_size
) {
    if (handle == nullptr || handle->session == nullptr || out_bytes == nullptr || out_size == nullptr) {
        return null_handle_error(handle);
    }
    return copy_binary_result(
        handle,
        handle->session->get_render_scene_binary_openings(active_level_id),
        out_bytes,
        out_size
    );
}

TbeApiStatusCode tbe_get_render_scene_binary_near_level(
    TbeEngineHandle* handle,
    uint64_t active_level_id,
    int adjacent_level_count,
    uint8_t** out_bytes,
    uint64_t* out_size
) {
    if (handle == nullptr || handle->session == nullptr || out_bytes == nullptr || out_size == nullptr) {
        return null_handle_error(handle);
    }
    return copy_binary_result(
        handle,
        handle->session->get_render_scene_binary_near_level(active_level_id, adjacent_level_count),
        out_bytes,
        out_size
    );
}

TbeApiStatusCode tbe_get_section_scene_json(TbeEngineHandle* handle, TbeVec2 start, TbeVec2 end, char** out_json) {
    if (handle == nullptr || handle->session == nullptr || out_json == nullptr) {
        return null_handle_error(handle);
    }
    return copy_string_result(
        handle,
        handle->session->get_section_scene_json(
            tbe::api::Vec2{.x = start.x, .y = start.y},
            tbe::api::Vec2{.x = end.x, .y = end.y}
        ),
        out_json
    );
}


} // extern "C"
