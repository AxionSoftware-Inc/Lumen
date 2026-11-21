#pragma once

#include "EngineApiInternal.hpp"

namespace tbe::api::detail {

void rebuild_spatial_index_impl(EngineSession::Impl& impl);
void ensure_spatial_index(EngineSession::Impl& impl);
const LevelSpatialIndex* find_level_spatial_index(EngineSession::Impl& impl, tbe::core::ElementId level_id);
std::vector<std::size_t> query_level_indices(const LevelSpatialIndex& level_index, AABB2D bounds);
std::vector<WallFreeIntervalDTO> compute_wall_free_intervals_for_entry(const tbe::core::Element& wall_element, double requested_width_meters, double clearance_meters);

} // namespace tbe::api::detail
