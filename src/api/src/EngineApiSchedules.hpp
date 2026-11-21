#pragma once

#include "EngineApiInternal.hpp"

namespace tbe::api::detail {

std::vector<RoomDTO> build_room_cache(const tbe::core::Document& document);
std::vector<WallScheduleDTO> build_wall_schedule_cache(const tbe::core::Document& document);
std::vector<OpeningScheduleDTO> build_opening_schedule_cache(const tbe::core::Document& document);
std::vector<RoomScheduleDTO> build_room_schedule_cache(const tbe::core::Document& document);
std::vector<MaterialTakeoffSummaryDTO> build_material_takeoff_cache(const tbe::core::Document& document);
DirtySummaryDTO build_dirty_summary(const FreshnessSummaryDTO& freshness);
ApiVoidResult recompute_impl(EngineSession::Impl& impl, ComputeMode mode);

} // namespace tbe::api::detail
