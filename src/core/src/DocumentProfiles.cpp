#include "tbe/core/Document.hpp"
#include "DocumentInternal.hpp"

#include <algorithm>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace tbe::core {
using namespace detail;

namespace {

void validate_profile_polygon(
    const std::vector<Point2>& polygon,
    ProfileTargetKind target_kind
) {
    const auto target_label = [target_kind]() -> const char* {
        switch (target_kind) {
        case ProfileTargetKind::WallPath: return "wall";
        case ProfileTargetKind::FloorBoundary: return "floor";
        case ProfileTargetKind::CeilingBoundary: return "ceiling";
        case ProfileTargetKind::RoofBoundary: return "roof";
        case ProfileTargetKind::SlabBoundary: return "slab";
        }
        return "profile";
    }();

    if (polygon.size() < 3) {
        throw std::invalid_argument(std::string(target_label) + " profile needs at least 3 unique points");
    }
    if (has_duplicate_points(polygon)) {
        throw std::invalid_argument(std::string(target_label) + " profile contains duplicate points");
    }
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        const Line2 edge{
            .start = polygon[index],
            .end = polygon[(index + 1) % polygon.size()],
        };
        if (length(edge) <= epsilon) {
            throw std::invalid_argument(std::string(target_label) + " profile contains a too-short edge");
        }
    }
    if (polygon_has_self_intersection(polygon)) {
        throw std::invalid_argument(std::string(target_label) + " profile self-intersects");
    }
    if (detail::polygon_area(polygon) <= epsilon) {
        throw std::invalid_argument(std::string(target_label) + " profile must enclose a positive area");
    }
}

} // namespace

std::vector<Point2> Document::normalized_profile_polygon(const ProfileDraft& draft) const {
    std::vector<Point2> polygon;
    switch (draft.mode) {
    case ProfileDraftMode::Rectangle: {
        if (draft.points.size() < 2) {
            break;
        }
        const auto first = draft.points.front();
        const auto last = draft.points.back();
        polygon = {
            Point2{.x = std::min(first.x, last.x), .y = std::min(first.y, last.y)},
            Point2{.x = std::max(first.x, last.x), .y = std::min(first.y, last.y)},
            Point2{.x = std::max(first.x, last.x), .y = std::max(first.y, last.y)},
            Point2{.x = std::min(first.x, last.x), .y = std::max(first.y, last.y)},
        };
        break;
    }
    case ProfileDraftMode::PickWalls: {
        try {
            polygon = build_pick_wall_loop(*this, draft.picked_wall_ids).polygon;
        } catch (...) {
            if (draft.points.size() >= 3) {
                polygon = draft.points;
            } else {
                throw;
            }
        }
        break;
    }
    case ProfileDraftMode::Polyline:
    case ProfileDraftMode::AutoRoom:
        polygon = draft.points;
        break;
    }
    if (!polygon.empty() && same_point(polygon.front(), polygon.back())) {
        polygon.pop_back();
    }
    return detail::simplify_polygon(std::move(polygon));
}

std::vector<ElementId> Document::create_elements_from_profile(const ProfileDraft& draft) {
    if (draft.level_id != 0) {
        (void)require_level(draft.level_id);
    }

    // Pick Walls is also an authoring operation: repair small touch gaps and
    // refresh joins before the profile solver validates the selected loop.
    if (draft.mode == ProfileDraftMode::PickWalls && automatic_wall_join_enabled_) {
        auto_join_walls();
    }

    std::vector<ElementId> created_ids;
    if (draft.target_kind == ProfileTargetKind::WallPath) {
        const auto points = normalized_profile_polygon(draft);
        if (points.size() < 2) {
            throw std::invalid_argument("wall path needs at least 2 points");
        }
        const auto default_height = draft.level_id == 0 ? 3.0 : require_level(draft.level_id).level()->default_wall_height_meters;
        for (std::size_t index = 1; index < points.size(); ++index) {
            if (same_point(points[index - 1], points[index])) {
                continue;
            }
            created_ids.push_back(create_wall(
                "Wall",
                Line2{.start = points[index - 1], .end = points[index]},
                draft.thickness_meters > 0.0 ? draft.thickness_meters : 0.2,
                draft.height_meters > 0.0 ? draft.height_meters : default_height,
                draft.level_id
            ));
        }
        if (draft.closed && points.size() > 2 && !same_point(points.front(), points.back())) {
            created_ids.push_back(create_wall(
                "Wall",
                Line2{.start = points.back(), .end = points.front()},
                draft.thickness_meters > 0.0 ? draft.thickness_meters : 0.2,
                draft.height_meters > 0.0 ? draft.height_meters : default_height,
                draft.level_id
            ));
        }
        auto_join_walls();
        return created_ids;
    }

    auto polygon = normalized_profile_polygon(draft);
    validate_profile_polygon(polygon, draft.target_kind);

    switch (draft.target_kind) {
    case ProfileTargetKind::FloorBoundary:
        created_ids.push_back(create_floor_system_from_profile(
            draft.level_id,
            std::move(polygon),
            draft.assembly_id,
            draft.thickness_meters
        ));
        break;
    case ProfileTargetKind::CeilingBoundary:
        created_ids.push_back(create_ceiling_system_from_profile(
            draft.level_id,
            std::move(polygon),
            draft.assembly_id,
            detail::normalized_ceiling_height_offset(draft.vertical_offset_meters)
        ));
        break;
    case ProfileTargetKind::RoofBoundary: {
        // Keep the engine-side wall relationship.  The UI may provide a
        // preview polygon, but it must not become the only source of truth.
        std::vector<ElementId> roof_source_wall_ids;
        if (draft.mode == ProfileDraftMode::PickWalls) {
            try {
                roof_source_wall_ids = build_pick_wall_loop(*this, draft.picked_wall_ids).ordered_wall_ids;
            } catch (...) {
                roof_source_wall_ids = draft.picked_wall_ids;
            }
        }
        created_ids.push_back(create_roof(
            draft.level_id,
            std::move(polygon),
            draft.roof_type,
            draft.thickness_meters > 0.0 ? draft.thickness_meters : 0.2,
            draft.material_id,
            draft.assembly_id,
            std::nullopt,
            std::nullopt,
            std::move(roof_source_wall_ids)
        ));
        break;
    }
    case ProfileTargetKind::SlabBoundary:
        created_ids.push_back(create_slab(
            draft.level_id,
            std::move(polygon),
            draft.thickness_meters > 0.0 ? draft.thickness_meters : 0.25,
            draft.material_id,
            draft.assembly_id,
            draft.vertical_offset_meters
        ));
        break;
    case ProfileTargetKind::WallPath:
        break;
    }
    invalidate_dependency_graph_cache();
    return created_ids;
}

} // namespace tbe::core
