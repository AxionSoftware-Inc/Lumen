#include "EngineApiSchedules.hpp"
#include "EngineApiQueries.hpp"
#include "EngineApiInternal.hpp"

#include <algorithm>
#include <map>
#include <string>
#include <vector>

namespace tbe::api::detail {

using tbe::core::Document;
using tbe::core::Element;
using tbe::core::ElementId;

std::vector<RoomDTO> build_room_cache(const Document& document) {
    std::vector<RoomDTO> rooms;
    for (const auto& element : document.elements()) {
        if (element.room() != nullptr) {
            rooms.push_back(to_room_dto(element));
        }
    }
    return rooms;
}

std::vector<WallScheduleDTO> build_wall_schedule_cache(const Document& document) {
    std::vector<WallScheduleDTO> rows;
    for (const auto& row : document.generate_wall_schedule()) {
        rows.push_back(WallScheduleDTO{
            .wall_id = to_id(row.wall_id),
            .level_id = to_id(row.level_id),
            .wall_type_name = row.wall_type_name,
            .length_meters = row.length_meters,
            .thickness_meters = row.thickness_meters,
            .height_meters = row.height_meters,
            .gross_area_square_meters = row.gross_area_square_meters,
            .opening_area_square_meters = row.opening_area_square_meters,
            .net_area_square_meters = row.net_area_square_meters,
            .gross_volume_cubic_meters = row.gross_volume_cubic_meters,
            .net_volume_cubic_meters = row.net_volume_cubic_meters,
            .material_volume_by_id = [&]() {
                std::map<std::uint64_t, double> volumes;
                for (const auto& [material_id, volume] : row.material_volume_by_id) {
                    volumes[material_id] = volume;
                }
                return volumes;
            }(),
            .material_cost_by_id = [&]() {
                std::map<std::uint64_t, double> costs;
                for (const auto& [material_id, cost] : row.material_cost_by_id) {
                    costs[material_id] = cost;
                }
                return costs;
            }(),
        });
    }
    return rows;
}

std::vector<OpeningScheduleDTO> build_opening_schedule_cache(const Document& document) {
    std::vector<OpeningScheduleDTO> rows;
    for (const auto& row : document.generate_opening_schedule()) {
        rows.push_back(OpeningScheduleDTO{
            .element_id = to_id(row.element_id),
            .type = row.type == tbe::core::OpeningKind::Door ? "Door" : "Window",
            .host_wall_id = to_id(row.host_wall_id),
            .width_meters = row.width_meters,
            .height_meters = row.height_meters,
            .area_square_meters = row.area_square_meters,
            .level_id = to_id(row.level_id),
        });
    }
    return rows;
}

std::vector<RoomScheduleDTO> build_room_schedule_cache(const Document& document) {
    std::vector<RoomScheduleDTO> rows;
    for (const auto& row : document.generate_room_schedule()) {
        rows.push_back(RoomScheduleDTO{
            .room_id = to_id(row.room_id),
            .level_id = to_id(row.level_id),
            .centerline_area_square_meters = row.centerline_area_square_meters,
            .interior_area_square_meters = row.interior_area_square_meters,
            .interior_perimeter_meters = row.interior_perimeter_meters,
            .baseboard_length_meters = row.baseboard_length_meters,
            .floor_finish_area_square_meters = row.floor_finish_area_square_meters,
            .ceiling_area_square_meters = row.ceiling_area_square_meters,
            .interior_wall_finish_area_square_meters = row.interior_wall_finish_area_square_meters,
        });
    }
    return rows;
}

std::vector<MaterialTakeoffSummaryDTO> build_material_takeoff_cache(const Document& document) {
    std::vector<MaterialTakeoffSummaryDTO> rows;
    for (const auto& row : document.generate_material_takeoff()) {
        const auto* material = document.get_material(row.material_id);
        rows.push_back(MaterialTakeoffSummaryDTO{
            .material_id = to_id(row.material_id),
            .material_name = row.material_name,
            .quantity_type = to_api_quantity_type(row.quantity_type),
            .quantity = row.quantity,
            .unit = row.unit,
            .unit_cost = material == nullptr ? std::nullopt : material->unit_cost,
            .estimated_cost = row.estimated_cost,
        });
    }
    return rows;
}

DirtySummaryDTO build_dirty_summary(const FreshnessSummaryDTO& freshness) {
    DirtySummaryDTO summary{
        .has_room_metrics_work = is_non_clean(freshness.room_metrics),
        .has_geometry_work = is_non_clean(freshness.geometry),
        .has_schedule_work = is_non_clean(freshness.schedules),
        .has_material_takeoff_work = is_non_clean(freshness.material_takeoff),
        .has_validation_work = is_non_clean(freshness.validation_report),
        .has_export_work = is_non_clean(freshness.exports),
    };
    const auto count_state = [&](FreshnessState state) {
        if (state == FreshnessState::Dirty) {
            ++summary.dirty_categories;
        } else if (state == FreshnessState::Stale) {
            ++summary.stale_categories;
        }
    };
    count_state(freshness.room_metrics);
    count_state(freshness.geometry);
    count_state(freshness.schedules);
    count_state(freshness.material_takeoff);
    count_state(freshness.validation_report);
    count_state(freshness.exports);
    return summary;
}

ApiVoidResult recompute_impl(EngineSession::Impl& impl, ComputeMode mode) {
    try {
        if (mode == ComputeMode::FinalExact) {
            impl.freshness = FreshnessSummaryDTO{
                .room_metrics = FreshnessState::Computing,
                .geometry = FreshnessState::Computing,
                .schedules = FreshnessState::Computing,
                .material_takeoff = FreshnessState::Computing,
                .validation_report = FreshnessState::Computing,
                .exports = FreshnessState::Computing,
            };
            impl.document().recompute_all_rooms();
            impl.document().regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
            (void)impl.document().dependency_graph();
            const auto& document = impl.document();
            auto rooms_job = impl.final_compute_jobs.submit([&document]() {
                return build_room_cache(document);
            });
            auto wall_schedule_job = impl.final_compute_jobs.submit([&document]() {
                return build_wall_schedule_cache(document);
            });
            auto opening_schedule_job = impl.final_compute_jobs.submit([&document]() {
                return build_opening_schedule_cache(document);
            });
            auto room_schedule_job = impl.final_compute_jobs.submit([&document]() {
                return build_room_schedule_cache(document);
            });
            auto takeoff_job = impl.final_compute_jobs.submit([&document]() {
                return build_material_takeoff_cache(document);
            });
            auto validation_job = impl.final_compute_jobs.submit([&document]() {
                return to_validation_report(document.validate_document());
            });
            impl.cached_rooms = rooms_job.get();
            impl.cached_wall_schedule = wall_schedule_job.get();
            impl.cached_opening_schedule = opening_schedule_job.get();
            impl.cached_room_schedule = room_schedule_job.get();
            impl.cached_material_takeoff = takeoff_job.get();
            impl.cached_validation = validation_job.get();
            impl.freshness = FreshnessSummaryDTO{
                .room_metrics = FreshnessState::Clean,
                .geometry = FreshnessState::Clean,
                .schedules = FreshnessState::Clean,
                .material_takeoff = FreshnessState::Clean,
                .validation_report = FreshnessState::Clean,
                .exports = FreshnessState::Clean,
            };
            rebuild_spatial_index_impl(impl);
            return success_void();
        }

        impl.freshness.geometry = FreshnessState::Computing;
        impl.document().regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
        impl.freshness.geometry = FreshnessState::Clean;

        if (mode == ComputeMode::InteractivePreview) {
            impl.freshness.room_metrics = dirty_or_stale(impl.freshness.room_metrics);
            impl.freshness.schedules = dirty_or_stale(impl.freshness.schedules);
            impl.freshness.material_takeoff = dirty_or_stale(impl.freshness.material_takeoff);
            impl.freshness.validation_report = dirty_or_stale(impl.freshness.validation_report);
        } else {
            impl.freshness.room_metrics = FreshnessState::Computing;
            (void)impl.document().recompute_dirty_rooms();
            impl.cached_rooms = build_room_cache(impl.document());
            impl.freshness.room_metrics = FreshnessState::Clean;
        }
        impl.spatial_index_dirty = true;

        return success_void();
    } catch (const std::exception& error) {
        impl.freshness.room_metrics = FreshnessState::Failed;
        impl.freshness.geometry = FreshnessState::Failed;
        return error_void(status_from_exception(error), error.what());
    }
}

} // namespace tbe::api::detail

namespace tbe::api {

using namespace tbe::api::detail;

ApiResult<std::vector<WallScheduleDTO>> EngineSession::generate_wall_schedule() {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<WallScheduleDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_wall_schedule = build_wall_schedule_cache(impl_->document());
    impl_->freshness.schedules = FreshnessState::Clean;
    ApiResult<std::vector<WallScheduleDTO>> result = success_result(*impl_->cached_wall_schedule);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<RoomScheduleDTO>> EngineSession::generate_room_schedule() {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<RoomScheduleDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_room_schedule = build_room_schedule_cache(impl_->document());
    impl_->freshness.schedules = FreshnessState::Clean;
    ApiResult<std::vector<RoomScheduleDTO>> result = success_result(*impl_->cached_room_schedule);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<MaterialTakeoffSummaryDTO>> EngineSession::generate_material_takeoff_summary() {
    auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
    if (!recompute.ok()) {
        return error_result<std::vector<MaterialTakeoffSummaryDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_material_takeoff = build_material_takeoff_cache(impl_->document());
    impl_->freshness.material_takeoff = FreshnessState::Clean;
    ApiResult<std::vector<MaterialTakeoffSummaryDTO>> result = success_result(*impl_->cached_material_takeoff);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<ValidationReportDTO> EngineSession::generate_validation_report() {
    auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
    if (!recompute.ok()) {
        return error_result<ValidationReportDTO>(recompute.status, recompute.message);
    }
    impl_->cached_validation = to_validation_report(impl_->document().validate_document());
    impl_->freshness.validation_report = FreshnessState::Clean;
    ApiResult<ValidationReportDTO> result = success_result(*impl_->cached_validation);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiVoidResult EngineSession::export_svg(const std::string& path) const {
    return const_cast<EngineSession*>(this)->export_svg_cached(path, false);
}

ApiVoidResult EngineSession::export_svg_cached(const std::string& path, bool allow_stale) const {
    if (!allow_stale) {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) {
            return recompute;
        }
    }
    auto result = query_void([&]() {
        impl_->document().export_floorplan_svg(path);
    });
    result.freshness = allow_stale ? impl_->freshness.exports : FreshnessState::Clean;
    if (result.ok()) {
        impl_->freshness.exports = FreshnessState::Clean;
    }
    return result;
}

ApiVoidResult EngineSession::export_obj(const std::string& path) const {
    return const_cast<EngineSession*>(this)->export_obj_cached(path, false);
}

ApiVoidResult EngineSession::export_obj_cached(const std::string& path, bool allow_stale) const {
    if (!allow_stale) {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) {
            return recompute;
        }
    }
    auto result = query_void([&]() {
        impl_->document().export_mesh_obj(path);
    });
    result.freshness = allow_stale ? impl_->freshness.exports : FreshnessState::Clean;
    if (result.ok()) {
        impl_->freshness.exports = FreshnessState::Clean;
    }
    return result;
}

ApiResult<std::vector<WallScheduleDTO>> EngineSession::get_wall_schedule() const {
    return const_cast<EngineSession*>(this)->generate_wall_schedule();
}

ApiResult<std::vector<SlabScheduleDTO>> EngineSession::get_slab_schedule() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<SlabScheduleDTO>>(recompute.status, recompute.message);
    }
    std::vector<SlabScheduleDTO> rows;
    for (const auto& row : impl_->document().generate_slab_schedule()) {
        SlabScheduleDTO dto{
            .slab_id = to_id(row.slab_id),
            .level_id = to_id(row.level_id),
            .area_square_meters = row.area_square_meters,
            .thickness_meters = row.thickness_meters,
            .volume_cubic_meters = row.volume_cubic_meters,
            .material_or_assembly_name = row.material_or_assembly_name,
        };
        for (const auto& [material_id, volume] : row.material_volume_by_id) {
            dto.material_volume_by_id[material_id] = volume;
        }
        for (const auto& [material_id, cost] : row.material_cost_by_id) {
            dto.material_cost_by_id[material_id] = cost;
        }
        rows.push_back(std::move(dto));
    }
    return success_result(std::move(rows));
}

ApiResult<std::vector<WallScheduleDTO>> EngineSession::get_cached_wall_schedule() const {
    ApiResult<std::vector<WallScheduleDTO>> result;
    result.freshness = impl_->freshness.schedules;
    if (impl_->cached_wall_schedule.has_value()) {
        result.value = *impl_->cached_wall_schedule;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached wall schedule available";
    return result;
}

ApiResult<std::vector<OpeningScheduleDTO>> EngineSession::get_opening_schedule() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<OpeningScheduleDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_opening_schedule = build_opening_schedule_cache(impl_->document());
    ApiResult<std::vector<OpeningScheduleDTO>> result = success_result(*impl_->cached_opening_schedule);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<RoomScheduleDTO>> EngineSession::get_room_schedule() const {
    return const_cast<EngineSession*>(this)->generate_room_schedule();
}

ApiResult<std::vector<RoomScheduleDTO>> EngineSession::get_cached_room_schedule() const {
    ApiResult<std::vector<RoomScheduleDTO>> result;
    result.freshness = impl_->freshness.schedules;
    if (impl_->cached_room_schedule.has_value()) {
        result.value = *impl_->cached_room_schedule;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached room schedule available";
    return result;
}

ApiResult<std::vector<MaterialTakeoffSummaryDTO>> EngineSession::get_material_takeoff_summary() const {
    return const_cast<EngineSession*>(this)->generate_material_takeoff_summary();
}

ApiResult<std::vector<MaterialTakeoffSummaryDTO>> EngineSession::get_cached_material_takeoff_summary() const {
    ApiResult<std::vector<MaterialTakeoffSummaryDTO>> result;
    result.freshness = impl_->freshness.material_takeoff;
    if (impl_->cached_material_takeoff.has_value()) {
        result.value = *impl_->cached_material_takeoff;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached material takeoff available";
    return result;
}

ApiResult<ValidationReportDTO> EngineSession::get_validation_report() const {
    return const_cast<EngineSession*>(this)->generate_validation_report();
}

ApiResult<ValidationReportDTO> EngineSession::get_cached_validation_report() const {
    ApiResult<ValidationReportDTO> result;
    result.freshness = impl_->freshness.validation_report;
    if (impl_->cached_validation.has_value()) {
        result.value = *impl_->cached_validation;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached validation report available";
    return result;
}

ApiResult<DependencyGraphSummaryDTO> EngineSession::get_dependency_graph_summary() const {
    return query_result<DependencyGraphSummaryDTO>([&]() {
        const auto& graph = impl_->document().dependency_graph();
        return DependencyGraphSummaryDTO{
            .version = impl_->document().dependency_graph_version(),
            .rooms_by_wall_entries = graph.rooms_by_wall.size(),
            .openings_by_wall_entries = graph.openings_by_wall.size(),
            .connected_walls_entries = graph.connected_walls_by_wall.size(),
            .geometry_dependency_entries = graph.geometry_by_element.size(),
        };
    });
}

ApiResult<ScheduleSummaryDTO> EngineSession::generate_schedules() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
    if (!recompute.ok()) {
        return error_result<ScheduleSummaryDTO>(recompute.status, recompute.message);
    }
    ApiResult<ScheduleSummaryDTO> result = success_result(ScheduleSummaryDTO{
        .wall_rows = impl_->document().generate_wall_schedule().size(),
        .opening_rows = impl_->document().generate_opening_schedule().size(),
        .room_rows = impl_->document().generate_room_schedule().size(),
        .slab_rows = impl_->document().generate_slab_schedule().size(),
        .roof_rows = impl_->document().generate_roof_schedule().size(),
        .column_rows = impl_->document().generate_column_schedule().size(),
        .beam_rows = impl_->document().generate_beam_schedule().size(),
        .stair_rows = impl_->document().generate_stair_schedule().size(),
        .floor_rows = impl_->document().generate_floor_finish_schedule().size(),
        .ceiling_rows = impl_->document().generate_ceiling_schedule().size(),
        .material_takeoff_rows = impl_->document().generate_material_takeoff().size(),
    });
    result.freshness = FreshnessState::Clean;
    return result;
}

} // namespace tbe::api
